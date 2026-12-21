import Foundation

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-017):
// Structured web actions, stable locator candidates, ambiguity tracking, and credential/secret scrubbing.
// Foundation only so pure tests and app-hosted tests both exercise these exact types.

/// How a web element is located in Playwright, ordered by stability preference.
enum QALocatorStrategy: String, Codable, CaseIterable, Equatable, Sendable {
    case testId
    case role
    case label
    case placeholder
    case text
    case css

    var title: String {
        switch self {
        case .testId: return "Test ID"
        case .role: return "Role & accessible name"
        case .label: return "Label"
        case .placeholder: return "Placeholder"
        case .text: return "Visible text"
        case .css: return "CSS selector"
        }
    }

    var isStable: Bool {
        switch self {
        case .testId, .role, .label, .placeholder: return true
        case .text, .css: return false
        }
    }

    var stabilityRank: Int {
        switch self {
        case .testId: return 1
        case .role: return 2
        case .label: return 3
        case .placeholder: return 4
        case .text: return 5
        case .css: return 6
        }
    }
}

/// One candidate way to locate a recorded DOM element, together with how many visible elements it matched when recorded.
struct QALocatorCandidate: Codable, Equatable, Hashable, Sendable, Identifiable {
    var strategy: QALocatorStrategy
    /// Test ID value, label text, placeholder text, visible text, CSS selector, or accessible name when strategy is `.role`.
    var value: String
    /// ARIA or implicit role when strategy is `.role` (for example `button`, `link`, `textbox`).
    var role: String? = nil
    /// Attribute name when strategy is `.testId` (`data-testid`, `data-test`, `data-qa`, `data-cy`).
    var attribute: String? = nil
    var exact: Bool = true
    /// How many visible elements matched this candidate on the recorded page (0 = unknown/unmeasured, 1 = unique, >1 = ambiguous).
    var matchCount: Int = 1
    /// Optional 0-based index when disambiguating an ambiguous locator explicitly.
    var nth: Int? = nil
    /// Optional iframe CSS selector when the element lives inside an embedded frame.
    var frameSelector: String? = nil

    var id: String {
        "\(strategy.rawValue)|\(role ?? "")|\(attribute ?? "")|\(value)|\(nth.map(String.init) ?? "")"
    }

    var isUnique: Bool { matchCount == 1 }
    var isAmbiguous: Bool { matchCount > 1 && nth == nil }

    var summary: String {
        let base: String
        switch strategy {
        case .testId:
            let attr = (attribute?.isEmpty == false ? attribute! : "data-testid")
            base = attr == "data-testid" ? "testId \"\(value)\"" : "[\(attr)=\"\(value)\"]"
        case .role:
            let r = role ?? "generic"
            base = value.isEmpty ? "role \(r)" : "role \(r) \"\(value)\""
        case .label:
            base = "label \"\(value)\""
        case .placeholder:
            base = "placeholder \"\(value)\""
        case .text:
            base = "text \"\(value)\""
        case .css:
            base = "css \(value)"
        }
        let suffix: String
        if let nth {
            suffix = " (index \(nth))"
        } else if matchCount > 1 {
            suffix = " (\(matchCount) matches — ambiguous)"
        } else if matchCount == 1 {
            suffix = " (unique)"
        } else {
            suffix = ""
        }
        return base + suffix
    }
}

/// The active locator chosen for a step or assertion, plus any recorded alternatives and ambiguity state.
struct QALocatorSpec: Codable, Equatable, Hashable, Sendable {
    var strategy: QALocatorStrategy = .role
    /// Test ID value, label/placeholder/text value, CSS selector, or accessible name for `.role`.
    var value: String = ""
    /// ARIA or implicit role when `strategy == .role`.
    var role: String = ""
    /// Attribute name when `strategy == .testId` (defaults to `data-testid`).
    var attribute: String = "data-testid"
    var exact: Bool = true
    /// Explicit 0-based index if the developer chose to disambiguate a multi-match locator.
    var nth: Int? = nil
    /// Optional iframe CSS selector when the target lives inside an embedded frame.
    var frameSelector: String? = nil
    /// Recorded match count on the page (0 = manually entered / unmeasured, 1 = unique, >1 = ambiguous).
    var matchCount: Int = 0
    /// True once the developer reviewed and resolved an ambiguous target.
    var ambiguityResolved: Bool = false
    /// Recorded locator alternatives captured from the live DOM.
    var candidates: [QALocatorCandidate] = []

    var isEmpty: Bool {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch strategy {
        case .role:
            return role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .testId, .label, .placeholder, .text, .css:
            return trimmedValue.isEmpty
        }
    }

    /// True when the locator matched more than one element and has not yet been resolved by the developer.
    var isAmbiguous: Bool {
        matchCount > 1 && !ambiguityResolved
    }

    var isStable: Bool {
        switch strategy {
        case .testId, .label, .placeholder: return !isEmpty
        case .role:
            return !role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .text, .css: return false
        }
    }

