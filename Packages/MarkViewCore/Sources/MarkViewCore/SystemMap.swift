import Foundation

/// The applications of a repository, what they run against and how they reach each other. The assistant reads the code and
/// reports each program and each thing it does at its boundary with the line that does it; the links between applications
/// are derived here from those reports.
public struct SystemMap: Codable, Equatable, Sendable {
    /// The line of code or configuration a statement rests on.
    public struct Citation: Codable, Equatable, Hashable, Sendable {
        public var path: String
        public var line: Int
        public var quote: String
        public init(path: String, line: Int, quote: String) { (self.path, self.line, self.quote) = (path, line, quote) }
    }

    /// A program that is built or run on its own.
    public struct Application: Codable, Equatable, Sendable {
        public var name: String
        public var kind: String
        public var tech: String
        public var summary: String
        /// The folders its build declaration compiles.
        public var folders: [String]
        public var declarations: [String]
        public var evidence: Citation?
    }

    public struct Library: Codable, Equatable, Sendable {
        public var name: String
        public var folders: [String]
        public var declarations: [String]
    }

    /// What the applications need at run time that is not code of the repository.
    public struct Service: Codable, Equatable, Sendable {
        public var name: String
        public var kind: String
        public var summary: String
        public var declarations: [String]
        public var evidence: Citation?
        /// What it is, when its name is its own: "PostgreSQL" for a store listed as "Auth database".
        public var product: String?
        /// The managed product or platform that provides it in real use, when a line of the repository says so.
        public var host: String?
        public var hostEvidence: Citation?

        /// The product a rule about products goes by.
        var productKey: String { SystemMap.key(product ?? name) }
    }

    /// One thing an application does at its boundary.
    public struct End: Codable, Equatable, Hashable, Sendable {
        public var action: String
        public var medium: String
        /// Subject, route, table or bucket; `*` stands for one token, `>` for everything below.
        public var address: String
        /// The application or service at the other end, when the code says which.
        public var target: String
        public var evidence: Citation?
    }

    public struct Excluded: Codable, Equatable, Sendable {
        public var declaration: String
        public var reason: String
    }

    /// An application reaching another application or a service.
    public struct Link: Codable, Equatable, Sendable {
        public var from: String
        public var to: String
        /// calls | starts | events | commands | data | uses
        public var kind: String
        public var medium: String
        public var addresses: [String]
        public var evidence: [Citation]
    }

    public var applications: [Application] = []
    public var libraries: [Library] = []
    public var services: [Service] = []
    public var excluded: [Excluded] = []
    /// What every application does at its boundary, by application name.
    public var ends: [String: [End]] = [:]
    public var links: [Link] = []
    /// Declarations the answer neither placed nor excluded.
    public var unaccounted: [String] = []
    /// Statements dropped because the cited line is not in the cited file.
    public var unproven = 0

    public init() {}

    public var serviceNames: Set<String> { Set(services.map(\.name)) }
    public var applicationNames: Set<String> { Set(applications.map(\.name)) }

    /// The application or library that holds a file: the one whose folder is the longest prefix of its path.
    public func owner(of path: String) -> String? {
        var best: (name: String, length: Int)?
        // Two programs may be built from one folder (`cmd/a` and `cmd/b`): the folder of a program's own source
        // declaration is its alone.
        let holders = applications.map { app in
            (app.name, app.folders + app.declarations.filter { $0.hasSuffix(".go") || $0.hasSuffix("main.rs") }
                .map { ($0 as NSString).deletingLastPathComponent })
        } + libraries.map { ($0.name, $0.folders) }
        for (name, folders) in holders {
            for folder in folders {
                let folder = Self.folder(folder)
                guard folder.isEmpty || path == folder || path.hasPrefix(folder + "/") else { continue }
                if folder.count > best?.length ?? -1 { best = (name, folder.count) }
            }
        }
        return best?.name
    }

    static func folder(_ value: String) -> String {
        var folder = value.trimmingCharacters(in: .whitespaces)
        while folder.hasPrefix("./") { folder.removeFirst(2) }
        while folder.hasSuffix("/") { folder.removeLast() }
        return folder == "." ? "" : folder
    }

    // MARK: - Links

