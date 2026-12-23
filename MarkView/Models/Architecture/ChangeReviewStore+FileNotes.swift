import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One changed file: its diff, the changes inside it and the AI's explanation of them.
extension ChangeReviewStore {
    /// Show one changed file's diff in the PR X-Ray.
    func showFileDiff(path: String) {
        guard prOverlay != nil else { return }
        prOverlay?.fileDiff = PRFileDiff(path: path, text: prFileDiffs[path] ?? "")
        host.bump()
    }

    // MARK: Changes inside a file

    func markPRFocus(path: String) {
        prFocusPaths.insert(path)
    }

    func prFileNotes(path: String, content: String) -> PRFileNotes? {
        guard let overlay = prOverlay.map(withChangeNotes),
              let file = overlay.files.first(where: { $0.path == path }) else { return nil }
        let notes = ChangeDiff.fileNotes(overlay: overlay, file: file, diff: prFileDiffs[path] ?? "", content: content,
                                         focus: prFocusPaths.contains(path))
        // Local changes moved on (new commits, edits): read them again, at most every 10 s.
        if file.deleted != true, notes.remapped,
           overlay.source.id == "local" || HistoricalBaseline.commitHash(fromSourceId: overlay.source.id) != nil, let root = prRoot,
           Date().timeIntervalSince(prReloadedAt) > 10 {
            prReloadedAt = Date()
            let source = overlay.source
            tasks.store(Task { await loadPR(source, root: root, keepReview: true) }, for: "load")
        }
        return notes
    }

    private func explanationKey(_ source: PRSource, _ path: String) -> String {
        source.id + "|" + path + "|" + String(ContentHash.of(prFileDiffs[path] ?? "").prefix(16))
    }

    /// The overlay with what changed inside each file: the AI's explanation when there is
    /// one, else the touched lines placed in the file's X-Ray parts and items.
    func withChangeNotes(_ overlay: PROverlay) -> PROverlay {
        var next = overlay
        next.files = next.files.map { fileWithChangeNotes($0, of: overlay.source) }
        return next
    }

    private func fileWithChangeNotes(_ file: PRFileChange, of source: PRSource) -> PRFileChange {
        var next = file
        let key = explanationKey(source, file.path)
        let spans = ChangeDiff.itemSpans(host.outline(for: file.path))
        if let explained = prExplanations[key] {
            next.changeSummary = explained.summary
            next.changes = explained.notes.map { note in
                var note = note
                if note.part?.isEmpty != false { note.part = ChangeDiff.part(at: note.start, in: spans) }
                return note
            }
        } else {
            next.changes = ChangeDiff.changeNotes(hunks: ChangeDiff.changedRanges(prFileDiffs[file.path] ?? ""), spans: spans)
        }
        next.explaining = prExplaining.contains(key) ? true : nil
        return next
    }

    /// The AI's reading of one file's change — only what changed, split into its logical
    /// changes with what each does and why. The diff and the file's X-Ray parts are the
    /// whole input (no file reading); cached by the diff.
    func explainPRFile(path: String, root: URL, db: SemanticDatabase?) {
        guard let overlay = prOverlay, let diff = prFileDiffs[path], !diff.isEmpty else { return }
        let key = explanationKey(overlay.source, path)
        guard prExplanations[key] == nil, !prExplaining.contains(key) else { return }
        prExplaining.insert(key)
        host.bump()
        let parts = FilePart.merged(ChangeDiff.itemSpans(host.outline(for: path)))
        let request = explanationRequest(title: overlay.source.title, path: path, parts: parts, diff: diff)
        tasks.store(Task {
            // A task cancelled by `reset` finds `prExplaining` cleared and leaves it alone.
            defer { if !Task.isCancelled { prExplaining.remove(key); host.bump() } }
            do {
                let object = try await host.assistantCall(request, root: root, db: db, call: 98, fresh: false)
                let notes = Self.explainedNotes(object, partNames: Set(parts.map(\.name)))
                guard !Task.isCancelled, !notes.isEmpty else { return }
                prExplanations[key] = (object["summary"] as? String ?? "", notes.sorted { $0.start < $1.start })
            } catch is CancellationError {
                // `reset` ended it: there is nothing to report.
            } catch {
                host.setError("Could not explain the changes in \((path as NSString).lastPathComponent): \(error.localizedDescription)")
            }
        }, for: "explain:" + key)
    }