    var summary: String {
        guard !isEmpty else { return "Missing locator" }
        let candidate = QALocatorCandidate(
            strategy: strategy,
            value: value.trimmingCharacters(in: .whitespacesAndNewlines),
            role: role.isEmpty ? nil : role.trimmingCharacters(in: .whitespacesAndNewlines),
            attribute: attribute.isEmpty ? nil : attribute,
            exact: exact,
            matchCount: matchCount,
            nth: nth,
            frameSelector: frameSelector
        )
        return candidate.summary
    }

    /// Applies one of the recorded candidates as the active locator.
    mutating func select(_ candidate: QALocatorCandidate) {
        strategy = candidate.strategy
        value = candidate.value
        role = candidate.role ?? ""
        attribute = candidate.attribute ?? "data-testid"
        exact = candidate.exact
        nth = candidate.nth
        frameSelector = candidate.frameSelector
        matchCount = candidate.matchCount
        ambiguityResolved = candidate.matchCount <= 1 || candidate.nth != nil
    }

    /// Chooses the best stable, unique locator from `candidates`, preserving all candidates for review.
    /// When every candidate matches multiple elements, chooses the highest-ranked stable one and marks it ambiguous.
    static func best(from candidates: [QALocatorCandidate]) -> QALocatorSpec? {
        let usable = candidates.filter { candidate in
            switch candidate.strategy {
            case .role:
                return !(candidate.role?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    && !candidate.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            default:
                return !candidate.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        guard !usable.isEmpty else { return nil }
        let sorted = usable.sorted { lhs, rhs in
            let lhsUnique = lhs.matchCount == 1
            let rhsUnique = rhs.matchCount == 1
            if lhsUnique != rhsUnique { return lhsUnique }
            if lhs.strategy.stabilityRank != rhs.strategy.stabilityRank {
                return lhs.strategy.stabilityRank < rhs.strategy.stabilityRank
            }
            if lhs.matchCount != rhs.matchCount { return lhs.matchCount < rhs.matchCount }
            return lhs.value < rhs.value
        }
        let chosen = sorted[0]
        return QALocatorSpec(
            strategy: chosen.strategy,
            value: chosen.value,
            role: chosen.role ?? "",
            attribute: chosen.attribute ?? "data-testid",
            exact: chosen.exact,
            nth: chosen.nth,
            frameSelector: chosen.frameSelector,
            matchCount: chosen.matchCount,
            ambiguityResolved: chosen.matchCount <= 1,
            candidates: sorted
        )
    }

    /// Renders a readable Playwright locator expression rooted at `root` (defaults to `page`).
    func playwrightExpression(root: String = "page") -> String {
        let base: String
        if let frame = frameSelector?.trimmingCharacters(in: .whitespacesAndNewlines), !frame.isEmpty {
            base = "\(root).frameLocator(\(Self.jsString(frame)))"
        } else {
            base = root
        }
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRole = role.trimmingCharacters(in: .whitespacesAndNewlines)
        let expr: String
        switch strategy {
        case .testId:
            let attr = attribute.trimmingCharacters(in: .whitespacesAndNewlines)
            if attr.isEmpty || attr == "data-testid" {
                expr = "\(base).getByTestId(\(Self.jsString(trimmedValue)))"
            } else {
                let css = "[\(attr)=\(Self.cssAttrString(trimmedValue))]"
                expr = "\(base).locator(\(Self.jsString(css)))"
            }
        case .role:
            if trimmedValue.isEmpty {
                expr = "\(base).getByRole(\(Self.jsString(trimmedRole)))"
            } else if exact {
                expr = "\(base).getByRole(\(Self.jsString(trimmedRole)), { name: \(Self.jsString(trimmedValue)), exact: true })"
            } else {
                expr = "\(base).getByRole(\(Self.jsString(trimmedRole)), { name: \(Self.jsString(trimmedValue)) })"
            }
        case .label:
            expr = exact
                ? "\(base).getByLabel(\(Self.jsString(trimmedValue)), { exact: true })"
                : "\(base).getByLabel(\(Self.jsString(trimmedValue)))"
        case .placeholder:
            expr = exact
                ? "\(base).getByPlaceholder(\(Self.jsString(trimmedValue)), { exact: true })"
                : "\(base).getByPlaceholder(\(Self.jsString(trimmedValue)))"
        case .text:
            expr = exact
                ? "\(base).getByText(\(Self.jsString(trimmedValue)), { exact: true })"
                : "\(base).getByText(\(Self.jsString(trimmedValue)))"
        case .css:
            expr = "\(base).locator(\(Self.jsString(trimmedValue)))"
        }
        if let nth, nth >= 0 {
            return "\(expr).nth(\(nth))"
        }
        return expr
    }

    static func jsString(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text], options: []),
              let json = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return String(json.dropFirst().dropLast())
    }

    private static func cssAttrString(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

/// Captured live DOM metadata for one web action right before the runner executes it.
struct QARecordedTargetCapture: Equatable, Sendable {
    var pageURL: String
    var locator: QALocatorSpec?
    var isSecretField: Bool = false
    var isFileInput: Bool = false
    var fieldName: String? = nil
    var tagName: String? = nil
}

/// How a step's input value is represented so credentials and secrets stay out of generated tests.
enum QARecordedValueKind: String, Codable, CaseIterable, Equatable, Sendable {
    case plain
    case envVar
    case fileUpload
}

/// What a step is missing before it can be replayed or exported.
enum QAMissingStepField: String, Codable, Equatable, Hashable, Sendable {
    case locator
    case value
    case envVarName
    case url
    case key

    var label: String {
        switch self {
        case .locator: return "Missing target locator"
        case .value: return "Missing test value"
        case .envVarName: return "Missing environment variable name"
        case .url: return "Missing target URL"
        case .key: return "Missing key name"
        }
    }
}

/// One replayable browser step recorded during a web QA run or reconstructed from an earlier text-only run.
struct QARecordedStep: Codable, Equatable, Identifiable, Sendable {
    enum Source: String, Codable, Equatable, Sendable {
        case recorded
        case recoveredFromTimeline
        case manual
    }

    var id: String
    /// Seconds from the start of the run.
    var time: Double = 0
    var branch: String = ""
    var node: String? = nil
    var actor: String? = nil
    var app: String? = nil
    var kind: QAActionKind
    /// Human-readable narration/description of the step.
    var description: String = ""
    /// Page URL when the step was recorded (scrubbed of credentials and secret query parameters).
    var pageURL: String = ""
    /// Target element locator for click, fill, select, and file upload actions.
    var locator: QALocatorSpec? = nil
    /// Plain input text, option label, URL (for `.navigate`), key name (for `.key`), or file name (for file upload).
    var value: String = ""
    var valueKind: QARecordedValueKind = .plain
    /// Environment variable name (for example `QA_PASSWORD`) when `valueKind == .envVar`.
    var envVarName: String? = nil
    /// Scroll direction (`up` or `down`) for `.scroll`, or wait milliseconds in `amount` for `.wait`.
    var direction: String = "down"
    var amount: Int = 0
    /// True when the original recorded input was a credential/secret and was redacted from storage.
    var secretRedacted: Bool = false
    /// Whether this step mutates data on the target (relevant for production approval).
    var changesData: QADataChange = .no
    var source: Source = .recorded

    /// Whether this step requires a DOM locator.
    var needsLocator: Bool {
        switch kind {
        case .click, .fill, .select: return true
        case .navigate, .key, .scroll, .wait, .inspect, .http: return false
        }
    }

    /// Every missing piece of data that blocks replaying this step.
    var missingFields: [QAMissingStepField] {
        var missing: [QAMissingStepField] = []
        if needsLocator {
            if locator == nil || locator?.isEmpty == true {
                missing.append(.locator)
            }
        }
        switch kind {
        case .fill:
            switch valueKind {
            case .plain:
                if value.isEmpty { missing.append(.value) }
            case .envVar:
                let name = (envVarName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !QASecretGuard.isValidEnvVarName(name) { missing.append(.envVarName) }
            case .fileUpload:
                if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append(.value) }
            }
        case .select:
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                missing.append(.value)
            }
        case .navigate:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { missing.append(.url) }
        case .key:
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append(.key) }
        case .click, .scroll, .wait, .inspect, .http:
            break
        }
        return missing
    }

    var isIncomplete: Bool { !missingFields.isEmpty }
    var isAmbiguous: Bool { needsLocator && (locator?.isAmbiguous == true) }
    var isReplayable: Bool { !isIncomplete && !isAmbiguous }

    var actionSummary: String {
        if !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return description.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch kind {
        case .navigate: return "Open \(value.isEmpty ? "page" : value)"
        case .click:
            if valueKind == .fileUpload { return "Upload \(value.isEmpty ? QATestImage.fileName : value)" }
            return "Click \(locator?.summary ?? "target")"
        case .fill:
            if valueKind == .envVar { return "Fill \(locator?.summary ?? "field") from $\(envVarName ?? "ENV_VAR")" }
            return "Fill \(locator?.summary ?? "field")"
        case .select: return "Select \"\(value)\" in \(locator?.summary ?? "list")"
        case .key: return "Press \(value)"
        case .scroll: return "Scroll \(direction.isEmpty ? "down" : direction)"
        case .wait: return "Wait \(amount) ms"
        case .inspect: return "Inspect"
        case .http: return "HTTP request"
        }
    }
}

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
        let lower = name.lowercased()
        if lower.contains("pass") { return defaultPasswordEnv }
        if lower.contains("user") || lower.contains("email") || lower.contains("login") { return defaultUsernameEnv }
        var cleaned = ""
        for scalar in name.uppercased().unicodeScalars {
            if (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 48 && scalar.value <= 57) {
                cleaned.unicodeScalars.append(scalar)
            } else if !cleaned.hasSuffix("_") {
                cleaned.append("_")
            }
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if cleaned.isEmpty { return defaultName }
        let candidate = cleaned.hasPrefix("QA_") ? cleaned : "QA_\(cleaned)"
        return String(candidate.prefix(48))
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
