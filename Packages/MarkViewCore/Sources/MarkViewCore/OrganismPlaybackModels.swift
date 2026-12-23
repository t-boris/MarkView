// MARK: - Playback State Models (REQ-005)

/// Causal pulse category rendered on the 3D organism during trace playback.
public enum OrganismPulseKind: String, Codable, Equatable, Hashable, Sendable {
    case parentChild
    case message
    case retry
}

/// Active causal pulse animating between two mapped source targets at a playback instant.
public struct OrganismActivePulse: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var kind: OrganismPulseKind
    public var fromSpanKey: String
    public var toSpanKey: String
    public var fromResolution: OrganismSpanResolution
    public var toResolution: OrganismSpanResolution
    public var startOffsetMs: Double
    public var endOffsetMs: Double
    public var progress: Double
    public var label: String?

    /// Which pulse this is.
    public struct Identity: Equatable, Hashable, Sendable {
        public var id: String
        public var kind: OrganismPulseKind

        /// Names a pulse of the given causal category.
        public init(id: String, kind: OrganismPulseKind) {
            self.id = id
            self.kind = kind
        }
    }

    /// The span a pulse leaves from or arrives at, with its place in the source.
    public struct Endpoint: Equatable, Hashable, Sendable {
        public var spanKey: String
        public var resolution: OrganismSpanResolution

        /// Ties a span to how it resolved to a source target.
        public init(spanKey: String, resolution: OrganismSpanResolution) {
            self.spanKey = spanKey
            self.resolution = resolution
        }
    }

    /// The interval a pulse travels in and how far along it is.
    public struct Timing: Equatable, Hashable, Sendable {
        public var startOffsetMs: Double
        public var endOffsetMs: Double
        public var progress: Double

        /// Describes a pulse interval; `progress` runs from 0 to 1.
        public init(startOffsetMs: Double, endOffsetMs: Double, progress: Double) {
            self.startOffsetMs = startOffsetMs
            self.endOffsetMs = endOffsetMs
            self.progress = progress
        }
    }

    /// Builds a pulse travelling from `source` to `target` at one playback instant.
    public init(identity: Identity, source: Endpoint, target: Endpoint, timing: Timing, label: String? = nil) {
        self.id = identity.id
        self.kind = identity.kind
        self.fromSpanKey = source.spanKey
        self.toSpanKey = target.spanKey
        self.fromResolution = source.resolution
        self.toResolution = target.resolution
        self.startOffsetMs = timing.startOffsetMs
        self.endOffsetMs = timing.endOffsetMs
        self.progress = timing.progress
        self.label = label
    }
}

/// Profiled message send or receive event that has occurred at or before the current playback instant.
public struct OrganismPlaybackMessageEvent: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var spanKey: String
    public var kind: OrganismSpanEventKind
    public var offsetMs: Double
    public var messageId: String?
    public var destination: String?
    public var resolution: OrganismSpanResolution

    /// What was sent or received, and when.
    public struct Message: Equatable, Hashable, Sendable {
        public var kind: OrganismSpanEventKind
        public var offsetMs: Double
        public var messageId: String?
        public var destination: String?

        /// Describes one profiled send or receive.
        public init(kind: OrganismSpanEventKind, offsetMs: Double, messageId: String? = nil, destination: String? = nil) {
            self.kind = kind
            self.offsetMs = offsetMs
            self.messageId = messageId
            self.destination = destination
        }
    }

    /// Attributes `message` to the span that recorded it.
    public init(id: String, spanKey: String, message: Message, resolution: OrganismSpanResolution) {
        self.id = id
        self.spanKey = spanKey
        self.kind = message.kind
        self.offsetMs = message.offsetMs
        self.messageId = message.messageId
        self.destination = message.destination
        self.resolution = resolution
    }
}

/// Complete deterministic playback state at one elapsed-time instant `elapsedMs` (REQ-005).
public struct OrganismPlaybackFrame: Codable, Equatable, Sendable {
    public var elapsedMs: Double
    public var activeSpanKeys: [String]
    public var activeWaitingSpanKeys: [String]
    public var activeUnmappedSpanKeys: [String]
    public var activeGapIds: [String]
    public var activePulses: [OrganismActivePulse]
    public var occurredMessageEvents: [OrganismPlaybackMessageEvent]
    public var errorMarkerSpanKeys: [String]

    /// The keys of the spans that light up at one instant.
    public struct SpanActivity: Equatable, Sendable {
        public var active: [String]
        public var waiting: [String]
        public var unmapped: [String]
        public var errorMarkers: [String]

        /// Sorts span keys by how they are drawn.
        public init(active: [String], waiting: [String], unmapped: [String], errorMarkers: [String]) {
            self.active = active
            self.waiting = waiting
            self.unmapped = unmapped
            self.errorMarkers = errorMarkers
        }
    }

    /// Assembles the state shown at `elapsedMs`.
    public init(
        elapsedMs: Double,
        spans: SpanActivity,
        activeGapIds: [String],
        activePulses: [OrganismActivePulse],
        occurredMessageEvents: [OrganismPlaybackMessageEvent]
    ) {
        self.elapsedMs = elapsedMs
        self.activeSpanKeys = spans.active
        self.activeWaitingSpanKeys = spans.waiting
        self.activeUnmappedSpanKeys = spans.unmapped
        self.activeGapIds = activeGapIds
        self.activePulses = activePulses
        self.occurredMessageEvents = occurredMessageEvents
        self.errorMarkerSpanKeys = spans.errorMarkers
    }
}
