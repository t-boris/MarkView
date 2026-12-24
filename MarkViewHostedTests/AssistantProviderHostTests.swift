import Foundation
import MarkViewCore
import os
import SQLite3
import XCTest
@testable import MarkView

private func check(_ condition: Bool, _ message: String, line: UInt = #line) {
    XCTAssertTrue(condition, message, line: line)
}

private let schema: [String: Any] = ["type": "object", "properties": ["answer": ["type": "string"], "tags": ["type": "array", "items": ["type": "string"]]]]

private func codexRequest(schema: [String: Any]?, scratch: URL) -> CompletionLaunchRequest {
    CompletionLaunchRequest(prompt: "Answer.", systemPrompt: nil, jsonSchema: schema, readableFolder: nil, extraReadableFolders: [],
                            linkedFolders: { [] }, allowWeb: false, images: [], effort: nil, model: nil, workDir: scratch,
                            scratchDirectory: { scratch })
}

private func listing(_ scratch: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: scratch.path)) ?? []).sorted() }

@MainActor
final class SpyPrompts: UserPrompts {
    var nextChoice: Int?
    private(set) var asked: [UserPrompt] = []
    func ask(_ prompt: UserPrompt) -> Int? { asked.append(prompt); return nextChoice }
}

private func oneShotRequest(readable: URL?, scratch: URL) -> CompletionLaunchRequest {
    CompletionLaunchRequest(prompt: "Check.", systemPrompt: nil, jsonSchema: nil, readableFolder: readable,
                            extraReadableFolders: [], linkedFolders: { [] }, allowWeb: false, images: [], effort: nil,
                            model: nil, workDir: scratch, scratchDirectory: { scratch })
}

private func launchTools(_ launch: CompletionLaunch) throws -> [String] {
    let index = try XCTUnwrap(launch.arguments.firstIndex(of: "--tools"))
    return launch.arguments[index + 1].split(separator: ",").map(String.init)
}

private func block(_ index: Int, tool: String, id: String, input: [String]) -> [[String: Any]] {
    [["type": "stream_event", "event": ["type": "content_block_start", "index": index,
                                        "content_block": ["type": "tool_use", "id": id, "name": tool, "input": [String: Any]()]]]]
        + input.map { part in
            ["type": "stream_event", "event": ["type": "content_block_delta", "index": index,
                                               "delta": ["type": "input_json_delta", "partial_json": part]]]
        }
}

