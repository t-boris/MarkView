import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private struct ExtensionFixtureProvider: AssistantProvider, AssistantCompletionSupport {
    let id = "fakeassist"
    let displayName = "Fake Assistant"
    let binaryName = "fakeassist"
    let authStatusArgs: [String] = []
    let loginCommand = ""
    let fullAccessArgs = ["--yolo"]
    let continueArgs = ["--resume-last"]
    let terminalIcon = "star"
    let fixesBugsAsGoal = true
    func modelOptions() -> [AIModelOption] { [AIModelOption(id: "", name: "Default", detail: "")] }
    func goalPrompt(_ objective: String, closing: String) -> String { "FAKE GOAL: \(objective)" }
    var usage: (any AssistantUsageSupport)? { ExtensionFixtureUsage() }
    var completion: (any AssistantCompletionSupport)? { self }
    func launch(_ request: CompletionLaunchRequest) throws -> CompletionLaunch {
        CompletionLaunch(arguments: ["--fake-run"] + modelArgs(request.model) + (request.effort.map { ["--effort", $0] } ?? []),
                         input: request.prompt)
    }

    func makeParser() -> any CompletionStreamParser { ExtensionFixtureParser() }
}

private final class ExtensionFixtureParser: CompletionStreamParser {
    func handle(_ json: [String: Any], output: inout CompletionOutput, sink: CompletionSink) {
        guard let answer = json["answer"] as? String else { return }
        output.text = answer
        output.usage.tokens[""] = UsageTokens(output: json["tokens"] as? Int ?? 0)
        sink.onDelta?(answer)
    }
}

private struct ExtensionFixtureUsage: AssistantUsageSupport {
    let shortName = "Fake"
    let dataDirectoryName = ".fakeassist"
    var localLogs: (any SessionLogFormat)? { ExtensionFixtureLog() }
    func fetchOfficial(using transport: any UsageTransport) async -> UsageFetchResult { .signedOut }
}

private struct ExtensionFixtureLog: SessionLogFormat {
    var markers: [Data] { [Data("tokens".utf8)] }
    func roots(in dataDirectory: URL) -> [URL] { [dataDirectory.appendingPathComponent("logs", isDirectory: true)] }
    func read(line: Data, dates: ISO8601DateFormatter) -> SessionLogReading {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let tokens = object["tokens"] as? Int,
              let id = object["id"] as? String, let date = SessionLogLine.date(object["ts"], dates) else { return .unrecognised }
        return .events([.call(SessionLogCall(key: id, at: date, session: "fixture", tokens: UsageTokens(output: tokens)))])
    }
}

/// The isolated app host the extension check runs in: the fixture executable and the folder that holds it.
private struct IsolatedExtensionHost {
    let root: URL
    let fixture: URL

    static func current() -> IsolatedExtensionHost? {
        let environment = ProcessInfo.processInfo.environment
        guard Bundle.main.bundleIdentifier == "com.markview.tests.apphost", AgentProcesses.count == 0,
              let homePath = environment["MARKVIEW_CLI_TEST_HOME"], environment["CFFIXED_USER_HOME"] == homePath,
              let fixturePath = environment["MARKVIEW_CLI_TEST_FIXTURE"], let scratchPath = environment["MARKVIEW_CLI_TEST_SCRATCH"] else {
            XCTFail("Provider extension checks require an isolated host and local fixture")
            return nil
        }
        let home = URL(fileURLWithPath: homePath).resolvingSymlinksInPath()
        let root = home.deletingLastPathComponent()
        let fixture = URL(fileURLWithPath: fixturePath).resolvingSymlinksInPath()
        let scratch = URL(fileURLWithPath: scratchPath).resolvingSymlinksInPath()
        let temporary = URL(fileURLWithPath: "/tmp").resolvingSymlinksInPath()
        guard home.lastPathComponent == "home", root.lastPathComponent.hasPrefix("mvcli-test-"),
              root.deletingLastPathComponent().path == temporary.path,
              home.path == URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path,
              fixture.path == root.appendingPathComponent("extension.py").path,
              scratch.path == root.appendingPathComponent("scratch", isDirectory: true).path,
              FileManager.default.isExecutableFile(atPath: fixture.path) else {
            XCTFail("Provider extension checks refused a nonisolated home or fixture")
            return nil
        }
        return IsolatedExtensionHost(root: root, fixture: fixture)
    }
}

