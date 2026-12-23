import Foundation

/// What the project's workflow says about the status of a feature or a bug.
extension FeatureStore {
    /// The status a new feature starts in: the stage the app asks for (idea, exploring, draft) when this project's workflow has it,
    /// else the entry of its flow, the first state where work waits (REQ-004).
    func entryFeatureStatus(preferring preferred: String) -> String { lifecycle.workflow.feature.entryStatus(preferring: preferred) }

    /// Whether `feature` has left Explore: the requirements written from then on are approved, and the later steps of the guided
    /// flow (ready, plan, implement) are open. The workflow decides what the status means (REQ-004).
    func isPastExplore(_ feature: Feature) -> Bool {
        lifecycle.workflow.feature.isPastExplore(status: feature.status, requirementsApproved: feature.requirementsApproved)
    }

    /// The status a bug takes for a role in this project's workflow: a new report is not started, a report of a change that is
    /// already made is completed. Nil when the workflow has no such status.
    func bugStatus(role: LifecycleRole) -> String? { lifecycle.workflow.bug.statuses(with: role).first?.id }

    /// The step a person takes to close a record of a bug now: the cancellation or acceptance the workflow offers from its status.
    func bugClosingStatus(_ key: String) -> String? { lifecycle.endingTarget(.bug, key, actor: .human, via: [.cancellation, .acceptance]) }

    /// Implementation started or done: the project's workflow gives the feature's status the role active or completed. Deleting or
    /// restarting the feature is not offered then.
    func hasImplementationStarted(_ feature: Feature) -> Bool {
        let role = lifecycle.workflow.role(.feature, IssueStatus.normalize(feature.status))
        return role == .active || role == .completed
    }
}
