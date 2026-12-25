// MARK: - Living Biological Anatomy Models (DEC-013, DEC-014)

/// Physiological system a module belongs to: what the module is for. A system cuts across organs
/// (`OrganismOrganGroup`): one organ usually holds modules of several systems.
public enum OrganismPhysiologicalSystem: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case sensory
    case nervous
    case circulatory
    case digestive
    case skeletal
    case muscular
    /// Security: authentication, authorization, secrets, guards.
    case immune
    /// Types and contracts: shared types, schemas, generated protocol code.
    case connective
    /// Adapters and external I/O: clients of systems outside the repository.
    case respiratory

    /// Human-readable software-architecture display label for this layer (DEC-016).
    public var displayName: String {
        switch self {
        case .sensory: return "Interface"
        case .nervous: return "Core Logic"
        case .circulatory: return "Transport"
        case .digestive: return "Data"
        case .skeletal: return "Foundation"
        case .muscular: return "Runtime"
        case .immune: return "Security"
        case .connective: return "Types & Contracts"
        case .respiratory: return "Adapters & External I/O"
        }
    }

    /// Default cell-membrane rendering style for organs in this system.
    public var defaultMembraneStyle: String {
        switch self {
        case .sensory: return "dermal"
        case .nervous: return "neural"
        case .circulatory: return "vascular"
        case .digestive: return "visceral"
        case .skeletal: return "cartilage"
        case .muscular: return "striated"
        case .immune: return "cartilage"
        case .connective: return "cartilage"
        case .respiratory: return "dermal"
        }
    }
}

/// Communication protocol carried by an inter-organ vessel or channel.
public enum OrganismTransportProtocol: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case inProcess
    case bridge
    case httpRpc
    case grpc
    case ipcQueue
    case storage
    /// Publish/subscribe over a message bus (NATS, Kafka, RabbitMQ, ...).
    case messageBus

    /// Human-readable display label for the transport protocol.
    public var displayName: String {
        switch self {
        case .inProcess: return "In-Process"
        case .bridge: return "Bridge"
        case .httpRpc: return "HTTP/RPC"
        case .grpc: return "gRPC"
        case .ipcQueue: return "IPC/Queue"
        case .storage: return "Storage"
        case .messageBus: return "Events"
        }
    }
}

/// High-level application archetype inferred from the production codebase's anatomy.
public enum OrganismApplicationArchetype: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case desktopApp
    case webApp
    case backendService
    case cliOrTool
    case library
    case hybridSystem
}

/// Direction of signal or data exchange across the organism's outer boundary.
public enum OrganismExchangeDirection: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case inbound
    case outbound
    case bidirectional
}

/// Category of external peer communicating with the organism across its outer dermis.
public enum OrganismExternalPeerKind: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case user
    case networkClient
    case externalApi
    case filesystem
    case database
    case subprocess
    case queue
    case mcp
    case browser
}

/// Exact source-code line proving an external boundary exchange.
public struct OrganismExchangeEvidence: Codable, Equatable, Hashable, Sendable {
    public var filePath: String
    public var line: Int
    public var snippet: String
}

/// External stimulus or emission crossing the organism's outer boundary, with transport and wire format.
public struct OrganismExternalExchange: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var direction: OrganismExchangeDirection
    public var peerName: String
    public var peerKind: OrganismExternalPeerKind
    public var transport: OrganismTransportProtocol
    public var dataFormat: String
    public var summary: String
    public var connectedModuleIds: [String]
    public var evidence: [OrganismExchangeEvidence]
    public var position: OrganismVec3 = .zero
}

/// Breakdown of organs, files, LOC, and share for one physiological system.
public struct OrganismSystemShare: Codable, Equatable, Hashable, Sendable {
    public var system: OrganismPhysiologicalSystem
    public var organCount: Int
    public var fileCount: Int
    public var loc: Int
    public var percent: Int
}

/// Breakdown of vessel count and signal evidence lines for one transport protocol.
public struct OrganismProtocolShare: Codable, Equatable, Hashable, Sendable {
    public var transport: OrganismTransportProtocol
    public var vesselCount: Int
    public var signalCount: Int
}

