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

    var summary: String { targetSummary + matchSummary }

    private var targetSummary: String {
        switch strategy {
        case .testId:
            let attr = attribute.flatMap { $0.isEmpty ? nil : $0 } ?? "data-testid"
            return attr == "data-testid" ? "testId \"\(value)\"" : "[\(attr)=\"\(value)\"]"
        case .role:
            let r = role ?? "generic"
            return value.isEmpty ? "role \(r)" : "role \(r) \"\(value)\""
        case .label: return "label \"\(value)\""
        case .placeholder: return "placeholder \"\(value)\""
        case .text: return "text \"\(value)\""
        case .css: return "css \(value)"
        }
    }

    private var matchSummary: String {
        if let nth { return " (index \(nth))" }
        if matchCount > 1 { return " (\(matchCount) matches — ambiguous)" }
        return matchCount == 1 ? " (unique)" : ""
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
        let expr = locatorExpression(on: frameExpression(root: root))
        if let nth, nth >= 0 {
            return "\(expr).nth(\(nth))"
        }
        return expr
    }

    private func frameExpression(root: String) -> String {
        guard let frame = frameSelector?.trimmingCharacters(in: .whitespacesAndNewlines), !frame.isEmpty else { return root }
        return "\(root).frameLocator(\(Self.jsString(frame)))"
    }

    private func locatorExpression(on base: String) -> String {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch strategy {
        case .testId: return testIdExpression(on: base, id: trimmedValue)
        case .role: return roleExpression(on: base, name: trimmedValue)
        case .label: return textQuery("\(base).getByLabel", trimmedValue)
        case .placeholder: return textQuery("\(base).getByPlaceholder", trimmedValue)
        case .text: return textQuery("\(base).getByText", trimmedValue)
        case .css: return "\(base).locator(\(Self.jsString(trimmedValue)))"
        }
    }

    private func testIdExpression(on base: String, id: String) -> String {
        let attr = attribute.trimmingCharacters(in: .whitespacesAndNewlines)
        if attr.isEmpty || attr == "data-testid" {
            return "\(base).getByTestId(\(Self.jsString(id)))"
        }
        let css = "[\(attr)=\(Self.cssAttrString(id))]"
        return "\(base).locator(\(Self.jsString(css)))"
    }

    private func roleExpression(on base: String, name: String) -> String {
        let call = "\(base).getByRole(\(Self.jsString(role.trimmingCharacters(in: .whitespacesAndNewlines)))"
        if name.isEmpty { return "\(call))" }
        if exact { return "\(call), { name: \(Self.jsString(name)), exact: true })" }
        return "\(call), { name: \(Self.jsString(name)) })"
    }

    private func textQuery(_ call: String, _ text: String) -> String {
        exact ? "\(call)(\(Self.jsString(text)), { exact: true })" : "\(call)(\(Self.jsString(text)))"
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
        if needsLocator, locator?.isEmpty != false { missing.append(.locator) }
        if let input = missingInput { missing.append(input) }
        return missing
    }

    /// What the step's kind needs as input and does not have.
    private var missingInput: QAMissingStepField? {
        switch kind {
        case .fill: return missingFillInput
        case .select: return isValueBlank ? .value : nil
        case .navigate: return isValueBlank ? .url : nil
        case .key: return isValueBlank ? .key : nil
        case .click, .scroll, .wait, .inspect, .http: return nil
        }
    }

    private var missingFillInput: QAMissingStepField? {
        switch valueKind {
        case .plain: return value.isEmpty ? .value : nil
        case .envVar:
            let name = (envVarName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return QASecretGuard.isValidEnvVarName(name) ? nil : .envVarName
        case .fileUpload: return isValueBlank ? .value : nil
        }
    }

    private var isValueBlank: Bool { value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var isIncomplete: Bool { !missingFields.isEmpty }
    var isAmbiguous: Bool { needsLocator && (locator?.isAmbiguous == true) }
    var isReplayable: Bool { !isIncomplete && !isAmbiguous }

    var actionSummary: String {
        let written = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return written.isEmpty ? generatedSummary : written
    }

    private var generatedSummary: String {
        switch kind {
        case .click, .fill, .select: return targetedSummary
        case .navigate: return "Open \(value.isEmpty ? "page" : value)"
        case .key: return "Press \(value)"
        case .scroll: return "Scroll \(direction.isEmpty ? "down" : direction)"
        case .wait: return "Wait \(amount) ms"
        case .inspect: return "Inspect"
        case .http: return "HTTP request"
        }
    }

    /// The summary of an action on an element of the page.
    private var targetedSummary: String {
        if kind == .select { return "Select \"\(value)\" in \(locator?.summary ?? "list")" }
        if kind == .fill {
            let field = "Fill \(locator?.summary ?? "field")"
            return valueKind == .envVar ? "\(field) from $\(envVarName ?? "ENV_VAR")" : field
        }
        if valueKind == .fileUpload { return "Upload \(value.isEmpty ? QATestImage.fileName : value)" }
        return "Click \(locator?.summary ?? "target")"
    }
}
