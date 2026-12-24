import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testResearchDocumentRules() {
        let checks = ResearchDocumentChecks()
        checks.pathsAreSluggedAndNeverTaken()
        checks.researchIsDetectedByItsFrontMatter()
        let answer = checks.answerIsParsed()
        checks.findingsKeepOnlyLabelsTheySupport()
        let (doc, partial) = checks.newDocumentIsWritten(from: answer)
        checks.followUpsAndRetriesExtendTheDocument(doc, partial: partial)
        checks.commentsReviseTheirSection()
    }
}
