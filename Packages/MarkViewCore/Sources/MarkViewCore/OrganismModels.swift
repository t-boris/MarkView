import Foundation

/// Exact 1-based source location inside a modeled revision or captured snapshot.
public struct OrganismSourceLocation: Codable, Equatable, Hashable, Sendable {
    public var filePath: String
    public var line: Int
    public var endLine: Int?

    /// Points at `line` of a repository-relative file, or at the range ending on `endLine`.
    public init(filePath: String, line: Int, endLine: Int? = nil) {
        self.filePath = filePath
        self.line = line
        self.endLine = endLine
    }
}

/// Communication protocol carried by a channel between parts of a program.
public enum OrganismTransportProtocol: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case inProcess
    case bridge
    case httpRpc
    case grpc
    case ipcQueue
    case storage
    /// Publish/subscribe over a message bus (NATS, Kafka, RabbitMQ, ...).
    case messageBus
}
