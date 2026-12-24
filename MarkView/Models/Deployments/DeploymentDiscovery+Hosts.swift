import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension DeploymentDiscovery {
    // MARK: ssh config

    static func parseSSHConfig(_ text: String) -> [SSHConfigHost] {
        var hosts: [SSHConfigHost] = []
        var current: [SSHConfigHost] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let (key, value) = sshDirective(rawLine.trimmingCharacters(in: .whitespaces)) else { continue }
            switch key {
            case "host":
                hosts += current
                current = sshAliases(value)
            case "match":
                hosts += current
                current = []
            default:
                for i in current.indices { current[i].apply(key, value) }
            }
        }
        return hosts + current
    }

    /// The lowercased keyword and its value; nil for a comment, an empty line or a line without a value.
    private static func sshDirective(_ line: String) -> (String, String)? {
        if line.hasPrefix("#") || line.isEmpty { return nil }
        let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return nil }
        return (parts[0].lowercased(), parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\" ")))
    }

    /// The names of a `Host` line that stand for one machine (no patterns, no negations).
    private static func sshAliases(_ value: String) -> [SSHConfigHost] {
        value.split(separator: " ").map(String.init)
            .filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
            .map { SSHConfigHost(alias: $0) }
    }

    // MARK: hosts

    /// `ssh user@host`, `scp … user@host:path`, `rsync … user@host:path` in docs and scripts.
    static func sshTargets(in text: String) -> [(user: String, host: String, snippet: String)] {
        var out: [(String, String, String)] = []
        let patterns = [#"\bssh\s+(?:-[A-Za-z]\s+\S+\s+|-[A-Za-z]+\s+)*(?:([A-Za-z0-9._-]+)@)?([A-Za-z0-9][A-Za-z0-9.-]*[A-Za-z0-9])\b"#,
                        #"\b(?:scp|rsync)\b[^\n]*?\s(?:([A-Za-z0-9._-]+)@)?([A-Za-z0-9][A-Za-z0-9.-]*[A-Za-z0-9]):"#]
        for pattern in patterns {
            for m in matches(pattern, in: text) {
                let user = m[1], host = m[2].lowercased()
                if isIgnoredTarget(user: user, host: host) || !looksLikeMachine(user: user, host: host) { continue }
                out.append((user, host, String(m[0].prefix(90))))
            }
        }
        return out
    }

    /// A code host, a placeholder of the docs or a word of a command.
    private static func isIgnoredTarget(user: String, host: String) -> Bool {
        codeHosts.contains(host) || placeholders.contains(host) || placeholders.contains(user.lowercased()) || notHosts.contains(host) || user.lowercased() == "git"
    }

    private static func looksLikeMachine(user: String, host: String) -> Bool {
        // A machine is a name with a letter or an IPv4 address; "109" is a number in a sentence.
        let isIPv4 = host.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil
        if !isIPv4 && host.rangeOfCharacter(from: .letters) == nil { return false }
        if host.hasPrefix("-") || !host.contains(".") && host.count < 3 { return false }
        // A bare word after "ssh" with no user and no dot is most often prose ("ssh into", "ssh keys").
        let isBareWord = user.isEmpty && !host.contains(".") && host.range(of: #"\d"#, options: .regularExpression) == nil && host.range(of: #"-"#, options: .regularExpression) == nil
        return !isBareWord
    }

    /// Hosts named in docs and scripts.
    static func mergeNamedHosts(docs: [(String, String)], config: [SSHConfigHost], into found: inout DeploymentSuggestionSet) {
        var named: [String: (user: String, evidence: [String])] = [:]
        for (path, text) in docs {
            for hit in sshTargets(in: text) {
                var entry = named[hit.host] ?? (hit.user, [])
                if entry.user.isEmpty { entry.user = hit.user }
                entry.evidence.append("`\(path)`: \(hit.snippet)")
                named[hit.host] = entry
            }
        }
        for (host, info) in named.sorted(by: { $0.key < $1.key }) {
            let alias = config.first { $0.alias == host || $0.hostName == host }
            var s = DeploymentSuggestion(id: DeploymentEnvironment.slug(host), name: label(host), kind: .ssh, host: host, user: info.user.isEmpty ? (alias?.user ?? "") : info.user)
            if let alias { s.port = alias.port; s.identityFile = alias.identityFile; s.evidence.append("`~/.ssh/config`: Host \(alias.alias)") }
            s.evidence += Array(info.evidence.prefix(3))
            s.confidence = alias != nil ? 85 : 65
            found.merge(s)
        }
    }

    /// Compose services are checks on a server; attach them to the only SSH suggestion, or list them alone.
    static func mergeComposeServices(_ compose: [(String, String)], into found: inout DeploymentSuggestionSet) {
        let services = compose.flatMap { composeServices($0.1) }
        guard !services.isEmpty else { return }
        let checks = services.prefix(24).map { DeploymentCheck(id: "container-\($0)", title: "Container \($0)", kind: .docker, target: $0) }
        let servers = found.serversWithHost
        if servers.count == 1, let server = servers.first {
            found.attach(Array(checks), evidence: "`\(compose[0].0)`: services \(services.joined(separator: ", "))", to: server)
        } else {
            found.merge(DeploymentSuggestion(id: "docker-host", name: "Docker Compose services", kind: .ssh, checks: Array(checks),
                                             evidence: ["`\(compose[0].0)`: \(services.count) services (\(services.prefix(6).joined(separator: ", "))\(services.count > 6 ? ", …" : ""))"],
                                             missing: ["Which server runs these containers? Add its host; the container checks come with it."], confidence: 40))
        }
    }

    /// ssh config hosts the project text mentions by name (not only in an ssh command).
    static func mergeMentionedHosts(config: [SSHConfigHost], docs: [(String, String)], into found: inout DeploymentSuggestionSet) {
        let corpus = docs.map { $0.1.lowercased() }.joined(separator: "\n")
        for host in config where !found.contains(DeploymentEnvironment.slug(host.hostName.isEmpty ? host.alias : host.hostName)) && !found.contains(DeploymentEnvironment.slug(host.alias)) {
            guard corpus.contains(host.alias.lowercased()) || (!host.hostName.isEmpty && corpus.contains(host.hostName.lowercased())) else { continue }
            found.merge(DeploymentSuggestion(id: DeploymentEnvironment.slug(host.alias), name: label(host.alias), kind: .ssh, host: host.hostName.isEmpty ? host.alias : host.hostName,
                                             user: host.user, port: host.port, identityFile: host.identityFile,
                                             evidence: ["`~/.ssh/config`: Host \(host.alias), named in the project's docs"], confidence: 70))
        }
    }

    // MARK: compose

    /// Service names of a compose file (the keys under `services:`).
    static func composeServices(_ text: String) -> [String] {
        var names: [String] = []
        var inServices = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(line)
            if s.hasPrefix("services:") { inServices = true; continue }
            guard inServices else { continue }
            if isTopLevelLine(s) { inServices = false }
            else if let name = serviceName(in: s) { names.append(name) }
        }
        return names
    }

    /// A line that starts a new top-level section.
    private static func isTopLevelLine(_ line: String) -> Bool {
        guard let first = line.first else { return false }
        return first != " " && first != "\t" && first != "#" && first != "\r"
    }

    /// The name on a line that opens a service: a key two spaces in.
    private static func serviceName(in line: String) -> String? {
        let indent = line.prefix(while: { $0 == " " }).count
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard indent == 2, trimmed.hasSuffix(":"), !trimmed.hasPrefix("#") else { return nil }
        return String(trimmed.dropLast())
    }
}

private extension SSHConfigHost {
    mutating func apply(_ key: String, _ value: String) {
        switch key {
        case "hostname": hostName = value
        case "user": user = value
        case "port": port = Int(value) ?? 22
        case "identityfile" where identityFile.isEmpty: identityFile = value
        default: break
        }
    }
}
