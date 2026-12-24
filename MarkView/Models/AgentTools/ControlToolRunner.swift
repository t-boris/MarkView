import AppKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The control tools use only the capabilities of their window, never its composition.
@MainActor
protocol AgentControlWindow: AnyObject {
    var hostWindow: NSWindow? { get }
    var projectFolder: URL? { get }
    var isBlank: Bool { get }
    var controlFeatures: FeatureStore { get }
    var controlTerminalSessions: [TerminalSession] { get }
    var controlTerminalRoot: URL? { get }
    var controlShownTerminalID: UUID? { get }
    func controlActivity(for session: TerminalSession) -> AgentActivity?
    func openControlTerminal(_ profile: TerminalProfile, resuming: Bool) -> TerminalSession?
    func showAIConsole()
    @discardableResult func openFolder(_ url: URL) -> Task<Bool, Never>
    func controlIntakeFinished(_ kind: IntakeKind, outcome: FeatureAssistant.IntakeOutcome)
    func controlStartImplementation(_ url: URL, done: DefinitionOfDone, in terminal: TerminalSession)
    func controlFixBug(_ url: URL, in terminal: TerminalSession)
}

/// The app side of `ControlAgentTools`: an outside agent runs this MarkView. It lists the windows, opens a project in
/// one, starts and prompts agents in the AI panel, and takes a feature through the Feature flow — each by calling what
/// the interface calls when a person clicks (`any AgentControlWindow`, `FeatureAssistant`, `TerminalSession`).
///
/// Windows are chosen by the `window` argument (`ControlAgentTools.pickWindow`). Nothing here blocks the main thread:
/// a step that takes minutes is a `Task` that outlives the socket request, and the request waits for it in short sleeps.
@MainActor
enum ControlToolRunner {
    typealias Invalid = ProjectAgentTools.Invalid
    typealias Reply = BrowserAgentTools.Reply

    /// Who asks: the processes above the MCP server (to keep an agent from prompting its own terminal) and the folder
    /// it works in (to pick its window when it does not say).
    struct Caller {
        var pids: [Int32]
        var folder: String
    }

    /// One window: its id, and the workspace that shows it.
    struct Target {
        let id: UUID
        let workspace: any AgentControlWindow
        var shortID: String { ControlAgentTools.shortID(id.uuidString) }
    }

    static func run(_ tool: String, _ args: [String: Any], caller: Caller) async -> Reply {
        do {
            if let reply = try await appTool(tool, args, caller: caller) { return reply }
            let target = try window(args, caller: caller)
            if let reply = try await agentTool(tool, target, args, caller: caller) { return reply }
            if let reply = try await flowTool(tool, target, args, caller: caller) { return reply }
            return .error("Unknown tool \(tool).")
        } catch let invalid as Invalid {
            return .error(invalid.message)
        } catch {
            return .error(error.localizedDescription)
        }
    }

    /// The tools that need no window; nil for any other.
    private static func appTool(_ tool: String, _ args: [String: Any], caller: Caller) async throws -> Reply? {
        switch tool {
        case "markview_control_guide": return .init(text: ControlAgentTools.guide(args["topic"] as? String))
        case "markview_windows": return .init(text: windowList())
        case "markview_recent_projects": return .init(text: recentProjects())
        case "markview_open_project": return try await openProject(args, caller: caller)
        default: return nil
        }
    }

    /// The window and its agent terminals.
    private static func agentTool(_ tool: String, _ target: Target, _ args: [String: Any], caller: Caller) async throws -> Reply? {
        switch tool {
        case "markview_focus_window": return focus(target)
        case "markview_agents": return agents(target)
        case "markview_agent_start": return try await agentStart(target, args)
        case "markview_agent_send": return try await agentSend(target, args, caller: caller)
        case "markview_agent_read": return try await agentRead(target, args)
        case "markview_agent_wait": return try await agentWait(target, args)
        case "markview_agent_key": return try agentKey(target, args, caller: caller)
        default: return nil
        }
    }

    /// The feature flow of the window.
    private static func flowTool(_ tool: String, _ target: Target, _ args: [String: Any], caller: Caller) async throws -> Reply? {
        switch tool {
        case "markview_flow_status": return try await flowStatus(target, args)
        case "markview_flow_new": return try await flowNew(target, args)
        case "markview_flow_answer": return try await flowAnswer(target, args)
        case "markview_flow_run": return try await flowRun(target, args)
        case "markview_flow_implement": return try await flowImplement(target, args, caller: caller)
        case "markview_flow_fix_bug": return try await flowFixBug(target, args, caller: caller)
        case "markview_flow_stop": return try flowStop(target, args)
        default: return nil
        }
    }

