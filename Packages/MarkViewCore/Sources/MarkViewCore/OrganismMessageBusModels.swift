import Foundation

// MARK: - Message Bus Models

/// What a source line does with a named message subject (topic, channel, queue).
public enum OrganismMessageRole: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case publish
    case request
    case subscribe
}

/// One source line that publishes to, requests on, or subscribes to a message subject.
public struct OrganismMessageEndpoint: Codable, Equatable, Hashable, Sendable {
    public var role: OrganismMessageRole
    public var moduleId: String
    public var fileId: String
    public var filePath: String
    public var line: Int
    public var functionId: String?
    public var snippet: String
    public var code: OrganismMessageCode?
}

/// A named subject on a message bus with every source line that sends to it or listens on it.
/// `subject` keeps the bus wildcard syntax: `*` stands for one token and `>` for the rest.
public struct OrganismMessageSubject: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var subject: String
    /// Name of the constant or helper function that defines the subject, when there is one.
    public var symbol: String?
    /// Unresolved expressions are searchable but can never join two endpoints.
    public var unresolved: Bool?
    public var publishers: [OrganismMessageEndpoint]
    public var subscribers: [OrganismMessageEndpoint]
}

/// One possible file-to-file delivery over the bus: a line that sends on a subject and a line that listens on a
/// subject matching it.
public struct OrganismMessageDelivery: Codable, Equatable, Hashable, Sendable {
    public var subjectId: String
    public var subscriptionId: String?
    public var subject: String
    public var role: OrganismMessageRole
    public var sourceModuleId: String
    public var targetModuleId: String
    public var sourceFileId: String
    public var targetFileId: String
    public var sourceFunctionId: String?
    public var targetFunctionId: String?
    public var sourceLine: Int
    public var targetLine: Int
}

/// A message bus (NATS, Kafka, RabbitMQ, ...) found in the code: its subjects, who sends, who listens,
/// and the deliveries between them.
public struct OrganismMessageBus: Codable, Equatable, Sendable {
    public var id: String
    /// `"nats" | "kafka" | "rabbitmq" | "mqtt" | "pubsub" | "redis"`
    public var technology: String
    public var displayName: String
    public var subjects: [OrganismMessageSubject]
    public var deliveries: [OrganismMessageDelivery]
    public var moduleIds: [String]
    public var position: OrganismVec3 = .zero
}
