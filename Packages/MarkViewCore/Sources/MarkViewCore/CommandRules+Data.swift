import Foundation

/// The rules of database clients and hosted databases.
extension CommandRules {
    static func redis(_ call: ShellCall) -> CommandRisk {
        let verb = call.positional.first?.lowercased() ?? ""
        return call.readOnly(if: ["ping", "info", "dbsize", "--latency", "time"].contains(verb), otherwise: "it can change data")
    }

    static func mysqladmin(_ call: ShellCall) -> CommandRisk {
        let looking = ["ping", "status", "version", "processlist", "extended-status", "variables"]
        let changing = ["shutdown", "kill", "drop", "create", "flush-hosts", "flush-logs", "flush-privileges", "reload", "refresh", "password"]
        let looks = call.positional.contains(where: { looking.contains($0) }) && !call.positional.contains(where: { changing.contains($0) })
        return call.readOnly(if: looks, otherwise: "it can change the server")
    }

    /// neonctl <noun> <verb>: listing and getting only; connection strings carry the password.
    static func neon(_ call: ShellCall) -> CommandRisk {
        let noun = call.positional.first ?? "", verb = call.secondOperand ?? ""
        if noun == "me" { return .readOnly }
        if noun == "connection-string" { return call.ask("a connection string holds the password") }
        let looks = ["list", "get"].contains(verb) && !["auth", "set-context"].contains(noun)
        return call.readOnly(if: looks, otherwise: "neonctl \(noun) \(verb) can change the project")
    }

    static func supabase(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: call.positional.prefix(2) == ["projects", "list"],
                      otherwise: "supabase \(call.positional.joined(separator: " ")) can change the project")
    }

    static func pscale(_ call: ShellCall) -> CommandRisk {
        let verb = call.secondOperand ?? ""
        let looks = ["list", "show"].contains(verb) && !["password", "service-token", "auth"].contains(call.positional.first ?? "")
        return call.readOnly(if: looks, otherwise: "pscale \(call.positional.joined(separator: " ")) can change the database")
    }

    static func turso(_ call: ShellCall) -> CommandRisk {
        let looks = call.positional.first == "db" && ["list", "show"].contains(call.secondOperand ?? "")
        return call.readOnly(if: looks, otherwise: "turso \(call.positional.joined(separator: " ")) can change the database")
    }
}
