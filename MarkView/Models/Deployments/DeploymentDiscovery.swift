import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A place the project seems to run, found in its files (workflows, config of a platform, docs, scripts) and in
/// `~/.ssh/config`. The person looks at each one and keeps the ones that are real. Foundation only, checked in
/// `tools/tests/deployment-discovery-tests.sh`.
struct DeploymentSuggestion: Identifiable, Equatable {
    var id: String
    var name: String
    var kind: DeploymentEnvironment.Kind
    var host = ""
    var user = ""
    var port = 22
    var identityFile = ""
    var provider = ""
    var cloudCommands: [CloudCommand] = []
    var checks: [DeploymentCheck] = []
    var logSources: [LogSource] = []
    /// Why it is suggested: file and what it says.
    var evidence: [String] = []
    /// What is still missing ("the host is a secret named PROD_HOST: ask your team or the settings of the repository").
    var missing: [String] = []
    /// 0…100: how sure the scan is that this is a real place the project runs.
    var confidence = 50

    func makeEnvironment(existing: Set<String>) -> DeploymentEnvironment {
        var env = DeploymentEnvironment(id: DeploymentEnvironment.slug(name, existing: existing), name: name, kind: kind)
        env.host = host; env.user = user; env.port = port; env.identityFile = identityFile; env.provider = provider
        env.cloudCommands = cloudCommands; env.checks = checks; env.logSources = logSources; env.evidence = evidence
        env.notes = missing.joined(separator: "\n")
        return env
    }
}

struct SSHConfigHost: Equatable {
    var alias: String
    var hostName = ""
    var user = ""
    var port = 22
    var identityFile = ""
}

/// The places found so far, one per id: what two sources say about the same place is put together.
struct DeploymentSuggestionSet {
    private(set) var byID: [String: DeploymentSuggestion] = [:]

    /// Surest first, then by name.
    var ranked: [DeploymentSuggestion] {
        byID.values.sorted { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.name < $1.name }
    }

    /// Servers reached over SSH whose host is known.
    var serversWithHost: [DeploymentSuggestion] { byID.values.filter { $0.kind == .ssh && !$0.host.isEmpty } }

    func contains(_ id: String) -> Bool { byID[id] != nil }

    mutating func merge(_ suggestion: DeploymentSuggestion) {
        if var old = byID[suggestion.id] {
            old.absorb(suggestion)
            byID[suggestion.id] = old
        } else {
            byID[suggestion.id] = suggestion
        }
    }

    mutating func merge(_ suggestions: [DeploymentSuggestion]) {
        for suggestion in suggestions { merge(suggestion) }
    }

    /// Adds checks to a place already in the set, without the ones it has.
    mutating func attach(_ checks: [DeploymentCheck], evidence: String, to server: DeploymentSuggestion) {
        var server = server
        for check in checks where !server.checks.contains(where: { $0.id == check.id }) { server.checks.append(check) }
        server.evidence.append(evidence)
        byID[server.id] = server
    }

    /// A workflow that deploys with the Firebase CLI says the same as firebase.json: put its evidence on each project.
    mutating func foldGenericFirebase() {
        guard let generic = byID["firebase"] else { return }
        let projects = byID.keys.filter { $0.hasPrefix("firebase-") }
        guard !projects.isEmpty else {
            byID["firebase"]?.missing.append("The Firebase project id is not in the files (.firebaserc): add it with `firebase use --add`, or put `--project <id>` in the commands in Edit.")
            return
        }
        for key in projects {
            guard var project = byID[key] else { continue }
            project.evidence += generic.evidence.filter { !project.evidence.contains($0) }
            byID[key] = project
        }
        byID["firebase"] = nil
    }
}

private extension DeploymentSuggestion {
    mutating func absorb(_ other: DeploymentSuggestion) {
        evidence += other.evidence.filter { !evidence.contains($0) }
        missing += other.missing.filter { !missing.contains($0) }
        checks += other.checks.filter { c in !checks.contains { $0.id == c.id } }
        cloudCommands += other.cloudCommands.filter { c in !cloudCommands.contains { $0.id == c.id } }
        if host.isEmpty { host = other.host }
        if user.isEmpty { user = other.user }
        confidence = max(confidence, other.confidence)
    }
}

