import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapTranslationHostTests {
    func testResearchMapDocumentRules() {
        ResearchMapDocumentSuite().run()
    }
}

/// The rules of a research map document: its operations, its file format and the snapshot the page is given.
final class ResearchMapDocumentSuite {
    typealias M = ResearchMap

    var map = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var reparent = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var before = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var pictured = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var layouts = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var rich = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var hand = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var badges = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var boxes = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var vis = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var nav = ""
    var search = ""
    var large = ""
    var grandchild = ""
    var sibling2 = ""
    var text = ""
    var stored = ""
    var stepA = ""
    var stepB = ""
    var stepC = ""
    var deep = ""
    var boxA = ""
    var boxB = ""
    var boxText = ""
    var visA = ""
    var visB = ""
    var flowText = ""
    var linksBefore: [ResearchMap.Link] = []
    var again: ResearchMap?

    func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "", line: UInt = #line) {
        XCTAssertTrue(condition, name + " " + detail(), line: line)
    }

    func rejected(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch let r as ResearchMap.Rejection { return r.message } catch { return "other" }
    }

    func parsed(_ text: String) -> M? {
        if case .success(let map) = M.parse(text) { return map }
        return nil
    }

    func run() {
        checkNewMap()
        checkAddingNodes()
        checkProperties()
        checkVisualMoveAndConnections()
        checkDelete()
        moveBranchUnderSearch()
        checkMovedBranch()
        checkRefusedMoves()
        checkPictureProperty()
        checkPictureAddresses()
        checkLayouts()
        buildRichMap()
        checkRoundTrip()
        checkWrittenText()
        checkHandEditedStructure()
        checkHandEditedContent()
        checkNotAMap()
        checkEvidenceVerification()
        checkSnapshot()
        checkStatus()
        checkIcons()
        checkBadgeNumbers()
        checkNumberChildren()
        checkBadgePersistence()
        checkBadgeSanitizing()
        checkBadgeSnapshot()
        checkNewBox()
        checkShapeValues()
        checkSizeChanges()
        checkBoxRewrite()
        checkBoxDefaultLook()
        checkBoxSanitizing()
        checkBoxSnapshot()
        checkNewBoxLookAndUpdates()
        checkVisualKinds()
        checkVisualPersistence()
        checkVisualSources()
        checkVisualSnapshot()
    }
}
