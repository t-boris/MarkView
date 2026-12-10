import Foundation

/// Statically analyzes production source files to identify concrete security controls,
/// map which modules and external boundaries each control protects, and flag unprotected
/// external access boundaries (DEC-019).
public enum OrganismSecurityAnalyzer {

    private struct SecurityRule {
        let id: String
        let category: OrganismSecurityCategory
        let title: String
        let threatMitigated: String
        let summary: String
        let peerKindsProtected: Set<OrganismExternalPeerKind>
        let patterns: [String]
        let exclude: [String]
    }

    private static let rules: [SecurityRule] = [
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

    /// Analyzes the codebase's production files and external boundaries to produce a complete
    /// evidence-backed `OrganismSecurityPosture` (DEC-019).
    public static func analyze(
        model: OrganismProgramModel,
        files: [String: String],
        externalExchanges: [OrganismExternalExchange]
    ) -> OrganismSecurityPosture {
        let sortedFiles = model.files.sorted { $0.filePath < $1.filePath }
        var detectedControls: [OrganismSecurityControl] = []
        var controlsById: [String: OrganismSecurityControl] = [:]
        var ruleById: [String: SecurityRule] = [:]

        for rule in rules {
            ruleById[rule.id] = rule
            var evidence: [OrganismExchangeEvidence] = []
            var moduleIds: [String] = []
            var seenModules = Set<String>()
            var seenLines = Set<String>()

            for file in sortedFiles {
                guard let text = files[file.filePath], !text.isEmpty,
                      rule.patterns.contains(where: { text.contains($0) }) else { continue }
                let lines = RevisionFileContent.normalizedLines(text)
                var fileMatched = false
                for (idx, rawLine) in lines.enumerated() {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("#")
                        || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") {
                        continue
                    }
                    if rule.exclude.contains(where: { trimmed.contains($0) }) { continue }
                    guard rule.patterns.contains(where: { trimmed.contains($0) }) else { continue }
                    fileMatched = true
                    let lineKey = "\(file.filePath):\(idx + 1)"
                    if evidence.count < 6 && seenLines.insert(lineKey).inserted {
                        let snippet = trimmed.count > 140 ? String(trimmed.prefix(137)) + "..." : trimmed
                        evidence.append(OrganismExchangeEvidence(filePath: file.filePath, line: idx + 1, snippet: snippet))
                    }
                }
                if fileMatched && seenModules.insert(file.moduleId).inserted {
                    moduleIds.append(file.moduleId)
                }
            }

            guard !evidence.isEmpty && !moduleIds.isEmpty else { continue }
            let modSet = Set(moduleIds)
            // Link control to external boundaries whose peerKind matches and whose connected modules (or codebase perimeter) are guarded.
            let coveredExchanges = externalExchanges.filter { ex in
                guard rule.peerKindsProtected.contains(ex.peerKind) else { return false }
                return ex.connectedModuleIds.contains(where: { modSet.contains($0) })
            }.map(\.id)

            let control = OrganismSecurityControl(
                id: rule.id,
                category: rule.category,
                title: rule.title,
                threatMitigated: rule.threatMitigated,
                summary: rule.summary,
                moduleIds: moduleIds,
                protectedExchangeIds: coveredExchanges,
                evidence: evidence
            )
            detectedControls.append(control)
            controlsById[control.id] = control
        }

        // Assess every external boundary based on directly matching security controls.
        var assessments: [OrganismBoundarySecurityAssessment] = []
        var protectedCount = 0
        var partialCount = 0
        var exposedCount = 0
        var exposedModules = Set<String>()

        for ex in externalExchanges {
            let exModSet = Set(ex.connectedModuleIds)
            let directControls = detectedControls.filter { ctrl in
                guard let rule = ruleById[ctrl.id], rule.peerKindsProtected.contains(ex.peerKind) else { return false }
                return ctrl.moduleIds.contains(where: { exModSet.contains($0) })
            }
            // Also check global perimeter controls (e.g. CSP/sandbox in editor resources protecting user/browser)
            let perimeterControls: [OrganismSecurityControl]
            if directControls.isEmpty && (ex.peerKind == .user || ex.peerKind == .browser) {
                perimeterControls = detectedControls.filter { ctrl in
                    ctrl.category == .perimeterIsolation && (ruleById[ctrl.id]?.peerKindsProtected.contains(ex.peerKind) ?? false)
                }
            } else {
                perimeterControls = []
            }
            let effectiveControls = directControls.isEmpty ? perimeterControls : directControls
            let controlIds = effectiveControls.map(\.id)
            let status = evaluateBoundaryStatus(exchange: ex, controls: effectiveControls)

            let gap: String?
            switch status {
            case .protected:
                protectedCount += 1
                gap = nil
            case .partial:
                partialCount += 1
                gap = gapDescription(for: ex, controls: effectiveControls, isExposed: false)
            case .exposed:
                exposedCount += 1
                for mid in ex.connectedModuleIds { exposedModules.insert(mid) }
                gap = gapDescription(for: ex, controls: effectiveControls, isExposed: true)
            }

            assessments.append(OrganismBoundarySecurityAssessment(
                exchangeId: ex.id,
                peerName: ex.peerName,
                peerKind: ex.peerKind,
                direction: ex.direction,
                status: status,
                controlIds: controlIds,
                connectedModuleIds: ex.connectedModuleIds,
                gapSummary: gap
            ))
        }

        // Sort assessments: exposed first, then partial, then protected.
        let statusRank: [OrganismBoundaryProtectionStatus: Int] = [.exposed: 0, .partial: 1, .protected: 2]
        assessments.sort { lhs, rhs in
            let lr = statusRank[lhs.status] ?? 9
            let rr = statusRank[rhs.status] ?? 9
            return lr != rr ? lr < rr : lhs.peerName < rhs.peerName
        }

        // Back-populate protectedExchangeIds for any global perimeter controls matched above.
        for idx in detectedControls.indices {
            let cid = detectedControls[idx].id
            let covered = assessments.filter { $0.controlIds.contains(cid) }.map(\.exchangeId)
            detectedControls[idx].protectedExchangeIds = covered
            controlsById[cid] = detectedControls[idx]
        }

        let guardedModuleIds = Array(Set(detectedControls.flatMap(\.moduleIds))).sorted()
        let exposedModuleIds = Array(exposedModules).sorted()

        let summary: String
        if externalExchanges.isEmpty {
            summary = detectedControls.isEmpty
                ? "No external boundaries or explicit security controls detected statically."
                : "\(detectedControls.count) security \(detectedControls.count == 1 ? "control" : "controls") across \(guardedModuleIds.count) \(guardedModuleIds.count == 1 ? "module" : "modules")."
        } else {
            summary = "\(detectedControls.count) security \(detectedControls.count == 1 ? "control" : "controls") across \(guardedModuleIds.count) modules · \(protectedCount)/\(externalExchanges.count) boundaries protected" +
                (partialCount > 0 ? ", \(partialCount) partial" : "") +
                (exposedCount > 0 ? ", \(exposedCount) exposed" : "") + "."
        }

        return OrganismSecurityPosture(
            controls: detectedControls,
            boundaryAssessments: assessments,
            protectedBoundaryCount: protectedCount,
            partialBoundaryCount: partialCount,
            exposedBoundaryCount: exposedCount,
            guardedModuleIds: guardedModuleIds,
            exposedModuleIds: exposedModuleIds,
            summary: summary
        )
    }

