import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Audit tool of a window (Project Audit, REQ-001): it measures the project when the person asks, keeps the last finished
/// run under `.dde/audit`, and holds what the tab is looking at (the period of the hotspots and the chosen modules).
/// Nothing runs by itself: opening the project or the tab only reads the saved run. The measurement runs off the main
/// actor; the host owns it in a `TaskBag`, so cancelling, switching the folder and closing the window end it.
/// It also holds the findings (REQ-005, REQ-006): the semantic pass the person starts, and what they decide for each finding.
@MainActor
final class AuditHost: ObservableObject {
    /// What a run is doing, for the progress line.
    enum Stage: Equatable {
        case listing
        case measuring(files: Int)
        case history
    }

    /// The last finished run of the open project, or nil when it was never audited.
    @Published private(set) var run: AuditRun?
    /// The stage of the run in progress, or nil when none is running.
    @Published private(set) var stage: Stage?
    /// Why the saved run cannot be shown or the last run did not finish.
    @Published private(set) var problem: String?
    /// The period the hotspots are ranked for; changing it re-ranks the saved run without measuring again (REQ-003).
    @Published var period: AuditPeriod = .sixMonths
    /// The modules the tab shows; empty is the whole project (REQ-010).
    @Published var scope: Set<String> = []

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

    /// The findings of the open project: the last pass's and the ones the person made from measured items.
    @Published private(set) var findings = AuditFindingsFile()
    /// The semantic pass in progress, or nil.
    @Published private(set) var pass: Pass?
    /// How many of the top hotspots a pass reads.
    @Published var fileLimit = AuditFindings.defaultFileCount
    /// What the last action on findings could not do.
    @Published private(set) var findingsProblem: String?

    private let project: any ProjectProviding
    private let features: FeatureStore
    private let assistants: any AssistantPrompting
    private let open: (URL) -> Void
    private let tasks = TaskBag()
    private var root: URL?
    private static let store = SchemaVersionedStore<AuditRun>()
    private static let findingsStore = SchemaVersionedStore<AuditFindingsFile>()
    private static let runKey = "run"
    private static let passKey = "pass"
    private static let recordKey = "record"
    /// The front-matter field of a bug or feature recorded from a finding: recording it again finds the record.
    nonisolated static let recordField = "audit_key"

    /// `open` shows a file of the project in the window.
    init(project: any ProjectProviding, features: FeatureStore, assistants: any AssistantPrompting, open: @escaping (URL) -> Void) {
        self.project = project
        self.features = features
        self.assistants = assistants
        self.open = open
    }

    static func runFile(_ root: URL) -> URL {
        ProjectPaths.auditFolder(root).appendingPathComponent("last-run.json")
    }

    static func findingsFile(_ root: URL) -> URL {
        ProjectPaths.auditFolder(root).appendingPathComponent("findings.json")
    }

    /// What opening the Audit tab does: the saved run of the folder is read.
    func prepare(_ root: URL) { setRoot(root) }

    /// The folder finished opening. A run measuring another folder is dropped.
    func projectOpened(_ root: URL) { setRoot(root) }

    /// The window lets go of its folder.
    func projectClosed() { setRoot(nil) }

    /// The window closes: nothing it started goes on.
    func close() { tasks.cancelAll() }

    private func setRoot(_ newRoot: URL?) {
        guard root?.standardizedFileURL != newRoot?.standardizedFileURL else { return }
        tasks.cancelAll()
        root = newRoot
        stage = nil
        scope = []
        run = nil
        problem = nil
        pass = nil
        findings = AuditFindingsFile()
        findingsProblem = nil
        guard let newRoot else { return }
        let loaded = Self.store.load(from: Self.runFile(newRoot))
        loaded.logProblem("AuditHost")
        run = loaded.value
        problem = loaded.problem
        let saved = Self.findingsStore.load(from: Self.findingsFile(newRoot))
        saved.logProblem("AuditHost")
        findings = saved.value ?? AuditFindingsFile()
        findingsProblem = saved.problem
    }

