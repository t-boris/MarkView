import Foundation

/// The agents of a managed run.
struct CockpitManagedAgents {
    var implementer: String
    var reviewer: String
    /// An agent that is neither the implementer nor the reviewer reviews at the same time as the reviewer (REQ-008); nil keeps a
    /// single review.
    var secondReviewer: String? = nil
    /// The agents that may delegate independent work to their own subagents.
    var delegation: Set<String>
}

extension CockpitManagedRun {
    // MARK: Composing the plan

    /// The label of a managed run's group of reviews.
    static let reviewGroup = "review"

    /// A managed plan whose "Parallel steps" switch went off reviews once (REQ-007): the second review goes, and so does every label.
    static func keepOneReview(_ steps: inout [CockpitStep]) {
        let reviews = steps.indices.filter { steps[$0].kind == .review }
        for index in reviews.dropFirst().reversed() where steps[index].groupLabel == reviewGroup { steps.remove(at: index) }
        for index in steps.indices { steps[index].parallelGroup = nil }
    }

    /// The plan of a managed run: the branch, the planner's implementation steps, then the version, tests, an independent review, fixes
    /// and their re-verification, the pull request, CI, merge, release, the other checklist items and a final verification. An item
    /// set to Skip adds nothing; an item set to Ask me waits for the person; the Require items the agents keep throughout (records,
    /// issues, commits) become instructions of every step and success criteria.
    static func compose(work: [CockpitStep], criteria: [String], feature: CockpitFeatureContext,
                        agents: CockpitManagedAgents) -> (steps: [CockpitStep], criteria: [String]) {
        var composer = CockpitPlanComposer(feature: feature, agents: agents)
        composer.addBranch()
        composer.addWork(work)
        composer.addPreparation()
        composer.addReviews()
        composer.addRepairs()
        composer.addPullRequestAndChecks()
        composer.addMergeAndRelease()
        composer.addChecklist()
        composer.addFinalVerification()
        return (composer.steps, composer.criteria(adding: criteria))
    }
}

/// Builds the steps of a managed run in their order.
private struct CockpitPlanComposer {
    /// One step MarkView adds; `item` is the checklist item it delivers.
    struct Added {
        var kind: CockpitStepKind
        var item: String?
        var title: String
        var agent: String
        var assignment: String
        var condition: String
        var recovery: CockpitStepRecovery? = nil
    }

    let feature: CockpitFeatureContext
    let agents: CockpitManagedAgents
    private(set) var steps: [CockpitStep] = []

    private var done: DefinitionOfDone { feature.done }
    private var featureName: String { "the feature in \(feature.folder)" }
    private func mode(_ id: String) -> DoneMode { done.mode(of: id) ?? .skip }
    private func instruction(_ id: String) -> String { done.items.first { $0.id == id }?.instruction ?? "" }

    private var standingText: String {
        let standing = ["records", "issues", "commit"]
            .compactMap { id in done.items.first { $0.id == id } }
            .filter { $0.mode == .require }
        return standing.isEmpty ? "" : "\n\nThroughout this step: " + standing.map(\.instruction).joined(separator: " ")
    }

    private mutating func add(_ added: Added) {
        let asks = added.item.map { mode($0) == .ask } ?? false
        var step = CockpitStep(title: added.title, agent: added.agent, assignment: added.assignment + standingText,
                               completionCondition: added.condition, isPrerequisite: true, kind: added.kind, doneItem: added.item,
                               asksFirst: asks ? true : nil, recovery: added.recovery)
        // The review, the fixes of its findings and their re-verification are lists of independent checks or fixes: their agent
        // may run them in parallel with its own subagents when it has a mechanism and delegation is allowed.
        if [.review, .fix, .reverify].contains(added.kind), agents.delegation.contains(added.agent) { step.delegate = true }
        steps.append(step)
    }

    mutating func addBranch() {
        guard mode("branch") != .skip else { return }
        let branch = feature.branch
        add(Added(kind: .branch, item: "branch", title: "Branch \(branch) from origin/main", agent: agents.implementer,
                  assignment: instruction("branch") + " Use the branch \(branch); if it exists already, check it out and keep its commits.",
                  condition: "The checkout is on \(branch), which contains origin/main."))
    }

    mutating func addWork(_ work: [CockpitStep]) {
        for var step in work {
            step.kind = .work
            // Implementation steps write, so none runs beside another (DEC-002).
            step.parallelGroup = nil
            step.assignment += standingText
            if step.delegate == true, !agents.delegation.contains(step.agent) { step.delegate = nil }
            steps.append(step)
        }
    }

