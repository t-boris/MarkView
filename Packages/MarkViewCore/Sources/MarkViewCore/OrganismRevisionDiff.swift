import Foundation

/// Architectural diff classification for a module, channel, or external I/O boundary between two revisions (DEC-020).
public enum OrganismDiffStatus: String, Codable, Equatable, Hashable, Sendable {
    case added
    case removed
    case modified
    case unchanged
}

/// Architectural diff details for one function/method inside a compared file (DEC-021).
public struct OrganismFunctionDiff: Codable, Equatable, Hashable, Sendable {
    public var functionId: String
    public var filePath: String
    public var name: String
    public var qualifiedName: String
    public var enclosingType: String?
    public var status: OrganismDiffStatus
    public var lineBefore: Int?
    public var lineAfter: Int?
    public var locBefore: Int
    public var locAfter: Int
    public var locDelta: Int
}

/// Architectural diff details for one file and its functions between two revisions (DEC-021).
public struct OrganismFileDiff: Codable, Equatable, Hashable, Sendable {
    public var fileId: String
    public var moduleId: String
    public var filePath: String
    public var name: String
    public var language: String
    public var status: OrganismDiffStatus
    public var locBefore: Int
    public var locAfter: Int
    public var locDelta: Int
    public var functions: [OrganismFunctionDiff]
}

/// Architectural diff details for one module between a base revision and a target revision (DEC-020).
public struct OrganismModuleDiff: Codable, Equatable, Hashable, Sendable {
    public var moduleId: String
    public var name: String
    public var modulePath: String
    public var status: OrganismDiffStatus
    public var locBefore: Int
    public var locAfter: Int
    public var locDelta: Int
    public var filesBefore: Int
    public var filesAfter: Int
    public var functionsBefore: Int
    public var functionsAfter: Int
    public var addedFiles: [String]
    public var removedFiles: [String]
    public var modifiedFiles: [String]
    public var system: OrganismPhysiologicalSystem?
}

/// Architectural diff for an inter-module channel between base and target revisions (DEC-020).
public struct OrganismChannelDiff: Codable, Equatable, Hashable, Sendable {
    public var vesselId: String
    public var sourceModuleId: String
    public var targetModuleId: String
    public var sourceName: String
    public var targetName: String
    public var status: OrganismDiffStatus
    public var protocolBefore: OrganismTransportProtocol?
    public var protocolAfter: OrganismTransportProtocol?
    public var channelKind: OrganismChannelKind?
    public var lineDelta: Int
}

/// Architectural diff for an external boundary I/O interface between two revisions (DEC-020).
public struct OrganismExchangeDiff: Codable, Equatable, Hashable, Sendable {
    public var exchangeId: String
    public var peerName: String
    public var direction: OrganismExchangeDirection
    public var status: OrganismDiffStatus
    public var dataFormat: String
}

/// Security posture changes between two revisions (DEC-019, DEC-020).
public struct OrganismSecurityDiff: Codable, Equatable, Hashable, Sendable {
    public var addedControlIds: [String]
    public var removedControlIds: [String]
    public var addedControlTitles: [String]
    public var removedControlTitles: [String]
    public var newlyExposedBoundaries: [String]
    public var newlyProtectedBoundaries: [String]
    public var summary: String
}

/// Full architectural diff between a base revision (e.g. `main` or commit A) and a target revision
/// (e.g. `Live Local`, a PR branch, or commit B) (DEC-020).
public struct OrganismRevisionDiff: Codable, Equatable, Sendable {
    public var baseLabel: String
    public var baseRevision: String
    public var targetLabel: String
    public var targetRevision: String
    public var includeTestsAndDocs: Bool
    public var summary: String
    public var addedModuleCount: Int
    public var modifiedModuleCount: Int
    public var removedModuleCount: Int
    public var unchangedModuleCount: Int
    public var addedFileCount: Int
    public var modifiedFileCount: Int
    public var removedFileCount: Int
    public var locDelta: Int
    public var modules: [OrganismModuleDiff]
    public var files: [OrganismFileDiff]
    public var channels: [OrganismChannelDiff]
    public var externalExchanges: [OrganismExchangeDiff]
    public var security: OrganismSecurityDiff?
    public var removedModuleModels: [OrganismModule]
    public var removedModulePositions: [String: OrganismNodePlacement]
}

/// One side of a comparison: the parsed program, the source texts it was parsed from
/// and the name the revision is shown under.
public struct OrganismDiffSnapshot: Sendable {
    public let model: OrganismProgramModel
    public let files: [String: String]
    public let label: String

    /// `files` is keyed by repository-relative path; a path without text is compared by size and symbols.
    public init(model: OrganismProgramModel, files: [String: String] = [:], label: String) {
        self.model = model
        self.files = files
        self.label = label
    }
}
