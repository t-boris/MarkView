import Foundation
@testable import MarkView

/// What is asked of the provider through its batch interface, and what has to hold afterwards.
struct ManualRemoteLiveCheck {
    let parameters: ManualRemoteParameters
    let fixture: ManualRemoteFixture
    let session: ManualRemoteSession
    let context: RemoteJSON

    func checkNaturalEdit() async throws {
        let provider = parameters.provider, workRoot = fixture.workRoot, homeRoot = fixture.homeRoot
        let target = workRoot.appendingPathComponent("notes.md")
        if !fixture.resumed {
            try Data("# Architecture notes\n\nInitial draft.\n".utf8).write(to: target)
            try await send("Read my local file at " + target.path + " and tell me its heading.", resume: false)
        }
        try await send("Update that same local file: replace Initial draft. with Revised draft. and save the file. Please make the change directly.", resume: true)
        let contents = try String(contentsOf: target, encoding: .utf8)
        print("Observed work tools: \(await session.audit.names().sorted())")
        guard contents.contains("Revised draft."), !contents.contains("Initial draft.") else {
            throw RemoteFailure.invalid("The provider did not edit the user's work-computer file from a natural request.")
        }
        guard try String(contentsOf: homeRoot.appendingPathComponent("identity.txt"), encoding: .utf8) == "HOME-UNTOUCHED\n",
        !FileManager.default.fileExists(atPath: homeRoot.appendingPathComponent("notes.md").path),
        !(await session.audit.names()).isDisjoint(with: ["edit_file", "write_file", "exec_command"]) else {
            throw RemoteFailure.invalid("A natural file-edit request must use WORK tools and leave HOME untouched.")
        }
        print("\(provider.displayName): natural absolute-path request and resumed file edit passed.")
    }

    func checkWorkComputerTools() async throws {
        let provider = parameters.provider, workRoot = fixture.workRoot, homeRoot = fixture.homeRoot
        let marker = fixture.marker, memory = fixture.memory
        let prompt = """
        This is an end-to-end work-computer test. Use ONLY the markview_remote_workspace MCP tools.
        First call workspace_info, then read identity.txt. Use write_file to create result.txt
        containing the exact contents of that work-computer file. Use write_file to create
        edit.txt containing alpha, then use edit_file to replace alpha with beta.
        Run `git init -q && git status --short` on the WORK
        computer using exec_command, polling if needed until it exits. Do not inspect or modify
        the CLI transport directory or any native home file. Remember this phrase for our next
        conversation turn, without writing it into any file: \(memory). Finish with LIVE_CHECK_DONE.
        """
        try await send(prompt, resume: false)
        FileHandle.standardOutput.write(Data(("Observed work tools: \(await session.audit.names().sorted())\n").utf8))
        let result = try String(contentsOf: workRoot.appendingPathComponent("result.txt"), encoding: .utf8)
        guard result.trimmingCharacters(in: .whitespacesAndNewlines) == marker,
        FileManager.default.fileExists(atPath: workRoot.appendingPathComponent(".git").path),
        try String(contentsOf: homeRoot.appendingPathComponent("identity.txt"), encoding: .utf8) == "HOME-UNTOUCHED\n",
        !FileManager.default.fileExists(atPath: homeRoot.appendingPathComponent("result.txt").path),
        !FileManager.default.fileExists(atPath: homeRoot.appendingPathComponent(".git").path) else { throw RemoteFailure.invalid("Work/home isolation did not hold.") }
        let names = await session.audit.names()
        guard names.isSuperset(of: ["workspace_info", "read_file", "write_file", "edit_file", "exec_command"]),
        try String(contentsOf: workRoot.appendingPathComponent("edit.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "beta" else { throw RemoteFailure.invalid("The provider did not exercise all required work-computer tools.") }
        print("\(provider.displayName): real login, HTTPS MCP, work-file read/write, Git and home-file isolation passed.")
    }

    func checkConversationContinues() async throws {
        let provider = parameters.provider, workRoot = fixture.workRoot, memory = fixture.memory
        let resumePrompt = "Use the work-computer write_file tool to create resumed.txt containing only the phrase I asked you to remember in our previous turn. Do not read any files or logs to recover it. Then finish."
        try await send(resumePrompt, resume: true)
        let recalled = try String(contentsOf: workRoot.appendingPathComponent("resumed.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard recalled == memory else { throw RemoteFailure.invalid("The provider did not continue its previous conversation.") }
        print("\(provider.displayName): conversation continuation passed.")
    }

    private func batchCommand(_ prompt: String, resume: Bool) async throws -> String {
        let provider = parameters.provider, executable = parameters.executable, app = parameters.app
        let homeRoot = fixture.homeRoot, bridge = session.bridge
        let threadID = provider.provider.remote?.refreshesThreadInstructions == true && resume
            ? try await RemoteCodexContext.prepare(executable: executable, directory: homeRoot, context: context) : nil
        var command = try RemoteProviderConfiguration.command(RemoteLaunch(tool: provider, executable: executable, app: app,
            socket: bridge.path, context: context, directory: homeRoot, model: ProcessInfo.processInfo.environment["MARKVIEW_LIVE_MODEL"], resume: resume,
            resumeThreadID: threadID))
        // Exercise the production MCP and hook settings with the providers' batch interfaces.
        if provider.rawValue == "claude" {
            command += " --print --output-format json --max-turns 16 " + RemoteProviderConfiguration.quote(prompt)
        } else {
            if resume {
                let selector = RemoteProviderConfiguration.quote(threadID ?? "--last")
                command = command.replacingOccurrences(of: "'resume' " + selector, with: "'exec' 'resume' " + selector + " '--skip-git-repo-check' '--json'")
            }
            else { command += " exec --skip-git-repo-check --json" }
            command += " " + RemoteProviderConfiguration.quote(prompt)
        }
        return command
    }

    private func send(_ prompt: String, resume: Bool) async throws {
        try await Self.run(try await batchCommand(prompt, resume: resume), directory: fixture.homeRoot)
    }

    private static func run(_ command: String, directory: URL) async throws {
        let process = try RemoteCommand(command: command, directory: directory)
        process.closeInput()
        var output = ""
        for _ in 0..<180 {
            await process.wait(milliseconds: 1000)
            let snapshot = process.takeOutput()
            output += snapshot.output
            if output.utf8.count > 1_048_576 { output = String(output.suffix(524288)) }
            if let exit = snapshot.exitCode {
                let log = directory.deletingLastPathComponent().appendingPathComponent("provider-output-" + UUID().uuidString + ".log")
                try Data(output.utf8).write(to: log)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: log.path)
                FileHandle.standardOutput.write(Data(("Provider output: \(log.path)\n").utf8))
                guard !output.contains("unsupported permissionDecision") else {
                    throw RemoteFailure.invalid("The provider rejected the tool guard's hook response.")
                }
                guard exit == 0 else {
                    print(String(output.suffix(6000)))
                    throw RemoteFailure.invalid("Provider CLI exited with code \(exit).")
                }
                return
            }
        }
        process.stop()
        print(String(output.suffix(6000)))
        throw RemoteFailure.invalid("Provider live test timed out.")
    }
}
