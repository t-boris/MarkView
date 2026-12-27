import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Automatic code analysis (REQ-002 of automatic-code-architecture)

extension ArchitectureStore {
    /// What the automatic code analysis of the project is doing (REQ-002 of
    /// automatic-code-architecture); the Code view shows it as one status line.
    enum AutomaticState: Equatable {
        case idle
        case scanning
        case analyzing(step: String)
        case done(Date)
        /// No CLI agent, or it is signed out (DEC-004).
        case unavailable(reason: String)
        /// The `xray.autoAnalyze` switch is off (DEC-001).
        case off
        /// The project exceeds the size cap (DEC-003); only the manual Refresh analyzes it.
        case tooLarge(files: Int)
        /// Nothing to analyze (for example no source files).
        case skipped(reason: String)
    }

    /// Analyze the project's code in the background, without the X-Ray tab: a local scan,
    /// then — when the source changed since the saved model — the code analysis, one run at a time. Project scope only: folder X-Rays stay
    /// manual. A start while a scan or analysis runs (the X-Ray tab restored first) is
    /// taken up when that run ends; `reset` (project close or switch) cancels the run, and
    /// a cancelled run commits nothing. With the `xray.autoAnalyze` switch off nothing runs
    /// and the state is `.off` (DEC-001); the size cap (DEC-003) and a missing or signed-out
    /// agent (DEC-004) end the run after the local scan, in `automaticState`. Either way the
    /// project is watched for changes from here on (`noteProjectChanged`), so a later switch
    /// or Refresh works without reopening. `force` is the Code view's Refresh (DEC-002): it
    /// runs now, with the switch off, above the size cap and inside the 15 min interval, and
    /// reads the model again even when the source did not change (cached answers make that free).
    func startAutomaticCodeAnalysis(root: URL, db: SemanticDatabase?, force: Bool = false) {
        guard projectRoot == nil else { return }
        automaticContext = (root, db)
        watchProjectChanges(root)
        guard AIAssistantPreferences.autoAnalyze || force else {
            automaticState = .off
            return
        }
        guard !busy else {
            // `endRun` of the active run arms the scheduler, whose decision is then to run.
            scheduler.requestRun()
            return
        }
        if rootPath == nil { rootPath = root.standardizedFileURL.path }
        guard rootPath == root.standardizedFileURL.path else { return }
        scheduler.lastChange = nil
        let token = beginRun()
        tasks.store(Task {
            defer { endRun(token) }
            await runAutomaticPipeline(root: root, db: db, force: force, token: token)
        }, for: "analysis")
    }

    /// Changes below the project root reach `noteProjectChanged` through an FSEvents
    /// stream (the file tree only reports its top level); one watcher per root.
    private func watchProjectChanges(_ root: URL) {
        if let watcher = changeWatcher {
            if watcher.root.standardizedFileURL == root.standardizedFileURL { return }
            watcher.stop()
        }
        let watcher = ProjectChangeWatcher(root: root) { [weak self] in self?.noteProjectChanged() }
        watcher.start()
        changeWatcher = watcher
    }

    /// The Code view's Refresh: the automatic pipeline, forced, for the project; a folder
    /// X-Ray (outside the pipeline) re-runs its manual code analysis.
    func refreshCode(root: URL, db: SemanticDatabase?) {
        guard !busy else { return }
        if projectRoot == nil {
            startAutomaticCodeAnalysis(root: root, db: db, force: true)
        } else {
            analyzeCode(root: root, db: db)
        }
    }

