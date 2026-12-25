import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Logical view: naming the clusters

extension ArchitectureStore {
    private static let layers = ["presentation", "application", "domain", "data", "infrastructure",
                                 "integration", "platform", "tooling", "tests", "docs"]

    private static let systemSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "name": ["type": "string"],
            "purpose": ["type": "string", "description": "2-3 sentences: what the system does, for whom, and its main parts."],
        ],
        "required": ["name", "purpose"],
    ]

    /// Clusters per naming call: a short answer each, and the calls run side by side.
    private static let clustersPerCall = 35

    private static let groupingSchema: [String: Any] = [
        "type": "array",
        "items": [
            "type": "object",
            "properties": [
                "id": ["type": "string", "description": "Short lowercase slug."],
                "name": ["type": "string"],
                "purpose": ["type": "string", "description": "One sentence."],
                "layer": ["type": "string", "enum": layers],
                "components": ["type": "array", "items": ["type": "string"], "description": "Cluster ids in this subsystem."],
                "importance": ["type": "string", "enum": ImportanceRater.importance.levels],
            ],
            "required": ["id", "name", "purpose", "layer", "components", "importance"],
        ],
    ]

    /// One part of a cluster the assistant divides.
    private static let splitSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "name": ["type": "string", "description": "Logical name, 1-4 words."],
            "purpose": ["type": "string", "description": "At most 10 words: its responsibility."],
            "layer": ["type": "string", "enum": layers],
            "importance": ["type": "string", "enum": ImportanceRater.importance.levels],
            "folders": ["type": "array", "items": ["type": "string"], "description": "Folder paths of the cluster, exactly as listed."],
        ],
        "required": ["name", "purpose", "layer", "importance", "folders"],
    ]

    static func clusterNamingSchema(single: Bool) -> [String: Any] {
        let clusterSchema: [String: Any] = [
            "type": "array",
            "items": [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "Cluster id from the list."],
                    "name": ["type": "string", "description": "Logical name, 1-4 words, e.g. \"Order routing\"."],
                    "purpose": ["type": "string", "description": "At most 10 words: its responsibility."],
                    "layer": ["type": "string", "enum": Self.layers],
                    "mergeInto": ["type": "string", "description": "Id of another listed cluster it clearly belongs with, else empty."],
                    "importance": ["type": "string", "enum": ImportanceRater.importance.levels,
                                   "description": "critical: core the product cannot work without, or money/data/security; low: tooling, tests, samples."],
                    "split": ["type": "array", "items": splitSchema,
                              "description": "Only for a cluster that does several unrelated jobs: its parts, 2-6. Else empty."],
                ],
                "required": ["id", "name", "purpose", "layer", "mergeInto", "importance", "split"],
            ],
        ]
        var properties: [String: Any] = ["clusters": clusterSchema]
        var required = ["clusters"]
        if single {
            properties["system"] = Self.systemSchema
            properties["subsystems"] = Self.groupingSchema
            required += ["system", "subsystems"]
        }
        return ["type": "object", "properties": properties, "required": required]
    }

    /// What every naming call of one run shares.
    private struct NamingRun: Sendable {
        let system: String
        /// One call names every cluster and also groups them.
        let single: Bool
        let root: URL
        let db: SemanticDatabase?
        let slots: SideBySide.Slots
    }

    /// The names and grouping the answers gave so far.
    private struct ClusterNaming {
        var names: [String: [String: Any]] = [:]
        var grouping: [String: Any]?

        mutating func add(_ answer: [String: Any], single: Bool) {
            for item in answer["clusters"] as? [[String: Any]] ?? [] {
                if let id = item["id"] as? String { names[id] = item }
            }
            if single { grouping = answer }
        }
    }

    private func nameClusterChunk(prompt: String, index: Int, run: NamingRun) async throws -> AIRawJSONObject {
        var request = CLICompletion.Request(project: project, prompt: prompt, systemPrompt: run.system,
                                            jsonSchema: Self.clusterNamingSchema(single: run.single))
        request.timeout = 240
        return try AIRawJSONObject(await xrayCall(request, root: run.root, db: run.db, call: index,
                                                  options: XRayCallOptions(slots: run.slots)))
    }

    /// Name every cluster (in parallel chunks), then group them into subsystems. The
    /// structure on screen is updated as each answer lands, and saved once all are in.
    func nameClusters(_ clusters: [XRayCluster.Cluster], plan: XRayDigest.Plan,
                      root: URL, db: SemanticDatabase?, slots: SideBySide.Slots) async throws {
        let single = clusters.count <= Self.clustersPerCall
        let chunks = stride(from: 0, to: clusters.count, by: Self.clustersPerCall)
            .map { Array(clusters[$0..<min($0 + Self.clustersPerCall, clusters.count)]) }
        progress?.total = chunks.count + (single ? 0 : 1)
        progress?.unit = "calls"
        let run = NamingRun(system: Self.namingSystemPrompt(single: single, plan: plan), single: single,
                            root: root, db: db, slots: slots)
        var naming = try await nameChunks(chunks, of: clusters, plan: plan, run: run)
        guard !single else { return }

        // Subsystems over all named clusters: one short call.
        progress?.current = "Grouping into subsystems"
        let (parts, names) = LogicalView.divided(clusters, names: naming.names)
        let request = groupingRequest(parts.filter { $0.part == .code }, names: names, plan: plan)
        naming.grouping = try await xrayCall(request, root: root, db: db, call: chunks.count,
                                             options: XRayCallOptions(slots: slots))
        progress?.done += 1
        show(naming, of: clusters, save: true, db: db)
    }

    private static func namingSystemPrompt(single: Bool, plan: XRayDigest.Plan) -> String {
        let subsystemLanguage = LogicalView.projectNameLanguage(plan)
        let task = single
            ? "Name each cluster, then group the clusters into 5-12 SUBSYSTEMS (fewer for a small project) by what they do for the user (every cluster in exactly one), and name the whole system and say in 2-3 sentences what it does. Subsystem and system names in \(subsystemLanguage)."
            : "Name each cluster. They are part of a larger codebase; subsystems are formed later."
        return """
        You are a software architect. The project's folders were already clustered by how they are \
        connected (imports, links, files changed together); each cluster is one logical component. \(task) \
        Clusters with the same "group" are closely related. Name a component by what it does, not by its folder or technology. \
        Use mergeInto only for a cluster that is clearly a fragment of another listed one. When the folders of one cluster do \
        several unrelated jobs, divide it with split; folders you leave out stay under the cluster's own name. \
        The clusters "docs" and "tests" hold all documents and all tests: name them, and put them in no subsystem. Be concise. Work only from the listing.
        """ + "\n\n" + Self.graphLanguageLine
    }

    /// Into the snapshot on screen, not a copy from the start of the step: the Book is annotated meanwhile.
    private func show(_ naming: ClusterNaming, of clusters: [XRayCluster.Cluster], save: Bool, db: SemanticDatabase?) {
        update(save: save, db: db) {
            $0 = LogicalView.applyClusters(clusters, names: naming.names, grouping: naming.grouping, to: $0)
        }
    }

    /// The naming calls, at most three side by side.
    private func nameChunks(_ chunks: [[XRayCluster.Cluster]], of clusters: [XRayCluster.Cluster],
                            plan: XRayDigest.Plan, run: NamingRun) async throws -> ClusterNaming {
        var naming = ClusterNaming()
        let maxConcurrentNamingCalls = 3
        try await withThrowingTaskGroup(of: AIRawJSONObject.self) { group in
            var nextIndex = 0
            func enqueueNext() {
                let index = nextIndex
                nextIndex += 1
                let prompt = plan.overview + "\n\nClusters:\n" + chunks[index].map { LogicalView.clusterLine($0, plan: plan) }.joined(separator: "\n")
                group.addTask {
                    try await self.nameClusterChunk(prompt: prompt, index: index, run: run)
                }
            }
            while nextIndex < min(maxConcurrentNamingCalls, chunks.count) { enqueueNext() }
            while let answered = try await group.next() {
                naming.add(answered.dictionary, single: run.single)
                progress?.done += 1
                progress?.current = "Named \(naming.names.count) of \(clusters.count) components"
                // Live; saved at the end. A single call is the whole naming, so its answer is saved as it lands.
                show(naming, of: clusters, save: run.single, db: run.db)
                if nextIndex < chunks.count {
                    try Task.checkCancellation()
                    enqueueNext()
                }
            }
        }
        return naming
    }

    private func groupingRequest(_ clusters: [XRayCluster.Cluster], names: [String: [String: Any]],
                                 plan: XRayDigest.Plan) -> CLICompletion.Request {
        let lines = clusters.map { cluster -> String in
            let item = names[cluster.id]
            return "- \(cluster.id) (group \(cluster.group); name in \(LogicalView.nameLanguage(cluster, plan: plan))): \(item?["name"] as? String ?? cluster.id) — \(item?["purpose"] as? String ?? "")"
        }
        var request = CLICompletion.Request(
            project: project,
            prompt: plan.overview + "\n\nComponents:\n" + lines.joined(separator: "\n"),
            systemPrompt: """
            You are a software architect. Group these components into 5-12 SUBSYSTEMS (fewer for a small project) by what \
            they do for the user (every component id in exactly one), then name the whole system and say in 2-3 sentences what it does. \
            Components with the same "group" are closely related. Subsystem and system names in \(LogicalView.projectNameLanguage(plan)). \
            Be concise.
            """ + "\n\n" + Self.graphLanguageLine,
            jsonSchema: ["type": "object",
                         "properties": ["system": Self.systemSchema, "subsystems": Self.groupingSchema],
                         "required": ["system", "subsystems"]])
        request.timeout = 180
        return request
    }

    /// Move a folder or file to another component (user override), or back to the
    /// AI's choice when `component` is empty.
    func setComponent(path: String, component: String, db: SemanticDatabase?) {
        guard var next = snapshot else { return }
        if component.isEmpty { next.overrides[path] = nil } else { next.overrides[path] = component }
        next = LogicalView.apply(next)
        commit(next, db: db)
    }
}
