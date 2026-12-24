import Foundation

/// One kind of boundary exchange and the words in source code that show it.
struct OrganismExternalRule: Sendable {
    let id: String
    let direction: OrganismExchangeDirection
    let peerName: String
    let peerKind: OrganismExternalPeerKind
    let transport: OrganismTransportProtocol
    let dataFormat: String
    let summary: String
    let patterns: [String]
    var exclude: [String] = []
}

/// The boundary exchanges looked for, in the order the organism lists them.
struct OrganismExternalRuleSet {
    let hasDesktop: Bool
    let hasBridge: Bool
    let hasPostgres: Bool

    var rules: [OrganismExternalRule] {
        [userInterface] + Self.networkRules + Self.integrationRules
            + [database] + Self.localRules + [browser]
    }

    private var userInterface: OrganismExternalRule {
        OrganismExternalRule(id: "ext:user-ui", direction: .bidirectional, peerName: "User & Desktop UI", peerKind: .user, transport: hasBridge ? .bridge : .inProcess, dataFormat: hasBridge ? "SwiftUI Events / WKWebView JSON" : "Native UI Events & Rendered Views", summary: "User gestures enter native views and rendered workspace state flows back to the screen.", patterns: ["WindowGroup", "NSApplication", "NSWindow", "var body: some View", "BrowserWindow", "QApplication", "UIWindow"])
    }

    private var database: OrganismExternalRule {
        OrganismExternalRule(id: "ext:database", direction: .bidirectional, peerName: hasPostgres ? "PostgreSQL / SQL Database" : "SQLite / Database", peerKind: .database, transport: .storage, dataFormat: "SQL Rows & Transactions", summary: "Reads and writes persistent relational records via SQL queries and transactions.", patterns: ["sqlite3_", "SQLiteSchema", "SemanticDatabase", "database/sql", "pgx", "lib/pq", "gorm", "sqlx", "psycopg", "sqlalchemy", "prisma", "GRDB", "CREATE TABLE", "INSERT INTO"])
    }

    /// A desktop app drives browsers; anything else is driven by them.
    private var browser: OrganismExternalRule {
        if hasDesktop {
            return OrganismExternalRule(id: "ext:browser-automation", direction: .bidirectional, peerName: "Embedded / Live Browser", peerKind: .browser, transport: .bridge, dataFormat: "DOM Snapshots & Browser Actions", summary: "Controls live embedded browser tabs and receives DOM snapshots and console output.", patterns: ["browser_navigate", "browser_snapshot", "WKNavigationDelegate", "playwright", "puppeteer"])
        }
        return OrganismExternalRule(id: "ext:browser-user", direction: .bidirectional, peerName: "Browser Users", peerKind: .browser, transport: .httpRpc, dataFormat: "DOM Events & HTML / CSS Render", summary: "Browser users trigger interactive DOM events and receive rendered HTML/CSS views.", patterns: ["ReactDOM", "createRoot(", "createApp(", "document.getElementById", "window.addEventListener"])
    }

    private static let networkRules: [OrganismExternalRule] = [
        OrganismExternalRule(id: "ext:http-clients", direction: .bidirectional, peerName: "HTTP / REST Clients", peerKind: .networkClient, transport: .httpRpc, dataFormat: "JSON over HTTP / REST", summary: "External clients send inbound HTTP/REST requests and receive JSON responses.", patterns: ["http.HandleFunc", "http.Handle(", "http.ListenAndServe", "http.ResponseWriter", "gin.Default", "gin.New", "gin.Context", "echo.New", "chi.NewRouter", "mux.NewRouter", "FastAPI(", "@app.route", "@router.get", "@router.post", "express()", "app.listen(", "http.createServer", "axum::Router", "NWListener"]),
        OrganismExternalRule(id: "ext:grpc-clients", direction: .bidirectional, peerName: "gRPC Clients", peerKind: .networkClient, transport: .grpc, dataFormat: "Protobuf over gRPC", summary: "Inbound gRPC clients invoke strongly typed Protobuf RPC endpoints.", patterns: ["grpc.NewServer", "tonic::transport::Server", "add_servicer_to_server"]),
        OrganismExternalRule(id: "ext:grpc-services", direction: .outbound, peerName: "External gRPC Services", peerKind: .externalApi, transport: .grpc, dataFormat: "Protobuf over gRPC", summary: "Sends binary Protobuf RPC requests to downstream gRPC services.", patterns: ["grpc.Dial", "grpc.NewClient", "google.golang.org/grpc", "grpc.insecure_channel", "grpc.secure_channel", "tonic::transport::Channel", "ManagedChannel", "ClientConn"], exclude: ["grpc.NewServer"]),
    ]

