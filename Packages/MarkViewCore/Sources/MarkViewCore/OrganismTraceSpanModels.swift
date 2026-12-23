import Foundation

// MARK: - Span Status, Resolution, Links & Events

/// OpenTelemetry span status code normalized for Code Organism playback and comparison.
public enum OrganismSpanStatusCode: String, Codable, Equatable, Hashable, Sendable {
    case unset
    case ok
    case error
}

/// Whether a span resolved to a unique source target in its bound snapshot.
public enum OrganismSpanResolutionStatus: String, Codable, Equatable, Hashable, Sendable {
    case mapped
    case unmapped
}

/// Which tier of the 3-tier resolution order produced the span's source mapping (DEC-008).
public enum OrganismSpanResolutionSource: String, Codable, Equatable, Hashable, Sendable {
    case projectServiceOperation
    case codeAttributes
    case projectServiceOnly
    case none
}

/// Target granularity reached when mapping a span to the bound organism snapshot.
public enum OrganismSpanResolutionPrecision: String, Codable, Equatable, Hashable, Sendable {
    case function
    case file
    case module
    case none
}

/// The snapshot elements and source position a resolved span points at.
public struct OrganismSourceReference: Equatable, Hashable, Sendable {
    public var moduleId: String?
    public var fileId: String?
    public var functionId: String?
    public var filePath: String?
    public var line: Int?

    /// Creates a reference; a module-level target carries only `moduleId`.
    public init(
        moduleId: String? = nil,
        fileId: String? = nil,
        functionId: String? = nil,
        filePath: String? = nil,
        line: Int? = nil
    ) {
        self.moduleId = moduleId
        self.fileId = fileId
        self.functionId = functionId
        self.filePath = filePath
        self.line = line
    }
}

/// Immutable source-mapping resolution stored with an imported span.
public struct OrganismSpanResolution: Codable, Equatable, Hashable, Sendable {
    public var status: OrganismSpanResolutionStatus
    public var source: OrganismSpanResolutionSource
    public var precision: OrganismSpanResolutionPrecision
    public var moduleId: String?
    public var fileId: String?
    public var functionId: String?
    public var filePath: String?
    public var line: Int?
    public var label: String?

    public static let unmapped = OrganismSpanResolution(
        status: .unmapped,
        source: .none,
        precision: .none
    )

    /// Creates a resolution; `target` names the snapshot elements reached and `label` what the map shows.
    public init(
        status: OrganismSpanResolutionStatus,
        source: OrganismSpanResolutionSource,
        precision: OrganismSpanResolutionPrecision,
        target: OrganismSourceReference = .init(),
        label: String? = nil
    ) {
        self.status = status
        self.source = source
        self.precision = precision
        self.moduleId = target.moduleId
        self.fileId = target.fileId
        self.functionId = target.functionId
        self.filePath = target.filePath
        self.line = target.line
        self.label = label
    }
}

/// Preserved OTLP span link, flagging explicit retry links (`markview.retry == true`).
public struct OrganismSpanLink: Codable, Equatable, Hashable, Sendable {
    public var traceId: String
    public var spanId: String
    public var isRetry: Bool
    public var attributes: [String: String]

    /// Creates a link to another span.
    public init(
        traceId: String,
        spanId: String,
        isRetry: Bool = false,
        attributes: [String: String] = [:]
    ) {
        self.traceId = traceId
        self.spanId = spanId
        self.isRetry = isRetry
        self.attributes = attributes
    }
}

/// Categorized OpenTelemetry span event kind under MarkView Profile v1 (DEC-009).
public enum OrganismSpanEventKind: String, Codable, Equatable, Hashable, Sendable {
    case messageSend
    case messageReceive
    case exception
    case other
}

/// When an event happened: the recorded clock value and its offset from the recording start.
public struct OrganismEventTime: Equatable, Hashable, Sendable {
    public var unixNano: Int64
    public var offsetMs: Double

    /// Creates an event time.
    public init(unixNano: Int64, offsetMs: Double) {
        self.unixNano = unixNano
        self.offsetMs = offsetMs
    }
}

