import Foundation

/// Discovery of a web app's service URLs and secrets (REQ-007).
extension StudioConnections {
    /// A variable's value and where it was found.
    private typealias FoundValue = (value: String, file: String)

    /// The variables the env files, their examples and the READMEs name. The app folder's files win.
    private struct EnvironmentFiles {
        var values: [String: FoundValue] = [:]
        var examples: [String: FoundValue] = [:]
        var documented: [String: FoundValue] = [:]
    }

    /// Where a URL variable points, or why it is left as it is.
    private enum URLRedirection {
        case redirect(origin: String, basePath: String, foundIn: String)
        case leave(String)
    }

    /// Dotenv assignments inside README setup blocks are examples, not shell commands to execute.
    private static func documentedEnvironment(_ text: String) -> [(name: String, value: String)] {
        var fence: String?
        var assignments: [String] = []
        let languages: Set<String> = ["sh", "shell", "bash", "zsh", "env", "dotenv"]
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let current = fence {
                if trimmed == current { fence = nil }
                else { assignments.append(line) }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = String(trimmed.prefix(3))
                if languages.contains(String(trimmed.dropFirst(3)).lowercased()) { fence = marker }
            }
        }
        return parseEnvFile(assignments.joined(separator: "\n"))
    }

    // MARK: Discovery

    static func discover(root: URL, appFolder: URL, appOrigin: String?, saved: [StudioServerConnection] = []) -> StudioConnectionDiscovery {
        let root = root.standardizedFileURL, appFolder = appFolder.standardizedFileURL
        var discovery = StudioConnectionDiscovery()

        // Env files decide values; examples only name variables and suggest addresses.
        let files = environmentFiles(from: appFolder, upTo: root)

        // Sources: names the app reads, and the defaults the code gives URL variables.
        let scan = scanSources(in: [appFolder] + workspacePackages(of: appFolder, root: root), root: root)
        var names = Set(files.values.keys).union(files.examples.keys).union(scan.referenced)
        names.formUnion(scan.literalURLVariables)
        discovery.disclosures = scan.disclosures
        discovery.databases = StudioDatabase.connections(in: files.values.map { (name: $0.key, value: $0.value.value) })
        let databaseVariables = Set(discovery.databases.flatMap(\.variables))

        for name in names.sorted() {
            if scan.referenced.contains(name) { noteDevelopmentValue(of: name, in: files, into: &discovery) }
            if isSecretVariable(name) {
                noteSecret(name, real: files.values[name]?.value, into: &discovery)
                continue
            }
            guard isURLVariable(name), !databaseVariables.contains(name) else { continue }
            switch redirection(of: name, given: files.values[name] ?? files.examples[name], fallback: scan.defaults[name], appOrigin: appOrigin) {
            case .leave(let reason):
                discovery.notRedirected.append(.init(variable: name, reason: reason))
            case .redirect(let origin, let basePath, let foundIn):
                let mode = saved.first { $0.variable == name }?.mode ?? .simulated
                discovery.connections.append(StudioServerConnection(variable: name, origin: origin, basePath: basePath, mode: mode, foundIn: foundIn))
            }
        }
        return discovery
    }

    private static func environmentFiles(from appFolder: URL, upTo root: URL) -> EnvironmentFiles {
        var files = EnvironmentFiles()
        for folder in folders(from: appFolder, upTo: root) {
            for name in envFiles {
                let file = folder.appendingPathComponent(name)
                add(read(file), from: relative(file, root), to: &files.values)
            }
            for name in exampleFiles {
                let file = folder.appendingPathComponent(name)
                add(read(file), from: relative(file, root), to: &files.examples)
            }
            let readme = folder.appendingPathComponent("README.md")
            if let size = (try? readme.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= maxFileSize,
               let text = try? String(contentsOf: readme, encoding: .utf8) {
                add(documentedEnvironment(text), from: relative(readme, root), to: &files.documented)
            }
        }
        return files
    }

    /// Takes the assignments of `file` whose names are not yet known.
    private static func add(_ assignments: [(name: String, value: String)], from file: String, to known: inout [String: FoundValue]) {
        for (name, value) in assignments where known[name] == nil { known[name] = (value, file) }
    }

    private static func noteDevelopmentValue(of name: String, in files: EnvironmentFiles, into discovery: inout StudioConnectionDiscovery) {
        guard let setting = files.values[name] ?? files.examples[name] ?? files.documented[name],
              isDevelopmentValue(setting.value, for: name) else { return }
        discovery.developmentValues[name] = setting.value
        discovery.disclosures.append("\(name)=\(setting.value) from \(setting.file) selects the application's local/test behavior.")
    }

    private static func noteSecret(_ name: String, real: String?, into discovery: inout StudioConnectionDiscovery) {
        discovery.testValues[name] = testValue(for: name, real: real)
        if let real, real.count >= 8 { discovery.secretHashes[hash(real)] = name }
    }

    private static func redirection(of name: String, given: FoundValue?, fallback: FoundValue?, appOrigin: String?) -> URLRedirection {
        if isSelfVariable(name) { return .leave("It is the application's own address.") }
        if let given, !given.value.isEmpty, split(given.value) == nil {
            let scheme = given.value.split(separator: ":").first.map(String.init) ?? "unknown"
            return .leave("Its \(scheme): address is not HTTP; only HTTP services are simulated.")
        }
        // Setting a variable the app runs without would switch on an optional integration.
        guard let found = address(in: given) ?? address(in: fallback) else {
            return .leave("It has no address in the env files or the code; the app runs without it.")
        }
        if let appOrigin, sameServer(found.origin, appOrigin) { return .leave("It points at the application itself.") }
        return .redirect(origin: found.origin, basePath: found.basePath, foundIn: found.file)
    }

    private static func address(in found: FoundValue?) -> (origin: String, basePath: String, file: String)? {
        guard let found, let parts = split(found.value) else { return nil }
        return (parts.origin, parts.basePath, found.file)
    }

    // MARK: Helpers

    private static func folders(from appFolder: URL, upTo root: URL) -> [URL] {
        var result: [URL] = []
        var folder = appFolder
        while folder.path.hasPrefix(root.path) {
            result.append(folder)
            if folder.path == root.path { break }
            folder = folder.deletingLastPathComponent().standardizedFileURL
        }
        return result
    }

    private static func sameServer(_ origin: String, _ appOrigin: String) -> Bool {
        guard let a = URLComponents(string: origin), let b = URLComponents(string: appOrigin) else { return false }
        let loopback: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]"]
        func port(_ c: URLComponents) -> Int { c.port ?? (c.scheme == "https" ? 443 : 80) }
        let hosts = a.host == b.host || (loopback.contains(a.host ?? "") && loopback.contains(b.host ?? ""))
        return hosts && port(a) == port(b)
    }
}
