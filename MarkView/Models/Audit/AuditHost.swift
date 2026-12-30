import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Audit tool of a window (Project Audit, REQ-001): it checks the project against the rule catalogue when the person
/// asks, keeps the last finished check under `.dde/audit`, and, while the person has Watch continuously on, checks the
/// files that change and keeps a feed of what appeared, got worse or was fixed (REQ-012). Opening the project or the
/// tab only reads what was saved. Every check runs off the main actor; the host owns it in a `TaskBag`, so cancelling,
/// switching the folder and closing the window end it. It also holds the plan made from the problems (REQ-015).
/// It also holds the findings (REQ-005, REQ-006): the semantic pass the person starts, and what they decide for each finding;
/// and the run of the assistant that reads the code to propose the project's layers (`AuditHost+LayersRun.swift`).
@MainActor
final class AuditHost: ObservableObject {
    /// What a run is doing, for the progress line.
    enum Stage: Equatable {
        case listing
        case measuring(files: Int)
        case history
        case layers
        /// Working out the project's components.
        /// An external tool is running.
        case tool(String)
        /// Reading and measuring both sides of a change.
        case change
    }

    /// What the tab audits: the project (whole, or chosen modules of it) or a change to it (REQ-010).
    enum Mode: Equatable {
        case project, change
    }

    /// The last finished run of the open project, or nil when it was never audited.
    @Published private(set) var run: AuditRun? { didSet { refreshProblems() } }
    /// The saved run is being read: the tab says so and shows nothing as "never audited" meanwhile.
    @Published private(set) var isLoading = false
    /// The problems of the last check that the person's settings show, worst first: worked out once a change of the run
    /// or of the settings, never by a row of a list.
    @Published private(set) var problems: [AuditProblem] = []
    /// The run as the project checks it: without what a turned-off rule found (REQ-011). What the screens draw.
    @Published private(set) var checked: AuditRun?
    /// The measured test files: their problems are told apart from the production code's (REQ-002).
    private(set) var testPaths: Set<String> = []
    /// The files of the shown run that are hard for an assistant, or nil for a run that did not measure it.
    @Published private(set) var hardFiles: Int?
    /// The keys of every problem the last check found, for the progress of the plan.
    private(set) var openKeys: Set<String> = []
    /// The keys of the problems in the plan.
    private(set) var plannedKeys: Set<String> = []
    /// How many problems of each kind the checks found over time, for the chart.
    @Published private(set) var history = AuditCountHistory()
    /// The stage of the run in progress, or nil when none is running.
    @Published var stage: Stage?
    /// Why the saved run cannot be shown or the last run did not finish.
    @Published var problem: String?
    /// The rules the person turned off, their own limits, and what they chose to ignore (REQ-011).
    @Published private(set) var settings = AuditRuleSettings() { didSet { refreshProblems() } }
    /// The rules the person wrote themselves and what was found about them (AuditHost+CustomRules).
    @Published var ownRules = OwnRules()
    /// The ordered work chosen from the problems (REQ-015).
    @Published private(set) var plan = AuditPlan() { didSet { plannedKeys = plan.problemKeys } }
    /// What the checks noticed, newest first (REQ-012).
    @Published private(set) var feed = AuditFeed()
    /// Whether changed files are checked as they are saved. Off by default, kept per project.
    @Published private(set) var watching = false
    /// When the files were last looked at, by a run or by the watch.
    @Published private(set) var lastCheck: Date?
    /// The components of the shown run, for grouping and filtering.
    @Published private(set) var components = AuditComponents.Index([])
    /// What the plan could not do, or where it was saved.
    @Published private(set) var planNotice: String?
    /// What the last check holds, so that the watch measures only the files that changed.
    private var check = AuditCheckState()
    private var monitor: ProjectChangeMonitor?
    /// The history every ranking uses: the last twelve months.
    static let period = AuditPeriod.twelveMonths
    @Published var mode: Mode = .project
    /// The changes the person can choose from: this checkout, pull requests, branches.
    @Published var changeSources: [PRSource] = []
    @Published var listingChanges = false
    /// The change the tab shows, and its last finished audit.
    @Published var changeSource: PRSource?
    @Published var change: AuditChangeRun?
    /// Why the chosen change could not be read, or its saved audit cannot be shown.
    @Published var changeProblem: String?
    /// The repository whose pull requests are listed: the one the window's GitHub integration works with, asked when a list is read.
    let gitHubRepo: () -> GitHubRepo?
    /// What the last audit of the change read in this session: the semantic pass reads the same text.
    var changeRead: AuditChangeReader.Audited?

