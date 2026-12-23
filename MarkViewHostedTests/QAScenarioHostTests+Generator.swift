import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    private var request: QAGenerationRequest { QAGenerationRequest(goal: "g", appKind: .web, apps: [QAApp(id: "app", name: "App")], now: now) }

    private func runGenerator(_ assistant: FakeAssistant, attempts: Int = 3, seen: (@Sendable (Int) -> Void)? = nil) -> Result<QAGenerator.Outcome, Error> {
        let request = self.request
        return runAsync { try await QAGenerator.generate(request, maxAttempts: attempts, prepare: { CLICompletion.Request(project: nil, prompt: $0) },
                                              progress: .init(onAttempt: seen), runner: assistant.run) }
    }

    func checkGenerator() throws {
        checkGeneratorFirstTry()
        checkGeneratorRetries()
        try checkGeneratorGivesUp()
        checkGeneratorAttemptLimits()
        try checkGeneratorErrorsAndStop()
    }

    func checkGeneratorFirstTry() {
        let good = FakeAssistant([(generatorAnswer(title: "First"), 0.1)])
        let first = try? runGenerator(good).get()
        check("generator: a whole answer is taken at the first try", first?.attempts == 1 && first?.remaining.isEmpty == true && good.prompts.count == 1 && first?.scenario.title == "First")
        check("generator: the first prompt is the one made for the request", good.prompts.first == QAGeneration.prompt(request))
    }

    func checkGeneratorRetries() {
        let fixed = FakeAssistant([(generatorAnswer(title: "Bad", actor: "ghost"), 0.1), (generatorAnswer(title: "Good"), 0.2)])
        let seen = OSAllocatedUnfairLock(initialState: [Int]())
        let second = try? runGenerator(fixed, seen: { attempt in seen.withLock { $0.append(attempt) } }).get()
        check("generator: an unsound answer is asked for again", second?.attempts == 2 && second?.scenario.title == "Good" && second?.remaining.isEmpty == true && seen.withLock { $0 } == [1, 2])
        check("generator: the retry carries the problems and the earlier answer", fixed.prompts.count == 2 && fixed.prompts[1].contains("ghost") && fixed.prompts[1].contains("\"title\":\"Bad\"") && fixed.prompts[1].hasPrefix(QAGeneration.prompt(request)))
        check("generator: what the tries cost is added up", abs((second?.costUSD ?? 0) - 0.3) < 0.000_001)
    }

    func checkGeneratorGivesUp() throws {
        let request = self.request
        let never = FakeAssistant([(generatorAnswer(title: "One", actor: "ghost"), nil), (generatorAnswer(title: "Two", actor: "ghost"), nil), (generatorAnswer(title: "Three", actor: "ghost"), nil), (generatorAnswer(title: "Four"), nil)])
        let gaveUp = try? runGenerator(never).get()
        check("generator: after the last try the last scenario comes back with what is wrong", gaveUp?.attempts == 3 && never.prompts.count == 3 && gaveUp?.scenario.title == "Three" && gaveUp?.remaining.isEmpty == false)
        check("generator: no cost is reported when the assistant reports none", gaveUp?.costUSD == nil)
        final class Labels: @unchecked Sendable { var seen: [String] = [] }
        let labels = Labels()
        _ = runAsync { try await QAGenerator.generate(request, prepare: { CLICompletion.Request(project: nil, prompt: $0) },
                                                      runner: { request, _, _ in labels.seen.append(request.label); return try CLICompletion.Result(text: "", structured: self.generatorAnswer(title: "Fine"), inputTokens: 0, outputTokens: 0, costUSD: nil) }) }
        check("generator: every try is logged under the generator's name", labels.seen == ["qa-generate"])
    }

    func checkGeneratorAttemptLimits() {
        let silent = FakeAssistant([(nil, nil), (generatorAnswer(title: "Later"), nil)])
        let afterSilence = try? runGenerator(silent).get()
        check("generator: an answer with nothing in it is asked for again", afterSilence?.attempts == 2 && afterSilence?.scenario.title == "Later")

        let once = FakeAssistant([(generatorAnswer(title: "Bad", actor: "ghost"), nil), (generatorAnswer(title: "Good"), nil)])
        let single = try? runGenerator(once, attempts: 1).get()
        check("generator: one try is one call", single?.attempts == 1 && once.prompts.count == 1 && single?.remaining.isEmpty == false)
        let none = FakeAssistant([(generatorAnswer(title: "Good"), nil)])
        check("generator: no tries at all still asks once", (try? runGenerator(none, attempts: 0).get())?.attempts == 1 && none.prompts.count == 1)
    }

    func checkGeneratorErrorsAndStop() throws {
        let request = self.request
        struct Broken: Error {}
        let failing = runAsync { try await QAGenerator.generate(request, prepare: { CLICompletion.Request(project: nil, prompt: $0) }, runner: { _, _, _ in throw Broken() }) }
        check("generator: an error of the assistant is passed on", { if case .failure(let error) = failing { return error is Broken } else { return false } }())

        let stopped = runAsync { () async throws -> QAGenerator.Outcome in
            let task = Task { () async throws -> QAGenerator.Outcome in
                while !Task.isCancelled { await Task.yield() }   // runs only once it was stopped, so the stop reaches the loop itself
                return try await QAGenerator.generate(request, prepare: { CLICompletion.Request(project: nil, prompt: $0) },
                                                      runner: { _, _, _ in try CLICompletion.Result(text: "", structured: self.generatorAnswer(title: "Never"), inputTokens: 0, outputTokens: 0, costUSD: nil) })
            }
            task.cancel()
            return try await task.value
        }
        check("generator: a stopped generation does not ask again", { if case .failure(let error) = stopped { return error is CancellationError } else { return false } }())
    }

    func answerNode(_ id: String, _ kind: String, _ actor: String) -> [String: Any] {
        ["id": id, "kind": kind, "title": id, "detail": "d", "actor": actor, "app": "", "changesData": "no", "conditionKind": "", "conditionEstablish": "", "conditionVerify": "",
         "faultUrlPattern": "", "faultMode": "", "faultStatus": 0, "faultMilliseconds": 0]
    }

    /// An answer the assistant could give; `actor` is the one the steps use, so a wrong one makes the scenario unsound.
    func generatorAnswer(title: String, actor: String = "a") -> [String: Any] {
        ["title": title, "start": "n1", "actors": [["id": "a", "name": "A", "app": "", "createTestAccount": false]],
         "nodes": [answerNode("n1", "action", actor), answerNode("n2", "check", actor)], "edges": [["from": "n1", "to": "n2", "label": ""]]]
    }

    final class FakeAssistant {
        var prompts: [String] = []
        var answers: [(structured: Any?, costUSD: Double?)]
        init(_ answers: [(structured: Any?, costUSD: Double?)]) { self.answers = answers }
        func run(_ request: CLICompletion.Request, _ onDelta: (@Sendable (String) -> Void)?,
                 _ onActivity: (@Sendable (CLICompletion.Activity) -> Void)?) async throws -> CLICompletion.Result {
            prompts.append(request.prompt)
            let next = answers.isEmpty ? (structured: nil as Any?, costUSD: nil as Double?) : answers.removeFirst()
            onActivity?(.thinking)
            return try CLICompletion.Result(text: "", structured: next.structured, inputTokens: 0, outputTokens: 0, costUSD: next.costUSD)
        }
    }
}
