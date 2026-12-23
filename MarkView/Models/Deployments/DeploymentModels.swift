import Foundation

/// A place the project runs: a server reached over SSH, this Mac, or a cloud service reached by its CLI.
/// Stored in `.dde/deployments.json`; it holds no passwords or keys (SSH uses the person's agent and
/// ~/.ssh/config, a cloud CLI its own login). Foundation only, checked in `tools/tests/deployment-models-tests.sh`.
struct DeploymentEnvironment: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case ssh, local, cloud }

    var id: String
    var name: String
    var kind: Kind
    /// SSH: the host name or address (or a Host alias of ~/.ssh/config).
    var host = ""
    var user = ""
    var port = 22
    /// SSH: a key file to use (path only; the key stays where it is).
    var identityFile = ""
    /// Cloud: vercel, fly, heroku, aws, gcloud, azure, kubernetes…
    var provider = ""
    /// Cloud: read-only commands that show the state (run on this Mac with the provider's CLI).
    var cloudCommands: [CloudCommand] = []
    var checks: [DeploymentCheck] = []
    var logSources: [LogSource] = []
    var notes = ""
    /// Databases connected to this environment (nil in files written before they existed).
    var databaseList: [DatabaseTarget]?
    /// Optional GitHub Deployments environment name when it differs from `name` (nil in older files).
    var githubEnvironment: String?
    /// Optional read-only version probe used to observe which revision is serving this environment (nil in older files).
    var versionProbe: DeploymentVersionProbe?
    /// Where in the project this was found ("`.github/workflows/deploy.yml`: host PROD_HOST").
    var evidence: [String] = []

    var databases: [DatabaseTarget] { databaseList ?? [] }

    /// The GitHub Deployments environment name to query for this environment.
    var effectiveGitHubEnvironment: String {
        let explicit = (githubEnvironment ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty { return explicit }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedName.isEmpty ? id : trimmedName
    }

    /// IDs of configured checks marked required for the environment's smoke-check result (DEC-003).
    var requiredSmokeCheckIDs: [String] {
        checks.filter(\.isRequiredSmokeCheck).map(\.id)
    }

    /// `user@host`, as ssh takes it.
    var destination: String { user.isEmpty ? host : "\(user)@\(host)" }

    /// What is wrong with this definition, if anything (empty = fine). Host and user are checked so a
    /// value can never become an option of ssh (`-oProxyCommand=…`).
    var problems: [String] {
        var found: [String] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { found.append("The environment needs a name.") }
        if kind == .ssh { found += sshProblems }
        if kind == .cloud && provider.isEmpty { found.append("A cloud environment needs a provider.") }
        if let probe = versionProbe, probe.isConfigured {
            found.append(contentsOf: probe.problems)
        }
        return found
    }

    private var sshProblems: [String] {
        var found: [String] = []
        if host.isEmpty { found.append("An SSH environment needs a host.") }
        if !host.isEmpty && !Self.isSafeToken(host) { found.append("The host holds characters that are not allowed.") }
        if !user.isEmpty && !Self.isSafeToken(user) { found.append("The user holds characters that are not allowed.") }
        if !(1...65535).contains(port) { found.append("The port must be between 1 and 65535.") }
        if !identityFile.isEmpty && (identityFile.hasPrefix("-") || identityFile.contains("\n")) { found.append("The key file path is not valid.") }
        return found
    }

    /// Letters, digits and `. _ - : @ %`, not starting with `-` (IPv6 and aliases fit).
    static func isSafeToken(_ text: String) -> Bool {
        guard !text.isEmpty, !text.hasPrefix("-") else { return false }
        return text.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "._-:@%".unicodeScalars.contains($0) }
    }

    /// A file-name friendly id from a name.
    static func slug(_ name: String, existing: Set<String> = []) -> String {
        var base = name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        while base.contains("--") { base = base.replacingOccurrences(of: "--", with: "-") }
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if base.isEmpty { base = "environment" }
        var candidate = base, n = 2
        while existing.contains(candidate) { candidate = "\(base)-\(n)"; n += 1 }
        return candidate
    }
}