    // MARK: - Choosing a window

    private static func windowInfos(_ live: [(id: UUID, window: AgentToolWindow, workspace: any AgentControlWindow)])
        -> [(id: String, title: String, project: String?)] {
        live.map { (id: $0.id.uuidString, title: $0.workspace.hostWindow?.title ?? "", project: $0.workspace.projectFolder?.path) }
    }

    static func window(_ args: [String: Any], caller: Caller) throws -> Target {
        let live = AgentToolServer.liveWindows()
        let query = try ProjectAgentTools.text(args, "window")
        switch ControlAgentTools.pickWindow(query, among: windowInfos(live), callerFolder: caller.folder) {
        case .one(let index):
            return Target(id: live[index].id, workspace: live[index].workspace)
        case .none:
            // The prefix lets the MCP server ask the next running MarkView.
            var message = BrowserAgentTools.noWindowMatchPrefix
            message += query.isEmpty ? ": no window is open in this MarkView." : " “\(query)”."
            if !live.isEmpty { message += "\n" + windowLines(live) }
            throw Invalid(message: message)
        case .many(let indices):
            var message = query.isEmpty ? "Several windows are open" : "“\(query)” matches several windows"
            message += ": pass `window` (id, a part of the title, or the project folder).\n"
            message += windowLines(indices.map { live[$0] })
            throw Invalid(message: message)
        }
    }

    private static func windowLines(_ live: [(id: UUID, window: AgentToolWindow, workspace: any AgentControlWindow)]) -> String {
        live.map { entry -> String in
            let title = entry.workspace.hostWindow?.title ?? ""
            let project = entry.workspace.projectFolder?.path ?? "no project open"
            return "\(ControlAgentTools.shortID(entry.id.uuidString)) · \"\(title)\" · \(project)"
        }.joined(separator: "\n")
    }

    // MARK: - Windows and projects

    /// The frontmost visible window (panels do not count).
    private static var frontmost: NSWindow? {
        NSApp.orderedWindows.first { $0.isVisible && !$0.className.contains("Panel") }
    }

    private static func windowList() -> String {
        let live = AgentToolServer.liveWindows()
        let pid = ProcessInfo.processInfo.processIdentifier
        guard !live.isEmpty else { return "MarkView (process \(pid)) has no window open yet." }
        let order = NSApp.orderedWindows
        let sorted = live.sorted { position($0.workspace.hostWindow, in: order) < position($1.workspace.hostWindow, in: order) }
        var out = "MarkView (process \(pid)): \(live.count) window\(live.count == 1 ? "" : "s")\n"
        for entry in sorted {
            let workspace = entry.workspace
            let front = workspace.hostWindow.map { $0 === frontmost } ?? false
            let title = workspace.hostWindow?.title ?? ""
            let project = workspace.projectFolder?.path ?? "no project open"
            let marker = front ? " · in front" : ""
            out += "\n\(ControlAgentTools.shortID(entry.id.uuidString)) · \"\(title)\" · \(project)\(marker)\n"
            let described = workspace.controlTerminalSessions.map { "\($0.title) (\(state(of: $0, in: workspace)))" }
            out += "    agents: \(described.isEmpty ? "none" : described.joined(separator: ", "))\n"
            let running = runningSteps(workspace.controlFeatures.assistant)
            if !running.isEmpty { out += "    running: \(running.joined(separator: ", "))\n" }
        }
        return out
    }

    private static func position(_ window: NSWindow?, in order: [NSWindow]) -> Int {
        window.flatMap { window in order.firstIndex { $0 === window } } ?? Int.max
    }

    /// The AI steps in progress, each with what it is doing and for how long.
    static func runningSteps(_ assistant: FeatureAssistant) -> [String] {
        assistant.running.union(assistant.preparing).sorted().map { key in
            guard let action = assistant.actions[key] else { return key }
            return "\(key) (\(action.stage), \(Int(Date().timeIntervalSince(action.started))) s)"
        }
    }

    private static func recentProjects() -> String {
        let paths = Settings.standard.value(Setting.recentProjects)  // shared by all windows
        let open = Set(AgentToolServer.liveWindows().compactMap { $0.workspace.projectFolder?.path })
        let lines = paths.filter { FileManager.default.fileExists(atPath: $0) }.map { $0 + (open.contains($0) ? "  (open)" : "") }
        return lines.isEmpty ? "No recent projects." : lines.joined(separator: "\n")
    }