    private static let integrationRules: [OrganismExternalRule] = [
        OrganismExternalRule(id: "ext:cli-stdin", direction: .inbound, peerName: "CLI / Stdin", peerKind: .user, transport: .ipcQueue, dataFormat: "CLI Args & Stdin / Stdout", summary: "Accepts command-line arguments and standard input streams from operators or scripts.", patterns: ["CommandLine.arguments", "ArgumentParser", "os.Args", "flag.Parse", "cobra.Command", "argparse", "click.command", "clap::Parser", "process.argv"]),
        OrganismExternalRule(id: "ext:mcp-clients", direction: .bidirectional, peerName: "MCP Clients / Agents", peerKind: .mcp, transport: .ipcQueue, dataFormat: "JSON-RPC over Socket / stdio", summary: "Exchanges structured JSON-RPC tool calls and responses with external AI agents.", patterns: ["McpServer", "ModelContextProtocol", "PrivateSocket", "jsonrpc", "JSON-RPC", "markview_"]),
        OrganismExternalRule(id: "ext:github-api", direction: .outbound, peerName: "GitHub API", peerKind: .externalApi, transport: .httpRpc, dataFormat: "JSON over HTTPS", summary: "Publishes pull requests, issues, and repository queries to GitHub over HTTPS.", patterns: ["api.github.com", "GitHubPublisher", "Octokit"]),
        OrganismExternalRule(id: "ext:ai-assistants", direction: .bidirectional, peerName: "AI Assistants (CLI / ACP)", peerKind: .externalApi, transport: .ipcQueue, dataFormat: "Streaming JSON / ACP Prompts", summary: "Sends code and document prompts to AI assistants and streams completions back.", patterns: ["AIOperation", "AssistantProvider", "anthropic.com", "api.openai.com", "generativelanguage.googleapis.com", "CLICompletion"]),
        OrganismExternalRule(id: "ext:http-apis", direction: .outbound, peerName: "External HTTP / Cloud APIs", peerKind: .externalApi, transport: .httpRpc, dataFormat: "JSON over HTTPS", summary: "Sends outbound HTTPS JSON requests to external third-party and cloud APIs.", patterns: ["URLSession", "http.Client", "http.Post(", "http.Get(", "http.NewRequest", "fetch(", "axios.", "requests.get", "requests.post", "httpx.", "reqwest::"], exclude: ["127.0.0.1", "localhost", "api.github.com"]),
        OrganismExternalRule(id: "ext:os-subprocess", direction: .outbound, peerName: "OS Subprocess & Terminal", peerKind: .subprocess, transport: .ipcQueue, dataFormat: "POSIX Subprocess / PTY Stream", summary: "Spawns OS child processes, Git/build tools, and interactive PTY shell streams.", patterns: ["Subprocess.run", "Subprocess.start", "SubprocessSpec", "forkpty", "posix_spawn", "exec.Command", "subprocess.run", "subprocess.Popen", "child_process", "Command::new"]),
    ]

    private static let localRules: [OrganismExternalRule] = [
        OrganismExternalRule(id: "ext:filesystem", direction: .bidirectional, peerName: "Local Filesystem & Git", peerKind: .filesystem, transport: .storage, dataFormat: "UTF-8 Files & FSEvents", summary: "Watches local workspace files and reads/writes atomic UTF-8 documents and state.", patterns: ["FSEventStream", "AtomicFile", "SchemaVersionedStore", "os.ReadFile", "os.WriteFile", "fs.readFile", "fs.writeFile"]),
        OrganismExternalRule(id: "ext:message-queue", direction: .bidirectional, peerName: "Message Queue / Broker", peerKind: .queue, transport: .ipcQueue, dataFormat: "Async Event Messages", summary: "Publishes and consumes asynchronous event payloads via a message broker or queue.", patterns: ["kafka", "sarama", "nats.", "amqp", "rabbitmq", "go-redis", "redis.NewClient", "bullmq", "celery"]),
        OrganismExternalRule(id: "ext:exports", direction: .outbound, peerName: "Rendered UI & Exports", peerKind: .filesystem, transport: .storage, dataFormat: "HTML / Canvas / PDF Output", summary: "Exports rendered documents, canvases, and PDF artifacts outward.", patterns: ["PDFDocument", "createPDF", "WKPDFConfiguration", "NSPrintOperation", "CGPDFContext"]),
    ]
}
