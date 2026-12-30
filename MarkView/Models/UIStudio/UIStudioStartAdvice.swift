import Foundation

/// What the output of a start that did not come up asks for (BUG-184): the assistant reads the output as a person
/// would, and answers with the commands to run first, another start command, "wait", or what only the person can give.
/// The session runs the commands by itself (the owner's decision), apart from the kinds `refusal(of:)` names.
enum StudioStartAdvice {
    /// How a start ended without an address.
    enum Ending: Equatable {
        /// The command ended with this exit code.
        case stopped(Int32)
        /// It printed something, then nothing for a while, and listens nowhere.
        case quiet
        /// It still runs after the whole wait and printed no address.
        case noAddress
        /// Installing the packages ended with this exit code.
        case install(Int32)
    }

    /// A start that did not come up: what ran, how it ended and what it printed last.
    struct Failure: Equatable {
        var command: String
        var ending: Ending
        var output: String
        /// What the assistant already said about it, when it was asked while the server still ran.
        var reading: Reading?
        /// The ports its processes listen on, when several do and nothing says which serves the pages.
        var listening: [Int] = []

        /// The sentence the person reads when nothing more can be done.
        var message: String {
            switch ending {
            case .stopped(let code): return "`\(command)` stopped (exit \(code))."
            case .quiet, .noAddress:
                guard listening.count > 1 else { return "`\(command)` runs but did not print an address." }
                return "`\(command)` runs and listens on ports \(listening.map(String.init).joined(separator: ", ")), and nothing says which "
                    + "of them serves the pages. Name it in \(WebAppPreview.configurationFile) (\(WebAppPreview.configurationExample))."
            case .install(let code): return "Could not install the application's dependencies: `\(command)` ended with exit \(code)."
            }
        }

        fileprivate var told: String {
            switch ending {
            case .stopped(let code): return "It ended with exit code \(code)."
            case .quiet: return "It still runs. It printed the output below, then nothing more for a while, and no local address is in it."
            case .noAddress:
                let ports = listening.isEmpty ? "" : " Its processes listen on ports \(listening.map(String.init).joined(separator: ", "))."
                return "It still runs after three minutes and printed no local address." + ports
            case .install(let code): return "It installs the packages of the application and ended with exit code \(code)."
            }
        }
    }

    /// What the assistant read in the output.
    enum Reading: Equatable {
        /// Run `commands` in order, then start the server, with `start` when it is not the command that was tried.
        case run(commands: [String], start: String?, reason: String)
        /// Nothing is wrong: the server is still starting.
        case wait(String)
        /// It needs what only the person can give.
        case person(String)
    }

    /// A step done for the output during this start, with how it went.
    struct Attempt: Equatable {
        var commands: [String]
        var start: String?
        var result: String
    }

    /// How many times the output of one start is read.
    static let maxReadings = 4
    /// How much of the output the assistant gets: its end, where the reason is.
    static let outputLimit = 8000

    static let system = """
    You read the output of a development server that MarkView's UI Studio started for a person and that did not come up. \
    Say what it needs, as a careful engineer would after reading the output and the project.

    Answer with one verdict:
    - "run": something must be done before the server can start, or the server must be started another way. Give the \
    commands to run first, in order, and the start command when it must change. Take them from the output itself or \
    from the project's own files (package scripts, README, Makefile, example settings files); never invent a command \
    the project does not define or a tool it does not use. A production start that needs a build first is better \
    replaced by the project's development script when it has one.
    - "wait": the output shows a server that is still starting and nothing is wrong.
    - "person": it needs what only the person can give or decide: a secret, a token or an account, signing in, \
    a paid or remote service, system software that is missing or has the wrong version, administrator rights, or \
    anything that deletes, resets or overwrites data or files.

    Rules for commands:
    - Each runs in the application's folder by /bin/sh, without a terminal, and must end by itself: no watcher, no \
    second server, no question to answer.
    - Never sudo, never a command that deletes, resets, force-overwrites, deploys, publishes or signs in. Copying an \
    example file is done so that an existing file is kept (cp -n).
    - Never open a .env file and never print or ask for a secret.
    - A step listed under "Already done" did not help: do not answer it again.
    - "reason" is one plain sentence for the person: what the output says and what is done about it.
    """

    static var schema: [String: Any] { [
        "type": "object",
        "properties": [
            "verdict": ["type": "string", "enum": ["run", "wait", "person"]],
            "reason": ["type": "string"],
            "commands": ["type": "array", "items": ["type": "string"]],
            "start": ["type": "string"],
        ],
        "required": ["verdict", "reason", "commands", "start"],
        "additionalProperties": false,
    ] }

    /// The question about one failed start. `testDatabase` says whether the server runs on UI Studio's own database.
    static func prompt(_ failure: Failure, appFolder: String, testDatabase: Bool, attempts: [Attempt]) -> String {
        var lines = [
            "The application's folder (relative to the project): \(appFolder.isEmpty ? "." : appFolder)",
            "The command: \(failure.command)",
            failure.told,
            testDatabase
                ? "The server and the commands run on a throwaway test database of UI Studio and on simulated outside services: "
                    + "a command that prepares that database (migrate, generate, seed) may run."
                : "The server and the commands would reach the project's own database and services: a command that writes to a "
                    + "database or to an outside service needs the person.",
        ]
        if !attempts.isEmpty {
            lines.append("")
            lines.append("Already done for this start:")
            for attempt in attempts {
                let did = (attempt.commands + (attempt.start.map { ["start with " + $0] } ?? [])).joined(separator: "; ")
                lines.append("- \(did): \(attempt.result)")
            }
        }
        lines.append("")
        lines.append("The output (its end):")
        lines.append("```")
        lines.append(String(failure.output.suffix(outputLimit)))
        lines.append("```")
        return lines.joined(separator: "\n")
    }

    /// The assistant's answer, or nil when it is not one of the three verdicts or names nothing to do.
    static func reading(from structured: Any?) -> Reading? {
        guard let answer = structured as? [String: Any], let verdict = answer["verdict"] as? String else { return nil }
        let reason = (answer["reason"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch verdict {
        case "wait": return .wait(reason)
        case "person": return reason.isEmpty ? nil : .person(reason)
        case "run":
            let commands = (answer["commands"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let start = (answer["start"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !commands.isEmpty || !start.isEmpty else { return nil }
            return .run(commands: commands, start: start.isEmpty ? nil : start, reason: reason)
        default: return nil
        }
    }

    /// Why MarkView does not run `command` by itself, whatever the assistant answered; nil for a command it runs.
    static func refusal(of command: String) -> String? {
        let text = command.lowercased()
        let kinds: [(pattern: String, why: String)] = [
            (#"(^|[\s;&|(])sudo\b"#, "it asks for administrator rights"),
            (#"(^|[\s;&|(])rm\s+(-\w+\s+)*-\w*r"#, "it deletes folders"),
            (#"\bgit\s+(reset|clean|push|restore|checkout\s+--|stash)\b"#, "it changes the repository"),
            (#"\|\s*(sudo\s+)?(sh|bash|zsh)\b"#, "it runs a script it downloads"),
            (#"\b(login|logout|signin|sign-in)\b"#, "it signs in to a service"),
            (#"(?<!migrate\s)\bdeploy\b|\bpublish\b"#, "it publishes"),
            (#"\b(drop|reset|wipe|purge|destroy|truncate)\b"#, "it deletes or resets data"),
        ]
        return kinds.first { text.range(of: $0.pattern, options: .regularExpression) != nil }?.why
    }
}
