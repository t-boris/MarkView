import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension DeploymentVerificationHostTests {
    func testCockpitExcludesEvidenceForWrongEnvironmentWrongRevisionAndUnknownSmokeCheck() {
        let revA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let revB = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

        let prodEnv = productionEnvironment
        let prodTarget = GitHubDeploymentTarget(deploymentID: 1, sha: revA, ref: "main", environment: "production", status: .success)
        let prodPassObs = EnvironmentVerificationObservation.make(
            environment: prodEnv,
            resolution: .found(prodTarget),
            probeOutcome: .ok(revision: revA),
            currentCheckResults: [ObservedCheckResult(id: "h", status: .ok)],
            observedAt: date("2026-12-07T16:10:00Z")
        )

        assertOtherTargetsSupplyNoEvidence(prodPassObs, revision: revA, otherRevision: revB)
        assertUnknownSmokeSuppliesNoEvidence(prodEnv, target: prodTarget, earlierPass: prodPassObs, revision: revA)
    }

    private var productionEnvironment: DeploymentEnvironment {
        var prodEnv = DeploymentEnvironment(id: "production", name: "Production", kind: .local)
        prodEnv.checks = [DeploymentCheck(id: "h", title: "Health", kind: .http, target: "https://prod.example.com/health", requiredForSmoke: true)]
        return prodEnv
    }

    private func assertOtherTargetsSupplyNoEvidence(_ prodPassObs: EnvironmentVerificationObservation, revision revA: String, otherRevision revB: String) {
        // AC #18: Different environment excluded even when observed revision matches delivery revision and smoke is Pass.
        XCTAssertNil(
            CockpitEnvironmentVerificationEvidence.qualifying(
                observation: prodPassObs,
                currentExpectedRevision: revA,
                targetEnvironment: "staging",
                deliveryRevision: revA
            )
        )

        // AC #19: Different revision excluded even when environment matches and smoke is Pass.
        XCTAssertNil(
            CockpitEnvironmentVerificationEvidence.qualifying(
                observation: prodPassObs,
                currentExpectedRevision: revA,
                targetEnvironment: "production",
                deliveryRevision: revB
            )
        )
        // Disabled deployment target in Cockpit controls supplies no evidence.
        XCTAssertNil(
            CockpitEnvironmentVerificationEvidence.qualifying(
                observation: prodPassObs,
                currentExpectedRevision: revA,
                targetEnvironment: "Disabled",
                deliveryRevision: revA
            )
        )
    }

    private func assertUnknownSmokeSuppliesNoEvidence(
        _ prodEnv: DeploymentEnvironment, target prodTarget: GitHubDeploymentTarget,
        earlierPass prodPassObs: EnvironmentVerificationObservation, revision revA: String
    ) {
        // AC #17: Unknown smoke-check result supplies no Cockpit evidence.
        let prodUnknownObs = EnvironmentVerificationObservation.make(
            environment: prodEnv,
            resolution: .found(prodTarget),
            probeOutcome: .ok(revision: revA),
            currentCheckResults: [],
            observedAt: date("2026-12-07T16:12:00Z")
        )
        XCTAssertEqual(prodUnknownObs.smokeCheckResult, .unknown)
        XCTAssertNil(
            CockpitEnvironmentVerificationEvidence.qualifying(
                observation: prodUnknownObs,
                currentExpectedRevision: revA,
                targetEnvironment: "production",
                deliveryRevision: revA
            )
        )
        // Newer Failed/Unknown observation for same environment prevents older Pass observation from qualifying in selectQualifying.
        XCTAssertNil(
            CockpitEnvironmentVerificationEvidence.selectQualifying(
                from: [prodPassObs, prodUnknownObs],
                currentExpectedRevisions: ["production": revA],
                targetEnvironment: "production",
                deliveryRevision: revA
            )
        )
    }

    func testCockpitDeliveryProbeEndToEndWithFakeGHValidatesLiveTargetAndRejectsSupersededObservation() async throws {
        // Full integration test with real git repo, persisted `.dde/deployments-verification.json`, and fake `gh` CLI
        // exercising `GitHubDeploymentResolver.fetchLatest` + `CockpitDeliveryProbe.probe` (AC #16, #20, #21, #24).
        let root = try tempFolder("deploy-cockpit-probe")
        defer { try? FileManager.default.removeItem(at: root) }
        let headRev = try await makeFeatureRepository(at: root)

        let stateFile = root.appendingPathComponent("fake-gh-mode.txt")
        try "matching".write(to: stateFile, atomically: true, encoding: .utf8)

        let fakeGH = root.appendingPathComponent("fake-gh")
        try fakeGHScript(stateFile: stateFile, headRev: headRev).write(to: fakeGH, atomically: true, encoding: .utf8)
        chmod(fakeGH.path, 0o755)

        GitHubClient.setTestGHExecutable(fakeGH)
        defer { GitHubClient.setTestGHExecutable(nil) }

        persistPassingStagingObservation(revision: headRev, root: root)

        // 1. Live GitHub latest deployment matches `headRev` -> CockpitDeliveryProbe attaches environment verification evidence!
        let verifiedDelivery = await CockpitDeliveryProbe.probe(root: root, branch: "feat/sample-release", targetEnvironment: "staging")
        XCTAssertEqual(verifiedDelivery.release, "v7.28.0")
        XCTAssertEqual(verifiedDelivery.environmentVerification?.environmentID, "staging")
        XCTAssertEqual(verifiedDelivery.environmentVerification?.observedRevision, headRev)
        XCTAssertEqual(verifiedDelivery.environmentVerification?.smokeCheckResult, .pass)

        // 2. A newer deployment (#21) supersedes #20 in GitHub -> CockpitDeliveryProbe rejects the earlier Pass observation (AC #20),
        // while keeping the published release tag intact (AC #21)!
        try "superseded".write(to: stateFile, atomically: true, encoding: .utf8)
        let supersededDelivery = await CockpitDeliveryProbe.probe(root: root, branch: "feat/sample-release", targetEnvironment: "staging")
        XCTAssertEqual(supersededDelivery.release, "v7.28.0", "AC #21: Published release remains available")
        XCTAssertNil(supersededDelivery.environmentVerification, "AC #20: Superseded Pass observation must not attach after a new deployment becomes target")
    }

    private func makeFeatureRepository(at root: URL) async throws -> String {
        func git(_ args: [String]) async {
            let out = await GitHubClient.execute(args, in: root, git: true, timeout: 15)
            XCTAssertEqual(out.status, 0, "git \(args.joined(separator: " ")) failed: \(out.stderr)")
        }

        await git(["init", "-b", "main"])
        await git(["config", "user.name", "Test"])
        await git(["config", "user.email", "test@example.com"])
        await git(["remote", "add", "origin", "https://github.com/test-org/test-repo.git"])
        try "v1\n".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        await git(["add", "README.md"])
        await git(["commit", "-m", "Initial commit"])
        await git(["checkout", "-b", "feat/sample-release"])
        try "v2\n".write(to: root.appendingPathComponent("feature.txt"), atomically: true, encoding: .utf8)
        await git(["add", "feature.txt"])
        await git(["commit", "-m", "Feature commit"])
        let probedHead = await CockpitDeliveryProbe.head(root: root)
        let headRev = try XCTUnwrap(probedHead)
        await git(["tag", "v7.28.0"])
        return headRev
    }

    private func fakeGHScript(stateFile: URL, headRev: String) -> String {
        return """
        #!/bin/sh
        mode=$(cat "\(stateFile.path)")
        if [ "$1" = "pr" ] && [ "$2" = "list" ]; then
          printf '[{"number":101,"url":"https://github.com/test-org/test-repo/pull/101","state":"MERGED","headRefOid":"%s","mergeCommit":{"oid":"%s"},"statusCheckRollup":[{"status":"COMPLETED","conclusion":"SUCCESS"}]}]\\n' "\(headRev)" "\(headRev)"
          exit 0
        fi
        if [ "$1" = "release" ] && [ "$2" = "list" ]; then
          printf '[{"tagName":"v7.28.0","isDraft":false}]\\n'
          exit 0
        fi
        if [ "$1" = "api" ]; then
          case "$2" in
            repos/test-org/test-repo/deployments?*)
              if [ "$mode" = "superseded" ]; then
                printf '[{"id":20,"sha":"%s","ref":"main","environment":"staging","created_at":"2026-12-07T10:00:00Z"},{"id":21,"sha":"dddddddddddddddddddddddddddddddddddddddd","ref":"main","environment":"staging","created_at":"2026-12-07T11:00:00Z"}]\\n' "\(headRev)"
              else
                printf '[{"id":20,"sha":"%s","ref":"main","environment":"staging","created_at":"2026-12-07T10:00:00Z"}]\\n' "\(headRev)"
              fi
              exit 0
              ;;
            repos/test-org/test-repo/deployments/20/statuses*)
              printf '[{"id":200,"state":"success","description":"Serving on staging","created_at":"2026-12-07T10:02:00Z"}]\\n'
              exit 0
              ;;
            repos/test-org/test-repo/deployments/21/statuses*)
              printf '[{"id":201,"state":"in_progress","description":"Deploying newer commit","created_at":"2026-12-07T11:00:10Z"}]\\n'
              exit 0
              ;;
          esac
        fi
        exit 1
        """
    }

        // Persist a passing staging observation for `headRev`.
    private func persistPassingStagingObservation(revision headRev: String, root: URL) {
        var staging = DeploymentEnvironment(id: "staging", name: "Staging", kind: .local)
        staging.checks = [DeploymentCheck(id: "health", title: "Health", kind: .http, target: "https://staging.example.com/health", requiredForSmoke: true)]
        let passingObs = EnvironmentVerificationObservation.make(
            environment: staging,
            resolution: .found(GitHubDeploymentTarget(deploymentID: 20, sha: headRev, ref: "main", environment: "staging", status: .success)),
            probeOutcome: .ok(revision: headRev),
            currentCheckResults: [ObservedCheckResult(id: "health", status: .ok)],
            observedAt: date("2026-12-07T10:05:00Z")
        )
        DeploymentVerificationStore.save(["staging": passingObs], root: root)
    }
}
