import Foundation

// MARK: - Planning

/// How the inventory becomes groups, where the groups' rules point, and what is already covered.
enum StudioMapPlanner {
    /// Groups of at most `limits.groupSize` endpoints, in the inventory's order: a resource that fills a group is split, the
    /// smaller resources of one service are packed together, so a map takes few assistant calls.
    static func groups(_ inventory: StudioMapInventory, limits: StudioMapLimits = StudioMapLimits()) -> [StudioMapGroup] {
        let size = max(1, limits.groupSize)
        var groups: [StudioMapGroup] = []
        var ids = Set<String>()
        for service in byService(inventory.entries) {
            for packed in packed(service.resources, size: size) {
                let base = String((service.name + "/" + packed.names.joined(separator: "+")).prefix(100))
                var id = base
                var number = 2
                while !ids.insert(id).inserted {
                    id = "\(base)-\(number)"
                    number += 1
                }
                groups.append(StudioMapGroup(id: id, service: service.name, resource: packed.names.joined(separator: ", "),
                                             endpoints: packed.endpoints))
            }
        }
        return Array(groups.prefix(limits.maxGroups))
    }

    private typealias Resource = (name: String, endpoints: [StudioMapEndpoint])

    /// The endpoints by service and resource, both in the order they first appear.
    private static func byService(_ entries: [StudioMapInventory.Entry]) -> [(name: String, resources: [Resource])] {
        var services: [String] = []
        var resources: [String: [Resource]] = [:]
        for entry in entries {
            if resources[entry.service] == nil {
                services.append(entry.service)
                resources[entry.service] = []
            }
            if let index = resources[entry.service]?.firstIndex(where: { $0.name == entry.endpoint.resource }) {
                resources[entry.service]?[index].endpoints.append(entry.endpoint)
            } else {
                resources[entry.service]?.append((entry.endpoint.resource, [entry.endpoint]))
            }
        }
        return services.map { ($0, resources[$0] ?? []) }
    }

    /// The contents of one service's groups: a resource that fills a group is split into its own, smaller ones share one.
    private static func packed(_ resources: [Resource], size: Int) -> [(names: [String], endpoints: [StudioMapEndpoint])] {
        var result: [(names: [String], endpoints: [StudioMapEndpoint])] = []
        var names: [String] = []
        var endpoints: [StudioMapEndpoint] = []
        for resource in resources {
            if resource.endpoints.count >= size {
                for (part, start) in stride(from: 0, to: resource.endpoints.count, by: size).enumerated() {
                    result.append(([part == 0 ? resource.name : "\(resource.name)-\(part + 1)"],
                                   Array(resource.endpoints[start..<min(start + size, resource.endpoints.count)])))
                }
                continue
            }
            if endpoints.count + resource.endpoints.count > size {
                result.append((names, endpoints))
                names = []
                endpoints = []
            }
            names.append(resource.name)
            endpoints += resource.endpoints
        }
        if !endpoints.isEmpty { result.append((names, endpoints)) }
        return result
    }

    /// The services with the addresses their rules use: the simulated connection of their variable, else their base URL,
    /// else what was known before.
    static func resolve(_ services: [StudioMapService], connections: [StudioServerConnection]) -> [StudioMapService] {
        services.map { service in
            var resolved = service
            if service.isApplication {
                resolved.address = ""
            } else if !service.variable.isEmpty, let connection = connections.first(where: { $0.variable == service.variable }) {
                resolved.address = connection.origin + connection.basePath
            } else if !service.baseURL.isEmpty {
                resolved.address = service.baseURL
            }
            return resolved
        }
    }

    /// The path of the rule that answers `endpoint`: the path alone on the application's own server, the full URL on another
    /// service; nil while the service's address is not known.
    static func rulePath(_ endpoint: StudioMapEndpoint, service: StudioMapService?) -> String? {
        guard let address = service?.address else { return nil }
        return address.isEmpty ? endpoint.path : address + endpoint.path
    }

