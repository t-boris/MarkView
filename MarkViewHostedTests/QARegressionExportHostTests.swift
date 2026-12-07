import Foundation
import Network
import WebKit
import XCTest
@testable import MarkView

// MARK: - Loopback HTTP fixture server

private final class RegressionFixtureServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "qa-regression-export-fixture")
    private let lock = NSLock()
    private var routes: [String: String] = [:]
    private var listener: NWListener?
    private var readyPort: UInt16 = 0
    private var failed = false

    func register(_ path: String, html: String) {
        lock.lock()
        routes[path] = html
        lock.unlock()
    }

    func start() async throws -> URL {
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
                guard let url = URL(string: "http://127.0.0.1:\(status.port)") else {
                    throw URLError(.badURL)
                }
                return url
            }
            if status.failed {
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        listener.cancel()
        throw NSError(
            domain: "QARegressionExportHostTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Loopback HTTP fixture server did not start."]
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
        let html: String? = lock.withLock { routes[path] }
        let statusLine = html != nil ? "HTTP/1.1 200 OK" : "HTTP/1.1 404 Not Found"
        let body = Data((html ?? "<!doctype html><html><body>Not found</body></html>").utf8)
        let header = "\(statusLine)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(
            content: Data(header.utf8) + body,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { _ in connection.cancel() }
        )
    }
}

// MARK: - Test doubles

private final class SpyCommandRunner: QARegressionCommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedCommands: [String] = []
    private var result: QARegressionCommandResult

    init(result: QARegressionCommandResult = QARegressionCommandResult(exitCode: 0, stdout: "ok", stderr: "")) {
        self.result = result
    }

    var commands: [String] { lock.withLock { recordedCommands } }

    func reset() {
        lock.withLock { recordedCommands.removeAll() }
    }

    func run(
        command: String,
        workingDirectory: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> QARegressionCommandResult {
        lock.withLock {
            recordedCommands.append(command)
            return result
        }
    }
}

private final class MockRegressionBrowserDriver: QARegressionBrowserDriver, @unchecked Sendable {
    let backendName = "Mock Browser"
    private let lock = NSLock()
    private var performed: [QARecordedStep] = []
    private var closedFlag = false
    private var checkResult: QARegressionCheckResult

    init(checkResult: QARegressionCheckResult = .failed("Expected condition did not hold.")) {
        self.checkResult = checkResult
    }

    var performedSteps: [QARecordedStep] { lock.withLock { performed } }
    var isClosed: Bool { lock.withLock { closedFlag } }

    func configure(rendering: QARenderingSettings, faults: [QAFault]) async throws {}

    func perform(_ step: QARecordedStep, baseURL: String, environment: [String: String]) async throws {
        lock.withLock { performed.append(step) }
    }

    func evaluate(_ assertion: QABehavioralAssertion, baseURL: String) async throws -> QARegressionCheckResult {
        lock.withLock { checkResult }
    }

    func captureRegion(_ region: QACaptureRegion, rendering: QARenderingSettings) async throws -> Data {
        Data()
    }

    func close() async {
        lock.withLock { closedFlag = true }
    }
}

private final class SpyBrowserDriverFactory: QARegressionBrowserDriverFactory, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var drivers: [MockRegressionBrowserDriver] = []
    private let checkResult: QARegressionCheckResult

    init(checkResult: QARegressionCheckResult = .failed("Expected check failed.")) {
        self.checkResult = checkResult
    }

    var makeDriverCount: Int { lock.withLock { count } }
    var createdDrivers: [MockRegressionBrowserDriver] { lock.withLock { drivers } }

    func reset() {
        lock.withLock {
            count = 0
            drivers.removeAll()
        }
    }

    func makeDriver() async throws -> any QARegressionBrowserDriver {
        let driver = MockRegressionBrowserDriver(checkResult: checkResult)
        lock.withLock {
            count += 1
            drivers.append(driver)
        }
        return driver
    }
}

// MARK: - Hosted regression export tests

final class QARegressionExportHostTests: XCTestCase {

    // MARK: - 1. Live WebKit locator capture, ambiguity detection, and secret redaction

