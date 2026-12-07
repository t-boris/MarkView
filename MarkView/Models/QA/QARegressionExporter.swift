import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// Generates a standalone, readable Playwright regression test bundle from a verified QARegressionDraft.
// The exported files run locally and in CI with @playwright/test and Node built-ins only — no MarkView session,
// no model, no third-party runtime dependencies, and no embedded credentials or secrets.

struct QARegressionExportFile: Equatable, Sendable {
    var relativePath: String
    var data: Data

    var text: String? {
        String(data: data, encoding: .utf8)
    }
}

struct QARegressionExportBundle: Equatable, Sendable {
    var specFileName: String
    var files: [QARegressionExportFile]
    var requiredEnvVars: [String]
    var localRunCommand: String
    var ciRunCommand: String
}

enum QARegressionExportError: Error, LocalizedError, Equatable, Sendable {
    case blocked([String])
    case secretLeak([String])
    case invalidReferenceImage
    case invalidDestination(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .blocked(let reasons):
            let detail = reasons.joined(separator: " ")
            return detail.isEmpty ? "Regression test export is blocked." : detail
        case .secretLeak(let findings):
            return "Export refused because generated files appear to contain secrets: \(findings.joined(separator: ", "))."
        case .invalidReferenceImage:
            return "Visual regression export requires a valid PNG reference screenshot."
        case .invalidDestination(let message):
            return "Invalid export destination: \(message)"
        case .writeFailed(let message):
            return "Could not write regression test files: \(message)"
        }
    }
}

