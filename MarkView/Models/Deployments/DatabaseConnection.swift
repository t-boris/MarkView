import Foundation

// The connection URL holds a password; see DatabaseExplorer.swift for how it is handled.

// MARK: - Connection URL

/// A parsed `postgres://user:password@host:port/db?sslmode=require`. Printing it never shows the password.
struct DatabaseURL: CustomStringConvertible {
    var host: String
    var port: Int?
    var user: String
    var password: String
    var database: String
    var sslmode: String
    var channelBinding: String
    var options: String

    static func looksLikePostgres(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.hasPrefix("postgres://") || lower.hasPrefix("postgresql://")
    }

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.looksLikePostgres(trimmed), let schemeEnd = trimmed.range(of: "://") else { return nil }
        let rest = String(trimmed[schemeEnd.upperBound...])
        let (address, query) = Self.cut(rest, at: rest.firstIndex(of: "?"))
        // The password may hold a "/" only when it is percent-encoded, so the first "/" after the last "@" starts the path.
        let searchFrom = address.lastIndex(of: "@").map { address.index(after: $0) } ?? address.startIndex
        let (authority, path) = Self.cut(address, at: address[searchFrom...].firstIndex(of: "/"))
        let (userInfo, hostPart) = authority.lastIndex(of: "@").map { Self.cut(authority, at: $0) } ?? ("", authority)
        let (user, password) = Self.cut(userInfo, at: userInfo.firstIndex(of: ":"))
        self.user = user.removingPercentEncoding ?? user
        self.password = password.removingPercentEncoding ?? password
        self.database = path.removingPercentEncoding ?? path
        (self.host, self.port) = Self.hostAndPort(hostPart)
        (self.sslmode, self.channelBinding, self.options) = ("", "", "")
        apply(query: query)
        guard !host.isEmpty else { return nil }
        guard [host, self.user, database, sslmode, channelBinding, options, self.password].allSatisfy({ !$0.contains("\n") && !$0.contains("\0") }) else { return nil }
    }

    /// The text on each side of the character at `index`; all of it on the first side when there is none.
    private static func cut(_ text: String, at index: String.Index?) -> (String, String) {
        guard let index else { return (text, "") }
        return (String(text[..<index]), String(text[text.index(after: index)...]))
    }

    /// `host`, `host:port` or `[ipv6]:port`.
    private static func hostAndPort(_ text: String) -> (String, Int?) {
        if text.hasPrefix("["), let close = text.firstIndex(of: "]") {
            let after = text[text.index(after: close)...]
            return (String(text[text.index(after: text.startIndex)..<close]), after.hasPrefix(":") ? Int(after.dropFirst()) : nil)
        }
        guard let colon = text.lastIndex(of: ":") else { return (text, nil) }
        return (String(text[..<colon]), Int(text[text.index(after: colon)...]))
    }

    /// The settings after "?". `host` and `port` there count only when the address did not give them.
    private mutating func apply(query: String) {
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "sslmode": sslmode = parts[1]
            case "channel_binding": channelBinding = parts[1]
            case "options": options = parts[1]
            case "host": if host.isEmpty { host = parts[1] }
            case "port": if port == nil { port = Int(parts[1]) }
            default: break
            }
        }
    }

    /// `postgresql://user@host:5432/db`: what is safe to show.
    var redacted: String {
        "postgresql://" + (user.isEmpty ? "" : user + "@") + (host.contains(":") ? "[\(host)]" : host) + (port.map { ":\($0)" } ?? "") + (database.isEmpty ? "" : "/" + database)
    }

    var description: String { redacted }

    /// The settings, one per line, in the order the `psql` script reads them.
    var stdinHeader: String {
        [host, port.map(String.init) ?? "", user, password, database, sslmode, channelBinding, options].joined(separator: "\n") + "\n"
    }

    /// Text with this connection's password (and any form of the URL) taken out.
    func scrub(_ text: String) -> String {
        var out = text
        if password.count >= 3 {
            let encoded = password.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? password
            for secret in Set([password, encoded]) { out = out.replacingOccurrences(of: secret, with: "••••") }
        }
        return out
    }
}

// MARK: - .env files

enum EnvFile {
    /// `KEY=value` lines (also `export KEY=value`, quoted values, trailing comments on unquoted ones).
    static func parse(_ text: String) -> [(key: String, value: String)] {
        text.split(whereSeparator: \.isNewline).compactMap { entry(String($0)) }
    }

    private static func entry(_ raw: String) -> (key: String, value: String)? {
        var line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("#") { return nil }
        if line.hasPrefix("export ") { line = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
        return (key, value(String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)))
    }

