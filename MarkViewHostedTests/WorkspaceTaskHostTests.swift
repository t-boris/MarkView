import Foundation
import MarkViewCore
import XCTest
@testable import MarkView


extension EditorHostTests {
    @MainActor func testPhase4WorkspaceAndTaskBag() async {
        checkMarkdownChunking()

        // 2. AR-15: DocumentScrollSideTable scoped observation & silent tab metadata updates
        let scrollState = DocumentScrollSideTable()
        checkScrollUpdates(of: scrollState)

        // 3. AR-19: TaskBag keyed cancellation and cleanup
        let bag = TaskBag()
        checkKeyedTasks(in: bag)
        await checkFinishedTasksLeave(bag)
        await checkReplacedTaskSlot(bag)
        checkReleasedBagCancels()

        checkClosedTabState(of: scrollState)
    }

    func testSystemProbeRules() {
        let snap = parsedLinuxSample()
        checkProbeFields(snap)
        checkProbeHealth(snap)
        checkHealthThresholds()
        checkProbeQuoting()

        // The real script, on this machine.
        let live = liveProbe()
        checkLiveMachine(live)
        checkLiveChecks(live)
    }
}

private func runProbeScript(_ script: String) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-s"]
    let input = Pipe(), output = Pipe()
    p.standardInput = input
    p.standardOutput = output
    p.standardError = FileHandle.nullDevice
    try? p.run()
    input.fileHandleForWriting.write(Data(script.utf8))
    try? input.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

private extension EditorHostTests {
    /// 1. AR-14: MarkdownDocumentChunker lossless splitting & skeleton verification
    func checkMarkdownChunking() {
        let sampleMarkdown = """
        ---
        title: Sample
        ---

        # Introduction

        First paragraph with prose.

        | Col A | Col B |
        | --- | --- |
        | 1 | 2 |

        ```swift
        let x = 42
        ```

        - Item one
        - Item two
        """
        let (prefix, chunks) = MarkdownDocumentChunker.splitForTranslation(sampleMarkdown, maxChars: 120)
        let rejoined = prefix + chunks.map { $0.text + $0.separator }.joined()
        expectTrue(rejoined == sampleMarkdown, "AR-14: MarkdownDocumentChunker.splitForTranslation is byte-for-byte lossless")
        expectTrue(chunks.first?.isTranslatable == false, "AR-14: YAML front matter is marked non-translatable")
        expectTrue(chunks.contains(where: { !$0.isTranslatable && $0.text.contains("let x = 42") }), "AR-14: Fenced code block is marked non-translatable")

        let skel = MarkdownDocumentChunker.skeleton(of: sampleMarkdown)
        expectTrue(skel.headingLevels == [1], "AR-14: MarkdownDocumentChunker.skeleton extracts heading levels")
        expectTrue(skel.tableRows == 3, "AR-14: MarkdownDocumentChunker.skeleton counts table rows")
        expectTrue(skel.listItems == 2, "AR-14: MarkdownDocumentChunker.skeleton counts list items")
        expectTrue(skel.fences == 2, "AR-14: MarkdownDocumentChunker.skeleton counts code fences")
        expectTrue(MarkdownDocumentChunker.normalizeTranslation("```markdown\nHello world\n```") == "Hello world", "AR-14: normalizeTranslation strips outer fence")
    }

    @MainActor func checkScrollUpdates(of scrollState: DocumentScrollSideTable) {
        var scrollPublishedCount = 0
        let cancellable = scrollState.objectWillChange.sink { _ in
            scrollPublishedCount += 1
        }
        let tabID = UUID()
        scrollState.setScrollPosition(128.5, for: tabID)
        scrollState.setScrollPosition(256.0, for: tabID)
        expectTrue(scrollState.scrollPosition(for: tabID) == 256.0, "AR-15: DocumentScrollSideTable stores per-tab scroll position")
        expectTrue(scrollPublishedCount == 0, "AR-15: DocumentScrollSideTable does not fire objectWillChange on scroll updates")

        scrollState.setActiveHeading("section-1", for: tabID)
        expectTrue(scrollPublishedCount == 1, "AR-15: DocumentScrollSideTable fires objectWillChange when active heading changes")
        scrollState.setActiveHeading("section-1", for: tabID)
        expectTrue(scrollPublishedCount == 1, "AR-15: DocumentScrollSideTable deduplicates identical active heading updates")
        _ = cancellable
    }