enum QARegressionExporter {
    static let runtimeFileName = "regression-runtime.mjs"
    static let configFileName = "playwright.config.mjs"
    static let localRunnerFileName = "run-local.mjs"
    static let readmeFileName = "README.md"
    static let testImageFileName = "qa-test-image.png"

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let binaryExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]

    /// Builds the complete standalone Playwright export bundle for `draft`.
    /// Set `requireVerified: false` for live UI code previews before pre-export verification completes.
    static func generate(
        from draft: QARegressionDraft,
        requireVerified: Bool = true
    ) throws -> QARegressionExportBundle {
        if requireVerified && !draft.canExport {
            throw QARegressionExportError.blocked(draft.exportBlockingReasons)
        }

        let rawSlug = draft.testSlug.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackSlug = draft.finding.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? draft.finding.id
            : draft.finding.title
        let slug = QAStore.safeID(rawSlug.isEmpty ? fallbackSlug : rawSlug)
        let specFileName = "\(slug).spec.mjs"

        let cleanTargetURL = QASecretGuard.scrubURL(draft.targetURL).url
        let requiredEnvVars = collectRequiredEnvVars(from: draft)
        let hasFileUpload = draft.steps.contains { $0.valueKind == .fileUpload }

        var referenceFileName = "reference.png"
        var referenceImageData: Data?
        if case .visual(let visual) = draft.expectation {
            referenceFileName = safeReferenceFileName(for: visual)
            if let rawPNG = visual.referenceImagePNG, !rawPNG.isEmpty {
                if let normalized = QAVisualDiff.normalizePNG(rawPNG) {
                    referenceImageData = normalized
                } else if hasPNGSignature(rawPNG) {
                    referenceImageData = rawPNG
                } else if requireVerified {
                    throw QARegressionExportError.invalidReferenceImage
                }
            } else if requireVerified {
                throw QARegressionExportError.invalidReferenceImage
            }
        }

        let localRunCommand: String
        let ciRunCommand: String
        if draft.requiresProductionApproval {
            localRunCommand = "node \(localRunnerFileName)"
            ciRunCommand = "CI=true QA_TARGET_ENV=production QA_CI_APPROVAL_JSON=\"$QA_CI_APPROVAL_JSON\" QA_AUTHORIZED_APPROVERS=\"$QA_AUTHORIZED_APPROVERS\" npx playwright test --config=\(configFileName)"
        } else {
            localRunCommand = "npx playwright test --config=\(configFileName)"
            ciRunCommand = "CI=true npx playwright test --config=\(configFileName)"
        }

        let specSource = renderSpec(
            draft: draft,
            cleanTargetURL: cleanTargetURL,
            referenceFileName: referenceFileName,
            hasFileUpload: hasFileUpload
        )
        let runtimeSource = renderRuntime()
        let configSource = renderConfig()
        let localRunnerSource = renderLocalRunner(
            draft: draft,
            cleanTargetURL: cleanTargetURL
        )
        let readmeSource = renderReadme(
            draft: draft,
            specFileName: specFileName,
            cleanTargetURL: cleanTargetURL,
            referenceFileName: referenceFileName,
            requiredEnvVars: requiredEnvVars,
            localRunCommand: localRunCommand,
            ciRunCommand: ciRunCommand
        )

        var files: [QARegressionExportFile] = [
            QARegressionExportFile(relativePath: specFileName, data: Data(specSource.utf8)),
            QARegressionExportFile(relativePath: runtimeFileName, data: Data(runtimeSource.utf8)),
            QARegressionExportFile(relativePath: configFileName, data: Data(configSource.utf8)),
            QARegressionExportFile(relativePath: localRunnerFileName, data: Data(localRunnerSource.utf8))
        ]
        if let referenceImageData {
            files.append(QARegressionExportFile(relativePath: referenceFileName, data: referenceImageData))
        }
        if hasFileUpload, let uploadPNG = QATestImage.pngData() {
            files.append(QARegressionExportFile(relativePath: testImageFileName, data: uploadPNG))
        }
        files.append(QARegressionExportFile(relativePath: readmeFileName, data: Data(readmeSource.utf8)))

        if requireVerified {
            try scanForLeakedSecrets(in: files)
        }

        return QARegressionExportBundle(
            specFileName: specFileName,
            files: files,
            requiredEnvVars: requiredEnvVars,
            localRunCommand: localRunCommand,
            ciRunCommand: ciRunCommand
        )
    }

    /// Writes every file of `bundle` atomically inside `directory` and returns the written `.spec.mjs` URL.
    @discardableResult
    static func write(
        _ bundle: QARegressionExportBundle,
        to directory: URL,
        allowedRoot: URL? = nil
    ) throws -> URL {
        try scanForLeakedSecrets(in: bundle.files)

        guard directory.isFileURL else {
            throw QARegressionExportError.invalidDestination("Destination must be a file URL.")
        }
        if let allowedRoot {
            guard ProjectPaths.containsStrictly(directory, root: allowedRoot) else {
                throw QARegressionExportError.invalidDestination(
                    "Destination \"\(directory.path)\" must be strictly inside \"\(allowedRoot.path)\"."
                )
            }
        }

        try validateRelativePath(bundle.specFileName)
        for file in bundle.files {
            try validateRelativePath(file.relativePath)
        }

        let canonicalDirectory = ProjectPaths.canonical(directory)
        var destinations: [(file: QARegressionExportFile, url: URL)] = []
        destinations.reserveCapacity(bundle.files.count)
        for file in bundle.files {
            let destination = canonicalDirectory.appendingPathComponent(file.relativePath)
            guard ProjectPaths.containsStrictly(destination, root: canonicalDirectory) else {
                throw QARegressionExportError.invalidDestination(
                    "File path \"\(file.relativePath)\" escapes the export directory."
                )
            }
            destinations.append((file, destination))
        }

        let specURL = canonicalDirectory.appendingPathComponent(bundle.specFileName)
        guard ProjectPaths.containsStrictly(specURL, root: canonicalDirectory) else {
            throw QARegressionExportError.invalidDestination(
                "Spec file name \"\(bundle.specFileName)\" escapes the export directory."
            )
        }

        do {
            try FileManager.default.createDirectory(at: canonicalDirectory, withIntermediateDirectories: true)
            for item in destinations {
                let parent = item.url.deletingLastPathComponent()
                if parent.path != canonicalDirectory.path {
                    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                try AtomicFile.write(item.file.data, to: item.url)
            }
        } catch let error as QARegressionExportError {
            throw error
        } catch {
            throw QARegressionExportError.writeFailed(error.localizedDescription)
        }

        return specURL
    }

    // MARK: - Validation & Helpers

    private static func scanForLeakedSecrets(in files: [QARegressionExportFile]) throws {
        var findings: [String] = []
        var seen = Set<String>()
        for file in files {
            let ext = URL(fileURLWithPath: file.relativePath).pathExtension.lowercased()
            if binaryExtensions.contains(ext) { continue }
            guard let text = file.text else { continue }
            for label in QASecretGuard.detectLeakedSecrets(in: text) {
                let entry = "\(file.relativePath): \(label)"
                if seen.insert(entry).inserted {
                    findings.append(entry)
                }
            }
        }
        if !findings.isEmpty {
            throw QARegressionExportError.secretLeak(findings)
        }
    }

    private static func validateRelativePath(_ relativePath: String) throws {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QARegressionExportError.invalidDestination("Export file path cannot be empty.")
        }
        guard !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~"), !trimmed.contains("\\"), !trimmed.contains("\0") else {
            throw QARegressionExportError.invalidDestination("Unsafe export file path \"\(relativePath)\".")
        }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        for component in components {
            if component.isEmpty || component == "." || component == ".." {
                throw QARegressionExportError.invalidDestination("Path traversal or empty segment in \"\(relativePath)\".")
            }
        }
    }

    private static func collectRequiredEnvVars(from draft: QARegressionDraft) -> [String] {
        var vars: [String] = []
        var seen = Set<String>()
        for step in draft.steps where step.kind == .fill && step.valueKind == .envVar {
            let name = (step.envVarName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, seen.insert(name).inserted {
                vars.append(name)
            }
        }
        return vars
    }

    private static func safeReferenceFileName(for visual: QAVisualExpectation) -> String {
        let trimmed = visual.referenceFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains(".."),
              trimmed.lowercased().hasSuffix(".png") else {
            return "reference.png"
        }
        return trimmed
    }

    private static func hasPNGSignature(_ data: Data) -> Bool {
        guard data.count >= 33 else { return false }
        return Array(data.prefix(pngSignature.count)) == pngSignature
    }

    private static func setupMaintainerLabel(for setup: QAExternalSetup) -> String {
        let trimmed = setup.maintainer.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? QAExternalSetup.defaultMaintainer : trimmed
    }

    private static func setupMaintainerComment(for setup: QAExternalSetup) -> String {
        let label = setupMaintainerLabel(for: setup)
        if label.caseInsensitiveCompare(QAExternalSetup.defaultMaintainer) == .orderedSame {
            return "Maintained by: project team"
        }
        return "Maintained by: \(oneLine(label))"
    }

    private static func oneLine(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func jsString(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes]),
              let json = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return String(json.dropFirst().dropLast())
    }

    private static func jsNumber(_ value: Double) -> String {
        if value.isFinite && value == floor(value) && abs(value) < 1e12 {
            return String(Int(value))
        }
        return String(value)
    }

    private static func defaultPort(for url: URL) -> Int? {
        switch url.scheme?.lowercased() {
        case "http": return 80
        case "https": return 443
        default: return nil
        }
    }

    private static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let lScheme = lhs.scheme?.lowercased(),
              let rScheme = rhs.scheme?.lowercased(),
              let lHost = lhs.host?.lowercased(),
              let rHost = rhs.host?.lowercased() else {
            return false
        }
        let lPort = lhs.port ?? defaultPort(for: lhs)
        let rPort = rhs.port ?? defaultPort(for: rhs)
        return lScheme == rScheme && lHost == rHost && lPort == rPort
    }

    /// Preserves a relative path when `rawURL` shares the origin of `targetURL`, so overriding `QA_BASE_URL`
    /// cleanly targets either the buggy or fixed revision.
    private static func navigationArgument(for rawURL: String, targetURL: String) -> String {
        let scrubbed = QASecretGuard.scrubURL(rawURL).url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !scrubbed.isEmpty else { return "" }

        let normalizedBase = QARegressionApproval.normalizeTarget(targetURL)
        let normalizedStep = QARegressionApproval.normalizeTarget(scrubbed)
        if !normalizedBase.isEmpty && normalizedStep == normalizedBase {
            return ""
        }

        guard let stepURL = URL(string: scrubbed) else {
            return scrubbed
        }
        guard stepURL.scheme != nil && stepURL.host != nil else {
            return scrubbed
        }
        guard let baseURL = URL(string: targetURL), sameOrigin(stepURL, baseURL) else {
            return scrubbed
        }

        var components = URLComponents(url: stepURL, resolvingAgainstBaseURL: false)
        components?.scheme = nil
        components?.host = nil
        components?.port = nil
        components?.user = nil
        components?.password = nil
        let relative = components?.string ?? "/"
        if relative.isEmpty { return "/" }
        return relative.hasPrefix("/") || relative.hasPrefix("?") || relative.hasPrefix("#")
            ? relative
            : "/\(relative)"
    }

    // MARK: - Spec Generation

    private static func renderSpec(
        draft: QARegressionDraft,
        cleanTargetURL: String,
        referenceFileName: String,
        hasFileUpload: Bool
    ) -> String {
        var lines: [String] = []
        let finding = draft.finding
        let rendering = draft.effectiveRendering

        lines.append("// MarkView QA Regression Test")
        lines.append("// Finding: \(oneLine(finding.id)) — \(oneLine(finding.title)) (\(finding.kind.rawValue), severity: \(finding.severity.rawValue))")
        lines.append("// Scenario: \(oneLine(draft.scenarioTitle)) (\(oneLine(draft.scenarioID)))")
        if let branchID = draft.branchID, !branchID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("// Branch: \(oneLine(branchID))")
        }
        lines.append("// QA Run: \(oneLine(draft.runID))")
        if let bugID = draft.linkedBugID, !bugID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let bugPath = draft.linkedBugPath, !bugPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("// Linked Bug: \(oneLine(bugID)) (\(oneLine(bugPath)))")
            } else {
                lines.append("// Linked Bug: \(oneLine(bugID))")
            }
        }
        lines.append("// Target Environment: \(oneLine(draft.targetName)) (\(draft.targetKind.rawValue))")
        if draft.setup.required {
            lines.append("// Required Setup: \(setupMaintainerComment(for: draft.setup))")
        }
        lines.append("")

        lines.append("import { test, expect } from '@playwright/test';")
        if hasFileUpload {
            lines.append("import { fileURLToPath } from 'node:url';")
        }
        lines.append("import { assertProductionApproval, computeChangesHash, expectVisualRegionMatch, requiredEnv, runRequiredSetup } from './\(runtimeFileName)';")
        lines.append("")

        lines.append("test.use({")
        lines.append("  viewport: { width: \(rendering.viewportWidth), height: \(rendering.viewportHeight) },")
        lines.append("  deviceScaleFactor: \(jsNumber(rendering.deviceScaleFactor)),")
        lines.append("  colorScheme: \(jsString(rendering.colorScheme)),")
        lines.append("  reducedMotion: \(jsString(rendering.reducedMotion)),")
        lines.append("  locale: \(jsString(rendering.locale)),")
        lines.append("  timezoneId: \(jsString(rendering.timezoneId)),")
        lines.append("});")
        lines.append("")

        let testTitle = finding.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Regression: \(finding.id)"
            : "\(finding.id): \(oneLine(finding.title))"
        lines.append("test(\(jsString(testTitle)), async ({ page }, testInfo) => {")

        lines.append("  testInfo.annotations.push(")
        var annotations: [String] = [
            "    { type: 'qa-finding', description: \(jsString(finding.id)) }",
            "    { type: 'qa-run', description: \(jsString(draft.runID)) }",
            "    { type: 'qa-scenario', description: \(jsString(draft.scenarioID)) }"
        ]
        if let branchID = draft.branchID, !branchID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            annotations.append("    { type: 'qa-branch', description: \(jsString(branchID)) }")
        }
        if let bugID = draft.linkedBugID, !bugID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            annotations.append("    { type: 'bug', description: \(jsString(bugID)) }")
        }
        if let bugPath = draft.linkedBugPath, !bugPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            annotations.append("    { type: 'bug-path', description: \(jsString(bugPath)) }")
        }
        lines.append(annotations.joined(separator: ",\n"))
        lines.append("  );")
        lines.append("")

        lines.append("  const baseURL = process.env.QA_BASE_URL || \(jsString(cleanTargetURL));")
        lines.append("  const targetKind = (process.env.QA_TARGET_ENV || \(jsString(draft.targetKind.rawValue))).toLowerCase();")
        let changes = draft.canonicalProductionChanges
        if changes.isEmpty {
            lines.append("  const intendedChanges = [];")
        } else {
            lines.append("  const intendedChanges = [")
            for change in changes {
                lines.append("    \(jsString(change)),")
            }
            lines.append("  ];")
        }
        lines.append("  const intendedChangesHash = computeChangesHash(baseURL, intendedChanges);")
        lines.append("  testInfo.annotations.push({ type: 'qa-changes-hash', description: intendedChangesHash });")
        lines.append("")

        if draft.setup.required {
            let maintainer = setupMaintainerLabel(for: draft.setup)
            let command = draft.setup.command.trimmingCharacters(in: .whitespacesAndNewlines)
            let workdir = draft.setup.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveWorkdir = workdir.isEmpty ? "." : workdir

            lines.append("  await test.step(\(jsString("Required setup (\(setupMaintainerComment(for: draft.setup)))")), async () => {")
            if draft.setup.changesProductionData {
                lines.append("    assertProductionApproval({ target: baseURL, targetKind, intendedChanges, phase: 'setup' });")
            }
            lines.append("    runRequiredSetup({")
            lines.append("      command: \(jsString(command)),")
            lines.append("      workingDirectory: \(jsString(effectiveWorkdir)),")
            lines.append("      maintainer: \(jsString(maintainer)),")
            lines.append("      baseURL,")
            lines.append("    });")
            lines.append("  });")
            lines.append("")
        }

        if !draft.faults.isEmpty {
            lines.append("  await test.step('Configure recorded network conditions', async () => {")
            for fault in draft.faults {
                lines.append("    await page.route((url) => url.href.includes(\(jsString(fault.urlPattern))), async (route) => {")
                if let method = fault.method?.trimmingCharacters(in: .whitespacesAndNewlines), !method.isEmpty {
                    lines.append("      if (route.request().method().toUpperCase() !== \(jsString(method.uppercased()))) {")
                    lines.append("        await route.fallback();")
                    lines.append("        return;")
                    lines.append("      }")
                }
                switch fault.mode {
                case .fail:
                    lines.append("      await route.abort('failed');")
                case .delay:
                    let delayMs = max(0, fault.milliseconds ?? 0)
                    lines.append("      await new Promise((resolve) => setTimeout(resolve, \(delayMs)));")
                    lines.append("      await route.continue();")
                case .status:
                    let status = fault.status ?? 500
                    lines.append("      await route.fulfill({ status: \(status), body: '' });")
                }
                lines.append("    });")
            }
            lines.append("  });")
            lines.append("")
        }

        var emittedBrowserApproval = false
        for (index, step) in draft.steps.enumerated() {
            let label = "Step \(index + 1): \(oneLine(step.actionSummary))"
            lines.append("  await test.step(\(jsString(label)), async () => {")
            if step.changesData != .no && !emittedBrowserApproval {
                emittedBrowserApproval = true
                lines.append("    assertProductionApproval({ target: baseURL, targetKind, intendedChanges, phase: 'browser-write' });")
            }
            lines.append(contentsOf: renderStepBody(step, targetURL: cleanTargetURL))
            lines.append("  });")
            lines.append("")
        }

        let expectationLabel = "Expected result: \(oneLine(draft.expectation.summary))"
        lines.append("  await test.step(\(jsString(expectationLabel)), async () => {")
        lines.append(contentsOf: renderExpectationBody(
            draft.expectation,
            targetURL: cleanTargetURL,
            referenceFileName: referenceFileName
        ))
        lines.append("  });")
        lines.append("});")
        lines.append("")

        return lines.joined(separator: "\n")
    }

    private static func renderStepBody(_ step: QARecordedStep, targetURL: String) -> [String] {
        switch step.kind {
        case .navigate:
            let navArg = navigationArgument(for: step.value, targetURL: targetURL)
            if navArg.isEmpty {
                return ["    await page.goto(new URL('', baseURL).toString());"]
            }
            return ["    await page.goto(new URL(\(jsString(navArg)), baseURL).toString());"]

        case .click:
            guard let locator = step.locator, !locator.isEmpty else {
                return ["    // TODO: Supply target locator for click step before replay."]
            }
            let expr = locator.playwrightExpression()
            if step.valueKind == .fileUpload {
                return ["    await \(expr).setInputFiles(fileURLToPath(new URL(\(jsString("./\(testImageFileName)")), import.meta.url)));"]
            }
            return ["    await \(expr).click();"]

        case .fill:
            guard let locator = step.locator, !locator.isEmpty else {
                return ["    // TODO: Supply target locator for fill step before replay."]
            }
            let expr = locator.playwrightExpression()
            switch step.valueKind {
            case .envVar:
                let envName = (step.envVarName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let safeName = envName.isEmpty ? "QA_SECRET" : envName
                return ["    await \(expr).fill(requiredEnv(\(jsString(safeName))));"]
            case .fileUpload:
                return ["    await \(expr).setInputFiles(fileURLToPath(new URL(\(jsString("./\(testImageFileName)")), import.meta.url)));"]
            case .plain:
                return ["    await \(expr).fill(\(jsString(step.value)));"]
            }

        case .select:
            guard let locator = step.locator, !locator.isEmpty else {
                return ["    // TODO: Supply target locator for select step before replay."]
            }
            return ["    await \(locator.playwrightExpression()).selectOption(\(jsString(step.value)));"]

        case .key:
            return ["    await page.keyboard.press(\(jsString(step.value)));"]

        case .scroll:
            let sign = step.direction.lowercased() == "up" ? "-" : ""
            return [
                "    await page.evaluate(() => {",
                "      window.scrollBy(0, \(sign)Math.round(window.innerHeight * 0.8));",
                "    });"
            ]

        case .wait:
            return ["    await page.waitForTimeout(\(max(0, step.amount)));"]

        case .inspect, .http:
            return ["    // Non-browser action (\(step.kind.rawValue)) skipped in Playwright replay."]
        }
    }

    private static func renderExpectationBody(
        _ expectation: QARegressionExpectation,
        targetURL: String,
        referenceFileName: String
    ) -> [String] {
        switch expectation {
        case .none:
            return [
                "    // Define a behavioral assertion or approve a regional visual reference before exporting.",
                "    throw new Error('No measurable expectation has been configured for this regression test.');"
            ]

        case .behavioral(let assertion):
            if assertion.kind == .pageHasURL {
                let raw = assertion.expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty {
                    let scrubbed = QASecretGuard.scrubURL(raw).url
                    if let expectedURL = URL(string: scrubbed),
                       let baseURL = URL(string: targetURL),
                       expectedURL.scheme != nil,
                       expectedURL.host != nil,
                       sameOrigin(expectedURL, baseURL) {
                        let navArg = navigationArgument(for: scrubbed, targetURL: targetURL)
                        return ["    await expect(page).toHaveURL(new URL(\(jsString(navArg)), baseURL).toString());"]
                    }
                    if scrubbed.hasPrefix("/") {
                        return ["    await expect(page).toHaveURL(new URL(\(jsString(scrubbed)), baseURL).toString());"]
                    }
                }
            }
            if assertion.kind.needsLocator && assertion.locator.isEmpty {
                return ["    // TODO: Supply target locator for expected assertion before replay."]
            }
            return ["    \(assertion.playwrightStatement())"]

        case .visual(let visual):
            let rendering = visual.rendering
            let tolerance = visual.tolerance
            let regionLine: String
            switch visual.region {
            case .element(let locator):
                let expr = locator.isEmpty ? "page.locator('body')" : locator.playwrightExpression()
                regionLine = "      region: { kind: 'element', locator: \(expr) },"
            case .clip(let x, let y, let width, let height):
                regionLine = "      region: { kind: 'clip', clip: { x: \(x), y: \(y), width: \(width), height: \(height) } },"
            }
            let maxDiffPixelsValue = tolerance.maxDiffPixels.map(String.init) ?? "null"
            return [
                "    await expectVisualRegionMatch(page, testInfo, {",
                "      referencePath: new URL(\(jsString("./\(referenceFileName)")), import.meta.url),",
                regionLine,
                "      rendering: {",
                "        viewport: { width: \(rendering.viewportWidth), height: \(rendering.viewportHeight) },",
                "        deviceScaleFactor: \(jsNumber(rendering.deviceScaleFactor)),",
                "        colorScheme: \(jsString(rendering.colorScheme)),",
                "        reducedMotion: \(jsString(rendering.reducedMotion)),",
                "        animations: \(jsString(rendering.animations)),",
                "        locale: \(jsString(rendering.locale)),",
                "        timezoneId: \(jsString(rendering.timezoneId)),",
                "      },",
                "      tolerance: {",
                "        maxDiffPixelRatio: \(jsNumber(tolerance.maxDiffPixelRatio)),",
                "        maxDiffPixels: \(maxDiffPixelsValue),",
                "        threshold: \(jsNumber(tolerance.threshold)),",
                "      },",
                "    });"
            ]
        }
    }

    // MARK: - Standalone Runtime (regression-runtime.mjs)

    private static func renderRuntime() -> String {
        #"""
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import zlib from 'node:zlib';

const validatedApprovals = new Map();

export function requiredEnv(name) {
  const value = process.env[name];
  if (typeof value !== 'string' || value.length === 0) {
    throw new Error(
      `[QA_MISSING_ENV] Required environment variable "${name}" is not set. Supply it via your shell or CI secrets before running this test.`
    );
  }
  return value;
}

export function normalizeTarget(raw) {
  const trimmed = String(raw || '').trim();
  if (!trimmed) return '';
  try {
    const parsed = new URL(trimmed);
    if (!parsed.hostname) return trimmed.toLowerCase();
    parsed.username = '';
    parsed.password = '';
    parsed.hash = '';
    let text = parsed.toString();
    while (text.endsWith('/') && text.length > 1) {
      text = text.slice(0, -1);
    }
    return text;
  } catch {
    return trimmed.toLowerCase();
  }
}

export function computeChangesHash(target, intendedChanges) {
  const normalizedTarget = normalizeTarget(target);
  const cleanedChanges = Array.isArray(intendedChanges)
    ? intendedChanges.map((entry) => String(entry).trim())
    : [];
  const payload = [normalizedTarget, ...cleanedChanges].join('\n');
  return crypto.createHash('sha256').update(payload, 'utf8').digest('hex');
}

function readApprovalPayload(isCI) {
  const sources = isCI
    ? [
        { type: 'file', env: 'QA_CI_APPROVAL_FILE' },
        { type: 'json', env: 'QA_CI_APPROVAL_JSON' },
        { type: 'file', env: 'QA_APPROVAL_FILE' },
        { type: 'json', env: 'QA_APPROVAL_JSON' },
      ]
    : [
        { type: 'file', env: 'QA_APPROVAL_FILE' },
        { type: 'json', env: 'QA_APPROVAL_JSON' },
        { type: 'file', env: 'QA_LOCAL_APPROVAL_FILE' },
        { type: 'json', env: 'QA_LOCAL_APPROVAL_JSON' },
      ];

  for (const source of sources) {
    const raw = process.env[source.env];
    if (typeof raw !== 'string' || raw.trim().length === 0) continue;
    if (source.type === 'file') {
      const filePath = raw.trim();
      let content;
      try {
        content = fs.readFileSync(filePath, 'utf8');
      } catch (error) {
        return { error: `Could not read approval file from ${source.env} ("${filePath}"): ${error.message}` };
      }
      try {
        const parsed = JSON.parse(content);
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
          return { error: `Approval file from ${source.env} must contain a JSON object.` };
        }
        return { approval: parsed };
      } catch (error) {
        return { error: `Approval file from ${source.env} contains invalid JSON: ${error.message}` };
      }
    } else {
      try {
        const parsed = JSON.parse(raw);
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
          return { error: `Approval payload in ${source.env} must be a JSON object.` };
        }
        return { approval: parsed };
      } catch (error) {
        return { error: `Approval payload in ${source.env} contains invalid JSON: ${error.message}` };
      }
    }
  }
  return { error: 'No per-run production approval was supplied.' };
}