/// A database the person connected to an environment. It names where the URL is read from, never the URL itself.
struct DatabaseTarget: Codable, Identifiable, Equatable, Sendable {
    enum Source: String, Codable, Sendable { case envFile, keychain }

    var id: String
    var title: String
    var source: Source
    /// envFile: the file relative to the project folder (`.env`, `apps/api/.env.production`).
    var file = ""
    /// envFile: the variable (`DATABASE_URL`).
    var key = ""
}

struct CloudCommand: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var command: String
}

struct DeploymentCheck: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case systemd, docker, port, http, postgres, redis, mysql, command }

    var id: String
    var title: String
    var kind: Kind
    /// systemd: the unit; docker: the container; port: `host:port` (host defaults to localhost); http: the URL;
    /// postgres / redis / mysql: optional `-h host`-style arguments; command: a read-only command.
    var target: String = ""
    /// http: the status codes that count (`200`, `2xx`; empty = any 2xx or 3xx); command: text the output must hold.
    var expect = ""
    /// Whether this check is required for the environment's smoke-check result (DEC-003; nil in older files = false).
    var requiredForSmoke: Bool?

    var isRequiredSmokeCheck: Bool {
        get { requiredForSmoke ?? false }
        set { requiredForSmoke = newValue ? true : nil }
    }
}

/// Configurable read-only version probe used to observe which revision is serving an environment (REQ-001 AC #2).
struct DeploymentVersionProbe: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case http
        case command

        var displayTitle: String {
            switch self {
            case .http: return "HTTP GET"
            case .command: return "Read-only command"
            }
        }
    }

    var kind: Kind = .http
    /// http: GET URL (e.g. https://staging.example.com/version); command: a read-only shell command.
    var target: String = ""
    /// Optional dot-separated JSON key path (e.g. "revision" or "build.sha"); empty reads plain text or common JSON fields.
    var jsonPath: String = ""
    /// http: optional HTTP response header name (e.g. "X-App-Revision") to read instead of the body.
    var header: String = ""
    /// Optional regular expression (capture group 1 or whole match) to extract the revision string.
    var pattern: String = ""

    var isConfigured: Bool {
        !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Syntax and safety validation for a configured probe. Command read-only policy is enforced at execution time
    /// so non-read-only commands never run unattended.
    var problems: [String] {
        guard isConfigured else { return [] }
        var found: [String] = []
        let trimmedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.holdsLineBreak(trimmedTarget) {
            found.append("The version probe target cannot contain line breaks.")
        }
        if Self.holdsLineBreak(header) {
            found.append("The version probe header name is not valid.")
        }
        if Self.holdsLineBreak(jsonPath) {
            found.append("The version probe JSON path is not valid.")
        }
        if kind == .http, let problem = Self.urlProblem(trimmedTarget) { found.append(problem) }
        if let patternProblem { found.append(patternProblem) }
        return found
    }

    private static func holdsLineBreak(_ text: String) -> Bool {
        text.contains("\n") || text.contains("\r") || text.contains("\0")
    }

    private static func urlProblem(_ target: String) -> String? {
        if target.hasPrefix("-") { return "The version probe URL is not valid." }
        if let url = URL(string: target),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           let host = url.host, !host.isEmpty {
            return nil
        }
        return "An HTTP version probe needs an http:// or https:// URL."
    }

    private var patternProblem: String? {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, (try? NSRegularExpression(pattern: trimmed)) == nil else { return nil }
        return "The version probe regular expression is not valid."
    }
}

struct LogSource: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    /// A command that prints the log (it must be read-only: `journalctl -u app -n 200 --no-pager`).
    var command: String
}

/// The payload of `.dde/deployments.json`; `SchemaVersionedStore` carries its version.
struct DeploymentsFile: Codable, Equatable {
    var environments: [DeploymentEnvironment] = []
}
