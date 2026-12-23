import Foundation
import MarkViewCore

/// Manages Code Organism snapshots, persistent layouts, OpenTelemetry trace recordings,
/// two-trace comparisons, and bound-snapshot source resolution for an X-Ray tab.
@MainActor
final class CodeOrganismStore {
    private enum StoreError: LocalizedError, Sendable {
        case recordingNotFound(String)

        var errorDescription: String? {
            switch self {
            case .recordingNotFound(let id):
                return "Recording '\(id)' was not found."
            }
        }
    }

    struct CommitSummary: Codable, Equatable, Sendable {
        var sha: String
        var shortSha: String
        var subject: String
        var date: Date
    }

    struct BranchSummary: Codable, Equatable, Sendable {
        var name: String
        var sha: String
        var shortSha: String
        var isCurrent: Bool
        var isRemote: Bool
    }

    struct ComparisonPayload: Encodable, Sendable {
        // The source facts are identical. Send a second placement only if the
        // project boundaries changed between the two imports.
        struct Placement: Encodable, Sendable {
            let groups: [OrganismOrganGroup]
            let boundaries: OrganismBoundaries
            let layout: OrganismLayoutSnapshot
        }
        var placementB: Placement?
        var snapshotId: String
        var recordingA: OrganismImportedRecording
        var recordingB: OrganismImportedRecording
        var totalDurationMs: Double
        var pairs: [OrganismSpanComparisonPair]
        var onlyInA: [OrganismUnpairedSpan]
        var onlyInB: [OrganismUnpairedSpan]
        var divergences: [OrganismComparisonDivergence]

        init(comparison: OrganismTraceComparison, recordingA: OrganismImportedRecording, recordingB: OrganismImportedRecording) {
            self.snapshotId = comparison.snapshotId
            self.recordingA = recordingA
            self.recordingB = recordingB
            self.totalDurationMs = comparison.totalDurationMs
            self.pairs = comparison.pairs
            self.onlyInA = comparison.onlyInA
            self.onlyInB = comparison.onlyInB
            self.divergences = comparison.divergences
        }
    }

    struct BoundaryPreview: Encodable, Sendable {
        let token: String
        let groups: [OrganismOrganGroup]
        let reviews: [OrganismBoundaries.Review]
    }

    struct State: Encodable, Sendable {
        var boundaryPreview: BoundaryPreview?
        var loading = false
        var building = false
        var importing = false
        var liveMode = true
        var includeTestsAndDocs = false
        var activeGitRef: String?
        var error: String?
        var status: String?
        var repoRoot: String?
        var folderScope: String?
        var currentSnapshotId: String?
        var model: OrganismProgramModel?
        var layout: OrganismLayoutSnapshot?
        var snapshots: [OrganismSnapshotSummary] = []
        var branches: [BranchSummary] = []
        var recentCommits: [CommitSummary] = []
        var recordings: [OrganismRecordingSummary] = []
        var activeRecording: OrganismImportedRecording?
        var comparison: ComparisonPayload?
        var revisionDiff: OrganismRevisionDiff?
        var mappings: OrganismMappingTable?
    }

    /// The files of the loaded snapshot whose text holds a query. It travels apart from `State`, which carries the
    /// whole model: a search must not send the model again.
    struct ContentSearchPayload: Encodable, Sendable {
        var snapshotId: String
        var query: String
        var hits: [OrganismContentSearch.Hit]
        var truncated: Bool
        var error: String?
    }

    private weak var host: ArchitectureHost?
    private let tasks = TaskBag()
    @Published private(set) var contentSearchRevision = 0
    private(set) var contentSearch: ContentSearchPayload?
    /// The file texts of the snapshot last searched, kept so that the next query does not read the repository again.
    private var contentSearchTexts: (key: String, texts: [String: String])?
    private var generation = 0
    /// Unfiltered repository-level artifact currently loaded; folder scope filters this without changing repository coordinates.
    private var activeArtifact: OrganismSnapshotArtifact?
    private var activeRepoRoot: URL?
    private var pendingBoundary: OrganismSnapshotArtifact?
    @Published private(set) var revision = 0
    private(set) var state = State()

    /// The editor applies the folder filter to one repository model. Retain its scoped
    /// layout and presentation, while allowing each count to disclose the full denominator.
    var editorState: State {
        var payload = scopedEditorState
        if let scenarios = host?.snapshot?.processGraphs, !scenarios.isEmpty {
            payload.model?.anatomy?.sites?.bindProcesses(scenarios)
        }
        return payload
    }

    private var scopedEditorState: State {
        guard state.folderScope != nil, var repository = activeArtifact?.model,
              repository.snapshotId == state.currentSnapshotId else { return state }
        if let scoped = state.model?.anatomy {
            repository.anatomy?.profile = scoped.profile
            repository.anatomy?.vitalFlows = scoped.vitalFlows
            repository.anatomy?.security = scoped.security
        }
        var payload = state
        payload.model = repository
        return payload
    }

    init(host: ArchitectureHost) {
        self.host = host
    }

    func reportUnavailableSource() {
        state.error = "Source unavailable in the selected snapshot."
        revision += 1
    }

    func reset() {
        generation += 1
        tasks.cancelAll()
        activeArtifact = nil
        pendingBoundary = nil
        activeRepoRoot = nil
        contentSearch = nil
        contentSearchTexts = nil
        state = State()
        revision += 1
    }

    /// Only the artifact previewed in this window can be committed. Never accept a
    /// replacement model, group IDs for new organs, or a storage path from the page.
    @discardableResult
    func changeBoundary(
        snapshotId: String, token: String, edit: OrganismBoundaryRules.Edit? = nil, root: URL
    ) -> Task<Void, Never>? {
        let repo = resolveContext(fallbackRoot: root).repoRoot
        guard !state.building, !state.loading, !state.importing, state.activeRecording == nil, state.comparison == nil,
              let current = activeArtifact, let base = current.model.boundaries, activeRepoRoot == repo,
              current.model.snapshotId == snapshotId,
              token == (edit == nil ? pendingBoundary?.model.boundaries?.token : base.token) else {
            state.error = OrganismBoundaryRules.Problem.stale.localizedDescription
            revision += 1
            return nil
        }
        let pending = pendingBoundary
        let ticket = generation
        state.error = nil
        let task = Task<Void, Never> { [weak self] in
            do {
                let next = try await Task.detached(priority: .userInitiated) {
                    if let edit {
                        let rules = try base.document.editing(edit, in: current.model)
                        return try OrganismBoundaries.resolving(rules, on: current)
                    }
                    guard let pending, let rules = pending.model.boundaries?.document else {
                        throw OrganismBoundaryRules.Problem.stale
                    }
                    try OrganismBoundaryStore.save(rules, replacing: base.document, in: repo)
                    return pending
                }.value
                guard let self, !Task.isCancelled, self.generation == ticket,
                      let result = next.model.boundaries else { return }
                if edit != nil {
                    self.pendingBoundary = next
                    self.state.boundaryPreview = BoundaryPreview(token: result.token, groups: next.model.anatomy?.organGroups ?? [],
                                                                reviews: result.reviews)
                } else {
                    var saved = next
                    if let camera = self.activeArtifact?.layout.camera { saved.layout.camera = camera }
                    self.pendingBoundary = nil
                    self.state.boundaryPreview = nil
                    self.activeArtifact = saved
                    let scoped = OrganismAnatomyLayout.applyFolderScope(
                        model: saved.model, layout: saved.layout, folderPath: self.state.folderScope
                    )
                    self.state.model = scoped.model
                    self.state.layout = scoped.layout
                    self.state.status = "Boundary rules saved for " + snapshotId
                }
                self.revision += 1
            } catch {
                guard let self, !Task.isCancelled, self.generation == ticket else { return }
                self.pendingBoundary = nil
                self.state.boundaryPreview = nil
                self.state.error = error.localizedDescription
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-boundary")
        return task
    }

    // MARK: - Search Inside Files

    /// Find the files of the loaded snapshot whose text holds `query`. An empty query clears the result.
    func searchContent(query: String, root: URL) {
        tasks.cancel(key: "organism-content-search")
        guard let model = activeArtifact?.model, query.count >= OrganismContentSearch.minimumQueryLength else {
            contentSearch = nil
            contentSearchRevision += 1
            return
        }
        let repoRoot = resolveContext(fallbackRoot: root).repoRoot
        let key = "\(repoRoot.path)|\(model.snapshotId)|\(model.createdAt.timeIntervalSince1970)"
        let cached = contentSearchTexts?.key == key ? contentSearchTexts?.texts : nil
        let paths = model.files.map(\.filePath)
        let snapshotId = model.snapshotId
        tasks.store(Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> (texts: [String: String]?, result: OrganismContentSearch.Result?) in
                guard let texts = cached ?? (try? OrganismContentSearch.loadTexts(for: model, repoRoot: repoRoot)) else {
                    return (nil, nil)
                }
                guard !Task.isCancelled else { return (texts, nil) }
                return (texts, OrganismContentSearch.search(query: query, files: texts, paths: paths))
            }.value
            guard let self else { return }
            if let texts = outcome.texts { self.contentSearchTexts = (key, texts) }
            guard !Task.isCancelled, self.activeArtifact?.model.snapshotId == snapshotId else { return }
            if let result = outcome.result {
                self.contentSearch = ContentSearchPayload(
                    snapshotId: snapshotId, query: result.query, hits: result.hits, truncated: result.truncated, error: nil
                )
            } else if outcome.texts == nil {
                self.contentSearch = ContentSearchPayload(
                    snapshotId: snapshotId, query: query, hits: [], truncated: false,
                    error: "The files of this snapshot could not be read."
                )
            } else {
                return
            }
            self.contentSearchRevision += 1
        }, for: "organism-content-search")
    }

