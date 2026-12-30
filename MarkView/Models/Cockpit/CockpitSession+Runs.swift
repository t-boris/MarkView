import Foundation
import MarkViewCore

// MARK: - Saved runs and what they link to

extension CockpitSession {
    func loadRuns() {
        let root = self.root
        tasks.store(Task { [weak self] in
            do {
                let runs = try await Task.detached { try CockpitRunStore.loadAll(root: root) }.value
                let drafts = await Self.readDrafts(root)
                self?.adoptDrafts(drafts)
                let qaResults = await Self.readQAResults(root)
                guard !Task.isCancelled, let self else { return }
                self.adoptQAResults(qaResults)
                self.adoptSavedRuns(runs)
                self.chooseInitialScreen()
                self.deletedQARuns = await Self.deletedQARuns(of: runs, root: root)
            }
            catch { self?.error = "Saved cockpit runs could not be loaded: \(error.localizedDescription)" }
        }, for: "runs")
    }

    private nonisolated static func readDrafts(_ root: URL) async -> Result<[CockpitDraft], Error> {
        await Task.detached { Result { try CockpitDraftStore.loadAll(root: root) } }.value
    }

    private nonisolated static func readQAResults(_ root: URL) async -> Result<[CockpitLinkedResult], Error> {
        await Task.detached { Result { try CockpitResults.loadAll(root: root) } }.value
    }

    private func adoptDrafts(_ loaded: Result<[CockpitDraft], Error>) {
        switch loaded {
        // The draft on screen is the one being edited; the file may lag behind it by a save.
        case .success(let stored): drafts = stored.map { $0.slug == draft?.slug ? (draft ?? $0) : $0 }
        case .failure(let failure): error = "Some Cockpit drafts could not be loaded: \(failure.localizedDescription)"
        }
    }

    private func adoptQAResults(_ loaded: Result<[CockpitLinkedResult], Error>) {
        switch loaded {
        case .success(let results): savedQAResults = results
        case .failure(let failure): error = "Some QA evidence could not be loaded: \(failure.localizedDescription)"
        }
    }

    private func adoptSavedRuns(_ runs: [CockpitRun]) {
        noteResults(of: runs)
        let activeID = execution?.isActive == true ? execution?.runID : nil
        savedRuns = runs.filter { $0.id != activeID }
            .sorted { ($0.lastKnownActivity ?? .distantPast) > ($1.lastKnownActivity ?? .distantPast) }
    }

    /// Coming back to the Cockpit: a run that is going or waiting for the person comes first, not an empty plan form.
    private func chooseInitialScreen() {
        guard !choseInitialScreen else { return }
        choseInitialScreen = true
        if execution != nil { screen = .live }
        else if screen == .plan, plan == nil, let waiting = savedRuns.first(where: { $0.status == .paused }) { screen = .saved(waiting.id) }
    }

    /// The QA runs the saved results name whose folder is gone.
    private static func deletedQARuns(of runs: [CockpitRun], root: URL) async -> Set<String> {
        let ids = Set(runs.flatMap { $0.results.compactMap(\.qaRunID) })
        return await Task.detached {
            Set(ids.filter { id in
                guard QARunRetention.runID(inBugKey: id + ":result") == id else { return true }
                return !FileManager.default.fileExists(atPath: QAStore.runFolder(root, runID: id).appendingPathComponent("run.json").path)
            })
        }.value
    }

    func prepareRecovery(_ run: CockpitRun, usePending: Bool = false) {
        // In a group any member may be the one that was interrupted.
        guard execution?.isActive != true, (run.status == .paused || run.status == .stopped), run.currentIndex != nil,
              run.currentMembers.contains(where: { run.steps[$0].status == .interrupted }) else { return }
        guard let selected = usePending ? run.pendingRevision?.plan : run.plan else { return }
        loadingRecovery = true
        let root = root
        tasks.store(Task { [weak self] in
            let listing = await Task.detached { QAStore.loadScenarios(root) }.value
            let saved: [SavedLogin]
            if selected.scenarios.isEmpty { saved = [] }
            else { saved = await Task.detached { BrowserPasswordStore.shared.all() }.value }
            guard !Task.isCancelled, let self else { return }
            self.qaScenarios = listing.scenarios
            self.qaLogins = Set(saved.map { QALoginReference(host: $0.host, username: $0.username) })
            self.qaTargets = (selected.qaReviews ?? []).reduce(into: [:]) { $0[$1.scenarioID] = $1.targetID }
            self.goal = selected.goal
            self.controls = selected.controls
            self.plan = selected
            self.feasibilityReport = nil
            self.recoveryRun = run
            self.planNeedsRecheck = false
            self.screen = .plan
            self.loadingRecovery = false
        }, for: "recovery")
    }

