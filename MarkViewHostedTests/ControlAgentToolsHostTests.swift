import Darwin
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The control tools as an MCP server: their catalog and guide, its answers and real `--mcp-control` processes.
private struct ControlAgentServerChecks: ConditionFirstChecks {
    let tools = ControlAgentTools.tools
    var names: [String] { tools.map(\.name) }

    func toolList() {
        let names = tools.map(\.name)
        check(names.count == 18 && Set(names).count == 18, "eighteen distinct tools", "\(names)")
        check(names.allSatisfy { $0.hasPrefix("markview_") }, "every tool is prefixed")
        check(tools.allSatisfy { !$0.description.isEmpty }, "every tool is described")
        check(tools.allSatisfy { tool in tool.required.allSatisfy { tool.properties[$0] != nil } }, "required arguments are declared")
        let projectNames = Set(ProjectAgentTools.tools.map(\.name)), browserNames = Set(BrowserAgentTools.tools.map(\.name))
        check(ControlAgentTools.names.isDisjoint(with: projectNames) && ControlAgentTools.names.isDisjoint(with: browserNames),
              "no control tool shares a name with a project or browser tool (the app tells them apart by name)")
        let schemas = tools.map(\.json)
        check(schemas.allSatisfy { (($0["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])?["project_folder"] == nil },
              "control tools are addressed by window, not by project_folder")
        check(ProjectAgentTools.tools.first!.json["inputSchema"].flatMap { ($0 as? [String: Any])?["properties"] as? [String: Any] }?["project_folder"] == nil,
              "project tools do not accept a client-selected folder")
        for name in ["markview_flow_implement", "markview_flow_fix_bug"] {
            check(tools.first { $0.name == name }!.required.contains("by_user"), "\(name) needs the person's word")
        }
        check(tools.first { $0.name == "markview_flow_answer" }!.required == ["feature"], "an answer names its feature; by_user is checked against what is answered")
        check(ControlAgentTools.FlowStep.allCases.map(\.rawValue) == ["explore", "decide_rest", "finish_explore", "review", "resolve", "ready", "plan", "issues"],
              "the steps of the flow, in order")
        check(ControlAgentTools.FlowStep.finishExplore.needsPerson && ControlAgentTools.FlowStep.issues.needsPerson
              && !ControlAgentTools.FlowStep.explore.needsPerson && !ControlAgentTools.FlowStep.resolve.needsPerson,
              "approving requirements and filing issues are the person's; the AI's own steps are not")
    }

    func toolArgumentsAndProfiles() {
        let step = tools.first { $0.name == "markview_flow_run" }!
        check((step.properties["step"]?["enum"] as? [String]) == ControlAgentTools.FlowStep.allCases.map(\.rawValue), "the step argument lists every step")
        let start = tools.first { $0.name == "markview_agent_start" }!
        check((start.properties["tool"]?["enum"] as? [String]) == ["claude", "codex", "cline", "copilot", "antigravity"], "an agent is one of the five assistants")
        check(ControlAgentTools.profile.alwaysListsTools && ControlAgentTools.profile.probeTool == "markview_windows" && ControlAgentTools.profile.rechecksApp,
              "the control profile always lists its tools and looks for the app with every message")
        check(!ProjectAgentTools.profile.alwaysListsTools && !BrowserAgentTools.browserProfile.alwaysListsTools, "the other profiles hide their tools without the app")
        check(BrowserAgentTools.fanOutTools == ["markview_windows"], "only the window list is asked of every running MarkView")
    }

    func guides() {
        for topic in ControlAgentTools.guideTopics { check(ControlAgentTools.guide(topic).count > 200, "guide \(topic) has text") }
        check(Set(ControlAgentTools.guideTopics.map(ControlAgentTools.guide)).count == ControlAgentTools.guideTopics.count, "guide topics differ")
        check(ControlAgentTools.guide(nil) == ControlAgentTools.guide("overview") && ControlAgentTools.guide("zzz") == ControlAgentTools.guide("overview"), "the overview is the default")
        check(names.allSatisfy { name in ControlAgentTools.guideTopics.contains { ControlAgentTools.guide($0).contains(name) } || name == "markview_control_guide" || name == "markview_focus_window" || name == "markview_recent_projects" || name == "markview_flow_fix_bug" || name == "markview_flow_stop" },
              "the guide names the tools it teaches")
        check(ControlAgentTools.guide("safety").contains("by_user: true") && ControlAgentTools.guide("safety").contains("full access"), "the safety guide says what is the person's and what agents can do")
        check(ControlAgentTools.instructions.contains("markview_control_guide"), "the server's instructions point to the guide")
    }

    private func message(_ method: String, _ params: [String: Any] = [:]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
    }

    func answersToTheToolList() {
        let profile = ControlAgentTools.profile
        let listed = BrowserAgentTools.handle(message("tools/list"), available: false, profile: profile) { _, _ in .error("no") }
        check(((listed?["result"] as? [String: Any])?["tools"] as? [Any])?.count == 18, "the tools are listed even when MarkView is not running")
        let listedProject = BrowserAgentTools.handle(message("tools/list"), available: false, profile: ProjectAgentTools.profile) { _, _ in .error("no") }
        check(((listedProject?["result"] as? [String: Any])?["tools"] as? [Any])?.count == 0, "…while the project tools are hidden")
    }

    func answersToCalls() {
        let profile = ControlAgentTools.profile
        let called = BrowserAgentTools.handle(message("tools/call", ["name": "markview_windows"]), available: false, profile: profile) { _, _ in .init(text: "ran") }
        check(String(describing: called?["result"] ?? "").contains("not running"), "a call without the app says MarkView is not running")
        let calledUp = BrowserAgentTools.handle(message("tools/call", ["name": "markview_windows", "arguments": ["x": 1]]), available: true, profile: profile) { tool, args in .init(text: "ran \(tool) \(args.count)") }
        check(String(describing: calledUp?["result"] ?? "").contains("ran markview_windows 1"), "a call with the app reaches it")
        let init0 = BrowserAgentTools.handle(message("initialize", ["protocolVersion": "2025-06-18"]), available: false, profile: profile) { _, _ in .error("no") }
        check(((init0?["result"] as? [String: Any])?["serverInfo"] as? [String: Any])?["name"] as? String == "markview-control"
              && ((init0?["result"] as? [String: Any])?["instructions"] as? String)?.contains("markview_windows") == true, "the server introduces itself with its instructions")
        check(BrowserAgentTools.isNoWindow("No MarkView window matches “x”.") && BrowserAgentTools.isNoWindow("No MarkView window has the folder /x") && !BrowserAgentTools.isNoWindow("Several windows"),
              "a reply that says this MarkView has no such window lets the next MarkView be asked")
    }

    func processWithoutTheApp() {
        let noApp = MarkViewProcess.run(["--mcp-control"], input: MarkViewProcess.rpc(1, "tools/list") + MarkViewProcess.rpc(2, "tools/call", ["name": "markview_windows", "arguments": [:]]))
        let noAppLines = noApp.out.split(separator: "\n")
        check(noAppLines.count == 2 && MarkViewProcess.toolCount(noAppLines[0]) == 18, "a --mcp-control process with no app still offers its tools", noApp.out)
        check(noAppLines.last?.contains("not running") == true, "and a call says MarkView is not running", noApp.out)
    }

    func processWithTheApp() {
        let app = AgentAppStandIn { tool in "reply to \(tool)" }
        let withApp = MarkViewProcess.run(["--mcp-control"], input: MarkViewProcess.rpc(1, "tools/list") + MarkViewProcess.rpc(2, "tools/call", ["name": "markview_open_project", "arguments": ["path": "/tmp/p", "new_window": true]]))
        let withLines = withApp.out.split(separator: "\n")
        check(withLines.count == 2 && MarkViewProcess.toolCount(withLines[0]) == 18, "with the app running the control tools are offered", withApp.out)
        check(withLines.last?.contains("reply to markview_open_project") == true, "a tool call reaches the app and its reply comes back", withApp.out)
        let seen = app.requests()
        check(seen.count == 1 && seen[0]["tool"] as? String == "markview_open_project" && (seen[0]["arguments"] as? [String: Any])?["path"] as? String == "/tmp/p"
              && seen[0]["pids"] == nil && seen[0]["cwd"] == nil,
              "the request carries the tool and arguments without client-supplied process identity", "\(seen)")
        app.stop()
    }

    private func sleeper() -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["60"]
        try! process.run()
        return process
    }

    func processWithTwoApps() {
        let first = sleeper(), second = sleeper()
        defer {
            if first.isRunning { first.terminate() }; first.waitUntilExit()
            if second.isRunning { second.terminate() }; second.waitUntilExit()
        }
        let high = max(first.processIdentifier, second.processIdentifier), low = min(first.processIdentifier, second.processIdentifier)
        let appHigh = AgentAppStandIn(pid: high) { tool in tool == "markview_windows" ? "windows of the newer MarkView" : "No MarkView window matches “blog”." }
        let appLow = AgentAppStandIn(pid: low) { tool in tool == "markview_windows" ? "windows of the older MarkView" : "blog is here (\(tool))" }
        // Neither stand-in is an ancestor of the server, so it finds both by their sockets, the newer process first.
        let both = MarkViewProcess.run(["--mcp-control"], input: MarkViewProcess.rpc(1, "tools/call", ["name": "markview_windows", "arguments": [:]])
                       + MarkViewProcess.rpc(2, "tools/call", ["name": "markview_agents", "arguments": ["window": "blog"]]))
        check(both.out.contains("windows of the newer MarkView") && both.out.contains("windows of the older MarkView"), "the window list is the sum of every running MarkView", both.out)
        check(both.out.contains("blog is here (markview_agents)"), "a window the newer MarkView does not have is looked for in the older one", both.out)
        check(appHigh.requests().count == 2 && appLow.requests().count == 2, "…each was asked", "\(appHigh.requests().count) \(appLow.requests().count)")
        appHigh.stop(); appLow.stop()
        first.terminate(); second.terminate()
    }
}

extension EditorHostTests {
    func testControlAgentToolsAndSockets() throws {
        let sockets = try IsolatedSocketFolder("control")
        defer { sockets.restore() }
        guard sockets.isInUse else {
            XCTFail("The control socket fixture is not isolated")
            return
        }
        ControlAgentChoiceChecks().run()
        let checks = ControlAgentServerChecks()
        checks.toolList()
        checks.toolArgumentsAndProfiles()
        checks.guides()
        checks.answersToTheToolList()
        checks.answersToCalls()
        checks.processWithoutTheApp()
        checks.processWithTheApp()
        checks.processWithTwoApps()
    }
}
