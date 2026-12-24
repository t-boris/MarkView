import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The tools an assistant reaches the person with: `markview_ask` for every asker, `markview_note` for a one-shot call. Who asks is found
/// from how MarkView started the assistant (a call's token, the terminal its processes run in), never from what it says.
@MainActor
enum AssistantToolRunner {
    // MARK: The tools

    nonisolated static var question: [String: [String: Any]] { [
        "question": ["type": "string", "description": "The question with the context the person needs to answer it, as plain text in their language"],
        "options": ["type": "array", "items": ["type": "string"], "description": "The answers you see, if there are some; the person can always write another"],
        "recommendation": ["type": "string", "description": "The answer you would choose; when it is one of the options, repeat it exactly"],
    ] }

    /// The server of a one-shot call (`AssistantCallTools`).
    nonisolated static var callProfile: BrowserAgentTools.MCPProfile {
        BrowserAgentTools.MCPProfile(
            serverName: AssistantCallTools.serverName,
            instructions: "The person who works in MarkView: ask them a question the result depends on, or tell them what long work is doing.",
            unavailableNote: "MarkView is not running, so nobody can be asked. Continue on your own recommendation.",
            tools: [
                BrowserAgentTools.Tool(
                    name: AssistantCallTools.askName,
                    description: "Ask the person a question and wait for the answer. Only when the result would be wrong without it: never for what you can find out or "
                        + "decide yourself, never to confirm. A recommendation is required, because after a while you continue on it; only a decision that "
                        + "nobody but the person may take goes with owner_only instead, and waits without a limit.",
                    properties: question.merging(["owner_only": ["type": "boolean", "description": "Only the person may decide this; there is no recommendation to continue on"]]) { $1 },
                    required: ["question"]),
                BrowserAgentTools.Tool(
                    name: AssistantCallTools.noteName,
                    description: "Tell the person in one short line what you are doing now. Only in work longer than about two minutes: when a new stage begins, at most every "
                        + "few minutes. It replaces your note before, asks nothing and returns at once.",
                    properties: ["text": ["type": "string", "description": "What you are doing, up to \(AssistantInbox.noteLimit) characters, in the person's language"]],
                    required: ["text"]),
            ], probeTool: AssistantCallTools.noteName)
    }

    // MARK: Running them

    /// A tool of a one-shot call; nil when `token` belongs to no running call, so the tool is another asker's.
    static func run(_ tool: String, _ args: [String: Any], call token: UUID?) async -> BrowserAgentTools.Reply? {
        guard let token, AssistantQuestions.shared.isOpen(token) else { return nil }
        if tool == AssistantCallTools.noteName {
            let noted = AssistantQuestions.shared.note(args["text"] as? String ?? "", call: token)
            return noted ? .init(text: "Noted.") : .error("The note is empty.")
        }
        return await reply { try await AssistantQuestions.shared.ask(draft(args), call: token) }
    }

    /// `markview_ask` of an assistant in a terminal, found by the processes above its MCP server.
    static func ask(_ args: [String: Any], ancestors: [Int32]) async -> BrowserAgentTools.Reply {
        let draft = draft(args)
        // A managed step's question has one way, whichever tool asks it.
        if let answer = await CockpitAgentRegistry.ask(ancestors: ancestors, question: CockpitSupervisor.Question(
            text: draft.text, options: draft.options, proposed: draft.recommendation ?? "")) { return .init(text: answer) }
        guard let session = TerminalBrowserBridge.session(forAncestors: ancestors) else {
            return .error("You do not run in a terminal of MarkView, so ask the person in your own conversation.")
        }
        let asker = AssistantAsker(id: session.askerID, kind: .terminal, name: session.title, project: AssistantQuestions.key(of: session.directory))
        return await reply { try await AssistantQuestions.shared.ask(draft, by: asker) }
    }

    private static func draft(_ args: [String: Any]) -> AssistantQuestionDraft {
        AssistantQuestionDraft(text: args["question"] as? String ?? "", options: args["options"] as? [String] ?? [],
                               recommendation: args["recommendation"] as? String, ownerOnly: args["owner_only"] as? Bool ?? false)
    }

    private static func reply(_ ask: () async throws -> AssistantAnswer?) async -> BrowserAgentTools.Reply {
        do {
            guard let answer = try await ask() else { return .error(AssistantAnswer.withdrawnText) }
            return .init(text: answer.replyText)
        } catch let problem as AssistantQuestionDraft.Problem {
            return .error(problem.replyText)
        } catch {
            return .error("This call has ended, so nobody can be asked.")
        }
    }
}
