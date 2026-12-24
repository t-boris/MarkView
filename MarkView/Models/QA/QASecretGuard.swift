import Foundation

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-017): credential and secret scrubbing.
// Foundation only so pure tests and app-hosted tests both exercise these exact types.

/// Keeps credentials, session tokens, and sensitive inputs out of recorded steps and exported Playwright files (REQ-001).
enum QASecretGuard {
    static let defaultUsernameEnv = "QA_USERNAME"
    static let defaultPasswordEnv = "QA_PASSWORD"

    private static let sensitiveQueryKeys: Set<String> = [
        "token", "access_token", "id_token", "refresh_token", "auth", "authorization",
        "key", "api_key", "apikey", "secret", "password", "passwd", "pwd",
        "session", "session_id", "sessionid", "sid", "jwt", "code", "sig", "signature"
    ]

    private static let sensitiveFieldPatterns: [String] = [
        "password", "passwd", "passcode", "secret", "token", "api[_-]?key",
        "apikey", "cvv", "cvc", "csc", "card[_-]?number", "cc-number", "cc-csc",
        "private[_-]?key", "auth[_-]?code", "otp", "pin"
    ]

    /// High-confidence secret formats that must never be written into generated Playwright files, nor into a Cockpit run's
    /// conversation with its supervisor (`CockpitConversation.secretPatterns`).
    static let leakedSecretPatterns: [(label: String, pattern: String)] = [
        ("Bearer token", #"(?i)Bearer\s+[A-Za-z0-9._\-]{16,}"#),
        ("JWT token", #"eyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#),
        ("GitHub token", #"\b(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b"#),
        ("AWS access key", #"\bAKIA[0-9A-Z]{16}\b"#),
        ("API key prefix", #"\b(sk|pk)_(live|test)_[A-Za-z0-9]{16,}\b"#),
        ("OpenAI-style key", #"\bsk-[A-Za-z0-9]{20,}\b"#),
        ("Private key block", #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#),
        ("URL embedded credentials", #"https?://[^/\s:@]+:[^/\s@]+@"#),
        ("Raw credential placeholder", #"\{\{(username|password)\}\}"#)
    ]

    static func isValidEnvVarName(_ name: String) -> Bool {
        name.range(of: "^[A-Z][A-Z0-9_]{1,63}$", options: .regularExpression) != nil
    }

    static func isSensitiveFieldName(_ name: String?) -> Bool {
        guard let name, !name.isEmpty else { return false }
        let lower = name.lowercased()
        return sensitiveFieldPatterns.contains { pattern in
            lower.range(of: pattern, options: .regularExpression) != nil
        }
    }

    static func suggestedEnvVarName(forField name: String?, defaultName: String = "QA_SECRET") -> String {
        guard let name, !name.isEmpty else { return defaultName }
        if let conventional = conventionalEnvVarName(forField: name.lowercased()) { return conventional }
        let cleaned = envIdentifier(from: name)
        if cleaned.isEmpty { return defaultName }
        let candidate = cleaned.hasPrefix("QA_") ? cleaned : "QA_\(cleaned)"
        return String(candidate.prefix(48))
    }

    private static func conventionalEnvVarName(forField lower: String) -> String? {
        if lower.contains("pass") { return defaultPasswordEnv }
        if lower.contains("user") || lower.contains("email") || lower.contains("login") { return defaultUsernameEnv }
        return nil
    }

    /// The name in capitals and digits, every run of anything else replaced by one underscore, none at either end.
    private static func envIdentifier(from name: String) -> String {
        var cleaned = ""
        for scalar in name.uppercased().unicodeScalars {
            if (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 48 && scalar.value <= 57) {
                cleaned.unicodeScalars.append(scalar)
            } else if !cleaned.hasSuffix("_") {
                cleaned.append("_")
            }
        }
        return cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }

    /// Removes embedded userinfo (`user:pass@`) and sensitive query parameters from a URL.
    static func scrubURL(_ raw: String) -> (url: String, redacted: Bool) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else {
            return (trimmed, false)
        }
        var redacted = false
        if components.user != nil || components.password != nil {
            components.user = nil
            components.password = nil
            redacted = true
        }
        if let items = components.queryItems, !items.isEmpty {
            let kept = items.filter { item in
                let key = item.name.lowercased()
                let sensitive = sensitiveQueryKeys.contains(key) || key.contains("secret") || key.contains("token") || key.contains("password")
                if sensitive { redacted = true }
                return !sensitive
            }
            components.queryItems = kept.isEmpty ? nil : kept
        }
        return (components.string ?? trimmed, redacted)
    }

    /// Converts a recorded `fill` action value into a safe representation that never stores passwords or secrets.
    static func sanitizeInputValue(
        _ rawText: String,
        isSecretField: Bool,
        fieldName: String?
    ) -> (value: String, kind: QARecordedValueKind, envVarName: String?, redacted: Bool) {
        if rawText.contains(QACredentials.passwordPlaceholder) {
            return ("", .envVar, defaultPasswordEnv, true)
        }
        if rawText.contains(QACredentials.usernamePlaceholder) {
            return ("", .envVar, defaultUsernameEnv, true)
        }
        if isSecretField || isSensitiveFieldName(fieldName) || !detectLeakedSecrets(in: rawText).isEmpty {
            return ("", .envVar, suggestedEnvVarName(forField: fieldName), true)
        }
        return (rawText, .plain, nil, false)
    }

    /// Scans text (for example generated Playwright code or step inputs) for credentials or session secrets.
    static func detectLeakedSecrets(in text: String) -> [String] {
        var findings: [String] = []
        for entry in leakedSecretPatterns {
            if text.range(of: entry.pattern, options: .regularExpression) != nil {
                findings.append(entry.label)
            }
        }
        return findings
    }
}