/// Two Agent calls, one Read inside each, then the StructuredOutput answer and the result.
private func subagentStreamEvents(first: String, second: String) -> [[String: Any]] {
    var events = block(1, tool: "Agent", id: "toolu_a", input: [#"{"description": "Read a.txt", "#, #""prompt": "Read a.txt"}"#])
        + block(2, tool: "Agent", id: "toolu_b", input: [#"{"description": "Read b.txt", "#, #""prompt": "Read b.txt"}"#])
    events += [("toolu_a", first), ("toolu_b", second)].map { parent, path in
        ["type": "assistant", "parent_tool_use_id": parent,
         "message": ["content": [["type": "tool_use", "id": "read-\(parent)", "name": "Read", "input": ["file_path": path]]]]]
    }
    events += block(0, tool: "StructuredOutput", id: "toolu_s", input: [#"{"a": "al"#, #"pha", "b": "beta"}"#])
    events.append(["type": "result", "result": "", "structured_output": ["a": "alpha", "b": "beta"], "is_error": false])
    return events
}

extension EditorHostTests {
    func testCodexLaunchSchemaFiles() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("codex-launch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { chmod(scratch.path, 0o755); try? FileManager.default.removeItem(at: scratch) }

        let provider = CodexProvider()

        // No schema, no file.
        let plain = try provider.launch(codexRequest(schema: nil, scratch: scratch))
        check(plain.temporaryFiles.isEmpty && !plain.arguments.contains("--output-schema") && listing(scratch).isEmpty, "a launch without a schema writes nothing")

        let first = try assertCodexSavesTheStrictSchema(in: scratch)
        try assertEveryLaunchHasItsOwnSchemaFile(in: scratch, first: first)
        try assertRefusedScratchFolderAddsNoPartialSchema(in: scratch, first: first)
    }

    /// A schema: saved whole in the scratch folder, strict as Codex needs it, and named in the arguments.
    private func assertCodexSavesTheStrictSchema(in scratch: URL) throws -> (file: URL?, saved: Data?) {
        let provider = CodexProvider()
        let first = try provider.launch(codexRequest(schema: schema, scratch: scratch))
        let file = first.temporaryFiles.first
        check(file?.deletingLastPathComponent().standardizedFileURL.path == scratch.standardizedFileURL.path && file?.lastPathComponent.hasPrefix("schema-") == true
              && file?.pathExtension == "json", "the schema file is in the run's scratch folder")
        if let index = first.arguments.firstIndex(of: "--output-schema") {
            check(first.arguments.indices.contains(index + 1) && first.arguments[index + 1] == file?.path, "the CLI is told to read that very file")
        } else { check(false, "the CLI is told to read that very file") }
        let saved = file.flatMap { try? Data(contentsOf: $0) }
        let parsed = saved.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        check(parsed != nil && (parsed?["additionalProperties"] as? Bool) == false && (parsed?["required"] as? [String]) == ["answer", "tags"],
              "the file holds the whole strict schema (closed object, every property required)")
        let expected = try CompletionJSON.string(CodexProvider.strictSchema(schema))
        check(saved.map { String(decoding: $0, as: UTF8.self) } == expected, "byte for byte what the schema serialises to")
        check(file.map { ((try? FileManager.default.attributesOfItem(atPath: $0.path)[.posixPermissions]) as? NSNumber)?.intValue == 0o644 } == true, "it is an ordinary file, readable by the CLI")
        check(listing(scratch).count == 1, "and nothing else is in the folder (no temporary file)")
        return (file, saved)
    }

    /// Every launch has a file of its own.
    private func assertEveryLaunchHasItsOwnSchemaFile(in scratch: URL, first: (file: URL?, saved: Data?)) throws {
        let provider = CodexProvider()
        let file = first.file, saved = first.saved
        let second = try provider.launch(codexRequest(schema: ["type": "object", "properties": ["x": ["type": "string"]]], scratch: scratch))
        check(second.temporaryFiles.first != nil && second.temporaryFiles.first != file && listing(scratch).count == 2 && (file.flatMap { try? Data(contentsOf: $0) }) == saved,
              "a second launch has its own file and leaves the first as it was")
    }

    /// A scratch folder that refuses the file: the launch fails, with no partial schema, and the earlier files are as they were.
    private func assertRefusedScratchFolderAddsNoPartialSchema(in scratch: URL, first: (file: URL?, saved: Data?)) throws {
        let provider = CodexProvider()
        let file = first.file, saved = first.saved
        let before = listing(scratch)
        chmod(scratch.path, 0o555)
        var refused = false
        do { _ = try provider.launch(codexRequest(schema: schema, scratch: scratch)) } catch { refused = true }
        chmod(scratch.path, 0o755)
        check(refused, "a scratch folder that refuses the schema fails the launch")
        check(listing(scratch) == before && (file.flatMap { try? Data(contentsOf: $0) }) == saved, "and adds no partial file, and the earlier schema keeps its bytes")
    }
}

extension EditorHostTests {
    @MainActor func testLaunchCapabilitiesResolverAndOperationTelemetry() async throws {
        try assertLaunchCapabilityMatrix()
        // 2. Codex and Antigravity background launch profiles enforce allowWeb on/off and read-only rules.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("cap-launch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try assertBackgroundLaunchProfiles(scratch: scratch)

        // 3. Explicit confirmation before substituting a provider lacking a needed capability (DEC-013).
        let spy = SpyPrompts()
        try assertSubstitutionNeedsConfirmation(spy)
        try assertDeclinedSubstitutionStaysWithTheProvider(spy)
        try assertInfeasibleTaskIsBlocked(spy)
        assertCallLogSeparatesOutcomeFromAcceptance(scratch: scratch)
    }

    // 1. Launch capability matrix across all 5 registered providers (REQ-006).
    private func assertLaunchCapabilityMatrix() throws {
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let cline = try XCTUnwrap(CLITool(rawValue: "cline"))
        let copilot = try XCTUnwrap(CLITool(rawValue: "copilot"))
        let antigravity = try XCTUnwrap(CLITool(rawValue: "antigravity"))
        XCTAssertTrue(claude.launchCapabilities.backgroundWebSearch && claude.launchCapabilities.enforcesWebOptOutAtCLI && claude.launchCapabilities.backgroundReportsCostUSD)
        XCTAssertTrue(codex.launchCapabilities.backgroundWebSearch && codex.launchCapabilities.enforcesWebOptOutAtCLI && !codex.launchCapabilities.backgroundReportsCostUSD)
        XCTAssertTrue(antigravity.launchCapabilities.backgroundWebSearch && !antigravity.launchCapabilities.enforcesWebOptOutAtCLI)
        XCTAssertFalse(copilot.launchCapabilities.backgroundWebSearch)
        XCTAssertFalse(cline.launchCapabilities.backgroundWebSearch)
    }

    // 2. Codex and Antigravity background launch profiles enforce allowWeb on/off and read-only rules.
    private func assertBackgroundLaunchProfiles(scratch: URL) throws {
        func launchReq(allowWeb: Bool, readable: URL?) -> CompletionLaunchRequest {
            CompletionLaunchRequest(prompt: "Check.", systemPrompt: "System.", jsonSchema: nil,
                                    readableFolder: readable, extraReadableFolders: [], linkedFolders: { [] },
                                    allowWeb: allowWeb, images: [], effort: "low", model: nil,
                                    workDir: scratch, scratchDirectory: { scratch })
        }
        let codexWebOn = try CodexProvider().launch(launchReq(allowWeb: true, readable: scratch))
        XCTAssertTrue(codexWebOn.arguments.contains("--search"))
        XCTAssertFalse(codexWebOn.arguments.contains("web_search=\"disabled\""))
        let codexWebOff = try CodexProvider().launch(launchReq(allowWeb: false, readable: scratch))
        XCTAssertFalse(codexWebOff.arguments.contains("--search"))
        XCTAssertTrue(codexWebOff.arguments.contains("web_search=\"disabled\""))

        let agyWebOn = try AntigravityProvider().launch(launchReq(allowWeb: true, readable: scratch))
        XCTAssertTrue(agyWebOn.arguments.contains("--disable-slash-commands"))
        let agySettingsOnIdx = try XCTUnwrap(agyWebOn.arguments.firstIndex(of: "--settings"))
        let agySettingsOn = agyWebOn.arguments[agySettingsOnIdx + 1]
        XCTAssertTrue(agySettingsOn.contains("\"allow\":[\"read_url(*)\"]"))
        XCTAssertTrue(agySettingsOn.contains("write_file(*)"))
        XCTAssertFalse(agySettingsOn.contains("read_file(*)"))

        let agyWebOffNoFiles = try AntigravityProvider().launch(launchReq(allowWeb: false, readable: nil))
        let agySettingsOffIdx = try XCTUnwrap(agyWebOffNoFiles.arguments.firstIndex(of: "--settings"))
        let agySettingsOff = agyWebOffNoFiles.arguments[agySettingsOffIdx + 1]
        XCTAssertTrue(agySettingsOff.contains("read_url(*)"))
        XCTAssertTrue(agySettingsOff.contains("read_file(*)"))
        XCTAssertTrue(agyWebOffNoFiles.input.contains("Web access is disabled for this run"))
    }

    @MainActor private func assertSubstitutionNeedsConfirmation(_ spy: SpyPrompts) throws {
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let copilot = try XCTUnwrap(CLITool(rawValue: "copilot"))
        // Capable provider proceeds immediately without prompting.
        let direct = AgentCapabilityResolver.resolve(
            .init(selected: claude, capability: .backgroundWebSearch, taskName: "research",
                  canProceedWithoutCapability: true, fallbackDescription: "stay repo-only"),
            prompts: spy, isAvailable: { _ in true }
        )
        XCTAssertEqual(direct, .proceed(tool: claude, capabilityAvailable: true, limitationNote: nil))
        XCTAssertTrue(spy.asked.isEmpty)

        // Incompatible provider + compatible installed alternative: button 1 explicitly confirms substitution.
        spy.nextChoice = 1
        let confirmed = AgentCapabilityResolver.resolve(
            .init(selected: copilot, capability: .backgroundWebSearch, taskName: "research",
                  canProceedWithoutCapability: true, fallbackDescription: "stay repo-only"),
            prompts: spy, isAvailable: { $0 == claude || $0 == copilot }
        )
        XCTAssertEqual(confirmed, .proceed(tool: claude, capabilityAvailable: true, limitationNote: nil))
        XCTAssertEqual(spy.asked.count, 1)
        XCTAssertTrue(spy.asked[0].detail.contains("Claude Code"))
        XCTAssertTrue(spy.asked[0].buttons.first?.contains("Copilot") == true, "Safe default button stays with original provider")
    }

    @MainActor private func assertDeclinedSubstitutionStaysWithTheProvider(_ spy: SpyPrompts) throws {
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let copilot = try XCTUnwrap(CLITool(rawValue: "copilot"))
        // Button 0 (decline) or nil (non-interactive) NEVER substitutes; proceeds repo-only with limitation note.
        spy.nextChoice = 0
        let declined = AgentCapabilityResolver.resolve(
            .init(selected: copilot, capability: .backgroundWebSearch, taskName: "research",
                  canProceedWithoutCapability: true, fallbackDescription: "stay repo-only"),
            prompts: spy, isAvailable: { $0 == claude || $0 == copilot }
        )
        if case .proceed(let tool, let available, let note) = declined {
            XCTAssertEqual(tool, copilot)
            XCTAssertFalse(available)
            XCTAssertNotNil(note)
        } else { XCTFail("Declining must fall back to original provider when feasible") }

        let headless = AgentCapabilityResolver.resolve(
            .init(selected: copilot, capability: .backgroundWebSearch, taskName: "research",
                  canProceedWithoutCapability: true, fallbackDescription: "stay repo-only"),
            prompts: NoPrompts(), isAvailable: { $0 == claude || $0 == copilot }
        )
        if case .proceed(let tool, let available, _) = headless {
            XCTAssertEqual(tool, copilot)
            XCTAssertFalse(available)
        } else { XCTFail("Headless prompt must never silently substitute") }

        // Button 2 cancels before sending context anywhere.
        spy.nextChoice = 2
        let cancelled = AgentCapabilityResolver.resolve(
            .init(selected: copilot, capability: .backgroundWebSearch, taskName: "research",
                  canProceedWithoutCapability: true, fallbackDescription: "stay repo-only"),
            prompts: spy, isAvailable: { $0 == claude || $0 == copilot }
        )
        XCTAssertEqual(cancelled, .cancelled)
    }

    @MainActor private func assertInfeasibleTaskIsBlocked(_ spy: SpyPrompts) throws {
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let copilot = try XCTUnwrap(CLITool(rawValue: "copilot"))
        // When task cannot proceed without capability and declined or no alternative exists -> blocked.
        spy.nextChoice = 0
        let blockedDeclined = AgentCapabilityResolver.resolve(
            .init(selected: copilot, capability: .backgroundWebSearch, taskName: "web lookup",
                  canProceedWithoutCapability: false, fallbackDescription: ""),
            prompts: spy, isAvailable: { $0 == claude || $0 == copilot }
        )
        if case .blocked(let msg) = blockedDeclined { XCTAssertTrue(msg.contains("not confirmed")) }
        else { XCTFail("Expected blocker when substitution declined and fallback infeasible") }

        let blockedNone = AgentCapabilityResolver.resolve(
            .init(selected: copilot, capability: .backgroundWebSearch, taskName: "web lookup",
                  canProceedWithoutCapability: false, fallbackDescription: ""),
            prompts: spy, isAvailable: { $0 == copilot }
        )
        if case .blocked(let msg) = blockedNone { XCTAssertTrue(msg.contains("No compatible assistant")) }
        else { XCTFail("Expected blocker when no compatible assistant is available") }
    }

    // 4. AICallLog distinguishes process outcome from AIOperation acceptance (REQ-009).
    private func assertCallLogSeparatesOutcomeFromAcceptance(scratch: URL) {
        let opLog = scratch.appendingPathComponent("ai-operations.jsonl")
        let entry = AICallLog.Entry(
            timestamp: Date(timeIntervalSince1970: 1_800_000_000),
            project: scratch.path, label: "verify-test", tool: "claude", model: "sonnet", effort: "low",
            seconds: 1.2, inputTokens: 100, outputTokens: 25, costUSD: 0.002,
            outcome: "ok", acceptance: "repair_needed", attempt: 1, rejectionReason: "missing required key"
        )
        AICallLog.recordOperation(entry, to: opLog)
        AICallLog.waitForPendingWrites()
        let decoded = AICallLog.read(from: opLog)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].outcome, "ok")
        XCTAssertEqual(decoded[0].acceptance, "repair_needed")
        XCTAssertEqual(decoded[0].attempt, 1)
        XCTAssertEqual(decoded[0].rejectionReason, "missing required key")
    }
}

extension EditorHostTests {
    /// A run that reads the folder but is asked to start no subagents (X-Ray's code analysis, BUG-135) reads it itself: Claude has
    /// the read-only tools without Agent; Codex keeps no session, its subagent tools are off and it is not asked to start any.
    func testAOneShotRunAskedForNoSubagentsReadsTheFolderItself() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("no-subagents-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        var request = CompletionLaunchRequest(prompt: "Check.", systemPrompt: nil, jsonSchema: nil, readableFolder: scratch,
                                              extraReadableFolders: [], linkedFolders: { [] }, allowWeb: false, images: [], effort: nil,
                                              model: nil, workDir: scratch, scratchDirectory: { scratch })
        request.subagents = false
        let claude = try ClaudeProvider().launch(request)
        let tools = try XCTUnwrap(claude.arguments.firstIndex(of: "--tools"))
        XCTAssertEqual(claude.arguments[tools + 1], "Read,Grep,Glob")
        let codex = try CodexProvider().launch(request)
        XCTAssertFalse(codex.keepsSession)
        XCTAssertTrue(codex.arguments.contains("--ephemeral"))
        let off = try XCTUnwrap(codex.arguments.firstIndex(of: "agents.enabled=false"))
        XCTAssertLessThan(off, try XCTUnwrap(codex.arguments.firstIndex(of: "exec")))
        XCTAssertFalse(codex.input.contains(CodexProvider.oneShotSubagents))
    }

    /// A one-shot run that may read files lets the assistant start its own read-only subagents: Claude gets the Agent tool, Codex
    /// keeps its session (a subagent loads it) and is asked to start them. A run without files gets none.
    func testOneShotRunsLetTheAssistantStartItsOwnReadOnlySubagents() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("subagents-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try assertOnlyReadingRunsGetSubagents(scratch: scratch)
        assertCodexReportsItsSessionID()
        assertClaudeSubagentStreamKeepsTheAnswer(scratch: scratch)
    }

    private func assertOnlyReadingRunsGetSubagents(scratch: URL) throws {
        // Claude: subagents only next to the read-only tools (a subagent gets the run's tools), never in a run without files.
        XCTAssertEqual(try launchTools(ClaudeProvider().launch(oneShotRequest(readable: scratch, scratch: scratch))), ["Read", "Grep", "Glob", "Agent"])
        XCTAssertEqual(try launchTools(ClaudeProvider().launch(oneShotRequest(readable: nil, scratch: scratch))), [])
        // Codex: a run that may read files keeps its session and is asked to start subagents for independent parts; a run without
        // files keeps none (`--ephemeral`) and its subagent tools are off (a global option, before `exec`).
        let reading = try CodexProvider().launch(oneShotRequest(readable: scratch, scratch: scratch))
        XCTAssertTrue(reading.keepsSession)
        XCTAssertFalse(reading.arguments.contains("--ephemeral") || reading.arguments.contains("agents.enabled=false"))
        XCTAssertTrue(reading.input.contains(CodexProvider.oneShotSubagents))
        let textOnly = try CodexProvider().launch(oneShotRequest(readable: nil, scratch: scratch))
        XCTAssertFalse(textOnly.keepsSession)
        XCTAssertTrue(textOnly.arguments.contains("--ephemeral"))
        let off = try XCTUnwrap(textOnly.arguments.firstIndex(of: "agents.enabled=false"))
        XCTAssertEqual(textOnly.arguments[off - 1], "-c")
        XCTAssertLessThan(off, try XCTUnwrap(textOnly.arguments.firstIndex(of: "exec")))
        XCTAssertFalse(textOnly.input.contains(CodexProvider.oneShotSubagents))
    }

    // The session id the run deletes at its end comes from Codex's first event.
    private func assertCodexReportsItsSessionID() {
        let sessions = OSAllocatedUnfairLock(initialState: [String]())
        var sessionSink = CompletionSink(onDelta: nil, onActivity: nil)
        sessionSink.onSession = { id in sessions.withLock { $0.append(id) } }
        var codexOutput = CompletionOutput()
        CodexProvider().makeParser().handle(["type": "thread.started", "thread_id": "01a21c45-6bef-7123-8273-4b2043bd31c1"],
                                            output: &codexOutput, sink: sessionSink)
        XCTAssertEqual(sessions.withLock { $0 }, ["01a21c45-6bef-7123-8273-4b2043bd31c1"])
    }

    // A Claude run that starts two subagents (the stream's shape as claude 2.1.332 writes it): the subagents' tasks are not
    // part of the answer, their reads show as the run's activity, and the schema answer arrives as before.
    private func assertClaudeSubagentStreamKeepsTheAnswer(scratch: URL) {
        let first = scratch.appendingPathComponent("a.txt").path, second = scratch.appendingPathComponent("b.txt").path
        var events = subagentStreamEvents(first: first, second: second)
        let seen = OSAllocatedUnfairLock(initialState: [CompletionActivity]())
        let sink = CompletionSink(onDelta: nil, onActivity: { activity in seen.withLock { $0.append(activity) } })
        let parser = ClaudeProvider().makeParser()
        var output = CompletionOutput()
        for event in events { parser.handle(event, output: &output, sink: sink) }
        let activities = seen.withLock { $0 }
        let answer = activities.compactMap { activity -> String? in
            if case .answerDelta(let part) = activity { return part }
            return nil
        }
        XCTAssertEqual(answer.joined(), #"{"a": "alpha", "b": "beta"}"#)
        let reads = activities.compactMap { activity -> String? in
            if case .read(let path) = activity { return path }
            return nil
        }
        XCTAssertEqual(reads, [first, second])
        XCTAssertEqual(output.structured as? [String: String], ["a": "alpha", "b": "beta"])
        XCTAssertNil(output.errorMessage)
    }
}

extension EditorHostTests {
    /// Antigravity's model menu lists the account's models from `agy models` (BUG-136): the first menu asks the CLI set in Settings,
    /// keeps the list, and the next menu reads the kept list; a CLI that lists nothing leaves the menu at Default.
    @MainActor func testAntigravityModelMenuListsTheAccountsModels() async throws {
        let tool = try XCTUnwrap(CLITool(rawValue: "antigravity"))
        let settings = Settings.standard
        let pathKey = Setting.cliPath(tool.rawValue), listKey = Setting.cliModelList(tool.rawValue)
        let oldPath = settings.stored(pathKey), oldList = settings.stored(listKey)
        defer {
            settings.set(oldPath, for: pathKey)
            settings.set(oldList, for: listKey)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agy-models-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let agy = folder.appendingPathComponent("agy")
        func script(_ body: String) throws {
            try ("#!/bin/sh\n" + body).write(to: agy, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agy.path)
        }
        // What agy 1.5.18 prints: a progress line on stderr, then `<id>\t<name>` per model on stdout.
        try script("""
        [ "$*" = "--log-file /dev/null models" ] || exit 9
        echo "Fetching available models..." >&2
        printf 'gemini-4-neon-high\\tGemini 4 Neon (High)\\ngemini-pro-orchestrator\\tOrchestrator (Carbon)\\ngpt-oss-120b-medium\\tGPT-OSS 120B (Medium)\\n'
        """)
        settings.set(agy.path, for: pathKey)
        settings.set(Data(), for: listKey)

        let listed = await AIToolbarMenu.loadOptions(for: tool)
        XCTAssertEqual(listed.map(\.id), ["", "gemini-4-neon-high", "gemini-pro-orchestrator", "gpt-oss-120b-medium"])
        XCTAssertEqual(listed.last?.name, "GPT-OSS 120B (Medium)")
        XCTAssertEqual(AIAssistantPreferences.modelOptions(for: tool).map(\.id), listed.map(\.id), "the list is kept for the next menu")

        // A CLI that lists nothing (signed out, an error) adds nothing.
        settings.set(Data(), for: listKey)
        try script("echo 'Not signed in' >&2\nexit 1\n")
        let none = await AIToolbarMenu.loadOptions(for: tool)
        XCTAssertEqual(none.map(\.id), [""])
    }

    /// A one-shot run on a chosen Antigravity model passes agy a model and effort it takes (BUG-140): agy refuses `--effort` with
    /// any model id it lists, so the operation's effort picks the chosen model's listed sibling, and a model without one runs as
    /// chosen; the default model keeps `--effort`.
    @MainActor func testAntigravityRunsTheOperationsEffortOnTheChosenModel() throws {
        let listKey = Setting.cliModelList("antigravity")
        let oldList = Settings.standard.stored(listKey)
        defer { Settings.standard.set(oldList, for: listKey) }
        // What `agy models` listed for the account on 2026-11-30 (part).
        let listed = ["gemini-4-neon-high", "gemini-4-neon-low", "gemini-4-carbon-medium", "gemini-pro-orchestrator-neon"]
        Settings.standard.set(try JSONSerialization.data(withJSONObject: listed.map { ["id": $0, "name": $0] }), for: listKey)
        let scratch = FileManager.default.temporaryDirectory

        func arguments(model: String?, effort: String?) throws -> [String] {
            let request = CompletionLaunchRequest(prompt: "Check.", systemPrompt: nil, jsonSchema: nil, readableFolder: nil,
                                                  extraReadableFolders: [], linkedFolders: { [] }, allowWeb: false, images: [],
                                                  effort: effort, model: model, workDir: scratch, scratchDirectory: { scratch })
            let all = try AntigravityProvider().launch(request).arguments
            return ["--model", "--effort"].flatMap { flag in all.firstIndex(of: flag).map { [flag, all[$0 + 1]] } ?? [] }
        }
        XCTAssertEqual(try arguments(model: "gemini-4-neon-high", effort: "low"), ["--model", "gemini-4-neon-low"])
        XCTAssertEqual(try arguments(model: "gemini-4-neon-high", effort: "high"), ["--model", "gemini-4-neon-high"])
        XCTAssertEqual(try arguments(model: "gemini-4-carbon-medium", effort: "xhigh"), ["--model", "gemini-4-carbon-medium"],
                       "a model with no sibling at the effort runs as chosen")
        XCTAssertEqual(try arguments(model: "gemini-pro-orchestrator-neon", effort: "medium"),
                       ["--model", "gemini-pro-orchestrator-neon"], "a model without efforts gets none")
        XCTAssertEqual(try arguments(model: "gemini-4-neon-high", effort: nil), ["--model", "gemini-4-neon-high"])
        XCTAssertEqual(try arguments(model: nil, effort: "medium"), ["--effort", "medium"], "the default model takes the effort")
        XCTAssertEqual(try arguments(model: "", effort: "low"), ["--effort", "low"])
    }
}
