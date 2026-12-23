import Foundation
import AppKit
import Combine
import CoreText
import PDFKit
import SQLite3
import MarkViewCore
import XCTest
@testable import MarkView

private struct WorkspaceRedesignFixture {
    static var checks = 0

    static func check(_ condition: Bool, _ message: String, line: UInt = #line) {
        checks += 1
        XCTAssertTrue(condition, message, line: line)
    }

    /// The app writes the live status through the lifecycle service; the checks write it the same way (`FrontMatter.writeFile`), byte for byte.
    nonisolated static func writeReady(_ overview: URL) -> @Sendable (String) -> Bool {
        { _ in
            guard let text = try? String(contentsOf: overview, encoding: .utf8) else { return false }
            var (front, body) = FrontMatter.split(text)
            front.set("status", "ready")
            return (try? front.writeFile(body: body, to: overview)) != nil
        }
    }

    static func makeSearchPDF(at url: URL) throws {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data)!
        var box = CGRect(x: 0, y: 0, width: 400, height: 600)
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        for text in ["First page", "pdf_unified_needle"] {
            context.beginPDFPage(nil)
            let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font
            ]))
            context.textPosition = CGPoint(x: 40, y: 500)
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
        try (data as Data).write(to: url)
    }

    static func run() async throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent("markview-redesign-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: project) }
        let feature = project.appendingPathComponent("docs/features/demo")
        try writeProject(project, feature: feature)
        try await checkFirstHandoff(project: project, feature: feature)
        try await checkChangedHandoff(project: project, feature: feature)
        try await checkDamagedRevision(project: project)
        try await checkLifecycleStatusWrite(project: project)
        try writeSearchDocuments(project)
        try checkDocumentSearch(project)
        let search = ProjectSearchIndex()
        try await checkProjectSearch(search, project: project)
        try await checkSearchExclusions(search, project: project)
        try await checkSearchRefresh(search, project: project)
        try await checkChangeReview(project)
        XCTAssertGreaterThan(checks, 0)
    }

    private static func writeProject(_ project: URL, feature: URL) throws {
        try FileManager.default.createDirectory(at: feature.appendingPathComponent("questions"), withIntermediateDirectories: true)
        try "---\ntitle: Demo\nstatus: draft\n---\n\nOriginal overview.\n".write(
            to: feature.appendingPathComponent("overview.md"), atomically: true, encoding: .utf8)
        try "First answer.\n".write(to: feature.appendingPathComponent("questions/Q-001.md"),
                                      atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: project.appendingPathComponent("src"), withIntermediateDirectories: true)
        try "func workspaceSearch() {}\n".write(to: project.appendingPathComponent("src/main.swift"),
                                                   atomically: true, encoding: .utf8)
        try "secret-value".write(to: project.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "ignored-content".write(to: project.appendingPathComponent(".git/internal.md"),
                                        atomically: true, encoding: .utf8)
    }

    private static func checkFirstHandoff(project: URL, feature: URL) async throws {
        let handoff = SpecificationHandoffStore.shared
        let symlink = feature.appendingPathComponent("unpublished-link")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: project.appendingPathComponent("src"))
        let unpublished = try await handoff.readyState(project: project, slug: "demo")
        check(unpublished == nil, "the start list skips unpublished folders without traversing their files")
        let draftState = try await handoff.state(project: project, slug: "demo")
        check(draftState.revision == nil && draftState.currentHashes.isEmpty, "the handoff panel does not hash an unpublished folder")
        try FileManager.default.removeItem(at: symlink)
        try await handoff.setLinkedFiles(["src/main.swift", "src/missing.swift"], project: project, slug: "demo")
        let first = try await handoff.markReady(project: project, slug: "demo", actor: "Boris", commitStatus: Self.writeReady(feature.appendingPathComponent("overview.md")))
        check(first.number == 1 && first.actor == "Boris", "first handoff records revision and actor")
        check(first.linkedFiles == ["src/main.swift", "src/missing.swift"], "explicit links survive missing files")
        let ready = try await handoff.state(project: project, slug: "demo")
        check(ready.isReady && !ready.hasChanged, "published handoff matches current folder")
        let listState = try await handoff.readyState(project: project, slug: "demo")
        check(listState?.revision?.number == first.number && listState?.hasChanged == false, "the start list shows a published handoff")
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try await handoff.readyState(project: project, slug: "demo"); return false }
            catch is CancellationError { return true }
            catch { return false }
        }
        check(await cancelled.value, "an obsolete start-list read stops when cancelled")
        check((try String(contentsOf: feature.appendingPathComponent("overview.md"), encoding: .utf8)).contains("status: ready"),
              "initial handoff marks specification ready")
    }

    private static func checkChangedHandoff(project: URL, feature: URL) async throws {
        let handoff = SpecificationHandoffStore.shared
        try "Updated answer.\n".write(to: feature.appendingPathComponent("questions/Q-001.md"),
                                        atomically: true, encoding: .utf8)
        try "Added externally.\n".write(to: feature.appendingPathComponent("discussion.md"),
                                          atomically: true, encoding: .utf8)
        let changed = try await handoff.state(project: project, slug: "demo")
        let changedListState = try await handoff.readyState(project: project, slug: "demo")
        check(changedListState?.hasChanged == true, "the start list detects changed published files")
        check(changed.changes.contains { $0.path == "questions/Q-001.md" && $0.kind == .modified },
              "external modifications appear")
        check(changed.changes.contains { $0.path == "discussion.md" && $0.kind == .added },
              "external additions appear")
        let old = try await handoff.snapshotText(project: project, slug: "demo", revision: 1,
                                                  path: "questions/Q-001.md")
        check(old == "First answer.\n", "handed-off snapshot stays immutable")

        try FileManager.default.removeItem(at: feature.appendingPathComponent("questions/Q-001.md"))
        let deleted = try await handoff.state(project: project, slug: "demo")
        check(deleted.changes.contains { $0.path == "questions/Q-001.md" && $0.kind == .deleted },
              "external deletion appears")
        let second = try await handoff.markReady(project: project, slug: "demo", actor: "Developer", commitStatus: Self.writeReady(feature.appendingPathComponent("overview.md")))
        let current = try await handoff.state(project: project, slug: "demo")
        check(second.number == 2 && !current.hasChanged, "ready again publishes a clean independent revision")
        check(current.history.count == 2 && current.currentHashes["questions/Q-001.md"] == nil,
              "history is retained and deleted file is absent")
        let metadata = project.appendingPathComponent(".dde/cache")
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        try FileManager.default.removeItem(at: project.appendingPathComponent(".dde"))
        check((try await handoff.state(project: project, slug: "demo")).history.count == 2,
              "metadata removal leaves handoff history intact")
    }

    private static func checkDamagedRevision(project: URL) async throws {
        let handoff = SpecificationHandoffStore.shared
        // A revision whose record cannot be read is skipped by the history, left as it is, and never collided with (AR-36).
        let secondRecord = project.appendingPathComponent("docs/handoffs/demo/revisions/000002/record.json")
        let cutRecord = Data("{ \"number\": 2, ".utf8)
        try cutRecord.write(to: secondRecord)
        let withDamaged = try await handoff.state(project: project, slug: "demo")
        check(withDamaged.history.map(\.number) == [1] && (try? Data(contentsOf: secondRecord)) == cutRecord,
              "a damaged revision record is left out of the history and left as it is")
        let third = try await handoff.markReady(project: project, slug: "demo", actor: "Developer", commitStatus: { _ in true })
        check(third.number == 3 && (try? Data(contentsOf: secondRecord)) == cutRecord,
              "the next revision is numbered after the damaged one and does not replace it")
        check((try await handoff.state(project: project, slug: "demo")).history.map(\.number) == [1, 3], "the readable revisions stay in the history")
        do {
            try await handoff.setLinkedFiles(["../outside.md"], project: project, slug: "demo")
            check(false, "a link cannot escape the project")
        } catch HandoffError.invalidPath {
            check(true, "a link cannot escape the project")
        }
    }

    private static func checkLifecycleStatusWrite(project: URL) async throws {
        let handoff = SpecificationHandoffStore.shared
        // The status can be written by the lifecycle service instead of by the handoff (issue-lifecycle-management).
        let gated = project.appendingPathComponent("docs/features/gated")
        try FileManager.default.createDirectory(at: gated, withIntermediateDirectories: true)
        let gatedOverview = gated.appendingPathComponent("overview.md")
        let gatedText = "---\ntitle: Gated\nstatus: draft\n---\n\nGated overview.\n"
        try gatedText.write(to: gatedOverview, atomically: true, encoding: .utf8)
        final class Seen: @unchecked Sendable { var from = "" }
        let seen = Seen()
        let refused = try? await handoff.markReady(project: project, slug: "gated", actor: "Boris", commitStatus: { _ in false })
        check(refused == nil, "a status write the lifecycle declines fails the handoff")
        check((try String(contentsOf: gatedOverview, encoding: .utf8)) == gatedText, "a declined status write leaves the overview alone")
        check((try await handoff.state(project: project, slug: "gated")).history.isEmpty, "a declined status write removes the new revision")
        let committed = try await handoff.markReady(project: project, slug: "gated", actor: "Boris", commitStatus: { from in
            seen.from = from
            return Self.writeReady(gatedOverview)(from)
        })
        let gatedState = try await handoff.state(project: project, slug: "gated")
        check(committed.number == 1 && seen.from == "draft", "the lifecycle write is told the status it replaces")
        check(gatedState.isReady && !gatedState.hasChanged, "a status written by the lifecycle matches the handed-off snapshot")
        check((try String(contentsOf: gatedOverview, encoding: .utf8)).contains("status: ready"), "the lifecycle write sets ready")
    }

    private static func writeSearchDocuments(_ project: URL) throws {
        try makeSearchPDF(at: project.appendingPathComponent("report.pdf"))
        let word = NSAttributedString(string: "word_unified_needle")
        let wordData = try word.data(from: NSRange(location: 0, length: word.length),
                                     documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        try wordData.write(to: project.appendingPathComponent("report.docx"))
        let largeText = String(repeating: "x", count: ProjectSearchIndex.maximumTextBytes + 10) + "\nlarge_deferred_needle\n"
        try largeText.write(to: project.appendingPathComponent("large.swift"), atomically: true, encoding: .utf8)
    }

    private static func checkDocumentSearch(_ project: URL) throws {
        let ftsURL = project.appendingPathComponent("document-search.sqlite")
        var ftsDB: OpaquePointer?
        check(sqlite3_open(ftsURL.path, &ftsDB) == SQLITE_OK, "document FTS fixture opens")
        check(sqlite3_exec(ftsDB, "CREATE VIRTUAL TABLE fts_documents USING fts5(document_id, title, content)", nil, nil, nil) == SQLITE_OK,
              "document FTS fixture is created")
        check(sqlite3_exec(ftsDB, "INSERT INTO fts_documents VALUES ('docs/features/demo/overview.md', 'Demo', 'alpha distant beta')", nil, nil, nil) == SQLITE_OK,
              "document FTS fixture is populated")
        sqlite3_close(ftsDB)
        let indexed = ProjectDocumentSearch.search(databasePath: ftsURL.path, query: "alpha beta")
        check(indexed.contains { $0.path == "docs/features/demo/overview.md" },
              "the shared search includes indexed documents matching separate terms")
        check(ProjectDocumentSearch.search(databasePath: ftsURL.path, query: "\" OR *").isEmpty,
              "special search characters cannot change the FTS expression")
        check(ProjectDocumentSearch.search(databasePath: project.appendingPathComponent("missing.sqlite").path, query: "alpha").isEmpty,
              "missing document index fails without creating a database")
    }

    private static func checkProjectSearch(_ search: ProjectSearchIndex, project: URL) async throws {
        try await search.rebuild(root: project, progress: { _ in })
        let names = await search.search("main.swift")
        check(names.contains { $0.scope == .file && $0.path == "src/main.swift" }, "filename search")
        let contents = await search.search("workspaceSearch")
        check(contents.contains { $0.scope == .content && $0.path == "src/main.swift" && $0.line == 1 },
              "source content search with line")
        let taskResults = await search.search("Gated overview")
        check(taskResults.contains { $0.scope == .content && $0.path == "docs/features/gated/overview.md" },
              "feature and task documents are included in project-wide search")
        try await checkDeferredDocumentSearch(project)
        let pdfResults = await search.search("pdf_unified_needle")
        check(pdfResults.contains { $0.scope == .content && $0.path == "report.pdf" && $0.page == 2 },
              "PDF text search returns its page")
        let wordResults = await search.search("word_unified_needle")
        check(wordResults.contains { $0.scope == .content && $0.path == "report.docx" },
              "Word document text is searchable")
        let largeResults = await search.search("large_deferred_needle")
        check(largeResults.contains { $0.scope == .content && $0.path == "large.swift" && $0.line == 2 },
              "large source files are searched on demand beyond the memory index limit")
        check(ProjectSearchIndex.snippet(String(repeating: "x", count: 300) + "needle", matching: "needle").contains("needle"),
              "a long-line excerpt includes the match")
    }

    private static func checkDeferredDocumentSearch(_ project: URL) async throws {
        let deferredSearch = ProjectSearchIndex(textBudget: 0)
        try await deferredSearch.rebuild(root: project, progress: { _ in })
        let deferredPDF = await deferredSearch.search("pdf_unified_needle")
        check(deferredPDF.contains { $0.path == "report.pdf" && $0.page == 2 },
              "PDF text remains searchable after the memory budget is exhausted")
        let deferredWord = await deferredSearch.search("word_unified_needle")
        check(deferredWord.contains { $0.path == "report.docx" },
              "Word text remains searchable after the memory budget is exhausted")
    }

    private static func checkSearchExclusions(_ search: ProjectSearchIndex, project: URL) async throws {
        let outside = project.deletingLastPathComponent().appendingPathComponent("outside-" + UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: outside) }
        try "outside_private_needle".write(to: outside, atomically: true, encoding: .utf8)
        let largeURL = project.appendingPathComponent("large.swift")
        try FileManager.default.removeItem(at: largeURL)
        try FileManager.default.createSymbolicLink(at: largeURL, withDestinationURL: outside)
        check((await search.search("outside_private_needle")).isEmpty, "a deferred file replaced with an outside symlink is not read")
        try FileManager.default.removeItem(at: largeURL)
        check((await search.search("secret-value")).isEmpty, "credential content excluded")
        check((await search.search("ignored-content")).isEmpty, "Git metadata excluded")
        check((await search.search("First answer")).isEmpty, "immutable handoff copies excluded from search")
    }

    private static func checkSearchRefresh(_ search: ProjectSearchIndex, project: URL) async throws {
        try Array(repeating: "needle", count: 160).joined(separator: "\n").write(
            to: project.appendingPathComponent("000-many-results.md"), atomically: true, encoding: .utf8)
        try "No matching content.\n".write(to: project.appendingPathComponent("zzz-needle.md"),
                                             atomically: true, encoding: .utf8)
        try await search.rebuild(root: project, progress: { _ in })
        check((await search.search("needle")).contains { $0.scope == .file && $0.path == "zzz-needle.md" },
              "filename search continues after content result limit")
        try FileManager.default.removeItem(at: project.appendingPathComponent("src/main.swift"))
        try await search.rebuild(root: project, progress: { _ in })
        check((await search.search("workspaceSearch")).isEmpty, "refresh removes deleted content")
    }

    private static func checkChangeReview(_ project: URL) async throws {
        let changes = ProjectChangeScanner()
        try await changes.open(project)
        try "A new external note.\n".write(to: project.appendingPathComponent("note.md"),
                                              atomically: true, encoding: .utf8)
        let observed = try await changes.refresh()
        check(observed.contains { $0.path == "note.md" && $0.kind == .added &&
            $0.current == "A new external note.\n" }, "review records externally added text")
        await changes.acknowledge()
        check((try await changes.refresh()).isEmpty, "mark reviewed establishes a new baseline")
        try "Revised external note.\n".write(to: project.appendingPathComponent("note.md"),
                                              atomically: true, encoding: .utf8)
        let modified = try await changes.refresh()
        check(modified.contains { $0.path == "note.md" && $0.kind == .modified &&
            $0.before == "A new external note.\n" && $0.current == "Revised external note.\n" },
            "review compares old and current text")
        try FileManager.default.removeItem(at: project.appendingPathComponent("note.md"))
        let removed = try await changes.refresh()
        check(removed.contains { $0.path == "note.md" && $0.kind == .deleted },
              "review detects external deletion")
    }
}

extension EditorHostTests {
    func testWorkspaceRedesign() async throws {
        try await WorkspaceRedesignFixture.run()
    }
}