function sameStringArray(actual, expected) {
  if (!Array.isArray(actual) || actual.length !== expected.length) return false;
  for (let i = 0; i < expected.length; i += 1) {
    if (String(actual[i]).trim() !== expected[i]) return false;
  }
  return true;
}

export function assertProductionApproval({ target, targetKind, intendedChanges, phase = 'production-write' }) {
  if (String(targetKind || '').toLowerCase() !== 'production') {
    return null;
  }
  if (!Array.isArray(intendedChanges) || intendedChanges.length === 0) {
    return null;
  }

  const normalizedTarget = normalizeTarget(target);
  const cleanedChanges = intendedChanges.map((entry) => String(entry).trim());
  const expectedHash = computeChangesHash(normalizedTarget, cleanedChanges);

  const isCI =
    process.env.CI === 'true' ||
    process.env.GITHUB_ACTIONS === 'true' ||
    String(process.env.QA_APPROVAL_MODE || '').toLowerCase() === 'ci';
  const expectedMode = isCI ? 'ci' : 'local';

  const currentRunId = isCI
    ? String(
        process.env.QA_CI_RUN_ID ||
          (process.env.GITHUB_RUN_ID
            ? [process.env.GITHUB_RUN_ID, process.env.GITHUB_RUN_ATTEMPT || '1', process.env.GITHUB_JOB || 'job'].join('-')
            : '')
      ).trim()
    : String(process.env.QA_RUN_ID || '').trim();

  const block = (reason) => {
    throw new Error(
      `[QA_PRODUCTION_APPROVAL_BLOCKED] Stopped before ${phase} on production target "${normalizedTarget}": ${reason}`
    );
  };

  if (!currentRunId) {
    if (isCI) {
      block('Missing current CI run ID (set QA_CI_RUN_ID or GITHUB_RUN_ID).');
    } else {
      block('Missing current local run ID (set QA_RUN_ID or invoke via "node run-local.mjs").');
    }
  }

  const cacheKey = `${expectedMode}\n${currentRunId}\n${normalizedTarget}\n${expectedHash}`;
  if (validatedApprovals.has(cacheKey)) {
    return validatedApprovals.get(cacheKey);
  }

  const loaded = readApprovalPayload(isCI);
  if (loaded.error) {
    block(loaded.error);
  }
  const approval = loaded.approval;

  if (approval.mode !== expectedMode) {
    block(`Approval mode "${approval.mode || 'missing'}" does not match required mode "${expectedMode}".`);
  }
  if (approval.confirmed !== true) {
    block('Production changes were not explicitly confirmed (confirmed must be true).');
  }

  const approvalRunId =
    typeof approval.runId === 'string'
      ? approval.runId.trim()
      : typeof approval.runID === 'string'
        ? approval.runID.trim()
        : '';
  if (!approvalRunId || approvalRunId !== currentRunId) {
    block(`Approval belongs to run "${approvalRunId || 'none'}", not current run "${currentRunId}".`);
  }

  const approvalTarget = typeof approval.target === 'string' ? normalizeTarget(approval.target) : '';
  if (!approvalTarget || approvalTarget !== normalizedTarget) {
    block(`Approval targets "${approvalTarget || 'none'}", not "${normalizedTarget}".`);
  }

  if (!sameStringArray(approval.intendedChanges, cleanedChanges) || approval.changesHash !== expectedHash) {
    block('Approval intended changes or changesHash do not match this run\'s intended production changes.');
  }

  if (isCI) {
    const approver = typeof approval.approver === 'string' ? approval.approver.trim() : '';
    if (!approver) {
      block('CI production approval requires a non-empty approver identity.');
    }
    const authorized = String(process.env.QA_AUTHORIZED_APPROVERS || '')
      .split(',')
      .map((entry) => entry.trim().toLowerCase())
      .filter((entry) => entry.length > 0);
    if (authorized.length === 0) {
      block('QA_AUTHORIZED_APPROVERS must list at least one authorized CI approver.');
    }
    if (!authorized.includes(approver.toLowerCase())) {
      block(`Approver "${approver}" is not authorized in QA_AUTHORIZED_APPROVERS.`);
    }

    const hmacKey = process.env.QA_APPROVAL_HMAC_KEY;
    if (typeof hmacKey === 'string' && hmacKey.length > 0) {
      const providedSignature = typeof approval.signature === 'string' ? approval.signature.trim().toLowerCase() : '';
      if (!providedSignature) {
        block('CI production approval signature is required when QA_APPROVAL_HMAC_KEY is set.');
      }
      const sigPayload = `${approval.mode}\n${approvalRunId}\n${approvalTarget}\n${approval.changesHash}\n${approval.approver}\n${approval.approvedAt || ''}`;
      const expectedSignature = crypto
        .createHmac('sha256', hmacKey)
        .update(sigPayload, 'utf8')
        .digest('hex')
        .toLowerCase();
      const providedBuf = Buffer.from(providedSignature, 'utf8');
      const expectedBuf = Buffer.from(expectedSignature, 'utf8');
      if (providedBuf.length !== expectedBuf.length || !crypto.timingSafeEqual(providedBuf, expectedBuf)) {
        block('CI production approval HMAC signature is invalid.');
      }
    }
  }

  validatedApprovals.set(cacheKey, approval);
  return approval;
}

