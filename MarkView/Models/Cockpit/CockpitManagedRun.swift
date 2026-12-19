import Foundation

// A managed implementation run (agent-aware-implementation-runs, DEC-027, DEC-029, DEC-030): a Cockpit plan for one feature whose
// implementation steps the planner writes and whose delivery steps MarkView adds from the Definition of Done the person reviewed.
// What the run does next follows evidence: a step whose completion the checkout, GitHub or the run's own results already support is
// skipped, a scheduled "Ask me" action waits for the person, and merge and release wait while a confirmed review finding is
// unresolved for the revision to be delivered. Everything here is a value or a pure function; the probes and the agents live elsewhere.

/// What a step of a managed run is for. Steps the planner writes are `work`; MarkView adds the others.
enum CockpitStepKind: String, Codable, Equatable, Sendable, CaseIterable {
    case work, branch, version, tests, review, fix, reverify, pullRequest, checks, merge, release, checklist, final

    /// An action outside the checkout whose result MarkView reads back from git and GitHub.
    var isExternalDelivery: Bool { [.branch, .pullRequest, .checks, .merge, .release].contains(self) }
    /// An action that delivers the change: it waits while a confirmed review finding is unresolved (REQ-004).
    var isPublishing: Bool { self == .merge || self == .release }
    /// A step that belongs to delivery (shown in the run's delivery status), as opposed to writing the change.
    var isDelivery: Bool { self != .work }
    /// A step that checks the change rather than writing or delivering it: it may not change source or commit, so the reviewer and
    /// the verifiers stay independent of what they check (DEC-036). Every other step may change source and commit on the branch.
    var isVerification: Bool { [.tests, .review, .reverify, .checks, .final].contains(self) }
}

/// The feature a managed run implements and the checklist the person reviewed for it.
struct CockpitFeatureContext: Codable, Equatable {
    var slug: String
    var title: String
    /// The feature folder, relative to the project.
    var folder: String
    /// The branch the work is delivered from.
    var branch: String
    var done: DefinitionOfDone
    /// The checklist items the project's own delivery rules require (`ImplementationDeliveryRules.isMandatory`).
    var mandatory: [String]
    /// Where the checklist and the project's rules disagree; the person reconciles them before approval.
    var conflicts: [DeliveryConflict] = []
    /// The person read the conflicts and chose to run with the checklist as it is.
    var conflictsAcknowledged: Bool = false
    /// Optional approved worktree path for this feature run (nil uses the window's checkout or linked branch worktree) (REQ-004).
    var worktreePath: String? = nil

    static func branch(for slug: String) -> String { "feat/" + slug }
}

/// The person's answer to a scheduled "Ask me" action.
struct CockpitGateDecision: Codable, Equatable, Sendable {
    var stepID: UUID
    var approved: Bool
    var at: Date
}

/// A delivery action MarkView found already done when its step came up, without Cockpit's approval (REQ-002, REQ-004).
struct CockpitExternalCompletion: Codable, Equatable, Sendable {
    var stepID: UUID
    var evidence: String
    var at: Date
}

/// A confirmed finding of the independent review: what it violates, the revision it was found in, and how it was resolved.
struct CockpitReviewFinding: Codable, Equatable, Identifiable, Sendable {
    enum Basis: String, Codable, Sendable { case criterion, rule }
    enum State: String, Codable, Sendable { case open, fixed, accepted }
    struct Acceptance: Codable, Equatable, Sendable {
        var rationale: String
        var revision: String
        var at: Date
    }

    var id: String
    var title: String
    var detail: String
    /// An acceptance criterion of the feature, or a mandatory project rule (DEC-032 decides which may be accepted).
    var basis: Basis
    /// The violated criterion or rule, in its own words.
    var reference: String
    /// The revision the review examined.
    var revision: String
    var state: State = .open
    /// What shows that the fix works, and the revision it was verified at.
    var fixEvidence: String? = nil
    var verifiedRevision: String? = nil
    var acceptance: Acceptance? = nil

    /// Risk acceptance is permitted only for a finding against an acceptance criterion (DEC-032).
    var mayAcceptRisk: Bool { basis == .criterion }

