import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - System map: the applications, their services and the links between them

extension ArchitectureStore {
    /// The assistant named no application, even when asked twice.
    struct EmptySystemMap: LocalizedError {
        var errorDescription: String? { "The assistant found no application; the previous map was kept." }
    }

    /// Some applications could not be read; the map says nothing about what they reach.
    struct PartialSystemMap: LocalizedError {
        let applications: [String]
        var errorDescription: String? {
            "The links of \(applications.joined(separator: ", ")) are missing: the assistant did not finish reading them."
        }
    }

    /// Applications read at the same time.
    private static let applicationsAtOnce = 6
    private nonisolated static var recordStore: SchemaVersionedStore<SystemMapRecord> { .init() }

    var systemMap: SystemMap? { systemRecord?.map }

    /// The Deployment view with the applications, services and links of the system map it did not draw itself, so every
    /// view of the X-Ray shows the same system.
    nonisolated static func deployment(_ view: ArchView, with system: SystemMap) -> ArchView {
        guard let root = view.nodes.first(where: { $0.kind == "root" }) else { return view }
        // A thing is there for development or tests when it says so itself or stands on a place that does.
        let stages = Dictionary(view.nodes.map { ($0.id, $0.tags?.contains { ["development", "test"].contains($0) } == true) },
                                uniquingKeysWith: { first, _ in first })
        let drawn = view.nodes.map {
            SystemMap.Drawn(id: $0.id, name: $0.name, kind: $0.kind, path: $0.path, tech: $0.tech,
                            staged: stages[$0.id] == true || $0.parent.flatMap { stages[$0] } == true,
                            placed: $0.parent != root.id)
        }
        let overlay = system.overlay(on: drawn, joined: view.edges.map { ($0.source, $0.target) })
        var next = view
        for index in next.nodes.indices {
            let id = next.nodes[index].id
            // The product that provides a store is where the store is.
            if let place = overlay.placements[id] { next.nodes[index].parent = place }
            if overlay.places.contains(id) { (next.nodes[index].kind, next.nodes[index].tags) = ("infra", ["provider"]) }
        }
        next.nodes += overlay.additions.map {
            ArchNode(id: $0.id, parent: $0.parent ?? root.id, kind: $0.kind, name: $0.name, tech: $0.tech,
                     tags: $0.local ? ["local"] : $0.provider ? ["provider"] : nil)
        }
        for index in next.nodes.indices { next.nodes[index].system = overlay.named[next.nodes[index].id] }
        next.edges += overlay.edges.map {
            ArchEdge(source: $0.source, target: $0.target, kind: "uses", label: $0.label, evidence: $0.evidence)
        }
        return next
    }

    /// The code of the project that is part of what runs.
    private nonisolated static func sourceFiles(_ root: URL) -> [String] {
        ArchitectureScanner(root: root).listFiles().filter {
            SourceLinks.covers($0) && !OrganismAnatomyAnalyzer.isTestPath($0) && !OrganismAnatomyAnalyzer.isNoisePath($0)
        }
    }

    nonisolated static func storedSystemMap(_ root: URL) -> SystemMapRecord? {
        let loaded = recordStore.load(from: SystemMapRecord.url(root))
        loaded.logProblem("system map")
        return loaded.value
    }

    /// What the map of this project is read from: its build declarations and the state of its code.
    struct SystemMapInput: Sendable {
        let declarations: [String]
        let declarationRevision: String
        let signature: String
    }

