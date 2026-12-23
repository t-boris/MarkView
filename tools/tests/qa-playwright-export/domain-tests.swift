import Foundation

let tmpRoot = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let repoRoot = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
// 1. Step preservation from recordedSteps & incomplete-step recovery from older text-only timeline
do {
    let scenario = makeWebScenario()
    let finding = makeFinding(time: 5.0)
    let recorded: [QARecordedStep] = [
        QARecordedStep(
            id: "s1", time: 1.0, branch: "open>submit>verify", node: "open", actor: "user", app: "web",
            kind: .fill, description: "Enter password",
            locator: QALocatorSpec(strategy: .testId, value: "editor-token", matchCount: 1, ambiguityResolved: true),
            value: "", valueKind: .envVar, envVarName: "QA_PASSWORD", secretRedacted: true, changesData: .no
        ),
        QARecordedStep(
            id: "s-http", time: 2.0, branch: "open>submit>verify", node: "submit", actor: "user", app: "web",
            kind: .http, description: "Background call"
        ),
        QARecordedStep(
            id: "s2", time: 3.0, branch: "open>submit>verify", node: "submit", actor: "user", app: "web",
            kind: .click, description: "Click Apply changes",
            locator: QALocatorSpec(strategy: .role, value: "Apply changes", role: "button", matchCount: 1, ambiguityResolved: true),
            changesData: .yes
        ),
        QARecordedStep(
            id: "s-other-branch", time: 2.5, branch: "other>branch", node: "open", actor: "user", app: "web",
            kind: .click, description: "Other branch click"
        ),
        QARecordedStep(
            id: "s-after-finding", time: 9.0, branch: "open>submit>verify", node: "verify", actor: "user", app: "web",
            kind: .click, description: "Click after finding"
        )
    ]
    let run = QARunRecord(
        id: "run-recorded-1", scenarioID: scenario.id, targetID: "t1", targetKind: .local,
        selected: ["open>submit>verify"], startedAt: now, recordedSteps: recorded
    )
    let draft = QARegressionDraft.make(finding: finding, run: run, scenario: scenario)
    check(draft.steps.count == 3, "prepends initial navigate and keeps only relevant recorded steps before finding.time")
    check(draft.steps[0].kind == .navigate && draft.steps[0].value == "http://127.0.0.1:4123/editor", "prepended navigate targets scrubbed targetURL")
    check(draft.steps[1].id == "s1" && draft.steps[2].id == "s2", "filters out http/other-branch/post-finding steps while preserving order")
    check(draft.incompleteSteps.isEmpty, "structured recorded steps have no missing fields")

    // Older text-only timeline run (recordedSteps == nil)
    let legacyRun = QARunRecord(
        id: "run-legacy-1", scenarioID: scenario.id, targetID: "t1", targetKind: .local,
        selected: ["open>submit>verify"], startedAt: now,
        timeline: [
            QATimelineEntry(id: 1, time: 1.0, branch: "open>submit>verify", node: "open", actor: "user", kind: .action, text: "Fill the draft title field"),
            QATimelineEntry(id: 2, time: 2.0, branch: "open>submit>verify", node: "submit", actor: "user", kind: .action, text: "Click Apply changes button"),
            QATimelineEntry(id: 3, time: 3.0, branch: "open>submit>verify", node: "verify", actor: "user", kind: .observation, text: "Saw Save darft")
        ],
        recordedSteps: nil
    )
    var legacyDraft = QARegressionDraft.make(finding: finding, run: legacyRun, scenario: scenario)
    check(legacyDraft.steps.count == 3, "recovers navigate + action steps from legacy text-only timeline")
    check(legacyDraft.incompleteSteps.count == 2, "surfaces incomplete recovered steps explicitly")
    check(legacyDraft.steps[1].missingFields == [.locator, .value], "recovered fill step surfaces both missing locator and missing value")
    check(legacyDraft.steps[2].missingFields == [.locator], "recovered click step surfaces missing locator")
    check(!legacyDraft.canReplay && !legacyDraft.canExport, "incomplete steps block replay and export")

    // Repair missing fields + supply expectation -> replay unblocks
    legacyDraft.steps[1].locator = QALocatorSpec(strategy: .testId, value: "draft-title", matchCount: 1, ambiguityResolved: true)
    legacyDraft.steps[1].value = "Release notes"
    legacyDraft.steps[2].locator = QALocatorSpec(strategy: .role, value: "Apply changes", role: "button", matchCount: 1, ambiguityResolved: true)
    legacyDraft.expectation = .behavioral(QABehavioralAssertion(
        kind: .hasText,
        locator: QALocatorSpec(strategy: .testId, value: "save-label", matchCount: 1, ambiguityResolved: true),
        expectedValue: "Save draft"
    ))
    check(legacyDraft.incompleteSteps.isEmpty && legacyDraft.canReplay, "editing recovered steps to supply locator & value unblocks replay")

    // Scope validation: non-web, multi-actor, multi-app
    let nativeDraft = QARegressionDraft.make(finding: finding, run: run, scenario: makeWebScenario(appKind: .nativeMacOS))
    check(nativeDraft.scopeProblem != nil && !nativeDraft.canReplay, "non-web scenario sets scopeProblem and blocks replay")

    let multiActor = makeWebScenario(cast: WebCast(actors: [QAActor(id: "a1", name: "Alice", app: "web"), QAActor(id: "a2", name: "Bob", app: "web")]))
    let multiActorDraft = QARegressionDraft.make(finding: finding, run: run, scenario: multiActor)
    check(multiActorDraft.scopeProblem != nil && !multiActorDraft.canReplay, "multi-actor branch sets scopeProblem and blocks replay")

    let multiApp = makeWebScenario(cast: WebCast(apps: [QAApp(id: "web", name: "Web"), QAApp(id: "admin", name: "Admin")]))
    let multiAppDraft = QARegressionDraft.make(finding: finding, run: run, scenario: multiApp)
    check(multiAppDraft.scopeProblem != nil && !multiAppDraft.canReplay, "multi-app branch sets scopeProblem and blocks replay")
}