    /// Whether the finding blocks merge and release of `revision`: a fix counts only once verified at that revision, an acceptance only
    /// for that revision (a later revision needs re-verification or a new acceptance). A revision in `sameSource` differs from
    /// `revision` only in the project's records (`CockpitDeliveryEvidence.sameSourceAsHead`), so what held for it holds still.
    func blocks(at revision: String?, sameSource: Set<String> = []) -> Bool {
        func holds(_ checked: String?) -> Bool { checked.map { $0 == revision || sameSource.contains($0) } ?? false }
        switch state {
        case .open: return true
        case .fixed: return !holds(verifiedRevision)
        case .accepted: return !holds(acceptance?.revision)
        }
    }

    /// A fix that was verified, or a risk that was accepted, at an earlier revision: nothing is left to repair, only to check again.
    func isStale(at revision: String?, sameSource: Set<String> = []) -> Bool { state != .open && blocks(at: revision, sameSource: sameSource) }
}

/// What a review step reported, before MarkView gives it an id and a revision.
struct CockpitReportedFinding: Codable, Equatable, Sendable {
    var title: String
    var detail: String
    var basis: CockpitReviewFinding.Basis
    var reference: String
}

/// A re-verification of one finding at the checkout's current revision.
struct CockpitFindingCheck: Codable, Equatable, Sendable {
    var id: String
    var fixed: Bool
    var evidence: String
}

/// Work a step handed to its agent's own subagents, as the step accounted for it.
struct CockpitDelegatedWork: Codable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable { case finished, stopped, outstanding }
    var work: String
    var outcome: Outcome
}

/// A process that may still write to the checkout after its step ended: started under the step's terminal and still alive.
struct CockpitProcessRecord: Codable, Equatable, Hashable, Sendable {
    var pid: Int32
    /// When the process started (seconds since 1970), so a reused process id is not taken for it.
    var started: Double
    var command: String
    /// The step whose agent left the process (`CockpitStep.id.uuidString`); absent in records saved before steps ran together.
    var step: String? = nil
}

/// What a managed run keeps besides the Cockpit's own record.
struct CockpitManagedState: Codable, Equatable {
    var decisions: [CockpitGateDecision] = []
    var findings: [CockpitReviewFinding] = []
    var external: [CockpitExternalCompletion] = []
    /// Processes of an interrupted or ended step not yet confirmed stopped: they block a retry (REQ-003).
    var delegates: [CockpitProcessRecord] = []
    /// The checkout's revision when each step last passed, by step id.
    var revisions: [String: String] = [:]
    /// The feature was recorded as started when the first step of the run began (REQ-001).
    var implementationStarted = false
    /// The worktree path, branch, and HEAD last observed by delivery probing (REQ-004).
    var worktreePath: String? = nil
    var observedBranch: String? = nil
    var observedHead: String? = nil
    /// Qualifying environment verification evidence attached to the release criterion (DEC-002).
    var environmentVerification: CockpitEnvironmentVerificationEvidence? = nil
    /// The delivery revision (PR merge commit, PR head, or branch HEAD) last observed by delivery probing.
    var observedDeliveryRevision: String? = nil
    /// The delivery steps this run went back to re-verification for by itself, once each (DEC-040).
    var returnedToVerification: [String]? = nil

    /// The processes step `step` left behind when it ended. They replace the recorded ones, except those of the other members of its
    /// group (`group`), which ended or end on their own.
    mutating func setDelegates(_ survivors: [CockpitProcessRecord], of step: String, group: [String]?) {
        let others = group.map { members in delegates.filter { $0.step.map { $0 != step && members.contains($0) } ?? false } } ?? []
        delegates = others + survivors.map { var record = $0; record.step = step; return record }
    }

    func decision(for stepID: UUID) -> CockpitGateDecision? { decisions.last { $0.stepID == stepID } }

    mutating func decide(_ stepID: UUID, approved: Bool, at now: Date = Date()) {
        decisions.removeAll { $0.stepID == stepID }
        decisions.append(CockpitGateDecision(stepID: stepID, approved: approved, at: now))
    }

    /// Findings a review step reported are recorded against the revision it examined, numbered on from the run's last one.
    mutating func addFindings(_ reported: [CockpitReportedFinding], revision: String) {
        var next = (findings.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1
        for item in reported where !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            findings.append(CockpitReviewFinding(id: "R\(next)", title: item.title, detail: item.detail, basis: item.basis,
                                                 reference: item.reference, revision: revision))
            next += 1
        }
    }

