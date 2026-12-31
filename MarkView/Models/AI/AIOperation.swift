import Foundation
#if MARKVIEW_HOSTED_TEST_HOST
import os
#endif

// MARK: - Typed AI Operation & JSON Salvage (AR-26)

/// Errors emitted by `AIOperation` and `AIJSONSalvage` (`AR-26`).
enum AIOperationError: LocalizedError, Equatable {
    case emptyResponse(String)
    case decodingFailed(operation: String, detail: String)
    case validationFailed(operation: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .emptyResponse(let op):
            return "\(op) returned an empty response."
        case .decodingFailed(let op, let detail):
            return "\(op) failed to decode structured JSON output: \(detail)"
        case .validationFailed(let op, let reason):
            return "\(op) output failed validation: \(reason)"
        }
    }
}

/// Salvages and decodes JSON payloads from raw assistant text or pre-parsed structured objects (`AR-26`).
enum AIJSONSalvage {
    /// Extract the JSON payload from markdown code fences (` ```json ... ``` `) or the outermost `{...}` / `[...]` span.
    static func extractJSONString(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // 1. Check for ```json ... ``` or ``` ... ``` fenced blocks
        if let inner = fencedBlock(in: trimmed) { return inner }
        // 2. Find outermost balanced-looking JSON object or array
        return outermostSpan(in: trimmed) ?? trimmed
    }

    /// The inside of the first fenced block, when there is one with something in it.
    private static func fencedBlock(in text: String) -> String? {
        guard let fenceRange = text.range(of: #"```(?:json)?\s*\n([\s\S]*?)\n```"#, options: .regularExpression) else { return nil }
        let lines = String(text[fenceRange]).components(separatedBy: "\n")
        guard lines.count >= 2 else { return nil }
        let inner = lines.dropFirst().dropLast().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return inner.isEmpty ? nil : inner
    }

    /// From the first `{` or `[`, whichever comes first, to the last bracket that closes its kind.
    private static func outermostSpan(in text: String) -> String? {
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        let closing: Character = text[start] == "{" ? "}" : "]"
        guard let end = text.lastIndex(of: closing), start <= end else { return nil }
        return String(text[start...end])
    }

    /// An answer as text: the structured answer as JSON when there is one, else the plain text.
    static func answerText(_ result: CLICompletion.Result) -> String {
        if let object = result.structured, JSONSerialization.isValidJSONObject(object),
           let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            return String(decoding: data, as: UTF8.self)
        }
        return result.text
    }

    /// Decode `Output` from `structured` (`JSONSerialization` object), or from `raw` text when `allowTextSalvage` is true.
    static func decode<Output: Decodable>(
        _ type: Output.Type,
        from raw: String,
        structured: Any? = nil,
        operation: String = "AIOperation",
        allowTextSalvage: Bool = true
    ) throws -> Output {
        let decoder = JSONDecoder()
        if let structured, JSONSerialization.isValidJSONObject(structured),
           let data = try? JSONSerialization.data(withJSONObject: structured),
           let decoded = try? decoder.decode(Output.self, from: data) {
            return decoded
        }

        guard allowTextSalvage else {
            throw AIOperationError.decodingFailed(operation: operation, detail: "Structured JSON output missing")
        }

        let extracted = extractJSONString(from: raw)
        guard !extracted.isEmpty else {
            throw AIOperationError.emptyResponse(operation)
        }
        guard let data = extracted.data(using: .utf8) else {
            throw AIOperationError.decodingFailed(operation: operation, detail: "Invalid UTF-8 encoding")
        }
        do {
            return try decoder.decode(Output.self, from: data)
        } catch {
            throw AIOperationError.decodingFailed(operation: operation, detail: error.localizedDescription)
        }
    }
}

/// Decodes an arbitrary JSON object into a Foundation dictionary for schema-validated CLI outputs (`AR-26`).
struct AIRawJSONObject: Decodable, Sendable {
    private let json: Data
    var dictionary: [String: Any] {
        (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] ?? [:]
    }

