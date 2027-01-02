import Foundation

// An assistant that is a model server reached over HTTP (Ollama), not a CLI: it has no executable to start, no terminal and no
// tools of its own, so it answers one-shot requests (`CLICompletion`) from the text it is given. `CLIToolLocator.resolve` names
// such an assistant by its address instead of a path. Foundation only, like the rest of the provider contract.

/// One request to a model server.
struct ServerChatRequest: Sendable {
    let model: String
    let systemPrompt: String?
    let prompt: String
    /// The JSON Schema the answer must match, as JSON text; nil = a free answer.
    let schemaJSON: Data?
    /// The limit of the whole answer in seconds; nil = none.
    let timeout: TimeInterval?
    /// The next piece of the answer as it is written.
    let onDelta: (@Sendable (String) -> Void)?
}

/// What a model server answered.
struct ServerChatResult: Sendable {
    var text: String
    var usage: CompletionUsage
}

enum AssistantServerError: LocalizedError, Equatable {
    /// The address the person entered is not a web address.
    case badAddress(String)
    /// Nothing answered at the address.
    case unreachable(address: String, detail: String)
    /// The server answered with an error.
    case refused(String)
    /// The server answered with something that is not its protocol.
    case unexpected(String)
    /// The answer went past the limit MarkView reads.
    case tooLong(limit: Int)
    /// The prompt does not fit the model's context, which would cut it silently.
    case promptTooLong(estimatedTokens: Int, limit: Int, model: String)
    case timedOut(TimeInterval)

    var errorDescription: String? {
        switch self {
        case .badAddress(let text):
            return "“\(text)” is not a server address. Enter it like 192.168.1.20:11434 (DDE Settings → AI CLI Tools)."
        case .unreachable(let address, let detail):
            return "No answer from \(address): \(detail)"
        case .refused(let message):
            return message
        case .unexpected(let detail):
            return "The server's answer is not in the expected format: \(detail)"
        case .tooLong(let limit):
            return "The answer went past \(limit / 1_000_000) MB and was stopped."
        case .promptTooLong(let estimated, let limit, let model):
            return "The request is about \(estimated) tokens, and \(model) takes \(limit). The server would cut it silently, so it was not sent."
        case .timedOut(let seconds):
            return "No complete answer within \(Int(seconds)) s."
        }
    }
}

/// How a model server is asked. One per provider that has `AssistantProvider.server`.
protocol AssistantServerSupport: Sendable {
    /// What the address field shows while it is empty.
    var addressExample: String { get }
    /// Asks `request`'s model and reads the answer as it streams.
    func chat(_ request: ServerChatRequest, address: String) async throws -> ServerChatResult
    /// The models the server has; their names are what `ServerChatRequest.model` takes.
    func listModels(address: String) async throws -> [AIModelOption]
    /// The server's version, for the Settings check.
    func version(address: String) async throws -> String
}

/// The address a person types for a server: `host`, `host:port` or a full `http://host:port`.
enum AssistantServerAddress {
    /// The base URL of `text`, or nil when it is not a web address of a host. `defaultPort` is added when the text names none.
    static func baseURL(_ text: String, defaultPort: Int) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "http://" + trimmed
        guard var parts = URLComponents(string: withScheme), let scheme = parts.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        parts.scheme = scheme
        parts.path = ""
        if parts.port == nil { parts.port = defaultPort }
        return parts.url
    }
}

/// The models of a server assistant, listed over HTTP. The "path" of such an assistant is its address (`CLIToolLocator.resolve`).
struct ServerModelListing: AssistantModelListing {
    let server: any AssistantServerSupport

    func listModels(_ tool: CLITool, toolPath: String) async throws -> [AIModelOption] {
        try await server.listModels(address: toolPath)
    }
}
