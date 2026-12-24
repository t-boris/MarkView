import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The semantic pass the person starts (REQ-005).
extension AuditHost {
    // MARK: Semantic pass (REQ-005)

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

    /// The project's assistant and model, which a pass and the run that proposes layers use.
    var passAssistant: CLICompletion.Assistant { CLICompletion.Assistant.project(project.aiProject ?? root) }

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

    func beginPass(root: URL) {
        guard !isBusy, let plan = passPlan, !plan.slices.isEmpty, let subject = passSubject() else { return }
        let run = subject.run, change = subject.change
        let session = AuditSemanticPass.Session(root: root, assistant: passAssistant, database: project.database)
        pass = Pass(slices: plan.slices, assistant: plan.assistant)
        findingsProblem = nil
        tasks.store(Task { [weak self] in
            let started = Date()
            var found: [AuditFinding] = []
            var dropped = 0
            do {
                _ = try await SideBySide.map(plan.slices, limit: CLICompletion.sideBySide, work: { slice in
                    await AuditSemanticPass.read(slice, run: run, session: session, change: change)
                }, done: { index, outcome in
                    found += outcome.findings
                    dropped += outcome.dropped
                    self?.pass?.slices[index].state = outcome.state
                    self?.pass?.slices[index].problem = outcome.problem
                    self?.pass?.slices[index].assumptions = outcome.assumptions.isEmpty ? nil : outcome.assumptions
                })
            } catch {
                // Only cancellation: it is thrown after the slices that were being read have returned; what they found is kept.
                AppLog.store.info("Audit pass cancelled; the slices already read are kept")
            }
            guard let self, self.root?.standardizedFileURL == root.standardizedFileURL, let pass = self.pass else { return }
            self.finishPass(pass, found: found, dropped: dropped, commit: run.commit, seconds: Date().timeIntervalSince(started))
        }, for: Self.passKey)
    }

    /// What a pass reads: the measured project, or the changed files with what was read of the change.
    private func passSubject() -> (run: AuditRun, change: AuditSemanticPass.Change?)? {
        switch mode {
        case .project:
            return run.map { ($0, nil) }
        case .change:
            guard let change, let audited = changeRead else { return nil }
            let read = AuditSemanticPass.Change(title: change.title, baseName: change.baseName, texts: audited.texts,
                                                ranges: Dictionary(uniqueKeysWithValues: change.ranges.keys.map { ($0, change.changedRanges(of: $0)) }),
                                                folderIsHead: audited.folderIsHead)
            return (change.after, read)
        }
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
}
