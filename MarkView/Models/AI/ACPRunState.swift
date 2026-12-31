import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The answer as it streams, and progress for the caller.
// unchecked Sendable: `lock` guards the answer and the token counts; the callbacks and the notice prefix are `let`.
final class ACPRunState: @unchecked Sendable {
    private let lock = NSLock()
    private var answer = ""
    private var tokens = UsageTokens()
    private var turns = 0
    private let noticePrefix: String?
    private let onDelta: (@Sendable (String) -> Void)?
    private let onActivity: (@Sendable (CLICompletion.Activity) -> Void)?

    init(onDelta: (@Sendable (String) -> Void)?, onActivity: (@Sendable (CLICompletion.Activity) -> Void)?,
         noticePrefix: String?) {
        self.onDelta = onDelta
        self.onActivity = onActivity
        self.noticePrefix = noticePrefix
    }

    var text: String { lock.lock(); defer { lock.unlock() }; return answer }
    /// What the turns of the run used. The assistant names no model and does not say what was cached.
    var usage: CompletionUsage {
        lock.lock(); defer { lock.unlock() }
        return CompletionUsage(model: nil, tokens: turns == 0 ? [:] : ["": tokens], requests: turns)
    }

    func reset() { lock.lock(); answer = ""; lock.unlock() }

    /// One turn ended; `input` and `output` are zero for an assistant that reports no tokens (Cline).
    func addTurn(input: Int, output: Int) {
        lock.lock(); turns += 1; tokens.input += input; tokens.output += output; lock.unlock()
    }

    func receive(_ update: [String: Any]) {
        switch update["sessionUpdate"] as? String {
        case "agent_message_chunk":
            receiveChunk(update)
        case "agent_thought_chunk":
            onActivity?(.thinking)
        case "tool_call":
            reportToolCall(update)
        default:
            break
        }
    }

    private func receiveChunk(_ update: [String: Any]) {
        guard let chunk = (update["content"] as? [String: Any])?["text"] as? String, !chunk.isEmpty else { return }
        if let noticePrefix, chunk.hasPrefix(noticePrefix) { return }
        lock.lock(); answer += chunk; let count = answer.count; lock.unlock()
        onDelta?(chunk)
        onActivity?(.writing(count))
        onActivity?(.answerDelta(chunk))
    }

    private func reportToolCall(_ update: [String: Any]) {
        let input = update["rawInput"] as? [String: Any] ?? [:]
        switch update["kind"] as? String {
        case "read":
            // Copilot reports its grep/glob searches as reads too.
            if let pattern = input["pattern"] as? String {
                onActivity?(.search(pattern))
                return
            }
            let files = ((input["files"] as? [[String: Any]]) ?? []).compactMap { $0["path"] as? String }
            onActivity?(.read(files.first ?? (input["path"] as? String ?? "")))
        case "search":
            let queries = (input["queries"] as? [String]) ?? [input["query"] as? String ?? ""]
            onActivity?(.search(queries.joined(separator: ", ")))
        case "execute":
            onActivity?(.run(update["title"] as? String ?? "command"))
        default:
            break
        }
    }
}
