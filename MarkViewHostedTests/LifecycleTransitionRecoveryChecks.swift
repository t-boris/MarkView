import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Partial failures are recoverable and not success (REQ-005 criterion 5, plan I-2).
extension TransitionLogChecks {
    func unwritableStatusOrJournalStopsTheChange() {
        do {
            let rig = Rig("ready")
            rig.storage.failing = [.begin]
            let result = rig.service.apply(request("ready", "implementing", markview, .init(evidence: LifecycleEvidence(start: hand))))
            if case .failed = result { check("a journal that cannot be written stops the change", true) } else { check("a journal that cannot be written stops the change", false) }
            check("and the status is untouched", rig.status() == "ready")
        }

        do {
            let rig = Rig("ready")
            rig.statuses.writeFails = true
            let result = rig.service.apply(request("ready", "implementing", markview, .init(evidence: LifecycleEvidence(start: hand))))
            if case .failed = result { check("a status that cannot be written is a failure", true) } else { check("a status that cannot be written is a failure", false) }
            check("the failed write is closed as aborted", rig.service.history(.feature, "f").pending.isEmpty)
            check("the status is as before", rig.status() == "ready")
        }
    }

    /// False when the unrecorded write did not happen, which ends the scenarios.
    func unrecordedWriteIsRecovered() -> Bool {
        let rig = Rig("ready")
        rig.storage.failing = [.applied]
        let result = rig.service.apply(request("ready", "implementing", markview, .init(evidence: LifecycleEvidence(start: hand))))
        guard case .unrecorded(let operation, _) = result else { XCTFail("expected unrecorded, got \(result)"); return false }
        check("a status written without its record is not a confirmed success", !result.isApplied)
        check("the status did change", rig.status() == "implementing")
        check("but the issue has the requested status, so a caller must not undo its work", result.reachedStatus)
        check("the journal still holds the operation", rig.service.history(.feature, "f").pending.map(\.id) == [operation])
        rig.storage.failing = []
        let recovered = rig.service.recoverPending()
        if case .finished(let record)? = recovered.first { check("recovery finishes the operation with the status as written", record.to == "implementing" && record.phase == .recovered) } else { check("recovery finishes the operation", false) }
        check("after recovery nothing is pending and the change counts", rig.service.history(.feature, "f").pending.isEmpty && rig.service.history(.feature, "f").expectedStatus == "implementing")
        check("recovering twice is harmless", rig.service.recoverPending().isEmpty && rig.service.history(.feature, "f").changes.count == 1)
        return true
    }

    func answersSayWhetherTheStatusWasReached() {
        // Which answers leave the issue in the requested status.
        let rig = Rig("ready")
        let first = rig.service.apply(request("ready", "implementing", markview, .init(evidence: LifecycleEvidence(start: hand))))
        check("an applied change reached the status", first.reachedStatus)
        check("an unchanged status is reached", rig.service.apply(request("implementing", "implementing", markview)).reachedStatus)
        check("a stale request did not reach it", !rig.service.apply(request("ready", "implemented", markview, .init(evidence: LifecycleEvidence(delivery: done)))).reachedStatus)
        check("a rejected request did not reach it", !rig.service.apply(request("implementing", "verified", markview)).reachedStatus)
        check("a failure did not reach it", !ApplyResult.failed("x").reachedStatus)
    }

    func interruptedOperationsAreReconciled() {
        do {
            // The app quit after the journal write and before the status write.
            let rig = Rig("ready")
            let operation = UUID()
            try! rig.storage.append(TransitionRecord(id: operation, phase: .begin, command: "x", kind: .feature, issue: "f", from: "ready", to: "implementing", actor: markview))
            let recovered = rig.service.recoverPending()
            if case .aborted? = recovered.first { check("an operation interrupted before the write is aborted", rig.status() == "ready") } else { check("an operation interrupted before the write is aborted", false) }
            check("and is no longer pending", rig.service.history(.feature, "f").pending.isEmpty)
        }

        do {
            // Someone else changed the status while the operation was pending.
            let rig = Rig("archived")
            try! rig.storage.append(TransitionRecord(phase: .begin, command: "x", kind: .feature, issue: "f", from: "ready", to: "implementing", actor: markview))
            if case .conflicting? = rig.service.recoverPending().first { check("a pending operation against a changed status is reported as a conflict", true) } else { check("a pending operation against a changed status is reported as a conflict", false) }
            check("the stored status is left alone", rig.status() == "archived")
        }

        do {
            // A new request reconciles an old interrupted operation first.
            let rig = Rig("implementing")
            try! rig.storage.append(TransitionRecord(phase: .begin, command: "old", kind: .feature, issue: "f", from: "ready", to: "implementing", actor: markview))
            let result = rig.service.apply(request("implementing", "implemented", markview, .init(evidence: LifecycleEvidence(delivery: done))))
            check("a request first closes an interrupted operation", result.isApplied && rig.service.history(.feature, "f").pending.isEmpty)
        }
    }
}
