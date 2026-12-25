import Foundation

/// Projects indexed component proposals as exact file memberships for the Logical view.
enum XRayCluster {
    struct Cluster {
        let id: String
        let units: [String]
        let group: String
        var files = 0
        var part = XRayDigest.Part.code
        var origin: String?
        var name = "Unresolved component"
        var evidence: [String] = []
    }

    static func clusters(plan: XRayDigest.Plan) -> [Cluster] {
        let code = Set(plan.units.filter { $0.part == .code }.map(\.path))
        let components = plan.groups.compactMap { group -> Cluster? in
            let paths = group.paths.filter(code.contains)
            guard !paths.isEmpty else { return nil }
            let sources = group.evidence.prefix(8).map { "\($0.filePath):\($0.line)" }
            return Cluster(id: group.id, units: paths, group: group.id, files: paths.count, name: group.name, evidence: sources)
        }
        let documents = plan.units.filter { $0.part == .docs }.map(\.path)
        return documents.isEmpty ? components : components + [
            Cluster(id: "docs", units: documents, group: "docs", files: documents.count, part: .docs, name: "Documentation"),
        ]
    }
}
