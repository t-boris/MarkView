import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Ollama (`ollama serve`), a model server reached over HTTP at the address set in DDE Settings → AI CLI Tools. It answers one-shot
/// requests from the text it is given: it reads no project files, runs no tools and has no terminal, so the AI panel, Cockpit and the
/// control tools keep using the CLI assistants (`CLITool.isAgent`).
struct OllamaProvider: AssistantProvider {
    let id = "ollama"
    let displayName = "Ollama"
    /// The name only: MarkView never starts a server.
    let binaryName = "ollama"
    let authStatusArgs: [String] = []
    let loginCommand = ""
    let fullAccessArgs: [String] = []
    let continueArgs: [String] = []
    let terminalIcon = "server.rack"

    var server: (any AssistantServerSupport)? { OllamaServer() }

    var modelListing: (any AssistantModelListing)? { ServerModelListing(server: OllamaServer()) }

    func modelOptions() -> [AIModelOption] {
        // The server's own models, as the last check listed them (Settings, menus). Ollama has no default model.
        [AIModelOption(id: "", name: "Choose a model", detail: "Ollama has no default model: pick one of the server's below")]
            + AssistantModelCache.cached(id)
    }
}

/// Talks to an Ollama server: `/api/chat` streams the answer, `/api/tags` lists the models, `/api/show` says how much a model reads.
struct OllamaServer: AssistantServerSupport {
    static let defaultPort = 11434
    /// The longest answer MarkView reads, in bytes of text.
    static let answerLimit = 8_000_000
    /// Tokens left for the answer when the context is sized to the prompt.
    static let answerReserve = 4_096
    /// The smallest context asked for, so a run after a larger one reloads the model as seldom as it can.
    static let smallestContext = 8_192
    /// The context of a model whose size the server does not say.
    static let unknownContext = 32_768

    let session: URLSession

    init(session: URLSession = OllamaServer.defaultSession) { self.session = session }

    var addressExample: String { "127.0.0.1:\(Self.defaultPort)" }

    // MARK: Chat

    func chat(_ request: ServerChatRequest, address: String) async throws -> ServerChatResult {
        let base = try baseURL(address)
        let limit = await contextLength(of: request.model, base: base) ?? Self.unknownContext
        let estimate = Self.estimatedTokens(of: (request.systemPrompt ?? "") + request.prompt)
        guard estimate + Self.answerReserve <= limit else {
            throw AssistantServerError.promptTooLong(estimatedTokens: estimate, limit: limit, model: request.model)
        }
        let body = try Self.chatBody(request, context: Self.contextSize(for: estimate, limit: limit))
        var post = URLRequest(url: base.appendingPathComponent("api/chat"))
        post.httpMethod = "POST"
        post.httpBody = body
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The longest silence allowed: a large model is loaded into memory before its first word.
        post.timeoutInterval = 600
        let http = post
        return try await Self.within(request.timeout) { try await stream(http, request: request, address: address) }
    }

    /// Characters to tokens, leaning high: a prompt that fits by this count fits the model.
    static func estimatedTokens(of text: String) -> Int { text.utf8.count / 3 + 64 }

    /// The context to ask for: the prompt and the reserve rounded up to a power of two, so runs of different sizes share a loaded model.
    static func contextSize(for promptTokens: Int, limit: Int) -> Int {
        var size = smallestContext
        while size < promptTokens + answerReserve { size *= 2 }
        return min(size, limit)
    }

    static func chatBody(_ request: ServerChatRequest, context: Int) throws -> Data {
        var messages: [[String: String]] = []
        if let system = request.systemPrompt, !system.isEmpty { messages.append(["role": "system", "content": system]) }
        messages.append(["role": "user", "content": request.prompt])
        var options: [String: Any] = ["num_ctx": context]
        var body: [String: Any] = ["model": request.model, "stream": true, "messages": messages]
        if let schema = request.schemaJSON {
            body["format"] = try JSONSerialization.jsonObject(with: schema)
            // A structured answer is a transcription of what was read, not a composition.
            options["temperature"] = 0
        }
        body["options"] = options
        return try JSONSerialization.data(withJSONObject: body)
    }

    private struct Line: Decodable {
        struct Message: Decodable { let content: String? }
        let message: Message?
        let done: Bool?
        let doneReason: String?
        let promptEvalCount: Int?
        let evalCount: Int?
        let error: String?
    }

