import Foundation

// Looking into a PostgreSQL database from the Deployments tab: how big it is, what tables it has, a few rows, and
// read-only queries. Foundation only; checked by the app-hosted Database Explorer tests.
//
// The connection URL holds a password. It is read when the person asks to look (from a project `.env` file or from
// the Keychain), lives in memory for the call, is handed to `psql` through standard input (never in an argument,
// so `ps` does not show it) and is removed from everything that is shown or logged.

// MARK: - Results

struct DatabaseTable: Identifiable, Equatable {
    var id: String { schema + "." + name }
    let schema: String
    let name: String
    /// r table, p partitioned table, m materialized view, v view, f foreign table
    let kind: String
    /// An estimate from the statistics, not a count.
    let rows: Int64
    let bytes: Int64
    let indexBytes: Int64

    var kindTitle: String {
        switch kind {
        case "v": return "view"
        case "m": return "materialized view"
        case "f": return "foreign table"
        case "p": return "partitioned table"
        default: return "table"
        }
    }
}

struct DatabaseOverview: Equatable {
    var database = ""
    var user = ""
    var version = ""
    var bytes: Int64 = 0
    var connections = 0
    var maxConnections = 0
    var tables: [DatabaseTable] = []
    var extensions: [String] = []
    var at = Date()

    static func == (a: Self, b: Self) -> Bool { a.database == b.database && a.bytes == b.bytes && a.tables == b.tables && a.at == b.at }
}

struct TableDetail: Equatable {
    struct Column: Equatable { let name: String; let type: String; let notNull: Bool; let defaultValue: String }
    var columns: [Column] = []
    var indexes: [String] = []
    var constraints: [String] = []
}

struct QueryResult: Equatable {
    var columns: [String] = []
    var rows: [[String]] = []
    /// More rows came back than are kept.
    var truncated = false
    var seconds: Double = 0
    /// Statements that return no rows (INSERT, UPDATE…): psql's `--csv` prints nothing for them.
    var empty: Bool { columns.isEmpty }

    static let rowLimit = 500
    static let cellLimit = 2_000

    /// For an assistant: an aligned text table.
    func text(maxRows: Int = 200) -> String {
        if columns.isEmpty { return "(the statement ran and returned no rows)" }
        var lines = [columns.joined(separator: " | ")]
        for row in rows.prefix(maxRows) { lines.append(row.map { $0.replacingOccurrences(of: "\n", with: "⏎") }.joined(separator: " | ")) }
        if rows.count > maxRows || truncated { lines.append("… more rows exist (showing \(min(rows.count, maxRows)))") }
        return lines.joined(separator: "\n") + "\n(\(rows.count) row\(rows.count == 1 ? "" : "s")\(truncated ? "+" : ""))"
    }
}

// MARK: - The client

enum PostgresClient {
    /// The script both the Mac and a server run. The settings come on the first lines of standard input, the SQL after them.
    static func script(readOnly: Bool, timeoutSeconds: Int) -> String {
        let options = (readOnly ? "-c default_transaction_read_only=on " : "") + "-c statement_timeout=\(timeoutSeconds * 1000) -c lock_timeout=3000 -c idle_in_transaction_session_timeout=20000"
        return """
        IFS= read -r h; IFS= read -r p; IFS= read -r u; IFS= read -r w; IFS= read -r d; IFS= read -r s; IFS= read -r b; IFS= read -r o
        P=$(command -v psql 2>/dev/null)
        if [ -z "$P" ]; then for c in /opt/homebrew/opt/libpq/bin/psql /opt/homebrew/bin/psql /usr/local/opt/libpq/bin/psql /usr/local/bin/psql /Applications/Postgres.app/Contents/Versions/latest/bin/psql /usr/lib/postgresql/*/bin/psql; do [ -x "$c" ] && P=$c && break; done; fi
        [ -z "$P" ] && { echo "markview: psql is not installed" >&2; exit 127; }
        [ -n "$h" ] && export PGHOST="$h"; [ -n "$p" ] && export PGPORT="$p"; [ -n "$u" ] && export PGUSER="$u"; [ -n "$w" ] && export PGPASSWORD="$w"
        [ -n "$d" ] && export PGDATABASE="$d"; [ -n "$s" ] && export PGSSLMODE="$s"; [ -n "$b" ] && export PGCHANNELBINDING="$b"
        export PGCONNECT_TIMEOUT=15 PGAPPNAME=MarkView
        export PGOPTIONS="\(options) $o"
        exec "$P" -X -q --csv -v ON_ERROR_STOP=1 -f -
        """
    }

