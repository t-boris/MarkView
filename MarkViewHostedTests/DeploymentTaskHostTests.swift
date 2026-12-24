import Foundation
import MarkViewCore
import XCTest
@testable import MarkView


extension EditorHostTests {
    @MainActor func testDeploymentTaskOwnership() async {
        let projects = TemporaryProjects()
        defer { projects.removeAll() }
        let root = projects.make()
        let fifo = root.appendingPathComponent("wait.fifo")
        _ = await Subprocess.run(SubprocessSpec(executable: "/usr/bin/mkfifo", arguments: [fifo.path], timeout: 10, maxOutputBytes: 1 << 10))
        let oldTimeout = DeploymentStore.approvalTimeout
        defer { DeploymentStore.approvalTimeout = oldTimeout }
        DeploymentStore.approvalTimeout = 30

        let store = cloudStoreWaitingAtPipe(root: root, fifo: fifo)
        await checkReplacedLook(of: store, fifo: fifo)
        await checkCloseEndsLook(of: store, fifo: fifo)

        let marker = root.appendingPathComponent("marker.txt")
        await checkQueuedCommand(projects: projects, marker: marker)
        await checkCloseAnswersNo(projects: projects, marker: marker)
        await checkImmediateCommands(projects: projects, marker: marker)
        await checkDatabaseTasks(projects: projects)
    }

    func testDeploymentSSHLocalFixture() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mv-ssh-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let port = 22_000 + Int.random(in: 100..<900)
        _ = runSSHFixtureShell("ssh-keygen -q -t ed25519 -N '' -f '\(dir.path)/host' && ssh-keygen -q -t ed25519 -N '' -f '\(dir.path)/user' && cp '\(dir.path)/user.pub' '\(dir.path)/authorized_keys' && chmod 600 '\(dir.path)/authorized_keys'")
        let user = NSUserName()
        try writeSSHServerConfig(in: dir, port: port, user: user)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/sbin/sshd")
        server.arguments = ["-D", "-f", "\(dir.path)/sshd_config"]
        server.standardError = FileHandle.nullDevice
        server.standardOutput = FileHandle.nullDevice
        try? server.run()
        defer { if server.isRunning { server.terminate(); server.waitUntilExit() } }
        var up = false
        for _ in 0..<40 { if runSSHFixtureShell("nc -z -w1 127.0.0.1 \(port)").succeeded { up = true; break }; try? await Task.sleep(nanoseconds: 250_000_000) }
        guard up else { throw XCTSkip("A private sshd could not start here") }

        let known = dir.appendingPathComponent("known_hosts").path
        var env = DeploymentEnvironment(id: "t", name: "T", kind: .ssh, host: "127.0.0.1", user: user, port: port, identityFile: "\(dir.path)/user")

        // Without the host key the connection is refused, as in the app.
        let oldOptions = SSHExecutor.extraOptions
        defer { SSHExecutor.extraOptions = oldOptions }
        SSHExecutor.extraOptions = ["-o", "UserKnownHostsFile=\(known)", "-o", "GlobalKnownHostsFile=/dev/null"]
        try await checkHostKeyTrust(env, port: port, known: known)
        await checkProbeOverSSH(env)
        await checkSSHRefusals(env, dir: dir, port: port)
    }
}

/// Project folders made by the ownership checks. Each has a `.env` that names a database nobody listens at.
private final class TemporaryProjects {
    private var folders: [URL] = []

    /// The store keeps its environments in the folder, so every store of the checks has a folder of its own.
    func make() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("deploy-owner-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? "DATABASE_URL=postgresql://u:p@127.0.0.1:1/db\n".write(to: folder.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        return folder
        folders.append(folder)
        return folder
    }

    func removeAll() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
    }
}

private func runSSHFixtureShell(_ command: String) -> CommandResult {
    CommandResult(Subprocess.runBlocking(SubprocessSpec(executable: "/bin/sh", arguments: ["-c", command], timeout: 30, maxOutputBytes: CommandResult.outputCap)))
}

private extension EditorHostTests {
    @MainActor func waitFor(_ seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return condition()
    }

    /// How many processes have `needle` in their command line.
    func processes(matching needle: String) async -> Int {
        let result = await Subprocess.run(SubprocessSpec(executable: "/usr/bin/pgrep", arguments: ["-f", needle], timeout: 10, maxOutputBytes: 1 << 16))
        return result.stdout.split(separator: "\n").count
    }

