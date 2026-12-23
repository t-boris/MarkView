import Foundation

// MARK: - Smoke Checks (I-2, DEC-003)

/// Result of evaluating the owner-selected required smoke checks for one observation (DEC-003).
enum SmokeCheckOutcome: String, Codable, Equatable, Sendable {
    case pass = "Pass"
    case failed = "Failed"
    case unknown = "Unknown"
}

/// One check result captured in a single observation (never carried over from an earlier observation).
struct ObservedCheckResult: Codable, Equatable, Sendable {
    enum Status: String, Codable, Equatable, Sendable { case ok, fail, unknown }
    var id: String
    var status: Status
    var detail: String

    init(id: String, status: Status, detail: String = "") {
        self.id = id
        self.status = status
        self.detail = detail
    }

    init(_ result: SystemSnapshot.CheckResult) {
        self.id = result.id
        switch result.status {
        case .ok: self.status = .ok
        case .fail: self.status = .fail
        case .unknown: self.status = .unknown
        }
        self.detail = result.detail
    }
}

/// Detailed smoke-check evaluation for one observation (DEC-003, REQ-001 ACs #10–#15).
struct SmokeCheckEvaluation: Codable, Equatable, Sendable {
    var outcome: SmokeCheckOutcome
    var requiredCheckIDs: [String]
    var passedIDs: [String]
    var failedIDs: [String]
    var unavailableIDs: [String]
    var summary: String
}

/// Pure evaluator for owner-selected required smoke checks on one observation.
enum SmokeCheckEvaluator {
    /// Evaluates required smoke checks strictly from `currentResults` of this observation:
    /// - Empty required set -> `Unknown` (AC #13).
    /// - Any required check failed -> `Failed`, even if another required check is unavailable (AC #12).
    /// - No required check failed and at least one required check unavailable -> `Unknown` (AC #14).
    /// - Nonempty required set and every required check passed -> `Pass` (AC #11).
    /// - Checks outside `requiredCheckIDs` have no effect (AC #15).
    static func evaluate(
        requiredCheckIDs: [String],
        currentResults: [ObservedCheckResult],
        titlesByID: [String: String] = [:]
    ) -> SmokeCheckEvaluation {
        // Preserve order and deduplicate required IDs.
        var seen = Set<String>()
        let required = requiredCheckIDs.filter { !$0.isEmpty && seen.insert($0).inserted }

        guard !required.isEmpty else {
            return SmokeCheckEvaluation(
                outcome: .unknown,
                requiredCheckIDs: [],
                passedIDs: [],
                failedIDs: [],
                unavailableIDs: [],
                summary: "No required smoke checks selected."
            )
        }

        let tally = tally(required, in: currentResults)
        let (outcome, summary) = verdict(on: tally, titlesByID: titlesByID)
        return SmokeCheckEvaluation(
            outcome: outcome,
            requiredCheckIDs: required,
            passedIDs: tally.passed,
            failedIDs: tally.failed,
            unavailableIDs: tally.unavailable,
            summary: summary
        )
    }

    /// Each required check under what this observation says about it.
    private struct Tally {
        var passed: [String] = []
        var failed: [String] = []
        var unavailable: [String] = []
    }

    private static func tally(_ required: [String], in currentResults: [ObservedCheckResult]) -> Tally {
        // Index only results from the current observation (latest entry wins if duplicated).
        var byID: [String: ObservedCheckResult] = [:]
        for result in currentResults {
            byID[result.id] = result
        }

        var tally = Tally()
        for id in required {
            guard let result = byID[id] else {
                tally.unavailable.append(id)
                continue
            }
            switch result.status {
            case .ok: tally.passed.append(id)
            case .fail: tally.failed.append(id)
            case .unknown: tally.unavailable.append(id)
            }
        }
        return tally
    }

    /// The outcome of a nonempty required set and the sentence that explains it.
    private static func verdict(on tally: Tally, titlesByID: [String: String]) -> (SmokeCheckOutcome, String) {
        func label(_ id: String) -> String {
            let title = (titlesByID[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? id : title
        }

        let failed = tally.failed, unavailable = tally.unavailable
        if !failed.isEmpty {
            let failedNames = failed.map(label).joined(separator: ", ")
            let suffix = unavailable.isEmpty ? "" : " (\(unavailable.count) unavailable)"
            return (.failed, "Required check\(failed.count == 1 ? "" : "s") failed: \(failedNames)\(suffix).")
        }

        if !unavailable.isEmpty {
            let missingNames = unavailable.map(label).joined(separator: ", ")
            return (.unknown, "Required check\(unavailable.count == 1 ? "" : "s") unavailable in current observation: \(missingNames).")
        }

        // Nothing failed or is missing: every required check passed.
        let count = tally.passed.count
        return (.pass, "\(count) of \(count) required smoke check\(count == 1 ? "" : "s") passed.")
    }
}