    @MainActor func checkKeyedTasks(in bag: TaskBag) {
        let task1 = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
        bag.store(task1, for: "index")
        expectTrue(bag.contains(key: "index") && bag.activeCount == 1, "AR-19: TaskBag tracks keyed task")

        let task2 = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
        bag.store(task2, for: "index")
        expectTrue(task1.isCancelled, "AR-19: Storing new task under existing key cancels previous task")

        bag.cancelAll()
        expectTrue(task2.isCancelled && bag.activeCount == 0, "AR-19: TaskBag.cancelAll cancels all tracked tasks")
    }

    @MainActor func settleTasks(_ condition: () -> Bool) async { for _ in 0..<10_000 where !condition() { await Task.yield() } }

    @MainActor func checkFinishedTasksLeave(_ bag: TaskBag) async {
        // A task that ends on its own leaves the bag; a unique key per run does not pile up; a replaced key keeps the new task.
        let finishing = Task { 1 }
        bag.store(finishing, for: "once")
        await settleTasks { bag.activeCount == 0 }
        expectTrue(bag.activeCount == 0 && !bag.contains(key: "once"), "AR-19: a task that finished leaves the bag")
        for run in 0..<20 { bag.store(Task { run }, for: "run-\(run)") }
        await settleTasks { bag.activeCount == 0 }
        expectTrue(bag.activeCount == 0, "AR-19: twenty finished runs under twenty keys leave nothing behind")
    }

    @MainActor func checkReplacedTaskSlot(_ bag: TaskBag) async {
        let first = Task { try? await Task.sleep(nanoseconds: 5_000_000_000) }
        bag.store(first, for: "slot")
        let second = Task { try? await Task.sleep(nanoseconds: 5_000_000_000) }
        bag.store(second, for: "slot")
        await first.value   // cancelled by the replacement, so it ends at once and its waiter runs
        for _ in 0..<50 { await Task.yield() }
        expectTrue(first.isCancelled && bag.contains(key: "slot") && bag.activeCount == 1, "AR-19: the end of a replaced task does not remove the task that replaced it")
        let failing = Task<Void, Error> { throw CancellationError() }
        bag.store(failing, for: "throws")
        await settleTasks { !bag.contains(key: "throws") }
        expectTrue(!bag.contains(key: "throws"), "AR-19: a throwing task is stored and leaves the bag when it ends")
        bag.cancelAll()
        expectTrue(second.isCancelled && bag.activeCount == 0, "AR-19: cancelAll cancels what is left")
    }

    @MainActor func checkReleasedBagCancels() {
        var released: Task<()?, Never>?
        do {
            let owned = TaskBag()
            let running = Task { try? await Task.sleep(nanoseconds: 5_000_000_000) }
            owned.store(running, for: "work")
            released = running
            expectTrue(!running.isCancelled, "AR-19: a task is running while its bag is alive")
        }
        expectTrue(released?.isCancelled == true, "AR-19: the release of a bag cancels what it still tracks")
    }

    /// 4. FU-11: DocumentScrollSideTable cleans up per-tab scroll state when tabs close
    @MainActor func checkClosedTabState(of scrollState: DocumentScrollSideTable) {
        let closedTabID = UUID()
        scrollState.setScrollPosition(420.0, for: closedTabID)
        scrollState.setActiveHeading("h-close", for: closedTabID)
        scrollState.removeTab(closedTabID)
        expectTrue(scrollState.scrollPosition(for: closedTabID) == 0 && scrollState.activeHeading(for: closedTabID) == nil,
              "FU-11: DocumentScrollSideTable.removeTab clears scroll position and active heading for closed tabs")
    }