// 2. Stable locator prioritization & ambiguity resolution
do {
    let candidates: [QALocatorCandidate] = [
        QALocatorCandidate(strategy: .css, value: "div > button.primary", matchCount: 1),
        QALocatorCandidate(strategy: .text, value: "Save", matchCount: 1),
        QALocatorCandidate(strategy: .placeholder, value: "Title", matchCount: 1),
        QALocatorCandidate(strategy: .label, value: "Draft title", matchCount: 1),
        QALocatorCandidate(strategy: .role, value: "Save", role: "button", matchCount: 1),
        QALocatorCandidate(strategy: .testId, value: "save-btn", matchCount: 1)
    ]
    let best = QALocatorSpec.best(from: candidates)
    check(best?.strategy == .testId && best?.value == "save-btn" && best?.isAmbiguous == false, "prioritizes unique testId over role/label/placeholder/text/css")
    check(best?.playwrightExpression() == #"page.getByTestId("save-btn")"#, "renders getByTestId expression")

    // Unique role beats ambiguous testId
    let mixed: [QALocatorCandidate] = [
        QALocatorCandidate(strategy: .testId, value: "dup-id", matchCount: 3),
        QALocatorCandidate(strategy: .role, value: "Apply changes", role: "button", matchCount: 1)
    ]
    let bestMixed = QALocatorSpec.best(from: mixed)
    check(bestMixed?.strategy == .role && bestMixed?.isAmbiguous == false, "prefers unique role locator over ambiguous testId")
    check(bestMixed?.playwrightExpression() == #"page.getByRole("button", { name: "Apply changes", exact: true })"#, "renders getByRole expression")

    // All ambiguous -> surfaces ambiguity and blocks replay until resolved
    let onlyAmbiguous: [QALocatorCandidate] = [
        QALocatorCandidate(strategy: .role, value: "Delete", role: "button", matchCount: 2),
        QALocatorCandidate(strategy: .label, value: "Delete row", matchCount: 3)
    ]
    var ambSpec = QALocatorSpec.best(from: onlyAmbiguous)!
    check(ambSpec.isAmbiguous && ambSpec.matchCount == 2, "surfaces ambiguity when all candidates match multiple elements")
    let scenario = makeWebScenario()
    let finding = makeFinding()
    var draft = QARegressionDraft.make(finding: finding, run: QARunRecord(id: "r-amb", scenarioID: scenario.id, targetID: "t1", targetKind: .local, selected: ["open>submit>verify"], startedAt: now), scenario: scenario)
    draft.steps = [
        QARecordedStep(id: "n1", kind: .navigate, value: "http://127.0.0.1:4123/editor"),
        QARecordedStep(id: "c1", kind: .click, description: "Click Delete", locator: ambSpec)
    ]
    draft.expectation = .behavioral(QABehavioralAssertion(kind: .visible, locator: QALocatorSpec(strategy: .testId, value: "done", matchCount: 1, ambiguityResolved: true)))
    check(draft.ambiguousSteps.count == 1 && !draft.canReplay, "ambiguous step blocks replay")

    // Disambiguate with explicit nth -> unblocks
    ambSpec.select(QALocatorCandidate(strategy: .role, value: "Delete", role: "button", matchCount: 2, nth: 1, frameSelector: "iframe#modal"))
    check(!ambSpec.isAmbiguous, "selecting disambiguated nth candidate resolves ambiguity")
    check(ambSpec.playwrightExpression() == #"page.frameLocator("iframe#modal").getByRole("button", { name: "Delete", exact: true }).nth(1)"#, "renders frameLocator and nth")
    draft.steps[1].locator = ambSpec
    check(draft.ambiguousSteps.isEmpty && draft.canReplay, "resolving ambiguity unblocks replay")
}

// 3. Credential/secret redaction & secret leak blocking
do {
    let u = QASecretGuard.sanitizeInputValue("{{username}}", isSecretField: false, fieldName: "email")
    check(u.kind == .envVar && u.envVarName == "QA_USERNAME" && u.redacted && u.value.isEmpty, "redacts {{username}} to QA_USERNAME envVar")

    let p = QASecretGuard.sanitizeInputValue("{{password}}", isSecretField: false, fieldName: "pass")
    check(p.kind == .envVar && p.envVarName == "QA_PASSWORD" && p.redacted && p.value.isEmpty, "redacts {{password}} to QA_PASSWORD envVar")

    let pwField = QASecretGuard.sanitizeInputValue("my-real-pass", isSecretField: true, fieldName: "user_password")
    check(pwField.kind == .envVar && pwField.envVarName == "QA_PASSWORD" && pwField.redacted, "redacts secret password field to envVar")

    let apiKeyField = QASecretGuard.sanitizeInputValue("plain-1234", isSecretField: false, fieldName: "api_key")
    check(apiKeyField.kind == .envVar && apiKeyField.envVarName == "QA_API_KEY" && apiKeyField.redacted, "redacts sensitive field name to suggested envVar")

    let scrubbed = QASecretGuard.scrubURL("https://alice:hunter2@app.example.com/login?token=abc123&page=2&api_key=xyz&tab=main")
    check(scrubbed.redacted, "scrubURL flags redaction")
    check(!scrubbed.url.contains("hunter2") && !scrubbed.url.contains("token=") && !scrubbed.url.contains("api_key="), "scrubURL strips userinfo and sensitive query params")
    check(scrubbed.url.contains("page=2") && scrubbed.url.contains("tab=main"), "scrubURL retains non-sensitive query params")

    let leakedToken = "ghp_1234567890abcdefghij1234567890"
    check(!QASecretGuard.detectLeakedSecrets(in: leakedToken).isEmpty, "detects GitHub token leak")
    check(!QASecretGuard.detectLeakedSecrets(in: "Bearer abcdefghijklmnop123456").isEmpty, "detects Bearer token leak")

    // Secret in plain step blocks replay; secret in assertion & setup blocks validation
    let scenario = makeWebScenario()
    var secretDraft = QARegressionDraft.make(
        finding: makeFinding(),
        run: QARunRecord(id: "r-sec", scenarioID: scenario.id, targetID: "t1", targetKind: .local, selected: ["open>submit>verify"], startedAt: now),
        scenario: scenario
    )
    secretDraft.steps = [
        QARecordedStep(id: "n", kind: .navigate, value: "http://127.0.0.1:4123/editor"),
        QARecordedStep(id: "f", kind: .fill, locator: QALocatorSpec(strategy: .testId, value: "tok", matchCount: 1, ambiguityResolved: true), value: leakedToken, valueKind: .plain)
    ]
    secretDraft.expectation = .behavioral(QABehavioralAssertion(kind: .hasText, locator: QALocatorSpec(strategy: .testId, value: "out", matchCount: 1, ambiguityResolved: true), expectedValue: "Bearer abcdefghijklmnop123456"))
    secretDraft.setup = QAExternalSetup(required: true, reason: "Seed", command: "curl -H 'Authorization: Bearer abcdefghijklmnop123456' http://127.0.0.1")
    check(secretDraft.replayBlockingReasons.contains { $0.contains("secret") }, "secret in plain step blocks replay")
    check(!secretDraft.expectation.isMeasurable, "secret in behavioral assertion fails expectation validation")
    check(!secretDraft.setup.problems.isEmpty, "secret in setup command fails setup validation")
}

// 4. Expectation gating, External setup gating, Verification gating & fingerprint invalidation
do {
    let baseline = QACondition(kind: .state, establish: "Seed database snapshot", verify: "Row exists", manual: true)
    let scenario = makeWebScenario(baseline: baseline)
    let run = QARunRecord(
        id: "run-gate", scenarioID: scenario.id, targetID: "t1", targetKind: .local,
        selected: ["open>submit>verify"], startedAt: now,
        recordedSteps: [
            QARecordedStep(id: "s1", time: 1.0, branch: "open>submit>verify", node: "submit", kind: .click, description: "Click Apply", locator: QALocatorSpec(strategy: .testId, value: "apply", matchCount: 1, ambiguityResolved: true))
        ]
    )
    var draft = QARegressionDraft.make(finding: makeFinding(), run: run, scenario: scenario)

    // .none expectation blocks
    check(!draft.expectation.isMeasurable && !draft.canReplay && !draft.canExport, "none expectation keeps finding blocked")

    // External setup detected with default Project team maintainer and blocks until command supplied
    check(draft.setup.required && draft.setup.maintainer == "Project team", "baseline automatically requires Project team setup")
    check(draft.setup.problems.contains { $0.lowercased().contains("project team") }, "missing setup command explains project team maintenance")

    // Unapproved visual expectation blocks
    let fixturePNG = try Data(contentsOf: repoRoot.appendingPathComponent("Tests/Fixtures/qa-regression/expected-heading.png"))
    let visualRegion = QACaptureRegion.element(QALocatorSpec(strategy: .testId, value: "heading-banner", matchCount: 1, ambiguityResolved: true))
    draft.expectation = .visual(QAVisualExpectation(referenceImagePNG: fixturePNG, approved: false, region: visualRegion))
    check(!draft.expectation.isMeasurable, "unapproved visual reference blocks expectation")

    draft.expectation = .visual(QAVisualExpectation(referenceImagePNG: fixturePNG, approved: true, approvedAt: now, region: visualRegion))
    check(draft.expectation.isMeasurable, "approved visual reference with valid PNG passes expectation")

    // Still blocked until setup command is provided
    check(!draft.canReplay, "missing setup command still blocks replay even with valid expectation")
    draft.setup.command = "true"
    check(draft.canReplay, "supplying non-interactive setup command unblocks replay")
    check(!draft.canExport, "unverified draft cannot export yet")

    // Non-reproduced verification outcomes keep export blocked
    let nonRepro: [QARegressionVerification.Outcome] = [
        .passedUnexpectedly(detail: "Passed on buggy"),
        .setupFailed(exitCode: 1, output: "failed"),
        .stepFailed(stepIndex: 0, stepDescription: "Click", error: "timeout"),
        .approvalBlocked(reason: "no approval"),
        .error("harness error")
    ]
    for outcome in nonRepro {
        draft.verification = QARegressionVerification(fingerprint: draft.fingerprint, outcome: outcome, verifiedAt: now, backendName: "test")
        check(!draft.canExport, "outcome \(outcome.summary) keeps export blocked")
        do {
            _ = try QARegressionExporter.generate(from: draft, requireVerified: true)
            check(false, "generate(requireVerified: true) must throw for non-reproduced outcome")
        } catch let error as QARegressionExportError {
            if case .blocked = error { /* expected */ } else { check(false, "expected .blocked error") }
        }
    }

    // Matching reproducedFailure unlocks export
    let verifiedFP = draft.fingerprint
    draft.verification = QARegressionVerification(
        fingerprint: verifiedFP,
        outcome: .reproducedFailure(detail: "Visual mismatch 42%"),
        verifiedAt: now,
        backendName: "playwright"
    )
    check(draft.isVerifiedForCurrentDraft && draft.canExport, "reproducedFailure with matching fingerprint unlocks export")

    // Any edit after verification invalidates fingerprint and re-blocks export
    draft.setup.command = "echo updated"
    check(draft.fingerprint != verifiedFP && !draft.isVerifiedForCurrentDraft && !draft.canExport, "editing setup command after verification invalidates verification and blocks export")
    draft.setup.command = "true"
    check(draft.isVerifiedForCurrentDraft && draft.canExport, "restoring exact state matches fingerprint again")

    draft.steps[1].description = "Edited click"
    check(!draft.isVerifiedForCurrentDraft && !draft.canExport, "editing a step after verification blocks export")
}

// 5. Production approval validation in Swift
do {
    let target = "https://Prod.Example.com/api/orders/"
    let changes = ["setup:Seed production fixture", "browserStep:Step 2: Click submit"]
    let localApp = QARegressionApproval.make(for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: target, intendedChanges: changes), at: now)
    check(QARegressionApproval.validate(localApp, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: "https://prod.example.com/api/orders", intendedChanges: changes)).isApproved, "Swift local approval passes on matching run/target/changes")
    check(!QARegressionApproval.validate(nil, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: target, intendedChanges: changes)).isApproved, "Swift blocks nil approval")
    check(!QARegressionApproval.validate(localApp, for: QARegressionApprovalScope(mode: .local, runID: "run-2", target: target, intendedChanges: changes)).isApproved, "Swift blocks wrong runID")
    check(!QARegressionApproval.validate(localApp, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: "https://other.example.com", intendedChanges: changes)).isApproved, "Swift blocks wrong target")
    check(!QARegressionApproval.validate(localApp, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: target, intendedChanges: ["setup:Other"])).isApproved, "Swift blocks wrong intendedChanges")

    var unconfirmed = localApp
    unconfirmed.confirmed = false
    check(!QARegressionApproval.validate(unconfirmed, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: target, intendedChanges: changes)).isApproved, "Swift blocks confirmed == false")

    var tampered = localApp
    tampered.changesHash = String(repeating: "0", count: 64)
    check(!QARegressionApproval.validate(tampered, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: target, intendedChanges: changes)).isApproved, "Swift blocks tampered changesHash")

    let ciApp = QARegressionApproval.make(for: QARegressionApprovalScope(mode: .ci, runID: "ci-77", target: target, intendedChanges: changes), approver: "Alice", at: now)
    check(QARegressionApproval.validate(ciApp, for: QARegressionApprovalScope(mode: .ci, runID: "ci-77", target: target, intendedChanges: changes), authorizedCIApprovers: ["alice", "bob"]).isApproved, "Swift CI approval passes with authorized approver (case-insensitive)")
    check(!QARegressionApproval.validate(ciApp, for: QARegressionApprovalScope(mode: .ci, runID: "ci-77", target: target, intendedChanges: changes), authorizedCIApprovers: ["bob"]).isApproved, "Swift CI approval blocks unauthorized approver")
    check(!QARegressionApproval.validate(ciApp, for: QARegressionApprovalScope(mode: .ci, runID: "ci-77", target: target, intendedChanges: changes), authorizedCIApprovers: []).isApproved, "Swift CI approval blocks empty authorized set")
    check(!QARegressionApproval.validate(localApp, for: QARegressionApprovalScope(mode: .ci, runID: "run-1", target: target, intendedChanges: changes), authorizedCIApprovers: ["alice"]).isApproved, "Swift CI rejects local-mode approval")
}

