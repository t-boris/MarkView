import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The state of the "I need to understand" answers: retrying, saving, and showing their evidence on the map.
extension XRayFilterStore {
    struct UnderstandingState: Encodable {
        var question: String
        var state: String = "loading"
        var message: String = "Reading the project and its history…"
        var answer: UnderstandingAnswer?
        var saveMessage: String?
        var attachments: [String] = []
    }
    func clearUnderstandingAttachments(filterId: String? = nil) {
        let folders: [URL]
        if let filterId { folders = understandingAttachmentFolders.removeValue(forKey: filterId).map { [$0] } ?? [] }
        else { folders = Array(understandingAttachmentFolders.values); understandingAttachmentFolders = [:] }
        // task: deletes folders nothing refers to any more; it ends on its own and must finish even when the window closes meanwhile
        Task.detached { for folder in folders { try? FileManager.default.removeItem(at: folder) } }
    }

    func retryUnderstanding(filterId: String, root: URL, db: SemanticDatabase?) {
        guard understandingAnswers[filterId]?.state == "failed",
              let filter = temporaryFilter, filter.id == filterId else { return }
        let retryCopy = understandingAnswers[filterId]?.attachments.isEmpty == true
            ? understandingInputAttachments[filterId] : nil
        understand(filter: filter, root: root, db: db, attachments: retryCopy)
    }

    func understandingSource(filterId: String, sourceId: String) -> UnderstandingAnswer.Source? {
        understandingAnswers[filterId]?.answer?.sources.first { $0.id == sourceId }
    }

    func saveUnderstanding(filterId: String, root: URL, author: String) async -> URL? {
        guard let state = understandingAnswers[filterId], state.state == "ready", let answer = state.answer,
              state.saveMessage != "Saving…" else { return nil }
        understandingAnswers[filterId]?.saveMessage = "Saving…"
        host.bump()
        let date = FeatureStore.today
        do {
            let file = try await Task.detached {
                try answer.save(question: state.question, root: root, author: author, date: date,
                    attachments: state.attachments.map { root.appendingPathComponent($0) })
            }.value
            understandingAnswers[filterId]?.saveMessage = "Saved as " + file.lastPathComponent
            host.bump()
            return file
        } catch {
            understandingAnswers[filterId]?.saveMessage = "Could not save: " + error.localizedDescription
            host.bump()
            return nil
        }
    }

    /// Scans and analysis may finish while the answer runs. Keep transient evidence
    /// outside their persisted snapshots, and project it onto the current graph.
    func withUnderstandingEvidence(_ value: ArchitectureSnapshot) -> ArchitectureSnapshot {
        guard !understandingRatings.isEmpty || !understandingAnswers.isEmpty else { return value }
        var next = value
        let sections = ArchitectureStore.bookSections(in: value)
        for (id, ratings) in understandingRatings {
            var table = ratings
            if let answer = searchAnswers[id] {
                table.merge(Self.searchTable(Self.places(of: answer), sections: sections, confirmed: true)) { _, confirmed in confirmed }
            }
            next.ratings[id] = table
        }
        Self.addCitedSources(of: understandingAnswers.values, to: &next)
        return next
    }

    private static func places(of answer: SearchAnswer) -> [XRaySearch.Place] {
        answer.steps.flatMap { step -> [XRaySearch.Place] in
            step.places.map { (place) -> XRaySearch.Place in
                XRaySearch.Place(path: place.path, start: place.start, end: place.end, title: place.title, why: place.why, step: step.title)
            }
        }
    }

    /// The agent may cite a readable source the scanner does not index (for example
    /// an uncommon extension). Give it a transient, selectable place in Structure,
    /// and documents a place in Docs as well. These nodes are never persisted.
    private static func addCitedSources(of states: some Sequence<UnderstandingState>, to snapshot: inout ArchitectureSnapshot) {
        let all: [UnderstandingAnswer.Source] = states.flatMap { (state: UnderstandingState) -> [UnderstandingAnswer.Source] in
            state.answer?.sources ?? []
        }
        let cited: [UnderstandingAnswer.Source] = all.filter { (source: UnderstandingAnswer.Source) -> Bool in
            source.kind == .code || source.kind == .document
        }
        for source in cited {
            let views: [String] = source.kind == UnderstandingAnswer.Source.Kind.document ? ["modules", "docs"] : ["modules"]
            for viewId in views {
                addNode(for: source, viewId: viewId, to: &snapshot)
            }
        }
    }

    private static func addNode(for source: UnderstandingAnswer.Source, viewId: String, to snapshot: inout ArchitectureSnapshot) {
        guard let i = snapshot.views.firstIndex(where: { $0.id == viewId }),
              !snapshot.views[i].nodes.contains(where: { $0.path == source.path }) else { return }
        let prefix = viewId == "modules" ? "m:" : "d:"
        let parent = snapshot.views[i].nodes.first { $0.kind == "root" }?.id
        snapshot.views[i].nodes.append(ArchNode(id: prefix + source.path, parent: parent,
            kind: viewId == "modules" ? "file" : "doc", name: (source.path as NSString).lastPathComponent,
            path: source.path, files: 1, summary: source.label))
    }
}