    /// A dictionary that is JSON already (an answer read back from the cache, or one that was decoded earlier).
    init(_ dictionary: [String: Any]) throws {
        guard JSONSerialization.isValidJSONObject(dictionary) else {
            throw AIOperationError.decodingFailed(operation: "AI JSON object", detail: "Invalid JSON value")
        }
        json = try JSONSerialization.data(withJSONObject: dictionary)
    }

    private enum JSONValue: Decodable, Sendable {
        case object([String: JSONValue])
        case array([JSONValue])
        case string(String)
        case int(Int)
        case double(Double)
        case bool(Bool)
        case null

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let bool = try? container.decode(Bool.self) {
                self = .bool(bool)
            } else if let int = try? container.decode(Int.self) {
                self = .int(int)
            } else if let double = try? container.decode(Double.self) {
                self = .double(double)
            } else if let string = try? container.decode(String.self) {
                self = .string(string)
            } else if let array = try? container.decode([JSONValue].self) {
                self = .array(array)
            } else if let object = try? container.decode([String: JSONValue].self) {
                self = .object(object)
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
            }
        }

        var foundationValue: Any {
            switch self {
            case .object(let dict): return dict.mapValues(\.foundationValue)
            case .array(let arr): return arr.map(\.foundationValue)
            case .string(let s): return s
            case .int(let i): return i
            case .double(let d): return d
            case .bool(let b): return b
            case .null: return NSNull()
            }
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawObject = try container.decode([String: JSONValue].self)
        self.json = try JSONSerialization.data(withJSONObject: rawObject.mapValues(\.foundationValue))
    }
}

/// The runner every operation uses unless a test supplies another: one completion through the window's own assistant.
enum AIAssistantRunner {
    #if MARKVIEW_HOSTED_TEST_HOST
    typealias TestRunner = @Sendable (CLICompletion.Request, (@Sendable (String) -> Void)?,
                                      (@Sendable (CLICompletion.Activity) -> Void)?) async throws -> CLICompletion.Result
    private static let testBoundary = OSAllocatedUnfairLock(initialState: Optional<TestRunner>.none)
    static func setTestRunner(_ runner: TestRunner?) {
        testBoundary.withLock { $0 = runner }
    }
    struct MissingTestRunner: Error {}
    #endif

    static func run(_ request: CLICompletion.Request, _ onDelta: (@Sendable (String) -> Void)?,
                    _ onActivity: (@Sendable (CLICompletion.Activity) -> Void)?) async throws -> CLICompletion.Result {
        #if MARKVIEW_HOSTED_TEST_HOST
        guard let runner = testBoundary.withLock({ $0 }) else { throw MissingTestRunner() }
        return try await runner(request, onDelta, onActivity)
        #else
        try await CLICompletion.run(request, onDelta: onDelta, onActivity: onActivity)
        #endif
    }
}

/// An error of `parse` or `validate` that asking again cannot mend: the operation ends with it at once, attempts left or not.
protocol AIUnrepairable: Error {}

/// Which attempt of an operation is being judged: the first is 1, `isLast` when no repair request follows a rejection.
struct AIAttempt: Equatable, Sendable {
    let number: Int
    let isLast: Bool
}

/// What a repair request is built from: the request that was just answered, the answer and why it was not accepted.
struct AIRepair<Input> {
    let input: Input
    /// The first request of the operation (the repair prompt of the default policy is always built on it, never on a repair).
    let original: CLICompletion.Request
    /// The request whose answer was rejected.
    let request: CLICompletion.Request
    let result: CLICompletion.Result
    let error: Error
    /// The rejected attempt.
    let attempt: AIAttempt

    /// The rejected answer as text for a repair prompt: the structured answer as JSON, else the plain text.
    var previousAnswer: String { AIJSONSalvage.answerText(result) }
}

