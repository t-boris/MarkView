import Foundation

/// The app side of `DeploymentAgentTools`, for the Deployments of one window.
@MainActor
enum DeploymentToolRunner {
    static let outputLimit = 40_000

    static func run(_ tool: String, _ args: [String: Any], store: DeploymentStore) async -> BrowserAgentTools.Reply {
        guard store.root != nil else { return .error("This window has no project folder open.") }
        do {
            return try await perform(tool, args, store: store)
        } catch let invalid as ProjectAgentTools.Invalid {
            return .error(invalid.message)
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private static func perform(_ tool: String, _ args: [String: Any], store: DeploymentStore) async throws -> BrowserAgentTools.Reply {
        switch tool {
        case "markview_deployments":
            return .init(text: clip(store.report() + suggestionsNote(store)))
        case "markview_deployments_propose":
            return try propose(args, store: store)
        case "markview_deployments_status":
            let id = try environmentID(args, store: store)
            await store.refresh(id)
            return .init(text: clip(store.report(for: id)))
        case "markview_deployments_run":
            return try await runCommand(args, store: store)
        case "markview_deployments_logs":
            return try await logs(args, store: store)
        case "markview_deployments_db":
            return try await database(args, store: store)
        default:
            return .error("Unknown tool \(tool).")
        }
    }

    private static func runCommand(_ args: [String: Any], store: DeploymentStore) async throws -> BrowserAgentTools.Reply {
        let id = try environmentID(args, store: store)
        let command = try ProjectAgentTools.text(args, "command", required: true)
        let purpose = try ProjectAgentTools.text(args, "purpose")
        let outcome = await store.run(command, on: id, origin: "The assistant", purpose: purpose)
        return .init(text: clip(outcome.summary))
    }

    private static func logs(_ args: [String: Any], store: DeploymentStore) async throws -> BrowserAgentTools.Reply {
        let id = try environmentID(args, store: store)
        let sourceID = try ProjectAgentTools.text(args, "source", required: true)
        guard let source = store.logSources(id).first(where: { $0.id == sourceID }) else {
            let known = store.logSources(id).map(\.id).joined(separator: ", ")
            throw ProjectAgentTools.Invalid(message: "No log source \"\(sourceID)\" on \(id)." + (known.isEmpty ? " It has none; use markview_deployments_run with a read-only command." : " Log sources: \(known)"))
        }
        let outcome = await store.run(source.command, on: id, origin: "The assistant", purpose: "Show the log \"\(source.title)\"")
        var text = outcome.summary
        if case .ran = outcome, let lines = args["lines"] as? Int, lines > 0 {
            let all = text.split(separator: "\n", omittingEmptySubsequences: false)
            text = all.suffix(lines + 1).joined(separator: "\n")
        }
        return .init(text: clip(text))
    }

    private static func database(_ args: [String: Any], store: DeploymentStore) async throws -> BrowserAgentTools.Reply {
        let id = try environmentID(args, store: store)
        let wanted = try ProjectAgentTools.text(args, "database")
        let targets = store.environment(id)?.databases ?? []
        guard !targets.isEmpty else {
            return .error("No database is connected to \(id). The person connects one in the Deployments tab (Database): from a .env file or by pasting a connection string into the Keychain.")
        }
        guard let target = wanted.isEmpty ? (targets.count == 1 ? targets[0] : nil) : targets.first(where: { $0.id == wanted }) else {
            return .error("Say which database: " + targets.map(\.id).joined(separator: ", "))
        }
        switch try ProjectAgentTools.text(args, "action", required: true) {
        case "overview":
            return await databaseOverview(env: id, target: target.id, store: store)
        case "table":
            return try await databaseTable(args, env: id, target: target.id, store: store)
        case "query":
            let sql = try ProjectAgentTools.text(args, "sql", required: true)
            let purpose = try ProjectAgentTools.text(args, "purpose")
            let outcome = await store.runQuery(sql, env: id, target: target.id, origin: "The assistant", purpose: purpose)
            return .init(text: clip(outcome.summary))
        default:
            return .error("action must be overview, table or query.")
        }
    }

    private static func databaseOverview(env: String, target: String, store: DeploymentStore) async -> BrowserAgentTools.Reply {
        await store.loadOverview(env: env, target: target)
        let state = store.databaseState(env, target)
        guard let o = state.overview else { return .error(state.error ?? "Could not look at the database.") }
        var lines = ["\(o.database) — \(o.version), \(databaseBytes(o.bytes)), \(o.tables.count) tables/views, \(o.connections) of \(o.maxConnections) connections, user \(o.user)"]
        if !o.extensions.isEmpty { lines.append("extensions: " + o.extensions.joined(separator: ", ")) }
        lines.append("(rows are estimates from the statistics; sizes include indexes)")
        for t in o.tables.prefix(80) { lines.append("\(t.id) [\(t.kindTitle)] ~\(t.rows) rows, \(databaseBytes(t.bytes))") }
        if o.tables.count > 80 { lines.append("… \(o.tables.count - 80) more") }
        return .init(text: clip(lines.joined(separator: "\n")))
    }

    private static func databaseTable(_ args: [String: Any], env: String, target: String, store: DeploymentStore) async throws -> BrowserAgentTools.Reply {
        let name = try ProjectAgentTools.text(args, "table", required: true)
        let schema = try ProjectAgentTools.text(args, "schema")
        let table = DatabaseTable(schema: schema.isEmpty ? "public" : schema, name: name, kind: "r", rows: 0, bytes: 0, indexBytes: 0)
        await store.loadTable(env: env, target: target, table: table)
        let state = store.databaseState(env, target)
        guard let detail = state.details[table.id], !detail.columns.isEmpty else { return .error(state.error ?? "No table \(table.id).") }
        var lines = ["\(table.id)", "columns:"]
        for c in detail.columns { lines.append("  \(c.name) \(c.type)\(c.notNull ? " not null" : "")\(c.defaultValue.isEmpty ? "" : " default \(c.defaultValue)")") }
        if !detail.indexes.isEmpty { lines += ["indexes:"] + detail.indexes.map { "  " + $0 } }
        if !detail.constraints.isEmpty { lines += ["constraints:"] + detail.constraints.map { "  " + $0 } }
        if let sample = state.samples[table.id] { lines += ["first rows:", sample.text(maxRows: 10)] }
        return .init(text: clip(lines.joined(separator: "\n")))
    }

    private static func clip(_ text: String) -> String {
        text.count <= outputLimit ? text : String(text.suffix(outputLimit)) + "\n… (the start was cut)"
    }

    private static func suggestionsNote(_ store: DeploymentStore) -> String {
        store.suggestions.isEmpty ? "" : "\n\nProposed, waiting for the person: " + store.suggestions.map(\.name).joined(separator: ", ")
    }

    private static func environmentID(_ args: [String: Any], store: DeploymentStore) throws -> String {
        let id = try ProjectAgentTools.text(args, "environment", required: true)
        guard store.environment(id) != nil else {
            let known = store.environments.map(\.id).joined(separator: ", ")
            throw ProjectAgentTools.Invalid(message: "No environment \"\(id)\"." + (known.isEmpty ? " None is set up yet: propose one with markview_deployments_propose." : " Environments: \(known)"))
        }
        return id
    }

    private static func objects(_ args: [String: Any], _ key: String) -> [[String: String]] {
        (args[key] as? [[String: Any]] ?? []).prefix(30).map { $0.compactMapValues { $0 as? String } }
    }

    private static func propose(_ args: [String: Any], store: DeploymentStore) throws -> BrowserAgentTools.Reply {
        let name = try ProjectAgentTools.text(args, "name", required: true)
        guard let kind = DeploymentEnvironment.Kind(rawValue: try ProjectAgentTools.text(args, "kind", required: true)) else {
            throw ProjectAgentTools.Invalid(message: "kind must be ssh, local or cloud.")
        }
        var s = DeploymentSuggestion(id: DeploymentEnvironment.slug(name), name: name, kind: kind)
        s.host = try ProjectAgentTools.text(args, "host")
        s.user = try ProjectAgentTools.text(args, "user")
        s.port = args["port"] as? Int ?? 22
        s.identityFile = try ProjectAgentTools.text(args, "identity_file")
        s.provider = try ProjectAgentTools.text(args, "provider")
        s.evidence = try ProjectAgentTools.list(args, "evidence")
        let notes = try ProjectAgentTools.text(args, "notes")
        if !notes.isEmpty { s.missing = [notes] }
        s.confidence = 75
        s.checks = objects(args, "checks").enumerated().compactMap { index, o in
            guard let kind = DeploymentCheck.Kind(rawValue: o["kind"] ?? ""), let target = o["target"], !target.isEmpty else { return nil }
            return DeploymentCheck(id: "check-\(index + 1)", title: o["title"] ?? "", kind: kind, target: target, expect: o["expect"] ?? "")
        }
        s.logSources = objects(args, "log_sources").enumerated().compactMap { index, o in
            guard let command = o["command"], !command.isEmpty else { return nil }
            return LogSource(id: "log-\(index + 1)", title: o["title"] ?? "Log \(index + 1)", command: command)
        }
        s.cloudCommands = objects(args, "cloud_commands").enumerated().compactMap { index, o in
            guard let command = o["command"], !command.isEmpty else { return nil }
            return CloudCommand(id: "cmd-\(index + 1)", title: o["title"] ?? "Command \(index + 1)", command: command)
        }
        if let problem = secretLooking(in: [s.host, s.user, s.identityFile, s.provider, notes] + s.evidence + s.checks.map(\.target) + s.logSources.map(\.command) + s.cloudCommands.map(\.command)) {
            throw ProjectAgentTools.Invalid(message: "Not saved: \(problem) Never put secrets into a proposal.")
        }
        store.propose(s)
        return .init(text: "Proposed \"\(name)\". It is in the Deployments tab under \"Found in the project\"; the person adds it, and fills in what is missing (\(notes.isEmpty ? "nothing noted" : notes)). You can look at it with markview_deployments_status once it is added.")
    }

    /// A password or key pasted by mistake.
    static func secretLooking(in values: [String]) -> String? {
        let patterns = [#"-----BEGIN [A-Z ]*PRIVATE KEY-----"#, #"(?i)\b(password|passwd|secret|token|api[_-]?key)\s*[=:]\s*\S{6,}"#, #"\bAKIA[0-9A-Z]{16}\b"#, #"\bgh[pousr]_[A-Za-z0-9]{30,}\b"#, #"\bsk-[A-Za-z0-9]{20,}\b"#]
        for value in values {
            for pattern in patterns where value.range(of: pattern, options: .regularExpression) != nil { return "a value looks like a secret." }
        }
        return nil
    }
}