    private static func standardized(_ path: String) -> String {
        ((path as NSString).expandingTildeInPath as NSString).standardizingPath
    }

    private static func openProject(_ args: [String: Any], caller: Caller) async throws -> Reply {
        let path = try folderPath(args)
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let live = AgentToolServer.liveWindows()
        if let open = live.first(where: { $0.workspace.projectFolder.map { standardized($0.path) } == path }) {
            let target = Target(id: open.id, workspace: open.workspace)
            return .init(text: "\(path) is already open in window \(target.shortID). \(projectLine(target.workspace))")
        }
        if let reuse = try windowToReuse(args, caller: caller, for: path, among: live) {
            return try await openProject(url, path: path, in: reuse)
        }
        return try await openInNewWindow(url, path: path)
    }

    /// The `path` argument as the absolute path of an existing folder.
    private static func folderPath(_ args: [String: Any]) throws -> String {
        let path = standardized(try ProjectAgentTools.text(args, "path", required: true))
        guard path.hasPrefix("/"), path != "/" else { throw Invalid(message: "`path` must be the absolute path of a project folder.") }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else {
            throw Invalid(message: "\(path) is not a folder.")
        }
        return path
    }

    /// The window that takes the project: the one named (it must have nothing open), else one with nothing open; nil for a new one.
    private static func windowToReuse(_ args: [String: Any], caller: Caller, for path: String,
                                      among live: [(id: UUID, window: AgentToolWindow, workspace: any AgentControlWindow)]) throws -> Target? {
        if !(try ProjectAgentTools.text(args, "window")).isEmpty {
            let target = try window(args, caller: caller)
            guard target.workspace.isBlank else {
                throw Invalid(message: "Window \(target.shortID) has \(target.workspace.projectFolder?.path ?? "tabs") open and is not replaced. Leave `window` out to open \(path) in a new window.")
            }
            return target
        }
        if args["new_window"] as? Bool == true { return nil }
        return live.first { $0.workspace.isBlank }.map { Target(id: $0.id, workspace: $0.workspace) }
    }

    private static func openProject(_ url: URL, path: String, in reuse: Target) async throws -> Reply {
        reuse.workspace.openFolder(url)
        guard await waitUntil(20, { isOpen(reuse.workspace, path) }) else {
            throw Invalid(message: "Window \(reuse.shortID) did not finish opening \(path) in 20 s. Look at it with markview_windows.")
        }
        return .init(text: "Opened \(path) in window \(reuse.shortID). \(projectLine(reuse.workspace))\nNext: markview_agent_start { window: \"\(reuse.shortID)\" } or markview_flow_new.")
    }

    private static func openInNewWindow(_ url: URL, path: String) async throws -> Reply {
        guard AgentToolServer.openWindow(folder: url) else {
            throw Invalid(message: "MarkView cannot open another window yet (it has none to open it from, or it is quitting). Open one in MarkView and call again.")
        }
        var opened: Target?
        let appeared = await waitUntil(25) {
            opened = AgentToolServer.liveWindows().first { isOpen($0.workspace, path) }.map { Target(id: $0.id, workspace: $0.workspace) }
            return opened != nil
        }
        guard appeared, let opened else {
            throw Invalid(message: "The new window for \(path) did not open in 25 s. Look at markview_windows.")
        }
        return .init(text: "Opened \(path) in a new window \(opened.shortID). \(projectLine(opened.workspace))\nNext: markview_agent_start { window: \"\(opened.shortID)\" } or markview_flow_new.")
    }

    /// The folder is the window's project and its features are loaded.
    private static func isOpen(_ workspace: any AgentControlWindow, _ path: String) -> Bool {
        workspace.projectFolder.map { standardized($0.path) } == path && workspace.controlFeatures.root != nil
    }

    private static func projectLine(_ workspace: any AgentControlWindow) -> String {
        let store = workspace.controlFeatures
        return "Features: \(store.features.count), bugs: \(store.bugs.count)."
    }

    private static func focus(_ target: Target) -> Reply {
        guard let window = target.workspace.hostWindow else { return .error("That window is not on screen.") }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return .init(text: "Window \(target.shortID) is in front.")
    }

    // MARK: - Waiting

    /// Poll `condition` every 150 ms for at most `seconds`; whether it held.
    static func waitUntil(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return condition()
    }
}
