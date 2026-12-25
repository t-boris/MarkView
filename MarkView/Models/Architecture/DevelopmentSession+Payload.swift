import Foundation
import MarkViewCore

/// What one X-Ray tab's page shows of the Development session: the marks of its own diagram, by its own scope.
extension DevelopmentSession {
    /// The X-Ray a tab shows, as far as the session reads it.
    struct Diagram: Sendable {
        /// The tab's scope (`XRayScope`): "" for the project, a folder's path, or the pull request's.
        let scope: String
        let snapshot: ArchitectureSnapshot?
        let outlines: [String: XRayContent.Outline]
        /// The semantic source index used by Code and Logical views so element IDs match the rendered page 1-to-1.
        let sourceIndex: SourceIndexSnapshot?
        /// The project's own X-Ray: a file it has an element for counts in every tab, also outside a folder's scope.
        let projectSnapshot: ArchitectureSnapshot?
        /// The files of the change the tab shows, when it shows one.
        let changeFiles: Set<String>?

        var developmentScope: DevelopmentScope {
            if let changeFiles { return .files(changeFiles) }
            return scope.isEmpty ? .project : .folder(scope)
        }
    }

    /// One differing file as a tab lists it.
    struct FileEntry: Encodable {
        /// The path the tab's own X-Ray names the file by.
        let local: String
        let detail: DevelopmentFileDetail
    }

    struct State: Encodable {
        var on = false
        var ready = false
        /// Seconds since 1970 of the session baseline.
        var startedAt: Double?
        /// project | folder | change
        var scope = "project"
        var counts = DevelopmentCounts(project: 0, inScope: 0)
        var marks: [String: DevelopmentMark] = [:]
        /// The removed elements of each view, by view id.
        var ghosts: [String: [DevelopmentGhost]] = [:]
        var files: [FileEntry] = []
        var organism: OrganismRevisionDiff?
        var organismBehind = false
        /// False while the project's Organism has not been analysed in this window: no Organism diff is made then.
        var organismInUse = false
    }

    private struct Built: Sendable {
        let json: String
        /// The project paths of the files the diagram has an element for now.
        let represented: Set<String>
    }

    private struct Request: Sendable {
        let diagram: Diagram
        /// The project paths of the files an X-Ray has had an element for in this session.
        let represented: Set<String>
        let changes: [DevelopmentFileChange]
        /// The text each modified or removed file had at the baseline, by its project path.
        let baselineTexts: [String: String]
        let activity: DevelopmentActivity
        let ledger: DevelopmentAnalysisLedger
        let organism: OrganismRevisionDiff?
        let organismBehind: Bool
        let organismInUse: Bool
        let startedAt: Date?
        let ready: Bool
        let now: Date
    }

    /// The state for the page of the tab that shows `store` under `scope`, as JSON. The diagram is read and the marks
    /// are computed off the main thread.
    func stateJSON(scope: String, store: ArchitectureStore, project: ArchitectureStore) async -> String {
        guard isOn else { return Self.encode(State()) }
        // The Organism may have been analysed since the last change: its diff of the session is due then.
        analyseOrganism()
        let isChange = scope == XRayScope.pullRequest
        let diagram = Diagram(
            scope: isChange ? "" : scope, snapshot: store.snapshot, outlines: store.outlines,
            sourceIndex: store.sourceIndex,
            projectSnapshot: project.snapshot,
            changeFiles: isChange ? Set(store.review.prOverlay?.files.map(\.path) ?? []) : nil)
        var baselineTexts: [String: String] = [:]
        for change in changes where change.kind != .added { baselineTexts[change.path] = change.before }
        let request = Request(
            diagram: diagram, represented: representedPaths, changes: changes.map(Self.fileChange), baselineTexts: baselineTexts,
            activity: activity, ledger: ledger, organism: organismDiff, organismBehind: organismBehind,
            organismInUse: organismInUse, startedAt: startedAt, ready: isReady, now: clock.now())
        let generation = self.generation
        let built = await Task.detached(priority: .userInitiated) { Self.build(request) }.value
        // A file that is removed later is still told as one the X-Ray had an element for.
        if generation == self.generation { representedPaths.formUnion(built.represented) }
        return built.json
    }

    private nonisolated static func encode(_ state: State) -> String {
        (try? JSONEncoder().encode(state)).map { String(decoding: $0, as: UTF8.self) } ?? "{\"on\":false}"
    }