    /// The findings of what the tab shows (the project, or the chosen change): the last pass's and the ones the person made
    /// from measured items. Each change keeps its own.
    @Published var findings = AuditFindingsFile()
    /// The semantic pass in progress, or nil.
    @Published var pass: Pass?
    /// The assistant asked for the project's layers: not asked, reading, ended without a proposal, or its proposal in review.
    @Published var layersRequest: LayersRequest = .idle
    /// How many of the top hotspots a pass reads.
    @Published var fileLimit = AuditFindings.defaultFileCount
    /// What the last action on findings could not do.
    @Published var findingsProblem: String?
    /// The external tools the person turned on for this project (REQ-008); none by default.
    @Published var toolsOn: Set<AuditTool> = []
    /// Which of the tools are on this Mac; nil until the Tools section looked.
    @Published var toolsInstalled: [AuditTool: Bool]?
    /// Where in the project each tool would run, or why it has nothing to run on; empty until the Tools section looked.
    @Published var toolPlans: [AuditTool: AuditToolPlan] = [:]
    /// Where the last report was written, or why it was not (REQ-007).
    @Published var reportNotice: String?

    let project: any ProjectProviding
    let features: FeatureStore
    let assistants: any AssistantPrompting
    let open: (URL) -> Void
    let tasks = TaskBag()
    private(set) var root: URL?
    private static let historyStore = SchemaVersionedStore<AuditCountHistory>()
    /// The run file is megabytes: it is read and written here, in order, never on the main thread.
    private nonisolated static let runFiles = DispatchQueue(label: "com.markview.audit.run-files", qos: .userInitiated)
    private static let loadKey = "load"
    static let findingsStore = SchemaVersionedStore<AuditFindingsFile>()
    static let changeStore = SchemaVersionedStore<AuditChangeRun>()
    static let toolsStore = SchemaVersionedStore<AuditToolChoice>()
    private static let settingsStore = SchemaVersionedStore<AuditRuleSettings>()
    private static let planStore = SchemaVersionedStore<AuditPlan>()
    private static let feedStore = SchemaVersionedStore<AuditFeed>()
    private static let watchStore = SchemaVersionedStore<WatchChoice>()
    private static let watchKey = "watch"
    private static let planKey = "plan"

    /// Whether the person left the watch on for this project.
    struct WatchChoice: Codable, Equatable { var on: Bool }
    static let sourcesKey = "sources"
    static let runKey = "run"
    static let passKey = "pass"
    static let layersKey = "layers"
    static let recordKey = "record"
    static let toolsKey = "tools"

    /// `open` shows a file of the project in the window.
    init(project: any ProjectProviding, features: FeatureStore, assistants: any AssistantPrompting,
         gitHubRepo: @escaping () -> GitHubRepo?, open: @escaping (URL) -> Void) {
        self.project = project
        self.gitHubRepo = gitHubRepo
        self.features = features
        self.assistants = assistants
        self.open = open
    }

    /// What opening the Audit tab does: the saved run of the folder is read.
    func prepare(_ root: URL) { setRoot(root) }

    /// The folder finished opening. A run measuring another folder is dropped.
    func projectOpened(_ root: URL) { setRoot(root) }

    /// The window lets go of its folder.
    func projectClosed() { setRoot(nil) }

    /// The window closes: nothing it started goes on.
    func close() {
        monitor = nil
        layersRequest = .idle
        tasks.cancelAll()
    }

