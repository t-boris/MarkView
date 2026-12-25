import Foundation

/// Exact Code memberships for one audited generation. File rules cannot express
/// competing claims on declarations in the same file.
public struct AuditCodeMap: Sendable {
    public struct Membership: Sendable {
        public let id: String
        public let name: String
        public let layer: String?
        public let evidence: [OrganismSourceLocation]

        public init(id: String, name: String, layer: String?, evidence: [OrganismSourceLocation]) {
            self.id = id
            self.name = name
            self.layer = layer
            self.evidence = evidence
        }
    }

    public var members: [String: Membership]
    public init(members: [String: Membership]) { self.members = members }

    func components(paths: Set<String>) -> [AuditComponent] {
        let grouped = Dictionary(grouping: paths) { members[$0]?.id ?? "unassigned" }
        return grouped.keys.sorted().map { id in
            let files = (grouped[id] ?? []).sorted()
            let name = files.first.flatMap { members[$0]?.name } ?? "Unassigned code"
            let sites = files.flatMap { members[$0]?.evidence ?? [] }
            return AuditComponent(id: id, name: name, paths: files, evidence: Array(Set(sites)).sorted {
                ($0.filePath, $0.line) < ($1.filePath, $1.line)
            })
        }
    }
}

extension AuditLayers {
    /// Layer order is a draft. Checking dependencies requires accepted rules.
    public static func propose(files: [AuditFile], dependencies: AuditDependencies, code: AuditCodeMap? = nil) -> AuditRules {
        let frameworkNames = ["UI": "Presentation", "storage": "Data & storage", "network": "Integrations", "process": "Infrastructure"]
        let frameworks = Dictionary(grouping: dependencies.frameworks, by: \.path)
        var paths: [String: [String]] = [:]
        for file in files where !file.isTest {
            let path = file.path
            guard !path.contains("*"), !path.contains("?"), path == path.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
            let layer: String?
            if let code {
                layer = code.members[path]?.layer
            } else {
                let names = Set((frameworks[path] ?? []).compactMap { frameworkNames[$0.kind] })
                layer = names.count == 1 ? names.first : nil
            }
            if let layer, !layer.isEmpty { paths[layer, default: []].append(path) }
        }
        let order = ["Shared platform", "Domain logic", "Application", "Data & storage", "Integrations", "Infrastructure", "Presentation"]
        func rank(_ layer: String) -> Int { order.firstIndex(of: layer) ?? 3 }
        let names = paths.keys.sorted { (rank($0), $0) < (rank($1), $1) }
        return AuditRules(layers: names.map { AuditLayer(name: $0, paths: (paths[$0] ?? []).sorted()) })
    }
}
