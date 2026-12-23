import Darwin
import Foundation
import XCTest
@testable import MarkView

private func projectChangesFootprintMB() -> Double {
    var info = rusage_info_v4()
    let status = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    return status == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : -1
}

private final class NotificationCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.lock(); value += 1; lock.unlock() }
        func count() -> Int { lock.lock(); defer { lock.unlock() }; return value }
}

extension EditorHostTests {
    func testProjectChangeScannerAndWatcher() async throws {
        let checks = ProjectChangeChecks()
        defer { try? FileManager.default.removeItem(at: checks.root) }
        checks.writeInitialFiles()

        let scanner = ProjectChangeScanner()
        try await scanner.open(checks.root)
        checks.check(try await scanner.refresh().isEmpty, "an unchanged project reports no changes")
        try await checks.checkTextChanges(scanner)
        try await checks.checkUnreadFileChanges(scanner)
        try await checks.checkWalkHoldsOneFile()
        await checks.checkWatcher()
    }
}

/// A temporary project that is changed behind the back of the scanner and the watcher.
private struct ProjectChangeChecks: ConditionFirstChecks {
    let fm = FileManager.default
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-changes-\(UUID().uuidString)", isDirectory: true)

    func write(_ path: String, _ data: Data) {
        let url = root.appendingPathComponent(path)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }
    func write(_ path: String, _ text: String) { write(path, Data(text.utf8)) }
    /// Filesystem dates have a resolution; a later write must look newer.
    func waitForNewerDate() { usleep(20_000) }

    func writeInitialFiles() {
        write("notes.md", "first\n")
        write("picture.png", Data(repeating: 7, count: 4_096))
        write("large.log", Data(repeating: 65, count: ProjectChangeScanner.maximumHashBytes + 1))
        write(".turbo/cache/task.log", "cached output\n")
        write(".claude/worktrees/feature/app.swift", "let copy = 1\n")
        write(".claude/settings.json", "{}\n")
        write(".worktrees/feature/app.swift", "let copy = 1\n")
        write("nested/.worktrees/feature/app.swift", "let copy = 1\n")
        write("worktrees/notes.md", "first\n")
    }

    func checkTextChanges(_ scanner: ProjectChangeScanner) async throws {
        waitForNewerDate()
        write("notes.md", "second\n")
        write(".turbo/cache/task.log", "new cached output\n")
        write(".turbo/cache/other.log", "more\n")
        write(".claude/worktrees/feature/app.swift", "let copy = 2\n")
        write(".claude/worktrees/feature/new.swift", "let added = 1\n")
        write(".worktrees/feature/app.swift", "let copy = 2\n")
        write(".worktrees/feature/new.swift", "let added = 1\n")
        write("nested/.worktrees/feature/app.swift", "let copy = 2\n")
        write("worktrees/notes.md", "second\n")
        let changes = try await scanner.refresh()
        let byPath = Dictionary(uniqueKeysWithValues: changes.map { ($0.path, $0) })
        check(byPath["notes.md"]?.kind == .modified && byPath["notes.md"]?.before == "first\n" && byPath["notes.md"]?.current == "second\n",
              "a text change keeps both texts")
        check(!changes.contains { $0.path.hasPrefix(".turbo/") }, "a build cache is not walked: \(changes.map(\.path))")
        check(!changes.contains { $0.path.hasPrefix(".claude/worktrees/") }, "agent worktrees are not walked: \(changes.map(\.path))")
        check(!changes.contains { $0.path.split(separator: "/").contains(".worktrees") },
              "root and nested .worktrees copies are not walked: \(changes.map(\.path))")
        check(byPath["worktrees/notes.md"]?.kind == .modified, "an ordinary worktrees folder is still tracked")
    }

    func checkUnreadFileChanges(_ scanner: ProjectChangeScanner) async throws {
        await scanner.acknowledge()
        waitForNewerDate()
        write("large.log", Data(repeating: 66, count: ProjectChangeScanner.maximumHashBytes + 2))
        write("picture.png", Data(repeating: 8, count: 4_096))
        write(".claude/settings.json", "{\"a\":1}\n")
        let changes = try await scanner.refresh()
        let kinds = Dictionary(uniqueKeysWithValues: changes.map { ($0.path, $0) })
        check(kinds["large.log"]?.kind == .modified && kinds["large.log"]?.current == nil,
              "a large file's change is seen without reading it")
        check(kinds["picture.png"]?.kind == .modified, "a binary file's change is seen without reading it")
        check(kinds[".claude/settings.json"]?.kind == .modified, "other files under .claude are still tracked")
    }

    func checkWalkHoldsOneFile() async throws {
        // 200 MB in 50 files below the hashing limit: each is read, and its chunks must not outlive the file.
        let bulk = root.appendingPathComponent("bulk", isDirectory: true)
        try? fm.createDirectory(at: bulk, withIntermediateDirectories: true)
        let chunk = Data(repeating: 1, count: 4 << 20)
        for index in 0..<50 { try? chunk.write(to: bulk.appendingPathComponent("part-\(index).bin.data")) }
        let before = projectChangesFootprintMB()
        let ready = DispatchSemaphore(value: 0)
        let measurement = Task.detached(priority: .userInitiated) { () -> Double in
            var peak = projectChangesFootprintMB()
            ready.signal()
            while !Task.isCancelled {
                peak = max(peak, projectChangesFootprintMB())
                usleep(1_000)
            }
            return max(peak, projectChangesFootprintMB())
        }
        defer { measurement.cancel() }
        ready.wait()
        let fresh = ProjectChangeScanner()
        try await fresh.open(root)
        measurement.cancel()
        let growth = await measurement.value - before
        check(before > 0 && growth < 80, "a walk over 200 MB of files holds at most one file at a time (peak grew \(Int(growth)) MB)")
    }

    func checkWatcher() async {
        // The watcher sees nested changes without polling the full tree and ignores generated folders.
        let monitorRoot = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".markview-watch-\(UUID().uuidString)")
        try? fm.createDirectory(at: monitorRoot.appendingPathComponent("nested"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: monitorRoot.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        let notifications = NotificationCounter()
        let monitor = ProjectChangeMonitor(root: monitorRoot) { notifications.increment() }
        try? await Task.sleep(nanoseconds: 300_000_000)
        try? Data("visible".utf8).write(to: monitorRoot.appendingPathComponent("nested/note.md"))
        for _ in 0..<40 where notifications.count() == 0 { try? await Task.sleep(nanoseconds: 100_000_000) }
        check(notifications.count() > 0, "the recursive watcher notices a nested file change")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let beforeIgnored = notifications.count()
        try? Data("generated".utf8).write(to: monitorRoot.appendingPathComponent("node_modules/generated.js"))
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        check(notifications.count() == beforeIgnored, "the watcher ignores changes under node_modules")
        withExtendedLifetime(monitor) {}
        try? fm.removeItem(at: monitorRoot)
    }
}
