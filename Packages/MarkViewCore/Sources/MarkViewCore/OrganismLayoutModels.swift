import Foundation

// MARK: - 3D Spatial Layout & Persistence Models

/// 3D point or vector in organism world space.
public struct OrganismVec3: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public static let zero = OrganismVec3(x: 0, y: 0, z: 0)

    /// A point at the given world coordinates.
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

    /// Straight-line distance to `other` in world units.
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

    /// A camera at `position` looking at `target` with a vertical field of view in degrees.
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

    /// A sphere of `radius` centred on `position`.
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

    /// Where every module, file cell and function cell sits, by node identifier.
    public struct Placements: Equatable, Sendable {
        public var modules: [String: OrganismNodePlacement]
        public var files: [String: OrganismNodePlacement]
        public var functions: [String: OrganismNodePlacement]

        /// Groups the positions of the three node levels.
        public init(
            modules: [String: OrganismNodePlacement],
            files: [String: OrganismNodePlacement],
            functions: [String: OrganismNodePlacement]
        ) {
            self.modules = modules
            self.files = files
            self.functions = functions
        }
    }

    /// Captures a computed or filtered layout; a new layout is stamped with the current visual rules and time.
    public init(
        origin: OrganismSnapshotOrigin,
        visualRulesVersion: String = OrganismConstants.visualRulesVersion,
        updatedAt: Date = Date(),
        placements: Placements,
        camera: OrganismCameraState
    ) {
        self.snapshotId = origin.snapshotId
        self.sourceKind = origin.sourceKind
        self.gitRevision = origin.gitRevision
        self.analyzerVersion = origin.analyzerVersion
        self.visualRulesVersion = visualRulesVersion
        self.updatedAt = updatedAt
        self.modulePositions = placements.modules
        self.filePositions = placements.files
        self.functionPositions = placements.functions
        self.camera = camera
    }
}

/// Versioned snapshot artifact persisted under `.dde/organism/snapshots/`.
public struct OrganismSnapshotArtifact: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var model: OrganismProgramModel
    public var layout: OrganismLayoutSnapshot
    public var capturedSourcesRelativePath: String?

    /// Bundles what is written to disk for one snapshot, at the current schema version by default.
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

    /// Pairs the filtered model and layout with the folder they were filtered to (nil for the whole repository).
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

    /// The sizes shown next to a saved snapshot.
    public struct Counts: Equatable, Hashable, Sendable {
        public var modules: Int
        public var files: Int
        public var functions: Int

        /// Counts the nodes of each level.
        public init(modules: Int, files: Int, functions: Int) {
            self.modules = modules
            self.files = files
            self.functions = functions
        }
    }

    /// Summarises one saved snapshot for a listing.
    public init(
        snapshotId: String,
        sourceKind: OrganismSourceKind,
        gitRevision: String,
        updatedAt: Date,
        counts: Counts
    ) {
        self.snapshotId = snapshotId
        self.sourceKind = sourceKind
        self.gitRevision = gitRevision
        self.updatedAt = updatedAt
        self.moduleCount = counts.modules
        self.fileCount = counts.files
        self.functionCount = counts.functions
    }
}
