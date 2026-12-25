import Foundation
import SQLite3

/// The private store of the source index. A connection is confined to the worker that opened it.
final class SourceIndexDatabase {
    private let handle: OpaquePointer
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static let migrations = [
        SQLiteMigration(version: 1, name: "Source facts and graph") { db in
            try SQLiteSchema.execute(db, """
                CREATE TABLE parsed_files(path TEXT, revision TEXT, facts TEXT NOT NULL, PRIMARY KEY(path,revision));
                CREATE TABLE declarations(path TEXT, revision TEXT, name TEXT, symbol TEXT);
                CREATE INDEX declarations_named ON declarations(name, path, revision);
                CREATE INDEX declarations_file ON declarations(path,revision);
                CREATE TABLE generations(id TEXT PRIMARY KEY, facts TEXT NOT NULL, retained INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE current_scopes(scope TEXT PRIMARY KEY, generation TEXT NOT NULL REFERENCES generations(id));
                CREATE TABLE generation_files(
                    generation TEXT REFERENCES generations(id) ON DELETE CASCADE, path TEXT, revision TEXT,
                    PRIMARY KEY(generation,path)
                );
                CREATE INDEX file_generations ON generation_files(path,revision);
                CREATE TABLE relations(
                    generation TEXT REFERENCES generations(id) ON DELETE CASCADE, origin TEXT, target TEXT,
                    kind TEXT, evidence TEXT NOT NULL
                );
                CREATE INDEX edges_from ON relations(generation,origin);
                CREATE INDEX edges_to ON relations(generation,target);
                CREATE TABLE membership(
                    generation TEXT REFERENCES generations(id) ON DELETE CASCADE, path TEXT, component TEXT,
                    PRIMARY KEY(generation,path)
                );
                CREATE INDEX members_of ON membership(generation,component);
                CREATE TABLE ports(
                    generation TEXT REFERENCES generations(id) ON DELETE CASCADE, path TEXT, line INTEGER, value TEXT
                );
                CREATE INDEX ports_by_source ON ports(generation,path,line);
                """)
        }
    ]

    init(root: URL) throws {
        let url = ProjectPaths.sourceIndexFile(root)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        handle = try SQLiteSchema.open(path: url.path, migrations: Self.migrations,
                                       pragmas: ["PRAGMA journal_mode=WAL", "PRAGMA foreign_keys=ON"]).handle
    }

    deinit { sqlite3_close(handle) }

    func currentID(scope: String) throws -> String? {
        try statement("SELECT generation FROM current_scopes WHERE scope=?", [scope]) { query in
            let step = sqlite3_step(query)
            if step == SQLITE_DONE { return nil }
            guard step == SQLITE_ROW else { throw failure() }
            return text(query, 0)
        }
    }

    func hasGeneration(_ id: String) throws -> Bool {
        try statement("SELECT 1 FROM generations WHERE id=?", [id]) { query in
            let step = sqlite3_step(query)
            guard step == SQLITE_ROW || step == SQLITE_DONE else { throw failure() }
            return step == SQLITE_ROW
        }
    }

    func previous(scope: String) throws -> StoredSourceGeneration? {
        try statement("SELECT g.facts FROM current_scopes s JOIN generations g ON g.id=s.generation WHERE s.scope=?", [scope]) {
            try firstGeneration($0)
        }
    }

    func generation(_ id: String) throws -> StoredSourceGeneration? {
        try statement("SELECT facts FROM generations WHERE id=?", [id]) { try firstGeneration($0) }
    }

    private func firstGeneration(_ query: OpaquePointer) throws -> StoredSourceGeneration? {
        let step = sqlite3_step(query)
        if step == SQLITE_DONE { return nil }
        guard step == SQLITE_ROW else { throw failure() }
        var loaded = try decode(StoredSourceGeneration.self, query, column: 0)
        loaded.relations = try statement("SELECT evidence FROM relations WHERE generation=? ORDER BY rowid", [loaded.id]) { edges in
            var result: [IndexedSourceRelation] = []
            try rows(edges) { result.append(try decode(IndexedSourceRelation.self, edges, column: 0)) }
            return result
        }
        return loaded
    }

    func files(matching versions: [String: String]) throws -> [String: IndexedSourceFile] {
        var result: [String: IndexedSourceFile] = [:]
        try statement("SELECT path, revision, facts FROM parsed_files") { query in
            try rows(query) {
                let path = text(query, 0)
                guard versions[path] == text(query, 1) else { return }
                result[path] = try decode(IndexedSourceFile.self, query, column: 2)
            }
        }
        return result
    }

