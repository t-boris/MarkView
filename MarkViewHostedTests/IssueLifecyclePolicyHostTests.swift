import Foundation
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testIssueLifecyclePolicy() {
        LifecyclePolicyChecks().run()
    }
}

/// One requested transition, with the evidence that goes with it.
private struct Ask {
    var kind: IssueKind = .feature
    let from: String
    let to: String
    let actor: LifecycleActor
    var reason: String?
    var force = false
    var start: StartEvidence?
    var delivery: DeliveryVerdict = .notCollected
    var acceptance: AcceptanceEvidence?
    var regression: RegressionEvidence?
    var cancellation: CancellationEvidence?

    var request: TransitionRequest {
        TransitionRequest(kind: kind, issue: kind == .feature ? "f" : "BUG-001", from: from, to: to, actor: actor, reason: reason, force: force,
                          evidence: LifecycleEvidence(start: start, delivery: delivery, acceptance: acceptance, regression: regression,
                                                      cancellation: cancellation))
    }
}

/// `LifecyclePolicy`: who may move an issue where, and on which evidence.
private struct LifecyclePolicyChecks: NamedChecks {
    let person = LifecycleActor.human("Boris")
    let agent = LifecycleActor.ai("claude-code", session: "s1")
    let app = LifecycleActor.system("MarkView")

    let handedOff = StartEvidence.handoff(tool: "Claude Code", at: Date())
    let delivered = DeliveryVerdict.complete(summary: ["PR #1 merged", "checks passed"])
    let notDelivered = DeliveryVerdict.incomplete(missing: ["PR #2 is not merged"])

    private func decision(_ ask: Ask) -> TransitionDecision { LifecyclePolicy.decide(ask.request) }
    func isAllowed(_ d: TransitionDecision) -> Bool { if case .allowed = d { return true } else { return false } }
    func isRejected(_ d: TransitionDecision) -> Bool { if case .rejected = d { return true } else { return false } }
    func rejection(_ d: TransitionDecision) -> Rejection? { if case .rejected(let r) = d { return r } else { return nil } }
    func bypassed(_ d: TransitionDecision) -> [LifecycleCondition]? { if case .overridden(_, let b) = d { return b } else { return nil } }
    func basisKind(_ d: TransitionDecision) -> TransitionKind? {
        switch d {
        case .allowed(let b), .overridden(let b, _): return b.kind
        default: return nil
        }
    }

    func run() {
        checkVocabulary()
        checkStarting()
        checkCompletion()
        checkOverrides()
        checkAcceptance()
        checkRegression()
        checkCancellation()
        checkSpecStages()
        checkUnknownState()
        checkRejectionsExplain()
        checkNextSteps()
    }

    private func checkVocabulary() {
        check("feature statuses are the existing vocabulary", LifecycleVocabulary.statuses(.feature) == FeatureVocabulary.featureStatuses)
        check("bug statuses are the existing vocabulary", LifecycleVocabulary.statuses(.bug) == ["open", "fixing", "fixed", "closed"])
        check("a bug status is not a feature status", isRejected(decision(Ask(kind: .bug, from: "open", to: "implementing", actor: person))))
        check("unknown target status is refused even when forced",
              isRejected(decision(Ask(from: "ready", to: "done", actor: person, reason: "x", force: true))))
        check("same status is no change", decision(Ask(from: "ready", to: "ready", actor: agent)) == .noChange)
        check("status text is normalised", isAllowed(decision(Ask(from: " Ready ", to: "IMPLEMENTING", actor: app, start: handedOff))))
    }

    private func checkStarting() {
        check("system starts on a recorded handoff", isAllowed(decision(Ask(from: "ready", to: "implementing", actor: app, start: handedOff))))
        check("handoff start is a start", basisKind(decision(Ask(from: "ready", to: "implementing", actor: app, start: handedOff))) == .start)
        check("no start evidence, no implementing", rejection(decision(Ask(from: "ready", to: "implementing", actor: app)))?.missing == [.startEvidence])
        check("a session attached counts as start evidence",
              isAllowed(decision(Ask(from: "ready", to: "implementing", actor: agent, start: .attached(session: "s1", at: Date())))))
        check("an AI without start evidence cannot start work", isRejected(decision(Ask(from: "ready", to: "implementing", actor: agent))))
        check("a person starting by hand without evidence is refused", isRejected(decision(Ask(from: "ready", to: "implementing", actor: person))))
        check("bug: handoff starts fixing", isAllowed(decision(Ask(kind: .bug, from: "open", to: "fixing", actor: app, start: handedOff))))
        check("bug: no evidence, no fixing", rejection(decision(Ask(kind: .bug, from: "open", to: "fixing", actor: agent)))?.missing == [.startEvidence])
        check("a failed handoff rolls the bug back to open for anyone", isAllowed(decision(Ask(kind: .bug, from: "fixing", to: "open", actor: app))))
        check("an idea cannot jump to implementing", isRejected(decision(Ask(from: "idea", to: "implementing", actor: app, start: handedOff))))
    }

