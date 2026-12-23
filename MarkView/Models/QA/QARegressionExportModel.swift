import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// Main-actor view model driving step review, locator disambiguation, measurable behavioral or approved
// regional visual expectation setup, non-interactive external setup, single-use per-run production
// approval, pre-export verification on the buggy revision, and standalone Playwright bundle export.

/// The finding a regression test is made from, with the run and scenario it was found in.
struct QARegressionOrigin {
    var finding: QAFinding
    var run: QARunRecord
    var scenario: QAScenario
    /// The picture of the finding, from which a visual reference can be cut.
    var findingFrameURL: URL?
}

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
    /// Also set by the expectation editing (`QARegressionExportModel+Expectation.swift`).
    @Published var exportError: String?
    @Published private(set) var exportedBundle: QARegressionExportBundle?

    let findingFrameURL: URL?
    let projectRoot: URL?

    private let bugFiler: QABugFiler?
    private let replayEngine: QARegressionReplayEngine
    private let onExported: ((String) -> Void)?
    private let tasks = TaskBag()
    /// What was entered for the expectation mode that is not selected, so switching back restores it.
    var savedBehavioral = QABehavioralAssertion()
    var savedVisual = QAVisualExpectation()

    init(
        origin: QARegressionOrigin,
        projectRoot: URL?,
        bugFiler: QABugFiler?,
        replayEngine: QARegressionReplayEngine = QARegressionReplayEngine(),
        onExported: ((String) -> Void)? = nil
    ) {
        self.draft = QARegressionDraft.make(finding: origin.finding, run: origin.run, scenario: origin.scenario)
        self.projectRoot = projectRoot
        self.bugFiler = bugFiler
        self.findingFrameURL = origin.findingFrameURL
        self.replayEngine = replayEngine
        self.onExported = onExported
        self.savedVisual.rendering = draft.rendering
        lookupLinkedBug(runID: origin.run.id, findingID: origin.finding.id)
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
        do {
            return try QARegressionExporter.generate(from: draft, requireVerified: false)
        } catch {
            // A draft that is not complete yet has no preview; the view shows what is missing from the draft itself.
            AppLog.app.debug("QA export preview not generated: \(error.localizedDescription)")
            return nil
        }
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
        let approval = confirmed ? Self.localApproval(for: snapshotDraft, runID: runID) : nil
        let environment = replayEnvironment()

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

    /// The person's confirmation as an approval of this one run; nil when the draft needs none.
    private static func localApproval(for draft: QARegressionDraft, runID: String) -> QARegressionApproval? {
        guard draft.requiresProductionApproval else { return nil }
        return QARegressionApproval.make(
            for: QARegressionApprovalScope(
                mode: .local,
                runID: runID,
                target: draft.targetURL,
                intendedChanges: draft.canonicalProductionChanges
            ),
            confirmed: true
        )
    }

    /// The environment variables of a replay: what the person typed, else what the process inherited for a required name.
    private func replayEnvironment() -> [String: String] {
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
        return environment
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
                    // The wait for a filing in progress is best effort: docs/bugs is scanned directly below.
                    AppLog.app.debug("QA bug filing could not be awaited: \(error.localizedDescription)")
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