    // MARK: - Build & Snapshot Navigation

    /// Build the living biological organism directly from local working-tree files by default (`DEC-013`, `DEC-014`),
    /// or build/restore a committed Git snapshot when `mode == "commit"` or a `gitRevision` is explicitly requested.
    @discardableResult
    func build(
        mode: String? = nil,
        gitRevision: String? = nil,
        includeTestsAndDocs: Bool = false,
        root: URL
    ) -> Task<Void, Never>? {
        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let folderScope = context.folderScope
        let entryHints = processEntryHints()
        let previousArtifact = activeArtifact
        let trimmedRev = gitRevision?.trimmingCharacters(in: .whitespacesAndNewlines)
        let useCommitMode = (mode == "commit") || (mode == nil && trimmedRev?.isEmpty == false)
        generation += 1
        let ticket = generation
        state.building = true
        state.liveMode = !useCommitMode
        state.includeTestsAndDocs = includeTestsAndDocs
        state.activeGitRef = useCommitMode ? (trimmedRev ?? "HEAD") : nil
        state.revisionDiff = nil
        state.error = nil
        state.repoRoot = repoRoot.standardizedFileURL.path
        state.folderScope = folderScope
        if useCommitMode {
            let label = trimmedRev.map { $0.count > 12 ? String($0.prefix(8)) : $0 } ?? "HEAD"
            state.status = "Analyzing \(label)…"
        } else {
            state.status = "Analyzing live architecture…"
        }
        revision += 1

        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                if useCommitMode {
                    return Self.buildSnapshotOffMain(
                        repoRoot: repoRoot,
                        requestedRevision: trimmedRev,
                        includeTestsAndDocs: includeTestsAndDocs,
                        previousArtifact: previousArtifact,
                        processEntryHints: entryHints
                    )
                }
                return Self.buildLiveWorkspaceOffMain(
                    repoRoot: repoRoot,
                    includeTestsAndDocs: includeTestsAndDocs,
                    previousArtifact: previousArtifact,
                    processEntryHints: entryHints
                )
            }.value
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            self.state.building = false
            switch outcome {
            case .success(let loaded):
                self.applyLoadedSnapshot(
                    loaded.artifact,
                    repoRoot: repoRoot,
                    folderScope: folderScope,
                    snapshots: loaded.snapshots,
                    branches: loaded.branches,
                    commits: loaded.commits,
                    recordings: loaded.recordings,
                    mappings: loaded.mappings,
                    status: loaded.status,
                    activeGitRef: loaded.activeGitRef,
                    revisionDiff: nil,
                    keepRecordingsIfSameSnapshot: true
                )
            case .failure(let error):
                self.state.error = error.localizedDescription
                self.state.status = nil
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-build")
        return task
    }

    /// Compare a base Git revision (branch, PR ref, or commit) against a target revision (`"live"` / `nil` for local working tree,
    /// or another branch/commit) with identical production filtering and anatomical carry-forward layout (DEC-020).
    @discardableResult
    func compareRevisions(
        baseRevision: String?,
        targetRevision: String?,
        includeTestsAndDocs: Bool = false,
        root: URL
    ) -> Task<Void, Never>? {
        let trimmedBase = baseRevision?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let baseRef = trimmedBase, !baseRef.isEmpty else {
            state.revisionDiff = nil
            state.error = nil
            if let mod = state.model {
                let archetype = mod.anatomy?.profile.archetypeLabel ?? "Application"
                state.status = "\(archetype) · \(mod.modules.count) modules, \(mod.files.count) files"
            }
            revision += 1
            return nil
        }

        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let folderScope = context.folderScope
        let entryHints = processEntryHints()
        let trimmedTarget = targetRevision?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetRef = (trimmedTarget?.isEmpty == false && trimmedTarget != "live") ? trimmedTarget : nil

        generation += 1
        let ticket = generation
        state.building = true
        state.includeTestsAndDocs = includeTestsAndDocs
        state.error = nil
        state.repoRoot = repoRoot.standardizedFileURL.path
        state.folderScope = folderScope
        let shortBase = baseRef.count > 16 ? String(baseRef.prefix(8)) : baseRef
        let shortTarget = targetRef.map { $0.count > 16 ? String($0.prefix(8)) : $0 } ?? "Live Local"
        state.status = "Comparing \(shortBase) → \(shortTarget)…"
        revision += 1

        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.compareRevisionsOffMain(
                    repoRoot: repoRoot,
                    baseRevision: baseRef,
                    targetRevision: targetRef,
                    includeTestsAndDocs: includeTestsAndDocs,
                    processEntryHints: entryHints
                )
            }.value
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            self.state.building = false
            switch outcome {
            case .success(let loaded):
                self.applyLoadedSnapshot(
                    loaded.artifact,
                    repoRoot: repoRoot,
                    folderScope: folderScope,
                    snapshots: loaded.snapshots,
                    branches: loaded.branches,
                    commits: loaded.commits,
                    recordings: loaded.recordings,
                    mappings: loaded.mappings,
                    status: loaded.status,
                    activeGitRef: loaded.activeGitRef,
                    revisionDiff: loaded.revisionDiff,
                    keepRecordingsIfSameSnapshot: false
                )
            case .failure(let error):
                self.state.error = error.localizedDescription
                self.state.status = nil
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-build")
        return task
    }

    /// Reopen a persisted snapshot by identity, restoring its saved coordinates and camera (REQ-003).
    @discardableResult
    func selectSnapshot(snapshotId: String, root: URL) -> Task<Void, Never>? {
        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let folderScope = context.folderScope
        generation += 1
        let ticket = generation
        state.loading = true
        state.error = nil
        state.status = "Loading snapshot…"
        revision += 1

        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.loadSnapshotOffMain(snapshotId: snapshotId, repoRoot: repoRoot)
            }.value
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            self.state.loading = false
            switch outcome {
            case .success(let loaded):
                self.applyLoadedSnapshot(
                    loaded.artifact,
                    repoRoot: repoRoot,
                    folderScope: folderScope,
                    snapshots: loaded.snapshots,
                    branches: loaded.branches,
                    commits: loaded.commits,
                    recordings: loaded.recordings,
                    mappings: loaded.mappings,
                    status: loaded.status,
                    activeGitRef: loaded.activeGitRef,
                    revisionDiff: nil,
                    keepRecordingsIfSameSnapshot: true
                )
            case .failure(let error):
                self.state.error = error.localizedDescription
                self.state.status = nil
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-build")
        return task
    }

    /// Capture the current working tree (including untracked files) as a distinct local-edits snapshot (DEC-007).
    @discardableResult
    func captureLocalSnapshot(root: URL) -> Task<Void, Never>? {
        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let folderScope = context.folderScope
        let entryHints = processEntryHints()
        let previousArtifact = activeArtifact
        generation += 1
        let ticket = generation
        state.building = true
        state.error = nil
        state.status = "Capturing working tree snapshot…"
        revision += 1

        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.captureLocalSnapshotOffMain(
                    repoRoot: repoRoot,
                    previousArtifact: previousArtifact,
                    processEntryHints: entryHints
                )
            }.value
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            self.state.building = false
            switch outcome {
            case .success(let loaded):
                self.applyLoadedSnapshot(
                    loaded.artifact,
                    repoRoot: repoRoot,
                    folderScope: folderScope,
                    snapshots: loaded.snapshots,
                    branches: loaded.branches,
                    commits: loaded.commits,
                    recordings: loaded.recordings,
                    mappings: loaded.mappings,
                    status: loaded.status,
                    activeGitRef: loaded.activeGitRef,
                    revisionDiff: nil,
                    keepRecordingsIfSameSnapshot: true
                )
            case .failure(let error):
                self.state.error = error.localizedDescription
                self.state.status = nil
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-build")
        return task
    }

