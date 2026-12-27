import Foundation

// The records of UI Studio (feature "MarkView UI Studio"): the environment a session simulates, the scenarios it restores,
// the operations it applies to the project's sources and the captures it compares. Reusable configuration (environment and
// scenarios) is written to `.markview/studio/` and may be committed; session state, history and captures stay in `.dde/studio/`.

/// Where a session is (REQ-001): `ready` means the target scenario loaded and its required dependencies are provided;
/// `degraded` means the interface is partly available (unknown or unsupported requests, a stale preview, a stand-in in use).
enum StudioSessionState: String, Codable, CaseIterable, Sendable {
    case analyzing, preparing, starting, ready, degraded, failed, stopped
    /// The project has nothing UI Studio can open: not a failure of anything (BUG-159).
    case noApplication

    var title: String {
        switch self {
        case .analyzing: return "Analyzing"
        case .preparing: return "Preparing"
        case .starting: return "Starting"
        case .ready: return "Ready"
        case .degraded: return "Degraded"
        case .failed: return "Failed"
        case .stopped: return "Stopped"
        case .noApplication: return "No web application"
        }
    }
}

/// What a contract was inferred from (ENV-02, ENV-03): a TypeScript type alone is never a guarantee of the real format.
struct StudioEvidence: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case contract, type, test, example, observation, assumption }
    var kind: Kind
    var detail: String
}

/// One dependency of the application and how the session provides it.
struct StudioDependency: Codable, Hashable, Identifiable, Sendable {
    enum Mode: String, Codable, Sendable {
        /// Answered by registered simulation rules.
        case simulated
        /// Reaches a local resource or an address the user allowed explicitly.
        case allowed
        /// Outside the first release (GraphQL, WebSocket, Electron preload/IPC, server rendering…).
        case unsupported
        /// Seen but not yet answered: preparation failed, timed out or was cancelled.
        case unresolved
    }
    /// The contract key, e.g. `GET /api/projects/:id`, or a name such as `electron:window.api.load`.
    var id: String
    var mode: Mode
    var note: String
    var evidence: [StudioEvidence] = []
}

/// A field of a simulated entity, checked when rules and records are validated (SIM-06).
struct StudioField: Codable, Hashable, Sendable {
    var name: String
    /// string, integer, number, boolean, object, array.
    var type: String
    var required: Bool = false
    var enumValues: [String]? = nil
    /// The entity this field points at (a foreign key such as `projectId`).
    var references: String? = nil
}

/// A collection of the shared state: lists, details and writes of one kind of record read the same records (SIM-02).
struct StudioEntity: Codable, Hashable, Sendable {
    var name: String
    var idField: String = "id"
    var fields: [StudioField] = []
}

/// Related records attached to a detail answer: `tasks` of a project are the `tasks` whose `projectId` is the project's id.
struct StudioInclude: Codable, Hashable, Sendable {
    var field: String
    var entity: String
    var foreignKey: String
}

/// A fixed answer of a `respond` rule or of an override.
struct StudioFixedResponse: Codable, Hashable, Sendable {
    var status: Int
    var body: StudioJSON?
    var headers: [String: String]? = nil
}

/// A registered simulation rule: a declarative operation on the state (§6.2), never code written by an agent.
struct StudioRule: Codable, Hashable, Identifiable, Sendable {
    enum Operation: String, Codable, CaseIterable, Sendable {
        case list, get, create, update, delete, respond
        /// The test user of the scenario's role (ENV-05): `/api/me`, `/auth/session`.
        case session
        /// One stored JSON document the application reads and saves as a whole, such as settings, preferences or a profile.
        /// GET reads it, PUT and POST replace it, PATCH merges into it (JSON merge patch), DELETE resets it to the seed.
        /// `documentAction` overrides what the method means. The key is the path parameter `idParam` (default `id`), or
        /// `default` without one.
        case document
    }
    /// What a `document` rule does when its method alone does not say it: `resetDocument(keys)` is a PUT that resets.
    enum DocumentAction: String, Codable, CaseIterable, Sendable { case read, replace, merge, reset }
    enum Origin: String, Codable, Sendable { case project, agent, user }

