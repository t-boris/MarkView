import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Asking in an open session: one prompt turn, and the continuation turns an unfinished answer needs.
extension ACPAssistant {
    /// Why a turn ended, as far as the answer is concerned.
    private enum TurnStop {
        /// The model finished what it wanted to say.
        case ended
        /// It stopped at its output-token or tool-call limit, so the answer is unfinished.
        case cutOff
    }

    /// How many continuation turns one answer may take; a long prototype file needs several.
    private static let continuationLimit = 10

    /// How much of the answer's beginning identifies a continuation that restarts it instead of
    /// resuming, and how much of its end is compared against a continuation that repeats itself.
    private static let restartProbe = 120
    private static let overlapProbe = 600
    /// How much of the unfinished answer the continuation prompt quotes back to the model; a model
    /// that repeats itself usually repeats exactly this.
    private static let quotedTail = 200
    /// Shorter repeats are too likely to be ordinary text (indentation, a closing brace) to cut.
    private static let minimumOverlap = 24
    /// A continuation this short with no quote or escape in it is the model saying it has finished, not more
    /// of a JSON answer; after two in a row the attempt ends instead of spending the rest of the budget.
    private static let declineLength = 400
    private static let declinesAllowed = 2

    /// The open ACP session a request is asked in.
    struct Session {
        let tool: CLITool
        let connection: ACPConnection
        let state: ACPRunState
    }

    /// A whole answer and how many continuation turns it took.
    struct Answer {
        var text: String
        var continuations: Int
    }

    /// A whole answer: the first turn plus continuation turns for as long as it is unfinished.
    /// Without this a long structured answer (a whole prototype file) comes back cut in half and
    /// fails to parse as JSON. A structured answer is unfinished while its JSON is still open —
    /// a CLI may report a truncated turn as a normal end, so its stop reason cannot be trusted
    /// alone; any other answer is unfinished when the CLI says the model stopped at a limit.
    /// A structured answer that already parses is finished even when its text looks open: Copilot
    /// streams every internal turn it takes at its output limit, so the text can hold a cut-off
    /// first attempt before the complete one (BUG-056).
    static func answer(_ text: String, in session: Session, schema: [String: Any]?) async throws -> Answer {
        var (whole, stop) = try await prompt(text, in: session)
        var continuations = 0
        var declined = 0
        func unfinished() -> Bool {
            guard let schema else { return stop == .cutOff }
            return looksCutOff(whole) && parseJSON(whole, schema: schema) == nil
        }
        while continuations < continuationLimit, unfinished() {
            continuations += 1
            let (more, nextStop) = try await prompt("""
                Your previous message stopped before the answer was complete. Continue it from exactly the \
                character where it stopped: no repetition of what you already sent, no preamble, no Markdown \
                fence, no closing remark. Your two messages are joined together character by character.

                It ended with:
                \(String(whole.suffix(quotedTail)))
                """, in: session)
            // The model is asked to resume, but it may repeat its tail or start the answer again;
            // joined as-is, both leave an answer that never parses however many turns are spent.
            guard let joined = join(whole, more) else { break }
            whole = joined
            stop = nextStop
            if schema != nil, declines(more) {
                declined += 1
                if declined >= declinesAllowed { break }
            } else {
                declined = 0
            }
        }
        return Answer(text: whole.trimmingCharacters(in: .whitespacesAndNewlines), continuations: continuations)
    }

    /// The answer so far with the continuation turn `more` appended, or nil when it adds nothing new.
    private static func join(_ whole: String, _ more: String) -> String? {
        guard !more.isEmpty else { return nil }
        // A restart: the continuation begins the way the answer itself began. Only a longer restart
        // can carry the answer further than what is already here.
        let head = String(whole.prefix(restartProbe))
        if head.count == restartProbe, more.hasPrefix(head) {
            return more.count > whole.count ? more : nil
        }
        // A repeat of exactly what the continuation prompt quoted back: the common case, and the
        // only one that is unambiguous when the answer repeats itself in other ways too.
        let quote = String(whole.suffix(quotedTail))
        if quote.count >= minimumOverlap, more.hasPrefix(quote) {
            let addition = String(more.dropFirst(quote.count))
            return addition.isEmpty ? nil : whole + addition
        }
        // Any other repeat of the answer's end: take the longest one the two sides agree on.
        let tail = Array(whole.suffix(overlapProbe))
        let start = Array(more.prefix(overlapProbe))
        var overlap = min(tail.count, start.count)
        while overlap >= minimumOverlap {
            if tail.suffix(overlap) == start.prefix(overlap) { break }
            overlap -= 1
        }
        let addition = overlap >= minimumOverlap ? String(more.dropFirst(overlap)) : more
        return addition.isEmpty ? nil : whole + addition
    }

    /// Whether a continuation turn is prose that declines to continue ("The answer is complete.",
    /// "Nothing further to add.") rather than more of the answer: short, no quote or escape that more
    /// JSON would carry, and the wording of a model that believes it has finished.
    private static func declines(_ more: String) -> Bool {
        guard more.count < declineLength, !more.contains("\""), !more.contains("\\") else { return false }
        return more.range(of: #"\b(complete|completed|finished|done|delivered|nothing (further|more|else|left)|no further|no (remaining|more) (content|text|characters))\b"#,
                          options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// One `session/prompt` turn: the answer text streamed while it ran, and why it stopped.
    /// The text is not trimmed — a continuation turn resumes mid-token and its leading whitespace
    /// can belong to the answer.
    private static func prompt(_ text: String, in session: Session) async throws -> (text: String, stop: TurnStop) {
        let (tool, connection, state) = (session.tool, session.connection, session.state)
        guard let sessionId = connection.sessionId else { throw CLICompletion.Failure.failed(tool, "no session") }
        state.reset()   // anything streamed before this turn is not its answer
        let result = try await connection.request("session/prompt", [
            "sessionId": sessionId, "prompt": [["type": "text", "text": text]],
        ])
        // Copilot reports the turn's tokens; Cline does not.
        if let usage = result["usage"] as? [String: Any] {
            state.addUsage(input: (usage["inputTokens"] as? NSNumber)?.intValue ?? 0,
                           output: (usage["outputTokens"] as? NSNumber)?.intValue ?? 0)
        }
        switch result["stopReason"] as? String {
        case "cancelled":
            throw CancellationError()
        case "refusal":
            throw CLICompletion.Failure.failed(tool, "the model refused the request")
        case "max_tokens", "max_turn_requests":
            return (state.text, .cutOff)
        default:
            return (state.text, .ended)
        }
    }
}
