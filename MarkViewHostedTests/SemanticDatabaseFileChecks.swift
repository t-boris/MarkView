import CryptoKit
import Foundation
import MarkViewCore
import SQLite3
import XCTest
@testable import MarkView

extension SemanticDatabaseChecks {
    // MARK: - A new file

    func checkNewFile() async throws {
        let root = sandbox.appendingPathComponent("fresh", isDirectory: true)
        let db = try await SemanticDatabase.open(workspacePath: root)
        let path = root.appendingPathComponent(".dde/state.db").path
        checkNewSchema(db, path: path)
        try await checkNewFileIndexesAndStores(db, root: root, path: path)
        await checkDamagedColumns(db, path: path)
    }

    private func checkNewSchema(_ db: SemanticDatabase, path: String) {
        check(db.dbPath == path, "a new project gets .dde/state.db")
        check(scalar(path, "PRAGMA user_version") == latest, "a new file is stamped with the latest schema version")
        let tables = names(path, "SELECT name FROM sqlite_master WHERE type = 'table'")
        check(blockTables(path).isEmpty, "a new file has none of the block tables (step 2 creates them, step 3 drops them)")
        check(["projects", "documents", "symbols", "modules", "fts_documents", "arch_nodes", "arch_edges", "arch_meta",
               "arch_reviews", "usage_stats"].allSatisfy(tables.contains), "every table used by the index exists")
        check(Set(SemanticSchema.unusedTables).isDisjoint(with: tables), "the 19 empty unused tables are dropped from a new database")
        check(tables.count == 18, "the new database has 13 logical tables and five FTS shadow tables")
        check(!tables.contains("applied_migrations"), "the unused applied_migrations table is not created")
        check(["line", "end_line", "anchor", "signature", "tags_json"].allSatisfy(
            names(path, "SELECT name FROM pragma_table_info('arch_nodes')").contains), "arch_nodes has the Book and X-Ray columns")
        check(scalar(path, "SELECT count(*) FROM usage_stats WHERE id = 1") == 1, "the single usage row is seeded")
        check(names(path, "PRAGMA journal_mode") == ["wal"], "the journal mode is WAL")
    }

    private func checkNewFileIndexesAndStores(_ db: SemanticDatabase, root: URL, path: String) async throws {
        try await db.ensureProject(id: "fresh", name: "fresh", rootPath: root.path)
        await db.upsertModule(ModuleRecord(id: "mod_a", name: "a", path: root.path, parentId: nil, level: 0, fileCount: 1))
        await db.indexDocumentFTS(documentId: "a.md", title: "a", content: "zebra crossing")
        let found = await db.search(query: "zebra").map(\.documentId)
        check(found == ["a.md"], "a project created by the migrations indexes and finds text")
        var snapshot = ArchitectureSnapshot(views: [ArchView(id: "modules", nodes: [ArchNode(id: "m:", kind: "root", name: "Fresh", line: 3, endLine: 8, anchor: "fresh")],
                                                           edges: [])], coverage: [:], deploymentHints: [], scannedAt: Date())
        snapshot.systemName = "Fresh"
        try await db.saveArchitecture(snapshot)
        let stored = await db.loadArchitecture()
        check(stored?.systemName == "Fresh" && stored?.view("modules")?.nodes.first?.anchor == "fresh" && stored?.view("modules")?.nodes.first?.endLine == 8,
              "an X-Ray snapshot round-trips through the new schema")
    }

    private func checkDamagedColumns(_ db: SemanticDatabase, path: String) async {
        // A column that cannot be read is logged and read as absent; the row and the other rows are kept (AR-36).
        raw(path, "UPDATE arch_nodes SET tags_json = '[ cut' WHERE id = 'm:'; "
            + "INSERT INTO arch_coverage (node_id, status, docs_json) VALUES ('m:', 'covered', '{ cut'); "
            + "INSERT INTO arch_metrics (node_id, json) VALUES ('m:', '{ cut');")
        let damaged = await db.loadArchitecture()
        check(damaged?.systemName == "Fresh" && damaged?.view("modules")?.nodes.first?.tags == nil && damaged?.view("modules")?.nodes.first?.anchor == "fresh"
              && damaged?.coverage["m:"]?.status == "covered" && damaged?.coverage["m:"]?.docs == [] && damaged?.metrics["m:"] == nil,
              "damaged JSON columns read as absent and the snapshot, its nodes and their other columns are kept")
        check(scalar(path, "SELECT count(*) FROM arch_metrics WHERE json = '{ cut'") == 1 && scalar(path, "SELECT count(*) FROM arch_nodes WHERE tags_json = '[ cut'") == 1,
              "reading leaves the damaged columns as they are stored")
    }

