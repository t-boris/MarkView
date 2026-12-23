import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func databaseFixtureShell(_ command: String, timeout: TimeInterval = 30) async -> (Int32, String) {
    let result = await Subprocess.run(.init(executable: "/bin/sh", arguments: ["-c", command], timeout: timeout))
    return (result.timedOut ? 124 : result.exitCode, result.stdout + result.stderr)
}

private final class DatabaseExplorerFixtureRecorder: DeploymentExecutor, @unchecked Sendable {
    let inner: DeploymentExecutor
    var commands: [String] = []
    var stdins: [String] = []
    init(inner: DeploymentExecutor) { self.inner = inner }
    func run(_ command: String, stdin: String?, timeout: TimeInterval) async -> CommandResult {
        commands.append(command); stdins.append(stdin ?? "")
        return await inner.run(command, stdin: stdin, timeout: timeout)
    }
}

extension EditorHostTests {
    @MainActor func testDatabaseExplorerLocalPostgres() async throws {
        let image = try await LocalPostgresChecks.availableImage()
        try await LocalPostgresChecks(image: image).run()
    }
}

/// The database explorer against a throwaway PostgreSQL in Docker.
@MainActor
private struct LocalPostgresChecks: ConditionFirstChecks {
    let image: String
    let name = "mv-dbx-\(UUID().uuidString.prefix(8))"
    let port = 55000 + Int.random(in: 100...900)
    let encoded = "pw%3Awith%40odd%2Fchars"
    let local = LocalExecutor(directory: nil)

    var url: DatabaseURL { DatabaseURL("postgresql://postgres:\(encoded)@127.0.0.1:\(port)/shop")! }

    /// Skips the test on a machine without Docker, psql or a local PostgreSQL image.
    static func availableImage() async throws -> String {

        let hasDocker = await databaseFixtureShell("exec docker info >/dev/null 2>&1", timeout: 3).0 == 0
        let hasPsql = await databaseFixtureShell("command -v psql || ls /opt/homebrew/opt/libpq/bin/psql").0 == 0
        guard hasDocker, hasPsql else {
            throw XCTSkip("Docker or psql is unavailable")
        }

        let image = await databaseFixtureShell("docker image ls --format '{{.Repository}}:{{.Tag}}' | grep -E '^(postgres|pgvector/pgvector):' | head -1").1.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !image.isEmpty else { throw XCTSkip("No local PostgreSQL image is available") }

        return image
    }

