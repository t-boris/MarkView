import Foundation
import XCTest
import MarkViewCore
@testable import MarkView

extension XRayBookFixture {
    static var bookView: ArchView {
        ArchView(id: "docs", nodes: XRayBookFixture.book.nodes, edges: XRayBookFixture.book.edges)
    }

    static var annotated: BookAnnotator.Book {
        BookAnnotator.Book(view: bookView, language: "English")
    }

    static var archChapter: BookAnnotator.Chapter {
        annotated.chapters.first { $0.path == "docs/arch.md" }!
    }

    static var job: BookAnnotator.Job {
        BookAnnotator.Job(chapter: archChapter, window: BookAnnotator.windows(for: archChapter)[0])
    }

    static var answer: [String: Any] {
        return [
            "chapter": ["summary": "Maps the X-Ray: scanner, store, views.", "importance": "high"],
            "sections": [
                ["id": "d:docs/arch.md#1-purpose", "summary": "States the goals of the map.", "importance": "critical",
                 "refs": [["target": "d:docs/scanner.md#files", "why": "scanner lists files"],
                          ["target": "d:docs/arch.md#1-purpose", "why": "self"],
                          ["target": "d:docs/arch.md#11-goals", "why": "child"],
                          ["target": "d:nowhere.md", "why": "unknown"]]],
                ["id": "d:docs/arch.md#3-scanner", "summary": "Lists what the scanner reads.", "importance": "normal", "refs": [],
                 "items": [["name": "Files", "type": "Input", "line": 14], ["name": "Links", "type": "Input", "line": 15],
                           ["name": "Tokens", "type": "Input", "line": 15], ["name": "Edges", "type": "Output", "line": 99],
                           ["name": "Refs", "type": "Output", "line": 1]]],
                ["id": "d:unknown#x", "summary": "ignored", "importance": "low", "refs": []],
            ],
        ]
    }
}

extension XRayBookChecks {
    static func annotatedBook() {
        let annotated = XRayBookFixture.annotated
        check("book title and chapters", annotated.title == "The Book" && annotated.chapters.count == 6)
        let archChapter = annotated.chapters.first { $0.path == "docs/arch.md" }!
        check("chapter sections with depth", archChapter.sections.map { "\($0.depth)" }, ["0", "1", "0", "1"])
        check("chapter not current before annotation", !archChapter.isCurrent)
        check("README is front matter", annotated.chapters.first { $0.path == "README.md" }!.isFrontMatter)
    }

    static func chapterWindows() {
        let archChapter = XRayBookFixture.archChapter
        // Windows: a 6000-line chapter with three 2000-line top-level sections.
        var longChapter = archChapter
        longChapter.lines = 6000
        longChapter.sections = [
            BookAnnotator.Section(id: "s1", parent: "c", title: "One", line: 1, end: 2000, depth: 0),
            BookAnnotator.Section(id: "s1a", parent: "s1", title: "One a", line: 100, end: 2000, depth: 1),
            BookAnnotator.Section(id: "s2", parent: "c", title: "Two", line: 2001, end: 4000, depth: 0),
            BookAnnotator.Section(id: "s3", parent: "c", title: "Three", line: 4001, end: 6000, depth: 0),
        ]
        let windows = BookAnnotator.windows(for: longChapter)
        check("windows split at top-level sections", windows.map { "\($0.start)-\($0.end):\($0.sectionIds.joined(separator: ","))" },
              ["1-2000:s1,s1a", "2001-4000:s2", "4001-6000:s3"])
        check("short chapter: one window", BookAnnotator.windows(for: archChapter).count == 1)
        check("long chapter is large", longChapter.isLarge && !archChapter.isLarge)
    }

    static func chapterPrompt() {
        let doc = XRayBookFixture.doc
        let annotated = XRayBookFixture.annotated
        let job = XRayBookFixture.job
        let built = BookAnnotator.request(job: job, book: annotated, lines: doc.editorLines.map(String.init))
        check("prompt lists sections with ids and lines", built.prompt.contains("- d:docs/arch.md#1-purpose | 1. Purpose | 5–12")
              && built.prompt.contains("  - d:docs/arch.md#11-goals | 1.1 Goals | 9–12"))
        check("prompt has the index with same-part sections", built.prompt.contains("- d:docs/scanner.md | Scanner") && built.prompt.contains("- d:docs/scanner.md#files | Files"))
        check("prompt numbers the text", built.prompt.contains("1| # Architecture map"))
        check("system prompt asks for facts, no items for a small chapter", built.system.contains("CHAPTER SUMMARY") && !built.system.contains("ITEMS:"))
        check("schema has sections", (built.schema["required"] as? [String]) == ["sections"])
    }

