import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension InsightSession {
    // MARK: - Node pipeline

    /// The pipeline of one node, in order: its skeleton (phase 1), then its sections (phase 2), then its page in the cache, then
    /// the snapshot. Every generation runs it: the root, a deep dive, a custom dive, a regenerated node and each node of explore
    /// all. It runs on a task of its own, kept in `pipelines` until it ends, and cancelling the caller cancels it. An error ends
    /// at its node (`handleStreamError`), so a failed node never stops the nodes beside it.
    func runPipeline(_ nodeId: UUID) async {
        let pipeline = Task { [weak self] in
            guard let self else { return }
            do {
                let skel = try await self.phase1Skeleton(for: nodeId)
                try Task.checkCancellation()
                try await self.phase2StreamSections(for: nodeId, skeleton: skel)
                try Task.checkCancellation()
                try self.writeFinalHTMLToCache(nodeId: nodeId)
                self.writeSnapshotForRoot(nodeId: nodeId)
            } catch {
                self.handleStreamError(error, forNodeId: nodeId)
            }
        }
        pipelines[nodeId] = pipeline
        await withTaskCancellationHandler { await pipeline.value } onCancel: { pipeline.cancel() }
        // A pipeline started for the node after this one was cancelled keeps its entry.
        if pipelines[nodeId] == pipeline { pipelines[nodeId] = nil }
    }

    /// Starts the pipeline of a node the person asked for by hand; `activeTask` holds it until it ends.
    func startPipeline(_ nodeId: UUID) {
        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.runPipeline(nodeId)
            self.activeTask = nil
        }
    }

    // MARK: - Error handling (pattern table preserved from v1 round-2 fix 62b8bff)

    /// Ends a failed generation at its node and, when that node is on screen, shows why.
    /// Preserves section buffers — user sees partial content + Retry button.
    private func handleStreamError(_ error: Error, forNodeId: UUID) {
        // Cancellation is silent (normal lifecycle — user closed tab, retried, etc.).
        if error is CancellationError {
            return
        }
        if Task.isCancelled {
            return
        }

        let failure = Self.describeFailure(error)

        // Mark the actual erroring node failed (preserve from v1 finding #1). If the node
        // was evicted between stream-start and error landing, log + continue.
        if let erroringNode = nodes[forNodeId] {
            erroringNode.status = .failed
        } else {
            AppLog.insight.error("handleStreamError: node \(forNodeId) was evicted before error landed")
        }

        // Only mutate visible UI state when the user is still looking at the erroring node.
        if currentNodeId == forNodeId {
            showError(failure.message, retryable: failure.retryable)
            statusMessage = ""
        }
        // Buffers preserved (Decision 11 §3) — partial content + Retry button.
    }

    /// Pattern-matches `error` against CLI and pipeline failures (Decision 11 §3 + v1 fix 62b8bff): what to tell the person,
    /// and whether trying again can help.
    private static func describeFailure(_ error: Error) -> (message: String, retryable: Bool) {
        if let cliError = error as? CLICompletion.Failure {
            switch cliError {
            case .toolNotFound:
                return (cliError.localizedDescription, false)
            case .failed, .timedOut, .invalidOutput:
                return (cliError.localizedDescription, true)
            }
        }
        if let cacheErr = error as? InsightSessionError {
            switch cacheErr {
            case .cacheWriteFailed(let reason):
                return ("Cache write failed: \(reason)", false)
            case .pipeline(let reason):
                return (reason, true)
            }
        }
        return (error.localizedDescription, true)
    }
}

// MARK: - Internal Errors

/// Errors specific to InsightSession's pipeline (cache write failures, missing
/// dependencies, etc.). Routed through the same `handleStreamError` pattern table as
/// CLI failures.
enum InsightSessionError: LocalizedError {
    case cacheWriteFailed(String)
    /// Pipeline precondition failed (folder too large, node evicted, …).
    case pipeline(String)

    var errorDescription: String? {
        switch self {
        case .cacheWriteFailed(let reason): return "Cache write failed: \(reason)"
        case .pipeline(let reason): return reason
        }
    }
}