    @MainActor
    func testWebActorRecordsStableLocatorsAmbiguityAndSecretRedaction() async throws {
        let server = RegressionFixtureServer()
        server.register("/locators", html: """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <title>Locator Capture Fixture</title>
          <style>
            body { margin: 16px; font: 16px/1.4 -apple-system, sans-serif; }
            button, input { display: inline-block; margin: 6px; padding: 6px 10px; }
          </style>
        </head>
        <body>
          <button data-testid="submit-order">Submit order</button>
          <div class="duplicates">
            <button>Duplicate Action</button>
            <button>Duplicate Action</button>
          </div>
          <div>
            <input type="password" name="account_password">
          </div>
          <div>
            <label for="note">Order note</label>
            <input id="note" type="text">
          </div>
        </body>
        </html>
        """)
        let baseURL = try await server.start()
        defer { server.stop() }

        let pageURL = baseURL.absoluteString + "/locators?token=secret-session-token&view=orders"
        let request = QADriverRequest(
            actor: QAActor(id: "buyer", name: "Buyer", app: "shop"),
            app: QAApp(id: "shop", name: "Shop"),
            address: baseURL.absoluteString,
            login: nil
        )
        let actor = QAWebActor(request: request, credentials: QACredentials(username: nil, password: nil))

        do {
            try await actor.open(pageURL)
            _ = try await actor.observe()

            func elementRef(selector: String, index: Int = 0) async throws -> String {
                let raw = try await actor.session.webView.callAsyncJavaScript(
                    "const nodes = document.querySelectorAll(sel); return nodes[idx] ? nodes[idx].getAttribute('data-mv-ref') : null;",
                    arguments: ["sel": selector, "idx": index],
                    in: nil,
                    contentWorld: .page
                )
                return try XCTUnwrap(raw as? String, "Expected data-mv-ref on \(selector)[\(index)]")
            }

            // 1a. Unique data-testid button chooses .testId uniquely and preserves .role candidate.
            let submitRef = try await elementRef(selector: "[data-testid=\"submit-order\"]")
            let submitCaptureRaw = await actor.recordedTarget(for: QAAction(kind: .click, ref: submitRef))
            let submitCapture = try XCTUnwrap(submitCaptureRaw)
            let submitLocator = try XCTUnwrap(submitCapture.locator)
            XCTAssertEqual(submitLocator.strategy, .testId)
            XCTAssertEqual(submitLocator.value, "submit-order")
            XCTAssertEqual(submitLocator.attribute, "data-testid")
            XCTAssertEqual(submitLocator.matchCount, 1)
            XCTAssertFalse(submitLocator.isAmbiguous)
            XCTAssertTrue(submitLocator.isStable)
            XCTAssertTrue(
                submitLocator.candidates.contains {
                    $0.strategy == .role && $0.role == "button" && $0.value == "Submit order" && $0.matchCount == 1
                },
                "Expected unique .role candidate alongside .testId"
            )
            XCTAssertFalse(submitCapture.pageURL.contains("secret-session-token"), "Sensitive query parameter must be scrubbed")
            XCTAssertTrue(submitCapture.pageURL.contains("view=orders"))
            XCTAssertFalse(submitLocator.candidates.contains { $0.value.contains("data-mv-ref") })

            // 1b. Duplicate buttons flag ambiguity with matchCount == 2.
            let duplicateRef = try await elementRef(selector: ".duplicates button", index: 0)
            let duplicateCaptureRaw = await actor.recordedTarget(for: QAAction(kind: .click, ref: duplicateRef))
            let duplicateCapture = try XCTUnwrap(duplicateCaptureRaw)
            let duplicateLocator = try XCTUnwrap(duplicateCapture.locator)
            XCTAssertTrue(duplicateLocator.isAmbiguous)
            XCTAssertEqual(duplicateLocator.matchCount, 2)
            XCTAssertEqual(duplicateLocator.strategy, .role)
            XCTAssertEqual(duplicateLocator.role, "button")
            XCTAssertEqual(duplicateLocator.value, "Duplicate Action")

            // 1c. Password field flags isSecretField and sanitizes to QA_PASSWORD env var without storing literal password.
            let passwordRef = try await elementRef(selector: "input[type=\"password\"]")
            let passwordCaptureRaw = await actor.recordedTarget(for: QAAction(kind: .fill, ref: passwordRef, text: "hunter2!secret"))
            let passwordCapture = try XCTUnwrap(passwordCaptureRaw)
            XCTAssertTrue(passwordCapture.isSecretField)
            XCTAssertEqual(passwordCapture.fieldName, "account_password")

            let sanitized = QASecretGuard.sanitizeInputValue(
                "hunter2!secret",
                isSecretField: passwordCapture.isSecretField,
                fieldName: passwordCapture.fieldName
            )
            XCTAssertEqual(sanitized.kind, .envVar)
            XCTAssertEqual(sanitized.envVarName, QASecretGuard.defaultPasswordEnv)
            XCTAssertTrue(sanitized.redacted)
            XCTAssertTrue(sanitized.value.isEmpty)
            XCTAssertFalse(sanitized.value.contains("hunter2"))

            // 1d. Labeled text input records stable role & label candidates and is not flagged secret.
            let noteRef = try await elementRef(selector: "#note")
            let noteCaptureRaw = await actor.recordedTarget(for: QAAction(kind: .fill, ref: noteRef, text: "Leave at door"))
            let noteCapture = try XCTUnwrap(noteCaptureRaw)
            let noteLocator = try XCTUnwrap(noteCapture.locator)
            XCTAssertFalse(noteCapture.isSecretField)
            XCTAssertEqual(noteLocator.matchCount, 1)
            XCTAssertFalse(noteLocator.isAmbiguous)
            XCTAssertTrue(noteLocator.isStable)
            XCTAssertTrue(
                noteLocator.candidates.contains {
                    $0.strategy == .label && $0.value == "Order note" && $0.matchCount == 1
                },
                "Expected unique .label candidate for associated <label for=\"note\">"
            )
            let plainInput = QASecretGuard.sanitizeInputValue(
                "Leave at door",
                isSecretField: noteCapture.isSecretField,
                fieldName: noteCapture.fieldName
            )
            XCTAssertEqual(plainInput.kind, .plain)
            XCTAssertEqual(plainInput.value, "Leave at door")
            XCTAssertFalse(plainInput.redacted)

            await actor.close()
        } catch {
            await actor.close()
            throw error
        }
    }

    // MARK: - 2. Recovery of incomplete steps from older text-only runs and repair

    func testDraftRecoversIncompleteStepsFromOlderTextOnlyRunAndSupportsRepair() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let scenario = makeWebScenario(targetURL: "http://127.0.0.1:4123/orders", now: now)
        let finding = makeFinding(id: "f-legacy", title: "Save button shows wrong label", time: 5.0)
        let legacyRun = QARunRecord(
            id: "run-legacy-01",
            scenarioID: scenario.id,
            targetID: "target",
            targetKind: .local,
            selected: ["n1>n2"],
            startedAt: now,
            finishedAt: now,
            timeline: [
                QATimelineEntry(id: 1, time: 0.5, branch: "n1>n2", node: "n1", actor: "user", kind: .preparation, text: "Prepared session"),
                QATimelineEntry(id: 2, time: 1.5, branch: "n1>n2", node: "n1", actor: "user", kind: .action, text: "Click Edit order"),
                QATimelineEntry(id: 3, time: 2.5, branch: "n1>n2", node: "n1", actor: "user", kind: .action, text: "Fill the order note field"),
                QATimelineEntry(id: 4, time: 3.5, branch: "n1>n2", node: "n1", actor: "user", kind: .action, text: "Click Save changes"),
                QATimelineEntry(id: 5, time: 9.0, branch: "n1>n2", node: "n2", actor: "user", kind: .action, text: "Click after finding time")
            ],
            findings: [finding],
            recordedSteps: nil
        )

        var draft = QARegressionDraft.make(finding: finding, run: legacyRun, scenario: scenario)

        // Preserves step order (initial open + 3 timeline actions up to finding.time).
        XCTAssertEqual(draft.steps.count, 4)
        XCTAssertEqual(draft.steps.map(\.kind), [.navigate, .click, .fill, .click])
        XCTAssertEqual(draft.steps[1].description, "Click Edit order")
        XCTAssertEqual(draft.steps[2].description, "Fill the order note field")
        XCTAssertEqual(draft.steps[3].description, "Click Save changes")
        XCTAssertTrue(draft.steps.allSatisfy { $0.source == .recoveredFromTimeline })

        // Reports exact missingFields: .locator for clicks, .locator AND .value for fill.
        XCTAssertEqual(draft.steps[0].missingFields, [])
        XCTAssertEqual(draft.steps[1].missingFields, [.locator])
        XCTAssertEqual(draft.steps[2].missingFields, [.locator, .value])
        XCTAssertEqual(draft.steps[3].missingFields, [.locator])
        XCTAssertEqual(draft.incompleteSteps.map(\.index), [1, 2, 3])

