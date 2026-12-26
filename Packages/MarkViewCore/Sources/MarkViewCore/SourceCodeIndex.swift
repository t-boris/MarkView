import CryptoKit
import Foundation
import os

/// A source-backed relation in an immutable analysis generation. A call is a static binding.
public struct IndexedSourceRelation: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case imports, references, calls
    }

    public let kind: Kind
    public let source: OrganismSourceLocation
    public let sourceDeclaration: String?
    public let targetPath: String
    public let targetDeclaration: String?
    public let name: String
}

/// One proposed component and the evidence supporting it. Membership lists exact files.
public struct IndexedSourceGroup: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public let paths: [String]
    public let evidence: [OrganismSourceLocation]
    public var layer: String? = nil
    public var layerEvidence: [OrganismSourceLocation]? = nil
    /// The name comes from a build declaration or says what kind of code this is: nothing is to be named.
    public var isFixed: Bool? = nil
}

/// The declarations, links and component projection for one exact set of file contents.
public struct SourceIndexSnapshot: Sendable {
    public let id: String
    public let links: SourceLinks
    public let relations: [IndexedSourceRelation]
    public let groups: [IndexedSourceGroup]
    public let parsedFileCount: Int
    public let resolvedFileCount: Int
    let files: [String: IndexedSourceFile]
    let versions: [String: String]

    /// Declarations already read by this generation, ordered as they appeared in the file.
    public func declarations(in path: String) -> [StaticSymbol] { files[path]?.symbols ?? [] }

    /// Whether this generation contains the file even when it has no supported declarations.
    public func contains(_ path: String) -> Bool { files[path] != nil }

    /// The same generation with its parts under the names the assistant gave them. What is stored keeps the code's names.
    fileprivate func named(_ root: URL) -> Self {
        Self(id: id, links: links, relations: relations, groups: LivingPartNames.load(root).apply(to: groups),
             parsedFileCount: parsedFileCount, resolvedFileCount: resolvedFileCount, files: files, versions: versions)
    }

    fileprivate func reused() -> Self {
        Self(id: id, links: links, relations: relations, groups: groups,
             parsedFileCount: 0, resolvedFileCount: 0, files: files, versions: versions)
    }

    /// A short digest of the content of the files `include` chooses; it changes with any of them.
    public func revision(where include: (String) -> Bool) -> String {
        SystemMapQuestions.revision(versions.keys.filter(include).sorted().map { $0 + (versions[$0] ?? "") })
    }

    /// Audit measurements compiled during lexical analysis. Rules and project history are evaluated separately.
    public var measurements: [String: AuditFileMeasurement] { files.compactMapValues(\.audit) }
}

/// Builds a project-private index. Views share the same lexical cache even when their inventories differ.
public enum SourceCodeIndex {
    // unchecked Sendable: NSCache synchronizes access to immutable entries after initialization.
    private final class HotCache: @unchecked Sendable {
        let values = NSCache<NSString, Entry>()
        init() {
            values.countLimit = 6
            values.totalCostLimit = 192 * 1024 * 1024
        }
    }

    private final class Entry {
        let snapshot: SourceIndexSnapshot
        init(_ snapshot: SourceIndexSnapshot) { self.snapshot = snapshot }
    }

    private static let hot = HotCache()

    private static func cacheKey(root: URL, id: String) -> NSString {
        (ProjectPaths.canonical(root).path + "\n" + id) as NSString
    }

    private static func remember(_ snapshot: SourceIndexSnapshot, root: URL) -> SourceIndexSnapshot {
        let cost = snapshot.files.count * 12_000 + snapshot.relations.count * 240
        hot.values.setObject(Entry(snapshot.reused()), forKey: cacheKey(root: root, id: snapshot.id), cost: cost)
        return snapshot
    }

    /// Refreshes the index off the UI thread and returns the exact generation of the supplied content.
    /// Each caller supplies its own inventory, so excluding tests from a view cannot erase another view's facts.
    public static func snapshot(
        root: URL, texts: [String: String], configurations: [String: String] = [:], scope: String, historical: Bool = false
    ) throws -> SourceIndexSnapshot {
        try indexed(root: root, texts: texts, configurations: configurations, scope: scope, historical: historical).named(root)
    }