    func remember(scope: String, id: String, historical: Bool) throws {
        try statement("""
            INSERT INTO current_scopes VALUES (?,?) ON CONFLICT(scope) DO UPDATE
            SET generation=excluded.generation WHERE current_scopes.generation<>excluded.generation
            """, [scope,id]) { try finish($0) }
        if historical {
            try statement("UPDATE generations SET retained=1 WHERE id=?", [id]) { try finish($0) }
        }
    }

    func save(
        _ generation: StoredSourceGeneration, parsed: [String: IndexedSourceFile], scope: String, historical: Bool,
        previous: StoredSourceGeneration?, relationPaths: Set<String>?
    ) throws {
        try SQLiteSchema.execute(handle, "BEGIN IMMEDIATE")
        do {
            try writeFiles(parsed, versions: generation.versions)
            try statement("INSERT OR IGNORE INTO generations(id,facts) VALUES (?,?)",
                          [generation.id, try json(generation)]) { try finish($0) }
            if sqlite3_changes(handle) > 0 { try writeGraph(generation, previous: previous, relationPaths: relationPaths) }
            try remember(scope: scope, id: generation.id, historical: historical)
            // Keep exact historical snapshots and the latest analyses. Keep a short history of lexical facts for undo.
            try SQLiteSchema.execute(handle, """
                DELETE FROM generations WHERE retained=0 AND id NOT IN (SELECT generation FROM current_scopes)
                    AND rowid NOT IN (SELECT rowid FROM generations ORDER BY rowid DESC LIMIT 6);
                DELETE FROM parsed_files WHERE rowid IN (
                    SELECT p.rowid FROM parsed_files p WHERE NOT EXISTS (
                        SELECT 1 FROM generation_files f WHERE f.path=p.path AND f.revision=p.revision
                    ) AND p.rowid < (SELECT coalesce(max(rowid),0)-10000 FROM parsed_files)
                );
                """)
            if sqlite3_changes(handle) > 0 {
                try SQLiteSchema.execute(handle, """
                    DELETE FROM declarations WHERE NOT EXISTS (
                        SELECT 1 FROM parsed_files p WHERE p.path=declarations.path AND p.revision=declarations.revision
                    )
                    """)
            }
            try SQLiteSchema.execute(handle, "COMMIT")
        } catch {
            try? SQLiteSchema.execute(handle, "ROLLBACK")
            throw error
        }
    }

    private func writeFiles(_ files: [String: IndexedSourceFile], versions: [String: String]) throws {
        try statement("INSERT OR IGNORE INTO parsed_files VALUES (?,?,?)") { insert in
            try statement("INSERT INTO declarations VALUES (?,?,?,?)") { declaration in
                for (path, file) in files {
                    guard let revision = versions[path] else { continue }
                    try write(insert, [path, revision, try json(file)])
                    guard sqlite3_changes(handle) > 0 else { continue }
                    for symbol in file.symbols {
                        try write(declaration, [path, revision, symbol.name, try json(symbol)])
                    }
                }
            }
        }
    }

    func declarations(id: String, name: String, limit: Int) throws -> [StaticSymbol] {
        try statement("""
            SELECT d.symbol FROM declarations d
            JOIN generation_files f ON f.path=d.path AND f.revision=d.revision
            WHERE f.generation=? AND d.name=? LIMIT ?
            """, [id, name, String(limit)]) { query in
            var result: [StaticSymbol] = []
            try rows(query) { result.append(try decode(StaticSymbol.self, query, column: 0)) }
            return result
        }
    }

    private func writeGraph(_ graph: StoredSourceGeneration, previous: StoredSourceGeneration?, relationPaths: Set<String>?) throws {
        try statement("INSERT INTO generation_files VALUES (?,?,?)") { insert in
            for (path, version) in graph.versions { try write(insert, [graph.id, path, version]) }
        }
        let reuse = try previous.map { try hasGeneration($0.id) } ?? false
        if reuse, let previous, let relationPaths {
            try copyRelations(from: previous.id, to: graph.id, except: relationPaths)
            try writeRelations(graph.relations.filter { relationPaths.contains($0.source.filePath) }, id: graph.id)
        } else {
            try writeRelations(graph.relations, id: graph.id)
        }
        if reuse, let previous, graph.groups == previous.groups {
            try statement("INSERT INTO membership SELECT ?,path,component FROM membership WHERE generation=?",
                          [graph.id, previous.id]) { try finish($0) }
        } else {
            try statement("INSERT INTO membership VALUES (?,?,?)") { insert in
                for component in graph.groups {
                    for path in component.paths { try write(insert, [graph.id, path, component.id]) }
                }
            }
        }
    }

