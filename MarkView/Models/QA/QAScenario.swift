import Foundation

// End-to-End QA (feature end-to-end-qa, REQ-001..REQ-003): a branching scenario as a persistent project asset. Foundation only, so the
// rules are checked by the app-hosted QA tests.

enum QAAppKind: String, Codable, CaseIterable, Sendable {
    case web
    case nativeMacOS
    case api
}

enum QATargetKind: String, Codable, CaseIterable {
    case local
    case development
    case production
}

enum QANativeStartupPolicy: String, Codable, CaseIterable, Sendable {
    case launch, attach
    var title: String { self == .launch ? "Launch a new instance" : "Attach to a running application" }
}

/// The installed application and optional startup policy for this environment.
struct QAApplication: Codable, Equatable {
    var bundleIdentifier: String
    var name: String
    var startupPolicy: QANativeStartupPolicy? = nil
    var effectiveStartupPolicy: QANativeStartupPolicy { startupPolicy ?? .launch }
}

/// Where one application runs in one environment: a web address for a web scenario, an installed application for a native one.
struct QALocation: Codable, Equatable {
    var url: String? = nil
    var application: QAApplication? = nil

    /// What a player opens for this kind of application: the web address, or the bundle identifier of the installed application.
    func address(for kind: QAAppKind) -> String? {
        switch kind {
        case .web, .api: return url
        case .nativeMacOS: return application?.bundleIdentifier
        }
    }
}

/// An environment a check can run in (local, development, production) and, for each application of the scenario, where it runs there
/// (DEC-018). The key is the application's id.
struct QATarget: Codable, Equatable, Identifiable {
    var id: String
    var kind: QATargetKind
    var name: String
    var locations: [String: QALocation] = [:]
}

/// What an application is judged by (DEC-019).
enum QAReviewProfile: String, Codable, CaseIterable, Sendable {
    /// A product people choose to use: it has to look right and hold their attention.
    case userFacing
    /// A working tool for staff: it has to be fast, economical to operate and ready for automation.
    case administration
    /// Only the requirement text the person wrote.
    case custom

    var title: String {
        switch self {
        case .userFacing: return "User-facing"
        case .administration: return "Administration"
        case .custom: return "Custom"
        }
    }

    /// The text a new application of this profile starts with; the person edits it.
    var presetRequirements: String {
        switch self {
        case .userFacing:
            return """
            - Attractive: a clear visual hierarchy, consistent spacing, type and colour, and a polished first impression.
            - Production-ready: no placeholder text, broken layout, raw error messages or unfinished states; the empty, loading and error states are designed.
            - Holds attention: the main action of each screen is obvious, the wording is clear and inviting, and nothing distracts from the task.
            """
        case .administration:
            return """
            - Fast: pages and actions answer quickly; slow steps are named with their measured times.
            - Optimal: the common tasks take few steps, lists can be filtered, sorted and acted on in bulk, and nothing has to be done twice.
            - Ready for automation: controls have stable identifiers and labels, addresses are predictable, actions can be repeated safely, and results are visible without guessing.
            """
        case .custom:
            return ""
        }
    }

    /// Whether the run measures step timings for an application of this profile as evidence for the review.
    var measuresSpeed: Bool { self == .administration }
    /// Whether the run collects the signals of automation readiness (identifiers, labels, addresses).
    var assessesAutomation: Bool { self == .administration }
}

/// One application of the product under test. A scenario lists the applications its players use (a user application, an
/// administration application, a partner application); each is reviewed against its own requirements (REQ-007).
struct QAApp: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var profile: QAReviewProfile = .userFacing
    /// What this application is reviewed against. Empty means the profile's preset.
    var requirements: String = ""

    var effectiveRequirements: String {
        let own = requirements.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? profile.presetRequirements : own
    }
}

/// A saved login in the macOS Keychain store of the browser (host and user name). A scenario never holds a password (DEC-014).
struct QALoginReference: Codable, Equatable, Hashable, Sendable {
    var host: String
    var username: String
}

struct QAActor: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    /// The application this player uses, unless a step says otherwise.
    var app: String? = nil
    var login: QALoginReference? = nil
    /// Preparation creates a test account for this actor where the target allows it (REQ-002).
    var createTestAccount: Bool = false
}

enum QANodeKind: String, Codable, CaseIterable, Sendable {
    /// An actor does something, written in words.
    case action
    /// What must hold at this point.
    case check
    /// A fork: a different action or option than the main line.
    case alternative
    /// A failure the scenario expects to be able to meet (an error, a timeout).
    case failure
}

/// Whether doing a step changes data in the target. Unknown counts as changing it where it matters (production).
enum QADataChange: String, Codable, Sendable {
    case yes
    case no
    case unknown
}

enum QAConditionKind: String, Codable, CaseIterable {
    case state
    case data
    case networkFault
    case delay
}