    func cancelRecovery() { recoveryRun = nil }

    /// A saved run this window changed on disk (its conversation with the supervisor): the list shows the saved record at once.
    func showSaved(_ run: CockpitRun) {
        guard let index = savedRuns.firstIndex(where: { $0.id == run.id }) else { return }
        savedRuns[index] = run
    }

    func openQAResult(scenarioID: String, runID: String) {
        guard let workspace else { return }
        workspace.showQATool()
        let qa = workspace.qa
        qa.reload()
        tasks.store(Task { [weak self, weak qa] in
            guard let qa else { return }
            for _ in 0..<100 {
                if qa.scenarios.contains(where: { $0.id == scenarioID }) { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            guard qa.scenarios.contains(where: { $0.id == scenarioID }) else { self?.error = "The linked QA scenario is no longer available."; return }
            qa.open(scenarioID)
            qa.archive.reload(scenarioID: scenarioID)
            for _ in 0..<100 {
                if qa.archive.runs.contains(where: { $0.id == runID }) { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            guard qa.archive.runs.contains(where: { $0.id == runID }) else { self?.error = "The linked QA run details were deleted or are unavailable."; return }
            qa.archive.open(runID)
        }, for: "open-qa-result")
    }

    func openBug(_ key: String) {
        guard let workspace else { return }
        if let bug = workspace.features.bugs.first(where: { $0.key == key }) { workspace.openFile(bug.url); return }
        workspace.features.reload()
        tasks.store(Task { [weak self, weak workspace] in
            for _ in 0..<100 {
                guard let workspace else { return }
                if let bug = workspace.features.bugs.first(where: { $0.key == key }) { workspace.openFile(bug.url); return }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            self?.error = "The linked bug is no longer available: \(key)"
        }, for: "open-bug")
    }

    func openBuildLog(_ path: String) {
        guard let workspace, !path.isEmpty else { return }
        let root = root
        tasks.store(Task { [weak self, weak workspace] in
            let candidate = await Task.detached { () -> URL? in
                let project = root.standardizedFileURL.resolvingSymlinksInPath()
                let candidate = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : project.appendingPathComponent(path)).standardizedFileURL.resolvingSymlinksInPath()
                guard ProjectPaths.containsStrictly(candidate, root: project), FileManager.default.fileExists(atPath: candidate.path) else { return nil }
                return candidate
            }.value
            guard let candidate else { self?.error = "The linked build log is unavailable inside this project."; return }
            workspace?.openFile(candidate)
        }, for: "open-build-log")
    }

    /// Stops the processes of a step that are still alive and records which of them remain (REQ-003).
    func stopDelegates(_ run: CockpitRun) {
        let recorded = run.managed?.delegates ?? []
        guard !recorded.isEmpty else { return }
        tasks.store(Task { [weak self] in
            let remaining = await CockpitDelegateWatch.stop(recorded)
            guard let self else { return }
            await self.recordRemainingDelegates(remaining, of: run)
            if !remaining.isEmpty { self.error = "Still running: " + remaining.map { "\($0.command) (process \($0.pid))" }.joined(separator: ", ") }
        }, for: "stop-delegates")
    }

    /// Records the processes left in the running execution, or in the saved record when nothing runs the run.
    private func recordRemainingDelegates(_ remaining: [CockpitProcessRecord], of run: CockpitRun) async {
        let event = remaining.isEmpty ? "Every process of the step has stopped." : "\(remaining.count) process(es) could not be stopped."
        if let execution, execution.runID == run.id {
            await execution.updateManaged({ $0.delegates = remaining }, event: event)
            return
        }
        let root = root
        do {
            try await Task.detached {
                var saved = try CockpitRunStore.load(run.id, root: root)
                saved.updateManaged({ $0.delegates = remaining }, event: event)
                try CockpitRunStore.save(saved, root: root)
            }.value
        } catch { self.error = "The run could not be updated: \(error.localizedDescription)" }
        loadRuns()
    }

    /// Ends a saved run that no longer runs anywhere, so the project can start another (REQ-001).
    func endRun(_ run: CockpitRun) {
        guard execution?.runID != run.id || execution?.isActive != true, run.isUnfinished else { return }
        let root = root
        tasks.store(Task { [weak self] in
            do {
                try await Task.detached {
                    var saved = try CockpitRunStore.load(run.id, root: root)
                    saved.end()
                    try CockpitRunStore.save(saved, root: root)
                }.value
                self?.startBlocker = nil
            } catch { self?.error = "The run could not be ended: \(error.localizedDescription)" }
            self?.loadRuns()
        }, for: "end-run")
    }
}