    private func stream(_ http: URLRequest, request: ServerChatRequest, address: String) async throws -> ServerChatResult {
        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: http)
        } catch {
            throw Self.failure(error, address: address)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw AssistantServerError.unexpected("no HTTP status")
        }
        guard status == 200 else { throw await Self.refusal(status: status, bytes: bytes) }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var text = ""
        var last: Line?
        do {
            for try await raw in bytes.lines where !raw.isEmpty {
                let line: Line
                do {
                    line = try decoder.decode(Line.self, from: Data(raw.utf8))
                } catch {
                    throw AssistantServerError.unexpected("a line that is not JSON of Ollama's: \(raw.prefix(120))")
                }
                if let error = line.error { throw AssistantServerError.refused(error) }
                if let piece = line.message?.content, !piece.isEmpty {
                    text += piece
                    guard text.utf8.count <= Self.answerLimit else { throw AssistantServerError.tooLong(limit: Self.answerLimit) }
                    request.onDelta?(piece)
                }
                if line.done == true { last = line; break }
            }
        } catch let error as AssistantServerError {
            throw error
        } catch {
            throw Self.failure(error, address: address)
        }
        guard let last else {
            throw AssistantServerError.unexpected("the answer stopped before it was complete")
        }
        // The model ran out of context or tokens: what it wrote is cut, and a cut answer is never passed on as a whole one.
        if last.doneReason == "length" { throw AssistantServerError.unexpected("the answer was cut off at the model's limit") }
        let tokens = UsageTokens(input: last.promptEvalCount ?? 0, output: last.evalCount ?? 0)
        return ServerChatResult(text: text, usage: CompletionUsage(model: request.model, tokens: [request.model: tokens], requests: 1))
    }

    // MARK: Models and version

    func listModels(address: String) async throws -> [AIModelOption] {
        struct Tags: Decodable {
            struct Model: Decodable {
                struct Details: Decodable { let parameterSize: String?; let quantizationLevel: String? }
                let name: String
                let size: Int64?
                let details: Details?
            }
            let models: [Model]
        }
        let tags: Tags = try await get("api/tags", address: address)
        return tags.models.map { model in
            let size = model.size.map { String(format: "%.1f GB", Double($0) / 1e9) }
            let detail = [model.details?.parameterSize, model.details?.quantizationLevel, size].compactMap { $0 }.joined(separator: " · ")
            return AIModelOption(id: model.name, name: model.name, detail: detail)
        }
    }

    func version(address: String) async throws -> String {
        struct Version: Decodable { let version: String }
        let version: Version = try await get("api/version", address: address)
        return version.version
    }

    /// What `model` reads at once, from `/api/show`; nil when the server does not say.
    private func contextLength(of model: String, base: URL) async -> Int? {
        if let known = Self.contexts.value(base.absoluteString + "|" + model) { return known }
        var http = URLRequest(url: base.appendingPathComponent("api/show"))
        http.httpMethod = "POST"
        http.httpBody = try? JSONSerialization.data(withJSONObject: ["model": model])
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.timeoutInterval = 15
        guard let (data, response) = try? await session.data(for: http), (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let info = object["model_info"] as? [String: Any],
              let length = info.first(where: { $0.key.hasSuffix(".context_length") })?.value as? Int, length > 0 else { return nil }
        Self.contexts.set(length, for: base.absoluteString + "|" + model)
        return length
    }

    private func get<T: Decodable>(_ path: String, address: String) async throws -> T {
        let base = try baseURL(address)
        var http = URLRequest(url: base.appendingPathComponent(path))
        http.timeoutInterval = 15
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: http)
        } catch {
            throw Self.failure(error, address: address)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw AssistantServerError.unexpected("no HTTP status") }
        guard status == 200 else { throw AssistantServerError.refused(Self.message(status: status, body: data)) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(T.self, from: data) } catch { throw AssistantServerError.unexpected("not Ollama's \(path)") }
    }

    // MARK: Helpers

    private func baseURL(_ address: String) throws -> URL {
        guard let url = AssistantServerAddress.baseURL(address, defaultPort: Self.defaultPort) else {
            throw AssistantServerError.badAddress(address)
        }
        return url
    }

    private static func failure(_ error: Error, address: String) -> Error {
        if Task.isCancelled { return CancellationError() }
        guard let error = error as? URLError else { return AssistantServerError.unexpected(error.localizedDescription) }
        if error.code == .cancelled { return CancellationError() }
        return AssistantServerError.unreachable(address: address, detail: error.localizedDescription)
    }

    /// The error a non-200 answer carries: Ollama writes `{"error": "…"}`.
    private static func refusal(status: Int, bytes: URLSession.AsyncBytes) async -> Error {
        var body = Data()
        do {
            for try await byte in bytes {
                body.append(byte)
                if body.count >= 4_096 { break }
            }
        } catch {
            return AssistantServerError.refused("HTTP \(status)")
        }
        return AssistantServerError.refused(message(status: status, body: body))
    }

    static func message(status: Int, body: Data) -> String {
        let text = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["error"] as? String
        return text ?? "HTTP \(status)"
    }

    /// Runs `work` and gives up on it after `seconds` (no limit when nil).
    private static func within<T: Sendable>(_ seconds: TimeInterval?, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        guard let seconds else { return try await work() }
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw AssistantServerError.timedOut(seconds)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw AssistantServerError.unexpected("no answer") }
            return first
        }
    }

    // MARK: Session

    /// Follows no redirect: the address is the one the person set.
    // unchecked Sendable: it holds no state at all.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 600
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    /// What each model reads, kept for the run of the app.
    // unchecked Sendable: `lengths` is touched only while `lock` is held.
    private final class ContextCache: @unchecked Sendable {
        private let lock = NSLock()
        private var lengths: [String: Int] = [:]
        func value(_ key: String) -> Int? { lock.lock(); defer { lock.unlock() }; return lengths[key] }
        func set(_ length: Int, for key: String) { lock.lock(); defer { lock.unlock() }; lengths[key] = length }
    }

    private static let contexts = ContextCache()
}
