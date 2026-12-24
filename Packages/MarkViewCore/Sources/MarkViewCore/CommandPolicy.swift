import Foundation

/// How risky a shell command is, decided before anything runs on a server or in a cloud CLI
/// (Deployments). Foundation only; checked by the core package tests.
///
/// - `readOnly`: on the short list of commands that only look (uptime, df, docker ps, journalctl…).
///   These run without asking.
/// - `needsConfirmation`: anything else. It is shown to the person, with the host, and runs only after
///   they approve that very command.
/// - `blocked`: never runs, approved or not (shutdown, rm -rf /, mkfs, a download piped into a shell).
public enum CommandRisk: Equatable, Sendable {
    case readOnly
    case needsConfirmation(String)
    case blocked(String)

    public var isReadOnly: Bool { if case .readOnly = self { return true } else { return false } }
    public var isBlocked: Bool { if case .blocked = self { return true } else { return false } }
}

/// Decides the risk of a command line: the refusals first, then each command of its pipeline against the read-only list.
public enum CommandPolicy {
    /// The risk of `raw` as a whole; it is read-only only when every command of the pipeline is.
    public static func classify(_ raw: String) -> CommandRisk {
        let command = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return .blocked("The command is empty.") }
        if let reason = blockedReason(command) { return .blocked(reason) }
        if command.contains("\n") || command.contains("\0") { return .needsConfirmation("A multi-line command is not on the read-only list.") }
        let parts: [[String]]
        do {
            parts = try CommandSplitter.pipeline(of: command)
        } catch {
            return .needsConfirmation(String(describing: error))
        }
        for part in parts {
            if case .needsConfirmation(let why) = classifySegment(part) { return .needsConfirmation(why) }
        }
        return .readOnly
    }

    // MARK: Never

    private static let blockedPatterns: [(String, String)] = [
        (#"\brm\s+(-[a-zA-Z]*\s+)*-[a-zA-Z]*[rR][a-zA-Z]*\s+(-[a-zA-Z]+\s+)*(/|/\*|~|~/|\$HOME|\*)(\s|$)"#, "Deleting everything under / or the home folder."),
        (#"\bmkfs(\.\w+)?\b"#, "Formatting a disk."),
        (#"\bdd\b[^|;]*\bof=/dev/"#, "Writing straight to a device."),
        (#">\s*/dev/(sd|nvme|vd|disk)"#, "Writing straight to a device."),
        (#":\(\)\s*\{\s*:\s*\|\s*:\s*&\s*\}\s*;\s*:"#, "A fork bomb."),
        (#"(^|[;&|]\s*|\s)(shutdown|reboot|halt|poweroff)(\s|$)"#, "Shutting the machine down."),
        (#"\binit\s+[06]\b"#, "Shutting the machine down."),
        (#"\bsystemctl\s+(poweroff|reboot|halt|kexec)\b"#, "Shutting the machine down."),
        (#"\bchmod\s+(-[a-zA-Z]+\s+)*[0-7]*777\s+/(\s|$)"#, "Opening up the whole file system."),
        (#"\bchown\s+(-[a-zA-Z]+\s+)*\S+\s+/(\s|$)"#, "Changing the owner of the whole file system."),
        (#"\b(curl|wget)\b[^|;]*\|\s*(sudo\s+)?(ba|z|da)?sh\b"#, "Running a download as a script."),
        (#"\bdrop\s+(database|table)\b"#, "Dropping a database or table."),
        (#"\btruncate\s+table\b"#, "Emptying a table.")
    ]

    static func blockedReason(_ command: String) -> String? {
        for (pattern, reason) in blockedPatterns {
            if command.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil { return reason + " MarkView never runs this." }
        }
        return nil
    }

    // MARK: One command

    /// Commands that only look, whatever their arguments.
    private static let looking: Set<String> = [
        "uptime", "hostname", "whoami", "id", "date", "uname", "df", "du", "free", "vmstat", "iostat", "mpstat", "ps", "pgrep",
        "ls", "cat", "head", "wc", "sort", "uniq", "grep", "egrep", "fgrep", "cut", "tr", "nl", "stat", "file", "lsof", "ss", "netstat",
        "nproc", "lscpu", "lsblk", "lsmod", "lspci", "lsusb", "w", "who", "last", "lastlog", "uptime", "arch", "sw_vers", "sysctl",
        "vm_stat", "getconf", "readlink", "realpath", "basename", "dirname", "which", "type", "echo", "printf", "true", "pwd",
        "nslookup", "dig", "host", "getent", "free", "dmidecode", "ulimit", "tac", "rev", "column", "less", "more", "md5sum", "sha256sum", "shasum"
    ]

    /// The risk of one command of a pipeline, given as its words.
    private static func classifySegment(_ segment: [String]) -> CommandRisk {
        var words = segment
        // Environment assignments (FOO=bar cmd) are a way to change behaviour: ask.
        if let first = words.first, first.contains("="), !first.hasPrefix("-") { return .needsConfirmation("An environment assignment is not on the read-only list.") }
        // `sudo -n <command>`: the same command, with rights.
        if words.first == "sudo" {
            words = Array(words.dropFirst().drop { $0 == "-n" || $0 == "--non-interactive" })
            if words.first?.hasPrefix("-") == true { return .needsConfirmation("sudo with options is not on the read-only list.") }
            if words.isEmpty { return .needsConfirmation("sudo alone.") }
        }
        guard let program = words.first else { return .needsConfirmation("An empty command.") }
        let call = ShellCall(name: (program as NSString).lastPathComponent, args: Array(words.dropFirst()))
        if looking.contains(call.name) { return lookingRisk(call) }
        return CommandRules.byName[call.name]?(call) ?? call.ask("not on the read-only list")
    }

    /// A command of the `looking` list, apart from the few uses of it that are not just looking.
    private static func lookingRisk(_ call: ShellCall) -> CommandRisk {
        if call.name == "sysctl", call.flags.contains("-w") || call.args.contains(where: { $0.contains("=") }) { return call.ask("setting a kernel value") }
        if call.name == "less" || call.name == "more" { return call.ask("a pager waits for input") }
        return .readOnly
    }
}
