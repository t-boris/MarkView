import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The staging store, its scripted GitHub and probes, and the revisions of one release.
private struct StagingRelease {
    let oldRev = "1111111111111111111111111111111111111111"
    let newRev = "2222222222222222222222222222222222222222"
    let newerRev = "3333333333333333333333333333333333333333"
    let fetcher: DeploymentVerificationHostTests.ScriptedGitHubFetcher
    let executorFactory: DeploymentVerificationHostTests.ScriptedExecutorFactory
    let store: DeploymentStore
    let plan: CockpitPlan
    let releaseStep: CockpitStep
}

extension DeploymentVerificationHostTests {
    // MARK: - I-4: Staging lifecycle & Cockpit release criterion attachment (ACs #16–#24)

    func testStagingTransitionFromDispatchThroughOldRevisionMismatchFailedSmokeToVerifiedPassAndCockpitEvidence() async throws {
        // Exercises ACs #1, #3, #4, #7, #8, #11, #12, #16, #17, #20, #21, #22, #23, #24 end-to-end!
        let root = try tempFolder("deploy-staging-lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let release = try stagingRelease(root: root)
        try await assertOldRevisionMismatchSuppliesNoEvidence(release)
        try await assertFailedSmokeSuppliesNoEvidence(release)
        let (observation, qualifying) = try await assertVerifiedPassSuppliesEvidence(release)
        try assertReleaseCriterion(release, qualifying: qualifying)
        assertSupersededRevisionIsNotVerified(release, observation: observation)
    }

    private func stagingRelease(root: URL) throws -> StagingRelease {
        let fetcher = ScriptedGitHubFetcher()
        let executorFactory = ScriptedExecutorFactory { _, _ in CommandResult(status: 1, stdout: "", stderr: "uninitialized") }

        let store = DeploymentStore(executorFactory: executorFactory, githubDeployments: fetcher)
        store.setRoot(root)
        var staging = DeploymentEnvironment(id: "", name: "Staging", kind: .local)
        staging.checks = [
            DeploymentCheck(id: "api", title: "API Health", kind: .http, target: "https://staging.example.com/health", requiredForSmoke: true),
            DeploymentCheck(id: "optional", title: "Optional Metric", kind: .http, target: "https://staging.example.com/metrics", requiredForSmoke: nil),
        ]
        staging.versionProbe = DeploymentVersionProbe(kind: .command, target: "cat /srv/app/REVISION")
        store.add(staging)

        let plan = managedPlan(targetEnvironment: "staging", deployMode: .require)
        let releaseStep = try XCTUnwrap(plan.steps.first { $0.kind == .release })
        return StagingRelease(fetcher: fetcher, executorFactory: executorFactory, store: store, plan: plan, releaseStep: releaseStep)
    }

    private func assertOldRevisionMismatchSuppliesNoEvidence(_ release: StagingRelease) async throws {
        let store = release.store, oldRev = release.oldRev, newRev = release.newRev
        let fetcher = release.fetcher, executorFactory = release.executorFactory
        // Step 1 (AC #22): New staging deployment (newRev, in_progress) dispatched while staging still serves oldRev.
        fetcher.set(
            deployments: [
                GitHubDeploymentRecord(id: 1, sha: oldRev, ref: "main", environment: "staging", createdAt: date("2026-12-07T10:00:00Z")),
                GitHubDeploymentRecord(id: 2, sha: newRev, ref: "main", environment: "staging", createdAt: date("2026-12-07T11:00:00Z")),
            ],
            statuses: [
                1: [GitHubDeploymentStatusRecord(id: 10, state: .success, createdAt: date("2026-12-07T10:05:00Z"))],
                2: [GitHubDeploymentStatusRecord(id: 20, state: .inProgress, description: "Deploying newRev", createdAt: date("2026-12-07T11:00:10Z"))],
            ]
        )
        executorFactory.setHandler { command, _ in
            if command == "sh -s" {
                return CommandResult(status: 0, stdout: Self.probeStdout(checks: [("api", "ok", "200"), ("optional", "ok", "200")]), stderr: "")
            }
            return CommandResult(status: 0, stdout: oldRev + "\n", stderr: "")
        }

        await store.refresh("staging")
        let obsMismatch = try XCTUnwrap(store.states["staging"]?.verification)
        XCTAssertEqual(obsMismatch.expectedRevision, newRev)
        XCTAssertEqual(obsMismatch.deploymentStatus, .inProgress)
        XCTAssertEqual(obsMismatch.observedRevision, oldRev)
        XCTAssertEqual(obsMismatch.comparison, .mismatch, "AC #7, #22: staging still serving old revision must show mismatch")
        XCTAssertEqual(obsMismatch.smokeCheckResult, .pass)
        XCTAssertNil(
            CockpitEnvironmentVerificationEvidence.qualifying(
                observation: obsMismatch,
                currentExpectedRevision: newRev,
                targetEnvironment: "staging",
                deliveryRevision: newRev
            ),
            "Mismatched observation must supply no Cockpit evidence"
        )
    }

    private func assertFailedSmokeSuppliesNoEvidence(_ release: StagingRelease) async throws {
        let store = release.store, oldRev = release.oldRev, newRev = release.newRev
        let fetcher = release.fetcher, executorFactory = release.executorFactory
        // Step 2 (AC #23): Staging now serves newRev, but required smoke check fails -> no Cockpit evidence.
        fetcher.set(
            deployments: [
                GitHubDeploymentRecord(id: 1, sha: oldRev, ref: "main", environment: "staging", createdAt: date("2026-12-07T10:00:00Z")),
                GitHubDeploymentRecord(id: 2, sha: newRev, ref: "main", environment: "staging", createdAt: date("2026-12-07T11:00:00Z")),
            ],
            statuses: [
                2: [GitHubDeploymentStatusRecord(id: 21, state: .success, description: "Deployed newRev", createdAt: date("2026-12-07T11:02:00Z"))],
            ]
        )
        executorFactory.setHandler { command, _ in
            if command == "sh -s" {
                return CommandResult(status: 0, stdout: Self.probeStdout(checks: [("api", "fail", "500"), ("optional", "ok", "200")]), stderr: "")
            }
            return CommandResult(status: 0, stdout: newRev + "\n", stderr: "")
        }

        await store.refresh("staging")
        let obsFailedSmoke = try XCTUnwrap(store.states["staging"]?.verification)
        XCTAssertEqual(obsFailedSmoke.comparison, .matched)
        XCTAssertEqual(obsFailedSmoke.smokeCheckResult, .failed)
        XCTAssertNil(
            CockpitEnvironmentVerificationEvidence.qualifying(
                observation: obsFailedSmoke,
                currentExpectedRevision: newRev,
                targetEnvironment: "staging",
                deliveryRevision: newRev
            ),
            "AC #17, #23: Failed smoke check must provide no Cockpit evidence"
        )
    }

    private func assertVerifiedPassSuppliesEvidence(
        _ release: StagingRelease
    ) async throws -> (EnvironmentVerificationObservation, CockpitEnvironmentVerificationEvidence) {
        let store = release.store, newRev = release.newRev
        let executorFactory = release.executorFactory
        // Step 3 (AC #16, #24): Staging serves newRev and required smoke check passes (even if optional check fails!).
        executorFactory.setHandler { command, _ in
            if command == "sh -s" {
                return CommandResult(status: 0, stdout: Self.probeStdout(checks: [("api", "ok", "200"), ("optional", "fail", "503")]), stderr: "")
            }
            return CommandResult(status: 0, stdout: newRev + "\n", stderr: "")
        }

        await store.refresh("staging")
        let obsVerified = try XCTUnwrap(store.states["staging"]?.verification)
        XCTAssertEqual(obsVerified.comparison, .matched)
        XCTAssertEqual(obsVerified.smokeCheckResult, .pass, "AC #15: Non-required check failure must not affect smoke-check result")

        let qualifying = try XCTUnwrap(
            CockpitEnvironmentVerificationEvidence.qualifying(
                observation: obsVerified,
                currentExpectedRevision: newRev,
                targetEnvironment: "staging",
                deliveryRevision: newRev
            ),
            "AC #16, #24: Matching environment, matching revision, and Pass smoke check must attach evidence"
        )
        XCTAssertEqual(qualifying.environmentID, "staging")
        XCTAssertEqual(qualifying.observedRevision, newRev)
        XCTAssertEqual(qualifying.smokeCheckResult, .pass)
        return (obsVerified, qualifying)
    }

    private func assertReleaseCriterion(_ release: StagingRelease, qualifying: CockpitEnvironmentVerificationEvidence) throws {
        let newRev = release.newRev, plan = release.plan, releaseStep = release.releaseStep
        // Attach to Cockpit release criterion: release support includes environment verification evidence.
        let deliveryWithBoth = CockpitDeliveryEvidence(
            head: newRev,
            currentBranch: "feat/sample-release",
            branchExists: true,
            github: true,
            pullRequest: .init(number: 42, url: "https://example.invalid/42", state: "MERGED", headSHA: newRev, mergeCommit: newRev),
            checks: .passed,
            release: "v7.28.0",
            environmentVerification: qualifying
        )
        guard case .supported(let withEnvText) = CockpitManagedRun.support(
            for: releaseStep,
            feature: plan.feature!,
            evidence: CockpitSupportEvidence(results: [], managed: CockpitManagedState(), delivery: deliveryWithBoth)
        ) else {
            return XCTFail("Expected release criterion to be supported")
        }
        XCTAssertTrue(withEnvText.contains("v7.28.0"))
        XCTAssertTrue(withEnvText.contains("Staging") && withEnvText.contains("222222222") && withEnvText.contains("Pass"), withEnvText)
        try assertDeliveryStatus(release, delivery: deliveryWithBoth, qualifying: qualifying)
    }

    private func assertDeliveryStatus(
        _ release: StagingRelease, delivery: CockpitDeliveryEvidence, qualifying: CockpitEnvironmentVerificationEvidence
    ) throws {
        var deliveryWithBoth = delivery
        let plan = release.plan, releaseStep = release.releaseStep
        // Delivery status attaches supplementary environment verification exclusively to the `.release` line.
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0))
        run.updateManaged { state in
            CockpitManagedRun.applyObservedDelivery(deliveryWithBoth, to: &state)
        }
        let lines = CockpitManagedRun.deliveryStatus(run)
        let releaseLine = try XCTUnwrap(lines.first { $0.stepID == releaseStep.id })
        XCTAssertEqual(releaseLine.environmentVerification, qualifying)
        XCTAssertTrue(lines.filter { $0.stepID != releaseStep.id }.allSatisfy { $0.environmentVerification == nil })

