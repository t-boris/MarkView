import Foundation

/// Qualifying environment verification evidence attached as supplementary proof to the existing
/// Cockpit release criterion (DEC-002, REQ-001 ACs #16–#24).
struct CockpitEnvironmentVerificationEvidence: Codable, Equatable, Sendable {
    var observationID: UUID
    var environmentID: String
    var environmentName: String
    var githubEnvironment: String
    var expectedRevision: String
    var observedRevision: String
    var deploymentStatus: String
    var smokeCheckResult: SmokeCheckOutcome
    var observedAt: Date

    /// Human-readable environment label, falling back to GitHub environment name or environment ID.
    var displayEnvironment: String {
        let trimmed = environmentName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let gh = githubEnvironment.trimmingCharacters(in: .whitespacesAndNewlines)
        return gh.isEmpty ? environmentID : gh
    }

    /// Concise human-readable summary naming the environment, short observed revision, smoke-check result, and timestamp.
    var summary: String {
        let timestamp = Self.formatTimestamp(observedAt)
        return "Environment verified: \(displayEnvironment) serving \(DeploymentRevision.short(observedRevision)) (Smoke check: \(smokeCheckResult.rawValue), \(timestamp))."
    }

    /// True when `target` names this evidence's environment by id, display name, or GitHub environment name (case-insensitive).
    func matchesEnvironment(_ target: String) -> Bool {
        let wanted = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return false }
        let candidates = [environmentID, environmentName, githubEnvironment]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        return candidates.contains(wanted)
    }

    /// True when this stored evidence still applies to `targetEnvironment` and (when known) `deliveryRevision`.
    func applies(toTarget targetEnvironment: String?, deliveryRevision: String?) -> Bool {
        guard smokeCheckResult == .pass,
              let target = targetEnvironment,
              !CockpitStepPolicy.isDeploymentDisabled(target),
              matchesEnvironment(target) else {
            return false
        }
        let obs = DeploymentRevision.normalize(observedRevision)
        let exp = DeploymentRevision.normalize(expectedRevision)
        guard !obs.isEmpty, !exp.isEmpty, DeploymentRevision.matches(obs, exp) else {
            return false
        }
        if let rawDelivery = deliveryRevision {
            let delivery = DeploymentRevision.normalize(rawDelivery)
            if !delivery.isEmpty {
                guard DeploymentRevision.matches(obs, delivery),
                      DeploymentRevision.matches(exp, delivery) else {
                    return false
                }
            }
        }
        return true
    }

    /// Evaluates whether `observation` qualifies as Cockpit release evidence against an explicit
    /// `currentExpectedRevision` (which MUST be non-nil and match `observation.observedRevision`).
    /// Enforces every condition of REQ-001 ACs #16–#24 and DEC-002.
    static func qualifying(
        observation: EnvironmentVerificationObservation,
        currentExpectedRevision: String?,
        targetEnvironment: String?,
        deliveryRevision: String?
    ) -> CockpitEnvironmentVerificationEvidence? {
        // 1. Target environment must be configured and enabled.
        guard let target = targetEnvironment,
              !CockpitStepPolicy.isDeploymentDisabled(target) else {
            return nil
        }
        // 2. Observation must match the run's target environment (AC #18).
        guard observation.matchesEnvironment(target) else {
            return nil
        }
        // 3. Smoke-check result for the observation must be Pass (AC #17, #23).
        guard observation.smokeCheckResult == .pass else {
            return nil
        }
        // 4. Observed running revision must be known and non-empty.
        guard let rawObserved = observation.observedRevision else {
            return nil
        }
        let observed = DeploymentRevision.normalize(rawObserved)
        guard !observed.isEmpty else {
            return nil
        }
        // 5. Observation's own expected revision must be non-empty and match the observed revision.
        guard let rawObsExpected = observation.expectedRevision else {
            return nil
        }
        let obsExpected = DeploymentRevision.normalize(rawObsExpected)
        guard !obsExpected.isEmpty,
              DeploymentRevision.matches(observed, obsExpected) else {
            return nil
        }
        // 6. Current expected revision for the environment must be known and match both observed and observation's expected (AC #20).
        guard let rawCurrentExpected = currentExpectedRevision else {
            return nil
        }
        let currentExpected = DeploymentRevision.normalize(rawCurrentExpected)
        guard !currentExpected.isEmpty,
              DeploymentRevision.matches(observed, currentExpected),
              DeploymentRevision.matches(obsExpected, currentExpected) else {
            return nil
        }
        // 7. Run's delivery revision must be known and match observed and current expected revisions (AC #19, #24).
        guard let rawDelivery = deliveryRevision else {
            return nil
        }
        let delivery = DeploymentRevision.normalize(rawDelivery)
        guard !delivery.isEmpty,
              DeploymentRevision.matches(observed, delivery),
              DeploymentRevision.matches(currentExpected, delivery) else {
            return nil
        }

        return CockpitEnvironmentVerificationEvidence(
            observationID: observation.id,
            environmentID: observation.environmentID,
            environmentName: observation.environmentName,
            githubEnvironment: observation.githubEnvironment,
            expectedRevision: currentExpected,
            observedRevision: observed,
            deploymentStatus: observation.deploymentStatus.rawValue,
            smokeCheckResult: observation.smokeCheckResult,
            observedAt: observation.observedAt
        )
    }

    /// Convenience overload when no separate live `currentExpectedRevision` override is available:
    /// evaluates against `observation.expectedRevision`.
    static func qualifying(
        observation: EnvironmentVerificationObservation,
        targetEnvironment: String?,
        deliveryRevision: String?
    ) -> CockpitEnvironmentVerificationEvidence? {
        qualifying(
            observation: observation,
            currentExpectedRevision: observation.expectedRevision,
            targetEnvironment: targetEnvironment,
            deliveryRevision: deliveryRevision
        )
    }

    /// Selects the newest qualifying evidence from `observations` for `targetEnvironment` and `deliveryRevision`.
    /// Only the latest observation per environment ID is eligible (an older Pass cannot override a newer Failed/Unknown
    /// observation for the same environment). When `currentExpectedRevisions` is non-nil, lookup fails closed (`nil`)
    /// if the environment is absent or mapped to `nil`.
    static func selectQualifying(
        from observations: [EnvironmentVerificationObservation],
        currentExpectedRevisions: [String: String?]?,
        targetEnvironment: String?,
        deliveryRevision: String?
    ) -> CockpitEnvironmentVerificationEvidence? {
        guard let target = targetEnvironment,
              !CockpitStepPolicy.isDeploymentDisabled(target) else {
            return nil
        }
        let latestByEnvironment = latestObservationsPerEnvironment(from: observations, matching: target)
        for observation in latestByEnvironment {
            let expected: String?
            if let overrides = currentExpectedRevisions {
                expected = lookupExpectedRevision(for: observation, in: overrides)
            } else {
                expected = observation.expectedRevision
            }
            if let evidence = qualifying(
                observation: observation,
                currentExpectedRevision: expected,
                targetEnvironment: target,
                deliveryRevision: deliveryRevision
            ) {
                return evidence
            }
        }
        return nil
    }

    /// Returns the newest observation per matching environment ID, sorted newest `observedAt` first.
    static func latestObservationsPerEnvironment(
        from observations: [EnvironmentVerificationObservation],
        matching targetEnvironment: String
    ) -> [EnvironmentVerificationObservation] {
        let matching = observations.filter { $0.matchesEnvironment(targetEnvironment) }
        var latestByID: [String: EnvironmentVerificationObservation] = [:]
        for obs in matching {
            let key = obs.environmentID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let existing = latestByID[key] {
                if obs.observedAt > existing.observedAt
                    || (obs.observedAt == existing.observedAt && obs.id.uuidString > existing.id.uuidString) {
                    latestByID[key] = obs
                }
            } else {
                latestByID[key] = obs
            }
        }
        return latestByID.values.sorted { lhs, rhs in
            if lhs.observedAt != rhs.observedAt { return lhs.observedAt > rhs.observedAt }
            return lhs.id.uuidString > rhs.id.uuidString
        }
    }

    private static func lookupExpectedRevision(
        for observation: EnvironmentVerificationObservation,
        in overrides: [String: String?]
    ) -> String? {
        let envID = observation.environmentID.trimmingCharacters(in: .whitespacesAndNewlines)
        let ghEnv = observation.githubEnvironment.trimmingCharacters(in: .whitespacesAndNewlines)
        let envName = observation.environmentName.trimmingCharacters(in: .whitespacesAndNewlines)
        let keys = [envID, envID.lowercased(), ghEnv, ghEnv.lowercased(), envName, envName.lowercased()]
        for key in keys where !key.isEmpty {
            if let entry = overrides[key] {
                return entry
            }
        }
        let lowerKeys = Set(keys.filter { !$0.isEmpty }.map { $0.lowercased() })
        for (key, value) in overrides {
            if lowerKeys.contains(key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                return value
            }
        }
        return nil
    }

    private static func formatTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
