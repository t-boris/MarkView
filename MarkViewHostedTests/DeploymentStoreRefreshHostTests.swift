import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Three revisions served to one staging store.
private struct RefreshedStaging {
    let rev1 = "1111111111111111111111111111111111111111"
    let rev2 = "2222222222222222222222222222222222222222"
    let prodRev = "9999999999999999999999999999999999999999"
    let fetcher: DeploymentVerificationHostTests.ScriptedGitHubFetcher
    let executorFactory: DeploymentVerificationHostTests.ScriptedExecutorFactory
    let store: DeploymentStore
}

extension DeploymentVerificationHostTests {
    func testStoreRefreshSupersedesTargetOnNewDeployIgnoresOtherEnvironmentsOlderStatusesAndHandlesUnavailableProbes() async throws {
        // Exercises ACs #3, #4, #5, #6, #8, #9 directly through `DeploymentStore.refresh`.
        let root = try tempFolder("deploy-store-multi-refresh")
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = refreshedStaging(root: root)
        await assertFirstDeploymentMatches(staging)
        await assertNewerDeploymentSupersedes(staging)
        await assertOtherEnvironmentsAndLateStatusesAreIgnored(staging)
        await assertUnavailableSourcesAreUnknown(staging)
    }

    private func refreshedStaging(root: URL) -> RefreshedStaging {
        let rev1 = "1111111111111111111111111111111111111111"
        let fetcher = ScriptedGitHubFetcher()
        let executorFactory = ScriptedExecutorFactory { command, _ in
            if command == "sh -s" {
                return CommandResult(status: 0, stdout: Self.probeStdout(checks: [("health", "ok", "200")]), stderr: "")
            }
            return CommandResult(status: 0, stdout: rev1 + "\n", stderr: "")
        }

        let store = DeploymentStore(executorFactory: executorFactory, githubDeployments: fetcher)
        store.setRoot(root)
        var staging = DeploymentEnvironment(id: "", name: "Staging", kind: .local)
        staging.checks = [DeploymentCheck(id: "health", title: "Health", kind: .http, target: "https://staging.example.com/health", requiredForSmoke: true)]
        staging.versionProbe = DeploymentVersionProbe(kind: .command, target: "cat /srv/app/REVISION")
        store.add(staging)
        return RefreshedStaging(fetcher: fetcher, executorFactory: executorFactory, store: store)
    }

    private func assertFirstDeploymentMatches(_ staging: RefreshedStaging) async {
        let store = staging.store, fetcher = staging.fetcher, rev1 = staging.rev1
        // Refresh 1: initial staging deployment #1 (rev1, success) matches rev1.
        fetcher.set(
            deployments: [GitHubDeploymentRecord(id: 1, sha: rev1, ref: "main", environment: "staging", createdAt: date("2026-12-07T10:00:00Z"))],
            statuses: [1: [GitHubDeploymentStatusRecord(id: 10, state: .success, createdAt: date("2026-12-07T10:01:00Z"))]]
        )
        await store.refresh("staging")
        XCTAssertEqual(store.states["staging"]?.verification?.expectedRevision, rev1)
        XCTAssertEqual(store.states["staging"]?.verification?.comparison, .matched)
    }

    private func assertNewerDeploymentSupersedes(_ staging: RefreshedStaging) async {
        let store = staging.store, fetcher = staging.fetcher, rev1 = staging.rev1, rev2 = staging.rev2
        // Refresh 2 (AC #4): new staging deployment #2 (rev2, in_progress) supersedes #1 on refresh.
        fetcher.set(
            deployments: [
                GitHubDeploymentRecord(id: 1, sha: rev1, ref: "main", environment: "staging", createdAt: date("2026-12-07T10:00:00Z")),
                GitHubDeploymentRecord(id: 2, sha: rev2, ref: "main", environment: "staging", createdAt: date("2026-12-07T10:10:00Z")),
            ],
            statuses: [
                1: [GitHubDeploymentStatusRecord(id: 10, state: .success, createdAt: date("2026-12-07T10:01:00Z"))],
                2: [GitHubDeploymentStatusRecord(id: 20, state: .inProgress, createdAt: date("2026-12-07T10:10:05Z"))],
            ]
        )
        await store.refresh("staging")
        XCTAssertEqual(store.states["staging"]?.verification?.expectedRevision, rev2)
        XCTAssertEqual(store.states["staging"]?.verification?.deploymentStatus, .inProgress)
        XCTAssertEqual(store.states["staging"]?.verification?.comparison, .mismatch)
    }

    private func assertOtherEnvironmentsAndLateStatusesAreIgnored(_ staging: RefreshedStaging) async {
        let store = staging.store, fetcher = staging.fetcher
        let rev1 = staging.rev1, rev2 = staging.rev2, prodRev = staging.prodRev
        // Refresh 3 (AC #5, #6): deployment #3 for production + late status update on older staging #1 leave staging target #2 unchanged.
        fetcher.set(
            deployments: [
                GitHubDeploymentRecord(id: 1, sha: rev1, ref: "main", environment: "staging", createdAt: date("2026-12-07T10:00:00Z"), updatedAt: date("2026-12-07T10:25:00Z")),
                GitHubDeploymentRecord(id: 2, sha: rev2, ref: "main", environment: "staging", createdAt: date("2026-12-07T10:10:00Z"), updatedAt: date("2026-12-07T10:10:05Z")),
                GitHubDeploymentRecord(id: 3, sha: prodRev, ref: "main", environment: "production", createdAt: date("2026-12-07T10:20:00Z"), updatedAt: date("2026-12-07T10:20:00Z")),
            ],
            statuses: [
                1: [GitHubDeploymentStatusRecord(id: 11, state: .inactive, createdAt: date("2026-12-07T10:25:00Z"))],
                2: [GitHubDeploymentStatusRecord(id: 20, state: .inProgress, createdAt: date("2026-12-07T10:10:05Z"))],
                3: [GitHubDeploymentStatusRecord(id: 30, state: .success, createdAt: date("2026-12-07T10:21:00Z"))],
            ]
        )
        await store.refresh("staging")
        XCTAssertEqual(store.states["staging"]?.verification?.expectedDeployment?.deploymentID, 2)
        XCTAssertEqual(store.states["staging"]?.verification?.expectedRevision, rev2)
        XCTAssertEqual(store.states["staging"]?.verification?.deploymentStatus, .inProgress)
    }

    private func assertUnavailableSourcesAreUnknown(_ staging: RefreshedStaging) async {
        let store = staging.store, fetcher = staging.fetcher, executorFactory = staging.executorFactory
        // Refresh 4 (AC #8): version probe unavailable -> observed running revision is Unknown.
        executorFactory.setHandler { command, _ in
            if command == "sh -s" {
                return CommandResult(status: 0, stdout: Self.probeStdout(checks: [("health", "ok", "200")]), stderr: "")
            }
            return CommandResult(status: 1, stdout: "", stderr: "cat: /srv/app/REVISION: No such file or directory")
        }
        await store.refresh("staging")
        XCTAssertNil(store.states["staging"]?.verification?.observedRevision)
        XCTAssertEqual(store.states["staging"]?.verification?.comparison, .unknownObserved)

        // Refresh 5 (AC #9): GitHub deployments unavailable -> expected revision is Unknown.
        fetcher.set(deployments: [], statuses: [:], unavailableReason: "GitHub unreachable")
        await store.refresh("staging")
        XCTAssertNil(store.states["staging"]?.verification?.expectedRevision)
        XCTAssertEqual(store.states["staging"]?.verification?.comparison, .unknownBoth)
    }
}
