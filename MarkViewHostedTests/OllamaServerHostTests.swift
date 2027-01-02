import Foundation
import Network
import XCTest
@testable import MarkView

/// A local stand-in for an Ollama server: a real HTTP listener on the loopback that answers what a test scripts and remembers what
/// it was asked.
private final class StubOllama: @unchecked Sendable {
    struct Reply {
        var status = 200
        /// The lines of a streamed body, or the whole body of a plain one.
        var lines: [String]
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "stub-ollama")
    private let lock = NSLock()
    private var routes: [String: Reply]
    private var received: [(path: String, body: Data)] = []

    private init(listener: NWListener, routes: [String: Reply]) {
        self.listener = listener
        self.routes = routes
    }

    static func start(_ routes: [String: Reply]) async throws -> StubOllama {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let stub = StubOllama(listener: try NWListener(using: parameters), routes: routes)
        stub.listener.newConnectionHandler = { stub.accept($0) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let finished = NSLock()
            var resumed = false
            stub.listener.stateUpdateHandler = { state in
                finished.lock(); defer { finished.unlock() }
                guard !resumed else { return }
                switch state {
                case .ready: resumed = true; continuation.resume()
                case .failed(let error): resumed = true; continuation.resume(throwing: error)
                default: break
                }
            }
            stub.listener.start(queue: stub.queue)
        }
        return stub
    }

    var address: String { "127.0.0.1:\(listener.port?.rawValue ?? 0)" }

    func stop() { listener.cancel() }

    /// The paths asked for, in order.
    var paths: [String] { lock.lock(); defer { lock.unlock() }; return received.map(\.path) }

    /// What was received, for a failure message: each path with the size of its body.
    var summary: String { lock.lock(); defer { lock.unlock() }; return received.map { "\($0.path):\($0.body.count)B" }.joined(separator: ", ") }

    /// The JSON body of the first request to `path`.
    func body(of path: String) -> [String: Any]? {
        lock.lock(); defer { lock.unlock() }
        return received.first { $0.path == path }.flatMap { (try? JSONSerialization.jsonObject(with: $0.body)) as? [String: Any] }
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] data, _, finished, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if let split = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<split.lowerBound], as: UTF8.self)
                // "\r\n" is one Character in Swift, so the header lines are split as text, not scanned for "\r".
                let length = head.components(separatedBy: "\r\n").compactMap { line -> Int? in
                    let lowered = line.lowercased()
                    guard lowered.hasPrefix("content-length:") else { return nil }
                    return Int(lowered.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces))
                }.first ?? 0
                let body = buffer[split.upperBound...]
                if body.count >= length {
                    respond(connection, head: head, body: Data(body.prefix(length)))
                    return
                }
            }
            if error != nil || finished { connection.cancel() } else { read(connection, buffer: buffer) }
        }
    }

    private func respond(_ connection: NWConnection, head: String, body: Data) {
        let words = head.split(separator: " ")
        let path = words.count > 1 ? String(words[1]) : ""
        lock.lock()
        received.append((path, body))
        let reply = routes[path]
        lock.unlock()
        let status = reply?.status ?? 404
        let payload = (reply?.lines ?? ["{\"error\":\"no such route\"}"]).joined(separator: "\n") + "\n"
        let text = "HTTP/1.1 \(status) X\r\nContent-Type: application/x-ndjson\r\nConnection: close\r\n\r\n" + payload
        connection.send(content: Data(text.utf8), contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }
}

private func json(_ object: [String: Any]) -> String {
    String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
}

private func chunk(_ text: String) -> String { json(["message": ["role": "assistant", "content": text], "done": false]) }

private func finish(reason: String = "stop", prompt: Int = 12, answer: Int = 5) -> String {
    json(["message": ["role": "assistant", "content": ""], "done": true, "done_reason": reason,
          "prompt_eval_count": prompt, "eval_count": answer])
}

private let show4k = Reply(lines: [json(["model_info": ["qwen2.context_length": 4096]])])
private let show32k = Reply(lines: [json(["model_info": ["qwen2.context_length": 32_768]])])
private typealias Reply = StubOllama.Reply

