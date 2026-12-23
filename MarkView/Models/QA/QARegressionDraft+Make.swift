import Foundation

// Building an initial draft from a web QA finding: its branch, scope, external setup and recorded network faults.

extension QARegressionDraft {
    /// Builds an initial draft from a web QA finding, preserving recorded steps or recovering incomplete steps from earlier runs.
    static func make(
        finding: QAFinding,
        run: QARunRecord,
        scenario: QAScenario,
        linkedBugID: String? = nil,
        linkedBugPath: String? = nil
    ) -> QARegressionDraft {
        let branch = resolveBranch(for: finding, in: run, scenario: scenario)
        let scopeProblem = validateSingleUserSingleBrowserWebScope(scenario: scenario, branch: branch, finding: finding)

        let appID = finding.app
            ?? branch.flatMap { scenario.apps(in: $0).first }
            ?? scenario.apps.first?.id
        let target = scenario.target(run.targetID)
        let rawURL = appID.flatMap { target?.locations[$0]?.url }
            ?? target?.locations.values.compactMap(\.url).first
            ?? ""
        let targetURL = QASecretGuard.scrubURL(rawURL).url

        let steps = buildSteps(finding: finding, run: run, scenario: scenario, branch: branch, targetURL: targetURL)
        let setup = detectExternalSetup(scenario: scenario, branch: branch, finding: finding, targetKind: run.targetKind)
        let faults = collectFaults(scenario: scenario, branch: branch, upTo: finding.node)
        let slug = QAStore.safeID(finding.title.isEmpty ? finding.id : finding.title)

        return QARegressionDraft(
            finding: finding,
            runID: run.id,
            scenarioID: scenario.id,
            scenarioTitle: scenario.title,
            branchID: branch?.id ?? finding.branch,
            linkedBugID: linkedBugID,
            linkedBugPath: linkedBugPath,
            targetName: target?.name ?? run.targetID,
            targetKind: run.targetKind,
            targetURL: targetURL,
            steps: steps,
            faults: faults,
            setup: setup,
            expectation: .none,
            rendering: QARenderingSettings(),
            verification: nil,
            testSlug: slug,
            exportRelativeDirectory: "tests/qa-regression/\(slug)",
            scopeProblem: scopeProblem
        )
    }

    private static func resolveBranch(for finding: QAFinding, in run: QARunRecord, scenario: QAScenario) -> QABranch? {
        let selected = run.selected.map { QABranch(nodes: $0.split(separator: ">").map(String.init)) }
        if let branchID = finding.branch, let found = selected.first(where: { $0.id == branchID }) {
            return found
        }
        if let node = finding.node, let found = selected.first(where: { $0.nodes.contains(node) }) {
            return found
        }
        if let first = selected.first { return first }
        return scenario.enumerateBranches().branches.first
    }

    private static func validateSingleUserSingleBrowserWebScope(
        scenario: QAScenario,
        branch: QABranch?,
        finding: QAFinding
    ) -> String? {
        guard scenario.appKind == .web else {
            return "Playwright regression export applies only to web QA findings."
        }
        if let branch {
            let relevantNodes = nodesUpTo(finding.node, in: branch)
            let actors = Set(relevantNodes.compactMap { scenario.node($0).flatMap { scenario.actorID(of: $0) } })
            if actors.count > 1 {
                return "This branch involves \(actors.count) players; Playwright regression export supports single-user, single-browser flows."
            }
            let apps = Set(relevantNodes.compactMap { scenario.node($0).flatMap { scenario.appID(of: $0) } })
            if apps.count > 1 {
                return "This branch spans \(apps.count) web applications; Playwright regression export supports single-user, single-browser flows."
            }
        }
        return nil
    }

    static func nodesUpTo(_ targetNode: String?, in branch: QABranch) -> [String] {
        guard let targetNode, let cut = branch.nodes.firstIndex(of: targetNode) else { return branch.nodes }
        return Array(branch.nodes.prefix(through: cut))
    }

    private static func detectExternalSetup(
        scenario: QAScenario,
        branch: QABranch?,
        finding: QAFinding,
        targetKind: QATargetKind
    ) -> QAExternalSetup {
        var reasons: [String] = []
        var changesProd = false
        if let baseline = scenario.baseline {
            reasons.append("Baseline: \(baseline.establish)")
            if targetKind == .production { changesProd = true }
        }
        if let branch {
            for (nodeID, condition) in externalConditions(of: branch, scenario: scenario, upTo: finding.node) {
                reasons.append("Condition (\(nodeID)): \(condition.establish)")
                if targetKind == .production && condition.changesData != .no {
                    changesProd = true
                }
            }
        }
        return QAExternalSetup(
            required: !reasons.isEmpty,
            reason: reasons.joined(separator: "; "),
            command: "",
            workingDirectory: ".",
            changesProductionData: changesProd,
            productionChangeSummary: reasons.joined(separator: "; "),
            maintainer: QAExternalSetup.defaultMaintainer
        )
    }

    /// The conditions up to the finding that are prepared outside the browser: manual ones, and those about state or data.
    private static func externalConditions(of branch: QABranch, scenario: QAScenario, upTo nodeID: String?) -> [(String, QACondition)] {
        let allowed = Set(nodesUpTo(nodeID, in: branch))
        return scenario.conditions(of: branch).compactMap { node, condition in
            let isExternal = condition.isManual || condition.kind == .state || condition.kind == .data
            return allowed.contains(node) && isExternal ? (node, condition) : nil
        }
    }

    private static func collectFaults(scenario: QAScenario, branch: QABranch?, upTo nodeID: String?) -> [QAFault] {
        guard let branch else { return [] }
        let allowed = Set(nodesUpTo(nodeID, in: branch))
        return scenario.conditions(of: branch).compactMap { pair in
            guard allowed.contains(pair.node),
                  pair.condition.kind == .networkFault || pair.condition.kind == .delay,
                  let fault = pair.condition.fault else { return nil }
            return fault
        }
    }
}
