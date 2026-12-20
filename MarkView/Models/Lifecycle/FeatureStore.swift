import Foundation
import MarkViewCore

/// Where the feature workspaces read the GitHub client of the folder's repository from: the window's `GitHubStore`.
@MainActor
protocol GitHubClientSource: AnyObject {
    /// The client of the folder's repository; nil while the integration is off or the repository is not known.
    var client: GitHubClient? { get }
}

/// The window's GitHub store is the source: the feature workspaces name it, the Git domain does not name them.
extension GitHubStore: GitHubClientSource {}

/// The feature workspaces of the open folder (`docs/features/<slug>/`): read from their Markdown
/// files, written back as the user and the AI act on them. Files changed outside the app
/// (editor, git, the AI terminal) are picked up by a light polling of their dates.
@MainActor
final class FeatureStore: ObservableObject {
    /// Features live with the documentation: docs/features/<slug>/.
    static let folderName = "docs/features"

    @Published private(set) var features: [Feature] = []
    /// Bug reports in docs/bugs/.
    @Published private(set) var bugs: [BugReport] = []
    /// The project has docs/features/ (the Feature tab is shown only then).
    @Published private(set) var hasFeaturesFolder = false
    /// The project has docs/features/ or docs/bugs/ (the Issues list is shown only then).
    @Published private(set) var hasIssues = false
    @Published var activeSlug: String? {
        didSet {
            guard let root, let activeSlug else { return }
            settings.set(activeSlug, for: Self.activeKey(root))
        }
    }
    /// Funnel filter and order of the Issues list, kept per project (REQ-005).
    @Published var issueFilter = IssueFilter() {
        didSet {
            guard let root else { return }
            settings.set(issueFilter.storedValue, for: Setting.issueFilter(project: Self.projectHash(root)))
        }
    }
    @Published var issueSort = IssueSort.default {
        didSet {
            guard let root else { return }
            settings.set(issueSort.storedValue, for: Setting.issueSort(project: Self.projectHash(root)))
        }
    }
    @Published var lastError: String?

    /// The folder's GitHub repository, for the assistant (`FeatureAssistant.gitHubClient`); nil for a store that has none.
    private(set) weak var gitHub: (any GitHubClientSource)?
    private(set) var root: URL?
    /// True once the project's features and bugs were read at least once since the folder was opened: only then is an empty list a
    /// project without items rather than a list not read yet.
    private(set) var hasLoaded = false
    /// The 60 s look at the lifecycle and the files, a job of the app's scheduler (`AR-19`).
    private let pollKey = "feature-store-" + UUID().uuidString
    var polling = PollingScheduler.app
    private var changeMonitor: ProjectChangeMonitor?
    private var changeDebounce: Task<Void, Never>?
    /// The reads and the lifecycle syncs that are running, keyed so that a new one replaces the old; a reset cancels them (`AR-19`).
    private let tasks = TaskBag()
    /// What the person started from the panels (an AI step, a status change, a source); a reset ends it (`AR-19`).
    let jobs = FeatureJobs()
    private var fingerprint = ""
    /// Bumped by every write and reset: a background reload that started earlier is dropped.
    private var generation = 0
    private var gitUserName: String?
    /// Last look at GitHub for review, CI and merge events.
    private var lastLifecycleSync: Date?
    /// The AI side of the workspaces (explore, review, actions…).
    private(set) lazy var assistant = FeatureAssistant(store: self)

    private let settings: Settings

    init(gitHub: (any GitHubClientSource)? = nil, settings: Settings = .standard) {
        self.gitHub = gitHub
        self.settings = settings
    }
    /// Every status change of a feature or a bug goes through it (Models/FeatureStore+Lifecycle.swift).
    private(set) lazy var lifecycle = IssueLifecycleCoordinator(store: self)
    /// Sync of documented status to GitHub issues and its last report (issue #36).
    let issueSync = IssueSyncRun()

    var featuresFolder: URL? { root?.appendingPathComponent(Self.folderName, isDirectory: true) }
    var bugsFolder: URL? { root?.appendingPathComponent("docs/bugs", isDirectory: true) }

    var active: Feature? {
        features.first { $0.slug == activeSlug } ?? features.first
    }

    func feature(_ slug: String) -> Feature? { features.first { $0.slug == slug } }

    /// The features the Issues list shows, in its order: this project's funnel filter and sort. The list's text field narrows
    /// them further; the open feature's Previous and Next step through them (step-through-features-from-the-open-feature REQ-002).
    func listedFeatures() -> [Feature] {
        let workflow = lifecycle.workflow
        return issueSort.sorted(features.filter { issueFilter.matches($0.issueFacts(in: workflow)) }, facts: { $0.issueFacts(in: workflow) })
    }

    private static func activeKey(_ root: URL) -> SettingsKey<String> { Setting.featureActive(project: projectHash(root)) }

    /// Keys per-project settings.
    private static func projectHash(_ root: URL) -> String {
        String(ContentHash.of(root.standardizedFileURL.path).prefix(12))
    }

    // MARK: Setup and loading

