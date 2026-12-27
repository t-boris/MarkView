import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The application's test database (DEC-016). A server that reads its own PostgreSQL database gets a separate one beside it, on the
/// same local server: MarkView creates it, the project's own command builds its tables, and the assistant fills it once with test
/// accounts and the records the screens show. The project's database is never written to. The pure part is UIStudioDatabase.swift.
extension StudioSession {
    static var databaseHelperURL = Bundle.main.url(forResource: "markview-ui-studio-database", withExtension: "cjs", subdirectory: "Editor/js")

    // MARK: At the start of the server

    /// Builds the test database of the project's first database and returns the variables that point the server at it; empty when
    /// the server keeps the project's own database, which `databaseState` then says with the reason.
    func prepareTestDatabase(_ target: WebAppTarget, found: [StudioDatabaseConnection], overrides: [String: String]) async -> [String: String] {
        databaseConnections = found
        databaseState = nil
        guard let connection = found.first else { return [:] }
        let detail = stateDetail
        set(state, "Building the application's test database")
        defer { if stateDetail == "Building the application's test database" { set(state, detail) } }
        let outcome = await buildTestDatabase(connection, target: target, overrides: overrides)
        rebuildsDatabase = false
        databaseEnvironment = overrides
        switch outcome {
        case .built(let variables, let migrate, let seeded):
            databaseEnvironment.merge(variables) { _, test in test }
            databaseState = StudioDatabaseState(status: .test, source: connection.shown, testName: connection.testName, migrate: migrate, seeded: seeded)
            sessionLog.add(.notice, "The server uses the test database \(connection.testName), not \(connection.shown)."
                           + (seeded ? "" : " It has the application's tables and no data yet."))
            if seeded { await adoptDatabaseUsers() }
            return variables
        case .real(let reason, let migrate):
            databaseState = StudioDatabaseState(status: .real(reason), source: connection.shown, testName: connection.testName, migrate: migrate)
            sessionLog.add(.notice, problem: true, "The server uses the project's own database (\(connection.shown)): " + reason)
            return [:]
        }
    }

    private enum DatabaseBuild {
        case built([String: String], migrate: String, seeded: Bool)
        case real(String, migrate: String?)
    }

    private func buildTestDatabase(_ connection: StudioDatabaseConnection, target: WebAppTarget, overrides: [String: String]) async -> DatabaseBuild {
        guard connection.isLocal else {
            return .real("it is on \(connection.host), and Studio builds a test database only on a PostgreSQL server of this computer. "
                         + "Point the project's local env file at a local server to have its data simulated.", migrate: nil)
        }
        guard let migrate = await migrateCommand(target) else {
            return .real("MarkView found no command that builds its tables. Name it under Test database in the Environment panel.", migrate: nil)
        }
        var variables: [String: String] = [:]
        for name in connection.variables {
            guard let url = StudioDatabase.testURL(connection.url, name: connection.testName) else { continue }
            variables[name] = url
        }
        guard !variables.isEmpty else { return .real("its address could not be read.", migrate: migrate) }

        let mark = StudioDatabase.mark(seed: spec.database?.seed, migrate: migrate)
        let status = await databaseHelper("status", connection, in: target.folder)
        guard status.status == 0, let found = Self.helperObject(status.stdout) else {
            return .real("its server did not answer MarkView: \(Self.helperError(status))", migrate: migrate)
        }
        let fresh = rebuildsDatabase || found["exists"] as? Bool != true || found["mark"] as? String != mark
        if fresh {
            let created = await databaseHelper("create", connection, in: target.folder, environment: ["MARKVIEW_STUDIO_DB_FRESH": "1"])
            guard created.status == 0 else { return .real("the test database could not be created: \(Self.helperError(created))", migrate: migrate) }
        }
        if let problem = await runMigration(migrate, in: target.folder, overrides: overrides.merging(variables) { _, test in test }) {
            return .real("the command that builds its tables failed (`\(migrate)`): \(problem)", migrate: migrate)
        }
        guard fresh else { return .built(variables, migrate: migrate, seeded: spec.database?.seed != nil) }
        let seeded = await fillNewDatabase(connection, folder: target.folder, migrate: migrate)
        return .built(variables, migrate: migrate, seeded: seeded)
    }

