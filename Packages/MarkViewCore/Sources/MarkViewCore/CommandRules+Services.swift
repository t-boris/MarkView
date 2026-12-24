import Foundation

/// The rules of service managers, containers and clusters.
extension CommandRules {
    static func systemctl(_ call: ShellCall) -> CommandRisk {
        let looking: Set<String> = ["status", "is-active", "is-enabled", "is-failed", "list-units", "list-unit-files", "list-timers", "list-sockets", "list-dependencies", "show", "cat", "--failed"]
        guard let verb = (call.positional.first ?? call.flags.first(where: { $0 == "--failed" })) else { return call.ask("no subcommand") }
        return call.readOnly(if: looking.contains(verb), otherwise: "systemctl \(verb) changes a service")
    }

    static func service(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: call.positional.count >= 2 && call.positional[1] == "status", otherwise: "it can change a service")
    }

    /// `docker` and `podman`.
    static func container(_ call: ShellCall) -> CommandRisk {
        guard let verb = call.positional.first else { return call.ask("no subcommand") }
        if verb == "compose" { return compose(call, positional: Array(call.positional.dropFirst())) }
        let looking: Set<String> = ["ps", "images", "logs", "inspect", "top", "version", "info", "stats", "port", "history", "diff", "events", "network", "volume", "container", "image", "system"]
        guard looking.contains(verb) else { return call.ask("\(verb) changes a container") }
        if let why = endlessContainerReason(verb, flags: call.flags) { return call.ask(why) }
        if ["network", "volume", "container", "image", "system"].contains(verb) { return containerObject(call, noun: verb) }
        return .readOnly
    }

    /// Why a looking verb would still never return, or nil when it ends.
    private static func endlessContainerReason(_ verb: String, flags: [String]) -> String? {
        switch verb {
        case "logs" where follows(flags): return "following logs never ends"
        case "stats" where !flags.contains("--no-stream"): return "docker stats never ends; use --no-stream"
        case "events": return "docker events never ends"
        default: return nil
        }
    }

    /// `docker <noun> <verb>`.
    private static func containerObject(_ call: ShellCall, noun: String) -> CommandRisk {
        let verb = call.secondOperand ?? ""
        let endless = verb == "stats" && !call.flags.contains("--no-stream")
        let looks = ["ls", "list", "inspect", "ps", "df", "info", "logs", "top", "stats", "history"].contains(verb) && !endless
        return call.readOnly(if: looks, otherwise: "\(noun) \(verb) changes things")
    }

    /// `docker-compose`, and `docker compose` with the words after `compose`.
    static func compose(_ call: ShellCall, positional: [String]) -> CommandRisk {
        func ask(_ why: String) -> CommandRisk { .needsConfirmation("\(call.name) compose: \(why)") }
        guard let verb = positional.first(where: { !$0.hasPrefix("-") }) else { return ask("no subcommand") }
        if ["ps", "ls", "config", "images", "top", "version", "port"].contains(verb) { return .readOnly }
        if verb == "logs" { return follows(call.flags) ? ask("following logs never ends") : .readOnly }
        return ask("\(verb) changes services")
    }

    private static func follows(_ flags: [String]) -> Bool { flags.contains(where: { $0 == "-f" || $0 == "--follow" }) }

    static func kubectl(_ call: ShellCall) -> CommandRisk {
        let looking: Set<String> = ["get", "describe", "logs", "top", "version", "cluster-info", "api-resources", "explain", "events"]
        guard let verb = call.positional.first else { return call.ask("no subcommand") }
        if verb == "config" {
            let looks = ["get-contexts", "current-context", "view"].contains(call.secondOperand ?? "")
            return call.readOnly(if: looks, otherwise: "it can change the kubeconfig")
        }
        if verb == "logs", call.hasFlag(["-f", "--follow"]) { return call.ask("following logs never ends") }
        if verb == "get", call.args.contains(where: { $0.hasPrefix("secret") }) { return call.ask("secrets") }
        return call.readOnly(if: looking.contains(verb), otherwise: "kubectl \(verb) changes the cluster")
    }

    static func pm2(_ call: ShellCall) -> CommandRisk {
        let verb = call.positional.first ?? ""
        if ["list", "ls", "status", "jlist", "prettylist", "describe", "show", "ping", "report"].contains(verb) { return .readOnly }
        if verb == "logs", call.hasFlag(["--nostream"]) { return .readOnly }
        return call.ask("it can restart or follow processes")
    }

    static func supervisorctl(_ call: ShellCall) -> CommandRisk {
        call.readOnly(if: call.positional.first == "status", otherwise: "it can change processes")
    }

    /// `nginx`, `apachectl` and `httpd`: only the configuration test and the version.
    static func webServer(_ call: ShellCall) -> CommandRisk {
        let looks = call.hasFlag(["-t", "-T", "-v", "-V", "configtest"]) || call.positional.first == "configtest"
        return call.readOnly(if: looks, otherwise: "it can reload or stop the server")
    }
}
