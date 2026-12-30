import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Where UI Studio keeps its files (§10.3): all of them in `.dde/studio/`, which carries its own `.gitignore` so large pictures
/// never enter Git automatically. The environment, the scenarios, the feature packages and the screens lived in
/// `.markview/studio/` before the project's files came together in `.dde` (`ProjectPaths.adoptLegacyFolder`).
enum StudioStore {
    static func localFolder(_ root: URL) -> URL { ProjectPaths.studioFolder(root) }
    static func environmentURL(_ root: URL) -> URL { localFolder(root).appendingPathComponent("environment.json") }
    static func scenariosFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("scenarios", isDirectory: true) }
    static func packagesFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("packages", isDirectory: true) }
    /// The project-relative paths of the environment and of a scenario, as a prompt or a check names them.
    static let environmentPath = ProjectPaths.studioRelativePath + "/environment.json"
    static func scenarioPath(_ id: String) -> String { ProjectPaths.studioRelativePath + "/scenarios/\(safeID(id)).json" }
    /// The application's screens and what is prepared for each (REQ-021). The first application of a project (its folder `.`) has
    /// `screens.json`; another application folder of the same project has its own file.
    static func screensURL(_ root: URL, appFolder: String) -> URL {
        let folder = appFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/."))
        return localFolder(root).appendingPathComponent(folder.isEmpty ? "screens.json" : "screens-\(safeID(folder)).json")
    }

    static func historyURL(_ root: URL) -> URL { localFolder(root).appendingPathComponent("history.json") }
    static func capturesFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("captures", isDirectory: true) }
    static func capturesURL(_ root: URL) -> URL { localFolder(root).appendingPathComponent("captures.json") }
    static func selectionFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("selection", isDirectory: true) }
    /// The images a person attached to requests (REQ-005): `<8 hex digits>.png`, kept with the turn that sent them.
    static func attachmentsFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("attachments", isDirectory: true) }
    /// The project-relative form of `attachmentsFolder`, as a turn records and a prompt names an attached image.
    static let attachmentsPath = ProjectPaths.studioAttachmentsRelativePath
    /// Whether `path` is a project-relative path of a saved attachment. A turn read from `history.json` may name anything, so
    /// only these reach a prompt or the assistant's image list.
    static func isAttachmentPath(_ path: String) -> Bool {
        guard path.hasPrefix(attachmentsPath + "/"), path.hasSuffix(".png") else { return false }
        let stem = path.dropFirst(attachmentsPath.count + 1).dropLast(4)
        return !stem.isEmpty && stem.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
    static func logURL(_ root: URL) -> URL { localFolder(root).appendingPathComponent("session.log") }
    static func activeScenarioURL(_ root: URL) -> URL { localFolder(root).appendingPathComponent("active-scenario.json") }
    /// The pull requests the changes are collected in (DEC-018): the person's own state of this checkout.
    static func handoffURL(_ root: URL) -> URL { localFolder(root).appendingPathComponent("handoff.json") }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Creates `.dde/studio/` with a `.gitignore` that ignores everything in it.
    static func prepareLocalFolder(_ root: URL) {
        let folder = localFolder(root)
        let ignore = folder.appendingPathComponent(".gitignore")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: ignore.path) {
                try AtomicFile.write("# UI Studio session data: history, captures and selection pictures stay out of Git.\n*\n", to: ignore)
            }
        } catch {
            // Each file's own save creates the folder it needs and reports its failure to whoever saves.
            AppLog.store.error("UIStudio: the session data folder could not be prepared: \(error.localizedDescription)")
        }
    }

    /// Reads a file of `.dde/studio/`. A file that cannot be read, or that a newer MarkView wrote
    /// (`version`), is logged and left as it is; the next save copies the first to a dated backup and refuses to replace the second
    /// (`PlainJSONFile`).
    static func load<T: Decodable>(_ type: T.Type, from url: URL, version: PlainJSONFile.VersionField? = nil) -> T? {
        PlainJSONFile.read(type, from: url, using: decoder, version: version, owner: "UIStudio").value
    }

    static func save<T: Codable>(_ value: T, to url: URL, version: PlainJSONFile.VersionField? = nil) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PlainJSONFile.write(encoder.encode(value), replacing: T.self, at: url,
                                checking: .init(decoder: decoder, version: version), owner: "UIStudio")
    }

    private static let screenBookVersion = PlainJSONFile.VersionField("version", supported: StudioScreenBook.currentVersion)
    private static let environmentVersion = PlainJSONFile.VersionField("schemaVersion", supported: StudioEnvironmentSpec.currentSchemaVersion)

    /// The scenario a session ended on, so that the next one opens on it and the data asked for is still there (BUG-087). It is the
    /// person's own state, kept with the session data (never committed), not with the team's scenarios.
    private struct ActiveScenario: Codable { var id: String }

    /// Reads a file of `.dde/studio/` (the session's own data, never committed). A file that cannot be read is logged and left as it
    /// is; the next save copies it to a backup first (`SchemaVersionedStore`).
    private static func loadLocal<T: Codable>(_ type: T.Type, from url: URL) -> T? {
        let result = SchemaVersionedStore<T>().load(from: url)
        result.logProblem("UIStudio")
        return result.value
    }

    private static func saveLocal<T: Codable>(_ value: T, to url: URL, root: URL) throws {
        prepareLocalFolder(root)
        try SchemaVersionedStore<T>().save(value, to: url)
    }

    static func loadActiveScenarioID(_ root: URL) -> String? { loadLocal(ActiveScenario.self, from: activeScenarioURL(root))?.id }
    static func saveActiveScenarioID(_ id: String, root: URL) {
        do {
            try saveLocal(ActiveScenario(id: id), to: activeScenarioURL(root), root: root)
        } catch {
            // The next open starts on the scenario saved before, or on the built-in one.
            AppLog.store.error("UIStudio: the active scenario could not be saved: \(error.localizedDescription)")
        }
    }

    static func loadHandoff(_ root: URL) -> [StudioHandoffRecord] { loadLocal([StudioHandoffRecord].self, from: handoffURL(root)) ?? [] }
    static func saveHandoff(_ records: [StudioHandoffRecord], root: URL) {
        do {
            try saveLocal(records, to: handoffURL(root), root: root)
        } catch {
            // The pull request is found again by the next change only while its record is kept: say that it was not.
            AppLog.store.error("UIStudio: the pull request of the session could not be saved: \(error.localizedDescription)")
        }
    }

    static func loadScreenBook(_ root: URL, appFolder: String) -> StudioScreenBook? {
        load(StudioScreenBook.self, from: screensURL(root, appFolder: appFolder), version: screenBookVersion)
    }
    static func saveScreenBook(_ book: StudioScreenBook, root: URL) throws {
        try save(book, to: screensURL(root, appFolder: book.appFolder), version: screenBookVersion)
    }

    static func loadEnvironment(_ root: URL) -> StudioEnvironmentSpec? {
        load(StudioEnvironmentSpec.self, from: environmentURL(root), version: environmentVersion)
    }
    static func saveEnvironment(_ spec: StudioEnvironmentSpec, root: URL) throws {
        try save(spec, to: environmentURL(root), version: environmentVersion)
    }

    /// A scenario id is a file name: letters, digits and dashes.
    static func safeID(_ text: String) -> String {
        let slug = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce(into: "") { result, character in
            if character == "-" && result.hasSuffix("-") { return }
            result.append(character)
        }.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String((slug.isEmpty ? "scenario" : slug).prefix(60))
    }

    static func loadScenarios(_ root: URL) -> [StudioScenario] {
        let files = (try? FileManager.default.contentsOfDirectory(at: scenariosFolder(root), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { load(StudioScenario.self, from: $0) }
            .sorted { ($0.kind.sortOrder, $0.name) < ($1.kind.sortOrder, $1.name) }
    }

    static func saveScenario(_ scenario: StudioScenario, root: URL) throws {
        try save(scenario, to: scenariosFolder(root).appendingPathComponent(safeID(scenario.id) + ".json"))
    }

    static func deleteScenario(_ id: String, root: URL) {
        do {
            try FileManager.default.removeItem(at: scenariosFolder(root).appendingPathComponent(safeID(id) + ".json"))
        } catch {
            // The list is read from disk again, so a file that stayed is still shown.
            AppLog.store.error("UIStudio: a scenario could not be deleted: \(error.localizedDescription)")
        }
    }

    static func loadHistory(_ root: URL) -> [StudioOperation] { loadLocal([StudioOperation].self, from: historyURL(root)) ?? [] }
    static func saveHistory(_ history: [StudioOperation], root: URL) throws {
        try saveLocal(history, to: historyURL(root), root: root)
    }

    static func loadCaptures(_ root: URL) -> [StudioCapture] { loadLocal([StudioCapture].self, from: capturesURL(root)) ?? [] }
    static func saveCaptures(_ captures: [StudioCapture], root: URL) throws {
        try saveLocal(captures, to: capturesURL(root), root: root)
    }

    static func loadPackages(_ root: URL) -> [StudioPackage] {
        let files = (try? FileManager.default.contentsOfDirectory(at: packagesFolder(root), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { load(StudioPackage.self, from: $0) }.sorted { $0.created > $1.created }
    }

    static func savePackage(_ package: StudioPackage, root: URL) throws {
        try save(package, to: packagesFolder(root).appendingPathComponent(safeID(package.id) + ".json"))
    }
}

extension StudioScenario.Kind {
    var sortOrder: Int { Self.allCases.firstIndex(of: self) ?? 99 }
    var title: String {
        switch self {
        case .populated: return "Populated"
        case .empty: return "Empty"
        case .loading: return "Loading"
        case .error: return "Error"
        case .detail: return "Detail"
        case .editing: return "Editing"
        case .custom: return "Custom"
        }
    }
}

/// Whether a saved scenario still fits the environment's contracts (SCN-04): a changed contract marks it incompatible
/// and only an explicit update changes its baseline.
enum StudioScenarioCompatibility {
    /// The contracts a scenario depends on: the definitions of the entities its data holds and of the rules it overrides.
    static func fingerprint(_ scenario: StudioScenario, spec: StudioEnvironmentSpec) -> String {
        let data = scenario.data ?? spec.seed
        var text = ""
        for name in data.keys.sorted() {
            guard let entity = spec.entity(name) else { text += "entity:\(name):missing\n"; continue }
            text += "entity:\(name):\(entity.idField):" + entity.fields.sorted { $0.name < $1.name }
                .map { "\($0.name)/\($0.type)/\($0.required)/\(($0.enumValues ?? []).joined(separator: "|"))/\($0.references ?? "")" }
                .joined(separator: ",") + "\n"
        }
        for override in scenario.overrides {
            let rule = spec.rules.first { rule in
                override.ruleId.map { $0 == rule.id } ?? (override.method?.uppercased() == rule.method.uppercased() && override.path == rule.path)
            }
            text += "override:\(override.ruleId ?? "\(override.method ?? "") \(override.path ?? "")"):"
                + (rule.map { "\($0.method) \($0.path) \($0.operation.rawValue) \($0.entity ?? "")" } ?? "missing") + "\n"
        }
        return StudioHash.sha256(text)
    }

    /// Whether the contracts the scenario was saved against are still the environment's. The records inside are not judged here: a
    /// seed that breaks its own entity is a problem of the environment, not a sign that a scenario made just now has gone stale.
    static func isCurrent(_ scenario: StudioScenario, spec: StudioEnvironmentSpec) -> Bool {
        scenario.contractFingerprint.isEmpty || scenario.contractFingerprint == fingerprint(scenario, spec: spec)
    }

    /// Why the scenario no longer fits; empty when it does.
    static func problems(_ scenario: StudioScenario, spec: StudioEnvironmentSpec) -> [String] {
        var problems: [String] = []
        if !isCurrent(scenario, spec: spec) {
            problems.append("The contracts this scenario was saved against changed.")
        }
        let data = scenario.data ?? spec.seed
        for (name, records) in data {
            guard let entity = spec.entity(name) else { problems.append("Entity \(name) is no longer defined."); continue }
            for record in records { problems += StudioValidator.problems(record: record, entity: entity, state: data, spec: spec) }
        }
        for override in scenario.overrides {
            let found = spec.rules.contains { rule in
                override.ruleId.map { $0 == rule.id } ?? (override.method?.uppercased() == rule.method.uppercased() && override.path == rule.path)
            }
            if !found { problems.append("The override of \(override.ruleId ?? override.path ?? "a rule") names a rule that no longer exists.") }
        }
        return problems
    }

    /// The explicit "Update scenario" (SCN-04): records of removed entities are dropped, missing required fields get empty
    /// values of their type, overrides of removed rules are dropped. Returns the scenario and what changed, in words.
    static func updated(_ scenario: StudioScenario, spec: StudioEnvironmentSpec) -> (StudioScenario, [String]) {
        var next = scenario
        var notes: [String] = []
        if let data = scenario.data { next.data = migrated(data, spec: spec, notes: &notes) }
        let kept = scenario.overrides.filter { override in
            spec.rules.contains { rule in
                override.ruleId.map { $0 == rule.id } ?? (override.method?.uppercased() == rule.method.uppercased() && override.path == rule.path)
            }
        }
        if kept.count != scenario.overrides.count { notes.append("Dropped \(scenario.overrides.count - kept.count) overrides of removed rules.") }
        next.overrides = kept
        next.revision += 1
        next.updated = Date()
        next.contractFingerprint = fingerprint(next, spec: spec)
        return (next, notes)
    }

    /// The records as the entities are defined now.
    private static func migrated(_ data: [String: [StudioJSON]], spec: StudioEnvironmentSpec,
                                 notes: inout [String]) -> [String: [StudioJSON]] {
        var data = data
        for name in data.keys.sorted() {
            guard let entity = spec.entity(name) else {
                notes.append("Dropped \(data[name]?.count ?? 0) records of \(name), which is no longer defined.")
                data[name] = nil
                continue
            }
            data[name] = data[name]?.map { filled($0, of: entity, notes: &notes) }
        }
        return data
    }

    /// The record with every required field it lacks given an empty value of its type.
    private static func filled(_ record: StudioJSON, of entity: StudioEntity, notes: inout [String]) -> StudioJSON {
        guard var fields = record.objectValue else { return record }
        for field in entity.fields where field.required && (fields[field.name] == nil || fields[field.name]?.isNull == true) {
            fields[field.name] = defaultValue(field)
            notes.append("\(entity.name) \(record[entity.idField]?.identityKey ?? "?"): filled the new required field \(field.name).")
        }
        return .object(fields)
    }

    static func defaultValue(_ field: StudioField) -> StudioJSON {
        if let first = field.enumValues?.first { return .string(first) }
        switch field.type {
        case "integer", "number": return .number(0)
        case "boolean": return .bool(false)
        case "array": return .array([])
        case "object": return .object([:])
        default: return .string("")
        }
    }

    /// The built-in states of a project (REQ-005): populated, empty, loading and error, made of the environment's list
    /// rules without touching the application's code (SCN-03).
    static func presets(spec: StudioEnvironmentSpec, base: StudioScenario) -> [StudioScenario] {
        let lists = spec.rules.filter { $0.operation == .list }
        func make(_ kind: StudioScenario.Kind, _ overrides: [StudioOverride]) -> StudioScenario {
            var scenario = base
            scenario.id = "builtin-" + kind.rawValue
            scenario.name = kind.title
            scenario.kind = kind
            scenario.overrides = overrides
            scenario.data = nil
            scenario.steps = []
            scenario.contractFingerprint = fingerprint(scenario, spec: spec)
            return scenario
        }
        var result = [make(.populated, [])]
        guard !lists.isEmpty else { return result }
        result.append(make(.empty, lists.map { StudioOverride(ruleId: $0.id, empty: true) }))
        result.append(make(.loading, lists.map { StudioOverride(ruleId: $0.id, hang: true) }))
        result.append(make(.error, lists.map { StudioOverride(ruleId: $0.id, status: 500, body: .object(["error": .string("Simulated server error")])) }))
        return result
    }
}