enum DeploymentDiscovery {
    static let maximumFileBytes = 300_000
    static let ignoredDirectories: Set<String> = [".git", "node_modules", ".build", "build", "dist", "DerivedData", ProjectPaths.localFolderName, "vendor", "Pods", ".venv", "venv", "target"]
    /// Hosts that appear in docs as the place code lives, not as a server to look at.
    static let codeHosts: Set<String> = ["github.com", "gitlab.com", "bitbucket.org", "ssh.dev.azure.com", "git.sr.ht"]
    /// Words that follow "ssh" in prose and commands but are not machines.
    static let notHosts: Set<String> = ["github", "gitlab", "bitbucket", "apt-get", "apt", "install", "keygen", "add", "agent", "config", "copy-id", "keyscan", "key", "keys", "into", "to", "as", "in", "with", "tunnel", "access", "connection", "server", "login", "user", "root"]
    static let placeholders: Set<String> = ["host", "hostname", "server", "example.com", "your-server", "your-host", "your.server.com", "my-server", "yourserver", "domain.com", "localhost", "127.0.0.1", "0.0.0.0", "user", "ip", "address", "x.x.x.x", "1.2.3.4"]
    // MARK: scan

    static func scan(root: URL, sshConfig: String? = nil) -> [DeploymentSuggestion] {
        var found = DeploymentSuggestionSet()
        let texts = readProject(root, into: &found)
        found.foldGenericFirebase()

        let hasVenv = FileManager.default.fileExists(atPath: root.appendingPathComponent(".venv/bin").path)
        if let local = localRun(docs: texts.docs, packages: texts.packages, pyprojects: texts.pyprojects, hasVenv: hasVenv) { found.merge(local) }

        // Managed services (a database in the cloud) and the hosting vendors the docs name.
        found.merge(managedServices(docs: texts.docs + texts.compose, packages: texts.packages))
        for vendor in vendorServers(docs: texts.docs)
        where !found.serversWithHost.contains(where: { vendor.name.lowercased().hasPrefix($0.name.lowercased()) }) {
            found.merge(vendor)
        }

        let config = sshConfig.map(parseSSHConfig) ?? []
        mergeNamedHosts(docs: texts.docs, config: config, into: &found)
        mergeComposeServices(texts.compose, into: &found)
        mergeMentionedHosts(config: config, docs: texts.docs, into: &found)
        return found.ranked
    }

    // MARK: files

    /// Reads the files of the project: a platform's config goes straight into `found`, the rest is kept as text.
    private static func readProject(_ root: URL, into found: inout DeploymentSuggestionSet) -> ProjectTexts {
        let files = projectFiles(root)
        // The enumerator may hand back /private/var/… for /var/…: compare resolved paths.
        let base = root.resolvingSymlinksInPath().path + "/"
        var texts = ProjectTexts()
        for url in files {
            let resolved = url.resolvingSymlinksInPath().path
            let path = resolved.hasPrefix(base) ? String(resolved.dropFirst(base.count)) : url.lastPathComponent
            guard let text = read(url) else { continue }
            let file = ProjectFile(url: url, path: path, name: url.lastPathComponent.lowercased(), text: text)
            if let suggestions = configSuggestions(for: file) { found.merge(suggestions) } else { texts.addSource(file) }
            texts.addDocument(file)
        }
        return texts
    }

    private static func projectFiles(_ root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return [] }
        var urls: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values?.isDirectory == true {
                if ignoredDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            if (values?.fileSize ?? 0) <= maximumFileBytes { urls.append(url) }
            if urls.count > 4000 { break }
        }
        // skipsHiddenFiles hides .github; look there directly.
        for directory in [".github", ".vercel"] { urls += smallFiles(inside: root.appendingPathComponent(directory)) }
        return urls
    }

    private static func smallFiles(inside directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) else { return [] }
        var urls: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values?.isDirectory != true, (values?.fileSize ?? 0) <= maximumFileBytes { urls.append(url) }
        }
        return urls
    }

    static func read(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func label(_ host: String) -> String {
        let first = host.split(separator: ".").first.map(String.init) ?? host
        return first.isEmpty ? host : first.prefix(1).uppercased() + first.dropFirst()
    }

    static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map { match in
            (0..<match.numberOfRanges).map { i in Range(match.range(at: i), in: text).map { String(text[$0]) } ?? "" }
        }
    }
}
