import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension DeploymentDiscovery {
    private typealias ManagedProvider = (provider: String, title: String, host: String, port: Int, package: String)

    /// What the docs say about one managed provider.
    private struct ManagedMentions {
        var hosts: [String] = []
        /// The environment a host belongs to, where a line says it.
        var labels: [String: String] = [:]
        var projectIDs = Set<String>()
        var evidence: [String] = []
    }

    // MARK: managed services

    /// Cloud databases and caches: the hostnames they are reached at, which docs write down (the connection URL with its
    /// password is a secret: it is read only when the person connects the database), their port, and the CLI that shows their state.
    private static let managed: [ManagedProvider] = [
        ("neon", "Neon database", #"\bep-[a-z0-9-]+\.[a-z0-9.-]*neon\.tech\b"#, 5432, "@neondatabase/"),
        ("supabase", "Supabase database", #"\b(?:db\.[a-z0-9]+\.supabase\.co|[a-z0-9-]+\.pooler\.supabase\.com)\b"#, 5432, "@supabase/"),
        ("planetscale", "PlanetScale database", #"\b[a-z0-9.-]+\.psdb\.cloud\b"#, 3306, "@planetscale/"),
        ("turso", "Turso database", #"\b[a-z0-9.-]+\.turso\.io\b"#, 443, "@libsql/"),
        ("upstash", "Upstash Redis", #"\b[a-z0-9.-]+\.upstash\.io\b"#, 6379, "@upstash/"),
        ("aws-rds", "Amazon RDS database", #"\b[a-z0-9.-]+\.rds\.amazonaws\.com\b"#, 5432, ""),
        ("azure-postgres", "Azure PostgreSQL", #"\b[a-z0-9.-]+\.postgres\.database\.azure\.com\b"#, 5432, ""),
        ("aiven", "Aiven service", #"\b[a-z0-9.-]+\.aivencloud\.com\b"#, 0, ""),
        ("cockroach", "CockroachDB", #"\b[a-z0-9.-]+\.cockroachlabs\.cloud\b"#, 26257, ""),
        ("mongodb-atlas", "MongoDB Atlas", #"\b[a-z0-9.-]+\.mongodb\.net\b"#, 0, "")
    ]

    static func managedServices(docs: [(String, String)], packages: [(String, String)]) -> [DeploymentSuggestion] {
        managed.compactMap { managedService($0, docs: docs, packages: packages) }.sorted { $0.name < $1.name }
    }

    private static func managedService(_ entry: ManagedProvider, docs: [(String, String)], packages: [(String, String)]) -> DeploymentSuggestion? {
        guard let regex = try? NSRegularExpression(pattern: entry.host, options: [.caseInsensitive]) else { return nil }
        let mentions = managedMentions(entry.provider, regex: regex, docs: docs)
        let packageHit = packages.first { $0.1.contains("\"\(entry.package)") && !entry.package.isEmpty }
        if mentions.hosts.isEmpty && packageHit == nil { return nil }
        var s = DeploymentSuggestion(id: entry.provider, name: entry.title, kind: .cloud, provider: entry.provider, confidence: 80)
        s.evidence = mentions.evidence
        s.checks = reachabilityChecks(mentions, port: entry.port)
        if let packageHit {
            s.evidence.append("`\(packageHit.0)`: depends on \(entry.package)…")
            if mentions.hosts.isEmpty { s.confidence = 40; s.name = entry.title + " (library found)" }
        }
        s.cloudCommands = managedCommands(entry.provider, projectIDs: mentions.projectIDs.sorted())
        s.missing = managedMissing(entry.provider, mentions: mentions)
        return s
    }

    private static func managedMentions(_ provider: String, regex: NSRegularExpression, docs: [(String, String)]) -> ManagedMentions {
        var mentions = ManagedMentions()
        for (path, text) in docs {
            for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
                let line = String(rawLine)
                readHosts(in: line, path: path, regex: regex, into: &mentions)
                if provider == "neon" { mentions.projectIDs.formUnion(neonProjectIDs(in: line)) }
            }
        }
        return mentions
    }

    /// The project ids on a line that speaks of Neon.
    private static func neonProjectIDs(in line: String) -> [String] {
        guard line.lowercased().contains("neon") else { return [] }
        return matches(#"\b([a-z]{3,12}-[a-z]{3,12}-\d{6,10})\b"#, in: line).map { $0[1] }
    }

    private static func readHosts(in line: String, path: String, regex: NSRegularExpression, into mentions: inout ManagedMentions) {
        let range = NSRange(line.startIndex..., in: line)
        let found = regex.matches(in: line, range: range).compactMap { Range($0.range, in: line).map { String(line[$0]).lowercased() } }
        for host in found {
            // A host is often named on several lines; the one that says which environment it is labels it.
            let label = environmentLabel(in: line)
            if !mentions.hosts.contains(host) { mentions.hosts.append(host); mentions.evidence.append("`\(path)`: host \(host)") }
            if let label, mentions.labels[host] == nil { mentions.labels[host] = label }
        }
    }

    private static func environmentLabel(in line: String) -> String? {
        let words = ["production", "prod", "staging", "stage", "development", "dev", "preview"]
        let fullNames = ["prod": "production", "stage": "staging", "development": "dev"]
        let lower = line.lowercased()
        return words.first { lower.range(of: #"\b"# + $0 + #"\b"#, options: .regularExpression) != nil }.map { fullNames[$0] ?? $0 }
    }

    /// A port check per host; none for a provider whose port is not fixed.
    private static func reachabilityChecks(_ mentions: ManagedMentions, port: Int) -> [DeploymentCheck] {
        guard port > 0 else { return [] }
        return mentions.hosts.map { host in
            DeploymentCheck(id: "port-\(host)", title: "Reachable" + (mentions.labels[host].map { " (\($0))" } ?? "") + ": \(host)", kind: .port, target: "\(host):\(port)")
        }
    }

    private static func managedMissing(_ provider: String, mentions: ManagedMentions) -> [String] {
        let hostAdvice = mentions.hosts.isEmpty ? " No host is written in the docs: add one as a port check in Edit." : " The hosts above come from the docs; reachability is checked from this Mac."
        var missing = ["The connection URL (DATABASE_URL, with its password) is a secret: MarkView reads it only when you connect the database, from the .env file or the Keychain, and never shows or saves it." + hostAdvice]
        if provider == "neon" && mentions.projectIDs.isEmpty { missing.append("Neon project id not found in the docs: see the Neon console, or run `neonctl projects list`.") }
        return missing
    }

    private static func managedCommands(_ provider: String, projectIDs: [String]) -> [CloudCommand] {
        switch provider {
        case "neon":
            var commands = [CloudCommand(id: "projects", title: "Projects", command: "neonctl projects list")]
            for id in projectIDs.prefix(2) {
                commands.append(CloudCommand(id: "project-\(id)", title: "Project \(id): size and compute", command: "neonctl projects get \(id)"))
                commands.append(CloudCommand(id: "branches-\(id)", title: "Branches of \(id)", command: "neonctl branches list --project-id \(id)"))
                commands.append(CloudCommand(id: "operations-\(id)", title: "Recent operations of \(id)", command: "neonctl operations list --project-id \(id)"))
                commands.append(CloudCommand(id: "databases-\(id)", title: "Databases of \(id)", command: "neonctl databases list --project-id \(id)"))
            }
            return commands
        case "supabase": return [CloudCommand(id: "projects", title: "Projects", command: "supabase projects list")]
        case "planetscale": return [CloudCommand(id: "databases", title: "Databases", command: "pscale database list")]
        case "turso": return [CloudCommand(id: "databases", title: "Databases", command: "turso db list")]
        case "aws-rds": return [CloudCommand(id: "instances", title: "DB instances", command: "aws rds describe-db-instances")]
        default: return []
        }
    }

    /// "production runs on a Contabo box", "dev: Hetzner server": the vendor and the environment, without a host.
    static func vendorServers(docs: [(String, String)]) -> [DeploymentSuggestion] {
        var out: [String: DeploymentSuggestion] = [:]
        for (path, text) in docs where path.hasSuffix(".md") {
            for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
                for place in vendorPlaces(in: String(rawLine), path: path) where out[place.id] == nil && out.count < 6 {
                    out[place.id] = place
                }
            }
        }
        return out.values.sorted { $0.name < $1.name }
    }

    private static func vendorPlaces(in line: String, path: String) -> [DeploymentSuggestion] {
        let vendors = ["contabo": "Contabo", "hetzner": "Hetzner", "digitalocean": "DigitalOcean", "droplet": "DigitalOcean", "linode": "Linode", "vultr": "Vultr", "ovh": "OVH", "scaleway": "Scaleway", "lightsail": "AWS Lightsail", "ec2": "AWS EC2"]
        let environments: [(String, String)] = [("production", "Production"), ("prod", "Production"), ("staging", "Staging"), ("stage", "Staging"), ("development", "Dev"), ("dev", "Dev")]
        let lower = line.lowercased()
        guard line.count < 400, let vendor = vendors.first(where: { lower.range(of: #"\b"# + $0.key + #"\b"#, options: .regularExpression) != nil }) else { return [] }
        var seen = Set<String>()
        var places: [DeploymentSuggestion] = []
        for env in environments where lower.range(of: #"\b"# + env.0 + #"\b"#, options: .regularExpression) != nil && seen.insert(env.1).inserted {
            places.append(DeploymentSuggestion(id: DeploymentEnvironment.slug("\(env.1) \(vendor.value)"), name: "\(env.1) (\(vendor.value))", kind: .ssh,
                                               evidence: ["`\(path)`: \(line.trimmingCharacters(in: CharacterSet(charactersIn: "|- #>*`").union(.whitespaces)).prefix(110))"],
                                               missing: ["The docs name \(vendor.value) but no host: add the host (and user) of this server."], confidence: 45))
        }
        return places
    }
}