    /// A fix or re-verification step checked findings at `revision`. Only a re-verification makes a fix count (`verified`).
    mutating func apply(_ checks: [CockpitFindingCheck], revision: String, verified: Bool) {
        for check in checks {
            guard let index = findings.firstIndex(where: { $0.id == check.id }) else { continue }
            if check.fixed {
                findings[index].state = .fixed
                findings[index].fixEvidence = check.evidence
                if verified { findings[index].verifiedRevision = revision }
            } else if findings[index].state == .fixed {
                findings[index].state = .open
                findings[index].verifiedRevision = nil
            }
        }
    }

    enum AcceptanceFailure: Error, Equatable { case unknown, notPermitted, noRationale, noRevision }

    /// The person accepted the risk of one finding for one revision (DEC-029, DEC-032).
    mutating func acceptRisk(_ id: String, rationale: String, revision: String?, at now: Date = Date()) throws {
        guard let index = findings.firstIndex(where: { $0.id == id }) else { throw AcceptanceFailure.unknown }
        guard findings[index].mayAcceptRisk else { throw AcceptanceFailure.notPermitted }
        let reason = rationale.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else { throw AcceptanceFailure.noRationale }
        guard let revision, !revision.isEmpty else { throw AcceptanceFailure.noRevision }
        findings[index].state = .accepted
        findings[index].acceptance = CockpitReviewFinding.Acceptance(rationale: reason, revision: revision, at: now)
    }

    func blockingFindings(at revision: String?, sameSource: Set<String> = []) -> [CockpitReviewFinding] {
        findings.filter { $0.blocks(at: revision, sameSource: sameSource) }
    }

    /// The revisions this run holds evidence for: where a step passed, a fix was verified or a risk accepted. The delivery probe
    /// compares them with the checkout's revision (`CockpitDeliveryProbe.sameSource`).
    var evidenceRevisions: Set<String> {
        Set(Array(revisions.values) + findings.compactMap(\.verifiedRevision) + findings.compactMap { $0.acceptance?.revision }).filter { !$0.isEmpty }
    }

    /// The findings an agent of a fix or re-verification step works from, with the ids its report names (`markview_cockpit_findings`).
    func findingsList() -> String {
        guard !findings.isEmpty else { return "This run has no review findings." }
        func status(_ finding: CockpitReviewFinding) -> String {
            switch finding.state {
            case .open: return "open"
            case .fixed: return finding.verifiedRevision.map { "fixed, verified at \(String($0.prefix(9)))" } ?? "fixed, not yet verified"
            case .accepted: return "risk accepted by the owner" + (finding.acceptance.map { " for \(String($0.revision.prefix(9)))" } ?? "")
            }
        }
        let open = findings.filter { $0.state == .open }.count
        let header = "\(findings.count) review finding(s) in this run, \(open) open. Report a findingChecks entry with the id of each one you fixed or checked."
        return ([header] + findings.map { finding in
            var lines = ["\(finding.id) [\(status(finding))] \(finding.title)",
                         "  Violates (\(finding.basis == .criterion ? "acceptance criterion" : "project rule")): \(finding.reference)",
                         "  Found at \(String(finding.revision.prefix(9))): \(finding.detail)"]
            if let evidence = finding.fixEvidence, !evidence.isEmpty { lines.append("  Fix evidence: \(evidence)") }
            return lines.joined(separator: "\n")
        }).joined(separator: "\n\n")
    }
}

/// What git and GitHub say about the delivery of one branch now.
struct CockpitDeliveryEvidence: Equatable, Sendable {
    struct PullRequest: Equatable, Sendable {
        var number: Int
        var url: String
        /// OPEN, MERGED or CLOSED, as GitHub names them.
        var state: String
        var headSHA: String
        var mergeCommit: String?
    }
    enum Checks: String, Equatable, Sendable { case passed, failed, pending, none }

    var head: String?
    var currentBranch: String?
    var branchExists = false
    /// Whether GitHub answered; without it nothing about pull requests, checks or releases is known.
    var github = false
    var pullRequest: PullRequest?
    /// The checks of the pull request's head commit.
    var checks: Checks = .none
    /// A published release that contains the merge commit.
    var release: String?
    /// The filesystem path of the checkout/worktree that was actually probed (REQ-004).
    var checkoutPath: String? = nil
    /// Qualifying environment verification evidence for the run's target environment and delivery revision (DEC-002).
    var environmentVerification: CockpitEnvironmentVerificationEvidence? = nil
    /// The revisions of the run's evidence whose difference from `head` is only in the project's records (feature and bug files):
    /// a check made at one of them still holds at `head`.
    var sameSourceAsHead: Set<String> = []

