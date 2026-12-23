import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// External edits, baselines, GitHub outcomes and other issues (REQ-004, REQ-005).
extension TransitionLogChecks {
    func externalEditsAreRecordedUnverified() {
        let rig = Rig("ready")
        check("the first look records a baseline", rig.service.recordBaseline(.feature, "f", status: "ready"))
        check("a second look records nothing", !rig.service.recordBaseline(.feature, "f", status: "ready"))
        check("the baseline is the expected status", rig.service.history(.feature, "f").expectedStatus == "ready")
        check("an edit that the file does not show is not recorded (a stale copy is not a fact)",
              rig.service.recordExternalEdit(.feature, "f", from: "ready", to: "implemented") == nil && rig.service.history(.feature, "f").expectedStatus == "ready")
        rig.statuses.statuses[MemoryStatusStore.key(.feature, "f")] = "implemented"
        let edit = rig.service.recordExternalEdit(.feature, "f", from: "ready", to: "implemented")
        check("an edit outside the service is recorded unverified", edit?.phase == .external && edit?.verified == false)
        check("the history now expects the edited status", rig.service.history(.feature, "f").expectedStatus == "implemented")
        check("the edit stays unresolved", rig.service.history(.feature, "f").unresolvedExternal.count == 1)
        check("the same edit is not recorded twice", rig.service.recordExternalEdit(.feature, "f", from: "ready", to: "implemented") == nil)
        let confirmation = rig.service.recordConfirmation(.feature, "f", status: "implemented", evidence: ["PR #7 merged"])
        check("evidence confirms it", confirmation?.verified == true)
        check("a confirmed edit is resolved", rig.service.history(.feature, "f").unresolvedExternal.isEmpty)
        check("a confirmation for another status is refused", rig.service.recordConfirmation(.feature, "f", status: "verified", evidence: []) == nil)
    }

    func baselineFollowsTheFile() {
        do {
            let rig = Rig("implemented")
            check("a baseline of a status the file no longer has is not recorded", !rig.service.recordBaseline(.feature, "f", status: "ready") && rig.service.history(.feature, "f").records.isEmpty)
            check("the baseline of the status the file has is", rig.service.recordBaseline(.feature, "f", status: " Implemented "))
        }
    }

    func journalOrderDecidesWhatCameLater() {
        // What came later is told by its place in the journal, whatever the clock did.
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        func step(_ phase: TransitionRecord.Phase, _ from: String, _ to: String) -> TransitionRecord {
            TransitionRecord(phase: phase, command: UUID().uuidString, kind: .feature, issue: "f", from: from, to: to, actor: markview, at: moment)
        }
        let editedAfter = IssueHistory(kind: .feature, issue: "f", all: [step(.applied, "ready", "implementing"), step(.external, "implementing", "implemented")])
        check("an edit made in the same second as an earlier change is unresolved", editedAfter.unresolvedExternal.count == 1)
        let resolvedAfter = IssueHistory(kind: .feature, issue: "f", all: [step(.external, "implementing", "implemented"), step(.confirmed, "implemented", "implemented")])
        check("a confirmation in the same second as the edit resolves it", resolvedAfter.unresolvedExternal.isEmpty)
    }

    func editWithoutBaselineIsNotRecorded() {
        let rig = Rig("implementing")
        check("an edit with no baseline is not recorded as an edit", rig.service.recordExternalEdit(.feature, "f", from: "ready", to: "implementing") == nil)
    }

    func gitHubOutcomesAreToldApart() {
        let rig = Rig("implemented")
        rig.service.recordGitHub(.feature, "f", write: .init(target: "#294", outcome: .confirmed, message: "closed as completed"))
        rig.service.recordGitHub(.feature, "f", write: .init(target: "#294", outcome: .unconfirmed, message: "no answer from GitHub"))
        let outcomes = rig.service.history(.feature, "f").githubOutcomes
        check("the three outcomes are told apart", outcomes.map(\.githubOutcome) == [.confirmed, .unconfirmed])
        check("an outcome names its issue", outcomes.allSatisfy { $0.target == "#294" })
        check("a GitHub record does not set the status", rig.service.history(.feature, "f").changes.isEmpty)
    }

    func bugHistoriesAreSeparate() {
        let rig = Rig("open", kind: .bug, issue: "BUG-001")
        check("an unknown issue fails and writes nothing", { if case .failed = rig.service.apply(request("open", "fixing", markview, .init(kind: .bug, issue: "BUG-404", evidence: LifecycleEvidence(start: hand)))) { return true } else { return false } }())
        check("a bug moves on its own history", rig.service.apply(request("open", "fixing", markview, .init(kind: .bug, issue: "BUG-001", evidence: LifecycleEvidence(start: hand)))).isApplied)
        check("a feature history is separate from a bug history", rig.service.history(.feature, "BUG-001").records.isEmpty)
    }

    func repeatedRefusalsAreRecordedOnce() {
        // The same system refusal at every poll is recorded once.
        let rig = Rig("implementing")
        for _ in 0..<5 { _ = rig.service.apply(request("implementing", "implemented", markview, .init(evidence: LifecycleEvidence(delivery: .incomplete(missing: ["release pending"]))))) }
        check("an observer's repeated refusal is recorded once", rig.service.history(.feature, "f").rejections.count == 1)
        for _ in 0..<3 { _ = rig.service.apply(request("implementing", "implemented", boris, .init(evidence: LifecycleEvidence(delivery: .incomplete(missing: ["release pending"]))))) }
        check("a person's refusals are all recorded", rig.service.history(.feature, "f").rejections.count == 4)
    }
}