    /// The stages, chained explicitly inside one task so that cancellation reaches each.
    /// `token` is this run's: after `reset` every state write is skipped, so a cancelled
    /// run cannot overwrite the next workspace's state.
    private func runAutomaticPipeline(root: URL, db: SemanticDatabase?, force: Bool, token: Int) async {
        beginPipeline(stages: [
            ("scan", "Source scan"),
            ("names", "Part names"),
            ("system", "Applications and services"),
            ("code", "Code architecture"),
            ("functional", "Functional mapping"),
            ("deployment", "Deployment")
        ])
        show(.scanning, run: token)
        await showStoredSnapshot(db: db, run: token)
        guard isLive(token) else { return }
        guard let result = await performScan(root: root, db: db) else {
            show(.idle, run: token)
            return
        }
        guard isLive(token) else { return }
        outlineContents(root: root)
        scheduler.sourceFileCount = result.sourceFileCount
        // DEC-003: above the size cap the code is not analyzed automatically; the part names and the map of
        // applications are still read, for a project of any size.
        let capped = !force && AutoAnalysisScheduler.exceedsSizeCap(result.sourceFileCount)
        let finished = capped ? AutomaticState.tooLarge(files: result.sourceFileCount) : nil
        guard let code = Self.codeFiles(in: snapshot) else {
            show(.skipped(reason: "No source files to analyze"), run: token)
            return
        }
        let modelIsCurrent = modelIsCurrent(for: code.modules)
        let interpretationCurrent = snapshot?.interpretation?.signature == sourceIndex?.id
        let deploymentCurrent = snapshot.map { deploymentMapIsCurrent(in: $0) } ?? true
        let systemInput = await systemMapInput(root: root)
        guard isLive(token) else { return }
        let systemCurrent = systemMapIsCurrent(systemInput)
        let partsNamed = await LivingNaming.pending(root: root).parts.isEmpty
        guard isLive(token) else { return }
        let codeCurrent = capped || (modelIsCurrent && interpretationCurrent && deploymentCurrent)
        if !force, partsNamed, systemCurrent, codeCurrent, let snapshot {
            show(finished ?? .done(snapshot.codeModel?.analyzedAt ?? Date()), run: token)
            return
        }
        if partsNamed { markStage("names", status: .skipped) }
        if capped || (modelIsCurrent && !force) { markStage("code", status: .skipped) }
        if capped || (interpretationCurrent && !force) { markStage("functional", status: .skipped) }
        if capped || deploymentCurrent { markStage("deployment", status: .skipped) }
        if systemCurrent && !force { markStage("system", status: .skipped) }

        // DEC-004: no agent or signed out — local layers only, one quiet status line.
        show(.analyzing(step: "Checking the assistant"), run: token)
        progress?.title = "Checking the assistant"
        progress?.current = "Verifying assistant availability"
        let problem = await assistantProblem()
        guard isLive(token) else { return }
        if let problem {
            show(.unavailable(reason: problem), run: token)
            return
        }
        // Names are a few short questions and every view shows them, so they do not wait for the longer stages.
        if !partsNamed {
            await nameParts(root: root, token: token)
            guard isLive(token) else { return }
        }
        let mapsSystem = !systemCurrent || force
        if mapsSystem { beginSystemStage(run: token) }
        if let finished {
            if mapsSystem { await readSystem(systemInput, root: root, db: db, token: token) }
            show(finished, run: token)
            return
        }
        // The code is read while the applications are: neither waits for the other's answers.
        if mapsSystem { stageAlongside = "system" }
        async let mapped: Void = readSystem(mapsSystem ? systemInput : nil, root: root, db: db, token: token)
        let outcome = await analyzeAndTrace(root: root, db: db, readCode: !modelIsCurrent || force, token: token)
        if isLive(token) { leadWithStage("system", title: Self.systemStageTitle) }
        await mapped
        show(outcome, run: token)
    }

    private static let systemStageTitle = "Mapping applications and services"

    private func nameParts(root: URL, token: Int) async {
        show(.analyzing(step: "Naming the parts"), run: token)
        advanceStage("names", title: "Naming the parts", usesAssistant: true, detail: "Reading what each part holds")
        let changed = await LivingNaming.name(root: root)
        guard isLive(token) else { return }
        markStage("names", status: .completed)
        guard changed else { return }
        // A large index takes seconds to read back, so it is read off the main thread.
        let named = await Task.detached(priority: .userInitiated) {
            try? SourceCodeIndex.stored(root: root, scope: "xray")
        }.value
        guard isLive(token), let named else { return }
        sourceIndex = named
        revision += 1
    }

    /// The map of applications comes before the code: it is what the person looks at first, and a failure elsewhere must not lose it.
    private func beginSystemStage(run token: Int) {
        scheduler.lastAIRun = Date()
        show(.analyzing(step: Self.systemStageTitle), run: token)
        advanceStage("system", title: Self.systemStageTitle, usesAssistant: true, detail: "Reading build declarations")
    }

    /// Nothing to do without an `input`: the stored map is current.
    private func readSystem(_ input: SystemMapInput?, root: URL, db: SemanticDatabase?, token: Int) async {
        guard let input else { return }
        do {
            try await mapSystem(input: input, root: root, db: db, token: token)
        } catch is CancellationError {
            return
        } catch {
            guard isLive(token) else { return }
            self.error = [self.error, "System map incomplete. " + error.localizedDescription].compactMap { $0 }.joined(separator: " ")
        }
        guard isLive(token) else { return }
        markStage("system", status: .completed)
    }

    /// The saved architecture, read on the database's actor so the open does not block the UI.
    private func showStoredSnapshot(db: SemanticDatabase?, run token: Int) async {
        if systemRecord == nil, let root = automaticContext?.root {
            let stored = await Task.detached { Self.storedSystemMap(root) }.value
            if isLive(token), systemRecord == nil, stored != nil {
                systemRecord = stored
                revision += 1
            }
        }
        guard snapshot == nil else { return }
        let stored = await storedSnapshot(db: db)
        guard isLive(token), snapshot == nil, let stored else { return }
        snapshot = stored
        revision += 1
    }