    /// What stands between the quotes, or the unquoted text without its trailing comment.
    private static func value(_ text: String) -> String {
        if let first = text.first, first == "\"" || first == "'", let close = text.dropFirst().lastIndex(of: first) {
            return String(text[text.index(after: text.startIndex)..<close])
        }
        guard let hash = text.range(of: " #") else { return text }
        return String(text[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces)
    }
}

/// A PostgreSQL URL found in a project file. Only the redacted form is kept.
struct DatabaseCandidate: Identifiable, Equatable {
    var id: String { file + "#" + key }
    let file: String
    let key: String
    let redacted: String
    /// A placeholder (`user:password@localhost`, an `.env.example` file): probably not a real database.
    let looksLikeExample: Bool
}

enum DatabaseCandidates {
    /// `.env*` files in the project folder and one folder below it, and the PostgreSQL URLs they hold.
    static func scan(root: URL) -> [DatabaseCandidate] {
        folders(of: root).flatMap { candidates(in: $0.url, prefix: $0.prefix) }
    }

    /// The project folder and its folders, without those that hold dependencies and builds.
    private static func folders(of root: URL) -> [(url: URL, prefix: String)] {
        var folders: [(url: URL, prefix: String)] = [(root, "")]
        // A project folder that cannot be listed has no folders below it to look into; its own files are still read.
        let children = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for child in children.sorted(by: { $0.path < $1.path }) where (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if ["node_modules", "build", "dist", "vendor", "Pods", "venv", ".venv"].contains(child.lastPathComponent) { continue }
            folders.append((child, child.lastPathComponent + "/"))
        }
        return folders
    }

    private static func candidates(in folder: URL, prefix: String) -> [DatabaseCandidate] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        let envFiles = names.sorted().filter { $0 == ".env" || $0.hasPrefix(".env.") || $0.hasSuffix(".env") }
        return envFiles.flatMap { name in candidates(inFile: folder.appendingPathComponent(name), as: prefix + name) }
    }

    /// The PostgreSQL URLs of one `.env` file; none for a file that is not a readable text file of a sensible size.
    private static func candidates(inFile url: URL, as relative: String) -> [DatabaseCandidate] {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let text = try? String(contentsOf: url, encoding: .utf8), text.utf8.count < 256 * 1024 else { return [] }
        return EnvFile.parse(text).compactMap { key, value in
            guard let parsed = DatabaseURL(value) else { return nil }
            return DatabaseCandidate(file: relative, key: key, redacted: parsed.redacted,
                                     looksLikeExample: looksLikeExample(parsed, fileName: url.lastPathComponent))
        }
    }

    private static func looksLikeExample(_ url: DatabaseURL, fileName: String) -> Bool {
        ["example", "sample", "template"].contains { fileName.contains($0) }
            || ["password", "pass", "changeme", "your-password", "xxxx"].contains(url.password.lowercased())
            || url.host.contains("<") || url.host.contains("{")
    }

    /// The URL a target points at, read now.
    static func resolve(_ target: DatabaseTarget, root: URL?, keychain: (String) -> String?) -> Result<DatabaseURL, DatabaseProblem> {
        switch target.source {
        case .keychain:
            guard let text = keychain(target.id), let url = DatabaseURL(text) else { return .failure(.noURL("The connection string is not in the Keychain. Connect the database again.")) }
            return .success(url)
        case .envFile:
            guard let root else { return .failure(.noURL("No project folder is open.")) }
            let path = (target.file as NSString).standardizingPath
            guard !path.hasPrefix("/"), !path.hasPrefix("..") else { return .failure(.noURL("The file \(target.file) is outside the project.")) }
            let url = root.appendingPathComponent(path)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return .failure(.noURL("\(target.file) cannot be read.")) }
            guard let value = EnvFile.parse(text).last(where: { $0.key == target.key })?.value else { return .failure(.noURL("\(target.key) is not in \(target.file).")) }
            guard let parsed = DatabaseURL(value) else { return .failure(.noURL("\(target.key) in \(target.file) is not a PostgreSQL connection URL.")) }
            return .success(parsed)
        }
    }
}

enum DatabaseProblem: Error, Equatable {
    case noURL(String)
    case noPsql
    case failed(String)
    case timedOut
    case blocked(String)

    var message: String {
        switch self {
        case .noURL(let text), .failed(let text), .blocked(let text): return text
        case .noPsql: return "psql is not installed where the query runs. On this Mac: brew install libpq"
        case .timedOut: return "The database did not answer in time. A Neon database that was idle needs a few seconds to wake up: try again."
        }
    }
}
