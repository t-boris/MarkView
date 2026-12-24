import Foundation

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// the measurable expectation of a regression test, a behavioral assertion or an approved regional screenshot.

// MARK: - Measurable expectations (DEC-019)

enum QABehavioralAssertionKind: String, Codable, CaseIterable, Equatable, Sendable {
    case visible
    case hidden
    case hasText
    case containsText
    case hasValue
    case hasAttribute
    case hasCount
    case enabled
    case disabled
    case checked
    case pageHasURL
    case pageHasTitle

    var title: String {
        switch self {
        case .hasText: return "Element has exact text"
        case .containsText: return "Element contains text"
        case .hasValue: return "Field has value"
        case .hasAttribute: return "Element has attribute"
        case .hasCount: return "Element count equals"
        case .pageHasURL: return "Page URL matches"
        case .pageHasTitle: return "Page title matches"
        case .checked: return "Checkbox/radio is checked"
        // The remaining kinds are element states, named by their raw value.
        default: return "Element is \(rawValue)"
        }
    }

    var needsLocator: Bool {
        switch self {
        case .pageHasURL, .pageHasTitle: return false
        default: return true
        }
    }

    var needsExpectedValue: Bool {
        switch self {
        case .hasText, .containsText, .hasValue, .hasAttribute, .hasCount, .pageHasURL, .pageHasTitle:
            return true
        case .visible, .hidden, .enabled, .disabled, .checked:
            return false
        }
    }

    var needsAttributeName: Bool { self == .hasAttribute }
}

struct QABehavioralAssertion: Codable, Equatable, Hashable, Sendable {
    var kind: QABehavioralAssertionKind = .containsText
    var locator: QALocatorSpec = QALocatorSpec()
    var expectedValue: String = ""
    var attributeName: String = ""

    var problems: [String] {
        var issues = locatorProblems
        if kind.needsAttributeName && attributeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append("Supply the expected attribute name.")
        }
        issues += expectedValueProblems
        if !QASecretGuard.detectLeakedSecrets(in: expectedValue).isEmpty {
            issues.append("Remove credentials or secrets from the expected assertion value.")
        }
        return issues
    }

    private var locatorProblems: [String] {
        guard kind.needsLocator else { return [] }
        if locator.isEmpty {
            return ["Supply a locator for the expected assertion."]
        }
        if locator.isAmbiguous {
            return ["Resolve the ambiguous locator on the expected assertion (\(locator.matchCount) matches)."]
        }
        return []
    }

    private var expectedValueProblems: [String] {
        guard kind.needsExpectedValue else { return [] }
        let trimmed = expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return ["Supply the expected value for the assertion."]
        }
        if kind == .hasCount, Int(trimmed) == nil || (Int(trimmed) ?? -1) < 0 {
            return ["Expected element count must be a non-negative integer."]
        }
        return []
    }

    var isValid: Bool { problems.isEmpty }

    var summary: String {
        switch kind {
        case .hasText: return "\(locator.summary) has text \"\(expectedValue)\""
        case .containsText: return "\(locator.summary) contains text \"\(expectedValue)\""
        case .hasValue: return "\(locator.summary) has value \"\(expectedValue)\""
        case .hasAttribute: return "\(locator.summary) has \(attributeName)=\"\(expectedValue)\""
        case .hasCount: return "\(locator.summary) has count \(expectedValue)"
        case .pageHasURL: return "Page URL matches \"\(expectedValue)\""
        case .pageHasTitle: return "Page title matches \"\(expectedValue)\""
        // The remaining kinds are element states, named by their raw value.
        default: return "\(locator.summary) is \(kind.rawValue)"
        }
    }

    func playwrightStatement() -> String {
        let loc = locator.playwrightExpression()
        let val = QALocatorSpec.jsString(expectedValue)
        switch kind {
        case .hasText: return "await expect(\(loc)).toHaveText(\(val));"
        case .containsText: return "await expect(\(loc)).toContainText(\(val));"
        case .hasValue: return "await expect(\(loc)).toHaveValue(\(val));"
        case .hasAttribute:
            return "await expect(\(loc)).toHaveAttribute(\(QALocatorSpec.jsString(attributeName)), \(val));"
        case .hasCount:
            let count = Int(expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            return "await expect(\(loc)).toHaveCount(\(count));"
        case .pageHasURL: return "await expect(page).toHaveURL(\(val));"
        case .pageHasTitle: return "await expect(page).toHaveTitle(\(val));"
        // An element state maps to the matcher of the same name: `toBeVisible`, `toBeChecked` and so on.
        default: return "await expect(\(loc)).toBe\(kind.rawValue.capitalized)();"
        }
    }
}

/// Which region of the page is captured for a visual regression comparison (DEC-019).
enum QACaptureRegion: Codable, Equatable, Hashable, Sendable {
    case element(QALocatorSpec)
    case clip(x: Int, y: Int, width: Int, height: Int)

    var problems: [String] {
        switch self {
        case .element(let locator):
            if locator.isEmpty { return ["Specify the element locator for the screenshot capture region."] }
            if locator.isAmbiguous { return ["Resolve the ambiguous locator for the capture region (\(locator.matchCount) matches)."] }
            return []
        case .clip(let x, let y, let width, let height):
            if x < 0 || y < 0 || width <= 0 || height <= 0 {
                return ["Capture clip region must have non-negative origin and positive width and height."]
            }
            return []
        }
    }

