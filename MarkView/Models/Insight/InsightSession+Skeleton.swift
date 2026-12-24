import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension InsightSession {
    // MARK: - Phase 1: skeleton via tool_use (delegated to GraphRAG)

    /// Delegates to `graphRAG.buildSkeleton(...)` — T4 owns the entire phase 1 surface
    /// (prompt composition + toolCall invocation + parse + fallback skeleton on
    /// schema violation). This method only:
    ///   - flips the node status,
    ///   - calls T4's helper,
    ///   - validates section ids + deep-dive topic ids unique within skeleton,
    ///   - publishes the parsed skeleton + initialises per-section state.
    func phase1Skeleton(for nodeId: UUID) async throws -> InsightSkeleton {
        guard let node = nodes[nodeId] else {
            throw InsightSessionError.pipeline("phase1Skeleton: node \(nodeId) evicted")
        }
        node.status = .generatingSkeleton

        guard let rag = graphRAG else {
            throw InsightSessionError.pipeline("GraphRAG required for insight generation")
        }

        let scopedFiles = skeletonSources(for: node)

        try Task.checkCancellation()
        let parsed = try await rag.buildSkeleton(
            folderURL: folderURL,
            mdFiles: scopedFiles,
            scopeLabel: node.scope.label,
            scopeHint: node.scope.hint,
            contentType: contentType
        )
        try Task.checkCancellation()

        let validated = validatedSkeleton(parsed)
        publish(validated, on: node)
        return validated
    }

    /// The files the skeleton of `node` is built from. For deep-dive topic nodes, mdFiles narrows to the topic's validated
    /// scope. If the validated scope ends up with zero readable files (LLM emitted hallucinated paths that all fail the
    /// file-exists check), the full session mdFiles are used instead of failing the deep-dive.
    private func skeletonSources(for node: InsightNode) -> [URL] {
        let scopedFiles: [URL]
        let scopeKind: String
        switch node.scope {
        case .folderRoot:
            scopedFiles = mdFiles
            scopeKind = "folderRoot"
        case .topic(let label, _, let files):
            // Only keep paths that actually exist on disk RIGHT NOW.
            let existing = files.filter { FileManager.default.fileExists(atPath: $0.path) }
            scopedFiles = existing.isEmpty ? mdFiles : existing
            scopeKind = "topic('\(label.prefix(40))') hint=\(files.count) existing=\(existing.count) effective=\(scopedFiles.count)"
        }
        WebViewBridge.logInsightDiag("phase1Skeleton START node=\(node.id.uuidString.prefix(8)) scope=\(scopeKind) mdFiles=\(mdFiles.count) scopedFiles=\(scopedFiles.count) firstFile=\(scopedFiles.first?.path.prefix(80) ?? "(none)")")
        return scopedFiles
    }

    /// Defense-in-depth: section ids and deep-dive topic ids must be unique. T4's tool_use schema doesn't enforce this
    /// server-side. On collision we keep the first occurrence and log; we do NOT throw because that would degrade UX.
    private func validatedSkeleton(_ parsed: InsightSkeleton) -> InsightSkeleton {
        var seenSectionIds = Set<String>()
        var validatedSections: [InsightSection] = []
        for section in parsed.sections {
            guard seenSectionIds.insert(section.id).inserted else {
                AppLog.insight.notice("phase1: duplicate section id '\(Self.sanitizeForLog(section.id))' — dropping")
                continue
            }
            logInvalidScopeHint(of: section)
            logDuplicateTopicIds(of: section)
            validatedSections.append(section)
        }
        return InsightSkeleton(
            title: parsed.title,
            suggestedTheme: parsed.suggestedTheme,
            sections: validatedSections
        )
    }

    /// Reports how many of a section's scope_hint paths are invalid; a nil or empty hint means the section uses all files.
    /// The hint is not rewritten here: T4's `buildSectionPrompt` re-validates against folderURL on each call, so leaving
    /// the (possibly noisy) original is fine. Logging the rejection rate is the deliverable.
    private func logInvalidScopeHint(of section: InsightSection) {
        guard let hint = section.scopeHint, !hint.isEmpty else { return }
        let validURLs = validateScopeHint(hint)
        if validURLs.count != hint.count {
            AppLog.insight.error("phase1: section '\(Self.sanitizeForLog(section.id))' had \(hint.count - validURLs.count) invalid scope_hint paths (kept \(validURLs.count))")
        }
    }

    private func logDuplicateTopicIds(of section: InsightSection) {
        var seenTopicIds = Set<String>()
        for topic in section.deepDiveTopics ?? [] where !seenTopicIds.insert(topic.id).inserted {
            AppLog.insight.notice("phase1: section '\(Self.sanitizeForLog(section.id))' duplicate topic id '\(Self.sanitizeForLog(topic.id))'")
        }
    }

    /// Stores the skeleton on its node with a pending state per section, and shows both when the node is on screen.
    private func publish(_ validated: InsightSkeleton, on node: InsightNode) {
        node.skeleton = validated
        if currentNodeId == node.id {
            skeleton = validated
            skeletonReady = true
        }

        var initialStates: [String: SectionState] = [:]
        for section in validated.sections {
            initialStates[section.id] = SectionState()
        }
        node.sectionStates = initialStates
        if currentNodeId == node.id {
            currentNodeSections = initialStates
            // Phase 1 success — concrete completion message before phase 2 fires.
            statusMessage = "Phase 1: built skeleton (\(validated.sections.count) sections) ✓"
        }
    }
}
