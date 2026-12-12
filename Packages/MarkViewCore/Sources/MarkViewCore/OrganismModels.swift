import CryptoKit
import Foundation

// MARK: - Constants & Identity

/// Version constants for the Code Organism analyzer, visual rules, and snapshot storage schema.
public enum OrganismConstants {
    public static let analyzerVersion = "2.5.0"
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
        var sanitized = ""
        sanitized.reserveCapacity(36)
        var lastWasDash = false
        for scalar in snapshotId.unicodeScalars {
            let v = scalar.value
            let isSafe = (v >= 0x30 && v <= 0x39)
                || (v >= 0x41 && v <= 0x5A)
                || (v >= 0x61 && v <= 0x7A)
                || v == 0x5F // _
                || v == 0x2D // -
            if isSafe {
                sanitized.unicodeScalars.append(scalar)
                lastWasDash = (v == 0x2D)
            } else if !lastWasDash && !sanitized.isEmpty {
                sanitized.append("-")
                lastWasDash = true
            }
            if sanitized.count >= 36 { break }
        }
        let prefix = sanitized.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let shortHash = String(digestHex.prefix(16))
        return prefix.isEmpty ? "snap-\(shortHash)" : "\(prefix)-\(shortHash)"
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

// MARK: - Program Model

/// Exact 1-based source location inside a modeled revision or captured snapshot.
public struct OrganismSourceLocation: Codable, Equatable, Hashable, Sendable {
    public var filePath: String
    public var line: Int
    public var endLine: Int?

    public init(filePath: String, line: Int, endLine: Int? = nil) {
        self.filePath = filePath
        self.line = line
        self.endLine = endLine
    }
}

/// Recognition precision reached by MarkView for a programming language (DEC-003).
public enum OrganismLanguagePrecision: String, Codable, Equatable, Hashable, Sendable {
    case filesOnly
    case filesAndFunctions
}

/// Summary of files and declaration-recognition precision reached for one language in a model.
public struct OrganismLanguageReport: Codable, Equatable, Hashable, Sendable {
    public var language: String
    public var precision: OrganismLanguagePrecision
    public var fileCount: Int
    public var functionCount: Int
    public var parsedFileCount: Int

    public init(
        language: String,
        precision: OrganismLanguagePrecision,
        fileCount: Int,
        functionCount: Int,
        parsedFileCount: Int
    ) {
        self.language = language
        self.precision = precision
        self.fileCount = fileCount
        self.functionCount = functionCount
        self.parsedFileCount = parsedFileCount
    }
}

/// Known entry point rendered as a port on its module organ (REQ-002).
public struct OrganismEntryPoint: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// `"programEntry" | "handler" | "processWorkflow"`
    public var kind: String
    public var filePath: String
    public var line: Int
    public var functionId: String?

    public init(
        id: String,
        name: String,
        kind: String,
        filePath: String,
        line: Int,
        functionId: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.filePath = filePath
        self.line = line
        self.functionId = functionId
    }
}

/// External Process workflow entry hint (first cited step of a Process workflow) merged as a port.
public struct OrganismExternalEntryHint: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var filePath: String
    public var line: Int

    public init(name: String, filePath: String, line: Int) {
        self.name = name
        self.filePath = filePath
        self.line = line
    }
}

/// A folder or language package represented as an organ in the 3D organism.
public struct OrganismModule: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var modulePath: String
    public var name: String
    public var parentId: String?
    public var primaryLanguage: String
    public var loc: Int
    public var fileCount: Int
    public var entryPoints: [OrganismEntryPoint]

    public init(
        id: String,
        modulePath: String,
        name: String,
        parentId: String?,
        primaryLanguage: String,
        loc: Int,
        fileCount: Int,
        entryPoints: [OrganismEntryPoint] = []
    ) {
        self.id = id
        self.modulePath = modulePath
        self.name = name
        self.parentId = parentId
        self.primaryLanguage = primaryLanguage
        self.loc = loc
        self.fileCount = fileCount
        self.entryPoints = entryPoints
    }
}

