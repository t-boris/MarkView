import Foundation

extension OrganismSecurityAnalyzer {
    struct SecurityRule {
        let id: String
        let category: OrganismSecurityCategory
        let title: String
        let threatMitigated: String
        let summary: String
        let peerKindsProtected: Set<OrganismExternalPeerKind>
        let patterns: [String]
        let exclude: [String]
    }

    static let rules: [SecurityRule] = [
        SecurityRule(
            id: "sec:csp",
            category: .perimeterIsolation,
            title: "Content Security Policy (CSP)",
            threatMitigated: "XSS, Inline Script Injection & Unauthorized Origins",
            summary: "Restricts which scripts, frames, styles, and network origins embedded web surfaces are permitted to execute or contact.",
            peerKindsProtected: [.user, .browser, .networkClient],
            patterns: ["Content-Security-Policy", "default-src 'self'", "script-src 'self'", "frame-ancestors"],
            exclude: []
        ),
        SecurityRule(
            id: "sec:sandbox-origin",
            category: .perimeterIsolation,
            title: "Sandbox & Origin Isolation",
            threatMitigated: "Cross-Origin Hijacking & Untrusted Frame Escape",
            summary: "Isolates untrusted rendered content in null-origin sandboxes and verifies sender origin/source or CORS allowlists before accepting messages.",
            peerKindsProtected: [.user, .browser, .networkClient],
            patterns: [
                "sandbox=\"allow-scripts\"", "setAttribute('sandbox'", "ev.origin ===", "event.origin",
                "allowedOrigin", "CheckOrigin", "Access-Control-Allow-Origin", "CORSMiddleware", "cors(",
            ],
            exclude: []
        ),
        SecurityRule(
            id: "sec:xss-sanitize",
            category: .inputValidation,
            title: "HTML & Content Sanitization",
            threatMitigated: "Cross-Site Scripting (XSS) & Unsafe HTML Injection",
            summary: "Strips unsafe tags, event handlers, and scripts from user- or AI-supplied HTML/Markdown prior to DOM rendering.",
            peerKindsProtected: [.user, .browser, .externalApi],
            patterns: ["DOMPurify", "sanitizeHtml", "sanitize_html", "bleach.clean", "bluemonday", "nh3::clean", "escapeHtml"],
            exclude: []
        ),
        SecurityRule(
            id: "sec:contract-validation",
            category: .inputValidation,
            title: "Bridge & Input Schema Validation",
            threatMitigated: "Malformed Payloads, Command Injection & Contract Bypass",
            summary: "Validates incoming bridge messages, API payloads, and command arguments against strict typed contracts before dispatching to handlers.",
            peerKindsProtected: [.user, .browser, .networkClient, .mcp],
            patterns: [
                "TypedWebBridge", "XRayCommand.parse", "mvBridge.send", "z.object(", "BaseModel",
                "jsonschema", "validator.New()", "validatePayload", "Joi.object(", "ValidationPipe",
            ],
            exclude: []
        ),
        SecurityRule(
            id: "sec:path-containment",
            category: .inputValidation,
            title: "Path Traversal Containment",
            threatMitigated: "Directory Traversal (../) & Arbitrary File Read/Write",
            summary: "Canonicalizes requested paths and strictly rejects escapes outside the authorized workspace root or invalid filenames.",
            peerKindsProtected: [.filesystem, .user, .browser, .mcp],
            patterns: [
                "ProjectPaths.containsStrictly", "isSafeRelativePath", "return .forbidden", "sanitizedName(",
                "os.path.commonpath", "filepath.Clean", "canonicalize",
            ],
            exclude: []
        ),
        SecurityRule(
            id: "sec:auth-access",
            category: .authAccess,
            title: "Authentication & Authorization",
            threatMitigated: "Unauthorized External Access & Privilege Escalation",
            summary: "Verifies caller credentials, bearer/JWT tokens, OAuth sessions, or role/permission checks before allowing privileged operations.",
            peerKindsProtected: [.networkClient, .externalApi, .mcp, .queue],
            patterns: [
                "\"Authorization\"", "Bearer ", "jwt.", "jsonwebtoken", "OAuth", "requireAuth",
                "RequireRole", "middleware.Auth", "verify_token", "HTTPBearer", "APIKeyHeader",
                "get_current_user", "RBAC", "PolicyGuard",
            ],
            exclude: []
        ),
        SecurityRule(
            id: "sec:socket-file-acl",
            category: .authAccess,
            title: "Private Socket & File Permissions (0600/0700)",
            threatMitigated: "Local Privilege Escalation & Unauthorized IPC Snooping",
            summary: "Restricts local Unix sockets, session files, and runtime bridges strictly to the owning user via 0600/0700 POSIX permissions.",
            peerKindsProtected: [.mcp, .filesystem, .subprocess],
            patterns: ["0o600", "0o700", "0600", "0700", "posixPermissions", "PrivateSocket", "chmod("],
            exclude: []
        ),
        SecurityRule(
            id: "sec:secrets-crypto",
            category: .secretsCrypto,
            title: "Keychain, Secrets & Cryptographic Integrity",
            threatMitigated: "Credential Leakage, Plaintext Secrets & Tampering",
            summary: "Stores API keys in OS Keychain / secret vaults and uses cryptographic hashing, HMAC, or password KDFs for integrity.",
            peerKindsProtected: [.externalApi, .database, .networkClient],
            patterns: [
                "SecItemCopyMatching", "SecItemAdd", "Keychain", "kSecClassGenericPassword",
                "SecretManager", "CryptoKit", "SHA256.hash", "HMAC", "bcrypt", "argon2", "pbkdf2",
            ],
            exclude: []
        ),
        SecurityRule(
            id: "sec:tls-https",
            category: .perimeterIsolation,
            title: "TLS / HTTPS Transport Encryption",
            threatMitigated: "Eavesdropping & Man-in-the-Middle (MITM)",
            summary: "Encrypts inbound or outbound network traffic over HTTPS / TLS rather than plaintext transport.",
            peerKindsProtected: [.networkClient, .externalApi],
            patterns: ["https://", "ListenAndServeTLS", "tls.Config", "SSLContext", "rustls", "VersionTLS12", "VersionTLS13"],
            exclude: ["http://localhost", "http://127.0.0.1"]
        ),
        SecurityRule(
            id: "sec:sql-parameterized",
            category: .inputValidation,
            title: "Parameterized SQL Queries",
            threatMitigated: "SQL Injection (SQLi)",
            summary: "Binds query arguments through parameterized placeholders (?, $1) or prepared statements instead of string interpolation.",
            peerKindsProtected: [.database],
            patterns: [
                "sqlite3_bind_", "sqlite3_prepare_v2", "VALUES (?", "VALUES ($1",
                "WHERE id = ?", "WHERE id = $1", "sqlx::query!", "PreparedStatement",
            ],
            exclude: []
        ),
        SecurityRule(
            id: "sec:egress-limits",
            category: .executionEgress,
            title: "Connection Policy, Allowlists & Resource Caps",
            threatMitigated: "SSRF, Data Exfiltration & Resource Exhaustion (DoS)",
            summary: "Enforces explicit host/script allowlists, rate limits, byte caps, or execution timeouts on outbound and inbound requests.",
            peerKindsProtected: [.externalApi, .browser, .networkClient, .subprocess],
            patterns: [
                "ConnectionPolicy", "allowedHosts", "rateLimit", "RateLimiter", "express-rate-limit",
                "slowapi", "maxOutputBytes", "96 * 1024 * 1024", "timeoutSeconds",
            ],
            exclude: []
        ),
        SecurityRule(
            id: "sec:subprocess-log-guards",
            category: .executionEgress,
            title: "Safe Subprocess & Log Sanitization",
            threatMitigated: "Shell Command Injection & Log/Control-Char Injection",
            summary: "Launches OS tools via direct argv arrays (avoiding shell interpolation) and strips control characters from logs and stderr.",
            peerKindsProtected: [.subprocess, .user],
            patterns: ["SubprocessSpec(", "posix_spawn", "sanitizeForLog", "sanitizeForError", "shell=False"],
            exclude: []
        ),
        SecurityRule(
            id: "sec:signature-csrf",
            category: .authAccess,
            title: "Request Signature & CSRF Verification",
            threatMitigated: "Request Forgery (CSRF) & Spoofed Webhooks",
            summary: "Validates cryptographic webhook signatures or anti-CSRF tokens before executing state-changing operations.",
            peerKindsProtected: [.networkClient, .externalApi],
            patterns: ["X-Hub-Signature", "hmac.Equal", "hmac.compare_digest", "verifySignature", "csrf_token", "SameSite=Strict"],
            exclude: []
        ),
    ]
}