    /// The elements of every view the page draws: the snapshot's views with the parts of their files, the Code view,
    /// and the Logical (`functional`) view, built with the same `sourceIndex` as `ArchitectureStore`.
    private nonisolated static func elements(of diagram: Diagram) -> [String: [DevelopmentElement]] {
        guard let snapshot = diagram.snapshot else { return [:] }
        let outlined = XRayContent.addingOutlines(to: snapshot, outlines: diagram.outlines)
        var views = outlined.views.filter { $0.id != "code" && $0.id != "functional" }
        let code = CodeArchitecture.view(outlined, index: diagram.sourceIndex)
        views.append(code)
        var functionalByID: [String: ArchNode] = [:]
        if let index = diagram.sourceIndex {
            let functional = FunctionalArchitecture.view(outlined, index: index, code: code)
            views.append(functional)
            functionalByID = Dictionary(functional.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        let codePathByID = Dictionary(code.nodes.compactMap { node in
            node.path.map { (node.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
        var result: [String: [DevelopmentElement]] = [:]
        for view in views {
            if view.id == "functional" {
                result[view.id] = view.nodes.map { node in
                    let extra = functionalPaths(of: node, functionalByID: functionalByID, codePathByID: codePathByID)
                    return DevelopmentElement(
                        id: node.id, parent: node.parent, path: node.path, name: node.name, kind: node.kind,
                        extraPaths: extra
                    )
                }
            } else {
                result[view.id] = view.nodes.map {
                    DevelopmentElement(id: $0.id, parent: $0.parent, path: $0.path, name: $0.name, kind: $0.kind)
                }
            }
        }
        return result
    }

    /// Resolves source file paths backing a Logical (`functional`) node via its Code `implementations` and `reference`.
    private nonisolated static func functionalPaths(
        of node: ArchNode,
        functionalByID: [String: ArchNode],
        codePathByID: [String: String]
    ) -> [String] {
        var paths = Set<String>()
        var seen = Set<String>()
        var current: ArchNode? = node
        while let item = current, seen.insert(item.id).inserted {
            if let path = item.path, !path.isEmpty { paths.insert(path) }
            for symbol in item.implementations ?? [] {
                if let path = codePathByID[symbol], !path.isEmpty { paths.insert(path) }
            }
            current = item.reference.flatMap { functionalByID[$0] }
        }
        if let own = node.path { paths.remove(own) }
        return paths.sorted()
    }

    /// The parts each modified or removed file had at the baseline, for the view that draws the parts of files: the
    /// declarations of its text then, read the way the X-Ray reads them. A file whose parts the assistant named is
    /// left out, since its baseline was never read that way, and so is a file that is still there whose parts are not drawn.
    private nonisolated static func baselineParts(_ request: Request, scope: DevelopmentScope) -> [String: [DevelopmentPart]] {
        var parts: [String: [DevelopmentPart]] = [:]
        let removed = Set(request.changes.filter { $0.status == .removed }.map(\.path))
        for (path, text) in request.baselineTexts where scope.contains(path) {
            let local = scope.local(path)
            // The parts of a file that is still there are compared with the ones drawn now: they must be known.
            guard let drawn = request.diagram.outlines[local] else {
                if removed.contains(path) { parts[local] = declarations(of: text, path: path) }
                continue
            }
            guard drawn.source == "structure" else { continue }
            parts[local] = declarations(of: text, path: path)
        }
        return parts.filter { !$0.value.isEmpty }
    }

    private nonisolated static func declarations(of text: String, path: String) -> [DevelopmentPart] {
        let language = FileType.codeLanguage(for: URL(fileURLWithPath: path))
        guard let outline = XRayContent.codeOutline(text: text, language: language, signature: "") else { return [] }
        return outline.collections.flatMap { $0.groups.flatMap { $0.items.map { DevelopmentPart(name: $0.name) } } }
    }

    private nonisolated static func build(_ request: Request) -> Built {
        let diagram = request.diagram
        let scope = diagram.developmentScope
        let current = elements(of: diagram)
        let represented = request.represented.union(representedNow(diagram, current: current))
        var state = State(on: true, ready: request.ready, startedAt: request.startedAt?.timeIntervalSince1970)
        state.scope = diagram.changeFiles != nil ? "change" : (diagram.scope.isEmpty ? "project" : "folder")
        state.organismInUse = request.organismInUse
        guard request.ready else { return Built(json: encode(state), represented: represented) }

        let shown = DevelopmentSessionDiff.shown(request.changes, represented: represented)
        state.counts = DevelopmentSessionDiff.counts(shown, scope: scope)
        let inScope = shown.filter { scope.contains($0.path) }.sorted { $0.path < $1.path }
        var files: [String: DevelopmentFileState] = [:]
        for change in inScope {
            let active = request.activity.isActive(change.path, at: request.now)
            files[scope.local(change.path)] = DevelopmentFileState(
                status: change.status, active: active, behind: request.ledger.isBehind(change))
            state.files.append(FileEntry(local: scope.local(change.path), detail: request.ledger.detail(
                for: change, lastChange: request.activity.lastChange(of: change.path), active: active)))
        }
        // The parts of files are drawn in one view only.
        let partsView = current["logical"] != nil ? "logical" : "modules"
        let parts = files.isEmpty ? [:] : baselineParts(request, scope: scope)
        for (view, nodes) in current {
            let shownView = DevelopmentMarks.presentation(current: nodes, files: files, baselineParts: view == partsView ? parts : [:])
            state.marks.merge(shownView.marks) { first, _ in first }
            if !shownView.ghosts.isEmpty { state.ghosts[view] = shownView.ghosts }
        }
        if !inScope.isEmpty, let organism = request.organism {
            state.organism = diagram.scope.isEmpty ? organism : OrganismRevisionDiffAnalyzer.applyFolderScope(organism, folderPath: diagram.scope)
        }
        state.organismBehind = !inScope.isEmpty && request.organismBehind
        return Built(json: encode(state), represented: represented)
    }

    /// The project paths of the files the X-Ray has an element for now. A folder's X-Ray names its files from the
    /// folder, so its paths are put back under it.
    private nonisolated static func representedNow(_ diagram: Diagram, current: [String: [DevelopmentElement]]) -> Set<String> {
        let folder = diagram.changeFiles == nil ? diagram.scope : ""
        var paths = Set<String>()
        for view in diagram.projectSnapshot?.views ?? [] {
            for node in view.nodes { if let path = node.path, !path.isEmpty { paths.insert(path) } }
        }
        for path in current.values.joined().compactMap(\.path) where !path.isEmpty {
            paths.insert(folder.isEmpty ? path : folder + "/" + path)
        }
        return paths
    }
}
