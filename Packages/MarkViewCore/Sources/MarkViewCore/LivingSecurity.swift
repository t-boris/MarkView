import Foundation

/// The security layer of the Living map: which blocks hold a guard, and for every block that takes input from outside
/// whether a guard stands in it or next to it. Read from the words of the code, so it says what is written, not what
/// is proven.
public struct LivingSecurity: Codable, Equatable, Sendable {
    public struct Control: Codable, Equatable, Sendable {
        public let title: String
        public let threat: String
        /// The blocks whose lines hold the guard.
        public let bricks: [Int]
    }

    public enum Status: Int, Codable, Sendable {
        /// No guard in the block or in the blocks it calls and is called by.
        case exposed
        /// A guard one call away.
        case partial
        /// A guard in the block itself.
        case guarded
    }

    public struct Boundary: Codable, Equatable, Sendable {
        public let brick: Int
        /// What makes it a boundary, e.g. "receives: Web bridge".
        public let takes: String
        public let status: Status
        /// Indexes into `controls`.
        public let controls: [Int]
    }

    public var controls: [Control] = []
    public var boundaries: [Boundary] = []

    struct Rule {
        let title: String
        let threat: String
        let patterns: [String]
        var exclude: [String] = []
    }

    public static func analyze(_ map: LivingMap, lines: (String) -> [String]) -> LivingSecurity {
        var holds = Array(repeating: [Int](), count: rules.count)
        var guards: [Int: Set<Int>] = [:]
        var file = -1
        var source: [String] = []
        for index in map.bricks.indices.sorted(by: { map.bricks[$0].file < map.bricks[$1].file }) {
            let brick = map.bricks[index]
            if brick.file != file {
                file = brick.file
                source = lines(map.files[file])
            }
            let first = max(1, brick.line)
            let last = min(source.count, brick.end)
            guard first <= last else { continue }
            let body = source[(first - 1)..<last].filter(isCode)
            let text = body.joined(separator: "\n")
            for (number, rule) in rules.enumerated() where OrganismTextScan.containsAny(text, rule.patterns) {
                guard rule.exclude.isEmpty || body.contains(where: {
                    OrganismTextScan.containsAny($0, rule.patterns) && !OrganismTextScan.containsAny($0, rule.exclude)
                }) else { continue }
                holds[number].append(index)
                guards[index, default: []].insert(number)
            }
        }
        var result = LivingSecurity()
        var position: [Int: Int] = [:]
        for (number, rule) in rules.enumerated() where !holds[number].isEmpty {
            position[number] = result.controls.count
            result.controls.append(.init(title: rule.title, threat: rule.threat, bricks: holds[number].sorted()))
        }
        var near: [Int: Set<Int>] = [:]
        for link in map.reach {
            near[link.from, default: []].insert(link.to)
            near[link.to, default: []].insert(link.from)
        }
        for index in map.bricks.indices {
            guard let takes = entrance(map.bricks[index], in: map) else { continue }
            var found = guards[index] ?? []
            var status = found.isEmpty ? Status.exposed : .guarded
            if found.isEmpty {
                for other in near[index] ?? [] { found.formUnion(guards[other] ?? []) }
                if !found.isEmpty { status = .partial }
            }
            result.boundaries.append(.init(brick: index, takes: takes, status: status,
                                           controls: found.compactMap { position[$0] }.sorted()))
        }
        result.boundaries.sort { ($0.status.rawValue, $0.brick) < ($1.status.rawValue, $1.brick) }
        return result
    }

    private static func isCode(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && !["//", "#", "/*", "*"].contains { trimmed.hasPrefix($0) }
    }

