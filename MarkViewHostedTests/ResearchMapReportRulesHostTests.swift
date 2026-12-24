import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapTranslationHostTests {
    func testResearchMapReportRules() {
        ResearchMapReportSuite().run()
    }
}

/// The rules of the written report of a research map: the request, the checks of the answer and the assembly.
final class ResearchMapReportSuite {
    typealias M = ResearchMap
    typealias R = ResearchMapReport

    var small = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var big = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var nBuild = ""
    var nTest = ""
    var nFlow = ""
    var nShot = ""
    var nBack = ""
    var nNotary = ""
    var nRisk = ""
    var flowSource = ""
    var text = ""
    var smallIDs: [String] = []
    var bigBranches: [String] = []
    var supplied: [String: String] = [:]
    var smallDraft = ResearchMapReport.Draft(title: "", sections: [], diagrams: [])
    var smallPrompt: (system: String, user: String) = ("", "")
    var built = ResearchMapReport.Assembled(markdown: "", droppedDiagrams: [], emptyVisuals: [])

    func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "", line: UInt = #line) {
        XCTAssertTrue(condition, name + " " + detail(), line: line)
    }

    func run() {
        buildSmallMap()
        buildSmallDraft()
        buildBigMap()
        checkSources()
        checkRequestContents()
        checkRequestInstructions()
        checkRequestMapBlocks()
        checkAnswerParsing()
        checkAnswerShapes()
        checkGoodNarratives()
        checkOutlineRejected()
        checkBulletDrafts()
        checkThinDrafts()
        checkCoverage()
        checkCitations()
        checkPlaceholderSyntax()
        checkDiagramRequests()
        checkUnsafeContent()
        checkInventedContent()
        checkRepairPrompt()
        buildAssembledReport()
        checkAssembledLayout()
        checkSourcesList()
        checkAssembledDiagrams()
        checkPicturePlacement()
        checkAssembledFallbacks()
        checkRealMap()
    }
}

extension ResearchMapReportSuite {
    func codes(_ problems: [R.Problem]) -> Set<String> { Set(problems.map { $0.code.rawValue }) }
    func has(_ problems: [R.Problem], _ code: R.Problem.Code) -> Bool { problems.contains { $0.code == code } }
    func message(_ problems: [R.Problem], _ code: R.Problem.Code) -> String { problems.first { $0.code == code }?.message ?? "" }
    func setNode(_ map: inout M, _ id: String, _ change: (inout M.Node) -> Void) {
        guard let i = map.nodes.firstIndex(where: { $0.id == id }) else { return }
        change(&map.nodes[i])
    }
    func repeated(_ text: String, _ times: Int) -> String { Array(repeating: text, count: times).joined(separator: " ") }

    func subtree(_ map: M, _ id: String) -> [String] { [id] + map.children(of: id).flatMap { subtree(map, $0.id) } }

    /// A report in the shape of a story: an introduction, one section per branch of the root, a closing section.
    func narrative(_ map: M) -> R.Draft {
        let paragraph = "Эта часть карты собрана из нескольких связанных наблюдений, и вместе они показывают, как устроена соответствующая часть процесса: сначала описано нынешнее состояние, затем то, что из него следует, и наконец то, что остаётся неясным и требует проверки [1]. "
        var sections = [R.Draft.Section(heading: "Введение", markdown: repeated(paragraph, 4), covers: ["n1"])]
        for branch in map.children(of: "n1") {
            sections.append(R.Draft.Section(heading: branch.title, markdown: repeated(paragraph, 5) + "\n\n" + repeated(paragraph, 3), covers: subtree(map, branch.id)))
        }
        sections.append(R.Draft.Section(heading: "Выводы и открытые вопросы", markdown: repeated(paragraph, 4), covers: []))
        return R.Draft(title: "Отчёт", sections: sections, diagrams: [])
    }

    /// The old one-to-one report (ResearchMapExport.swift) reshaped into the answer format: a section per heading of the report.
    func reshaped(_ map: M) -> R.Draft {
        let lines = map.report(mapName: "map.md").components(separatedBy: "\n")
        var sections: [R.Draft.Section] = []
        var heading = "Question"
        var body: [String] = []
        var covers = ["n1"]
        var next = 1
        func flush() {
            sections.append(R.Draft.Section(heading: heading, markdown: body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), covers: covers))
            body = []
        }
        for line in lines.dropFirst() {
            if line.hasPrefix("##") {
                flush()
                heading = String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                covers = next < map.nodes.count ? [map.nodes[next].id] : []
                next += 1
            } else {
                body.append(line)
            }
        }
        flush()
        return R.Draft(title: map.title, sections: sections, diagrams: [])
    }

    func json(_ draft: R.Draft) -> String {
        var object: [String: Any] = [
            "title": draft.title,
            "sections": draft.sections.map { ["heading": $0.heading, "markdown": $0.markdown, "covers": $0.covers] as [String: Any] },
            "diagrams": draft.diagrams.map { ["id": $0.id, "kind": $0.kind, "what": $0.what] },
        ]
        if !draft.sourcesHeading.isEmpty { object["sourcesHeading"] = draft.sourcesHeading }
        return String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)!
    }
    func parsedDraft(_ text: String) -> R.Draft? { if case .success(let d) = R.parse(text) { return d }; return nil }
    func failure(_ text: String) -> R.Failure? { if case .failure(let f) = R.parse(text) { return f }; return nil }

    func with(_ edit: (inout R.Draft) -> Void) -> [R.Problem] { var d = smallDraft; edit(&d); return R.check(draft: d, map: small) }
}
