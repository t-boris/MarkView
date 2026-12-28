import XCTest
@testable import MarkViewCore

final class LivingBookTests: XCTestCase {
    private let texts = [
        "main.swift": "func main() {\n    Screen.show()\n}",
        "Screen.swift": "import SwiftUI\nenum Screen {\n    static func show() {\n        Store.save(password: \"\")\n    }\n}",
        "Store.swift": "enum Store {\n    static func save(password: String) {\n        Model.ask()\n"
            + "        try? Data().write(to: url)\n    }\n}",
        "Model.swift": "enum Model {\n    static let systemPrompt = \"You are a careful reviewer of code.\"\n"
            + "    static func ask() {\n        post(\"https://api.anthropic.com/v1/messages\", model: \"small\", prompt: systemPrompt)\n    }\n}"
    ]

    private func chapters(_ context: LivingBook.Context = .init()) -> [LivingBook.Chapter] {
        let index = SourceCodeIndex.analyze(texts: texts)
        var map = LivingMap.make(index) { _ in true }
        let texts = texts
        map.classify(index) { texts[$0] ?? "" }
        return LivingBook.chapters(map, context: context)
    }

    func testEveryChapterHasDiagramsAndOnlyKnownSources() {
        var context = LivingBook.Context()
        context.name = "Shop"
        context.configPaths = ["release.sh"]
        let made = chapters(context)
        let ids = Set(made.map(\.id))
        for id in ["overview", "flows", "shipping", "ai", "security"] { XCTAssertTrue(ids.contains(id), "\(id) in \(ids)") }
        for chapter in made {
            XCTAssertFalse(chapter.figures.isEmpty, chapter.id)
            XCTAssertFalse(chapter.facts.isEmpty, chapter.id)
            let known = Set(chapter.sources.map(\.id))
            let cited = chapter.facts.matches(of: #/\[(S\d+)\]/#).map { String($0.1) }
            XCTAssertTrue(known.isSuperset(of: cited), chapter.id)
            for figure in chapter.figures where figure.type == "sequence" || figure.type == "graph" {
                let nodes = Set(figure.nodes.map(\.id))
                XCTAssertTrue(figure.edges.allSatisfy { nodes.contains($0.from) && nodes.contains($0.to) }, figure.title)
            }
        }
    }

    /// The text of a chapter is cached under its facts, so unchanged code must give the same ones.
    func testUnchangedCodeGivesTheSameChapters() {
        XCTAssertEqual(chapters(), chapters())
    }

    func testCountsAreRoundedSoSmallChangesKeepTheText() {
        XCTAssertEqual(LivingBook.approximately(42), "42")
        XCTAssertEqual(LivingBook.approximately(24193), "about 24000")
    }
}