    /// Run one statement. `readOnly` makes the server itself refuse any write.
    static func run(_ sql: String, url: DatabaseURL, executor: DeploymentExecutor, readOnly: Bool, timeoutSeconds: Int = 20) async -> Result<QueryResult, DatabaseProblem> {
        let started = Date()
        let command = "sh -c " + shellQuote(script(readOnly: readOnly, timeoutSeconds: timeoutSeconds))
        let result = await executor.run(command, stdin: url.stdinHeader + sql + "\n", timeout: TimeInterval(timeoutSeconds + 25))
        if result.timedOut { return .failure(.timedOut) }
        if result.status == 127 && result.stderr.contains("psql is not installed") { return .failure(.noPsql) }
        guard result.status == 0 else {
            let raw = url.scrub(result.stderr.isEmpty ? result.stdout : result.stderr)
            let line = raw.split(separator: "\n").map(String.init).first { $0.contains("ERROR") || $0.contains("error") || $0.contains("FATAL") } ?? raw
            let text = line.replacingOccurrences(of: "psql: error: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(.failed(text.isEmpty ? "The query failed (exit \(result.status))." : String(text.prefix(600))))
        }
        var parsed = parse(result.stdout)
        parsed.seconds = Date().timeIntervalSince(started)
        if result.truncated { parsed.truncated = true }
        return .success(parsed)
    }

    static func parse(_ output: String) -> QueryResult {
        var rows = CSV.parse(output)
        guard !rows.isEmpty else { return QueryResult() }
        let header = rows.removeFirst()
        var result = QueryResult(columns: header)
        if rows.count > QueryResult.rowLimit { result.truncated = true; rows = Array(rows.prefix(QueryResult.rowLimit)) }
        result.rows = rows.map { row in row.map { $0.count > QueryResult.cellLimit ? String($0.prefix(QueryResult.cellLimit)) + "…" : $0 } }
        return result
    }

    static func shellQuote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    // MARK: Looking around

    static let overviewSQL = """
    select json_build_object(
      'database', current_database(), 'user', current_user, 'version', version(),
      'size', pg_database_size(current_database()),
      'connections', (select count(*) from pg_stat_activity where datname = current_database()),
      'maxConnections', current_setting('max_connections')::int,
      'extensions', (select coalesce(json_agg(extname), '[]'::json) from pg_extension),
      'tables', coalesce((select json_agg(t) from (
         select n.nspname as schema, c.relname as name, c.relkind::text as kind, greatest(c.reltuples, 0)::bigint as rows,
                case when c.relkind in ('r','p','m') then pg_total_relation_size(c.oid) else 0 end as bytes,
                case when c.relkind in ('r','p','m') then pg_indexes_size(c.oid) else 0 end as index_bytes
         from pg_class c join pg_namespace n on n.oid = c.relnamespace
         where c.relkind in ('r','p','m','v','f') and n.nspname not in ('pg_catalog','information_schema') and n.nspname not like 'pg_toast%' and n.nspname not like 'pg_temp%'
         order by 5 desc, 1, 2 limit 300) t), '[]'::json)
    )::text as overview
    """

    static func overview(url: DatabaseURL, executor: DeploymentExecutor) async -> Result<DatabaseOverview, DatabaseProblem> {
        switch await run(overviewSQL, url: url, executor: executor, readOnly: true) {
        case .failure(let problem): return .failure(problem)
        case .success(let result):
            guard let json = result.rows.first?.first, let overview = parseOverview(json) else { return .failure(.failed("The database answered in a form MarkView does not understand.")) }
            return .success(overview)
        }
    }

    static func parseOverview(_ json: String) -> DatabaseOverview? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        func int(_ v: Any?) -> Int64 { (v as? NSNumber)?.int64Value ?? Int64(v as? String ?? "") ?? 0 }
        var overview = DatabaseOverview()
        overview.database = object["database"] as? String ?? ""
        overview.user = object["user"] as? String ?? ""
        let version = object["version"] as? String ?? ""
        overview.version = version.split(separator: " ").prefix(2).joined(separator: " ")
        overview.bytes = int(object["size"])
        overview.connections = Int(int(object["connections"]))
        overview.maxConnections = Int(int(object["maxConnections"]))
        overview.extensions = object["extensions"] as? [String] ?? []
        overview.tables = (object["tables"] as? [[String: Any]] ?? []).map {
            DatabaseTable(schema: $0["schema"] as? String ?? "", name: $0["name"] as? String ?? "", kind: $0["kind"] as? String ?? "r",
                          rows: int($0["rows"]), bytes: int($0["bytes"]), indexBytes: int($0["index_bytes"]))
        }
        return overview
    }

    static func detailSQL(schema: String, table: String) -> String {
        let regclass = SQLPolicy.literal(SQLPolicy.quoteIdent(schema) + "." + SQLPolicy.quoteIdent(table)) + "::regclass"
        return """
        select json_build_object(
          'columns', coalesce((select json_agg(json_build_object('name', a.attname, 'type', format_type(a.atttypid, a.atttypmod), 'notNull', a.attnotnull, 'default', pg_get_expr(d.adbin, d.adrelid)) order by a.attnum)
              from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
              where a.attrelid = \(regclass) and a.attnum > 0 and not a.attisdropped), '[]'::json),
          'indexes', coalesce((select json_agg(indexdef) from pg_indexes where schemaname = \(SQLPolicy.literal(schema)) and tablename = \(SQLPolicy.literal(table))), '[]'::json),
          'constraints', coalesce((select json_agg(conname || ': ' || pg_get_constraintdef(oid)) from pg_constraint where conrelid = \(regclass)), '[]'::json)
        )::text as detail
        """
    }

    static func detail(schema: String, table: String, url: DatabaseURL, executor: DeploymentExecutor) async -> Result<TableDetail, DatabaseProblem> {
        switch await run(detailSQL(schema: schema, table: table), url: url, executor: executor, readOnly: true) {
        case .failure(let problem): return .failure(problem)
        case .success(let result):
            guard let json = result.rows.first?.first, let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
                return .failure(.failed("The database answered in a form MarkView does not understand."))
            }
            var detail = TableDetail()
            detail.columns = (object["columns"] as? [[String: Any]] ?? []).map {
                TableDetail.Column(name: $0["name"] as? String ?? "", type: $0["type"] as? String ?? "", notNull: $0["notNull"] as? Bool ?? false, defaultValue: $0["default"] as? String ?? "")
            }
            detail.indexes = object["indexes"] as? [String] ?? []
            detail.constraints = object["constraints"] as? [String] ?? []
            return .success(detail)
        }
    }

    static func sampleSQL(schema: String, table: String, limit: Int = 50) -> String {
        "select * from \(SQLPolicy.quoteIdent(schema)).\(SQLPolicy.quoteIdent(table)) limit \(limit)"
    }
}

/// "12.4 MB", "3 GB".
func databaseBytes(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary) }
