import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension DeploymentVerificationHostTests {
    // MARK: - I-3: Read-only version probe & comparison (ACs #1, #2, #7, #8, #9)

    func testVersionProbeParsesPlainTextJSONHeaderRedirectsRegexAndBlocksMutatingCommands() async throws {
        // Plain text HTTP 200
        let plainHTTP = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n\r\nabcdef123456\n\n@@MV_HTTP_CODE=200"
        let plainOutcome = VersionProbeRunner.parseHTTPResponse(plainHTTP, probe: DeploymentVersionProbe(kind: .http, target: "https://staging.example.com/version"))
        XCTAssertEqual(plainOutcome, .ok(revision: "abcdef123456"))

        // JSON auto-detect & explicit nested jsonPath
        let jsonHTTP = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n{\"build\":{\"sha\":\"deadbeef1234567890\"},\"status\":\"ok\"}\n@@MV_HTTP_CODE=200"
        let nestedOutcome = VersionProbeRunner.parseHTTPResponse(jsonHTTP, probe: DeploymentVersionProbe(kind: .http, target: "https://staging.example.com/version", jsonPath: "build.sha"))
        XCTAssertEqual(nestedOutcome, .ok(revision: "deadbeef1234567890"))

        let autoJSON = "HTTP/1.1 200 OK\r\n\r\n{\"revision\":\"cafebabe1234\"}\n@@MV_HTTP_CODE=200"
        XCTAssertEqual(VersionProbeRunner.parseHTTPResponse(autoJSON, probe: DeploymentVersionProbe(kind: .http, target: "https://staging.example.com/version")), .ok(revision: "cafebabe1234"))

        // Redirect (302 -> 200) + HTTP response header
        let redirectHeaderHTTP = "HTTP/1.1 302 Found\r\nLocation: /v2/version\r\nX-App-Revision: stale\r\n\r\nHTTP/1.1 200 OK\r\nX-App-Revision: 7777777888888\r\n\r\nignored\n@@MV_HTTP_CODE=200"
        let headerOutcome = VersionProbeRunner.parseHTTPResponse(redirectHeaderHTTP, probe: DeploymentVersionProbe(kind: .http, target: "https://staging.example.com/version", header: "x-app-revision"))
        XCTAssertEqual(headerOutcome, .ok(revision: "7777777888888"))

        // Regex extraction
        let regexHTTP = "HTTP/1.1 200 OK\r\n\r\nbuild=release commit=9876543210abcdef env=staging\n@@MV_HTTP_CODE=200"
        let regexOutcome = VersionProbeRunner.parseHTTPResponse(regexHTTP, probe: DeploymentVersionProbe(kind: .http, target: "https://staging.example.com/version", pattern: #"commit=([0-9a-f]{7,40})"#))
        XCTAssertEqual(regexOutcome, .ok(revision: "9876543210abcdef"))

        // HTML error page rejected even with 200; HTTP 503 yields unavailable -> unknown observed revision (AC #8)
        let html200 = "HTTP/1.1 200 OK\r\n\r\n<!DOCTYPE html><html><body>Login</body></html>\n@@MV_HTTP_CODE=200"
        XCTAssertNil(VersionProbeRunner.parseHTTPResponse(html200, probe: DeploymentVersionProbe(kind: .http, target: "https://staging.example.com/version")).revision)

        let http503 = "HTTP/1.1 503 Service Unavailable\r\n\r\nService Unavailable\n@@MV_HTTP_CODE=503"
        let unavailableOutcome = VersionProbeRunner.parseHTTPResponse(http503, probe: DeploymentVersionProbe(kind: .http, target: "https://staging.example.com/version"))
        XCTAssertNil(unavailableOutcome.revision)

        // Read-only command probe policy: mutating/blocked commands NEVER run (AC #2, #8)
        let root = try tempFolder("deploy-probe-policy")
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("should-not-exist.txt")
        let localExec = LocalExecutor(directory: root)

        let mutatingProbe = DeploymentVersionProbe(kind: .command, target: "touch \(marker.path)")
        let blockedOutcome = await VersionProbeRunner.run(probe: mutatingProbe, executor: localExec)
        guard case .blocked = blockedOutcome else {
            return XCTFail("Expected mutating probe command to be blocked, got \(blockedOutcome)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "Non-read-only version probe must never execute")

        // Read-only command probe runs cleanly
        let readOnlyProbe = DeploymentVersionProbe(kind: .command, target: "echo f00dbabe123456")
        let okOutcome = await VersionProbeRunner.run(probe: readOnlyProbe, executor: localExec)
        XCTAssertEqual(okOutcome, .ok(revision: "f00dbabe123456"))

        // Short SHA vs full 40-char SHA comparison & mismatch detection (AC #7)
        XCTAssertEqual(RevisionComparison.compare(expected: "f00dbabe1234567890abcdef1234567890abcdef", observed: "f00dbabe1234"), .matched)
        XCTAssertEqual(RevisionComparison.compare(expected: "f00dbabe1234567890abcdef1234567890abcdef", observed: "111111122222"), .mismatch)
        XCTAssertEqual(RevisionComparison.compare(expected: "f00dbabe1234567890abcdef1234567890abcdef", observed: nil), .unknownObserved)
        XCTAssertEqual(RevisionComparison.compare(expected: nil, observed: "f00dbabe1234"), .unknownExpected)
    }

    func testLiveLocalHTTPVersionProbeAndSmokeChecksThroughDeploymentStore() async throws {
        // Real loopback HTTP server serving /version and /health to exercise the real LocalExecutor + curl path (AC #1, #2, #11).
        let root = try tempFolder("deploy-live-http")
        defer { try? FileManager.default.removeItem(at: root) }

        let servedSHA = "4444444444444444444444444444444444444444"
        let server = LoopbackProbeHTTPServer(servedSHA: servedSHA)
        defer { server.stop() }
        let listenPort = try await server.start()

        let fetcher = ScriptedGitHubFetcher()
        fetcher.set(
            deployments: [GitHubDeploymentRecord(id: 50, sha: servedSHA, ref: "main", environment: "staging", createdAt: date("2026-12-07T16:00:00Z"))],
            statuses: [50: [GitHubDeploymentStatusRecord(id: 500, state: .success, description: "Live on staging", createdAt: date("2026-12-07T16:01:00Z"))]]
        )

        let store = DeploymentStore(githubDeployments: fetcher)
        store.setRoot(root)
        var staging = DeploymentEnvironment(id: "", name: "Staging", kind: .local)
        staging.checks = [
            DeploymentCheck(id: "health", title: "Health", kind: .http, target: "http://127.0.0.1:\(listenPort)/health", expect: "200", requiredForSmoke: true)
        ]
        staging.versionProbe = DeploymentVersionProbe(kind: .http, target: "http://127.0.0.1:\(listenPort)/version", jsonPath: "revision")
        store.add(staging)

        await store.refresh("staging")
        let obs = try XCTUnwrap(store.states["staging"]?.verification)
        XCTAssertEqual(obs.expectedRevision, servedSHA)
        XCTAssertEqual(obs.deploymentStatus, .success)
        XCTAssertEqual(obs.observedRevision, servedSHA)
        XCTAssertEqual(obs.comparison, .matched)
        XCTAssertEqual(obs.smokeCheckResult, .pass)
        XCTAssertTrue(store.report(for: "staging").contains("expected revision: 444444444"))
        XCTAssertTrue(store.report(for: "staging").contains("smoke check: Pass"))
    }
}