        // AC #21: Published release satisfies the release criterion WITHOUT environment verification evidence.
        deliveryWithBoth.environmentVerification = nil
        guard case .supported(let releaseOnlyText) = CockpitManagedRun.support(
            for: releaseStep,
            feature: plan.feature!,
            evidence: CockpitSupportEvidence(results: [], managed: CockpitManagedState(), delivery: deliveryWithBoth)
        ) else {
            return XCTFail("AC #21: Published release must satisfy the release criterion without environment verification")
        }
        XCTAssertEqual(releaseOnlyText, "Release v7.28.0 contains the merged work.")

        // DEC-002: Environment verification alone does NOT satisfy `.release` without a published release or passed step.
        var envOnlyDelivery = deliveryWithBoth
        envOnlyDelivery.release = nil
        envOnlyDelivery.environmentVerification = qualifying
        XCTAssertEqual(
            CockpitManagedRun.support(for: releaseStep, feature: plan.feature!, evidence: .init(results: [], managed: CockpitManagedState(), delivery: envOnlyDelivery)),
            .unsupported
        )
    }

    private func assertSupersededRevisionIsNotVerified(_ release: StagingRelease, observation obsVerified: EnvironmentVerificationObservation) {
        let newRev = release.newRev, newerRev = release.newerRev
        // AC #20: After a new deployment (newerRev) becomes the selected target, the earlier Pass observation for newRev cannot verify newerRev.
        XCTAssertNil(
            CockpitEnvironmentVerificationEvidence.qualifying(
                observation: obsVerified,
                currentExpectedRevision: newerRev,
                targetEnvironment: "staging",
                deliveryRevision: newerRev
            ),
            "AC #20: Earlier Pass observation cannot verify newly selected deployment revision"
        )
        XCTAssertNil(
            CockpitEnvironmentVerificationEvidence.qualifying(
                observation: obsVerified,
                currentExpectedRevision: newerRev,
                targetEnvironment: "staging",
                deliveryRevision: newRev
            ),
            "AC #16, #20: Observed revision must also match the CURRENT expected revision"
        )
    }
}
