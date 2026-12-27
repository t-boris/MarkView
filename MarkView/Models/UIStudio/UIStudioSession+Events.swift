import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the page reports: events, dependencies and readiness.
extension StudioSession {
    /// Whether an automatic repair may start now (REQ-020): the page has settled and nothing else is working on the session. Never
    /// inside a restore, a trial of a scenario, the map or a preparation (they own the data and the page for that time).
    var isSettled: Bool {
        !closed && !restoringPage && !changeFlow.tryingScenario && busy == nil && appURL != nil && !mapping.isRunning && !isPreparing
            && [.ready, .degraded].contains(state)
    }

    /// The generation of the page the simulator serves now.
    var pageGeneration: Int { simulator.generation }

    /// Forgets the requests nothing could answer, so that the next request prepares them again; their contracts. Like the Retry of the
    /// environment panel, without the Reset that follows it (the repair loads the page itself).
    func forgetUnresolvedDependencies() -> [String] {
        let contracts = dependencies.filter { $0.mode == .unresolved }.map(\.id)
        for contract in contracts {
            preparation.retry(contract)
            observed[contract] = nil
        }
        rebuildDependencies()
        return contracts
    }

    func handle(_ event: StudioBridge.Event) {
        let detail = redactor.redact(text: event.detail)
        switch event.kind {
        case .route:
            noteRoute(detail)
            return
        case .idle:
            updateReadiness()
            return
        case .recorded:
            noteRecordedStep(detail)
            return
        case .buildError where detail.isEmpty:
            noteBuildRecovered()
            return
        case .buildError:
            buildError = detail
            if stalePreview == nil { stalePreview = captures.last { $0.scenarioId == scenario.id } }
        default:
            if let dependency = Self.dependency(reportedBy: event.kind, detail: detail) { noteDependency(dependency) }
        }
        logPageEvent(event.kind, detail)
        note(event.kind, detail)
        updateReadiness()
        if event.kind == .runtimeError || event.kind == .logged { repair.scheduleAutoRepair() }
    }

    private func noteRoute(_ path: String) {
        if path != route { sessionLog.add(.navigation, "Route \(route) → \(path)") }
        route = path
        repair.noteSignInWall(path)
    }

    private func noteRecordedStep(_ detail: String) {
        guard mode == .record else { return }
        do {
            recordedSteps.append(try JSONDecoder().decode(StudioStep.self, from: Data(detail.utf8)))
        } catch {
            // A detail that is not a step is not recorded.
            AppLog.bridge.error("UIStudio: a recorded step could not be read: \(error.localizedDescription)")
        }
    }

    /// The overlay is gone: the application builds again, so the preview is live, not stale.
    private func noteBuildRecovered() {
        sessionLog.add(.page, "The build error overlay is gone: the application builds again")
        buildError = nil
        stalePreview = nil
        updateReadiness()
    }

    /// The dependency a page event reports; nil for an event that is about no dependency.
    private static func dependency(reportedBy kind: StudioBridge.Event.Kind, detail: String) -> StudioDependency? {
        switch kind {
        case .unsupported:
            return StudioDependency(id: "unsupported:" + String(detail.prefix(80)), mode: .unsupported, note: detail)
        case .electron:
            return StudioDependency(id: "electron:" + detail, mode: .unsupported,
                                    note: "\(detail) is synchronous IPC: it gets undefined at once, so what depends on its answer is not simulated.")
        case .blocked:
            return StudioDependency(id: "blocked:" + String(detail.prefix(120)), mode: .unsupported,
                                    note: detail + " (blocked by the application connection policy)")
        case .browser:
            // Answered by the scenario's browser settings; listed with the latest use (REQ-008).
            let feature = StudioBridge.browserFeature(of: detail) ?? "browser"
            return StudioDependency(id: "browser:" + feature, mode: .simulated,
                                    note: "Answered by the scenario's browser settings. Last use: " + String(detail.prefix(300)))
        case .standIn:
            // A simulated SDK is a dependency like a simulated request: listed with what it stands for, never a problem.
            return StudioBridge.standIn(of: detail).map {
                StudioDependency(id: "sdk:" + $0.id, mode: .simulated,
                                 note: "The connection policy blocks its script, so a built-in stand-in answers in the page: " + $0.what)
            }
        case .route, .idle, .recorded, .buildError, .runtimeError, .logged:
            return nil
        }
    }

    func note(_ kind: StudioBridge.Event.Kind, _ detail: String) {
        events.append(EventRecord(kind: kind, detail: detail, generation: simulator.generation, scenarioID: scenario.id))
        if events.count > 300 { events.removeFirst(events.count - 300) }
    }

