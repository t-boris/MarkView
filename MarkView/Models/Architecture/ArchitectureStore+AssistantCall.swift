import Foundation
import CryptoKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Assistant calls and their cache

extension ArchitectureStore {
    /// How one X-Ray call treats the cache, the progress line, the side-by-side limit and its answer.
    struct XRayCallOptions {
        /// Ask again even when the answer is cached.
        var fresh = false
        var trackProgress = true
        /// The run waits for one of them; a cached answer takes none.
        var slots: SideBySide.Slots?
        /// Reasoning effort; reading a whole repository asks for more than the low default.
        var effort = "low"
        /// An answer it rejects is neither cached nor taken from the cache, and is asked once more.
        var accept: (([String: Any]) -> Bool)?
    }

    /// One assistant call through the X-Ray settings (fast model, low effort by default, no tools unless the request reads files),
    /// answered from `.dde/cache/xray` when the same input was analysed before.
    /// An answer `options.accept` rejects is neither cached nor taken from the cache, and is asked
    /// once more; the last answer is returned either way, for the caller to judge.
    func xrayCall(_ request: CLICompletion.Request, root: URL, db: SemanticDatabase?,
                  call: Int, options: XRayCallOptions = XRayCallOptions()) async throws -> [String: Any] {
        try request.validateSchema()
        var prepared = request
        prepared.model = request.xrayModel
        prepared.effort = options.effort
        let cache = answerCache(root)
        let file = Self.answerFile(for: prepared, in: cache)
        let accept = options.accept
        let usable = { (object: [String: Any]) in !object.isEmpty && (accept?(object) ?? true) }
        if !options.fresh, let cached = Self.cachedObject(at: file), usable(cached) {
            return cached
        }

        let opName = prepared.label.isEmpty ? "xray" : prepared.label
        let progressHandler = options.trackProgress ? activityHandler(root: root, call: call) : nil
        var lastCandidate: [String: Any] = [:]
        let operation = AIOperation<CLICompletion.Request, AIRawJSONObject>(
            name: opName,
            maxRepairAttempts: accept == nil ? 0 : 1,
            allowTextSalvage: prepared.jsonSchema == nil,
            buildRequest: { $0 },
            onResult: { [db] result in await MainActor.run { result.record(in: db) } }
        ).validating { _, decoded, _ in
            lastCandidate = decoded.dictionary
            guard usable(decoded.dictionary) else {
                throw AIOperationError.validationFailed(
                    operation: opName,
                    reason: "Response did not contain required fields"
                )
            }
        }

        do {
            let answered = try await Self.withSlot(options.slots) {
                try await operation.execute(prepared, onActivity: progressHandler)
            }
            let object = answered.output.dictionary
            if let data = try? JSONSerialization.data(withJSONObject: object) {
                Self.writeAnswer(data, to: file)
            }
            return object
        } catch is AIOperationError {
            return lastCandidate
        }
    }

    /// Runs `work` in one of the slots, or at once without a shared limit.
    private static func withSlot<T>(_ slots: SideBySide.Slots?, _ work: () async throws -> T) async throws -> T {
        guard let slots else { return try await work() }
        return try await slots.run(work)
    }

    /// Where AI answers for this X-Ray are cached.
    func answerCache(_ root: URL) -> URL {
        cacheDirectory ?? ProjectPaths.xrayCacheFolder(root)
    }

    /// The cached answer object; nil when this input was not answered before or the file is unreadable (then it is asked again).
    nonisolated private static func cachedObject(at file: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The cache only saves a repeated call: a failed write is logged and the answer is still used.
    nonisolated private static func writeAnswer(_ data: Data, to file: URL) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AtomicFile.write(data, to: file)
        } catch {
            AppLog.store.error("Could not cache an X-Ray answer: \(error.localizedDescription)")
        }
    }

    /// Where the answer to `request` is cached: one key for every X-Ray call, from the
    /// CLI, model, system prompt, prompt and schema. `context` joins the key when a call
    /// depends on more than its prompt (the code analysis and traces read the source,
    /// so they carry the Modules signature); empty, the key of older answers is unchanged.
    nonisolated static func answerFile(for request: CLICompletion.Request, context: String = "", in cache: URL) -> URL {
        var parts = [request.tool.rawValue, request.model ?? "", request.systemPrompt ?? "", request.prompt,
                     (try? JSONSerialization.data(withJSONObject: request.jsonSchema ?? [:], options: .sortedKeys))
                         .map { String(decoding: $0, as: UTF8.self) } ?? ""]
        if !context.isEmpty { parts.append(context) }
        let key = parts.joined(separator: "\u{1}")
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32)
        return cache.appendingPathComponent(hash + ".json")
    }

    /// A validated answer of the code analysis or a trace, cached as the JSON of its
    /// decoded value under the key of the request that produced it (off the main thread).
    nonisolated static func cachedValue<T: Decodable & Sendable>(_ type: T.Type, at file: URL) async -> T? {
        await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: file) else { return nil }
            return StoredJSON.decode(type, from: data, owner: "X-Ray answer cache")
        }.value
    }

    nonisolated static func cache<T: Encodable>(_ value: T, at file: URL) {
        let data: Data
        do { data = try JSONEncoder().encode(value) } catch {
            AppLog.store.error("Could not encode an X-Ray answer for the cache: \(error.localizedDescription)")
            return
        }
        // task: writes the bytes already encoded; it ends on its own and must reach the disk even when the window closes meanwhile
        Task.detached(priority: .utility) {
            writeAnswer(data, to: file)
        }
    }
}
