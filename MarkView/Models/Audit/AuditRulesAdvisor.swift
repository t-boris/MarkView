import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The two things the assistant does with a project's audit rules: it checks the rules written in words against the
/// code, and it reviews the rules themselves. It only reads; the person decides what changes.
enum AuditRulesAdvisor {
    struct Checked: Decodable, Sendable {
        struct Violation: Decodable, Sendable { let rule: String; let path: String; let line: Int; let note: String }
        let violations: [Violation]
    }

    struct Advice: Decodable, Sendable {
        struct Suggestion: Decodable, Sendable {
            let kind: String
            let title: String
            let why: String
            let action: String
            let rule: String
            let statement: String
            let warning: Int
            let high: Int
        }
        let answer: String
        let suggestions: [Suggestion]
    }

    @MainActor static func check(_ rules: [AuditCustomRule], session: AuditSemanticPass.Session) async throws -> Checked {
        let listed = rules.enumerated().map { number, rule in
            "R\(number + 1): \(rule.statement)" + (rule.paths.isEmpty ? "" : " (only in: \(rule.paths.joined(separator: ", ")))")
        }.joined(separator: "\n")
        let violation: [String: Any] = [
            "type": "object", "additionalProperties": false, "required": ["rule", "path", "line", "note"],
            "properties": ["rule": ["type": "string"], "path": ["type": "string"], "line": ["type": "integer"], "note": ["type": "string"]],
        ]
        return try await ask("""
            These are rules the owner of this project wrote. Read the code and report every place that breaks one of them.

            \(listed)

            For each place give the rule's number (R1, R2…), the file path relative to the project folder, the 1-based line \
            and one sentence on what is wrong there. Do not look at the docs folder. Report only what you read in the code; \
            return an empty list when nothing breaks a rule.
            """, schema: ["type": "object", "additionalProperties": false, "required": ["violations"],
                          "properties": ["violations": ["type": "array", "items": violation]]],
            name: "Audit: check own rules", session: session)
    }

    @MainActor static func review(rules: String, project: String, question: String,
                                  session: AuditSemanticPass.Session) async throws -> Advice {
        let suggestion: [String: Any] = [
            "type": "object", "additionalProperties": false,
            "required": ["kind", "title", "why", "action", "rule", "statement", "warning", "high"],
            "properties": [
                "kind": ["type": "string", "enum": AuditRuleSuggestion.Kind.allCases.map(\.rawValue)],
                "title": ["type": "string"], "why": ["type": "string"],
                "action": ["type": "string", "enum": AuditRuleSuggestion.Action.allCases.map(\.rawValue)],
                "rule": ["type": "string"], "statement": ["type": "string"],
                "warning": ["type": "integer"], "high": ["type": "integer"],
            ],
        ]
        let asked = question.isEmpty ? "Review the rules: what is missing for this project, what contradicts what, what only makes noise."
            : "The owner asks: \(question)"
        return try await ask("""
            These are the audit rules of this project.

            \(rules)

            What the project is:

            \(project)

            \(asked)

            Read the code where you need to. `answer` is your reply to the owner in a few plain sentences. `suggestions` are \
            at most 8 concrete changes, the most useful first, each with why it matters here: `addWords` (statement = the new \
            rule in words), `addPattern` (statement = an ICU regular expression matched against one line of code), `turnOff` \
            or `turnOn` (rule = the rule's id), `setLimit` (rule, warning, high), `rewrite` (rule = an owner's rule id, \
            statement = the new text), or `none` when there is nothing to change. Unused fields are "" or 0.
            """, schema: ["type": "object", "additionalProperties": false, "required": ["answer", "suggestions"],
                          "properties": ["answer": ["type": "string"], "suggestions": ["type": "array", "items": suggestion]]],
            name: "Audit: review the rules", session: session)
    }

    @MainActor private static func ask<Answer: Decodable & Sendable>(_ prompt: String, schema: [String: Any], name: String,
                                                                     session: AuditSemanticPass.Session) async throws -> Answer {
        let request = CLICompletion.Request(
            project: session.root, prompt: prompt,
            systemPrompt: "You help the owner of a software project keep its audit rules. You only read: you never change, "
                + "create or delete a file.\n" + ArchitectureStore.graphLanguageLine,
            jsonSchema: schema, readableFolder: session.root).with {
                $0.timeout = 900
                $0.assistantOverride = session.assistant
                $0.label = name
            }
        let operation = AIOperation<CLICompletion.Request, Answer>(name: name, buildRequest: { $0 },
                                                                   onResult: { $0.record(in: session.database) })
        return try await operation.execute(request).output
    }
}
