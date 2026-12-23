import CryptoKit
import Foundation

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// the draft of a test with everything that blocks replaying or exporting it, and the result of its pre-export verification.
// The expectation is in QARegressionAssertion.swift, the setup and approval in QARegressionApproval.swift.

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
}