    /// Runs the project's seed in the new database and marks it. A seed the database refuses (the tables changed since it was
    /// written) is forgotten, so that the assistant writes a new one; the database then stays empty and is marked as such.
    private func fillNewDatabase(_ connection: StudioDatabaseConnection, folder: URL, migrate: String) async -> Bool {
        if let seed = spec.database?.seed {
            let filled = await databaseHelper("exec", connection, in: folder, input: seed,
                                              environment: ["MARKVIEW_STUDIO_DB_MARK": StudioDatabase.mark(seed: seed, migrate: migrate)])
            if filled.status == 0 { return true }
            sessionLog.add(.notice, problem: true, "The saved test data no longer fits the application's tables and was dropped: "
                           + Self.helperError(filled) + " Studio prepares it again.")
            var next = simulator.spec
            next.database?.seed = nil
            next.database?.users = nil
            next.database?.notes = nil
            next.database?.identity = nil
            replaceEnvironment(next)
        }
        let marked = await databaseHelper("exec", connection, in: folder, input: "",
                                          environment: ["MARKVIEW_STUDIO_DB_MARK": StudioDatabase.mark(seed: nil, migrate: migrate)])
        if marked.status != 0 { AppLog.browser.notice("UI Studio: the empty test database could not be marked: \(Self.helperError(marked))") }
        return false
    }