export function runRequiredSetup({ command, workingDirectory = '.', maintainer = 'Project team', baseURL = '' }) {
  const trimmedCommand = String(command || '').trim();
  const owner = String(maintainer || 'Project team').trim() || 'Project team';
  if (!trimmedCommand) {
    throw new Error(
      `[QA_SETUP_FAILED] Required setup command is empty; stopped before the first recorded browser action. Maintained by: ${owner}.`
    );
  }

  const cwd =
    workingDirectory && workingDirectory !== '.'
      ? path.resolve(process.cwd(), workingDirectory)
      : process.cwd();

  const env = { ...process.env };
  if (baseURL) {
    env.QA_BASE_URL = baseURL;
  }

  const result = spawnSync('/bin/sh', ['-lc', trimmedCommand], {
    cwd,
    stdio: ['ignore', 'pipe', 'pipe'],
    encoding: 'utf8',
    env,
    timeout: 120_000,
  });

  if (result.error) {
    const detail = result.error.code === 'ETIMEDOUT' ? 'timed out after 120s' : result.error.message;
    throw new Error(
      `[QA_SETUP_FAILED] Required setup command failed before the first recorded browser action (${detail}). Maintained by: ${owner}.`
    );
  }

  if (result.status !== 0) {
    const combined = [result.stderr, result.stdout]
      .filter((part) => typeof part === 'string' && part.trim().length > 0)
      .join('\n')
      .trim();
    const excerpt = combined.length > 800 ? `${combined.slice(0, 800)}...` : combined;
    const statusLabel = result.status !== null ? `exit code ${result.status}` : `signal ${result.signal || 'unknown'}`;
    const outputSuffix = excerpt ? ` Output: ${excerpt}` : '';
    throw new Error(
      `[QA_SETUP_FAILED] Required setup command failed (${statusLabel}) before the first recorded browser action. Maintained by: ${owner}.${outputSuffix}`
    );
  }

  return {
    status: result.status,
    stdout: result.stdout || '',
    stderr: result.stderr || '',
  };
}

