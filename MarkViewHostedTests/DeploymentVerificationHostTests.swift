import Foundation
import MarkViewCore
import Network
import os
import XCTest
@testable import MarkView

/// Comprehensive verification suite for feature
/// `deployments-verify-which-release-is-actually-serving-an` (REQ-001 ACs #1–#24, DEC-001..DEC-003).
@MainActor
final class DeploymentVerificationHostTests: XCTestCase {
    // MARK: - Test doubles

    private struct ScriptedExecutor: DeploymentExecutor {
        let handler: @Sendable (String, String?) -> CommandResult

        func run(_ command: String, stdin: String?, timeout: TimeInterval) async -> CommandResult {
            handler(command, stdin)
        }
    }

    private struct ScriptedExecutorFactory: DeploymentExecutorFactory {
        let state: OSAllocatedUnfairLock<@Sendable (String, String?) -> CommandResult>

        init(_ initial: @escaping @Sendable (String, String?) -> CommandResult) {
            self.state = OSAllocatedUnfairLock(initialState: initial)
        }

        func setHandler(_ handler: @escaping @Sendable (String, String?) -> CommandResult) {
            state.withLock { $0 = handler }
        }

        func make(for env: DeploymentEnvironment, projectRoot: URL?) -> DeploymentExecutor {
            let current = state.withLock { $0 }
            return ScriptedExecutor(handler: current)
        }
    }

    private final class ScriptedGitHubFetcher: GitHubDeploymentFetching, @unchecked Sendable {
        // unchecked Sendable: `lock` guards `deployments`, `statuses`, and `unavailableReason`.
        private let lock = NSLock()
        private var deployments: [GitHubDeploymentRecord] = []
        private var statuses: [Int64: [GitHubDeploymentStatusRecord]] = [:]
        private var unavailableReason: String?

        func set(deployments: [GitHubDeploymentRecord], statuses: [Int64: [GitHubDeploymentStatusRecord]], unavailableReason: String? = nil) {
            lock.lock()
            self.deployments = deployments
            self.statuses = statuses
            self.unavailableReason = unavailableReason
            lock.unlock()
        }

        func fetchLatest(in root: URL, environment: String) async -> GitHubDeploymentResolution {
            lock.lock()
            let currentDeployments = deployments
            let currentStatuses = statuses
            let failure = unavailableReason
            lock.unlock()
            if let failure {
                return .unavailable(reason: failure)
            }
            return GitHubDeploymentResolver.resolve(
                deployments: currentDeployments,
                statusesByDeploymentID: currentStatuses,
                environment: environment
            )
        }
    }

    // MARK: - Helpers