/// Which message an event or link is about, and where it was sent.
public struct OrganismMessageAddress: Equatable, Hashable, Sendable {
    public var messageId: String?
    public var destination: String?

    /// Creates an address; either part may be unrecorded.
    public init(messageId: String? = nil, destination: String? = nil) {
        self.messageId = messageId
        self.destination = destination
    }
}

/// Independently timestamped span event preserved at import time.
public struct OrganismSpanEvent: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var kind: OrganismSpanEventKind
    public var timeUnixNano: Int64
    public var offsetMs: Double
    public var messageId: String?
    public var destination: String?
    public var occurrenceId: String?
    public var bindings: [OrganismPayloadBinding]?
    public var attributeTypes: [String: String]?
    public var attributes: [String: String]

    /// Creates an event; payload bindings and attribute types are filled in afterwards.
    public init(
        name: String,
        kind: OrganismSpanEventKind,
        time: OrganismEventTime,
        message: OrganismMessageAddress = .init(),
        attributes: [String: String] = [:]
    ) {
        self.name = name
        self.kind = kind
        self.timeUnixNano = time.unixNano
        self.offsetMs = time.offsetMs
        self.messageId = message.messageId
        self.destination = message.destination
        self.attributes = attributes
    }
}

/// Which span this is: its trace, its place in the call tree and the service that recorded it.
public struct OrganismSpanIdentity: Equatable, Hashable, Sendable {
    public var traceId: String
    public var spanId: String
    public var parentSpanId: String?
    public var name: String
    public var serviceName: String

    /// The key that identifies the span inside one recording.
    public var spanKey: String { "\(traceId):\(spanId)" }

    /// Creates a span identity.
    public init(traceId: String, spanId: String, parentSpanId: String? = nil, name: String, serviceName: String) {
        self.traceId = traceId
        self.spanId = spanId
        self.parentSpanId = parentSpanId
        self.name = name
        self.serviceName = serviceName
    }
}

/// A span's recorded clock values and the same interval measured from the recording start.
public struct OrganismSpanTiming: Equatable, Hashable, Sendable {
    public let startUnixNano: Int64
    public let endUnixNano: Int64
    public let startOffsetMs: Double
    public let endOffsetMs: Double
    public let durationMs: Double

    /// Derives the offsets and duration in milliseconds from the recorded nanoseconds.
    public init(startUnixNano: Int64, endUnixNano: Int64, recordingStartUnixNano: Int64) {
        self.startUnixNano = startUnixNano
        self.endUnixNano = endUnixNano
        self.startOffsetMs = Double(startUnixNano - recordingStartUnixNano) / 1_000_000.0
        self.endOffsetMs = Double(endUnixNano - recordingStartUnixNano) / 1_000_000.0
        self.durationMs = Double(endUnixNano - startUnixNano) / 1_000_000.0
    }
}

/// The recorded status of a span with its screened message.
public struct OrganismSpanStatus: Equatable, Hashable, Sendable {
    public var code: OrganismSpanStatusCode
    public var message: String?

    /// Creates a status.
    public init(code: OrganismSpanStatusCode, message: String? = nil) {
        self.code = code
        self.message = message
    }
}

/// Marks a span as time spent waiting, with the kind of wait when the trace names it.
public struct OrganismWaitSignal: Equatable, Hashable, Sendable {
    public var kind: String?

    /// Creates a wait signal.
    public init(kind: String? = nil) {
        self.kind = kind
    }
}

/// What the profile attributes say about how a span went: status, waiting, retries and workflow step.
public struct OrganismSpanSignals: Equatable, Hashable, Sendable {
    public var status: OrganismSpanStatus
    public var wait: OrganismWaitSignal?
    public var retryOfSpanKey: String?
    public var attemptNumber: Int?
    public var stepKey: String?

    /// Creates the signals; a span with a `retryOfSpanKey` is a retry attempt.
    public init(
        status: OrganismSpanStatus,
        wait: OrganismWaitSignal? = nil,
        retryOfSpanKey: String? = nil,
        attemptNumber: Int? = nil,
        stepKey: String? = nil
    ) {
        self.status = status
        self.wait = wait
        self.retryOfSpanKey = retryOfSpanKey
        self.attemptNumber = attemptNumber
        self.stepKey = stepKey
    }
}