    var summary: String {
        switch self {
        case .element(let locator): return "Element: \(locator.summary)"
        case .clip(let x, let y, let width, let height): return "Clip: x=\(x), y=\(y), \(width)x\(height) px"
        }
    }
}

/// Deterministic rendering settings exported and applied identically locally and in CI (DEC-019).
struct QARenderingSettings: Codable, Equatable, Hashable, Sendable {
    var viewportWidth: Int = 1280
    var viewportHeight: Int = 800
    var deviceScaleFactor: Double = 1.0
    var colorScheme: String = "light"
    var reducedMotion: String = "reduce"
    var animations: String = "disabled"
    var locale: String = "en-US"
    var timezoneId: String = "UTC"

    var problems: [String] {
        var issues: [String] = []
        if viewportWidth < 100 || viewportHeight < 100 {
            issues.append("Viewport dimensions must be at least 100x100 px.")
        }
        if deviceScaleFactor <= 0 || deviceScaleFactor > 4 {
            issues.append("Device scale factor must be between 0 and 4.")
        }
        if !["light", "dark"].contains(colorScheme) {
            issues.append("Color scheme must be \"light\" or \"dark\".")
        }
        if !["reduce", "no-preference"].contains(reducedMotion) {
            issues.append("Reduced motion must be \"reduce\" or \"no-preference\".")
        }
        if !["disabled", "allow"].contains(animations) {
            issues.append("Animations setting must be \"disabled\" or \"allow\".")
        }
        return issues
    }
}

/// Allowed visual difference between the captured region and the approved reference image (DEC-019).
struct QAVisualTolerance: Codable, Equatable, Hashable, Sendable {
    /// Maximum allowed fraction of differing pixels (0.0...1.0).
    var maxDiffPixelRatio: Double = 0.01
    /// Optional absolute cap on differing pixels.
    var maxDiffPixels: Int? = nil
    /// Per-channel normalized color difference threshold (0.0...1.0).
    var threshold: Double = 0.2

    var problems: [String] {
        var issues: [String] = []
        if maxDiffPixelRatio < 0 || maxDiffPixelRatio > 1 {
            issues.append("Allowed diff pixel ratio must be between 0 and 1.")
        }
        if let maxDiffPixels, maxDiffPixels < 0 {
            issues.append("Allowed diff pixels must be non-negative.")
        }
        if threshold < 0 || threshold > 1 {
            issues.append("Per-pixel color threshold must be between 0 and 1.")
        }
        return issues
    }
}

/// Visual regression expectation backed by a developer-approved reference screenshot (DEC-019).
struct QAVisualExpectation: Codable, Equatable, Hashable, Sendable {
    /// File name stored in the exported bundle (always relative, no path traversal).
    var referenceFileName: String = "reference.png"
    /// Source file path (for display/reloading) when imported from disk.
    var sourceImagePath: String = ""
    /// Normalized PNG bytes of the approved reference image.
    var referenceImagePNG: Data? = nil
    /// Explicit developer approval confirming the reference image shows the expected appearance of the affected region.
    var approved: Bool = false
    var approvedAt: Date? = nil
    var region: QACaptureRegion = .clip(x: 0, y: 0, width: 400, height: 120)
    var rendering: QARenderingSettings = QARenderingSettings()
    var tolerance: QAVisualTolerance = QAVisualTolerance()

    var problems: [String] {
        var issues: [String] = []
        if referenceImagePNG == nil || referenceImagePNG?.isEmpty == true {
            issues.append("Supply a reference screenshot showing the expected appearance of the affected region.")
        }
        if !approved {
            issues.append("Approve the reference screenshot as showing the expected appearance of the affected region.")
        }
        issues.append(contentsOf: region.problems)
        issues.append(contentsOf: rendering.problems)
        issues.append(contentsOf: tolerance.problems)
        return issues
    }

    var isValid: Bool { problems.isEmpty }
}

/// Measurable expectation for a regression test; `.none` keeps the finding in the QA feed and blocks export (DEC-019).
enum QARegressionExpectation: Codable, Equatable, Hashable, Sendable {
    case none
    case behavioral(QABehavioralAssertion)
    case visual(QAVisualExpectation)

    var isMeasurable: Bool { problems.isEmpty }

    var problems: [String] {
        switch self {
        case .none:
            return ["No measurable expectation is defined. Specify a behavioral or DOM assertion, or approve a reference screenshot of the affected region; until then, this finding stays in the QA feed and cannot be exported."]
        case .behavioral(let assertion):
            return assertion.problems
        case .visual(let visual):
            return visual.problems
        }
    }

    var summary: String {
        switch self {
        case .none: return "Not defined (stays in QA feed)"
        case .behavioral(let assertion): return assertion.summary
        case .visual(let visual):
            return "Visual match against \(visual.referenceFileName) (\(visual.region.summary), max diff ratio \(String(format: "%.3f", visual.tolerance.maxDiffPixelRatio)))"
        }
    }
}
