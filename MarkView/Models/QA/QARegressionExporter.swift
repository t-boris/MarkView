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

/// What every exported file is rendered from, apart from the draft itself.
struct QARegressionExportPlan {
    var specFileName: String
    var cleanTargetURL: String
    var referenceFileName: String
    var requiredEnvVars: [String]
    var hasFileUpload: Bool
    var localRunCommand: String
    var ciRunCommand: String
}

enum QARegressionExporter {
    static let runtimeFileName = "regression-runtime.mjs"
    static let configFileName = "playwright.config.mjs"
    static let localRunnerFileName = "run-local.mjs"
    static let readmeFileName = "README.md"
    static let testImageFileName = "qa-test-image.png"

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// Builds the complete standalone Playwright export bundle for `draft`.
    /// Set `requireVerified: false` for live UI code previews before pre-export verification completes.
    static func generate(
        from draft: QARegressionDraft,
        requireVerified: Bool = true
    ) throws -> QARegressionExportBundle {
        if requireVerified && !draft.canExport {
            throw QARegressionExportError.blocked(draft.exportBlockingReasons)
        }

        let plan = exportPlan(for: draft)
        let referenceImage = try referenceImage(for: draft.expectation, required: requireVerified)
        let files = exportFiles(for: draft, plan: plan, referenceImage: referenceImage)

        if requireVerified {
            try scanForLeakedSecrets(in: files)
        }

        return QARegressionExportBundle(
            specFileName: plan.specFileName,
            files: files,
            requiredEnvVars: plan.requiredEnvVars,
            localRunCommand: plan.localRunCommand,
            ciRunCommand: plan.ciRunCommand
        )
    }

    private static func exportPlan(for draft: QARegressionDraft) -> QARegressionExportPlan {
        let rawSlug = draft.testSlug.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackSlug = draft.finding.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? draft.finding.id
            : draft.finding.title
        let slug = QAStore.safeID(rawSlug.isEmpty ? fallbackSlug : rawSlug)
        let commands = runCommands(requiresProductionApproval: draft.requiresProductionApproval)

        var referenceFileName = "reference.png"
        if case .visual(let visual) = draft.expectation {
            referenceFileName = safeReferenceFileName(for: visual)
        }

        return QARegressionExportPlan(
            specFileName: "\(slug).spec.mjs",
            cleanTargetURL: QASecretGuard.scrubURL(draft.targetURL).url,
            referenceFileName: referenceFileName,
            requiredEnvVars: collectRequiredEnvVars(from: draft),
            hasFileUpload: draft.steps.contains { $0.valueKind == .fileUpload },
            localRunCommand: commands.local,
            ciRunCommand: commands.ci
        )
    }

    private static func runCommands(requiresProductionApproval: Bool) -> (local: String, ci: String) {
        if requiresProductionApproval {
            return (
                "node \(localRunnerFileName)",
                "CI=true QA_TARGET_ENV=production QA_CI_APPROVAL_JSON=\"$QA_CI_APPROVAL_JSON\" QA_AUTHORIZED_APPROVERS=\"$QA_AUTHORIZED_APPROVERS\" npx playwright test --config=\(configFileName)"
            )
        }
        return (
            "npx playwright test --config=\(configFileName)",
            "CI=true npx playwright test --config=\(configFileName)"
        )
    }

    /// The PNG stored next to a visual test; nil for other expectations, and for a preview whose reference is not usable yet.
    private static func referenceImage(for expectation: QARegressionExpectation, required: Bool) throws -> Data? {
        guard case .visual(let visual) = expectation else { return nil }
        if let rawPNG = visual.referenceImagePNG, !rawPNG.isEmpty {
            if let normalized = QAVisualDiff.normalizePNG(rawPNG) { return normalized }
            if hasPNGSignature(rawPNG) { return rawPNG }
        }
        if required { throw QARegressionExportError.invalidReferenceImage }
        return nil
    }

    private static func exportFiles(
        for draft: QARegressionDraft,
        plan: QARegressionExportPlan,
        referenceImage: Data?
    ) -> [QARegressionExportFile] {
        func textFile(_ path: String, _ source: String) -> QARegressionExportFile {
            QARegressionExportFile(relativePath: path, data: Data(source.utf8))
        }
        var files = [
            textFile(plan.specFileName, renderSpec(draft: draft, plan: plan)),
            textFile(runtimeFileName, QARegressionRuntime.source),
            textFile(configFileName, renderConfig()),
            textFile(localRunnerFileName, renderLocalRunner(draft: draft, cleanTargetURL: plan.cleanTargetURL))
        ]
        if let referenceImage {
            files.append(QARegressionExportFile(relativePath: plan.referenceFileName, data: referenceImage))
        }
        if plan.hasFileUpload, let uploadPNG = QATestImage.pngData() {
            files.append(QARegressionExportFile(relativePath: testImageFileName, data: uploadPNG))
        }
        files.append(textFile(readmeFileName, renderReadme(draft: draft, plan: plan)))
        return files
    }

    // MARK: - Helpers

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
}
