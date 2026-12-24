import Foundation

/// The rules of the hosting and cloud CLIs.
extension CommandRules {
    static func vercel(_ call: ShellCall) -> CommandRisk {
        let looking: Set<String> = ["ls", "list", "inspect", "logs", "whoami", "projects", "domains", "teams", "status"]
        guard let verb = call.positional.first else { return call.ask("no subcommand") }
        if verb == "logs", call.hasFlag(["-f", "--follow"]) { return call.ask("following logs never ends") }
        if ["projects", "domains", "teams"].contains(verb), call.secondOperand.map({ !["ls", "list"].contains($0) }) ?? false {
            return call.ask("it can change the account")
        }
        return call.readOnly(if: looking.contains(verb), otherwise: "vercel \(verb) deploys or changes the project")
    }

    static func fly(_ call: ShellCall) -> CommandRisk {
        let looking: Set<String> = ["status", "logs", "apps", "releases", "regions", "version", "doctor", "checks", "scale", "ips", "machine", "machines", "info", "services"]
        guard let verb = call.positional.first, looking.contains(verb) else { return call.ask("fly \(call.positional.first ?? "") can deploy or change the app") }
        if verb == "logs", !call.hasFlag(["--no-tail"]) { return call.ask("fly logs follows; use --no-tail") }
        if ["scale", "machine", "machines", "apps", "ips", "services"].contains(verb), let sub = call.secondOperand,
           !["show", "list", "ls", "status"].contains(sub) {
            return call.ask("it changes the app")
        }
        if verb == "scale", call.positional.count == 1 { return call.ask("scale") }
        return .readOnly
    }

    /// firebase <topic>:<verb>: listing and reading only; deploy, use, login and the emulators change things.
    static func firebase(_ call: ShellCall) -> CommandRisk {
        let looking: Set<String> = ["projects:list", "apps:list", "hosting:sites:list", "hosting:channel:list", "functions:list",
                                    "functions:log", "firestore:indexes", "login:list", "--version"]
        guard let verb = call.positional.first, looking.contains(verb) else {
            return call.ask("firebase \(call.positional.first ?? "") can deploy or change the project")
        }
        if verb == "functions:log", call.hasFlag(["--follow", "-f"]) { return call.ask("following logs never ends") }
        return .readOnly
    }

    static func heroku(_ call: ShellCall) -> CommandRisk {
        let looking: Set<String> = ["ps", "releases", "apps", "status", "logs", "whoami", "info"]
        guard let verb = call.positional.first, looking.contains(verb) else { return call.ask("heroku \(call.positional.first ?? "") can change the app") }
        if verb == "logs", call.hasFlag(["-t", "--tail"]) { return call.ask("following logs never ends") }
        if verb == "ps", let sub = call.secondOperand, ["restart", "stop", "scale", "kill", "resize"].contains(sub) {
            return call.ask("it restarts or scales dynos")
        }
        return .readOnly
    }

    static func aws(_ call: ShellCall) -> CommandRisk {
        let positional = call.positional
        guard positional.count >= 2 else { return call.ask("no subcommand") }
        let service = positional[0], operation = positional[1]
        if call.args.contains("--with-decryption") || operation == "get-secret-value" { return call.ask("secrets") }
        if service == "logs", let risk = awsLogs(call, operation: operation) { return risk }
        if service == "sts", operation == "get-caller-identity" { return .readOnly }
        if service == "s3" { return call.readOnly(if: operation == "ls", otherwise: "s3 \(operation) changes buckets") }
        let looks = ["describe-", "list-", "get-"].contains(where: { operation.hasPrefix($0) })
        return call.readOnly(if: looks, otherwise: "\(operation) changes resources")
    }

    /// The `aws logs` operations with a rule of their own, or nil for the others.
    private static func awsLogs(_ call: ShellCall, operation: String) -> CommandRisk? {
        if operation == "tail", call.args.contains("--follow") { return call.ask("following logs never ends") }
        let looking = ["tail", "filter-log-events", "describe-log-groups", "describe-log-streams", "get-log-events"]
        return looking.contains(operation) ? .readOnly : nil
    }

    static func gcloud(_ call: ShellCall) -> CommandRisk {
        let positional = call.positional
        let last = positional.last ?? ""
        if call.hasFlag(["--follow"]) { return call.ask("following logs never ends") }
        if positional.contains(where: { ["secrets", "kms", "auth"].contains($0) }) && !positional.contains("list") { return call.ask("secrets or credentials") }
        // `tail` is not listed: it never ends.
        return call.readOnly(if: ["list", "describe", "read", "get-iam-policy", "get-value"].contains(last), otherwise: "gcloud \(last) can change resources")
    }

    static func azure(_ call: ShellCall) -> CommandRisk {
        let last = call.positional.last ?? ""
        return call.readOnly(if: ["list", "show", "list-all", "show-all"].contains(last), otherwise: "az \(last) can change resources")
    }

    static func doctl(_ call: ShellCall) -> CommandRisk {
        let last = call.positional.last ?? ""
        return call.readOnly(if: ["list", "get", "ls"].contains(last), otherwise: "doctl \(last) can change resources")
    }
}
