import Foundation

// What "done" means in a process, in plain words (feature workflow-flows, REQ-001): which of a pull request, passing checks, a
// release or a confirmed event, and an acceptance the process requires, where in the transition table delivery is judged and the
// result accepted, and where the project's Definition of Done (`.dde/definition-of-done.json`) says something else. The process is the
// authority for the lifecycle (DEC-003); a difference with the checklist is a warning to read, never a change. Foundation only (with
// FeatureVocabulary.swift, IssueListing.swift, ProjectWorkflow.swift, IssueLifecycle.swift and DefinitionOfDone.swift), so
// tools/tests/workflow-done-tests.sh compiles it on its own.

struct WorkflowDone: Equatable, Sendable {
    /// One thing that may be required for the work to count as done.
    struct Mark: Equatable, Sendable {
        var name: String
        var required: Bool
        /// What it means for this process, one sentence.
        var detail: String
    }

    var processID: String
    var processName: String
    var marks: [Mark]
    /// "Done here means a merged pull request, passing checks and a published GitHub release, then accepted by a person."
    var sentence: String
    /// Where the Definition of Done and the process disagree.
    var warnings: [String]
    /// Set when the process needs GitHub (a pull request, checks or a release) and GitHub is not connected: work cannot complete
    /// under it, and the text says how to fix that (feature workflow-templates, REQ-004).
    var githubWarning: String?
    /// Set when the process needs nothing from GitHub: where the requirements are switched on and what they need.
    var enableHint: String?

    /// `acceptanceStep` is false when the transitions have no step from one completed status to another: a flow whose only completed
    /// status is Done is finished by its delivery evidence, and nobody accepts anything afterwards.
    /// `githubEnabled` is whether GitHub is connected in Settings (`GitHubSettings.enabled`); the default is the cheerful case, so a
    /// caller that does not know raises no warning.
    static func make(_ variant: RuleVariant, definition: DefinitionOfDone?, acceptanceStep: Bool = true, githubEnabled: Bool = true) -> WorkflowDone {
        let marks = [pullRequestMark(variant), checksMark(variant), releaseMark(variant), acceptanceMark(variant, acceptanceStep: acceptanceStep)]
        let needs = githubNeeds(variant)
        return WorkflowDone(processID: variant.id, processName: variant.name, marks: marks, sentence: doneSentence(variant, acceptanceStep: acceptanceStep),
                            warnings: definition.map { mismatches(variant, $0) } ?? [],
                            githubWarning: needs.isEmpty || githubEnabled ? nil : githubWarning(variant, needs),
                            enableHint: needs.isEmpty ? enableHint(variant) : nil)
    }

    // MARK: Marks

    private static func pullRequestMark(_ variant: RuleVariant) -> Mark {
        let required = variant.integration == .pullRequest
        return Mark(name: "Pull request", required: required,
                    detail: required ? "Every unit of work is a pull request that GitHub confirms merged"
                                     : "A direct commit to the default branch counts, and so does a merged pull request")
    }

    private static func checksMark(_ variant: RuleVariant) -> Mark {
        Mark(name: "CI checks", required: variant.checks, detail: variant.checks ? "The required checks passed" : "No checks are required")
    }

    private static func releaseMark(_ variant: RuleVariant) -> Mark {
        switch variant.delivery {
        case .none:
            return Mark(name: "Release", required: false, detail: "No release or delivery event is required")
        case .githubRelease:
            return Mark(name: "Release", required: true, detail: "A GitHub release that contains the work is published")
        case .humanConfirmed(let name):
            let event = name.trimmingCharacters(in: .whitespaces)
            let who = variant.confirmer == .personOrAI ? "A person, or an AI with its evidence, confirms" : "A person confirms"
            return Mark(name: "Delivery event", required: true, detail: event.isEmpty ? "\(who) the delivery event" : "\(who): \(event)")
        }
    }

    private static func acceptanceMark(_ variant: RuleVariant, acceptanceStep: Bool) -> Mark {
        let detail: String
        if !acceptanceStep {
            detail = "These transitions have no acceptance step"
        } else if variant.acceptance == .humanOnly {
            detail = "Only a person accepts"
        } else {
            detail = "A person accepts, or an AI with its evidence and every criterion ticked"
        }
        return Mark(name: "Acceptance", required: acceptanceStep, detail: detail)
    }

    // MARK: GitHub

    /// What the process asks of GitHub, by the name of the thing and the control of the Processes page that switches it on or off.
    struct GitHubNeed: Equatable, Sendable {
        var what: String
        var control: String
    }

