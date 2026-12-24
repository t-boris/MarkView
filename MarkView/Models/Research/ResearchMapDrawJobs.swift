import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Draw (REQ-012, DEC-013): the AI draws a diagram of a node with the Graph Creator's generator and its checks, and adds it
/// as a child of that node: a diagram node whose description holds the Mermaid block, the question and the takeaway, and
/// whose evidence lists the files the diagram rests on. The node itself is unchanged.
extension ResearchJobs {
    /// What the person asked to have drawn.
    private struct DrawAction {
        let file: URL
        let root: URL
        let node: String
        let kind: DiagramKind
        let instruction: String

        var name: String { kind == .custom ? "Diagram" : kind.title }
    }

    /// Returns a one-line reason when it cannot start.
    func drawMap(file: URL, node: String, kindID: String, instruction: String) -> String? {
        guard let host, let maps, let root = project.root else { return "No project is open." }
        guard let kind = DiagramKind(rawValue: kindID), ResearchMap.drawKinds.contains(where: { $0.id == kindID }) else {
            return "Choose one of the diagram types."
        }
        let wanted = String(instruction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        if kind == .custom && wanted.isEmpty { return "Say what the diagram should show." }
        if isRunning(on: file) { return "An AI job is already working on this map; draw when it has finished." }
        guard case .success(let map)? = maps.text(of: file).map({ ResearchMap.parse($0) }), let target = map.node(node) else {
            return "That node no longer exists."
        }
        let action = DrawAction(file: file, root: root, node: node, kind: kind, instruction: wanted)
        launch(kind: .mapDraw, file: file, title: "Draw \(action.name.lowercased()): " + Self.title(target.title)) { [weak host, weak maps, weak project] job in
            guard host != nil, let maps, let project else { return nil }
            return await Self.draw(action, maps: maps, project: project, job: job)
        }
        return nil
    }

    private static func draw(_ action: DrawAction, maps: ResearchMapController, project: any ProjectProviding,
                             job: JobHandle) async -> String? {
        // The map as it is now, not as it was when the action was chosen.
        guard case .success(let current)? = maps.text(of: action.file).map({ ResearchMap.parse($0) }),
              let from = current.node(action.node) else { return "That node no longer exists." }
        do {
            let order = diagramOrder(action, of: from, in: current)
            let spec = try await DiagramAI.generate(order, observers: DiagramAI.Observers(
                onStage: { stage in Task { @MainActor in job.update(stage) } },
                record: { result in Task { @MainActor in result.record(in: project.database) } }))
            job.update("Adding the diagram to the map")
            return addDiagram(spec, action, maps: maps)
        } catch is CancellationError {
            return "Drawing stopped. The map is unchanged."
        } catch {
            return "The diagram could not be drawn: \(error.localizedDescription)"
        }
    }

    /// The generator's request for a diagram of `node`, with its place in the map and its findings.
    private static func diagramOrder(_ action: DrawAction, of node: ResearchMap.Node, in map: ResearchMap) -> DiagramAI.Order {
        var path: [String] = []
        var cursor: ResearchMap.Node? = node
        while let item = cursor, path.count < 12 {
            path.insert(item.title, at: 0)
            cursor = item.parent.isEmpty ? nil : map.node(item.parent)
        }
        let evidence = node.evidence.map { (label: $0.label.rawValue, text: $0.text, source: $0.source) }
        let drawn = DiagramAI.MapNode(question: map.question, path: path, title: node.title,
                                      text: node.description, evidence: evidence)
        let prompt = DiagramAI.mapPrompt(kind: action.kind, instruction: action.instruction, node: drawn, root: action.root)
        let language = DiagramAI.mapLanguage(title: node.title, nodeText: node.description, evidence: evidence)?.code
        return DiagramAI.Order(prompt: prompt, root: action.root, label: "map-draw:\(action.kind.rawValue)",
                               system: DiagramAI.mapSystem, expectedLanguage: language)
    }

    private static func addDiagram(_ spec: DiagramSpec, _ action: DrawAction, maps: ResearchMapController) -> String? {
        var description = "```mermaid\n\(DiagramAI.plainMermaid(spec, kind: action.kind))\n```"
        if !spec.question.isEmpty { description += "\n\n**Question:** \(spec.question)" }
        if !spec.takeaway.isEmpty { description += "\n\n**Takeaway:** \(spec.takeaway)" }
        if let omitted = spec.omitted { description += "\n\n**Left out:** \(omitted)" }
        let evidence = spec.nodes.compactMap { item -> ResearchMap.Evidence? in
            guard let source = item.source, !source.isEmpty else { return nil }
            return ResearchMap.Evidence(label: .projectFact, text: item.label + (item.note.map { ": " + $0 } ?? ""), source: source)
        }
        let title = spec.title.isEmpty ? action.name : spec.title
        let key = action.file.standardizedFileURL.path
        let result = maps.update(action.file) { map in
            guard map.node(action.node) != nil else { throw ResearchMap.Rejection(message: "That node no longer exists.") }
            let id = try map.addNode(parent: action.node, draft: ResearchMap.Draft(title: title, description: description, evidence: evidence))
            try map.update(id: id, .init(visual: "diagram"))
            // The next snapshot of this map tells the page to show and select the new child.
            maps.jobCreated[key] = id
        }
        switch result {
        case .rejected(let problem), .unreadable(let problem):
            maps.jobCreated[key] = nil
            return "The diagram could not be added to the map: \(problem)"
        case .done:
            return nil
        }
    }
}
