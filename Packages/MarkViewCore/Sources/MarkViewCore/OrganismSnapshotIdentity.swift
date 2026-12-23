import CryptoKit
import Foundation

// MARK: - Constants & Identity

/// Version constants for the Code Organism analyzer, visual rules, and snapshot storage schema.
public enum OrganismConstants {
    public static let analyzerVersion = "2.6.0"
    public static let visualRulesVersion = "2.0.0"
    public static let snapshotSchemaVersion = 1
}

/// Whether a Code Organism snapshot models a committed Git revision, a local-edit capture, or live workspace files.
public enum OrganismSourceKind: String, Codable, Equatable, Hashable, Sendable {
    case committed
    case localEdits
    case liveWorkspace
}

/// Deterministic identity, validation, digest, and filesystem-key helpers for Code Organism snapshots.
public enum OrganismSnapshotIdentity {
    /// Returns true if `hash` is a 40-character (SHA-1) or 64-character (SHA-256) lowercase hexadecimal commit hash.
    public static func isValidCommitHash(_ hash: String) -> Bool {
        let count = hash.utf8.count
        guard count == 40 || count == 64 else { return false }
        return hash.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x61 && byte <= 0x66)
        }
    }

    /// Snapshot identifier for a committed Git revision.
    public static func committedId(gitRevision: String) -> String {
        "commit:\(gitRevision)"
    }

    /// Snapshot identifier for a captured local-edit snapshot anchored at `baseCommit`.
    public static func localEditsId(baseCommit: String, contentDigest: String) -> String {
        "local:\(baseCommit):\(contentDigest.prefix(24))"
    }

    /// Snapshot identifier for a live local working-tree workspace view (DEC-014).
    public static func liveWorkspaceId(includeTestsAndDocs: Bool = false) -> String {
        includeTestsAndDocs ? "live:workspace:all" : "live:workspace"
    }

    /// Deterministic, collision-free, filesystem-safe filename key for a snapshot identifier.
    /// Never contains `:`, `/`, `\`, or `..`.
    public static func safeFilename(for snapshotId: String) -> String {
        let digestHex = SHA256.hash(data: Data(snapshotId.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let prefix = readablePrefix(of: snapshotId)
        let shortHash = String(digestHex.prefix(16))
        return prefix.isEmpty ? "snap-\(shortHash)" : "\(prefix)-\(shortHash)"
    }

    /// Up to 36 filesystem-safe characters of `snapshotId`; each run of other characters becomes one dash.
    private static func readablePrefix(of snapshotId: String) -> String {
        var sanitized = ""
        sanitized.reserveCapacity(36)
        var lastWasDash = false
        for scalar in snapshotId.unicodeScalars {
            if isFilenameSafe(scalar) {
                sanitized.unicodeScalars.append(scalar)
                lastWasDash = scalar == "-"
            } else if !lastWasDash && !sanitized.isEmpty {
                sanitized.append("-")
                lastWasDash = true
            }
            if sanitized.count >= 36 { break }
        }
        return sanitized.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// ASCII letters, digits, `_` and `-`.
    private static func isFilenameSafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "0"..."9", "A"..."Z", "a"..."z", "_", "-": return true
        default: return false
        }
    }

    /// Canonical SHA-256 hex digest over sorted `(path + "\0" + bytes.count + "\0" + bytes)`.
    public static func computeCanonicalDigest(files: [String: Data]) -> String {
        var hasher = SHA256()
        let nul = Data([0])
        for path in files.keys.sorted() {
            guard let bytes = files[path] else { continue }
            hasher.update(data: Data(path.utf8))
            hasher.update(data: nul)
            hasher.update(data: Data(String(bytes.count).utf8))
            hasher.update(data: nul)
            hasher.update(data: bytes)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Which repository state a model or layout describes and which analyzer read it.
public struct OrganismSnapshotOrigin: Equatable, Hashable, Sendable {
    public var snapshotId: String
    public var sourceKind: OrganismSourceKind
    public var gitRevision: String
    public var analyzerVersion: String

    /// Describes a snapshot; the analyzer is the current one unless the origin is copied from a saved snapshot.
    public init(
        snapshotId: String,
        sourceKind: OrganismSourceKind,
        gitRevision: String,
        analyzerVersion: String = OrganismConstants.analyzerVersion
    ) {
        self.snapshotId = snapshotId
        self.sourceKind = sourceKind
        self.gitRevision = gitRevision
        self.analyzerVersion = analyzerVersion
    }
}

/// Errors thrown by Code Organism model building and local storage operations.
public enum OrganismError: LocalizedError, Equatable, Sendable {
    case invalidGitRevision(String)
    case gitCommandFailed(String)
    case invalidRelativePath(String)
    case snapshotNotFound(String)
    case snapshotIdMismatch(expected: String, actual: String)
    case sourceDirectoryNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .invalidGitRevision(let rev):
            return "Invalid or unknown Git revision: \(rev)"
        case .gitCommandFailed(let detail):
            return "Git command failed: \(detail)"
        case .invalidRelativePath(let path):
            return "Invalid relative path outside snapshot root: \(path)"
        case .snapshotNotFound(let id):
            return "Organism snapshot not found: \(id)"
        case .snapshotIdMismatch(let expected, let actual):
            return "Snapshot ID mismatch: expected \(expected), found \(actual)"
        case .sourceDirectoryNotFound(let path):
            return "Captured source directory does not exist: \(path)"
        }
    }
}