    /// The links that the applications' reports prove: a call or a start names its target; a message or a table ties the
    /// one that sends or writes it to the one that receives or reads it.
    public mutating func link() {
        struct Key: Hashable { let from: String; let to: String; let kind: String; let medium: String }
        var found: [Key: (addresses: Set<String>, evidence: [Citation])] = [:]
        let applications = applicationNames, services = serviceNames
        // A platform or a gateway only carries a request: the application that serves the route is what is called.
        let carriers = Set(self.services.filter { $0.kind == "platform" || $0.kind == "gateway" }.map(\.name))
        func add(_ from: String, _ to: String, _ kind: String, _ medium: String, _ address: String, _ evidence: [Citation?]) {
            guard from != to else { return }
            // A request over a broker is a command, however the report worded it.
            let key = Key(from: from, to: to, kind: medium == "messaging" && kind == "calls" ? "commands" : kind, medium: medium)
            var value = found[key] ?? ([], [])
            if !address.isEmpty { value.addresses.insert(address) }
            for citation in evidence.compactMap({ $0 }) where value.evidence.count < 6 && !value.evidence.contains(citation) {
                value.evidence.append(citation)
            }
            found[key] = value
        }

        let all = ends.keys.sorted().flatMap { name in
            (ends[name] ?? []).flatMap { end in Self.addresses(end.address).map { address in
                (app: name, end: End(action: end.action, medium: end.medium, address: address, target: end.target,
                                     evidence: end.evidence))
            } }
        }
        let served = all.filter { $0.end.action == "serves" && $0.end.medium == "http" && !$0.end.address.isEmpty }
        /// The one other application that serves the requested route.
        func server(of end: End, for app: String) -> String? {
            guard end.action == "calls", end.medium == "http", !end.address.isEmpty else { return nil }
            let servers = Set(served.filter { $0.app != app && Self.route(end.address, under: $0.end.address) }.map(\.app))
            return servers.count == 1 ? servers.first : nil
        }
        for (app, end) in all {
            if carriers.contains(end.target), let server = server(of: end, for: app) {
                add(app, server, "calls", "http", end.address, [end.evidence])
            } else if services.contains(end.target) {
                add(app, end.target, "uses", end.medium, end.address, [end.evidence])
            } else if applications.contains(end.target) {
                switch end.action {
                case "spawns": add(app, end.target, "starts", end.medium, end.address, [end.evidence])
                case "calls", "sends_command", "uses": add(app, end.target, "calls", end.medium, end.address, [end.evidence])
                case "publishes": add(app, end.target, "events", end.medium, end.address, [end.evidence])
                default: break
                }
            } else if let server = server(of: end, for: app) {
                // A route without a named host belongs to the one application that serves it.
                add(app, server, "calls", "http", end.address, [end.evidence])
            }
        }

        // Whatever is sent reaches whoever listens: one side may call it a command and the other a subscription.
        let senders = ["publishes", "sends_command"], receivers = ["subscribes", "handles_command"]
        let listening = all.filter { receivers.contains($0.end.action) && !$0.end.address.isEmpty }
        for (app, end) in all where senders.contains(end.action) && !end.address.isEmpty {
            for receiver in listening where receiver.app != app && Self.matches(end.address, receiver.end.address) {
                let command = end.action == "sends_command" || receiver.end.action == "handles_command"
                add(app, receiver.app, command ? "commands" : "events", end.medium, end.address,
                    [end.evidence, receiver.end.evidence])
            }
        }
        // A relay publishes under a subject it takes from the data, so no address names what it sends. What is listened
        // for and nobody publishes by name comes through the one relay the repository has.
        let relays = Set(all.filter { senders.contains($0.end.action) && ["*", ">", ""].contains($0.end.address)
            && $0.end.medium == "messaging" }.map(\.app))
        if relays.count == 1, let relay = relays.first {
            let named = all.filter { senders.contains($0.end.action) && !$0.end.address.isEmpty }.map(\.end.address)
            for receiver in listening where receiver.app != relay && receiver.end.action == "subscribes"
                && receiver.end.medium == "messaging" && !named.contains(where: { Self.matches($0, receiver.end.address) }) {
                add(relay, receiver.app, "events", receiver.end.medium, receiver.end.address, [receiver.end.evidence])
            }
        }
        let reading = all.filter { $0.end.action == "reads" && !$0.end.address.isEmpty }
        for (app, end) in all where end.action == "writes" && !end.address.isEmpty {
            for reader in reading where reader.app != app && Self.shares(end, reader.end) {
                add(app, reader.app, "data", end.medium, end.address, [end.evidence, reader.end.evidence])
            }
        }

        links = found.keys.sorted { ($0.from, $0.to, $0.kind, $0.medium) < ($1.from, $1.to, $1.kind, $1.medium) }.map { key in
            Link(from: key.from, to: key.to, kind: key.kind, medium: key.medium,
                 addresses: (found[key]?.addresses ?? []).sorted(), evidence: found[key]?.evidence ?? [])
        }
    }

    /// The single addresses in what a report wrote: it may list several or add a remark. Only a single word can be
    /// matched with another report's address.
    static func addresses(_ text: String) -> [String] {
        let plain = text.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
        let routes = plain.components(separatedBy: CharacterSet(charactersIn: ",;")).map { $0.trimmingCharacters(in: .whitespaces) }
            .flatMap { $0.components(separatedBy: " / ") }
        let single = routes.compactMap { part -> String? in
            let words = part.split(separator: " ").map(String.init)
            if words.count == 1 { return words[0] }
            // `GET /trace` or `EVENTS: evt.a`: the one word that is a subject or a route. A sentence has none or several.
            let named = words.filter { $0.contains("/") || $0.dropLast().contains(".") }
            return named.count == 1 && words.count <= 3 ? named[0] : nil
        }
        return single.isEmpty ? [""] : single
    }

