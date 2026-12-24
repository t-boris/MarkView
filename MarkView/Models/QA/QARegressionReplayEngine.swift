import Foundation

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// the deterministic pre-export replay, which runs the setup, asks for per-run production approval before any write, and verifies the
// behavioral or visual expectation before export unlocks.

// MARK: - Replay options and verification engine

struct QARegressionReplayOptions: Sendable {
    var projectRoot: URL
    var runID: String = UUID().uuidString
    var approvalMode: QARegressionApproval.Mode = .local
    var approval: QARegressionApproval? = nil
    var authorizedCIApprovers: Set<String> = []
    var environment: [String: String] = [:]
    var setupTimeout: TimeInterval = 120
}

/// The per-run production approval of one replay (DEC-016): validated once, before the first change to a production target.
private struct QARegressionProductionGate {
    let draft: QARegressionDraft
    let options: QARegressionReplayOptions
    private var approved = false

    init(draft: QARegressionDraft, options: QARegressionReplayOptions) {
        self.draft = draft
        self.options = options
    }

    /// Nil when the next change may be made; otherwise the outcome that stops the replay.
    mutating func blockWrite() -> QARegressionVerification.Outcome? {
        guard draft.requiresProductionApproval, !approved else { return nil }
        let result = QARegressionApproval.validate(
            options.approval,
            for: QARegressionApprovalScope(
                mode: options.approvalMode,
                runID: options.runID,
                target: draft.targetURL,
                intendedChanges: draft.canonicalProductionChanges
            ),
            authorizedCIApprovers: options.authorizedCIApprovers
        )
        if case .blocked(let reason) = result { return .approvalBlocked(reason: reason) }
        approved = true
        return nil
    }
}

struct QARegressionReplayEngine: Sendable {
    var commandRunner: any QARegressionCommandRunner
    var driverFactory: any QARegressionBrowserDriverFactory

    init(
        commandRunner: any QARegressionCommandRunner = QASubprocessCommandRunner(),
        driverFactory: any QARegressionBrowserDriverFactory = QARegressionWebKitDriverFactory()
    ) {
        self.commandRunner = commandRunner
        self.driverFactory = driverFactory
    }

    /// Executes the full pre-export verification lifecycle on the buggy revision (REQ-001, DEC-016..DEC-019).
    func verify(
        _ draft: QARegressionDraft,
        options: QARegressionReplayOptions,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async -> QARegressionVerification {
        let fingerprint = draft.fingerprint
        let replayed = await replay(draft, options: options, onProgress: onProgress)
        return QARegressionVerification(
            fingerprint: fingerprint,
            outcome: replayed.outcome,
            verifiedAt: Date(),
            backendName: replayed.backend
        )
    }

    private func replay(
        _ draft: QARegressionDraft,
        options: QARegressionReplayOptions,
        onProgress: (@Sendable (String) -> Void)?
    ) async -> (outcome: QARegressionVerification.Outcome, backend: String) {
        // Step 1: Ensure draft is complete and replayable before touching setup or browser.
        guard draft.canReplay else {
            return (.error(draft.replayBlockingReasons.joined(separator: " ")), "none")
        }

        if Task.isCancelled {
            return (.error("Replay was cancelled."), "none")
        }

        // Step 2: Per-run production approval (DEC-016).
        var gate = QARegressionProductionGate(draft: draft, options: options)

        // Step 3: External state setup before the first browser action (DEC-018).
        if draft.setup.required,
           let failure = await runExternalSetup(draft, options: options, gate: &gate, onProgress: onProgress) {
            return (failure, "none")
        }

        if Task.isCancelled {
            return (.error("Replay was cancelled."), "none")
        }

        // Step 4: Create browser driver and guarantee close() on every return path.
        let driver: any QARegressionBrowserDriver
        do {
            driver = try await driverFactory.makeDriver()
        } catch {
            return (.error("Could not start replay browser: \(error.localizedDescription)"), "none")
        }

        let backend = driver.backendName
        let outcome = await runInBrowser(driver: driver, draft: draft, options: options, gate: gate, onProgress: onProgress)
        await driver.close()
        return (outcome, backend)
    }

    /// Nil when the setup command succeeded.
    private func runExternalSetup(
        _ draft: QARegressionDraft,
        options: QARegressionReplayOptions,
        gate: inout QARegressionProductionGate,
        onProgress: (@Sendable (String) -> Void)?
    ) async -> QARegressionVerification.Outcome? {
        if draft.setup.changesProductionData, let blocked = gate.blockWrite() {
            return blocked
        }

        guard let setupDir = Self.resolveSetupWorkingDirectory(draft.setup.workingDirectory, projectRoot: options.projectRoot) else {
            return .setupFailed(
                exitCode: -1,
                output: "Setup working directory \"\(draft.setup.workingDirectory)\" escapes the project root."
            )
        }

        onProgress?("Running external setup command…")
        do {
            let result = try await commandRunner.run(
                command: draft.setup.command,
                workingDirectory: setupDir,
                environment: options.environment,
                timeout: options.setupTimeout
            )
            if result.timedOut || result.exitCode != 0 {
                return .setupFailed(exitCode: result.exitCode, output: result.combinedOutput)
            }
        } catch {
            return .setupFailed(exitCode: -1, output: error.localizedDescription)
        }
        return nil
    }

    /// Resolves `relativeDirectory` safely inside `projectRoot`, rejecting absolute paths or `..` escapes.
    static func resolveSetupWorkingDirectory(_ relativeDirectory: String, projectRoot: URL) -> URL? {
        let rootStandard = projectRoot.standardizedFileURL
        let rootResolved = rootStandard.resolvingSymlinksInPath()
        let trimmed = relativeDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." {
            return rootStandard
        }
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            return nil
        }
        let components = trimmed.split(separator: "/")
        if components.contains("..") {
            return nil
        }

