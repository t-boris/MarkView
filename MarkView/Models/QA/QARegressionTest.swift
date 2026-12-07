import CryptoKit
import Foundation

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// Pure domain model for preparing steps, defining a behavioral/DOM or approved regional visual expectation,
// requiring non-interactive external setup commands, enforcing per-run production change approval, and gating
// export until pre-export verification fails at the intended check on the buggy revision.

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
        case .visible: return "Element is visible"
        case .hidden: return "Element is hidden"
        case .hasText: return "Element has exact text"
        case .containsText: return "Element contains text"
        case .hasValue: return "Field has value"
        case .hasAttribute: return "Element has attribute"
        case .hasCount: return "Element count equals"
        case .enabled: return "Element is enabled"
        case .disabled: return "Element is disabled"
        case .checked: return "Checkbox/radio is checked"
        case .pageHasURL: return "Page URL matches"
        case .pageHasTitle: return "Page title matches"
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
        var issues: [String] = []
        if kind.needsLocator {
            if locator.isEmpty {
                issues.append("Supply a locator for the expected assertion.")
            } else if locator.isAmbiguous {
                issues.append("Resolve the ambiguous locator on the expected assertion (\(locator.matchCount) matches).")
            }
        }
        if kind.needsAttributeName && attributeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append("Supply the expected attribute name.")
        }
        if kind.needsExpectedValue {
            let trimmed = expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                issues.append("Supply the expected value for the assertion.")
            } else if kind == .hasCount, Int(trimmed) == nil || (Int(trimmed) ?? -1) < 0 {
                issues.append("Expected element count must be a non-negative integer.")
            }
        }
        if !QASecretGuard.detectLeakedSecrets(in: expectedValue).isEmpty {
            issues.append("Remove credentials or secrets from the expected assertion value.")
        }
        return issues
    }

    var isValid: Bool { problems.isEmpty }

    var summary: String {
        switch kind {
        case .visible: return "\(locator.summary) is visible"
        case .hidden: return "\(locator.summary) is hidden"
        case .hasText: return "\(locator.summary) has text \"\(expectedValue)\""
        case .containsText: return "\(locator.summary) contains text \"\(expectedValue)\""
        case .hasValue: return "\(locator.summary) has value \"\(expectedValue)\""
        case .hasAttribute: return "\(locator.summary) has \(attributeName)=\"\(expectedValue)\""
        case .hasCount: return "\(locator.summary) has count \(expectedValue)"
        case .enabled: return "\(locator.summary) is enabled"
        case .disabled: return "\(locator.summary) is disabled"
        case .checked: return "\(locator.summary) is checked"
        case .pageHasURL: return "Page URL matches \"\(expectedValue)\""
        case .pageHasTitle: return "Page title matches \"\(expectedValue)\""
        }
    }

    func playwrightStatement() -> String {
        let loc = locator.playwrightExpression()
        let val = QALocatorSpec.jsString(expectedValue)
        switch kind {
        case .visible: return "await expect(\(loc)).toBeVisible();"
        case .hidden: return "await expect(\(loc)).toBeHidden();"
        case .hasText: return "await expect(\(loc)).toHaveText(\(val));"
        case .containsText: return "await expect(\(loc)).toContainText(\(val));"
        case .hasValue: return "await expect(\(loc)).toHaveValue(\(val));"
        case .hasAttribute:
            return "await expect(\(loc)).toHaveAttribute(\(QALocatorSpec.jsString(attributeName)), \(val));"
        case .hasCount:
            let count = Int(expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            return "await expect(\(loc)).toHaveCount(\(count));"
        case .enabled: return "await expect(\(loc)).toBeEnabled();"
        case .disabled: return "await expect(\(loc)).toBeDisabled();"
        case .checked: return "await expect(\(loc)).toBeChecked();"
        case .pageHasURL: return "await expect(page).toHaveURL(\(val));"
        case .pageHasTitle: return "await expect(page).toHaveTitle(\(val));"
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

// MARK: - External state setup (DEC-018)

/// External state preparation required before browser actions execute (DEC-018).
struct QAExternalSetup: Codable, Equatable, Hashable, Sendable {
    static let defaultMaintainer = "Project team"

    var required: Bool = false
    /// Explains why external state preparation is needed (for example a database snapshot or manual condition).
    var reason: String = ""
    /// Non-interactive command executed before the first browser action on every pre-export, local, and CI run.
    var command: String = ""
    /// Working directory relative to the repository root (defaults to `.`).
    var workingDirectory: String = "."
    /// True when executing `command` mutates production data (requires per-run approval before invocation per DEC-016/DEC-018).
    var changesProductionData: Bool = false
    /// Human-readable description of what production data the setup command changes.
    var productionChangeSummary: String = ""
    /// Who maintains the setup command (DEC-018 identifies the project team).
    var maintainer: String = QAExternalSetup.defaultMaintainer

    var problems: [String] {
        guard required else { return [] }
        var issues: [String] = []
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let detail = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = detail.isEmpty ? "" : " (\(detail))"
            issues.append("This finding depends on external state prepared outside the browser\(suffix) and requires a non-interactive setup command maintained by the project team.")
        }
        if !QASecretGuard.detectLeakedSecrets(in: trimmed).isEmpty {
            issues.append("Remove credentials or secrets from the setup command; pass them via environment variables instead.")
        }
        return issues
    }
}

// MARK: - Per-run production approval (DEC-016)

struct QARegressionProductionChange: Codable, Equatable, Hashable, Identifiable, Sendable {
    enum Phase: String, Codable, Equatable, Hashable, Sendable {
        case setup
        case browserStep
    }

    var id: String
    var phase: Phase
    var summary: String

    var canonicalEntry: String { "\(phase.rawValue):\(summary)" }
}

/// Explicit per-run approval record covering a production target and exact set of intended changes (DEC-016).
struct QARegressionApproval: Codable, Equatable, Hashable, Sendable {
    enum Mode: String, Codable, Equatable, Hashable, Sendable {
        case local
        case ci
    }

    enum ValidationResult: Equatable, Sendable {
        case approved
        case blocked(String)

        var isApproved: Bool {
            if case .approved = self { return true }
            return false
        }
    }

    var mode: Mode
    var runID: String
    var target: String
    var intendedChanges: [String]
    var changesHash: String
    /// Authorized participant identity for CI approval (or developer label locally).
    var approver: String? = nil
    var confirmed: Bool
    var approvedAt: Date = Date()

    /// Canonical SHA-256 hex digest binding a target and exact ordered list of intended changes.
    /// Matches `computeChangesHash` in `regression-runtime.mjs` byte for byte.
    static func changesHash(target: String, intendedChanges: [String]) -> String {
        let normalizedTarget = normalizeTarget(target)
        let lines = [normalizedTarget] + intendedChanges.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let payload = lines.joined(separator: "\n")
        return SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func normalizeTarget(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed), let host = components.host else {
            return trimmed.lowercased()
        }
        components.scheme = components.scheme?.lowercased()
        components.host = host.lowercased()
        components.user = nil
        components.password = nil
        components.fragment = nil
        var text = components.string ?? trimmed.lowercased()
        while text.hasSuffix("/") && text.count > 1 {
            text.removeLast()
        }
        return text
    }

    static func make(
        mode: Mode,
        runID: String,
        target: String,
        intendedChanges: [String],
        approver: String? = nil,
        confirmed: Bool = true,
        at date: Date = Date()
    ) -> QARegressionApproval {
        let normalized = normalizeTarget(target)
        let cleanedChanges = intendedChanges.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return QARegressionApproval(
            mode: mode,
            runID: runID.trimmingCharacters(in: .whitespacesAndNewlines),
            target: normalized,
            intendedChanges: cleanedChanges,
            changesHash: changesHash(target: normalized, intendedChanges: cleanedChanges),
            approver: approver?.trimmingCharacters(in: .whitespacesAndNewlines),
            confirmed: confirmed,
            approvedAt: date
        )
    }

    /// Verifies that `approval` explicitly matches the current run, production target, and exact set of intended changes.
    static func validate(
        _ approval: QARegressionApproval?,
        expectedMode: Mode,
        expectedRunID: String,
        expectedTarget: String,
        expectedChanges: [String],
        authorizedCIApprovers: Set<String> = []
    ) -> ValidationResult {
        guard let approval else {
            return .blocked("Production approval is missing for run \(expectedRunID). Stopped before any production write.")
        }
        guard approval.confirmed else {
            return .blocked("Production changes were not confirmed for run \(expectedRunID). Stopped before any production write.")
        }
        guard approval.mode == expectedMode else {
            return .blocked("Production approval mode (\(approval.mode.rawValue)) does not match required mode (\(expectedMode.rawValue)). Stopped before any production write.")
        }
        let cleanRunID = expectedRunID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRunID.isEmpty, approval.runID == cleanRunID else {
            return .blocked("Production approval belongs to run \"\(approval.runID)\", not current run \"\(cleanRunID)\". Stopped before any production write.")
        }
        let normalizedExpectedTarget = normalizeTarget(expectedTarget)
        guard !normalizedExpectedTarget.isEmpty, normalizeTarget(approval.target) == normalizedExpectedTarget else {
            return .blocked("Production approval targets \"\(approval.target)\", not \"\(normalizedExpectedTarget)\". Stopped before any production write.")
        }
        let cleanedExpectedChanges = expectedChanges.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let expectedHash = changesHash(target: normalizedExpectedTarget, intendedChanges: cleanedExpectedChanges)
        guard approval.intendedChanges == cleanedExpectedChanges, approval.changesHash == expectedHash else {
            return .blocked("Production approval does not match the intended changes for this run. Stopped before any production write.")
        }
        if expectedMode == .ci {
            let approver = approval.approver?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !approver.isEmpty else {
                return .blocked("CI production approval requires an authorized participant identity. Stopped before any production write.")
            }
            let normalizedAuthorized = Set(authorizedCIApprovers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
            guard !normalizedAuthorized.isEmpty, normalizedAuthorized.contains(approver.lowercased()) else {
                return .blocked("Participant \"\(approver)\" is not in the authorized CI approver list. Stopped before any production write.")
            }
        }
        return .approved
    }
}

// MARK: - Visual diff and pre-export verification (I-5)

struct QAVisualComparisonResult: Codable, Equatable, Hashable, Sendable {
    var matched: Bool
    var diffPixels: Int
    var totalPixels: Int
    var diffRatio: Double
    var actualWidth: Int
    var actualHeight: Int
    var referenceWidth: Int
    var referenceHeight: Int
    var reason: String
}

struct QARegressionVerification: Codable, Equatable, Hashable, Sendable {
    enum Outcome: Codable, Equatable, Hashable, Sendable {
        /// The replay reached the intended assertion or visual comparison and failed there (the ONLY outcome that enables export).
        case reproducedFailure(detail: String, visualDiff: QAVisualComparisonResult? = nil)
        /// The expectation passed on the buggy revision, so the test did not reproduce the defect.
        case passedUnexpectedly(detail: String, visualDiff: QAVisualComparisonResult? = nil)
        /// The required setup command failed before the first recorded browser action.
        case setupFailed(exitCode: Int32, output: String)
        /// A recorded browser step failed before reaching the expected check.
        case stepFailed(stepIndex: Int, stepDescription: String, error: String)
        /// Production approval was missing or mismatched; stopped before setup/browser production write.
        case approvalBlocked(reason: String)
        /// Unexpected harness error.
        case error(String)

        var reproducesExpectedFailure: Bool {
            if case .reproducedFailure = self { return true }
            return false
        }

        var summary: String {
            switch self {
            case .reproducedFailure(let detail, _): return "Verified: failed at expected check — \(detail)"
            case .passedUnexpectedly(let detail, _): return "Not verified: check passed on buggy revision — \(detail)"
            case .setupFailed(let code, let output):
                let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? "Setup failed (exit \(code)) before browser actions." : "Setup failed (exit \(code)): \(trimmed)"
            case .stepFailed(let index, let description, let error):
                return "Step \(index + 1) (\"\(description)\") failed before check: \(error)"
            case .approvalBlocked(let reason): return "Blocked: \(reason)"
            case .error(let message): return "Replay error: \(message)"
            }
        }
    }

    var fingerprint: String
    var outcome: Outcome
    var verifiedAt: Date
    var backendName: String
}

// MARK: - Full regression test draft

struct QARegressionDraft: Equatable, Sendable {
    var finding: QAFinding
    var runID: String
    var scenarioID: String
    var scenarioTitle: String
    var branchID: String?
    var linkedBugID: String?
    var linkedBugPath: String?
    var targetName: String
    var targetKind: QATargetKind
    var targetURL: String
    var steps: [QARecordedStep]
    var faults: [QAFault]
    var setup: QAExternalSetup
    var expectation: QARegressionExpectation
    var rendering: QARenderingSettings
    var verification: QARegressionVerification?
    var testSlug: String
    var exportRelativeDirectory: String
    /// Non-nil when the finding is outside single-user, single-browser web flow scope.
    var scopeProblem: String?

    /// Effective rendering settings (visual expectation's own settings when visual, else draft rendering settings).
    var effectiveRendering: QARenderingSettings {
        if case .visual(let visual) = expectation { return visual.rendering }
        return rendering
    }

    /// All incomplete steps with the exact fields they are missing (DEC-017).
    var incompleteSteps: [(index: Int, step: QARecordedStep, missing: [QAMissingStepField])] {
        steps.enumerated().compactMap { index, step in
            let missing = step.missingFields
            return missing.isEmpty ? nil : (index, step, missing)
        }
    }

    /// All steps with unresolved ambiguous targets (REQ-001).
    var ambiguousSteps: [(index: Int, step: QARecordedStep)] {
        steps.enumerated().compactMap { index, step in
            step.isAmbiguous ? (index, step) : nil
        }
    }

    /// Intended data-changing operations when targeting production (DEC-016, DEC-018).
    var intendedProductionChanges: [QARegressionProductionChange] {
        guard targetKind == .production else { return [] }
        var changes: [QARegressionProductionChange] = []
        if setup.required && setup.changesProductionData {
            let summary = setup.productionChangeSummary.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = summary.isEmpty ? "Setup command: \(setup.command.trimmingCharacters(in: .whitespacesAndNewlines))" : summary
            changes.append(QARegressionProductionChange(id: "setup", phase: .setup, summary: label))
        }
        for (index, step) in steps.enumerated() where step.changesData != .no {
            changes.append(QARegressionProductionChange(id: "step-\(index + 1)", phase: .browserStep, summary: "Step \(index + 1): \(step.actionSummary)"))
        }
        return changes
    }

    var requiresProductionApproval: Bool {
        targetKind == .production && !intendedProductionChanges.isEmpty
    }

    var canonicalProductionChanges: [String] {
        intendedProductionChanges.map(\.canonicalEntry)
    }

    /// Deterministic SHA-256 hash of every executable property of this draft; any edit invalidates prior verification.
    var fingerprint: String {
        struct Payload: Encodable {
            var targetKind: QATargetKind
            var targetURL: String
            var steps: [QARecordedStep]
            var faults: [QAFault]
            var setup: QAExternalSetup
            var expectation: QARegressionExpectation
            var rendering: QARenderingSettings
        }
        let payload = Payload(
            targetKind: targetKind,
            targetURL: QARegressionApproval.normalizeTarget(targetURL),
            steps: steps,
            faults: faults,
            setup: setup,
            expectation: expectation,
            rendering: effectiveRendering
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(payload)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Everything that blocks replaying the scenario on the buggy revision.
    var replayBlockingReasons: [String] {
        var reasons: [String] = []
        if let scopeProblem, !scopeProblem.isEmpty {
            reasons.append(scopeProblem)
        }
        let cleanURL = targetURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanURL.isEmpty || URL(string: cleanURL)?.host == nil {
            reasons.append("Target URL must be a valid http or https address.")
        }
        if steps.isEmpty {
            reasons.append("Add at least one browser step to reproduce the finding.")
        }
        for item in incompleteSteps {
            let labels = item.missing.map(\.label).joined(separator: ", ")
            reasons.append("Step \(item.index + 1) (\"\(item.step.actionSummary)\"): \(labels).")
        }
        for item in ambiguousSteps {
            let count = item.step.locator?.matchCount ?? 0
            reasons.append("Step \(item.index + 1) (\"\(item.step.actionSummary)\") matches \(count) elements — resolve the ambiguous target before replay.")
        }
        reasons.append(contentsOf: expectation.problems)
        reasons.append(contentsOf: setup.problems)
        reasons.append(contentsOf: effectiveRendering.problems)
        for (index, step) in steps.enumerated() where step.valueKind == .plain {
            let leaks = QASecretGuard.detectLeakedSecrets(in: step.value)
            if !leaks.isEmpty {
                reasons.append("Step \(index + 1) appears to contain a secret (\(leaks.joined(separator: ", "))) — use an environment variable instead.")
            }
        }
        return reasons
    }

    var canReplay: Bool { replayBlockingReasons.isEmpty }

    /// True only when pre-export verification succeeded for THIS exact draft fingerprint and failed at the expected check.
    var isVerifiedForCurrentDraft: Bool {
        guard let verification else { return false }
        return verification.fingerprint == fingerprint && verification.outcome.reproducesExpectedFailure
    }

    /// Everything that blocks exporting the Playwright test.
    var exportBlockingReasons: [String] {
        var reasons = replayBlockingReasons
        if reasons.isEmpty && !isVerifiedForCurrentDraft {
            if let verification {
                if verification.fingerprint != fingerprint {
                    reasons.append("The scenario was edited after verification. Replay on the buggy revision again before exporting.")
                } else {
                    reasons.append("Export requires the pre-export replay on the buggy revision to reach and fail at the expected check. Last result: \(verification.outcome.summary)")
                }
            } else {
                reasons.append("Replay the completed scenario on the buggy revision first. Export unlocks only after the replay reaches and fails at the expected check.")
            }
        }
        return reasons
    }

    var canExport: Bool { exportBlockingReasons.isEmpty }

    /// Builds an initial draft from a web QA finding, preserving recorded steps or recovering incomplete steps from earlier runs.
    static func make(
        finding: QAFinding,
        run: QARunRecord,
        scenario: QAScenario,
        linkedBugID: String? = nil,
        linkedBugPath: String? = nil
    ) -> QARegressionDraft {
        let branch = resolveBranch(for: finding, in: run, scenario: scenario)
        let scopeProblem = validateSingleUserSingleBrowserWebScope(scenario: scenario, branch: branch, finding: finding)

        let appID = finding.app
            ?? branch.flatMap { scenario.apps(in: $0).first }
            ?? scenario.apps.first?.id
        let target = scenario.target(run.targetID)
        let rawURL = appID.flatMap { target?.locations[$0]?.url }
            ?? target?.locations.values.compactMap(\.url).first
            ?? ""
        let targetURL = QASecretGuard.scrubURL(rawURL).url

        let steps = buildSteps(finding: finding, run: run, scenario: scenario, branch: branch, targetURL: targetURL)
        let setup = detectExternalSetup(scenario: scenario, branch: branch, finding: finding, targetKind: run.targetKind)
        let faults = collectFaults(scenario: scenario, branch: branch, upTo: finding.node)
        let slug = QAStore.safeID(finding.title.isEmpty ? finding.id : finding.title)

        return QARegressionDraft(
            finding: finding,
            runID: run.id,
            scenarioID: scenario.id,
            scenarioTitle: scenario.title,
            branchID: branch?.id ?? finding.branch,
            linkedBugID: linkedBugID,
            linkedBugPath: linkedBugPath,
            targetName: target?.name ?? run.targetID,
            targetKind: run.targetKind,
            targetURL: targetURL,
            steps: steps,
            faults: faults,
            setup: setup,
            expectation: .none,
            rendering: QARenderingSettings(),
            verification: nil,
            testSlug: slug,
            exportRelativeDirectory: "tests/qa-regression/\(slug)",
            scopeProblem: scopeProblem
        )
    }

    private static func resolveBranch(for finding: QAFinding, in run: QARunRecord, scenario: QAScenario) -> QABranch? {
        let selected = run.selected.map { QABranch(nodes: $0.split(separator: ">").map(String.init)) }
        if let branchID = finding.branch, let found = selected.first(where: { $0.id == branchID }) {
            return found
        }
        if let node = finding.node, let found = selected.first(where: { $0.nodes.contains(node) }) {
            return found
        }
        if let first = selected.first { return first }
        return scenario.enumerateBranches().branches.first
    }

    private static func validateSingleUserSingleBrowserWebScope(
        scenario: QAScenario,
        branch: QABranch?,
        finding: QAFinding
    ) -> String? {
        guard scenario.appKind == .web else {
            return "Playwright regression export applies only to web QA findings."
        }
        if let branch {
            let relevantNodes = nodesUpTo(finding.node, in: branch)
            let actors = Set(relevantNodes.compactMap { scenario.node($0).flatMap { scenario.actorID(of: $0) } })
            if actors.count > 1 {
                return "This branch involves \(actors.count) players; Playwright regression export supports single-user, single-browser flows."
            }
            let apps = Set(relevantNodes.compactMap { scenario.node($0).flatMap { scenario.appID(of: $0) } })
            if apps.count > 1 {
                return "This branch spans \(apps.count) web applications; Playwright regression export supports single-user, single-browser flows."
            }
        }
        return nil
    }

    private static func nodesUpTo(_ targetNode: String?, in branch: QABranch) -> [String] {
        guard let targetNode, let cut = branch.nodes.firstIndex(of: targetNode) else { return branch.nodes }
        return Array(branch.nodes.prefix(through: cut))
    }

    private static func buildSteps(
        finding: QAFinding,
        run: QARunRecord,
        scenario: QAScenario,
        branch: QABranch?,
        targetURL: String
    ) -> [QARecordedStep] {
        let branchID = branch?.id ?? finding.branch
        let allowedNodes = branch.map { Set(nodesUpTo(finding.node, in: $0)) }

        // 1. Prefer structured recorded steps captured during the web run.
        if let recorded = run.recordedSteps, !recorded.isEmpty {
            var relevant = recorded.filter { step in
                if let branchID, !step.branch.isEmpty, step.branch != branchID { return false }
                if let findingTime = finding.time, step.time > findingTime + 0.05 { return false }
                if let allowedNodes, let node = step.node, !allowedNodes.contains(node) { return false }
                return step.kind != .http && step.kind != .inspect
            }
            if !relevant.isEmpty {
                if relevant.first?.kind != .navigate && !targetURL.isEmpty {
                    let initial = QARecordedStep(
                        id: "step-open",
                        time: 0,
                        branch: branchID ?? "",
                        node: nil,
                        actor: relevant.first?.actor,
                        app: finding.app,
                        kind: .navigate,
                        description: "Open application",
                        pageURL: targetURL,
                        value: targetURL,
                        changesData: .no,
                        source: .recorded
                    )
                    relevant.insert(initial, at: 0)
                }
                return relevant
            }
        }

        // 2. Reconstruct steps from text-only timeline entries of earlier runs (DEC-017 / F-002),
        // preserving order and marking missing locators or test values explicitly.
        var recovered: [QARecordedStep] = []
        if !targetURL.isEmpty {
            recovered.append(QARecordedStep(
                id: "recovered-open",
                time: 0,
                branch: branchID ?? "",
                node: nil,
                actor: nil,
                app: finding.app,
                kind: .navigate,
                description: "Open application",
                pageURL: targetURL,
                value: targetURL,
                changesData: .no,
                source: .recoveredFromTimeline
            ))
        }

        let entries = run.timeline.filter { entry in
            guard entry.kind == .action else { return false }
            if let branchID, entry.branch != branchID { return false }
            if let findingTime = finding.time, entry.time > findingTime + 0.05 { return false }
            if let allowedNodes, let node = entry.node, !allowedNodes.contains(node) { return false }
            return true
        }

        for (index, entry) in entries.enumerated() {
            let inferred = inferStepFromTimeline(entry, index: index, scenario: scenario)
            if inferred.kind == .navigate && recovered.last?.kind == .navigate && recovered.last?.value == inferred.value {
                continue
            }
            recovered.append(inferred)
        }
        return recovered
    }

    private static func inferStepFromTimeline(_ entry: QATimelineEntry, index: Int, scenario: QAScenario) -> QARecordedStep {
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let node = entry.node.flatMap { scenario.node($0) }
        let changesData: QADataChange = node.map { $0.kind == .check ? .no : $0.changesData } ?? .no

        if let urlRange = text.range(of: #"https?://[^\s"'<>]+"#, options: .regularExpression) {
            let scrubbed = QASecretGuard.scrubURL(String(text[urlRange])).url
            return QARecordedStep(
                id: "recovered-\(index + 1)",
                time: entry.time,
                branch: entry.branch,
                node: entry.node,
                actor: entry.actor,
                kind: .navigate,
                description: text,
                pageURL: scrubbed,
                value: scrubbed,
                changesData: .no,
                source: .recoveredFromTimeline
            )
        }

        let kind: QAActionKind
        if lower.contains("type") || lower.contains("fill") || lower.contains("enter ") || lower.contains("input ") {
            kind = .fill
        } else if lower.contains("select ") || lower.contains("choose ") || lower.contains("dropdown") {
            kind = .select
        } else if lower.contains("press ") || lower.contains("key ") {
            kind = .key
        } else if lower.contains("scroll") {
            kind = .scroll
        } else if lower.contains("wait") {
            kind = .wait
        } else {
            kind = .click
        }

        var step = QARecordedStep(
            id: "recovered-\(index + 1)",
            time: entry.time,
            branch: entry.branch,
            node: entry.node,
            actor: entry.actor,
            kind: kind,
            description: text,
            locator: nil,
            value: "",
            direction: lower.contains("up") ? "up" : "down",
            amount: kind == .wait ? 500 : 0,
            changesData: changesData,
            source: .recoveredFromTimeline
        )
        if kind == .key {
            for keyName in ["Enter", "Tab", "Escape", "Space", "Backspace", "ArrowDown", "ArrowUp"] where lower.contains(keyName.lowercased()) {
                step.value = keyName
                break
            }
        }
        return step
    }

    private static func detectExternalSetup(
        scenario: QAScenario,
        branch: QABranch?,
        finding: QAFinding,
        targetKind: QATargetKind
    ) -> QAExternalSetup {
        var reasons: [String] = []
        var changesProd = false
        if let baseline = scenario.baseline {
            reasons.append("Baseline: \(baseline.establish)")
            if targetKind == .production { changesProd = true }
        }
        if let branch {
            let allowed = Set(nodesUpTo(finding.node, in: branch))
            for (nodeID, condition) in scenario.conditions(of: branch) where allowed.contains(nodeID) {
                if condition.isManual || condition.kind == .state || condition.kind == .data {
                    reasons.append("Condition (\(nodeID)): \(condition.establish)")
                    if targetKind == .production && condition.changesData != .no {
                        changesProd = true
                    }
                }
            }
        }
        return QAExternalSetup(
            required: !reasons.isEmpty,
            reason: reasons.joined(separator: "; "),
            command: "",
            workingDirectory: ".",
            changesProductionData: changesProd,
            productionChangeSummary: reasons.joined(separator: "; "),
            maintainer: QAExternalSetup.defaultMaintainer
        )
    }

    private static func collectFaults(scenario: QAScenario, branch: QABranch?, upTo nodeID: String?) -> [QAFault] {
        guard let branch else { return [] }
        let allowed = Set(nodesUpTo(nodeID, in: branch))
        return scenario.conditions(of: branch).compactMap { pair in
            guard allowed.contains(pair.node),
                  pair.condition.kind == .networkFault || pair.condition.kind == .delay,
                  let fault = pair.condition.fault else { return nil }
            return fault
        }
    }
}