    /// Whether two subject patterns can name the same message. The first token must be spelled out on both sides, so a
    /// bare wildcard matches nothing.
    /// Whether what one end writes is what the other reads. A read of a whole database takes in every table written to
    /// it, and two object paths meet when one is inside the other.
    static func shares(_ written: End, _ read: End) -> Bool {
        let sameStore = !written.target.isEmpty && key(written.target) == key(read.target)
        return addresses(written.address).contains { first in
            addresses(read.address).contains { second in
                switch written.medium {
                case "database":
                    func table(_ name: String) -> String { name.hasPrefix("public.") ? String(name.dropFirst(7)) : name }
                    return (sameStore && table(second) == "*") || matches(table(first), table(second))
                case "sdk":
                    func path(_ name: String) -> [Substring] {
                        Array(name.split(separator: "/").prefix { $0 != "*" && $0 != ">" })
                    }
                    let a = path(first), b = path(second)
                    return sameStore && !a.isEmpty && !b.isEmpty && zip(a, b).allSatisfy { $0 == $1 }
                default:
                    return matches(first, second)
                }
            }
        }
    }

    static func matches(_ first: String, _ second: String) -> Bool {
        let a = tokens(first), b = tokens(second)
        guard let head = a.first, let other = b.first, head == other, head != "*", head != ">" else { return false }
        var index = 0
        while index < a.count, index < b.count {
            if a[index] == ">" || b[index] == ">" { return true }
            guard a[index] == "*" || b[index] == "*" || a[index] == b[index] else { return false }
            index += 1
        }
        return a.count == b.count
    }

    private static func tokens(_ address: String) -> [String] {
        address.split(separator: ".").map { $0.hasPrefix("{") || $0.hasPrefix("%") || $0.hasPrefix("<") ? "*" : String($0) }
    }

    /// Whether a requested route falls under a served one.
    static func route(_ requested: String, under served: String) -> Bool {
        func parts(_ value: String) -> [String] {
            let path = value.split(separator: " ").last.map(String.init) ?? value
            return path.split(separator: "?")[0].split(separator: "/").map(String.init)
        }
        guard requested.contains("/"), served.contains("/") else { return false }
        let a = parts(requested), b = parts(served).filter { $0 != ">" }
        guard !b.isEmpty, a.count >= b.count else { return false }
        return zip(a, b).allSatisfy { left, right in
            left == right || [left, right].contains { $0 == "*" || $0.hasPrefix(":") || $0.hasPrefix("{") || $0.hasPrefix("[") }
        }
    }
}

// MARK: - Proof

/// Checks that a cited line is in the cited file.
public struct SystemCitationCheck {
    private let text: (String) -> String?
    private var files: [String: [String]?] = [:]

    public init(text: @escaping (String) -> String?) { self.text = text }

    /// The citation at the line that carries its quote: where it was cited, or elsewhere in the same file.
    public mutating func proven(_ citation: SystemMap.Citation?) -> SystemMap.Citation? {
        guard var citation else { return nil }
        let quote = Self.plain(citation.quote.split(separator: "\n").first.map(String.init) ?? "")
        let path = SystemMap.folder(citation.path)
        guard quote.count >= 3, !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
        if files[path] == nil { files[path] = .some(text(path)?.components(separatedBy: "\n").map(Self.plain)) }
        guard case .some(.some(let lines)) = files[path] else { return nil }
        let cited = citation.line - 1
        let found = [0, -1, 1, -2, 2, -3, 3].map { cited + $0 }.first { lines.indices.contains($0) && lines[$0].contains(quote) }
            ?? lines.firstIndex { $0.contains(quote) }
        guard let found else { return nil }
        (citation.path, citation.line) = (path, found + 1)
        return citation
    }