    private func explanationRequest(title: String, path: String, parts: [FilePart], diff: String) -> CLICompletion.Request {
        var prompt = "Change: \(title)\nFile: \(path)\n"
        if !parts.isEmpty {
            prompt += "\nParts of the file (new line numbers):\n"
                + parts.map { "- \($0.name): lines \($0.start)–\($0.end)" }.joined(separator: "\n") + "\n"
        }
        prompt += "\nDiff (new-file line numbers on the left):\n" + ChangeDiff.numbered(diff)
        let outputLanguage = ActionOutputLanguage.current
        var request = CLICompletion.Request(
            project: host.project,
            prompt: prompt,
            systemPrompt: """
            You explain one file's part of a code change (a pull request) to a reviewer who is looking \
            at that file inside an architecture diagram. Explain ONLY what changed — never describe what \
            the file does in general. Split the diff into its logical changes (usually one per touched \
            function, type, section or item; merge hunks that belong to one change; 1-15 changes). For \
            each: a short title naming what changed ("Retry on timeout in fetchOrders"); its kind \
            (added, changed, removed or moved); the new-file lines it covers (startLine and endLine from \
            the numbers on the left; for a pure removal, the line where the text was); the part of the \
            file it belongs to when parts are listed (the exact part name); and why: what the change does \
            and why it was probably made, in one or two sentences. Also give a summary of the whole \
            file's change in one or two sentences.
            \(XRayContent.languageLine(summaries: outputLanguage == ActionOutputLanguage.documentLanguage
                                                   ? "the language of the file" : outputLanguage))
            """,
            jsonSchema: Self.explanationSchema)
        request.timeout = 300
        return request
    }

    private static var explanationSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "summary": ["type": "string"],
                "changes": ["type": "array", "items": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string"],
                        "kind": ["type": "string", "enum": ["added", "changed", "removed", "moved"]],
                        "startLine": ["type": "integer"],
                        "endLine": ["type": "integer"],
                        "part": ["type": "string"],
                        "why": ["type": "string"],
                    ],
                    "required": ["title", "kind", "startLine", "endLine", "why"],
                ]],
            ],
            "required": ["summary", "changes"],
        ]
    }

    private static func explainedNotes(_ object: [String: Any], partNames: Set<String>) -> [PRChangeNote] {
        (object["changes"] as? [[String: Any]] ?? []).compactMap { raw -> PRChangeNote? in
            guard let title = (raw["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return nil }
            let start = max(1, raw["startLine"] as? Int ?? 1)
            let end = max(start, raw["endLine"] as? Int ?? start)
            let part = (raw["part"] as? String).flatMap { partNames.contains($0) ? $0 : nil }
            return PRChangeNote(part: part, title: title, start: start, end: end,
                                kind: raw["kind"] as? String, why: raw["why"] as? String)
        }
    }
}

/// A logical part of a file and the new-file lines it covers, as the explanation's prompt names it.
private struct FilePart {
    var name: String
    var start: Int
    var end: Int

    /// Neighbouring item spans of the same part, as one.
    static func merged(_ spans: [(part: String, name: String, start: Int, end: Int)]) -> [FilePart] {
        var parts: [FilePart] = []
        for span in spans {
            let end = span.end == Int.max ? span.start : span.end
            if let last = parts.last, last.name == span.part {
                parts[parts.count - 1].end = end
            } else {
                parts.append(FilePart(name: span.part, start: span.start, end: end))
            }
        }
        return parts
    }
}