    /// The revision delivered by this branch: PR merge commit when merged, else PR head SHA, else checkout HEAD.
    var deliveryRevision: String? {
        for candidate in [pullRequest?.mergeCommit, pullRequest?.headSHA, head] {
            if let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    static let unknown = CockpitDeliveryEvidence()
}

/// Whether current evidence supports a step's completion.
enum CockpitStepSupport: Equatable {
    case supported(String)
    case unsupported
    /// The state of an external action cannot be established; it stays pending (REQ-003).
    case uncertain(String)
}

enum CockpitManagedRun {
    /// Whether a step's agent may change source and commit: the steps that write or deliver the change (DEC-036), and the bounded
    /// recovery attempt of any step, which is the repair its verification then checks again (DEC-037), unless `readOnlyRecovery`
    /// keeps the recovery read-only (DEC-038). A verification step may not, whatever Fix bugs says (BUG-132).
    static func changeRule(for kind: CockpitStepKind, recoveryAttempt: Int?, readOnlyRecovery: Bool = false) -> CockpitStepAudit.ChangeRule {
        if readOnlyRecovery { return .forbidden }
        return !kind.isVerification || recoveryAttempt != nil ? .allowed : .forbidden
    }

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
    /// `secondReviewer`, an agent that is neither the implementer nor `reviewer`, reviews at the same time as `reviewer` (REQ-008):
    /// nil keeps a single review.
    static func compose(work: [CockpitStep], criteria: [String], feature: CockpitFeatureContext, implementer: String, reviewer: String,
                        secondReviewer: String? = nil, delegation: Set<String>) -> (steps: [CockpitStep], criteria: [String]) {
        let done = feature.done
        func mode(_ id: String) -> DoneMode { done.mode(of: id) ?? .skip }
        func item(_ id: String) -> DoneItem? { done.items.first { $0.id == id } }
        let standing = ["records", "issues", "commit"].compactMap(item).filter { $0.mode == .require }
        let standingText = standing.isEmpty ? "" : "\n\nThroughout this step: " + standing.map(\.instruction).joined(separator: " ")
        var steps: [CockpitStep] = []
        func add(_ kind: CockpitStepKind, _ itemID: String?, title: String, agent: String, assignment: String, condition: String,
                 recovery: CockpitStepRecovery? = nil) {
            let asks = itemID.map { mode($0) == .ask } ?? false
            var step = CockpitStep(title: title, agent: agent, assignment: assignment + standingText, completionCondition: condition,
                                   isPrerequisite: true, kind: kind, doneItem: itemID, asksFirst: asks ? true : nil, recovery: recovery)
            // The review, the fixes of its findings and their re-verification are lists of independent checks or fixes: their agent
            // may run them in parallel with its own subagents when it has a mechanism and delegation is allowed.
            if [.review, .fix, .reverify].contains(kind), delegation.contains(agent) { step.delegate = true }
            steps.append(step)
        }
        let branch = feature.branch
        if mode("branch") != .skip {
            add(.branch, "branch", title: "Branch \(branch) from origin/main", agent: implementer,
                assignment: (item("branch")?.instruction ?? "") + " Use the branch \(branch); if it exists already, check it out and keep its commits.",
                condition: "The checkout is on \(branch), which contains origin/main.")
        }
        for var step in work {
            step.kind = .work
            // Implementation steps write, so none runs beside another (DEC-002).
            step.parallelGroup = nil
            step.assignment += standingText
            if step.delegate == true, !delegation.contains(step.agent) { step.delegate = nil }
            steps.append(step)
        }
        let feature = "the feature in \(feature.folder)"
        // The version is bumped before anything is checked: the tests, the reviews and the re-verification then examine the revision
        // that is delivered, and no commit of the plan's own comes between the last verification and the merge or release.
        if mode("version") != .skip {
            add(.version, "version", title: "Bump the version", agent: implementer, assignment: item("version")?.instruction ?? "",
                condition: "The version is bumped by the project's rules and committed.")
        }
        if mode("tests") != .skip {
            add(.tests, "tests", title: "Run the tests and the build", agent: implementer,
                assignment: (item("tests")?.instruction ?? "") + " Report the commands you ran and their results as evidence.",
                condition: "The project's automated tests and build pass at the current revision, with the commands and results reported.")
        }
        let reviewers = [reviewer] + [secondReviewer].compactMap { $0 }.filter { $0 != reviewer && $0 != implementer }
        for (number, agent) in reviewers.enumerated() {
            add(.review, nil, title: number == 0 ? "Independent review" : "Second independent review", agent: agent,
                assignment: "Review the changes on \(branch) against origin/main for \(feature): its acceptance criteria and the project's mandatory rules "
                    + "(AGENTS.md, CLAUDE.md, the project workflow). Do not change files. Report each confirmed violation in findings, naming the "
                    + "violated acceptance criterion or rule (basis \"criterion\" or \"rule\") in its own words. Report passed when the review is complete, "
                    + "whether or not it found violations.",
                condition: "Every change was reviewed and every confirmed violation is reported as a finding.")
            // The reviews run at the same time: each examines the same revision and neither changes files (REQ-008).
            if reviewers.count > 1 { steps[steps.count - 1].parallelGroup = Self.reviewGroup }
        }
        add(.fix, nil, title: "Fix the review findings", agent: implementer,
            assignment: "Fix every open review finding of this run, from every review. For each, report a findingChecks entry "
                + "with its id, whether it is fixed and the evidence. If there are none, report passed and say so.",
            condition: "Every open finding is fixed, with evidence, or reported as not fixed.")
        add(.reverify, nil, title: "Verify the changes again", agent: reviewer,
            assignment: "Run the tests again at the current revision and check every review finding of this run again at that revision. Report a "
                + "findingChecks entry for every finding, with whether it is fixed and the evidence.",
            condition: "The tests pass at the current revision and every finding was checked at it.")
        if mode("pr") != .skip {
            add(.pullRequest, "pr", title: "Open the pull request", agent: implementer,
                assignment: (item("pr")?.instruction ?? "") + " Use the branch \(branch).",
                condition: "A pull request from \(branch) exists, with a description and a test plan.")
        }
        if mode("ci") != .skip {
            // The step only checks (DEC-036); a failed check is repaired by its bounded recovery, which may write (DEC-037).
            add(.checks, "ci", title: "CI is green", agent: implementer,
                assignment: (item("ci")?.instruction ?? "") + " This step only checks: if a check fails, do not change files in this step; "
                    + "report each failing check (name, link, log excerpt) as the blocker. Cockpit then runs a bounded repair on \(branch) and checks again.",
                condition: "Every check of the pull request's head commit has passed.", recovery: .ciRepair(branch: branch))
        }
        if mode("merge") != .skip {
            add(.merge, "merge", title: "Merge the pull request", agent: implementer, assignment: item("merge")?.instruction ?? "",
                condition: "The pull request is merged and main contains the work.")
        }
        if mode("deploy") != .skip {
            add(.release, "deploy", title: "Build and release", agent: implementer,
                assignment: (item("deploy")?.instruction ?? "") + " Report the release or deployment and its version as evidence.",
                condition: "The release or deployment that contains the merged work exists and its version is reported.")
        }
        let handled: Set<String> = ["branch", "records", "issues", "tests", "commit", "pr", "ci", "merge", "version", "deploy"]
        for other in done.items where !handled.contains(other.id) && other.mode != .skip {
            add(.checklist, other.id, title: other.title.isEmpty ? "Checklist item" : other.title, agent: implementer,
                assignment: other.instruction, condition: "Done as described, with evidence: \(other.title)")
        }
        let required = done.items.filter { $0.mode == .require }.map { "Definition of Done — \($0.title.isEmpty ? $0.instruction : $0.title)" }
        let allCriteria = criteria + required.filter { !criteria.contains($0) }
        add(.final, nil, title: "Verify the delivery", agent: reviewer,
            assignment: "Check every success criterion against the prior results and the project's current state, and report criteriaResults for each.",
            condition: "Every success criterion is evaluated with evidence.")
        return (steps, allCriteria)
    }

    // MARK: Evidence

    /// Whether current evidence supports `step`'s completion: for steps in the checkout, a result of this run at the current revision;
    /// for delivery actions, what git and GitHub say.
    static func support(for step: CockpitStep, in plan: [CockpitStep] = [], feature: CockpitFeatureContext, results: [CockpitRun.StepResult],
                        managed: CockpitManagedState, delivery: CockpitDeliveryEvidence) -> CockpitStepSupport {
        let passed = results.last { $0.stepID == step.id }?.passed == true
        func isCurrent(_ revision: String?) -> Bool {
            guard let revision, let head = delivery.head else { return false }
            return revision == head || delivery.sameSourceAsHead.contains(revision)
        }
        let atHead = passed && isCurrent(managed.revisions[step.id.uuidString])
        // Once the work is merged, a check of the branch gates nothing more: only an open finding still asks for work.
        let merged = delivery.pullRequest?.state == "MERGED"
        switch step.kind ?? .work {
        case .work, .review, .version:
            return passed ? .supported("Passed in this run.") : .unsupported
        case .checklist:
            if managed.decision(for: step.id)?.approved == false { return .supported("Declined by you.") }
            return passed ? .supported("Passed in this run.") : .unsupported
        case .tests:
            if atHead { return .supported("Passed at the current revision.") }
            // The re-verification runs the tests again, so its pass at the current revision stands for them.
            let reverified = plan.contains { later in
                later.kind == .reverify && results.last { $0.stepID == later.id }?.passed == true && isCurrent(managed.revisions[later.id.uuidString])
            }
            if reverified { return .supported("The re-verification ran the tests at the current revision.") }
            return passed && merged ? .supported("Passed in this run; the work is merged.") : .unsupported
        case .reverify:
            if atHead { return .supported("Passed at the current revision.") }
            return passed && merged ? .supported("Passed in this run; the work is merged.") : .unsupported
        case .final:
            return atHead ? .supported("Passed at the current revision.") : .unsupported
        case .fix:
            return managed.findings.contains { $0.state == .open } || !passed && results.contains(where: { $0.stepID == step.id }) ? .unsupported
                : .supported(managed.findings.isEmpty ? "No review findings to fix." : "No open review finding.")
        case .branch:
            guard let current = delivery.currentBranch else { return .unsupported }
            if current == feature.branch {
                if let path = delivery.checkoutPath, !path.isEmpty {
                    return .supported("The worktree (\(path)) is on \(feature.branch).")
                }
                return .supported("The checkout is on \(feature.branch).")
            }
            return .unsupported
        case .pullRequest:
            guard delivery.github else { return .uncertain("GitHub did not answer, so whether the pull request exists is unknown.") }
            guard let pr = delivery.pullRequest, pr.state != "CLOSED" else { return .unsupported }
            return .supported("Pull request #\(pr.number) exists: \(pr.url)")
        case .checks:
            guard delivery.github else { return .uncertain("GitHub did not answer, so the checks are unknown.") }
            guard let pr = delivery.pullRequest, delivery.checks == .passed, pr.headSHA == delivery.head || pr.state == "MERGED" else { return .unsupported }
            return .supported("Every check of \(String(pr.headSHA.prefix(9))) passed (pull request #\(pr.number)).")
        case .merge:
            guard delivery.github else { return .uncertain("GitHub did not answer, so whether the pull request is merged is unknown.") }
            guard let pr = delivery.pullRequest, pr.state == "MERGED" else { return .unsupported }
            return .supported("Pull request #\(pr.number) is merged" + (pr.mergeCommit.map { " as \(String($0.prefix(9)))." } ?? "."))
        case .release:
            let envSuffix = delivery.environmentVerification.map { " " + $0.summary } ?? ""
            if let tag = delivery.release { return .supported("Release \(tag) contains the merged work.\(envSuffix)") }
            return passed ? .supported("Passed in this run.\(envSuffix)") : .unsupported
        }
    }

    /// Where a managed run starts or resumes: the first step whose completion current evidence does not support, with the reasons the
    /// steps before it are skipped (DEC-027, over Cockpit DEC-016). An uncertain step is not skipped: it stays pending.
    static func firstUnsupported(plan: CockpitPlan, results: [CockpitRun.StepResult], managed: CockpitManagedState,
                                 delivery: CockpitDeliveryEvidence) -> (index: Int, skipped: [String]) {
        guard let feature = plan.feature else { return (0, []) }
        var skipped: [String] = []
        for (index, step) in plan.steps.enumerated() {
            guard case .supported(let reason) = support(for: step, in: plan.steps, feature: feature, results: results, managed: managed, delivery: delivery) else {
                return (index, skipped)
            }
            skipped.append("\(index + 1). \(step.title): \(reason)")
        }
        return (plan.steps.count, skipped)
    }

    /// Whether a review that passed in this run still stands when the run comes to its step again (a continued run starts at an
    /// earlier step): it does while no implementation step has run since. Its findings are then fixed and verified one by one; a
    /// second full review of the same work reports new findings each time, so the run would never reach delivery.
    static func reviewStands(_ step: CockpitStep, plan: [CockpitStep], results: [CockpitRun.StepResult]) -> Bool {
        guard step.kind == .review, let reviewed = results.lastIndex(where: { $0.stepID == step.id && $0.passed && $0.recoveryAttempt == nil }) else { return false }
        let work = Set(plan.filter { ($0.kind ?? .work) == .work }.map(\.id))
        return !results[(reviewed + 1)...].contains { work.contains($0.stepID) }
    }

    /// Whether a delivery step held back only by checks made before a source change sends the run back to re-verification by
    /// itself (DEC-040): every finding is fixed or accepted, and the run has not gone back for this step before. The second
    /// block of the same step waits for the person, so a run whose source keeps changing cannot circle.
    static func returnsToVerification(_ blocking: [CockpitReviewFinding], step: CockpitStep, revision: String?, sameSource: Set<String>,
                                      managed: CockpitManagedState) -> Bool {
        !blocking.isEmpty && blocking.allSatisfy { $0.isStale(at: revision, sameSource: sameSource) }
            && managed.returnedToVerification?.contains(step.id.uuidString) != true
    }

    /// What the gate of a merge or release says when review findings hold it back, and whether only a new check is missing.
    /// `returnsByItself`: the run goes back to re-verification without the person (`returnsToVerification`).
    static func blockedByFindings(_ blocking: [CockpitReviewFinding], step: CockpitStep, revision: String?, sameSource: Set<String>,
                                  returnsByItself: Bool = false) -> CockpitHostResult {
        let short = String((revision ?? "unknown").prefix(9))
        let stale = blocking.allSatisfy { $0.isStale(at: revision, sameSource: sameSource) }
        let list = blocking.prefix(40).map { "- \($0.id) \($0.title) (violates \($0.basis == .criterion ? "acceptance criterion" : "project rule"): \($0.reference))" }
            + (blocking.count > 40 ? ["- and \(blocking.count - 40) more"] : [])
        var result = CockpitHostResult(passed: false, detail: "", build: "")
        if stale {
            result.detail = "\(step.title) waits: the source changed after the review findings were verified, so \(blocking.count) of them have no check at revision \(short):\n"
                + list.joined(separator: "\n")
            result.neededInput = returnsByItself
                ? "Nothing: Cockpit runs the tests and Verify the changes again at \(short) by itself, without a new review, and then comes back to \(step.title)."
                : "Continue the run: Cockpit runs the tests and Verify the changes again at \(short), without a new review, and then comes back to \(step.title)."
        } else {
            result.detail = "\(step.title) is blocked by review findings without a verified fix or an accepted risk for revision \(short):\n" + list.joined(separator: "\n")
            result.neededInput = "Continue the run so that Fix the review findings and Verify the changes again handle them, or accept the risk of a finding against an acceptance criterion."
        }
        // No repair attempt of the delivery step can verify a finding: the run pauses at once instead of spending them.
        result.failureCause = .controlBlocked
        result.pauseForOwner = true
        return result
    }

    // MARK: Delivery status

    struct DeliveryLine: Equatable, Identifiable {
        enum State: Equatable { case done(String), external(String), declined(blocking: Bool), blocked(String), running, pending }
        var stepID: UUID
        var title: String
        var state: State
        var environmentVerification: CockpitEnvironmentVerificationEvidence? = nil
        var id: UUID { stepID }
    }

    /// Which delivery steps completed and which are pending or blocked (REQ-004 partial delivery).
    static func deliveryStatus(_ run: CockpitRun) -> [DeliveryLine] {
        guard let feature = run.plan.feature else { return [] }
        let managed = run.managed ?? CockpitManagedState()
        let qualifiedEnvVerification: CockpitEnvironmentVerificationEvidence? = {
            guard let ev = managed.environmentVerification,
                  ev.applies(toTarget: run.plan.controls.deployment, deliveryRevision: managed.observedDeliveryRevision) else {
                return nil
            }
            return ev
        }()
        return run.plan.steps.enumerated().compactMap { index, step in
            guard (step.kind ?? .work).isDelivery, step.kind != .final else { return nil }
            let record = run.steps.indices.contains(index) ? run.steps[index] : nil
            let state: DeliveryLine.State
            if let external = managed.external.last(where: { $0.stepID == step.id }) { state = .external(external.evidence) }
            else if managed.decision(for: step.id)?.approved == false {
                state = .declined(blocking: step.doneItem.map(feature.mandatory.contains) ?? false)
            } else if record?.status == .passed { state = .done(CockpitText.firstLine(record?.detail ?? "")) }
            else if record?.status == .running { state = .running }
            else if record?.status == .failed || record?.status == .interrupted {
                state = .blocked(CockpitText.firstLine(record?.detail ?? "").isEmpty ? "Interrupted." : CockpitText.firstLine(record?.detail ?? ""))
            } else { state = .pending }
            return DeliveryLine(
                stepID: step.id,
                title: step.title,
                state: state,
                environmentVerification: step.kind == .release ? qualifiedEnvVerification : nil
            )
        }
    }

    /// Applies newly probed delivery observations to `state`, replacing any stale environment verification evidence.
    static func applyObservedDelivery(_ delivery: CockpitDeliveryEvidence, to state: inout CockpitManagedState) {
        if let path = delivery.checkoutPath, !path.isEmpty { state.worktreePath = path }
        if let branch = delivery.currentBranch, !branch.isEmpty { state.observedBranch = branch }
        if let head = delivery.head, !head.isEmpty { state.observedHead = head }
        state.observedDeliveryRevision = delivery.deliveryRevision
        state.environmentVerification = delivery.environmentVerification
    }

    /// True when newly probed delivery observations differ from what is already stored in `previous`.
    static func observedDeliveryChanged(from previous: CockpitManagedState?, to delivery: CockpitDeliveryEvidence) -> Bool {
        previous?.worktreePath != delivery.checkoutPath
            || previous?.observedBranch != delivery.currentBranch
            || previous?.observedHead != delivery.head
            || previous?.observedDeliveryRevision != delivery.deliveryRevision
            || previous?.environmentVerification != delivery.environmentVerification
    }

    /// A managed run reports success only when the stated criteria are met and every mandatory and required delivery action is done.
    static func deliveryComplete(_ run: CockpitRun) -> Bool {
        guard let feature = run.plan.feature else { return true }
        for line in deliveryStatus(run) {
            switch line.state {
            case .done, .external: continue
            case .declined(let blocking):
                let step = run.plan.steps.first { $0.id == line.stepID }
                let required = step?.doneItem.flatMap { feature.done.mode(of: $0) } == .require
                if blocking || required { return false }
            default: return false
            }
        }
        return true
    }

    // MARK: Reports of a step

    /// What a step's report says it delegated, judged in every plan: delegation the step was not allowed, or delegated work left
    /// outstanding, fails it (REQ-002).
    static func checkDelegates(_ result: inout CockpitHostResult, allowed: Bool) {
        let delegated = result.delegates ?? []
        if !delegated.isEmpty, !allowed {
            result.passed = false
            result.detail += "\n\nThe step delegated work although delegation was not allowed for it:\n" + delegated.map { "- " + $0.work }.joined(separator: "\n")
        }
        let outstanding = delegated.filter { $0.outcome == .outstanding }
        if !outstanding.isEmpty {
            result.passed = false
            result.detail += "\n\nDelegated work is still outstanding, so the step cannot succeed:\n" + outstanding.map { "- " + $0.work }.joined(separator: "\n")
        }
    }

    /// What a managed step's report changes in the run: findings of a review, checks of a fix or re-verification, the revision it
    /// passed at.
    static func absorb(_ result: inout CockpitHostResult, step: CockpitStep, revision: String?, managed: inout CockpitManagedState) {
        let kind = step.kind ?? .work
        let revision = revision ?? ""
        if kind == .review, let reported = result.findings { managed.addFindings(reported, revision: revision) }
        if kind == .fix || kind == .reverify, let checks = result.findingChecks {
            // A check of the re-verification counts for its finding whether or not the whole step passed: a long list of findings
            // may arrive in several reports, and a later attempt then checks only the rest.
            managed.apply(checks, revision: revision, verified: kind == .reverify)
        }
        if kind == .reverify, result.passed {
            let unchecked = managed.findings.filter { $0.state != .accepted && $0.verifiedRevision != revision && $0.state != .open }
            if !unchecked.isEmpty {
                result.passed = false
                result.detail += "\n\nThese findings were not checked at the current revision: " + unchecked.map(\.id).joined(separator: ", ")
            }
        }
        if result.passed, !revision.isEmpty { managed.revisions[step.id.uuidString] = revision }
    }
}