    static func githubNeeds(_ variant: RuleVariant) -> [GitHubNeed] {
        var needs: [GitHubNeed] = []
        if variant.integration == .pullRequest { needs.append(GitHubNeed(what: "a merged pull request", control: "Reaches the branch")) }
        if variant.checks { needs.append(GitHubNeed(what: "passing checks", control: "Checks must pass")) }
        if variant.delivery == .githubRelease { needs.append(GitHubNeed(what: "a published GitHub release", control: "Delivery event")) }
        return needs
    }

    private static func list(_ items: [String]) -> String {
        items.count > 1 ? items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1] : (items.first ?? "")
    }

    private static func githubWarning(_ variant: RuleVariant, _ needs: [GitHubNeed]) -> String {
        "This process needs \(list(needs.map(\.what))) from GitHub, but GitHub is not connected, so work cannot be completed under it. "
            + "Connect GitHub in Settings → GitHub, or switch the requirement off in Processes → \(variant.name): \(list(needs.map { "“" + $0.control + "”" }))."
    }

    private static func enableHint(_ variant: RuleVariant) -> String {
        "Nothing here needs GitHub. To require a merged pull request, passing checks or a published release, open Processes → \(variant.name) "
            + "and set “Reaches the branch”, “Checks must pass” and “Delivery event”; connect GitHub in Settings → GitHub first, or they cannot be judged."
    }

    private static func doneSentence(_ variant: RuleVariant, acceptanceStep: Bool) -> String {
        var parts: [String] = []
        parts.append(variant.integration == .pullRequest ? "a merged pull request" : "the work on the default branch")
        if variant.checks { parts.append("passing checks") }
        if let delivery = deliveryWords(variant) { parts.append(delivery) }
        let joined = list(parts)
        guard acceptanceStep else { return "Done here means \(joined)." }
        let accepted = variant.acceptance == .humanOnly ? "accepted by a person" : "accepted by a person or an AI with evidence"
        return "Done here means \(joined), then \(accepted)."
    }

    private static func deliveryWords(_ variant: RuleVariant) -> String? {
        switch variant.delivery {
        case .none: return nil
        case .githubRelease: return "a published GitHub release"
        case .humanConfirmed(let name):
            let event = name.trimmingCharacters(in: .whitespaces)
            let who = variant.confirmer == .personOrAI ? "a confirmation by a person or an AI with evidence" : "a person's confirmation"
            return event.isEmpty ? "a confirmed delivery event" : "\(who): \(event)"
        }
    }

    /// The differences between the process and the project's Definition of Done. "Ask me" items are left alone: they are a question,
    /// not a requirement either way.
    static func mismatches(_ variant: RuleVariant, _ definition: DefinitionOfDone) -> [String] {
        func mode(_ id: String) -> DoneMode? { definition.items.first { $0.id == id }?.mode }
        var out: [String] = []
        if mode("pr") == .require, variant.integration == .directToMain {
            out.append("The Definition of Done requires a pull request, but this process also accepts a direct commit to the default branch.")
        }
        if mode("pr") == .skip, variant.integration == .pullRequest {
            out.append("The Definition of Done skips the pull request, but this process requires one.")
        }
        if mode("ci") == .require, !variant.checks {
            out.append("The Definition of Done requires green CI, but this process does not require checks.")
        }
        if mode("ci") == .skip, variant.checks {
            out.append("The Definition of Done skips CI, but this process requires checks to pass.")
        }
        if mode("deploy") == .require, variant.delivery == .none {
            out.append("The Definition of Done requires a build and deploy, but this process has no delivery event.")
        }
        return out
    }

    // MARK: Where in the transitions

    /// The steps where delivery is judged and where the result is accepted, as the transition table of a type or process has them.
    struct Steps: Equatable, Sendable {
        /// "Implementing → Implemented": the work reaches a completed status, with the delivery evidence.
        var delivery: String?
        /// "Implemented → Verified"; nil when the flow has no acceptance step.
        var acceptance: String?
    }

    static func steps(in definition: IssueLifecycleDefinition) -> Steps {
        func title(_ id: String) -> String { definition.status(id)?.title ?? id }
        func order(_ ids: Set<String>) -> [String] { definition.statusIDs.filter { ids.contains($0) } }
        func text(_ rule: LifecycleRule) -> String {
            // Work under way is where delivery is judged; a step that also starts earlier (from Ready) is still named by where work is.
            let all = order(rule.from)
            let active = all.filter { definition.role(of: $0) == .active }
            let sources = active.isEmpty ? all : active
            let shown = sources.count > 2 ? "\(title(sources[0])) and \(sources.count - 1) more" : sources.map(title).joined(separator: ", ")
            return "\(shown) → \(title(rule.to))"
        }
        let completion = definition.rules.first { $0.kind == .completion && $0.needs[.system] != nil } ?? definition.rules.first { $0.kind == .completion }
        let acceptance = definition.rules.first { $0.kind == .acceptance }
        return Steps(delivery: completion.map(text), acceptance: acceptance.map(text))
    }
}
