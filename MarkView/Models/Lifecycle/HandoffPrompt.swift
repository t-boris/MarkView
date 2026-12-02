import Foundation

// What "Implement with AI" and "Fix with AI" paste into the assistant's terminal (BUG-011). The
// agent is told which records already hold the owner's answers, that they are binding, and to
// write every new answer back, so no later run has to ask again. Foundation only, so
// tools/tests/handoff-prompt-tests.sh compiles it on its own.

enum HandoffPrompt {
    /// Where a feature keeps its answers.
    static let featureRecords = "Recorded answers are binding: answered questions (questions/, their answer), "
        + "accepted decisions (decisions/), resolved findings (findings/, their Resolution) and discussion.md. "
        + "Apply them and do not ask them again. Ask only about what the specification leaves open or where it "
        + "contradicts itself or the code, and name the records you checked. Write every new answer from me back "
        + "into the specification (the question's answer or a new decision) before you finish."

    /// Where a bug report keeps its answers.
    static let bugRecords = "The report's ## Agreed, the answered questions in its front matter (questions, their answer) and its "
        + "## Clarifications are binding: use them and do not ask them again. Ask only about what the report leaves open, "
        + "and add every new answer from me to its ## Clarifications before you finish."

    /// Establish a goal using the command or task model of the receiving assistant.
    static func feature(_ path: String, tool: CLITool, done: DefinitionOfDone? = nil) -> String {
        var objective = "Implement what \(path) specifies. Read the whole folder first. Verify the implementation against the specification. \(featureRecords)"
        if let text = done?.goalText(), !text.isEmpty { objective += " " + text }
        return tool.provider.goalPrompt(objective, closing: "Continue until the implementation is verified.")
    }

    /// A goal of the person's own words (`markview_agent_send` with goal), in the receiving assistant's form.
    static func goal(_ text: String, tool: CLITool) -> String {
        tool.provider.goalPrompt(text, closing: "Continue until it is done and verified.")
    }

    /// Fix with AI for one bug report. An assistant that takes bug fixes as a goal (`AssistantProvider.fixesBugsAsGoal`) gets it
    /// in its goal form; `tool` is nil for a terminal that runs no assistant.
    static func bug(_ path: String, tool: CLITool?) -> String {
        if let provider = tool?.provider, provider.fixesBugsAsGoal {
            return provider.goalPrompt("fix the bug described in \(path): reproduce it first, find the root cause, fix it and verify the fix. \(bugRecords)",
                                       closing: "Continue until the bug is fixed and verified.")
        }
        return "Fix the bug described in \(path). Read it first, reproduce the problem, find the root cause, fix it and verify the fix. \(bugRecords)"
    }
}
