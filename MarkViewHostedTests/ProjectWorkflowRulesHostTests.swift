import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The statuses, roles, variants and encoding of the standard workflow.
struct StandardWorkflowChecks: ProjectWorkflowChecking {
    func run() {
        statusesAndRoles()
        unknownStatusesAndTargets()
        variantsAndDeliveryRules()
        encoding()
    }

    private func statusesAndRoles() {
        check("the standard workflow is valid", standard.validate().isEmpty)
        check("the standard feature statuses are the vocabulary", standard.feature.statusIDs == FeatureVocabulary.featureStatuses)
        check("the standard bug statuses are the vocabulary", standard.bug.statusIDs == FeatureVocabulary.bugStatuses)
        check("implementing is active, implemented and verified are completed, archived is cancelled",
              standard.role(.feature, "implementing") == .active && standard.role(.feature, "implemented") == .completed
              && standard.role(.feature, "verified") == .completed && standard.role(.feature, "archived") == .cancelled
              && standard.role(.feature, "draft") == .notStarted)
        check("fixing is active, fixed and closed are completed",
              standard.role(.bug, "fixing") == .active && standard.role(.bug, "fixed") == .completed && standard.role(.bug, "closed") == .completed
              && standard.role(.bug, "open") == .notStarted)
    }

    private func unknownStatusesAndTargets() {
        check("a status the workflow lacks has no role", standard.role(.feature, "shipped") == nil && !standard.lifecycle(.feature).isKnown("shipped"))
        check("the completion target is read from the rules", standard.feature.completionTarget(from: "implementing") == "implemented"
              && standard.bug.completionTarget(from: "fixing") == "fixed" && standard.feature.completionTarget(from: "draft") == nil)
    }

    private func variantsAndDeliveryRules() {
        check("each type has its standard variant as the default",
              standard.resolvedVariant(.feature, assigned: nil)?.id == StandardWorkflow.featureVariantID
              && standard.resolvedVariant(.bug, assigned: nil)?.id == StandardWorkflow.bugVariantID)
        check("a variant of the other type or a missing one falls back to the default",
              standard.resolvedVariant(.feature, assigned: StandardWorkflow.bugVariantID)?.id == StandardWorkflow.featureVariantID
              && standard.resolvedVariant(.bug, assigned: "gone")?.id == StandardWorkflow.bugVariantID)

        let standardFeatureRules = standard.variant(StandardWorkflow.featureVariantID)!.deliveryRules
        let standardBugRules = standard.variant(StandardWorkflow.bugVariantID)!.deliveryRules
        check("the standard feature needs no pull request, checks or release",
              !standardFeatureRules.pullRequestRequired && !standardFeatureRules.checksRequired && !standardFeatureRules.githubReleaseRequired)
        check("the standard bug needs a pull request and checks but no release",
              standardBugRules.pullRequestRequired && standardBugRules.checksRequired && !standardBugRules.githubReleaseRequired)
    }

    private func encoding() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = try! encoder.encode(standard)
        let decoded = try! JSONDecoder().decode(ProjectWorkflow.self, from: encoded)
        check("the standard workflow survives a JSON round trip", decoded == standard)
        check("the encoding is stable", (try! encoder.encode(decoded)) == encoded)

