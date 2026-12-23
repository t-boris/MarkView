import Foundation

/// The Markdown bodies of the files the project tools write.
extension ProjectAgentTools {
    // MARK: - Writing the files

    static func decisionBody(context: String, alternatives: [String], decision: String, reason: String, consequences: String) -> String {
        """
        ## Context

        \(context)

        ## Alternatives

        \(alternatives.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))

        ## Decision

        \(decision)

        ## Reason

        \(reason)

        ## Consequences

        \(consequences)
        """
    }

    static func questionBody(question: String, why: String, options: [(label: String, text: String)], recommended: String) -> String {
        var body = "## Question\n\n\(question)\n\n## Why it matters\n\n\(why)\n"
        if !options.isEmpty {
            body += "\n## Options\n\n" + options.map { "- **\($0.label)**: \($0.text)" }.joined(separator: "\n") + "\n"
        }
        if !recommended.isEmpty { body += "\n## Recommended\n\n\(recommended)\n" }
        return body
    }

    /// What a new bug report says under its title.
    struct BugDescription {
        var summary: String
        var steps: [String]
        var expected: String
        var actual: String
        var environment: String
    }

    static func bugBody(title: String, description: BugDescription) -> String {
        var sections: [(String, String)] = [
            ("Summary", description.summary),
            ("Steps to reproduce", description.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")),
            ("Expected", description.expected), ("Actual", description.actual),
            ("Environment", description.environment.isEmpty ? "Unknown" : description.environment),
        ]
        sections.removeAll { $0.1.isEmpty }
        return "# \(title)\n\n" + sections.map { "## \($0.0)\n\n\($0.1)" }.joined(separator: "\n\n")
    }
}