/// The one pipeline that asks the assistant: builds the request, runs it through `CLICompletion` (project assistant, model, call log,
/// cancellation), interprets the answer (`parse`: plain text, a structured object or a decoded type), judges it (`validate`), and
/// when it is rejected asks again with a repair request, at most `maxRepairAttempts` more times (`AR-26`).
///
/// A feature declares what is its own: the request (prompt, system prompt, schema, timeout, effort) under its declared operation, what its answer
/// becomes, what makes it unacceptable, and how the next request differs. Errors of the run itself (CLI missing, failed, timed out)
/// and cancellation are never repaired, and neither is an `AIUnrepairable` rejection: they end the operation at once.
struct AIOperation<Input: Sendable, Output> {
    typealias Delta = @Sendable (String) -> Void
    typealias Activity = @Sendable (CLICompletion.Activity) -> Void
    typealias Runner = (CLICompletion.Request, Delta?, Activity?) async throws -> CLICompletion.Result

    let operation: AssistantOperation
    private(set) var maxRepairAttempts: Int
    let buildRequest: (Input) -> CLICompletion.Request
    /// The answer as the feature's output; throws when the answer cannot be read. A rejection is repaired like a failed `validate`.
    let parse: (Input, CLICompletion.Result, AIAttempt) async throws -> Output
    /// Throws what is wrong with a readable answer.
    private(set) var validate: ((Input, Output, AIAttempt) async throws -> Void)?
    /// The request that follows a rejected answer; nil = the original request with the problem and the previous answer appended.
    private(set) var repair: ((AIRepair<Input>) -> CLICompletion.Request)?
    /// Called with every completed run, including one that is then rejected (usage accounting).
    let onResult: ((CLICompletion.Result) async -> Void)?
    private(set) var runner: Runner = AIAssistantRunner.run

    init(
        _ operation: AssistantOperation,
        maxRepairAttempts: Int = 0,
        buildRequest: @escaping (Input) -> CLICompletion.Request,
        parse: @escaping (Input, CLICompletion.Result, AIAttempt) async throws -> Output,
        onResult: ((CLICompletion.Result) async -> Void)? = nil
    ) {
        self.operation = operation
        self.maxRepairAttempts = max(0, maxRepairAttempts)
        self.buildRequest = buildRequest
        self.parse = parse
        self.onResult = onResult
    }

    /// This operation with `check` judging every readable answer.
    func validating(_ check: @escaping (Input, Output, AIAttempt) async throws -> Void) -> Self {
        var operation = self
        operation.validate = check
        return operation
    }

    /// This operation asking again with the request `next` makes of a rejected answer.
    func repairing(_ next: @escaping (AIRepair<Input>) -> CLICompletion.Request) -> Self {
        var operation = self
        operation.repair = next
        return operation
    }

    /// This operation run by `runner` instead of the window's own assistant.
    func running(on runner: @escaping Runner) -> Self {
        var operation = self
        operation.runner = runner
        return operation
    }

    /// Run the operation. `onDelta` and `onActivity` report the streaming answer and the assistant's activity of every attempt.
    /// It runs on the caller's actor, so the feature's closures (`parse`, `validate`, `repair`, `onResult`) keep the isolation
    /// they were written in; only the assistant's run itself leaves it.
    func execute(
        _ input: Input,
        onDelta: Delta? = nil,
        onActivity: Activity? = nil,
        isolation: isolated (any Actor)? = #isolation
    ) async throws -> (output: Output, result: CLICompletion.Result) {
        var original = Self.declared(buildRequest(input), as: operation)
        let work = AssistantWork(operation: operation, project: original.project ?? original.readableFolder)
        original.work = work
        await AssistantQuestions.shared.begin(work)
        do {
            let answered = try await attempts(input, original: original, onDelta: onDelta, onActivity: onActivity, isolation: isolation)
            await Self.keepAssumptions(of: answered.result, by: work, readsAnswer: original.jsonSchema != nil || original.readsAnswerText)
            await AssistantQuestions.shared.end(work, .completed)
            return answered
        } catch {
            let cancelled = error is CancellationError || Task.isCancelled
            await AssistantQuestions.shared.end(work, cancelled ? .cancelled : .failed(error.localizedDescription))
            throw error
        }
    }