    private func checkCompletion() {
        check("implementing → implemented on complete delivery",
              isAllowed(decision(Ask(from: "implementing", to: "implemented", actor: app, delivery: delivered))))
        check("completion is a completion", basisKind(decision(Ask(from: "implementing", to: "implemented", actor: app, delivery: delivered))) == .completion)
        check("incomplete delivery does not complete",
              rejection(decision(Ask(from: "implementing", to: "implemented", actor: app, delivery: notDelivered)))?.missing == [.deliveryEvidence])
        check("unknown delivery does not complete",
              isRejected(decision(Ask(from: "implementing", to: "implemented", actor: app, delivery: .unknown(reasons: ["GitHub unreachable"])))))
        check("an uncollected verdict does not complete", isRejected(decision(Ask(from: "implementing", to: "implemented", actor: app))))
        check("an AI is held to the same delivery rule",
              isRejected(decision(Ask(from: "implementing", to: "implemented", actor: agent, delivery: notDelivered))))
        check("an AI completes when MarkView's evidence says complete",
              isAllowed(decision(Ask(from: "implementing", to: "implemented", actor: agent, delivery: delivered))))
        check("work done outside a handoff may complete from ready", isAllowed(decision(Ask(from: "ready", to: "implemented", actor: app, delivery: delivered))))
        check("the rejection explains itself", (rejection(decision(Ask(from: "implementing", to: "implemented", actor: agent, delivery: notDelivered)))?.hints.joined().contains("PR #2 is not merged")) == true)
        check("bug: fixing → fixed on delivery", isAllowed(decision(Ask(kind: .bug, from: "fixing", to: "fixed", actor: app, delivery: delivered))))
        check("bug: open → fixed on delivery of work done elsewhere", isAllowed(decision(Ask(kind: .bug, from: "open", to: "fixed", actor: app, delivery: delivered))))
        check("bug: fixed without delivery is refused", isRejected(decision(Ask(kind: .bug, from: "fixing", to: "fixed", actor: agent, delivery: notDelivered))))
        check("a feature cannot go from implementing to verified", isRejected(decision(Ask(from: "implementing", to: "verified", actor: person))))
    }
}

extension LifecyclePolicyChecks {

    private func checkOverrides() {
        let forced = decision(Ask(from: "implementing", to: "implemented", actor: person, reason: "Shipped by hand, CI is down", force: true,
                                  delivery: notDelivered))
        check("a person can force a completion with a reason", bypassed(forced) == [.deliveryEvidence])
        check("a forced transition is not silently allowed", !isAllowed(forced))
        check("force without a reason is refused",
              rejection(decision(Ask(from: "implementing", to: "implemented", actor: person, reason: "  ", force: true)))?.missing == [.reason])
        check("force with no reason at all is refused", isRejected(decision(Ask(from: "implementing", to: "implemented", actor: person, force: true))))
        check("an AI can never force", isRejected(decision(Ask(from: "implementing", to: "implemented", actor: agent, reason: "I said so", force: true))))
        check("the system can never force", isRejected(decision(Ask(from: "implementing", to: "implemented", actor: app, reason: "auto", force: true))))
        check("force that the rules allow anyway is not an override",
              isAllowed(decision(Ask(from: "implementing", to: "implemented", actor: person, reason: "ok", force: true, delivery: delivered))))
        check("a person can force a jump outside the table",
              bypassed(decision(Ask(from: "idea", to: "verified", actor: person, reason: "Imported", force: true))) == [.listedTransition])
        check("a forced jump is of the unlisted kind", basisKind(decision(Ask(from: "idea", to: "verified", actor: person, reason: "r", force: true))) == .unlisted)
        check("a forced start bypasses the start evidence",
              bypassed(decision(Ask(from: "ready", to: "implementing", actor: person, reason: "I began by hand", force: true))) == [.startEvidence])
        check("forced acceptance is a person's bypass of nothing when the person accepts",
              isAllowed(decision(Ask(from: "implemented", to: "verified", actor: person, reason: "checked", force: true))))
        check("a refused request says how to continue", (rejection(decision(Ask(from: "ready", to: "implementing", actor: person)))?.hints.isEmpty) == false)
    }