/// Executive anatomical summary of what the application is, how complex it is, and what was filtered.
public struct OrganismBodyProfile: Codable, Equatable, Hashable, Sendable {
    public var archetype: OrganismApplicationArchetype
    public var archetypeLabel: String
    public var summary: String
    public var complexityScore: Int
    public var complexityBand: String
    public var systemBreakdown: [OrganismSystemShare]
    public var protocolBreakdown: [OrganismProtocolShare]
    public var excludedFilesCount: Int
    public var excludedSummary: String
    /// Records whether test/doc/config files were included when this snapshot was built (`nil` on legacy snapshots, DEC-020).
    public var includesTestsAndDocs: Bool?
}

/// Anatomical identity, zone, membrane style, and resting pulse of one module organ.
public struct OrganismOrganAnatomy: Codable, Equatable, Hashable, Sendable {
    public var moduleId: String
    public var system: OrganismPhysiologicalSystem
    public var organRole: String
    /// `"cranial" | "thoracic" | "axialSpine" | "visceral" | "lateralEffector" | "dermal"`
    public var anatomicalZone: String
    public var dominantProtocols: [OrganismTransportProtocol]
    /// `"dermal" | "neural" | "vascular" | "visceral" | "cartilage" | "striated"`
    public var cellMembraneStyle: String
    public var complexityWeight: Double
    public var pulseRateHz: Double
    /// The organ (`OrganismOrganGroup.id`) this module is a part of.
    public var groupId: String?
}

/// Facts behind an inferred boundary, tied to the files and entry points in this snapshot.
public struct OrganismBoundaryEvidence: Codable, Equatable, Hashable, Sendable {
    public var fileIds: [String]
    public var manifestPaths: [String]
    public var entryPointIds: [String]
    public var responsibility: String
}

/// An organ: the modules of one component (a service, an application, a package family). Its parts stay
/// together in space whatever system each of them belongs to.
public struct OrganismOrganGroup: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// Repository folder the organ covers; several folders when layers of one feature were joined.
    public var paths: [String]
    public var moduleIds: [String]
    /// Explicit file members when semantic boundaries split a directory across organs.
    public var fileIds: [String]?
    /// Explicit cell members. Other functions follow their source module.
    public var functionIds: [String]?
    public var loc: Int
    public var center: OrganismVec3 = .zero
    public var radius: Double = 0
    /// Absent on snapshots made before the Atlas.
    public var evidence: OrganismBoundaryEvidence?
    /// Project-specific grouping of collaborating organs, independent of each cell's physiological role.
    public var runtimeSystem: String? = nil
    public var runtimeRole: OrganismPhysiologicalSystem? = nil
    public var projectDefined: Bool?
    public var shared: Bool?
}

/// Distinguishes compile-time static imports from active runtime communication channels (DEC-018).
public enum OrganismChannelKind: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case staticImport
    case runtimeCall
    case runtimeProtocol
}

/// One concrete call, route, RPC, bridge message, SQL query, type reference, or import
/// flowing across an inter-module channel (DEC-018).
public struct OrganismChannelFlowElement: Codable, Equatable, Hashable, Sendable {
    public var name: String
    /// `"call" | "http" | "grpc" | "bridge" | "ipc" | "sql" | "typeRef" | "import"`
    public var kind: String
    public var sourceFilePath: String
    public var targetFilePath: String
    public var line: Int
    public var snippet: String
}

/// Protocol-classified inter-organ communication channel corresponding to an `OrganismModuleVessel`.
public struct OrganismProtocolChannel: Codable, Equatable, Hashable, Sendable {
    public var vesselId: String
    public var sourceModuleId: String
    public var targetModuleId: String
    public var primaryProtocol: OrganismTransportProtocol
    public var detectedProtocols: [OrganismTransportProtocol]
    public var physiologicalSystem: OrganismPhysiologicalSystem
    public var payloadLabel: String
    public var signalCount: Int
    public var isBidirectional: Bool
    public var channelKind: OrganismChannelKind?
    public var flowingElements: [OrganismChannelFlowElement]?
}