    /// Whether a registered rule answers `endpoint` (a rule for `/bundles/:id` answers `/bundles/:id`, one for
    /// `/bundles/search` does not).
    static func isCovered(_ endpoint: StudioMapEndpoint, service: StudioMapService?, rules: [StudioRule]) -> Bool {
        guard let path = rulePath(endpoint, service: service) else { return false }
        let (origin, wanted) = StudioRoute.split(path)
        return rules.contains { rule in
            guard rule.method.uppercased() == endpoint.method.uppercased() else { return false }
            let (ruleOrigin, rulePath) = StudioRoute.split(rule.path)
            return ruleOrigin == origin && StudioRoute.match(pattern: rulePath, path: wanted) != nil
        }
    }

    static func isCovered(_ group: StudioMapGroup, service: StudioMapService?, rules: [StudioRule]) -> Bool {
        !group.endpoints.isEmpty && group.endpoints.allSatisfy { isCovered($0, service: service, rules: rules) }
    }

    /// Whether a request is one of `endpoint`'s: the same method, the service's origin (the application's own for `app`) and
    /// a path the endpoint's rule path matches. A request waits while the group that has its endpoint is prepared.
    static func matches(_ endpoint: StudioMapEndpoint, service: StudioMapService?, method: String, url: URL, appOrigin: String?) -> Bool {
        guard endpoint.method == method.uppercased(), let path = rulePath(endpoint, service: service),
              let requestOrigin = StudioBridge.Origin(url: url)?.text else { return false }
        let (origin, pattern) = StudioRoute.split(path)
        let wanted = origin.flatMap { URL(string: $0) }.flatMap { StudioBridge.Origin(url: $0)?.text } ?? appOrigin
        return wanted == requestOrigin && StudioRoute.match(pattern: pattern, path: url.path.isEmpty ? "/" : url.path) != nil
    }

    /// An older map extended with a new inventory (REQ-016): its groups, their rules and the data stay as they are; the
    /// services the inventory adds are added, and its endpoints that no group has and no registered rule answers get new
    /// groups, prepared like the others. The map gets the current version. Returns the new groups too.
    static func extended(_ map: StudioEnvironmentMap, with inventory: StudioMapInventory, rules: [StudioRule],
                         connections: [StudioServerConnection], limits: StudioMapLimits = StudioMapLimits())
        -> (map: StudioEnvironmentMap, added: [StudioMapGroup]) {
        var next = map
        var services = map.services
        for service in inventory.services where !services.contains(where: { $0.name == service.name }) { services.append(service) }
        next.services = resolve(services, connections: connections)
        let known = Set(map.groups.flatMap { group in
            group.endpoints.map { "\(group.service) \($0.method) \(StudioMapParsing.routeKey($0.path))" }
        })
        let entries = inventory.entries.filter { entry in
            !known.contains("\(entry.service) \(entry.endpoint.method) \(StudioMapParsing.routeKey(entry.endpoint.path))")
                && !isCovered(entry.endpoint, service: next.service(entry.service), rules: rules)
        }
        var room = limits
        room.maxGroups = max(0, limits.maxGroups - map.groups.count)
        var ids = Set(map.groups.map(\.id))
        let added = groups(StudioMapInventory(services: inventory.services, entries: entries), limits: room).map { group -> StudioMapGroup in
            var unique = group
            var number = 2
            while !ids.insert(unique.id).inserted {
                unique.id = "\(group.id)-\(number)"
                number += 1
            }
            return unique
        }
        next.groups = map.groups + added
        next.notes = Array((map.notes + inventory.notes.filter { !map.notes.contains($0) }).prefix(20))
        if map.userRoles.isEmpty {
            next.userRoles = inventory.roles
            next.ordinaryRole = inventory.ordinaryRole
        }
        next.inventoried = true
        next.version = StudioEnvironmentMap.currentVersion
        return (next, added)
    }

    /// The role the built-in scenarios' test user gets after the inventory: the ordinary role, when the application checks
    /// roles and `current` is not one of them; nil when nothing changes.
    static func testUserRole(current: String, roles: [String], ordinary: String) -> String? {
        guard !roles.isEmpty, !ordinary.isEmpty, roles.contains(ordinary), !roles.contains(current) else { return nil }
        return ordinary
    }

