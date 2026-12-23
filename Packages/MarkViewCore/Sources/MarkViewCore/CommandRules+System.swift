import Foundation

/// The rules of the programs of the machine itself and of the repository.
extension CommandRules {
    static func tail(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: !call.hasFlag(["-f", "-F", "--follow"]), otherwise: "following a file never ends")
    }

    static func top(_ call: ShellCall) -> CommandRisk {
        let batch = call.flags.contains(where: { $0.contains("b") }) && call.flags.contains(where: { $0.contains("n") })
        return call.readOnly(if: batch, otherwise: "top is interactive; use top -bn1")
    }

    static func find(_ call: ShellCall) -> CommandRisk {
        let changing = ["-exec", "-execdir", "-delete", "-ok", "-fprint", "-fprintf", "-fls"]
        return call.readOnly(if: !call.args.contains(where: { changing.contains($0) }), otherwise: "it can change files")
    }

    static func ifconfig(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: call.positional.isEmpty, otherwise: "it can change interfaces")
    }

    static func ip(_ call: ShellCall) -> CommandRisk {
        let verbs = ["addr", "address", "a", "route", "r", "link", "l", "neigh", "-s", "-br", "-4", "-6"]
        let changing = ["add", "del", "delete", "set", "flush", "replace", "change"]
        let looks = !call.args.contains(where: { changing.contains($0) }) && (call.positional.first.map { verbs.contains($0) } ?? false)
        return call.readOnly(if: looks, otherwise: "it can change the network")
    }

    static func mount(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: call.positional.isEmpty && !call.hasFlag(["-a"]), otherwise: "mounting changes the system")
    }

    static func dmesg(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: !call.hasFlag(["-c", "-C", "--clear", "-w", "--follow"]), otherwise: "it clears or follows the log")
    }

    static func ping(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: call.hasFlag(["-c"]), otherwise: "ping without -c never ends")
    }

    static func crontab(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: call.flags == ["-l"], otherwise: "it can change the schedule")
    }

    static func journalctl(_ call: ShellCall) -> CommandRisk {
        let changing = ["-f", "--follow", "--vacuum-size", "--vacuum-time", "--vacuum-files", "--rotate", "--flush", "--sync", "--relinquish-var", "--setup-keys"]
        return call.readOnly(if: !call.hasFlag(changing), otherwise: "it follows or changes the journal")
    }

    static func curl(_ call: ShellCall) -> CommandRisk {
        let bad = ["-X", "--request", "-d", "--data", "--data-raw", "--data-binary", "--data-urlencode", "-F", "--form", "-T", "--upload-file", "-o", "--output", "-O", "--remote-name", "-K", "--config", "-u", "--user"]
        for flag in call.flags where bad.contains(where: { flag == $0 || flag.hasPrefix($0 + "=") }) {
            if isExplicitGet(flag, in: call.args) { continue }
            return call.ask("it can send data or write a file")
        }
        return .readOnly
    }

    /// `-X GET` / `--request GET` only names the default method.
    private static func isExplicitGet(_ flag: String, in args: [String]) -> Bool {
        guard flag == "-X" || flag == "--request", let at = args.firstIndex(of: flag), at + 1 < args.count else { return false }
        return args[at + 1].uppercased() == "GET"
    }

    /// The `log` command of macOS.
    static func macLog(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: call.positional.first == "show", otherwise: "log stream never ends; use log show --last 15m")
    }

    static func git(_ call: ShellCall) -> CommandRisk {
        let looking: Set<String> = ["status", "log", "diff", "show", "branch", "rev-parse", "describe", "remote", "tag", "ls-files", "blame", "shortlog", "rev-list"]
        let changing = ["-d", "-D", "-m", "-M", "-f", "add", "remove", "rm", "set-url", "rename", "prune"]
        guard let verb = call.positional.first, looking.contains(verb) else { return call.ask("it can change the repository") }
        if ["branch", "tag", "remote"].contains(verb), call.args.contains(where: { changing.contains($0) }) { return call.ask("it can change the repository") }
        return .readOnly
    }

    static func openssl(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: call.positional.first == "x509" && call.hasFlag(["-noout"]), otherwise: "it is not a certificate check")
    }
}
