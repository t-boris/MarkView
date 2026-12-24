import Foundation
import SQLite3
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The schema of `.dde/state.db` as an ordered list of migrations (`AR-38`). `PRAGMA user_version` is the number of the last
/// step applied. A new schema change is a new step at the end of the list; no step is ever edited once released, and no
/// step deletes data the index run cannot rebuild.
///
/// Releases up to 6.26.2 had no migration list: they created every table with `CREATE ... IF NOT EXISTS` at each open,
/// topped up the columns of `arch_nodes`, and stamped `user_version = 1` ("docId scheme"). A file stamped 1 therefore
/// already carries the docId scheme, and step 2 brings any older release's table set to the current one without
/// touching a row.
enum SemanticSchema {
    /// Applied to each connection before the migrations (`foreign_keys` has no effect inside a transaction).
    static let pragmas = [
        "PRAGMA foreign_keys = ON",
        "PRAGMA journal_mode = WAL",
        "PRAGMA synchronous = NORMAL",
        "PRAGMA temp_store = MEMORY",
        "PRAGMA cache_size = -20000",
    ]

    /// How long a statement waits for a lock held by another connection or process (the indexer child) before it fails.
    static let busyTimeoutMilliseconds: Int32 = 5000

    static let migrations: [SQLiteMigration] = [
        SQLiteMigration(version: 1, name: "docId scheme") { try clearRowsKeyedByTheOldDocumentIds($0) },
        SQLiteMigration(version: 2, name: "table set of release 6.26") { try createCurrentTables($0) },
        SQLiteMigration(version: 3, name: "drop the never-read block tables") { try dropBlockTables($0) },
        SQLiteMigration(version: 4, name: "drop empty unused tables") { try dropEmptyUnusedTables($0) },
    ]

    /// A file with a `documents` table and no version predates the docId scheme (path relative to the root): its document,
    /// module, entity and relation rows are keyed by file name and the index run writes them again. Foreign keys cascade
    /// the blocks, symbols, chunks and diagnostics. X-Ray groupings, usage totals and every other table stay.
    private static func clearRowsKeyedByTheOldDocumentIds(_ db: OpaquePointer) throws {
        guard SQLiteSchema.tableExists(db, "documents") else { return }
        for table in ["fts_documents", "struct_relations", "entity_relations", "claims", "entities", "documents", "modules"]
        where SQLiteSchema.tableExists(db, table) {
            try SQLiteSchema.execute(db, "DELETE FROM \(table)")
        }
    }

    /// The editor's block extractor wrote `blocks` and no code ever read it, so the extractor and the table are gone. `claims` and
    /// `block_compilation_cache` are children of `blocks` (`ON DELETE CASCADE`); no code reads or writes them either. With foreign keys
    /// on, dropping the parent alone would delete their rows and leave their foreign keys naming a table that no longer exists, so
    /// the three go in one step, children first. The indexes of the three go with them.
    private static func dropBlockTables(_ db: OpaquePointer) throws {
        for table in ["block_compilation_cache", "claims", "blocks"] {
            try SQLiteSchema.execute(db, "DROP TABLE IF EXISTS \(table)")
        }
    }

    /// Candidates observed by release 6.29.0. A nonempty table, or a parent of a retained table, stays intact.
    static let unusedTables = [
        "entities", "entity_relations", "temporal_contexts", "transitions", "diagnostics", "ai_jobs",
        "compile_profiles", "compile_jobs", "compile_artifacts", "document_templates", "completeness_evaluations",
        "recompute_nodes", "recompute_edges", "artifacts", "chunks", "quality_tags", "citations", "change_plans", "communities",
    ]

    /// Read names or fail the migration. Identifiers read from the database are quoted before use in PRAGMA.
    private static func stringColumn(_ db: OpaquePointer, sql: String, column: Int32) throws -> [String] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteSchemaError.statementFailed(String(cString: sqlite3_errmsg(db)))
        }
        var values: [String] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return values }
            guard result == SQLITE_ROW else { throw SQLiteSchemaError.statementFailed(String(cString: sqlite3_errmsg(db))) }
            guard let value = sqlite3_column_text(statement, column) else {
                throw SQLiteSchemaError.statementFailed("A schema identifier was null")
            }
            values.append(String(cString: value))
        }
    }

    private static func quotedIdentifier(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func hasRows(_ db: OpaquePointer, table: String) throws -> Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM \(quotedIdentifier(table)) LIMIT 1", -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteSchemaError.statementFailed(String(cString: sqlite3_errmsg(db)))
        }
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw SQLiteSchemaError.statementFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    /// Remove only empty candidates. A retained table may depend on an empty parent (including an older inconsistent file),
    /// so inspect every foreign key and remove children first. The enclosing migration transaction makes the change atomic.
    private static func dropEmptyUnusedTables(_ db: OpaquePointer) throws {
        var present = Set(try stringColumn(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'", column: 0))
        var parentsByChild: [String: Set<String>] = [:]
        for child in present {
            let pragma = "PRAGMA foreign_key_list(\(quotedIdentifier(child)))"
            parentsByChild[child] = Set(try stringColumn(db, sql: pragma, column: 2).map { $0.lowercased() })
        }
        var changed = true
        while changed {
            changed = false
            for table in unusedTables where present.contains(table) {
                let referenced = present.contains { child in
                    child != table && (parentsByChild[child]?.contains(table.lowercased()) ?? false)
                }
                guard !referenced, try !hasRows(db, table: table) else { continue }
                try SQLiteSchema.execute(db, "DROP TABLE \(quotedIdentifier(table))")
                present.remove(table)
                changed = true
            }
        }
    }

    /// Every table the app uses, created only when missing, plus the `arch_nodes` columns later releases added. It is safe
    /// on a database written by any earlier release and a no-op on one written by 6.26.
    private static func createCurrentTables(_ db: OpaquePointer) throws {
        try execute(documentTables + knowledgeTables + compilationTables + usageTables, on: db)
        try execute(structureTables + retrievalTables + architectureNodeTables, on: db)
        try addArchitectureNodeColumns(db)
        try execute(architectureTables, on: db)
    }

    private static func execute(_ statements: [String], on db: OpaquePointer) throws {
        for statement in statements {
            try SQLiteSchema.execute(db, statement)
        }
    }

    /// Databases created before these columns existed keep their table; add them.
    private static func addArchitectureNodeColumns(_ db: OpaquePointer) throws {
        try SQLiteSchema.addMissingColumns(db, table: "arch_nodes", [
            ("signature", "TEXT"), ("summary_signature", "TEXT"), ("component", "TEXT"), ("tags_json", "TEXT"),
            // Book view: where a section or item is in its document.
            ("line", "INTEGER"), ("end_line", "INTEGER"), ("anchor", "TEXT"),
        ])
    }
}