/// The source position a span's OpenTelemetry code attributes name.
public struct OrganismSpanCodeLocation: Equatable, Hashable, Sendable {
    public var filePath: String?
    public var functionName: String?
    public var lineNumber: Int?

    /// Creates a code location; every part is optional.
    public init(filePath: String? = nil, functionName: String? = nil, lineNumber: Int? = nil) {
        self.filePath = filePath
        self.functionName = functionName
        self.lineNumber = lineNumber
    }
}

/// Everything recorded with a span that can be inspected: code location, links, events and attributes.
public struct OrganismSpanEvidence: Equatable, Hashable, Sendable {
    public var code: OrganismSpanCodeLocation
    public var links: [OrganismSpanLink]
    public var events: [OrganismSpanEvent]
    public var attributes: [String: String]
    public var attributeTypes: [String: String]?

    /// Creates the evidence of one span.
    public init(
        code: OrganismSpanCodeLocation = .init(),
        links: [OrganismSpanLink] = [],
        events: [OrganismSpanEvent] = [],
        attributes: [String: String] = [:],
        attributeTypes: [String: String]? = nil
    ) {
        self.code = code
        self.links = links
        self.events = events
        self.attributes = attributes
        self.attributeTypes = attributeTypes
    }
}

/// Imported OpenTelemetry span normalized with elapsed timing, profile signals, and frozen resolution.
public struct OrganismImportedSpan: Codable, Equatable, Hashable, Sendable {
    public var spanKey: String
    public var traceId: String
    public var spanId: String
    public var parentSpanId: String?
    public var name: String
    public var serviceName: String
    public var startUnixNano: Int64
    public var endUnixNano: Int64
    public var startOffsetMs: Double
    public var endOffsetMs: Double
    public var durationMs: Double
    public var statusCode: OrganismSpanStatusCode
    public var statusMessage: String?
    public var isWaitingInterval: Bool
    public var waitKind: String?
    public var isRetryAttempt: Bool
    public var retryOfSpanKey: String?
    public var stepKey: String?
    public var attemptNumber: Int?
    public var codeFilePath: String?
    public var codeFunctionName: String?
    public var codeLineNumber: Int?
    public var links: [OrganismSpanLink]
    public var events: [OrganismSpanEvent]
    public var attributeTypes: [String: String]?
    public var attributes: [String: String]
    public var resolution: OrganismSpanResolution

    /// Creates a span from its identity, timing, recorded signals, evidence and frozen resolution.
    public init(
        identity: OrganismSpanIdentity,
        timing: OrganismSpanTiming,
        signals: OrganismSpanSignals,
        evidence: OrganismSpanEvidence = .init(),
        resolution: OrganismSpanResolution = .unmapped
    ) {
        self.spanKey = identity.spanKey
        self.traceId = identity.traceId
        self.spanId = identity.spanId
        self.parentSpanId = identity.parentSpanId
        self.name = identity.name
        self.serviceName = identity.serviceName
        self.startUnixNano = timing.startUnixNano
        self.endUnixNano = timing.endUnixNano
        self.startOffsetMs = timing.startOffsetMs
        self.endOffsetMs = timing.endOffsetMs
        self.durationMs = timing.durationMs
        self.statusCode = signals.status.code
        self.statusMessage = signals.status.message
        self.isWaitingInterval = signals.wait != nil
        self.waitKind = signals.wait?.kind
        self.isRetryAttempt = signals.retryOfSpanKey != nil
        self.retryOfSpanKey = signals.retryOfSpanKey
        self.stepKey = signals.stepKey
        self.attemptNumber = signals.attemptNumber
        self.codeFilePath = evidence.code.filePath
        self.codeFunctionName = evidence.code.functionName
        self.codeLineNumber = evidence.code.lineNumber
        self.links = evidence.links
        self.events = evidence.events
        self.attributeTypes = evidence.attributeTypes
        self.attributes = evidence.attributes
        self.resolution = resolution
    }
}
