import SwiftUI
#if canImport(MarkViewCore)
#endif

// MARK: - Process Entry Point
//
// The structural indexer runs out-of-process (re-exec of this same binary with
// `--dde-index <folder>`) so heavy directory scanning never competes with the UI.
// This entry point intercepts that flag BEFORE any SwiftUI / NSApplication setup;
// for a normal launch it falls through to SwiftUI's synthesized `MarkViewApp.main()`.
@main
enum DDEAppEntry {
    static func main() {
        #if MARKVIEW_HOSTED_TEST_HOST
        MainActor.assumeIsolated { runHostedTestHost() }
        #else
        let args = CommandLine.arguments
        runRemoteEntryPoint(args)
        runAgentServer(args)
        runHeadlessCommand(args)
        MarkViewApp.main()
        #endif
    }

    #if MARKVIEW_HOSTED_TEST_HOST
    @MainActor private static func runHostedTestHost() {
        // The hosted fixture may run CLI entry points in a child process, without starting the app.
        runAgentServer(CommandLine.arguments)
        runProjectCall(CommandLine.arguments)
        // The dedicated test build never starts windows, sockets or user session restoration.
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.run()
    }
    #else
    private static func runRemoteEntryPoint(_ args: [String]) {
        if args.contains("--remote-workspace-mcp") { RemoteUnixRPC.runMCP(arguments: args) }
        if args.contains("--remote-workspace-guard") { RemoteUnixRPC.runGuard() }
    }

    private static func runHeadlessCommand(_ args: [String]) {
        runProjectCall(args)
        if let i = args.firstIndex(of: "--dde-index"), i + 1 < args.count {
            DDEIndexerRunner.run(folderPath: args[i + 1])  // never returns
        }
    }
    #endif

    /// The MCP servers the app's binary serves to an assistant. Returns only when none was asked for.
    private static func runAgentServer(_ args: [String]) {
        if args.contains("--mcp-browser") {
            BrowserAgentTools.runServer(arguments: args)  // never returns
        }
        if args.contains("--mcp-project") {
            BrowserAgentTools.runServer(arguments: args, profile: ProjectAgentTools.profile)  // never returns
        }
        if args.contains(AssistantCallTools.flag) {
            BrowserAgentTools.runServer(arguments: args, profile: AssistantToolRunner.callProfile)  // never returns
        }
        if args.contains("--mcp-control") {
            BrowserAgentTools.runServer(arguments: args, profile: ControlAgentTools.profile)  // never returns
        }
    }

    private static func runProjectCall(_ args: [String]) {
        if args.contains("--project-call") {
            ProjectAgentTools.runCall(arguments: args)  // never returns
        }
    }
}

/// Headless structural-index runner for the `--dde-index` child process.
/// Opens the workspace database, runs `StructuralIndexer.indexAll()`, and exits.
/// `dispatchMain()` keeps the process alive while the indexing task runs.
enum DDEIndexerRunner {
    private static func err(_ msg: String) {
        FileHandle.standardError.write(Data("[mvindexer] \(msg)\n".utf8))
    }

    static func run(folderPath: String) -> Never {
        let url = URL(fileURLWithPath: folderPath)
        err("start \(folderPath)")
        // task: the child process is this task: it ends the process with exit(), and nothing in a headless run can cancel it
        Task {
            do {
                let db = try await SemanticDatabase.open(workspacePath: url)
                // A file the app must leave alone (newer schema, failed migration) gives an in-memory index: nothing to write.
                guard db.dbPath != nil else { err("the index file is left untouched; nothing to index"); exit(1) }
                try await db.ensureProject(id: url.lastPathComponent, name: url.lastPathComponent, rootPath: url.path)
                let linked = LinkedFolders.load(project: url)
                if !linked.isEmpty { err("linked folders: " + linked.map(\.name).joined(separator: ", ")) }
                let indexer = StructuralIndexer(db: db, rootURL: url, linkedFolders: linked, progress: { msg in err(msg) })
                await indexer.indexAll()
                err("done")
                exit(0)
            } catch {
                err("error: \(error)")
                exit(1)
            }
        }
        dispatchMain()  // never returns; the indexing task above runs while the main queue idles
    }
}