    private func tempFolder(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func date(_ iso: String) -> Date {
        GitHubDeploymentResolver.parseISO8601(iso) ?? Date(timeIntervalSince1970: 0)
    }

    private nonisolated static func probeStdout(checks: [(id: String, status: String, detail: String)]) -> String {
        var lines = [
            "@@MV|os|Linux",
            "@@MV|host|staging-1",
            "@@MV|kernel|6.8.0",
            "@@MV|uptime|3600",
            "@@MV|cpus|4",
            "@@MV|load|0.20 0.15 0.10",
            "@@MV|memtotal|8388608",
            "@@MV|memavail|4194304",
        ]
        for item in checks {
            lines.append("@@MV|check|\(item.id)|\(item.status)|\(item.detail)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func managedPlan(targetEnvironment: String = "staging", deployMode: DoneMode = .require) -> CockpitPlan {
        var checklist = DefinitionOfDone(items: DefinitionOfDone.builtIn)
        for index in checklist.items.indices where checklist.items[index].id == "deploy" {
            checklist.items[index].mode = deployMode
        }
        let context = CockpitFeatureContext(
            slug: "sample-release",
            title: "Sample Release",
            folder: "docs/features/sample-release",
            branch: "feat/sample-release",
            done: checklist,
            mandatory: ["pr", "ci", "merge"]
        )
        let workStep = CockpitStep(title: "Implement", agent: "Codex", assignment: "Implement", completionCondition: "Implemented")
        let composed = CockpitManagedRun.compose(
            work: [workStep],
            criteria: ["Feature works"],
            feature: context,
            agents: CockpitManagedAgents(implementer: "Codex", reviewer: "Claude Code", delegation: ["Codex"])
        )
        var controls = CockpitControls()
        controls.deployment = targetEnvironment
        var plan = CockpitPlan(
            goal: "Deliver release",
            controls: controls,
            scenarios: [],
            steps: composed.steps,
            successCriteria: composed.criteria,
            unavailableOutcomes: [],
            alternatives: [],
            productionQA: nil
        )
        plan.feature = context
        return plan
    }

    // MARK: - I-1: GitHub deployments resolution (ACs #3, #4, #5, #6, #9)

    func testSelectsLatestRegisteredGitHubDeploymentIncludingInProgressAndIgnoresOtherEnvsAndOlderStatusUpdates() throws {
        // AC #3: Latest registered deployment including in_progress is selected.
        // AC #5: Deployments for other environments leave the selected target unchanged.
        // AC #6: Status updates to older deployments (even with newer updated_at!) leave the selected target unchanged.
        let deploymentsJSON = """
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
        let olderStatusesJSON = """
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
        let newerStatusesJSON = """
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
        let deployments = try GitHubDeploymentResolver.parseDeploymentsJSON(deploymentsJSON)
        let olderStatuses = try GitHubDeploymentResolver.parseStatusesJSON(olderStatusesJSON)
        let newerStatuses = try GitHubDeploymentResolver.parseStatusesJSON(newerStatusesJSON)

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

        // AC #4: A newly registered deployment for the same environment supersedes the previous target on refresh.
        var afterNewDeploy = deployments
        afterNewDeploy.append(GitHubDeploymentRecord(
            id: 104,
            sha: "3333333333333333333333333333333333333333",
            ref: "main",
            environment: "staging",
            createdAt: date("2026-12-07T12:45:00Z"),
            updatedAt: date("2026-12-07T12:45:00Z")
        ))
        let superseded = GitHubDeploymentResolver.resolve(
            deployments: afterNewDeploy,
            statusesByDeploymentID: [
                101: olderStatuses,
                102: newerStatuses,
                104: [GitHubDeploymentStatusRecord(id: 9500, state: .queued, description: "Queued", createdAt: date("2026-12-07T12:45:05Z"))],
            ],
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

    // MARK: - I-2: Required smoke checks evaluation (ACs #10, #11, #12, #13, #14, #15)

    func testSmokeCheckEvaluationRulesCoverAllRequiredAndNonRequiredCases() {
        let titles = ["api": "API Health", "db": "Database", "diag": "Diagnostic"]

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

        let executorFactory = ScriptedExecutorFactory { command, _ in
            if command == "sh -s" {
                return CommandResult(status: 0, stdout: """
                @@MV|os|Linux
                @@MV|host|staging
                @@MV|check|health|ok|200
                @@MV|check|ready|ok|200
                """, stderr: "")
            }
            return CommandResult(status: 0, stdout: expectedSHA + "\n", stderr: "")
        }

        let store = DeploymentStore(executorFactory: executorFactory, githubDeployments: fetcher)
        store.setRoot(root)

        var staging = DeploymentEnvironment(id: "", name: "Staging", kind: .local)
        staging.checks = [
            DeploymentCheck(id: "health", title: "Health", kind: .http, target: "https://staging.example.com/health"),
            DeploymentCheck(id: "ready", title: "Ready", kind: .http, target: "https://staging.example.com/ready"),
            DeploymentCheck(id: "diag", title: "Diagnostic", kind: .http, target: "https://staging.example.com/diag"),
        ]
        staging.versionProbe = DeploymentVersionProbe(kind: .command, target: "cat /srv/app/REVISION")
        store.add(staging)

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
        executorFactory.setHandler { command, _ in
            if command == "sh -s" {
                return CommandResult(status: 0, stdout: """
                @@MV|os|Linux
                @@MV|host|staging
                @@MV|check|health|ok|200
                """, stderr: "")
            }
            return CommandResult(status: 0, stdout: expectedSHA + "\n", stderr: "")
        }
        await store.refresh("staging")
        let secondObservation = try XCTUnwrap(store.states["staging"]?.verification)
        XCTAssertEqual(secondObservation.smokeCheckResult, .unknown, "Earlier Pass for 'ready' must never satisfy a new observation where 'ready' is unavailable")
        XCTAssertEqual(secondObservation.smokeCheck.unavailableIDs, ["ready"])
    }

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

    private final class LoopbackProbeHTTPServer: @unchecked Sendable {
        // unchecked Sendable: `lock` guards `readyPort` and `failed`; `listener` callbacks serialize on `queue`.
        private let queue = DispatchQueue(label: "deployment-verification-loopback-http")
        private let lock = NSLock()
        private let servedSHA: String
        private var listener: NWListener?
        private var readyPort: UInt16 = 0
        private var failed = false

        init(servedSHA: String) {
            self.servedSHA = servedSHA
        }

        func start() async throws -> Int {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let listener = try NWListener(using: parameters)
            self.listener = listener
            listener.stateUpdateHandler = { [self] state in
                lock.lock()
                defer { lock.unlock() }
                switch state {
                case .ready:
                    readyPort = listener.port?.rawValue ?? 0
                case .failed, .cancelled:
                    failed = true
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [self] connection in
                connection.start(queue: queue)
                receive(connection, Data())
            }
            listener.start(queue: queue)

            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline {
                let status: (port: UInt16, failed: Bool) = lock.withLock { (readyPort, failed) }
                if status.port != 0 {
                    return Int(status.port)
                }
                if status.failed {
                    break
                }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            listener.cancel()
            throw NSError(
                domain: "DeploymentVerificationHostTests",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Local HTTP server did not bind a port"]
            )
        }

        func stop() {
            listener?.cancel()
            listener = nil
        }

        private func receive(_ connection: NWConnection, _ previous: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, isComplete, error in
                var buffer = previous
                if let data { buffer.append(data) }
                if buffer.range(of: Data("\r\n\r\n".utf8)) != nil {
                    respond(connection, to: String(decoding: buffer, as: UTF8.self))
                } else if isComplete || error != nil {
                    connection.cancel()
                } else {
                    receive(connection, buffer)
                }
            }
        }

        private func respond(_ connection: NWConnection, to request: String) {
            let requestLine = request.components(separatedBy: "\r\n").first ?? ""
            let target = requestLine.split(separator: " ", maxSplits: 2).dropFirst().first.map(String.init) ?? "/"
            let path = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"

            let statusLine: String
            let contentType: String
            let body: Data
            if path == "/version" {
                statusLine = "HTTP/1.1 200 OK"
                contentType = "application/json"
                body = Data("{\"revision\":\"\(servedSHA)\"}".utf8)
            } else if path == "/health" {
                statusLine = "HTTP/1.1 200 OK"
                contentType = "text/plain"
                body = Data("ok".utf8)
            } else {
                statusLine = "HTTP/1.1 404 Not Found"
                contentType = "text/plain"
                body = Data()
            }
            let header = "\(statusLine)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            var payload = Data(header.utf8)
            payload.append(body)
            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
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

    // MARK: - I-4: Staging lifecycle & Cockpit release criterion attachment (ACs #16–#24)

    func testStagingTransitionFromDispatchThroughOldRevisionMismatchFailedSmokeToVerifiedPassAndCockpitEvidence() async throws {
        // Exercises ACs #1, #3, #4, #7, #8, #11, #12, #16, #17, #20, #21, #22, #23, #24 end-to-end!
        let root = try tempFolder("deploy-staging-lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }

        let oldRev = "1111111111111111111111111111111111111111"
        let newRev = "2222222222222222222222222222222222222222"
        let newerRev = "3333333333333333333333333333333333333333"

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

        // Attach to Cockpit release criterion: release support includes environment verification evidence.
        var deliveryWithBoth = CockpitDeliveryEvidence(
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

    func testCockpitExcludesEvidenceForWrongEnvironmentWrongRevisionAndUnknownSmokeCheck() {
        let revA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let revB = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

        var prodEnv = DeploymentEnvironment(id: "production", name: "Production", kind: .local)
        prodEnv.checks = [DeploymentCheck(id: "h", title: "Health", kind: .http, target: "https://prod.example.com/health", requiredForSmoke: true)]
        let prodTarget = GitHubDeploymentTarget(deploymentID: 1, sha: revA, ref: "main", environment: "production", status: .success)
        let prodPassObs = EnvironmentVerificationObservation.make(
            environment: prodEnv,
            resolution: .found(prodTarget),
            probeOutcome: .ok(revision: revA),
            currentCheckResults: [ObservedCheckResult(id: "h", status: .ok)],
            observedAt: date("2026-12-07T16:10:00Z")
        )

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

        // Disabled deployment target in Cockpit controls supplies no evidence.
        XCTAssertNil(
            CockpitEnvironmentVerificationEvidence.qualifying(
                observation: prodPassObs,
                currentExpectedRevision: revA,
                targetEnvironment: "Disabled",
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

        let stateFile = root.appendingPathComponent("fake-gh-mode.txt")
        try "matching".write(to: stateFile, atomically: true, encoding: .utf8)

        let fakeGH = root.appendingPathComponent("fake-gh")
        let ghScript = """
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
        try ghScript.write(to: fakeGH, atomically: true, encoding: .utf8)
        chmod(fakeGH.path, 0o755)

        GitHubClient.setTestGHExecutable(fakeGH)
        defer { GitHubClient.setTestGHExecutable(nil) }

        // Persist a passing staging observation for `headRev`.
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

    func testStoreRefreshSupersedesTargetOnNewDeployIgnoresOtherEnvironmentsOlderStatusesAndHandlesUnavailableProbes() async throws {
        // Exercises ACs #3, #4, #5, #6, #8, #9 directly through `DeploymentStore.refresh`.
        let root = try tempFolder("deploy-store-multi-refresh")
        defer { try? FileManager.default.removeItem(at: root) }

        let rev1 = "1111111111111111111111111111111111111111"
        let rev2 = "2222222222222222222222222222222222222222"
        let prodRev = "9999999999999999999999999999999999999999"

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

        // Refresh 1: initial staging deployment #1 (rev1, success) matches rev1.
        fetcher.set(
            deployments: [GitHubDeploymentRecord(id: 1, sha: rev1, ref: "main", environment: "staging", createdAt: date("2026-12-07T10:00:00Z"))],
            statuses: [1: [GitHubDeploymentStatusRecord(id: 10, state: .success, createdAt: date("2026-12-07T10:01:00Z"))]]
        )
        await store.refresh("staging")
        XCTAssertEqual(store.states["staging"]?.verification?.expectedRevision, rev1)
        XCTAssertEqual(store.states["staging"]?.verification?.comparison, .matched)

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
