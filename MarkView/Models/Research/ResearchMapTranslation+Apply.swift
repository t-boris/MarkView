import Foundation

/// Putting a checked answer onto the map.
extension ResearchMapTranslation {

    // MARK: - Applying

    struct Applied: Equatable {
        /// Ids whose text was replaced (a node that kept only its diagrams is in here too).
        var translated: [String] = []
        /// Ids that kept their original text: missing from the answer, or failing the checks.
        var keptOriginal: [String] = []
        /// Ids translated except for the Mermaid blocks that changed structure, which kept their original.
        var diagramKept: [String] = []
        /// Ids in the answer that are not nodes of this batch.
        var ignored: [String] = []
        var titleTranslated = false
        var questionTranslated = false
        var translatedCount: Int { translated.count }
    }

    /// Puts the checked texts of the answer onto `map`. Only titles, tags, descriptions, evidence texts, the title and the
    /// question change; the answer is checked here again, so a caller cannot apply an answer that failed.
    @discardableResult
    static func apply(answer: Answer, to map: inout ResearchMap, ids: [String]) -> Applied {
        let problems = check(answer: answer, map: map, ids: ids)
        var applied = Applied()
        applied.ignored = problems.filter { $0.code == "unknown" }.map(\.node)
        for id in ids {
            guard let index = map.index(of: id) else { continue }
            let failing = problems.contains { $0.node == id && $0.severity == .error }
            guard !failing, let node = answer.nodes.first(where: { $0.id == id }),
                  let diagramKept = replaceTexts(ofNodeAt: index, with: node, in: &map) else {
                applied.keptOriginal.append(id)
                continue
            }
            if diagramKept { applied.diagramKept.append(id) }
            applied.translated.append(id)
        }
        applyMapTexts(of: answer, to: &map, ids: ids, applied: &applied)
        return applied
    }

    /// Writes the translated texts of one node. Returns whether a Mermaid block kept its original, or nil when the map
    /// refused a value; the node is then left whole.
    private static func replaceTexts(ofNodeAt index: Int, with node: Answer.Node, in map: inout ResearchMap) -> Bool? {
        let original = map.nodes[index]
        var description = original.description.isEmpty ? "" : ResearchMap.clean(description: node.description)
        var diagramKept = false
        if !original.description.isEmpty {
            let restored = restoringChangedDiagrams(in: description, from: original.description)
            diagramKept = restored.changed
            description = restored.text
        }
        let tags = original.tags.isEmpty ? [] : ResearchMap.clean(tags: node.tags)
        do {
            try map.update(id: original.id, .init(title: node.title, tags: tags, description: description))
        } catch {
            // The caller records the node in `keptOriginal`, which is how the refusal is reported.
            map.nodes[index] = original
            return nil
        }
        if let at = map.index(of: original.id) {
            for (i, text) in node.evidence.enumerated() where i < map.nodes[at].evidence.count {
                map.nodes[at].evidence[i].text = squeeze(text)
            }
        }
        return diagramKept
    }

    /// The title and the question of the map belong to the batch with the root node.
    private static func applyMapTexts(of answer: Answer, to map: inout ResearchMap, ids: [String], applied: inout Applied) {
        guard let root = map.root, ids.contains(root.id) else { return }
        // The title of the map is the title of its root node: a translated root already carries it; otherwise the answer's own title is used.
        if applied.translated.contains(root.id) {
            applied.titleTranslated = true
        } else if let title = answer.title.map(squeeze), !title.isEmpty, (try? map.update(id: root.id, .init(title: title))) != nil {
            applied.titleTranslated = true
        }
        if let question = answer.question.map({ ResearchMap.clean(description: $0) }), !question.isEmpty {
            map.question = question
            applied.questionTranslated = true
        }
    }

    /// The translated description with every Mermaid block whose structure differs from the original's replaced by the
    /// original block (the blocks pair up by position; `check` guarantees the counts are equal).
    private static func restoringChangedDiagrams(in translated: String, from original: String) -> (text: String, changed: Bool) {
        let before = mermaidBlocks(in: original), after = mermaidBlocks(in: translated)
        guard before.count == after.count, !before.isEmpty else { return (translated, false) }
        var lines = translated.components(separatedBy: "\n")
        var changed = false
        // From the last block to the first, so the line numbers of the earlier ones stay valid.
        for index in stride(from: after.count - 1, through: 0, by: -1)
        where skeleton(ofMermaid: before[index].source) != skeleton(ofMermaid: after[index].source) {
            lines.replaceSubrange(after[index].open...after[index].close, with: before[index].lines)
            changed = true
        }
        return (lines.joined(separator: "\n"), changed)
    }
}