/// A source file represented as a cell inside its module organ.
public struct OrganismFile: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var moduleId: String
    public var modulePath: String
    public var filePath: String
    public var name: String
    public var language: String
    public var precision: OrganismLanguagePrecision
    public var loc: Int
    public var isParsed: Bool
    public var isProduction: Bool?
    public var sourceLocation: OrganismSourceLocation

    public init(
        id: String,
        moduleId: String,
        modulePath: String,
        filePath: String,
        name: String,
        language: String,
        precision: OrganismLanguagePrecision,
        loc: Int,
        isParsed: Bool,
        sourceLocation: OrganismSourceLocation
    ) {
        self.id = id
        self.moduleId = moduleId
        self.modulePath = modulePath
        self.filePath = filePath
        self.name = name
        self.language = language
        self.precision = precision
        self.loc = loc
        self.isParsed = isParsed
        self.sourceLocation = sourceLocation
    }
}

/// A recognized function or method represented as a sub-cell inside its file cell.
/// Its `id` never includes line numbers so edits above a declaration preserve identity.
public struct OrganismFunction: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var fileId: String
    public var moduleId: String
    public var modulePath: String
    public var filePath: String
    public var enclosingType: String?
    public var name: String
    public var qualifiedName: String
    public var language: String
    public var loc: Int
    public var sourceLocation: OrganismSourceLocation
    public var isEntryPoint: Bool
    /// Optional so a saved snapshot never gains inferred details from today's working tree.
    public var isPublicInterface: Bool?
    public var directCalls: [OrganismMessageCode.Call]?
    public var mutations: [OrganismStateMutation]?

    public init(
        id: String,
        fileId: String,
        moduleId: String,
        modulePath: String,
        filePath: String,
        enclosingType: String?,
        name: String,
        qualifiedName: String,
        language: String,
        loc: Int,
        sourceLocation: OrganismSourceLocation,
        isEntryPoint: Bool = false
    ) {
        self.id = id
        self.fileId = fileId
        self.moduleId = moduleId
        self.modulePath = modulePath
        self.filePath = filePath
        self.enclosingType = enclosingType
        self.name = name
        self.qualifiedName = qualifiedName
        self.language = language
        self.loc = loc
        self.sourceLocation = sourceLocation
        self.isEntryPoint = isEntryPoint
    }
}

/// Confidence level of a resolved static dependency (REQ-001).
public enum OrganismDependencyConfidence: String, Codable, Equatable, Hashable, Sendable {
    case confirmed
    case inferred
}

/// Source-line evidence supporting a dependency between two files.
public struct OrganismDependencyEvidence: Codable, Equatable, Hashable, Sendable {
    public var sourceFilePath: String
    public var targetFilePath: String
    public var line: Int
    public var snippet: String
    public var confidence: OrganismDependencyConfidence

    public init(
        sourceFilePath: String,
        targetFilePath: String,
        line: Int,
        snippet: String,
        confidence: OrganismDependencyConfidence
    ) {
        self.sourceFilePath = sourceFilePath
        self.targetFilePath = targetFilePath
        self.line = line
        self.snippet = snippet
        self.confidence = confidence
    }
}

/// Directed file-to-file dependency carrying all source lines that produced it.
public struct OrganismFileDependency: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var sourceFileId: String
    public var targetFileId: String
    public var sourceModuleId: String
    public var targetModuleId: String
    public var confidence: OrganismDependencyConfidence
    public var evidence: [OrganismDependencyEvidence]

    public init(
        id: String,
        sourceFileId: String,
        targetFileId: String,
        sourceModuleId: String,
        targetModuleId: String,
        confidence: OrganismDependencyConfidence,
        evidence: [OrganismDependencyEvidence]
    ) {
        self.id = id
        self.sourceFileId = sourceFileId
        self.targetFileId = targetFileId
        self.sourceModuleId = sourceModuleId
        self.targetModuleId = targetModuleId
        self.confidence = confidence
        self.evidence = evidence
    }
}

