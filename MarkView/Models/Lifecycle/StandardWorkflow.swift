import Foundation

// MARK: - The standard workflow

/// What every project starts with: the statuses, transitions, conditions and delivery rules that were code before this feature
/// (DEC-016, DEC-017). Checks in `tools/tests/ProjectWorkflowChecks.swift` hold it equal to the old tables.
enum StandardWorkflow {
    static let featureVariantID = "standard-feature"
    static let bugVariantID = "standard-bug"

    /// What the bug variant takes from the project at adoption (DEC-022): the pull request, checks and release requirements the
    /// Definition of Done and the guide expressed until then. The feature variant never required them (DEC-007 as implemented).
    struct BugDelivery: Equatable, Sendable {
        var pullRequestRequired: Bool
        var checksRequired: Bool
        var releaseRequired: Bool

        /// A project without a Definition of Done: pull request and checks required, no release.
        static let defaults = BugDelivery(pullRequestRequired: true, checksRequired: true, releaseRequired: false)
    }

    static let value = make(bug: .defaults)

    static func make(bug delivery: BugDelivery) -> ProjectWorkflow {
        let feature = IssueLifecycleDefinition(
            statuses: FeatureVocabulary.featureStatuses.map { WorkflowStatus(id: $0, role: featureRole($0)) },
            rules: featureRules)
        let bug = IssueLifecycleDefinition(
            statuses: FeatureVocabulary.bugStatuses.map { WorkflowStatus(id: $0, role: bugRole($0)) },
            rules: bugRules)
        let variants = [
            RuleVariant(id: featureVariantID, name: "Standard feature", kind: .feature, integration: .directToMain, checks: false,
                        summary: "How features were completed before workflows: the associated code is on the default branch."),
            RuleVariant(id: bugVariantID, name: "Standard bug", kind: .bug, integration: delivery.pullRequestRequired ? .pullRequest : .directToMain,
                        checks: delivery.checksRequired, delivery: delivery.releaseRequired ? .githubRelease : .none,
                        summary: "How bugs were completed before workflows, as the Definition of Done and the guide set it when the workflow was adopted."),
        ]
        return ProjectWorkflow(schema: ProjectWorkflow.currentSchema, revision: 1, name: "MarkView standard", feature: feature, bug: bug,
                               variants: variants, defaultFeatureVariant: featureVariantID, defaultBugVariant: bugVariantID)
    }

    private static func featureRole(_ id: String) -> LifecycleRole {
        switch id {
        case "implementing": return .active
        case "implemented", "verified": return .completed
        case "archived": return .cancelled
        default: return .notStarted
        }
    }

    private static func bugRole(_ id: String) -> LifecycleRole {
        switch id {
        case "fixing": return .active
        case "fixed", "closed": return .completed
        default: return .notStarted
        }
    }

    /// The specification stages of a feature, before implementation.
    static let specStages: Set<String> = ["idea", "exploring", "draft", "review", "resolving", "ready"]
    /// Stages an AI may set a feature to (the allow-list of the project tools).
    static let aiSpecStages: Set<String> = ["idea", "exploring", "draft", "review", "ready"]

    private static let beforeStart: Set<String> = specStages.subtracting(["idea"])

    private static let featureRules: [LifecycleRule] = {
        var rules: [LifecycleRule] = []
        // Between the specification stages: the existing flows (Explore, AI Review, the project tools) keep their freedom;
        // an AI keeps the stages the project tools always allowed it.
        for stage in specStages.sorted() {
            var needs: [LifecycleActorKind: [LifecycleCondition]] = [.human: [], .system: []]
            if aiSpecStages.contains(stage) { needs[.ai] = [] }
            rules.append(LifecycleRule(from: specStages.subtracting([stage]), to: stage, kind: .spec, needs: needs))
        }
        rules += [
            LifecycleRule(from: beforeStart, to: "implementing", kind: .start,
                          needs: [.human: [.startEvidence], .ai: [.startEvidence], .system: [.startEvidence]]),
            LifecycleRule(from: ["implementing"], to: "ready", kind: .rollback, needs: [.human: [.reason], .system: []]),
            LifecycleRule(from: beforeStart.union(["implementing"]), to: "implemented", kind: .completion,
                          needs: [.human: [.deliveryEvidence], .ai: [.deliveryEvidence], .system: [.deliveryEvidence]]),
            LifecycleRule(from: ["implemented"], to: "verified", kind: .acceptance,
                          needs: [.human: [], .ai: [.acceptanceEvidence]]),
            LifecycleRule(from: ["implemented", "verified"], to: "implementing", kind: .reopen,
                          needs: [.human: [.reason], .ai: [.regressionEvidence], .system: [.regressionEvidence]]),
            LifecycleRule(from: ["verified"], to: "implemented", kind: .reopen, needs: [.human: [.reason]]),
            LifecycleRule(from: specStages.union(["implementing", "implemented", "verified"]), to: "archived", kind: .cancellation,
                          needs: [.human: [], .ai: []]),
            LifecycleRule(from: ["archived"], to: "draft", kind: .reopen, needs: [.human: [.reason]]),
            LifecycleRule(from: ["archived"], to: "ready", kind: .reopen, needs: [.human: [.reason]]),
        ]
        return rules
    }()

    private static let bugRules: [LifecycleRule] = [
        LifecycleRule(from: ["open"], to: "fixing", kind: .start,
                      needs: [.human: [.startEvidence], .ai: [.startEvidence], .system: [.startEvidence]]),
        LifecycleRule(from: ["fixing"], to: "open", kind: .rollback, needs: [.human: [], .ai: [], .system: []]),
        LifecycleRule(from: ["open", "fixing"], to: "fixed", kind: .completion,
                      needs: [.human: [.deliveryEvidence], .ai: [.deliveryEvidence], .system: [.deliveryEvidence]]),
        LifecycleRule(from: ["fixed"], to: "closed", kind: .acceptance, needs: [.human: [], .ai: [.acceptanceEvidence]]),
        LifecycleRule(from: ["open", "fixing"], to: "closed", kind: .cancellation,
                      needs: [.human: [.reason], .ai: [.cancellationEvidence], .system: [.cancellationEvidence]]),
        LifecycleRule(from: ["fixed", "closed"], to: "open", kind: .reopen,
                      needs: [.human: [.reason], .ai: [.regressionEvidence], .system: [.regressionEvidence]]),
    ]
}

extension ProjectWorkflow {
    static let standard = StandardWorkflow.value
}
