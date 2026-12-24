import Foundation

/// One command of a pipeline as the rules see it: the program's name and what it was given.
struct ShellCall {
    let name: String
    let args: [String]

    /// The arguments that are not options: subcommands and operands.
    var positional: [String] { args.filter { !$0.hasPrefix("-") } }
    var flags: [String] { args.filter { $0.hasPrefix("-") } }
    /// The second operand, the verb of tools that are called `<tool> <noun> <verb>`.
    var secondOperand: String? { positional.dropFirst().first }

    /// Confirmation is needed, for the reason given.
    func ask(_ why: String) -> CommandRisk { .needsConfirmation("\(name): \(why)") }

    /// Read-only when `looksOnly` holds, else to be confirmed for the reason given.
    func readOnly(if looksOnly: Bool, otherwise why: String) -> CommandRisk { looksOnly ? .readOnly : ask(why) }

    /// Whether one of the options is given, alone or as `name=value`.
    func hasFlag(_ names: [String]) -> Bool { flags.contains { flag in names.contains { flag == $0 || flag.hasPrefix($0 + "=") } } }
}

/// The programs that may only look, depending on their arguments: one rule per program name. A program with no rule here
/// (and not on `CommandPolicy`'s always-looking list) is confirmed.
enum CommandRules {
    typealias Rule = @Sendable (ShellCall) -> CommandRisk

    static let byName: [String: Rule] = [
        "tail": { tail($0) },
        "top": { top($0) },
        "find": { find($0) },
        "ifconfig": { ifconfig($0) },
        "ip": { ip($0) },
        "mount": { mount($0) },
        "dmesg": { dmesg($0) },
        "ping": { ping($0) },
        "crontab": { crontab($0) },
        "journalctl": { journalctl($0) },
        "curl": { curl($0) },
        "log": { macLog($0) },
        "git": { git($0) },
        "openssl": { openssl($0) },
        "sed": { $0.ask("sed can write files") },
        "awk": { $0.ask("awk can run commands") },
        "gawk": { $0.ask("awk can run commands") },
        "systemctl": { systemctl($0) },
        "service": { service($0) },
        "docker": { container($0) },
        "podman": { container($0) },
        "docker-compose": { compose($0, positional: $0.positional) },
        "kubectl": { kubectl($0) },
        "pm2": { pm2($0) },
        "supervisorctl": { supervisorctl($0) },
        "nginx": { webServer($0) },
        "apachectl": { webServer($0) },
        "httpd": { webServer($0) },
        "pg_isready": { _ in .readOnly },
        "redis-cli": { redis($0) },
        "mysqladmin": { mysqladmin($0) },
        "pscale": { pscale($0) },
        "turso": { turso($0) },
        "supabase": { supabase($0) },
        "neonctl": { neon($0) },
        "neon": { neon($0) },
        "vercel": { vercel($0) },
        "fly": { fly($0) },
        "flyctl": { fly($0) },
        "firebase": { firebase($0) },
        "heroku": { heroku($0) },
        "aws": { aws($0) },
        "gcloud": { gcloud($0) },
        "az": { azure($0) },
        "doctl": { doctl($0) }
    ]
}