    private static func indexed(
        root: URL, texts: [String: String], configurations: [String: String], scope: String, historical: Bool
    ) throws -> SourceIndexSnapshot {
        let input = texts.merging(configurations) { text, _ in text }
        let versions = revisions(input)
        let signature = snapshotID(versions)
        let database = try SourceIndexDatabase(root: root)
        if let cached = hot.values.object(forKey: cacheKey(root: root, id: signature)),
           try database.hasGeneration(signature) {
            try database.remember(scope: scope, id: signature, historical: historical)
            return cached.snapshot
        }
        let previousID = try database.currentID(scope: scope)
        let resident = previousID.flatMap { hot.values.object(forKey: cacheKey(root: root, id: $0))?.snapshot }
        let previous = try resident.map {
            StoredSourceGeneration(id: $0.id, versions: $0.versions, links: $0.links, relations: $0.relations, groups: $0.groups)
        } ?? database.previous(scope: scope)
        var facts = resident?.files.filter { resident?.versions[$0.key] == versions[$0.key] && versions[$0.key] != nil } ?? [:]
        let needed = versions.filter { facts[$0.key] == nil }
        facts.merge(try database.files(matching: needed)) { old, _ in old }
        let cached = facts
        let work = input.filter { cached[$0.key] == nil && !SourceImportIndex.isConfiguration($0.key) }
        let parsed = parse(work)
        facts.merge(parsed) { old, _ in old }
        let exact = previous?.id == signature ? previous : try database.generation(signature)
        if let exact, parsed.isEmpty {
            try database.remember(scope: scope, id: signature, historical: historical)
            return remember(exact.project(files: facts, parsed: 0, resolved: 0), root: root)
        }

        let names = facts.compactMapValues(\.typeNames)
        let changed = pathsToResolve(previous: previous, versions: versions, names: names, database: database)
        let links = (previous?.links ?? SourceLinks()).replacing(texts: input, paths: changed, names: names)
        let relationPaths = changed.map { changed in
            // A shared script name declared elsewhere relinks files that did not change themselves.
            let before = previous?.links.references ?? [:]
            let relinked = changed.union(facts.keys.filter { before[$0] != links.references[$0] })
            return SourceIndexRelations.affected(files: facts, paths: relinked, edited: Set(parsed.keys),
                                                 old: resident?.files ?? [:], relations: previous?.relations ?? [])
        }
        let relations = SourceIndexRelations.make(files: facts, links: links, paths: relationPaths, previous: previous?.relations ?? [])
        let groups: [IndexedSourceGroup]
        if let previous, changed != nil, relations == previous.relations, links.imports == previous.links.imports, let resident, resident.id == snapshotID(resident.versions),
           parsed.allSatisfy({ path, file in
               file.symbols == resident.files[path]?.symbols && file.package == resident.files[path]?.package
           }) {
            groups = previous.groups
        } else {
            groups = SourceIndexGroups.make(files: facts, links: links, relations: relations, configurations: input)
        }
        let generation = StoredSourceGeneration(id: signature, versions: versions, links: links, relations: relations, groups: groups)
        try database.save(generation, parsed: parsed, scope: scope, historical: historical,
                          previous: previous, relationPaths: relationPaths)
        return remember(generation.project(files: facts, parsed: parsed.count, resolved: changed?.count ?? input.count), root: root)
    }

    /// Loads the current persisted result for a view without touching the source files.
    public static func stored(root: URL, scope: String) throws -> SourceIndexSnapshot? {
        try current(root: root, scope: scope)?.named(root)
    }

    private static func current(root: URL, scope: String) throws -> SourceIndexSnapshot? {
        let database = try SourceIndexDatabase(root: root)
        guard let id = try database.currentID(scope: scope) else { return nil }
        if let cached = hot.values.object(forKey: cacheKey(root: root, id: id)) { return cached.snapshot }
        guard let generation = try database.generation(id) else { return nil }
        let facts = try database.files(matching: generation.versions)
        return remember(generation.project(files: facts, parsed: 0, resolved: 0), root: root)
    }

    /// Incoming or outgoing links in a specific generation, with a bound on the number returned.
    public static func relations(
        root: URL, snapshot id: String, path: String, incoming: Bool, limit: Int = 200
    ) throws -> [IndexedSourceRelation] {
        try SourceIndexDatabase(root: root).relations(id: id, path: path, incoming: incoming, limit: max(0, min(limit, 2_000)))
    }

    /// Finds declarations by exact name without reading or decoding the entire snapshot.
    public static func declarations(root: URL, snapshot id: String, name: String, limit: Int = 100) throws -> [StaticSymbol] {
        try SourceIndexDatabase(root: root).declarations(id: id, name: name, limit: max(0, min(2_000, limit)))
    }