    var id: String
    var method: String
    /// `/api/projects/:id`; a full URL (`https://api.example.com/v1/items`) for another origin; `*` matches the rest.
    var path: String
    var operation: Operation
    var entity: String? = nil
    /// The path parameter holding the record id (default `id`).
    var idParam: String? = nil
    /// A list wrapped in an object: `{ "items": [...] }`.
    var envelope: String? = nil
    /// Query parameters a list filters on by equality (`?status=open`).
    var filters: [String]? = nil
    var include: [StudioInclude]? = nil
    var response: StudioFixedResponse? = nil
    /// The success status when it is not the operation's usual one.
    var status: Int? = nil
    /// A `document` rule's action when it is not the method's usual one.
    var documentAction: DocumentAction? = nil
    var evidence: [StudioEvidence] = []
    var origin: Origin = .agent
    var version: Int = 1
}

/// Everything a session simulates for the project, reusable across sessions (EnvironmentSpec, §10.1).
struct StudioEnvironmentSpec: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    var schemaVersion = StudioEnvironmentSpec.currentSchemaVersion
    var entities: [StudioEntity] = []
    var rules: [StudioRule] = []
    /// The records every scenario starts from unless it brings its own.
    var seed: [String: [StudioJSON]] = [:]
    /// Requests the application may make for real: patterns such as `https://fonts.googleapis.com/*` or `/locales/*`.
    var allowedRequests: [String] = []
    /// Field names whose values never reach the model, the logs or exported evidence (§11).
    var confidentialFields: [String] = StudioRedactor.defaultConfidentialFields
    var dependencies: [StudioDependency] = []
    var updated: Date? = nil
    /// Cookies and localStorage entries set again after every restore (REQ-008). Optional, so that environments saved
    /// before it still load.
    var keptBrowserData: StudioKeptBrowserData? = nil
    /// Service addresses of the development server and whether each is simulated or real (REQ-007). Optional, so files
    /// written before it still decode.
    var serverConnections: [StudioServerConnection]? = nil
    /// Secret variables the person keeps real when MarkView starts the server; the others get test values (REQ-007).
    var keptSecrets: [String]? = nil
    /// Routes whose server requests were prepared ahead of the page (BUG-074), so that happens once per project, not once
    /// per session. Optional, so files written before it still decode.
    var preparedRoutes: [String]? = nil
    /// The application's map (REQ-014): its services, endpoint groups and how far their preparation got, so a completed map
    /// is not redone and an interrupted one resumes. Optional, so files written before it still decode; a damaged map reads
    /// as none (UIStudioEnvironmentMap.swift).
    var map: StudioEnvironmentMap? = nil
    /// The application role of the built-in scenarios' test user (REQ-014), when the application does not know the default
    /// `member`: the ordinary role the map found in the code. Optional, so files written before it still decode.
    var testUserRole: String? = nil
    /// Simulated WebSocket, server-sent event and Socket.IO channels (REQ-015). Optional, so older files still decode;
    /// a damaged channel is read leniently and ignored.
    var channels: [StudioChannel]? = nil
    /// Simulated GraphQL operations (REQ-015). Optional, like `channels`.
    var graphQL: [StudioGraphQLOperation]? = nil
    /// Whether page errors are repaired without a click (REQ-020, DEC-013). Optional, so older files still decode; absent = on.
    var autoRepair: Bool? = nil

    var repairsAutomatically: Bool { autoRepair ?? true }
    /// Whether the application's main screens are prepared ahead, in the background, as scenarios (REQ-021). Optional; absent = on.
    var prepareScreens: Bool? = nil

    var preparesScreens: Bool { prepareScreens ?? true }
    /// How the application's transport wraps what the simulator generates from state (DEC-015). Optional, so older files still
    /// decode; absent = not looked at yet (a one-time review of the environment fills it, an empty list meaning "none").
    var envelopes: [StudioEnvelope]? = nil
    /// The application's test database (DEC-016): how its tables are made and what it is filled with. Optional, so older
    /// files still decode.
    var database: StudioTestDatabase? = nil

    func entity(_ name: String) -> StudioEntity? { entities.first { $0.name == name } }

    /// The envelope that answers `path` (a rule's path): the usable one with the longest matching prefix.
    func envelope(forPath path: String) -> StudioEnvelope? {
        (envelopes ?? []).filter { $0.isUsable && path.hasPrefix($0.prefix) }.max { $0.prefix.count < $1.prefix.count }
    }
}

