import Foundation

// MARK: - Canonical Workflow Identity & QA Links (DEC-002)

extension ProcessScenario {
    /// Stable workflow identifier across translations and app restarts.
    public var canonicalWorkflowID: String {
        if let originalID, !originalID.isEmpty { return originalID }
        return id
    }
}

/// Lightweight summary of an existing project QA scenario (from `.markview/qa/scenarios/`).
public struct QAScenarioSummary: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var title: String

    /// A summary of the scenario file with `id` and its `title`.
    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? id : trimmed
    }
}

/// Stable association between one Process Explorer workflow step and one project QA scenario.
public struct WorkflowQALink: Codable, Equatable, Hashable, Sendable {
    /// Stable workflow identifier (`ProcessScenario.canonicalWorkflowID`).
    public var workflowID: String
    /// Stable step identifier (`ProcessGraph.Node.id`).
    public var stepID: String
    /// Stable QA scenario identifier (`QAScenario.id`).
    public var scenarioID: String
    /// Last known scenario title when the link was saved (shown if the scenario is later deleted).
    public var scenarioTitle: String?
    public var updatedAt: Date

    /// Links the step `stepID` of `workflowID` to the scenario `scenarioID`.
    public init(workflowID: String, stepID: String, scenarioID: String, scenarioTitle: String? = nil, updatedAt: Date = Date()) {
        self.workflowID = workflowID
        self.stepID = stepID
        self.scenarioID = scenarioID
        self.scenarioTitle = scenarioTitle
        self.updatedAt = updatedAt
    }

    /// Key uniquely identifying a workflow step (`workflowID|stepID`).
    public static func stepKey(workflowID: String, stepID: String) -> String {
        workflowID + "|" + stepID
    }

    /// Resolve a step's QA scenario status against saved links and currently existing QA scenarios.
    public static func resolve(
        workflowID: String,
        stepID: String,
        linksByStepKey: [String: WorkflowQALink],
        scenariosByID: [String: QAScenarioSummary]
    ) -> WorkflowImpactHit.QAScenarioLinkStatus {
        guard let link = linksByStepKey[stepKey(workflowID: workflowID, stepID: stepID)] else {
            return WorkflowImpactHit.QAScenarioLinkStatus(state: .noLink, scenarioID: nil, scenarioTitle: nil)
        }
        if let existing = scenariosByID[link.scenarioID] {
            return WorkflowImpactHit.QAScenarioLinkStatus(
                state: .linked,
                scenarioID: existing.id,
                scenarioTitle: existing.displayTitle
            )
        }
        return WorkflowImpactHit.QAScenarioLinkStatus(
            state: .deleted,
            scenarioID: link.scenarioID,
            scenarioTitle: link.scenarioTitle
        )
    }
}

/// Persisted payload for project-level workflow step to QA scenario links.
public struct WorkflowQALinkCollection: Codable, Equatable, Sendable {
    public var links: [WorkflowQALink]

    /// The file's contents; a project that never linked a step has none.
    public init(links: [WorkflowQALink] = []) {
        self.links = links
    }
}
