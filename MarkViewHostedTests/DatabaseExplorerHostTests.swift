import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testDatabaseExplorerParsingAndPolicy() {
        DatabaseParsingChecks().run()
    }
}

/// Database URLs, `.env` candidates, the SQL policy and CSV, without a server.
@MainActor
private struct DatabaseParsingChecks: ConditionFirstChecks {
    func run() {
        checkURLParsing()
        checkURLVariants()
        checkEnvFile()
        checkCandidates()
        checkReadOnlySQL()
        checkSQLThatAsks()
        checkBlockedSQL()
        checkCSV()
    }

    private func checkURLParsing() {
        let u = DatabaseURL("postgresql://app_user:p%40ss%2Fword@ep-cool-123.us-east-2.aws.neon.tech/neondb?sslmode=require&channel_binding=require")
        check(u?.host == "ep-cool-123.us-east-2.aws.neon.tech" && u?.user == "app_user" && u?.password == "p@ss/word" && u?.database == "neondb", "a Neon URL is parsed, the password decoded")
        check(u?.sslmode == "require" && u?.channelBinding == "require", "sslmode and channel binding are kept")
        check(u?.redacted == "postgresql://app_user@ep-cool-123.us-east-2.aws.neon.tech/neondb", "the redacted form has no password")
        check(!"\(u!)".contains("ss") && !String(describing: u!).contains("word"), "printing the URL never shows the password")
        check(u?.scrub("FATAL: password authentication failed for p@ss/word and p%40ss%2Fword") == "FATAL: password authentication failed for •••• and ••••", "a password is scrubbed from text in both forms")
    }

    private func checkURLVariants() {
        let plain = DatabaseURL("postgres://u:pw1234@localhost:5433/mydb")
        check(plain?.port == 5433 && plain?.host == "localhost" && plain?.database == "mydb", "port and host")
        check(DatabaseURL("postgres://u:a@b@host/db")?.password == "a@b" && DatabaseURL("postgres://u:a@b@host/db")?.host == "host", "an unencoded @ in the password is tolerated")
        check(DatabaseURL("postgres://u@[::1]:5432/d")?.host == "::1", "IPv6 host")
        check(DatabaseURL("postgres://u:p@/db?host=/var/run/postgresql")?.host == "/var/run/postgresql", "socket path from the query")
        check(DatabaseURL("mysql://u:p@h/d") == nil && DatabaseURL("not a url") == nil && DatabaseURL("postgres://u:p@h/d\nx") == nil, "other things are refused")
    }

    private func checkEnvFile() {
        let env = EnvFile.parse("""
        # comment
        DATABASE_URL="postgres://a:b1234@h1/d1"
        export OTHER=postgres://c:d1234@h2/d2 # note
        EMPTY=
        BAD LINE
        """)
        check(env.map(\.key) == ["DATABASE_URL", "OTHER", "EMPTY"] && env[0].value == "postgres://a:b1234@h1/d1" && env[1].value == "postgres://c:d1234@h2/d2", "env file lines, quotes, export and comments")
    }

    private func checkCandidates() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dbx-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("api"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try? "DATABASE_URL=postgres://real:s3cr3tpw@ep-a-1.neon.tech/prod\nPORT=3000\n".write(to: root.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        try? "DB=postgres://user:password@localhost/x\n".write(to: root.appendingPathComponent("api/.env.example"), atomically: true, encoding: .utf8)
        let found = DatabaseCandidates.scan(root: root)
        check(found.count == 2 && found[0].redacted == "postgresql://real@ep-a-1.neon.tech/prod" && !found[0].looksLikeExample, "candidates are found in .env files")
        check(found.contains { $0.file == "api/.env.example" && $0.looksLikeExample }, "an example file is marked as one")
        check(!found.map(\.redacted).joined().contains("s3cr3tpw"), "candidates never hold the password")
        let target = DatabaseTarget(id: "d", title: "d", source: .envFile, file: ".env", key: "DATABASE_URL")
        if case .success(let url) = DatabaseCandidates.resolve(target, root: root, keychain: { _ in nil }) { check(url.password == "s3cr3tpw", "a target resolves to its URL") } else { check(false, "a target resolves to its URL") }
        var escape = target; escape.file = "../x/.env"
        if case .failure = DatabaseCandidates.resolve(escape, root: root, keychain: { _ in nil }) { check(true, "a file outside the project is refused") } else { check(false, "a file outside the project is refused") }
        var missing = target; missing.key = "NOPE"
        if case .failure(let p) = DatabaseCandidates.resolve(missing, root: root, keychain: { _ in nil }) { check(p.message.contains("NOPE"), "a missing variable is named") } else { check(false, "a missing variable is named") }
    }

    private func risk(_ s: String) -> SQLPolicy.Risk {
        SQLPolicy.classify(s)
    }

    private func checkReadOnlySQL() {
        check(risk("select 1") == .readOnly && risk("  SELECT * from t where a = 'x;y'; ") == .readOnly, "select is read-only, a ; in a string is not a second statement")
        check(risk("with a as (select 1) select * from a") == .readOnly && risk("show server_version") == .readOnly && risk("explain select 1") == .readOnly, "with, show and explain are read-only")
        check(risk("-- hi\n/* x */ select 1") == .readOnly, "comments are skipped")
    }

    private func checkSQLThatAsks() {
        if case .needsConfirmation = risk("delete from t") {} else { check(false, "delete asks") }
        if case .needsConfirmation = risk("update t set a = 1") {} else { check(false, "update asks") }
        if case .needsConfirmation = risk("drop table t") {} else { check(false, "drop asks") }
        if case .needsConfirmation = risk("explain analyze delete from t") {} else { check(false, "explain analyze asks") }
        if case .needsConfirmation = risk("select pg_read_file('/etc/passwd')") {} else { check(false, "pg_read_file asks") }
        if case .needsConfirmation = risk("select * into new_t from t") {} else { check(false, "select into asks") }
        check({ if case .needsConfirmation = risk("delete from t") { return true }; return false }(), "writes ask")
    }

    private func checkBlockedSQL() {
        if case .blocked = risk("select 1; delete from t") {} else { check(false, "two statements are refused") }
        if case .blocked = risk("select 1\n\\! rm -rf /") {} else { check(false, "a psql meta-command is blocked") }
        check(risk("select 'a\\b'") == .readOnly, "a backslash inside a string is fine")
        if case .blocked = risk("copy t to program 'sh'") {} else { check(false, "copy program is blocked") }
        if case .blocked = risk("select 'unclosed") {} else { check(false, "an unfinished quote is refused") }
        check(risk("select $q$ ; \\ $q$") == .readOnly, "dollar quotes hold anything")
        if case .blocked = risk("   ") {} else { check(false, "nothing to run is refused") }
    }

    private func checkCSV() {
        let rows = CSV.parse("a,b\r\n1,\"x,\"\"y\"\"\nz\"\n,2\n")
        check(rows == [["a", "b"], ["1", "x,\"y\"\nz"], ["", "2"]], "csv: quotes, commas, newlines, empty cells")
        check(PostgresClient.parse("n\n" + (1...600).map(String.init).joined(separator: "\n")).rows.count == 500 && PostgresClient.parse("n\n1\n").truncated == false, "rows are capped at 500")
        check(PostgresClient.detailSQL(schema: "a\"b", table: "it's").contains("\"a\"\"b\".\"it''s\""), "identifiers are quoted in generated SQL")
    }
}
