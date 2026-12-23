import AppKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Audit tool of a window (Project Audit, REQ-001): it checks the project against the rule catalogue when the person
/// asks, keeps the last finished check under `.dde/audit`, and, while the person has Watch continuously on, checks the
/// files that change and keeps a feed of what appeared, got worse or was fixed (REQ-012). Opening the project or the
/// tab only reads what was saved. Every check runs off the main actor; the host owns it in a `TaskBag`, so cancelling,
/// switching the folder and closing the window end it. It also holds the plan made from the problems (REQ-015).
/// It also holds the findings (REQ-005, REQ-006): the semantic pass the person starts, and what they decide for each finding.
@MainActor
final class AuditHost: ObservableObject {
    /// What a run is doing, for the progress line.
    enum Stage: Equatable {
        case listing
        case measuring(files: Int)
        case history
        case layers
        /// Working out the project's components.
        case components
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
    @Published private(set) var run: AuditRun?
    /// The stage of the run in progress, or nil when none is running.
    @Published private(set) var stage: Stage?
    /// Why the saved run cannot be shown or the last run did not finish.
    @Published private(set) var problem: String?
    /// The rules the person turned off, their own limits, and what they chose to ignore (REQ-011).
    @Published private(set) var settings = AuditRuleSettings()
    /// The ordered work chosen from the problems (REQ-015).
    @Published private(set) var plan = AuditPlan()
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
    @Published private(set) var mode: Mode = .project
    /// The changes the person can choose from: this checkout, pull requests, branches.
    @Published private(set) var changeSources: [PRSource] = []
    @Published private(set) var listingChanges = false
    /// The change the tab shows, and its last finished audit.
    @Published private(set) var changeSource: PRSource?
    @Published private(set) var change: AuditChangeRun?
    /// Why the chosen change could not be read, or its saved audit cannot be shown.
    @Published private(set) var changeProblem: String?
    /// The repository whose pull requests are listed: the one the window's GitHub integration works with, asked when a list is read.
    private let gitHubRepo: () -> GitHubRepo?
    /// What the last audit of the change read in this session: the semantic pass reads the same text.
    private var changeRead: AuditChangeReader.Audited?

    /// A semantic pass in progress.
    struct Pass: Equatable {
        var slices: [AuditSlice]
        let assistant: String
        var cancelling = false

        var finished: Int { slices.filter { $0.state != .notRead }.count }
    }

    /// What a semantic pass would read, shown before the person starts it.
    struct PassPlan: Equatable {
        let slices: [AuditSlice]
        let assistant: String

        var files: Int { slices.reduce(0) { $0 + $1.files.count } }
    }

    /// The findings of what the tab shows (the project, or the chosen change): the last pass's and the ones the person made
    /// from measured items. Each change keeps its own.
    @Published private(set) var findings = AuditFindingsFile()
    /// The semantic pass in progress, or nil.
    @Published private(set) var pass: Pass?
    /// How many of the top hotspots a pass reads.
    @Published var fileLimit = AuditFindings.defaultFileCount
    /// What the last action on findings could not do.
    @Published private(set) var findingsProblem: String?
    /// The external tools the person turned on for this project (REQ-008); none by default.
    @Published private(set) var toolsOn: Set<AuditTool> = []
    /// Which of the tools are on this Mac; nil until the Tools section looked.
    @Published private(set) var toolsInstalled: [AuditTool: Bool]?
    /// Where the last report was written, or why it was not (REQ-007).
    @Published private(set) var reportNotice: String?

    private let project: any ProjectProviding
    private let features: FeatureStore
    private let assistants: any AssistantPrompting
    private let open: (URL) -> Void
    private let tasks = TaskBag()
    private(set) var root: URL?
    private static let store = SchemaVersionedStore<AuditRun>()
    private static let findingsStore = SchemaVersionedStore<AuditFindingsFile>()
    private static let changeStore = SchemaVersionedStore<AuditChangeRun>()
    private static let toolsStore = SchemaVersionedStore<AuditToolChoice>()
    private static let settingsStore = SchemaVersionedStore<AuditRuleSettings>()
    private static let planStore = SchemaVersionedStore<AuditPlan>()
    private static let feedStore = SchemaVersionedStore<AuditFeed>()
    private static let watchStore = SchemaVersionedStore<WatchChoice>()
    private static let watchKey = "watch"
    private static let planKey = "plan"