/// A network fault the actor's page is made to show: matching requests fail, wait or answer with a status.
struct QAFault: Codable, Equatable {
    static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
    enum Mode: String, Codable {
        case fail
        case delay
        case status
    }
    var urlPattern: String
    var mode: Mode
    var status: Int? = nil
    var milliseconds: Int? = nil
    /// Nil preserves existing scenarios: every matching request is affected.
    var method: String? = nil
}

/// What a branch needs to be true before it can be executed (DEC-011): how preparation brings it about and how that is confirmed.
struct QACondition: Codable, Equatable {
    var kind: QAConditionKind
    var establish: String
    var verify: String
    var fault: QAFault? = nil
    /// A person brings this about before the check (restoring a snapshot, seeding a database, anything the application's own pages cannot do);
    /// MarkView asks them to confirm it and does not try itself. Absent in older files.
    var manual: Bool? = nil
    var isManual: Bool { manual == true && kind != .networkFault && kind != .delay }

    /// A fault injected into the actor's own page leaves nothing in the target; any other condition may.
    var changesData: QADataChange { kind == .networkFault || kind == .delay ? .no : .unknown }
}

struct QANode: Codable, Equatable, Identifiable {
    var id: String
    var kind: QANodeKind
    var title: String
    /// The instruction for an action, the expectation for a check, the reason for an alternative or a failure.
    var detail: String = ""
    var actor: String? = nil
    /// The application the step happens in, when it is not the actor's own.
    var app: String? = nil
    var changesData: QADataChange = .unknown
    var condition: QACondition? = nil
    /// Executable request and deterministic response checks for HTTP API scenarios.
    var api: QAAPIRequest? = nil
}

struct QAEdge: Codable, Equatable, Hashable {
    var from: String
    var to: String
    var label: String? = nil
}

/// One line from the start to a step with nothing after it. A run checks the branches the person selected, each on its own (DEC-003).
struct QABranch: Equatable, Hashable, Identifiable {
    var nodes: [String]
    var id: String { nodes.joined(separator: ">") }
}

struct QABranchEnumeration: Equatable {
    var branches: [QABranch]
    /// True when the scenario has more branches than were listed.
    var truncated: Bool
}

struct QAProblem: Equatable {
    enum Kind: String {
        case badID
        case duplicateNode
        case duplicateActor
        case noApp
        case duplicateApp
        case unknownApp
        case ambiguousApp
        case emptyTitle
        case missingExpectation
        case invalidAPI
        case missingStart
        case unknownNode
        case unreachableNode
        case cycle
        case noActor
        case unknownActor
        case ambiguousActor
        case incompleteCondition
        case noTarget
        case incompleteTarget
        case selectionGone
    }
    var kind: Kind
    var subject: String
    var message: String
}

/// Answers supplied during scenario discovery, retained separately from the original request.
struct QAClarification: Codable, Equatable {
    var question: String
    var answer: String
}

struct QAScenario: Codable, Equatable, Identifiable {
    static let currentSchema = 1

    var schema: Int = QAScenario.currentSchema
    var id: String
    var title: String
    /// What the person wanted to test, in their words.
    var goal: String
    var summary: String? = nil
    var summarySource: String? = nil
    var clarifications: [QAClarification]? = nil
    /// One scenario targets web, native macOS or HTTP API applications; surface kinds are never mixed (DEC-007).
    var appKind: QAAppKind
    var apps: [QAApp] = []
    var targets: [QATarget] = []
    var actors: [QAActor] = []
    /// How the application is brought to the state every selected check starts from, and how that is confirmed (REQ-003). Nil means the
    /// application as it is once the players have signed in.
    var baseline: QACondition? = nil
    var nodes: [QANode] = []
    var edges: [QAEdge] = []
    var start: String? = nil
    /// The branches the person chose to test, by branch id.
    var selected: [String] = []
    var created: Date
    var updated: Date

    // MARK: Lookup

    func node(_ id: String) -> QANode? { nodes.first { $0.id == id } }

    func target(_ id: String) -> QATarget? { targets.first { $0.id == id } }

    /// The actor a step belongs to; a scenario with one actor needs no name on its steps.
    func actorID(of node: QANode) -> String? {
        if let actor = node.actor { return actor }
        return actors.count == 1 ? actors[0].id : nil
    }

    /// The application a step happens in: its own, else its actor's, else the only application there is.
    func appID(of node: QANode) -> String? {
        if let app = node.app { return app }
        if let actor = actorID(of: node), let app = actors.first(where: { $0.id == actor })?.app { return app }
        return apps.count == 1 ? apps[0].id : nil
    }

    func app(_ id: String) -> QAApp? { apps.first { $0.id == id } }

    /// The applications a branch uses, in order of first appearance.
    func apps(in branch: QABranch) -> [String] {
        var seen: [String] = []
        for id in branch.nodes {
            if let node = node(id), let app = appID(of: node), !seen.contains(app) { seen.append(app) }
        }
        return seen
    }

