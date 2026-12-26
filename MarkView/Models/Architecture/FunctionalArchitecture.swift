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

    static func view(_ snapshot: ArchitectureSnapshot, index: SourceIndexSnapshot, code: ArchView,
                     system: SystemMap? = nil) -> ArchView {
        var builder = Self()
        let declarations = Set(code.nodes.lazy.filter { $0.id.hasPrefix("code:d:") }.map { String($0.id.dropFirst(7)) })
        let features = snapshot.features ?? []
        if let saved = snapshot.interpretation {
            builder.addCapabilities(saved, valid: declarations, current: saved.signature == index.id, features: features)
        }
        builder.addFeatures(features)
        builder.addLocalActions(index, files: code.nodes.filter { $0.kind == "file" }, confirmed: snapshot.interpretation != nil)
        builder.addInteractions(index.relations)
        if let system, !system.applications.isEmpty { builder.place(in: system, code: code) }
        builder.rollUpCounts()
        // A count of capabilities says nothing about a group of services.
        for index in builder.nodes.indices where builder.nodes[index].id == Self.services { builder.nodes[index].files = 0 }
        if builder.nodes.count == 1 {
            builder.nodes.append(ArchNode(id: "behavior:pending", parent: "behavior:", kind: "component",
                name: "Functional analysis pending", summary: "No explicit actions or feature records found. Run Analyze to inspect behavior."))
        }
        return ArchView(id: "functional", nodes: builder.nodes, edges: builder.edges)
    }

    private static let services = "behavior:layer:services"

    /// The capabilities stand inside the applications (or shared libraries) whose code implements them. Services and the
    /// links between applications come from the same system map as every other view of the system.
    private mutating func place(in system: SystemMap, code: ArchView) {
        let paths = Dictionary(code.nodes.compactMap { node in node.path.map { (node.id, $0) } },
                               uniquingKeysWith: { first, _ in first })
        let children = Dictionary(grouping: nodes.indices.dropFirst(), by: { nodes[$0].parent ?? "" })
        /// The capabilities of the top level, each with the layers it stands in.
        func tops(_ parent: String, _ layers: [String]) -> [(index: Int, layers: [String])] {
            (children[parent] ?? []).flatMap { index in
                nodes[index].kind == "layer" ? tops(nodes[index].id, layers + [nodes[index].name]) : [(index, layers)]
            }
        }
        func count(_ index: Int, into owners: inout [String: Int]) {
            for source in nodes[index].implementations ?? [] {
                if let owner = paths[source].flatMap(system.owner(of:)) { owners[owner, default: 0] += 1 }
            }
            for child in children[nodes[index].id] ?? [] { count(child, into: &owners) }
        }
        let capabilities = tops(nodes[0].id, [])
        var ids: [String: String] = [:]
        func add(_ name: String, parent: String, tech: String, summary: String?) {
            let id = "behavior:app:" + name
            ids[name] = id
            nodes.append(ArchNode(id: id, parent: parent, kind: "component", name: name, summary: summary, tech: tech))
        }
        for app in system.applications { add(app.name, parent: nodes[0].id, tech: app.kind, summary: app.summary) }
        for (index, layers) in capabilities {
            var owners: [String: Int] = [:]
            count(index, into: &owners)
            guard let owner = owners.min(by: { ($1.value, $0.key) < ($0.value, $1.key) })?.key else { continue }
            if ids[owner] == nil { add(owner, parent: nodes[0].id, tech: "library", summary: nil) }
            nodes[index].parent = layers.reduce(ids[owner]!) { layer($1, parent: $0) }
        }
        let used = Set(system.links.map(\.to))
        let outside = system.services.filter { used.contains($0.name) }
        if !outside.isEmpty {
            nodes.append(ArchNode(id: Self.services, parent: nodes[0].id, kind: "layer", name: "Services", role: "Services"))
            for service in outside { add(service.name, parent: Self.services, tech: service.kind, summary: service.summary) }
        }
        var drawn = Set<String>()
        for link in system.links where link.kind != "data" {
            guard let from = ids[link.from], let to = ids[link.to], drawn.insert(from + to + link.kind).inserted else { continue }
            edges.append(ArchEdge(source: from, target: to, kind: "uses", label: link.kind,
                                  evidence: link.evidence.first.map { "\($0.path):\($0.line)" }))
        }
        // Layers whose capabilities all moved into an application are gone.
        while case let empty = Set(nodes.filter { $0.kind == "layer" }.map(\.id)).subtracting(nodes.compactMap(\.parent)),
              !empty.isEmpty {
            nodes.removeAll { empty.contains($0.id) }
        }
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
                                  path: feature.path, summary: feature.detail, tech: "Implementation unconfirmed",
                                  summaryTruncated: feature.truncated == true ? true : nil))
        }
    }

    /// A first view before AI is available, and an explicit place for newly found operations.
    /// Higher-level groups are derived exclusively from semantic evidence (indexed groups from packages/type families,
    /// resolved call/reference relations, and multi-operation shared subjects) — never from folder paths or proximity.
    private mutating func addLocalActions(_ index: SourceIndexSnapshot, files: [ArchNode], confirmed: Bool) {
        let semanticGroupByPath = Dictionary(index.groups.flatMap { group in
            group.paths.map { ($0, group) }
        }, uniquingKeysWith: { first, _ in first })
        // Propagate semantic group ownership across resolved calls/references when a symbol links to exactly one group.
        var semanticGroupByDecl: [String: IndexedSourceGroup] = [:]
        var candidateGroups: [String: [String: IndexedSourceGroup]] = [:]
        for rel in index.relations where rel.kind == .calls || rel.kind == .references {
            guard let from = rel.sourceDeclaration, let to = rel.targetDeclaration else { continue }
            if let targetGroup = semanticGroupByPath[rel.targetPath] {
                candidateGroups[from, default: [:]][targetGroup.id] = targetGroup
            }
            if let sourceGroup = semanticGroupByPath[rel.source.filePath] {
                candidateGroups[to, default: [:]][sourceGroup.id] = sourceGroup
            }
        }
        for (decl, groups) in candidateGroups where groups.count == 1 {
            if let only = groups.values.first { semanticGroupByDecl[decl] = only }
        }

        struct GroupedActions {
            var domainName: String
            var isResolvedDomain: Bool
            var bySubject: [String: [String: [String]]] = [:]
        }

        var grouped: [String: GroupedActions] = [:]
        var ungrouped: [String: [String: [String]]] = [:]

        for file in files {
            // What a test does is no capability of the program.
            guard let path = file.path, !OrganismAnatomyAnalyzer.isTestPath(path) else { continue }
            let pathGroup = semanticGroupByPath[path]
            for symbol in index.declarations(in: path) where owners[symbol.id] == nil {
                guard let action = SourceIndexSnapshot.action(symbol) else { continue }
                if let domain = pathGroup ?? semanticGroupByDecl[symbol.id] {
                    var entry = grouped[domain.id] ?? GroupedActions(domainName: domain.name, isResolvedDomain: true)
                    entry.bySubject[action.subject, default: [:]][action.operation, default: []].append(symbol.id)
                    grouped[domain.id] = entry
                } else {
                    ungrouped[action.subject, default: [:]][action.operation, default: []].append(symbol.id)
                }
            }
        }

        let rootParent = confirmed ? layer("Additional observed actions", parent: "behavior:") : "behavior:"
        var actionSeq: [String: Int] = [:]
        func nextActionID(_ operation: String) -> String {
            let count = actionSeq[operation, default: 0]
            actionSeq[operation] = count + 1
            return count == 0 ? ("behavior:action:" + operation) : ("behavior:action:\(operation)#\(count)")
        }

        // 1. Semantic domain groups backed by build declarations, type families, or resolved calls.
        for key in grouped.keys.sorted(by: {
            let a = grouped[$0]!, b = grouped[$1]!
            let aCount = a.bySubject.values.reduce(0) { $0 + $1.count }
            let bCount = b.bySubject.values.reduce(0) { $0 + $1.count }
            return aCount != bCount ? aCount > bCount : a.domainName < b.domainName
        }) {
            guard let entry = grouped[key] else { continue }
            let domainLayer = layer(entry.domainName, parent: rootParent)
            let totalOps = entry.bySubject.values.reduce(0) { $0 + $1.count }
            // Nest multi-operation subjects as sub-groups when a domain holds many actions; avoid 1-child wrappers.
            let shouldSubgroup = totalOps > 6 && entry.bySubject.count > 1
            for subject in entry.bySubject.keys.sorted() {
                let operations = entry.bySubject[subject] ?? [:]
                let container: String
                if shouldSubgroup && operations.count >= 2 && subject.caseInsensitiveCompare(entry.domainName) != .orderedSame {
                    let subID = "behavior:sub:\(key):\(subject)"
                    if seen.insert(subID).inserted {
                        nodes.append(ArchNode(id: subID, parent: domainLayer, kind: "component", name: subject, tech: "Provisional"))
                    }
                    container = subID
                } else {
                    container = domainLayer
                }
                for operation in operations.keys.sorted() {
                    let sources = operations[operation] ?? []
                    let id = nextActionID(operation)
                    nodes.append(ArchNode(id: id, parent: container, kind: "component", name: operation,
                                          tech: "Provisional", implementations: sources.map { "code:d:" + $0 }))
                    for source in sources { owners[source, default: []].insert(id) }
                }
            }
        }

        // 2. Remaining actions without a semantic component owner:
        //    - Subjects with >= 2 corroborating actions stay grouped under their subject (directly at root if few,
        //      otherwise inside "Other observed capabilities" so the top level stays legible).
        //    - Isolated single-action subjects stay explicitly unresolved under "Unresolved actions" rather than
        //      exploding into hundreds of single-word root layers.
        let multiSubjects = ungrouped.filter { $0.value.count >= 2 }.keys.sorted()
        let singleSubjects = ungrouped.filter { $0.value.count < 2 }.keys.sorted()
        let directMultiLimit = grouped.isEmpty ? 12 : 6
        let multiRoot = (multiSubjects.count > directMultiLimit)
            ? layer("Other observed capabilities", parent: rootParent)
            : rootParent

        for subject in multiSubjects {
            let group = layer(subject, parent: multiRoot)
            let operations = ungrouped[subject] ?? [:]
            for operation in operations.keys.sorted() {
                let sources = operations[operation] ?? []
                let id = nextActionID(operation)
                nodes.append(ArchNode(id: id, parent: group, kind: "component", name: operation,
                                      tech: "Provisional", implementations: sources.map { "code:d:" + $0 }))
                for source in sources { owners[source, default: []].insert(id) }
            }
        }

        if !singleSubjects.isEmpty {
            let useUnresolvedBucket = !grouped.isEmpty || !multiSubjects.isEmpty || singleSubjects.count > 6
            let unresolvedParent = useUnresolvedBucket ? layer("Unresolved actions", parent: rootParent) : rootParent
            for subject in singleSubjects {
                let container = useUnresolvedBucket ? unresolvedParent : layer(subject, parent: rootParent)
                let operations = ungrouped[subject] ?? [:]
                for operation in operations.keys.sorted() {
                    let sources = operations[operation] ?? []
                    let id = nextActionID(operation)
                    nodes.append(ArchNode(id: id, parent: container, kind: "component", name: operation,
                                          tech: "Provisional", implementations: sources.map { "code:d:" + $0 }))
                    for source in sources { owners[source, default: []].insert(id) }
                }
            }
        }
    }

    /// Roll up descendant capability counts onto parent containers so viewport budgeting ranks substantial groups first.
    private mutating func rollUpCounts() {
        let parents = Dictionary(nodes.map { ($0.id, $0.parent) }, uniquingKeysWith: { a, _ in a })
        let hasChildren = Set(nodes.compactMap(\.parent))
        var counts: [String: Int] = [:]
        for node in nodes where node.kind == "component" && !hasChildren.contains(node.id) {
            var cursor = node.parent
            var visited = Set<String>()
            while let id = cursor, visited.insert(id).inserted {
                counts[id, default: 0] += 1
                cursor = parents[id] ?? nil
            }
        }
        for i in nodes.indices where hasChildren.contains(nodes[i].id) {
            if let total = counts[nodes[i].id], total > 0 { nodes[i].files = total }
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
