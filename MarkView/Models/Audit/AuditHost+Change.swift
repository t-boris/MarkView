import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The audit of a change: this checkout, a pull request or a branch (REQ-010).
extension AuditHost {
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
            guard let self, self.isCurrent(root, change: source) else { return }
            self.stage = nil
            switch outcome {
            case .failure(let failure):
                self.changeProblem = failure.message
            case .success(let audited):
                await self.judge(audited, source: source, root: root, started: started, thenPass: thenPass)
            }
        }, for: Self.runKey)
    }

    private func isCurrent(_ root: URL, change source: PRSource) -> Bool {
        isCurrent(root) && changeSource == source
    }

    /// Checks the dependency rule on the change that was read and measures the AI readiness of its files, then shows and
    /// saves it.
    private func judge(_ read: AuditChangeReader.Audited, source: PRSource, root: URL, started: Date, thenPass: Bool) async {
        stage = .layers
        let functionLength = readinessFunctionLength
        let audited = await Task.detached { () -> AuditChangeReader.Audited in
            var audited = read
            let project = await AuditChangeReader.project(root: root)
            audited.run.violations = AuditChangeReader.violations(of: audited, project: project, root: root)
            // The findings made from violations are judged against the changed files' violations, the ones made from
            // readiness reasons against the files as they are after the change.
            audited.run.after.layers = audited.run.violations.map { AuditLayerCheck(layers: [], violations: $0.map(\.violation)) }
            let readiness = AuditChange.readiness(project: project, inputs: audited.inputs, functionLength: functionLength)
            audited.run.readiness = readiness.files
            audited.run.after.readiness = readiness.after
            return audited
        }.value
        guard isCurrent(root, change: source) else { return }
        stage = nil
        finish(change: audited, source: source, root: root, seconds: Date().timeIntervalSince(started))
        if thenPass { beginPass(root: root) }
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
}
