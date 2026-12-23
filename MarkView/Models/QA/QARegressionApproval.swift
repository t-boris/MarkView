import CryptoKit
import Foundation

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// external state setup and the per-run approval of changes to a production target.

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

/// What one approval covers: one run in one mode, a target, and the exact ordered list of intended changes (DEC-016).
struct QARegressionApprovalScope: Equatable, Sendable {
    var mode: QARegressionApproval.Mode
    var runID: String
    var target: String
    var intendedChanges: [String]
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
        for scope: QARegressionApprovalScope,
        approver: String? = nil,
        confirmed: Bool = true,
        at date: Date = Date()
    ) -> QARegressionApproval {
        let normalized = normalizeTarget(scope.target)
        let cleanedChanges = scope.intendedChanges.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return QARegressionApproval(
            mode: scope.mode,
            runID: scope.runID.trimmingCharacters(in: .whitespacesAndNewlines),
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
        for expected: QARegressionApprovalScope,
        authorizedCIApprovers: Set<String> = []
    ) -> ValidationResult {
        guard let approval else {
            return .blocked("Production approval is missing for run \(expected.runID). Stopped before any production write.")
        }
        guard approval.confirmed else {
            return .blocked("Production changes were not confirmed for run \(expected.runID). Stopped before any production write.")
        }
        guard approval.mode == expected.mode else {
            return .blocked("Production approval mode (\(approval.mode.rawValue)) does not match required mode (\(expected.mode.rawValue)). Stopped before any production write.")
        }
        let cleanRunID = expected.runID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRunID.isEmpty, approval.runID == cleanRunID else {
            return .blocked("Production approval belongs to run \"\(approval.runID)\", not current run \"\(cleanRunID)\". Stopped before any production write.")
        }
        let normalizedExpectedTarget = normalizeTarget(expected.target)
        guard !normalizedExpectedTarget.isEmpty, normalizeTarget(approval.target) == normalizedExpectedTarget else {
            return .blocked("Production approval targets \"\(approval.target)\", not \"\(normalizedExpectedTarget)\". Stopped before any production write.")
        }
        let cleanedExpectedChanges = expected.intendedChanges.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let expectedHash = changesHash(target: normalizedExpectedTarget, intendedChanges: cleanedExpectedChanges)
        guard approval.intendedChanges == cleanedExpectedChanges, approval.changesHash == expectedHash else {
            return .blocked("Production approval does not match the intended changes for this run. Stopped before any production write.")
        }
        if expected.mode == .ci, let reason = ciApproverProblem(approval, authorized: authorizedCIApprovers) {
            return .blocked(reason)
        }
        return .approved
    }

    /// Why the participant named by a CI approval may not give it, or nil.
    private static func ciApproverProblem(_ approval: QARegressionApproval, authorized: Set<String>) -> String? {
        let approver = approval.approver?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !approver.isEmpty else {
            return "CI production approval requires an authorized participant identity. Stopped before any production write."
        }
        let normalizedAuthorized = Set(authorized.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        guard !normalizedAuthorized.isEmpty, normalizedAuthorized.contains(approver.lowercased()) else {
            return "Participant \"\(approver)\" is not in the authorized CI approver list. Stopped before any production write."
        }
        return nil
    }
}
