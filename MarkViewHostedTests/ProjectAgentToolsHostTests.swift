import Darwin
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The project tools as an MCP server: bodies and arguments, its answers, its skill and real `--mcp-project` processes.
private struct ProjectAgentServerChecks: ConditionFirstChecks {
    let names = ProjectAgentTools.tools.map(\.name)

    func bodies() {
        let decision = ProjectAgentTools.decisionBody(context: "c", alternatives: ["a", "b"], decision: "d", reason: "r", consequences: "q")
        check(decision.contains("## Alternatives\n\n1. a\n2. b") && decision.contains("## Decision\n\nd") && decision.contains("## Consequences\n\nq"), "decision body")
        let question = ProjectAgentTools.questionBody(question: "Who approves?", why: "Permissions", options: [("A", "Manager"), ("B", "Anyone")], recommended: "A")
        check(question.contains("## Question\n\nWho approves?") && question.contains("- **A**: Manager") && question.contains("## Recommended\n\nA"), "question body")
        let bug = ProjectAgentTools.bugBody(title: "Crash", description: .init(summary: "It crashes", steps: ["Open", "Click"], expected: "",
                                                                             actual: "Crash", environment: ""))
        check(bug.hasPrefix("# Crash\n\n## Summary\n\nIt crashes") && bug.contains("1. Open\n2. Click") && !bug.contains("## Expected") && bug.contains("## Environment\n\nUnknown"), "bug body drops empty sections", bug)
    }

    private func throwsInvalid(_ work: () throws -> Any) -> String? {
        do { _ = try work(); return nil } catch let e as ProjectAgentTools.Invalid { return e.message } catch { return "other" }
    }

    func textArguments() {
        check(throwsInvalid { try ProjectAgentTools.text([:], "title", required: true) }?.contains("required") == true, "a required text must be given")
        check((try? ProjectAgentTools.text(["title": "  Hi \n"], "title")) == "Hi", "text is trimmed")
        check(throwsInvalid { try ProjectAgentTools.text(["t": String(repeating: "x", count: 20_001)], "t") }?.contains("too long") == true, "text has a limit")
        check(throwsInvalid { try ProjectAgentTools.list(["l": "not a list"], "l") }?.contains("array") == true, "a list must be an array of strings")
        check((try? ProjectAgentTools.list(["l": ["a", " ", "b "]], "l")) == ["a", "b"], "empty list items are dropped")
        check(throwsInvalid { try ProjectAgentTools.list(["l": Array(repeating: "x", count: 41)], "l") }?.contains("limit") == true, "a list has a limit")
    }

    func choiceArguments() {
        check(throwsInvalid { try ProjectAgentTools.choice(["s": "weird"], "s", in: ["a", "b"], default: "a") }?.contains("a, b") == true, "a choice outside the vocabulary is refused")
        check((try? ProjectAgentTools.choice([:], "s", in: ["a", "b"], default: "b")) == "b" && (try? ProjectAgentTools.choice(["s": "A"], "s", in: ["a", "b"], default: "b")) == "a", "default and case-insensitive choice")
        check(["a-b", "feature_1", "x"].allSatisfy(ProjectAgentTools.isPlainName) && !["", "../x", "a/b", ".hidden", "a\\b", "a..b"].contains(where: ProjectAgentTools.isPlainName), "a slug is a plain name, never a path")
        check(ProjectAgentTools.statuses(forObjectID: "REQ-003") == FeatureVocabulary.requirementStatuses && ProjectAgentTools.statuses(forObjectID: "DEC-001") == FeatureVocabulary.decisionStatuses
              && ProjectAgentTools.statuses(forObjectID: "Q-002") == FeatureVocabulary.questionStatuses && ProjectAgentTools.statuses(forObjectID: "X-1") == nil, "statuses by object kind")
    }