    /// Counts cross-component dependencies and optionally previews a merge without modifying the saved membership.
    public static func crossings(
        root: URL, snapshot id: String, merging members: Set<String> = []
    ) throws -> [SourceGroupCrossing] {
        let stored = try SourceIndexDatabase(root: root).crossings(id: id)
        guard members.count > 1, let representative = members.min() else { return stored }
        let merged = stored.compactMap { edge -> SourceGroupCrossing? in
            let from = members.contains(edge.from) ? representative : edge.from
            let to = members.contains(edge.to) ? representative : edge.to
            return from == to ? nil : SourceGroupCrossing(from: from, to: to, kind: edge.kind, count: edge.count)
        }
        let totals = Dictionary(grouping: merged) { SourceGroupCrossing(from: $0.from, to: $0.to, kind: $0.kind, count: 0) }
        return totals.map { edge, users in
            .init(from: edge.from, to: edge.to, kind: edge.kind, count: users.reduce(0) { $0 + $1.count })
        }.sorted { ($0.from, $0.to, $0.kind.rawValue) < ($1.from, $1.to, $1.kind.rawValue) }
    }

    /// The in-memory path for fixtures and for projects whose private cache cannot be opened.
    public static func analyze(texts: [String: String], configurations: [String: String] = [:]) -> SourceIndexSnapshot {
        let input = texts.merging(configurations) { text, _ in text }
        let files = parse(texts.filter { !SourceImportIndex.isConfiguration($0.key) })
        let links = SourceLinks().replacing(texts: input, paths: nil, names: files.compactMapValues(\.typeNames))
        let relations = SourceIndexRelations.make(files: files, links: links)
        let versions = revisions(input)
        return .init(id: snapshotID(versions), links: links, relations: relations,
                     groups: SourceIndexGroups.make(files: files, links: links, relations: relations, configurations: input),
                     parsedFileCount: files.count, resolvedFileCount: input.count, files: files, versions: versions)
    }

    private static func revisions(_ input: [String: String]) -> [String: String] {
        // The prefix names the facts read from a file: changing it reads every file again.
        input.mapValues { Data(SHA256.hash(data: Data(("facts:12\n" + $0).utf8))).base64EncodedString() }
    }

    private static func parse(_ texts: [String: String]) -> [String: IndexedSourceFile] {
        let entries = Array(texts)
        let results = OSAllocatedUnfairLock(initialState: [String: IndexedSourceFile]())
        DispatchQueue.concurrentPerform(iterations: entries.count) { offset in
            let (path, text) = entries[offset]
            let facts = IndexedSourceFile(path: path, text: text)
            results.withLock { $0[path] = facts }
        }
        return results.withLock { $0 }
    }

    private static func snapshotID(_ versions: [String: String]) -> String {
        var hash = SHA256()
        hash.update(data: Data("source-index:5\n".utf8))
        for (path, version) in versions.sorted(by: { $0.key < $1.key }) {
            hash.update(data: Data("\(path.utf8.count):\(path)\(version)".utf8))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func pathsToResolve(
        previous: StoredSourceGeneration?, versions: [String: String], names: [String: SourceTypeNames],
        database: SourceIndexDatabase
    ) -> Set<String>? {
        guard let previous, Set(previous.versions.keys) == Set(versions.keys) else { return nil }
        let changed = versions.filter { previous.versions[$0.key] != $0.value }
        guard !changed.keys.contains(where: SourceImportIndex.isConfiguration) else { return nil }
        let oldVersions = previous.versions.filter { changed[$0.key] != nil }
        guard let oldFacts = try? database.files(matching: oldVersions) else { return nil }
        let changedDeclarations = Set(changed.keys.flatMap { path -> [String] in
            let before = oldFacts[path]?.typeNames?.declarations ?? []
            let after = names[path]?.declarations ?? []
            return before == after ? [] : (before + after).map(\.name)
        })
        var resolve = Set(changed.keys)
        if !changedDeclarations.isEmpty {
            for (path, file) in names where file.uses.contains(where: { changedDeclarations.contains($0.name) }) {
                resolve.insert(path)
            }
        }
        return resolve
    }
}

struct StoredSourceGeneration: Codable {
    private enum CodingKeys: String, CodingKey { case id, versions, links, groups }
    let id: String
    let versions: [String: String]
    let links: SourceLinks
    var relations: [IndexedSourceRelation] = []
    let groups: [IndexedSourceGroup]

    func project(files: [String: IndexedSourceFile], parsed: Int, resolved: Int) -> SourceIndexSnapshot {
        SourceIndexSnapshot(id: id, links: links, relations: relations, groups: groups,
                            parsedFileCount: parsed, resolvedFileCount: resolved, files: files, versions: versions)
    }
}

/// Number of source sites between two inferred components.
public struct SourceGroupCrossing: Hashable, Sendable {
    public let from: String
    public let to: String
    public let kind: IndexedSourceRelation.Kind
    public let count: Int
}
