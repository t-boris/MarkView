import Foundation

// The steps of a draft: those recorded during the run, or, for an earlier run, those recovered from its text timeline.

/// Which recorded entries belong to the way that led to a finding: its branch, up to its node and its time.
private struct QARegressionStepCutoff {
    var branchID: String?
    var findingTime: Double?
    var allowedNodes: Set<String>?

    func reaches(time: Double, node: String?) -> Bool {
        if let findingTime, time > findingTime + 0.05 { return false }
        if let allowedNodes, let node, !allowedNodes.contains(node) { return false }
        return true
    }
}

extension QARegressionDraft {
    static func buildSteps(
        finding: QAFinding,
        run: QARunRecord,
        scenario: QAScenario,
        branch: QABranch?,
        targetURL: String
    ) -> [QARecordedStep] {
        let cutoff = QARegressionStepCutoff(
            branchID: branch?.id ?? finding.branch,
            findingTime: finding.time,
            allowedNodes: branch.map { Set(nodesUpTo(finding.node, in: $0)) }
        )

        // 1. Prefer structured recorded steps captured during the web run.
        let recorded = recordedSteps(of: run, cutoff: cutoff)
        if !recorded.isEmpty {
            return openingFirst(recorded, cutoff: cutoff, app: finding.app, targetURL: targetURL)
        }

        // 2. Reconstruct steps from text-only timeline entries of earlier runs (DEC-017 / F-002),
        // preserving order and marking missing locators or test values explicitly.
        var recovered: [QARecordedStep] = []
        if !targetURL.isEmpty {
            recovered.append(openStep(id: "recovered-open", app: finding.app, targetURL: targetURL,
                                      cutoff: cutoff, source: .recoveredFromTimeline))
        }
        appendTimelineSteps(to: &recovered, run: run, scenario: scenario, cutoff: cutoff)
        return recovered
    }

    private static func recordedSteps(of run: QARunRecord, cutoff: QARegressionStepCutoff) -> [QARecordedStep] {
        (run.recordedSteps ?? []).filter { step in
            if let branchID = cutoff.branchID, !step.branch.isEmpty, step.branch != branchID { return false }
            return cutoff.reaches(time: step.time, node: step.node) && step.kind != .http && step.kind != .inspect
        }
    }

    /// `steps` with a navigation to the target in front when they do not start with one.
    private static func openingFirst(
        _ steps: [QARecordedStep],
        cutoff: QARegressionStepCutoff,
        app: String?,
        targetURL: String
    ) -> [QARecordedStep] {
        guard steps.first?.kind != .navigate, !targetURL.isEmpty else { return steps }
        var initial = openStep(id: "step-open", app: app, targetURL: targetURL, cutoff: cutoff, source: .recorded)
        initial.actor = steps.first?.actor
        return [initial] + steps
    }

    private static func openStep(
        id: String,
        app: String?,
        targetURL: String,
        cutoff: QARegressionStepCutoff,
        source: QARecordedStep.Source
    ) -> QARecordedStep {
        QARecordedStep(
            id: id,
            time: 0,
            branch: cutoff.branchID ?? "",
            node: nil,
            actor: nil,
            app: app,
            kind: .navigate,
            description: "Open application",
            pageURL: targetURL,
            value: targetURL,
            changesData: .no,
            source: source
        )
    }

    private static func appendTimelineSteps(
        to recovered: inout [QARecordedStep],
        run: QARunRecord,
        scenario: QAScenario,
        cutoff: QARegressionStepCutoff
    ) {
        let entries = run.timeline.filter { entry in
            guard entry.kind == .action else { return false }
            if let branchID = cutoff.branchID, entry.branch != branchID { return false }
            return cutoff.reaches(time: entry.time, node: entry.node)
        }

        for (index, entry) in entries.enumerated() {
            let inferred = inferStepFromTimeline(entry, index: index, scenario: scenario)
            if inferred.kind == .navigate && recovered.last?.kind == .navigate && recovered.last?.value == inferred.value {
                continue
            }
            recovered.append(inferred)
        }
    }

    private static func inferStepFromTimeline(_ entry: QATimelineEntry, index: Int, scenario: QAScenario) -> QARecordedStep {
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let node = entry.node.flatMap { scenario.node($0) }
        let changesData: QADataChange = node.map { $0.kind == .check ? .no : $0.changesData } ?? .no

        if let urlRange = text.range(of: #"https?://[^\s"'<>]+"#, options: .regularExpression) {
            let scrubbed = QASecretGuard.scrubURL(String(text[urlRange])).url
            return QARecordedStep(
                id: "recovered-\(index + 1)",
                time: entry.time,
                branch: entry.branch,
                node: entry.node,
                actor: entry.actor,
                kind: .navigate,
                description: text,
                pageURL: scrubbed,
                value: scrubbed,
                changesData: .no,
                source: .recoveredFromTimeline
            )
        }

        let kind = inferredActionKind(lower)
        var step = QARecordedStep(
            id: "recovered-\(index + 1)",
            time: entry.time,
            branch: entry.branch,
            node: entry.node,
            actor: entry.actor,
            kind: kind,
            description: text,
            locator: nil,
            value: "",
            direction: lower.contains("up") ? "up" : "down",
            amount: kind == .wait ? 500 : 0,
            changesData: changesData,
            source: .recoveredFromTimeline
        )
        if kind == .key, let keyName = inferredKeyName(lower) {
            step.value = keyName
        }
        return step
    }

    /// The action a lowercased timeline sentence describes; a click when no other verb is in it.
    private static func inferredActionKind(_ lower: String) -> QAActionKind {
        func mentions(_ words: String...) -> Bool { words.contains { lower.contains($0) } }
        if mentions("type", "fill", "enter ", "input ") { return .fill }
        if mentions("select ", "choose ", "dropdown") { return .select }
        if mentions("press ", "key ") { return .key }
        if mentions("scroll") { return .scroll }
        if mentions("wait") { return .wait }
        return .click
    }

    private static func inferredKeyName(_ lower: String) -> String? {
        ["Enter", "Tab", "Escape", "Space", "Backspace", "ArrowDown", "ArrowUp"].first { lower.contains($0.lowercased()) }
    }
}
