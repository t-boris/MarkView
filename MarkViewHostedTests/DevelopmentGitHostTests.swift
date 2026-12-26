import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The Development session in a real git repository under the home folder: git moves the files (through the app's
/// own way of starting a child process), the session's watcher notices, and what the X-Ray page is sent is read back.
@MainActor
final class DevelopmentGitHostTests: XCTestCase {
    private var stand: DevelopmentPageStand!
    private let invoice = DevelopmentPageStand.invoice
    private let tax = DevelopmentPageStand.tax
    private let product = DevelopmentPageStand.product
    private let invoiceText = DevelopmentPageStand.invoiceText
    private let makefile = "Makefile"

    override func setUp() async throws {
        var files = DevelopmentPageStand.shop
        files[makefile] = "all:\n\techo build\n"
        // As in a real project, the app's own folder is not committed.
        files[".gitignore"] = ".dde/\n"
        stand = try await DevelopmentPageStand(files: files, git: true)
    }

    override func tearDown() async throws { stand.close() }

    private func git(_ arguments: String...) async { await developmentGit(arguments, in: stand.root) }

    private func state() async throws -> [String: Any] {
        let json = await stand.stateJSON()
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    /// The differing files the page is sent, with their status.
    private func marked() async throws -> [String: String] {
        var result: [String: String] = [:]
        for entry in try await state()["files"] as? [[String: Any]] ?? [] {
            let detail = entry["detail"] as? [String: Any] ?? [:]
            result[detail["path"] as? String ?? ""] = detail["status"] as? String ?? ""
        }
        return result
    }

    private func projectCount() async throws -> Int? { (try await state()["counts"] as? [String: Int])?["project"] }

    // MARK: - The baseline is the files, not a commit

    func testUncommittedChangesBeforeSwitchOnAreNotMarkedAndACommitMovesNothing() async throws {
        try stand.write(invoiceText + "// not committed\n", to: invoice)
        try stand.write("struct Draft {}\n", to: "Sources/Billing/Draft.swift")
        try await stand.rescan()
        let dirty = await developmentGit(["status", "--porcelain"], in: stand.root)
        XCTAssertTrue(dirty.contains("Invoice.swift") && dirty.contains("Draft.swift"), "the work tree is dirty before the view is on: \(dirty)")

        try await stand.switchOn()
        try await Task.sleep(nanoseconds: 600_000_000)
        var shown = try await marked()
        XCTAssertTrue(shown.isEmpty, "what was uncommitted at switch-on is the baseline: \(shown)")
        let started = try XCTUnwrap(stand.session.startedAt)

        try stand.write("struct Tax {\n    func rate(_ c: String) -> Double { 0.25 }\n}\n", to: tax)
        try await stand.waitForChanges([tax])
        shown = try await marked()
        XCTAssertEqual(shown, [tax: "modified"])

        // A commit of everything: the marks stay and the baseline does not move.
        await git("add", "-A")
        await git("commit", "-q", "-m", "Work")
        let clean = await developmentGit(["status", "--porcelain"], in: stand.root)
        XCTAssertEqual(clean, "")
        // One more change proves that the files were compared again after the commit.
        try stand.write("struct Product {\n    let name: String\n    func label() -> String { name + \"!\" }\n}\n", to: product)
        try await stand.waitForChanges([tax, product])
        shown = try await marked()
        XCTAssertEqual(shown, [tax: "modified", product: "modified"], "the commit cleared nothing")
        XCTAssertEqual(stand.session.startedAt, started, "and took no new baseline")
    }

    func testABranchChangeMarksWhatNowDiffersAndUnmarksWhatIsIdenticalAgain() async throws {
        let price = "Sources/Catalog/Price.swift"
        await git("checkout", "-q", "-b", "feature")
        try stand.write("struct Product {\n    let name: String\n    func label() -> String { name.uppercased() }\n}\n", to: product)
        try stand.write("struct Price { let cents: Int }\n", to: price)
        await git("rm", "-q", tax)
        await git("add", "-A")
        await git("commit", "-q", "-m", "Feature")
        await git("checkout", "-q", "main")
        try await stand.rescan()

        try await stand.switchOn()
        var shown = try await marked()
        XCTAssertTrue(shown.isEmpty)

        await git("checkout", "-q", "feature")
        try await stand.waitForChanges([product, price, tax])
        try await stand.rescan()
        shown = try await marked()
        XCTAssertEqual(shown, [product: "modified", price: "added", tax: "removed"], "what differs on the other branch")

        await git("checkout", "-q", "main")
        try await stand.waitForChanges([])
        try await stand.rescan()
        shown = try await marked()
        XCTAssertTrue(shown.isEmpty, "identical to the baseline again: \(shown)")
        let count = try await projectCount()
        XCTAssertEqual(count, 0)
    }

    func testCheckingOutAFileAndStashingRestoreTheBaselineAndUnmark() async throws {
        try await stand.switchOn()
        try stand.write(invoiceText + "// edit\n", to: invoice)
        try await stand.waitForChanges([invoice])
        await git("checkout", "--", invoice)
        try await stand.waitForChanges([])
        var shown = try await marked()
        XCTAssertTrue(shown.isEmpty, "git checkout -- file: \(shown)")

        try stand.write(invoiceText + "// edit\n", to: invoice)
        try stand.write("struct Tax {}\n", to: tax)
        try await stand.waitForChanges([invoice, tax])
        await git("stash", "-q")
        try await stand.waitForChanges([])
        shown = try await marked()
        XCTAssertTrue(shown.isEmpty, "git stash: \(shown)")

        await git("stash", "pop", "-q")
        try await stand.waitForChanges([invoice, tax])
        shown = try await marked()
        XCTAssertEqual(shown, [invoice: "modified", tax: "modified"], "the stash is back: so are the marks")
    }

    func testFilesChangedWhileTheViewIsOffAreMarkedWhenItIsSwitchedOnAgain() async throws {
        try await stand.switchOn()
        let started = try XCTUnwrap(stand.session.startedAt)
        stand.session.setOn(false)
        var sent = try await state()
        XCTAssertEqual(sent["on"] as? Bool, false)

        try stand.write(invoiceText + "// while off\n", to: invoice)
        try stand.write("struct Tax {}\n", to: tax)
        // The files are followed while the view is off; the page is sent nothing.
        try await stand.waitForChanges([invoice, tax])
        sent = try await state()
        XCTAssertEqual(sent["on"] as? Bool, false)
        XCTAssertNil(sent["files"].flatMap { ($0 as? [Any])?.isEmpty == false ? $0 : nil }, "\(sent)")
        // One of them is back at its baseline before the view is on again.
        await git("checkout", "--", tax)
        try await stand.waitForChanges([invoice])

        stand.session.setOn(true)
        let shown = try await marked()
        XCTAssertEqual(shown, [invoice: "modified"], "what differs at switch-on, and not what came back")
        XCTAssertEqual(stand.session.startedAt, started, "the same session")
    }

    // MARK: - What the session does not look at

    func testIgnoredFoldersAndAWorktreeInsideTheProjectProduceNothing() async throws {
        try await stand.switchOn()
        await git("worktree", "add", "-q", ".claude/worktrees/x", "-b", "agent")
        XCTAssertTrue(FileManager.default.fileExists(atPath: stand.root.appendingPathComponent(".claude/worktrees/x/" + invoice).path), "a whole copy of the project")
        let ignored = [
            ".dde/cache/index.json", ".git/info/development-note", "build/Generated.swift", ".build/debug/Module.swift",
            "node_modules/pkg/index.js", "dist/bundle.js", "DerivedData/Build/Thing.swift", ".venv/lib/site.py",
            "docs/handoffs/2026-12-24/Notes.swift", ".claude/worktrees/x/" + invoice, ".claude/worktrees/x/Sources/New.swift"
        ]
        // Create every ignored file before writing the sentinel: once the sentinel change is seen,
        // the watcher has processed all preceding ignored creations too.
        for (index, path) in ignored.enumerated() {
            try stand.write("// \(index)\nstruct Generated\(index) {}\n", to: path)
        }
        let sentinel = invoiceText + "// created\n"
        try stand.write(sentinel, to: invoice)
        try await xrayWait(2000) { self.stand.session.changes.first { $0.path == self.invoice }?.current == sentinel }
        XCTAssertEqual(stand.session.changes.map(\.path), [invoice], "ignored creations produce nothing")
        // The same files changed again, now that they exist.
        for path in ignored { try stand.write("// again\n", to: path) }
        try stand.write(invoiceText + "// last\n", to: invoice)
        try await xrayWait(2000) { self.stand.session.changes.first { $0.path == self.invoice }?.current == self.invoiceText + "// last\n" }
        XCTAssertEqual(stand.session.changes.map(\.path), [invoice])
        let shown = try await marked()
        XCTAssertEqual(shown, [invoice: "modified"])
        let count = try await projectCount()
        XCTAssertEqual(count, 1)
    }

    func testAChangeToAFileTheXRayDoesNotRepresentKeepsTheIdleState() async throws {
        let config = "config/settings.yml"
        try await stand.switchOn()
        try await stand.show()
        try stand.write("all:\n\techo changed\n", to: makefile)
        try stand.write("retries: 3\n", to: config)
        try await stand.waitForChanges([makefile, config])
        try await stand.rescan()
        for path in [makefile, config] {
            let known = stand.store.snapshot?.views.contains { $0.nodes.contains { $0.path == path } } ?? false
            XCTAssertFalse(known, "the X-Ray has no element for \(path)")
        }
        let sent = try await state()
        XCTAssertEqual((sent["counts"] as? [String: Int])?["project"], 0, "\(sent)")
        XCTAssertTrue((sent["files"] as? [Any] ?? []).isEmpty)
        XCTAssertTrue((sent["marks"] as? [String: Any] ?? [:]).isEmpty)
        try await stand.show()
        let seen = try await stand.look(at: invoice)
        XCTAssertTrue((seen["strip"] as? String ?? "").contains("No development in progress"), "\(seen)")
        XCTAssertEqual(seen["badges"] as? Int, 0)
        XCTAssertFalse((seen["since"] as? String ?? "").contains("in progress"), "\(seen)")
    }

    // MARK: - Nothing is written

    /// Every file under the project folder with its size and modification date, hidden folders included.
    private func listing() throws -> [String: String] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let walker = try XCTUnwrap(FileManager.default.enumerator(at: stand.root, includingPropertiesForKeys: keys, options: []))
        var result: [String: String] = [:]
        let prefix = stand.root.resolvingSymlinksInPath().path + "/"
        while let url = walker.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: Set(keys))
            let path = url.resolvingSymlinksInPath().path.replacingOccurrences(of: prefix, with: "")
            result[path] = values.isRegularFile == true
                ? "\(values.fileSize ?? -1) \(values.contentModificationDate?.timeIntervalSince1970 ?? 0)" : "folder"
        }
        return result
    }

    func testASessionWithChangesAndStartOverWritesNothingIntoTheProject() async throws {
        try stand.write("{}\n", to: ".dde/marker.json")
        let before = try listing()
        XCTAssertTrue(before.keys.contains { $0.hasPrefix(".dde/") })
        XCTAssertTrue(before.keys.contains { $0.hasPrefix(".git/") })

        try await stand.switchOn()
        try stand.write(invoiceText + "extension Invoice { func isEmpty() -> Bool { lines.isEmpty } }\n", to: invoice)
        try FileManager.default.removeItem(at: stand.root.appendingPathComponent(tax))
        try await stand.waitForChanges([invoice, tax])
        var shown = try await marked()
        XCTAssertEqual(shown, [invoice: "modified", tax: "removed"])
        XCTAssertTrue(stand.session.inspect(invoice), "the line-by-line difference is shown from memory")
        stand.session.endInspection()

        let started = try XCTUnwrap(stand.session.startedAt)
        stand.session.startOver()
        try await xrayWait(1000) { self.stand.session.isReady }
        XCTAssertGreaterThan(try XCTUnwrap(stand.session.startedAt), started)
        try stand.write(invoiceText, to: invoice)
        try await stand.waitForChanges([invoice])
        shown = try await marked()
        XCTAssertEqual(shown, [invoice: "modified"])
        stand.session.setOn(false)
        stand.session.reset()

        var after = try listing()
        var expected = before
        // What the test itself did to the project.
        for path in [invoice, tax] { after[path] = nil; expected[path] = nil }
        XCTAssertEqual(Set(after.keys), Set(expected.keys), "no file appeared or went: \(Set(after.keys).symmetricDifference(expected.keys))")
        XCTAssertEqual(after, expected, "no file was written")
    }
}
