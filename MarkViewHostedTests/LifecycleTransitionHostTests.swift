import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testWorkflowReplacementKeepsWrappedFrontMatter() throws {
        let root = StoreFixture.folder("workflow-wrapped-front-matter")
        defer { try? FileManager.default.removeItem(at: root) }
        let statuses = MarkdownIssueStatusStore(root: root)
        let url = statuses.bugsFolder.appendingPathComponent("BUG-001-wrapped.md")
        let fixture = """
        ---
        type: bug
        id: BUG-001
        provenance: Imported from a report with context
          that continues on the next line.
        status: closed  # Preserve this comment.
        questions:
        - id: BQ-1
          status: closed
          answer: 'The first line
            and its continuation.'
        ---

        A Markdown body.
        """
        let original = (fixture + "\n\n").replacingOccurrences(of: "\n", with: "\r\n")
        StoreFixture.write(original, to: url)
        XCTAssertFalse(FrontMatter.split(original).0.isLossless)
        let service = IssueTransitionService(storage: MemoryTransitionStorage(), statuses: statuses)
        let result = service.applyReplacement(.bug, "BUG-001", .init(from: "closed", to: "fixed", reason: "Status removed from the workflow", workflowRevision: 2), actor: .human("Test"))
        XCTAssertTrue(result.isApplied, result.explanation)
        XCTAssertEqual(statuses.status(kind: .bug, issue: "BUG-001"), "fixed")
        XCTAssertEqual(service.history(.bug, "BUG-001").lastChange?.transitionKind, .replacement)
        let expected = original.replacingOccurrences(of: "status: closed  #", with: "status: fixed  #")
        XCTAssertEqual(try Data(contentsOf: url), Data(expected.utf8))
        XCTAssertFalse(try statuses.compareAndSet(kind: .bug, issue: "BUG-001", expected: "closed", to: "open"))
        XCTAssertEqual(try Data(contentsOf: url), Data(expected.utf8))
    }

    func testWorkflowReplacementRefusesAmbiguousFrontMatter() throws {
        let root = StoreFixture.folder("workflow-ambiguous-front-matter")
        defer { try? FileManager.default.removeItem(at: root) }
        let statuses = MarkdownIssueStatusStore(root: root)
        let url = statuses.bugsFolder.appendingPathComponent("BUG-001-ambiguous.md")
        let cases = [
            "status: closed\nstatus: closed",
            "status: >\n  closed",
            "description: \"A line\nstatus: closed\nending: in a quoted value\"",
            "schema: \(FrontMatter.currentSchema + 1)\nstatus: closed"
        ]
        for fields in cases {
            let fixture = "---\nid: BUG-001\n# Preserve the user's comment.\n\(fields)\n---\n\nA Markdown body.\n"
            StoreFixture.write(fixture, to: url)
            XCTAssertThrowsError(try statuses.compareAndSet(kind: .bug, issue: "BUG-001", expected: "closed", to: "fixed"))
            XCTAssertEqual(try Data(contentsOf: url), Data(fixture.utf8))
        }
    }

    func testIssueTransitionLog() {
        let checks = TransitionLogChecks()
        checks.appliedTransitionIsRecorded()
        checks.laterStartKeepsTheReopeningBoundary()
        checks.rejectionChangesNothing()
        checks.overrideIsVisible()
        checks.staleAndRepeatedStatusChangeNothing()
        checks.repeatedCommandReturnsItsFirstOutcome()
        checks.delayedObservationDoesNotOverwrite()
        checks.concurrentRequestsApplyOnce()
        checks.lostWriteIsAborted()
        checks.unwritableStatusOrJournalStopsTheChange()
        guard checks.unrecordedWriteIsRecovered() else { return }
        checks.answersSayWhetherTheStatusWasReached()
        checks.interruptedOperationsAreReconciled()
        checks.externalEditsAreRecordedUnverified()
        checks.baselineFollowsTheFile()
        checks.journalOrderDecidesWhatCameLater()
        checks.editWithoutBaselineIsNotRecorded()
        checks.gitHubOutcomesAreToldApart()
        checks.bugHistoriesAreSeparate()
        checks.repeatedRefusalsAreRecordedOnce()
        checks.workflowRecordsNameRevisionAndVariant()
        checks.adoptionAssignsEveryItemAVariant()
        checks.startNoteIsAPersonsEvidence()
        checks.deliveryConfirmationBelongsToAPerson()
        checks.aiDeliveryConfirmationCountsWhereAllowed()
        checks.ruleEventMakesItsStepOnce()
        checks.ruleEventKeepsTheRuleConditions()
        checks.personReplacesAStatus()
        checks.recordsFromBeforeWorkflowsDecode()
        checks.fileStorageRoundTripsRecords()
        checks.fileStorageCacheFollowsTheFile()
        checks.fileStorageReadsALongLogOnce()
    }

    func testIssueCompletion() {
        let checks = CompletionChecks()
        checks.evidenceBackedCompletionIsVerified()
        checks.aiAcceptanceIsVerified()
        checks.fixedBugIsVerified()
        checks.unfinishedWorkIsNotComplete()
        checks.overrideIsNotVerifiedCompletion()
        checks.forcedStatusesAreOverridden()
        checks.unrecordedEditIsStale()
        checks.recordedEditIsUnverifiedUntilConfirmed()
        checks.editAfterCompletionIsUnverified()
        checks.editBackToWorkIsNotComplete()
        checks.acceptanceOfAnUnconfirmedEditStaysUnverified()
        checks.completedStatusAtFirstSightHasNoEvidence()
        checks.statusesWithoutHistoryAreUnknown()
        checks.statusTheHistoryDoesNotEndWithIsUnknown()
        guard checks.interruptedCompletionIsRecovered() else { return }
        checks.reopeningEndsTheChain()
        checks.completionAfterAReopenIsJudgedAnew()
        checks.reopensAndRollbacksAreRecorded()
        checks.archivedCompletionsKeepTheirState()
        checks.archivedUnfinishedFeaturesAreCancellations()
        checks.duplicateBugIsACancellation()
        checks.bugsClosedWithoutAFixAreCancellations()
        checks.firstSightIsABaselineThenAConfirmation()
        checks.healthyAndUnrecordedEditsAreReconciled()
        checks.editsAndOverridesWaitForEvidence()
        checks.cancelledAndPendingIssuesAreLeftAlone()
        checks.regressionBugReopensCompletion()
        checks.regressionReopensOnlyCompletedWork()
        checks.discrepanciesStayUntilResolved()
        checks.unprovenCompletionsAreListed()
        checks.repeatedPassesSettle()
        checks.onlyActiveStatusesCompleteByThemselves()
        checks.renamedStatusesBehaveByRole()
        checks.completionTargetFollowsTheProcess()
        checks.replacedStatusKeepsOrLosesCompletion()
    }
}