    /// A handler a web framework finds by the file it lives in: `GET` in `app/api/items/route.ts`.
    private static func fileRoute(_ brick: LivingMap.Brick, in map: LivingMap) -> String? {
        guard ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].contains(brick.name) else { return nil }
        var parts = map.files[brick.file].split(separator: "/").map(String.init)
        guard let file = parts.popLast(), ["route.ts", "route.tsx", "route.js", "route.jsx"].contains(file),
              let app = parts.firstIndex(of: "app") else { return nil }
        return "receives HTTP \(brick.name) /" + parts[(app + 1)...].joined(separator: "/")
    }

    /// A block that waits for something sent from outside its process: a route, a message, a topic.
    private static func entrance(_ brick: LivingMap.Brick, in map: LivingMap) -> String? {
        if let route = fileRoute(brick, in: map) { return route }
        let outward = [0, 1, 2, 3, 5]
        let waits = brick.signals.filter { !$0.sends && outward.contains($0.channel) }
        guard let first = waits.first else { return nil }
        let carriers = ["Web bridge", "HTTP", "gRPC", "Message bus", "Storage", "IPC and queues"]
        return "receives " + carriers[first.channel] + " " + first.name
    }

    static let rules: [Rule] = [
        Rule(title: "Content Security Policy (CSP)",
             threat: "XSS, Inline Script Injection & Unauthorized Origins",
             patterns: ["Content-Security-Policy", "default-src 'self'", "script-src 'self'", "frame-ancestors"]),
        Rule(title: "Sandbox & Origin Isolation",
             threat: "Cross-Origin Hijacking & Untrusted Frame Escape",
             patterns: [
            "sandbox=\"allow-scripts\"", "setAttribute('sandbox'", "ev.origin ===", "event.origin",
            "allowedOrigin", "CheckOrigin", "Access-Control-Allow-Origin", "CORSMiddleware", "cors(",
        ]),
        Rule(title: "HTML & Content Sanitization",
             threat: "Cross-Site Scripting (XSS) & Unsafe HTML Injection",
             patterns: ["DOMPurify", "sanitizeHtml", "sanitize_html", "bleach.clean", "bluemonday", "nh3::clean", "escapeHtml"]),
        Rule(title: "Bridge & Input Schema Validation",
             threat: "Malformed Payloads, Command Injection & Contract Bypass",
             patterns: [
            "TypedWebBridge", "XRayCommand.parse", "mvBridge.send", "z.object(", "BaseModel",
            "jsonschema", "validator.New()", "validatePayload", "Joi.object(", "ValidationPipe",
        ]),
        Rule(title: "Path Traversal Containment",
             threat: "Directory Traversal (../) & Arbitrary File Read/Write",
             patterns: [
            "ProjectPaths.containsStrictly", "isSafeRelativePath", "return .forbidden", "sanitizedName(",
            "os.path.commonpath", "filepath.Clean", "canonicalize",
        ]),
        Rule(title: "Authentication & Authorization",
             threat: "Unauthorized External Access & Privilege Escalation",
             patterns: [
            "\"Authorization\"", "Bearer ", "jwt.", "jsonwebtoken", "OAuth", "requireAuth",
            "RequireRole", "middleware.Auth", "verify_token", "HTTPBearer", "APIKeyHeader",
            "get_current_user", "RBAC", "PolicyGuard", "authorize(", "requireUser", "requireSession", "requireMember",
            "memberCan(", "getServerSession", "getCurrentUser", "currentUser(", "hasPermission", "checkPermission",
        ]),
        Rule(title: "Private Socket & File Permissions (0600/0700)",
             threat: "Local Privilege Escalation & Unauthorized IPC Snooping",
             patterns: ["0o600", "0o700", "0600", "0700", "posixPermissions", "PrivateSocket", "chmod("]),
        Rule(title: "Keychain, Secrets & Cryptographic Integrity",
             threat: "Credential Leakage, Plaintext Secrets & Tampering",
             patterns: [
            "SecItemCopyMatching", "SecItemAdd", "Keychain", "kSecClassGenericPassword",
            "SecretManager", "CryptoKit", "SHA256.hash", "HMAC", "bcrypt", "argon2", "pbkdf2",
        ]),
        Rule(title: "TLS / HTTPS Transport Encryption",
             threat: "Eavesdropping & Man-in-the-Middle (MITM)",
             patterns: ["https://", "ListenAndServeTLS", "tls.Config", "SSLContext", "rustls", "VersionTLS12", "VersionTLS13"],
             exclude: ["http://localhost", "http://127.0.0.1"]),
        Rule(title: "Parameterized SQL Queries",
             threat: "SQL Injection (SQLi)",
             patterns: [
            "sqlite3_bind_", "sqlite3_prepare_v2", "VALUES (?", "VALUES ($1",
            "WHERE id = ?", "WHERE id = $1", "sqlx::query!", "PreparedStatement",
        ]),
        Rule(title: "Connection Policy, Allowlists & Resource Caps",
             threat: "SSRF, Data Exfiltration & Resource Exhaustion (DoS)",
             patterns: [
            "ConnectionPolicy", "allowedHosts", "rateLimit", "RateLimiter", "express-rate-limit",
            "slowapi", "maxOutputBytes", "96 * 1024 * 1024", "timeoutSeconds",
        ]),
        Rule(title: "Safe Subprocess & Log Sanitization",
             threat: "Shell Command Injection & Log/Control-Char Injection",
             patterns: ["SubprocessSpec(", "posix_spawn", "sanitizeForLog", "sanitizeForError", "shell=False"]),
        Rule(title: "Request Signature & CSRF Verification",
             threat: "Request Forgery (CSRF) & Spoofed Webhooks",
             patterns: ["X-Hub-Signature", "hmac.Equal", "hmac.compare_digest", "verifySignature", "csrf_token", "SameSite=Strict"]),
    ]
}