    /// Parsing a Linux answer.
    func parsedLinuxSample() -> SystemSnapshot {
        let linux = """
        @@MV|os|Linux
        @@MV|host|web-1
        @@MV|kernel|6.1.0
        @@MV|uptime|307234
        @@MV|cpus|4
        @@MV|load|0.52 0.40 0.35
        @@MV|memtotal|8000000
        @@MV|memavail|6000000
        @@MV|disk|/|50000000|42000000|84
        @@MV|disk|/data|100000000|20000000|20
        @@MV|proc|812|35.2|4.1|node
        @@MV|proc|7|0.3|0.1|sshd
        @@MV|container|web|Up 3 days|nginx:1.25
        @@MV|container|db|Up 3 days (healthy)|postgres:16
        @@MV|failed|backup.service
        @@MV|check|nginx|ok|active
        @@MV|check|api|fail|503
        noise that is not ours
        """
        let snap = SystemProbe.parse(linux)
        return snap
    }

    func checkProbeFields(_ snap: SystemSnapshot) {
        expectTrue(snap.os == "Linux" && snap.host == "web-1" && snap.cpus == 4 && snap.uptimeSeconds == 307234, "basic fields")
        expectTrue(snap.load == [0.52, 0.40, 0.35] && abs(snap.loadPerCPU - 0.13) < 0.001, "load")
        expectTrue(snap.memUsedKB == 2_000_000 && abs(snap.memUsedFraction - 0.25) < 0.001, "memory")
        expectTrue(snap.disks.count == 2 && snap.disks[0].percent == 84 && snap.disks[0].mount == "/", "disks")
        expectTrue(snap.processes.first?.name == "node" && snap.processes.first?.cpu == 35.2, "processes")
    }

    func checkProbeHealth(_ snap: SystemSnapshot) {
        expectTrue(snap.containers.map(\.name) == ["web", "db"] && snap.containers[1].status == "Up 3 days (healthy)", "containers")
        expectTrue(snap.failedUnits == ["backup.service"], "failed units")
        expectTrue(snap.checks.count == 2 && snap.checks[1].status == .fail && snap.checks[1].detail == "503", "checks")
        expectTrue(snap.health == .critical, "a failed check makes it critical")
        expectTrue(snap.reasons.contains("Disk / is 84 % full") && snap.reasons.contains { $0.contains("Failed units") } && snap.reasons.contains { $0.hasPrefix("Check api failed") }, "reasons: \(snap.reasons)")
    }

    func checkHealthThresholds() {
        var healthy = SystemSnapshot(); healthy.cpus = 2; healthy.load = [0.2, 0.2, 0.2]; healthy.memTotalKB = 100; healthy.memAvailableKB = 60
        healthy.disks = [.init(mount: "/", sizeKB: 100, usedKB: 40, percent: 40)]
        expectTrue(healthy.health == .ok && healthy.reasons.isEmpty, "a quiet machine is ok")
        healthy.disks = [.init(mount: "/", sizeKB: 100, usedKB: 85, percent: 85)]
        expectTrue(healthy.health == .warning, "a disk at 85 % warns")
        healthy.disks = [.init(mount: "/", sizeKB: 100, usedKB: 95, percent: 95)]
        expectTrue(healthy.health == .critical, "a disk at 95 % is critical")
        healthy.disks = []; healthy.load = [7.0, 1, 1]
        expectTrue(healthy.health == .critical, "load above 3 per CPU is critical")
        expectTrue(SystemProbe.parse("").health == .ok && SystemProbe.parse("garbage").os == "", "empty and malformed output is harmless")
        expectTrue(SystemProbe.uptimeText(307234) == "3 d 13 h" && SystemProbe.uptimeText(3720) == "1 h 2 min" && SystemProbe.uptimeText(120) == "2 min", "uptime text: \(SystemProbe.uptimeText(307234))")
    }