    private static func evaluateBoundaryStatus(
        exchange: OrganismExternalExchange,
        controls: [OrganismSecurityControl]
    ) -> OrganismBoundaryProtectionStatus {
        guard !controls.isEmpty else { return .exposed }
        let categories = Set(controls.map(\.category))
        switch exchange.peerKind {
        case .networkClient:
            if categories.contains(.authAccess) || controls.count >= 2 { return .protected }
            return .partial
        case .externalApi:
            if controls.count >= 2 || categories.contains(.authAccess) || categories.contains(.secretsCrypto) { return .protected }
            return .partial
        case .user, .browser:
            if controls.count >= 2 || categories.contains(.inputValidation) { return .protected }
            return .partial
        case .database, .filesystem, .mcp, .queue, .subprocess:
            return .protected
        }
    }

    private static func gapDescription(
        for ex: OrganismExternalExchange,
        controls: [OrganismSecurityControl],
        isExposed: Bool
    ) -> String {
        if isExposed {
            switch ex.peerKind {
            case .networkClient:
                return "No authentication, origin/CORS check, TLS, or input schema guard detected on connected handler modules."
            case .externalApi:
                return "Outbound external API calls detected without explicit credential vaulting, TLS enforcement, or egress allowlist."
            case .database:
                return "Database access detected without explicit parameterized query bindings or secret management in connected modules."
            case .filesystem:
                return "Filesystem access detected without explicit path-traversal containment or private POSIX file permissions."
            case .mcp, .queue:
                return "IPC / agent channel exposed without explicit authentication, schema validation, or 0600 socket permissions."
            case .subprocess:
                return "Subprocess execution detected without explicit argument-array guard, timeout cap, or output limit."
            case .user, .browser:
                return "User/browser input surface detected without explicit CSP, HTML sanitization, or bridge contract validation."
            }
        }
        let existing = controls.map(\.title).joined(separator: ", ")
        switch ex.peerKind {
        case .networkClient:
            return "Has \(existing), but no explicit authentication / authorization or rate-limit guard was detected statically."
        case .externalApi:
            return "Has \(existing), but no explicit credential vault (Keychain/SecretManager) or egress allowlist was detected on this module."
        default:
            return "Has \(existing); consider adding layered input validation or access control on this boundary."
        }
    }
}
