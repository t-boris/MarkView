import Foundation
import MarkViewCore
import XCTest
@testable import MarkView


extension EditorHostTests {
    @MainActor func testDeploymentStoreRules() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("deploy-store-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("approved.txt")
        let oldTimeout = DeploymentStore.approvalTimeout
        defer { DeploymentStore.approvalTimeout = oldTimeout }
        DeploymentStore.approvalTimeout = 1.5
        let store = addingThisMac(root: root, marker: marker)

        checkSavedEnvironments(of: store, root: root)
        checkLegacyDeploymentsFile()
        checkDamagedDeploymentsFile()
        checkNewerDeploymentsFile()
        await checkLook(of: store, marker: marker)
        await checkCommandPolicy(of: store)
        await checkCommandApproval(of: store, marker: marker)
        let logText = checkCommandLog(of: store, root: root)
        let grown = checkCommandLogAppending(of: store, root: root, logText: logText)
        checkDamagedCommandLog(root: root, grown: grown)
        await checkProposals(of: store)
        await checkCloudEnvironment(of: store, marker: marker)

        // Removing.
        store.remove("this-mac")
        expectTrue(store.environment("this-mac") == nil && DeploymentStore().environments.isEmpty, "removing is saved")
    }
}

private extension EditorHostTests {
    @MainActor func addingThisMac(root: URL, marker: URL) -> DeploymentStore {
        let store = DeploymentStore()
        store.setRoot(root)
        var mac = DeploymentEnvironment(id: "", name: "This Mac", kind: .local)
        mac.checks = [DeploymentCheck(id: "uname", title: "uname", kind: .command, target: "uname -s"),
                      DeploymentCheck(id: "held", title: "held", kind: .command, target: "touch \(marker.path)")]
        mac.logSources = [LogSource(id: "l1", title: "ls", command: "ls /")]
        store.add(mac)
        expectTrue(store.environments.count == 1 && store.environments[0].id == "this-mac" && store.selected == "this-mac", "an environment is added with an id")
        return store
    }

    @MainActor func checkSavedEnvironments(of store: DeploymentStore, root: URL) {
        // Saved and loaded.
        let again = DeploymentStore()
        again.setRoot(root)
        expectTrue(again.environments == store.environments, "environments are saved in .dde/deployments.json and loaded again")
        let text = (try? String(contentsOf: root.appendingPathComponent(".dde/deployments.json"), encoding: .utf8)) ?? ""
        expectTrue(!text.lowercased().contains("password"), "the file holds no secrets")
    }

    @MainActor func checkLegacyDeploymentsFile() {
        // The file is a schema-versioned store (AR-36): enveloped when saved, a file written before it still loads, a file that cannot
        // be read is never replaced without a backup, a newer file is never replaced.
        let legacyFixture = """
        {
          "environments" : [
            {
              "checks" : [ { "expect" : "", "id" : "uname", "kind" : "command", "target" : "uname -s", "title" : "uname" } ],
              "cloudCommands" : [],
              "evidence" : [],
              "host" : "",
              "id" : "this-mac",
              "identityFile" : "",
              "kind" : "local",
              "logSources" : [],
              "name" : "This Mac",
              "notes" : "kept",
              "port" : 22,
              "provider" : "",
              "user" : ""
            }
          ],
          "version" : 1
        }
        """
        let legacyRoot = StoreFixture.folder("deploy-legacy")
        defer { try? FileManager.default.removeItem(at: legacyRoot) }
        let deployFile = legacyRoot.appendingPathComponent(".dde/deployments.json")
        StoreFixture.write(legacyFixture, to: deployFile)
        let upgraded = DeploymentStore()
        upgraded.setRoot(legacyRoot)
        expectTrue(upgraded.environments.map(\.id) == ["this-mac"] && upgraded.environments.first?.notes == "kept" && upgraded.lastError == nil,
              "legacy file: the environments and their notes load")
        expectTrue(StoreFixture.envelope(deployFile) == nil, "legacy file: it is left as written until a change is saved")
        upgraded.add(DeploymentEnvironment(id: "", name: "Second", kind: .local))
        expectTrue(StoreFixture.envelope(deployFile)?.schema == 1 && StoreFixture.backups(of: deployFile).isEmpty, "legacy file: the next save writes the envelope, with no backup")
        let reloaded = DeploymentStore()
        reloaded.setRoot(legacyRoot)
        expectTrue(reloaded.environments.map(\.id) == ["this-mac", "second"], "legacy file: the envelope reloads with both environments")
    }

