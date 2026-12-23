import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapTranslationHostTests {
    func testResearchMapStreamAndPrompts() {
        ResearchMapStreamSuite().checkAll()
    }
}

/// The line format of a research run, how its events change a map, and the prompts that ask for it.
final class ResearchMapStreamSuite {
    typealias M = ResearchMap
    typealias Run = ResearchMapRun

    let files: Set<String> = ["src/tree.swift", "docs/guide.md"]
    private(set) lazy var exists: (String) -> Bool = { [files] in files.contains($0) }
    var run = ResearchMapRun(mode: .research)
    var stream = ""
    var whole: [ResearchMapRun.Event] = []
    var base = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var a = ""
    var b = ""
    var aa = ""
    var sm = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var sNode = ""
    var sKid = ""

    func check(_ name: String, _ condition: Bool, line: UInt = #line) {
        XCTAssertTrue(condition, name, line: line)
    }

    func map() -> M { M.new(id: "x", question: "How do we do it?", created: "2026-11-04", targets: [], attachments: []) }
    func line(_ ref: String, _ parent: String, _ title: String, extra: String = "") -> String {
        "NODE {\"ref\":\"\(ref)\",\"parent\":\"\(parent)\",\"title\":\"\(title)\"\(extra)}\n"
    }

    func checkAll() {
        checkStreamParsing()
        checkStreamLineTypes()
        checkStreamChunking()
        checkResearchApplying()
        checkDepthAndFanLimits()
        checkRefusedNodes()
        checkDevelopRun()
        checkContinuationRun()
        checkResearchPrompts()
        checkDevelopAndContinuationPrompts()
        buildSingleNodeMap()
        checkDescribeRun()
        checkCorrectRun()
        checkInvestigateRun()
        checkSingleRunGuards()
        checkSingleNodePrompts()
        checkDirectionlessPrompts()
        checkNumbering()
    }
}