function paethPredictor(a, b, c) {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

export function decodePNG(input) {
  const buf = Buffer.isBuffer(input) ? input : Buffer.from(input);
  const signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  if (buf.length < 8) {
    throw new Error('Invalid PNG: file is shorter than the 8-byte PNG signature.');
  }
  for (let i = 0; i < signature.length; i += 1) {
    if (buf[i] !== signature[i]) {
      throw new Error('Invalid PNG: bad file signature.');
    }
  }

  let offset = 8;
  let width = 0;
  let height = 0;
  let bitDepth = 0;
  let colorType = -1;
  let compression = 0;
  let filterMethod = 0;
  let interlace = 0;
  let ihdrSeen = false;
  let palette = null;
  let trns = null;
  const idatChunks = [];

  while (offset + 12 <= buf.length) {
    const length = buf.readUInt32BE(offset);
    const type = buf.toString('ascii', offset + 4, offset + 8);
    const dataStart = offset + 8;
    const dataEnd = dataStart + length;
    if (dataEnd + 4 > buf.length) {
      throw new Error(`Invalid PNG: truncated ${type} chunk.`);
    }
    const chunkData = buf.subarray(dataStart, dataEnd);
    offset = dataEnd + 4;

    if (type === 'IHDR') {
      if (length < 13) throw new Error('Invalid PNG: IHDR chunk is too short.');
      width = chunkData.readUInt32BE(0);
      height = chunkData.readUInt32BE(4);
      bitDepth = chunkData[8];
      colorType = chunkData[9];
      compression = chunkData[10];
      filterMethod = chunkData[11];
      interlace = chunkData[12];
      ihdrSeen = true;
    } else if (type === 'PLTE') {
      palette = chunkData;
    } else if (type === 'tRNS') {
      trns = chunkData;
    } else if (type === 'IDAT') {
      idatChunks.push(chunkData);
    } else if (type === 'IEND') {
      break;
    }
  }

  if (!ihdrSeen || width === 0 || height === 0) {
    throw new Error('Invalid PNG: missing or empty IHDR.');
  }
  if (bitDepth !== 8) {
    throw new Error(`Unsupported PNG bit depth: ${bitDepth} (expected 8-bit PNG).`);
  }
  if (compression !== 0 || filterMethod !== 0 || interlace !== 0) {
    throw new Error('Unsupported PNG encoding (only standard non-interlaced PNGs are supported).');
  }

  let bpp;
  switch (colorType) {
    case 0:
      bpp = 1;
      break;
    case 2:
      bpp = 3;
      break;
    case 3:
      if (!palette) throw new Error('Invalid indexed PNG: missing PLTE chunk.');
      bpp = 1;
      break;
    case 4:
      bpp = 2;
      break;
    case 6:
      bpp = 4;
      break;
    default:
      throw new Error(`Unsupported PNG color type: ${colorType}.`);
  }

  if (idatChunks.length === 0) {
    throw new Error('Invalid PNG: missing IDAT image data.');
  }

  const inflated = zlib.inflateSync(Buffer.concat(idatChunks));
  const stride = width * bpp;
  const expectedLength = height * (1 + stride);
  if (inflated.length < expectedLength) {
    throw new Error(`Invalid PNG: decompressed data is shorter than expected (${inflated.length} < ${expectedLength}).`);
  }

  const rgba = new Uint8Array(width * height * 4);
  let prev = new Uint8Array(stride);

  for (let y = 0; y < height; y += 1) {
    const rowOffset = y * (1 + stride);
    const filterType = inflated[rowOffset];
    const curr = new Uint8Array(stride);

    for (let x = 0; x < stride; x += 1) {
      const rawByte = inflated[rowOffset + 1 + x];
      const left = x >= bpp ? curr[x - bpp] : 0;
      const up = y > 0 ? prev[x] : 0;
      const upLeft = x >= bpp && y > 0 ? prev[x - bpp] : 0;
      let recon;
      switch (filterType) {
        case 0:
          recon = rawByte;
          break;
        case 1:
          recon = (rawByte + left) & 0xff;
          break;
        case 2:
          recon = (rawByte + up) & 0xff;
          break;
        case 3:
          recon = (rawByte + ((left + up) >> 1)) & 0xff;
          break;
        case 4:
          recon = (rawByte + paethPredictor(left, up, upLeft)) & 0xff;
          break;
        default:
          throw new Error(`Unsupported PNG filter type: ${filterType}.`);
      }
      curr[x] = recon;
    }

    const outRow = y * width * 4;
    if (colorType === 6) {
      rgba.set(curr, outRow);
    } else if (colorType === 2) {
      const trnsR = trns && trns.length >= 6 ? trns.readUInt16BE(0) : -1;
      const trnsG = trns && trns.length >= 6 ? trns.readUInt16BE(2) : -1;
      const trnsB = trns && trns.length >= 6 ? trns.readUInt16BE(4) : -1;
      for (let x = 0; x < width; x += 1) {
        const s = x * 3;
        const d = outRow + x * 4;
        const r = curr[s];
        const g = curr[s + 1];
        const b = curr[s + 2];
        rgba[d] = r;
        rgba[d + 1] = g;
        rgba[d + 2] = b;
        rgba[d + 3] = r === trnsR && g === trnsG && b === trnsB ? 0 : 255;
      }
    } else if (colorType === 0) {
      const trnsGray = trns && trns.length >= 2 ? trns.readUInt16BE(0) : -1;
      for (let x = 0; x < width; x += 1) {
        const g = curr[x];
        const d = outRow + x * 4;
        rgba[d] = g;
        rgba[d + 1] = g;
        rgba[d + 2] = g;
        rgba[d + 3] = g === trnsGray ? 0 : 255;
      }
    } else if (colorType === 4) {
      for (let x = 0; x < width; x += 1) {
        const g = curr[x * 2];
        const a = curr[x * 2 + 1];
        const d = outRow + x * 4;
        rgba[d] = g;
        rgba[d + 1] = g;
        rgba[d + 2] = g;
        rgba[d + 3] = a;
      }
    } else if (colorType === 3) {
      for (let x = 0; x < width; x += 1) {
        const idx = curr[x];
        const p = idx * 3;
        const d = outRow + x * 4;
        rgba[d] = p + 2 < palette.length ? palette[p] : 0;
        rgba[d + 1] = p + 2 < palette.length ? palette[p + 1] : 0;
        rgba[d + 2] = p + 2 < palette.length ? palette[p + 2] : 0;
        rgba[d + 3] = trns && idx < trns.length ? trns[idx] : 255;
      }
    }

    prev = curr;
  }

  return { width, height, rgba };
}

export function comparePNGs(actualBuffer, referenceBuffer, tolerance = {}) {
  const actual = decodePNG(actualBuffer);
  const reference = decodePNG(referenceBuffer);
  const maxDiffPixelRatio = typeof tolerance.maxDiffPixelRatio === 'number' ? tolerance.maxDiffPixelRatio : 0.01;
  const maxDiffPixels = typeof tolerance.maxDiffPixels === 'number' ? tolerance.maxDiffPixels : null;
  const threshold = typeof tolerance.threshold === 'number' ? tolerance.threshold : 0.2;

  if (actual.width !== reference.width || actual.height !== reference.height) {
    const totalPixels = Math.max(actual.width * actual.height, reference.width * reference.height);
    return {
      matched: false,
      dimensionMismatch: true,
      diffPixels: totalPixels,
      totalPixels,
      diffRatio: 1,
      actualWidth: actual.width,
      actualHeight: actual.height,
      referenceWidth: reference.width,
      referenceHeight: reference.height,
      reason: `Captured image dimensions (${actual.width}x${actual.height}) differ from reference image (${reference.width}x${reference.height}).`,
    };
  }

  const totalPixels = actual.width * actual.height;
  let diffPixels = 0;
  for (let i = 0; i < totalPixels; i += 1) {
    const o = i * 4;
    const delta =
      Math.max(
        Math.abs(actual.rgba[o] - reference.rgba[o]),
        Math.abs(actual.rgba[o + 1] - reference.rgba[o + 1]),
        Math.abs(actual.rgba[o + 2] - reference.rgba[o + 2]),
        Math.abs(actual.rgba[o + 3] - reference.rgba[o + 3])
      ) / 255;
    if (delta > threshold) {
      diffPixels += 1;
    }
  }

  const diffRatio = totalPixels > 0 ? diffPixels / totalPixels : 0;
  const exceededRatio = diffRatio > maxDiffPixelRatio;
  const exceededCount = maxDiffPixels !== null && diffPixels > maxDiffPixels;
  const matched = !exceededRatio && !exceededCount;
  const toleranceDesc =
    maxDiffPixels !== null
      ? `maxDiffPixelRatio=${maxDiffPixelRatio}, maxDiffPixels=${maxDiffPixels}, threshold=${threshold}`
      : `maxDiffPixelRatio=${maxDiffPixelRatio}, threshold=${threshold}`;

  const reason = matched
    ? `Visual region matched within tolerance (${diffPixels}/${totalPixels} differing pixels, ratio ${diffRatio.toFixed(4)}).`
    : `Visual region differed by ${diffPixels}/${totalPixels} pixels (ratio ${diffRatio.toFixed(4)}), exceeding allowed tolerance (${toleranceDesc}).`;

  return {
    matched,
    dimensionMismatch: false,
    diffPixels,
    totalPixels,
    diffRatio,
    actualWidth: actual.width,
    actualHeight: actual.height,
    referenceWidth: reference.width,
    referenceHeight: reference.height,
    reason,
  };
}

export async function expectVisualRegionMatch(page, testInfo, { referencePath, region, rendering = {}, tolerance = {} }) {
  await page.evaluate(async () => {
    if (document.fonts && document.fonts.ready) {
      await document.fonts.ready;
    }
  });

  const animations = rendering.animations || 'disabled';
  let actualBuffer;
  if (region && region.kind === 'element') {
    await region.locator.waitFor({ state: 'visible' });
    actualBuffer = await region.locator.screenshot({ animations });
  } else if (region && region.kind === 'clip') {
    actualBuffer = await page.screenshot({ clip: region.clip, animations });
  } else {
    throw new Error('[QA_VISUAL_MISMATCH] Invalid capture region: expected "element" or "clip".');
  }

  const resolvedRefPath = referencePath instanceof URL ? fileURLToPath(referencePath) : String(referencePath);
  const referenceBuffer = fs.readFileSync(resolvedRefPath);
  const comparison = comparePNGs(actualBuffer, referenceBuffer, tolerance);

  if (!comparison.matched) {
    if (testInfo && typeof testInfo.attach === 'function') {
      await testInfo.attach('expected.png', { body: referenceBuffer, contentType: 'image/png' });
      await testInfo.attach('actual.png', { body: actualBuffer, contentType: 'image/png' });
    }
    throw new Error(`[QA_VISUAL_MISMATCH] ${comparison.reason}`);
  }

  return comparison;
}
"""#
    }

    // MARK: - Playwright Config (playwright.config.mjs)

    private static func renderConfig() -> String {
        """
        import { defineConfig } from '@playwright/test';

        export default defineConfig({
          testDir: '.',
          testMatch: /.*\\.spec\\.mjs$/,
          retries: 0,
          reporter: [['list']],
          use: {
            browserName: 'chromium',
            headless: true,
          },
        });
        """
    }

    // MARK: - Interactive Local Runner (run-local.mjs)

    private static func renderLocalRunner(draft: QARegressionDraft, cleanTargetURL: String) -> String {
        let changes = draft.canonicalProductionChanges
        let changesLiteral: String
        if changes.isEmpty {
            changesLiteral = "[]"
        } else {
            let items = changes.map { "  \(jsString($0))," }.joined(separator: "\n")
            changesLiteral = "[\n\(items)\n]"
        }

        return """
        #!/usr/bin/env node
        import crypto from 'node:crypto';
        import { spawnSync } from 'node:child_process';
        import fs from 'node:fs';
        import os from 'node:os';
        import path from 'node:path';
        import readline from 'node:readline';
        import { fileURLToPath } from 'node:url';
        import { computeChangesHash, normalizeTarget } from './\(runtimeFileName)';

        const __dirname = path.dirname(fileURLToPath(import.meta.url));
        const configPath = path.join(__dirname, \(jsString(configFileName)));

        const defaultBaseURL = \(jsString(cleanTargetURL));
        const defaultTargetKind = \(jsString(draft.targetKind.rawValue));
        const intendedChanges = \(changesLiteral);

        const baseURL = process.env.QA_BASE_URL || defaultBaseURL;
        const targetKind = (process.env.QA_TARGET_ENV || defaultTargetKind).toLowerCase();
        const extraArgs = process.argv.slice(2);

        function runPlaywright(extraEnv) {
          const result = spawnSync(
            'npx',
            ['playwright', 'test', `--config=${configPath}`, ...extraArgs],
            {
              cwd: process.cwd(),
              stdio: 'inherit',
              env: {
                ...process.env,
                QA_BASE_URL: baseURL,
                QA_TARGET_ENV: targetKind,
                ...extraEnv,
              },
            }
          );
          if (result.error) {
            console.error(`Failed to launch Playwright: ${result.error.message}`);
            return 1;
          }
          return result.status ?? 1;
        }

        function askLine(promptText) {
          return new Promise((resolve) => {
            const rl = readline.createInterface({
              input: process.stdin,
              output: process.stdout,
            });
            rl.question(promptText, (answer) => {
              rl.close();
              resolve(answer);
            });
          });
        }

        async function main() {
          if (targetKind !== 'production' || intendedChanges.length === 0) {
            process.exit(runPlaywright({}));
          }

          const normalizedTarget = normalizeTarget(baseURL);
          const runId = `local-${Date.now()}-${crypto.randomBytes(4).toString('hex')}`;
          const changesHash = computeChangesHash(normalizedTarget, intendedChanges);
          const shortHash = changesHash.slice(0, 8);
          const requiredConfirmation = `APPROVE ${shortHash}`;

          console.log('');
          console.log('=== Production Change Approval Required ===');
          console.log(`Run ID:            ${runId}`);
          console.log(`Production Target: ${normalizedTarget}`);
          console.log(`Changes Hash:      ${changesHash}`);
          console.log('Intended Changes:');
          intendedChanges.forEach((change, index) => {
            console.log(`  ${index + 1}. ${change}`);
          });
          console.log('');

          if (!process.stdin.isTTY) {
            console.error(
              '[QA_PRODUCTION_APPROVAL_BLOCKED] Local production runs with data-changing actions require interactive terminal confirmation.'
            );
            process.exit(2);
          }

          const answer = (await askLine(`Type "${requiredConfirmation}" to approve this single run: `)).trim();
          if (answer !== requiredConfirmation) {
            console.error('Production run cancelled before executing setup or browser actions.');
            process.exit(1);
          }

          const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'qa-approval-'));
          const approvalFile = path.join(tmpDir, 'approval.json');
          const approvalRecord = {
            mode: 'local',
            runId,
            target: normalizedTarget,
            intendedChanges,
            changesHash,
            confirmed: true,
            approvedAt: new Date().toISOString(),
          };

          let exitCode = 1;
          try {
            fs.writeFileSync(approvalFile, JSON.stringify(approvalRecord, null, 2), { mode: 0o600 });
            exitCode = runPlaywright({
              QA_RUN_ID: runId,
              QA_APPROVAL_FILE: approvalFile,
            });
          } finally {
            fs.rmSync(tmpDir, { recursive: true, force: true });
          }

          process.exit(exitCode);
        }

        main().catch((error) => {
          console.error(error);
          process.exit(1);
        });
        """
    }

    // MARK: - README Generation

    private static func renderReadme(
        draft: QARegressionDraft,
        specFileName: String,
        cleanTargetURL: String,
        referenceFileName: String,
        requiredEnvVars: [String],
        localRunCommand: String,
        ciRunCommand: String
    ) -> String {
        var lines: [String] = []
        let finding = draft.finding
        let title = finding.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? finding.id
            : oneLine(finding.title)

        lines.append("# Regression Test: \(title)")
        lines.append("")
        lines.append("Standalone Playwright regression test exported from MarkView QA. Runs locally and in CI with Node.js and `@playwright/test` — no model and no MarkView session required.")
        lines.append("")

        lines.append("## Traceability")
        lines.append("")
        lines.append("- **Finding:** `\(oneLine(finding.id))` — \(title) (`\(finding.kind.rawValue)`, severity `\(finding.severity.rawValue)`)")
        lines.append("- **QA Run:** `\(oneLine(draft.runID))`")
        lines.append("- **Scenario:** \(oneLine(draft.scenarioTitle)) (`\(oneLine(draft.scenarioID))`)")
        if let branchID = draft.branchID, !branchID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("- **Branch:** `\(oneLine(branchID))`")
        }
        if let bugID = draft.linkedBugID, !bugID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let bugPath = draft.linkedBugPath, !bugPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("- **Linked Bug:** `\(oneLine(bugID))` ([`\(oneLine(bugPath))`](\(oneLine(bugPath))))")
            } else {
                lines.append("- **Linked Bug:** `\(oneLine(bugID))`")
            }
        }
        lines.append("- **Target Environment:** \(oneLine(draft.targetName)) (`\(draft.targetKind.rawValue)`) — default URL `\(cleanTargetURL)`")
        lines.append("- **Test File:** `\(specFileName)`")
        lines.append("- **Expected Result:** \(oneLine(draft.expectation.summary))")
        lines.append("")

        lines.append("## Prerequisites")
        lines.append("")
        lines.append("```bash")
        lines.append("npm install -D @playwright/test && npx playwright install chromium")
        lines.append("```")
        lines.append("")

        lines.append("## Environment Variables")
        lines.append("")
        lines.append("- `QA_BASE_URL` (optional): Override the application URL to run against a different build or revision (defaults to `\(cleanTargetURL)`).")
        lines.append("- `QA_TARGET_ENV` (optional): Target environment kind (`local`, `development`, or `production`; defaults to `\(draft.targetKind.rawValue)`).")
        if !requiredEnvVars.isEmpty {
            for name in requiredEnvVars {
                lines.append("- `\(name)` (required): Secret or credential value referenced by the recorded steps (never stored in the exported test).")
            }
        }
        if draft.requiresProductionApproval {
            lines.append("- `QA_CI_APPROVAL_JSON` / `QA_CI_APPROVAL_FILE` (required in CI): Per-run production change approval JSON bound to the current CI run ID, target URL, intended changes hash, and authorized approver.")
            lines.append("- `QA_AUTHORIZED_APPROVERS` (required in CI): Comma-separated list of authorized CI approver identities.")
            lines.append("- `QA_APPROVAL_HMAC_KEY` (optional in CI): Shared HMAC-SHA256 key to verify `approval.signature`.")
        }
        lines.append("")

        if draft.setup.required {
            let maintainer = setupMaintainerLabel(for: draft.setup)
            let workdir = draft.setup.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
            lines.append("## External Setup")
            lines.append("")
            lines.append("This test depends on external state prepared outside the browser. **Maintained by: \(oneLine(maintainer))**.")
            if !draft.setup.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("")
                lines.append("- **Reason:** \(oneLine(draft.setup.reason))")
            }
            lines.append("- **Command:** `\(oneLine(draft.setup.command))`")
            lines.append("- **Working directory:** `\(workdir.isEmpty ? "." : oneLine(workdir))`")
            lines.append("- **Execution:** Runs non-interactively before the first recorded browser action on every local and CI run. If the setup command fails, the test fails immediately before browser steps execute.")
            if draft.setup.changesProductionData {
                lines.append("- **Production safeguard:** Because setup changes production data, per-run production approval is verified before the setup command is invoked.")
            }
            lines.append("")
        }

        if case .visual(let visual) = draft.expectation {
            let r = visual.rendering
            let t = visual.tolerance
            lines.append("## Visual Reference")
            lines.append("")
            lines.append("- **Reference Image:** `\(referenceFileName)`")
            lines.append("- **Capture Region:** \(oneLine(visual.region.summary))")
            lines.append("- **Rendering:** viewport `\(r.viewportWidth)x\(r.viewportHeight)`, `deviceScaleFactor: \(jsNumber(r.deviceScaleFactor))`, `colorScheme: \(r.colorScheme)`, `reducedMotion: \(r.reducedMotion)`, `animations: \(r.animations)`, `locale: \(r.locale)`, `timezoneId: \(r.timezoneId)`")
            if let maxPixels = t.maxDiffPixels {
                lines.append("- **Allowed Difference:** `maxDiffPixelRatio: \(jsNumber(t.maxDiffPixelRatio))`, `maxDiffPixels: \(maxPixels)`, `threshold: \(jsNumber(t.threshold))`")
            } else {
                lines.append("- **Allowed Difference:** `maxDiffPixelRatio: \(jsNumber(t.maxDiffPixelRatio))`, `threshold: \(jsNumber(t.threshold))`")
            }
            lines.append("")
        }

        lines.append("## Run Locally")
        lines.append("")
        lines.append("Runs directly on your machine without a model or MarkView session:")
        lines.append("")
        lines.append("```bash")
        for envName in requiredEnvVars {
            lines.append("export \(envName)=\"<value>\"")
        }
        lines.append(localRunCommand)
        lines.append("```")
        lines.append("")
        lines.append("To verify a fixed revision on another URL, set `QA_BASE_URL`:")
        lines.append("")
        lines.append("```bash")
        lines.append("QA_BASE_URL=\"http://127.0.0.1:4124\" \(localRunCommand)")
        lines.append("```")
        if draft.requiresProductionApproval {
            lines.append("")
            lines.append("`\(localRunnerFileName)` prompts interactively for explicit confirmation of the production target and intended changes on every run, creates a single-use approval file for that run ID, and deletes it on exit. Non-interactive shells are refused.")
            lines.append("")
            lines.append("Intended production changes covered by approval:")
            for (index, change) in draft.canonicalProductionChanges.enumerated() {
                lines.append("\(index + 1). `\(oneLine(change))`")
            }
        }
        lines.append("")

        lines.append("## Run in CI")
        lines.append("")
        lines.append("Runs headlessly in CI without a model or MarkView session:")
        lines.append("")
        lines.append("```bash")
        lines.append(ciRunCommand)
        lines.append("```")
        lines.append("")
        lines.append("Example GitHub Actions workflow:")
        lines.append("")
        lines.append("```yaml")
        lines.append("name: QA Regression (\(oneLine(finding.id)))")
        lines.append("on:")
        lines.append("  workflow_dispatch:")
        if !draft.requiresProductionApproval {
            lines.append("  push:")
            lines.append("  pull_request:")
        }
        lines.append("")
        lines.append("jobs:")
        lines.append("  regression:")
        lines.append("    runs-on: ubuntu-latest")
        if draft.requiresProductionApproval {
            lines.append("    # Protect this environment with GitHub Environment required reviewers.")
            lines.append("    environment: production")
        }
        lines.append("    steps:")
        lines.append("      - uses: actions/checkout@v4")
        lines.append("      - uses: actions/setup-node@v4")
        lines.append("        with:")
        lines.append("          node-version: 20")
        lines.append("      - run: npm install -D @playwright/test && npx playwright install --with-deps chromium")
        lines.append("      - name: Run Playwright regression test")
        lines.append("        working-directory: \(oneLine(draft.exportRelativeDirectory))")
        lines.append("        env:")
        lines.append("          CI: 'true'")
        lines.append("          QA_BASE_URL: ${{ vars.QA_BASE_URL || '\(cleanTargetURL)' }}")
        lines.append("          QA_TARGET_ENV: \(draft.targetKind.rawValue)")
        for envName in requiredEnvVars {
            lines.append("          \(envName): ${{ secrets.\(envName) }}")
        }
        if draft.requiresProductionApproval {
            lines.append("          QA_CI_RUN_ID: ${{ github.run_id }}-${{ github.run_attempt }}-${{ github.job }}")
            lines.append("          QA_AUTHORIZED_APPROVERS: ${{ vars.QA_AUTHORIZED_APPROVERS }}")
            lines.append("          QA_CI_APPROVAL_JSON: ${{ inputs.qa_ci_approval_json }}")
        }
        lines.append("        run: npx playwright test --config=\(configFileName)")
        lines.append("```")
        lines.append("")

        return lines.joined(separator: "\n")
    }
}
