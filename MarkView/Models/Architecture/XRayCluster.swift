#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Projects indexed component proposals as exact file memberships for file-based overlays.
enum XRayCluster {
    struct Cluster {
        let id: String
        let units: [String]
        var part = XRayDigest.Part.code
        var name = "Unresolved component"
        var evidence: [String] = []
        var layer: String?
    }

    static func clusters(plan: XRayDigest.Plan) -> [Cluster] {
        let code = Set(plan.units.filter { $0.part == .code }.map(\.path))
        let components = plan.groups.compactMap { group -> Cluster? in
            let paths = group.paths.filter(code.contains)
            guard !paths.isEmpty else { return nil }
            var seen = Set<OrganismSourceLocation>()
            let sites = (group.layerEvidence ?? []) + group.evidence
            let sources = sites.filter { seen.insert($0).inserted }.prefix(8).map { "\($0.filePath):\($0.line)" }
            return Cluster(id: group.id, units: paths, name: group.name,
                           evidence: Array(sources), layer: group.layer)
        }
        let documents = plan.units.filter { $0.part == .docs }.map(\.path)
        return documents.isEmpty ? components : components + [
            Cluster(id: "docs", units: documents, part: .docs, name: "Documentation"),
        ]
    }
}