        var withEvent = standard
        withEvent.variants[1].delivery = .humanConfirmed(name: "installed on the other Mac")
        let eventRound = try! JSONDecoder().decode(ProjectWorkflow.self, from: try! encoder.encode(withEvent))
        check("a delivery event a person confirms keeps its name through JSON", eventRound.variants[1].delivery == .humanConfirmed(name: "installed on the other Mac"))
        check("an unknown delivery event does not decode",
              (try? JSONDecoder().decode(DeliveryEvent.self, from: Data(#"{"type":"teleport"}"#.utf8))) == nil)
    }
}

/// What `ProjectWorkflow.validate` refuses.
struct WorkflowValidationChecks: ProjectWorkflowChecking {
    func run() {
        statusAndTransitionProblems()
        completionProblems()
        variantProblems()
    }

    private func statusAndTransitionProblems() {
        check("an empty name is refused", mentions(problems { $0.name = "  " }, "needs a name"))
        check("duplicate status ids are refused", mentions(problems { $0.bug.statuses.append(WorkflowStatus(id: "open", role: .notStarted)) }, "different ids"))
        check("a status id with spaces or capitals is refused", mentions(problems { $0.bug.statuses.append(WorkflowStatus(id: "Not Started", role: .notStarted)) }, "lower-case words"))
        check("a lifecycle without an active status is refused",
              mentions(problems { $0.bug.statuses = $0.bug.statuses.map { WorkflowStatus(id: $0.id, role: $0.role == .active ? .notStarted : $0.role) } }, "Active"))
        check("a lifecycle without a completed status is refused",
              mentions(problems { $0.feature.statuses = $0.feature.statuses.map { WorkflowStatus(id: $0.id, role: $0.role == .completed ? .active : $0.role) } }, "Completed"))
        check("a transition to an unknown status is refused",
              mentions(problems { $0.bug.rules.append(LifecycleRule(from: ["open"], to: "nowhere", kind: .spec, needs: [.human: []])) }, "not a bug status"))
        check("a transition from an unknown status is refused",
              mentions(problems { $0.bug.rules.append(LifecycleRule(from: ["nowhere"], to: "open", kind: .spec, needs: [.human: []])) }, "starts at nowhere"))
        check("a transition to itself is refused",
              mentions(problems { $0.bug.rules.append(LifecycleRule(from: ["open"], to: "open", kind: .spec, needs: [.human: []])) }, "to itself"))
        check("a transition listed twice is refused", mentions(problems { $0.bug.rules.append($0.bug.rules[0]) }, "listed twice"))
        check("a start transition must end in an active status",
              mentions(problems { $0.bug.rules[0] = LifecycleRule(from: ["open"], to: "closed", kind: .start, needs: [.human: []]) }, "role \"Active\""))
        check("a completion transition must end in a completed status",
              mentions(problems { $0.bug.rules.append(LifecycleRule(from: ["open"], to: "fixing", kind: .completion, needs: [.human: []])) }, "role \"Completed\""))
        check("a lifecycle without a start transition is refused", mentions(problems { $0.bug.rules.removeAll { $0.kind == .start } }, "needs a start"))
        check("a lifecycle without a completion transition is refused", mentions(problems { $0.bug.rules.removeAll { $0.kind == .completion } }, "needs a completion"))
    }

    private func completionProblems() {
        check("a completion that MarkView may not make is refused (finished work must be recorded by the app)",
              mentions(problems { w in w.bug.rules = w.bug.rules.map { $0.kind == .completion ? LifecycleRule(from: $0.from, to: $0.to, kind: .completion, needs: [.human: $0.needs[.human] ?? []]) : $0 } }, "open to MarkView"))
        check("a completion that does not require delivery evidence is refused (a role never confirms delivery)",
              mentions(problems { w in w.bug.rules = w.bug.rules.map { $0.kind == .completion ? LifecycleRule(from: $0.from, to: $0.to, kind: .completion, needs: [.human: [], .ai: [.deliveryEvidence], .system: [.deliveryEvidence]]) : $0 } }, "must require delivery evidence from human"))
        check("each actor who may complete the work needs delivery evidence",
              mentions(problems { w in w.feature.rules = w.feature.rules.map { $0.kind == .completion ? LifecycleRule(from: $0.from, to: $0.to, kind: .completion, needs: [.human: [.deliveryEvidence], .ai: [.reason], .system: [.deliveryEvidence]]) : $0 } }, "must require delivery evidence from AI"))
        check("the standard workflow completes on delivery evidence for everyone", standard.validate().isEmpty)
    }

    private func variantProblems() {
        check("duplicate variant ids are refused", mentions(problems { $0.variants.append($0.variants[0]) }, "different ids"))
        check("a default variant of the wrong type is refused", mentions(problems { $0.defaultBugVariant = StandardWorkflow.featureVariantID }, "default process for new bugs"))
        check("a missing default variant is refused", mentions(problems { $0.defaultFeatureVariant = "gone" }, "default process for new features"))
        check("a type without variants is refused", mentions(problems { $0.variants.removeAll { $0.kind == .bug } }, "at least one bug"))
        check("a delivery event a person confirms needs a name", mentions(problems { $0.variants[1].delivery = .humanConfirmed(name: " ") }, "name of the delivery event"))
        check("an unsupported schema is refused", mentions(problems { $0.schema = 99 }, "schema 99"))
    }
}

/// Which templates a new process starts from and what each one requires.
struct WorkflowTemplateRuleChecks: ProjectWorkflowChecking {
    func run() {
        let templateIDs = Dictionary(uniqueKeysWithValues: VariantTemplate.allCases.map { ($0, $0.variant(kind: .feature, id: $0.rawValue)) })
        templateDelivery(templateIDs)
        templateValidity(templateIDs)
    }

    private func templateDelivery(_ templateIDs: [VariantTemplate: RuleVariant]) {
        check("the pull request template requires a merged pull request and checks",
              templateIDs[.pullRequestWithChecks]!.deliveryRules == DeliveryRules(integration: .pullRequest, checksRequired: true, event: .none))
        check("the release template adds a published GitHub release",
              templateIDs[.pullRequestChecksRelease]!.deliveryRules.githubReleaseRequired && templateIDs[.pullRequestChecksRelease]!.deliveryRules.pullRequestRequired)
        check("the direct template requires nothing but the commit", templateIDs[.directToMain]!.deliveryRules == DeliveryRules(integration: .directToMain, checksRequired: false, event: .none))
        check("the manual template is started by a note and accepted by a person",
              templateIDs[.manualWork]!.start == .agentOrNote && templateIDs[.manualWork]!.acceptance == .humanOnly)
    }

    private func templateValidity(_ templateIDs: [VariantTemplate: RuleVariant]) {
        check("every template is a valid variant of a workflow",
              VariantTemplate.allCases.allSatisfy { template in
                  var workflow = standard
                  workflow.variants.append(template.variant(kind: .bug, id: "extra-" + template.rawValue))
                  return workflow.validate().isEmpty
              })
        check("the description names the integration path, checks, event, start and acceptance",
              templateIDs[.pullRequestChecksRelease]!.description.contains("Pull request") && templateIDs[.pullRequestChecksRelease]!.description.contains("checks required")
              && templateIDs[.manualWork]!.description.contains("accepted by: a person"))
        check("needsGitHub is true when a pull request, checks or a release is required",
              DeliveryRules(integration: .pullRequest, checksRequired: false, event: .none).needsGitHub
              && DeliveryRules(integration: .directToMain, checksRequired: true, event: .none).needsGitHub
              && DeliveryRules(integration: .directToMain, checksRequired: false, event: .githubRelease).needsGitHub
              && !DeliveryRules(integration: .directToMain, checksRequired: false, event: .humanConfirmed(name: "x")).needsGitHub)
    }
}