    func run() async throws {

        _ = await databaseFixtureShell("docker run -d --rm --name \(name) -e POSTGRES_PASSWORD='pw:with@odd/chars' -e POSTGRES_DB=shop -p 127.0.0.1:\(port):5432 \(image)")
        var ready = false
        for _ in 0..<60 {
            if await databaseFixtureShell("docker exec \(name) pg_isready -U postgres -d shop").0 == 0, await databaseFixtureShell("docker exec \(name) psql -U postgres -d shop -c 'select 1'").0 == 0 { ready = true; break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        check(ready, "a throwaway PostgreSQL started")
        guard ready else { _ = await databaseFixtureShell("docker rm -f \(name)"); return }

        await seed()
        await checkOverview()
        await checkDetail()
        await checkQueries()
        await checkReadOnlyRefusals()
        await checkPasswordHandling()
        await checkThroughTheStore()



        _ = await databaseFixtureShell("docker rm -f \(name)")

    }

    private func seed() async {
        _ = await databaseFixtureShell("docker exec \(name) psql -U postgres -d shop -c \"create table customers(id serial primary key, name text not null, note text); insert into customers(name, note) select 'c' || g, case when g % 2 = 0 then 'multi' || chr(10) || 'line, ' || chr(34) || 'quoted' || chr(34) end from generate_series(1, 120) g; create index on customers(name); create view big as select * from customers where id > 100; analyze;\"")
    }

    private func checkOverview() async {
        switch await PostgresClient.overview(url: url, executor: local) {
        case .success(let o):
            check(o.database == "shop" && o.user == "postgres" && o.bytes > 1_000_000 && o.version.hasPrefix("PostgreSQL"), "overview: name, user, size, version (\(databaseBytes(o.bytes)))")
            checkOverviewTables(o)
            check(!o.tables.contains { $0.schema == "pg_catalog" }, "overview: system schemas are left out")
        case .failure(let p): check(false, "overview works: \(p.message)")
        }
    }

    private func checkOverviewTables(_ o: DatabaseOverview) {
        let customers = o.tables.first { $0.name == "customers" }
        check(customers?.schema == "public" && (customers?.rows ?? 0) >= 100 && (customers?.bytes ?? 0) > 0 && (customers?.indexBytes ?? 0) > 0 && customers?.kind == "r", "overview: a table with rows, size and index size")
        check(o.tables.first { $0.name == "big" }?.kind == "v", "overview: a view is listed as a view")
        check(o.connections >= 1 && o.maxConnections > 0, "overview: connections")
    }

    private func checkDetail() async {
        switch await PostgresClient.detail(schema: "public", table: "customers", url: url, executor: local) {
        case .success(let d):
            check(d.columns.map(\.name) == ["id", "name", "note"] && d.columns[1].notNull && d.columns[0].defaultValue.contains("nextval"), "detail: columns with types, not null and defaults")
            check(d.indexes.count == 2 && d.constraints.contains { $0.contains("PRIMARY KEY") }, "detail: indexes and constraints")
        case .failure(let p): check(false, "detail works: \(p.message)")
        }
    }

    private func checkQueries() async {
        switch await PostgresClient.run(PostgresClient.sampleSQL(schema: "public", table: "customers"), url: url, executor: local, readOnly: true) {
        case .success(let r): check(r.columns == ["id", "name", "note"] && r.rows.count == 50 && r.rows[1][2] == "multi\nline, \"quoted\"", "sample rows, with a multi-line quoted cell intact (\(r.rows.count) rows, \(r.rows.dropFirst().first ?? []))")
        case .failure(let p): check(false, "sample works: \(p.message)")
        }
        switch await PostgresClient.run("select count(*) as n from customers", url: url, executor: local, readOnly: true) {
        case .success(let r): check(r.rows == [["120"]], "a query returns its rows")
        case .failure(let p): check(false, "query works: \(p.message)")
        }
    }
}

extension LocalPostgresChecks {

    private func checkReadOnlyRefusals() async {
        // The server itself refuses writes.
        switch await PostgresClient.run("delete from customers", url: url, executor: local, readOnly: true) {
        case .failure(let p): check(p.message.lowercased().contains("read-only"), "the server refuses a write in read-only mode (\(p.message))")
        case .success: check(false, "the server refuses a write in read-only mode")
        }
        switch await PostgresClient.run("with d as (delete from customers returning 1) select count(*) from d", url: url, executor: local, readOnly: true) {
        case .failure(let p): check(p.message.lowercased().contains("read-only"), "a data-changing WITH is refused too")
        case .success: check(false, "a data-changing WITH is refused too")
        }
        switch await PostgresClient.run("select pg_sleep(5)", url: url, executor: local, readOnly: true, timeoutSeconds: 1) {
        case .failure(let p): check(p.message.lowercased().contains("timeout"), "a slow query is cancelled by the server (\(p.message))")
        case .success: check(false, "a slow query is cancelled by the server")
        }
    }

    private func checkPasswordHandling() async {
        // A wrong password: a clear error that does not hold the password.
        let wrong = DatabaseURL("postgresql://postgres:nope-nope@127.0.0.1:\(port)/shop")!
        switch await PostgresClient.run("select 1", url: wrong, executor: local, readOnly: true) {
        case .failure(let p): check(p.message.contains("authentication") && !p.message.contains("nope-nope"), "a wrong password is reported without the password (\(p.message))")
        case .success: check(false, "a wrong password fails")
        }
        let recorder = DatabaseExplorerFixtureRecorder(inner: local)
        _ = await PostgresClient.run("select 1", url: url, executor: recorder, readOnly: true)
        check(!recorder.commands.isEmpty && !recorder.commands.joined().contains("odd") && !recorder.commands.joined().contains("chars"), "the password is never in the command line")
        check(recorder.stdins.first?.contains("pw:with@odd/chars") == true, "it travels on standard input")
    }
}

// MARK: Through the store, with approval

extension LocalPostgresChecks {

    private func checkThroughTheStore() async {
        let previousApprovalTimeout = DeploymentStore.approvalTimeout
        defer { DeploymentStore.approvalTimeout = previousApprovalTimeout }
        DeploymentStore.approvalTimeout = 2
        let project = FileManager.default.temporaryDirectory.appendingPathComponent("dbx-store-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: project) }
        try? "DATABASE_URL=postgresql://postgres:\(encoded)@127.0.0.1:\(port)/shop\n".write(to: project.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        let store = DeploymentStore()
        store.setRoot(project)
        store.add(DeploymentEnvironment(id: "", name: "Cloud DB", kind: .cloud, provider: "neon"))
        await checkConnecting(store, project: project)
        await checkQueriesThroughStore(store, project: project)
    }

    private func checkConnecting(_ store: DeploymentStore, project: URL) async {
        let candidates = store.databaseCandidates()
        check(candidates.count == 1 && candidates[0].key == "DATABASE_URL", "the store finds the candidate")
        store.connectDatabase(env: "cloud-db", title: "Shop", candidate: candidates[0])
        let id = store.environment("cloud-db")?.databases.first?.id ?? ""
        check(id == "shop", "a database is connected to the environment")
        let saved = (try? String(contentsOf: project.appendingPathComponent(".dde/deployments.json"), encoding: .utf8)) ?? ""
        check(saved.contains("DATABASE_URL") && !saved.contains("odd") && !saved.contains("postgres://"), "the saved file names the variable, never the URL")
        for _ in 0..<80 where store.databaseState("cloud-db", id).overview == nil && store.databaseState("cloud-db", id).error == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        check(store.databaseState("cloud-db", id).overview?.tables.contains { $0.name == "customers" } == true, "connecting loads the overview")
        check(store.report().contains("database shop") && store.report().contains("markview_deployments_db"), "the report mentions the database")
    }

    private func checkQueriesThroughStore(_ store: DeploymentStore, project: URL) async {
        let id = store.environment("cloud-db")?.databases.first?.id ?? ""
        if case .ran(let r, let wrote) = await store.runQuery("select name from customers order by id limit 2", env: "cloud-db", target: id, origin: "You") {
            check(r.rows == [["c1"], ["c2"]] && !wrote && store.approval == nil, "a select runs at once")
        } else { check(false, "a select runs at once") }
        await checkWritesWaitForApproval(store, database: id)
        if case .blocked = await store.runQuery("select 1\n\\! echo hi", env: "cloud-db", target: id, origin: "The assistant") {} else { check(false, "a meta-command never runs") }
        let logText = (try? String(contentsOf: project.appendingPathComponent(".dde/deployments-log.jsonl"), encoding: .utf8)) ?? ""
        check(logText.contains("SQL on shop") && !logText.contains("odd") && logText.contains("denied") && logText.contains("blocked"), "the log notes the statements, not the password")
        store.disconnectDatabase(env: "cloud-db", target: id)
        check(store.environment("cloud-db")?.databases.isEmpty == true, "a database can be disconnected")
    }

    private func checkWritesWaitForApproval(_ store: DeploymentStore, database id: String) async {
        async let denied = store.runQuery("delete from customers", env: "cloud-db", target: id, origin: "The assistant", purpose: "test")
        for _ in 0..<50 where store.approval == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        check(store.approval?.command.contains("delete from customers") == true && store.approval?.command.contains("odd") == false, "a delete waits for the person, and shows the redacted host")
        store.answer(false)
        if case .denied = await denied {} else { check(false, "a no is a no") }
        if case .ran(let r, _) = await store.runQuery("select count(*) from customers", env: "cloud-db", target: id, origin: "You") { check(r.rows == [["120"]], "after a no the data is untouched") }
        async let allowed = store.runQuery("delete from customers where id > 100", env: "cloud-db", target: id, origin: "You")
        for _ in 0..<50 where store.approval == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        store.answer(true)
        if case .ran(_, let wrote) = await allowed { check(wrote, "after a yes the write runs") } else { check(false, "after a yes the write runs") }
        if case .ran(let r, _) = await store.runQuery("select count(*) from customers", env: "cloud-db", target: id, origin: "You") { check(r.rows == [["100"]], "and changed the data") }
    }
}