    /// Shows with the result what the work assumed because nobody answered it. A text the person reads says it itself. A repair may
    /// leave out what an earlier attempt assumed, so the recommendations the work was told to go on with stand in then.
    private static func keepAssumptions(of result: CLICompletion.Result, by work: AssistantWork, readsAnswer: Bool) async {
        guard readsAnswer else { return }
        let assumptions = result.assumptions.isEmpty ? await AssistantQuestions.shared.assumptions(of: work) : result.assumptions
        guard !assumptions.isEmpty else { return }
        if let job = AssumptionCollector.current {
            job.add(assumptions, by: work.name)
        } else if let screen = work.screen, let project = work.project {
            await AssistantAssumptions.shared.add(assumptions, by: work.name, to: .screen(screen), in: project)
        }
    }

    /// Asks until an answer is accepted or no repair is left.
    private func attempts(
        _ input: Input, original: CLICompletion.Request, onDelta: Delta?, onActivity: Activity?, isolation: isolated (any Actor)?
    ) async throws -> (output: Output, result: CLICompletion.Result) {
        var request = original
        var attempt = 0
        while true {
            try Task.checkCancellation()
            try request.validateSchema()
            let attemptStarted = Date()
            let result = try await runner(request, onDelta, onActivity)
            await onResult?(result)
            let judged = AIAttempt(number: attempt + 1, isLast: attempt >= maxRepairAttempts)
            let run = AnsweredRun(request: request, result: result,
                                  seconds: Date().timeIntervalSince(attemptStarted), attempt: judged.number)
            do {
                let output = try await parse(input, result, judged)
                try await validate?(input, output, judged)
                Self.recordAcceptance(of: run, acceptance: "accepted", reason: nil)
                return (output, result)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let willRepair = !judged.isLast && !(error is AIUnrepairable)
                let reason = String(error.localizedDescription.replacingOccurrences(of: "\n", with: " ").prefix(240))
                Self.recordAcceptance(of: run, acceptance: willRepair ? "repair_needed" : "rejected", reason: reason)
                guard willRepair else { throw error }
                let context = AIRepair(input: input, original: original, request: request, result: result, error: error, attempt: judged)
                request = Self.declared(repair?(context) ?? Self.defaultRepair(context), as: operation)
                request.work = original.work
                attempt += 1
            }
        }
    }

    /// One completed run of an attempt, as the call log records it.
    private struct AnsweredRun {
        let request: CLICompletion.Request
        let result: CLICompletion.Result
        let seconds: Double
        let attempt: Int
    }

    private static func recordAcceptance(of run: AnsweredRun, acceptance: String, reason: String?) {
        let (request, result) = (run.request, run.result)
        #if MARKVIEW_HOSTED_TEST_HOST
        // Avoid writing to the real user Application Support folder during hosted tests unless redirected.
        if !AICallLog.operationsURL.path.contains("/tmp/") && !AICallLog.operationsURL.path.contains("/var/folders/") {
            return
        }
        #endif
        AICallLog.recordOperation(AICallLog.Entry(
            timestamp: Date(),
            project: (request.project ?? request.readableFolder)?.path ?? "",
            label: request.callLogLabel,
            tool: request.tool.rawValue,
            model: request.resolvedModel ?? "",
            effort: request.effort ?? "",
            seconds: run.seconds,
            inputTokens: result.inputTokens,
            outputTokens: result.outputTokens,
            costUSD: result.costUSD,
            outcome: "ok",
            acceptance: acceptance,
            attempt: run.attempt,
            rejectionReason: reason
        ))
    }