    private func copyRelations(from old: String, to new: String, except paths: Set<String>) throws {
        try SQLiteSchema.execute(handle, "CREATE TEMP TABLE IF NOT EXISTS changed_origins(path TEXT PRIMARY KEY); DELETE FROM changed_origins")
        try statement("INSERT INTO changed_origins VALUES (?)") { insert in
            for path in paths { try write(insert, [path]) }
        }
        try statement("""
            INSERT INTO relations SELECT ?,origin,target,kind,evidence FROM relations
            WHERE generation=? AND origin NOT IN (SELECT path FROM changed_origins)
            """, [new, old]) { try finish($0) }
    }

    private func writeRelations(_ relations: [IndexedSourceRelation], id: String) throws {
        try statement("INSERT INTO relations VALUES (?,?,?,?,?)") { insert in
            for relation in relations {
                try write(insert, [id, relation.source.filePath, relation.targetPath, relation.kind.rawValue, try json(relation)])
            }
        }
    }

    func relations(id: String, path: String, incoming: Bool, limit: Int) throws -> [IndexedSourceRelation] {
        let column = incoming ? "target" : "origin"
        return try statement("SELECT evidence FROM relations WHERE generation=? AND \(column)=? LIMIT ?", [id, path, String(limit)]) { query in
            var result: [IndexedSourceRelation] = []
            try rows(query) { result.append(try decode(IndexedSourceRelation.self, query, column: 0)) }
            return result
        }
    }

    func savePorts(_ ports: [OrganismSystemSites.Port], id: String) throws {
        try SQLiteSchema.execute(handle, "BEGIN IMMEDIATE")
        do {
            try statement("DELETE FROM ports WHERE generation=?", [id]) { try finish($0) }
            try statement("INSERT INTO ports VALUES (?,?,?,?)") { insert in
                for port in ports {
                    try write(insert, [id, port.source.filePath, String(port.source.line), try json(port)])
                }
            }
            try SQLiteSchema.execute(handle, "COMMIT")
        } catch {
            try? SQLiteSchema.execute(handle, "ROLLBACK")
            throw error
        }
    }

    func ports(id: String, limit: Int) throws -> [OrganismSystemSites.Port] {
        try statement("SELECT value FROM ports WHERE generation=? ORDER BY path,line LIMIT ?", [id, String(limit)]) { query in
            var result: [OrganismSystemSites.Port] = []
            try rows(query) { result.append(try decode(OrganismSystemSites.Port.self, query, column: 0)) }
            return result
        }
    }

    func crossings(id: String) throws -> [SourceGroupCrossing] {
        try statement("""
            SELECT a.component, b.component, r.kind, count(*) FROM relations r
            JOIN membership a ON a.generation=r.generation AND a.path=r.origin
            JOIN membership b ON b.generation=r.generation AND b.path=r.target
            WHERE r.generation=? AND a.component<>b.component
            GROUP BY a.component, b.component, r.kind
            """, [id]) { query in
            var result: [SourceGroupCrossing] = []
            try rows(query) {
                guard let kind = IndexedSourceRelation.Kind(rawValue: text(query, 2)) else { return }
                result.append(.init(from: text(query, 0), to: text(query, 1), kind: kind, count: Int(sqlite3_column_int64(query, 3))))
            }
            return result
        }
    }

    private func statement<T>(_ sql: String, _ arguments: [String] = [], _ use: (OpaquePointer) throws -> T) throws -> T {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let prepared else { throw failure() }
        defer { sqlite3_finalize(prepared) }
        try bind(arguments, to: prepared)
        return try use(prepared)
    }

    private func bind(_ values: [String], to statement: OpaquePointer) throws {
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, Self.transient) == SQLITE_OK else { throw failure() }
        }
    }

    private func write(_ insert: OpaquePointer, _ values: [String]) throws {
        sqlite3_reset(insert)
        sqlite3_clear_bindings(insert)
        try bind(values, to: insert)
        try finish(insert)
    }

    private func finish(_ insert: OpaquePointer) throws {
        guard sqlite3_step(insert) == SQLITE_DONE else { throw failure() }
    }

    private func rows(_ query: OpaquePointer, body: () throws -> Void) throws {
        var step = sqlite3_step(query)
        while step == SQLITE_ROW {
            try body()
            step = sqlite3_step(query)
        }
        guard step == SQLITE_DONE else { throw failure() }
    }

    private func text(_ row: OpaquePointer, _ column: Int32) -> String {
        guard let bytes = sqlite3_column_text(row, column) else { return "" }
        return String(cString: bytes)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ row: OpaquePointer, column: Int32) throws -> T {
        try decoder.decode(type, from: Data(text(row, column).utf8))
    }

    private func json<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private func failure() -> SQLiteSchemaError {
        .statementFailed(String(cString: sqlite3_errmsg(handle)))
    }
}
