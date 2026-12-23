import Foundation

// The `.spec.mjs` file, section by section in the order it is written.

extension QARegressionExporter {
    static func renderSpec(draft: QARegressionDraft, plan: QARegressionExportPlan) -> String {
        var lines = specHeader(draft)
        lines += specImportsAndSettings(draft, hasFileUpload: plan.hasFileUpload)

        let finding = draft.finding
        let testTitle = finding.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Regression: \(finding.id)"
            : "\(finding.id): \(oneLine(finding.title))"
        lines.append("test(\(jsString(testTitle)), async ({ page }, testInfo) => {")

        lines += specAnnotations(draft)
        lines += specTargetAndChanges(draft, cleanTargetURL: plan.cleanTargetURL)
        if draft.setup.required {
            lines += specSetupStep(draft.setup)
        }
        if !draft.faults.isEmpty {
            lines += specNetworkConditions(draft.faults)
        }
        lines += specBrowserSteps(draft.steps, targetURL: plan.cleanTargetURL)
        lines += specExpectationStep(draft.expectation, plan: plan)
        lines.append("});")
        lines.append("")

        return lines.joined(separator: "\n")
    }

    private static func specHeader(_ draft: QARegressionDraft) -> [String] {
        var lines: [String] = []
        let finding = draft.finding

        lines.append("// MarkView QA Regression Test")
        lines.append("// Finding: \(oneLine(finding.id)) — \(oneLine(finding.title)) (\(finding.kind.rawValue), severity: \(finding.severity.rawValue))")
        lines.append("// Scenario: \(oneLine(draft.scenarioTitle)) (\(oneLine(draft.scenarioID)))")
        if let branchID = nonBlank(draft.branchID) {
            lines.append("// Branch: \(oneLine(branchID))")
        }
        lines.append("// QA Run: \(oneLine(draft.runID))")
        if let bugID = nonBlank(draft.linkedBugID) {
            if let bugPath = nonBlank(draft.linkedBugPath) {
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
        return lines
    }

    private static func specImportsAndSettings(_ draft: QARegressionDraft, hasFileUpload: Bool) -> [String] {
        var lines: [String] = []
        let rendering = draft.effectiveRendering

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
        return lines
    }

    private static func specAnnotations(_ draft: QARegressionDraft) -> [String] {
        var lines: [String] = []
        let finding = draft.finding

        lines.append("  testInfo.annotations.push(")
        var annotations: [String] = [
            "    { type: 'qa-finding', description: \(jsString(finding.id)) }",
            "    { type: 'qa-run', description: \(jsString(draft.runID)) }",
            "    { type: 'qa-scenario', description: \(jsString(draft.scenarioID)) }"
        ]
        if let branchID = nonBlank(draft.branchID) {
            annotations.append("    { type: 'qa-branch', description: \(jsString(branchID)) }")
        }
        if let bugID = nonBlank(draft.linkedBugID) {
            annotations.append("    { type: 'bug', description: \(jsString(bugID)) }")
        }
        if let bugPath = nonBlank(draft.linkedBugPath) {
            annotations.append("    { type: 'bug-path', description: \(jsString(bugPath)) }")
        }
        lines.append(annotations.joined(separator: ",\n"))
        lines.append("  );")
        lines.append("")
        return lines
    }

    private static func specTargetAndChanges(_ draft: QARegressionDraft, cleanTargetURL: String) -> [String] {
        var lines: [String] = []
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
        return lines
    }

    private static func specSetupStep(_ setup: QAExternalSetup) -> [String] {
        var lines: [String] = []
        let maintainer = setupMaintainerLabel(for: setup)
        let command = setup.command.trimmingCharacters(in: .whitespacesAndNewlines)
        let workdir = setup.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveWorkdir = workdir.isEmpty ? "." : workdir

        lines.append("  await test.step(\(jsString("Required setup (\(setupMaintainerComment(for: setup)))")), async () => {")
        if setup.changesProductionData {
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
        return lines
    }

    private static func specNetworkConditions(_ faults: [QAFault]) -> [String] {
        var lines: [String] = []
        lines.append("  await test.step('Configure recorded network conditions', async () => {")
        for fault in faults {
            lines += specRoute(for: fault)
        }
        lines.append("  });")
        lines.append("")
        return lines
    }

    private static func specRoute(for fault: QAFault) -> [String] {
        var lines: [String] = []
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
        return lines
    }

    private static func specBrowserSteps(_ steps: [QARecordedStep], targetURL: String) -> [String] {
        var lines: [String] = []
        var emittedBrowserApproval = false
        for (index, step) in steps.enumerated() {
            let label = "Step \(index + 1): \(oneLine(step.actionSummary))"
            lines.append("  await test.step(\(jsString(label)), async () => {")
            if step.changesData != .no && !emittedBrowserApproval {
                emittedBrowserApproval = true
                lines.append("    assertProductionApproval({ target: baseURL, targetKind, intendedChanges, phase: 'browser-write' });")
            }
            lines.append(contentsOf: renderStepBody(step, targetURL: targetURL))
            lines.append("  });")
            lines.append("")
        }
        return lines
    }

    private static func specExpectationStep(_ expectation: QARegressionExpectation, plan: QARegressionExportPlan) -> [String] {
        var lines: [String] = []
        let expectationLabel = "Expected result: \(oneLine(expectation.summary))"
        lines.append("  await test.step(\(jsString(expectationLabel)), async () => {")
        lines.append(contentsOf: renderExpectationBody(
            expectation,
            targetURL: plan.cleanTargetURL,
            referenceFileName: plan.referenceFileName
        ))
        lines.append("  });")
        return lines
    }
}