    private func setRoot(_ newRoot: URL?) {
        guard root?.standardizedFileURL != newRoot?.standardizedFileURL else { return }
        tasks.cancelAll()
        root = newRoot
        stage = nil
        run = nil
        problem = nil
        pass = nil
        layersRequest = .idle
        monitor = nil
        watching = false
        lastCheck = nil
        check = AuditCheckState()
        settings = AuditRuleSettings()
        plan = AuditPlan()
        feed = AuditFeed()
        components = AuditComponents.Index([])
        planNotice = nil
        history = AuditCountHistory()
        isLoading = false
        mode = .project
        changeSources = []
        listingChanges = false
        changeSource = nil
        change = nil
        changeProblem = nil
        changeRead = nil
        findings = AuditFindingsFile()
        findingsProblem = nil
        toolsOn = []
        toolsInstalled = nil
        toolPlans = [:]
        reportNotice = nil
        ownRules = OwnRules()
        guard let newRoot else { return }
        readOwnRules()
        toolsOn = Set(Self.toolsStore.load(from: Self.toolsFile(newRoot)).value?.on ?? [])
        settings = Self.settingsStore.load(from: Self.settingsFile(newRoot)).value ?? AuditRuleSettings()
        plan = Self.planStore.load(from: Self.planFile(newRoot)).value ?? AuditPlan()
        feed = Self.feedStore.load(from: Self.feedFile(newRoot)).value ?? AuditFeed()
        history = Self.historyStore.load(from: Self.historyFile(newRoot)).value ?? AuditCountHistory()
        loadFindings(newRoot)
        isLoading = true
        tasks.store(Task { [weak self] in
            let loaded = await Self.readRun(Self.runFile(newRoot))
            guard let self, self.isCurrent(newRoot) else { return }
            self.isLoading = false
            // A check that finished while the file was read is newer than the file.
            guard self.run == nil else { return }
            var restored = loaded.run
            if restored?.components?.contains(where: { $0.filePaths == nil }) == true {
                restored?.architecture = nil
                restored?.components = nil
            }
            self.run = restored
            self.problem = loaded.problem
            self.lastCheck = loaded.run?.date
            self.components = AuditComponents.Index(restored?.components ?? [])
            self.regroupPlan()
            if Self.watchStore.load(from: Self.watchFile(newRoot)).value?.on == true { self.setWatching(true) }
        }, for: Self.loadKey)
    }

    /// The saved run of a project, read behind the writes that are waiting.
    private nonisolated static func readRun(_ file: URL) async -> (run: AuditRun?, problem: String?) {
        await withCheckedContinuation { continuation in
            runFiles.async {
                let loaded = SchemaVersionedStore<AuditRun>().load(from: file)
                loaded.logProblem("AuditHost")
                continuation.resume(returning: (loaded.value, loaded.problem))
            }
        }
    }

