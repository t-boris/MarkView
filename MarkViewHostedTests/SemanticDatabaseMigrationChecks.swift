import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension SemanticDatabaseChecks {
    // MARK: - A file written by release 6.26.x

    func checkRelease626File() async throws {
        let (root, path) = project("release-626", sql: release626 + usedRows + "PRAGMA journal_mode = WAL; PRAGMA user_version = 1;")
        let before = inode(path)
        check(scalar(path, "PRAGMA user_version") == 1 && names(path, "SELECT name FROM sqlite_master").contains("applied_migrations"),
              "the fixture is what release 6.26 left: version 1, applied_migrations present")
        let db = try await SemanticDatabase.open(workspacePath: root)
        check(db.dbPath == path, "the file is opened in place")
        check(inode(path) == before, "the database file is not replaced")
        check(listing(root.appendingPathComponent(".dde")).filter { $0.contains("corrupt") }.isEmpty, "no backup was needed")
        check(scalar(path, "PRAGMA user_version") == latest, "the file is stamped with the new version")
        check(scalar(path, "SELECT count(*) FROM documents") == 1 && scalar(path, "SELECT count(*) FROM symbols") == 1
              && scalar(path, "SELECT count(*) FROM modules") == 1, "documents, modules and symbols are kept")
        check(blockTables(path).isEmpty, "the block tables of that release are dropped")
        let found = await db.search(query: "zebra").map(\.documentId)
        check(found == ["docs/alpha.md"], "the full-text index is kept")
        let snapshot = await db.loadArchitecture()
        check(snapshot?.systemName == "Shop" && snapshot?.view("modules")?.nodes.first?.anchor == "shop", "the stored X-Ray is kept")
        let review = await db.loadArchitectureReview(key: "abc")
        check(review == "{\"review\":true}", "the cached review is kept")
        let usage = await db.getUsageStats()
        check(usage.totalInputTokens == 77 && usage.totalJobs == 2, "the usage totals are kept")
        check(!names(path, "SELECT name FROM sqlite_master").contains("applied_migrations"), "the never-written applied_migrations table is dropped")
    }

    // MARK: - A file written by release 6.27 (version 2, the block tables filled)

    func checkRelease627File() async throws {
        let (root, path) = project("release-627", sql: release626 + usedRows + "PRAGMA journal_mode = WAL; PRAGMA user_version = 2;")
        check(scalar(path, "PRAGMA user_version") == 2 && blockTables(path) == ["blocks", "claims", "block_compilation_cache"]
              && scalar(path, "SELECT count(*) FROM blocks") == 1 && scalar(path, "SELECT count(*) FROM claims") == 1
              && scalar(path, "SELECT count(*) FROM block_compilation_cache") == 1,
              "the fixture is a version 2 file with a block, a claim and a compilation cache row")
        let before = inode(path)
        let db = try await SemanticDatabase.open(workspacePath: root)
        check(db.dbPath == path && inode(path) == before, "the file is migrated in place")
        check(scalar(path, "PRAGMA user_version") == latest, "the file reaches the latest version")
        checkBlockTablesAreDropped(path: path)
        await checkRelease627DataSurvives(db, path: path)
    }

    private func checkBlockTablesAreDropped(path: String) {
        check(blockTables(path).isEmpty, "blocks and its two child tables are gone")
        check(scalar(path, "SELECT count(*) FROM sqlite_master WHERE sql LIKE '%REFERENCES blocks%'") == 0,
              "no table is left with a foreign key to the dropped table")
        check(scalar(path, "SELECT count(*) FROM sqlite_master WHERE name LIKE 'idx_blocks%' OR name LIKE 'idx_claims%'") == 0,
              "the indexes of the dropped tables are gone")
        check(scalar(path, "SELECT count(*) FROM pragma_foreign_key_check") == 0, "no row of any table points at a missing row")
    }

    private func checkRelease627DataSurvives(_ db: SemanticDatabase, path: String) async {
        check(scalar(path, "SELECT count(*) FROM documents") == 1 && scalar(path, "SELECT count(*) FROM symbols") == 1
              && scalar(path, "SELECT count(*) FROM modules") == 1 && scalar(path, "SELECT count(*) FROM projects") == 1,
              "documents, modules, symbols and the project are kept")
        let found = await db.search(query: "zebra").map(\.documentId)
        check(found == ["docs/alpha.md"], "the full-text index is kept")
        let snapshot = await db.loadArchitecture()
        check(snapshot?.systemName == "Shop" && snapshot?.view("modules")?.nodes.first?.anchor == "shop", "the stored X-Ray is kept")
        let usage = await db.getUsageStats()
        check(usage.totalInputTokens == 77 && usage.totalJobs == 2, "the usage totals are kept")
        await db.forgetDocuments(["docs/alpha.md"])
        let forgotten = await db.search(query: "zebra")
        check(scalar(path, "SELECT count(*) FROM symbols") == 0 && forgotten.isEmpty, "forgetting a document still clears its symbols and search text")
        // A delete on the app's own connection (foreign keys on) no longer reaches for a table that is gone.
        var deleted = true
        do { try await db.execute("DELETE FROM documents WHERE document_id = ?", params: [.text("docs/alpha.md")]) } catch { deleted = false }
        check(deleted && scalar(path, "SELECT count(*) FROM documents") == 0, "a document can be deleted: its cascades have no block table left to reach")
    }

    // MARK: - A file written by release 6.27.3 (version 3), with data and an inconsistent legacy reference

    func checkRelease6273File() async throws {
        let legacy = release626.replacingOccurrences(of: "REFERENCES compile_profiles", with: "REFERENCES COMPILE_PROFILES") + usedRows + """
        PRAGMA foreign_keys = OFF;
        DROP TABLE claims;
        DROP TABLE block_compilation_cache;
        DROP TABLE blocks;
        DROP TABLE IF EXISTS applied_migrations;
        INSERT INTO temporal_contexts (temporal_context_id, label, kind) VALUES ('t', 'kept', 'test');
        INSERT INTO compile_jobs (compile_job_id, profile_id, created_at) VALUES ('j', 'missing-profile', 1);
        PRAGMA user_version = 3;
        """
        let (root, path) = project("release-6273", sql: legacy)
        let before = names(path, "SELECT name FROM sqlite_master WHERE type = 'table'")
        check(before.count == 37 && scalar(path, "PRAGMA user_version") == 3, "the 6.27.3 fixture has 37 physical tables and schema version 3")
        let database = try await SemanticDatabase.open(workspacePath: root)
        let after = names(path, "SELECT name FROM sqlite_master WHERE type = 'table'")
        check(database.dbPath == path && scalar(path, "PRAGMA user_version") == 4, "migration 4 opens the previous release database in place")
        check(scalar(path, "SELECT count(*) FROM temporal_contexts") == 1 && scalar(path, "SELECT count(*) FROM compile_jobs") == 1,
              "nonempty unused tables and their rows are retained")
        check(after.contains("compile_profiles") && scalar(path, "SELECT count(*) FROM compile_profiles") == 0,
              "an empty parent of a retained child is kept, even with an inconsistent, differently cased reference")
        check(!after.contains("entities") && !after.contains("recompute_nodes") && !after.contains("chunks"),
              "empty candidates with no retained dependants are removed")
        check(before.count - after.count == 16 && after.count == 21, "16 empty tables were dropped; three candidates remain with or supporting data")
        let found = await database.search(query: "zebra").map(\.documentId)
        check(found == ["docs/alpha.md"], "the previous release's search index remains usable")
    }

    // MARK: - A file of an older release (fewer tables and columns, same version stamp)

    func checkOlderVintageFile() async throws {
        let older = """
        DROP TABLE arch_reviews;
        ALTER TABLE arch_nodes DROP COLUMN anchor;
        ALTER TABLE arch_nodes DROP COLUMN end_line;
        ALTER TABLE arch_nodes DROP COLUMN line;
        ALTER TABLE arch_nodes DROP COLUMN tags_json;
        ALTER TABLE arch_nodes DROP COLUMN component;
        """
        let rows = usedRows
            .replacingOccurrences(of: "INSERT INTO arch_reviews (diff_hash, json, created_at) VALUES ('abc', '{\"review\":true}', 1);\n", with: "")
            .replacingOccurrences(of: "INSERT INTO arch_nodes (view, id, kind, name, path, loc, files, line, end_line, anchor)\n    VALUES ('modules', 'm:', 'root', 'Shop', '', 12, 3, 4, 9, 'shop');",
                                  with: "INSERT INTO arch_nodes (view, id, kind, name, path, loc, files) VALUES ('modules', 'm:', 'root', 'Shop', '', 12, 3);")
        let (root, path) = project("older-vintage", sql: release626 + rows + older + "PRAGMA journal_mode = WAL; PRAGMA user_version = 1;")
        check(!names(path, "SELECT name FROM pragma_table_info('arch_nodes')").contains("anchor"), "the fixture lacks the later columns")
        let db = try await SemanticDatabase.open(workspacePath: root)
        check(["line", "end_line", "anchor", "component", "tags_json"].allSatisfy(names(path, "SELECT name FROM pragma_table_info('arch_nodes')").contains),
              "the missing arch_nodes columns are added")
        check(names(path, "SELECT name FROM sqlite_master").contains("arch_reviews"), "a table the older release lacked is created")
        let hits = await db.search(query: "zebra").count
        let systemName = await db.loadArchitecture()?.systemName
        check(scalar(path, "SELECT count(*) FROM documents") == 1 && hits == 1 && systemName == "Shop", "the older file's rows are kept")
        await db.saveArchitectureReview(key: "k", json: "{}")
        let review = await db.loadArchitectureReview(key: "k")
        check(review == "{}", "the topped-up table is usable")
    }

    // MARK: - A file that predates the docId scheme (no version stamp)

    func checkUnversionedFile() async throws {
        let (root, path) = project("unversioned", sql: release626 + usedRows + "PRAGMA user_version = 0;")
        let before = inode(path)
        let db = try await SemanticDatabase.open(workspacePath: root)
        check(db.dbPath == path && inode(path) == before, "the file is migrated in place, not deleted")
        check(scalar(path, "PRAGMA user_version") == latest, "it reaches the latest version")
        check(scalar(path, "SELECT count(*) FROM documents") == 0 && scalar(path, "SELECT count(*) FROM modules") == 0 && scalar(path, "SELECT count(*) FROM fts_documents") == 0,
              "rows keyed by the old document ids are cleared for the next index run")
        let systemName = await db.loadArchitecture()?.systemName
        let review = await db.loadArchitectureReview(key: "abc")
        check(systemName == "Shop" && review != nil, "X-Ray data survives")
        let usage = await db.getUsageStats()
        check(usage.totalInputTokens == 77, "usage totals survive")
    }
}
