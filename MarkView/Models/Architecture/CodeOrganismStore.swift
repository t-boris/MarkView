import Foundation
import MarkViewCore

/// Manages Code Organism snapshots, persistent layouts, OpenTelemetry trace recordings,
/// two-trace comparisons, and bound-snapshot source resolution for an X-Ray tab.
///
/// The commands live in the store's `+` files; the work they run off the main thread lives in the `Organism…` loaders.
/// The properties without `private(set)` are written by those files only.
@MainActor
final class CodeOrganismStore {
    /// The repository a command works on, and the folder of it the tab shows.
    struct RepositoryContext: Sendable {
        let repoRoot: URL
        let folderScope: String?
    }

    private weak var host: ArchitectureHost?
    let tasks = TaskBag()
    @Published var contentSearchRevision = 0
    var contentSearch: ContentSearchPayload?
    /// The file texts of the snapshot last searched, kept so that the next query does not read the repository again.
    var contentSearchTexts: (key: String, texts: [String: String])?
    private(set) var generation = 0
    /// Unfiltered repository-level artifact currently loaded; folder scope filters this without changing repository coordinates.
    var activeArtifact: OrganismSnapshotArtifact?
    private(set) var activeRepoRoot: URL?
    var pendingBoundary: OrganismSnapshotArtifact?
    @Published var revision = 0
    var state = State()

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

    /// Recover the repository-relative path when `url` is a cached commit file or captured local-edits file opened from Organism.
    func relativePath(for url: URL) -> String? {
        guard let repoRoot = activeRepoRoot ?? host?.projectRoot ?? host?.project else { return nil }
        return OrganismSourceResolver.relativePath(for: url, repoRoot: repoRoot)
    }

    // MARK: - Shared by the Commands

    func resolveContext(fallbackRoot: URL) -> RepositoryContext {
        let targetRoot = host?.project ?? fallbackRoot
        if let projectRoot = host?.projectRoot {
            let rel = ProjectPaths.relativePath(of: targetRoot, under: projectRoot)
            let scope = (rel?.isEmpty == false) ? rel : nil
            return RepositoryContext(repoRoot: projectRoot, folderScope: scope)
        }
        return RepositoryContext(repoRoot: targetRoot, folderScope: nil)
    }

    var architectureIndex: SourceIndexSnapshot? { host?.sourceIndex }
    var architectureSnapshot: ArchitectureSnapshot? { host?.snapshot }

    func processEntryHints() -> [OrganismExternalEntryHint] {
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

    /// Start a new generation: the results of the commands started before it are dropped.
    func nextGeneration() -> Int {
        generation += 1
        return generation
    }

    /// Run `work` off the main thread and hand its outcome to `apply`, unless the task was cancelled or, when a `ticket` is given,
    /// a newer generation started meanwhile. The task replaces the earlier one stored under `key`.
    func runDetached<Outcome: Sendable>(
        for key: String,
        ticket: Int?,
        work: @escaping @Sendable () async -> Outcome,
        apply: @escaping @MainActor @Sendable (CodeOrganismStore, Outcome) async -> Void
    ) -> Task<Void, Never> {
        let task = Task<Void, Never> { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { await work() }.value
            guard let self, !Task.isCancelled else { return }
            if let ticket, self.generation != ticket { return }
            await apply(self, outcome)
        }
        tasks.store(task, for: key)
        return task
    }

    func showFailure(_ error: Error) {
        state.error = error.localizedDescription
        revision += 1
    }

    func applyLoadedSnapshot(
        _ loaded: OrganismLoadedSnapshot, in context: RepositoryContext, keepRecordingsIfSameSnapshot: Bool
    ) {
        let artifact = loaded.artifact
        pendingBoundary = nil
        state.boundaryPreview = nil
        activeArtifact = artifact
        activeRepoRoot = context.repoRoot
        let scoped = OrganismAnatomyLayout.applyFolderScope(
            model: artifact.model,
            layout: artifact.layout,
            folderPath: context.folderScope
        )
        let scopedDiff = loaded.revisionDiff.map {
            OrganismRevisionDiffAnalyzer.applyFolderScope($0, folderPath: scoped.folderPath)
        }
        state.liveMode = artifact.model.sourceKind == .liveWorkspace
        state.activeGitRef = loaded.activeGitRef
        state.repoRoot = context.repoRoot.standardizedFileURL.path
        state.folderScope = scoped.folderPath
        state.currentSnapshotId = artifact.model.snapshotId
        state.model = scoped.model
        state.layout = scoped.layout
        state.snapshots = loaded.snapshots
        state.branches = loaded.branches
        state.recentCommits = loaded.commits
        state.recordings = loaded.recordings
        state.mappings = loaded.mappings
        state.revisionDiff = scopedDiff
        state.error = nil
        state.status = loaded.status
        if !keepRecordingsIfSameSnapshot || !activeRecordingBelongs(to: artifact) {
            state.activeRecording = nil
            state.comparison = nil
        }
        revision += 1
    }

    /// The playing recording was made on this snapshot and, if it froze boundary rules, on the rules the snapshot has now.
    private func activeRecordingBelongs(to artifact: OrganismSnapshotArtifact) -> Bool {
        guard state.activeRecording?.snapshotId == artifact.model.snapshotId else { return false }
        guard let recorded = state.activeRecording?.boundaryRules else { return true }
        return recorded == artifact.model.boundaries?.document
    }
}