    static func appliedAnswer() -> BookAnnotator.Applied {
        let doc = XRayBookFixture.doc
        let book = XRayBookFixture.book
        let bookView = XRayBookFixture.bookView
        let archChapter = XRayBookFixture.archChapter
        let job = XRayBookFixture.job
        let answer = XRayBookFixture.answer
        check("empty answer unusable", !BookAnnotator.isUsable([:], job: job))
        check("answer without chapter summary unusable", !BookAnnotator.isUsable(["sections": [["id": "d:docs/arch.md#1-purpose", "summary": "x"]]], job: job))
        check("answer usable", BookAnnotator.isUsable(answer, job: job))
        let applied = BookAnnotator.apply(answer, job: job, to: bookView, lines: doc.editorLines.map(String.init))
        let byId = Dictionary(applied.view.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        check("chapter summary and signature", byId["d:docs/arch.md"]?.summary == "Maps the X-Ray: scanner, store, views." && byId["d:docs/arch.md"]?.summarySignature == archChapter.expectedSignature)
        check("section summaries", byId["d:docs/arch.md#1-purpose"]?.summary == "States the goals of the map." && byId["d:docs/arch.md#3-scanner"]?.summary != nil)
        check("importance keys", applied.importance == ["p:docs/arch.md": "high", "d:docs/arch.md#1-purpose": "critical", "d:docs/arch.md#3-scanner": "normal"])
        let related = applied.view.edges.filter { $0.kind == "related" }
        check("one related edge survives (self, child, unknown dropped)", related.map { "\($0.source)→\($0.target):\($0.label ?? "")" }, ["d:docs/arch.md#1-purpose→d:docs/scanner.md#files:scanner lists files"])
        check("explicit links kept", applied.view.edges.filter { $0.kind == "links" }.count == book.edges.count)
        let items = applied.view.nodes.filter { $0.id.hasPrefix("d:docs/arch.md#3-scanner/") }
        check("five items under the section, no group level (groups under 4 items)", items.count == 5 && items.allSatisfy { $0.kind == "entity" && $0.parent == "d:docs/arch.md#3-scanner" })
        check("item lines clamped into the section", items.allSatisfy { ($0.line ?? 0) >= 13 && ($0.line ?? 0) <= 21 })

        // Re-applying replaces the earlier items and related edges instead of adding to them.
        let reapplied = BookAnnotator.apply(answer, job: job, to: applied.view, lines: doc.editorLines.map(String.init))
        check("re-apply replaces items and refs", reapplied.view.nodes.filter { $0.id.hasPrefix("d:docs/arch.md#3-scanner/") }.count == 5
              && reapplied.view.edges.filter { $0.kind == "related" }.count == 1)
        return applied
    }

    static func headlessDocument() {
        // A document without headings: the AI proposes the sections.
        let plainBook = BookBuilder.build(chapters: [BookBuilder.chapter(path: "notes.txt", text: Array(repeating: "line", count: 60).joined(separator: "\n"))], rootName: "n")
        let plainView = ArchView(id: "docs", nodes: plainBook.nodes, edges: plainBook.edges)
        let plainChapter = BookAnnotator.Book(view: plainView, language: "English").chapters[0]
        let plainJob = BookAnnotator.Job(chapter: plainChapter, window: BookAnnotator.windows(for: plainChapter)[0])
        check("headless prompt says so", BookAnnotator.request(job: plainJob, book: BookAnnotator.Book(view: plainView, language: "English"), lines: Array(repeating: "line", count: 60)).system.contains("no headings"))
        let plainAnswer: [String: Any] = [
            "chapter": ["summary": "Notes.", "importance": "normal"],
            "sections": [["id": "", "title": "Second part", "line": 31, "summary": "B", "importance": "normal", "refs": []],
                         ["id": "", "title": "First part", "line": 1, "summary": "A", "importance": "high", "refs": []]],
        ]
        check("headless answer usable", BookAnnotator.isUsable(plainAnswer, job: plainJob))
        let plainApplied = BookAnnotator.apply(plainAnswer, job: plainJob, to: plainView, lines: Array(repeating: "line", count: 60))
        let plainSections = plainApplied.view.nodes.filter { $0.kind == "section" }
        check("AI sections with ranges", plainSections.map { "\($0.id):\($0.line ?? 0)-\($0.endLine ?? 0)" }, ["d:notes.txt#first-part:1-30", "d:notes.txt#second-part:31-60"])
        check("AI section summaries and importance", plainSections.first?.summary == "A" && plainApplied.importance["d:notes.txt#first-part"] == "high")
    }

    static func partSummaries(_ view: ArchView) {
        let bookView = XRayBookFixture.bookView
        // Parts.
        check("no parts call without chapter summaries", BookAnnotator.partsRequests(view: bookView, language: "English").isEmpty)
        let partsRequests = BookAnnotator.partsRequests(view: view, language: "English")
        check("one parts call listing parts with chapters", partsRequests.count == 1 && partsRequests[0].prompt.contains("- d:docs/ (3 chapters")
              && partsRequests[0].prompt.contains("\"Architecture map\" — Maps the X-Ray: scanner, store, views"))
        let withParts = BookAnnotator.applyParts(["book": ["summary": "All about X-Ray."], "parts": [["id": "d:docs/", "summary": "Design notes."]]], to: view)
        check("part and book summaries applied", withParts.nodes.first { $0.id == "d:docs/" }?.summary == "Design notes." && withParts.nodes.first { $0.kind == "root" }?.summary == "All about X-Ray.")
    }
}
