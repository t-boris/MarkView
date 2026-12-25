import Foundation
import MarkViewCore

/// A capability may span many technical branches. Its children remain exclusively
/// functional. Implementations are cross-links, never children of the capability.
struct FunctionalArchitecture {
    private var nodes = [ArchNode(id: "behavior:", kind: "root", name: "Functionality")]
    private var edges: [ArchEdge] = []
    private var seen = Set<String>()
    private var owners: [String: Set<String>] = [:]
    private var linked = Set<String>()

    static func view(_ snapshot: ArchitectureSnapshot, index: SourceIndexSnapshot, code: ArchView) -> ArchView {
        var builder = Self()
        let declarations = Set(code.nodes.lazy.filter { $0.id.hasPrefix("code:d:") }.map { String($0.id.dropFirst(7)) })
        let features = snapshot.features ?? []
        if let saved = snapshot.interpretation {
            builder.addCapabilities(saved, valid: declarations, current: saved.signature == index.id, features: features)
        }
        builder.addFeatures(features)
        builder.addLocalActions(index, files: code.nodes.filter { $0.kind == "file" }, confirmed: snapshot.interpretation != nil)
        builder.addInteractions(index.relations)
        if builder.nodes.count == 1 {
            builder.nodes.append(ArchNode(id: "behavior:pending", parent: "behavior:", kind: "component",
                name: "Functional analysis pending", summary: "No explicit actions or feature records found. Run Analyze to inspect behavior."))
        }
        return ArchView(id: "functional", nodes: builder.nodes, edges: builder.edges)
    }

    private mutating func layer(_ name: String, parent: String) -> String {
        guard !name.isEmpty else { return parent }
        let id = "behavior:layer:\(parent.count):" + parent + name
        if seen.insert(id).inserted {
            nodes.append(ArchNode(id: id, parent: parent, kind: "layer", name: name, role: name))
        }
        return id
    }

    private mutating func addCapabilities(_ model: ArchitectureInterpretation, valid: Set<String>,
                                          current: Bool, features: [FeatureEvidence]) {
        let known = Set(features.map(\.id))
        let names = Dictionary(model.capabilities.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for item in model.capabilities {
            let id = "behavior:c:" + item.id
            let parent = item.parent.isEmpty ? "behavior:" : "behavior:c:" + item.parent
            let sources = item.sources.filter(valid.contains)
            let docs = known.intersection(item.features)
            linked.formUnion(docs)
            let status: String?
            if !current || sources.count < item.sources.count { status = "Previous analysis" }
            else if !sources.isEmpty { status = docs.isEmpty ? "Undocumented" : item.partial ? "Partial" : "Implemented" }
            else { status = docs.isEmpty ? nil : "Implementation unconfirmed" }
            let labels = features.filter { docs.contains($0.id) }.map(\.title)
            let summary = ([item.purpose] + labels).joined(separator: "\n")
            nodes.append(ArchNode(id: id, parent: layer(item.layer, parent: parent), kind: "component", name: item.name,
                                  summary: summary, tech: status, implementations: sources.map { "code:d:" + $0 }))
            for source in sources { owners[source, default: []].insert(id) }
            for used in Set(item.uses).sorted() {
                guard let name = names[used] else { continue }
                let target = "behavior:c:" + used
                nodes.append(ArchNode(id: "behavior:ref:\(id.count):" + id + target, parent: id, kind: "reference",
                                      name: "↗ " + name, reference: target))
                edges.append(ArchEdge(source: id, target: target, kind: "uses", label: "uses"))
            }
        }
    }

    private mutating func addFeatures(_ features: [FeatureEvidence]) {
        for feature in features where !linked.contains(feature.id) {
            let parent = layer("Documented features", parent: "behavior:")
            nodes.append(ArchNode(id: "behavior:f:" + feature.id, parent: parent, kind: "component", name: feature.title,
                                  path: feature.path, summary: feature.detail, tech: "Implementation unconfirmed"))
        }
    }

    /// A first view before AI is available, and an explicit place for newly found operations.
    private mutating func addLocalActions(_ index: SourceIndexSnapshot, files: [ArchNode], confirmed: Bool) {
        var actions: [String: [String: [String]]] = [:]
        for file in files {
            guard let path = file.path else { continue }
            for symbol in index.declarations(in: path) where owners[symbol.id] == nil {
                guard let action = SourceIndexSnapshot.action(symbol) else { continue }
                actions[action.subject, default: [:]][action.operation, default: []].append(symbol.id)
            }
        }
        for subject in actions.keys.sorted() {
            let parent = confirmed ? layer("Additional observed actions", parent: "behavior:") : "behavior:"
            let group = layer(subject, parent: parent)
            let operations = actions[subject] ?? [:]
            for operation in operations.keys.sorted() {
                let sources = operations[operation] ?? []
                let id = "behavior:action:" + operation
                nodes.append(ArchNode(id: id, parent: group, kind: "component", name: operation,
                                      tech: "Provisional", implementations: sources.map { "code:d:" + $0 }))
                for source in sources { owners[source, default: []].insert(id) }
            }
        }
    }

    /// A functional interaction needs either an explicit use or an actual call
    /// between mapped operations. Imports alone never imply a workflow.
    private mutating func addInteractions(_ relations: [IndexedSourceRelation]) {
        for link in relations where link.kind == .calls {
            guard let from = link.sourceDeclaration.flatMap({ owners[$0] }),
                  let to = link.targetDeclaration.flatMap({ owners[$0] }) else { continue }
            for source in from.sorted() {
                for target in to.sorted() where source != target {
                    edges.append(ArchEdge(source: source, target: target, kind: "uses", label: link.name,
                                          evidence: "\(link.source.filePath):\(link.source.line)"))
                }
            }
        }
    }
}