    /// Whether the person left the watch on for this project.
    struct WatchChoice: Codable, Equatable { var on: Bool }
    private static let sourcesKey = "sources"
    private static let runKey = "run"
    private static let passKey = "pass"
    private static let recordKey = "record"
    private static let toolsKey = "tools"

    /// `open` shows a file of the project in the window.
    init(project: any ProjectProviding, features: FeatureStore, assistants: any AssistantPrompting,
         gitHubRepo: @escaping () -> GitHubRepo?, open: @escaping (URL) -> Void) {
        self.project = project
        self.gitHubRepo = gitHubRepo
        self.features = features
        self.assistants = assistants
        self.open = open
    }

    static func runFile(_ root: URL) -> URL {
        ProjectPaths.auditFolder(root).appendingPathComponent("last-run.json")
    }

    /// The project's layers (REQ-004): one file in the project folder, read and edited by the person, committed with the code.
    static func rulesFile(_ root: URL) -> URL {
        root.appendingPathComponent(AuditRules.fileName)
    }

    static func toolsFile(_ root: URL) -> URL {
        ProjectPaths.auditFolder(root).appendingPathComponent("tools.json")
    }

    static func settingsFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("rule-settings.json") }
    static func planFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("plan.json") }
    static func feedFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("feed.json") }
    static func watchFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("watch.json") }

    static func findingsFile(_ root: URL) -> URL {
        ProjectPaths.auditFolder(root).appendingPathComponent("findings.json")
    }

    /// Where the audit of one change is kept: runs of different scopes are saved separately (REQ-010).
    static func changeFolder(_ root: URL, source: PRSource) -> URL {
        let name = source.id.map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "_" }.joined().prefix(40)
        return ProjectPaths.auditFolder(root).appendingPathComponent("changes/\(name)-\(ContentHash.of(source.id).prefix(8))", isDirectory: true)
    }

    /// The folder of what the tab shows, or nil in change mode before a change is chosen.
    private func shownFolder(_ root: URL) -> URL? {
        switch mode {
        case .project: return ProjectPaths.auditFolder(root)
        case .change: return changeSource.map { Self.changeFolder(root, source: $0) }
        }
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
        monitor = nil
        watching = false
        lastCheck = nil
        check = AuditCheckState()
        settings = AuditRuleSettings()
        plan = AuditPlan()
        feed = AuditFeed()
        components = AuditComponents.Index([])
        planNotice = nil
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
        reportNotice = nil
        guard let newRoot else { return }
        toolsOn = Set(Self.toolsStore.load(from: Self.toolsFile(newRoot)).value?.on ?? [])
        let loaded = Self.store.load(from: Self.runFile(newRoot))
        loaded.logProblem("AuditHost")
        run = loaded.value
        problem = loaded.problem
        lastCheck = run?.date
        components = AuditComponents.Index(run?.components ?? [])
        settings = Self.settingsStore.load(from: Self.settingsFile(newRoot)).value ?? AuditRuleSettings()
        plan = Self.planStore.load(from: Self.planFile(newRoot)).value ?? AuditPlan()
        feed = Self.feedStore.load(from: Self.feedFile(newRoot)).value ?? AuditFeed()
        loadFindings(newRoot)
        if Self.watchStore.load(from: Self.watchFile(newRoot)).value?.on == true { setWatching(true) }
    }

    /// Reads the findings of what the tab shows.
    private func loadFindings(_ root: URL) {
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
            let files = await AuditSource.readFiles(root: root)
            guard !Task.isCancelled else { return }
            self?.stage = .measuring(files: files.texts.count)
            let texts = files.texts
            // The components need the whole model of the project; they are worked out beside the measurement.
            let grouping = Task.detached(priority: .utility) { AuditComponents.infer(texts: texts) }
            var state = AuditCheckState()
            await AuditCheck.update(&state, texts: texts, settings: settings)
            guard !Task.isCancelled else { grouping.cancel(); return }
            self?.stage = .history
            let git = await AuditSource.readGit(root: root)
            guard !Task.isCancelled, let self, self.root?.standardizedFileURL == root.standardizedFileURL else { grouping.cancel(); return }
            // Whole seconds: the saved file keeps no fraction, and the run shown must equal the run read back.
            let measuredRun = AuditRun(date: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)), commit: git.commit, uncommittedFiles: git.uncommittedFiles, history: git.history,
                                       files: state.files, functions: [], types: [], skipped: files.skipped)
            self.stage = .components
            let components = await grouping.value
            guard !Task.isCancelled, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
            self.stage = .layers
            let rulesFile = Self.rulesFile(root)
            let checked = state
            var finished = await Task.detached { () -> AuditRun in
                var run = measuredRun
                run.components = components
                AuditCheck.apply(checked, to: &run, rulesFile: try? Data(contentsOf: rulesFile), settings: settings)
                return run
            }.value
            guard !Task.isCancelled, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
            // The tools the person turned on, one after another; each result says how its run ended.
            let languages = finished.languages(of: Set(finished.files.map(\.path))).map(\.language)
            let tools = AuditTool.allCases.filter { self.toolsOn.contains($0) && !$0.applies(to: languages).isEmpty }
            if !self.toolsOn.isEmpty { finished.tools = [] }
            for tool in tools {
                self.stage = .tool(tool.title)
                let result = await AuditToolRunner.run(tool, root: root)
                guard !Task.isCancelled, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
                finished.tools?.append(result)
            }
            self.check = state
            self.finish(finished, root: root, seconds: Date().timeIntervalSince(started))
            // Files saved during the check are looked at now.
            self.scheduleCheck(after: 0)
        }, for: Self.runKey)
    }

    /// A limit changed: the files of the last check are scanned again with it. Nothing is listed or measured again, and
    /// the feed says nothing, because the code did not change. A window that has not looked at the files yet checks everything.
    func applyLimits() {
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
            await AuditCheck.update(&state, texts: kept.texts, settings: settings)
            guard !Task.isCancelled else { return }
            let rulesFile = Self.rulesFile(root)
            let checked = state
            let updated = await Task.detached { () -> AuditRun in
                var run = current
                AuditCheck.apply(checked, to: &run, rulesFile: try? Data(contentsOf: rulesFile), settings: settings)
                return run
            }.value
            guard !Task.isCancelled, let self, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
            self.stage = nil
            self.check = checked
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
        do {
            try FileManager.default.createDirectory(at: ProjectPaths.auditFolder(root), withIntermediateDirectories: true)
            try Self.store.save(finished, to: Self.runFile(root))
            problem = nil
        } catch {
            problem = "The run is shown but could not be saved: \(error.localizedDescription)"
        }
        // Counts and the duration only; no path and no file content (REQ-009).
        AppLog.store.info("Audit run: \(finished.files.count) files, \(finished.functions.count) functions, \(Int(seconds * 1000)) ms")
    }

    // MARK: Report (REQ-007)

    /// Export report: asks where to write it, starting in the project folder.
    func exportReport() {
        guard let root, let run else { return }
        let panel = NSSavePanel()
        panel.directoryURL = root
        panel.nameFieldStringValue = AuditReport.fileName(for: run.date)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeReport(to: url)
    }

    /// Writes the shown run as one Markdown report to the path the person confirmed.
    func writeReport(to url: URL) {
        guard let root, let run else { return }
        let text = AuditReport.markdown(project: root.lastPathComponent, run: run, findings: findings, period: Self.period)
        do {
            try AtomicFile.write(text, to: url)
            reportNotice = "Report saved: \(project.relativePath(of: url))"
        } catch {
            reportNotice = "The report could not be written: \(error.localizedDescription)"
        }
    }

    // MARK: External tools (REQ-008)

    /// Looks which of the tools are on this Mac. Nothing is run and nothing is installed.
    func lookForTools() {
        guard let root else { return }
        tasks.store(Task { [weak self] in
            let found = await Task.detached {
                Dictionary(uniqueKeysWithValues: AuditTool.allCases.map { ($0, AuditToolRunner.executable(of: $0, root: root) != nil) })
            }.value
            guard !Task.isCancelled, let self, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
            self.toolsInstalled = found
        }, for: Self.toolsKey)
    }

    /// Turns a tool on or off for this project. It runs with the next audit.
    func set(_ tool: AuditTool, on: Bool) {
        guard let root, on != toolsOn.contains(tool) else { return }
        if on { toolsOn.insert(tool) } else { toolsOn.remove(tool) }
        do {
            try FileManager.default.createDirectory(at: ProjectPaths.auditFolder(root), withIntermediateDirectories: true)
            try Self.toolsStore.save(AuditToolChoice(on: AuditTool.allCases.filter(toolsOn.contains)), to: Self.toolsFile(root))
        } catch {
            problem = "The choice of tools could not be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Layers (REQ-004)

    /// Accept and check: the proposed layers become the project's rules file and the audit runs again with them.
    /// A rules file that already exists is never replaced.
    func acceptProposal() {
        guard writeProposal() else { return }
        start()
    }

    /// Edit the file: the rules file opens in the window. Without one, the proposal is saved first, so that there is
    /// something to edit; the next run checks what the file says then.
    func editRules() {
        guard let root, writeProposal() else { return }
        open(Self.rulesFile(root))
    }

    private func writeProposal() -> Bool {
        guard !isBusy, let root else { return false }
        let file = Self.rulesFile(root)
        if FileManager.default.fileExists(atPath: file.path) { return true }
        guard let proposal = run?.proposal else { return false }
        do {
            try AtomicFile.write(Data(proposal.text().utf8), to: file)
            return true
        } catch {
            problem = "\(AuditRules.fileName) could not be written: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: A change (REQ-010)

    /// Switches between the project and a change. Showing changes lists them: this checkout, pull requests, branches.
    func show(mode new: Mode) {
        guard new != mode, !isBusy, let root else { return }
        mode = new
        loadFindings(root)
        if new == .change { listChanges() }
    }

    /// Reads the list of changes again.
    func listChanges() {
        guard let root else { return }
        listingChanges = true
        let repo = gitHubRepo()
        // `gh` runs only while the opt-in GitHub integration is on; the switch is read here, on the main actor.
        let gitHub = GitHubSettings.enabled
        tasks.store(Task { [weak self] in
            let sources = await Task.detached { AuditChangeReader.sources(root: root, repo: repo, gitHub: gitHub) }.value
            guard !Task.isCancelled, let self, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
            self.changeSources = sources
            self.listingChanges = false
            // Before a commit: the scope opens on the working copy (the branch's commits and what is not committed yet).
            if self.changeSource == nil, self.mode == .change, !self.isBusy, let local = sources.first(where: { $0.id == "local" }) {
                self.choose(change: local)
            }
        }, for: Self.sourcesKey)
    }

    /// Shows a change: its last audit and its findings, when it was audited before. Nothing is read from git until Audit change.
    func choose(change source: PRSource) {
        guard !isBusy, mode == .change, let root else { return }
        changeSource = source
        changeRead = nil
        let loaded = Self.changeStore.load(from: Self.changeFolder(root, source: source).appendingPathComponent("run.json"))
        loaded.logProblem("AuditHost")
        change = loaded.value
        changeProblem = loaded.problem
        loadFindings(root)
    }

    /// Audit change: reads both sides of the chosen change through git and measures them. `thenPass` goes on to the
    /// semantic pass, which reads the text this audit read.
    func startChange(thenPass: Bool = false) {
        guard !isBusy, mode == .change, let root, let source = changeSource else { return }
        stage = .change
        changeProblem = nil
        let repo = gitHubRepo()
        let gitHub = GitHubSettings.enabled
        tasks.store(Task { [weak self] in
            let started = Date()
            // Whole seconds: the saved file keeps no fraction, and the run shown must equal the run read back.
            let now = Date(timeIntervalSince1970: started.timeIntervalSince1970.rounded(.down))
            let outcome = await Task.detached { AuditChangeReader.audit(source, root: root, repo: repo, gitHub: gitHub, now: now) }.value
            guard !Task.isCancelled, let self, self.root?.standardizedFileURL == root.standardizedFileURL, self.changeSource == source else { return }
            self.stage = nil
            switch outcome {
            case .failure(let failure):
                self.changeProblem = failure.message
            case .success(var audited):
                self.stage = .layers
                audited.run.violations = await AuditChangeReader.violations(of: audited, root: root)
                // The findings made from violations are judged against the changed files' violations.
                audited.run.after.layers = audited.run.violations.map { AuditLayerCheck(layers: [], violations: $0.map(\.violation)) }
                guard !Task.isCancelled, self.root?.standardizedFileURL == root.standardizedFileURL, self.changeSource == source else { return }
                self.stage = nil
                self.finish(change: audited, source: source, root: root, seconds: Date().timeIntervalSince(started))
                if thenPass { self.beginPass(root: root) }
            }
        }, for: Self.runKey)
    }

    private func finish(change audited: AuditChangeReader.Audited, source: PRSource, root: URL, seconds: TimeInterval) {
        change = audited.run
        changeRead = audited
        if !findings.findings.isEmpty {
            findings.refreshMeasured(run: audited.run.after)
            saveFindings()
        }
        do {
            let folder = Self.changeFolder(root, source: source)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Self.changeStore.save(audited.run, to: folder.appendingPathComponent("run.json"))
        } catch {
            changeProblem = "The audit of the change is shown but could not be saved: \(error.localizedDescription)"
        }
        // Counts and the duration only (REQ-009).
        AppLog.store.info("Audit change: \(audited.run.files.count) files, \(audited.run.functions.count) functions, \(Int(seconds * 1000)) ms")
    }

    // MARK: Semantic pass (REQ-005)

    /// The project's assistant and model, which a pass uses.
    private var passAssistant: CLICompletion.Assistant { CLICompletion.Assistant.project(project.aiProject ?? root) }

    /// What a pass started now would read: the files that are complex and change most, or the most complex files of the
    /// shown change, in slices by module.
    var passPlan: PassPlan? {
        let slices: [AuditSlice]
        switch mode {
        case .project:
            guard let run else { return nil }
            slices = AuditFindings.slices(files: AuditFindings.targets(run: run, period: Self.period, paths: Set(run.files.map(\.path)), limit: fileLimit),
                                          modules: run.modules)
        case .change:
            guard let change else { return nil }
            slices = AuditFindings.slices(files: change.targets(limit: fileLimit), modules: change.after.modules)
        }
        let assistant = passAssistant
        return PassPlan(slices: slices, assistant: AIAssistantPreferences.summary(tool: assistant.tool, model: assistant.model ?? ""))
    }

    /// Starts the pass the person confirmed: every slice is read and its findings are checked, a few slices side by side.
    /// A change is read again first, so the pass reads what is there now.
    func startPass() {
        guard !isBusy, let root else { return }
        if mode == .change { startChange(thenPass: true) } else { beginPass(root: root) }
    }

    private func beginPass(root: URL) {
        guard !isBusy, let plan = passPlan, !plan.slices.isEmpty else { return }
        let run: AuditRun
        var read: AuditSemanticPass.Change?
        switch mode {
        case .project:
            guard let measured = self.run else { return }
            run = measured
        case .change:
            guard let change, let audited = changeRead else { return }
            run = change.after
            read = AuditSemanticPass.Change(title: change.title, baseName: change.baseName, texts: audited.texts,
                                            ranges: Dictionary(uniqueKeysWithValues: change.ranges.keys.map { ($0, change.changedRanges(of: $0)) }),
                                            folderIsHead: audited.folderIsHead)
        }
        let change = read
        let assistant = passAssistant
        let database = project.database
        pass = Pass(slices: plan.slices, assistant: plan.assistant)
        findingsProblem = nil
        tasks.store(Task { [weak self] in
            let started = Date()
            var found: [AuditFinding] = []
            var dropped = 0
            // A cancelled pass throws here after the slices that were being read have returned; what they found is kept.
            _ = try? await SideBySide.map(plan.slices, limit: CLICompletion.sideBySide, work: { slice in
                await AuditSemanticPass.read(slice, run: run, root: root, assistant: assistant, database: database, change: change)
            }, done: { index, outcome in
                found += outcome.findings
                dropped += outcome.dropped
                self?.pass?.slices[index].state = outcome.state
                self?.pass?.slices[index].problem = outcome.problem
            })
            guard let self, self.root?.standardizedFileURL == root.standardizedFileURL, let pass = self.pass else { return }
            self.finishPass(pass, found: found, dropped: dropped, commit: run.commit, seconds: Date().timeIntervalSince(started))
        }, for: Self.passKey)
    }

    /// Cancel: the slices being read end, what finished is kept, and the others stay not read.
    func cancelPass() {
        guard pass != nil else { return }
        pass?.cancelling = true
        tasks.cancel(key: Self.passKey)
    }

    private func finishPass(_ pass: Pass, found: [AuditFinding], dropped: Int, commit: String?, seconds: TimeInterval) {
        self.pass = nil
        let read = pass.slices.filter { $0.state == .read }
        findings.take(found, readFiles: Set(read.flatMap(\.files)))
        findings.date = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        findings.commit = commit
        findings.assistant = pass.assistant
        findings.slices = pass.slices
        findings.dropped = dropped
        saveFindings()
        // Counts and the duration only (REQ-009).
        AppLog.store.info("Audit pass: \(read.count) of \(pass.slices.count) slices read, \(found.count) findings, \(dropped) dropped, \(Int(seconds)) s")
    }

    private func saveFindings() {
        guard let root, let folder = shownFolder(root) else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Self.findingsStore.save(findings, to: folder.appendingPathComponent("findings.json"))
        } catch {
            findingsProblem = "The findings are shown but could not be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Decisions (REQ-006)

    private func chosen(_ keys: Set<String>) -> [AuditFinding] { findings.ordered.filter { keys.contains($0.key) } }

    /// A function of a change that is over a limit becomes a finding; returns its key.
    @discardableResult
    func makeFinding(function: AuditFunction) -> String {
        let key = findings.add(AuditFindings.finding(for: function))
        saveFindings()
        return key
    }

    /// A violation of the dependency rule in a change becomes a finding; returns its key.
    @discardableResult
    func makeFinding(violation: AuditViolation) -> String {
        let key = findings.add(AuditFindings.finding(for: violation))
        saveFindings()
        return key
    }

    /// Keep in the report, or back to undecided.
    func keep(_ keys: Set<String>, kept: Bool = true) {
        findingsProblem = nil
        findings.decide(keys, kept ? .kept : .undecided)
        saveFindings()
    }

    /// Record as a bug or a feature of the project. A finding that has a record is not recorded again: a single one opens it.
    func record(_ keys: Set<String>, as kind: AuditRecordKind) {
        guard let root, !keys.isEmpty else { return }
        findingsProblem = nil
        tasks.store(Task { [weak self] in
            guard let self else { return }
            let recorder = AuditRecorder(features: self.features, project: self.project)
            let known = await AuditRecorder.recordedBugs(in: self.features.bugsFolder, keys: keys)
            guard !Task.isCancelled, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
            var existing: URL?
            for finding in self.chosen(keys) {
                do {
                    if let record = recorder.existing(of: finding, known: known, root: root) {
                        existing = record.url
                        self.findings.decide([finding.key], record.decision)
                    } else {
                        self.findings.decide([finding.key], try recorder.create(finding, as: kind))
                    }
                } catch {
                    self.findingsProblem = "\(finding.label) was not recorded: \(error.localizedDescription)"
                    break
                }
            }
            self.saveFindings()
            if keys.count == 1, let existing { self.open(existing) }
        }, for: Self.recordKey)
    }

    /// Opens the bug or feature a finding was recorded as.
    func openRecord(of finding: AuditFinding) {
        guard let root, case .recorded(_, _, let path) = finding.decision else { return }
        open(root.appendingPathComponent(path))
    }

    /// Sends the findings to an assistant terminal of the window to fix. Nothing is sent while that assistant is working.
    func fix(_ keys: Set<String>) {
        let chosen = chosen(keys)
        guard !chosen.isEmpty else { return }
        guard !assistants.assistantIsBusy else {
            findingsProblem = "The assistant is still working. Nothing was sent."
            return
        }
        // A change that is not the working copy: the assistant is told which revision the line numbers belong to.
        let revision = mode == .change && change?.head != nil ? change?.title : nil
        guard let terminal = assistants.sendToAssistant(AuditSemanticPass.fixPrompt(chosen, revision: revision), submit: true, work: chosen.count > 1 ? .items : .parts) else {
            findingsProblem = "No assistant terminal could take the request. Nothing was sent."
            return
        }
        findingsProblem = nil
        findings.decide(keys, .sent(assistant: terminal.profile.title))
        saveFindings()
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
        if !findings.findings.isEmpty {
            findings.refreshMeasured(run: updated)
            saveFindings()
        }
        save(updated, with: Self.store, to: Self.runFile(root), what: "The check")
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