// 6. Full QARegressionExporter.generate + write + QAVisualDiff + bundle checks
do {
    let scenario = makeWebScenario(target: WebTarget(kind: .production, url: "https://prod.example.com/checkout"))
    let finding = makeFinding()
    var draft = QARegressionDraft.make(
        finding: finding,
        run: QARunRecord(id: "run-export-1", scenarioID: scenario.id, targetID: "t1", targetKind: .production, selected: ["open>submit>verify"], startedAt: now),
        scenario: scenario,
        linkedBugID: "BUG-496",
        linkedBugPath: "docs/bugs/BUG-496.md"
    )
    draft.setup = QAExternalSetup(
        required: true,
        reason: "Seed checkout state",
        command: "node scripts/seed.mjs",
        workingDirectory: ".",
        changesProductionData: true,
        productionChangeSummary: "Seed production verification record",
        maintainer: "Project team"
    )
    draft.steps = [
        QARecordedStep(id: "s1", kind: .navigate, description: "Open checkout", value: "https://prod.example.com/checkout", changesData: .no),
        QARecordedStep(id: "s2", kind: .fill, description: "Enter API token", locator: QALocatorSpec(strategy: .testId, value: "api-token", matchCount: 1, ambiguityResolved: true), value: "", valueKind: .envVar, envVarName: "QA_API_TOKEN", secretRedacted: true, changesData: .no),
        QARecordedStep(id: "s3", kind: .click, description: "Upload avatar", locator: QALocatorSpec(strategy: .testId, value: "avatar-input", matchCount: 1, ambiguityResolved: true), value: QATestImage.fileName, valueKind: .fileUpload, changesData: .no),
        QARecordedStep(id: "s4", kind: .click, description: "Submit checkout", locator: QALocatorSpec(strategy: .role, value: "Submit", role: "button", matchCount: 1, ambiguityResolved: true), changesData: .yes)
    ]
    draft.expectation = .behavioral(QABehavioralAssertion(
        kind: .hasText,
        locator: QALocatorSpec(strategy: .testId, value: "order-status", matchCount: 1, ambiguityResolved: true),
        expectedValue: "Confirmed"
    ))
    draft.testSlug = "checkout-confirmation"
    draft.verification = QARegressionVerification(
        fingerprint: draft.fingerprint,
        outcome: .reproducedFailure(detail: "Expected Confirmed, received Draft"),
        verifiedAt: now,
        backendName: "playwright"
    )

    check(draft.requiresProductionApproval && draft.canonicalProductionChanges.count == 2, "production draft tracks both setup and browserStep changes")
    let bundle = try QARegressionExporter.generate(from: draft, requireVerified: true)
    check(bundle.specFileName == "checkout-confirmation.spec.mjs", "generates slugged spec filename")
    check(bundle.requiredEnvVars == ["QA_API_TOKEN"], "collects required env vars")
    let names = Set(bundle.files.map(\.relativePath))
    check(names == Set([
        "checkout-confirmation.spec.mjs",
        "regression-runtime.mjs",
        "playwright.config.mjs",
        "run-local.mjs",
        "qa-test-image.png",
        "README.md"
    ]), "bundle includes spec, runtime, config, local runner, test upload image, and README")

    let spec = bundle.files.first { $0.relativePath == "checkout-confirmation.spec.mjs" }?.text ?? ""
    let readme = bundle.files.first { $0.relativePath == "README.md" }?.text ?? ""
    check(spec.contains("F-001") && spec.contains("BUG-496") && spec.contains("docs/bugs/BUG-496.md"), "spec links finding and bug")
    check(spec.contains(#"requiredEnv("QA_API_TOKEN")"#), "spec reads secret from env var")
    check(spec.contains("assertProductionApproval({ target: baseURL, targetKind, intendedChanges, phase: 'setup' })"), "spec gates mutating setup with production approval")
    check(spec.contains("assertProductionApproval({ target: baseURL, targetKind, intendedChanges, phase: 'browser-write' })"), "spec gates first mutating browser step with production approval")
    check(spec.contains("runRequiredSetup("), "spec invokes non-interactive setup command")
    check(readme.contains("BUG-496") && readme.contains("Project team") && readme.contains("node run-local.mjs") && readme.contains("CI=true"), "README documents bug link, maintainer, local & CI commands")

    // Verify extracted runtime/config/runner from Part 1 match Swift QARegressionExporter byte-for-byte
    let runtimeFromSwift = bundle.files.first { $0.relativePath == "regression-runtime.mjs" }?.text ?? ""
    let configFromSwift = bundle.files.first { $0.relativePath == "playwright.config.mjs" }?.text ?? ""
    let runnerFromSwift = bundle.files.first { $0.relativePath == "run-local.mjs" }?.text ?? ""
    let extractedRuntime = try String(contentsOf: tmpRoot.appendingPathComponent("regression-runtime.mjs"), encoding: .utf8)
    let extractedConfig = try String(contentsOf: tmpRoot.appendingPathComponent("playwright.config.mjs"), encoding: .utf8)
    let extractedRunner = try String(contentsOf: tmpRoot.appendingPathComponent("run-local.mjs"), encoding: .utf8)
    check(runtimeFromSwift == extractedRuntime, "extracted regression-runtime.mjs matches Swift QARegressionExporter byte-for-byte")
    check(configFromSwift == extractedConfig, "extracted playwright.config.mjs matches Swift QARegressionExporter byte-for-byte")
    check(runnerFromSwift == extractedRunner, "extracted run-local.mjs matches Swift QARegressionExporter byte-for-byte")

    // Write bundle inside allowedRoot; reject outside allowedRoot & traversal
    let allowedRoot = tmpRoot.appendingPathComponent("export-root", isDirectory: true)
    let targetDir = allowedRoot.appendingPathComponent("tests/qa-regression/checkout", isDirectory: true)
    let specURL = try QARegressionExporter.write(bundle, to: targetDir, allowedRoot: allowedRoot)
    check(FileManager.default.fileExists(atPath: specURL.path), "writes bundle atomically inside allowedRoot")

    let outsideDir = tmpRoot.appendingPathComponent("outside-root", isDirectory: true)
    do {
        _ = try QARegressionExporter.write(bundle, to: outsideDir, allowedRoot: allowedRoot)
        check(false, "write must reject destination outside allowedRoot")
    } catch let err as QARegressionExportError {
        if case .invalidDestination = err { check(true, "write rejects destination outside allowedRoot") }
        else { check(false, "expected invalidDestination error") }
    }

    var traversalBundle = bundle
    traversalBundle.files.append(QARegressionExportFile(relativePath: "../escape.txt", data: Data("nope".utf8)))
    do {
        _ = try QARegressionExporter.write(traversalBundle, to: targetDir, allowedRoot: allowedRoot)
        check(false, "write must reject path traversal")
    } catch let err as QARegressionExportError {
        if case .invalidDestination = err { check(true, "write rejects path traversal relativePath") }
        else { check(false, "expected invalidDestination for traversal") }
    }

    // Visual bundle & QAVisualDiff
    let fixturePNG = try Data(contentsOf: repoRoot.appendingPathComponent("Tests/Fixtures/qa-regression/expected-heading.png"))
    let sz = QAVisualDiff.imageSize(of: fixturePNG)
    check(sz?.width == 320 && sz?.height == 80, "QAVisualDiff reads expected-heading.png as 320x80")
    let cropped = QAVisualDiff.cropPNG(fixturePNG, x: 0, y: 0, width: 140, height: 80)!
    let dimRes = QAVisualDiff.compare(actualPNG: cropped, referencePNG: fixturePNG, tolerance: QAVisualTolerance(maxDiffPixelRatio: 0.02, threshold: 0.2))
    check(!dimRes.matched && dimRes.diffRatio == 1.0 && dimRes.actualWidth == 140 && dimRes.referenceWidth == 320, "QAVisualDiff detects dimension mismatch cleanly")

    let selfRes = QAVisualDiff.compare(actualPNG: fixturePNG, referencePNG: fixturePNG, tolerance: QAVisualTolerance(maxDiffPixelRatio: 0.0, maxDiffPixels: 0, threshold: 0.0))
    check(selfRes.matched && selfRes.diffPixels == 0, "QAVisualDiff matches identical PNG at zero tolerance")

    var visualDraft = QARegressionDraft.make(
        finding: makeFinding(),
        run: QARunRecord(id: "run-vis-1", scenarioID: scenario.id, targetID: "t1", targetKind: .local, selected: ["open>submit>verify"], startedAt: now),
        scenario: makeWebScenario(target: WebTarget(url: "http://127.0.0.1:4123/visual"))
    )
    visualDraft.steps = [QARecordedStep(id: "v1", kind: .navigate, value: "http://127.0.0.1:4123/visual")]
    visualDraft.expectation = .visual(QAVisualExpectation(
        referenceFileName: "reference.png",
        referenceImagePNG: fixturePNG,
        approved: true,
        approvedAt: now,
        region: .element(QALocatorSpec(strategy: .testId, value: "heading-banner", matchCount: 1, ambiguityResolved: true)),
        rendering: QARenderingSettings(),
        tolerance: QAVisualTolerance(maxDiffPixelRatio: 0.02, threshold: 0.2)
    ))
    visualDraft.verification = QARegressionVerification(
        fingerprint: visualDraft.fingerprint,
        outcome: .reproducedFailure(detail: "Clipped banner"),
        verifiedAt: now,
        backendName: "playwright"
    )
    let visBundle = try QARegressionExporter.generate(from: visualDraft, requireVerified: true)
    let exportedRef = visBundle.files.first { $0.relativePath == "reference.png" }?.data
    check(exportedRef != nil && QAVisualDiff.compare(actualPNG: exportedRef!, referencePNG: fixturePNG, tolerance: QAVisualTolerance(maxDiffPixelRatio: 0, maxDiffPixels: 0, threshold: 0)).matched, "visual bundle writes pixel-identical normalized reference.png")
}

// 7. Emit Swift<->Node parity vectors for Node verification
do {
    struct ParityCase: Encodable {
        var rawTarget: String
        var intendedChanges: [String]
        var normalizedTarget: String
        var changesHash: String
    }
    let inputs: [(String, [String])] = [
        ("HTTPS://Prod.Example.COM/app///#frag", ["setup:Seed record", "browserStep:Step 2: Click save"]),
        ("https://user:pass@App.Example.com:8443/v1/items?sort=asc", ["  browserStep:Submit  "]),
        ("http://127.0.0.1:4123/prod-setup", ["setup:Seed production verification record", "browserStep:Step 2: Submit production change"]),
        ("https://Example.COM/", [])
    ]
    let cases = inputs.map { raw, changes in
        ParityCase(
            rawTarget: raw,
            intendedChanges: changes,
            normalizedTarget: QARegressionApproval.normalizeTarget(raw),
            changesHash: QARegressionApproval.changesHash(target: raw, intendedChanges: changes)
        )
    }
    let data = try JSONEncoder().encode(cases)
    try data.write(to: tmpRoot.appendingPathComponent("parity-vectors.json"))
    check(true, "emitted Swift parity vectors for Node cross-check")
}

print("Swift domain checks passed: \(passed)")