        let candidateStandard = rootStandard.appendingPathComponent(trimmed, isDirectory: true).standardizedFileURL
        let candidateResolved = candidateStandard.resolvingSymlinksInPath()

        func isContained(_ child: URL, within parent: URL) -> Bool {
            let parentPath = parent.path
            let childPath = child.path
            if childPath == parentPath { return true }
            let prefix = parentPath.hasSuffix("/") ? parentPath : parentPath + "/"
            return childPath.hasPrefix(prefix)
        }

        guard isContained(candidateStandard, within: rootStandard),
              isContained(candidateResolved, within: rootResolved) else {
            return nil
        }
        return candidateStandard
    }

    private func runInBrowser(
        driver: any QARegressionBrowserDriver,
        draft: QARegressionDraft,
        options: QARegressionReplayOptions,
        gate: QARegressionProductionGate,
        onProgress: (@Sendable (String) -> Void)?
    ) async -> QARegressionVerification.Outcome {
        do {
            try await driver.configure(rendering: draft.effectiveRendering, faults: draft.faults)
        } catch {
            return .error("Could not configure replay browser: \(error.localizedDescription)")
        }

        // Step 5: Execute recorded browser steps in order.
        if let failure = await performSteps(driver: driver, draft: draft, options: options, gate: gate, onProgress: onProgress) {
            return failure
        }

        if Task.isCancelled {
            return .error("Replay was cancelled.")
        }

        // Step 6: Evaluate measurable expectation (DEC-019).
        onProgress?("Checking expected result…")
        return await checkExpectation(of: draft, driver: driver)
    }

    /// Nil when every step was carried out.
    private func performSteps(
        driver: any QARegressionBrowserDriver,
        draft: QARegressionDraft,
        options: QARegressionReplayOptions,
        gate: QARegressionProductionGate,
        onProgress: (@Sendable (String) -> Void)?
    ) async -> QARegressionVerification.Outcome? {
        var gate = gate
        for (index, step) in draft.steps.enumerated() {
            if Task.isCancelled {
                return .error("Replay was cancelled.")
            }
            if step.changesData != .no, let blocked = gate.blockWrite() {
                return blocked
            }

            onProgress?("Step \(index + 1)/\(draft.steps.count): \(step.actionSummary)")
            do {
                try await driver.perform(step, baseURL: draft.targetURL, environment: options.environment)
            } catch {
                return .stepFailed(
                    stepIndex: index,
                    stepDescription: step.actionSummary,
                    error: error.localizedDescription
                )
            }
        }

        return nil
    }

    private func checkExpectation(
        of draft: QARegressionDraft,
        driver: any QARegressionBrowserDriver
    ) async -> QARegressionVerification.Outcome {
        switch draft.expectation {
        case .behavioral(let assertion):
            return await check(assertion, targetURL: draft.targetURL, driver: driver)
        case .visual(let visual):
            return await check(visual, driver: driver)
        case .none:
            return .error("No measurable expectation defined.")
        }
    }

    private func check(
        _ assertion: QABehavioralAssertion,
        targetURL: String,
        driver: any QARegressionBrowserDriver
    ) async -> QARegressionVerification.Outcome {
        do {
            let result = try await driver.evaluate(assertion, baseURL: targetURL)
            switch result {
            case .failed(let detail):
                return .reproducedFailure(detail: detail)
            case .passed(let detail):
                return .passedUnexpectedly(detail: detail)
            case .error(let message):
                return .error(message)
            }
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private func check(
        _ visual: QAVisualExpectation,
        driver: any QARegressionBrowserDriver
    ) async -> QARegressionVerification.Outcome {
        guard let referencePNG = visual.referenceImagePNG, !referencePNG.isEmpty else {
            return .error("Approved reference screenshot data is missing.")
        }
        do {
            let actualPNG = try await driver.captureRegion(visual.region, rendering: visual.rendering)
            let comparison = QAVisualDiff.compare(
                actualPNG: actualPNG,
                referencePNG: referencePNG,
                tolerance: visual.tolerance
            )
            if !comparison.matched {
                return .reproducedFailure(detail: comparison.reason, visualDiff: comparison)
            }
            return .passedUnexpectedly(detail: comparison.reason, visualDiff: comparison)
        } catch {
            return .error("Could not capture region for visual comparison: \(error.localizedDescription)")
        }
    }
}