private func request(_ prompt: String = "Answer.", model: String = "stub:1b", schema: [String: Any]? = nil,
                     system: String? = nil) throws -> ServerChatRequest {
    ServerChatRequest(model: model, systemPrompt: system, prompt: prompt,
                      schemaJSON: try schema.map { try JSONSerialization.data(withJSONObject: $0) }, timeout: 30, onDelta: nil)
}

final class OllamaServerHostTests: XCTestCase {
    private func failure(of work: () async throws -> some Any) async -> AssistantServerError? {
        do { _ = try await work(); return nil } catch { return error as? AssistantServerError }
    }

    func testAnAddressIsTypedTheWayAPersonWritesIt() {
        let port = OllamaServer.defaultPort
        func base(_ text: String) -> String? { AssistantServerAddress.baseURL(text, defaultPort: port)?.absoluteString }
        XCTAssertEqual(base("192.168.1.20:11434"), "http://192.168.1.20:11434")
        XCTAssertEqual(base("  gpu-box.local  "), "http://gpu-box.local:\(port)")
        XCTAssertEqual(base("http://gpu-box:8080/"), "http://gpu-box:8080")
        XCTAssertEqual(base("https://ollama.example.com"), "https://ollama.example.com:\(port)")
        for refused in ["", "   ", "ftp://host", "file:///etc/passwd", "http://", "http://user:pw@host", "http://host/api", "http://host?x=1", "::::"] {
            XCTAssertNil(base(refused), "“\(refused)” is no server address")
        }
    }

    func testTheContextGrowsWithThePromptInSteps() {
        XCTAssertEqual(OllamaServer.contextSize(for: 100, limit: 32_768), 8_192)
        XCTAssertEqual(OllamaServer.contextSize(for: 5_000, limit: 32_768), 16_384, "the reserve for the answer is part of it")
        XCTAssertEqual(OllamaServer.contextSize(for: 20_000, limit: 32_768), 32_768)
        XCTAssertEqual(OllamaServer.contextSize(for: 100, limit: 4_096), 4_096, "never past what the model reads")
    }

