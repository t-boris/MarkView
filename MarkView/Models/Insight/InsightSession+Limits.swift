import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension InsightSession {
    /// Strip `\r`, `\n`, and `\0` control bytes and truncate to 64 chars. Mirrors
    /// `WebViewBridge.sanitizeForLog`; `InsightCoordinator` uses this one for the bridge messages it logs.
    /// Applied to every LLM-controlled string interpolated into an `AppLog` message so a
    /// poisoned scope_hint / section id / topic id cannot forge audit-log lines via
    /// embedded newlines (Wave 6 audit T10 SEC-001 / CWE-117 fix).
    ///
    /// `nonisolated` because callers include the off-actor `group.addTask` closure in
    /// `phase2StreamSections` — pure-fn over a value-type `String`, no actor state
    /// touched, so safe to invoke from any isolation context.
    nonisolated static func sanitizeForLog(_ s: String) -> String {
        let stripped = s.replacingOccurrences(
            of: "[\\r\\n\\0]",
            with: "_",
            options: .regularExpression
        )
        return String(stripped.prefix(64))
    }

    // MARK: - Resource caps (per-session eviction)

    /// Sum every node's section buffers; if over 50 MB, evict the oldest non-current-path
    /// nodes until back under cap. Eviction order: by `generatedAt` ascending; ties broken
    /// by `level` descending. Removed nodes are unlinked from parents' children lists.
    func enforceSessionMemoryCap() {
        let total = nodes.values.reduce(0) { $0 + $1.rawBufferForCap }
        guard total > Self.perSessionBufferCapBytes else { return }

        // Protected set: every node along the current breadcrumbs (root → current), and along the breadcrumbs of every node
        // still generating or waiting to. Explore all runs several at once and queues the rest; they have no `generatedAt`, so
        // they would go first, and their ancestors are off the current path while their pages and the walk still need them.
        var protectedIds = Set(breadcrumbs().map { $0.id })
        for node in nodes.values where pipelines[node.id] != nil || node.status == .pending {
            protectedIds.formUnion(breadcrumbs(to: node).map { $0.id })
        }

        let candidates = nodes.values.filter { !protectedIds.contains($0.id) }
        let sorted = candidates.sorted { (a, b) in
            let ad = a.generatedAt ?? .distantPast
            let bd = b.generatedAt ?? .distantPast
            if ad != bd { return ad < bd }
            return a.level > b.level
        }

        var running = total
        for victim in sorted {
            if running <= Self.perSessionBufferCapBytes { break }
            // Unlink from parent's children list.
            if let pid = victim.parentId, let parent = nodes[pid] {
                parent.children.removeAll { $0 == victim.id }
            }
            running -= victim.rawBufferForCap
            nodes.removeValue(forKey: victim.id)
            AppLog.insight.notice("evicted node \(victim.id) (level=\(victim.level), \(victim.rawBufferForCap) bytes)")
        }
    }

    // MARK: - scope_hint validation (Decision 10 §6 — preserved from v1 T2 fix bb828a9)

    /// Validate a list of model-emitted file paths. Returns only those that are inside
    /// `folderURL` (after symlink resolution AND standardisation, in that strict order)
    /// and have a `.md` extension. Path-separator-aware containment (defeats sibling
    /// collisions like `/foo` vs `/foobar`).
    func validateScopeHint(_ paths: [String]) -> [URL] {
        let resolvedFolder = folderURL.resolvingSymlinksInPath().standardizedFileURL
        let folderResolvedPath = resolvedFolder.path
        let folderPathPrefix = folderResolvedPath.hasSuffix("/")
            ? folderResolvedPath
            : folderResolvedPath + "/"

        var result: [URL] = []
        for raw in paths {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let candidate = URL(fileURLWithPath: trimmed, relativeTo: folderURL)
                .resolvingSymlinksInPath()
                .standardizedFileURL
            let candidatePath = candidate.path

            let inside = (candidatePath == folderResolvedPath) ||
                         candidatePath.hasPrefix(folderPathPrefix)
            guard inside else {
                AppLog.insight.error("scope_hint rejected: \(Self.sanitizeForLog(trimmed)) — outside folder or symlink escape")
                continue
            }
            guard candidate.pathExtension.lowercased() == "md" else {
                AppLog.insight.error("scope_hint rejected: \(Self.sanitizeForLog(trimmed)) — non-md")
                continue
            }
            // Existence check — `URL(fileURLWithPath:)` does not verify the
            // file is actually on disk. LLM-emitted scope_hint paths often
            // hallucinate file names (e.g. "Module 1.md" when the real file
            // is "Module 1 - Innovation Life Cycles.md"). Without this guard
            // the read in buildSkeleton would silently throw → wrappedFiles
            // ends up empty → "No readable files in folder" fallback.
            guard FileManager.default.fileExists(atPath: candidatePath) else {
                AppLog.insight.error("scope_hint rejected: \(Self.sanitizeForLog(trimmed)) — file does not exist")
                continue
            }
            result.append(candidate)
        }
        return result
    }
}
