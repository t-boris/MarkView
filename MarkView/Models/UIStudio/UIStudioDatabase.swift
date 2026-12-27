import CryptoKit
import Foundation

/// A database the application's server opens itself, with a driver or an ORM (DEC-016), as the project's env files name it.
/// Its address holds the database's password: it stays in memory, reaches the helper through its environment, and is never
/// logged, stored or shown.
struct StudioDatabaseConnection: Equatable, Sendable {
    /// The variables that hold this database's address (a pooled and a direct one often name the same database).
    var variables: [String]
    var url: String
    var host: String
    var port: Int
    var database: String

    /// On this computer: only there does Studio build a test database.
    var isLocal: Bool { StudioDatabase.loopback.contains(host.lowercased()) }
    /// What the person is shown: neither the user nor the password.
    var shown: String { "\(database) on \(host):\(port)" }
    /// The test database Studio builds beside the project's own, on the same server.
    var testName: String { StudioDatabase.testName(for: database) }
}

/// What the project keeps about its test database (DEC-016): how its tables are made and what it is filled with.
struct StudioTestDatabase: Codable, Equatable, Sendable {
    /// The command that builds the tables, when the person named one; nil = the one found in package.json.
    var migrate: String? = nil
    /// SQL that fills a new test database: the test users' accounts and the records the main screens show.
    var seed: String? = nil
    /// The test users the seed made, as the sign-in service returns them (id, email, name, role): a scenario signs in as one.
    var users: [StudioJSON]? = nil
    /// Where the application looks up the id the sign-in service answers with, as `table.column`; nil when it matches by email only.
    var identity: String? = nil
    /// One sentence on what the seed holds.
    var notes: String? = nil

    var isEmpty: Bool { migrate == nil && seed == nil && users == nil && identity == nil && notes == nil }
}

/// What came of the test database at this start of the server.
struct StudioDatabaseState: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        /// The server runs on the test database.
        case test
        /// The server runs on the project's own database, for the reason given.
        case real(String)
    }

    var status: Status
    /// The project's database, as shown to the person.
    var source: String
    var testName: String
    /// The command that built the tables.
    var migrate: String?
    /// Whether the test database holds the project's seed.
    var seeded = false

    var usesTestDatabase: Bool { status == .test }
}