    func testAStructuredAnswerStreamsAndReportsItsTokens() async throws {
        let stub = try await StubOllama.start([
            "/api/show": show32k,
            "/api/chat": Reply(lines: [chunk("{\"title\":"), chunk("\"Dark mode\"}"), finish(prompt: 40, answer: 9)]),
        ])
        defer { stub.stop() }
        let pieces = PieceLog()
        let schema: [String: Any] = ["type": "object", "properties": ["title": ["type": "string"]], "required": ["title"]]
        var chat = try request("Name it.", schema: schema, system: "Be brief.")
        chat = ServerChatRequest(model: chat.model, systemPrompt: chat.systemPrompt, prompt: chat.prompt, schemaJSON: chat.schemaJSON,
                                 timeout: 30, onDelta: { pieces.add($0) })
        let answer = try await OllamaServer().chat(chat, address: stub.address)

        XCTAssertEqual(answer.text, "{\"title\":\"Dark mode\"}")
        XCTAssertEqual(pieces.all, ["{\"title\":", "\"Dark mode\"}"], "the answer is handed on as it is written")
        XCTAssertEqual(answer.usage.model, "stub:1b")
        XCTAssertEqual(answer.usage.total.input, 40)
        XCTAssertEqual(answer.usage.total.output, 9)
        XCTAssertEqual(answer.usage.requests, 1)

        let sent = try XCTUnwrap(stub.body(of: "/api/chat"), "received: \(stub.summary)")
        XCTAssertEqual(sent["model"] as? String, "stub:1b")
        XCTAssertEqual(sent["stream"] as? Bool, true)
        XCTAssertEqual((sent["format"] as? [String: Any])?["type"] as? String, "object", "the schema is what the server is held to")
        let messages = try XCTUnwrap(sent["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        let options = try XCTUnwrap(sent["options"] as? [String: Any])
        XCTAssertEqual(options["num_ctx"] as? Int, 8_192, "a small prompt asks for the smallest context")
        XCTAssertEqual(options["temperature"] as? Double, 0)
    }

    func testAFreeAnswerAsksForNoFormat() async throws {
        let stub = try await StubOllama.start(["/api/show": show32k, "/api/chat": Reply(lines: [chunk("Hello"), finish()])])
        defer { stub.stop() }
        _ = try await OllamaServer().chat(try request(), address: stub.address)
        let sent = try XCTUnwrap(stub.body(of: "/api/chat"), "received: \(stub.summary)")
        XCTAssertNil(sent["format"])
        XCTAssertNil((sent["options"] as? [String: Any])?["temperature"])
    }

    func testACutAnswerIsAnErrorAndNotAnAnswer() async throws {
        let stub = try await StubOllama.start(["/api/show": show32k, "/api/chat": Reply(lines: [chunk("{\"title\":\"Da"), finish(reason: "length")])])
        defer { stub.stop() }
        let error = await failure { try await OllamaServer().chat(try request(), address: stub.address) }
        XCTAssertEqual(error, .unexpected("the answer was cut off at the model's limit"))
    }

    func testAnAnswerThatStopsBeforeItIsDoneIsAnError() async throws {
        let stub = try await StubOllama.start(["/api/show": show32k, "/api/chat": Reply(lines: [chunk("Half of")])])
        defer { stub.stop() }
        let error = await failure { try await OllamaServer().chat(try request(), address: stub.address) }
        XCTAssertEqual(error, .unexpected("the answer stopped before it was complete"))
    }

    func testTheServersOwnErrorIsReported() async throws {
        let inStream = try await StubOllama.start(["/api/show": show32k, "/api/chat": Reply(lines: [json(["error": "model runner crashed"])])])
        defer { inStream.stop() }
        let streamed = await failure { try await OllamaServer().chat(try request(), address: inStream.address) }
        XCTAssertEqual(streamed, .refused("model runner crashed"))

        let refused = try await StubOllama.start(["/api/show": show32k,
                                                  "/api/chat": Reply(status: 404, lines: [json(["error": "model 'stub:1b' not found"])])])
        defer { refused.stop() }
        let plain = await failure { try await OllamaServer().chat(try request(), address: refused.address) }
        XCTAssertEqual(plain, .refused("model 'stub:1b' not found"))
    }

    func testAPromptThatDoesNotFitTheModelIsNeverSent() async throws {
        let stub = try await StubOllama.start(["/api/show": show4k, "/api/chat": Reply(lines: [chunk("x"), finish()])])
        defer { stub.stop() }
        let long = String(repeating: "word ", count: 3_000)
        let error = await failure { try await OllamaServer().chat(try request(long), address: stub.address) }
        guard case .promptTooLong(_, let limit, let model) = error else { return XCTFail("expected promptTooLong, got \(String(describing: error))") }
        XCTAssertEqual(limit, 4_096)
        XCTAssertEqual(model, "stub:1b")
        XCTAssertFalse(stub.paths.contains("/api/chat"), "a prompt the server would cut silently does not leave the Mac")
    }

    func testTheModelsAndTheVersionAreListed() async throws {
        let stub = try await StubOllama.start([
            "/api/tags": Reply(lines: [json(["models": [
                ["name": "qwen2.5-coder:32b", "size": 19_851_336_576, "details": ["parameter_size": "32.8B", "quantization_level": "Q4_K_M"]],
                ["name": "tiny:latest", "size": 776_000_000, "details": [:]],
            ]])]),
            "/api/version": Reply(lines: [json(["version": "0.40.26"])]),
        ])
        defer { stub.stop() }
        let server = OllamaServer()
        let models = try await server.listModels(address: stub.address)
        XCTAssertEqual(models.map(\.id), ["qwen2.5-coder:32b", "tiny:latest"])
        XCTAssertEqual(models.first?.detail, "32.8B · Q4_K_M · 19.9 GB")
        let version = try await server.version(address: stub.address)
        XCTAssertEqual(version, "0.40.26")
    }

    func testAnAddressThatAnswersNothingIsNamed() async throws {
        let stub = try await StubOllama.start([:])
        let address = stub.address
        stub.stop()
        try await Task.sleep(nanoseconds: 200_000_000)
        let error = await failure { try await OllamaServer().version(address: address) }
        guard case .unreachable(let named, _) = error else { return XCTFail("expected unreachable, got \(String(describing: error))") }
        XCTAssertEqual(named, address)
        let bad = await failure { try await OllamaServer().version(address: "ftp://nowhere") }
        XCTAssertEqual(bad, .badAddress("ftp://nowhere"))
    }

    // MARK: Through the app's path

    /// One request through `CLICompletion`: the address comes from Settings, the model from the request, the answer is read as the
    /// schema says. The address in Settings is the person's own, so it is put back whatever it was.
    @MainActor func testARunOnTheServerThroughTheAppsPath() async throws {
        let tool = try XCTUnwrap(CLITool(rawValue: "ollama"))
        XCTAssertFalse(tool.isAgent)
        let savedAddress = CLIToolLocator.override(for: tool)
        defer { CLIToolLocator.setOverride(savedAddress, for: tool) }
        CLIToolLocator.setOverride(nil, for: tool)
        XCTAssertNil(CLIToolLocator.resolve(tool), "no address, no assistant")
        let stub = try await StubOllama.start([
            "/api/show": show32k,
            "/api/chat": Reply(lines: [chunk("{\"verdict\":\"ok\"}"), finish(prompt: 30, answer: 6)]),
        ])
        defer { stub.stop() }
        CLIToolLocator.setOverride(stub.address, for: tool)
        XCTAssertEqual(CLIToolLocator.resolve(tool), stub.address)
        let schema: [String: Any] = ["type": "object", "properties": ["verdict": ["type": "string"]], "required": ["verdict"]]

        var asked = CLICompletion.Request(project: nil, prompt: "Is it fine?", jsonSchema: schema).with {
            $0.toolOverride = tool
            $0.model = "stub:1b"
            $0.timeout = 30
        }
        let result = try await CLICompletion.run(asked)
        XCTAssertEqual((result.structured as? [String: Any])?["verdict"] as? String, "ok")
        XCTAssertEqual(result.inputTokens, 30)
        XCTAssertEqual(result.outputTokens, 6)

        // What a server cannot do is refused before anything is sent.
        let before = stub.paths.count
        asked = asked.with { $0.readableFolder = FileManager.default.temporaryDirectory }
        await assertRefused(asked, says: "reads the project's files")
        asked = asked.with { $0.readableFolder = nil; $0.images = [FileManager.default.temporaryDirectory.appendingPathComponent("a.png")] }
        await assertRefused(asked, says: "cannot look at images")
        asked = asked.with { $0.images = []; $0.model = nil }
        await assertRefused(asked, says: "no model is chosen")
        XCTAssertEqual(stub.paths.count, before, "none of the three reached the server")

        // Its terminals, Cockpit and control tools are the agents'.
        XCTAssertFalse(TerminalProfile.allCases.map(\.rawValue).contains("ollama"))
        XCTAssertFalse(ControlAgentTools.agentTools.contains("ollama"))
        XCTAssertEqual(AIAssistantPreferences.agent(project: nil).rawValue, AIAssistantPreferences.defaultBackend.isAgent
                       ? AIAssistantPreferences.defaultBackend.rawValue : CLITool.agents[0].rawValue)
    }

    private func assertRefused(_ request: CLICompletion.Request, says fragment: String, line: UInt = #line) async {
        do {
            _ = try await CLICompletion.run(request)
            XCTFail("the request should be refused", line: line)
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(fragment), "“\(error.localizedDescription)” does not say “\(fragment)”", line: line)
        }
    }
}

private final class PieceLog: @unchecked Sendable {
    private let lock = NSLock()
    private var pieces: [String] = []
    func add(_ piece: String) { lock.lock(); pieces.append(piece); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return pieces }
}