    @MainActor func checkDamagedDeploymentsFile() {
        let damagedRoot = StoreFixture.folder("deploy-damaged")
        defer { try? FileManager.default.removeItem(at: damagedRoot) }
        let damagedFile = damagedRoot.appendingPathComponent(".dde/deployments.json")
        StoreFixture.write("{ \"environments\": [ { \"id\": ", to: damagedFile)
        let damaged = DeploymentStore()
        damaged.setRoot(damagedRoot)
        expectTrue(damaged.environments.isEmpty && damaged.lastError?.contains("deployments.json") == true, "damaged file: nothing is listed and the problem is shown")
        expectTrue(StoreFixture.bytes(damagedFile) == Data("{ \"environments\": [ { \"id\": ".utf8) && StoreFixture.backups(of: damagedFile).isEmpty,
              "damaged file: loading leaves it as it is")
        damaged.add(DeploymentEnvironment(id: "", name: "Fresh", kind: .local))
        expectTrue(StoreFixture.backups(of: damagedFile).count == 1 && StoreFixture.bytes(StoreFixture.backups(of: damagedFile)[0]) == Data("{ \"environments\": [ { \"id\": ".utf8)
              && StoreFixture.envelope(damagedFile)?.schema == 1, "damaged file: a change keeps the old bytes in a dated backup and writes the new list")
    }