    /// Persist the updated 3D camera state for `snapshotId` without resetting geometry (REQ-003).
    @discardableResult
    func saveCamera(_ camera: OrganismCameraState, snapshotId: String, root: URL) -> Task<Void, Never>? {
        let repoRoot = resolveContext(fallbackRoot: root).repoRoot
        if activeArtifact?.model.snapshotId == snapshotId {
            activeArtifact?.layout.camera = camera
            state.layout?.camera = camera
        }
        // Live local workspace mode keeps camera in memory without creating disk snapshots (DEC-014).
        guard !snapshotId.hasPrefix("live:") else { return nil }
        let task = Task<Void, Never> {
            await Task.detached(priority: .utility) {
                do {
                    try OrganismStorage.updateCamera(camera, snapshotId: snapshotId, in: repoRoot)
                } catch {
                    AppLog.store.error("CodeOrganismStore.saveCamera failed: \(error.localizedDescription)")
                }
            }.value
        }
        tasks.store(task, for: "organism-camera")
        return task
    }

    // MARK: - Traces, Comparison & Project Mappings

    /// Import a local OTLP recording bundle folder (`manifest.json` + `spans.json` + optional `source/`).
    @discardableResult
    func importTrace(bundleURL: URL, root: URL) -> Task<Void, Never>? {
        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let folderScope = context.folderScope
        generation += 1
        let ticket = generation
        state.importing = true
        state.error = nil
        state.status = "Importing recording \(bundleURL.lastPathComponent)…"
        revision += 1

        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.importTraceOffMain(bundleURL: bundleURL, repoRoot: repoRoot)
            }.value
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            self.state.importing = false
            switch outcome {
            case .success(let imported):
                self.applyLoadedSnapshot(
                    imported.loaded.artifact,
                    repoRoot: repoRoot,
                    folderScope: folderScope,
                    snapshots: imported.loaded.snapshots,
                    branches: imported.loaded.branches,
                    commits: imported.loaded.commits,
                    recordings: imported.loaded.recordings,
                    mappings: imported.loaded.mappings,
                    status: "Imported \(imported.recording.name) (\(imported.recording.spans.count) spans)",
                    activeGitRef: imported.loaded.activeGitRef,
                    revisionDiff: nil,
                    keepRecordingsIfSameSnapshot: false
                )
                self.state.activeRecording = imported.recording
                self.state.comparison = nil
                self.revision += 1
            case .failure(let error):
                self.state.error = error.localizedDescription
                self.state.status = nil
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-trace")
        return task
    }

    /// Select a single imported recording for playback, reusing the bound snapshot's saved layout (REQ-003, REQ-005).
    @discardableResult
    func selectRecording(recordingId: String?, root: URL) -> Task<Void, Never>? {
        guard let recordingId, !recordingId.isEmpty else {
            let bound = state.activeRecording?.boundaryRules?.snapshotId
            state.activeRecording = nil
            state.comparison = nil
            state.error = nil
            revision += 1
            if let bound { return selectSnapshot(snapshotId: bound, root: root) }
            return nil
        }
        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let folderScope = context.folderScope
        let currentArtifact = activeArtifact
        generation += 1
        let ticket = generation
        state.loading = true
        state.error = nil
        revision += 1

        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.selectRecordingOffMain(
                    recordingId: recordingId,
                    repoRoot: repoRoot,
                    currentArtifact: currentArtifact
                )
            }.value
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            self.state.loading = false
            switch outcome {
            case .success(let selected):
                if let loaded = selected.loaded {
                    self.applyLoadedSnapshot(
                        loaded.artifact,
                        repoRoot: repoRoot,
                        folderScope: folderScope,
                        snapshots: loaded.snapshots,
                        branches: loaded.branches,
                        commits: loaded.commits,
                        recordings: loaded.recordings,
                        mappings: loaded.mappings,
                        status: "Loaded recording \(selected.recording.name)",
                        activeGitRef: loaded.activeGitRef,
                        revisionDiff: nil,
                        keepRecordingsIfSameSnapshot: false
                    )
                } else {
                    self.state.status = "Loaded recording \(selected.recording.name)"
                }
                self.state.activeRecording = selected.recording
                self.state.comparison = nil
                self.state.error = nil
                self.revision += 1
            case .failure(let error):
                self.state.error = error.localizedDescription
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-trace")
        return task
    }

    /// Compare two imported recordings that reference the exact same snapshot identity (REQ-006).
    @discardableResult
    func compareRecordings(recordingIdA: String, recordingIdB: String, root: URL) -> Task<Void, Never>? {
        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let folderScope = context.folderScope
        let currentArtifact = activeArtifact
        generation += 1
        let ticket = generation
        state.loading = true
        state.error = nil
        revision += 1

        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.compareRecordingsOffMain(
                    recordingIdA: recordingIdA,
                    recordingIdB: recordingIdB,
                    folderScope: folderScope,
                    repoRoot: repoRoot,
                    currentArtifact: currentArtifact
                )
            }.value
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            self.state.loading = false
            switch outcome {
            case .success(let compared):
                if let loaded = compared.loaded {
                    self.applyLoadedSnapshot(
                        loaded.artifact,
                        repoRoot: repoRoot,
                        folderScope: folderScope,
                        snapshots: loaded.snapshots,
                        branches: loaded.branches,
                        commits: loaded.commits,
                        recordings: loaded.recordings,
                        mappings: loaded.mappings,
                        status: "Comparing \(compared.comparison.recordingA.name) vs \(compared.comparison.recordingB.name)",
                        activeGitRef: loaded.activeGitRef,
                        revisionDiff: nil,
                        keepRecordingsIfSameSnapshot: false
                    )
                } else {
                    self.state.status = "Comparing \(compared.comparison.recordingA.name) vs \(compared.comparison.recordingB.name)"
                }
                self.state.activeRecording = compared.comparison.recordingA
                self.state.comparison = compared.comparison
                self.state.error = nil
                self.revision += 1
            case .failure(let error):
                self.state.error = error.localizedDescription
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-trace")
        return task
    }