    /// Quoting is safe.
    func checkProbeQuoting() {
        expectTrue(SystemProbe.quoted("it's") == "'it'\\''s'", "single quotes are escaped")
        let evil = DeploymentCheck(id: "x", title: "x", kind: .systemd, target: "a'; touch /tmp/pwned; echo '")
        expectTrue(SystemProbe.script(checks: [evil]).contains("'a'\\''; touch /tmp/pwned; echo '\\'''"), "a hostile target stays inside quotes")
        let held = SystemProbe.runnable([DeploymentCheck(id: "a", title: "a", kind: .command, target: "df -h"), DeploymentCheck(id: "b", title: "b", kind: .command, target: "rm -rf /tmp/x"), DeploymentCheck(id: "c", title: "c", kind: .systemd, target: "nginx")])
        expectTrue(held.run.map(\.id) == ["a", "c"] && held.held.map(\.id) == ["b"], "a command check that is not read-only is held")
    }

    func liveProbe() -> SystemSnapshot {
        let checks = [DeploymentCheck(id: "uname", title: "uname", kind: .command, target: "uname -s", expect: ""),
                      DeploymentCheck(id: "bad", title: "bad", kind: .command, target: "ls /definitely/not/here", expect: ""),
                      DeploymentCheck(id: "want", title: "want", kind: .command, target: "echo hello world", expect: "world"),
                      DeploymentCheck(id: "port", title: "closed port", kind: .port, target: "127.0.0.1:1"),
                      DeploymentCheck(id: "http", title: "no server", kind: .http, target: "http://127.0.0.1:1/")]
        let live = SystemProbe.parse(runProbeScript(SystemProbe.script(checks: checks)))
        return live
    }

    func checkLiveMachine(_ live: SystemSnapshot) {
        expectTrue(!live.os.isEmpty && !live.host.isEmpty, "live: os and host (\(live.os) \(live.host))")
        expectTrue(live.cpus > 0, "live: cpus \(live.cpus)")
        expectTrue(live.memTotalKB > 0 && live.memAvailableKB > 0 && live.memAvailableKB <= live.memTotalKB, "live: memory \(live.memAvailableKB)/\(live.memTotalKB) KB")
        expectTrue(live.uptimeSeconds > 60 && live.uptimeSeconds < 86_400 * 365 * 2, "live: uptime \(live.uptimeSeconds) s")
        expectTrue(live.load.count == 3, "live: load \(live.load)")
        expectTrue(!live.disks.isEmpty && !live.disks.contains { $0.mount.hasPrefix("/Library/Developer") } && live.disks.allSatisfy { (0...100).contains($0.percent) }, "live: disks \(live.disks.map { "\($0.mount) \($0.percent)%" })")
        expectTrue(!live.processes.isEmpty, "live: processes")
    }

    func checkLiveChecks(_ live: SystemSnapshot) {
        expectTrue(live.checks.first { $0.id == "uname" }?.status == .ok && live.checks.first { $0.id == "uname" }?.detail == "exit 0", "live: a command check passes")
        expectTrue(live.checks.first { $0.id == "bad" }?.status == .fail && live.checks.first { $0.id == "bad" }?.detail.hasPrefix("exit ") == true, "live: a failing command check reports its exit status: \(live.checks.first { $0.id == "bad" }?.detail ?? "-")")
        expectTrue(live.checks.first { $0.id == "want" }?.status == .ok, "live: a command check that expects text")
        expectTrue(live.checks.first { $0.id == "port" }?.status == .fail, "live: a closed port fails")
        expectTrue(live.checks.first { $0.id == "http" }?.status == .fail, "live: a missing server fails")
        expectTrue(live.health >= .critical, "live: a failed check makes it critical")
    }
}
