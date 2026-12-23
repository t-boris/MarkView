import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Revision normalization and comparison helpers for environment verification.
enum DeploymentRevision {
    static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when `text` looks like a short or full hexadecimal Git commit SHA (7..40 hex chars).
    static func isHexSHA(_ text: String) -> Bool {
        let count = text.count
        guard count >= 7, count <= 40 else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) // 0-9
                || (scalar.value >= 65 && scalar.value <= 70) // A-F
                || (scalar.value >= 97 && scalar.value <= 102) // a-f
        }
    }

    /// Compares two revision identifiers. Exact match (case-insensitive) always succeeds;
    /// when both are valid 7..40 character hex SHAs, a prefix match succeeds so a 7-12 char
    /// running SHA matches GitHub's 40-char deployment SHA.
    static func matches(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let rawA = lhs, let rawB = rhs else { return false }
        let a = normalize(rawA).lowercased()
        let b = normalize(rawB).lowercased()
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        if isHexSHA(a), isHexSHA(b) {
            return a.count <= b.count ? b.hasPrefix(a) : a.hasPrefix(b)
        }
        return false
    }

    /// Short display string for a revision (9 chars for hex SHAs >= 12 chars, otherwise verbatim).
    static func short(_ revision: String) -> String {
        let clean = normalize(revision)
        if isHexSHA(clean), clean.count >= 12 {
            return String(clean.prefix(9))
        }
        return clean
    }
}

// MARK: - Environment Verification Observation & Persistence

/// Comparison between the expected revision (from GitHub Deployments) and observed running revision (from the version probe).
enum RevisionComparison: String, Codable, Equatable, Sendable {
    case matched
    case mismatch
    case unknownExpected
    case unknownObserved
    case unknownBoth

    static func compare(expected: String?, observed: String?) -> RevisionComparison {
        let exp = expected.map(DeploymentRevision.normalize).flatMap { $0.isEmpty ? nil : $0 }
        let obs = observed.map(DeploymentRevision.normalize).flatMap { $0.isEmpty ? nil : $0 }
        switch (exp, obs) {
        case (nil, nil): return .unknownBoth
        case (nil, _?): return .unknownExpected
        case (_?, nil): return .unknownObserved
        case (let e?, let o?):
            return DeploymentRevision.matches(e, o) ? .matched : .mismatch
        }
    }

    var displayTitle: String {
        switch self {
        case .matched: return "Matched"
        case .mismatch: return "Mismatch"
        case .unknownExpected, .unknownObserved, .unknownBoth: return "Unknown"
        }
    }
}

/// Complete, self-contained verification observation for one configured environment at a single point in time.
struct EnvironmentVerificationObservation: Codable, Equatable, Sendable {
    var id: UUID
    var environmentID: String
    var environmentName: String
    var githubEnvironment: String
    var observedAt: Date

    var expectedDeployment: GitHubDeploymentTarget?
    var expectedError: String?

    var observedRevision: String?
    var versionProbeOutcome: VersionProbeOutcome

    var requiredCheckIDs: [String]
    var checkResults: [ObservedCheckResult]
    var smokeCheck: SmokeCheckEvaluation

    var expectedRevision: String? { expectedDeployment?.sha }
    var deploymentStatus: GitHubDeploymentStatusState { expectedDeployment?.status ?? .unknown }
    var smokeCheckResult: SmokeCheckOutcome { smokeCheck.outcome }
    var comparison: RevisionComparison {
        RevisionComparison.compare(expected: expectedRevision, observed: observedRevision)
    }

    /// True when `target` names this environment by id, display name, or GitHub environment name (case-insensitive).
    func matchesEnvironment(_ target: String) -> Bool {
        let wanted = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return false }
        let candidates = [environmentID, environmentName, githubEnvironment]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        return candidates.contains(wanted)
    }

    /// Builds a fresh observation from a GitHub deployment resolution, version probe outcome, and check results
    /// collected in THIS observation only.
    static func make(
        environment: DeploymentEnvironment,
        resolution: GitHubDeploymentResolution,
        probeOutcome: VersionProbeOutcome,
        currentCheckResults: [ObservedCheckResult],
        observedAt: Date = Date()
    ) -> EnvironmentVerificationObservation {
        let titles = Dictionary(uniqueKeysWithValues: environment.checks.map { ($0.id, $0.title) })
        let required = environment.requiredSmokeCheckIDs
        let smoke = SmokeCheckEvaluator.evaluate(
            requiredCheckIDs: required,
            currentResults: currentCheckResults,
            titlesByID: titles
        )
        return EnvironmentVerificationObservation(
            id: UUID(),
            environmentID: environment.id,
            environmentName: environment.name,
            githubEnvironment: environment.effectiveGitHubEnvironment,
            observedAt: observedAt,
            expectedDeployment: resolution.target,
            expectedError: resolution.detail,
            observedRevision: probeOutcome.revision,
            versionProbeOutcome: probeOutcome,
            requiredCheckIDs: required,
            checkResults: currentCheckResults,
            smokeCheck: smoke
        )
    }

    /// Re-evaluates the smoke check for this same observation when the owner edits the required-check selection,
    /// strictly using `checkResults` captured in this observation (never earlier observations).
    func reevaluatingSmokeChecks(for environment: DeploymentEnvironment) -> EnvironmentVerificationObservation {
        var copy = self
        copy.environmentName = environment.name
        copy.githubEnvironment = environment.effectiveGitHubEnvironment
        let titles = Dictionary(uniqueKeysWithValues: environment.checks.map { ($0.id, $0.title) })
        copy.requiredCheckIDs = environment.requiredSmokeCheckIDs
        copy.smokeCheck = SmokeCheckEvaluator.evaluate(
            requiredCheckIDs: copy.requiredCheckIDs,
            currentResults: copy.checkResults,
            titlesByID: titles
        )
        return copy
    }
}

/// Persisted latest environment verification observations per environment ID (`.dde/deployments-verification.json`).
struct DeploymentVerificationStateFile: Codable, Equatable, Sendable {
    var observations: [String: EnvironmentVerificationObservation] = [:]
}

enum DeploymentVerificationStore {
    private static let fileStore = SchemaVersionedStore<DeploymentVerificationStateFile>()

    static func fileURL(root: URL) -> URL {
        ProjectPaths.localFolder(root).appendingPathComponent("deployments-verification.json")
    }

    static func load(root: URL) -> [String: EnvironmentVerificationObservation] {
        let url = fileURL(root: root)
        return fileStore.load(from: url).value?.observations ?? [:]
    }

    static func save(_ observations: [String: EnvironmentVerificationObservation], root: URL) {
        let url = fileURL(root: root)
        do {
            try fileStore.save(DeploymentVerificationStateFile(observations: observations), to: url)
        } catch {
            AppLog.store.error("Could not save environment verification observations: \(error.localizedDescription)")
        }
    }
}
