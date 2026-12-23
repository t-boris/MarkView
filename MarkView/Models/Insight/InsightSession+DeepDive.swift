import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension InsightSession {
    /// User-typed deep-dive on a custom topic (footer input). Creates a child
    /// of the CURRENT node scoped to all source files, with the user's topic
    /// as the label/hint. Same Phase 1+2 pipeline as `expand(...)`. Reuses
    /// existing child if a previous custom dive used the same topic.
    func expandCustom(topic: String) async {
        guard let parent = currentNode() else {
            showError("no current node to expand from", retryable: false)
            return
        }
        let trimmed = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Reuse existing child for the same custom topic (label + hint match).
        if let existing = existingChild(of: parent, label: trimmed, hint: trimmed) {
            AppLog.insight.notice("expandCustom: reusing existing child for topic '\(Self.sanitizeForLog(trimmed))'")
            await navigateTo(nodeId: existing)
            return
        }

        // The person asked for this dive instead of the one they started before.
        activeTask?.cancel()
        activeTask = nil

        // Empty files = use all.
        let nodeId = addChild(of: parent, title: trimmed, scope: .topic(label: trimmed, hint: trimmed, files: []))
        currentNodeId = nodeId
        resetNodeView()
        statusMessage = "Phase 1: analyzing \(mdFiles.count) files for custom dive..."

        startPipeline(nodeId)
    }

    /// User clicked an inline 🤿 deep-dive control. Cancels the generation started by hand before,
    /// creates a child node scoped by the topic, and runs the same Phase 1 → Phase 2 →
    /// cache-write pipeline (`runPipeline`).
    func expand(sectionId: String, topicIndex: Int) async {
        guard let parent = currentNode() else {
            showError("no current node to expand from", retryable: false)
            return
        }
        guard let topic = deepDiveTopic(sectionId: sectionId, topicIndex: topicIndex, of: parent) else { return }

        if let existing = existingChild(of: parent, label: topic.label, hint: topic.hint) {
            AppLog.insight.notice("expand: reusing existing child for topic '\(Self.sanitizeForLog(topic.label))' (no regen)")
            await navigateTo(nodeId: existing)
            return
        }

        // Validate scope_hint paths now (Decision 10 §6). Any number of files: large scopes
        // go to the CLI as a catalog with read-only folder access.
        let validated = validateScopeHint(topic.scopeHint)

        // The person asked for this deep dive instead of the one they started before, so a
        // double-click starts one pipeline.
        activeTask?.cancel()
        activeTask = nil

        let nodeId = addChild(of: parent, title: topic.label, scope: .topic(label: topic.label, hint: topic.hint, files: validated))
        currentNodeId = nodeId
        resetNodeView()
        let scopedCount = validated.isEmpty ? mdFiles.count : validated.count
        statusMessage = "Phase 1: analyzing \(scopedCount) files..."

        startPipeline(nodeId)
    }

    /// The topic a deep-dive click names; nil, with the reason shown, when the node has no such topic.
    ///
    /// Bounds-check is defense-in-depth — T5 parent JS validates `topicIndex` against
    /// the section's `deepDiveTopics.length`, but we re-check here so a compromised
    /// JS context cannot panic the session via an out-of-range index.
    private func deepDiveTopic(sectionId: String, topicIndex: Int, of parent: InsightNode) -> InsightDeepDiveTopic? {
        guard let parentSkeleton = parent.skeleton else {
            showError("current node skeleton not yet available", retryable: true)
            return nil
        }
        guard let section = parentSkeleton.sections.first(where: { $0.id == sectionId }) else {
            AppLog.insight.error("expand: unknown sectionId \(Self.sanitizeForLog(sectionId))")
            showError("unknown section", retryable: false)
            return nil
        }
        guard let topics = section.deepDiveTopics,
              topicIndex >= 0,
              topicIndex < topics.count else {
            AppLog.insight.notice("expand: topicIndex \(topicIndex) out of bounds (topics: \(section.deepDiveTopics?.count ?? 0))")
            showError("deep-dive index out of bounds", retryable: false)
            return nil
        }
        return topics[topicIndex]
    }

    /// The child of `parent` an earlier deep dive made for the topic `label` and `hint` (the topic id is internal to the
    /// skeleton, so the title and hint are what match). Reusing it saves the ~60 s Phase 1 call: the child still carries its
    /// skeleton and per-section buffers in memory, and `navigateTo` restores them directly.
    func existingChild(of parent: InsightNode, label: String, hint: String) -> UUID? {
        parent.children.first { id in
            guard case .topic(let childLabel, let childHint, _)? = nodes[id]?.scope else { return false }
            return childLabel == label && childHint == hint
        }
    }

    /// A new pending child of `parent`, linked into the tree; the caller runs its pipeline.
    func addChild(of parent: InsightNode, title: String, scope: NodeScope) -> UUID {
        let child = InsightNode(parentId: parent.id, level: parent.level + 1, title: title, scope: scope)
        nodes[child.id] = child
        parent.children.append(child.id)
        // Memory cap check after node creation (Decision 10 §7).
        enforceSessionMemoryCap()
        return child.id
    }
}
