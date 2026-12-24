import Foundation

// REQ-014 (DEC-007): UI Studio places the application in an artificial environment without knowing its backend in advance.
// Once per application, in the background, the assistant lists the API surface its code calls (services, endpoints grouped by
// resource, their call sites, from the browser and from the server); each group is prepared with the preparation schema and
// committed like any other preparation, and a check verifies that the seed is coherent: references point at records that
// exist, and every value a list filters by has records. The map is saved in `environment.json` (`spec.map`), so a completed
// map is not redone and an interrupted one resumes. This file holds the map and the pure functions over it; the driver is
// `StudioEnvironmentMapper` (UIStudioEnvironmentMapper.swift).

/// A service the application calls: one base address, reached from the page, from the server or from both.
struct StudioMapService: Codable, Hashable, Sendable {
    enum Side: String, Codable, CaseIterable, Sendable { case browser, server, both }

    /// The name of the application's own server (relative paths, its route handlers).
    static let application = "app"

    var name: String
    /// The base address written in the code, or "".
    var baseURL = ""
    /// The environment variable that holds the address, or "".
    var variable = ""
    var side: Side = .browser
    /// What its rules' paths start with: "" for the application's own server; the address of the simulated connection of
    /// `variable`, or `baseURL`, otherwise (origin and path, no trailing slash); nil while UI Studio does not know it.
    var address: String? = nil

    var isApplication: Bool { name == Self.application }

    private enum CodingKeys: String, CodingKey { case name, baseURL, variable, side, address }
}

/// One request the application's code can make, as the inventory found it.
struct StudioMapEndpoint: Codable, Hashable, Sendable {
    var method: String
    /// The path after the service's address, `:name` for the parts that vary: `/bundles/:id`.
    var path: String
    /// `file:line` of one place that makes the request, relative to the project root.
    var callSite = ""
    var side: StudioMapService.Side = .browser
    var resource = ""

    private enum CodingKeys: String, CodingKey { case method, path, callSite, side, resource }
}

/// Endpoints of one service prepared together, at most `StudioMapLimits.groupSize` of them.
struct StudioMapGroup: Codable, Hashable, Identifiable, Sendable {
    enum Status: String, Codable, CaseIterable, Sendable {
        case pending, preparing, done, failed
        /// The assistant answered that MarkView cannot serve these requests over HTTP.
        case unsupported
    }

    var id: String
    var service: String
    /// The resources it covers, for the person.
    var resource: String
    var endpoints: [StudioMapEndpoint]
    var status: Status = .pending
    /// How many times a session started preparing it.
    var attempts = 0
    /// The rules it registered.
    var rules: [String] = []
    var message = ""

    var isFinished: Bool { [.done, .failed, .unsupported].contains(status) }

    private enum CodingKeys: String, CodingKey { case id, service, resource, endpoints, status, attempts, rules, message }
}

/// The application's map (REQ-014), saved in the environment. Optional there, so files written before it still load.
struct StudioEnvironmentMap: Codable, Equatable, Sendable {
    enum Status: String, Codable, CaseIterable, Sendable {
        /// Listing the API or preparing its groups; also when a session closed meanwhile, so the next one resumes.
        case mapping
        case complete
        /// The inventory failed; the next session tries again (`StudioMapLimits.inventoryAttempts` times in all).
        case failed
        /// Stopped by the person; it resumes only when the person asks.
        case cancelled
    }

    var status: Status = .mapping
    /// The application folder the map is for, relative to the project root ("" for the root).
    var appFolder = ""
    var started: Date? = nil
    var finished: Date? = nil
    /// The inventory answered; `services` and `groups` hold it.
    var inventoried = false
    var inventoryAttempts = 0
    var services: [StudioMapService] = []
    var groups: [StudioMapGroup] = []
    /// What the inventory found that is not an HTTP request, and what it could not follow.
    var notes: [String] = []
    /// What the last coherence check found, one line per gap.
    var gaps: [String] = []
    /// Why the map failed or stopped.
    var message = ""
    /// The user roles the code checks (`app_metadata.role`, a role claim), and the one an ordinary signed-in user has.
    var userRoles: [String] = []
    var ordinaryRole = ""
    /// The map's format: what its inventory was asked to list. A map saved without one is version 1.
    var version = StudioEnvironmentMap.currentVersion

    /// 1: REQ-014. 2: the inventory lists an Electron renderer's preload bridge (REQ-016).
    static let currentVersion = 2

    private enum CodingKeys: String, CodingKey {
        case status, appFolder, started, finished, inventoried, inventoryAttempts, services, groups, notes, gaps, message, userRoles, ordinaryRole
        case version
    }

    var endpointCount: Int { groups.reduce(0) { $0 + $1.endpoints.count } }
    var finishedGroups: Int { groups.filter(\.isFinished).count }
    /// Every group was prepared, so a page needs no preparation ahead (BUG-074) for the requests the map covers.
    var coversEveryGroup: Bool { status == .complete && !groups.isEmpty && groups.allSatisfy { $0.status == .done } }