/// How an application's transport wraps every answer, which no single rule can say: `{ok:true,result:X}` on success and
/// `{ok:false,error:{code,message}}` on failure (an Electron IPC bridge, an RPC-style `/api/<method>`). It wraps only what the
/// simulator generates from state (list, get, create, update, delete, session, a document without a template). A fixed
/// (`respond`) answer and a scenario's override are written as the application sees them and stay as they are (DEC-015).
struct StudioEnvelope: Codable, Hashable, Sendable {
    /// Rules whose path starts with it: `http://electron.ipc/` or `/api/`.
    var prefix: String
    /// The key the body goes under (`result`). A rule whose own `envelope` is this key already holds its list there: only the
    /// fields are added, so the body is never wrapped twice.
    var resultKey: String
    /// Fields beside it on success (`{"ok": true}`).
    var successFields: [String: StudioJSON]
    /// The body of a failed answer; `{{status}}` and `{{message}}` are filled in. Nil keeps the plain error body.
    var failure: StudioJSON?

    init(prefix: String, resultKey: String, successFields: [String: StudioJSON] = [:], failure: StudioJSON? = nil) {
        self.prefix = prefix
        self.resultKey = resultKey
        self.successFields = successFields
        self.failure = failure
    }

    enum CodingKeys: String, CodingKey { case prefix, resultKey, successFields, failure }

    /// Lenient: a hand-edited or damaged envelope must not make environment.json unreadable; one without a prefix or a key is
    /// not usable and is ignored.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        prefix = (try? container.decode(String.self, forKey: .prefix)) ?? ""
        resultKey = (try? container.decode(String.self, forKey: .resultKey)) ?? ""
        successFields = (try? container.decode([String: StudioJSON].self, forKey: .successFields)) ?? [:]
        failure = try? container.decode(StudioJSON.self, forKey: .failure)
    }

    var isUsable: Bool { !prefix.isEmpty && !resultKey.isEmpty }
}

/// The identity of the code a preview or capture was built from: the commit, the uncommitted changes and the unsaved
/// editor buffers (§10.1: a commit SHA alone is not enough).
struct StudioRevision: Codable, Hashable, Sendable {
    var id: String
    var head: String?
    var changedFiles: Int
    var editorBuffers: Int

    var label: String {
        var text = String(id.prefix(10))
        if let head { text += " (\(head.prefix(7))" + (changedFiles > 0 ? " + \(changedFiles) changed" : "") + ")" }
        else if changedFiles > 0 { text += " (\(changedFiles) files)" }
        if editorBuffers > 0 { text += " + \(editorBuffers) unsaved" }
        return text
    }
}

/// One check of an operation's verification.
struct StudioCheck: Codable, Hashable, Sendable {
    var name: String
    var passed: Bool
    var detail: String = ""
}

extension StudioOperation {
    /// What an applied change is (REQ-012, DEC-008), as the assistant classified it: a repair of something broken (an
    /// overlap, wrong text, an error) is filed as a bug; a new or different look or behaviour is a requirement of the
    /// conversation's feature. Lenient: a value this version does not know reads as a change.
    enum ChangeKind: String, Codable, CaseIterable, Sendable {
        case repair, change

        init(from decoder: Decoder) throws {
            self = Self(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .change
        }
    }

    /// Where an applied change is recorded (REQ-012): a requirement of the conversation's feature or a bug report linked
    /// to it, written through the project's feature store.
    struct Tracking: Codable, Hashable, Sendable {
        /// `REQ-003` or `BUG-079`; empty when a damaged entry was read, which counts as not recorded.
        var id = ""
        /// The slug of the conversation's feature.
        var feature = ""
        /// The record's file, relative to the project root.
        var file = ""
        /// The change's before and after pictures, attached to the feature as sources: their ids and their files
        /// (relative to the project root). A switch between requirement and bug reuses them.
        var sources: [String] = []
        var pictures: [String] = []

