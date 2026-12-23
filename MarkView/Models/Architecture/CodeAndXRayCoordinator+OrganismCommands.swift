import Foundation
import MarkViewCore

extension CodeAndXRayCoordinator {
    /// The snapshots of the Code Organism: building, the camera, searching and sources.
    func performOrganismSnapshot(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        switch command {
        case .organismBuild(let mode, let gitRevision, let includeTestsAndDocs):
            architecture.organism.build(
                mode: mode,
                gitRevision: gitRevision,
                includeTestsAndDocs: includeTestsAndDocs,
                root: root
            )
        case .organismSelectSnapshot(let snapshotId):
            architecture.organism.selectSnapshot(snapshotId: snapshotId, root: root)
        case .organismCaptureLocal:
            architecture.organism.captureLocalSnapshot(root: root)
        case .organismCamera(let snapshotId, let camera):
            architecture.organism.saveCamera(camera, snapshotId: snapshotId, root: root)
        case .organismSearchContent(let query):
            architecture.organism.searchContent(query: query, root: root)
        case .organismOpenSource(let request):
            openOrganismSource(request, root: root, architecture: architecture)
        default:
            break
        }
    }

    /// What the person corrects in a snapshot: its boundaries and its mappings.
    func performOrganismEdit(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        switch command {
        case .organismBoundaryPreview(let snapshot, let token, let edit):
            architecture.organism.changeBoundary(snapshotId: snapshot, token: token, edit: edit, root: root)
        case .organismBoundaryApply(let snapshot, let token):
            architecture.organism.changeBoundary(snapshotId: snapshot, token: token, root: root)
        case .organismSaveMapping(let request):
            architecture.organism.saveMapping(request, root: root)
        case .organismDeleteMapping(let kind, let id):
            architecture.organism.deleteMapping(kind: kind, id: id, root: root)
        default:
            break
        }
    }

    /// The recordings of the Code Organism and their comparisons.
    func performOrganismRecording(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        switch command {
        case .organismImportTrace(let path):
            if let path {
                architecture.organism.importTrace(bundleURL: URL(fileURLWithPath: path), root: root)
            } else if let picked = prompts.chooseFiles(allowsMultiple: false, allowsDirectories: true)?.first {
                architecture.organism.importTrace(bundleURL: picked, root: root)
            }
        case .organismSelectRecording(let recordingId):
            architecture.organism.selectRecording(recordingId: recordingId, root: root)
        case .organismCompare(let idA, let idB):
            architecture.organism.compareRecordings(recordingIdA: idA, recordingIdB: idB, root: root)
        case .organismCompareRevisions(let baseRevision, let targetRevision, let includeTestsAndDocs):
            architecture.organism.compareRevisions(
                baseRevision: baseRevision,
                targetRevision: targetRevision,
                includeTestsAndDocs: includeTestsAndDocs,
                root: root
            )
        case .organismDeleteRecording(let recordingId):
            architecture.organism.deleteRecording(recordingId: recordingId, root: root)
        default:
            break
        }
    }

    private func openOrganismSource(_ request: XRayCommand.OrganismOpenSource, root: URL, architecture: ArchitectureStore) {
        tasks.store(Task { @MainActor [weak self] in
            guard let self else { return }
            if let sourceURL = await architecture.organism.resolveSourceURL(
                snapshotId: request.snapshotId,
                path: request.path,
                root: root
            ) {
                guard !Task.isCancelled else { return }
                self.host?.openFile(sourceURL, line: request.line, endLine: request.endLine)
                return
            }
            // An unavailable historical site must never open a different working-tree revision.
            guard !Task.isCancelled else { return }
            architecture.organism.reportUnavailableSource()
        }, for: "organism-open-source")
    }
}
