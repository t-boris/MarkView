import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension InsightSession {
    // MARK: - One section

    /// What the assistant is asked for one section.
    struct SectionRequest: Sendable {
        let sectionId: String
        let systemPrompt: String
        let userMessage: String
        let readableFolder: URL?
    }

    /// The files a node's sections are written from: a topic without files of its own uses them all.
    private func sourceFiles(of scope: NodeScope) -> [URL] {
        switch scope {
        case .folderRoot: return mdFiles
        case .topic(_, _, let files): return files.isEmpty ? mdFiles : files
        }
    }

    /// `buildSectionPrompt` is pure and side-effect-free, so the (system, user) pair is materialised here, on the MainActor,
    /// into Sendable strings the section tasks can carry.
    private func sectionRequest(for section: InsightSection, files: [URL], rag: GraphRAG) -> SectionRequest {
        let prompts = rag.buildSectionPrompt(section: section, allFiles: files, folderURL: folderURL, contentType: contentType)
        return SectionRequest(sectionId: section.id, systemPrompt: prompts.systemPrompt, userMessage: prompts.userMessage,
                              readableFolder: prompts.needsFolderAccess ? folderURL : nil)
    }

    /// Streams one section into its node and marks it ready. Deltas hop back to the MainActor for state mutation.
    private func streamSection(_ request: SectionRequest, into nodeId: UUID, operation: AssistantOperation) async throws {
        let sectionId = request.sectionId
        let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(
            CLICompletion.Request(project: project, prompt: request.userMessage, systemPrompt: request.systemPrompt,
                                  readableFolder: request.readableFolder),
            as: operation,
            onDelta: { [weak self] chunk in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.appendSectionDelta(sectionId: sectionId, chunk: chunk, forNodeId: nodeId)
                }
            }
        )
        result.record(in: graphRAG?.db)
        markSectionReady(sectionId: sectionId, forNodeId: nodeId)
    }

    // MARK: - Retry

    /// Retry one failed Phase-2 section on the current node. Resets just
    /// that section's buffer + status, re-runs streamCompletion for it,
    /// updates snapshot on success.
    func retrySection(sectionId: String) async {
        guard let curId = currentNodeId, let node = nodes[curId], let skel = node.skeleton else { return }
        guard let section = skel.sections.first(where: { $0.id == sectionId }) else { return }
        guard let rag = graphRAG else { return }
        resetForRetry(section, of: node)
        let request = sectionRequest(for: section, files: sourceFiles(of: node.scope), rag: rag)
        do {
            try await streamSection(request, into: curId, operation: .insightSectionRetry)
            saveRetriedSection(section, nodeId: curId)
        } catch {
            AppLog.insight.error("retrySection failed: \(Self.sanitizeForLog(error.localizedDescription))")
            markSectionFailed(sectionId: sectionId, forNodeId: curId)
            if currentNodeId == curId {
                showError("retry failed: \(error.localizedDescription)", retryable: true)
            }
        }
    }

    /// Resets the section so the EditorView sink resends content (and the placeholder gets cleared).
    private func resetForRetry(_ section: InsightSection, of node: InsightNode) {
        var state = node.sectionStates[section.id] ?? SectionState()
        state.buffer = ""
        state.status = .streaming
        node.sectionStates[section.id] = state
        if currentNodeId == node.id {
            currentNodeSections = node.sectionStates
            statusMessage = "Retrying section: \(section.title ?? section.id)…"
        }
    }

    /// Refreshes the cached page and the snapshot with the new content of the section.
    private func saveRetriedSection(_ section: InsightSection, nodeId: UUID) {
        do {
            try writeFinalHTMLToCache(nodeId: nodeId)
        } catch {
            // The section is on screen already; only the cached page keeps the old content.
            AppLog.insight.error("retrySection: page not cached: \(Self.sanitizeForLog(error.localizedDescription))")
        }
        writeSnapshotForRoot(nodeId: nodeId)
        if currentNodeId == nodeId {
            statusMessage = "Section '\(section.title ?? section.id)' retried ✓"
        }
    }

    // MARK: - Phase 2: parallel streaming sections (cap=5)

    /// Generates every section of the node and marks the node ready.
    func phase2StreamSections(
        for nodeId: UUID,
        skeleton: InsightSkeleton
    ) async throws {
        guard let node = nodes[nodeId] else {
            throw InsightSessionError.pipeline("phase2: node \(nodeId) evicted")
        }
        node.status = .streamingContent

        guard let rag = graphRAG else {
            throw InsightSessionError.pipeline("GraphRAG required for section streaming")
        }

        // Snapshot the file list at scope-resolution time so the section tasks don't repeatedly hop back for it.
        let scopedFiles = sourceFiles(of: node.scope)
        let requests = skeleton.sections.map { sectionRequest(for: $0, files: scopedFiles, rag: rag) }

        // Status update — phase 2 about to start streaming N sections.
        if currentNodeId == nodeId {
            statusMessage = "Phase 2: 0/\(skeleton.sections.count) sections complete..."
        }

        await streamSideBySide(requests, into: nodeId)
        try Task.checkCancellation()

        try finishSections(of: node)
    }

    /// Schedules all sections in parallel with a hard cap of 5 in-flight at any moment (Decision 1).
    ///
    /// Per-section error isolation (Wave 6 audit T9 #4 fix / tech-spec Risks row): the task group is non-throwing and each
    /// section catches its own errors, so a per-section throw (e.g. an Anthropic 429 on one section) marks ONLY that section
    /// `.failed` and does NOT cancel sibling tasks. Cooperative cancellation still works — both because `Task.isCancelled` is
    /// observed inside `streamCompletion` between SSE lines AND because outer-scope cancellation propagates to the group's
    /// children.
    private func streamSideBySide(_ requests: [SectionRequest], into nodeId: UUID) async {
        await withTaskGroup(of: Void.self) { group in
            // Gated scheduling: launch up to the cap, then await one per new launch.
            for (index, request) in requests.enumerated() {
                if Task.isCancelled { break }
                if index >= Self.maxConcurrentSectionStreams {
                    _ = await group.next()
                }
                group.addTask { [weak self] in
                    await self?.generateSection(request, into: nodeId)
                }
            }
            await group.waitForAll()
        }
    }

    /// One section of phase 2; its failure ends here.
    private func generateSection(_ request: SectionRequest, into nodeId: UUID) async {
        do {
            try Task.checkCancellation()
            try await streamSection(request, into: nodeId, operation: .insightSection)
        } catch is CancellationError {
            // Outer cancellation — silent unwind, do NOT mark as failed.
            return
        } catch {
            // Per-section error (rate limit, network blip, parse). Mark
            // ONLY this section as failed; siblings keep streaming.
            // Sanitised log for audit-trail integrity (T10 SEC-001).
            AppLog.insight.error("phase2 section \(Self.sanitizeForLog(request.sectionId)) failed: \(Self.sanitizeForLog(error.localizedDescription))")
            markSectionFailed(sectionId: request.sectionId, forNodeId: nodeId)
        }
    }

    /// All section tasks have unwound (each either marked .ready or .failed). Per Wave 6 audit T9 #4 the node is .ready as
    /// long as AT LEAST one section streamed successfully — this matches the tech-spec Risks expectation that a single
    /// rate-limited section should not invalidate the whole node. Sections marked .failed surface in the per-section UI; the
    /// user can Retry the full node.
    private func finishSections(of node: InsightNode) throws {
        let readyCount = node.sectionStates.values.filter { $0.status == .ready }.count
        let totalCount = node.sectionStates.count
        if totalCount > 0 && readyCount == 0 {
            throw InsightSessionError.pipeline("All \(totalCount) insight sections failed to generate.")
        }
        node.status = .ready
        node.generatedAt = Date()
        if currentNodeId == node.id {
            allSectionsReady = true
            statusMessage = readyCount == totalCount
                ? "✓ Complete (\(totalCount)/\(totalCount) sections, cached for instant back-nav)"
                : "Ready (\(readyCount)/\(totalCount) sections — some failed)"
        }
    }

    /// Append a streaming chunk into the named node's section buffer. Always writes to
    /// the source-of-truth (`nodes[forNodeId].sectionStates[sectionId].buffer`) even if
    /// the user has navigated away — the buffer keeps growing for the eventual cache
    /// write. The visible `currentNodeSections` mirror is updated only when the chunk's
    /// node IS the currently-viewed one.
    ///
    /// Enforces:
    ///   - Per-node 10 MB cap → cancel that node's pipeline + status `.failed` + `lastError = "response too large"`
    ///     when the node is current; the nodes generated beside it go on.
    ///   - Per-session 50 MB cap → eviction of oldest nodes that are off the current path and not generating.
    private func appendSectionDelta(sectionId: String, chunk: String, forNodeId: UUID) {
        // Post-cancel guard: between the off-main `onDelta` invocation and the @MainActor
        // hop, the pipeline may have been cancelled OR the node may already be `.failed`.
        if Task.isCancelled { return }
        guard let node = nodes[forNodeId] else { return }
        guard node.status == .streamingContent else { return }

        var state = node.sectionStates[sectionId] ?? SectionState()
        if state.status == .pending {
            state.status = .streaming
        }
        state.buffer += chunk
        node.sectionStates[sectionId] = state

        // Per-node cap (Decision 10 §7).
        if node.rawBufferForCap > Self.perNodeBufferCapBytes {
            pipelines[forNodeId]?.cancel()
            node.status = .failed
            if currentNodeId == forNodeId {
                lastError = "response too large (>10 MB)"
                lastErrorRetryable = false
                statusMessage = ""
            }
            AppLog.insight.notice("per-node 10 MB cap exceeded; stream cancelled")
            return
        }

        // Mirror to the published @MainActor map. Status-bar updates are driven by
        // `markSectionReady` / `markSectionFailed` (per-section granularity) — NOT
        // per-chunk, to avoid excessive Combine emission. The streaming-hint in
        // `markSectionReady` reflects which section is currently in flight.
        if currentNodeId == forNodeId {
            currentNodeSections[sectionId] = state
        }

        // Per-session cap (Decision 10 §7).
        enforceSessionMemoryCap()
    }

    /// Section-stream completed successfully — flip the section's status to `.ready`
    /// and update the status bar with completed/total + an optional hint at any
    /// section that is still streaming (for user-visible "what's happening now").
    private func markSectionReady(sectionId: String, forNodeId: UUID) {
        guard let node = nodes[forNodeId] else { return }
        if var state = node.sectionStates[sectionId] {
            state.status = .ready
            node.sectionStates[sectionId] = state
        }
        if currentNodeId == forNodeId {
            if var state = currentNodeSections[sectionId] {
                state.status = .ready
                currentNodeSections[sectionId] = state
            }
            let completed = currentNodeSections.values.filter { $0.status == .ready }.count
            let total = currentNode()?.skeleton?.sections.count ?? node.sectionStates.count
            // Find any currently-streaming section's title for context.
            var streamingHint = ""
            if let skel = currentNode()?.skeleton {
                if let streamingSection = skel.sections.first(where: {
                    currentNodeSections[$0.id]?.status == .streaming
                }), let title = streamingSection.title {
                    streamingHint = " (\(title) streaming...)"
                }
            }
            statusMessage = "Phase 2: \(completed)/\(total) sections complete\(streamingHint)"
        }
    }

    /// Section-stream errored — flip the section's status to `.failed` (mirror of
    /// `markSectionReady`). Used by the per-section error-isolation path in
    /// `phase2StreamSections` (Wave 6 audit T9 #4 fix). Preserves any partial
    /// buffer for diagnostics; siblings keep streaming unchanged.
    private func markSectionFailed(sectionId: String, forNodeId: UUID) {
        guard let node = nodes[forNodeId] else { return }
        if var state = node.sectionStates[sectionId] {
            state.status = .failed
            node.sectionStates[sectionId] = state
        }
        if currentNodeId == forNodeId {
            if var state = currentNodeSections[sectionId] {
                state.status = .failed
                currentNodeSections[sectionId] = state
            }
            let completed = currentNodeSections.values.filter { $0.status == .ready }.count
            let total = currentNode()?.skeleton?.sections.count ?? node.sectionStates.count
            let failedCount = currentNodeSections.values.filter { $0.status == .failed }.count
            statusMessage = "Phase 2: \(completed)/\(total) complete, \(failedCount) failed"
        }
    }
}