        var isBug: Bool { id.hasPrefix("BUG-") }
        var isRecorded: Bool { !id.isEmpty && !feature.isEmpty }
    }
}

extension StudioOperation.Tracking {
    /// Lenient, so one damaged entry never fails the whole history: a missing or malformed field is empty.
    init(from decoder: Decoder) throws {
        self.init()
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
        feature = (try? container.decodeIfPresent(String.self, forKey: .feature)) ?? ""
        file = (try? container.decodeIfPresent(String.self, forKey: .file)) ?? ""
        sources = (try? container.decodeIfPresent([String].self, forKey: .sources)) ?? []
        pictures = (try? container.decodeIfPresent([String].self, forKey: .pictures)) ?? []
    }
}

/// One file of an operation: its text before and after, for the patch and for selective undo.
struct StudioFileChange: Codable, Hashable, Sendable {
    var path: String
    /// nil = the file did not exist.
    var before: String?
    var after: String?
}

/// A source-backed destination, including distinct rendered states that share the same route.
struct StudioScreen: Codable, Hashable, Identifiable, Sendable {
    var id: String { name + "\n" + route + "\n" + selector }
    var name: String
    var route: String
    var selector: String
    var description: String
    var instructions: String
    var source: String
    /// One of the application's main screens: prepared ahead of the first click (REQ-021). Optional, so lists saved before it decode.
    var main: Bool? = nil

    /// The route names a family of pages (`/products/<productId>/sources`, `/items/:id`, `/post/{slug}`, `/blog/[id]`), not one page
    /// that can be loaded.
    var hasPlaceholderRoute: Bool {
        route.range(of: #"<[^>]+>|\{[^}]+\}|/:[A-Za-z_]|\[[A-Za-z_.]+\]"#, options: .regularExpression) != nil
    }

    /// The page the check after opening the screen wants: its route, unless the route has a placeholder, which no page has.
    var expectedPath: String? { hasPlaceholderRoute ? nil : route }

    var request: String {
        "Show the application screen \"\(name)\": \(description)\n"
            + "Destination: \(route); visible screen-specific element: \(selector).\n"
            + "Source evidence: \(source)\nPreparation and navigation: \(instructions)\n"
            + "The screen must be visible, not covered by a blocking dialog or notice that the simulated data raises (a pending question, an alert); "
            + "take such a cover away in the scenario unless this screen is that dialog.\n"
            + "Change only the scenario, not the application's source code."
    }
}

/// A question, a source change or a context change made from UI Studio (ChangeSet, §10.1; EDIT-06; REQ-013).
struct StudioOperation: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case question, edit
        /// What the view shows changed, not the code: a new saved scenario derived from the current one (DEC-009).
        case context
    }
    enum Status: String, Codable, Sendable {
        case answered, applied, kept, undone, conflict, failed
        /// The assistant asked what was meant before changing anything.
        case clarification
    }
    enum Scope: String, Codable, CaseIterable, Sendable {
        case recordData = "record-data", instance, sharedComponent = "shared-component", theme, unknown

        var title: String {
            switch self {
            case .recordData: return "Data of one record"
            case .instance: return "This instance only"
            case .sharedComponent: return "Shared component"
            case .theme: return "Shared theme"
            case .unknown: return "Unclear"
            }
        }
    }

    var id: String
    var kind: Kind
    var request: String
    var created = Date()
    var status: Status
    var scope: Scope = .unknown
    var scopeNote = ""
    var answer = ""
    var summary = ""
    /// The assistant's classification of the change and its one-line reason, and where the applied change is recorded
    /// (REQ-012). Optional, so that history saved before them still loads.
    var changeKind: ChangeKind? = nil
    var changeReason: String? = nil
    var tracking: Tracking? = nil
    var question: String? = nil
    var destinationScreen: StudioScreen? = nil
    var options: [String] = []
    var selection: String = ""
    var scenarioId: String? = nil
    var baseRevision: StudioRevision? = nil
    var finalRevision: StudioRevision? = nil
    var files: [StudioFileChange] = []
    var patch = ""
    var checks: [StudioCheck] = []
    var conflict: String? = nil
    var beforeCapture: String? = nil
    var afterCapture: String? = nil
    /// The scenarios and the changes of a context change (REQ-013). Optional, so that history saved before it still loads.
    var context: StudioContextChange? = nil
    /// The images the person attached to the request, as project-relative paths in `.dde/studio/attachments/` (REQ-005).
    /// Optional, so that history saved before them still loads; use `attachedImages`.
    var attachments: [String]? = nil
    var attachedImages: [String] { attachments ?? [] }
}

extension StudioOperation.Kind {
    /// Lenient: a kind this version does not know reads as a question, which nothing undoes or exports, so a history that
    /// holds it still loads.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .question
    }
}