    /// The version is bumped before anything is checked: the tests, the reviews and the re-verification then examine the revision
    /// that is delivered, and no commit of the plan's own comes between the last verification and the merge or release.
    mutating func addPreparation() {
        if mode("version") != .skip {
            add(Added(kind: .version, item: "version", title: "Bump the version", agent: agents.implementer,
                      assignment: instruction("version"), condition: "The version is bumped by the project's rules and committed."))
        }
        if mode("tests") != .skip {
            add(Added(kind: .tests, item: "tests", title: "Run the tests and the build", agent: agents.implementer,
                      assignment: instruction("tests") + " Report the commands you ran and their results as evidence.",
                      condition: "The project's automated tests and build pass at the current revision, with the commands and results reported."))
        }
    }

    mutating func addReviews() {
        let second = [agents.secondReviewer].compactMap { $0 }.filter { $0 != agents.reviewer && $0 != agents.implementer }
        let reviewers = [agents.reviewer] + second
        for (number, agent) in reviewers.enumerated() {
            add(Added(kind: .review, item: nil, title: number == 0 ? "Independent review" : "Second independent review", agent: agent,
                      assignment: "Review the changes on \(feature.branch) against origin/main for \(featureName): its acceptance criteria and the project's mandatory rules "
                          + "(AGENTS.md, CLAUDE.md, the project workflow). Do not change files. Report each confirmed violation in findings, naming the "
                          + "violated acceptance criterion or rule (basis \"criterion\" or \"rule\") in its own words. Report passed when the review is complete, "
                          + "whether or not it found violations.",
                      condition: "Every change was reviewed and every confirmed violation is reported as a finding."))
            // The reviews run at the same time: each examines the same revision and neither changes files (REQ-008).
            if reviewers.count > 1 { steps[steps.count - 1].parallelGroup = CockpitManagedRun.reviewGroup }
        }
    }

    mutating func addRepairs() {
        add(Added(kind: .fix, item: nil, title: "Fix the review findings", agent: agents.implementer,
                  assignment: "Fix every open review finding of this run, from every review. For each, report a findingChecks entry "
                      + "with its id, whether it is fixed and the evidence. If there are none, report passed and say so.",
                  condition: "Every open finding is fixed, with evidence, or reported as not fixed."))
        add(Added(kind: .reverify, item: nil, title: "Verify the changes again", agent: agents.reviewer,
                  assignment: "Run the tests again at the current revision and check every review finding of this run again at that revision. Report a "
                      + "findingChecks entry for every finding, with whether it is fixed and the evidence.",
                  condition: "The tests pass at the current revision and every finding was checked at it."))
    }

    mutating func addPullRequestAndChecks() {
        let branch = feature.branch
        if mode("pr") != .skip {
            add(Added(kind: .pullRequest, item: "pr", title: "Open the pull request", agent: agents.implementer,
                      assignment: instruction("pr") + " Use the branch \(branch).",
                      condition: "A pull request from \(branch) exists, with a description and a test plan."))
        }
        if mode("ci") != .skip {
            // The step only checks (DEC-036); a failed check is repaired by its bounded recovery, which may write (DEC-037).
            add(Added(kind: .checks, item: "ci", title: "CI is green", agent: agents.implementer,
                      assignment: instruction("ci") + " This step only checks: if a check fails, do not change files in this step; "
                          + "report each failing check (name, link, log excerpt) as the blocker. Cockpit then runs a bounded repair on \(branch) and checks again.",
                      condition: "Every check of the pull request's head commit has passed.", recovery: .ciRepair(branch: branch)))
        }
    }

    mutating func addMergeAndRelease() {
        if mode("merge") != .skip {
            add(Added(kind: .merge, item: "merge", title: "Merge the pull request", agent: agents.implementer,
                      assignment: instruction("merge"), condition: "The pull request is merged and main contains the work."))
        }
        if mode("deploy") != .skip {
            add(Added(kind: .release, item: "deploy", title: "Build and release", agent: agents.implementer,
                      assignment: instruction("deploy") + " Report the release or deployment and its version as evidence.",
                      condition: "The release or deployment that contains the merged work exists and its version is reported."))
        }
    }

    mutating func addChecklist() {
        let handled: Set<String> = ["branch", "records", "issues", "tests", "commit", "pr", "ci", "merge", "version", "deploy"]
        for other in done.items where !handled.contains(other.id) && other.mode != .skip {
            add(Added(kind: .checklist, item: other.id, title: other.title.isEmpty ? "Checklist item" : other.title,
                      agent: agents.implementer, assignment: other.instruction,
                      condition: "Done as described, with evidence: \(other.title)"))
        }
    }

    mutating func addFinalVerification() {
        add(Added(kind: .final, item: nil, title: "Verify the delivery", agent: agents.reviewer,
                  assignment: "Check every success criterion against the prior results and the project's current state, and report criteriaResults for each.",
                  condition: "Every success criterion is evaluated with evidence."))
    }

    /// The planner's criteria and the required items of the Definition of Done.
    func criteria(adding planned: [String]) -> [String] {
        let required = done.items.filter { $0.mode == .require }.map { "Definition of Done — \($0.title.isEmpty ? $0.instruction : $0.title)" }
        return planned + required.filter { !planned.contains($0) }
    }
}