/// Aggregated inter-module vessel drawn between two organs, weighted by distinct source lines.
public struct OrganismModuleVessel: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var sourceModuleId: String
    public var targetModuleId: String
    public var confidence: OrganismDependencyConfidence
    public var distinctLineCount: Int
    public var evidence: [OrganismDependencyEvidence]

    public init(
        id: String,
        sourceModuleId: String,
        targetModuleId: String,
        confidence: OrganismDependencyConfidence,
        distinctLineCount: Int,
        evidence: [OrganismDependencyEvidence]
    ) {
        self.id = id
        self.sourceModuleId = sourceModuleId
        self.targetModuleId = targetModuleId
        self.confidence = confidence
        self.distinctLineCount = distinctLineCount
        self.evidence = evidence
    }
}

/// Complete language-independent program model for one snapshot of a repository.
public struct OrganismProgramModel: Codable, Equatable, Sendable {
    public var snapshotId: String
    public var sourceKind: OrganismSourceKind
    public var gitRevision: String
    public var analyzerVersion: String
    public var createdAt: Date
    public var modules: [OrganismModule]
    public var files: [OrganismFile]
    public var functions: [OrganismFunction]
    public var fileDependencies: [OrganismFileDependency]
    public var moduleVessels: [OrganismModuleVessel]
    public var languageReports: [OrganismLanguageReport]
    public var anatomy: OrganismAnatomy?
    public var boundaries: OrganismBoundaries?

    public init(
        snapshotId: String,
        sourceKind: OrganismSourceKind,
        gitRevision: String,
        analyzerVersion: String = OrganismConstants.analyzerVersion,
        createdAt: Date = Date(),
        modules: [OrganismModule],
        files: [OrganismFile],
        functions: [OrganismFunction],
        fileDependencies: [OrganismFileDependency],
        moduleVessels: [OrganismModuleVessel],
        languageReports: [OrganismLanguageReport],
        anatomy: OrganismAnatomy? = nil
    ) {
        self.snapshotId = snapshotId
        self.sourceKind = sourceKind
        self.gitRevision = gitRevision
        self.analyzerVersion = analyzerVersion
        self.createdAt = createdAt
        self.modules = modules
        self.files = files
        self.functions = functions
        self.fileDependencies = fileDependencies
        self.moduleVessels = moduleVessels
        self.languageReports = languageReports
        self.anatomy = anatomy
    }
}

// MARK: - 3D Spatial Layout & Persistence Models

/// 3D point or vector in organism world space.
public struct OrganismVec3: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public static let zero = OrganismVec3(x: 0, y: 0, z: 0)

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public var lengthSquared: Double {
        x * x + y * y + z * z
    }

    public var length: Double {
        lengthSquared.squareRoot()
    }

    public func distance(to other: OrganismVec3) -> Double {
        (self - other).length
    }

    public var normalized: OrganismVec3 {
        let len = length
        guard len > 1e-12 else { return OrganismVec3(x: 1, y: 0, z: 0) }
        return OrganismVec3(x: x / len, y: y / len, z: z / len)
    }

    static func + (lhs: OrganismVec3, rhs: OrganismVec3) -> OrganismVec3 {
        OrganismVec3(x: lhs.x + rhs.x, y: lhs.y + rhs.y, z: lhs.z + rhs.z)
    }

    static func - (lhs: OrganismVec3, rhs: OrganismVec3) -> OrganismVec3 {
        OrganismVec3(x: lhs.x - rhs.x, y: lhs.y - rhs.y, z: lhs.z - rhs.z)
    }

    static func * (lhs: OrganismVec3, rhs: Double) -> OrganismVec3 {
        OrganismVec3(x: lhs.x * rhs, y: lhs.y * rhs, z: lhs.z * rhs)
    }

    static func * (lhs: Double, rhs: OrganismVec3) -> OrganismVec3 {
        OrganismVec3(x: lhs * rhs.x, y: lhs * rhs.y, z: lhs * rhs.z)
    }
}