/// One hop along a statically discovered physiological vital flow.
public struct OrganismVitalFlowStep: Codable, Equatable, Hashable, Sendable {
    public var index: Int
    public var fromModuleId: String
    public var toModuleId: String
    public var fromFileId: String?
    public var toFileId: String?
    public var fromFunctionId: String?
    public var toFunctionId: String?
    public var vesselId: String?
    public var transport: OrganismTransportProtocol
    public var actionLabel: String
    public var sourcePath: String
    public var line: Int
    public var startPhase: Double
    public var endPhase: Double
}

/// Statically discovered physiological pathway from an entry receptor through protocol channels.
public struct OrganismVitalFlow: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var entryPointName: String
    public var entryModuleId: String
    public var entryFilePath: String
    public var entryLine: Int
    public var protocols: [OrganismTransportProtocol]
    public var involvedModuleIds: [String]
    public var steps: [OrganismVitalFlowStep]
    public var cycleDurationSec: Double
    public var inboundExchangeId: String?
    public var outboundExchangeIds: [String] = []
}

/// Ellipsoidal bounding envelope for rendering the organism's translucent dermis.
public struct OrganismBodyEnvelope: Codable, Equatable, Hashable, Sendable {
    public var center: OrganismVec3
    public var radii: OrganismVec3

    /// Public because the app builds an envelope itself when it settles a saved layout.
    public init(center: OrganismVec3, radii: OrganismVec3) {
        self.center = center
        self.radii = radii
    }
}

// MARK: - Security Posture & Controls (DEC-019)

/// High-level engineering category of a detected security defense mechanism (DEC-019).
public enum OrganismSecurityCategory: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case authAccess
    case perimeterIsolation
    case inputValidation
    case secretsCrypto
    case executionEgress

    public var displayName: String {
        switch self {
        case .authAccess: return "Auth & Access"
        case .perimeterIsolation: return "Perimeter & Isolation"
        case .inputValidation: return "Input & Contract Guards"
        case .secretsCrypto: return "Secrets & Crypto"
        case .executionEgress: return "Execution & Egress Guards"
        }
    }
}

/// Protection level assessed for an external I/O boundary (DEC-019).
public enum OrganismBoundaryProtectionStatus: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case protected
    case partial
    case exposed
}

/// One statically detected security control with owning modules, covered boundaries, and source evidence (DEC-019).
public struct OrganismSecurityControl: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var category: OrganismSecurityCategory
    public var title: String
    public var threatMitigated: String
    public var summary: String
    public var moduleIds: [String]
    public var protectedExchangeIds: [String]
    public var evidence: [OrganismExchangeEvidence]
}

/// Boundary-level security assessment mapping an external I/O entry/exit point to its active controls or gaps (DEC-019).
public struct OrganismBoundarySecurityAssessment: Codable, Equatable, Hashable, Sendable {
    public var exchangeId: String
    public var peerName: String
    public var peerKind: OrganismExternalPeerKind
    public var direction: OrganismExchangeDirection
    public var status: OrganismBoundaryProtectionStatus
    public var controlIds: [String]
    public var connectedModuleIds: [String]
    public var gapSummary: String?
}

/// Complete evidence-backed security posture for a codebase (DEC-019).
public struct OrganismSecurityPosture: Codable, Equatable, Hashable, Sendable {
    public var controls: [OrganismSecurityControl]
    public var boundaryAssessments: [OrganismBoundarySecurityAssessment]
    public var protectedBoundaryCount: Int
    public var partialBoundaryCount: Int
    public var exposedBoundaryCount: Int
    public var guardedModuleIds: [String]
    public var exposedModuleIds: [String]
    public var summary: String
}

/// Complete Living Biological Anatomy attachment on an `OrganismProgramModel`.
public struct OrganismAnatomy: Codable, Equatable, Sendable {
    public var profile: OrganismBodyProfile
    public var organs: [String: OrganismOrganAnatomy]
    public var channels: [OrganismProtocolChannel]
    public var vitalFlows: [OrganismVitalFlow]
    public var spineAxis: [OrganismVec3]
    public var bodyBounds: OrganismBodyEnvelope
    public var externalExchanges: [OrganismExternalExchange] = []
    public var security: OrganismSecurityPosture?
    public var organGroups: [OrganismOrganGroup]?
    public var messageBuses: [OrganismMessageBus]?
    public var sites: OrganismSystemSites?
}
