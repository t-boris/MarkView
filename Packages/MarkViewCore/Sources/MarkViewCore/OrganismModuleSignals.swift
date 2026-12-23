import Foundation

/// The protocol and code signals of every file and module, scanned once per enrichment.
struct OrganismModuleSignals {
    private(set) var fileProtocols: [String: [OrganismTransportProtocol: Int]] = [:]
    private(set) var moduleProtocols: [String: [OrganismTransportProtocol: Int]] = [:]
    private(set) var codeHints: [String: OrganismCodeHints] = [:]

    init(files: [OrganismFile], texts: [String: String]) {
        for file in files {
            let text = texts[file.filePath] ?? ""
            let hits = Self.protocolSignals(in: text, filePath: file.filePath)
            fileProtocols[file.filePath] = hits
            var moduleHits = moduleProtocols[file.moduleId] ?? [:]
            for (proto, count) in hits { moduleHits[proto, default: 0] += count }
            moduleProtocols[file.moduleId] = moduleHits

            var hints = codeHints[file.moduleId] ?? OrganismCodeHints()
            hints.absorb(text: text, filePath: file.filePath, language: file.language)
            codeHints[file.moduleId] = hints
        }
    }

    /// Words that betray one transport, and how much each of them weighs.
    private struct ProtocolVocabulary: Sendable {
        let transport: OrganismTransportProtocol
        let weight: Int
        let tokens: [String]
    }

    private static let vocabularies: [ProtocolVocabulary] = [
        ProtocolVocabulary(transport: .grpc, weight: 3, tokens: ["google.golang.org/grpc", "grpc.Dial", "grpc.NewServer", "grpc.NewClient", "grpc.ClientConn", "tonic::", "grpcio", "proto3", "protobuf", "ManagedChannel"]),
        ProtocolVocabulary(transport: .bridge, weight: 3, tokens: ["WKWebView", "WKScriptMessageHandler", "TypedWebBridge", "WebViewBridge", "mvBridge", "window.webkit", "webkit.messageHandlers", "evaluateJavaScript", "callAsyncJavaScript", "JS.call", "postMessage(", "ipcRenderer", "ipcMain", "contextBridge", "WebHost"]),
        ProtocolVocabulary(transport: .httpRpc, weight: 2, tokens: ["net/http", "http.HandleFunc", "http.Handle(", "http.ListenAndServe", "http.Client", "http.Post(", "http.Get(", "http.NewRequest", "http.ResponseWriter", "URLSession", "URLRequest", "HTTPURLResponse", "fetch(", "axios.", "FastAPI", "Flask", "express()", "gin.Context", "echo.Context", "chi.NewRouter", "requests.get", "requests.post", "httpx.", "reqwest::", "https://", "GraphQL"]),
        ProtocolVocabulary(transport: .ipcQueue, weight: 2, tokens: ["Subprocess.", "SubprocessSpec", "forkpty", "posix_spawn", "exec.Command", "subprocess.run", "subprocess.Popen", "child_process", "Command::new", "PrivateSocket", "AF_UNIX", "NSXPCConnection", "URLSessionWebSocketTask", "WebSocket", "jsonrpc", "JSON-RPC", "McpServer"]),
        ProtocolVocabulary(transport: .messageBus, weight: 2, tokens: ["kafka", "sarama", "nats.", "jetstream", "amqp", "rabbitmq", "celery", "bullmq", "pubsub"]),
        ProtocolVocabulary(transport: .storage, weight: 2, tokens: ["sqlite3_", "SQLite", "SemanticDatabase", "GRDB", "CoreData", "SwiftData", "database/sql", "pgx", "lib/pq", "gorm", "sqlx", "psycopg", "sqlalchemy", "prisma", "typeorm", "sequelize", "mongoose", "redis.", "go-redis", "SchemaVersionedStore", "StoredJSON", "AtomicFile", "JSONLinesFile", "CREATE TABLE", "INSERT INTO", "SELECT ", "DELETE FROM"]),
    ]

    static func protocolSignals(in text: String, filePath: String) -> [OrganismTransportProtocol: Int] {
        var counts: [OrganismTransportProtocol: Int] = [:]
        let lowerPath = filePath.lowercased()
        if lowerPath.hasSuffix(".proto") { counts[.grpc, default: 0] += 4 }
        if lowerPath.hasSuffix(".sql") { counts[.storage, default: 0] += 4 }

        for vocabulary in vocabularies {
            let found = OrganismTextScan.count(in: text, of: vocabulary.tokens)
            if found > 0 { counts[vocabulary.transport, default: 0] += vocabulary.weight * found }
        }
        return counts
    }
}
