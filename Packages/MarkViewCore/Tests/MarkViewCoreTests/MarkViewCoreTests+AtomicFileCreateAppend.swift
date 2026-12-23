import Foundation
import os
import XCTest
@testable import MarkViewCore

/// `AtomicFile.create` and `AtomicFile.append` (`AR-24`).
extension MarkViewCoreTests {
    // MARK: AtomicFile.create (AR-24)

    func testAtomicFileCreateWritesANewFileAndNeverReplacesOne() throws {
        let root = try makeScratchFolder()
        let document = root.appendingPathComponent("notes/RES-001.md")
        try AtomicFile.create("first", to: document)
        XCTAssertEqual(try String(contentsOf: document, encoding: .utf8), "first")
        XCTAssertEqual(try mode(of: document) & 0o777, 0o644, "a new file gets the default mode, not the temporary file's")

        XCTAssertThrowsError(try AtomicFile.create("second", to: document)) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .EEXIST, "the refusal says the file exists")
        }
        XCTAssertEqual(try String(contentsOf: document, encoding: .utf8), "first", "the file that was there keeps its bytes")
        XCTAssertEqual(try entries(in: document.deletingLastPathComponent()), ["RES-001.md"], "a refused create leaves nothing next to it")

        let secret = root.appendingPathComponent("secret.json")
        try AtomicFile.create(Data("token".utf8), to: secret, permissions: 0o600)
        XCTAssertEqual(try mode(of: secret) & 0o777, 0o600)
    }

    func testAtomicFileCreateRefusesAFileBehindALink() throws {
        let root = try makeScratchFolder()
        let real = root.appendingPathComponent("real.md")
        try AtomicFile.write("real", to: real)
        let link = root.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertThrowsError(try AtomicFile.create("other", to: link), "a link to an existing file is that file")
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "real")

        let dangling = root.appendingPathComponent("dangling.md")
        let missing = root.appendingPathComponent("created-through-the-link.md")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: missing)
        try AtomicFile.create("through", to: dangling)
        XCTAssertTrue(isSymbolicLink(dangling), "the link stays a link")
        XCTAssertEqual(try String(contentsOf: missing, encoding: .utf8), "through")
    }

    func testAtomicFileCreateThatCannotWriteLeavesNothingBehind() throws {
        try XCTSkipIf(geteuid() == 0, "root writes into a folder the owner cannot")
        let root = try makeScratchFolder()
        let locked = root.appendingPathComponent("locked", isDirectory: true)
        try AtomicFile.create("kept", to: locked.appendingPathComponent("kept.md"))
        XCTAssertEqual(chmod(locked.path, 0o555), 0)
        defer { _ = chmod(locked.path, 0o755) }
        let before = try replacementFolderCount(near: root)
        XCTAssertThrowsError(try AtomicFile.create("lost", to: locked.appendingPathComponent("new.md")))
        XCTAssertEqual(try entries(in: locked), ["kept.md"], "no partial file in the folder that refused it")
        XCTAssertEqual(try String(contentsOf: locked.appendingPathComponent("kept.md"), encoding: .utf8), "kept")
        XCTAssertLessThanOrEqual(try replacementFolderCount(near: root), before, "and nothing in the replacement folder")
    }

    func testAtomicFileCreateHasExactlyOneWinnerPerName() throws {
        let root = try makeScratchFolder()
        let document = root.appendingPathComponent("race.md")
        struct Tally: Sendable {
            var winners: [Int] = []
            var refusals = 0
            var others: [String] = []
        }
        let tally = OSAllocatedUnfairLock(initialState: Tally())
        DispatchQueue.concurrentPerform(iterations: 16) { writer in
            do {
                try AtomicFile.create("writer \(writer)", to: document)
                tally.withLock { $0.winners.append(writer) }
            } catch let error as POSIXError where error.code == .EEXIST {
                tally.withLock { $0.refusals += 1 }
            } catch {
                tally.withLock { $0.others.append(String(describing: error)) }
            }
        }
        let result = tally.withLock { $0 }
        XCTAssertEqual(result.winners.count, 1, "one writer creates the file")
        XCTAssertEqual(result.refusals, 15, "the others are told it exists")
        XCTAssertTrue(result.others.isEmpty, "\(result.others)")
        XCTAssertEqual(try String(contentsOf: document, encoding: .utf8), "writer \(result.winners[0])", "and the file holds that writer's whole text")
        XCTAssertEqual(try entries(in: root), ["race.md"])
    }

    // MARK: AtomicFile.append (AR-24)

    func testAtomicFileAppendCreatesTheFileAndItsFolderThenAddsToIt() throws {
        let root = try makeScratchFolder()
        let log = root.appendingPathComponent("logs/deep/events.jsonl")
        try AtomicFile.append(Data("one\n".utf8), to: log)
        try AtomicFile.append(Data("two\n".utf8), to: log)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "one\ntwo\n")
        XCTAssertEqual(try mode(of: log) & 0o777, 0o644 & ~Int(umaskValue()), "a new log gets the default mode")

        let secret = root.appendingPathComponent("secret.log")
        try AtomicFile.append(Data("a\n".utf8), to: secret, permissions: 0o600)
        try AtomicFile.append(Data("b\n".utf8), to: secret, permissions: 0o644)
        XCTAssertEqual(try mode(of: secret) & 0o777, 0o600, "the mode is that of the file's creation; a later append never widens it")
        XCTAssertEqual(try String(contentsOf: secret, encoding: .utf8), "a\nb\n")
    }

    func testAtomicFileAppendFollowsASymbolicLink() throws {
        let root = try makeScratchFolder()
        let real = root.appendingPathComponent("real.log")
        let link = root.appendingPathComponent("link.log")
        try AtomicFile.append(Data("first\n".utf8), to: real)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try AtomicFile.append(Data("second\n".utf8), to: link)
        XCTAssertTrue(isSymbolicLink(link), "the link stays a link")
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "first\nsecond\n")
    }

    func testAtomicFileAppendThatCannotWriteLeavesTheEarlierRecordsAlone() throws {
        try XCTSkipIf(geteuid() == 0, "a file the owner cannot write is still written by root")
        let root = try makeScratchFolder()
        let log = root.appendingPathComponent("events.jsonl")
        try AtomicFile.append(Data("kept\n".utf8), to: log)

        XCTAssertEqual(chmod(log.path, 0o444), 0)
        XCTAssertThrowsError(try AtomicFile.append(Data("lost\n".utf8), to: log), "a read-only file takes no record")
        XCTAssertEqual(chmod(log.path, 0o644), 0)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "kept\n")

        let locked = root.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(locked.path, 0o555), 0)
        defer { _ = chmod(locked.path, 0o755) }
        XCTAssertThrowsError(try AtomicFile.append(Data("lost\n".utf8), to: locked.appendingPathComponent("new.log")),
                             "a read-only folder takes no new log")
        XCTAssertEqual(try entries(in: locked), [], "and keeps no partial file")
    }

    func testAtomicFileAppendKeepsEveryRecordOfConcurrentWriters() throws {
        let root = try makeScratchFolder()
        let log = root.appendingPathComponent("shared.jsonl")
        let writers = 8, records = 200
        DispatchQueue.concurrentPerform(iterations: writers) { writer in
            for record in 0..<records {
                // The first append of every writer races to create the file.
                try? AtomicFile.append(Data("writer \(writer) record \(record)\n".utf8), to: log)
            }
        }
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, writers * records, "no record is lost or overwritten")
        XCTAssertEqual(Set(lines).count, writers * records, "no record is doubled or cut")
        XCTAssertTrue(lines.allSatisfy { $0.hasPrefix("writer ") && $0.contains(" record ") })
    }

    func umaskValue() -> mode_t {
        let current = umask(0)
        umask(current)
        return current
    }
}
