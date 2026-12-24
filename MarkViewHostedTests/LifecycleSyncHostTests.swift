import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testIssueGitHubSync() {
        let checks = GitHubSyncChecks()
        checks.verifiedFeatureClosesItsIssue()
        checks.sharedIssueClosesWhenEveryItemIsVerified()
        checks.unfinishedWorkKeepsASharedIssueOpen()
        checks.unverifiedStatesBlockClosure()
        checks.duplicateBugKeepsTheIssueOpen()
        checks.overrideAloneDoesNotClose()
        checks.closedIssueWithVerifiedWorkIsLeft()
        checks.manualClosureIsADiscrepancy()
        checks.closedIssueWithACancelledItemNamesIt()
        checks.closedIssueWithUnknownStateIsADiscrepancy()
        checks.reopenAfterClosureReopensTheIssue()
        checks.reopenBeforeClosureIsOnlyADiscrepancy()
        checks.nothingReopensWithoutTimeOrHistory()
        checks.completedAgainAfterReopenStaysClosed()
        checks.oneReopenedItemReopensASharedIssue()
        checks.refusedReopenDoesNotReopen()
        checks.otherKindsOfLinksFollowManualSync()
        checks.itemLinkedToTwoIssuesClosesOnlyTheFinishedOne()
        checks.plannerOnRealHistories()
        checks.writeOutcomesAreClassified()
        checks.closingTimeIsRead()
        checks.onlyWritesNeedConfirmation()
    }

    func testIssueLifecycleContext() {
        let checks = LifecycleContextChecks()
        checks.guidanceIsShortAndComplete()
        checks.featureBeingImplementedListsWhatIsOutstanding()
        checks.personAndMarkViewSeeTheirOwnSteps()
        checks.deliveryVerdictsAreNamed()
        checks.acceptanceAsksForEvidenceAndCriteria()
        checks.startEvidenceIsAHandoffOrASession()
        checks.statusesWithoutDeliveryTracking()
        checks.bugsNameTheirOwnSteps()
        checks.historyShowsTheLastEntries()
        checks.historyMarksHowAChangeWasMade()
        checks.discrepanciesAreListed()
        checks.unfinishedOperationIsListed()
        checks.blockedRequestsAreListed()
        checks.registeredIsNotParticipating()
        checks.everyItemIsOneLine()
        checks.handoffBlockNamesTheIssueAndItsSteps()
        checks.listShowsEveryIssueOnce()
        checks.startEvidenceComesFromSessions()
        checks.sessionStoreKeepsAttachmentsAndSightings()
        checks.damagedAndUnwritableSessionFiles()
        checks.contextNamesTheRuleVariant()
    }

    func testIssueLifecycleFileStore() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("markview-store-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let checks = LifecycleFileStoreChecks(root: root)
        checks.writeFixtures()
        checks.statusesAreRead()
        checks.aStepWritesOnlyTheStatusLine()
        checks.onlyTheNamedBugReportChanges()
        checks.refusedRequestChangesOnlyTheJournal()
        checks.filesGetTheSchemaOnTheirNextWrite()
        checks.aStatusChangeKeepsTheRestOfTheYAML()
        checks.aHandEditIsDetectedAndIsNotCompletion()
        checks.appendsAreOrderedAndNothingIsLost()

        try? fm.removeItem(at: root)
    }
}
