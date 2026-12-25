
/// Names what an organ does: the first role of its system whose condition holds.
enum OrganismOrganRoles {
    static func role(system: OrganismPhysiologicalSystem, hints: OrganismCodeHints, files: [OrganismFile], names: [String]) -> String {
        let webLanguages: Set<String> = ["html", "css", "javascript", "typescript"]
        let context = Context(
            words: Set(names.flatMap(OrganismTextScan.identifierTokens)),
            hints: hints,
            hasWebCode: files.contains { webLanguages.contains($0.language) }
        )
        // Every system has a table below; the system's own name stands in should one be added without it.
        guard let table = tables[system] else { return system.rawValue }
        let role = table.roles.first { $0.applies(context) }?.name ?? table.fallback
        return system == .respiratory ? ([role] + adapterTraits(hints)).joined(separator: " · ") : role
    }

    /// What an adapter does besides talking to its outside system.
    private static func adapterTraits(_ hints: OrganismCodeHints) -> [String] {
        [hints.sqlDatabase > 0 ? "stores data" : nil, hints.securityFiles > 0 ? "handles sign-in or keys" : nil].compactMap { $0 }
    }

    private struct Context {
        let words: Set<String>
        let hints: OrganismCodeHints
        let hasWebCode: Bool

        func mentions(_ words: String...) -> Bool {
            words.contains(where: self.words.contains)
        }
    }

    private struct Role: Sendable {
        let name: String
        let applies: @Sendable (Context) -> Bool
    }

    private struct Table: Sendable {
        let roles: [Role]
        let fallback: String
    }

    private static let tables: [OrganismPhysiologicalSystem: Table] = [
        .sensory: sensory, .nervous: nervous, .circulatory: circulatory, .digestive: digestive,
        .skeletal: skeletal, .muscular: muscular, .immune: immune, .connective: connective,
        .respiratory: respiratory,
    ]

    private static let sensory = Table(roles: [
        Role(name: "API Entry Layer") { $0.hints.httpServer > 0 || $0.mentions("api", "route", "handler") },
        Role(name: "Web Editor UI") { $0.hasWebCode && $0.mentions("editor", "resources") },
        Role(name: "Native UI Layer") { $0.hints.swiftUIOrAppKit > 0 || $0.mentions("view", "ui") },
        Role(name: "CLI Interface") { $0.hints.cliArgs > 0 || $0.mentions("cmd", "cli") },
    ], fallback: "Interface Layer")

    private static let nervous = Table(roles: [
        Role(name: "App Coordinator") { $0.mentions("workspace", "coordinator", "app") },
        Role(name: "Analysis & Logic Engine") { $0.mentions("analyzer", "engine", "planner") },
    ], fallback: "Domain Core")

    private static let circulatory = Table(roles: [
        Role(name: "Web / Native Bridge") { $0.hints.webBridgeNative > 0 || $0.mentions("bridge") },
        Role(name: "gRPC Service Hub") { $0.hints.grpcClient > 0 || $0.hints.grpcServer > 0 || $0.mentions("grpc", "proto") },
        Role(name: "MCP & Agent Channel") { $0.hints.mcpOrJsonRpc > 0 || $0.mentions("mcp", "agenttools") },
        Role(name: "Message Bus Plumbing") { $0.hints.busFiles > 0 || $0.mentions("queue", "bus", "subject", "event") },
        Role(name: "IPC Channel") { $0.mentions("socket", "ipc") },
    ], fallback: "Network & RPC Hub")

    private static let digestive = Table(roles: [
        Role(name: "SQL & Database Layer") { $0.hints.sqlDatabase > 0 || $0.mentions("sql", "db", "database") },
        Role(name: "Cache & Index Store") { $0.mentions("cache", "redis") },
    ], fallback: "Persistence & Storage")

    private static let skeletal = Table(roles: [
        Role(name: "Shared Contracts & Types") { $0.mentions("type", "contract", "protocol") },
        Role(name: "Shared Utilities") { $0.mentions("util", "helper") },
    ], fallback: "Core Foundation")

    private static let muscular = Table(roles: [
        Role(name: "Process & Git Runner") { $0.hints.subprocessOrPTY > 0 || $0.mentions("terminal", "git", "runner") },
        Role(name: "External Integration") { $0.mentions("adapter", "stripe", "external", "connector") },
        Role(name: "Background Worker") { $0.mentions("deploy", "worker", "job") },
    ], fallback: "Runtime Executor")

    private static let immune = Table(roles: [
        Role(name: "Authentication & Access") { $0.mentions("auth", "login", "identity") },
        Role(name: "Secrets & Crypto") { $0.mentions("crypto", "secret", "vault", "keychain") },
    ], fallback: "Security Guard")

    private static let connective = Table(roles: [
        Role(name: "Generated Protocol Types") { $0.hints.share($0.hints.generatedFiles) >= 0.5 },
        Role(name: "Schemas") { $0.mentions("schema") },
    ], fallback: "Shared Types & Contracts")

    private static let respiratory = Table(roles: [
        Role(name: "External API Client") { $0.hints.share($0.hints.httpClientFiles) >= 0.25 },
    ], fallback: "External Integration")
}