    func setup(root: URL) {
        guard self.root != root else { return }
        reset()
        // Restored while `root` is nil, so restoring does not write them back.
        let project = Self.projectHash(root)
        issueFilter = IssueFilter(stored: settings.stored(Setting.issueFilter(project: project)))
        issueSort = IssueSort(stored: settings.stored(Setting.issueSort(project: project)))
        self.root = root
        activeSlug = settings.stored(Self.activeKey(root))
        reload()
        loadGitUser()
        let prefix = root.standardizedFileURL.resolvingSymlinksInPath().path
        changeMonitor = ProjectChangeMonitor(root: root, includeGenerated: true, shouldInclude: { path in
            path == prefix || path == prefix + "/docs" || path == prefix + "/docs/features" || path.hasPrefix(prefix + "/docs/features/") ||
                path == prefix + "/docs/bugs" || path.hasPrefix(prefix + "/docs/bugs/")
        }) { [weak self] in
            // task: hops onto the main actor from the file-system event callback; it only restarts the debounce
            Task { @MainActor [weak self] in
                guard let self, self.root == root else { return }
                self.changeDebounce?.cancel()
                self.changeDebounce = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    guard !Task.isCancelled else { return }
                    self?.reloadIfChanged()
                }
            }
        }
        var tick = 0
        let key = pollKey, polling = polling
        polling.every(60, key: key) { [weak self] in
            guard let self else { polling.stop(key: key); return }
            self.syncLifecycleWithGit()
            tick += 1
            if tick % 2 == 0 { self.reloadIfChanged() } // A fallback if the event stream is unavailable.
        }
    }

    func reset() {
        generation += 1
        tasks.cancelAll()
        jobs.cancelAll()
        if let project = lifecycleProject { lifecycleLog.release(project, by: self) }
        lastLifecycleSync = nil
        polling.stop(key: pollKey)
        changeDebounce?.cancel()
        changeDebounce = nil
        changeMonitor = nil
        root = nil
        issueFilter = IssueFilter()
        issueSort = .default
        features = []
        bugs = []
        hasLoaded = false
        hasFeaturesFolder = false
        hasIssues = false
        fingerprint = ""
        lastError = nil
        issueSync.clear()
    }

    /// Read every feature again (off the main thread).
    func reload() {
        guard let folder = featuresFolder, let bugsFolder else { return }
        let started = generation
        tasks.store(Task {
            let (loaded, bugList, print) = await Task.detached { () -> ([Feature], [BugReport], String) in
                (Self.loadAll(folder), Self.loadBugs(bugsFolder), Self.fingerprint(folder) + "#" + Self.fingerprint(bugsFolder))
            }.value
            // The app wrote something meanwhile: this read may miss it.
            guard !Task.isCancelled, folder == featuresFolder, started == generation else { return }
            features = loaded
            bugs = bugList
            hasLoaded = true
            updateFolderFlags()
            lifecycle.requestReconciliation()
            fingerprint = print
            if let activeSlug, !loaded.contains(where: { $0.slug == activeSlug }) { self.activeSlug = loaded.first?.slug }
        }, for: "reload")
    }

    private func reloadIfChanged() {
        guard let folder = featuresFolder, let bugsFolder else { return }
        let started = generation
        tasks.store(Task {
            let print = await Task.detached { Self.fingerprint(folder) + "#" + Self.fingerprint(bugsFolder) }.value
            if !Task.isCancelled, started == generation, print != fingerprint { reload() }
        }, for: "fingerprint")
    }

    private func updateFolderFlags() {
        let fm = FileManager.default
        hasFeaturesFolder = featuresFolder.map { fm.fileExists(atPath: $0.path) } ?? false
        hasIssues = hasFeaturesFolder || (bugsFolder.map { fm.fileExists(atPath: $0.path) } ?? false)
    }

    nonisolated private static func loadBugs(_ folder: URL) -> [BugReport] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "md" && $0.lastPathComponent.lowercased() != "readme.md" }
            .compactMap(BugReport.load)
            .sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedDescending }
    }

    nonisolated private static func loadAll(_ folder: URL) -> [Feature] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return dirs.filter { $0.hasDirectoryPath || (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .compactMap(Feature.load(folder:))
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Paths and modification dates of every file under `features/`.
    nonisolated private static func fingerprint(_ folder: URL) -> String {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                              options: [.skipsHiddenFiles]) else { return "" }
        var parts: [String] = []
        while let url = enumerator.nextObject() as? URL {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
            parts.append(url.path + "@" + String(date))
        }
        return parts.sorted().joined(separator: "|")
    }

    /// Is `url` a file of one of the features? Returns the feature and, for an object, the object.
    func locate(_ url: URL) -> (feature: Feature, object: FeatureObject?)? {
        let path = url.standardizedFileURL.path
        for feature in features where path.hasPrefix(feature.folder.standardizedFileURL.path + "/") {
            let object = feature.allObjects.first { $0.url.standardizedFileURL.path == path }
            return (feature, object)
        }
        return nil
    }

    // MARK: People

    /// Default owner of new questions and decisions (git user.name).
    var defaultOwner: String { gitUserName ?? "" }

    /// Who lifecycle events are recorded for: git user.name of the project, else the macOS
    /// user (DEC-011).
    var lifecycleActor: String {
        if let gitUserName, !gitUserName.isEmpty { return gitUserName }
        return NSFullUserName().isEmpty ? NSUserName() : NSFullUserName()
    }

    private func loadGitUser() {
        guard let root else { return }
        tasks.store(Task {
            let output = await GitHubClient.execute(["config", "user.name"], in: root, git: true)
            guard !Task.isCancelled else { return }
            gitUserName = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }, for: "git-user")
    }

    // MARK: Writing

    private static let dateFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f
    }()

    static var today: String { dateFormatter.string(from: Date()) }

    /// Writes a plain text file of the feature (the discussion log), creating its folder.
    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AtomicFile.write(text, to: url)
    }

    /// Create a feature: its folder and overview. Returns its slug.
    @discardableResult
    func createFeature(title: String, idea: String) -> String? {
        guard let folder = featuresFolder else { return nil }
        var slug = featureSlug(title)
        if slug.isEmpty { slug = "feature" }
        var candidate = slug
        var n = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
            candidate = "\(slug)-\(n)"; n += 1
        }
        var front = FrontMatter()
        front.set("type", "feature")
        front.set("id", candidate)
        front.set("title", title)
        front.set("status", entryFeatureStatus(preferring: idea.isEmpty ? "idea" : "exploring"))
        front.set("owner", defaultOwner)
        front.set("created", Self.today)
        front.set("provenance", "Created manually")
        front["understanding"] = .map(FeatureVocabulary.understanding.map { ($0, YAMLValue.string("unknown")) })
        let body = "# \(title)\n\n## Idea\n\n\(idea.isEmpty ? "_Describe the idea._" : idea)\n\n## Problem\n\n## Scope\n"
        do {
            try front.writeFile(body: body, to: folder.appendingPathComponent(candidate).appendingPathComponent("overview.md"))
        } catch {
            lastError = "Could not create the feature: \(error.localizedDescription)"
            return nil
        }
        activeSlug = candidate
        reloadSync()
        return candidate
    }

    /// Reload now (after the app's own writes, so the UI shows them at once). Only the feature
    /// written is read again; older background reloads are dropped.
    func reloadSync(_ slug: String? = nil) {
        guard let folder = featuresFolder else { return }
        generation += 1
        if let slug, let index = features.firstIndex(where: { $0.slug == slug }),
           let feature = Feature.load(folder: folder.appendingPathComponent(slug)) {
            features[index] = feature
        } else {
            features = Self.loadAll(folder)
        }
        if let bugsFolder { bugs = Self.loadBugs(bugsFolder) }
        hasLoaded = true
        updateFolderFlags()
        lifecycle.requestReconciliation()
        fingerprint = ""  // the poll re-reads the dates and settles
    }

    /// Create an object file; returns it.
    @discardableResult
    func create(_ kind: FeatureObjectKind, in slug: String, title: String, fields: [(String, YAMLValue)] = [],
                body: String, provenance: String) -> FeatureObject? {
        guard let feature = feature(slug) else { return nil }
        var id = feature.nextID(kind)
        let dir = feature.folder.appendingPathComponent(kind.folder)
        // Never over an existing file (another window, git, a copy made meanwhile).
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(id + ".md").path) {
            let number = (Int(id.split(separator: "-").last ?? "") ?? 0) + 1
            id = String(format: "%@-%03d", kind.prefix, number)
        }
        var front = FrontMatter()
        front.set("type", kind.rawValue)
        front.set("id", id)
        front.set("feature", slug)
        front.set("title", title)
        for (key, value) in fields { front[key] = value }
        if front["status"] == nil {
            let initial: [FeatureObjectKind: String] = [.requirement: "draft", .question: "open", .decision: "proposed", .finding: "open"]
            if let status = initial[kind] { front.set("status", status) }
        }
        if [.question, .decision].contains(kind), front["owner"] == nil { front.set("owner", defaultOwner) }
        front.set("created", Self.today)
        front.set("provenance", provenance)
        front.stampSchema()
        let url = dir.appendingPathComponent(id + ".md")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // `create` fails instead of replacing a file that appeared meanwhile.
            try AtomicFile.create(front.join(body: body), to: url)
        } catch {
            lastError = "Could not write \(id): \(error.localizedDescription)"
            return nil
        }
        reloadSync(slug)
        return self.feature(slug)?.object(id)
    }

    /// Change an object: read from disk now (the user may just have edited it), change,
    /// write. Front matter the app cannot rewrite without losing something is left alone.
    func update(_ id: String, in slug: String, _ change: (inout FrontMatter, inout String) -> Void) {
        guard let cached = feature(slug)?.object(id),
              var object = FeatureObject.load(kind: cached.kind, url: cached.url) else { return }
        guard object.front.isLossless else {
            lastError = "\(id) has YAML the app cannot rewrite safely (comments or unusual structure) — change it in the editor."
            return
        }
        change(&object.front, &object.body)
        object.front.set("updated", Self.today)
        do { try object.front.writeFile(body: object.body, to: object.url) } catch {
            lastError = "Could not save \(id): \(error.localizedDescription)"
        }
        reloadSync(slug)
    }

    /// Move feature objects to the Trash. Links to them elsewhere (requirements, decisions,
    /// questions, findings, the plan) move to what replaced them (superseded_by, followed through
    /// chains) or are removed. Returns how many files went.
    @discardableResult
    func cleanUp(_ slug: String, ids: Set<String>) -> Int {
        guard let feature = feature(slug) else { return 0 }
        let doomed = feature.allObjects.filter { ids.contains($0.id) }
        guard !doomed.isEmpty else { return 0 }
        let doomedIDs = Set(doomed.map(\.id))
        // old id → replacement, nil = removed
        var replacement: [String: String?] = [:]
        for object in doomed {
            var target = object.front.string("superseded_by")
            var seen: Set<String> = [object.id]
            while let next = feature.object(target), doomedIDs.contains(next.id), !seen.contains(next.id) {
                seen.insert(next.id)
                target = next.front.string("superseded_by")
            }
            replacement[object.id] = feature.object(target) != nil && !doomedIDs.contains(target) ? target : nil
        }
        // `owner`: the object holding the links; a merged requirement's sources would otherwise
        // point at itself.
        func rewrite(_ ids: [String], owner: String? = nil) -> [String] {
            var out: [String] = []
            for id in ids {
                let mapped: String?
                if let entry = replacement[id] { mapped = entry } else { mapped = id }
                if let mapped, mapped != owner, !out.contains(mapped) { out.append(mapped) }
            }
            return out
        }
        let listKeys = ["depends_on", "decisions", "sources", "blocking", "produces", "requirements", "questions",
                        "refs", "related", "supersedes"]
        let scalarKeys = ["resolved_by", "superseded_by"]
        let survivors = feature.allObjects.filter { !doomedIDs.contains($0.id) }
        let touched = survivors.filter { object in
            listKeys.contains { !Set(object.front.strings($0)).isDisjoint(with: doomedIDs) }
                || scalarKeys.contains { doomedIDs.contains(object.front.string($0)) }
        }
        updateMany(touched.map(\.id), in: slug) { id, front, _ in
            for key in listKeys where front[key] != nil {
                let old = front.strings(key)
                let new = rewrite(old, owner: id)
                if new != old { front.set(key, list: new) }
            }
            for key in scalarKeys where doomedIDs.contains(front.string(key)) {
                let mapped = replacement[front.string(key)] ?? nil
                front.set(key, mapped == id ? nil : mapped)
            }
        }
        // The plan's issues (savePlan regenerates the plan body, so only when a link changed).
        if let current = self.feature(slug),
           current.planIssues.contains(where: { !Set($0.requirements + $0.decisions).isDisjoint(with: doomedIDs) }) {
            let issues = current.planIssues.map { issue -> PlannedIssue in
                var issue = issue
                issue.requirements = rewrite(issue.requirements)
                issue.decisions = rewrite(issue.decisions)
                return issue
            }
            let title = current.planFront.string("title").isEmpty ? current.title : current.planFront.string("title")
            savePlan(slug, title: title, issues: issues, epic: current.epic)
        }
        var removed = 0
        for object in doomed {
            if (try? FileManager.default.trashItem(at: object.url, resultingItemURL: nil)) != nil { removed += 1 }
        }
        reloadSync(slug)
        return removed
    }

    /// Implementation started or done: the project's workflow gives the feature's status the role active or completed. Deleting or
    /// restarting the feature is not offered then.
    func hasImplementationStarted(_ feature: Feature) -> Bool {
        let role = lifecycle.workflow.role(.feature, IssueStatus.normalize(feature.status))
        return role == .active || role == .completed
    }

    /// Move a feature's whole folder to the Trash (not offered once implementation started).
    @discardableResult
    func deleteFeature(_ slug: String) -> Bool {
        guard let feature = feature(slug), !hasImplementationStarted(feature) else { return false }
        do {
            try FileManager.default.trashItem(at: feature.folder, resultingItemURL: nil)
        } catch {
            lastError = "Could not delete the feature: \(error.localizedDescription)"
            return false
        }
        if activeSlug == slug { activeSlug = features.first { $0.slug != slug }?.slug }
        reloadSync()
        return true
    }

    /// Delete objects the user chose (navigator, object panel). Links to them are rewritten or
    /// dropped (`cleanUp`). Requirements still in force and decisions accepted or proposed that go
    /// are recorded in the overview (`removed_since_explore`), so the Feature panel can offer to
    /// explore again what they settled. Returns how many files went to the Trash.
    @discardableResult
    func deleteObjects(_ slug: String, ids: Set<String>) -> Int {
        guard let feature = feature(slug) else { return 0 }
        let removed = ids.compactMap { feature.object($0) }.filter(Self.settlesSomething)
            .sorted { $0.id < $1.id }.map { "\($0.id) \($0.title)" }
        let count = cleanUp(slug, ids: ids)
        if count > 0, !removed.isEmpty {
            updateFeature(slug) { front, _ in
                front.set("removed_since_explore", list: front.strings("removed_since_explore") + removed)
            }
        }
        return count
    }

    /// A requirement in force or a decision accepted or proposed: removing it leaves something unsettled.
    static func settlesSomething(_ object: FeatureObject) -> Bool {
        switch object.kind {
        case .requirement: return !["rejected", "superseded"].contains(object.status)
        case .decision: return ["accepted", "proposed"].contains(object.status)
        default: return false
        }
    }

    /// Start a feature over from its idea: everything produced from it (requirements, questions,
    /// decisions, findings, research, the plan, the discussion) goes to the Trash; the overview (the
    /// idea) and the attached sources stay; status back to idea, understanding unknown.
    @discardableResult
    func restartFeature(_ slug: String) -> Bool {
        guard let feature = feature(slug), feature.isStructured, !hasImplementationStarted(feature) else { return false }
        // Asked first: the files go to the Trash before the status moves, so a refused move must not leave a half-restart.
        guard lifecycle.canMove(.feature, slug, to: "idea", actor: .human(lifecycleActor)) else {
            lastError = "\(slug) is \(feature.status) and cannot go back to idea from there. Reopen it first."
            return false
        }
        let fm = FileManager.default
        let produced = FeatureObjectKind.allCases.filter { $0 != .source }.map { feature.folder.appendingPathComponent($0.folder) }
            + [feature.planURL.deletingLastPathComponent(), feature.discussionURL]
        for url in produced where fm.fileExists(atPath: url.path) {
            do { try fm.trashItem(at: url, resultingItemURL: nil) } catch {
                lastError = "Could not restart the feature: \(error.localizedDescription)"
                reloadSync(slug)
                return false
            }
        }
        updateFeature(slug) { front, _ in
            for key in ["understanding", "understanding_notes", "questions_left"] { front[key] = nil }
            front.set("restarted", Self.today)
        }
        let moved = moveFeature(slug, to: "idea", by: .human(lifecycleActor))
        reloadSync(slug)
        return moved.reachedStatus
    }

    /// Change many objects with one reload at the end (consolidation touches hundreds).
    func updateMany(_ ids: [String], in slug: String, _ change: (String, inout FrontMatter, inout String) -> Void) {
        guard let feature = feature(slug) else { return }
        for id in ids {
            guard let cached = feature.object(id), var object = FeatureObject.load(kind: cached.kind, url: cached.url),
                  object.front.isLossless else { continue }
            change(id, &object.front, &object.body)
            object.front.set("updated", Self.today)
            do { try object.front.writeFile(body: object.body, to: object.url) } catch {
                lastError = "Could not save \(id): \(error.localizedDescription)"
            }
        }
        reloadSync(slug)
    }

    /// Approve every draft and in-review requirement.
    func approveRequirements(_ slug: String) {
        guard let feature = feature(slug) else { return }
        let pending = feature.activeRequirements.filter { ["draft", "review"].contains($0.status) }.map(\.id)
        guard !pending.isEmpty else { return }
        updateMany(pending, in: slug) { _, front, _ in front.set("status", "approved") }
    }

    /// Leaving Explore: the requirements say what the user answered or let the AI decide, so they
    /// are approved, and the feature moves on to review.
    func finishExplore(_ slug: String) {
        approveRequirements(slug)
        if let feature = feature(slug), !isPastExplore(feature) {
            moveFeature(slug, to: "review", by: .human(lifecycleActor))
        }
    }

    func setStatus(_ id: String, in slug: String, to status: String) {
        update(id, in: slug) { front, _ in front.set("status", status) }
    }

    /// Reject a decision. One already written into requirements (`applied`) leaves them stating a
    /// choice nobody stands behind any more, so a finding asks how they should read instead.
    func rejectDecision(_ id: String, in slug: String) {
        guard let feature = feature(slug), let decision = feature.object(id) else { return }
        setStatus(id, in: slug, to: "rejected")
        let carriers = feature.activeRequirements.filter { $0.front.strings("decisions").contains(id) }.map(\.id)
        guard !decision.front.string("applied").isEmpty, !carriers.isEmpty else { return }
        create(.finding, in: slug, title: "\(carriers.joined(separator: ", ")) still state rejected \(id)",
               fields: [("category", .string("contradiction")), ("severity", .string("high")),
                        ("perspectives", .list([.string("Product")])),
                        ("refs", .list(carriers.map { .string($0) })), ("quote", .string("")), ("interpretations", .list([]))],
               body: "## Finding\n\n\(id) (\(decision.title)) was rejected, but it was already written into "
                   + "\(carriers.joined(separator: ", ")). Decide how they should read instead.\n\n> \(decision.section("Decision"))\n",
               provenance: "Rejected \(id)")
    }

    /// Change the overview (status, understanding…).
    func updateFeature(_ slug: String, _ change: (inout FrontMatter, inout String) -> Void) {
        guard let feature = feature(slug) else { return }
        // A hand-written feature gets its overview.md the first time the app records something;
        // its own documents are left as they are.
        let text = (try? String(contentsOf: feature.overviewURL, encoding: .utf8)) ?? adoptedOverview(feature)
        var (front, body) = FrontMatter.split(text)
        guard front.isLossless else {
            lastError = "The overview of \(feature.title) has YAML the app cannot rewrite safely — change it in the editor."
            return
        }
        change(&front, &body)
        do { try front.writeFile(body: body, to: feature.overviewURL) } catch {
            lastError = "Could not save the overview: \(error.localizedDescription)"
        }
        reloadSync(slug)
    }

    /// Rewrite a bug report in docs/bugs/. A hand-written report without front matter gets one;
    /// front matter the app cannot rewrite safely is left alone. Returns false when nothing was written.
    @discardableResult
    func updateBug(_ url: URL, _ change: (inout FrontMatter, inout String) -> Void) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            lastError = "Could not read \(url.lastPathComponent)."
            return false
        }
        var (front, body) = FrontMatter.split(text)
        guard front.isLossless else {
            lastError = "\(url.lastPathComponent) has YAML the app cannot rewrite safely — change it in the editor."
            return false
        }
        change(&front, &body)
        do { try front.writeFile(body: body, to: url) } catch {
            lastError = "Could not save the bug report: \(error.localizedDescription)"
            return false
        }
        reloadSync()
        return true
    }

    /// The status a new feature starts in: the stage the app asks for (idea, exploring, draft) when this project's workflow has it,
    /// else the entry of its flow, the first state where work waits (REQ-004).
    func entryFeatureStatus(preferring preferred: String) -> String { lifecycle.workflow.feature.entryStatus(preferring: preferred) }

    /// Whether `feature` has left Explore: the requirements written from then on are approved, and the later steps of the guided
    /// flow (ready, plan, implement) are open. The workflow decides what the status means (REQ-004).
    func isPastExplore(_ feature: Feature) -> Bool {
        lifecycle.workflow.feature.isPastExplore(status: feature.status, requirementsApproved: feature.requirementsApproved)
    }

    /// The status a bug takes for a role in this project's workflow: a new report is not started, a report of a change that is
    /// already made is completed. Nil when the workflow has no such status.
    func bugStatus(role: LifecycleRole) -> String? { lifecycle.workflow.bug.statuses(with: role).first?.id }

    /// The step a person takes to close a record of a bug now: the cancellation or acceptance the workflow offers from its status.
    func bugClosingStatus(_ key: String) -> String? { lifecycle.endingTarget(.bug, key, actor: .human, via: [.cancellation, .acceptance]) }

    /// Writes a new numbered bug report in docs/bugs/ through `BugReportWriter`, for the `markview_create_bug` tool and UI
    /// Studio's change tracking (REQ-012). Returns its id and file.
    func createBug(_ draft: BugReportDraft) throws -> (id: String, url: URL) {
        guard let folder = bugsFolder else { throw BugReportWriter.Failure(message: "This window has no project folder open.") }
        let id = FeatureAssistant.nextNumbered("BUG", in: folder)
        let url = try BugReportWriter.write(draft, id: id, slug: featureSlug(draft.title), created: Self.today, in: folder)
        reloadSync()
        return (id, url)
    }

    func bug(at url: URL) -> BugReport? {
        let path = url.standardizedFileURL.path
        return bugs.first { $0.url.standardizedFileURL.path == path }
    }

    private func adoptedOverview(_ feature: Feature) -> String {
        var front = FrontMatter()
        front.set("type", "feature")
        front.set("id", feature.slug)
        front.set("title", feature.title)
        front.set("status", entryFeatureStatus(preferring: "draft"))
        front.set("owner", defaultOwner)
        front.set("created", Self.today)
        front.set("provenance", "Adopted existing feature documents")
        front["understanding"] = .map(FeatureVocabulary.understanding.map { ($0, YAMLValue.string("unknown")) })
        let list = feature.documents.map { "- [\($0.lastPathComponent)](\($0.lastPathComponent))" }.joined(separator: "\n")
        return front.join(body: "# \(feature.title)\n\n## Documents\n\n\(list)\n")
    }

    func setUnderstanding(_ slug: String, _ states: [String: String]) {
        updateFeature(slug) { front, _ in
            var current = front["understanding"]?.entries ?? []
            for (dimension, state) in states where FeatureVocabulary.understandingStates.contains(state) {
                if let i = current.firstIndex(where: { $0.key == dimension }) { current[i].value = .string(state) }
                else if FeatureVocabulary.understanding.contains(dimension) { current.append((dimension, .string(state))) }
            }
            front["understanding"] = .map(current)
        }
    }

    /// Replace the implementation plan (issues and the epic's GitHub number).
    func savePlan(_ slug: String, title: String, issues: [PlannedIssue], epic: Int?) {
        guard let feature = feature(slug) else { return }
        var front = feature.planFront
        front.set("type", "plan")
        front.set("feature", slug)
        front.set("title", title)
        front.set("epic", epic.map(String.init))
        front["issues"] = .list(issues.map(\.yaml))
        front.set("updated", Self.today)
        var body = "# Implementation plan — \(feature.title)\n\n"
        for issue in issues {
            body += "## \(issue.id): \(issue.title)\(issue.github.map { " (#\($0))" } ?? "")\n\n\(issue.summary)\n\n"
            body += "Requirements: \(issue.requirements.joined(separator: ", "))\n"
            if !issue.decisions.isEmpty { body += "Decisions: \(issue.decisions.joined(separator: ", "))\n" }
            body += "\n"
        }
        do { try front.writeFile(body: body, to: feature.planURL) } catch {
            lastError = "Could not save the plan: \(error.localizedDescription)"
        }
        reloadSync(slug)
        linkPlanIssues(slug, numbers: issues.compactMap(\.github) + [epic].compactMap { $0 })
    }

    /// Record the GitHub issues and epic created from the plan in the overview's `issues`, so the
    /// feature names them where a person or an agent reads it. Existing entries are kept.
    private func linkPlanIssues(_ slug: String, numbers: [Int]) {
        guard !numbers.isEmpty, let feature = feature(slug) else { return }
        let known = Set(feature.front.strings("issue") + feature.front.strings("issues"))
            .compactMap { Int($0.filter(\.isNumber)) }
        guard !Set(numbers).isSubset(of: Set(known)) else { return }
        updateFeature(slug) { front, _ in
            let existing = front.strings("issues")
            let added = numbers.filter { !known.contains($0) }.map { "#\($0)" }
            front.set("issues", list: existing + added)
        }
    }

    /// Add a turn to the feature's discussion log (discussion.md).
    func appendDiscussion(_ slug: String, speaker: String, text: String) {
        guard let feature = feature(slug) else { return }
        let url = feature.discussionURL
        var existing = (try? String(contentsOf: url, encoding: .utf8)) ?? "# Discussion — \(feature.title)\n"
        existing += "\n### \(speaker) · \(Self.today)\n\n\(text.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        try? write(existing, to: url)
    }

    /// Last turns of the discussion (for the AI's context).
    func discussion(_ slug: String, limit: Int = 12_000) -> String {
        guard let feature = feature(slug), let text = try? String(contentsOf: feature.discussionURL, encoding: .utf8) else { return "" }
        return String(text.suffix(limit))
    }

    // MARK: Delivery evidence (feature cycle-time-as-a-view-over-the-workflow)

    /// Evidence lines are keyed by the project root's absolute path.
    /// False for a new-project draft: it is not a project yet, so no evidence.
    var recordsLifecycle = true
    #if MARKVIEW_HOSTED_TEST_HOST
    var testLifecycleLog: LifecycleLog?
    #endif
    private var lifecycleLog: LifecycleLog {
        #if MARKVIEW_HOSTED_TEST_HOST
        return testLifecycleLog ?? LifecycleLog.shared
        #else
        return LifecycleLog.shared
        #endif
    }

    var lifecycleProject: String? { recordsLifecycle ? root?.standardizedFileURL.path : nil }

    /// The delivery evidence recorded on this Mac for a feature, oldest first.
    func lifecycleEvents(_ slug: String) -> [LifecycleEvent] {
        guard let project = lifecycleProject else { return [] }
        return lifecycleLog.events(project: project, feature: slug)
    }

    /// Records whether the feature changes what a user sees (`ui_change`); nil removes the record. A recorded UI change needs an
    /// HTML preview before Ready and before implementation (feature required-html-previews-for-ui-features).
    func setChangesUI(_ slug: String, _ changesUI: Bool?) {
        updateFeature(slug) { front, _ in
            if let changesUI { FeaturePreview.record(changesUI, in: &front) } else { front.set(FeaturePreview.uiChangeKey, nil) }
        }
    }

    /// Records the feature's priority, one of `FeatureVocabulary.featurePriorities`; nil clears it (BUG-152).
    func setPriority(_ slug: String, _ priority: String?) {
        updateFeature(slug) { front, _ in front.set(FeatureVocabulary.priorityKey, priority) }
    }

    /// The feature was handed to implementation by `tool` (an AI assistant, Create issues, UI Studio): a status before
    /// implementation becomes `implementing`, with the hand-off as the start evidence (DEC-011). Call it only after the
    /// hand-off succeeded; a failed one leaves the status alone (REQ-003).
    func markImplementing(_ slug: String, handoff tool: String) {
        guard let status = feature(slug)?.status, lifecycle.startTarget(.feature, from: status, issue: slug) != nil else { return }
        lifecycle.startByHandoff(.feature, slug, tool: tool, actor: .human(lifecycleActor))
    }

    /// "Implement with AI" handed `slug` to `tool` running in `directory` (BUG-008): "implementation
    /// started" is recorded at the click, without waiting for the CLI to reply (a wait could outlive
    /// the app, and the log cannot be amended). The model is what the already running terminal has
    /// answered with (`runningSince`), else the model it was started with or its configured default.
    func recordImplementationStarted(_ slug: String, tool: CLITool, directory: URL, runningSince: Date?) {
        guard let project = lifecycleProject else { return }
        let actor = lifecycleActor, started = Date()
        let log = lifecycleLog
        let fallback = AIAssistantPreferences.model(for: tool, project: root) ?? AIAssistantPreferences.configuredModel(for: tool)
        // The start is recorded once, from values copied above, even when the folder or the window closes right after the click (BUG-008).
        // task: writes one journal record from copied values and touches no store; it must not be dropped by closing the folder
        Task.detached(priority: .userInitiated) {
            let model = Self.answeredModel(tool, directory: directory, since: runningSince) ?? fallback ?? tool.displayName
            await MainActor.run {
                _ = log.record(.workStarted, project: project, feature: slug, actor: actor,
                               model: LifecycleModels.use(model), note: "Implement with AI · \(tool.displayName)", at: started)
            }
        }
    }

    /// One read of the CLI's session log for a reply since the terminal started; nil for a
    /// terminal that has not started yet or a CLI without a readable log.
    nonisolated private static func answeredModel(_ tool: CLITool, directory: URL, since: Date?) -> String? {
        guard let since else { return nil }
        return tool.provider.answeredModel(in: directory, since: since)
    }

    /// Features whose GitHub and git history is followed: those with an "implementation
    /// started" event, from that moment on (no backfill, DEC-013).
    private var lifecycleTargets: [(slug: String, folder: String, issues: [Int], since: Date)] {
        features.compactMap { feature in
            guard let since = lifecycleEvents(feature.slug).first(where: { $0.stage == .workStarted })?.timestamp else { return nil }
            let issues = Set(feature.issueNumbers + feature.planIssues.compactMap(\.github) + [feature.epic].compactMap { $0 })
            return (feature.slug, relativePath(feature.folder), Array(issues.sorted().prefix(40)), since)
        }
    }

    /// Record an automatic capture once: the same stage with the same note (a pull request or a
    /// commit) is never recorded twice, also when two windows look.
    private func recordCapture(_ stage: EvidenceStage, date: Date, note: String, feature slug: String, project: String, actor: String) {
        let seen = lifecycleLog.events(project: project, feature: slug).contains {
            $0.stage == stage && $0.note == note
        }
        if !seen { lifecycleLog.record(stage, project: project, feature: slug, actor: actor, note: note, at: date) }
    }

    /// Review, CI, pull requests and merges on GitHub, stamped with GitHub's times: pull requests
    /// that are or close the feature's issues, and Actions runs of the commits recorded as merged
    /// to main. Called on the GitHub integration's poll (so never when it is off), at most every
    /// idle interval, by the store that records the project's automatic events.
    func syncLifecycle(with client: GitHubClient) {
        guard let project = lifecycleProject, let root, lifecycleLog.claim(project, by: self) else { return }
        if let last = lastLifecycleSync, Date().timeIntervalSince(last) < GitHubSettings.idleInterval { return }
        let targets = lifecycleTargets
        guard !targets.isEmpty else { return }
        lastLifecycleSync = Date()
        let actor = lifecycleActor
        tasks.store(Task {
            for target in targets {
                guard !Task.isCancelled else { return }
                if !target.issues.isEmpty, let found = try? await client.lifecycleCaptures(numbers: target.issues) {
                    for capture in found.captures where capture.date >= target.since {
                        recordCapture(capture.stage, date: capture.date, note: capture.note, feature: target.slug, project: project, actor: actor)
                    }
                    // CI of each pull request's last commit (request, start, re-runs), until CI passed is recorded.
                    let done = Set(lifecycleLog.events(project: project, feature: target.slug)
                        .filter { $0.stage == .ciPassed }.compactMap(\.note))
                    for head in found.heads where !done.contains(head.note) {
                        guard let runs = try? await client.ciRuns(commit: head.sha, note: head.note) else { continue }
                        for capture in runs.captures where capture.date >= target.since {
                            recordCapture(capture.stage, date: capture.date, note: capture.note, feature: target.slug, project: project, actor: actor)
                        }
                    }
                }
                // Commits on main from the last week still without "CI passed".
                let events = lifecycleLog.events(project: project, feature: target.slug)
                let passed = Set(events.filter { $0.stage == .ciPassed }.compactMap(\.note))
                let pending = events.filter {
                    $0.stage == .mergedToMain && $0.note?.hasPrefix("commit ") == true
                        && !passed.contains($0.note ?? "") && $0.timestamp > Date().addingTimeInterval(-7 * 86_400)
                }
                for event in pending {
                    guard let note = event.note else { continue }
                    let short = String(note.dropFirst("commit ".count))
                    let sha = await GitHubClient.execute(["rev-parse", "--verify", "-q", short + "^{commit}"], in: root, git: true)
                        .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !sha.isEmpty, let runs = try? await client.ciRuns(commit: sha, note: note) else { continue }
                    for capture in runs.captures where capture.date >= target.since {
                        recordCapture(capture.stage, date: capture.date, note: capture.note, feature: target.slug, project: project, actor: actor)
                    }
                    guard let date = runs.passed else { continue }
                    recordCapture(.ciPassed, date: date, note: note, feature: target.slug, project: project, actor: actor)
                }
            }
        }, for: "lifecycle-github")
    }

    /// Work committed straight to the default branch: a commit naming the feature folder or one of
    /// its issues, made after implementation started, is "merged to main" at its commit time.
    /// Local git only (no GitHub needed); run from the store's poll about once a minute.
    private func syncLifecycleWithGit() {
        guard let project = lifecycleProject, let root, lifecycleLog.claim(project, by: self) else { return }
        let targets = lifecycleTargets
        guard !targets.isEmpty else { return }
        let actor = lifecycleActor
        tasks.store(Task {
            guard let branch = await Self.defaultBranch(root) else { return }
            let output = await GitHubClient.execute(LifecycleGit.logArguments(branch: branch), in: root, git: true)
            guard !Task.isCancelled else { return }
            let commits = LifecycleGit.commits(from: output.stdout)
            for target in targets {
                for commit in commits where commit.date >= target.since
                    && LifecycleGit.mentions(commit.message, folder: target.folder, issues: Set(target.issues)) {
                    recordCapture(.mergedToMain, date: commit.date, note: commit.note, feature: target.slug, project: project, actor: actor)
                }
            }
        }, for: "lifecycle-git")
    }

    /// The branch `origin/HEAD` points at (its local copy when there is one), else main or master.
    nonisolated private static func defaultBranch(_ root: URL) async -> String? {
        func exists(_ ref: String) async -> Bool {
            await GitHubClient.execute(["rev-parse", "--verify", "-q", ref], in: root, git: true).status == 0
        }
        let head = await GitHubClient.execute(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], in: root, git: true)
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !head.isEmpty {
            let local = String(head.dropFirst("origin/".count))
            return await exists("refs/heads/" + local) ? local : head
        }
        for name in ["main", "master"] where await exists("refs/heads/" + name) { return name }
        return nil
    }

    // MARK: History (spec §30)

    /// Recent commits touching a path: "abc1234 · 2 days ago · Boris · message".
    func history(of url: URL, limit: Int = 15) async -> [String] {
        guard let root else { return [] }
        let output = await GitHubClient.execute(["log", "-n", String(limit), "--format=%h · %ar · %an · %s", "--", url.path],
                                                in: root, git: true)
        return output.stdout.split(separator: "\n").map(String.init)
    }

    /// Project-relative path for display and for the AI.
    func relativePath(_ url: URL) -> String {
        guard let root else { return url.path }
        let base = root.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
    }
}
