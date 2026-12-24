import Foundation

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019): editing the recorded steps and resolving ambiguous locators.

extension QARegressionExportModel {
    // MARK: - Step editing & ambiguity resolution

    func updateStep(at index: Int, _ mutate: (inout QARecordedStep) -> Void) {
        guard draft.steps.indices.contains(index) else { return }
        let oldChanges = draft.canonicalProductionChanges
        mutate(&draft.steps[index])
        if draft.canonicalProductionChanges != oldChanges {
            productionConfirmedForPendingRun = false
        }
    }

    func selectCandidate(_ candidate: QALocatorCandidate, forStepAt index: Int) {
        updateStep(at: index) { step in
            var locator = step.locator ?? QALocatorSpec()
            locator.select(candidate)
            step.locator = locator
        }
    }

    func resolveAmbiguity(forStepAt index: Int, nth: Int?) {
        updateStep(at: index) { step in
            guard var locator = step.locator else { return }
            locator.nth = nth.map { max(0, $0) }
            locator.ambiguityResolved = true
            step.locator = locator
        }
    }

    func addStep() {
        let nextNumber = draft.steps.count + 1
        let step = QARecordedStep(
            id: "manual-\(UUID().uuidString.prefix(8))",
            time: (draft.steps.last?.time ?? 0) + 0.1,
            branch: draft.branchID ?? "",
            node: nil,
            actor: draft.steps.last?.actor,
            app: draft.finding.app,
            kind: .click,
            description: "Step \(nextNumber)",
            pageURL: draft.targetURL,
            locator: QALocatorSpec(strategy: .role, value: "", role: "button"),
            value: "",
            valueKind: .plain,
            changesData: .no,
            source: .manual
        )
        draft.steps.append(step)
    }

    func removeStep(at index: Int) {
        guard draft.steps.indices.contains(index) else { return }
        draft.steps.remove(at: index)
    }

    func moveStep(from source: Int, to destination: Int) {
        guard draft.steps.indices.contains(source),
              destination >= 0, destination < draft.steps.count,
              source != destination else { return }
        let item = draft.steps.remove(at: source)
        draft.steps.insert(item, at: destination)
    }
}
