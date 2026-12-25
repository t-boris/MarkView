
/// The folder words that point at one physiological system, and how much a match is worth.
struct OrganismSystemVocabulary: Sendable {
    let system: OrganismPhysiologicalSystem
    let points: Double
    let words: Set<String>
    var suffixes: [String] = []
    var prefixes: [String] = []

    func matches(_ token: String) -> Bool {
        words.contains(token)
            || suffixes.contains { token.hasSuffix($0) }
            || prefixes.contains { token.hasPrefix($0) }
    }

    /// Folders whose content is one kind of thing: a client of an outside system per module.
    private static let adapterFolders: Set<String> = [
        "connector", "connectors", "adapter", "adapters", "integration", "integrations", "provider", "providers",
    ]

    /// Whether a module lies in a folder of adapters and its own name does not say that it is something else
    /// ("connectors/telegram" is an adapter, "connectors/auth" and "connectors/store" are read like any other module).
    static func isAdapterByPlace(_ modulePath: String) -> Bool {
        let segments = modulePath.split(separator: "/").map(String.init)
        guard let kind = segments.dropLast().lastIndex(where: { adapterFolders.contains($0.lowercased()) }) else { return false }
        let ownWords = segments[(kind + 1)...].flatMap(OrganismTextScan.pathTokens)
        return !ownWords.contains { word in all.contains { $0.system != .respiratory && $0.matches(word) } }
    }

    static let all: [OrganismSystemVocabulary] = [
        sensory, nervous, circulatory, digestive, skeletal, muscular, immune, connective, respiratory,
    ]

    private static let sensory = OrganismSystemVocabulary(system: .sensory, points: 4.5, words: [
        "views", "view", "ui", "components", "component", "pages", "page", "screens", "screen",
        "frontend", "web", "editor", "templates", "widgets", "dialogs", "panels", "hud",
        "appearance", "themes", "theme", "css", "styles", "httpapi", "api", "rest", "routes",
        "router", "handlers", "handler", "controllers", "controller", "endpoints", "endpoint",
        "graphql", "cli", "cmd", "entrypoints", "public", "resources",
    ], suffixes: ["api", "handler", "handlers", "views"])

    private static let nervous = OrganismSystemVocabulary(system: .nervous, points: 4.2, words: [
        "models", "model", "domain", "engine", "engines", "service", "services", "coordinator",
        "coordinators", "workspace", "workflow", "workflows", "planner", "analyzer", "analyzers",
        "scheduler", "brain", "logic", "rules", "policy", "billing", "payment", "payments",
        "orders", "order", "session", "state", "cockpit", "lifecycle", "research",
        "insight", "book", "discussion", "prototype", "qa", "uistudio", "architecture", "app",
        "strategy", "risk", "usecases", "usecase", "features", "feature",
    ], suffixes: ["service", "engine", "coordinator"])

    /// Modules whose purpose is to carry messages: bridges, buses, RPC plumbing. A module that only calls
    /// through one of them is not transport.
    private static let circulatory = OrganismSystemVocabulary(system: .circulatory, points: 5.0, words: [
        "bridge", "bridges", "rpc", "grpc", "grpcclient", "transport", "transports",
        "network", "net", "http", "gateway", "proxy", "relay", "remote",
        "socket", "sockets", "ws", "websocket", "bus", "events", "eventbus", "eventing", "queue",
        "queues", "pubsub", "stream", "streaming", "ipc", "mcp", "sync", "messenger", "messaging",
        "nats", "natsutil", "kafka", "amqp", "mq", "subjects", "topics", "dispatcher", "agenttools",
    ], suffixes: ["grpc", "bridge", "gateway", "proxy", "relay", "bus"])

    private static let digestive = OrganismSystemVocabulary(system: .digestive, points: 5.2, words: [
        "db", "database", "databases", "sql", "sqlite", "postgres", "pg", "mysql", "mongo",
        "redis", "storage", "store", "stores", "repo", "repository", "repositories", "persistence",
        "persist", "dao", "dal", "cache", "caches", "migrations", "migration",
        "index", "indexer", "data", "catalog", "ledger", "archive",
    ], suffixes: ["store", "storage", "repo", "cache", "db"])

    private static let skeletal = OrganismSystemVocabulary(system: .skeletal, points: 4.8, words: [
        "core", "shared", "common", "base", "foundation", "errors", "utils", "util", "helpers", "helper",
        "lib", "sdk", "kit", "config", "support", "kernel", "infra", "infrastructure", "markviewcore",
        "logging", "log", "platform", "testutil",
    ], suffixes: ["core", "util", "utils"])

    private static let muscular = OrganismSystemVocabulary(system: .muscular, points: 5.2, words: [
        "worker", "workers", "job", "jobs", "runner", "runners", "exec", "executor", "subprocess",
        "pty", "terminal", "terminals", "git", "deploy", "deployment", "deployments", "export",
        "exporter", "exporters", "render", "renderer", "audio", "dictation", "browser", "automation",
        "filetransfer", "ops", "projectops", "actions", "runtime", "daemon", "watchdog",
        "commands", "tasks", "build", "compiler", "generator",
    ], suffixes: ["runner", "worker", "executor"])

    /// Security: who may do what, and how secrets are kept.
    private static let immune = OrganismSystemVocabulary(system: .immune, points: 5.6, words: [
        "auth", "authn", "authz", "security", "secure", "crypto", "cryptography", "secrets", "secret",
        "guard", "guards", "acl", "rbac", "permissions", "permission", "oauth", "jwt", "sso", "identity",
        "keychain", "signing", "tls", "x509", "firewall", "sanitizer", "vault", "passwords",
        "credentials", "login", "runtimeguard",
    ], suffixes: ["auth", "guard"])

    /// Types and contracts: what other modules agree on, with little behaviour of its own.
    private static let connective = OrganismSystemVocabulary(system: .connective, points: 5.4, words: [
        "types", "type", "typings", "proto", "protos", "protobuf", "pb", "gen", "generated", "schema", "schemas",
        "contracts", "contract", "protocols", "interfaces", "dto", "dtos", "idl", "primitives", "constants",
        "enums", "definitions", "messages",
    ], suffixes: ["types", "schemas", "pb"])

    /// Adapters and external I/O: clients of systems that live outside the repository.
    private static let respiratory = OrganismSystemVocabulary(system: .respiratory, points: 5.2, words: [
        "adapter", "adapters", "connector", "connectors", "integration", "integrations", "external",
        "vendor", "vendors", "client", "clients", "provider", "providers", "webhook", "webhooks",
        "stripe", "mailer", "email", "smtp", "notify", "notifier", "notifications", "llm", "openai",
        "anthropic", "github", "slack", "s3", "aws", "gcp", "twilio", "thirdparty",
    ], suffixes: ["adapter", "adapters", "client"], prefixes: ["stripe"])
}

extension OrganismTextScan {
    /// The lowercased words of a path, split at separators and camel-case humps.
    static func pathTokens(_ path: String) -> [String] {
        var tokens: [String] = [], current = "", prevWasLower = false
        func closeToken() {
            if !current.isEmpty { tokens.append(current.lowercased()) }
            current = ""
        }
        for ch in path {
            if "/_-. ".contains(ch) {
                closeToken()
                prevWasLower = false
            } else if ch.isUppercase && prevWasLower {
                closeToken()
                current = String(ch)
                prevWasLower = false
            } else {
                current.append(ch)
                prevWasLower = ch.isLowercase
            }
        }
        closeToken()
        return tokens
    }
}
