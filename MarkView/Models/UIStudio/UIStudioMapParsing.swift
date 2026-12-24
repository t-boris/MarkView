import Foundation

/// The boundary of the inventory: what the assistant returned becomes services and endpoints only when it has their shape.
enum StudioMapParsing {
    static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE"]

    /// The application's own route handlers, found by reading its folders, as an inventory of the application's server
    /// (BUG-090). A catch-all proxy is no endpoint of its own, so it is left out; a file that names no method is a GET.
    static func inventory(routes: [StudioRouteHandler]) -> StudioMapInventory? {
        var inventory = StudioMapInventory()
        let own = routes.filter { !$0.path.contains("*") }
        for route in own {
            for method in route.methods.isEmpty ? ["GET"] : route.methods.filter(methods.contains) {
                inventory.entries.append(.init(service: StudioMapService.application,
                                               endpoint: StudioMapEndpoint(method: method, path: route.path, callSite: route.file, side: .browser,
                                                                           resource: resource(of: route.path))))
            }
        }
        guard !inventory.entries.isEmpty else { return nil }
        inventory.services = [StudioMapService(name: StudioMapService.application, side: .browser)]
        inventory.notes = ["The application's own route handlers (\(own.count) files) were read from its folders, not listed by the assistant."]
        return inventory
    }

    /// A name for the group an endpoint is prepared in: the first two plain segments after `api`, `/api/admin/work/queue` → `admin-work`.
    static func resource(of path: String) -> String {
        let plain = path.split(separator: "/").map(String.init).filter { !$0.hasPrefix(":") && $0 != "api" && !($0.hasPrefix("v") && Int($0.dropFirst()) != nil) }
        return plain.prefix(2).joined(separator: "-")
    }

