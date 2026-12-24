import Foundation

// The README of an export bundle, section by section.

extension QARegressionExporter {
    static func renderReadme(draft: QARegressionDraft, plan: QARegressionExportPlan) -> String {
        var lines = readmeIntroduction(draft, plan: plan)
        lines += readmeEnvironment(draft, plan: plan)
        if draft.setup.required {
            lines += readmeExternalSetup(draft.setup)
        }
        if case .visual(let visual) = draft.expectation {
            lines += readmeVisualReference(visual, referenceFileName: plan.referenceFileName)
        }
        lines += readmeLocalRun(draft, plan: plan)
        lines += readmeCIRun(draft, plan: plan)
        return lines.joined(separator: "\n")
    }

    private static func readmeIntroduction(_ draft: QARegressionDraft, plan: QARegressionExportPlan) -> [String] {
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
        if let branchID = nonBlank(draft.branchID) {
            lines.append("- **Branch:** `\(oneLine(branchID))`")
        }
        if let bugID = nonBlank(draft.linkedBugID) {
            if let bugPath = nonBlank(draft.linkedBugPath) {
                lines.append("- **Linked Bug:** `\(oneLine(bugID))` ([`\(oneLine(bugPath))`](\(oneLine(bugPath))))")
            } else {
                lines.append("- **Linked Bug:** `\(oneLine(bugID))`")
            }
        }
        lines.append("- **Target Environment:** \(oneLine(draft.targetName)) (`\(draft.targetKind.rawValue)`) — default URL `\(plan.cleanTargetURL)`")
        lines.append("- **Test File:** `\(plan.specFileName)`")
        lines.append("- **Expected Result:** \(oneLine(draft.expectation.summary))")
        lines.append("")
        return lines
    }

    private static func readmeEnvironment(_ draft: QARegressionDraft, plan: QARegressionExportPlan) -> [String] {
        var lines: [String] = []
        lines.append("## Prerequisites")
        lines.append("")
        lines.append("```bash")
        lines.append("npm install -D @playwright/test && npx playwright install chromium")
        lines.append("```")
        lines.append("")

        lines.append("## Environment Variables")
        lines.append("")
        lines.append("- `QA_BASE_URL` (optional): Override the application URL to run against a different build or revision (defaults to `\(plan.cleanTargetURL)`).")
        lines.append("- `QA_TARGET_ENV` (optional): Target environment kind (`local`, `development`, or `production`; defaults to `\(draft.targetKind.rawValue)`).")
        if !plan.requiredEnvVars.isEmpty {
            for name in plan.requiredEnvVars {
                lines.append("- `\(name)` (required): Secret or credential value referenced by the recorded steps (never stored in the exported test).")
            }
        }
        if draft.requiresProductionApproval {
            lines.append("- `QA_CI_APPROVAL_JSON` / `QA_CI_APPROVAL_FILE` (required in CI): Per-run production change approval JSON bound to the current CI run ID, target URL, intended changes hash, and authorized approver.")
            lines.append("- `QA_AUTHORIZED_APPROVERS` (required in CI): Comma-separated list of authorized CI approver identities.")
            lines.append("- `QA_APPROVAL_HMAC_KEY` (optional in CI): Shared HMAC-SHA256 key to verify `approval.signature`.")
        }
        lines.append("")
        return lines
    }

    private static func readmeExternalSetup(_ setup: QAExternalSetup) -> [String] {
        var lines: [String] = []
        let maintainer = setupMaintainerLabel(for: setup)
        let workdir = setup.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("## External Setup")
        lines.append("")
        lines.append("This test depends on external state prepared outside the browser. **Maintained by: \(oneLine(maintainer))**.")
        if !setup.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("")
            lines.append("- **Reason:** \(oneLine(setup.reason))")
        }
        lines.append("- **Command:** `\(oneLine(setup.command))`")
        lines.append("- **Working directory:** `\(workdir.isEmpty ? "." : oneLine(workdir))`")
        lines.append("- **Execution:** Runs non-interactively before the first recorded browser action on every local and CI run. If the setup command fails, the test fails immediately before browser steps execute.")
        if setup.changesProductionData {
            lines.append("- **Production safeguard:** Because setup changes production data, per-run production approval is verified before the setup command is invoked.")
        }
        lines.append("")
        return lines
    }

    private static func readmeVisualReference(_ visual: QAVisualExpectation, referenceFileName: String) -> [String] {
        var lines: [String] = []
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
        return lines
    }

    private static func readmeLocalRun(_ draft: QARegressionDraft, plan: QARegressionExportPlan) -> [String] {
        var lines: [String] = []
        lines.append("## Run Locally")
        lines.append("")
        lines.append("Runs directly on your machine without a model or MarkView session:")
        lines.append("")
        lines.append("```bash")
        for envName in plan.requiredEnvVars {
            lines.append("export \(envName)=\"<value>\"")
        }
        lines.append(plan.localRunCommand)
        lines.append("```")
        lines.append("")
        lines.append("To verify a fixed revision on another URL, set `QA_BASE_URL`:")
        lines.append("")
        lines.append("```bash")
        lines.append("QA_BASE_URL=\"http://127.0.0.1:4124\" \(plan.localRunCommand)")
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
        return lines
    }

    private static func readmeCIRun(_ draft: QARegressionDraft, plan: QARegressionExportPlan) -> [String] {
        var lines: [String] = []
        lines.append("## Run in CI")
        lines.append("")
        lines.append("Runs headlessly in CI without a model or MarkView session:")
        lines.append("")
        lines.append("```bash")
        lines.append(plan.ciRunCommand)
        lines.append("```")
        lines.append("")
        lines += readmeWorkflow(draft, plan: plan)
        return lines
    }

    private static func readmeWorkflow(_ draft: QARegressionDraft, plan: QARegressionExportPlan) -> [String] {
        var lines: [String] = []
        let finding = draft.finding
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
        lines.append("          QA_BASE_URL: ${{ vars.QA_BASE_URL || '\(plan.cleanTargetURL)' }}")
        lines.append("          QA_TARGET_ENV: \(draft.targetKind.rawValue)")
        for envName in plan.requiredEnvVars {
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
        return lines
    }
}