    private func checkAcceptance() {
        check("a person accepts an implemented feature", isAllowed(decision(Ask(from: "implemented", to: "verified", actor: person))))
        check("acceptance is an acceptance", basisKind(decision(Ask(from: "implemented", to: "verified", actor: person))) == .acceptance)
        check("an AI accepts with evidence and every criterion ticked",
              isAllowed(decision(Ask(from: "implemented", to: "verified", actor: agent,
                                     acceptance: AcceptanceEvidence(text: "Ran the suites: 12 passed", criteriaAllTicked: true)))))
        check("an AI without ticked criteria cannot accept",
              rejection(decision(Ask(from: "implemented", to: "verified", actor: agent,
                                     acceptance: AcceptanceEvidence(text: "Looks fine", criteriaAllTicked: false))))?.missing == [.acceptanceEvidence])
        check("an AI with empty evidence text cannot accept",
              isRejected(decision(Ask(from: "implemented", to: "verified", actor: agent, acceptance: AcceptanceEvidence(text: "  ", criteriaAllTicked: true)))))
        check("an AI with no evidence cannot accept", isRejected(decision(Ask(from: "implemented", to: "verified", actor: agent))))
        check("the system never accepts", isRejected(decision(Ask(from: "implemented", to: "verified", actor: app))))
        check("bug: a person closes a fixed bug", isAllowed(decision(Ask(kind: .bug, from: "fixed", to: "closed", actor: person))))
        check("bug: an AI closes a fixed bug with evidence text only",
              isAllowed(decision(Ask(kind: .bug, from: "fixed", to: "closed", actor: agent, acceptance: AcceptanceEvidence(text: "Reproduced no more", criteriaAllTicked: false)))))
        check("bug: an AI cannot close a fixed bug without evidence", isRejected(decision(Ask(kind: .bug, from: "fixed", to: "closed", actor: agent))))
    }

    private func checkRegression() {
        check("a person reopens a verified feature with a reason", isAllowed(decision(Ask(from: "verified", to: "implementing", actor: person, reason: "Crash in 5.36"))))
        check("reopening is a reopen", basisKind(decision(Ask(from: "verified", to: "implementing", actor: person, reason: "r"))) == .reopen)
        check("a person must give a reason to reopen", rejection(decision(Ask(from: "implemented", to: "implementing", actor: person)))?.missing == [.reason])
        check("an AI reopens only on a regression bug",
              isAllowed(decision(Ask(from: "implemented", to: "implementing", actor: agent, regression: .bug(id: "BUG-050")))))
        check("an AI without the regression bug cannot reopen", rejection(decision(Ask(from: "implemented", to: "implementing", actor: agent)))?.missing == [.regressionEvidence])
        check("the system reopens on a regression bug", isAllowed(decision(Ask(from: "verified", to: "implementing", actor: app, regression: .bug(id: "BUG-050")))))
        check("a failing check alone is no regression evidence", isRejected(decision(Ask(from: "implemented", to: "implementing", actor: app, delivery: notDelivered))))
        check("bug: fixed reopens to open on a regression", isAllowed(decision(Ask(kind: .bug, from: "fixed", to: "open", actor: agent, regression: .bug(id: "BUG-051")))))
        check("bug: closed reopens to open for a person with a reason", isAllowed(decision(Ask(kind: .bug, from: "closed", to: "open", actor: person, reason: "Back again"))))
        check("bug: an AI cannot reopen a closed bug without evidence", isRejected(decision(Ask(kind: .bug, from: "closed", to: "open", actor: agent))))
        check("a person can take an acceptance back", isAllowed(decision(Ask(from: "verified", to: "implemented", actor: person, reason: "Acceptance was premature"))))
    }