    /// A page event in the log (REQ-011): errors, build error overlays, blocked resources and synchronous IPC are problems.
    private func logPageEvent(_ kind: StudioBridge.Event.Kind, _ detail: String) {
        let problem: Bool
        switch kind {
        case .runtimeError, .logged, .buildError, .blocked, .unsupported, .electron: problem = true
        case .browser, .standIn, .route, .idle, .recorded: problem = false
        }
        sessionLog.add(.page, problem: problem, errorKey: StudioDataFix.isFixable(kind: kind, detail: detail) ? StudioDataFix.key(of: detail) : nil,
                       "\(kind.rawValue): \(detail)")
    }

    /// The start and the end of a rule preparation (REQ-011), those ahead of a page included.
    func logPreparation(_ record: StudioPreparationQueue.Record) {
        guard let finished = record.finished else {
            return sessionLog.add(.preparation, "Preparing \(record.contract)")
        }
        let seconds = String(format: "%.1f s", finished.timeIntervalSince(record.started))
        let problem = [.failed, .timedOut, .unsupported, .limit].contains(record.status)
        sessionLog.add(.preparation, problem: problem, "\(record.contract): \(record.status.rawValue) after \(seconds)"
                       + (record.message.isEmpty ? "" : " — \(record.message)"))
    }

    func noteDependency(_ dependency: StudioDependency) {
        observed[dependency.id] = dependency
        rebuildDependencies()
    }

    func rebuildDependencies() {
        var list = spec.dependencies.filter { $0.mode == .simulated }
        for rule in spec.rules where !list.contains(where: { $0.id == "\(rule.method) \(rule.path)" }) {
            list.append(StudioDependency(id: "\(rule.method) \(rule.path)", mode: .simulated,
                                         note: "\(rule.operation.rawValue)\(rule.entity.map { " \($0)" } ?? "")", evidence: rule.evidence))
        }
        let simulatedIDs = Set(list.map(\.id))
        list += observed.values.filter { !simulatedIDs.contains($0.id) || $0.mode == .unsupported }
            .filter { dependency in !(dependency.mode == .unresolved && simulatedIDs.contains(dependency.id)) }
        list += spec.allowedRequests.map { StudioDependency(id: $0, mode: .allowed, note: "Allowed to reach its address.") }
        var seen = Set<String>()
        dependencies = list.filter { seen.insert($0.mode.rawValue + $0.id).inserted }
            .sorted { ($0.mode.rawValue, $0.id) < ($1.mode.rawValue, $1.id) }
    }

    /// ready / degraded / preparing from what the page and the environment report (REQ-001).
    func updateReadiness() {
        guard !closed, appURL != nil, !restoringPage, [.ready, .degraded, .preparing, .starting].contains(state) else { return }
        let reasons = degradationReasons()
        limitations = reasons
        if isPreparing {
            set(.preparing, "Preparing simulation rules for new requests")
        } else if reasons.isEmpty {
            let ownData = (target?.usesIsolatedBackend == true && ownsServer) || databaseState?.usesTestDatabase == true
            let detail = ownData
                ? "The scenario is loaded. The application uses its separate local test database."
                : "The scenario is loaded and every request it made is simulated."
            set(.ready, detail)
        } else {
            set(.degraded, reasons.joined(separator: "; "))
        }
    }

    /// What keeps the loaded scenario from being fully simulated, in words; empty when nothing does.
    private func degradationReasons() -> [String] {
        var reasons: [String] = []
        if let buildError { reasons.append("Build error: " + String(buildError.prefix(160))) }
        let errors = events.filter { $0.kind == .runtimeError && $0.generation == simulator.generation }
        if !errors.isEmpty { reasons.append("\(errors.count) runtime error\(errors.count == 1 ? "" : "s") on the page") }
        let unsupported = dependencies.filter { $0.mode == .unsupported }
        if !unsupported.isEmpty { reasons.append("\(unsupported.count) unsupported dependenc\(unsupported.count == 1 ? "y" : "ies") (not simulated)") }
        let unresolved = dependencies.filter { $0.mode == .unresolved }
        if !unresolved.isEmpty { reasons.append("\(unresolved.count) request\(unresolved.count == 1 ? "" : "s") without a simulation rule") }
        if stalePreview != nil, buildError != nil { reasons.append("The preview is stale") }
        if repair.signInWall != nil {
            reasons.append("The application shows its sign-in page instead of the scenario's page"
                           + (repair.signInVerdict.map { " (\(String($0.prefix(200))))" } ?? ""))
        } else if let restoreProblem {
            reasons.append("The scenario was not restored: " + String(restoreProblem.prefix(200)))
        }
        if case .real(let reason)? = databaseState?.status {
            reasons.append("The server reads the project's own database: " + String(reason.prefix(200)))
        }
        return reasons
    }
}