    func service(_ name: String) -> StudioMapService? { services.first { $0.name == name } }

    /// An inventoried map of an older version that misses what the current inventory lists for this application, so it is
    /// extended (`StudioMapPlanner.extended`): version 2 adds the preload bridge, which only an Electron renderer has.
    func isOutdated(electron: Bool) -> Bool { inventoried && version < Self.currentVersion && electron }
}

// MARK: - Lenient decoding

// A damaged entry must not make environment.json unreadable (UI Studio would then replace it): unknown values fall back, a
// missing field is empty, and an entry that does not decode is left out.

private struct StudioMapLossy<Value: Decodable>: Decodable {
    var value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

private extension KeyedDecodingContainer {
    func text(_ key: Key) -> String { ((try? decodeIfPresent(String.self, forKey: key)) ?? nil) ?? "" }
    func list<Value: Decodable>(_ key: Key) -> [Value] {
        (((try? decodeIfPresent([StudioMapLossy<Value>].self, forKey: key)) ?? nil) ?? []).compactMap(\.value)
    }
}

extension StudioMapService {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        baseURL = container.text(.baseURL)
        variable = container.text(.variable)
        side = Side(rawValue: container.text(.side)) ?? .browser
        address = (try? container.decodeIfPresent(String.self, forKey: .address)) ?? nil
    }
}

extension StudioMapEndpoint {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        method = try container.decode(String.self, forKey: .method)
        path = try container.decode(String.self, forKey: .path)
        callSite = container.text(.callSite)
        side = StudioMapService.Side(rawValue: container.text(.side)) ?? .browser
        resource = container.text(.resource)
    }
}

extension StudioMapGroup {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        service = container.text(.service)
        resource = container.text(.resource)
        endpoints = container.list(.endpoints)
        status = Status(rawValue: container.text(.status)) ?? .pending
        attempts = ((try? container.decodeIfPresent(Int.self, forKey: .attempts)) ?? nil) ?? 0
        rules = ((try? container.decodeIfPresent([String].self, forKey: .rules)) ?? nil) ?? []
        message = container.text(.message)
    }
}

extension StudioEnvironmentMap {
    /// Never throws: a map that is not an object reads as a map that was never made.
    init(from decoder: Decoder) throws {
        self.init()
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        status = Status(rawValue: container.text(.status)) ?? .mapping
        appFolder = container.text(.appFolder)
        started = (try? container.decodeIfPresent(Date.self, forKey: .started)) ?? nil
        finished = (try? container.decodeIfPresent(Date.self, forKey: .finished)) ?? nil
        inventoried = ((try? container.decodeIfPresent(Bool.self, forKey: .inventoried)) ?? nil) ?? false
        inventoryAttempts = ((try? container.decodeIfPresent(Int.self, forKey: .inventoryAttempts)) ?? nil) ?? 0
        services = container.list(.services)
        groups = container.list(.groups)
        notes = ((try? container.decodeIfPresent([String].self, forKey: .notes)) ?? nil) ?? []
        gaps = ((try? container.decodeIfPresent([String].self, forKey: .gaps)) ?? nil) ?? []
        message = container.text(.message)
        userRoles = ((try? container.decodeIfPresent([String].self, forKey: .userRoles)) ?? nil) ?? []
        ordinaryRole = container.text(.ordinaryRole)
        version = ((try? container.decodeIfPresent(Int.self, forKey: .version)) ?? nil) ?? 1
    }
}

// MARK: - Limits

/// The bounds of mapping (§12): group size, how much of an inventory is kept, how many groups run at once, and how much
/// refilling one check may ask for.
struct StudioMapLimits: Equatable, Sendable {
    /// Endpoints per group: Codex needs 30-90 s for one small preparation and did not finish a whole page in 95 s.
    var groupSize = 8
    var maxGroups = 40
    var maxEndpoints = 300
    var maxServices = 30
    /// Groups prepared at the same time. They take none of the slots the page's own preparations wait for.
    var concurrent = 2
    /// The inventory reads the whole application, so it gets longer than a page.
    var inventoryDeadline: TimeInterval = 420
    /// Sessions that try the inventory before the map waits for the person (Resume).
    var inventoryAttempts = 3
    /// Sessions in which a group that failed is tried.
    var groupSessions = 2
    /// Entities whose seed one coherence check may refill, one assistant call each.
    var maxRefills = 6
    var refillDeadline: TimeInterval = 240
    var maxRefillRecords = 120
}

// MARK: - Inventory

/// The inventory as the assistant answered it, checked and normalized (`StudioMapParsing.inventory`).
struct StudioMapInventory: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        var service: String
        var endpoint: StudioMapEndpoint
    }

    var services: [StudioMapService] = []
    var entries: [Entry] = []
    var notes: [String] = []
    /// The user roles the code checks, and the ordinary signed-in user's ("" when the code checks none).
    var roles: [String] = []
    var ordinaryRole = ""
}