    /// `path` with every parameter name replaced by `:`, so `/users/:id` and `/users/:userId` are one endpoint.
    static func shape(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false).map { $0.hasPrefix(":") ? ":" : String($0) }.joined(separator: "/")
    }

    /// The assistant's inventory plus the endpoints of the application's server it did not list.
    static func merged(_ inventory: StudioMapInventory, with found: StudioMapInventory) -> (inventory: StudioMapInventory, added: Int) {
        var merged = inventory
        var known = Set(inventory.entries.filter { $0.service == StudioMapService.application }.map { $0.endpoint.method + " " + shape($0.endpoint.path) })
        var added = 0
        for entry in found.entries where known.insert(entry.endpoint.method + " " + shape(entry.endpoint.path)).inserted {
            merged.entries.append(entry)
            added += 1
        }
        if added > 0, !merged.services.contains(where: { $0.name == StudioMapService.application }) { merged.services += found.services }
        if added > 0 { merged.notes += found.notes.map { "\($0) \(added) of them were not in the assistant's list." } }
        return (merged, added)
    }

    /// The inventory in an answer of `StudioMapPrompts.inventorySchema`; nil when it is not one. Entries that do not fit are
    /// left out, names and paths are normalized, and an endpoint of a service the answer did not list gets that service.
    static func inventory(from structured: Any?, limits: StudioMapLimits = StudioMapLimits()) -> StudioMapInventory? {
        guard let object = structured as? [String: Any], let rawServices = object["services"] as? [Any],
              let rawEndpoints = object["endpoints"] as? [Any] else { return nil }
        var reader = InventoryReader(limits: limits)
        for case let item as [String: Any] in rawServices { reader.readService(item) }
        for case let item as [String: Any] in rawEndpoints { reader.readEndpoint(item) }
        reader.readNotes((object["notes"] as? [Any]) ?? [])
        reader.readRoles(object["userRoles"] as? [String: Any] ?? [:])
        return reader.inventory
    }

    /// An inventory as it is read from an answer, with what is needed to drop repeated and excess entries.
    private struct InventoryReader {
        let limits: StudioMapLimits
        var inventory = StudioMapInventory()
        private var names = Set<String>()
        private var seen = Set<String>()
        private var dropped = 0

        init(limits: StudioMapLimits) {
            self.limits = limits
        }

        mutating func readService(_ item: [String: Any]) {
            guard let name = plainName(item["name"] as? String ?? ""), names.count < limits.maxServices, names.insert(name).inserted else { return }
            let application = name == StudioMapService.application
            // The Electron preload bridge has one logical address, whatever the answer wrote (REQ-016).
            if name == StudioIPC.service {
                inventory.services.append(StudioMapService(name: name, baseURL: StudioIPC.origin, side: .browser))
                return
            }
            inventory.services.append(StudioMapService(name: name, baseURL: application ? "" : baseAddress(item["baseURL"] as? String ?? ""),
                                                       variable: application ? "" : variableName(item["variable"] as? String ?? ""),
                                                       side: StudioMapService.Side(rawValue: item["side"] as? String ?? "") ?? .browser))
        }

        mutating func readEndpoint(_ item: [String: Any]) {
            let service = plainName(item["service"] as? String ?? "") ?? StudioMapService.application
            guard let path = path(item["path"] as? String ?? "", of: service) else { return }
            // A preload bridge method is called with the verb its name gives (REQ-016), so its rule must have that one.
            let ipc = isPreloadBridge(service)
            var method = (item["method"] as? String ?? "").uppercased()
            if ipc, let verb = StudioIPC.verb(ofPath: path) { method = verb }
            guard methods.contains(method) else { return }
            let side = StudioMapService.Side(rawValue: item["side"] as? String ?? "")
            guard list(service, ipc: ipc, side: side) else { return }
            guard seen.insert("\(service) \(method) \(routeKey(path))").inserted else { return }
            guard inventory.entries.count < limits.maxEndpoints else { dropped += 1; return }
            let resource = plainName(item["resource"] as? String ?? "")
                ?? path.split(separator: "/").first { !$0.hasPrefix(":") }.flatMap { plainName(String($0)) } ?? "root"
            let endpoint = StudioMapEndpoint(method: method, path: path, callSite: callSite(item["callSite"] as? String ?? ""),
                                             side: side ?? inventory.services.first { $0.name == service }?.side ?? .browser,
                                             resource: resource)
            inventory.entries.append(StudioMapInventory.Entry(service: service, endpoint: endpoint))
        }

        /// The endpoint's path template. A full URL of the service starts with its base address, which its rules' paths
        /// already carry.
        private func path(_ written: String, of service: String) -> String? {
            var raw = written.trimmingCharacters(in: .whitespacesAndNewlines)
            if let base = inventory.services.first(where: { $0.name == service })?.baseURL, !base.isEmpty,
               raw.lowercased().hasPrefix(base.lowercased()) {
                raw = String(raw.dropFirst(base.count))
            }
            return templatePath(raw)
        }

        private func isPreloadBridge(_ service: String) -> Bool {
            service == StudioIPC.service || inventory.services.first { $0.name == service }?.baseURL == StudioIPC.origin
        }

        /// Adds a service the answer used without listing it; false when there is no room for another one.
        private mutating func list(_ service: String, ipc: Bool, side: StudioMapService.Side?) -> Bool {
            guard !names.contains(service) else { return true }
            guard names.count < limits.maxServices else { return false }
            names.insert(service)
            inventory.services.append(ipc ? StudioMapService(name: service, baseURL: StudioIPC.origin, side: .browser)
                                      : StudioMapService(name: service, side: side ?? .browser))
            return true
        }

        mutating func readNotes(_ notes: [Any]) {
            inventory.notes = notes.compactMap { $0 as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(20)
                .map { $0.count > 300 ? String($0.prefix(300)) + "…" : $0 }
            if dropped > 0 { inventory.notes.append("\(dropped) more endpoint(s) were left out: a map keeps at most \(limits.maxEndpoints).") }
        }

        mutating func readRoles(_ roles: [String: Any]) {
            for case let raw as String in roles["names"] as? [Any] ?? [] {
                if let name = roleName(raw) { addRole(name) }
            }
            if let ordinary = roleName(roles["ordinary"] as? String ?? "") {
                addRole(ordinary)
                inventory.ordinaryRole = inventory.roles.contains(ordinary) ? ordinary : ""
            }
        }

        private mutating func addRole(_ name: String) {
            if !inventory.roles.contains(name), inventory.roles.count < 20 { inventory.roles.append(name) }
        }
    }

    /// A role as the code compares it (`customer`, `ROLE_ADMIN`, `org:member`): kept as written, without spaces; nil otherwise.
    static func roleName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...64).contains(name.count), name.range(of: #"^[A-Za-z0-9_.:-]+$"#, options: .regularExpression) != nil else { return nil }
        return name
    }

    /// A short lower-case name of letters, digits, `.`, `_` and `-`; nil when nothing is left.
    static func plainName(_ raw: String) -> String? {
        var name = ""
        for character in raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if character.isASCII && (character.isLetter || character.isNumber || "._-".contains(character)) {
                name.append(character)
            } else if !name.hasSuffix("-") {
                name.append("-")
            }
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return name.isEmpty ? nil : String(name.prefix(64))
    }

    /// An http(s) address without its query and trailing slash, or "".
    static func baseAddress(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cut = text.firstIndex(where: { $0 == "?" || $0 == "#" }) { text = String(text[..<cut]) }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
              text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, !text.contains("${") else { return "" }
        return text
    }

    /// An environment variable's name (`process.env.API_URL` → `API_URL`), or "".
    static func variableName(_ raw: String) -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".").last.map(String.init) ?? ""
        return StudioConnections.isValidName(name) ? name : ""
    }

    /// `file:line` relative to the project root; "" for anything else (an absolute path, a path out of the project).
    static func callSite(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !text.isEmpty, !text.contains(".."), !text.hasPrefix("/"), !text.hasPrefix("~"), !text.contains("://") else { return "" }
        return String(text.prefix(200))
    }

    /// A route without its parameter names: `/bundles/:id` and `/bundles/:slug` are the same endpoint.
    static func routeKey(_ path: String) -> String {
        StudioRoute.segments(path).map { $0.hasPrefix(":") ? ":" : $0 }.joined(separator: "/")
    }

    /// A path template as rules write it: `/bundles/:id`. Template parts (`${id}`, `{id}`, `[slug]`, `<id>`) become
    /// parameters, a leading address part (`${API_URL}`, a full URL) and the query string are dropped. nil when the result is
    /// not a plain route.
    static func templatePath(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = text.range(of: "://") {
            let rest = text[scheme.upperBound...]
            text = rest.firstIndex(of: "/").map { String(rest[$0...]) } ?? "/"
        }
        if let cut = text.firstIndex(where: { $0 == "?" || $0 == "#" }) { text = String(text[..<cut]) }
        var segments = text.split(separator: "/").map(String.init)
        while let first = segments.first, isTemplate(first), isAddressPart(first) { segments.removeFirst() }
        let path = "/" + segments.map { segment -> String in
            if segment.hasPrefix(":"), segment.count > 1 { return ":" + parameterName(String(segment.dropFirst())) }
            return isTemplate(segment) ? ":" + parameterName(segment) : segment
        }.joined(separator: "/")
        guard path.count <= 300, !path.contains(".."), path.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        return path
    }

    private static func isTemplate(_ segment: String) -> Bool {
        segment.contains("${") || segment.contains("{") || (segment.hasPrefix("[") && segment.hasSuffix("]"))
            || (segment.hasPrefix("<") && segment.hasSuffix(">"))
    }

    /// `${API_URL}`, `${process.env.CORE_URL}`, `{baseUrl}`: the service's address written before the path.
    private static func isAddressPart(_ segment: String) -> Bool {
        let inner = segment.trimmingCharacters(in: CharacterSet(charactersIn: "${}[]<>"))
        let lowered = inner.lowercased()
        return lowered.contains("env") || lowered.contains("url") || lowered.contains("base") || lowered.contains("host")
            || inner.range(of: #"^[A-Z][A-Z0-9_]*$"#, options: .regularExpression) != nil
    }

    /// The last identifier in a template part: `${bundle.id}` → `id`, `[...slug]` → `slug`; `id` when there is none.
    private static func parameterName(_ segment: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"[A-Za-z_][A-Za-z0-9_]*"#) else { return "id" }
        let matches = regex.matches(in: segment, range: NSRange(segment.startIndex..., in: segment))
        return matches.last.flatMap { Range($0.range, in: segment) }.map { String(segment[$0]) } ?? "id"
    }
}