/// The pure part of the test database (DEC-016): finding the project's database, naming the test one, the command that builds
/// its tables, and the assistant's seed. The session builds it (UIStudioSession+Database.swift) with the helper
/// `markview-ui-studio-database.cjs`.
enum StudioDatabase {
    static let loopback: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]"]
    static let schemes: Set<String> = ["postgres", "postgresql"]
    static let suffix = "_markview_studio"

    // MARK: The project's database

    /// The PostgreSQL databases the env values name, one entry per server and database, in the order of the variables' names.
    static func connections(in values: [(name: String, value: String)]) -> [StudioDatabaseConnection] {
        var found: [StudioDatabaseConnection] = []
        for (name, value) in values.sorted(by: { $0.name < $1.name }) {
            guard let parts = parse(value) else { continue }
            if let index = found.firstIndex(where: { $0.host == parts.host && $0.port == parts.port && $0.database == parts.database }) {
                found[index].variables.append(name)
            } else {
                found.append(StudioDatabaseConnection(variables: [name], url: value, host: parts.host, port: parts.port, database: parts.database))
            }
        }
        // The application's own database first: the one behind a conventional variable, and never before it a database that only
        // tests or administration tools use. The others keep their own addresses.
        func rank(_ connection: StudioDatabaseConnection) -> Int {
            if connection.variables.contains(where: primaryVariables.contains) { return 0 }
            return connection.variables.allSatisfy { name in auxiliaryWords.contains { name.contains($0) } } ? 2 : 1
        }
        return found.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    private static let primaryVariables: Set<String> = ["DATABASE_URL", "POSTGRES_URL", "POSTGRES_PRISMA_URL", "PG_URL", "DB_URL", "PGURL"]
    private static let auxiliaryWords = ["TEST", "ADMIN", "SHADOW", "ANALYTICS", "REPLICA", "READONLY"]

    /// The server and database of a PostgreSQL address; nil for anything else, and for an address without a database.
    static func parse(_ value: String) -> (host: String, port: Int, database: String)? {
        guard let components = URLComponents(string: value.trimmingCharacters(in: .whitespaces)),
              let scheme = components.scheme?.lowercased(), schemes.contains(scheme),
              let host = components.host, !host.isEmpty else { return nil }
        let database = String(components.path.drop { $0 == "/" })
        guard !database.isEmpty, !database.contains("/") else { return nil }
        return (host, components.port ?? 5432, database)
    }

    /// `<database>_markview_studio`, in the characters and the 63-byte length PostgreSQL takes without quoting.
    static func testName(for database: String) -> String {
        var base = String(database.lowercased().unicodeScalars.map { scalar -> Character in
            let allowed = (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57) || scalar == "_"
            return allowed ? Character(scalar) : "_"
        })
        if base.hasSuffix(suffix) { base = String(base.dropLast(suffix.count)) }
        if base.isEmpty { base = "app" }
        return String(base.prefix(63 - suffix.count)) + suffix
    }

    /// `url` with the test database in place of the project's own; the server, the user and the options stay.
    static func testURL(_ url: String, name: String) -> String? {
        guard var components = URLComponents(string: url.trimmingCharacters(in: .whitespaces)), parse(url) != nil else { return nil }
        components.percentEncodedPath = "/" + name
        return components.string
    }

    // MARK: The tables

    /// The command that builds the project's tables: a package script made for it, else the migration tool the project installs.
    /// `runner` is how the project runs its scripts (`npm run`, `pnpm run`…).
    static func migrateCommand(scripts: [String: String], dependencies: Set<String>, runner: String, hasPrismaMigrations: Bool) -> String? {
        let names = ["db:migrate", "migrate", "db:migrate:deploy", "migrate:deploy", "db:deploy", "migrate:up", "migrations:run",
                     "db:migrations", "prisma:migrate", "prisma:deploy", "db:push", "db:setup"]
        if let name = names.first(where: { scripts[$0] != nil }) { return "\(runner) \(name)" }
        let tools = ["prisma migrate deploy", "drizzle-kit migrate", "knex migrate:latest", "typeorm migration:run", "sequelize db:migrate",
                     "node-pg-migrate up", "prisma db push", "drizzle-kit push"]
        let made = scripts.sorted { $0.key < $1.key }.first { script in tools.contains { script.value.contains($0) } }
        if let made { return "\(runner) \(made.key)" }
        if dependencies.contains("prisma") {
            return hasPrismaMigrations ? "npx prisma migrate deploy" : "npx prisma db push --skip-generate"
        }
        if dependencies.contains("drizzle-kit") { return "npx drizzle-kit migrate" }
        return nil
    }

    /// How the project runs a package script, read from the command that starts its server.
    static func scriptRunner(for command: String) -> String {
        let first = command.split(separator: " ").first.map(String.init) ?? ""
        return ["pnpm", "yarn", "bun"].contains(first) ? "\(first) run" : "npm run"
    }

    // MARK: The seed

    /// What ties a test database to the seed it was filled with: a change of the seed or of the command rebuilds it.
    static func mark(seed: String?, migrate: String?) -> String {
        let text = (migrate ?? "") + "\u{1}" + (seed ?? "")
        return String(SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32))
    }

    struct Seed: Equatable {
        var sql: String
        var users: [StudioJSON]
        /// How many entries of `users` were not JSON text of an object.
        var unreadableUsers = 0
        /// `table.column` in which the application looks up the id the sign-in service answers with; empty when it has none.
        var identity = ""
        var notes: String
        /// Why no seed can be written; empty when one was.
        var unsupported: String

        /// The table and column of `identity`; nil when there is none.
        var identityColumn: (table: String, column: String)? {
            let parts = identity.split(separator: ".").map(String.init)
            guard parts.count == 2 || parts.count == 3, let column = parts.last else { return nil }
            return (parts.dropLast().joined(separator: "."), column)
        }
    }

    /// What MarkView tells the assistant when the database has no row for a test user in the column it named.
    static func identityRefusal(_ seed: Seed, missing: [String]) -> String {
        "The sign-in service answers with the `id` of a test user, and you named \(seed.identity) as the column in which the application "
            + "looks that id up, but the seeded database has no row with \(missing.prefix(3).joined(separator: ", ")) in that column. "
            + "Make each `id` in `users` exactly the value your seed puts into \(seed.identity) for that account (not the account's "
            + "own primary key when they differ)."
    }

    static let seedSystem = """
        You prepare test data for UI Studio, MarkView's mock-up of a web application. The application's server reads and writes its \
        own PostgreSQL database. MarkView has made a separate, empty test database with the application's real tables (its migrations \
        ran); the project's own database is not touched. You write the SQL that fills the test database, so that the application's \
        screens open signed in and show data. Read the project's code first: its schema, how sign-in finds the account of the signed-in \
        user, what the main screens read, and any test fixture or seed it already has.

        Rules:
        1. `seed` is plain PostgreSQL: INSERT statements (and SELECT setval or UPDATE where needed), in an order that satisfies the \
           foreign keys. MarkView runs it once in a new database, in one transaction. No CREATE, ALTER, DROP, TRUNCATE, COPY, \\commands, \
           BEGIN or COMMIT. Give explicit ids where other rows refer to them (fixed UUIDs written out, not random ones).
        2. Sign-in is simulated: the application's sign-in service answers with the scenario's test user (an `id` and an `email`) \
           and accepts any password. Follow the sign-in code from that answer to the application's own account: it looks the \
           service's id up in some column (often not the account's primary key: `auth_user_id`, `external_id`, `provider_id`), \
           matches the email, or both. Create the accounts with everything the application checks before it lets a member in: \
           membership, approval, workspace or tenant, role, a set password where it asks for one. Give one test user for each role \
           that sees different screens (an ordinary member first, then an administrator if there is one), three at most. \
           `users` lists them exactly as the sign-in service must answer for them: `id` is the value the application looks up \
           (what your seed puts into that column for the account, a UUID when the column is one), `email`, `name`, `role` (the \
           application's own role name). `identity` names that column as `table.column` (for example `accounts.auth_user_id`); \
           MarkView checks that the seeded database has every `id` there. Leave `identity` empty only when the application \
           finds the account by email alone.
        3. Never write what the application derives from a secret or creates when someone signs in: sessions, tokens, password \
           hashes, encrypted fields. The server runs with test secrets, and the test user signs in through the application's own form.
        4. Fill what the main screens show: realistic, varied, valid records, 8 to 20 per main list, with the relations the screens \
           follow (a person's family, an order's lines). Invented people and companies only; never real personal data, never \
           anything copied from the project's own database.
        5. Use only the tables, columns, types, enumerations and constraints listed in the prompt. Give every NOT NULL column without \
           a default a value. A table that "already has the row" got it from the migrations: use that row (its id) and do not \
           insert it again. When the application cannot work on seeded data at all, leave `seed` empty and say why in `unsupported`.
        6. `notes` is one sentence on what the seed holds.
        """

    static var seedSchema: [String: Any] {
        [
        "type": "object",
        "properties": [
            "seed": ["type": "string", "description": "PostgreSQL statements that fill the new test database"],
            "users": ["type": "array", "items": ["type": "string"],
                      "description": "Each test user as JSON text: {\"id\": …, \"email\": …, \"name\": …, \"role\": …}"],
            "identity": ["type": "string", "description": "table.column in which the application looks up the sign-in service's user id; empty when by email only"],
            "notes": ["type": "string"],
            "unsupported": ["type": "string"]],
        "required": ["seed", "users", "identity", "notes", "unsupported"]]
    }

    static func seedPrompt(appFolder: String, schema: String, routes: [String], failure: (seed: String, error: String)? = nil) -> String {
        var parts = ["Application folder (relative to the project): \(appFolder.isEmpty ? "." : appFolder)",
                     "The test database, as the application's migrations made it:\n" + String(schema.prefix(60_000))]
        if !routes.isEmpty { parts.append("Screens of the application that should show data: " + routes.prefix(20).joined(separator: ", ")) }
        if let failure {
            parts.append("Your previous seed was refused and nothing of it was kept. The reason:\n" + String(failure.error.prefix(1_500))
                         + "\n\nThe seed that failed:\n" + String(failure.seed.prefix(40_000)) + "\n\nReturn the whole corrected seed.")
        } else {
            parts.append("Write the seed for this test database.")
        }
        return parts.joined(separator: "\n\n")
    }

    /// The assistant's seed; nil when the answer cannot be read.
    static func seed(from answer: Any?) -> Seed? {
        guard let object = answer as? [String: Any], let sql = object["seed"] as? String else { return nil }
        let given = (object["users"] as? [String]) ?? []
        let users = given.compactMap { text in StudioJSON(text: text).flatMap { $0.objectValue == nil ? nil : $0 } }
        return Seed(sql: sql.trimmingCharacters(in: .whitespacesAndNewlines), users: users, unreadableUsers: given.count - users.count,
                    identity: (object["identity"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    notes: (object["notes"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    unsupported: (object["unsupported"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Why MarkView will not run a seed; empty when it may. The seed fills a new database and never changes its structure.
    static func problems(of seed: Seed) -> [String] {
        if seed.sql.isEmpty { return [seed.unsupported.isEmpty ? "The seed is empty." : seed.unsupported] }
        var problems: [String] = []
        let bare = withoutLiterals(seed.sql).lowercased()
        let allowed: Set<String> = ["insert", "update", "select", "with", "delete"]
        for statement in bare.split(separator: ";") {
            let word = String(statement.drop { !$0.isLetter && $0 != "\\" }.prefix { $0.isLetter || $0 == "\\" })
            guard !word.isEmpty, !allowed.contains(word) else { continue }
            problems.append("A statement of the seed starts with \(word.uppercased()); it may only insert, update, delete and select rows.")
            break
        }
        if seed.unreadableUsers > 0 { problems.append("\(seed.unreadableUsers) of `users` is not JSON text of an object.") }
        if seed.users.isEmpty { problems.append("`users` names no test user, so no scenario could sign in.") }
        for user in seed.users where user["id"]?.identityKey == nil || user["email"]?.stringValue == nil {
            problems.append("A test user has no `id` or no `email`.")
            break
        }
        if !seed.identity.isEmpty, seed.identity.range(of: #"^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*){1,2}$"#, options: .regularExpression) == nil {
            problems.append("`identity` must be `table.column`, or empty.")
        }
        return problems
    }

    /// `sql` without its quoted text and comments, so that a word inside a value is not taken for a statement.
    static func withoutLiterals(_ sql: String) -> String {
        var result = ""
        var index = sql.startIndex
        func skip(until close: String, from start: String.Index) -> String.Index {
            sql.range(of: close, range: start..<sql.endIndex)?.upperBound ?? sql.endIndex
        }
        while index < sql.endIndex {
            let rest = sql[index...]
            if rest.hasPrefix("--") {
                index = sql[index...].firstIndex(of: "\n") ?? sql.endIndex
            } else if rest.hasPrefix("/*") {
                index = skip(until: "*/", from: sql.index(index, offsetBy: 2))
            } else if rest.hasPrefix("'") {
                var cursor = sql.index(after: index)
                while cursor < sql.endIndex {
                    if sql[cursor] == "'" {
                        let next = sql.index(after: cursor)
                        if next < sql.endIndex, sql[next] == "'" { cursor = sql.index(after: next); continue }
                        cursor = next
                        break
                    }
                    cursor = sql.index(after: cursor)
                }
                result += "''"
                index = cursor
            } else if rest.hasPrefix("$$") {
                index = skip(until: "$$", from: sql.index(index, offsetBy: 2))
                result += "''"
            } else {
                result.append(sql[index])
                index = sql.index(after: index)
            }
        }
        return result
    }

    // MARK: The scenarios' test users

    /// The scenario with a test user the test database has. A scenario saved before the database was filled signs in as a user
    /// its assistant invented, whom the application's own account lookup does not find: it gets the seeded account of the same
    /// role (else the first one), and the steps that typed the old user's email type the new one. Nil when nothing changes.
    static func aligned(_ scenario: StudioScenario, with users: [StudioJSON]) -> StudioScenario? {
        guard let first = users.first else { return nil }
        let old = scenario.role.user
        if let id = old["id"]?.identityKey, users.contains(where: { $0["id"]?.identityKey == id }) { return nil }
        let role = old["role"]?.stringValue
        let user = users.first { role != nil && $0["role"]?.stringValue == role } ?? first
        var next = scenario
        next.role.user = user
        if let typed = old["email"]?.stringValue, !typed.isEmpty, let email = user["email"]?.stringValue {
            next.steps = next.steps.map { step in
                guard step.action == .type, step.text == typed else { return step }
                var step = step
                step.text = email
                return step
            }
        }
        guard next != scenario else { return nil }
        next.revision += 1
        next.updated = Date()
        return next
    }

    // MARK: What the assistant of a scenario is told

    /// The accounts of the test database, for the assistant that changes a scenario: a scenario signs in as one of them.
    static func contextLines(_ database: StudioTestDatabase?, redactor: StudioRedactor) -> [String] {
        guard let users = database?.users, !users.isEmpty else { return [] }
        var lines = ["Test database: the application's server reads its own database, and MarkView gave it a separate test database "
                     + "filled with test data" + ((database?.notes ?? "").isEmpty ? "." : " (\(database?.notes ?? "")).")
                     + " Sign-in works for these accounts only. To sign a scenario in, set `userJSON` to one of them (the same `id` "
                     + "and `email`, exactly) and submit the application's sign-in form with that email and any password:"]
        for user in users.prefix(5) { lines.append("  " + redactor.redact(user).text) }
        return lines
    }
}
