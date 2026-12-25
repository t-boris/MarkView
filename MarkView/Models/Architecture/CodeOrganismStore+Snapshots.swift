import Foundation
import MarkViewCore

/// Building, comparing, reopening and capturing snapshots.
extension CodeOrganismStore {
    /// Only refresh an already open live anatomy. Never interrupt boundary editing,
    /// a comparison, a recording or a pinned revision.
    func refreshLiveGrouping(root: URL) {
        guard activeRepoRoot?.standardizedFileURL == root.standardizedFileURL,
              activeArtifact?.model.sourceKind == .liveWorkspace, state.liveMode,
              !state.loading, !state.building, !state.importing, state.folderScope == nil,
              state.revisionDiff == nil, state.comparison == nil, state.activeRecording == nil,
              pendingBoundary == nil, state.boundaryPreview == nil else { return }
        build(includeTestsAndDocs: state.includeTestsAndDocs, root: root)
    }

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
        let analysis = OrganismAnalysisRequest(
            repoRoot: context.repoRoot, includeTestsAndDocs: includeTestsAndDocs, processEntryHints: processEntryHints(),
            architecture: context.folderScope == nil ? architectureSnapshot : nil,
            index: context.folderScope == nil ? architectureIndex : nil
        )
        let previousArtifact = activeArtifact
        let trimmedRev = gitRevision?.trimmingCharacters(in: .whitespacesAndNewlines)
        let useCommitMode = (mode == "commit") || (mode == nil && trimmedRev?.isEmpty == false)
        let ticket = nextGeneration()
        showBuildStarted(analysis, context: context, commitMode: useCommitMode, revision: trimmedRev)

        return loadSnapshotTask(in: context, ticket: ticket, keepRecordingsIfSameSnapshot: true,
                                finished: { $0.building = false }, work: {
            if useCommitMode {
                return OrganismSnapshotBuilds.revision(trimmedRev, analysis, previousArtifact: previousArtifact)
            }
            return OrganismSnapshotBuilds.liveWorkspace(analysis, previousArtifact: previousArtifact)
        })
    }

    private func showBuildStarted(
        _ analysis: OrganismAnalysisRequest, context: RepositoryContext, commitMode: Bool, revision requested: String?
    ) {
        state.building = true
        state.liveMode = !commitMode
        state.includeTestsAndDocs = analysis.includeTestsAndDocs
        state.activeGitRef = commitMode ? (requested ?? "HEAD") : nil
        state.revisionDiff = nil
        state.error = nil
        state.repoRoot = context.repoRoot.standardizedFileURL.path
        state.folderScope = context.folderScope
        if commitMode {
            let label = requested.map { $0.count > 12 ? String($0.prefix(8)) : $0 } ?? "HEAD"
            state.status = "Analyzing \(label)…"
        } else {
            state.status = "Analyzing live architecture…"
        }
        revision += 1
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
            clearRevisionComparison()
            return nil
        }

        let context = resolveContext(fallbackRoot: root)
        let analysis = OrganismAnalysisRequest(
            repoRoot: context.repoRoot, includeTestsAndDocs: includeTestsAndDocs, processEntryHints: processEntryHints()
        )
        let trimmedTarget = targetRevision?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetRef = (trimmedTarget?.isEmpty == false && trimmedTarget != "live") ? trimmedTarget : nil

        let ticket = nextGeneration()
        state.building = true
        state.includeTestsAndDocs = includeTestsAndDocs
        state.error = nil
        state.repoRoot = context.repoRoot.standardizedFileURL.path
        state.folderScope = context.folderScope
        let shortBase = baseRef.count > 16 ? String(baseRef.prefix(8)) : baseRef
        let shortTarget = targetRef.map { $0.count > 16 ? String($0.prefix(8)) : $0 } ?? "Live Local"
        state.status = "Comparing \(shortBase) → \(shortTarget)…"
        revision += 1

        return loadSnapshotTask(in: context, ticket: ticket, keepRecordingsIfSameSnapshot: false,
                                finished: { $0.building = false }, work: {
            OrganismRevisionComparison.compare(base: baseRef, target: targetRef, analysis)
        })
    }

    private func clearRevisionComparison() {
        state.revisionDiff = nil
        state.error = nil
        if let mod = state.model {
            let archetype = mod.anatomy?.profile.archetypeLabel ?? "Application"
            state.status = "\(archetype) · \(mod.modules.count) modules, \(mod.files.count) files"
        }
        revision += 1
    }

    /// Reopen a persisted snapshot by identity, restoring its saved coordinates and camera (REQ-003).
    @discardableResult
    func selectSnapshot(snapshotId: String, root: URL) -> Task<Void, Never>? {
        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let ticket = nextGeneration()
        state.loading = true
        state.error = nil
        state.status = "Loading snapshot…"
        revision += 1

        return loadSnapshotTask(in: context, ticket: ticket, keepRecordingsIfSameSnapshot: true,
                                finished: { $0.loading = false }, work: {
            OrganismSnapshotLoader.load(snapshotId: snapshotId, repoRoot: repoRoot)
        })
    }

    /// Capture the current working tree (including untracked files) as a distinct local-edits snapshot (DEC-007).
    @discardableResult
    func captureLocalSnapshot(root: URL) -> Task<Void, Never>? {
        let context = resolveContext(fallbackRoot: root)
        let repoRoot = context.repoRoot
        let entryHints = processEntryHints()
        let previousArtifact = activeArtifact
        let ticket = nextGeneration()
        state.building = true
        state.error = nil
        state.status = "Capturing working tree snapshot…"
        revision += 1

        return loadSnapshotTask(in: context, ticket: ticket, keepRecordingsIfSameSnapshot: true,
                                finished: { $0.building = false }, work: {
            OrganismSnapshotBuilds.localCapture(
                repoRoot: repoRoot, previousArtifact: previousArtifact, processEntryHints: entryHints
            )
        })
    }

    /// The common end of the commands above: show the loaded snapshot, or the reason there is none.
    private func loadSnapshotTask(
        in context: RepositoryContext,
        ticket: Int,
        keepRecordingsIfSameSnapshot: Bool,
        finished: @escaping @MainActor @Sendable (inout State) -> Void,
        work: @escaping @Sendable () -> Result<OrganismLoadedSnapshot, Error>
    ) -> Task<Void, Never> {
        runDetached(for: "organism-build", ticket: ticket, work: { work() }, apply: { store, outcome in
            finished(&store.state)
            switch outcome {
            case .success(let loaded):
                store.applyLoadedSnapshot(loaded, in: context, keepRecordingsIfSameSnapshot: keepRecordingsIfSameSnapshot)
            case .failure(let error):
                store.state.status = nil
                store.showFailure(error)
            }
        })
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
}
