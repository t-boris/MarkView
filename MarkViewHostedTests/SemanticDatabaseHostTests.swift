import CryptoKit
import Foundation
import MarkViewCore
import os
import SQLite3
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testSemanticDatabaseMigrationsAndIndexing() async throws {
        let fm = FileManager.default
        let sandbox = fm.temporaryDirectory.appendingPathComponent("mv-semantic-db-" + UUID().uuidString.prefix(8), isDirectory: true)
        try fm.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: sandbox) }
        let checks = try SemanticDatabaseChecks(sandbox: sandbox)
        try await checks.run()
        try await checks.runIndexer()
    }
}

/// A sandbox of project folders with `.dde/state.db` files of several releases, and what opening each of them does.
@MainActor
final class SemanticDatabaseChecks {
    let fm = FileManager.default
    let sandbox: URL
    let release626: String
    /// The version the last step of `SemanticSchema.migrations` stamps.
    let latest: Int64 = 4

    init(sandbox: URL) throws {
        self.sandbox = sandbox
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tools/tests/fixtures/semantic-database/release-6.26-schema.sql")
        release626 = try String(contentsOf: fixture, encoding: .utf8)
    }

    func check(_ condition: Bool, _ message: String, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    // MARK: - Raw access (a connection of the test's own, never the app's)

    func raw(_ path: String, _ sql: String) {
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK else { XCTFail("Cannot open fixture database: \(path)"); return }
        defer { sqlite3_close(db) }
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            XCTFail("SQLite fixture failed: \(String(cString: sqlite3_errmsg(db))) in: \(sql.prefix(80))")
        }
    }
    func scalar(_ path: String, _ sql: String) -> Int64? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(statement, 0)
    }
    func names(_ path: String, _ sql: String) -> Set<String> {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        var found: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW { if let text = sqlite3_column_text(statement, 0) { found.insert(String(cString: text)) } }
        return found
    }
    /// Which of the tables the editor's block extractor used to fill (step 3 drops them) the file still has.
    func blockTables(_ path: String) -> Set<String> {
        names(path, "SELECT name FROM sqlite_master WHERE type = 'table'").intersection(["blocks", "claims", "block_compilation_cache"])
    }
    func digest(_ path: String) -> String {
        SHA256.hash(data: (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()).map { String(format: "%02x", $0) }.joined()
    }
    func inode(_ path: String) -> Int? { (try? fm.attributesOfItem(atPath: path))?[.systemFileNumber] as? Int }
    func listing(_ folder: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    /// A project folder with `.dde/state.db` created by the given SQL.
    func project(_ name: String, sql: String) -> (root: URL, db: String) {
        let root = sandbox.appendingPathComponent(name, isDirectory: true)
        let dde = root.appendingPathComponent(".dde", isDirectory: true)
        try? fm.createDirectory(at: dde, withIntermediateDirectories: true)
        let path = dde.appendingPathComponent("state.db").path
        raw(path, sql)
        return (root, path)
    }

    /// The rows a project has by the time it was last used: documents, a symbol, search text, an X-Ray node and the usage totals.
    let usedRows = """
    INSERT INTO projects (project_id, project_name, root_path, created_at, updated_at, schema_version) VALUES ('p', 'p', '/p', 1, 1, '1.0');
    INSERT INTO documents (document_id, project_id, file_path, file_name, file_ext, content_hash, created_at, updated_at)
        VALUES ('docs/alpha.md', 'p', '/p/docs/alpha.md', 'alpha.md', 'md', 'h1', 1, 1);
    INSERT INTO blocks (block_id, document_id, block_kind, heading_path_json, order_index, raw_markdown, text_hash, created_at, updated_at)
        VALUES ('b1', 'docs/alpha.md', 'paragraph', '[]', 0, 'text', 'th', 1, 1);
    INSERT INTO claims (claim_id, type, source_file, source_block_id, created_at, updated_at) VALUES ('c1', 'fact', 'docs/alpha.md', 'b1', 1, 1);
    INSERT INTO block_compilation_cache (block_id, text_hash, cache_created_at, cache_updated_at) VALUES ('b1', 'th', 1, 1);
    INSERT INTO modules (module_id, name, path, level) VALUES ('mod_docs', 'docs', '/p/docs', 1);
    INSERT INTO symbols (symbol_id, module_id, document_id, name, kind) VALUES ('s1', 'mod_docs', 'docs/alpha.md', 'Alpha', 'heading');
    INSERT INTO fts_documents (document_id, title, content) VALUES ('docs/alpha.md', 'alpha', 'zebra crossing in the alpha document');
    INSERT INTO arch_nodes (view, id, kind, name, path, loc, files, line, end_line, anchor)
        VALUES ('modules', 'm:', 'root', 'Shop', '', 12, 3, 4, 9, 'shop');
    INSERT INTO arch_meta (key, value) VALUES ('scannedAt', '1700000000');
    INSERT INTO arch_meta (key, value) VALUES ('systemName', 'Shop');
    INSERT INTO arch_reviews (diff_hash, json, created_at) VALUES ('abc', '{"review":true}', 1);
    UPDATE usage_stats SET total_input_tokens = 77, total_output_tokens = 5, total_jobs = 2 WHERE id = 1;
    """

    func run() async throws {
        try await checkNewFile()
        try await checkRelease626File()
        try await checkRelease627File()
        try await checkRelease6273File()
        try await checkOlderVintageFile()
        try await checkUnversionedFile()
        try await checkNewerFile()
        try await checkCorruptFile()
        try await checkOffTheMainThread()
    }
}
