import Foundation

// MARK: - Import & Comparison Errors

/// Fail-closed validation errors for Code Organism trace import and two-trace comparison.
public enum OrganismTraceImportError: Error, LocalizedError, Equatable, Sendable {
    case missingManifest(String)
    case missingSpans(String)
    case invalidManifestSchemaVersion(Int?)
    case missingOrInvalidGitCommit(String?)
    case conflictingGitCommit(manifest: String, spanMetadata: String)
    case missingSourceSnapshotId
    case snapshotBaseCommitMismatch(snapshotId: String, gitCommit: String)
    case snapshotNotFound(String)
    case sourceDigestMismatch(expected: String, actual: String)
    case invalidOTLPJSON(String)
    case invalidComparisonFields(String)
    case incompatibleSnapshotsForComparison(snapshotA: String, snapshotB: String)

    public var errorDescription: String? {
        switch self {
        case .missingManifest, .missingSpans, .invalidManifestSchemaVersion, .invalidOTLPJSON, .invalidComparisonFields:
            return bundleDescription
        case .missingOrInvalidGitCommit, .conflictingGitCommit:
            return revisionDescription
        case .missingSourceSnapshotId, .snapshotBaseCommitMismatch, .snapshotNotFound, .sourceDigestMismatch,
             .incompatibleSnapshotsForComparison:
            return snapshotDescription
        }
    }

    /// The text for a bundle whose files or fields cannot be read.
    private var bundleDescription: String? {
        switch self {
        case .missingManifest(let path):
            return "Recording bundle is missing manifest.json: \(path)"
        case .missingSpans(let path):
            return "Recording bundle is missing spans.json: \(path)"
        case .invalidManifestSchemaVersion(let version):
            if let version {
                return "Unsupported manifest schemaVersion \(version); expected \(OrganismTraceConstants.manifestSchemaVersion)."
            }
            return "Recording manifest is missing a valid integer schemaVersion (expected \(OrganismTraceConstants.manifestSchemaVersion))."
        case .invalidOTLPJSON(let detail):
            return "Invalid recording bundle or OTLP/JSON payload: \(detail)"
        case .invalidComparisonFields(let detail):
            return "Invalid comparison or timing fields in recording: \(detail)"
        default:
            return nil
        }
    }

    /// The text for a Git revision that is missing, invalid or contradicted.
    private var revisionDescription: String? {
        switch self {
        case .missingOrInvalidGitCommit(let raw):
            if let raw, !raw.isEmpty {
                return "Recording manifest gitCommit is not a valid full Git commit hash in the repository: \(raw)"
            }
            return "Recording manifest is missing a valid full Git commit hash (gitCommit)."
        case .conflictingGitCommit(let manifest, let spanMetadata):
            return "Revision conflict: manifest gitCommit (\(manifest)) conflicts with span resource metadata (\(spanMetadata))."
        default:
            return nil
        }
    }

    /// The text for a source snapshot that cannot be identified, found or compared.
    private var snapshotDescription: String? {
        switch self {
        case .missingSourceSnapshotId:
            return "Local-edits recording manifest is missing required sourceSnapshotId."
        case .snapshotBaseCommitMismatch(let snapshotId, let gitCommit):
            return "Snapshot identity \(snapshotId) does not match declared base commit \(gitCommit)."
        case .snapshotNotFound(let snapshotId):
            return "Captured source snapshot could not be found for snapshotId: \(snapshotId)."
        case .sourceDigestMismatch(let expected, let actual):
            return "Captured source tree digest mismatch: manifest declared \(expected), materialized \(actual)."
        case .incompatibleSnapshotsForComparison(let snapshotA, let snapshotB):
            return "Cannot compare recordings from different source snapshots: \(snapshotA) vs \(snapshotB)."
        default:
            return nil
        }
    }
}