    /// Delete an imported recording from local storage.
    @discardableResult
    func deleteRecording(recordingId: String, root: URL) -> Task<Void, Never>? {
        let repoRoot = resolveContext(fallbackRoot: root).repoRoot
        generation += 1
        let ticket = generation
        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<[OrganismRecordingSummary], Error> in
                do {
                    try OrganismTraceImporter.deleteRecording(id: recordingId, in: repoRoot)
                    return .success(OrganismTraceImporter.loadRecordings(in: repoRoot))
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            switch outcome {
            case .success(let recordings):
                self.state.recordings = recordings
                if self.state.activeRecording?.recordingId == recordingId {
                    await self.selectRecording(recordingId: nil, root: root)?.value
                    return
                }
                if self.state.comparison?.recordingA.recordingId == recordingId
                    || self.state.comparison?.recordingB.recordingId == recordingId {
                    self.state.comparison = nil
                }
                self.state.error = nil
                self.state.status = "Deleted recording"
                self.revision += 1
            case .failure(let error):
                self.state.error = error.localizedDescription
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-trace")
        return task
    }

    /// Add or update an entry in the project trace-to-source mapping table (DEC-008).
    /// Existing imported recordings keep their frozen import-time mappings unchanged.
    @discardableResult
    func saveMapping(_ request: XRayCommand.OrganismMappingSave, root: URL) -> Task<Void, Never>? {
        let repoRoot = resolveContext(fallbackRoot: root).repoRoot
        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<OrganismMappingTable, Error> in
                do {
                    var table = OrganismTraceImporter.loadMappings(in: repoRoot)
                    switch request.kind {
                    case .serviceOperation:
                        let entry = OrganismServiceOperationMapping(
                            id: request.id ?? UUID().uuidString.lowercased(),
                            service: request.service,
                            operation: request.operation ?? "",
                            target: OrganismMappingTarget(
                                kind: request.targetKind ?? "module",
                                modulePath: request.modulePath,
                                filePath: request.filePath,
                                symbol: .init(enclosingType: request.enclosingType, functionName: request.functionName, line: request.line)
                            )
                        )
                        if let idx = table.serviceOperations.firstIndex(where: { $0.id == entry.id }) {
                            table.serviceOperations[idx] = entry
                        } else {
                            table.serviceOperations.append(entry)
                        }
                    case .serviceOnly:
                        let entry = OrganismServiceModuleMapping(
                            id: request.id ?? UUID().uuidString.lowercased(),
                            service: request.service,
                            modulePath: request.modulePath ?? ""
                        )
                        if let idx = table.serviceModules.firstIndex(where: { $0.id == entry.id }) {
                            table.serviceModules[idx] = entry
                        } else {
                            table.serviceModules.append(entry)
                        }
                    }
                    try OrganismTraceImporter.saveMappings(table, in: repoRoot)
                    return .success(table)
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .success(let table):
                self.state.mappings = table
                self.state.error = nil
                self.state.status = "Saved trace-to-source mapping"
                self.revision += 1
            case .failure(let error):
                self.state.error = error.localizedDescription
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-mappings")
        return task
    }

    /// Delete a project trace-to-source mapping entry by id.
    @discardableResult
    func deleteMapping(kind: XRayCommand.OrganismMappingKind, id: String, root: URL) -> Task<Void, Never>? {
        let repoRoot = resolveContext(fallbackRoot: root).repoRoot
        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<OrganismMappingTable, Error> in
                do {
                    var table = OrganismTraceImporter.loadMappings(in: repoRoot)
                    switch kind {
                    case .serviceOperation:
                        table.serviceOperations.removeAll { $0.id == id }
                    case .serviceOnly:
                        table.serviceModules.removeAll { $0.id == id }
                    }
                    try OrganismTraceImporter.saveMappings(table, in: repoRoot)
                    return .success(table)
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .success(let table):
                self.state.mappings = table
                self.state.error = nil
                self.state.status = "Removed trace-to-source mapping"
                self.revision += 1
            case .failure(let error):
                self.state.error = error.localizedDescription
                self.revision += 1
            }
        }
        tasks.store(task, for: "organism-mappings")
        return task
    }

    // MARK: - Bound Snapshot Source Materialization (REQ-001, REQ-004, REQ-006)

    /// Resolve a file from the bound organism snapshot (captured local-edit file or materialized Git commit blob)
    /// so source navigation always opens the exact version modeled or recorded, even after working-tree edits.
    func resolveSourceURL(snapshotId: String, path: String, root: URL) async -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.split(separator: "/").contains("..") else { return nil }
        let repoRoot = resolveContext(fallbackRoot: root).repoRoot
        let resolvedSnapshotId = snapshotId.isEmpty ? (state.currentSnapshotId ?? "") : snapshotId
        let activeSnap = activeArtifact

        return await Task.detached(priority: .userInitiated) { () -> URL? in
            // 0. Live local workspace mode opens the live file directly on disk (DEC-014).
            if resolvedSnapshotId.hasPrefix("live:")
                || (resolvedSnapshotId.isEmpty && activeSnap?.model.sourceKind == .liveWorkspace) {
                let liveFile = repoRoot.appendingPathComponent(trimmed).standardizedFileURL
                if ProjectPaths.containsStrictly(liveFile, root: repoRoot),
                   FileManager.default.fileExists(atPath: liveFile.path) {
                    return liveFile
                }
                return nil
            }

            // 1. Captured local-edit file takes priority when present for this snapshot.
            if !resolvedSnapshotId.isEmpty,
               let captured = OrganismStorage.capturedSourceFileURL(
                   snapshotId: resolvedSnapshotId,
                   relativePath: trimmed,
                   in: repoRoot
               ) {
                return captured
            }

            // 2. Load snapshot metadata to find its exact Git revision.
            let artifact: OrganismSnapshotArtifact?
            if let activeSnap, activeSnap.model.snapshotId == resolvedSnapshotId || resolvedSnapshotId.isEmpty {
                artifact = activeSnap
            } else if !resolvedSnapshotId.isEmpty {
                artifact = try? OrganismStorage.loadSnapshot(snapshotId: resolvedSnapshotId, in: repoRoot)
            } else {
                artifact = nil
            }

            // 3. Committed snapshot: materialize exact blob at gitRevision into Caches/MarkView/organism/...
            if let artifact, artifact.model.sourceKind == .committed,
               OrganismSnapshotIdentity.isValidCommitHash(artifact.model.gitRevision) {
                let cacheDir = Self.commitCacheDirectory(repoRoot: repoRoot, snapshotId: artifact.model.snapshotId)
                if let materialized = await ChangeSource.materialize(
                    path: trimmed,
                    at: artifact.model.gitRevision,
                    into: cacheDir,
                    root: repoRoot
                ) {
                    return materialized
                }
            }

            // A local snapshot stores the entire effective tree. A missing captured
            // file cannot be reconstructed from its base revision.
            // 4. Direct commit:<sha> materialization (e.g. removed files inspected in a revision diff, DEC-020).
            if resolvedSnapshotId.hasPrefix("commit:") {
                let sha = String(resolvedSnapshotId.dropFirst("commit:".count))
                if OrganismSnapshotIdentity.isValidCommitHash(sha) {
                    let cacheDir = Self.commitCacheDirectory(repoRoot: repoRoot, snapshotId: resolvedSnapshotId)
                    if let materialized = await ChangeSource.materialize(
                        path: trimmed,
                        at: sha,
                        into: cacheDir,
                        root: repoRoot
                    ) {
                        return materialized
                    }
                }
            }

            return nil
        }.value
    }

    /// Recover the repository-relative path when `url` is a cached commit file or captured local-edits file opened from Organism.
    func relativePath(for url: URL) -> String? {
        guard let repoRoot = activeRepoRoot ?? host?.projectRoot ?? host?.project else { return nil }
        let stdPath = ProjectPaths.canonical(url).path

        // Check captured local-edits sources folder: .dde/organism/sources/<snapshotKey>/<relPath>
        let capturedRoot = ProjectPaths.canonical(ProjectPaths.organismSourcesFolder(repoRoot)).path + "/"
        if stdPath.hasPrefix(capturedRoot) {
            let tail = String(stdPath.dropFirst(capturedRoot.count))
            if let slash = tail.firstIndex(of: "/") {
                let rel = String(tail[tail.index(after: slash)...])
                if !rel.isEmpty { return rel }
            }
        }

        // Check committed blob cache: ~/Library/Caches/MarkView/organism/<repoId>/<snapshotKey>/<relPath>
        let cacheRoot = ProjectPaths.canonical(Self.repoCacheRoot(repoRoot: repoRoot)).path + "/"
        if stdPath.hasPrefix(cacheRoot) {
            let tail = String(stdPath.dropFirst(cacheRoot.count))
            if let slash = tail.firstIndex(of: "/") {
                let rel = String(tail[tail.index(after: slash)...])
                if !rel.isEmpty { return rel }
            }
        }
        return nil
    }

    // MARK: - Private Helpers

    private func resolveContext(fallbackRoot: URL) -> (repoRoot: URL, folderScope: String?) {
        let targetRoot = host?.project ?? fallbackRoot
        if let projectRoot = host?.projectRoot {
            let rel = ProjectPaths.relativePath(of: targetRoot, under: projectRoot)
            let scope = (rel?.isEmpty == false) ? rel : nil
            return (projectRoot, scope)
        }
        return (targetRoot, nil)
    }

    private func processEntryHints() -> [OrganismExternalEntryHint] {
        guard let scenarios = host?.snapshot?.processGraphs else { return [] }
        var hints: [OrganismExternalEntryHint] = []
        for scenario in scenarios {
            if let firstCited = scenario.graph.nodes.first(where: { !$0.sources.isEmpty })?.sources.first {
                hints.append(OrganismExternalEntryHint(
                    name: scenario.graph.title.isEmpty ? "Process Entry" : scenario.graph.title,
                    filePath: firstCited.path,
                    line: max(1, firstCited.line)
                ))
            }
        }
        return hints
    }

    private func applyLoadedSnapshot(
        _ artifact: OrganismSnapshotArtifact,
        repoRoot: URL,
        folderScope: String?,
        snapshots: [OrganismSnapshotSummary],
        branches: [BranchSummary],
        commits: [CommitSummary],
        recordings: [OrganismRecordingSummary],
        mappings: OrganismMappingTable,
        status: String,
        activeGitRef: String?,
        revisionDiff: OrganismRevisionDiff?,
        keepRecordingsIfSameSnapshot: Bool
    ) {
        pendingBoundary = nil
        state.boundaryPreview = nil
        activeArtifact = artifact
        activeRepoRoot = repoRoot
        let scoped = OrganismAnatomyLayout.applyFolderScope(
            model: artifact.model,
            layout: artifact.layout,
            folderPath: folderScope
        )
        let scopedDiff = revisionDiff.map {
            OrganismRevisionDiffAnalyzer.applyFolderScope($0, folderPath: scoped.folderPath)
        }
        state.liveMode = artifact.model.sourceKind == .liveWorkspace
        state.activeGitRef = activeGitRef
        state.repoRoot = repoRoot.standardizedFileURL.path
        state.folderScope = scoped.folderPath
        state.currentSnapshotId = artifact.model.snapshotId
        state.model = scoped.model
        state.layout = scoped.layout
        state.snapshots = snapshots
        state.branches = branches
        state.recentCommits = commits
        state.recordings = recordings
        state.mappings = mappings
        state.revisionDiff = scopedDiff
        state.error = nil
        state.status = status
        if !keepRecordingsIfSameSnapshot || state.activeRecording?.snapshotId != artifact.model.snapshotId ||
            (state.activeRecording?.boundaryRules != nil && state.activeRecording?.boundaryRules != artifact.model.boundaries?.document) {
            state.activeRecording = nil
            state.comparison = nil
        }
        revision += 1
    }

    // MARK: - Off-Main Operations

    private struct LoadedPayload: Sendable {
        var artifact: OrganismSnapshotArtifact
        var snapshots: [OrganismSnapshotSummary]
        var branches: [BranchSummary]
        var commits: [CommitSummary]
        var recordings: [OrganismRecordingSummary]
        var mappings: OrganismMappingTable
        var status: String
        var activeGitRef: String?
        var revisionDiff: OrganismRevisionDiff?
    }

    private nonisolated static func repoCacheRoot(repoRoot: URL) -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MarkView", isDirectory: true)
            .appendingPathComponent("organism", isDirectory: true)
            .appendingPathComponent(ProjectPaths.projectCacheIdentifier(for: repoRoot), isDirectory: true)
    }

