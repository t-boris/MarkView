import Foundation
import MarkViewCore

/// What a `CodeOrganismStore` publishes to the editor page.
extension CodeOrganismStore {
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
}
