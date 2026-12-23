import Foundation

let repoRoot = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let outRoot = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let port = CommandLine.arguments[3]
let workDir = CommandLine.arguments[4]
let now = Date(timeIntervalSince1970: 1_765_000_000)

func exportBundle(_ draft: QARegressionDraft, subdir: String) throws {
    let bundle = try QARegressionExporter.generate(from: draft, requireVerified: true)
    let dir = outRoot.appendingPathComponent(subdir, isDirectory: true)
    _ = try QARegressionExporter.write(bundle, to: dir, allowedRoot: outRoot)
}

// Bundle 1: Behavioral + external setup + env-var credential + finding/bug link
do {
    let url = "http://127.0.0.1:\(port)/buggy/editor"
    var draft = QARegressionDraft(
        finding: QAFinding(id: "F-BEH-01", node: "verify", branch: "open>submit>verify", app: "web", kind: .defect, severity: .high, title: "Save button displays typo Save darft", detail: "Typo", proposal: "Fix typo", isDefect: true),
        runID: "run-e2e-beh",
        scenarioID: "editor-save",
        scenarioTitle: "Editor save flow",
        branchID: "open>submit>verify",
        linkedBugID: "BUG-496",
        linkedBugPath: "docs/bugs/BUG-496.md",
        targetName: "Local",
        targetKind: .local,
        targetURL: url,
        steps: [
            QARecordedStep(id: "s1", kind: .navigate, description: "Open editor", value: url, changesData: .no),
            QARecordedStep(id: "s2", kind: .fill, description: "Enter editor token", locator: QALocatorSpec(strategy: .testId, value: "editor-token", matchCount: 1, ambiguityResolved: true), value: "", valueKind: .envVar, envVarName: "QA_EDITOR_TOKEN", secretRedacted: true, changesData: .no),
            QARecordedStep(id: "s3", kind: .fill, description: "Enter draft title", locator: QALocatorSpec(strategy: .testId, value: "draft-title", matchCount: 1, ambiguityResolved: true), value: "Release notes", valueKind: .plain, changesData: .no),
            QARecordedStep(id: "s4", kind: .click, description: "Click Apply changes", locator: QALocatorSpec(strategy: .role, value: "Apply changes", role: "button", matchCount: 1, ambiguityResolved: true), changesData: .no)
        ],
        faults: [],
        setup: QAExternalSetup(required: true, reason: "Seed editor snapshot", command: "node \(workDir)/seed-editor.mjs", workingDirectory: ".", changesProductionData: false, productionChangeSummary: "", maintainer: "Project team"),
        expectation: .behavioral(QABehavioralAssertion(kind: .hasText, locator: QALocatorSpec(strategy: .testId, value: "save-label", matchCount: 1, ambiguityResolved: true), expectedValue: "Save draft")),
        rendering: QARenderingSettings(),
        verification: nil,
        testSlug: "save-label-typo",
        exportRelativeDirectory: "tests/qa-regression/save-label-typo",
        scopeProblem: nil
    )
    draft.verification = QARegressionVerification(fingerprint: draft.fingerprint, outcome: .reproducedFailure(detail: "Received Save darft"), verifiedAt: now, backendName: "playwright")
    try exportBundle(draft, subdir: "behavioral-setup")
}

// Bundle 2: Visual regional screenshot match (AC 15 & AC 21)
do {
    let url = "http://127.0.0.1:\(port)/buggy/visual"
    let fixturePNG = try Data(contentsOf: repoRoot.appendingPathComponent("Tests/Fixtures/qa-regression/expected-heading.png"))
    var draft = QARegressionDraft(
        finding: QAFinding(id: "F-VIS-01", node: "verify", branch: "open>verify", app: "web", kind: .layout, severity: .high, title: "Heading banner clips on right edge", detail: "Clipped", proposal: "Fix width", isDefect: true),
        runID: "run-e2e-vis",
        scenarioID: "heading-visual",
        scenarioTitle: "Heading visual check",
        branchID: "open>verify",
        linkedBugID: "BUG-497",
        linkedBugPath: "docs/bugs/BUG-497.md",
        targetName: "Local",
        targetKind: .local,
        targetURL: url,
        steps: [
            QARecordedStep(id: "v1", kind: .navigate, description: "Open visual fixture", value: url, changesData: .no)
        ],
        faults: [],
        setup: QAExternalSetup(),
        expectation: .visual(QAVisualExpectation(
            referenceFileName: "reference.png",
            referenceImagePNG: fixturePNG,
            approved: true,
            approvedAt: now,
            region: .element(QALocatorSpec(strategy: .testId, value: "heading-banner", matchCount: 1, ambiguityResolved: true)),
            rendering: QARenderingSettings(),
            tolerance: QAVisualTolerance(maxDiffPixelRatio: 0.02, maxDiffPixels: nil, threshold: 0.2)
        )),
        rendering: QARenderingSettings(),
        verification: nil,
        testSlug: "heading-banner-visual",
        exportRelativeDirectory: "tests/qa-regression/heading-banner-visual",
        scopeProblem: nil
    )
    draft.verification = QARegressionVerification(fingerprint: draft.fingerprint, outcome: .reproducedFailure(detail: "Banner clipped"), verifiedAt: now, backendName: "playwright")
    try exportBundle(draft, subdir: "visual-heading")
}