    /// Writes the run off the main thread, after the writes before it.
    private func saveRun(_ run: AuditRun, root: URL) {
        let file = Self.runFile(root)
        Self.runFiles.async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try SchemaVersionedStore<AuditRun>().save(run, to: file)
            } catch {
                let reason = error.localizedDescription
                Task { @MainActor in self?.problem = "The check is shown but could not be saved: \(reason)" }
            }
        }
    }

    private func refreshProblems() {
        let all = run?.problems ?? []
        problems = settings.shown(all)
        // A place of the plan is open while its problem is shown: a rule that is turned off holds nothing open.
        openKeys = Set(problems.map(\.key))
        checked = run.map(settings.checked)
        testPaths = Set((run?.files ?? []).filter(\.isTest).map(\.path))
        hardFiles = run?.readiness?.totals().hard
    }

    /// Adds the counts of the shown problems to the history, when they differ from the last point.
    private func recordCounts(at date: Date, root: URL) {
        var changed = history
        guard changed.add(problems, at: date) else { return }
        history = changed
        save(changed, with: Self.historyStore, to: Self.historyFile(root), what: "The history of the counts")
    }

    /// Reads the findings of what the tab shows.
    func loadFindings(_ root: URL) {
        findings = AuditFindingsFile()
        findingsProblem = nil
        guard let folder = shownFolder(root) else { return }
        let saved = Self.findingsStore.load(from: folder.appendingPathComponent("findings.json"))
        saved.logProblem("AuditHost")
        findings = saved.value ?? AuditFindingsFile()
        findingsProblem = saved.problem
    }

    /// A run or a pass is under way: what the tab shows does not switch, because its findings are the ones being written.
    var isBusy: Bool { stage != nil || pass != nil }

    /// Waits for the saved run of the folder to be read, so that a check started at once compares with it.
    private func loaded() async {
        while isLoading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    /// Check everything now: lists and measures the project, reads its history, checks every rule, and replaces the shown
    /// run when it is finished.
    func start() {
        guard !isBusy, mode == .project, let root else { return }
        stage = .listing
        problem = nil
        tasks.cancel(key: Self.watchKey)
        let settings = self.settings
        tasks.store(Task { [weak self] in
            let started = Date()
            await self?.loaded()
            guard let measured = await self?.measure(root: root, settings: settings),
                  let checked = await self?.applyRules(to: measured, root: root, settings: settings),
                  let finished = await self?.runTools(on: checked, root: root, generated: measured.generated), let self else { return }
            self.check = measured.state
            self.finish(finished, root: root, seconds: Date().timeIntervalSince(started))
            // The rules of the project that are on are checked with the built-in ones, in the files this check read.
            self.checkOwnRules(in: measured.state.texts)
            // Files saved during the check are looked at now.
            self.scheduleCheck(after: 0)
        }, for: Self.runKey)
    }

    /// What measuring the project gave, before the rules are applied.
    private struct Measured {
        var run: AuditRun
        let state: AuditCheckState
        /// The files a tool wrote: what an external tool finds in them is not kept either.
        let generated: Set<String>
    }

    /// True while the run in progress is still the one for `root`.
    func isCurrent(_ root: URL) -> Bool {
        !Task.isCancelled && self.root?.standardizedFileURL == root.standardizedFileURL
    }

    /// Lists and measures the files, reads the history and works out the components; nil when the run was dropped.
    private func measure(root: URL, settings: AuditRuleSettings) async -> Measured? {
        let files = await AuditSource.readFiles(root: root)
        guard !Task.isCancelled else { return nil }
        stage = .measuring(files: files.texts.count)
        let texts = files.texts
        var state = AuditCheckState()
        await AuditCheck.update(&state, texts: texts, configurations: files.configurations, settings: settings, root: root)
        guard !Task.isCancelled else { return nil }
        stage = .history
        let git = await AuditSource.readGit(root: root)
        guard isCurrent(root) else { return nil }
        // Whole seconds: the saved file keeps no fraction, and the run shown must equal the run read back.
        var run = AuditRun(date: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)), git: git,
                           contents: AuditRun.Contents(files: state.files, functions: [], types: [], skipped: files.skipped))
        run.readiness = AuditReadiness(project: await projectReadiness(root: root, files: state.files))
        guard isCurrent(root) else { return nil }
        return Measured(run: run, state: state, generated: files.generated)
    }

    /// Checks the rules, the layers among them; nil when the run was dropped.
    private func applyRules(to measured: Measured, root: URL, settings: AuditRuleSettings) async -> AuditRun? {
        stage = .layers
        let run = await applied(measured.state, to: measured.run, root: root, settings: settings)
        return isCurrent(root) ? run : nil
    }

    /// `run` with every rule applied to `state`, off the main actor.
    func applied(_ state: AuditCheckState, to run: AuditRun, root: URL, settings: AuditRuleSettings) async -> AuditRun {
        let rulesFile = Self.rulesFile(root)
        let saved = await project.database?.loadArchitecture()
        return await Task.detached { () -> AuditRun in
            var checked = run
            let code = CodeArchitecture.auditMap(state, saved: saved, root: root)
            AuditCheck.apply(state, to: &checked, rulesFile: try? Data(contentsOf: rulesFile), settings: settings, code: code)
            return checked
        }.value
    }

    /// The tools the person turned on, one after another; each result says how its run ended. Nil when the run was dropped.
    private func runTools(on run: AuditRun, root: URL, generated: Set<String>) async -> AuditRun? {
        var finished = run
        // The languages the Tools section offers a tool for: a tool that is on there runs here.
        let languages = finished.productionLanguages
        let tools = AuditTool.allCases.filter { toolsOn.contains($0) && !$0.applies(to: languages).isEmpty }
        if !toolsOn.isEmpty { finished.tools = [] }
        let paths = tools.isEmpty ? [] : await AuditSource.listFiles(root: root)
        for tool in tools {
            stage = .tool(tool.title)
            let result = await AuditToolRunner.run(tool, root: root, paths: paths, generated: generated)
            guard isCurrent(root) else { return nil }
            finished.tools?.append(result)
        }
        // What the tools found joins the problems: it counts, is planned, ignored and fixed like the audit's own.
        finished.takeToolProblems()
        return finished
    }

    /// The rules changed (a limit, or the layers file): the files of the last check are scanned again with them. Nothing is
    /// listed or measured again, and the feed says nothing, because the code did not change. A window that has not looked at
    /// the files yet checks everything.
    func applyRulesAgain() {
        guard !isBusy, mode == .project, let root, let current = run else { return }
        guard !check.texts.isEmpty else {
            start()
            return
        }
        stage = .layers
        tasks.cancel(key: Self.watchKey)
        let settings = self.settings
        let kept = check
        tasks.store(Task { [weak self] in
            var state = kept
            await AuditCheck.update(&state, texts: kept.texts, configurations: kept.configurations, settings: settings, root: root)
            guard !Task.isCancelled else { return }
            guard let self, self.isCurrent(root) else { return }
            let updated = await self.applied(state, to: current, root: root, settings: settings)
            guard self.isCurrent(root) else { return }
            self.stage = nil
            self.check = state
            self.replaceRun(updated, root: root)
            self.scheduleCheck(after: 0)
        }, for: Self.runKey)
    }

    /// Cancel: the run stops and the previous result stays.
    func cancel() {
        tasks.cancel(key: Self.runKey)
        stage = nil
    }

    private func finish(_ measured: AuditRun, root: URL, seconds: TimeInterval) {
        stage = nil
        var finished = measured
        // What the next Summary compares with: the run this one replaces, and the findings open until now (REQ-007).
        finished.previous = run.map { AuditSnapshot(run: $0, findings: findings.findings) }
        note(from: run, to: finished, at: finished.date)
        run = finished
        lastCheck = finished.date
        components = AuditComponents.Index(finished.components ?? [])
        if mode == .project, !findings.findings.isEmpty {
            findings.refreshMeasured(run: finished)
            saveFindings()
        }
        problem = nil
        saveRun(finished, root: root)
        recordCounts(at: finished.date, root: root)
        // Counts and the duration only; no path and no file content (REQ-009).
        AppLog.store.info("Audit run: \(finished.files.count) files, \(finished.functions.count) functions, \(Int(seconds * 1000)) ms")
    }

    // MARK: What the extension in AuditHost+Watch.swift changes

    static var ruleSettingsStore: SchemaVersionedStore<AuditRuleSettings> { settingsStore }
    static var watchChoiceStore: SchemaVersionedStore<WatchChoice> { watchStore }
    static var feedLogStore: SchemaVersionedStore<AuditFeed> { feedStore }
    var checkState: AuditCheckState { check }

    func checkedText(of path: String) -> String? { check.texts[path] }
    func applySettings(_ changed: AuditRuleSettings) { settings = changed }
    func setWatchingState(_ on: Bool) { watching = on }
    func setFeed(_ changed: AuditFeed) { feed = changed }
    func openFile(_ url: URL) { open(url) }

    func keep(_ state: AuditCheckState, checkedAt date: Date) {
        check = state
        lastCheck = date
    }

    /// The run a look at the changed files gave: shown and saved in place of the one before.
    func replaceRun(_ updated: AuditRun, root: URL) {
        run = updated
        components = AuditComponents.Index(updated.components ?? [])
        if !findings.findings.isEmpty {
            findings.refreshMeasured(run: updated)
            saveFindings()
        }
        saveRun(updated, root: root)
        recordCounts(at: lastCheck ?? Date(), root: root)
    }

    func setPlan(_ changed: AuditPlan, notice: String?) {
        plan = changed
        planNotice = notice
        if let root { save(changed, with: Self.planStore, to: Self.planFile(root), what: "The plan") }
    }

    func recordFeature(title: String, idea: String) -> String? {
        guard let slug = features.createFeature(title: title, idea: idea), let feature = features.feature(slug) else { return nil }
        return project.relativePath(of: feature.overviewURL)
    }

    func save<Value: Codable>(_ value: Value, with store: SchemaVersionedStore<Value>, to file: URL, what: String) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try store.save(value, to: file)
        } catch {
            problem = "\(what) could not be saved: \(error.localizedDescription)"
        }
    }

    func startMonitor(root: URL) {
        // MarkView's own data and git's are not the project's code; saving a check must not start the next one.
        monitor = ProjectChangeMonitor(root: root, shouldInclude: { !$0.contains("/.dde/") && !$0.contains("/.git/") }, changed: { [weak self] in
            Task { @MainActor in self?.scheduleCheck() }
        })
    }

    func stopMonitor() {
        monitor = nil
        tasks.cancel(key: Self.watchKey)
    }

    /// The one look at the changed files that is waiting or running; a new one replaces it, and closing the tab ends it.
    func watch(_ look: @escaping @MainActor () async -> Void) {
        tasks.store(Task { await look() }, for: Self.watchKey)
    }
}