    /// The command that builds the tables: the one the person named, else the one the project's package.json shows.
    private func migrateCommand(_ target: WebAppTarget) async -> String? {
        if let named = spec.database?.migrate?.trimmingCharacters(in: .whitespaces), !named.isEmpty { return named }
        let folder = target.folder, command = target.command
        return await Task.detached { () -> String? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")),
                  let package = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            let scripts = (package["scripts"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
            let dependencies = Set((package["dependencies"] as? [String: Any] ?? [:]).keys)
                .union((package["devDependencies"] as? [String: Any] ?? [:]).keys)
            let migrations = FileManager.default.fileExists(atPath: folder.appendingPathComponent("prisma/migrations").path)
            return StudioDatabase.migrateCommand(scripts: scripts, dependencies: dependencies,
                                                 runner: StudioDatabase.scriptRunner(for: command), hasPrismaMigrations: migrations)
        }.value
    }

    /// Runs the command with the server's own environment, the database variables pointing at the test database. Nil when it
    /// succeeded, else the end of what it printed.
    private func runMigration(_ command: String, in folder: URL, overrides: [String: String]) async -> String? {
        let launch = await StudioLaunchEnvironment.make(overrides: overrides)
        let result = await Subprocess.run(SubprocessSpec(executable: "/bin/zsh", arguments: ["-c", command], cwd: folder, timeout: 600,
                                                         maxOutputBytes: 512 * 1024).with {
            $0.environment = launch.environment
            $0.removedEnvironment = Set(launch.removed)
        })
        guard result.exitCode != 0 else { return nil }
        let output = redactor.redact(text: String((result.stderr + "\n" + result.stdout).trimmingCharacters(in: .whitespacesAndNewlines).suffix(600)))
        return output.isEmpty ? "exit \(result.exitCode)" : output
    }

    // MARK: The helper

    /// Runs the helper in the application's folder, with Node from the person's login path. The database's address goes through
    /// the environment only.
    private func databaseHelper(_ command: String, _ connection: StudioDatabaseConnection, in folder: URL, input: String? = nil,
                                environment extra: [String: String] = [:]) async -> StudioProcess.Output {
        guard let helper = Self.databaseHelperURL else { return StudioProcess.Output(status: 1, stdout: "", stderr: "MarkView's database helper is missing.") }
        let path = await StudioLaunchEnvironment.loginPath(fallback: ProcessInfo.processInfo.environment["PATH"])
        guard let node = Subprocess.resolveExecutable("node", searchPaths: path.split(separator: ":").map(String.init)) else {
            return StudioProcess.Output(status: 1, stdout: "", stderr: "Node was not found, so MarkView cannot reach the database.")
        }
        var environment = extra
        environment["PATH"] = path
        environment["MARKVIEW_STUDIO_DB_URL"] = connection.url
        environment["MARKVIEW_STUDIO_DB_NAME"] = connection.testName
        let result = await Subprocess.run(SubprocessSpec(executable: node, arguments: [helper.path, command], cwd: folder, timeout: 120,
                                                         maxOutputBytes: 2 * 1024 * 1024).with {
            $0.environment = environment
            $0.removedEnvironment = ["NODE_OPTIONS"]
            $0.stdin = input.map { Data($0.utf8) } ?? Data()
        })
        return StudioProcess.Output(status: result.exitCode, stdout: result.stdout, stderr: result.stderr)
    }

    private static func helperObject(_ text: String) -> [String: Any]? {
        guard let data = text.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The helper's own sentence; it never holds the database's address.
    private static func helperError(_ output: StudioProcess.Output) -> String {
        let text = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "the helper ended with exit \(output.status)." : String(text.prefix(500))
    }

    // MARK: The seed

    /// Whether the test database still waits for its data: it is in use, the project has no seed, the person has not turned
    /// automatic repair off, and this open has not tried yet.
    var needsDatabaseSeed: Bool {
        databaseState?.usesTestDatabase == true && spec.database?.seed == nil && spec.repairsAutomatically && !databaseSeedTried
    }

    /// The data is still to come or being written: a repair of the sign-in before it would work on an empty database.
    var awaitsDatabaseSeed: Bool { needsDatabaseSeed || databaseSeedTask != nil }

    func scheduleDatabaseSeed() {
        guard needsDatabaseSeed, !closed, databaseSeedTask == nil else { return }
        databaseSeedTask = Task { [weak self] in
            await self?.runDatabaseSeed()
            self?.databaseSeedTask = nil
        }
    }

    /// The person's own request to fill the test database again (the Environment panel).
    func prepareDatabaseSeedAgain() {
        guard databaseState?.usesTestDatabase == true, databaseSeedTask == nil, busy == nil else { return }
        var next = simulator.spec
        next.database?.seed = nil
        next.database?.users = nil
        next.database?.notes = nil
        next.database?.identity = nil
        replaceEnvironment(next)
        databaseSeedTried = false
        databaseSeedTask = Task { [weak self] in
            await self?.runDatabaseSeed(asked: true)
            self?.databaseSeedTask = nil
        }
    }

    /// Builds the test database anew from the project's command and seed, and starts the server on it.
    func rebuildTestDatabase() {
        guard !databaseConnections.isEmpty, busy == nil else { return }
        rebuildsDatabase = true
        restartServer()
    }

    /// Names the command that builds the tables (empty = the one MarkView finds), and builds the test database with it.
    func setDatabaseMigration(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = simulator.spec
        var database = next.database ?? StudioTestDatabase()
        guard (database.migrate ?? "") != trimmed else { return }
        database.migrate = trimmed.isEmpty ? nil : trimmed
        next.database = database.isEmpty ? nil : database
        replaceEnvironment(next)
        rebuildTestDatabase()
    }

    /// The data is written as the session's one piece of work, like a request: the test database is dropped and built again
    /// under the running server while the assistant's SQL is tried, and the page is loaded again at the end, so no request, repair
    /// or restoration runs beside it. The busy banner names it and offers Cancel.
    private func runDatabaseSeed(asked: Bool = false) async {
        guard await waitForDatabaseTurn(asked: asked), busy == nil, let connection = databaseConnections.first, let target,
              let migrate = databaseState?.migrate else { return }
        databaseSeedTried = true
        runWork("Filling the application's test database") { session in
            await session.fillTestDatabase(connection, target: target, migrate: migrate)
        }
        await awaitWork()
        repair.scheduleAutoRepair(delay: 4)
    }

    private func fillTestDatabase(_ connection: StudioDatabaseConnection, target: WebAppTarget, migrate: String) async {
        sessionLog.add(.preparation, "Preparing test data for the application's database (\(connection.testName)).")
        do {
            let seed = try await writeSeed(connection, target: target, migrate: migrate)
            guard !Task.isCancelled, !closed else { return }
            guard let seed else { return }
            var next = simulator.spec
            var database = next.database ?? StudioTestDatabase()
            database.seed = seed.sql
            database.users = seed.users
            database.identity = seed.identity.isEmpty ? nil : seed.identity
            database.notes = seed.notes.isEmpty ? nil : seed.notes
            next.database = database
            replaceEnvironment(next)
            databaseState?.seeded = true
            await adoptDatabaseUsers()
            sessionLog.add(.preparation, "The test database is filled: \(seed.users.count) test user\(seed.users.count == 1 ? "" : "s")."
                           + (seed.notes.isEmpty ? "" : " " + seed.notes))
            notice = "Studio filled the application's test database with test data." + (seed.notes.isEmpty ? "" : " " + seed.notes)
            // The open scenario starts again on the filled database, with its own sign-in steps if it has them.
            _ = await restore()
        } catch is CancellationError {
            return
        } catch {
            databaseProblem("The test data could not be prepared: \(error.localizedDescription)")
        }
    }

    /// Asks for the seed and runs it in a new test database, with up to two corrections when PostgreSQL or MarkView refuses it.
    /// Nil when no seed was kept; the reason is then on the screen and in the log.
    private func writeSeed(_ connection: StudioDatabaseConnection, target: WebAppTarget, migrate: String) async throws -> StudioDatabase.Seed? {
        let schema = await databaseHelper("schema", connection, in: target.folder)
        guard schema.status == 0, !schema.stdout.isEmpty else {
            databaseProblem("The test database's tables could not be read: \(Self.helperError(schema))")
            return nil
        }
        let routes = Array(Set(savedScenarios.map(\.route) + [scenario.route])).sorted()
        var failure: (seed: String, error: String)?
        for attempt in 1...3 {
            showBusyDetail(attempt == 1 ? "The assistant reads the application and writes the test data"
                                        : "The assistant corrects the test data (attempt \(attempt) of 3)")
            guard let seed = try await askForSeed(schema: schema.stdout, routes: routes, failure: failure) else {
                databaseProblem("The assistant's test data came back in a form MarkView cannot read; it is tried again at the next open.")
                return nil
            }
            if seed.sql.isEmpty {
                databaseProblem("The assistant could not prepare test data for this application: "
                                + (seed.unsupported.isEmpty ? "it gave no reason." : seed.unsupported))
                return nil
            }
            let problems = StudioDatabase.problems(of: seed)
            var refusal = problems.joined(separator: " ")
            if problems.isEmpty {
                // A new database for every attempt: the seed must work in the one the next start of the server builds.
                showBusyDetail("Building the tables and loading the test data")
                let created = await databaseHelper("create", connection, in: target.folder, environment: ["MARKVIEW_STUDIO_DB_FRESH": "1"])
                guard created.status == 0 else {
                    databaseProblem("The test database could not be built anew: \(Self.helperError(created))")
                    return nil
                }
                if let problem = await runMigration(migrate, in: target.folder, overrides: databaseEnvironment) {
                    databaseProblem("The command that builds the tables failed (`\(migrate)`): \(problem)")
                    return nil
                }
                let filled = await databaseHelper("exec", connection, in: target.folder, input: seed.sql,
                                                  environment: ["MARKVIEW_STUDIO_DB_MARK": StudioDatabase.mark(seed: seed.sql, migrate: migrate)])
                if filled.status == 0 {
                    let missing = await usersMissing(from: seed, connection, in: target.folder)
                    if missing.isEmpty { return seed }
                    refusal = StudioDatabase.identityRefusal(seed, missing: missing)
                } else {
                    refusal = Self.helperError(filled)
                }
            }
            sessionLog.add(.preparation, problem: true, "The test data was refused (attempt \(attempt) of 3): " + String(refusal.prefix(300)))
            failure = (seed.sql, refusal)
        }
        databaseProblem("The assistant's test data was refused three times; the last reason: " + String((failure?.error ?? "").prefix(300)))
        return nil
    }

    /// The test users the seeded database has no row for in the column the application looks the sign-in service's id up
    /// in: the deterministic half of "sign-in will find the account". Empty when all are there, or when the application has no
    /// such column.
    private func usersMissing(from seed: StudioDatabase.Seed, _ connection: StudioDatabaseConnection, in folder: URL) async -> [String] {
        guard let lookup = seed.identityColumn else { return [] }
        let ids = seed.users.compactMap { $0["id"]?.identityKey }
        let ask: [String: Any] = ["table": lookup.table, "column": lookup.column, "values": ids]
        guard let input = (try? JSONSerialization.data(withJSONObject: ask)).flatMap({ String(data: $0, encoding: .utf8) }) else { return [] }
        let result = await databaseHelper("has", connection, in: folder, input: input)
        guard result.status == 0, let found = Self.helperObject(result.stdout) else { return ["(the column could not be read: \(Self.helperError(result)))"] }
        return found["missing"] as? [String] ?? []
    }

    private func askForSeed(schema: String, routes: [String], failure: (seed: String, error: String)?) async throws -> StudioDatabase.Seed? {
        let prompt = StudioDatabase.seedPrompt(appFolder: relativeAppFolder, schema: schema, routes: routes, failure: failure)
        var request = CLICompletion.Request(project: root, prompt: redactor.redact(text: prompt), systemPrompt: StudioDatabase.seedSystem,
                                            jsonSchema: StudioDatabase.seedSchema, readableFolder: root)
        request.label = "ui-studio:database-seed"
        request.timeout = 900
        request.effort = "medium"
        let operation = AIOperation<CLICompletion.Request, StudioDatabase.Seed?>(
            name: "ui-studio:database-seed",
            parse: { StudioDatabase.seed(from: $0.structured) },
            onResult: { [weak self] result in self?.recordUsage(result.inputTokens, result.outputTokens, result.costUSD ?? 0) })
        return try await operation.execute(request).output
    }

    /// The application and the map come first; the person's own request only waits for the page. False when no longer wanted.
    private func waitForDatabaseTurn(asked: Bool) async -> Bool {
        while !closed, !Task.isCancelled, state != .failed, appURL == nil || mapping.isRunning || restoringPage || busy != nil || isPreparing
                || ![.ready, .degraded].contains(state) {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        return !closed && !Task.isCancelled && state != .failed && databaseState?.usesTestDatabase == true && (asked || needsDatabaseSeed)
    }

    private func databaseProblem(_ text: String) {
        sessionLog.add(.preparation, problem: true, text)
        notice = text
    }

    /// Every scenario signs in as a test user the test database has, so that the simulated sign-in answers with an account the
    /// application finds: the open scenario, and the saved ones, which are written again.
    func adoptDatabaseUsers() async {
        guard let users = spec.database?.users, !users.isEmpty else { return }
        if let aligned = StudioDatabase.aligned(scenario, with: users) { scenario = aligned }
        let changed = savedScenarios.compactMap { StudioDatabase.aligned($0, with: users) }
        guard !changed.isEmpty else { return }
        let root = root
        let reloaded = await Task.detached { () -> [StudioScenario]? in
            do {
                for scenario in changed { try StudioStore.saveScenario(scenario, root: root) }
                return StudioStore.loadScenarios(root)
            } catch {
                AppLog.browser.error("UI Studio: a scenario could not be given a test user of the test database: \(error.localizedDescription)")
                return nil
            }
        }.value
        guard let reloaded else { return }
        savedScenarios = reloaded
        sessionLog.add(.notice, "\(changed.count) saved scenario\(changed.count == 1 ? "" : "s") now sign\(changed.count == 1 ? "s" : "") in as a test user "
                       + "of the test database: " + changed.map(\.name).prefix(8).joined(separator: ", "))
    }
}