    // MARK: - A file from a newer release

    func checkNewerFile() async throws {
        let (root, path) = project("newer", sql: release626 + usedRows + "PRAGMA journal_mode = DELETE; PRAGMA user_version = 7;")
        let hash = digest(path)
        let files = listing(root.appendingPathComponent(".dde"))
        let db = try await SemanticDatabase.open(workspacePath: root)
        check(db.dbPath == nil, "a newer file is not opened: the session uses an in-memory index")
        check(digest(path) == hash, "not one byte of the newer file changed")
        check(scalar(path, "PRAGMA user_version") == 7 && scalar(path, "SELECT count(*) FROM documents") == 1, "its version and rows are intact")
        try await db.ensureProject(id: "newer", name: "newer", rootPath: root.path)
        await db.indexDocumentFTS(documentId: "n.md", title: "n", content: "quokka")
        let quokka = await db.search(query: "quokka").map(\.documentId)
        let zebra = await db.search(query: "zebra")
        check(quokka == ["n.md"] && zebra.isEmpty, "the in-memory index works and starts empty")
        check(digest(path) == hash && listing(root.appendingPathComponent(".dde")) == files, "writes to the in-memory index never reach the file or its folder")
    }

    // MARK: - A corrupt file

    func checkCorruptFile() async throws {
        let root = sandbox.appendingPathComponent("corrupt", isDirectory: true)
        let dde = root.appendingPathComponent(".dde", isDirectory: true)
        try fm.createDirectory(at: dde, withIntermediateDirectories: true)
        let path = dde.appendingPathComponent("state.db").path
        let garbage = Data("not a database ".utf8) + Data(repeating: 0x5A, count: 6000)
        try garbage.write(to: URL(fileURLWithPath: path))
        try Data("stale log".utf8).write(to: URL(fileURLWithPath: path + "-wal"))

        let db = try await SemanticDatabase.open(workspacePath: root)
        let backups = listing(dde).filter { $0.hasPrefix("state.db.corrupt-") && !$0.hasSuffix("-wal") && !$0.hasSuffix("-shm") }
        check(backups.count == 1, "the unreadable file is kept as a dated backup")
        if let backup = backups.first {
            check(fm.contents(atPath: dde.appendingPathComponent(backup).path) == garbage, "the backup is the original, byte for byte")
            check(fm.contents(atPath: dde.appendingPathComponent(backup + "-wal").path) == Data("stale log".utf8), "its write-ahead log went with it")
        }
        check(db.dbPath == path && scalar(path, "PRAGMA user_version") == latest, "a new database is created at the old path")
        await db.indexDocumentFTS(documentId: "c.md", title: "c", content: "okapi")
        let okapi = await db.search(query: "okapi").count
        check(okapi == 1, "the rebuilt database works")
    }

    // MARK: - Off the main thread (AR-37)

    func checkOffTheMainThread() async throws {
        let (root, path) = project("locked", sql: release626 + usedRows + "PRAGMA journal_mode = WAL; PRAGMA user_version = 2;")
        let db = try await SemanticDatabase.open(workspacePath: root)

        // Another process (the indexer child) holds the write lock for about a second and a half.
        var holder: OpaquePointer?
        check(sqlite3_open(path, &holder) == SQLITE_OK && sqlite3_exec(holder, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK,
              "a second connection holds the write lock")
        nonisolated(unsafe) let lockHolder = holder
        let release = Task.detached {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            sqlite3_exec(lockHolder, "COMMIT", nil, nil, nil)
            sqlite3_close(lockHolder)
        }

        // A write that has to wait for that lock is started from the main actor ...
        let started = Date()
        let write = Task { () -> Double in
            await db.addUsage(inputTokens: 1, outputTokens: 1, costCents: 1)
            return Date().timeIntervalSince(started)
        }
        // ... and the main actor keeps running meanwhile: its longest pause is far below the lock time.
        var longestPause = 0.0
        var last = Date()
        for _ in 0..<12 {
            try await Task.sleep(nanoseconds: 100_000_000)
            longestPause = max(longestPause, Date().timeIntervalSince(last) - 0.1)
            last = Date()
        }
        let waited = await write.value
        _ = await release.value
        check(longestPause < 0.3, "the main actor is not held while the database waits for a lock (longest extra pause \(String(format: "%.2f", longestPause)) s)")
        check(waited > 1.0, "the write itself waited for the lock (\(String(format: "%.2f", waited)) s) and then completed")
        let usage = await db.getUsageStats()
        check(usage.totalInputTokens == 78, "the waiting write was applied once the lock was released")
    }
}