    func listedTools() {
        let profile = ProjectAgentTools.profile
        let initialize = BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]], profile: profile) { _, _ in .error("") }
        let initResult = initialize?["result"] as? [String: Any]
        check((initResult?["serverInfo"] as? [String: Any])?["name"] as? String == "markview", "the server is named markview")
        check((initResult?["instructions"] as? String)?.contains("markview_guide") == true, "instructions point to the guide")
        let list = BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 2, "method": "tools/list"], profile: profile) { _, _ in .error("") }
        check((((list?["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.count ?? 0) == 44, "tools/list offers the project tools")
    }

    func answersWithoutTheApp() {
        let profile = ProjectAgentTools.profile
        let offline = BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 3, "method": "tools/list"], available: false, profile: profile) { _, _ in .error("") }
        check(((offline?["result"] as? [String: Any])?["tools"] as? [Any])?.isEmpty == true, "without the app: no tools")
        var reached = false
        let browserCall = BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "browser_click"]], profile: profile) { _, _ in reached = true; return .error("") }
        check(!reached && ((browserCall?["result"] as? [String: Any])?["isError"] as? Bool) == true, "a browser tool is not a project tool")
        let blocked = BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "markview_guide"]], available: false, profile: profile) { _, _ in reached = true; return .error("") }
        check(!reached && (((blocked?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String)?.contains("not running") == true, "without the app a call says so and goes nowhere")
    }

    func skillText() {
        let skill = ProjectAgentTools.skillText(executable: "/Applications/MarkView.app/Contents/MacOS/MarkView")
        check(skill.hasPrefix("---\nname: markview\ndescription: ") && skill.contains("--project-call"), "the skill has front matter and the command")
        check(names.allSatisfy { skill.contains($0) }, "the skill lists every tool")
        check(skill.contains("## How work is done") && skill.contains("CLAUDE.md"), "the skill carries the process and defers to the project's own rules")
        check(skill.contains("\"/Applications/MarkView.app/Contents/MacOS/MarkView\" --project-call"), "the command carries the app's path, quoted")
        check(skill.contains("## A prototype handed to you as a reference") && skill.contains("`markview://prototype/<slug>`") && skill.contains("latest saved version") && skill.contains("same project open"),
              "the skill explains the prototype reference: its form, latest version, local to the project")
    }

    func processesWithoutTheApp() {
        let noApp = MarkViewProcess.run(["--mcp-project"], input: MarkViewProcess.rpc(1, "tools/list") + MarkViewProcess.rpc(2, "tools/call", ["name": "markview_guide", "arguments": [:]]))
        let noAppLines = noApp.out.split(separator: "\n")
        check(noAppLines.count == 2 && MarkViewProcess.toolCount(noAppLines[0]) == 0, "a --mcp-project process with no app offers no tools", noApp.out)
        check(noAppLines.last?.contains("not running") == true, "and a call says MarkView is not running", noApp.out)
        let callNoApp = MarkViewProcess.run(["--project-call", "markview_project"])
        check(callNoApp.status == 1 && callNoApp.out.contains("not running"), "--project-call with no app fails and touches nothing", callNoApp.out)
        check(MarkViewProcess.run(["--project-call", "markview_nope"]).status == 2, "--project-call refuses an unknown tool")
        check(MarkViewProcess.run(["--project-call", "markview_guide", "[1]"]).status == 2, "--project-call refuses arguments that are not a JSON object")
    }

    func processesWithTheApp() {
        let app = AgentAppStandIn { tool in "reply to \(tool)" }
        let withApp = MarkViewProcess.run(["--mcp-project"], input: MarkViewProcess.rpc(1, "tools/list") + MarkViewProcess.rpc(2, "tools/call", ["name": "markview_add_requirement", "arguments": ["feature": "f", "title": "T"]]))
        let withLines = withApp.out.split(separator: "\n")
        check(withLines.count == 2 && MarkViewProcess.toolCount(withLines[0]) == 44, "with the app running the project tools are offered", withApp.out)
        check(withLines.last?.contains("reply to markview_add_requirement") == true, "a tool call reaches the app and its reply comes back", withApp.out)
        let callWithApp = MarkViewProcess.run(["--project-call", "markview_get_feature", "{\"feature\":\"orders\"}"])
        check(callWithApp.status == 0 && callWithApp.out.contains("reply to markview_get_feature"), "--project-call reaches the app", callWithApp.out)
        let seen = app.requests()
        check(seen.count == 2 && seen.last?["tool"] as? String == "markview_get_feature" && (seen.last?["arguments"] as? [String: Any])?["feature"] as? String == "orders"
              && seen.last?["pids"] == nil && seen.last?["cwd"] == nil,
              "the request carries the tool and its arguments without client-supplied process identity", "\(seen)")

        app.stop()
    }

    /// The stand-in is the server's parent app by pid; here the app is a fake process.
    func toolsDisappearWhenTheAppQuits() {
        let fakeApp = Process()
        fakeApp.executableURL = URL(fileURLWithPath: "/bin/sleep")
        fakeApp.arguments = ["60"]
        try! fakeApp.run()
        defer { if fakeApp.isRunning { fakeApp.terminate() }; fakeApp.waitUntilExit() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mv-proj-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fakeSocket = dir.appendingPathComponent("mv-browser-\(fakeApp.processIdentifier).sock").path
        FileManager.default.createFile(atPath: fakeSocket, contents: nil)
        let server = Process()
        server.executableURL = Bundle.main.executableURL!
        server.arguments = ["--mcp-project", "--socket", fakeSocket]
        let sIn = Pipe(), sOut = Pipe()
        server.standardInput = sIn
        server.standardOutput = sOut
        try! server.run()
        func ask(_ id: Int) -> Int {
            sIn.fileHandleForWriting.write(Data(MarkViewProcess.rpc(id, "tools/list").utf8))
            guard let line = BrowserAgentTools.readLine(sOut.fileHandleForReading.fileDescriptor) else { return -2 }
            return MarkViewProcess.toolCount(Substring(String(decoding: line, as: UTF8.self)))
        }
        check(ask(1) == 44, "while MarkView runs the tools are there")
        fakeApp.terminate()
        fakeApp.waitUntilExit()
        check(ask(2) == 0, "when MarkView quits the tools disappear, without restarting the server")
        try? sIn.fileHandleForWriting.close()
        server.waitUntilExit()
        try? FileManager.default.removeItem(at: dir)
    }
}

extension EditorHostTests {
    func testProjectAgentToolsAndSockets() throws {
        let sockets = try IsolatedSocketFolder("project")
        defer { sockets.restore() }
        guard sockets.isInUse else {
            XCTFail("The project socket fixture is not isolated")
            return
        }
        ProjectAgentCatalogChecks().run()
        let checks = ProjectAgentServerChecks()
        checks.bodies()
        checks.textArguments()
        checks.choiceArguments()
        checks.listedTools()
        checks.answersWithoutTheApp()
        checks.skillText()
        checks.processesWithoutTheApp()
        checks.processesWithTheApp()
        checks.toolsDisappearWhenTheAppQuits()
    }
}