    private func checkCancellation() {
        check("archiving a feature is open to a person and an AI",
              isAllowed(decision(Ask(from: "draft", to: "archived", actor: person))) && isAllowed(decision(Ask(from: "draft", to: "archived", actor: agent))))
        check("archived before completion is a cancellation", basisKind(decision(Ask(from: "draft", to: "archived", actor: person))) == .cancellation)
        check("archived after completion keeps the completion", basisKind(decision(Ask(from: "verified", to: "archived", actor: person))) == .archive)
        check("the system does not archive", isRejected(decision(Ask(from: "draft", to: "archived", actor: app))))
        check("a person unarchives with a reason", isAllowed(decision(Ask(from: "archived", to: "draft", actor: person, reason: "Back on the roadmap"))))
        check("bug: a duplicate closes with its original named",
              isAllowed(decision(Ask(kind: .bug, from: "open", to: "closed", actor: agent, cancellation: .duplicate(of: "BUG-002")))))
        check("bug: a close without a fix is a cancellation",
              basisKind(decision(Ask(kind: .bug, from: "open", to: "closed", actor: agent, cancellation: .duplicate(of: "BUG-002")))) == .cancellation)
        check("bug: already fixed on main closes the bug but is a cancellation, not a completion",
              isAllowed(decision(Ask(kind: .bug, from: "open", to: "closed", actor: app, cancellation: .alreadyFixed("fixed by 1a2b3c4"))))
              && basisKind(decision(Ask(kind: .bug, from: "open", to: "closed", actor: app, cancellation: .alreadyFixed("fixed by 1a2b3c4")))) == .cancellation)
        check("bug: an AI cannot close an open bug without evidence", isRejected(decision(Ask(kind: .bug, from: "open", to: "closed", actor: agent))))
        check("bug: a person closes without a fix only with a reason", isRejected(decision(Ask(kind: .bug, from: "open", to: "closed", actor: person))))
        check("bug: a person closes without a fix with a reason", isAllowed(decision(Ask(kind: .bug, from: "open", to: "closed", actor: person, reason: "Works as designed"))))
    }

    private func checkSpecStages() {
        check("spec stages move freely for the system", isAllowed(decision(Ask(from: "review", to: "resolving", actor: app))))
        check("an AI sets the stages the tools always allowed it", isAllowed(decision(Ask(from: "exploring", to: "draft", actor: agent))))
        check("an AI does not set resolving", isRejected(decision(Ask(from: "review", to: "resolving", actor: agent))))
        check("a spec move is a spec step", basisKind(decision(Ask(from: "draft", to: "review", actor: person))) == .spec)
        check("restart goes back to idea", isAllowed(decision(Ask(from: "ready", to: "idea", actor: app))))
        check("a failed handoff rolls the feature back", isAllowed(decision(Ask(from: "implementing", to: "ready", actor: app))))
        check("a person rolls implementing back with a reason", isAllowed(decision(Ask(from: "implementing", to: "ready", actor: person, reason: "Paused"))))
    }

    private func checkUnknownState() {
        check("a hand-written status outside the vocabulary is unknown state for an AI",
              isRejected(decision(Ask(from: "in-progress", to: "implemented", actor: agent, delivery: delivered))))
        check("and for the system", isRejected(decision(Ask(from: "done", to: "verified", actor: app))))
        check("a person moves it with a reason", bypassed(decision(Ask(from: "done", to: "implemented", actor: person, reason: "Normalise", force: true))) == [.listedTransition])
        check("an empty status is unknown too", isRejected(decision(Ask(from: "", to: "implementing", actor: app, start: handedOff))))
    }

    private func checkRejectionsExplain() {
        let refused = rejection(decision(Ask(from: "ready", to: "implemented", actor: agent)))
        check("a rejection names what is missing", refused?.missing == [.deliveryEvidence])
        check("a rejection has a message", refused?.message.isEmpty == false)
    }

    private func checkNextSteps() {
        let steps = LifecyclePolicy.nextSteps(.init(kind: .feature, status: "implementing", actor: .ai, evidence: LifecycleEvidence(delivery: notDelivered)))
        check("implementing offers completion and rollback", Set(steps.map(\.to)) == ["implemented", "ready", "archived"])
        check("the completion step lists what is missing", steps.first { $0.to == "implemented" }?.unmet == [.deliveryEvidence])
        check("a step the actor may not make has no needs", steps.first { $0.to == "ready" }?.needs == nil)
        let bugSteps = LifecyclePolicy.nextSteps(.init(kind: .bug, status: "fixing", actor: .ai, evidence: LifecycleEvidence(delivery: delivered)))
        check("a bug in fixing can be fixed when delivered", bugSteps.first { $0.to == "fixed" }?.unmet == [])
    }
}
