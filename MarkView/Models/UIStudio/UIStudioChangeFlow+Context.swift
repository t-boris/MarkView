import Foundation

/// Context changes of the request box (REQ-013): trying, applying, checking and undoing a scenario made from a request.
extension StudioChangeFlow {
    /// Try a requested destination before saving it. A failed attempt is shown to the assistant for one correction; the
    /// original scenario is restored and no temporary scenario is written to the project.
    func tryContext(_ plan: StudioContextPlan, request: String) async -> (problem: String, image: String?)? {
        let previous = session.scenario, previousSteps = session.recordedSteps
        let candidate = StudioContextValidator.scenario(plan, from: previous, spec: session.spec, request: request, taken: session.savedScenarios + session.presets)
        tryingScenario = true
        session.switchScenario(to: candidate, keepingRecordedSteps: true)
        session.busyDetail = "Checking that the requested page opens"
        let problem = await session.restore()
        let picture = problem == nil ? nil : await pagePicture()
        session.switchScenario(to: previous, keepingRecordedSteps: true)
        tryingScenario = false
        _ = await session.restore()
        session.recordedSteps = previousSteps
        if let problem { return (problem, picture) }
        return nil
    }

    /// Applies a checked context change (REQ-013, DEC-009): the new scenario derived from the current one is saved, made the
    /// active one and restored, and the turn records what changed and what could not be done. No source file is written;
    /// Undo returns to the scenario it was made from.
    func applyContext(_ plan: StudioContextPlan, operation start: StudioOperation, summary: String,
                              snapshot: StudioWorkingSnapshot, selection: StudioSelectionContext?) async {
        var operation = start
        operation.kind = .context
        operation.summary = summary.isEmpty ? plan.description : summary
        let current = session.scenario
        let next = StudioContextValidator.scenario(plan, from: current, spec: session.spec, request: operation.request,
                                                   taken: session.savedScenarios + session.presets)
        var change = StudioContextValidator.change(from: current, to: next, spec: session.spec,
                                                   unsupported: plan.unsupported + StudioContextValidator.notes(plan, spec: session.spec))
        guard change.changesAnything else { return recordUnchanged(operation, change) }
        session.busyDetail = "Saving the new scenario"
        let root = session.root
        do {
            session.savedScenarios = try await Task.detached { () throws -> [StudioScenario] in
                try StudioStore.saveScenario(next, root: root)
                return StudioStore.loadScenarios(root)
            }.value
        } catch {
            operation.status = .failed
            operation.answer = "The new scenario could not be saved, so the scenario did not change: \(error.localizedDescription)"
            change.scenarioId = ""
            change.previous = nil
            operation.context = change
            return session.historyStore.append(operation)
        }
        operation.beforeCapture = await session.captureStore.capture(label: "Before: " + String(operation.request.prefix(60)))?.id
        operation.context = change
        operation.scenarioId = next.id
        operation.status = .applied
        session.switchScenario(to: next)
        session.historyStore.append(operation)
        session.busyDetail = "Restoring the new scenario"
        let problem = await session.restore()
        let errorCheck = runtimeErrorCheck()
        let (revision, after) = await StudioRevisionProbe.compute(root: root, editorBuffers: session.editorBuffers())
        let pageLoaded = Self.pageLoaded(despite: problem)
        record(contextChecks(for: next, problem: problem, errors: errorCheck, sameSources: StudioContextValidator.sameSources(snapshot, after)),
               on: &operation, scenario: next, problem: problem)
        operation.finalRevision = revision
        if pageLoaded, let capture = await session.captureStore.capture(label: "After: " + String(operation.request.prefix(60)), operationId: operation.id) {
            operation.afterCapture = capture.id
        }
        if let selection { await session.elementPicker.revalidateSelection(selection, afterEdit: true) }
        await session.trackContextChange(&operation)
        session.historyStore.replace(operation)
    }

    /// Nothing to show differently: no scenario is made.
    private func recordUnchanged(_ start: StudioOperation, _ unchanged: StudioContextChange) {
        var operation = start
        var change = unchanged
        change.previous = nil
        change.scenarioId = ""
        change.scenarioName = ""
        operation.context = change
        operation.status = .answered
        if operation.summary.isEmpty { operation.answer = "Nothing in the scenario needed to change." }
        session.historyStore.append(operation)
    }

    /// A failed restoration step leaves a page that did load.
    private static func pageLoaded(despite problem: String?) -> Bool {
        problem == nil || problem?.hasPrefix("Restoration step") == true
    }

    /// The checks of a context change that was saved and restored.
    private func contextChecks(for next: StudioScenario, problem: String?, errors: StudioCheck, sameSources: Bool) -> [StudioCheck] {
        let pageLoaded = Self.pageLoaded(despite: problem)
        var checks = [StudioCheck(name: "Scenario saved", passed: true, detail: ".markview/studio/scenarios/\(StudioStore.safeID(next.id)).json"),
                      StudioCheck(name: "Page loaded in the new scenario", passed: pageLoaded, detail: pageLoaded ? next.name : problem ?? "")]
        if !next.steps.isEmpty { checks.append(StudioCheck(name: "Restoration steps replayed", passed: problem == nil, detail: problem ?? "")) }
        if next.expectedPath != nil || next.expectedSelector != nil {
            let expected = session.redactor.redact(text: [next.expectedPath, next.expectedSelector].compactMap { $0 }.joined(separator: " · "))
            checks.append(StudioCheck(name: "Requested page reached", passed: problem == nil, detail: problem == nil ? expected : problem ?? "Expected " + expected))
        }
        checks.append(errors)
        checks.append(StudioCheck(name: "Project files unchanged", passed: sameSources,
                                  detail: sameSources ? "" : "The working tree changed while the request ran; the context change itself writes no source file."))
        return checks
    }

    /// Puts the checks on the turn; any failed one fails it, and says why.
    private func record(_ checks: [StudioCheck], on operation: inout StudioOperation, scenario next: StudioScenario, problem: String?) {
        if next.expectedPath != nil || next.expectedSelector != nil, let problem {
            operation.status = .failed
            operation.answer = problem
        }
        operation.checks = checks
        guard checks.contains(where: { !$0.passed }) else { return }
        operation.status = .failed
        if operation.answer.isEmpty {
            operation.answer = "The scenario was saved, but verification failed: "
                + checks.filter { !$0.passed }.map { $0.name + ($0.detail.isEmpty ? "" : ": " + $0.detail) }.joined(separator: "\n")
        }
    }

    /// Undo of a context change (REQ-013): the scenario it was made from is active again and the turn is marked undone. The
    /// new scenario is never deleted; it stays saved in the Scenario menu.
    func undoContext(_ operation: StudioOperation) {
        guard let change = operation.context, !change.scenarioId.isEmpty, [.applied, .kept, .failed].contains(operation.status) else { return }
        guard let previous = change.previous ?? (session.savedScenarios + session.presets).first(where: { $0.id == change.previousScenarioId }) else {
            session.notice = "The scenario \(change.previousScenarioName) is no longer available."
            return
        }
        session.runWork("Returning to the previous scenario") { session in
            session.switchScenario(to: previous)
            _ = await session.restore()
            var next = operation
            next.status = .undone
            session.trackUndo(next)
            session.historyStore.replace(next)
            session.notice = "Back to \(previous.name). \(change.scenarioName) stays saved in the Scenario menu."
        }
    }
}