// Bundle 3: Production replay — mutating setup + browser write
do {
    let url = "http://127.0.0.1:\(port)/prod-setup"
    var draft = QARegressionDraft(
        finding: QAFinding(id: "F-PROD-SETUP", node: "verify", branch: "open>submit>verify", app: "web", kind: .defect, severity: .high, title: "Production setup and submit flow", detail: "Prod setup", proposal: "Verify", isDefect: true),
        runID: "run-e2e-prod-setup",
        scenarioID: "prod-setup",
        scenarioTitle: "Production setup flow",
        branchID: "open>submit>verify",
        linkedBugID: "BUG-498",
        linkedBugPath: "docs/bugs/BUG-498.md",
        targetName: "Production",
        targetKind: .production,
        targetURL: url,
        steps: [
            QARecordedStep(id: "p1", kind: .navigate, description: "Open production page", value: url, changesData: .no),
            QARecordedStep(id: "p2", kind: .click, description: "Submit production change", locator: QALocatorSpec(strategy: .testId, value: "prod-submit", matchCount: 1, ambiguityResolved: true), changesData: .yes)
        ],
        faults: [],
        setup: QAExternalSetup(required: true, reason: "Seed production data", command: "node \(workDir)/seed-prod.mjs", workingDirectory: ".", changesProductionData: true, productionChangeSummary: "Seed production verification record", maintainer: "Project team"),
        expectation: .behavioral(QABehavioralAssertion(kind: .hasText, locator: QALocatorSpec(strategy: .testId, value: "prod-status", matchCount: 1, ambiguityResolved: true), expectedValue: "Written (setup+browser)")),
        rendering: QARenderingSettings(),
        verification: nil,
        testSlug: "prod-setup-change",
        exportRelativeDirectory: "tests/qa-regression/prod-setup-change",
        scopeProblem: nil
    )
    draft.verification = QARegressionVerification(fingerprint: draft.fingerprint, outcome: .reproducedFailure(detail: "Mismatch"), verifiedAt: now, backendName: "playwright")
    try exportBundle(draft, subdir: "prod-setup-write")
}

// Bundle 4: Production replay — browser-only write
do {
    let url = "http://127.0.0.1:\(port)/prod-browser"
    var draft = QARegressionDraft(
        finding: QAFinding(id: "F-PROD-BROWSER", node: "verify", branch: "open>submit>verify", app: "web", kind: .defect, severity: .high, title: "Production browser-only write flow", detail: "Prod write", proposal: "Verify", isDefect: true),
        runID: "run-e2e-prod-browser",
        scenarioID: "prod-browser",
        scenarioTitle: "Production browser flow",
        branchID: "open>submit>verify",
        linkedBugID: "BUG-499",
        linkedBugPath: "docs/bugs/BUG-499.md",
        targetName: "Production",
        targetKind: .production,
        targetURL: url,
        steps: [
            QARecordedStep(id: "b1", kind: .navigate, description: "Open production settings", value: url, changesData: .no),
            QARecordedStep(id: "b2", kind: .click, description: "Save production setting", locator: QALocatorSpec(strategy: .testId, value: "prod-write-btn", matchCount: 1, ambiguityResolved: true), changesData: .yes)
        ],
        faults: [],
        setup: QAExternalSetup(),
        expectation: .behavioral(QABehavioralAssertion(kind: .hasText, locator: QALocatorSpec(strategy: .testId, value: "write-result", matchCount: 1, ambiguityResolved: true), expectedValue: "Saved in production")),
        rendering: QARenderingSettings(),
        verification: nil,
        testSlug: "prod-browser-change",
        exportRelativeDirectory: "tests/qa-regression/prod-browser-change",
        scopeProblem: nil
    )
    draft.verification = QARegressionVerification(fingerprint: draft.fingerprint, outcome: .reproducedFailure(detail: "Mismatch"), verifiedAt: now, backendName: "playwright")
    try exportBundle(draft, subdir: "prod-browser-write")
}