    /// How many processes have `needle` in their command line, asked without awaiting (the poll of `waitFor` is synchronous).
    @MainActor func runningCount(_ needle: String) -> Int {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-f", needle]
        let pipe = Pipe()
        process.standardOutput = pipe
        try? process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").count
    }

    @MainActor func cloudStoreWaitingAtPipe(root: URL, fifo: URL) -> DeploymentStore {
        let store = DeploymentStore()
        store.setRoot(root)
        var cloud = DeploymentEnvironment(id: "", name: "Cloud", kind: .cloud, provider: "demo")
        cloud.cloudCommands = [CloudCommand(id: "a", title: "Wait", command: "cat '\(fifo.path)'")]
        store.add(cloud)
        return store
    }

    @MainActor func checkReplacedLook(of store: DeploymentStore, fifo: URL) async {
        // A look is started, and a second one asked for while it runs replaces it: the first ends, with its process.
        store.startRefresh("cloud")
        expectTrue(store.tasks.contains(key: "refresh:cloud"), "a look is kept by the store under the environment's key")
        expectTrue(await waitFor { runningCount(fifo.path) >= 1 }, "the look's command is running")
        let before = await processes(matching: fifo.path)
        store.startRefresh("cloud")
        expectTrue(store.tasks.activeCount == 1, "a second look replaces the first in the store")
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        let afterRestart = await processes(matching: fifo.path)
        expectTrue(before >= 1 && afterRestart == before, "the replaced look's command ended; one command is left (\(before) then \(afterRestart))")
        expectTrue(store.log.filter { $0.origin == "Refresh" }.isEmpty, "a replaced look noted nothing")
        // Release the pipe: the look that is left finishes and is the only one that writes.
        Task { _ = await Subprocess.run(SubprocessSpec(executable: "/bin/sh", arguments: ["-c", "echo released > '\(fifo.path)'"], timeout: 20, maxOutputBytes: 1 << 10)) }
        expectTrue(await waitFor { store.states["cloud"]?.phase == .loaded }, "the look that is left finishes")
        expectTrue(store.states["cloud"]?.cloud["a"]?.result.stdout == "released\n" && store.log.filter { $0.origin == "Refresh" }.count == 1,
              "and wrote its answer once")
    }

    @MainActor func checkCloseEndsLook(of store: DeploymentStore, fifo: URL) async {
        // Close: a look under way ends with its command, and the store keeps nothing of it.
        store.startRefresh("cloud")
        expectTrue(await waitFor { runningCount(fifo.path) >= 1 }, "a new look waits at the pipe")
        store.close()
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        let afterClose = await processes(matching: fifo.path)
        expectTrue(afterClose == 0, "closing the window ended the look's command (\(afterClose) left)")
        expectTrue(store.tasks.activeCount == 0 && store.states["cloud"]?.phase == .loading && store.log.filter { $0.origin == "Refresh" }.count == 1,
              "and nothing was written after the close")
    }

    @MainActor func checkQueuedCommand(projects: TemporaryProjects, marker: URL) async {
        // The command box: one waits for the person's yes, a second start is dropped, the yes runs it, a close ends it.
        let store2 = DeploymentStore()
        store2.setRoot(projects.make())
        store2.add(DeploymentEnvironment(id: "", name: "Local", kind: .local))
        store2.startCommand("sleep 28.7391", on: "local")
        expectTrue(store2.consoles["local"]?.running == true, "a started command shows that it runs")
        store2.startCommand("touch '\(marker.path)'", on: "local")
        expectTrue(await waitFor { store2.approval != nil }, "a command that is not read-only waits for the person")
        expectTrue(store2.approval?.command == "sleep 28.7391", "the second start while one runs was dropped")
        store2.answer(true)
        expectTrue(await waitFor { runningCount("sleep 28.7391") >= 1 }, "after the yes it runs")
        store2.close()
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        expectTrue(await processes(matching: "sleep 28.7391") == 0, "closing the window ended the command")
        expectTrue(store2.consoles["local"]?.output == nil, "and it printed nothing after the close")
        expectTrue(!FileManager.default.fileExists(atPath: marker.path), "the dropped command never ran")
    }

