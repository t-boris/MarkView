import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension DeploymentVerificationHostTests {
    // MARK: - I-1: GitHub deployments resolution (ACs #3, #4, #5, #6, #9)

    private static let deploymentsJSON = """
        [
          {
            "id": 101,
            "sha": "1111111111111111111111111111111111111111",
            "ref": "main",
            "environment": "staging",
            "created_at": "2026-12-07T10:00:00Z",
            "updated_at": "2026-12-07T12:30:00Z"
          },
          {
            "id": 102,
            "sha": "2222222222222222222222222222222222222222",
            "ref": "main",
            "environment": "staging",
            "created_at": "2026-12-07T11:00:00Z",
            "updated_at": "2026-12-07T11:01:00Z"
          },
          {
            "id": 103,
            "sha": "9999999999999999999999999999999999999999",
            "ref": "main",
            "environment": "production",
            "created_at": "2026-12-07T12:00:00Z",
            "updated_at": "2026-12-07T12:00:00Z"
          }
        ]
        """
    private static let olderStatusesJSON = """
        [
          {
            "id": 9001,
            "state": "inactive",
            "description": "Marked inactive after newer deploy",
            "created_at": "2026-12-07T12:30:00Z",
            "updated_at": "2026-12-07T12:30:00Z"
          }
        ]
        """
    private static let newerStatusesJSON = """
        [
          {
            "id": 8001,
            "state": "queued",
            "description": "Queued",
            "created_at": "2026-12-07T11:00:05Z",
            "updated_at": "2026-12-07T11:00:05Z"
          },
          {
            "id": 8002,
            "state": "in_progress",
            "description": "Rolling out to staging",
            "environment_url": "https://staging.example.com",
            "log_url": "https://github.com/org/repo/actions/runs/55",
            "created_at": "2026-12-07T11:01:00Z",
            "updated_at": "2026-12-07T11:01:00Z"
          }
        ]
        """

    func testSelectsLatestRegisteredGitHubDeploymentIncludingInProgressAndIgnoresOtherEnvsAndOlderStatusUpdates() throws {
        // AC #3: Latest registered deployment including in_progress is selected.
        // AC #5: Deployments for other environments leave the selected target unchanged.
        // AC #6: Status updates to older deployments (even with newer updated_at!) leave the selected target unchanged.
        let deployments = try GitHubDeploymentResolver.parseDeploymentsJSON(Self.deploymentsJSON)
        let olderStatuses = try GitHubDeploymentResolver.parseStatusesJSON(Self.olderStatusesJSON)
        let newerStatuses = try GitHubDeploymentResolver.parseStatusesJSON(Self.newerStatusesJSON)
        let resolved = GitHubDeploymentResolver.resolve(
            deployments: deployments,
            statusesByDeploymentID: [101: olderStatuses, 102: newerStatuses],
            environment: "Staging"
        )
        guard case .found(let target) = resolved else {
            return XCTFail("Expected latest staging deployment, got \(resolved)")
        }
        XCTAssertEqual(target.deploymentID, 102, "Deployment #102 was registered after #101; production #103 and status updates to #101 must not displace it")
        XCTAssertEqual(target.sha, "2222222222222222222222222222222222222222")
        XCTAssertEqual(target.status, .inProgress, "In-progress deployment must be selected as expected target")
        XCTAssertEqual(target.statusDescription, "Rolling out to staging")
        XCTAssertEqual(target.environmentURL, "https://staging.example.com")
        XCTAssertEqual(target.logURL, "https://github.com/org/repo/actions/runs/55")
        assertNewRegistrationSupersedes(deployments, statuses: [101: olderStatuses, 102: newerStatuses])
    }

        // AC #4: A newly registered deployment for the same environment supersedes the previous target on refresh.
    private func assertNewRegistrationSupersedes(_ deployments: [GitHubDeploymentRecord], statuses: [Int64: [GitHubDeploymentStatusRecord]]) {
        var afterNewDeploy = deployments
        afterNewDeploy.append(GitHubDeploymentRecord(
            id: 104,
            sha: "3333333333333333333333333333333333333333",
            ref: "main",
            environment: "staging",
            createdAt: date("2026-12-07T12:45:00Z"),
            updatedAt: date("2026-12-07T12:45:00Z")
        ))
        var statusesByID = statuses
        statusesByID[104] = [GitHubDeploymentStatusRecord(id: 9500, state: .queued, description: "Queued", createdAt: date("2026-12-07T12:45:05Z"))]
        let superseded = GitHubDeploymentResolver.resolve(
            deployments: afterNewDeploy,
            statusesByDeploymentID: statusesByID,
            environment: "staging"
        )
        XCTAssertEqual(superseded.target?.deploymentID, 104)
        XCTAssertEqual(superseded.expectedRevision, "3333333333333333333333333333333333333333")
        XCTAssertEqual(superseded.status, .queued)
    }

    func testExpectedRevisionIsUnknownWhenNoDeploymentCanBeEstablished() {
        // AC #9: Unknown expected revision when no deployment exists for the environment or SHA is empty.
        let otherEnvOnly = [
            GitHubDeploymentRecord(id: 1, sha: "aaaaaaa", ref: "main", environment: "production", createdAt: date("2026-12-07T10:00:00Z"))
        ]
        let noMatch = GitHubDeploymentResolver.resolve(deployments: otherEnvOnly, statusesByDeploymentID: [:], environment: "staging")
        XCTAssertNil(noMatch.expectedRevision)
        XCTAssertEqual(noMatch.status, .unknown)

        let emptySHA = [
            GitHubDeploymentRecord(id: 2, sha: "   ", ref: "main", environment: "staging", createdAt: date("2026-12-07T10:00:00Z"))
        ]
        let missingRevision = GitHubDeploymentResolver.resolve(deployments: emptySHA, statusesByDeploymentID: [:], environment: "staging")
        XCTAssertNil(missingRevision.expectedRevision)
        XCTAssertEqual(missingRevision.status, .unknown)
    }
}
