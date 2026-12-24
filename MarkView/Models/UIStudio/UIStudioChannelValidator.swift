import Foundation

// MARK: - Validation

/// Schema checks of proposed channels and GraphQL operations (SIM-06), against the environment they will join.
enum StudioChannelValidator {
    static let maxChannels = 20
    static let maxOperations = 60
    static let maxMessages = 50

    static func problems(channels: [StudioChannel], operations: [StudioGraphQLOperation], spec: StudioEnvironmentSpec,
                         registered: StudioEnvironmentSpec) -> [String] {
        var problems: [String] = []
        if channels.count > maxChannels { problems.append("Too many channels (\(channels.count) > \(maxChannels))") }
        if operations.count > maxOperations { problems.append("Too many GraphQL operations (\(operations.count) > \(maxOperations))") }
        var channelIDs = Set((registered.channels ?? []).map(\.id))
        var channelPaths = Set((registered.channels ?? []).map { StudioChannelRoute.httpPattern($0.path) })
        for channel in channels {
            problems += identityProblems(channel, ids: &channelIDs, paths: &channelPaths)
            problems += ruleProblems(channel, spec: spec)
        }
        var operationIDs = Set((registered.graphQL ?? []).map(\.id))
        var fields = Set((registered.graphQL ?? []).map { "\($0.path) \($0.kind.rawValue) \($0.field)" })
        for operation in operations {
            problems += identityProblems(operation, ids: &operationIDs, fields: &fields)
            problems += answerProblems(operation, spec: spec)
        }
        return problems
    }

    private static func isPlainPath(_ path: String) -> Bool {
        let (_, route) = StudioRoute.split(StudioChannelRoute.httpPattern(path))
        return route.hasPrefix("/") && !route.contains("..") && !route.contains(" ")
    }

    private static func entityProblem(_ owner: String, _ entity: String?, spec: StudioEnvironmentSpec) -> String? {
        guard let entity else { return "\(owner): needs an entity" }
        return spec.entity(entity) == nil ? "\(owner): entity \(entity) is not defined" : nil
    }

    /// The id and the path of a channel; both are taken into `ids` and `paths`.
    private static func identityProblems(_ channel: StudioChannel, ids: inout Set<String>, paths: inout Set<String>) -> [String] {
        var problems: [String] = []
        if channel.id.isEmpty || !ids.insert(channel.id).inserted { problems.append("Channel id \"\(channel.id)\" is empty or already used") }
        if !isPlainPath(channel.path) { problems.append("\(channel.id): the path \(channel.path) must start with / or be a full ws(s) or http(s) URL") }
        if !paths.insert(StudioChannelRoute.httpPattern(channel.path)).inserted { problems.append("\(channel.id): \(channel.path) already has a channel") }
        return problems
    }

    /// The replies, links and timed events of a channel.
    private static func ruleProblems(_ channel: StudioChannel, spec: StudioEnvironmentSpec) -> [String] {
        var problems: [String] = []
        let count = channel.onConnect.count + channel.events.count + channel.links.count
            + channel.onMessage.reduce(0) { $0 + 1 + $1.reply.count + $1.broadcast.count }
        if count > maxMessages { problems.append("\(channel.id): too many messages and rules (\(count) > \(maxMessages))") }
        for reply in channel.onMessage where reply.operation != nil {
            if let problem = entityProblem("\(channel.id) onMessage", reply.entity, spec: spec) { problems.append(problem) }
        }
        for link in channel.links {
            if let problem = entityProblem("\(channel.id) link", link.entity, spec: spec) { problems.append(problem) }
            if link.message == nil, channel.wire != .phoenix { problems.append("\(channel.id): a link of \(link.entity) needs a message") }
        }
        return problems + eventProblems(channel)
    }

    private static func eventProblems(_ channel: StudioChannel) -> [String] {
        var problems: [String] = []
        for event in channel.events {
            if let every = event.everyMs, every < StudioChannelHub.minEveryMs {
                problems.append("\(channel.id): an event repeats every \(every) ms (at least \(StudioChannelHub.minEveryMs))")
            }
            if event.afterMs < 0 { problems.append("\(channel.id): an event's afterMs is negative") }
        }
        return problems
    }

    /// The id, field name and address of an operation; its id and field are taken into `ids` and `fields`.
    private static func identityProblems(_ operation: StudioGraphQLOperation, ids: inout Set<String>, fields: inout Set<String>) -> [String] {
        var problems: [String] = []
        if operation.id.isEmpty || !ids.insert(operation.id).inserted {
            problems.append("GraphQL operation id \"\(operation.id)\" is empty or already used")
        }
        if operation.field.range(of: #"^[_A-Za-z][_0-9A-Za-z]*$"#, options: .regularExpression) == nil {
            problems.append("\(operation.id): field \"\(operation.field)\" is not a GraphQL name")
        }
        if !isPlainPath(operation.path) { problems.append("\(operation.id): the path \(operation.path) must start with / or be a full URL") }
        if !fields.insert("\(operation.path) \(operation.kind.rawValue) \(operation.field)").inserted {
            problems.append("\(operation.id): \(operation.kind.rawValue) \(operation.field) at \(operation.path) already has an operation")
        }
        return problems
    }

    /// What an operation answers with: its response or entities.
    private static func answerProblems(_ operation: StudioGraphQLOperation, spec: StudioEnvironmentSpec) -> [String] {
        var problems: [String] = []
        if operation.action == .respond {
            if operation.response == nil { problems.append("\(operation.id): a respond operation needs a response") }
        } else if let problem = entityProblem(operation.id, operation.entity, spec: spec) {
            problems.append(problem)
        }
        if operation.kind == .subscription, operation.action != .list, operation.action != .get, operation.action != .respond {
            problems.append("\(operation.id): a subscription answers with get (the written record) or list")
        }
        for include in operation.include ?? [] where spec.entity(include.entity) == nil {
            problems.append("\(operation.id): included entity \(include.entity) is not defined")
        }
        return problems
    }
}
