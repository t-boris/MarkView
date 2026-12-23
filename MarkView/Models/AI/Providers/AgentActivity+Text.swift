import Foundation

/// The words shown for what a session log records: a phrase per tool call, shortened text and times.
extension AgentActivityParser {
    // MARK: Text

    /// The tools whose phrase does not depend on their input.
    private static let fixedPhrases: [String: String] = [
        "Grep": "Searching the project", "Glob": "Searching the project", "LS": "Searching the project",
        "search_codebase": "Searching the project", "list_files": "Searching the project",
        "grep": "Searching the project", "glob": "Searching the project",
        "WebFetch": "Searching the web", "WebSearch": "Searching the web",
        "TodoWrite": "Planning", "TaskCreate": "Planning", "TaskUpdate": "Planning",
        "ExitPlanMode": "Presenting a plan", "AskUserQuestion": "Asking you a question",
    ]

    /// A readable phrase for a tool call. The command line of a shell call is not used (it can
    /// carry tokens): only its own description, else the program's name.
    static func describe(tool: String, input: [String: Any]) -> String {
        fixedPhrases[tool] ?? shellPhrase(tool: tool, input: input) ?? filePhrase(tool: tool, input: input)
            ?? otherPhrase(tool: tool, input: input)
    }

    private static func shellPhrase(tool: String, input: [String: Any]) -> String? {
        let command: String?
        switch tool {
        case "Bash", "BashOutput":
            if let description = input["description"] as? String, !description.isEmpty { return clip(description, 60) }
            command = input["command"] as? String
        case "run_commands":
            command = (input["commands"] as? [String])?.first ?? input["command"] as? String
        default:
            return nil
        }
        return program(of: command).map { "Running \($0)" } ?? "Running a command"
    }

    private static func filePhrase(tool: String, input: [String: Any]) -> String? {
        switch tool {
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            return editing(fileName(in: input, keys: ["file_path", "notebook_path"]))
        case "edit_file", "write_file", "apply_patch", "editor", "replace_in_file", "write_to_file":
            return editing(fileName(in: input, keys: ["path", "file_path", "filePath"]))
        case "Read":
            return reading(fileName(in: input, keys: ["file_path"]))
        case "read_files":
            let path = ((input["files"] as? [[String: Any]])?.first?["path"] as? String) ?? (input["files"] as? [String])?.first
            return reading(path.map { clip(($0 as NSString).lastPathComponent, 40) })
        default:
            return nil
        }
    }

    private static func fileName(in input: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let path = input[key] as? String, !path.isEmpty { return clip((path as NSString).lastPathComponent, 40) }
        }
        return nil
    }

    private static func editing(_ name: String?) -> String { name.map { "Editing \($0)" } ?? "Editing files" }

    private static func reading(_ name: String?) -> String { name.map { "Reading \($0)" } ?? "Reading files" }

    /// Subagents, MCP tools and tools not known by name.
    private static func otherPhrase(tool: String, input: [String: Any]) -> String {
        if tool == "Task" || tool == "Agent" {
            if let description = input["description"] as? String, !description.isEmpty { return "Subagent: " + clip(description, 50) }
            return "Running a subagent"
        }
        if tool.hasPrefix("mcp__") { return "Using \(tool.split(separator: "_").last.map(String.init) ?? "a tool")" }
        return tool.isEmpty ? "Working" : "Using \(tool.replacingOccurrences(of: "_", with: " "))"
    }

    private static let subcommandPrograms: Set<String> = ["git", "npm", "pnpm", "yarn", "firebase", "vercel", "fly", "docker",
                                                          "cargo", "brew", "swift", "make", "xcodegen", "kubectl", "terraform"]

    /// The program of a shell command: its name only, after any `VAR=value` prefixes and `cd x &&`.
    static func program(of command: String?) -> String? {
        guard let text = command?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let segments = text.replacingOccurrences(of: "&&", with: ";").replacingOccurrences(of: "||", with: ";")
            .split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        for segment in segments {
            let words = segment.split(separator: " ").filter { !$0.contains("=") }
            guard let first = words.first, first != "cd", first != "export", first != "set" else { continue }
            let name = (String(first) as NSString).lastPathComponent
            guard name.range(of: "^[A-Za-z0-9_.+-]{1,32}$", options: .regularExpression) != nil else { return nil }
            // "git push", "gh pr merge": the subcommand says what is being done; arguments never shown.
            let depth = name == "gh" ? 2 : subcommandPrograms.contains(name) ? 1 : 0
            var parts = [name]
            for word in words.dropFirst().prefix(depth) {
                guard word.range(of: "^[a-z][a-z:-]{1,24}$", options: .regularExpression) != nil else { break }
                parts.append(String(word))
            }
            return parts.joined(separator: " ")
        }
        return nil
    }

    static func clip(_ text: String, _ length: Int) -> String {
        let one = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return one.count > length ? String(one.prefix(length - 1)) + "…" : one
    }

    /// An ISO 8601 time as the CLIs write it, with or without fractional seconds.
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}