    /// The request filed under this operation.
    private static func declared(_ request: CLICompletion.Request, as operation: AssistantOperation) -> CLICompletion.Request {
        var request = request
        request.operation = operation
        return request
    }

    /// The original request with the problem and the previous answer appended.
    static func defaultRepair(_ context: AIRepair<Input>) -> CLICompletion.Request {
        var next = context.original
        next.prompt = defaultRepairPrompt(originalPrompt: context.original.prompt, previousOutput: context.previousAnswer, error: context.error)
        return next
    }

    static func defaultRepairPrompt(originalPrompt: String, previousOutput: String, error: Error) -> String {
        """
        \(originalPrompt)

        IMPORTANT — Your previous response failed validation:
        Error: \(error.localizedDescription)

        Previous response:
        \(previousOutput.prefix(2000))

        Return ONLY valid JSON matching the required schema with no markdown prose or commentary.
        """
    }
}

extension AIOperation where Input == CLICompletion.Request {
    /// An operation whose input is the request itself.
    init(
        _ operation: AssistantOperation,
        maxRepairAttempts: Int = 0,
        parse: @escaping (CLICompletion.Result) async throws -> Output,
        onResult: ((CLICompletion.Result) async -> Void)? = nil,
        runner: @escaping Runner = AIAssistantRunner.run
    ) {
        self.init(operation, maxRepairAttempts: maxRepairAttempts, buildRequest: { $0 },
                  parse: { _, result, _ in try await parse(result) }, onResult: onResult)
        self = running(on: runner)
    }
}

extension AIOperation where Input == CLICompletion.Request, Output == CLICompletion.Result {
    /// One run, answered as it came: for a feature that reads `text`, `structured` and the usage itself.
    static func run(_ operation: AssistantOperation, runner: @escaping Runner = AIAssistantRunner.run) -> AIOperation {
        AIOperation(operation, parse: { $0 }, runner: runner)
    }

    /// Ask once and take the run as it came.
    static func ask(_ request: CLICompletion.Request, as operation: AssistantOperation,
                    onDelta: Delta? = nil, onActivity: Activity? = nil,
                    isolation: isolated (any Actor)? = #isolation) async throws -> CLICompletion.Result {
        try await run(operation).execute(request, onDelta: onDelta, onActivity: onActivity).result
    }
}

extension AIOperation where Input == CLICompletion.Request, Output == String {
    /// One run answered in plain text, as it is written.
    static func text(_ operation: AssistantOperation, runner: @escaping Runner = AIAssistantRunner.run) -> AIOperation {
        AIOperation(operation, parse: { $0.text }, runner: runner)
    }
}

extension AIOperation where Input == CLICompletion.Request, Output == [String: Any] {
    /// One run whose structured answer is read as an object; an answer that is no object reads as an empty one.
    static func object(_ operation: AssistantOperation, runner: @escaping Runner = AIAssistantRunner.run) -> AIOperation {
        AIOperation(operation, parse: { $0.structured as? [String: Any] ?? [:] }, runner: runner)
    }
}

extension AIOperation where Output: Decodable {
    /// The answer decoded as `Output` from the structured answer, or from the JSON in the text when `allowTextSalvage`.
    init(
        _ operation: AssistantOperation,
        maxRepairAttempts: Int = 1,
        allowTextSalvage: Bool = true,
        buildRequest: @escaping (Input) -> CLICompletion.Request,
        onResult: ((CLICompletion.Result) async -> Void)? = nil
    ) {
        self.init(
            operation, maxRepairAttempts: maxRepairAttempts, buildRequest: buildRequest,
            parse: { _, result, _ in
                try AIJSONSalvage.decode(Output.self, from: result.text, structured: result.structured,
                                         operation: operation.rawValue, allowTextSalvage: allowTextSalvage)
            },
            onResult: onResult)
    }
}