    // MARK: Branches

    /// Every branch from the start, in the order the edges are written. Edges back to a step already on the line are not followed, so a
    /// cycle ends a line instead of looping (and is reported by `problems`).
    func enumerateBranches(limit: Int = 500) -> QABranchEnumeration {
        let known = Set(nodes.map(\.id))
        guard let start, known.contains(start) else { return QABranchEnumeration(branches: [], truncated: false) }
        var next: [String: [String]] = [:]
        for edge in edges where known.contains(edge.from) && known.contains(edge.to) {
            if !(next[edge.from] ?? []).contains(edge.to) { next[edge.from, default: []].append(edge.to) }
        }
        var branches: [QABranch] = []
        var truncated = false
        var line: [String] = []
        var onLine = Set<String>()
        func walk(_ id: String) {
            if truncated { return }
            line.append(id)
            onLine.insert(id)
            let children = (next[id] ?? []).filter { !onLine.contains($0) }
            if children.isEmpty {
                if branches.count >= limit { truncated = true } else { branches.append(QABranch(nodes: line)) }
            } else {
                for child in children { walk(child) }
            }
            line.removeLast()
            onLine.remove(id)
        }
        walk(start)
        return QABranchEnumeration(branches: branches, truncated: truncated)
    }

    /// The selected branches that still exist, and the ids of those that no longer do (an edit removed their line).
    func selectedBranches() -> (found: [QABranch], gone: [String]) {
        let all = enumerateBranches()
        let byID = Dictionary(all.branches.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var found: [QABranch] = []
        var gone: [String] = []
        for id in selected {
            if let branch = byID[id] { found.append(branch) } else { gone.append(id) }
        }
        return (found, gone)
    }

    /// The conditions along a branch, in order: what preparation has to establish before the branch runs (DEC-011).
    func conditions(of branch: QABranch) -> [(node: String, condition: QACondition)] {
        branch.nodes.compactMap { id in node(id)?.condition.map { (id, $0) } }
    }

    /// The actors a branch uses, in order of first appearance.
    func actors(in branch: QABranch) -> [String] {
        var seen: [String] = []
        for id in branch.nodes {
            if let node = node(id), let actor = actorID(of: node), !seen.contains(actor) { seen.append(actor) }
        }
        return seen
    }

    /// A short name for a branch: the alternatives and failures it takes, or the main line.
    func label(of branch: QABranch) -> String {
        let taken = branch.nodes.compactMap { id -> String? in
            guard let node = node(id), node.kind == .alternative || node.kind == .failure else { return nil }
            return node.title
        }
        return taken.isEmpty ? "Main line" : taken.joined(separator: ", ")
    }

    /// Names the paths using the choices that differ within this run. Shared setup and success
    /// choices do not hide the meaningful distinction between branches in a narrow result panel.
    func displayLabels(for branches: [QABranch]) -> [String: String] {
        let outgoing = Dictionary(grouping: edges, by: \.from)
        let paths = branches.map { choices(along: $0, outgoing: outgoing) }
        let validPaths = zip(branches, paths).compactMap { branch, path in branch.nodes.allSatisfy { node($0) != nil } ? path : nil }
        let shared = validPaths.count > 1 ? validPaths.dropFirst().reduce(Set(validPaths.first ?? [])) { $0.intersection($1) } : []
        let names = zip(branches, paths).map { branch, path -> String in
            guard branch.nodes.allSatisfy({ node($0) != nil }) else { return branch.id }
            let distinct = path.filter { !shared.contains($0) }
            return distinct.isEmpty ? label(of: branch) : distinct.joined(separator: " · ")
        }
        return QAScenario.numbered(names, of: branches)
    }

    /// What a branch takes at each fork it passes, without repeats.
    private func choices(along branch: QABranch, outgoing: [String: [QAEdge]]) -> [String] {
        var result: [String] = []
        for (from, to) in zip(branch.nodes, branch.nodes.dropFirst()) {
            let options = outgoing[from] ?? []
            guard Set(options.map(\.to)).count > 1, let edge = options.first(where: { $0.to == to }) else { continue }
            let text = edge.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let choice = text.isEmpty ? (node(to)?.title ?? to) : text
            if !choice.isEmpty && !result.contains(choice) { result.append(choice) }
        }
        return result
    }

    /// Branch id to name; branches that would share a name are numbered.
    private static func numbered(_ names: [String], of branches: [QABranch]) -> [String: String] {
        let counts = Dictionary(grouping: names, by: { $0 }).mapValues(\.count)
        var seen: [String: Int] = [:]
        var result: [String: String] = [:]
        for (branch, name) in zip(branches, names) {
            let number = (seen[name] ?? 0) + 1
            seen[name] = number
            result[branch.id] = counts[name, default: 0] > 1 ? "\(name) (\(number))" : name
        }
        return result
    }
}