    /// The run still owns the store: not reset and not cancelled.
    func isLive(_ token: Int) -> Bool {
        token == runToken && !Task.isCancelled
    }

    private func show(_ state: AutomaticState, run token: Int) {
        guard isLive(token) else { return }
        automaticState = state
    }

    private func modelIsCurrent(for modules: ArchView) -> Bool {
        let signature = Self.sourceSignature(of: modules)
        let model = snapshot?.codeModel
        return model?.projectionVersion == 1 && signature != nil && model?.signature == signature
    }

    /// Why the project's assistant cannot be used now; nil when it can.
    private func assistantProblem() async -> String? {
        let tool = AIAssistantPreferences.backend(project: project)
        let probe = await CLIToolLocator.probe(tool)
        if let problem = probe.error { return "\(tool.displayName) is not available: \(problem)" }
        return probe.loggedIn == false ? "\(tool.displayName) is signed out" : nil
    }

    /// The state the run ends in.
    private func analyzeAndTrace(root: URL, db: SemanticDatabase?, readCode: Bool, token: Int) async -> AutomaticState {
        scheduler.lastAIRun = Date()
        if readCode {
            show(.analyzing(step: "Reading the code architecture"), run: token)
            switch await performCodeAnalysis(root: root, db: db) {
            case .analyzed: markStage("code", status: .completed)
            case .cancelled: return .idle
            case .failed: break
            }
        } else {
            markStage("code", status: .skipped)
        }
        guard isLive(token) else { return .idle }
        show(.analyzing(step: "Mapping capabilities"), run: token)
        advanceStage("functional", title: "Mapping capabilities", usesAssistant: true, detail: "Preparing source evidence")
        do {
            try await interpretArchitecture(root: root, db: db)
            markStage("functional", status: .completed)
        } catch {
            guard isLive(token) else { return .idle }
            self.error = "Functional analysis incomplete. Preserved previous results. " + error.localizedDescription
            return .idle
        }
        guard isLive(token) else { return .idle }
        if let current = snapshot, let modules = current.view("modules"), !deploymentMapIsCurrent(in: current) {
            show(.analyzing(step: "Mapping deployment"), run: token)
            advanceStage("deployment", title: "Mapping deployment", usesAssistant: true, detail: "Preparing deployment digest")
            let index = sourceIndex
            let plan = await Task.detached(priority: .utility) {
                XRayDigest.plan(root: root, modules: modules, indexed: index)
            }.value
            guard isLive(token) else { return .idle }
            do {
                progress?.current = "Analyzing deployment structure"
                let view = try await mapDeployment(in: current, plan: plan, root: root, db: db, slots: SideBySide.Slots(limit: 1))
                guard isLive(token) else { return .idle }
                commitEnrichment(deployment: view, db: db)
                markStage("deployment", status: .completed)
            } catch {
                guard isLive(token) else { return .idle }
                self.error = "Deployment analysis incomplete. " + error.localizedDescription
            }
        } else {
            markStage("deployment", status: .skipped)
        }
        return .done(Date())
    }

    /// The project's files changed (file-tree reload): refresh after the quiet period,
    /// locally or with the assistant as `AutoAnalysisScheduler` decides (DEC-003).
    /// Ignored for a project the automatic analysis never started for.
    func noteProjectChanged() {
        guard automaticContext != nil else { return }
        scheduler.lastChange = Date()
        armAutomaticRefresh()
    }

    /// Act on the scheduler's decision now, or sleep until it can decide.
    func armAutomaticRefresh() {
        tasks.cancel(key: "refresh")
        guard let context = automaticContext else { return }
        scheduler.enabled = AIAssistantPreferences.autoAnalyze
        scheduler.runActive = busy
        switch scheduler.decision(at: Date()) {
        case .nothing, .waitForRun:
            // The switch, the size cap or no change: nothing; a run's end arms again.
            return
        case .wait(let until):
            sleepUntil(until)
        case .rescan(let aiAllowedAt):
            // Local only; the change stays recorded so the AI run follows when allowed.
            scheduler.lastRescan = Date()
            scan(root: context.root, db: context.db)
            sleepUntil(aiAllowedAt)
        case .analyze:
            startAutomaticCodeAnalysis(root: context.root, db: context.db)
        }
    }

    private func sleepUntil(_ date: Date) {
        let seconds = max(0, date.timeIntervalSinceNow)
        tasks.store(Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.armAutomaticRefresh()
        }, for: "refresh")
    }
}