        // Even with a measurable expectation, incomplete recovered steps block replay and export.
        draft.expectation = .behavioral(QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("status-label"),
            expectedValue: "Save draft"
        ))
        XCTAssertFalse(draft.canReplay)
        XCTAssertFalse(draft.canExport)
        XCTAssertTrue(draft.replayBlockingReasons.contains { $0.contains("Missing target locator") })
        XCTAssertTrue(draft.replayBlockingReasons.contains { $0.contains("Missing test value") })

        // Developer repairs steps with stable locators and test value.
        draft.steps[1].locator = QALocatorSpec(strategy: .role, value: "Edit order", role: "button", matchCount: 1, ambiguityResolved: true)
        draft.steps[2].locator = QALocatorSpec(strategy: .label, value: "Order note", matchCount: 1, ambiguityResolved: true)
        draft.steps[2].value = "Deliver after 5pm"
        draft.steps[3].locator = uniqueTestId("save-changes")

        XCTAssertTrue(draft.incompleteSteps.isEmpty)
        XCTAssertTrue(draft.steps.allSatisfy(\.isReplayable))
        XCTAssertTrue(draft.canReplay)
        XCTAssertFalse(draft.canExport, "Export remains blocked until pre-export replay reproduces the failure")
    }

    // MARK: - 3. Unmeasurable findings stay blocked until assertion or approved visual reference

    func testUnmeasurableFindingStaysBlockedUntilAssertionOrApprovedReference() throws {
        var draft = makeReadyDraft(targetURL: "http://127.0.0.1:4123/buggy", expectation: .none)

        // Default `.none` expectation stays in the QA feed and blocks replay & export.
        XCTAssertEqual(draft.expectation, .none)
        XCTAssertFalse(draft.expectation.isMeasurable)
        XCTAssertFalse(draft.canReplay)
        XCTAssertFalse(draft.canExport)
        XCTAssertTrue(
            draft.replayBlockingReasons.contains { $0.localizedCaseInsensitiveContains("QA feed") },
            "Expected blocking reason to explain finding stays in the QA feed: \(draft.replayBlockingReasons)"
        )
        XCTAssertTrue(
            draft.exportBlockingReasons.contains { $0.localizedCaseInsensitiveContains("QA feed") }
        )
        XCTAssertThrowsError(try QARegressionExporter.generate(from: draft, requireVerified: true)) { error in
            guard case QARegressionExportError.blocked = error else {
                XCTFail("Expected QARegressionExportError.blocked, got \(error)")
                return
            }
        }

        // Visual expectation with a reference PNG but approved == false stays blocked.
        let samplePNG = try XCTUnwrap(QATestImage.pngData())
        var visual = QAVisualExpectation(
            referenceFileName: "reference.png",
            referenceImagePNG: samplePNG,
            approved: false,
            region: .clip(x: 0, y: 0, width: 120, height: 60),
            rendering: QARenderingSettings(),
            tolerance: QAVisualTolerance()
        )
        draft.expectation = .visual(visual)
        XCTAssertFalse(draft.expectation.isMeasurable)
        XCTAssertFalse(draft.canReplay)
        XCTAssertFalse(draft.canExport)
        XCTAssertTrue(
            draft.replayBlockingReasons.contains { $0.localizedCaseInsensitiveContains("approve") }
        )

        // Approving the visual reference unlocks replay, while export stays blocked until pre-export replay fails.
        visual.approved = true
        visual.approvedAt = Date()
        draft.expectation = .visual(visual)
        XCTAssertTrue(draft.expectation.isMeasurable)
        XCTAssertTrue(draft.canReplay)
        XCTAssertFalse(draft.canExport)

        // Specifying a valid behavioral assertion also unlocks replay while keeping export gated on replay.
        draft.expectation = .behavioral(QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("status-label"),
            expectedValue: "Save draft"
        ))
        XCTAssertTrue(draft.expectation.isMeasurable)
        XCTAssertTrue(draft.canReplay)
        XCTAssertFalse(draft.canExport)
        XCTAssertTrue(
            draft.exportBlockingReasons.contains { $0.localizedCaseInsensitiveContains("replay") }
        )
    }

    // MARK: - 4. External setup requirement, project-team maintainer, and fail-fast before browser actions

    func testExternalSetupRequirementMaintainerAndFailFastBeforeBrowserActions() async throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let baseline = QACondition(
            kind: .state,
            establish: "Restore seeded orders database snapshot",
            verify: "Orders table contains initial fixture",
            manual: true
        )
        let scenario = makeWebScenario(
            targetURL: "http://127.0.0.1:4123/orders",
            baseline: baseline,
            now: now
        )
        let finding = makeFinding(id: "f-setup", title: "Order total resets on reload", time: 4.0)
        let recorded = [
            QARecordedStep(
                id: "step-open",
                time: 0.5,
                branch: "n1>n2",
                node: "n1",
                actor: "user",
                app: "web",
                kind: .navigate,
                description: "Open orders page",
                pageURL: "http://127.0.0.1:4123/orders",
                value: "http://127.0.0.1:4123/orders",
                changesData: .no,
                source: .recorded
            )
        ]
        let run = QARunRecord(
            id: "run-setup-01",
            scenarioID: scenario.id,
            targetID: "target",
            targetKind: .local,
            selected: ["n1>n2"],
            startedAt: now,
            finishedAt: now,
            findings: [finding],
            recordedSteps: recorded
        )

        var draft = QARegressionDraft.make(finding: finding, run: run, scenario: scenario)
        draft.expectation = .behavioral(QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("order-total"),
            expectedValue: "$42.00"
        ))

        XCTAssertTrue(draft.setup.required)
        XCTAssertEqual(draft.setup.maintainer, "Project team")
        XCTAssertTrue(draft.setup.command.isEmpty)
        XCTAssertFalse(draft.canReplay)
        XCTAssertFalse(draft.canExport)
        XCTAssertTrue(
            draft.replayBlockingReasons.contains {
                $0.localizedCaseInsensitiveContains("external state")
                    && $0.localizedCaseInsensitiveContains("project team")
            },
            "Expected external state setup reason: \(draft.replayBlockingReasons)"
        )

        // Supply a failing setup command (exit 7) and verify fail-fast before creating any browser driver.
        let projectRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("markview-qa-setup-fail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: projectRoot) }

        draft.setup.command = "echo 'database snapshot missing' >&2; exit 7"
        XCTAssertTrue(draft.canReplay)

        let spyFactory = SpyBrowserDriverFactory()
        let engine = QARegressionReplayEngine(
            commandRunner: QASubprocessCommandRunner(),
            driverFactory: spyFactory
        )
        let verification = await engine.verify(draft, options: QARegressionReplayOptions(projectRoot: projectRoot))

        switch verification.outcome {
        case .setupFailed(let exitCode, let output):
            XCTAssertEqual(exitCode, 7)
            XCTAssertTrue(output.contains("database snapshot missing"), "Unexpected setup output: \(output)")
        default:
            XCTFail("Expected .setupFailed(exitCode: 7, ...), got \(verification.outcome)")
        }

        XCTAssertEqual(spyFactory.makeDriverCount, 0, "Browser driver must not be created when external setup fails")
        draft.verification = verification
        XCTAssertFalse(draft.isVerifiedForCurrentDraft)
        XCTAssertFalse(draft.canExport)
    }

    // MARK: - 5. Per-run production approval enforcement for setup and browser writes

    func testProductionApprovalBlocksMissingAndMismatchedForSetupAndBrowserWrites() async throws {
        let projectRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("markview-qa-prod-approval-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: projectRoot) }

        let targetURL = "https://prod.example.com/checkout"
        let openStep = QARecordedStep(
            id: "step-1-open",
            time: 0.5,
            branch: "n1>n2",
            node: "n1",
            actor: "user",
            app: "web",
            kind: .navigate,
            description: "Open checkout",
            pageURL: targetURL,
            value: targetURL,
            changesData: .no,
            source: .recorded
        )
        let writeStep = QARecordedStep(
            id: "step-2-submit",
            time: 1.5,
            branch: "n1>n2",
            node: "n1",
            actor: "user",
            app: "web",
            kind: .click,
            description: "Submit order",
            pageURL: targetURL,
            locator: uniqueTestId("submit-order"),
            changesData: .yes,
            source: .recorded
        )
        let assertion = QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("order-status"),
            expectedValue: "Confirmed"
        )

        // MARK: Case A — Setup command changes production data
        var draftA = makeReadyDraft(
            targetURL: targetURL,
            targetKind: .production,
            steps: [openStep, writeStep],
            expectation: .behavioral(assertion)
        )
        draftA.setup = QAExternalSetup(
            required: true,
            reason: "Reset production canary record",
            command: "./scripts/seed-canary.sh",
            workingDirectory: ".",
            changesProductionData: true,
            productionChangeSummary: "Reset canary order in production",
            maintainer: QAExternalSetup.defaultMaintainer
        )
        XCTAssertTrue(draftA.requiresProductionApproval)
        XCTAssertEqual(draftA.canonicalProductionChanges.count, 2)

        let runnerA = SpyCommandRunner()
        let factoryA = SpyBrowserDriverFactory(checkResult: .failed("Status was Pending instead of Confirmed"))
        let engineA = QARegressionReplayEngine(commandRunner: runnerA, driverFactory: factoryA)
        let runIDA = "prod-run-a-100"

        let blockedCasesA: [(label: String, options: QARegressionReplayOptions)] = [
            (
                "missing approval",
                QARegressionReplayOptions(projectRoot: projectRoot, runID: runIDA, approvalMode: .local, approval: nil)
            ),
            (
                "wrong runID",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDA,
                    approvalMode: .local,
                    approval: QARegressionApproval.make(
                        mode: .local,
                        runID: "other-run-id",
                        target: targetURL,
                        intendedChanges: draftA.canonicalProductionChanges
                    )
                )
            ),
            (
                "wrong target",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDA,
                    approvalMode: .local,
                    approval: QARegressionApproval.make(
                        mode: .local,
                        runID: runIDA,
                        target: "https://other-prod.example.com/checkout",
                        intendedChanges: draftA.canonicalProductionChanges
                    )
                )
            ),
            (
                "wrong intended changes",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDA,
                    approvalMode: .local,
                    approval: QARegressionApproval.make(
                        mode: .local,
                        runID: runIDA,
                        target: targetURL,
                        intendedChanges: ["setup:Different change"]
                    )
                )
            ),
            (
                "unauthorized CI approver",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDA,
                    approvalMode: .ci,
                    approval: QARegressionApproval.make(
                        mode: .ci,
                        runID: runIDA,
                        target: targetURL,
                        intendedChanges: draftA.canonicalProductionChanges,
                        approver: "mallory@example.com"
                    ),
                    authorizedCIApprovers: ["alice@example.com"]
                )
            )
        ]

        for testCase in blockedCasesA {
            runnerA.reset()
            factoryA.reset()
            let verification = await engineA.verify(draftA, options: testCase.options)
            guard case .approvalBlocked = verification.outcome else {
                XCTFail("Case A (\(testCase.label)): expected .approvalBlocked, got \(verification.outcome)")
                continue
            }
            XCTAssertEqual(runnerA.commands.count, 0, "Case A (\(testCase.label)): 0 setup commands may run")
            XCTAssertEqual(factoryA.makeDriverCount, 0, "Case A (\(testCase.label)): 0 browser drivers may start")
        }

        // Case A matching local approval executes setup and browser steps.
        runnerA.reset()
        factoryA.reset()
        let matchingLocalA = QARegressionApproval.make(
            mode: .local,
            runID: runIDA,
            target: targetURL,
            intendedChanges: draftA.canonicalProductionChanges
        )
        let allowedLocalA = await engineA.verify(
            draftA,
            options: QARegressionReplayOptions(
                projectRoot: projectRoot,
                runID: runIDA,
                approvalMode: .local,
                approval: matchingLocalA
            )
        )
        XCTAssertTrue(allowedLocalA.outcome.reproducesExpectedFailure, "Expected matching local approval to execute and reproduce failure")
        XCTAssertEqual(runnerA.commands, ["./scripts/seed-canary.sh"])
        XCTAssertEqual(factoryA.makeDriverCount, 1)
        XCTAssertEqual(factoryA.createdDrivers.first?.performedSteps.map(\.id), ["step-1-open", "step-2-submit"])

        // MARK: Case B — Setup does not change production data; browser step 2 changes production data
        let readOnlySetup = QAExternalSetup(
            required: true,
            reason: "Verify production health endpoint (read-only)",
            command: "./scripts/preflight-readonly.sh",
            workingDirectory: ".",
            changesProductionData: false,
            productionChangeSummary: "",
            maintainer: QAExternalSetup.defaultMaintainer
        )
        let draftB = makeReadyDraft(
            targetURL: targetURL,
            targetKind: .production,
            steps: [openStep, writeStep],
            expectation: .behavioral(assertion),
            setup: readOnlySetup
        )
        XCTAssertTrue(draftB.setup.required)
        XCTAssertFalse(draftB.setup.changesProductionData)
        XCTAssertTrue(draftB.requiresProductionApproval)
        XCTAssertEqual(draftB.canonicalProductionChanges.count, 1)

        let runnerB = SpyCommandRunner()
        let factoryB = SpyBrowserDriverFactory(checkResult: .failed("Status was Pending instead of Confirmed"))
        let engineB = QARegressionReplayEngine(commandRunner: runnerB, driverFactory: factoryB)
        let runIDB = "prod-run-b-200"

        let blockedCasesB: [(label: String, options: QARegressionReplayOptions)] = [
            (
                "missing approval",
                QARegressionReplayOptions(projectRoot: projectRoot, runID: runIDB, approvalMode: .local, approval: nil)
            ),
            (
                "wrong runID",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDB,
                    approvalMode: .local,
                    approval: QARegressionApproval.make(
                        mode: .local,
                        runID: "stale-run",
                        target: targetURL,
                        intendedChanges: draftB.canonicalProductionChanges
                    )
                )
            ),
            (
                "mismatched intended changes",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDB,
                    approvalMode: .local,
                    approval: QARegressionApproval.make(
                        mode: .local,
                        runID: runIDB,
                        target: targetURL,
                        intendedChanges: ["browserStep:Different write"]
                    )
                )
            ),
            (
                "unauthorized CI approver",
                QARegressionReplayOptions(
                    projectRoot: projectRoot,
                    runID: runIDB,
                    approvalMode: .ci,
                    approval: QARegressionApproval.make(
                        mode: .ci,
                        runID: runIDB,
                        target: targetURL,
                        intendedChanges: draftB.canonicalProductionChanges,
                        approver: "untrusted@example.com"
                    ),
                    authorizedCIApprovers: ["release-owner@example.com"]
                )
            )
        ]

        for testCase in blockedCasesB {
            runnerB.reset()
            factoryB.reset()
            let verification = await engineB.verify(draftB, options: testCase.options)
            guard case .approvalBlocked = verification.outcome else {
                XCTFail("Case B (\(testCase.label)): expected .approvalBlocked, got \(verification.outcome)")
                continue
            }
            XCTAssertEqual(runnerB.commands, ["./scripts/preflight-readonly.sh"])
            let driver = try XCTUnwrap(factoryB.createdDrivers.first)
            let prodWrites = driver.performedSteps.filter { $0.changesData != .no }
            XCTAssertTrue(prodWrites.isEmpty, "Case B (\(testCase.label)): 0 production browser writes may execute")
            XCTAssertEqual(driver.performedSteps.map(\.id), ["step-1-open"])
            XCTAssertTrue(driver.isClosed)
        }

        // Case B matching local approval allows step 2.
        runnerB.reset()
        factoryB.reset()
        let localApprovalB = QARegressionApproval.make(
            mode: .local,
            runID: runIDB,
            target: targetURL,
            intendedChanges: draftB.canonicalProductionChanges
        )
        let allowedLocalB = await engineB.verify(
            draftB,
            options: QARegressionReplayOptions(
                projectRoot: projectRoot,
                runID: runIDB,
                approvalMode: .local,
                approval: localApprovalB
            )
        )
        XCTAssertTrue(allowedLocalB.outcome.reproducesExpectedFailure)
        XCTAssertEqual(runnerB.commands, ["./scripts/preflight-readonly.sh"])
        XCTAssertEqual(factoryB.createdDrivers.first?.performedSteps.map(\.id), ["step-1-open", "step-2-submit"])

        // Case B matching CI approval with authorized approver allows step 2.
        runnerB.reset()
        factoryB.reset()
        let ciRunID = "ci-prod-run-300"
        let ciApprovalB = QARegressionApproval.make(
            mode: .ci,
            runID: ciRunID,
            target: targetURL,
            intendedChanges: draftB.canonicalProductionChanges,
            approver: "release-owner@example.com"
        )
        let allowedCIB = await engineB.verify(
            draftB,
            options: QARegressionReplayOptions(
                projectRoot: projectRoot,
                runID: ciRunID,
                approvalMode: .ci,
                approval: ciApprovalB,
                authorizedCIApprovers: ["release-owner@example.com"]
            )
        )
        XCTAssertTrue(allowedCIB.outcome.reproducesExpectedFailure)
        XCTAssertEqual(factoryB.createdDrivers.first?.performedSteps.map(\.id), ["step-1-open", "step-2-submit"])
    }

    // MARK: - 6. Real WebKit behavioral replay (buggy vs fixed), edit invalidation, and export bundle

    @MainActor
    func testRealWebKitPreExportReplayBehavioralBuggyVsFixedAndEditInvalidation() async throws {
        let server = RegressionFixtureServer()
        func editorHTML(labelAfterApply: String) -> String {
            """
            <!doctype html>
            <html>
            <head>
              <meta charset="utf-8">
              <title>Draft Editor</title>
              <style>
                body { margin: 16px; font: 16px/1.4 -apple-system, sans-serif; }
                button, input { display: inline-block; margin: 6px; padding: 6px 10px; }
              </style>
            </head>
            <body>
              <input data-testid="token-input" type="password" name="api_token">
              <button data-testid="apply-btn" type="button">Apply</button>
              <div data-testid="status-label">Pending</div>
              <script>
                document.querySelector('[data-testid="apply-btn"]').addEventListener('click', function () {
                  var tok = document.querySelector('[data-testid="token-input"]').value;
                  document.querySelector('[data-testid="status-label"]').textContent = tok ? '\(labelAfterApply)' : 'Missing token';
                });
              </script>
            </body>
            </html>
            """
        }
        server.register("/buggy", html: editorHTML(labelAfterApply: "Bad label"))
        server.register("/fixed", html: editorHTML(labelAfterApply: "Save draft"))
        let baseURL = try await server.start()
        defer { server.stop() }

        let projectRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("markview-qa-behavioral-replay-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: projectRoot) }

        let markerFile = projectRoot.appendingPathComponent("setup-marker.txt")
        let secretValue = "ghp_SecretTokenValue1234567890abcd"
        let setup = QAExternalSetup(
            required: true,
            reason: "Prepare deterministic test state",
            command: "printf 'seeded' > setup-marker.txt",
            workingDirectory: ".",
            changesProductionData: false,
            productionChangeSummary: "",
            maintainer: QAExternalSetup.defaultMaintainer
        )
        let assertion = QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("status-label"),
            expectedValue: "Save draft"
        )

        func makeSteps(url: String, includeBrokenStep: Bool = false) -> [QARecordedStep] {
            var list: [QARecordedStep] = [
                QARecordedStep(
                    id: "step-open",
                    time: 0.5,
                    branch: "n1>n2",
                    node: "n1",
                    actor: "user",
                    app: "web",
                    kind: .navigate,
                    description: "Open draft editor",
                    pageURL: url,
                    value: url,
                    source: .recorded
                ),
                QARecordedStep(
                    id: "step-token",
                    time: 1.0,
                    branch: "n1>n2",
                    node: "n1",
                    actor: "user",
                    app: "web",
                    kind: .fill,
                    description: "Enter API token",
                    pageURL: url,
                    locator: uniqueTestId("token-input"),
                    value: "",
                    valueKind: .envVar,
                    envVarName: "QA_API_TOKEN",
                    secretRedacted: true,
                    source: .recorded
                )
            ]
            if includeBrokenStep {
                list.append(QARecordedStep(
                    id: "step-missing",
                    time: 1.5,
                    branch: "n1>n2",
                    node: "n1",
                    actor: "user",
                    app: "web",
                    kind: .click,
                    description: "Click missing control",
                    pageURL: url,
                    locator: uniqueTestId("nonexistent-control"),
                    source: .recorded
                ))
            }
            list.append(QARecordedStep(
                id: "step-apply",
                time: 2.0,
                branch: "n1>n2",
                node: "n1",
                actor: "user",
                app: "web",
                kind: .click,
                description: "Click Apply",
                pageURL: url,
                locator: uniqueTestId("apply-btn"),
                source: .recorded
            ))
            return list
        }

        let engine = QARegressionReplayEngine()
        let options = QARegressionReplayOptions(
            projectRoot: projectRoot,
            environment: ["QA_API_TOKEN": secretValue]
        )

        // 6a. On /fixed: assertion passes unexpectedly -> export stays blocked.
        let fixedURL = baseURL.absoluteString + "/fixed"
        var fixedDraft = makeReadyDraft(
            targetURL: fixedURL,
            steps: makeSteps(url: fixedURL),
            expectation: .behavioral(assertion),
            setup: setup
        )
        let fixedVerification = await engine.verify(fixedDraft, options: options)
        guard case .passedUnexpectedly = fixedVerification.outcome else {
            XCTFail("Expected .passedUnexpectedly on /fixed, got \(fixedVerification.outcome)")
            return
        }
        fixedDraft.verification = fixedVerification
        XCTAssertFalse(fixedDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(fixedDraft.canExport)

        // 6b. On /buggy with a broken earlier step: fails before check -> .stepFailed -> export stays blocked.
        let buggyURL = baseURL.absoluteString + "/buggy"
        var brokenDraft = makeReadyDraft(
            targetURL: buggyURL,
            steps: makeSteps(url: buggyURL, includeBrokenStep: true),
            expectation: .behavioral(assertion),
            setup: setup
        )
        let brokenVerification = await engine.verify(brokenDraft, options: options)
        guard case .stepFailed(let failedIndex, _, _) = brokenVerification.outcome else {
            XCTFail("Expected .stepFailed for broken earlier step, got \(brokenVerification.outcome)")
            return
        }
        XCTAssertEqual(failedIndex, 2)
        brokenDraft.verification = brokenVerification
        XCTAssertFalse(brokenDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(brokenDraft.canExport)

        // 6c. On /buggy with valid steps + setup command: setup creates marker file, replay reproduces failure -> canExport == true.
        try? FileManager.default.removeItem(at: markerFile)
        var buggyDraft = makeReadyDraft(
            targetURL: buggyURL,
            steps: makeSteps(url: buggyURL),
            expectation: .behavioral(assertion),
            setup: setup,
            linkedBugID: "BUG-496",
            linkedBugPath: "docs/bugs/BUG-496.md"
        )
        let buggyVerification = await engine.verify(buggyDraft, options: options)
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerFile.path), "Setup command should have created setup-marker.txt")
        XCTAssertEqual(try String(contentsOf: markerFile, encoding: .utf8), "seeded")

        guard case .reproducedFailure(let detail, _) = buggyVerification.outcome else {
            XCTFail("Expected .reproducedFailure on /buggy, got \(buggyVerification.outcome)")
            return
        }
        XCTAssertTrue(detail.contains("Bad label"), "Failure detail should report actual text: \(detail)")
        buggyDraft.verification = buggyVerification
        XCTAssertTrue(buggyDraft.isVerifiedForCurrentDraft)
        XCTAssertTrue(buggyDraft.canExport)

        // 6d. Editing steps, expectation, or setup immediately invalidates verification and blocks export.
        var editedStepDraft = buggyDraft
        editedStepDraft.steps[2].description = "Click Apply (edited)"
        XCTAssertFalse(editedStepDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(editedStepDraft.canExport)

        var editedStepValueDraft = buggyDraft
        editedStepValueDraft.steps[1].envVarName = "QA_ALT_TOKEN"
        XCTAssertFalse(editedStepValueDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(editedStepValueDraft.canExport)

        var editedExpectationDraft = buggyDraft
        editedExpectationDraft.expectation = .behavioral(QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("status-label"),
            expectedValue: "Save draft now"
        ))
        XCTAssertFalse(editedExpectationDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(editedExpectationDraft.canExport)

        var editedSetupDraft = buggyDraft
        editedSetupDraft.setup.command = "printf 'seeded-v2' > setup-marker.txt"
        XCTAssertFalse(editedSetupDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(editedSetupDraft.canExport)

        // 6e. Export verified draft and inspect all generated files on disk.
        let bundle = try QARegressionExporter.generate(from: buggyDraft)
        let exportDir = projectRoot.appendingPathComponent(buggyDraft.exportRelativeDirectory, isDirectory: true)
        let writtenSpecURL = try QARegressionExporter.write(bundle, to: exportDir, allowedRoot: projectRoot)

        let expectedFiles = [
            bundle.specFileName,
            QARegressionExporter.runtimeFileName,
            QARegressionExporter.configFileName,
            QARegressionExporter.localRunnerFileName,
            QARegressionExporter.readmeFileName
        ]
        for fileName in expectedFiles {
            let fileURL = exportDir.appendingPathComponent(fileName)
            XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "Expected exported file \(fileName)")
            let contents = try String(contentsOf: fileURL, encoding: .utf8)
            XCTAssertFalse(contents.contains(secretValue), "Exported file \(fileName) leaked secret token")
            XCTAssertTrue(QASecretGuard.detectLeakedSecrets(in: contents).isEmpty, "Secret guard detected leak in \(fileName)")
        }

        let specContents = try String(contentsOf: writtenSpecURL, encoding: .utf8)
        XCTAssertTrue(specContents.contains(buggyDraft.finding.id))
        XCTAssertTrue(specContents.contains("BUG-496"))
        XCTAssertTrue(specContents.contains("docs/bugs/BUG-496.md"))
        XCTAssertTrue(specContents.contains("Project team"))
        XCTAssertTrue(specContents.contains("requiredEnv(\"QA_API_TOKEN\")"))
        XCTAssertTrue(specContents.contains("toHaveText(\"Save draft\")"))

        let readmeContents = try String(contentsOf: exportDir.appendingPathComponent(QARegressionExporter.readmeFileName), encoding: .utf8)
        XCTAssertTrue(readmeContents.contains(buggyDraft.finding.id))
        XCTAssertTrue(readmeContents.contains("BUG-496"))
        XCTAssertTrue(readmeContents.contains("docs/bugs/BUG-496.md"))
        XCTAssertTrue(readmeContents.contains("Project team"))
        XCTAssertTrue(readmeContents.contains("## Run Locally"))
        XCTAssertTrue(readmeContents.contains("## Run in CI"))
        XCTAssertTrue(readmeContents.contains("QA_API_TOKEN"))
    }

    // MARK: - 7. Real WebKit visual regional screenshot replay (buggy vs fixed) and export

    @MainActor
    func testRealWebKitPreExportReplayVisualRegionalScreenshotBuggyVsFixed() async throws {
        let server = RegressionFixtureServer()
        server.register("/visual-buggy", html: """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <title>Visual Buggy</title>
          <style>
            html, body { margin: 0; padding: 0; background: #ffffff; }
            .box { width: 60px; height: 30px; background: #dd1122; }
          </style>
        </head>
        <body><div class="box"></div></body>
        </html>
        """)
        server.register("/visual-fixed", html: """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <title>Visual Fixed</title>
          <style>
            html, body { margin: 0; padding: 0; background: #ffffff; }
            .box { width: 120px; height: 60px; background: #0055ff; }
          </style>
        </head>
        <body><div class="box"></div></body>
        </html>
        """)
        let baseURL = try await server.start()
        defer { server.stop() }

        let projectRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("markview-qa-visual-replay-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: projectRoot) }

        let fixedURL = baseURL.absoluteString + "/visual-fixed"
        let buggyURL = baseURL.absoluteString + "/visual-buggy"
        let region = QACaptureRegion.clip(x: 0, y: 0, width: 120, height: 60)
        let rendering = QARenderingSettings(
            viewportWidth: 800,
            viewportHeight: 600,
            deviceScaleFactor: 1.0,
            colorScheme: "light",
            reducedMotion: "reduce",
            animations: "disabled",
            locale: "en-US",
            timezoneId: "UTC"
        )
        let tolerance = QAVisualTolerance(
            maxDiffPixelRatio: 0.01,
            maxDiffPixels: 25,
            threshold: 0.2
        )

        // Capture the expected regional screenshot from /visual-fixed through the real WebKit driver.
        let referenceDriver = QARegressionWebKitDriver()
        let referencePNG: Data
        do {
            try await referenceDriver.configure(rendering: rendering, faults: [])
            try await referenceDriver.perform(
                QARecordedStep(
                    id: "ref-open",
                    kind: .navigate,
                    description: "Open visual fixed page",
                    pageURL: fixedURL,
                    value: fixedURL,
                    source: .recorded
                ),
                baseURL: fixedURL,
                environment: [:]
            )
            referencePNG = try await referenceDriver.captureRegion(region, rendering: rendering)
            await referenceDriver.close()
        } catch {
            await referenceDriver.close()
            throw error
        }

        let referenceSize = try XCTUnwrap(QAVisualDiff.imageSize(of: referencePNG))
        XCTAssertEqual(referenceSize.width, 120)
        XCTAssertEqual(referenceSize.height, 60)

        let visualExpectation = QAVisualExpectation(
            referenceFileName: "reference.png",
            referenceImagePNG: referencePNG,
            approved: true,
            approvedAt: Date(),
            region: region,
            rendering: rendering,
            tolerance: tolerance
        )

        func makeVisualDraft(url: String) -> QARegressionDraft {
            let openStep = QARecordedStep(
                id: "visual-open",
                time: 0.5,
                branch: "n1>n2",
                node: "n1",
                actor: "user",
                app: "web",
                kind: .navigate,
                description: "Open visual target",
                pageURL: url,
                value: url,
                source: .recorded
            )
            return makeReadyDraft(
                targetURL: url,
                steps: [openStep],
                expectation: .visual(visualExpectation),
                linkedBugID: "BUG-497",
                linkedBugPath: "docs/bugs/BUG-497.md"
            )
        }

        let engine = QARegressionReplayEngine()
        let options = QARegressionReplayOptions(projectRoot: projectRoot)

        // 7a. On /visual-buggy: regional visual comparison fails -> .reproducedFailure -> canExport == true.
        var buggyDraft = makeVisualDraft(url: buggyURL)
        let buggyVerification = await engine.verify(buggyDraft, options: options)
        guard case .reproducedFailure(_, let buggyDiff) = buggyVerification.outcome else {
            XCTFail("Expected .reproducedFailure on /visual-buggy, got \(buggyVerification.outcome)")
            return
        }
        let unwrappedBuggyDiff = try XCTUnwrap(buggyDiff)
        XCTAssertFalse(unwrappedBuggyDiff.matched)
        XCTAssertEqual(unwrappedBuggyDiff.actualWidth, 120)
        XCTAssertEqual(unwrappedBuggyDiff.actualHeight, 60)
        XCTAssertGreaterThan(unwrappedBuggyDiff.diffPixels, 0)
        XCTAssertGreaterThan(unwrappedBuggyDiff.diffRatio, 0.5)

        buggyDraft.verification = buggyVerification
        XCTAssertTrue(buggyDraft.isVerifiedForCurrentDraft)
        XCTAssertTrue(buggyDraft.canExport)

        // 7b. On /visual-fixed: regional visual comparison matches -> .passedUnexpectedly -> canExport == false.
        var fixedDraft = makeVisualDraft(url: fixedURL)
        let fixedVerification = await engine.verify(fixedDraft, options: options)
        guard case .passedUnexpectedly(_, let fixedDiff) = fixedVerification.outcome else {
            XCTFail("Expected .passedUnexpectedly on /visual-fixed, got \(fixedVerification.outcome)")
            return
        }
        let unwrappedFixedDiff = try XCTUnwrap(fixedDiff)
        XCTAssertTrue(unwrappedFixedDiff.matched)
        XCTAssertEqual(unwrappedFixedDiff.diffPixels, 0)
        fixedDraft.verification = fixedVerification
        XCTAssertFalse(fixedDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(fixedDraft.canExport)

        // 7c. Exporting the verified visual draft writes reference.png, capture region, rendering settings, and allowed difference.
        let bundle = try QARegressionExporter.generate(from: buggyDraft)
        let exportDir = projectRoot.appendingPathComponent(buggyDraft.exportRelativeDirectory, isDirectory: true)
        let writtenSpecURL = try QARegressionExporter.write(bundle, to: exportDir, allowedRoot: projectRoot)

        let writtenRefURL = exportDir.appendingPathComponent("reference.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: writtenRefURL.path))
        let writtenRefData = try Data(contentsOf: writtenRefURL)
        let writtenRefSize = try XCTUnwrap(QAVisualDiff.imageSize(of: writtenRefData))
        XCTAssertEqual(writtenRefSize.width, 120)
        XCTAssertEqual(writtenRefSize.height, 60)

        let specText = try String(contentsOf: writtenSpecURL, encoding: .utf8)
        XCTAssertTrue(specText.contains("expectVisualRegionMatch"))
        XCTAssertTrue(specText.contains("./reference.png"))
        XCTAssertTrue(specText.contains("clip: { x: 0, y: 0, width: 120, height: 60 }"))
        XCTAssertTrue(specText.contains("viewport: { width: 800, height: 600 }"))
        XCTAssertTrue(specText.contains("deviceScaleFactor: 1"))
        XCTAssertTrue(specText.contains("colorScheme: \"light\""))
        XCTAssertTrue(specText.contains("reducedMotion: \"reduce\""))
        XCTAssertTrue(specText.contains("animations: \"disabled\""))
        XCTAssertTrue(specText.contains("maxDiffPixelRatio: 0.01"))
        XCTAssertTrue(specText.contains("maxDiffPixels: 25"))
        XCTAssertTrue(specText.contains("threshold: 0.2"))

        let readmeText = try String(contentsOf: exportDir.appendingPathComponent(QARegressionExporter.readmeFileName), encoding: .utf8)
        XCTAssertTrue(readmeText.contains("## Visual Reference"))
        XCTAssertTrue(readmeText.contains("reference.png"))
        XCTAssertTrue(readmeText.contains("Clip: x=0, y=0, 120x60 px"))
        XCTAssertTrue(readmeText.contains("800x600"))
        XCTAssertTrue(readmeText.contains("maxDiffPixelRatio: 0.01"))
        XCTAssertTrue(readmeText.contains("maxDiffPixels: 25"))
    }

    // MARK: - Fixture helpers

    private func uniqueTestId(_ id: String) -> QALocatorSpec {
        QALocatorSpec(
            strategy: .testId,
            value: id,
            attribute: "data-testid",
            matchCount: 1,
            ambiguityResolved: true
        )
    }

    private func makeFinding(
        id: String = "f-1",
        title: String = "Action label is wrong",
        time: Double? = 3.0
    ) -> QAFinding {
        QAFinding(
            id: id,
            node: "n2",
            branch: "n1>n2",
            app: "web",
            kind: .defect,
            severity: .high,
            title: title,
            detail: "Observed unexpected state after completing the flow.",
            proposal: "Render the expected label.",
            isDefect: true,
            time: time
        )
    }

    private func makeWebScenario(
        targetURL: String,
        targetKind: QATargetKind = .local,
        baseline: QACondition? = nil,
        now: Date = Date(timeIntervalSince1970: 1_790_000_000)
    ) -> QAScenario {
        QAScenario(
            id: "draft-editor",
            title: "Save draft flow",
            goal: "User saves a draft and sees confirmation",
            appKind: .web,
            apps: [QAApp(id: "web", name: "Web App")],
            targets: [
                QATarget(
                    id: "target",
                    kind: targetKind,
                    name: targetKind == .production ? "Production" : "Local",
                    locations: ["web": QALocation(url: targetURL)]
                )
            ],
            actors: [QAActor(id: "user", name: "User", app: "web")],
            baseline: baseline,
            nodes: [
                QANode(id: "n1", kind: .action, title: "Apply draft", actor: "user", changesData: .no),
                QANode(id: "n2", kind: .check, title: "Expected label appears", actor: "user", changesData: .no)
            ],
            edges: [QAEdge(from: "n1", to: "n2")],
            start: "n1",
            selected: ["n1>n2"],
            created: now,
            updated: now
        )
    }

    private func makeReadyDraft(
        targetURL: String,
        targetKind: QATargetKind = .local,
        steps: [QARecordedStep]? = nil,
        expectation: QARegressionExpectation = .none,
        setup: QAExternalSetup = QAExternalSetup(),
        linkedBugID: String? = nil,
        linkedBugPath: String? = nil
    ) -> QARegressionDraft {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let finding = makeFinding()
        let scenario = makeWebScenario(targetURL: targetURL, targetKind: targetKind, now: now)
        let defaultSteps = steps ?? [
            QARecordedStep(
                id: "step-open",
                time: 0.5,
                branch: "n1>n2",
                node: "n1",
                actor: "user",
                app: "web",
                kind: .navigate,
                description: "Open page",
                pageURL: targetURL,
                value: targetURL,
                changesData: .no,
                source: .recorded
            )
        ]
        let run = QARunRecord(
            id: "run-01",
            scenarioID: scenario.id,
            targetID: "target",
            targetKind: targetKind,
            selected: ["n1>n2"],
            startedAt: now,
            finishedAt: now,
            findings: [finding],
            recordedSteps: defaultSteps
        )
        var draft = QARegressionDraft.make(
            finding: finding,
            run: run,
            scenario: scenario,
            linkedBugID: linkedBugID,
            linkedBugPath: linkedBugPath
        )
        draft.setup = setup
        draft.expectation = expectation
        return draft
    }
}
