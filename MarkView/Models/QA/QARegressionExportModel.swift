import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// Main-actor view model driving step review, locator disambiguation, measurable behavioral or approved
// regional visual expectation setup, non-interactive external setup, single-use per-run production
// approval, pre-export verification on the buggy revision, and standalone Playwright bundle export.

@MainActor
final class QARegressionExportModel: ObservableObject {
    enum ExpectationMode: String, CaseIterable, Identifiable, Equatable, Sendable {
        case none
        case behavioral
        case visual

        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: return "None (keep in QA feed)"
            case .behavioral: return "Behavioral / DOM Assertion"
            case .visual: return "Visual Reference Screenshot"
            }
        }
    }

    @Published var draft: QARegressionDraft {
        didSet {
            let targetChanged = QARegressionApproval.normalizeTarget(oldValue.targetURL)
                != QARegressionApproval.normalizeTarget(draft.targetURL)
                || oldValue.targetKind != draft.targetKind
            let changesChanged = oldValue.canonicalProductionChanges != draft.canonicalProductionChanges
            if (targetChanged || changesChanged), productionConfirmedForPendingRun {
                productionConfirmedForPendingRun = false
            }
            if oldValue.fingerprint != draft.fingerprint {
                exportError = nil
            }
        }
    }

    @Published private(set) var isReplaying = false
    @Published private(set) var replayProgress: String = ""
    /// In-memory only for credential environment variables during pre-export replay — never persisted or written to exported files.
    @Published var replayEnvValues: [String: String] = [:]
    @Published private(set) var pendingProductionRunID: String = UUID().uuidString {
        didSet {
            if oldValue != pendingProductionRunID, productionConfirmedForPendingRun {
                productionConfirmedForPendingRun = false
            }
        }
    }
    @Published var productionConfirmedForPendingRun: Bool = false
    @Published private(set) var exportedSpecURL: URL?
    @Published private(set) var exportError: String?
    @Published private(set) var exportedBundle: QARegressionExportBundle?

    let findingFrameURL: URL?
    let projectRoot: URL?

    private let bugFiler: QABugFiler?
    private let replayEngine: QARegressionReplayEngine
    private let onExported: ((String) -> Void)?
    private let tasks = TaskBag()
    private var savedBehavioral = QABehavioralAssertion()
    private var savedVisual = QAVisualExpectation()

    init(
        finding: QAFinding,
        run: QARunRecord,
        scenario: QAScenario,
        projectRoot: URL?,
        bugFiler: QABugFiler?,
        findingFrameURL: URL?,
        replayEngine: QARegressionReplayEngine = QARegressionReplayEngine(),
        onExported: ((String) -> Void)? = nil
    ) {
        self.draft = QARegressionDraft.make(finding: finding, run: run, scenario: scenario)
        self.projectRoot = projectRoot
        self.bugFiler = bugFiler
        self.findingFrameURL = findingFrameURL
        self.replayEngine = replayEngine
        self.onExported = onExported
        self.savedVisual.rendering = draft.rendering
        lookupLinkedBug(runID: run.id, findingID: finding.id)
    }

    /// Cancels any active background bug-link lookup or pre-export replay task.
    func cancel() {
        tasks.cancelAll()
        isReplaying = false
        replayProgress = ""
    }

    // MARK: - Computed state

    var expectationMode: ExpectationMode {
        switch draft.expectation {
        case .none: return .none
        case .behavioral: return .behavioral
        case .visual: return .visual
        }
    }

    var previewBundle: QARegressionExportBundle? {
        try? QARegressionExporter.generate(from: draft, requireVerified: false)
    }

    var requiredEnvVars: [String] {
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

    var canStartReplay: Bool {
        guard !isReplaying, draft.canReplay else { return false }
        if draft.requiresProductionApproval {
            return productionConfirmedForPendingRun
        }
        return true
    }

    var exportedSpecRelativePath: String? {
        guard let exportedSpecURL else { return nil }
        if let projectRoot, let relative = ProjectPaths.relativePath(of: exportedSpecURL, under: projectRoot) {
            return relative
        }
        return exportedSpecURL.path
    }

    // MARK: - Step editing & ambiguity resolution

    func updateStep(at index: Int, _ mutate: (inout QARecordedStep) -> Void) {
        guard draft.steps.indices.contains(index) else { return }
        let oldChanges = draft.canonicalProductionChanges
        mutate(&draft.steps[index])
        if draft.canonicalProductionChanges != oldChanges {
            productionConfirmedForPendingRun = false
        }
    }

    func selectCandidate(_ candidate: QALocatorCandidate, forStepAt index: Int) {
        updateStep(at: index) { step in
            var locator = step.locator ?? QALocatorSpec()
            locator.select(candidate)
            step.locator = locator
        }
    }

    func resolveAmbiguity(forStepAt index: Int, nth: Int?) {
        updateStep(at: index) { step in
            guard var locator = step.locator else { return }
            locator.nth = nth.map { max(0, $0) }
            locator.ambiguityResolved = true
            step.locator = locator
        }
    }

    func addStep() {
        let nextNumber = draft.steps.count + 1
        let step = QARecordedStep(
            id: "manual-\(UUID().uuidString.prefix(8))",
            time: (draft.steps.last?.time ?? 0) + 0.1,
            branch: draft.branchID ?? "",
            node: nil,
            actor: draft.steps.last?.actor,
            app: draft.finding.app,
            kind: .click,
            description: "Step \(nextNumber)",
            pageURL: draft.targetURL,
            locator: QALocatorSpec(strategy: .role, value: "", role: "button"),
            value: "",
            valueKind: .plain,
            changesData: .no,
            source: .manual
        )
        draft.steps.append(step)
    }

    func removeStep(at index: Int) {
        guard draft.steps.indices.contains(index) else { return }
        draft.steps.remove(at: index)
    }

    func moveStep(from source: Int, to destination: Int) {
        guard draft.steps.indices.contains(source),
              destination >= 0, destination < draft.steps.count,
              source != destination else { return }
        let item = draft.steps.remove(at: source)
        draft.steps.insert(item, at: destination)
    }

    // MARK: - Measurable expectation editing

    func setExpectationMode(_ mode: ExpectationMode) {
        guard mode != expectationMode else { return }
        switch draft.expectation {
        case .behavioral(let assertion):
            savedBehavioral = assertion
        case .visual(let visual):
            savedVisual = visual
        case .none:
            break
        }
        switch mode {
        case .none:
            draft.expectation = .none
        case .behavioral:
            draft.expectation = .behavioral(savedBehavioral)
        case .visual:
            if savedVisual.referenceImagePNG == nil {
                savedVisual.rendering = draft.rendering
            }
            draft.expectation = .visual(savedVisual)
        }
    }

    func updateBehavioralAssertion(_ mutate: (inout QABehavioralAssertion) -> Void) {
        var assertion: QABehavioralAssertion
        if case .behavioral(let current) = draft.expectation {
            assertion = current
        } else {
            assertion = savedBehavioral
        }
        mutate(&assertion)
        savedBehavioral = assertion
        draft.expectation = .behavioral(assertion)
    }

    func updateVisualExpectation(_ mutate: (inout QAVisualExpectation) -> Void) {
        var visual: QAVisualExpectation
        if case .visual(let current) = draft.expectation {
            visual = current
        } else {
            visual = savedVisual
        }
        mutate(&visual)
        savedVisual = visual
        draft.expectation = .visual(visual)
    }

    func setVisualReferenceImage(_ data: Data, sourcePath: String) {
        guard let normalized = QAVisualDiff.normalizePNG(data) else {
            exportError = "The selected image could not be decoded as a valid PNG or JPEG."
            return
        }
        var visual: QAVisualExpectation
        if case .visual(let current) = draft.expectation {
            visual = current
        } else {
            visual = savedVisual
        }
        visual.referenceImagePNG = normalized
        visual.sourceImagePath = sourcePath
        visual.approved = false
        visual.approvedAt = nil
        savedVisual = visual
        draft.expectation = .visual(visual)
        exportError = nil
    }

    func cropFindingFrameAsReference(x: Int, y: Int, width: Int, height: Int) {
        guard let findingFrameURL else {
            exportError = "No finding screenshot is available to crop."
            return
        }
        guard let data = try? Data(contentsOf: findingFrameURL),
              let cropped = QAVisualDiff.cropPNG(data, x: x, y: y, width: width, height: height) else {
            exportError = "Could not crop the finding screenshot with region (\(x), \(y), \(width)x\(height))."
            return
        }
        var visual: QAVisualExpectation
        if case .visual(let current) = draft.expectation {
            visual = current
        } else {
            visual = savedVisual
        }
        visual.referenceImagePNG = cropped
        visual.sourceImagePath = findingFrameURL.path
        visual.region = .clip(x: x, y: y, width: width, height: height)
        visual.approved = false
        visual.approvedAt = nil
        savedVisual = visual
        draft.expectation = .visual(visual)
        exportError = nil
    }

    func setVisualReferenceApproved(_ approved: Bool) {
        guard case .visual(var visual) = draft.expectation else { return }
        if approved && (visual.referenceImagePNG == nil || visual.referenceImagePNG?.isEmpty == true) {
            visual.approved = false
            visual.approvedAt = nil
        } else {
            visual.approved = approved
            visual.approvedAt = approved ? Date() : nil
        }
        savedVisual = visual
        draft.expectation = .visual(visual)
    }

    // MARK: - Per-run production approval & pre-export verification

    func resetProductionApprovalForFreshRun() {
        pendingProductionRunID = UUID().uuidString
        productionConfirmedForPendingRun = false
    }

    func startReplay() {
        let runID = pendingProductionRunID
        let confirmed = productionConfirmedForPendingRun
        // Immediately rotate run ID and clear confirmation so approval is strictly single-use per run (DEC-016).
        pendingProductionRunID = UUID().uuidString
        productionConfirmedForPendingRun = false

        let snapshotDraft = draft
        let approval: QARegressionApproval?
        if snapshotDraft.requiresProductionApproval && confirmed {
            approval = QARegressionApproval.make(
                mode: .local,
                runID: runID,
                target: snapshotDraft.targetURL,
                intendedChanges: snapshotDraft.canonicalProductionChanges,
                confirmed: true
            )
        } else {
            approval = nil
        }

        var environment: [String: String] = [:]
        for name in requiredEnvVars {
            if let typed = replayEnvValues[name], !typed.isEmpty {
                environment[name] = typed
            } else if let inherited = ProcessInfo.processInfo.environment[name], !inherited.isEmpty {
                environment[name] = inherited
            }
        }
        for (key, value) in replayEnvValues where !value.isEmpty && environment[key] == nil {
            environment[key] = value
        }

        let replayRoot = projectRoot ?? FileManager.default.temporaryDirectory
        let options = QARegressionReplayOptions(
            projectRoot: replayRoot,
            runID: runID,
            approvalMode: .local,
            approval: approval,
            environment: environment
        )

        exportError = nil
        isReplaying = true
        replayProgress = "Starting replay…"

        let engine = replayEngine
        tasks.store(Task { [weak self] in
            let result = await engine.verify(snapshotDraft, options: options) { [weak self] message in
                Task { @MainActor [weak self] in
                    self?.replayProgress = message
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.draft.verification = result
            self.isReplaying = false
            self.replayProgress = result.outcome.summary
            self.productionConfirmedForPendingRun = false
        }, for: "replay")
    }

    func stopReplay() {
        tasks.cancel(key: "replay")
        isReplaying = false
        replayProgress = "Replay cancelled."
    }

    // MARK: - Export

    func exportTest() {
        guard let projectRoot else {
            exportError = "Open a project folder before exporting a Playwright regression test."
            return
        }
        let cleanRelativeDir = draft.exportRelativeDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRelativeDir.isEmpty,
              !cleanRelativeDir.hasPrefix("/"),
              !cleanRelativeDir.hasPrefix("~"),
              !cleanRelativeDir.contains("\\"),
              !cleanRelativeDir.split(separator: "/").contains("..") else {
            exportError = "Export directory must be a relative path inside the project folder."
            return
        }

        do {
            let bundle = try QARegressionExporter.generate(from: draft, requireVerified: true)
            let destDir = projectRoot.appendingPathComponent(cleanRelativeDir, isDirectory: true)
            let specURL = try QARegressionExporter.write(bundle, to: destDir, allowedRoot: projectRoot)
            exportedSpecURL = specURL
            exportedBundle = bundle
            exportError = nil
            let relativeSpecPath = ProjectPaths.relativePath(of: specURL, under: projectRoot)
                ?? "\(cleanRelativeDir)/\(bundle.specFileName)"
            onExported?(relativeSpecPath)
        } catch {
            exportError = error.localizedDescription
        }
    }

    // MARK: - Linked bug lookup

    private func lookupLinkedBug(runID: String, findingID: String) {
        guard let projectRoot else { return }
        let key = QABugDrafts.key(run: runID, finding: findingID)
        let filer = bugFiler
        let bugsFolder = projectRoot.appendingPathComponent("docs/bugs", isDirectory: true)

        tasks.store(Task { [weak self] in
            if let filer {
                do {
                    _ = try await filer.allFiledKeys()
                } catch {
                    // Best-effort wait for any in-flight filing; still scan docs/bugs directly below.
                }
            }
            guard !Task.isCancelled else { return }
            let resolved = await Task.detached(priority: .utility) { () -> (id: String, path: String?)? in
                guard let filed = try? QABugIndex.filedBugs(in: bugsFolder, keys: [key]),
                      let bugID = filed[key], !bugID.isEmpty else {
                    return nil
                }
                let fileURL = try? QABugIndex.file(forKey: key, in: bugsFolder)
                let relative = fileURL.flatMap { ProjectPaths.relativePath(of: $0, under: projectRoot) }
                return (bugID, relative)
            }.value
            guard !Task.isCancelled, let self, let resolved else { return }
            self.draft.linkedBugID = resolved.id
            self.draft.linkedBugPath = resolved.path
        }, for: "bug-link")
    }
}
