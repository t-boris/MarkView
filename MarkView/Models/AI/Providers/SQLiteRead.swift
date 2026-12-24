import Foundation
import SQLite3

/// Read-only SQLite queries returning text columns.
enum SQLiteRead {
    static func rows(_ path: String, _ sql: String, args: [String] = [], columns: Int) -> [[String]] {
        // Read-only, so another program's live database is never changed; when its WAL side files
        // cannot be opened (a database nobody has open), once more as an immutable snapshot.
        for mode in ["mode=ro", "immutable=1"] {
            var db: OpaquePointer?
            let uri = "file:" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path) + "?" + mode
            guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { sqlite3_close(db); continue }
            defer { sqlite3_close(db) }
            sqlite3_busy_timeout(db, 300)
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { continue }
            defer { sqlite3_finalize(statement) }
            return read(statement, args: args, columns: columns)
        }
        return []
    }

    private static func read(_ statement: OpaquePointer?, args: [String], columns: Int) -> [[String]] {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in args.enumerated() { sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) }
        var result: [[String]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append((0..<columns).map { column in
                sqlite3_column_text(statement, Int32(column)).map { String(cString: $0) } ?? ""
            })
        }
        return result
    }
}