    /// Run audit: lists and measures the project, reads its history, and replaces the shown run when it is finished.
    func start() {
        guard stage == nil, pass == nil, let root else { return }
        stage = .listing
        problem = nil
        tasks.store(Task { [weak self] in
            let started = Date()
            let files = await AuditSource.readFiles(root: root)
            guard !Task.isCancelled else { return }
            self?.stage = .measuring(files: files.texts.count)
            let measured = await AuditSource.measure(files.texts)
            guard !Task.isCancelled else { return }
            self?.stage = .history
            let git = await AuditSource.readGit(root: root)
            guard !Task.isCancelled, let self, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
            // Whole seconds: the saved file keeps no fraction, and the run shown must equal the run read back.
            let finished = AuditRun(date: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)), commit: git.commit, uncommittedFiles: git.uncommittedFiles, history: git.history,
                                    files: measured.map(\.file), functions: measured.flatMap(\.functions),
                                    types: measured.flatMap(\.types), skipped: files.skipped)
            self.finish(finished, root: root, seconds: Date().timeIntervalSince(started))
        }, for: Self.runKey)
    }

    /// Cancel: the run stops and the previous result stays.
    func cancel() {
        tasks.cancel(key: Self.runKey)
        stage = nil
    }

    private func finish(_ finished: AuditRun, root: URL, seconds: TimeInterval) {
        stage = nil
        run = finished
        scope = scope.intersection(finished.modules)
        if !findings.findings.isEmpty {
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

    // MARK: What the tab shows

    /// The paths of the chosen scope in the shown run.
    var scopePaths: Set<String> { run?.paths(inModules: scope) ?? [] }

    /// Shows one module, or the whole project for nil.
    func show(module: String?) {
        scope = module.map { [$0] } ?? []
    }

    func toggle(module: String) {
        if scope.contains(module) { scope.remove(module) } else { scope.insert(module) }
    }

    // MARK: Semantic pass (REQ-005)

    /// The project's assistant and model, which a pass uses.
    private var passAssistant: CLICompletion.Assistant { CLICompletion.Assistant.project(project.aiProject ?? root) }

    /// What a pass started now would read: the top hotspots of the shown scope and period, in slices by module.
    var passPlan: PassPlan? {
        guard let run else { return nil }
        let files = AuditFindings.targets(run: run, period: period, paths: scopePaths, limit: fileLimit)
        let assistant = passAssistant
        return PassPlan(slices: AuditFindings.slices(files: files, modules: run.modules),
                        assistant: AIAssistantPreferences.summary(tool: assistant.tool, model: assistant.model ?? ""))
    }

    /// Starts the pass the person confirmed: every slice is read and its findings are checked, a few slices side by side.
    func startPass() {
        guard pass == nil, stage == nil, let root, let run, let plan = passPlan, !plan.slices.isEmpty else { return }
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
                await AuditSemanticPass.read(slice, run: run, root: root, assistant: assistant, database: database)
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
        guard let root else { return }
        do {
            try FileManager.default.createDirectory(at: ProjectPaths.auditFolder(root), withIntermediateDirectories: true)
            try Self.findingsStore.save(findings, to: Self.findingsFile(root))
        } catch {
            findingsProblem = "The findings are shown but could not be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Decisions (REQ-006)

    private func chosen(_ keys: Set<String>) -> [AuditFinding] { findings.ordered.filter { keys.contains($0.key) } }

    /// A function over a threshold becomes a finding; returns its key.
    @discardableResult
    func makeFinding(function: AuditFunction) -> String {
        let key = findings.add(AuditFindings.finding(for: function))
        saveFindings()
        return key
    }

    /// A hotspot becomes a finding; returns its key.
    @discardableResult
    func makeFinding(hotspot: AuditHotspot) -> String {
        let key = findings.add(AuditFindings.finding(for: hotspot, period: period))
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
            let known = await Self.recordedBugs(in: self.features.bugsFolder, keys: keys)
            guard !Task.isCancelled, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
            var existing: URL?
            for finding in self.chosen(keys) {
                do {
                    if let url = self.existingRecord(of: finding, known: known, root: root) {
                        existing = url
                    } else {
                        try self.createRecord(of: finding, as: kind, root: root)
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

    /// The record a finding already has: the one its decision names, a bug or a feature that carries its key.
    private func existingRecord(of finding: AuditFinding, known: [String: URL], root: URL) -> URL? {
        if case .recorded(_, _, let path) = finding.decision {
            let url = root.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let url = known[finding.key] {
            findings.decide([finding.key], .recorded(kind: .bug, id: features.bug(at: url)?.key ?? url.deletingPathExtension().lastPathComponent,
                                                     path: project.relativePath(of: url)))
            return url
        }
        if let feature = features.features.first(where: { $0.front.string(Self.recordField) == finding.key }) {
            findings.decide([finding.key], .recorded(kind: .feature, id: feature.slug, path: project.relativePath(of: feature.overviewURL)))
            return feature.overviewURL
        }
        return nil
    }

    private func createRecord(of finding: AuditFinding, as kind: AuditRecordKind, root: URL) throws {
        switch kind {
        case .bug:
            guard let status = features.bugStatus(role: .notStarted) else {
                throw BugReportWriter.Failure(message: "this project's bug workflow has no status with the role \"Not started\".")
            }
            var draft = BugReportDraft(title: finding.title, body: "## Finding\n\n\(finding.reportText)\n", status: status,
                                       severity: finding.severity.rawValue, reporter: features.defaultOwner,
                                       provenance: "Project Audit, \(finding.label)")
            draft.fields = [(key: Self.recordField, value: finding.key)]
            let bug = try features.createBug(draft)
            findings.decide([finding.key], .recorded(kind: .bug, id: bug.id, path: project.relativePath(of: bug.url)))
        case .feature:
            guard let slug = features.createFeature(title: finding.title, idea: finding.reportText), let feature = features.feature(slug) else {
                throw BugReportWriter.Failure(message: features.lastError ?? "the feature could not be created.")
            }
            features.updateFeature(slug) { front, _ in front.set(Self.recordField, finding.key) }
            findings.decide([finding.key], .recorded(kind: .feature, id: slug, path: project.relativePath(of: feature.overviewURL)))
        }
    }

    /// The bug reports that carry one of the keys, read off the main actor: the head of each report is enough.
    private nonisolated static func recordedBugs(in folder: URL?, keys: Set<String>) async -> [String: URL] {
        guard let folder, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [:] }
        var found: [String: URL] = [:]
        for name in names.sorted() where name.hasSuffix(".md") {
            let url = folder.appendingPathComponent(name)
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            let head = String(decoding: (try? handle.read(upToCount: 16_384)) ?? Data(), as: UTF8.self)
            try? handle.close()
            guard head.contains(recordField) else { continue }
            let key = FrontMatter.split(head).0.string(recordField)
            if keys.contains(key), found[key] == nil { found[key] = url }
        }
        return found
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
        guard let terminal = assistants.sendToAssistant(AuditSemanticPass.fixPrompt(chosen), submit: true, work: chosen.count > 1 ? .items : .parts) else {
            findingsProblem = "No assistant terminal could take the request. Nothing was sent."
            return
        }
        findingsProblem = nil
        findings.decide(keys, .sent(assistant: terminal.profile.title))
        saveFindings()
    }
}