    @MainActor func checkCloseAnswersNo(projects: TemporaryProjects, marker: URL) async {
        // A command waiting for the yes when the window closes counts as no and is never run.
        let store3 = DeploymentStore()
        store3.setRoot(projects.make())
        store3.add(DeploymentEnvironment(id: "", name: "Local", kind: .local))
        store3.startCommand("touch '\(marker.path)'", on: "local")
        expectTrue(await waitFor { store3.approval != nil }, "a command waits for the yes")
        store3.close()
        try? await Task.sleep(nanoseconds: 500_000_000)
        expectTrue(!FileManager.default.fileExists(atPath: marker.path) && store3.approval == nil && store3.consoles["local"]?.output == nil,
              "a close answers no: it did not run and printed nothing")
    }

    @MainActor func checkImmediateCommands(projects: TemporaryProjects, marker: URL) async {
        // The commands that run at once fill the log reader and the output, and end.
        let store4 = DeploymentStore()
        store4.setRoot(projects.make())
        store4.add(DeploymentEnvironment(id: "", name: "Local", kind: .local))
        store4.startLogFetch("printf 'one\\ntwo'", on: "local")
        expectTrue(await waitFor { store4.consoles["local"]?.running == false && store4.consoles["local"]?.log.contains("one\ntwo") == true },
              "a log fetch fills the log reader and ends")
        store4.startCommand("printf 'ab%sef' cd", on: "local")
        expectTrue(await waitFor { store4.consoles["local"]?.running == false && store4.consoles["local"]?.output?.contains("abcdef") == true },
              "a command fills the output and ends")
        expectTrue(store4.states["local"] == nil, "a read-only command is not followed by a look")
        // A new folder drops what the old one had: nothing of it is shown, and nothing stays running.
        store4.startCommand("touch '\(marker.path)'", on: "local")
        expectTrue(await waitFor { store4.approval != nil }, "another command waits for the yes")
        store4.setRoot(projects.make())
        expectTrue(store4.consoles.isEmpty && store4.tasks.activeCount == 0, "opening another folder ends the command and forgets the consoles")
        store4.close()
    }

    @MainActor func checkDatabaseTasks(projects: TemporaryProjects) async {
        let database = DatabaseTarget(id: "main", title: "Main", source: .envFile, file: ".env", key: "DATABASE_URL")
        // Databases: a statement the policy blocks is answered at once; one that is let through ends with an answer or a problem; a started
        // look is the store's, ends with a close, and a disconnect ends what asked the database.
        let store5 = DeploymentStore()
        store5.setRoot(projects.make())
        var withDb = DeploymentEnvironment(id: "", name: "Local", kind: .local)
        withDb.databaseList = [database]
        store5.add(withDb)
        await checkDatabaseStatements(of: store5)
        await checkDatabaseLooks(of: store5)
    }

    @MainActor func checkDatabaseStatements(of store5: DeploymentStore) async {
        // A psql meta-command never runs: the policy blocks it before anything is asked of the database.
        store5.startQuery("\\! echo hi", env: "local", target: "main")
        expectTrue(await waitFor { store5.databaseState("local", "main").running == false && store5.databaseState("local", "main").message != nil },
              "a blocked statement ends with what the SQL box says")
        store5.startQuery("select 1", env: "local", target: "main")
        expectTrue(store5.databaseState("local", "main").running, "a statement that is let through shows that it runs")
        expectTrue(await waitFor(30) {
            let state = store5.databaseState("local", "main")
            return !state.running && (state.lastError != nil || state.last != nil)
        }, "and ends with an answer or a problem")
        // The statement's own task leaves the bag a moment after the state it wrote shows an answer; wait for that, or a slow machine counts it.
        expectTrue(await waitFor { store5.tasks.activeCount == 0 }, "the statement's own task has left the bag")
    }

    @MainActor func checkDatabaseLooks(of store5: DeploymentStore) async {
        store5.startOverview(env: "local", target: "main")
        store5.startOverview(env: "local", target: "main")
        expectTrue(store5.tasks.activeCount == 1 && store5.tasks.contains(key: "overview:local|main"), "a second look at a database replaces the first")
        store5.disconnectDatabase(env: "local", target: "main")
        expectTrue(!store5.tasks.contains(key: "overview:local|main"), "a disconnect ends the look at the database")
        try? await Task.sleep(nanoseconds: 800_000_000)
        expectTrue(store5.databaseStates["local|main"] == nil, "and nothing of the database comes back after it")
        store5.startServices("local")
        expectTrue(store5.tasks.contains(key: "services:local"), "the list of services is started under its own key")
        store5.close()
        expectTrue(store5.tasks.activeCount == 0, "a close ends everything the store started")
    }

