import CryptoKit
import Foundation
import MarkViewCore

/// Front matter identifies a feature regardless of where the document lives.
struct FeatureEvidence: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let path: String
    let detail: String

    static func read(root: URL, modules: ArchView) -> [Self] {
        let canonical = ProjectPaths.canonical(root)
        var found: [String: Self] = [:]
        for file in modules.nodes where file.language == "markdown" && file.kind == "file" {
            guard let path = file.path, case .success(let text) = AuditSource.text(of: path, canonicalRoot: canonical) else { continue }
            let (fields, body) = FrontMatter.split(text)
            guard fields["type"]?.string == "feature", let id = fields["id"]?.string, !id.isEmpty,
                  let title = fields["title"]?.string, !title.isEmpty else { continue }
            found[id] = Self(id: id, title: title, path: path, detail: String(body.prefix(420)))
        }
        return found.values.sorted { $0.id < $1.id }
    }
}

/// Independent functional and physiological interpretations. Only resolved, stable
/// source identities are persisted, never the short aliases used in prompts.
struct ArchitectureInterpretation: Codable, Sendable {
    struct Capability: Codable, Sendable {
        var id: String
        var name: String
        var purpose: String
        var parent: String
        var layer: String
        var sources: [String]
        var features: [String]
        var uses: [String]
        var partial: Bool
        var importance: String? = nil
    }

    struct Organ: Codable, Sendable {
        var id: String
        var name: String
        var purpose: String
        var members: [String]
        var system: String? = nil
        var role: String? = nil
    }

    var capabilities: [Capability]
    var organs: [Organ]
    var signature: String?

    /// Reject incomplete trees as a unit. No fabricated parents or unknown references.
    func resolved(in input: InterpretationInput) throws -> Self {
        var result = self
        let ids = Set(capabilities.map(\.id))
        let parents = Dictionary(capabilities.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
        let invalid = DiagramAI.Failure.unusable(["Invalid functional hierarchy, organ membership or source evidence"])
        guard ids.count == capabilities.count, !ids.contains(""), !ids.isEmpty else { throw invalid }
        var backed = Set<String>()
        for (i, item) in capabilities.enumerated() {
            guard !item.name.isEmpty, !item.uses.contains(item.id), ids.isSuperset(of: item.uses),
                  item.sources.allSatisfy({ input.sources[$0] != nil }),
                  item.features.allSatisfy({ input.documents[$0] != nil }) else { throw invalid }
            result.capabilities[i].sources = Array(Set(item.sources.flatMap { input.sources[$0] ?? [] })).sorted()
            result.capabilities[i].features = item.features.compactMap { input.documents[$0] }
            var cursor = item.id, seen = Set<String>()
            while !cursor.isEmpty {
                guard seen.insert(cursor).inserted, let parent = parents[cursor] else { throw invalid }
                cursor = parent
            }
            if !item.sources.isEmpty || !item.features.isEmpty { backed.formUnion(seen) }
        }
        guard backed == ids, input.sources.isEmpty || capabilities.contains(where: { !$0.sources.isEmpty }) else { throw invalid }
        var assigned = Set<String>(), organIDs = Set<String>()
        for (i, organ) in organs.enumerated() {
            guard !organ.id.isEmpty, organIDs.insert(organ.id).inserted, !organ.name.isEmpty, !organ.members.isEmpty,
                  organ.members.allSatisfy({ input.modules[$0] != nil && assigned.insert($0).inserted }) else { throw invalid }
            let system = organ.system?.trimmingCharacters(in: .whitespacesAndNewlines)
            result.organs[i].system = system?.isEmpty == false ? system : nil
            result.organs[i].members = organ.members.compactMap { input.modules[$0] }
        }
        result.signature = input.signature
        return result
    }
}

/// Small, locally verifiable aliases keep long project-relative paths out of AI answers.
struct InterpretationInput: Sendable {
    var sources: [String: [String]] = [:]
    var documents: [String: String] = [:]
    var modules: [String: String] = [:]
    var evidence: [String] = []
    var context: [String] = []
    let signature: String

    init(index: SourceIndexSnapshot, files: [String], features: [FeatureEvidence], model: CodeArchitectureModel?) {
        signature = index.id
        for (i, feature) in features.enumerated() {
            let key = "f\(i)"
            documents[key] = feature.id
            context.append("\(key) \(feature.title) — \(feature.detail.prefix(180))")
        }
        for (i, group) in index.groups.enumerated() {
            let key = "m\(i)"
            modules[key] = group.id
            let samples = group.paths.prefix(5).flatMap { index.declarations(in: $0).prefix(3).map(\.qualifiedName) }
            context.append("\(key) \(group.name) [\(group.layer ?? "")] " + samples.joined(separator: ", "))
        }
        for (i, component) in (model?.components ?? []).enumerated() {
            let key = "t\(i)"
            modules[key] = "technical:" + component.id
            context.append("\(key) \(component.name) — \(component.purpose) [\(component.layer)]")
        }
        let calls = Dictionary(grouping: index.relations.filter { $0.kind == .calls }, by: \.sourceDeclaration)
        for path in files.sorted() {
            let revision = index.revision(of: path) ?? ""
            let partition = SHA256.hash(data: Data(path.utf8)).prefix(3).map { String(format: "%02x", $0) }.joined()
            for symbol in index.declarations(in: path) where symbol.kind != .property {
                let digest = SHA256.hash(data: Data((symbol.id + revision).utf8))
                let key = "s" + partition + digest.prefix(5).map { String(format: "%02x", $0) }.joined()
                sources[key] = [symbol.id]
                let targets = (calls[symbol.id] ?? []).prefix(8).map(\.name)
                evidence.append(key + " " + symbol.qualifiedName + (targets.isEmpty ? "" : " calls " + targets.joined(separator: ",")))
            }
        }
    }
}