    func systemMapInput(root: URL) async -> SystemMapInput {
        let index = sourceIndex?.id ?? ""
        return await Task.detached(priority: .utility) {
            let read = { (path: String) in try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
            let declarations = SystemDeclarations.read(paths: ArchitectureScanner(root: root).listFiles(), text: read)
            let revision = SystemMapQuestions.revision(declarations.map { $0 + (read($0) ?? "") })
            return SystemMapInput(declarations: declarations, declarationRevision: revision,
                                  signature: SystemMapQuestions.version + ":" + revision + ":" + index)
        }.value
    }

    func systemMapIsCurrent(_ input: SystemMapInput) -> Bool {
        systemRecord?.complete == true && systemRecord?.signature == input.signature
    }

    /// Reads the repository into the system map, showing it as it grows: the inventory first, then what every application
    /// reaches. An application whose files did not change is answered from the cache.
    func mapSystem(input: SystemMapInput, root: URL, db: SemanticDatabase?, token: Int) async throws {
        reportMapping("Finding the applications and services", short: "finding")
        var map = try await systemInventory(input, root: root, db: db)
        guard isLive(token) else { throw CancellationError() }
        let previous = systemRecord?.map
        // Links of the last run stand until their application is read again.
        for name in map.applicationNames { map.ends[name] = previous?.ends[name] }
        try await publishSystemMap(&map, input: input, root: root, complete: false, token: token)

        let applications = map.applications
        let index = sourceIndex
        let inventory = map
        /// One question about one application; nil when it got no answer.
        func ask(_ app: SystemMap.Application, _ prompt: (String) -> String, call: Int) async throws -> [SystemMap.End]? {
            let revision = index?.revision { path in
                let owner = inventory.owner(of: path)
                return owner == app.name || inventory.libraries.contains { $0.name == owner }
            } ?? input.signature
            var request = CLICompletion.Request(project: project, prompt: prompt(revision),
                                                systemPrompt: SystemMapQuestions.system,
                                                jsonSchema: SystemMapQuestions.boundarySchema, readableFolder: root)
            request.label = "xray-system-boundary"
            request.timeout = 900
            request.subagents = false
            do {
                let answer = try await xrayCall(request, root: root, db: db, call: call,
                                                options: XRayCallOptions(effort: "medium",
                                                                         accept: { SystemMapQuestions.ends($0) != nil }))
                return SystemMapQuestions.ends(answer)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                AppLog.store.error("System map: \(app.name) was not read: \(error.localizedDescription)")
                return nil
            }
        }
        var failed = Set<String>()
        var done = 0
        reportMapping("Reading what the applications reach: 0 of \(applications.count)", short: "0 of \(applications.count)")
        // The links of an application are shown as soon as it is read. One save at a time; a newer map replaces a waiting one.
        let (read, arrived) = AsyncStream.makeStream(of: SystemMap.self, bufferingPolicy: .bufferingNewest(1))
        let shower = Task { @MainActor [weak self] in
            for await var next in read {
                try? await self?.publishSystemMap(&next, input: input, root: root, complete: false, token: token)
            }
        }
        defer { arrived.finish() }
        _ = try await SideBySide.map(Array(applications.enumerated()), limit: Self.applicationsAtOnce,
                                     work: { @MainActor item -> [SystemMap.End]? in
            try await ask(item.element, { SystemMapQuestions.boundary(item.element, map: inventory, revision: $0) },
                          call: 200 + item.offset)
        }, done: { position, ends in
            guard self.isLive(token) else { return }
            done += 1
            reportMapping("Reading what the applications reach: \(done) of \(applications.count)",
                          short: "\(done) of \(applications.count)")
            if let ends {
                map.ends[applications[position].name] = ends
                arrived.yield(map)
            } else {
                failed.insert(applications[position].name)
            }
        })
        arrived.finish()
        await shower.value
        guard isLive(token) else { throw CancellationError() }
        try await publishSystemMap(&map, input: input, root: root, complete: false, token: token)

        // Every listener, subject and outside tool the code names is accounted for, or asked about once more.
        let proven = map
        let unread = await Task.detached(priority: .utility) {
            let paths = Self.sourceFiles(root)
            return proven.applications.compactMap { app -> (app: SystemMap.Application, sites: [SystemMap.Citation])? in
                let sites = proven.unreadSites(of: app.name, paths: paths) {
                    try? String(contentsOf: root.appendingPathComponent($0), encoding: .utf8)
                }
                return sites.isEmpty ? nil : (app, sites)
            }
        }.value
        reportMapping("Checking what was passed over: 0 of \(unread.count)", short: "checking 0 of \(unread.count)")
        done = 0
        _ = try await SideBySide.map(Array(unread.enumerated()), limit: Self.applicationsAtOnce,
                                     work: { @MainActor item -> [SystemMap.End]? in
            try await ask(item.element.app, {
                SystemMapQuestions.unread(item.element.app, map: proven, sites: item.element.sites, revision: $0)
            }, call: 300 + item.offset)
        }, done: { position, ends in
            guard self.isLive(token) else { return }
            done += 1
            reportMapping("Checking what was passed over: \(done) of \(unread.count)", short: "checking \(done) of \(unread.count)")
            let name = unread[position].app.name
            if let ends { map.ends[name, default: []] += ends } else { failed.insert(name) }
        })
        guard isLive(token) else { throw CancellationError() }
        try await publishSystemMap(&map, input: input, root: root, complete: failed.isEmpty, token: token)
        setStageTitle("system", "Applications and services")
        if !failed.isEmpty { throw PartialSystemMap(applications: failed.sorted()) }
    }

    /// What the repository consists of, asking again about the build declarations the first answer left out.
    private func systemInventory(_ input: SystemMapInput, root: URL, db: SemanticDatabase?) async throws -> SystemMap {
        func ask(_ prompt: String, accept: @escaping ([String: Any]) -> Bool) async throws -> [String: Any] {
            var request = CLICompletion.Request(project: project, prompt: prompt + "\n\nRevision of the declarations: "
                                                    + input.declarationRevision, systemPrompt: SystemMapQuestions.system,
                                                jsonSchema: SystemMapQuestions.inventorySchema, readableFolder: root)
            request.label = "xray-system-inventory"
            request.timeout = 900
            return try await xrayCall(request, root: root, db: db, call: 201,
                                      options: XRayCallOptions(effort: "medium", accept: accept))
        }
        let last = systemRecord?.map
        let known = (last?.applications.map(\.name) ?? []) + (last?.libraries.map(\.name) ?? []) + (last?.services.map(\.name) ?? [])
        let answer = try await ask(SystemMapQuestions.inventory(declarations: input.declarations, known: known),
                                   accept: { SystemMapQuestions.map(inventory: $0)?.applications.isEmpty == false })
        guard var map = SystemMapQuestions.map(inventory: answer), !map.applications.isEmpty else { throw EmptySystemMap() }
        let placed = Set(map.applications.flatMap(\.declarations) + map.libraries.flatMap(\.declarations)
            + map.services.flatMap(\.declarations) + map.excluded.map(\.declaration))
        let missed = input.declarations.filter { !placed.contains($0) }
        if !missed.isEmpty {
            let more = try await ask(SystemMapQuestions.missed(missed, map: map),
                                     accept: { SystemMapQuestions.map(inventory: $0) != nil })
            if let found = SystemMapQuestions.map(inventory: more) { map.merge(found) }
        }
        return map
    }

    /// How far the map is: on its own stage always, and on the current line unless the code is being read beside it.
    private func reportMapping(_ line: String, short: String) {
        setStageTitle("system", "Applications and services · " + short)
        if stageAlongside == nil { progress?.current = line }
    }

    /// Keeps what the files prove, saves it and shows it.
    private func publishSystemMap(_ map: inout SystemMap, input: SystemMapInput, root: URL, complete: Bool,
                                  token: Int) async throws {
        let unproven = map
        let proven = await Task.detached(priority: .utility) {
            var proven = unproven
            let read = { (path: String) in try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
            proven.addEmbeddedStores(paths: Self.sourceFiles(root), text: read)
            var check = SystemCitationCheck(text: read)
            proven.prove(declarations: input.declarations, check: &check)
            return proven
        }.value
        // Another project may own the store by now.
        guard token == runToken else { throw CancellationError() }
        let record = SystemMapRecord(signature: input.signature, map: proven, complete: complete)
        try Self.recordStore.save(record, to: SystemMapRecord.url(root))
        // The living map stands on the applications: it is built again when they change.
        let moved = systemRecord?.map.applications != proven.applications || systemRecord?.map.libraries != proven.libraries
        systemRecord = record
        if moved, let shown = living.map { living.build(root: shown.root, scope: shown.scope) }
        map = proven
        revision += 1
    }
}