    /// The groups a session prepares: those not started, those a closed session left, and those that failed in fewer than
    /// `sessions` sessions.
    static func resumable(_ map: StudioEnvironmentMap, sessions: Int) -> [String] {
        map.groups.filter { group in
            switch group.status {
            case .pending, .preparing: return true
            case .failed: return group.attempts < sessions
            case .done, .unsupported: return false
            }
        }.map(\.id)
    }

    /// A group's proposal without what is already registered: a rule for a method and path that has one is left out, a rule
    /// id already used gets a number, and a record whose id exists keeps the existing record. Groups run side by side and
    /// share entities, so the same categories or the same list may come from two of them. Returns what was left out.
    static func deduplicated(_ proposal: StudioProposal, spec: StudioEnvironmentSpec,
                             state: [String: [StudioJSON]]) -> (proposal: StudioProposal, dropped: [String]) {
        var result = proposal
        var dropped: [String] = []
        var taken = Set(spec.rules.map { "\($0.method.uppercased()) \($0.path)" })
        var ids = Set(spec.rules.map(\.id))
        result.rules = []
        for var rule in proposal.rules {
            let key = "\(rule.method.uppercased()) \(rule.path)"
            guard taken.insert(key).inserted else {
                dropped.append("the rule for \(key)")
                continue
            }
            if rule.id.isEmpty || ids.contains(rule.id) {
                let base = rule.id.isEmpty ? "rule" : rule.id
                var number = 2
                while ids.contains("\(base)-\(number)") { number += 1 }
                rule.id = "\(base)-\(number)"
            }
            ids.insert(rule.id)
            result.rules.append(rule)
        }
        for (name, records) in proposal.records {
            let idField = proposal.entities.first { $0.name == name }?.idField ?? spec.entity(name)?.idField ?? "id"
            let existing = Set((state[name] ?? []).compactMap { $0[idField]?.identityKey })
            let kept = records.filter { record in record[idField]?.identityKey.map { !existing.contains($0) } ?? true }
            if kept.count < records.count { dropped.append("\(records.count - kept.count) \(name) record(s) that exist") }
            result.records[name] = kept.isEmpty ? nil : kept
        }
        return (result, dropped)
    }

    /// The environment without what the assistant prepared (Map again): its rules, the entities and seed only they used,
    /// the routes prepared ahead and the map. Rules of the project and of the person stay, with the entities they read.
    static func withoutPrepared(_ spec: StudioEnvironmentSpec) -> StudioEnvironmentSpec {
        var next = spec
        let removed = spec.rules.filter { $0.origin == .agent }
        next.rules = spec.rules.filter { $0.origin != .agent }
        var used = Set(next.rules.compactMap(\.entity) + next.rules.flatMap { ($0.include ?? []).map(\.entity) })
        var queue = Array(used)
        while let name = queue.popLast() {
            for target in (spec.entity(name)?.fields ?? []).compactMap(\.references) where used.insert(target).inserted { queue.append(target) }
        }
        next.entities = spec.entities.filter { used.contains($0.name) }
        next.seed = spec.seed.filter { used.contains($0.key) }
        let removedKeys = Set(removed.map { "\($0.method) \($0.path)" })
        next.dependencies = spec.dependencies.filter { !($0.mode == .simulated && removedKeys.contains($0.id)) }
        next.preparedRoutes = nil
        next.map = nil
        next.updated = Date()
        return next
    }
}

extension StudioRole {
    /// The built-in test user with the application's role `name` (REQ-014), so a server that accepts only its own roles
    /// does not refuse it; the default user when `name` is nil.
    static func tester(role name: String?) -> StudioRole {
        guard let name, !name.isEmpty else { return tester }
        return tester.withRole(name)
    }

    /// The same user with another application role.
    func withRole(_ name: String) -> StudioRole {
        var role = self
        var user = role.user.objectValue ?? [:]
        user["role"] = .string(name)
        role.user = .object(user)
        return role
    }

    /// The user's application role, as the simulation answers it.
    var roleName: String? { user["role"]?.stringValue }
}