    private static func plain(_ line: String) -> String {
        line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension SystemMap.Service {
    /// Keeps the provider only when the cited line is in its file and names it. A store is not provided by itself, by
    /// its own product or by an application of the repository.
    mutating func proveProvider(check: inout SystemCitationCheck, applications: Set<String>) {
        // Only a store has a name of its own beside its product: any other service is named by its product.
        product = product.flatMap {
            SystemMap.storeMedia[kind] == nil || SystemMap.key($0).isEmpty || SystemMap.key($0) == SystemMap.key(name) ? nil : $0
        }
        let named = host.map(SystemMap.key) ?? ""
        let cited = check.proven(hostEvidence)
        let own = [SystemMap.key(name), productKey] + applications.map(SystemMap.key)
        // The line as its letters and digits: a name written `neon-url` or `NEON_URL` is in it. A comment may be out
        // of date, so it proves nothing.
        let names = cited.map { line in
            let text = line.quote.trimmingCharacters(in: .whitespaces)
            return !["# ", "//", "/*", "* ", "<!--"].contains(where: text.hasPrefix)
                && text.lowercased().filter { $0.isLetter || $0.isNumber }.contains(named)
        }
        if named.isEmpty || own.contains(named) || names != true {
            (host, hostEvidence) = (nil, nil)
        } else {
            hostEvidence = cited
        }
    }
}

extension SystemMap {
    /// What two spellings of one name share: no remark in parentheses, no "API" or "CLI" after it (nor "JetStream",
    /// which is a part of NATS), no separators.
    static func key(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+(api|cli|jetstream)\s*$"#, with: "", options: .regularExpression)
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Parts of the operating system and of the build: a program that runs them uses no service.
    private static let utilities: Set<String> = [
        "sh", "bash", "zsh", "env", "ps", "sudo", "kill", "pkill", "lsof", "open", "unzip", "zip", "tar", "curl",
        "node", "npm", "npx", "pnpm", "yarn", "python", "python3", "ruby", "java", "make", "go", "cargo", "swift",
        "caffeinate", "pkgutil", "osascript", "launchctl", "ditto", "codesign", "xcrun", "plutil", "defaults",
        "hdiutil", "spctl", "rspack", "webpack", "vite", "esbuild", "electron", "electronbuilder",
    ]

    /// The first label of an address on a hosting platform that names its hosts after the deployed program.
    private static func hostedName(_ address: String) -> String? {
        guard let start = address.range(of: "://") else { return nil }
        let host = address[start.upperBound...].prefix { !"/:?# ".contains($0) }.lowercased()
        let platforms = [".run.app", ".vercel.app", ".fly.dev", ".onrender.com", ".up.railway.app", ".herokuapp.com",
                         ".workers.dev", ".azurewebsites.net"]
        guard platforms.contains(where: host.hasSuffix) else { return nil }
        return host.split(separator: ".").first.map(String.init)
    }

    /// What a store is, when a report only calls it something outside.
    private static let stores = ["sqlite": "database", "postgresql": "database", "mysql": "database",
                                 "mongodb": "database", "redis": "cache"]

    /// Spells every target as the listed application or service it names, so one program is never drawn twice. An
    /// application is also known by the remark in its name and by the folder that holds it.
    private mutating func nameTargets() {
        // A hosting platform puts the application's name into its address: nodna-journal-10048.europe.run.app.
        let longest = applications.map(\.name).sorted { $0.count > $1.count }
        for app in ends.keys {
            for index in (ends[app] ?? []).indices where ["calls", "sends_command"].contains(ends[app]![index].action) {
                guard let host = Self.hostedName(ends[app]![index].address),
                      let named = longest.first(where: { host == $0.lowercased() || host.hasPrefix($0.lowercased() + "-") }),
                      named != app else { continue }
                ends[app]![index].target = named
            }
        }
        // An enumeration of commands is confirmed as a whole: a reader that names one of its tools stands for all.
        for app in ends.keys {
            for end in ends[app] ?? [] where end.action == "spawns" {
                guard let line = end.evidence, line.quote.hasPrefix("case "), !line.quote.contains(":") else { continue }
                for word in line.quote.dropFirst(5).components(separatedBy: ",") {
                    guard let product = Self.tools[word.trimmingCharacters(in: .whitespaces)],
                          !(ends[app] ?? []).contains(where: { Self.key($0.target) == Self.key(product) }) else { continue }
                    ends[app]?.append(End(action: "spawns", medium: "process", address: "", target: product, evidence: line))
                }
            }
        }
        // A tool is named by the product it reaches: "kubectl" is Kubernetes and "Neon CLI" is Neon.
        func product(_ name: String) -> String {
            Self.tools[name.lowercased()] ?? (name.hasSuffix(" CLI") ? String(name.dropLast(4)) : name)
        }
        for app in ends.keys {
            for index in (ends[app] ?? []).indices { ends[app]![index].target = product(ends[app]![index].target) }
        }
        for index in services.indices {
            services[index].name = product(services[index].name)
            if services[index].kind == "external", let kind = Self.stores[services[index].productKey] {
                services[index].kind = kind
            }
        }
        nameStores()
        var named: [String: Set<String>] = [:]
        for app in applications {
            var keys = [Self.key(app.name)]
            if let open = app.name.firstIndex(of: "("), let close = app.name.lastIndex(of: ")"), open < close {
                keys.append(Self.key(String(app.name[app.name.index(after: open)..<close])))
            }
            keys += app.folders.compactMap { Self.folder($0).split(separator: "/").last.map { Self.key(String($0)) } }
            for key in keys where !key.isEmpty { named[key, default: []].insert(app.name) }
        }
        func utility(_ key: String) -> Bool { named[key] == nil && Self.utilities.contains(key.replacingOccurrences(of: "macos", with: "")) }
        var outside: [String: String] = [:]
        for service in services where named[Self.key(service.name)] == nil && outside[Self.key(service.name)] == nil {
            outside[Self.key(service.name)] = service.name
        }
        services.removeAll { named[Self.key($0.name)] != nil || outside[Self.key($0.name)] != $0.name || utility(Self.key($0.name)) }
        for name in ends.keys {
            for index in (ends[name] ?? []).indices {
                let key = Self.key(ends[name]![index].target)
                guard !key.isEmpty else { continue }
                if utility(key) { ends[name]![index].target = "" }
                else if let apps = named[key], apps.count == 1 { ends[name]![index].target = apps.first! }
                else if let service = outside[key] { ends[name]![index].target = service }
                // Two spellings of a product that is not listed become one as well.
                else if named[key] == nil { outside[key] = ends[name]![index].target }
            }
        }
    }

    /// The medium a statement about a store's data has, by the kind of the store.
    fileprivate static let storeMedia = ["database": ["database"], "cache": ["database"], "search": ["database"],
                                     "queue": ["messaging"], "storage": ["sdk", "file"]]

    /// A store is one thing under one name. A statement that reaches "PostgreSQL" where the one PostgreSQL of the
    /// repository is listed as "Application database", or that reaches the provider for the data it keeps, is a
    /// statement about that store. A provider that nothing else reaches is no service of its own.
    private mutating func nameStores() {
        for index in services.indices {
            // A tool of the provider names the provider: "Neon CLI" provides what "Neon" does.
            services[index].host = services[index].host.map { Self.tools[$0.lowercased()] ?? ($0.hasSuffix(" CLI") ? String($0.dropLast(4)) : $0) }
        }
        let stores = services.filter { Self.storeMedia[$0.kind] != nil }
        func only(_ found: [Service]) -> String? { found.count == 1 ? found[0].name : nil }
        for app in ends.keys {
            for index in (ends[app] ?? []).indices {
                let end = ends[app]![index], key = Self.key(end.target)
                guard !key.isEmpty, !services.contains(where: { Self.key($0.name) == key && $0.product == nil && Self.storeMedia[$0.kind] != nil }) else { continue }
                let fits = stores.filter { Self.storeMedia[$0.kind]?.contains(end.medium) == true }
                if let store = only(fits.filter { $0.host.map(Self.key) == key })
                    ?? only(stores.filter { $0.product != nil && $0.productKey == key }) {
                    ends[app]![index].target = store
                }
            }
        }
        let providers = Set(services.compactMap { $0.host.map(Self.key) })
        let reached = Set(ends.values.joined().map { Self.key($0.target) })
        services.removeAll { providers.contains(Self.key($0.name)) && !reached.contains(Self.key($0.name)) && $0.declarations.isEmpty }
    }

    /// An outside product that only an application's own statement names is a service too.
    private mutating func addNamedServices() {
        var known = Set((applications.map(\.name) + services.map(\.name) + libraries.map(\.name)).map { $0.lowercased() })
        for app in ends.keys.sorted() {
            for end in ends[app] ?? [] where !end.target.isEmpty && end.action != "serves"
                && !known.contains(end.target.lowercased()) {
                known.insert(end.target.lowercased())
                services.append(Service(name: end.target, kind: Self.stores[Self.key(end.target)] ?? "external", summary: "",
                                        declarations: [], evidence: end.evidence))
            }
        }
    }

    /// Keeps what the files prove: a service or an application without a proven line or a declaration goes, and so does
    /// every boundary statement whose line is not there. `declarations` are the items that must be accounted for.
    /// An embedded database has no server to name it: an application reaches it by compiling it in, and the line that
    /// does says so whatever the reader noticed.
    public mutating func addEmbeddedStores(paths: [String], text: (String) -> String?) {
        let modules = ["better-sqlite3", "node:sqlite", "github.com/mattn/go-sqlite3", "modernc.org/sqlite"]
        let name = services.first { $0.productKey.hasPrefix("sqlite") }?.name ?? "SQLite"
        let listed = Set(applications.map(\.name))
        for path in paths.sorted() {
            guard let app = owner(of: path), listed.contains(app),
                  !(ends[app] ?? []).contains(where: { Self.key($0.target).hasPrefix("sqlite") }),
                  let lines = text(path)?.components(separatedBy: "\n") else { continue }
            let found = lines.firstIndex { line in
                let line = line.trimmingCharacters(in: .whitespaces)
                if ["import SQLite3", "import sqlite3", "use rusqlite"].contains(where: line.hasPrefix) { return true }
                let importing = ["import ", "from ", "_ \"", "\""].contains(where: line.hasPrefix) || line.contains("require(")
                return importing && modules.contains { line.contains("\"\($0)\"") || line.contains("'\($0)'") }
            }
            guard let found else { continue }
            let evidence = Citation(path: path, line: found + 1, quote: lines[found].trimmingCharacters(in: .whitespaces))
            ends[app, default: []].append(End(action: "uses", medium: "database", address: "", target: name, evidence: evidence))
            if !services.contains(where: { $0.name == name }) {
                services.append(Service(name: name, kind: "database", summary: "Embedded database", declarations: [],
                                        evidence: evidence))
            }
        }
    }

    /// What joins two programs, for a picture that draws one line for it: requests, events, commands and starts, and
    /// stored data only where it is the one thing the two have between them.
    public var connections: [Link] {
        func pair(_ link: Link) -> String { [link.from, link.to].sorted().joined(separator: "|") }
        var joined = Set(links.filter { $0.kind != "data" }.map(pair))
        return links.filter { $0.kind != "data" || joined.insert(pair($0)).inserted }
    }

    /// Command line tools of outside products: a program that runs one reaches the product.
    private static let tools: [String: String] = [
        "gh": "GitHub", "git": "Git", "vercel": "Vercel", "firebase": "Firebase", "fly": "Fly.io", "flyctl": "Fly.io",
        "neonctl": "Neon", "supabase": "Supabase", "pscale": "PlanetScale", "turso": "Turso", "aws": "AWS",
        "gcloud": "Google Cloud", "kubectl": "Kubernetes", "heroku": "Heroku", "docker": "Docker", "redis-cli": "Redis",
        "mysql": "MySQL", "mysqladmin": "MySQL", "psql": "PostgreSQL", "terraform": "Terraform", "wrangler": "Cloudflare",
        "netlify": "Netlify", "claude": "Claude Code", "codex": "Codex", "copilot": "Copilot", "cline": "Cline",
        "agy": "Antigravity", "swiftlint": "SwiftLint", "periphery": "Periphery", "jscpd": "jscpd", "eslint": "ESLint",
        "Google Chrome": "Google Chrome",
    ]

    /// The lines of an application that what was reported about it does not account for: one that starts listening to
    /// a broker and is cited by no receiving end, one that names the tool of an outside product no end reaches, and one
    /// that names a subject another application reports and this one does not. A reader can pass over one among many;
    /// the line itself is there to be asked about.
    public func unreadSites(of app: String, paths: [String], text: (String) -> String?, limit: Int = 80) -> [Citation] {
        let own = ends[app] ?? []
        let cited = Dictionary(grouping: own.filter { ["subscribes", "handles_command"].contains($0.action) }
            .compactMap(\.evidence), by: \.path)
        let listens = services.contains { $0.kind == "queue" } || own.contains { $0.medium == "messaging" }
        let receiving = #"(\.(Queue|Chan|Pull)?[Ss]ubscribe(Sync)?\(|\bFilterSubjects?\s*:|\.consume\()"#
        let naming = #"(["'`]|\$\()(\#(Self.tools.keys.sorted().joined(separator: "|")))["'` ]"#
        let reached = own.map { Self.key($0.target) }.filter { !$0.isEmpty }
        // The fixed beginning of a subject, up to its first variable part: two words at least, so it names something.
        func stem(_ address: String) -> String? {
            let words = address.split(separator: ".", omittingEmptySubsequences: false)
            let fixed = words.prefix { !$0.contains("*") && !$0.contains(">") && !$0.contains("{") }
            guard fixed.count >= 2, fixed.allSatisfy({ !$0.isEmpty }) else { return nil }
            return fixed.joined(separator: ".") + (fixed.count < words.count ? "." : "")
        }
        let mine = own.filter { $0.medium == "messaging" }.flatMap { Self.addresses($0.address) }
        var subjects = Set(ends.filter { $0.key != app }.values.joined().filter { $0.medium == "messaging" }
            .flatMap { Self.addresses($0.address) }
            .filter { address in !address.isEmpty && !mine.contains { Self.matches($0, address) } }
            .compactMap(stem))
        var listening: [Citation] = [], named: [String: [Citation]] = [:], mentioning: [Citation] = []
        // A library's tool is asked about once: of the application whose ends cite the library most, and when none
        // does, of the one with the most to say.
        let borrowed = Set(libraries.map(\.name).filter { library in
            let cites = ends.mapValues { $0.filter { $0.evidence.map { owner(of: $0.path) == library } ?? false }.count }
            let weight = cites.values.contains { $0 > 0 } ? cites : ends.mapValues(\.count)
            return weight.min { ($0.value, $1.key) > ($1.value, $0.key) }?.key == app
        })
        // The variable or function that gives another application's address: MASTER_PORTAL_URL, masterPortalUrl.
        var addressed: [String: String] = [:]
        for other in applications.map(\.name) where other != app && !own.contains(where: { $0.target == other }) {
            let words = other.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            guard words.joined().count >= 4 else { continue }
            let constant = words.joined(separator: "_").uppercased()
            let camel = words[0] + words.dropFirst().map(\.capitalized).joined()
            addressed[other] = #"(\b|_)(\#(constant)[A-Z_]*_(URL|ORIGIN)\b|\#(camel)(Base)?(Url|URL|Origin)\b)"#
        }
        let anywhere = ends.values.joined().map { Self.key($0.target) }.filter { !$0.isEmpty }
        for path in paths.sorted() {
            guard let holder = owner(of: path), holder == app || borrowed.contains(holder),
                  let lines = text(path)?.components(separatedBy: "\n") else { continue }
            let own = holder == app
            for (number, line) in lines.enumerated() {
                let line = line.trimmingCharacters(in: .whitespaces)
                guard !line.hasPrefix("//"), !line.hasPrefix("#"), !line.hasPrefix("*"), line.count < 300 else { continue }
                let here = Citation(path: path, line: number + 1, quote: line)
                if own, listens, line.range(of: receiving, options: .regularExpression) != nil,
                   !(cited[path] ?? []).contains(where: { abs($0.line - number - 1) <= 8 }) {
                    listening.append(here)
                }
                if own, let subject = subjects.first(where: { subject in
                    ["\"", "'", "`"].contains { line.contains($0 + subject) }
                }) {
                    subjects.remove(subject)
                    mentioning.append(here)
                }
                // A case of an enumeration named after a tool is the command's name as a string.
                if line.hasPrefix("case "), !line.contains(":") {
                    for word in line.dropFirst(5).components(separatedBy: ",") {
                        guard let product = Self.tools[word.trimmingCharacters(in: .whitespaces)],
                              !(own ? reached : anywhere).contains(Self.key(product)),
                              named[product, default: []].count < 3 else { continue }
                        named[product, default: []].append(here)
                    }
                }
                if own, let other = addressed.keys.sorted().first(where: {
                    line.range(of: addressed[$0] ?? "", options: .regularExpression) != nil
                }), !["import ", "from ", "require("].contains(where: line.contains) {
                    addressed[other] = nil
                    mentioning.append(here)
                }
                // A package imported under a tool's name is compiled in, not run.
                guard !["import ", "from ", "require("].contains(where: line.contains),
                      let range = line.range(of: naming, options: .regularExpression),
                      let product = Self.tools[String(line[range]).trimmingCharacters(in: CharacterSet(charactersIn: "\"'`$( "))],
                      !(own ? reached : anywhere).contains(Self.key(product)),
                      named[product, default: []].count < 3 else { continue }
                named[product, default: []].append(here)
            }
        }
        var found: [Citation] = []
        for site in listening + mentioning + named.keys.sorted().flatMap({ named[$0] ?? [] }) where !found.contains(site) {
            found.append(site)
        }
        return Array(found.prefix(limit))
    }

    public mutating func prove(declarations required: [String], check: inout SystemCitationCheck) {
        unproven = 0
        applications = applications.compactMap { app in
            var app = app
            app.evidence = check.proven(app.evidence)
            app.declarations = app.declarations.filter(required.contains)
            if app.evidence == nil && app.declarations.isEmpty { unproven += 1; return nil }
            return app
        }
        services = services.compactMap { service in
            var service = service
            service.evidence = check.proven(service.evidence)
            if service.evidence == nil { unproven += 1; return nil }
            service.proveProvider(check: &check, applications: applicationNames)
            return service
        }
        let known = applicationNames
        var proven: [String: [End]] = [:]
        for (name, list) in ends where known.contains(name) {
            var kept: [End] = []
            for var end in list {
                guard let citation = check.proven(end.evidence) else { unproven += 1; continue }
                end.evidence = citation
                if !kept.contains(end) { kept.append(end) }
            }
            proven[name] = kept
        }
        ends = proven
        nameTargets()
        addNamedServices()
        // What programs publish to and listen on is a broker, however the report classed it.
        let brokers = Set(ends.values.joined().filter {
            $0.medium == "messaging" && ["publishes", "subscribes", "sends_command", "handles_command"].contains($0.action)
        }.map(\.target))
        for index in services.indices where brokers.contains(services[index].name)
            && ["external", "platform"].contains(services[index].kind) {
            services[index].kind = "queue"
        }
        let placed = Set(applications.flatMap(\.declarations) + libraries.flatMap(\.declarations)
            + services.flatMap(\.declarations) + excluded.map(\.declaration))
        unaccounted = required.filter { !placed.contains($0) }
        link()
    }
}

// MARK: - The map laid over another view

extension SystemMap {
    /// An element another view already draws: the Deployment map.
    public struct Drawn: Sendable {
        public let id: String
        public let name: String
        public let kind: String
        public let path: String?
        public let tech: String?
        /// There only for development or tests: it is not what the applications reach when they serve real use.
        public let staged: Bool
        /// It stands on a place of that view already.
        public let placed: Bool
        public init(id: String, name: String, kind: String, path: String?, tech: String? = nil, staged: Bool = false,
                    placed: Bool = false) {
            (self.id, self.name, self.kind, self.path, self.tech, self.staged, self.placed) = (id, name, kind, path, tech, staged, placed)
        }
    }

    public struct Overlay: Equatable, Sendable {
        public struct Addition: Equatable, Sendable {
            public let id: String
            public let name: String
            /// A kind of the Deployment map.
            public let kind: String
            /// A store the application keeps where it runs: it stands beside that application, on its place.
            public let local: Bool
            /// The place it stands on: the product that provides it. Nil when nothing says where it is.
            public var parent: String?
            /// The product it is, when its name is its own.
            public var tech: String?
            /// A place that is there because it provides something: nothing of the repository is deployed to it.
            public var provider = false
        }
        public struct Edge: Equatable, Sendable {
            public let source: String
            public let target: String
            public let label: String
            public let evidence: String?
        }
        public var additions: [Addition] = []
        public var edges: [Edge] = []
        /// The application or service of the map each element is, by the element's id; the added ones are in it too.
        public var named: [String: String] = [:]
        /// Drawn services without a place and the place of their provider.
        public var placements: [String: String] = [:]
        /// Drawn outside services that are a place because they provide something.
        public var places: Set<String> = []
    }

    /// Whether a store lives where the application runs: an embedded database is a file of the application, and a
    /// server the application starts itself runs beside it. Of any other store the code does not say where it is.
    public func keepsLocally(_ app: String, _ service: Service) -> Bool {
        guard ["database", "cache", "storage", "search", "queue"].contains(service.kind) else { return false }
        let key = Self.key(service.name)
        return service.productKey.hasPrefix("sqlite")
            || (ends[app] ?? []).contains { $0.action == "spawns" && Self.key($0.target) == key }
    }

    /// What a view that draws `drawn` lacks of the map: the applications and used services it does not show, and the links
    /// between them it does not draw. An element is an application when it has its name, is declared in its folder, or
    /// is drawn from a build or deployment file that declares this application and no other.
    public func overlay(on drawn: [Drawn], joined: [(String, String)]) -> Overlay {
        let running = drawn.filter { ["app", "service", "client", "infra", "device", "datastore", "queue", "external"].contains($0.kind) }
        var result = Overlay()
        var ids: [String: [String]] = [:]
        // Another view may leave out the "service" an application is named with, or add it.
        func short(_ name: String) -> String {
            let key = Self.key(name)
            return key.hasSuffix("service") && key.count > 7 ? String(key.dropLast(7)) : key
        }
        // The one that serves real use first: the links of the map are drawn to and from it.
        func shown(_ name: String, among elements: [Drawn], holds: (Drawn) -> Bool) -> [String] {
            let found = elements.filter { short($0.name) == short(name) || holds($0) }
            return (found.filter { !$0.staged } + found.filter(\.staged)).map(\.id)
        }
        func declaresAlone(_ app: Application, _ path: String?) -> Bool {
            guard let path, app.declarations.contains(path) else { return false }
            return applications.filter { $0.declarations.contains(path) }.count == 1
        }
        func add(_ name: String, kind: String, parent: String? = nil, tech: String? = nil, provider: Bool = false) {
            result.additions.append(.init(id: "system:" + name, name: name, kind: kind, local: false, parent: parent, tech: tech,
                                          provider: provider))
            ids[name] = ["system:" + name]
        }
        for app in applications {
            let kind = ["web", "desktop", "mobile", "cli"].contains(app.kind) ? "app" : "service"
            let found = shown(app.name, among: running) { element in
                ["app", "service", "client"].contains(element.kind)
                    && (element.path.flatMap(owner(of:)) == app.name || declaresAlone(app, element.path))
            }
            if found.isEmpty { add(app.name, kind: kind) } else { ids[app.name] = found }
        }
        let used = Set(links.map(\.to))
        let reached = services.filter { used.contains($0.name) }
        // The product that provides a service is the place the service stands on: a place the view draws under that
        // name, the service of that name, or a place of its own. One for all it provides.
        var places: [String: String] = [:]
        for host in reached.compactMap(\.host) where places[Self.key(host)] == nil {
            let drawn = running.filter { !$0.staged && ["infra", "external"].contains($0.kind) && short($0.name) == short(host) }
            if let place = drawn.first(where: { $0.kind == "infra" }) ?? drawn.first {
                places[Self.key(host)] = place.id
                if place.kind != "infra" { result.places.insert(place.id) }
            } else {
                let name = reached.first { Self.key($0.name) == Self.key(host) }?.name ?? host
                places[Self.key(host)] = "system:" + name
                add(name, kind: "infra", provider: true)
            }
        }
        // "application|service": the store that application keeps for itself.
        var own: [String: String] = [:]
        for service in reached where ids[service.name] == nil {
            let store = ["database", "cache", "storage", "search", "queue"].contains(service.kind)
            let kind = !store ? "external" : service.kind == "queue" ? "queue" : "datastore"
            let place = service.host.flatMap { places[Self.key($0)] }
            if let id = places[Self.key(service.name)] { ids[service.name] = [id]; continue }
            // A store drawn under its own name says which product it is in its technology, when the map has one store
            // of that product. A database of a compose file or of a test run is the same product, and not the one
            // the applications reach in real use.
            let alone = reached.filter { $0.productKey == service.productKey }.count == 1
            let found = shown(service.name, among: running.filter { !$0.staged }) { element in
                alone && ["datastore", "queue"].contains(element.kind) && element.tech.map(Self.key) == service.productKey
            }
            guard found.isEmpty else {
                ids[service.name] = found
                if let place { for element in running where found.contains(element.id) && !element.placed { result.placements[element.id] = place } }
                continue
            }
            if let place { add(service.name, kind: kind, parent: place, tech: service.product); continue }
            // Each application has a file or a server of its own; the others reach one whose place nothing states.
            let users = Set(links.filter { $0.to == service.name }.map(\.from)).sorted()
            for app in users where keepsLocally(app, service) {
                let id = "system:" + service.name + "@" + app
                result.additions.append(.init(id: id, name: service.name, kind: kind, local: true, parent: nil, tech: service.product))
                result.named[id] = service.name
                own[app + "|" + service.name] = id
            }
            if users.contains(where: { own[$0 + "|" + service.name] == nil }) { add(service.name, kind: kind, tech: service.product) }
        }
        for (name, list) in ids { for id in list { result.named[id] = name } }
        var taken = Set(joined.flatMap { [$0.0 + "|" + $0.1, $0.1 + "|" + $0.0] })
        for link in connections {
            guard let from = ids[link.from], let to = own[link.from + "|" + link.to].map({ [$0] }) ?? ids[link.to],
                  let source = from.first, let target = to.first,
                  source != target, !from.contains(where: { a in to.contains { taken.contains(a + "|" + $0) } }) else { continue }
            taken.formUnion([source + "|" + target, target + "|" + source])
            result.edges.append(.init(source: source, target: target, label: link.kind,
                                      evidence: link.evidence.first.map { "\($0.path):\($0.line)" }))
        }
        return result
    }
}
