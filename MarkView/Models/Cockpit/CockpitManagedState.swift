import Foundation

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

    /// Whether the finding is still unsettled when the run ends: it is open, or its fix was never confirmed by a re-verification. The
    /// revision a fix was verified at is the question of merge and release (`blocks(at:)`), which were allowed at that revision; by
    /// the end of the run the revision has moved (the merge commit, the release), and no step after the merge verifies findings.
    var isUnsettled: Bool { state == .open || (state == .fixed && verifiedRevision == nil) }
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