/// Isolated because registering a fixture provider affects the process-wide registry.
final class AssistantExtensionHostTests: XCTestCase {
    @MainActor func testProviderExtension() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MARKVIEW_CLI_TEST_HOME"] == nil,
                      "Needs its isolated host: tools/tests/cli-completion-timeout-host-tests.sh --extension")
        executionTimeAllowance = 120
        guard let host = IsolatedExtensionHost.current() else { return }
        let root = host.root, fixture = host.fixture
        let defaults = UserDefaults.standard
        let domain = "com.markview.tests.apphost"
        defaults.removePersistentDomain(forName: domain)
        AssistantProviderRegistry.setTestProviders([ExtensionFixtureProvider()])
        defer {
            AssistantUsage.ledger.waitForWrites()
            AgentProcesses.terminateAll(grace: 0.2)
            AssistantProviderRegistry.setTestProviders([])
            defaults.removePersistentDomain(forName: domain)
            defaults.synchronize()
        }
        try assertBuiltInToolsKeepTheirStoredNames()
        let fake = try assertRegisteredProviderDescribesItself()
        try assertProviderUsageLogsAreRead(of: fake, root: root)
        try await assertProviderRunsThroughTheFixture(fake, fixture: fixture, root: root)
    }

    @MainActor private func assertBuiltInToolsKeepTheirStoredNames() throws {
        let stored: [(String, String, String, String)] = [
            ("claude", "Claude Code", "claude", "sparkle"), ("codex", "Codex", "codex", "chevron.left.forwardslash.chevron.right"),
            ("cline", "Cline", "cline", "circle.hexagongrid"), ("copilot", "Copilot", "copilot", "airplane"),
            ("antigravity", "Antigravity", "agy", "wand.and.stars")]
        for (raw, name, binary, icon) in stored {
            let tool = try XCTUnwrap(CLITool(rawValue: raw))
            XCTAssertEqual(tool.displayName, name)
            XCTAssertEqual(tool.binaryName, binary)
            XCTAssertEqual(Setting.cliPath(raw).name, "settings.cli.\(raw)Path")
            XCTAssertEqual(try JSONDecoder().decode(CLITool.self, from: Data("\"\(raw)\"".utf8)), tool)
            XCTAssertEqual(TerminalProfile(rawValue: raw), .assistant(tool))
            XCTAssertEqual(TerminalProfile(rawValue: raw)?.icon, icon)
        }
        XCTAssertEqual(TerminalProfile(rawValue: "shell"), .shell)
        XCTAssertEqual(TerminalProfile.shell.icon, "terminal")
        XCTAssertEqual(TerminalProfile.shell.title, "Shell")
        XCTAssertNil(CLITool(rawValue: "gemini"))
        XCTAssertNil(TerminalProfile(rawValue: "gemini"))
        XCTAssertThrowsError(try JSONDecoder().decode(CLITool.self, from: Data("\"gemini\"".utf8)))
        XCTAssertEqual(TerminalProfile.allCases.map(\.rawValue), ["claude", "codex", "cline", "copilot", "antigravity", "fakeassist", "shell"])
        XCTAssertEqual(AssistantProviderRegistry.defaultTool.rawValue, "claude")
    }

    @MainActor private func assertRegisteredProviderDescribesItself() throws -> CLITool {
        let fake = try XCTUnwrap(CLITool(rawValue: "fakeassist"))
        XCTAssertEqual(CLITool.allCases.last, fake)
        XCTAssertEqual(CLITool.allCases.count, 6)
        XCTAssertEqual(fake.displayName, "Fake Assistant")
        XCTAssertEqual(fake.binaryName, "fakeassist")
        XCTAssertEqual(Setting.cliPath(fake.rawValue).name, "settings.cli.fakeassistPath")
        XCTAssertEqual(fake.fullAccessArgs, ["--yolo"])
        XCTAssertEqual(fake.continueArgs, ["--resume-last"])
        XCTAssertEqual(fake.modelArgs("m"), ["--model", "m"])
        XCTAssertTrue(fake.modelArgs(nil).isEmpty)
        let profile = try XCTUnwrap(TerminalProfile(rawValue: "fakeassist"))
        XCTAssertEqual(profile, .assistant(fake))
        XCTAssertEqual(profile.tool, fake)
        XCTAssertEqual(profile.title, "Fake Assistant")
        XCTAssertEqual(profile.icon, "star")
        XCTAssertEqual(HandoffPrompt.goal("tests pass", tool: fake), "FAKE GOAL: tests pass")
        XCTAssertTrue(HandoffPrompt.feature("docs/features/x", tool: fake).hasPrefix("FAKE GOAL: Implement what docs/features/x specifies."))
        XCTAssertTrue(HandoffPrompt.bug("docs/bugs/BUG-1.md", tool: fake).hasPrefix("FAKE GOAL: fix the bug described in docs/bugs/BUG-1.md"))
        XCTAssertTrue(HandoffPrompt.bug("docs/bugs/BUG-1.md", tool: CLITool(rawValue: "cline")).hasPrefix("Fix the bug described in"))
        XCTAssertTrue(CLITool.usageTracked.contains(fake) && fake.hasLocalLogs && fake.shortName == "Fake")
        XCTAssertEqual(Setting.usageHidden(fake.rawValue).name, "settings.usage.fakeassist.hidden")
        XCTAssertEqual(Setting.usageLimit(fake.rawValue).name, "settings.usage.fakeassist.limit")
        return fake
    }

    /// The reader of session logs takes a new assistant's logs through its provider's format, with nothing else to edit.
    @MainActor private func assertProviderUsageLogsAreRead(of fake: CLITool, root: URL) throws {
        let home = root.appendingPathComponent("usage", isDirectory: true)
        let logs = home.appendingPathComponent(".fakeassist/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let stamp = SessionLogLine.timestampFormatter().string(from: Date())
        try (["{\"ts\":\"\(stamp)\",\"id\":\"a\",\"tokens\":40}", "{\"ts\":\"\(stamp)\",\"id\":\"b\",\"tokens\":2}", "invalid"]
            .joined(separator: "\n") + "\n").write(to: logs.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)
        let ledger = UsageLedger(url: home.appendingPathComponent("ledger.sqlite"))
        let reader = try XCTUnwrap(SessionLogReader(agent: fake, ledger: ledger, home: home))
        for file in reader.survey().unread { reader.read(file, projects: [], advanced: { _ in }, goOn: { true }) }
        let read = ledger.total(UsageFilter(matching: [.assistant: fake.rawValue]))
        XCTAssertEqual([read.entries, read.output], [2, 42])
        XCTAssertNil(reader.problem)
        XCTAssertNil(SessionLogReader(agent: CLITool(rawValue: "antigravity")!, ledger: ledger, home: home))
    }

    @MainActor private func assertProviderRunsThroughTheFixture(_ fake: CLITool, fixture: URL, root: URL) async throws {
        let project = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        CLIToolLocator.setOverride(fixture.path, for: fake)
        guard CLIToolLocator.resolve(fake) == fixture.path else { XCTFail("The fake provider must resolve to the fixture"); return }
        var request = CLICompletion.Request(project: project, prompt: "hello fake")
        request.tool = fake; request.model = "model-x"; request.effort = "low"
        let result = try await CLICompletion.run(request)
        XCTAssertEqual(result.text, "echo:hello fake|--model model-x --effort low")
        XCTAssertEqual(result.outputTokens, 7)
    }
}