/// What a context change did (REQ-013, DEC-009): the scenario it was made from, the new saved scenario, what changed in
/// words and what could not be done.
struct StudioContextChange: Codable, Hashable, Sendable {
    var previousScenarioId = ""
    var previousScenarioName = ""
    /// The scenario as it was, so that Undo returns to it exactly, also when it was never saved or was changed in memory.
    var previous: StudioScenario? = nil
    /// The new saved scenario; empty when nothing could be changed and no scenario was made.
    var scenarioId = ""
    var scenarioName = ""
    /// The number of records of each entity whose records changed, after and before the change.
    var records: [String: Int] = [:]
    var recordsBefore: [String: Int] = [:]
    /// The new scenario's overrides in words; nil when they did not change, empty when they were all removed.
    var overrides: [String]? = nil
    /// The new route; nil when it did not change.
    var route: String? = nil
    /// The new scenario's restoration steps in words; nil when they did not change, empty when they were all removed.
    var steps: [String]? = nil
    /// Other changes in words: the test user, the clock, the locale, the time zone, the theme.
    var other: [String] = []
    /// What the assistant could not do (an entity no rule serves, a state no step reaches), reported instead of faked.
    var unsupported: [String] = []

    private enum CodingKeys: String, CodingKey {
        case previousScenarioId, previousScenarioName, previous, scenarioId, scenarioName, records, recordsBefore, overrides, route, steps
        case other, unsupported
    }

    var changesAnything: Bool { !records.isEmpty || overrides != nil || route != nil || steps != nil || !other.isEmpty }

    /// What changed, one line per part.
    var lines: [String] {
        var lines: [String] = []
        if !records.isEmpty {
            lines.append("Records: " + records.keys.sorted().map { name in
                "\(name) " + (recordsBefore[name].map { "\($0) → " } ?? "") + "\(records[name] ?? 0)"
            }.joined(separator: ", "))
        }
        if let overrides { lines.append("Overrides: " + (overrides.isEmpty ? "none" : overrides.joined(separator: "; "))) }
        if let route { lines.append("Route: \(route)") }
        if let steps { lines.append("Steps: " + (steps.isEmpty ? "none" : steps.joined(separator: " → "))) }
        return lines + other
    }
}

extension StudioContextChange {
    /// Lenient: a damaged entry keeps what can be read, so the history it is in still loads.
    init(from decoder: Decoder) throws {
        self.init()
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        previousScenarioId = (try? container.decodeIfPresent(String.self, forKey: .previousScenarioId)) ?? ""
        previousScenarioName = (try? container.decodeIfPresent(String.self, forKey: .previousScenarioName)) ?? ""
        previous = (try? container.decodeIfPresent(StudioScenario.self, forKey: .previous)) ?? nil
        scenarioId = (try? container.decodeIfPresent(String.self, forKey: .scenarioId)) ?? ""
        scenarioName = (try? container.decodeIfPresent(String.self, forKey: .scenarioName)) ?? ""
        records = (try? container.decodeIfPresent([String: Int].self, forKey: .records)) ?? [:]
        recordsBefore = (try? container.decodeIfPresent([String: Int].self, forKey: .recordsBefore)) ?? [:]
        overrides = (try? container.decodeIfPresent([String].self, forKey: .overrides)) ?? nil
        route = (try? container.decodeIfPresent(String.self, forKey: .route)) ?? nil
        steps = (try? container.decodeIfPresent([String].self, forKey: .steps)) ?? nil
        other = (try? container.decodeIfPresent([String].self, forKey: .other)) ?? []
        unsupported = (try? container.decodeIfPresent([String].self, forKey: .unsupported)) ?? []
    }
}

/// The rendering conditions of a capture (CAP-02): two captures compare only when these are equal.
struct StudioRendering: Codable, Hashable, Sendable {
    var engine: String
    var os: String
    var viewport: StudioViewport
    var devicePixelRatio: Double
    var fonts: [String]
    var locale: String
    var timeZone: String
    var colorScheme: String
    var animations = "disabled"
}

/// A picture of the preview linked to the code and scenario it shows (Capture, §10.1).
struct StudioCapture: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var label: String
    var file: String
    var created = Date()
    var revision: StudioRevision
    var scenarioId: String
    var scenarioRevision: Int
    var contractFingerprint: String
    var rendering: StudioRendering
    var operationId: String? = nil
}
