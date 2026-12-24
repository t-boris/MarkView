import Darwin
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The browser tools as an MCP server: its answers, how it picks a tab and a project, and a real `--mcp-browser` process.
private struct BrowserAgentToolChecks: ConditionFirstChecks {
    func protocolAnswers() {
        let initialize = BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 1, "method": "initialize",
                                                   "params": ["protocolVersion": "2025-03-26"]]) { _, _ in .error("") }
        let initResult = initialize?["result"] as? [String: Any]
        check(initResult?["protocolVersion"] as? String == "2025-03-26", "initialize echoes the client's protocol version")
        check((initResult?["instructions"] as? String)?.contains("instead of Chrome") == true, "instructions steer away from Chrome")
        check(BrowserAgentTools.handle(["jsonrpc": "2.0", "method": "notifications/initialized"]) { _, _ in .error("") } == nil,
              "notifications get no answer")
    }

    func toolList() {
        let list = BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 2, "method": "tools/list"]) { _, _ in .error("") }
        let names = ((list?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        check(names.contains("browser_navigate") && names.contains("browser_tabs") && names.contains("browser_open_tab") && names.count == 13,
              "thirteen tools listed", "\(names)")
        let schemas = ((list?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? [])
        let clickProps = (schemas.first { $0["name"] as? String == "browser_click" }?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
        check(clickProps?["tab"] != nil && clickProps?["ref"] != nil, "tools take a tab")
        let hidden = BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 9, "method": "tools/list"], available: false) { _, _ in .error("") }
        check(((hidden?["result"] as? [String: Any])?["tools"] as? [Any])?.isEmpty == true, "outside MarkView no tools are offered")
    }

    func tabAndWindowPicking() {
        let tabs = [(name: "T1", title: "Plant list", url: "http://localhost:5173/"), (name: "Jira", title: "Board - Jira", url: "https://acme.atlassian.net/"),
                    (name: "T3", title: "Stripe Dashboard", url: "https://dashboard.stripe.com/")]
        check(BrowserAgentTools.tabIndex("jira", in: tabs) == 1, "a tab by its name, any case")
        check(BrowserAgentTools.tabIndex("3", in: tabs) == 2, "a tab by its number")
        check(BrowserAgentTools.tabIndex("stripe", in: tabs) == 2, "a tab by part of its title")
        check(BrowserAgentTools.tabIndex("https", in: tabs) == nil, "an ambiguous part matches nothing")
        check(BrowserAgentTools.nextTabName(taken: ["T1", "Jira", "T3"]) == "T2", "the next free default name")
        check(BrowserAgentTools.windowIndex(forFolder: "/w/garden/src", roots: ["/w/other", "/w/garden", "/w"]) == 1,
              "an agent outside the terminals: the window whose project holds its folder, the deepest")
        check(BrowserAgentTools.windowIndex(forFolder: "/tmp/x", roots: ["/w/garden"]) == 0, "else the only window")
        check(BrowserAgentTools.windowIndex(forFolder: "/tmp/x", roots: ["/w/a", "/w/b"]) == nil, "several windows and none matches: none")
        check(BrowserAgentTools.windowIndex(forFolder: "/tmp/x", roots: ["/w/garden"], strict: true) == nil
              && BrowserAgentTools.windowIndex(forFolder: "/w/garden/src", roots: ["/w/other", "/w/garden"], strict: true) == 1, "strict: the only window is not enough, a project holding the folder is")
        check(BrowserAgentTools.windowIndex(forFolder: "/w/gardening", roots: ["/w/garden", "/w/b"]) == nil, "a name prefix is not a parent folder")
    }

    func callerFolderRouting() {
        // The server derives the caller’s working folder from kernel process information.
        let ownFolder = BrowserAgentTools.workingDirectory(forPIDs: [getpid()])
        check(ownFolder == FileManager.default.currentDirectoryPath, "the kernel reports this process’s working directory")
        check(BrowserAgentTools.workingDirectory(forPIDs: [-1, 0]) == nil, "invalid process identifiers do not produce a folder")
        let routingRoot = FileManager.default.temporaryDirectory.appendingPathComponent("mv-route-" + UUID().uuidString)
        let routingAlias = routingRoot.appendingPathExtension("alias")
        try! FileManager.default.createDirectory(at: routingRoot, withIntermediateDirectories: true)
        try! FileManager.default.createSymbolicLink(at: routingAlias, withDestinationURL: routingRoot)
        check(BrowserAgentTools.windowIndex(forFolder: routingAlias.path, roots: [routingRoot.path], strict: true) == 0,
              "a symlinked peer folder selects the same project")
        check(BrowserAgentTools.folder(routingAlias.path, isInProject: routingRoot.path), "a legacy folder matches through a symlink")
        check(!BrowserAgentTools.folder(routingRoot.path + "-other", isInProject: routingRoot.path), "a legacy path prefix outside the project is refused")
        try? FileManager.default.removeItem(at: routingAlias)
        try? FileManager.default.removeItem(at: routingRoot)
    }

    func registrationAndPolicy() {
        let schema = BrowserAgentTools.tools[0].json["inputSchema"] as? [String: Any]
        check((schema?["properties"] as? [String: Any])?["project_folder"] == nil, "the tool schema does not advertise client-selected project folders")
        check(BrowserAgentTools.reportsPolicyBlock("\u{1b}[31m✗ MCP server was blocked by policy: \"markview-browser\"\u{1b}[0m"),
              "Copilot's policy block is recognised")
        check(!BrowserAgentTools.reportsPolicyBlock("MCP server was blocked by policy: \"github\"") && !BrowserAgentTools.reportsPolicyBlock("markview-browser ready"),
              "other servers' blocks and normal output are not")
        let merged = BrowserAgentTools.withServer(["command": "x"], in: ["mcpServers": ["other": ["command": "y"]], "theme": "dark"])
        check(((merged["mcpServers"] as? [String: Any])?.count == 2) && merged["theme"] as? String == "dark", "registration keeps other servers and settings")
    }

    func toolCalls() {
        var called: (String, [String: Any])?
        let callAnswer = BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 3, "method": "tools/call",
                                                   "params": ["name": "browser_click", "arguments": ["ref": "e3"]]]) { tool, args in
            called = (tool, args)
            return BrowserAgentTools.Reply(text: "Clicked.", pngBase64: "AAAA")
        }
        let content = ((callAnswer?["result"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
        check(called?.0 == "browser_click" && called?.1["ref"] as? String == "e3", "tools/call passes the tool and its arguments")
        check(content.count == 2 && content[1]["type"] as? String == "image" && content[1]["mimeType"] as? String == "image/png",
              "a reply with a screenshot becomes text + image content")
        let unknown = BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "rm_rf"]]) { _, _ in
            BrowserAgentTools.Reply(text: "should not run")
        }
        check(((unknown?["result"] as? [String: Any])?["isError"] as? Bool) == true, "an unknown tool is an error, not a call")
        check((BrowserAgentTools.handle(["jsonrpc": "2.0", "id": 5, "method": "resources/list"]) { _, _ in .error("") }?["error"]) != nil,
              "unknown methods answer with an error")
    }

    /// The server is started without --socket: it must find this process (its parent) by the app's socket name.
    func serverFindsItsApp() {
        let standIn = AgentAppStandIn { _ in "Page: http://localhost:5173/ — Garden" }
        defer { standIn.stop() }

        // MARK: A real --mcp-browser process

        let process = Process()
        process.executableURL = Bundle.main.executableURL!
        process.arguments = ["--mcp-browser"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try! process.run()
        let messages: [[String: Any]] = [
            ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "test", "version": "1"]]],
            ["jsonrpc": "2.0", "method": "notifications/initialized"],
            ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "browser_navigate", "arguments": ["url": "localhost:5173", "project_folder": "/legacy"]]],
        ]
        for message in messages { input.fileHandleForWriting.write(try! JSONSerialization.data(withJSONObject: message) + Data("\n".utf8)) }
        try! input.fileHandleForWriting.close()
        let out = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let received = standIn.requests().first ?? [:]
        let lines = out.split(separator: "\n").map(String.init)
        check(lines.count == 2, "two answers for two requests (the notification gets none)", out)
        check(received["tool"] as? String == "browser_navigate"
              && (received["arguments"] as? [String: Any])?["url"] as? String == "localhost:5173",
              "found through its parent process, the call reached the app", "\(received)")
        check(lines.last?.contains("Garden") == true, "the app's reply came back as the tool result", out)
        check(received["cwd"] == nil && received["pids"] == nil, "the request carries no client-supplied folder or ancestry")
        check((received["arguments"] as? [String: Any])?["project_folder"] as? String == "/legacy", "a legacy folder is forwarded only as an argument for mismatch validation")
        let unreachable = BrowserAgentTools.request(socket: standIn.path + ".missing", payload: [:], timeout: 1)
        check(unreachable.isError && unreachable.text.contains("not reachable"), "a closed app is reported, not hung on")
    }
}

extension EditorHostTests {
    func testBrowserAgentProtocolAndSocket() throws {
        let sockets = try IsolatedSocketFolder("browser")
        defer { sockets.restore() }
        guard sockets.isInUse else {
            XCTFail("The browser socket fixture is not isolated")
            return
        }
        let checks = BrowserAgentToolChecks()
        checks.protocolAnswers()
        checks.toolList()
        checks.tabAndWindowPicking()
        checks.callerFolderRouting()
        checks.registrationAndPolicy()
        checks.toolCalls()
        checks.serverFindsItsApp()
    }
}