/// Saved 3D camera viewpoint for an organism snapshot.
public struct OrganismCameraState: Codable, Equatable, Hashable, Sendable {
    public var position: OrganismVec3
    public var target: OrganismVec3
    public var fov: Double

    public init(position: OrganismVec3, target: OrganismVec3, fov: Double = 45.0) {
        self.position = position
        self.target = target
        self.fov = fov
    }
}

/// World-space 3D center and radius of a module, file cell, or function cell.
public struct OrganismNodePlacement: Codable, Equatable, Hashable, Sendable {
    public var position: OrganismVec3
    public var radius: Double

    public init(position: OrganismVec3, radius: Double) {
        self.position = position
        self.radius = radius
    }
}

/// Persisted deterministic 3D coordinates and camera state for one snapshot (REQ-003).
public struct OrganismLayoutSnapshot: Codable, Equatable, Sendable {
    public var snapshotId: String
    public var sourceKind: OrganismSourceKind
    public var gitRevision: String
    public var analyzerVersion: String
    public var visualRulesVersion: String
    public var updatedAt: Date
    public var modulePositions: [String: OrganismNodePlacement]
    public var filePositions: [String: OrganismNodePlacement]
    public var functionPositions: [String: OrganismNodePlacement]
    public var camera: OrganismCameraState

    public init(
        snapshotId: String,
        sourceKind: OrganismSourceKind,
        gitRevision: String,
        analyzerVersion: String = OrganismConstants.analyzerVersion,
        visualRulesVersion: String = OrganismConstants.visualRulesVersion,
        updatedAt: Date = Date(),
        modulePositions: [String: OrganismNodePlacement],
        filePositions: [String: OrganismNodePlacement],
        functionPositions: [String: OrganismNodePlacement],
        camera: OrganismCameraState
    ) {
        self.snapshotId = snapshotId
        self.sourceKind = sourceKind
        self.gitRevision = gitRevision
        self.analyzerVersion = analyzerVersion
        self.visualRulesVersion = visualRulesVersion
        self.updatedAt = updatedAt
        self.modulePositions = modulePositions
        self.filePositions = filePositions
        self.functionPositions = functionPositions
        self.camera = camera
    }
}

/// Versioned snapshot artifact persisted under `.dde/organism/snapshots/`.
public struct OrganismSnapshotArtifact: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var model: OrganismProgramModel
    public var layout: OrganismLayoutSnapshot
    public var capturedSourcesRelativePath: String?

    public init(
        schemaVersion: Int = OrganismConstants.snapshotSchemaVersion,
        model: OrganismProgramModel,
        layout: OrganismLayoutSnapshot,
        capturedSourcesRelativePath: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.model = model
        self.layout = layout
        self.capturedSourcesRelativePath = capturedSourcesRelativePath
    }
}

/// Folder-filtered projection of a repository organism retaining exact repository coordinates (DEC-011).
public struct OrganismScopedView: Codable, Equatable, Sendable {
    public var folderPath: String?
    public var model: OrganismProgramModel
    public var layout: OrganismLayoutSnapshot

    public init(folderPath: String?, model: OrganismProgramModel, layout: OrganismLayoutSnapshot) {
        self.folderPath = folderPath
        self.model = model
        self.layout = layout
    }
}

/// Lightweight listing entry returned by `OrganismStorage.listSnapshots(in:)`.
public struct OrganismSnapshotSummary: Codable, Equatable, Hashable, Sendable {
    public var snapshotId: String
    public var sourceKind: OrganismSourceKind
    public var gitRevision: String
    public var updatedAt: Date
    public var moduleCount: Int
    public var fileCount: Int
    public var functionCount: Int

    public init(
        snapshotId: String,
        sourceKind: OrganismSourceKind,
        gitRevision: String,
        updatedAt: Date,
        moduleCount: Int,
        fileCount: Int,
        functionCount: Int
    ) {
        self.snapshotId = snapshotId
        self.sourceKind = sourceKind
        self.gitRevision = gitRevision
        self.updatedAt = updatedAt
        self.moduleCount = moduleCount
        self.fileCount = fileCount
        self.functionCount = functionCount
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
