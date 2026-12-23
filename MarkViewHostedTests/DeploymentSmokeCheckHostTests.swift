import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension DeploymentVerificationHostTests {
    // MARK: - I-2: Required smoke checks evaluation (ACs #10, #11, #12, #13, #14, #15)

    func testSmokeCheckEvaluationRulesCoverAllRequiredAndNonRequiredCases() {
        let titles = ["api": "API Health", "db": "Database", "diag": "Diagnostic"]
        assertEmptyRequiredSetIsUnknown(titles: titles)
        assertNonRequiredFailuresAreIgnored(titles: titles)
        assertRequiredFailureBeatsUnavailable(titles: titles)
        assertUnavailableRequiredIsUnknown(titles: titles)
    }

    private func assertEmptyRequiredSetIsUnknown(titles: [String: String]) {
        // AC #13: Empty required set yields Unknown even if non-required checks pass or fail.
        let emptyRequiredWithPass = SmokeCheckEvaluator.evaluate(
            requiredCheckIDs: [],
            currentResults: [ObservedCheckResult(id: "diag", status: .ok)],
            titlesByID: titles
        )
        XCTAssertEqual(emptyRequiredWithPass.outcome, .unknown)

        let emptyRequiredWithFail = SmokeCheckEvaluator.evaluate(
            requiredCheckIDs: [],
            currentResults: [ObservedCheckResult(id: "diag", status: .fail)],
            titlesByID: titles
        )
        XCTAssertEqual(emptyRequiredWithFail.outcome, .unknown)
    }

    private func assertNonRequiredFailuresAreIgnored(titles: [String: String]) {
        // AC #11 + AC #15: Nonempty required set where all required checks pass yields Pass;
        // failing or unknown non-required checks leave the result unchanged.
        let allRequiredPassNonRequiredFail = SmokeCheckEvaluator.evaluate(
            requiredCheckIDs: ["api", "db"],
            currentResults: [
                ObservedCheckResult(id: "api", status: .ok),
                ObservedCheckResult(id: "db", status: .ok),
                ObservedCheckResult(id: "diag", status: .fail),
            ],
            titlesByID: titles
        )
        XCTAssertEqual(allRequiredPassNonRequiredFail.outcome, .pass)
        XCTAssertEqual(allRequiredPassNonRequiredFail.passedIDs, ["api", "db"])
    }

    private func assertRequiredFailureBeatsUnavailable(titles: [String: String]) {
        // AC #12: Any required check failure yields Failed even if another required check is unavailable.
        let failedBeatsUnavailable = SmokeCheckEvaluator.evaluate(
            requiredCheckIDs: ["api", "db"],
            currentResults: [
                ObservedCheckResult(id: "api", status: .fail, detail: "HTTP 500"),
                // "db" intentionally missing (unavailable)
                ObservedCheckResult(id: "diag", status: .ok),
            ],
            titlesByID: titles
        )
        XCTAssertEqual(failedBeatsUnavailable.outcome, .failed)
        XCTAssertEqual(failedBeatsUnavailable.failedIDs, ["api"])
        XCTAssertEqual(failedBeatsUnavailable.unavailableIDs, ["db"])
    }

    private func assertUnavailableRequiredIsUnknown(titles: [String: String]) {
        // AC #14: No required failure + at least one required result unavailable (missing or .unknown) yields Unknown.
        let missingOneRequired = SmokeCheckEvaluator.evaluate(
            requiredCheckIDs: ["api", "db"],
            currentResults: [
                ObservedCheckResult(id: "api", status: .ok),
                ObservedCheckResult(id: "diag", status: .ok),
            ],
            titlesByID: titles
        )
        XCTAssertEqual(missingOneRequired.outcome, .unknown)
        XCTAssertEqual(missingOneRequired.unavailableIDs, ["db"])

        let explicitUnknownRequired = SmokeCheckEvaluator.evaluate(
            requiredCheckIDs: ["api", "db"],
            currentResults: [
                ObservedCheckResult(id: "api", status: .ok),
                ObservedCheckResult(id: "db", status: .unknown),
            ],
            titlesByID: titles
        )
        XCTAssertEqual(explicitUnknownRequired.outcome, .unknown)
        XCTAssertEqual(explicitUnknownRequired.unavailableIDs, ["db"])
    }

    func testEarlierObservationCheckResultDoesNotCarryOverWhenLaterObservationIsUnavailable() async throws {
        // AC #10, #14: Owner selects required checks; observation 1 passes both;
        // observation 2 omits one required check (e.g. unavailable/held) -> result becomes Unknown, NOT Pass.
        let root = try tempFolder("deploy-smoke-carryover")
        defer { try? FileManager.default.removeItem(at: root) }

        let expectedSHA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let fetcher = ScriptedGitHubFetcher()
        fetcher.set(
            deployments: [GitHubDeploymentRecord(id: 10, sha: expectedSHA, ref: "main", environment: "staging", createdAt: date("2026-12-07T15:00:00Z"))],
            statuses: [10: [GitHubDeploymentStatusRecord(id: 1, state: .success, createdAt: date("2026-12-07T15:01:00Z"))]]
        )
        let executorFactory = scriptedProbes(revision: expectedSHA, checks: """
            @@MV|os|Linux
            @@MV|host|staging
            @@MV|check|health|ok|200
            @@MV|check|ready|ok|200
            """)

        let store = DeploymentStore(executorFactory: executorFactory, githubDeployments: fetcher)
        store.setRoot(root)
        store.add(threeCheckStaging())
        // Initially no checks are required -> AC #13 Unknown.
        await store.refresh("staging")
        XCTAssertEqual(store.states["staging"]?.verification?.smokeCheckResult, .unknown)

        // Owner selects health + ready as required (AC #10) -> re-evaluates current observation -> Pass (AC #11).
        store.setSmokeCheckRequired(environmentID: "staging", checkID: "health", required: true)
        store.setSmokeCheckRequired(environmentID: "staging", checkID: "ready", required: true)
        XCTAssertEqual(store.states["staging"]?.verification?.smokeCheckResult, .pass)

        // Persisted required selection reloads across store restarts.
        let reloaded = DeploymentStore(executorFactory: executorFactory, githubDeployments: fetcher)
        reloaded.setRoot(root)
        XCTAssertEqual(reloaded.environment("staging")?.requiredSmokeCheckIDs, ["health", "ready"])

        // Next observation: "ready" result is unavailable (not emitted in new probe) -> MUST be Unknown (AC #14).
        executorFactory.setHandler(Self.probeHandler(revision: expectedSHA, checks: """
            @@MV|os|Linux
            @@MV|host|staging
            @@MV|check|health|ok|200
            """))
        await store.refresh("staging")
        let secondObservation = try XCTUnwrap(store.states["staging"]?.verification)
        XCTAssertEqual(secondObservation.smokeCheckResult, .unknown, "Earlier Pass for 'ready' must never satisfy a new observation where 'ready' is unavailable")
        XCTAssertEqual(secondObservation.smokeCheck.unavailableIDs, ["ready"])
    }

    private static func probeHandler(revision: String, checks: String) -> @Sendable (String, String?) -> CommandResult {
        { command, _ in
            if command == "sh -s" {
                return CommandResult(status: 0, stdout: checks, stderr: "")
            }
            return CommandResult(status: 0, stdout: revision + "\n", stderr: "")
        }
    }

    private func scriptedProbes(revision: String, checks: String) -> ScriptedExecutorFactory {
        ScriptedExecutorFactory(Self.probeHandler(revision: revision, checks: checks))
    }

    private func threeCheckStaging() -> DeploymentEnvironment {
        var staging = DeploymentEnvironment(id: "", name: "Staging", kind: .local)
        staging.checks = [
            DeploymentCheck(id: "health", title: "Health", kind: .http, target: "https://staging.example.com/health"),
            DeploymentCheck(id: "ready", title: "Ready", kind: .http, target: "https://staging.example.com/ready"),
            DeploymentCheck(id: "diag", title: "Diagnostic", kind: .http, target: "https://staging.example.com/diag"),
        ]
        staging.versionProbe = DeploymentVersionProbe(kind: .command, target: "cat /srv/app/REVISION")
        return staging
    }
}
