import Foundation
import os
import OSLog
import XCTest
@testable import MarkViewCore

final class MarkViewCoreTests: XCTestCase {
    func testSubprocessRunAndOutputCap() async {
        let ok = await Subprocess.run(SubprocessSpec(executable: "/bin/echo", arguments: ["hello", "world"]))
        XCTAssertTrue(ok.succeeded)
        XCTAssertEqual(ok.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "hello world")

        let capped = await Subprocess.run(SubprocessSpec(
            executable: "/bin/sh",
            arguments: ["-c", "yes abcdefghijklmnopqrstuvwxyz | head -n 500"],
            timeout: 5,
            maxOutputBytes: 1024
        ))
        XCTAssertTrue(capped.truncated)
        XCTAssertLessThanOrEqual(capped.stdout.utf8.count, 1024)
    }

    func testSubprocessTimeoutEscalation() async {
        let timedOut = await Subprocess.run(SubprocessSpec(
            executable: "/usr/bin/python3",
            arguments: ["-c", "import signal, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(10)"],
            timeout: 0.2
        ))
        XCTAssertTrue(timedOut.timedOut)
    }

    func testSubprocessMergesEnvironmentAndRespectsExtraPATH() async throws {
        // Environment override merges with inherited environment instead of wiping it (`FU-04`).
        let merged = await Subprocess.run(SubprocessSpec(
            executable: "/bin/sh",
            arguments: ["-c", "printf '%s|%s' \"$PATH\" \"$MARKVIEW_TEST_ENV\""]
        ).with { $0.environment = ["MARKVIEW_TEST_ENV": "merged-ok"] })
        XCTAssertTrue(merged.succeeded)
        let parts = merged.stdout.components(separatedBy: "|")
        XCTAssertEqual(parts.count, 2)
        XCTAssertFalse(parts[0].isEmpty, "Inherited PATH must be preserved when spec.environment is set")
        XCTAssertEqual(parts[1], "merged-ok")

        // `settings.cli.extraPATH` resolves custom binary locations (`FU-04`).
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvbin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let toolURL = tempDir.appendingPathComponent("mv-custom-tool")
        try AtomicFile.write("#!/bin/sh\necho extra-path-ok\n", to: toolURL, permissions: 0o755)

        let settings = Settings.standard
        let previous = settings.stored(Setting.extraPATH)
        settings.set(tempDir.path, for: Setting.extraPATH)
        defer {
            if let previous { settings.set(previous, for: Setting.extraPATH) }
            else { settings.remove(Setting.extraPATH) }
        }

        let resolved = Subprocess.resolveExecutable("mv-custom-tool")
        XCTAssertEqual(resolved, toolURL.path)
        let res = await Subprocess.run(SubprocessSpec(executable: "mv-custom-tool"))
        XCTAssertTrue(res.succeeded)
        XCTAssertEqual(res.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "extra-path-ok")
    }

    func testSubprocessDoesNotHangOnDetachedDescendantHoldingStdout() async {
        // Spawns a background sleep child that keeps stdout open after parent exits;
        // Subprocess.run must return promptly without blocking on unbounded readDataToEndOfFile (`FU-04`).
        let res = await Subprocess.run(SubprocessSpec(
            executable: "/bin/sh",
            arguments: ["-c", "echo parent-done; sleep 3 &"],
            timeout: 2
        ))
        XCTAssertEqual(res.exitCode, 0)
        XCTAssertFalse(res.timedOut)
        XCTAssertTrue(res.stdout.contains("parent-done"))
        XCTAssertLessThan(res.durationMs, 1500)
    }

    func testSubprocessCancellationAndProcessGroupKill() async {
        // Pre-cancelled Task must abort before/during launch and not block (`FU-04`).
        let canceledTask = Task { () -> SubprocessResult in
            try? await Task.sleep(nanoseconds: 20_000_000)
            return await Subprocess.run(SubprocessSpec(
                executable: "/bin/sleep",
                arguments: ["5"],
                timeout: 5
            ))
        }
        canceledTask.cancel()
        let canceled = await canceledTask.value
        XCTAssertFalse(canceled.succeeded)
        XCTAssertLessThan(canceled.durationMs, 1500)

        // Timed-out parent spawning a child process group must terminate promptly (`FU-04`).
        let groupTimedOut = await Subprocess.run(SubprocessSpec(
            executable: "/bin/sh",
            arguments: ["-c", "sleep 10 & wait"],
            timeout: 0.25
        ))
        XCTAssertTrue(groupTimedOut.timedOut)
        XCTAssertLessThan(groupTimedOut.durationMs, 3000)
    }

    /// What AppLog promises (AR-24): a message reaches the unified log under the app's subsystem and its category, a dynamic string
    /// in it is stored as `<private>`, and the static text and the numbers stay readable. Read back from this process's own log.
    func testAppLogKeepsInterpolatedStringsPrivate() throws {
        let secret = "SECRET-\(UUID().uuidString)"
        let started = Date().addingTimeInterval(-1)
        AppLog.store.error("probe failed: \(secret) after \(7) tries")

        let store: OSLogStore
        do { store = try OSLogStore(scope: .currentProcessIdentifier) } catch { throw XCTSkip("The process log store is not readable here: \(error)") }
        var found: OSLogEntryLog?
        for _ in 0..<6 where found == nil {
            let entries = try store.getEntries(at: store.position(date: started),
                                               matching: NSPredicate(format: "subsystem == %@", AppLog.subsystem))
            found = entries.compactMap { $0 as? OSLogEntryLog }.first { $0.composedMessage.hasPrefix("probe ") }
            if found == nil { Thread.sleep(forTimeInterval: 0.3) }
        }
        let entry = try XCTUnwrap(found, "the message did not reach the unified log")
        XCTAssertEqual(entry.category, "store")
        XCTAssertEqual(entry.composedMessage, "probe failed: <private> after 7 tries")
        XCTAssertFalse(entry.composedMessage.contains(secret))
    }
}