    func writeSSHServerConfig(in dir: URL, port: Int, user: String) throws {
        try """
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey \(dir.path)/host
        PidFile \(dir.path)/sshd.pid
        AuthorizedKeysFile \(dir.path)/authorized_keys
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        PubkeyAuthentication yes
        UsePAM no
        StrictModes no
        AllowUsers \(user)
        LogLevel QUIET
        """.write(to: dir.appendingPathComponent("sshd_config"), atomically: true, encoding: .utf8)
    }

    func checkHostKeyTrust(_ env: DeploymentEnvironment, port: Int, known: String) async throws {
        let unknown = await SSHExecutor(environment: env).run("echo hi", stdin: nil, timeout: 20)
        expectTrue(ConnectionProblem.from(unknown) == .hostKeyUnknown, "an unknown host key is refused: \(unknown.stderr.prefix(100))")

        // Trust it the way the app does: scan, show fingerprints, append.
        let scanned = await HostKeys.scan(host: "127.0.0.1", port: port)
        expectTrue(scanned != nil && !(scanned?.lines.isEmpty ?? true) && (scanned?.fingerprints.first?.contains("SHA256:") ?? false), "the host key is read with its fingerprint: \(scanned?.fingerprints.first ?? "-")")
        try (scanned?.lines.joined(separator: "\n") ?? "").appending("\n").write(toFile: known, atomically: true, encoding: .utf8)

        let hello = await SSHExecutor(environment: env).run("echo hello from the server", stdin: nil, timeout: 20)
        expectTrue(hello.succeeded && hello.stdout == "hello from the server\n", "a command runs over ssh: \(hello.stderr)")
        let policy = await SSHExecutor(environment: env).run("exit 7", stdin: nil, timeout: 20)
        expectTrue(policy.status == 7 && ConnectionProblem.from(policy) == nil, "a failing remote command keeps its status and is not a connection problem")
    }

    /// The probe over ssh, with checks.
    func checkProbeOverSSH(_ env: DeploymentEnvironment) async {
        let checks = [DeploymentCheck(id: "uname", title: "uname", kind: .command, target: "uname -s"),
                      DeploymentCheck(id: "closed", title: "closed port", kind: .port, target: "127.0.0.1:1")]
        let probe = await SSHExecutor(environment: env).run("sh -s", stdin: SystemProbe.script(checks: checks), timeout: 40)
        let snapshot = SystemProbe.parse(probe.stdout)
        expectTrue(probe.succeeded && !snapshot.os.isEmpty && snapshot.cpus > 0 && snapshot.memTotalKB > 0 && !snapshot.disks.isEmpty, "the probe script runs over ssh and parses: \(snapshot.os) \(snapshot.cpus) cpus, \(snapshot.disks.count) disks")
        expectTrue(snapshot.checks.first { $0.id == "uname" }?.status == .ok && snapshot.checks.first { $0.id == "closed" }?.status == .fail, "checks run on the server")
    }

    func checkSSHRefusals(_ environment: DeploymentEnvironment, dir: URL, port: Int) async {
        var env = environment
        // A key the server does not know.
        _ = runSSHFixtureShell("ssh-keygen -q -t ed25519 -N '' -f '\(dir.path)/other'")
        env.identityFile = "\(dir.path)/other"
        let denied = await SSHExecutor(environment: env).run("echo hi", stdin: nil, timeout: 20)
        expectTrue(ConnectionProblem.from(denied) == .authFailed, "a key the server refuses is reported: \(denied.stderr.prefix(80))")

        // Nothing listening.
        env.identityFile = "\(dir.path)/user"
        env.port = port + 1
        let refused = await SSHExecutor(environment: env).run("echo hi", stdin: nil, timeout: 20)
        if case .unreachable? = ConnectionProblem.from(refused) { expectTrue(true, "a port with nothing behind it is unreachable") } else { expectTrue(false, "a port with nothing behind it is unreachable: \(refused.stderr)") }
    }
}