    @MainActor func checkNewerDeploymentsFile() {
        let newerRoot = StoreFixture.folder("deploy-newer")
        defer { try? FileManager.default.removeItem(at: newerRoot) }
        let newerFile = newerRoot.appendingPathComponent(".dde/deployments.json")
        StoreFixture.write(StoreFixture.newerFile(payload: #"{"environments":[],"future":1}"#), to: newerFile)
        let newer = DeploymentStore()
        newer.setRoot(newerRoot)
        expectTrue(newer.environments.isEmpty && newer.lastError?.contains("newer") == true, "newer file: it is not used and the person is told")
        newer.add(DeploymentEnvironment(id: "", name: "Fresh", kind: .local))
        expectTrue(StoreFixture.bytes(newerFile) == Data(StoreFixture.newerFile(payload: #"{"environments":[],"future":1}"#).utf8) && newer.lastError?.contains("Could not save") == true,
              "newer file: a change is refused and the file is untouched")
    }

    @MainActor func checkLook(of store: DeploymentStore, marker: URL) async {
        // Looking.
        await store.refresh("this-mac")
        let state = store.states["this-mac"]
        expectTrue(state?.phase == .loaded && state?.snapshot?.os == "Darwin" && (state?.snapshot?.cpus ?? 0) > 0, "refresh reads this machine")
        expectTrue(state?.snapshot?.checks.first { $0.id == "uname" }?.status == .ok, "a read-only command check ran")
        expectTrue(state?.held.map(\.id) == ["held"] && !FileManager.default.fileExists(atPath: marker.path), "a check that is not read-only is held and did not run")
        expectTrue(state?.history.count == 1, "history keeps a sample")
        expectTrue(store.report().contains("This Mac") && store.report().contains("check uname: ok") && store.report(for: "this-mac").contains("health:"), "the report says what was seen")
    }

    @MainActor func checkCommandPolicy(of store: DeploymentStore) async {
        // Running commands.
        if case .ran(let r) = await store.run("printf 'ab%sef' cd", on: "this-mac", origin: "You") { expectTrue(r.stdout == "abcdef", "a read-only command runs at once") } else { expectTrue(false, "a read-only command runs at once") }
        expectTrue(store.approval == nil, "and asked nobody")
        expectTrue(CommandPolicy.classify("shutdown -h now").isBlocked, "shutdown is classified as blocked")
        if case .blocked(let why) = await store.run("printf safe # shutdown", on: "this-mac", origin: "The assistant") { expectTrue(why.contains("never runs"), "a blocked command never runs") } else { expectTrue(false, "a blocked command never runs") }
        if case .unavailable = await store.run("echo x", on: "nope", origin: "You") { expectTrue(true, "an unknown environment is refused") } else { expectTrue(false, "an unknown environment is refused") }
    }

    @MainActor func checkCommandApproval(of store: DeploymentStore, marker: URL) async {
        // Approval: yes.
        async let approved = store.run("touch \(marker.path)", on: "this-mac", origin: "The assistant", purpose: "a test")
        for _ in 0..<50 where store.approval == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        expectTrue(store.approval?.command == "touch \(marker.path)" && store.approval?.origin == "The assistant" && store.approval?.purpose == "a test", "a command that is not read-only waits for the person")
        expectTrue(!FileManager.default.fileExists(atPath: marker.path), "and has not run while it waits")
        store.answer(true)
        if case .ran = await approved { expectTrue(FileManager.default.fileExists(atPath: marker.path), "after a yes it runs") } else { expectTrue(false, "after a yes it runs") }
        try? FileManager.default.removeItem(at: marker)

        // Approval: no.
        async let refused = store.run("touch \(marker.path)", on: "this-mac", origin: "The assistant")
        for _ in 0..<50 where store.approval == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        store.answer(false)
        if case .denied = await refused { expectTrue(!FileManager.default.fileExists(atPath: marker.path), "after a no it does not run, and says so") } else { expectTrue(false, "after a no it does not run, and says so") }

        // Approval: nobody answers.
        let started = Date()
        if case .denied = await store.run("touch \(marker.path)", on: "this-mac", origin: "The assistant") {
            expectTrue(!FileManager.default.fileExists(atPath: marker.path) && Date().timeIntervalSince(started) < 6, "a request nobody answers counts as no (\(String(format: "%.1f", Date().timeIntervalSince(started))) s)")
        } else { expectTrue(false, "a request nobody answers counts as no") }
        expectTrue(store.approval == nil, "and leaves nothing on screen")
    }

    /// Returns the text of the log file as it was checked.
    @MainActor func checkCommandLog(of store: DeploymentStore, root: URL) -> String {
        // The log of commands.
        let kinds = store.log.map(\.outcome)
        expectTrue(kinds.contains("ran") && kinds.contains("blocked") && kinds.filter { $0 == "denied" }.count == 2, "every command is noted: \(kinds)")
        let logText = (try? String(contentsOf: root.appendingPathComponent(".dde/deployments-log.jsonl"), encoding: .utf8)) ?? ""
        expectTrue(logText.split(separator: "\n").count == store.log.count && logText.contains("shutdown"), "the log file has a line per command")
        expectTrue(!logText.contains("abcdef"), "the log holds commands, not their output")
        return logText
    }

    /// Returns the text of the log file after the note that could be written.
    @MainActor func checkCommandLogAppending(of store: DeploymentStore, root: URL, logText: String) -> String {
        // The log is read again by the next window, and a note that cannot be written is dropped without touching the lines before it.
        let logFile = root.appendingPathComponent(".dde/deployments-log.jsonl")
        let reopened = DeploymentStore()
        reopened.setRoot(root)
        expectTrue(reopened.log.map(\.id) == store.log.map(\.id), "a second window reads the same log back")
        chmod(logFile.path, 0o444)
        store.note(CommandLogEntry(time: Date(), environment: "this-mac", command: "echo dropped", origin: "test", outcome: "ran", status: 0))
        chmod(logFile.path, 0o644)
        expectTrue((try? String(contentsOf: logFile, encoding: .utf8)) == logText, "a note the file cannot take leaves the earlier lines as they were")
        store.note(CommandLogEntry(time: Date(), environment: "this-mac", command: "echo kept", origin: "test", outcome: "ran", status: 0))
        let grown = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
        expectTrue(grown.hasPrefix(logText) && grown.hasSuffix("\n") && grown.contains("echo kept") && !grown.contains("echo dropped"), "the next note is added after them")
        return grown
    }

    @MainActor func checkDamagedCommandLog(root: URL, grown: String) {
        let logFile = root.appendingPathComponent(".dde/deployments-log.jsonl")
        // A line of the log that cannot be read (cut by an interrupted write, or made by another version) is skipped when the log is read
        // again, and stays in the file: reading never rewrites the log, and the next command is appended after it (AR-36).
        let keptLines = grown.split(separator: "\n").count
        if let handle = try? FileHandle(forWritingTo: logFile) {
            handle.seekToEndOfFile(); handle.write(Data("{ cut off\n".utf8)); try? handle.close()
        }
        let damagedBefore = (try? Data(contentsOf: logFile)) ?? Data()
        let reread = DeploymentStore()
        reread.setRoot(root)
        expectTrue(reread.log.count == keptLines, "a damaged line of the command log is skipped, the \(keptLines) others load (\(reread.log.count))")
        expectTrue((try? Data(contentsOf: logFile)) == damagedBefore, "reading the log leaves the file as it was, damaged line included")
        reread.note(CommandLogEntry(time: Date(), environment: "this-mac", command: "uptime", origin: "You", outcome: "ran"))
        let afterNote = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
        expectTrue(afterNote.contains("{ cut off") && afterNote.contains("uptime"), "the next command is appended after the damaged line")
    }

    @MainActor func checkProposals(of store: DeploymentStore) async {
        // Proposals.
        var s = DeploymentSuggestion(id: "prod", name: "Production", kind: .ssh, host: "web-1.example.com", user: "deploy")
        s.missing = ["Which key?"]
        store.propose(s)
        expectTrue(store.suggestions.map(\.id) == ["prod"], "a proposal waits under suggestions")
        store.accept(s)
        expectTrue(store.suggestions.isEmpty && store.environment("production")?.host == "web-1.example.com" && store.environment("production")?.notes == "Which key?", "accepting it adds the environment with its notes")
        var bad = DeploymentEnvironment(id: "x", name: "Bad", kind: .ssh, host: "-oProxyCommand=evil")
        bad.id = "bad"
        store.add(bad)
        if case .unavailable(let why) = await store.run("uptime", on: "bad", origin: "You") { expectTrue(why.contains("not set up properly"), "an invalid ssh environment never reaches ssh") } else { expectTrue(false, "an invalid ssh environment never reaches ssh") }
    }

    @MainActor func checkCloudEnvironment(of store: DeploymentStore, marker: URL) async {
        // A cloud environment: commands of its CLI run here, read-only ones by themselves.
        var cloud = DeploymentEnvironment(id: "", name: "Cloud app", kind: .cloud, provider: "demo")
        cloud.cloudCommands = [CloudCommand(id: "a", title: "Echo", command: "echo cloud-ok"), CloudCommand(id: "b", title: "Change", command: "touch \(marker.path)")]
        cloud.checks = [DeploymentCheck(id: "h", title: "no server", kind: .http, target: "http://127.0.0.1:1/")]
        store.add(cloud)
        try? FileManager.default.removeItem(at: marker)
        await store.refresh("cloud-app")
        let cloudState = store.states["cloud-app"]
        expectTrue(cloudState?.cloud["a"]?.result.stdout == "cloud-ok\n", "a read-only cloud command runs on refresh")
        expectTrue(cloudState?.cloud["b"] == nil && !FileManager.default.fileExists(atPath: marker.path), "a cloud command that is not read-only does not run by itself")
        expectTrue(cloudState?.snapshot?.checks.first?.status == .fail && cloudState?.snapshot?.os == "cloud", "checks of a cloud environment run from this Mac")
    }
}