    private nonisolated static func commitCacheDirectory(repoRoot: URL, snapshotId: String) -> URL {
        repoCacheRoot(repoRoot: repoRoot)
            .appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: snapshotId), isDirectory: true)
    }

    private nonisolated static func buildLiveWorkspaceOffMain(
        repoRoot: URL,
        includeTestsAndDocs: Bool,
        previousArtifact: OrganismSnapshotArtifact?,
        processEntryHints: [OrganismExternalEntryHint]
    ) -> Result<LoadedPayload, Error> {
        do {
            var built = try OrganismAnatomyAnalyzer.buildLiveWorkspace(
                repoRoot: repoRoot,
                includeTestsAndDocs: includeTestsAndDocs,
                processEntryHints: processEntryHints
            )
            if let prev = previousArtifact,
               prev.model.sourceKind == .liveWorkspace,
               prev.model.snapshotId == built.model.snapshotId,
               var anatomy = built.model.anatomy {
                let carried = OrganismAnatomyLayout.carryForwardAnatomicalLayout(
                    newModel: built.model,
                    newAnatomy: anatomy,
                    previousLayout: prev.layout,
                    previousModel: prev.model
                )
                OrganismAnatomyLayout.settle(&anatomy, layout: carried.layout, spineAxis: carried.spineAxis, bodyBounds: carried.bodyBounds)
                built.model.anatomy = anatomy
                built.layout = carried.layout
            }
            let artifact = OrganismSnapshotArtifact(
                schemaVersion: OrganismConstants.snapshotSchemaVersion,
                model: built.model,
                layout: built.layout,
                capturedSourcesRelativePath: nil
            )
            let snapshots = OrganismStorage.listSnapshots(in: repoRoot)
            let branches = listBranchesOffMain(repoRoot: repoRoot)
            let commits = recentCommitsOffMain(repoRoot: repoRoot)
            let recordings = OrganismTraceImporter.loadRecordings(in: repoRoot)
            let mappings = OrganismTraceImporter.loadMappings(in: repoRoot)
            let archetype = built.model.anatomy?.profile.archetypeLabel ?? "Application"
            let status = "\(archetype) · \(built.model.modules.count) modules, \(built.model.files.count) files (live local)"
            return .success(LoadedPayload(
                artifact: try preparedSnapshot(artifact, in: repoRoot),
                snapshots: snapshots,
                branches: branches,
                commits: commits,
                recordings: recordings,
                mappings: mappings,
                status: status,
                activeGitRef: nil,
                revisionDiff: nil
            ))
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func preparedSnapshot(
        _ artifact: OrganismSnapshotArtifact, in repo: URL, recordedRules: OrganismBoundaryRules? = nil
    ) throws -> OrganismSnapshotArtifact {
        let texts = artifact.model.anatomy?.sites?.behavior == nil
            ? (try? OrganismContentSearch.loadTexts(for: artifact.model, repoRoot: repo)) ?? [:] : [:]
        let analyzed = ensureAnatomy(on: artifact, files: texts)
        let rules = try recordedRules ?? OrganismBoundaryStore.load(OrganismBoundaryRules.key(for: analyzed.model), in: repo)
        return try OrganismBoundaries.resolving(rules, on: analyzed)
    }

    private nonisolated static func ensureAnatomy(
        on artifact: OrganismSnapshotArtifact,
        files: [String: String] = [:]
    ) -> OrganismSnapshotArtifact {
        var copy = artifact
        if artifact.model.anatomy != nil {
            // Upgrade an older saved analysis only from the bound source snapshot.
            // Preserve its anatomy, ownership and layout.
            if artifact.model.anatomy?.sites?.behavior == nil, !files.isEmpty {
                let updated = OrganismAnatomyAnalyzer.enrich(model: artifact.model, files: files)
                copy.model.functions = updated.functions
                copy.model.anatomy?.sites = updated.anatomy?.sites
            }
            return copy
        }
        var enriched = OrganismAnatomyAnalyzer.enrich(model: copy.model, files: files)
        if var anatomy = enriched.anatomy {
            let positions = copy.layout.modulePositions
            var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
            var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
            var minZ = Double.greatestFiniteMagnitude, maxZ = -Double.greatestFiniteMagnitude
            for placement in positions.values {
                minX = min(minX, placement.position.x - placement.radius)
                maxX = max(maxX, placement.position.x + placement.radius)
                minY = min(minY, placement.position.y - placement.radius)
                maxY = max(maxY, placement.position.y + placement.radius)
                minZ = min(minZ, placement.position.z - placement.radius)
                maxZ = max(maxZ, placement.position.z + placement.radius)
            }
            if minX.isFinite, maxX.isFinite {
                let bounds = OrganismBodyEnvelope(
                    center: OrganismVec3(x: (minX + maxX) * 0.5, y: (minY + maxY) * 0.5, z: (minZ + maxZ) * 0.5),
                    radii: OrganismVec3(
                        x: max(8, (maxX - minX) * 0.5 + 3),
                        y: max(10, (maxY - minY) * 0.5 + 3),
                        z: max(8, (maxZ - minZ) * 0.5 + 3)
                    )
                )
                OrganismAnatomyLayout.settle(&anatomy, layout: copy.layout, spineAxis: anatomy.spineAxis, bodyBounds: bounds)
            }
            enriched.anatomy = anatomy
        }
        copy.model = enriched
        return copy
    }

    private nonisolated static func buildSnapshotOffMain(
        repoRoot: URL,
        requestedRevision: String?,
        includeTestsAndDocs: Bool,
        previousArtifact: OrganismSnapshotArtifact?,
        processEntryHints: [OrganismExternalEntryHint]
    ) -> Result<LoadedPayload, Error> {
        do {
            let branches = listBranchesOffMain(repoRoot: repoRoot)
            let commits = recentCommitsOffMain(repoRoot: repoRoot)
            let revInput = (requestedRevision?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "HEAD"
            let resolvedCommit = resolveGitCommitOffMain(revInput, repoRoot: repoRoot)
            let displayRef = (requestedRevision?.isEmpty == false) ? requestedRevision! : String((resolvedCommit ?? revInput).prefix(8))

            let artifact: OrganismSnapshotArtifact
            let status: String

            if let commitSha = resolvedCommit {
                let snapshotId = OrganismSnapshotIdentity.committedId(gitRevision: commitSha)
                let existing = try OrganismStorage.loadSnapshot(snapshotId: snapshotId, in: repoRoot)
                if let existing,
                   existing.model.analyzerVersion == OrganismConstants.analyzerVersion,
                   existing.layout.visualRulesVersion == OrganismConstants.visualRulesVersion,
                   existing.model.anatomy?.security != nil,
                   existing.model.anatomy?.profile.includesTestsAndDocs == includeTestsAndDocs {
                    artifact = existing
                    let archetype = existing.model.anatomy?.profile.archetypeLabel ?? "Application"
                    status = "\(archetype) · \(displayRef) (\(existing.model.modules.count) modules, \(existing.model.files.count) files)"
                } else {
                    var builtRev = try OrganismAnatomyAnalyzer.buildGitRevision(
                        repoRoot: repoRoot,
                        gitRevision: commitSha,
                        includeTestsAndDocs: includeTestsAndDocs,
                        processEntryHints: processEntryHints
                    )
                    let basePrevious = previousArtifact ?? latestSavedArtifactOffMain(in: repoRoot)
                    if let basePrevious,
                       basePrevious.model.sourceKind != .liveWorkspace,
                       basePrevious.model.gitRevision != commitSha,
                       var anatomy = builtRev.model.anatomy {
                        let carried = OrganismAnatomyLayout.carryForwardAnatomicalLayout(
                            newModel: builtRev.model,
                            newAnatomy: anatomy,
                            previousLayout: basePrevious.layout,
                            previousModel: basePrevious.model
                        )
                        OrganismAnatomyLayout.settle(&anatomy, layout: carried.layout, spineAxis: carried.spineAxis, bodyBounds: carried.bodyBounds)
                        builtRev.model.anatomy = anatomy
                        builtRev.layout = carried.layout
                    }
                    if let savedCam = existing?.layout.camera {
                        builtRev.layout.camera = savedCam
                    }
                    let built = OrganismSnapshotArtifact(
                        schemaVersion: OrganismConstants.snapshotSchemaVersion,
                        model: builtRev.model,
                        layout: builtRev.layout,
                        capturedSourcesRelativePath: nil
                    )
                    _ = try OrganismStorage.saveSnapshot(built, in: repoRoot)
                    artifact = built
                    let archetype = builtRev.model.anatomy?.profile.archetypeLabel ?? "Application"
                    status = "\(archetype) · \(displayRef) (\(builtRev.model.modules.count) modules, \(builtRev.model.files.count) files)"
                }
            } else if requestedRevision == nil {
                // Non-Git repository fallback: model files directly from directory as a local snapshot.
                let captured = try captureDirectoryFallbackOffMain(
                    repoRoot: repoRoot,
                    previousArtifact: previousArtifact,
                    processEntryHints: processEntryHints
                )
                artifact = captured
                status = "Built snapshot from local folder (\(captured.model.modules.count) modules, \(captured.model.files.count) files)"
            } else {
                throw OrganismError.invalidGitRevision(revInput)
            }

            let snapshots = OrganismStorage.listSnapshots(in: repoRoot)
            let recordings = OrganismTraceImporter.loadRecordings(in: repoRoot)
            let mappings = OrganismTraceImporter.loadMappings(in: repoRoot)
            return .success(LoadedPayload(
                artifact: try preparedSnapshot(artifact, in: repoRoot),
                snapshots: snapshots,
                branches: branches,
                commits: commits,
                recordings: recordings,
                mappings: mappings,
                status: status,
                activeGitRef: displayRef,
                revisionDiff: nil
            ))
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func compareRevisionsOffMain(
        repoRoot: URL,
        baseRevision: String,
        targetRevision: String?,
        includeTestsAndDocs: Bool,
        processEntryHints: [OrganismExternalEntryHint]
    ) -> Result<LoadedPayload, Error> {
        do {
            let branches = listBranchesOffMain(repoRoot: repoRoot)
            let commits = recentCommitsOffMain(repoRoot: repoRoot)
            guard let resolvedBase = resolveGitCommitOffMain(baseRevision, repoRoot: repoRoot) else {
                throw OrganismError.invalidGitRevision(baseRevision)
            }
            var baseBuilt = try OrganismAnatomyAnalyzer.buildGitRevisionWithFiles(
                repoRoot: repoRoot,
                gitRevision: resolvedBase,
                includeTestsAndDocs: includeTestsAndDocs,
                processEntryHints: processEntryHints
            )

            let base = try preparedSnapshot(OrganismSnapshotArtifact(
                schemaVersion: OrganismConstants.snapshotSchemaVersion, model: baseBuilt.model,
                layout: baseBuilt.layout, capturedSourcesRelativePath: nil
            ), in: repoRoot)
            baseBuilt.model = base.model
            baseBuilt.layout = base.layout
            var targetModel: OrganismProgramModel
            var targetLayout: OrganismLayoutSnapshot
            let targetFiles: [String: String]
            let targetLabel: String
            let activeGitRef: String?

            if let targetRevision {
                guard let resolvedTarget = resolveGitCommitOffMain(targetRevision, repoRoot: repoRoot) else {
                    throw OrganismError.invalidGitRevision(targetRevision)
                }
                let built = try OrganismAnatomyAnalyzer.buildGitRevisionWithFiles(
                    repoRoot: repoRoot,
                    gitRevision: resolvedTarget,
                    includeTestsAndDocs: includeTestsAndDocs,
                    processEntryHints: processEntryHints
                )
                targetModel = built.model
                targetLayout = built.layout
                targetFiles = built.files
                targetLabel = formatRefLabel(targetRevision, sha: resolvedTarget)
                activeGitRef = targetRevision
            } else {
                let built = try OrganismAnatomyAnalyzer.buildLiveWorkspaceWithFiles(
                    repoRoot: repoRoot,
                    includeTestsAndDocs: includeTestsAndDocs,
                    processEntryHints: processEntryHints
                )
                targetModel = built.model
                targetLayout = built.layout
                targetFiles = built.files
                targetLabel = "Live Local"
                activeGitRef = nil
            }

            // Carry forward base positions onto target so unchanged/modified modules stay in place during comparison.
            if var anatomy = targetModel.anatomy {
                let carried = OrganismAnatomyLayout.carryForwardAnatomicalLayout(
                    newModel: targetModel,
                    newAnatomy: anatomy,
                    previousLayout: baseBuilt.layout,
                    previousModel: baseBuilt.model
                )
                OrganismAnatomyLayout.settle(&anatomy, layout: carried.layout, spineAxis: carried.spineAxis, bodyBounds: carried.bodyBounds)
                targetModel.anatomy = anatomy
                targetLayout = carried.layout
            }

            let baseLabel = formatRefLabel(baseRevision, sha: resolvedBase)
            let diff = OrganismRevisionDiffAnalyzer.diff(
                base: OrganismDiffSnapshot(model: baseBuilt.model, files: baseBuilt.files, label: baseLabel),
                baseLayout: baseBuilt.layout,
                target: OrganismDiffSnapshot(model: targetModel, files: targetFiles, label: targetLabel),
                includeTestsAndDocs: includeTestsAndDocs
            )
            let artifact = OrganismSnapshotArtifact(
                schemaVersion: OrganismConstants.snapshotSchemaVersion,
                model: targetModel,
                layout: targetLayout,
                capturedSourcesRelativePath: nil
            )
            let snapshots = OrganismStorage.listSnapshots(in: repoRoot)
            let recordings = OrganismTraceImporter.loadRecordings(in: repoRoot)
            let mappings = OrganismTraceImporter.loadMappings(in: repoRoot)
            return .success(LoadedPayload(
                artifact: try preparedSnapshot(artifact, in: repoRoot),
                snapshots: snapshots,
                branches: branches,
                commits: commits,
                recordings: recordings,
                mappings: mappings,
                status: "Diff \(baseLabel) → \(targetLabel): \(diff.summary)",
                activeGitRef: activeGitRef,
                revisionDiff: diff
            ))
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func formatRefLabel(_ ref: String, sha: String) -> String {
        if OrganismSnapshotIdentity.isValidCommitHash(ref) {
            return String(sha.prefix(7))
        }
        return ref.count > 28 ? String(ref.prefix(25)) + "…" : ref
    }

    private nonisolated static func loadSnapshotOffMain(
        snapshotId: String,
        repoRoot: URL,
        recordedRules: OrganismBoundaryRules? = nil
    ) -> Result<LoadedPayload, Error> {
        do {
            guard let rawArtifact = try OrganismStorage.loadSnapshot(snapshotId: snapshotId, in: repoRoot) else {
                throw OrganismTraceImportError.snapshotNotFound(snapshotId)
            }
            let artifact = try preparedSnapshot(rawArtifact, in: repoRoot, recordedRules: recordedRules)
            let snapshots = OrganismStorage.listSnapshots(in: repoRoot)
            let branches = listBranchesOffMain(repoRoot: repoRoot)
            let commits = recentCommitsOffMain(repoRoot: repoRoot)
            let recordings = OrganismTraceImporter.loadRecordings(in: repoRoot)
            let mappings = OrganismTraceImporter.loadMappings(in: repoRoot)
            let label = artifact.model.sourceKind == .localEdits
                ? "local snapshot \(artifact.model.gitRevision.prefix(8))"
                : "commit \(artifact.model.gitRevision.prefix(8))"
            return .success(LoadedPayload(
                artifact: artifact,
                snapshots: snapshots,
                branches: branches,
                commits: commits,
                recordings: recordings,
                mappings: mappings,
                status: "Restored \(label) (\(artifact.model.anatomy?.organGroups?.count ?? 0) organs, \(artifact.model.files.count) files)",
                activeGitRef: artifact.model.sourceKind == .committed ? String(artifact.model.gitRevision.prefix(8)) : nil,
                revisionDiff: nil
            ))
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func captureLocalSnapshotOffMain(
        repoRoot: URL,
        previousArtifact: OrganismSnapshotArtifact?,
        processEntryHints: [OrganismExternalEntryHint]
    ) -> Result<LoadedPayload, Error> {
        do {
            let captured = try OrganismModelBuilder.captureWorkingTreeSnapshot(
                repoRoot: repoRoot,
                baseCommit: nil,
                includeUntracked: true,
                explicitFiles: nil
            )
            let artifact: OrganismSnapshotArtifact
            if let existing = try OrganismStorage.loadSnapshot(snapshotId: captured.snapshotId, in: repoRoot) {
                artifact = existing
            } else {
                let sourceDir = try OrganismStorage.persistCapturedSources(
                    captured.files,
                    snapshotId: captured.snapshotId,
                    in: repoRoot
                )
                let model = try OrganismModelBuilder.buildFromCapturedDirectory(
                    sourceDirectory: sourceDir,
                    snapshotId: captured.snapshotId,
                    gitRevision: captured.gitRevision,
                    processEntryHints: processEntryHints
                )
                let basePrevious = previousArtifact
                    ?? (try? OrganismStorage.loadSnapshot(
                        snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: captured.gitRevision),
                        in: repoRoot
                    ))
                    ?? latestSavedArtifactOffMain(in: repoRoot)
                let layout: OrganismLayoutSnapshot
                if let basePrevious {
                    layout = OrganismLayoutEngine.carryForwardLayout(
                        newModel: model,
                        previousLayout: basePrevious.layout,
                        previousModel: basePrevious.model,
                        gitRenames: [:]
                    )
                } else {
                    layout = OrganismLayoutEngine.computeInitialLayout(model: model)
                }
                let built = OrganismSnapshotArtifact(
                    schemaVersion: OrganismConstants.snapshotSchemaVersion,
                    model: model,
                    layout: layout,
                    capturedSourcesRelativePath: OrganismStorage.capturedSourcesRelativePath(
                        for: captured.snapshotId,
                        in: repoRoot
                    )
                )
                try OrganismBoundaryStore.freezeLiveRules(for: captured.snapshotId, in: repoRoot)
                _ = try OrganismStorage.saveSnapshot(built, in: repoRoot)
                artifact = built
            }
            let snapshots = OrganismStorage.listSnapshots(in: repoRoot)
            let branches = listBranchesOffMain(repoRoot: repoRoot)
            let commits = recentCommitsOffMain(repoRoot: repoRoot)
            let recordings = OrganismTraceImporter.loadRecordings(in: repoRoot)
            let mappings = OrganismTraceImporter.loadMappings(in: repoRoot)
            return .success(LoadedPayload(
                artifact: try preparedSnapshot(artifact, in: repoRoot),
                snapshots: snapshots,
                branches: branches,
                commits: commits,
                recordings: recordings,
                mappings: mappings,
                status: "Captured local snapshot at \(artifact.model.gitRevision.prefix(8)) (\(artifact.model.files.count) files)",
                activeGitRef: nil,
                revisionDiff: nil
            ))
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func captureDirectoryFallbackOffMain(
        repoRoot: URL,
        previousArtifact: OrganismSnapshotArtifact?,
        processEntryHints: [OrganismExternalEntryHint]
    ) throws -> OrganismSnapshotArtifact {
        let syntheticBase = String(repeating: "0", count: 40)
        var rawFiles: [String: Data] = [:]
        var textFiles: [String: String] = [:]
        let canonicalRoot = ProjectPaths.canonical(repoRoot)
        let skipped: Set<String> = [
            "node_modules", "build", "dist", "out", "target", "Pods", "DerivedData",
            ".build", "venv", ".venv", "__pycache__", ".git", ProjectPaths.localFolderName,
            ProjectPaths.insightFolderName
        ]
        if let enumerator = FileManager.default.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                let name = fileURL.lastPathComponent
                let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
                if values?.isDirectory == true {
                    if skipped.contains(name) { enumerator.skipDescendants() }
                    continue
                }
                guard values?.isRegularFile == true,
                      (values?.fileSize ?? 0) <= 512 * 1024,
                      let rel = ProjectPaths.relativePath(of: fileURL, under: canonicalRoot),
                      !rel.isEmpty,
                      let data = try? Data(contentsOf: fileURL),
                      !data.contains(0),
                      let text = String(data: data, encoding: .utf8) else { continue }
                rawFiles[rel] = data
                textFiles[rel] = text
            }
        }
        let digest = OrganismSnapshotIdentity.computeCanonicalDigest(files: rawFiles)
        let snapshotId = OrganismSnapshotIdentity.localEditsId(baseCommit: syntheticBase, contentDigest: digest)
        if let existing = try OrganismStorage.loadSnapshot(snapshotId: snapshotId, in: repoRoot) {
            return existing
        }
        _ = try OrganismStorage.persistCapturedSources(rawFiles, snapshotId: snapshotId, in: repoRoot)
        let model = OrganismModelBuilder.buildFromFiles(
            snapshotId: snapshotId,
            sourceKind: .localEdits,
            gitRevision: syntheticBase,
            files: textFiles,
            processEntryHints: processEntryHints
        )
        let layout = previousArtifact.map {
            OrganismLayoutEngine.carryForwardLayout(newModel: model, previousLayout: $0.layout, previousModel: $0.model)
        } ?? OrganismLayoutEngine.computeInitialLayout(model: model)
        let artifact = OrganismSnapshotArtifact(
            schemaVersion: OrganismConstants.snapshotSchemaVersion,
            model: model,
            layout: layout,
            capturedSourcesRelativePath: OrganismStorage.capturedSourcesRelativePath(for: snapshotId, in: repoRoot)
        )
        try OrganismBoundaryStore.freezeLiveRules(for: snapshotId, in: repoRoot)
        _ = try OrganismStorage.saveSnapshot(artifact, in: repoRoot)
        return artifact
    }

    private struct ImportedResult: Sendable {
        var recording: OrganismImportedRecording
        var loaded: LoadedPayload
    }

    private nonisolated static func importTraceOffMain(
        bundleURL: URL,
        repoRoot: URL
    ) -> Result<ImportedResult, Error> {
        do {
            let mappings = OrganismTraceImporter.loadMappings(in: repoRoot)
            let recording = try OrganismTraceImporter.importRecording(
                bundleURL: bundleURL,
                repoRoot: repoRoot,
                mappings: mappings,
                boundaryRules: { try OrganismBoundaryStore.load($0, in: repoRoot) }
            )
            guard let rawArtifact = try OrganismStorage.loadSnapshot(snapshotId: recording.snapshotId, in: repoRoot) else {
                throw OrganismTraceImportError.snapshotNotFound(recording.snapshotId)
            }
            let artifact = try preparedSnapshot(rawArtifact, in: repoRoot, recordedRules: recording.boundaryRules)
            let snapshots = OrganismStorage.listSnapshots(in: repoRoot)
            let branches = listBranchesOffMain(repoRoot: repoRoot)
            let commits = recentCommitsOffMain(repoRoot: repoRoot)
            let recordings = OrganismTraceImporter.loadRecordings(in: repoRoot)
            let loaded = LoadedPayload(
                artifact: artifact,
                snapshots: snapshots,
                branches: branches,
                commits: commits,
                recordings: recordings,
                mappings: mappings,
                status: "Imported \(recording.name)",
                activeGitRef: artifact.model.sourceKind == .committed ? String(artifact.model.gitRevision.prefix(8)) : nil,
                revisionDiff: nil
            )
            return .success(ImportedResult(recording: recording, loaded: loaded))
        } catch {
            return .failure(error)
        }
    }

    private struct SelectedRecordingResult: Sendable {
        var recording: OrganismImportedRecording
        var loaded: LoadedPayload?
    }

    private nonisolated static func selectRecordingOffMain(
        recordingId: String,
        repoRoot: URL,
        currentArtifact: OrganismSnapshotArtifact?
    ) -> Result<SelectedRecordingResult, Error> {
        do {
            guard let recording = try OrganismTraceImporter.loadRecording(id: recordingId, in: repoRoot) else {
                throw StoreError.recordingNotFound(recordingId)
            }
            if currentArtifact?.model.snapshotId == recording.snapshotId,
               currentArtifact?.model.boundaries?.document == recording.boundaryRules {
                return .success(SelectedRecordingResult(recording: recording, loaded: nil))
            }
            let loaded = try loadSnapshotOffMain(
                snapshotId: recording.snapshotId, repoRoot: repoRoot, recordedRules: recording.boundaryRules
            ).get()
            return .success(SelectedRecordingResult(recording: recording, loaded: loaded))
        } catch {
            return .failure(error)
        }
    }

    private struct ComparisonResult: Sendable {
        var comparison: ComparisonPayload
        var loaded: LoadedPayload?
    }

    private nonisolated static func compareRecordingsOffMain(
        recordingIdA: String,
        recordingIdB: String,
        folderScope: String?,
        repoRoot: URL,
        currentArtifact: OrganismSnapshotArtifact?
    ) -> Result<ComparisonResult, Error> {
        do {
            guard let recA = try OrganismTraceImporter.loadRecording(id: recordingIdA, in: repoRoot) else {
                throw StoreError.recordingNotFound(recordingIdA)
            }
            guard let recB = try OrganismTraceImporter.loadRecording(id: recordingIdB, in: repoRoot) else {
                throw StoreError.recordingNotFound(recordingIdB)
            }
            let comparison = try OrganismComparisonEngine.compare(recA, recB)
            var payload = ComparisonPayload(comparison: comparison, recordingA: recA, recordingB: recB)
            let loaded: LoadedPayload?
            if currentArtifact?.model.snapshotId == comparison.snapshotId,
               currentArtifact?.model.boundaries?.document == recA.boundaryRules {
                loaded = nil
            } else {
                loaded = try loadSnapshotOffMain(
                    snapshotId: comparison.snapshotId, repoRoot: repoRoot, recordedRules: recA.boundaryRules
                ).get()
            }
            if recB.boundaryRules != recA.boundaryRules, let rules = recB.boundaryRules,
               let base = loaded?.artifact ?? currentArtifact {
                let other = try OrganismBoundaries.resolving(rules, on: base)
                let scoped = OrganismAnatomyLayout.applyFolderScope(
                    model: other.model, layout: other.layout, folderPath: folderScope
                )
                guard let boundaries = other.model.boundaries, let groups = scoped.model.anatomy?.organGroups else {
                    throw OrganismBoundaryRules.Problem.stale
                }
                payload.placementB = .init(groups: groups, boundaries: boundaries, layout: scoped.layout)
            }
            return .success(ComparisonResult(comparison: payload, loaded: loaded))
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func latestSavedArtifactOffMain(in repoRoot: URL) -> OrganismSnapshotArtifact? {
        guard let latest = OrganismStorage.listSnapshots(in: repoRoot).first else { return nil }
        return try? OrganismStorage.loadSnapshot(snapshotId: latest.snapshotId, in: repoRoot)
    }

    private nonisolated static func resolveGitCommitOffMain(_ rev: String, repoRoot: URL) -> String? {
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", repoRoot.path, "rev-parse", "--verify", "\(rev)^{commit}"],
            timeout: 10,
            maxOutputBytes: 4096
        ).with { $0.stderrRouting = .discard })
        guard result.succeeded else { return nil }
        let sha = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return OrganismSnapshotIdentity.isValidCommitHash(sha) ? sha : nil
    }

    private nonisolated static func listBranchesOffMain(repoRoot: URL) -> [BranchSummary] {
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: [
                "git", "-C", repoRoot.path, "for-each-ref",
                "--sort=-committerdate",
                "--format=%(HEAD)%1f%(refname:short)%1f%(objectname)%1f%(refname)",
                "refs/heads", "refs/remotes/origin"
            ],
            timeout: 10,
            maxOutputBytes: 64 * 1024
        ).with { $0.stderrRouting = .discard })
        guard result.succeeded else { return [] }
        var seenNames = Set<String>()
        var parsed: [BranchSummary] = []
        for line in result.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "\u{1F}", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4 else { continue }
            let name = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            let sha = String(parts[2]).trimmingCharacters(in: .whitespacesAndNewlines)
            let fullRef = String(parts[3])
            guard !name.isEmpty, name != "origin/HEAD", !name.hasSuffix("/HEAD"),
                  OrganismSnapshotIdentity.isValidCommitHash(sha),
                  seenNames.insert(name).inserted else { continue }
            let isCurrent = parts[0] == "*"
            let isRemote = fullRef.hasPrefix("refs/remotes/")
            parsed.append(BranchSummary(
                name: name,
                sha: sha,
                shortSha: String(sha.prefix(7)),
                isCurrent: isCurrent,
                isRemote: isRemote
            ))
        }
        // Keep primary branches (main/master, origin/main, current branch) near the top while preserving recency order.
        let priority: (BranchSummary) -> Int = { b in
            if b.name == "main" || b.name == "master" { return 0 }
            if b.name == "origin/main" || b.name == "origin/master" { return 1 }
            if b.isCurrent { return 2 }
            return b.isRemote ? 4 : 3
        }
        return parsed.enumerated().sorted { lhs, rhs in
            let lp = priority(lhs.element), rp = priority(rhs.element)
            return lp != rp ? lp < rp : lhs.offset < rhs.offset
        }.prefix(35).map(\.element)
    }

    private nonisolated static func recentCommitsOffMain(repoRoot: URL) -> [CommitSummary] {
        let result = Subprocess.runBlocking(SubprocessSpec(
            executable: "/usr/bin/env",
            arguments: ["git", "-C", repoRoot.path, "log", "-n", "30", "--no-color", "--format=%H%x1f%ct%x1f%s"],
            timeout: 10,
            maxOutputBytes: 64 * 1024
        ).with { $0.stderrRouting = .discard })
        guard result.succeeded else { return [] }
        return result.stdout.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            let parts = line.split(separator: "\u{1F}", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            let sha = String(parts[0])
            guard OrganismSnapshotIdentity.isValidCommitHash(sha),
                  let epoch = TimeInterval(parts[1]) else { return nil }
            return CommitSummary(
                sha: sha,
                shortSha: String(sha.prefix(8)),
                subject: String(parts[2]),
                date: Date(timeIntervalSince1970: epoch)
            )
        }
    }
}

/// Per-project sidecars leave source and cached analyzer artifacts intact. A second
/// window must preview again if the saved rules have changed in the meantime.
private enum OrganismBoundaryStore {
    private static let lock = NSLock()

    private static func file(_ key: String, in repo: URL) throws -> URL {
        let root = ProjectPaths.canonical(repo)
        let folder = ProjectPaths.organismBoundariesFolder(root)
        let url = folder.appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: key) + ".json")
        var path = url
        while path.path != root.path {
            guard path.path != "/", (try? FileManager.default.destinationOfSymbolicLink(atPath: path.path)) == nil else {
                throw OrganismError.invalidRelativePath("organism/boundaries")
            }
            path.deleteLastPathComponent()
        }
        return url
    }

    static func load(_ key: String, in repo: URL) throws -> OrganismBoundaryRules {
        let result = SchemaVersionedStore<OrganismBoundaryRules>().load(from: try file(key, in: repo))
        if case .missing = result { return OrganismBoundaryRules(snapshotId: key) }
        let stored = try result.get()
        guard stored.snapshotId == key else { throw OrganismBoundaryRules.Problem.stale }
        return stored
    }

    static func save(_ rules: OrganismBoundaryRules, replacing base: OrganismBoundaryRules, in repo: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        guard try load(rules.snapshotId, in: repo) == base else { throw OrganismBoundaryRules.Problem.stale }
        try SchemaVersionedStore<OrganismBoundaryRules>().save(rules, to: file(rules.snapshotId, in: repo))
    }

    static func freezeLiveRules(for snapshot: String, in repo: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        let url = try file(snapshot, in: repo)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        let live = try load(OrganismSnapshotIdentity.liveWorkspaceId(), in: repo)
        guard !live.rules.isEmpty else { return }
        try SchemaVersionedStore<OrganismBoundaryRules>().save(
            OrganismBoundaryRules(snapshotId: snapshot, rules: live.rules), to: url
        )
    }
}
