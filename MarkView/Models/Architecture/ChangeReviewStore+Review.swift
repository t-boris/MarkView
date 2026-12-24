import Foundation
import CryptoKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The AI's file-by-file review of the loaded change, and its saved copy.
extension ChangeReviewStore {
    /// Ask the assistant to review the loaded change file by file.
    func reviewPR(root: URL, db: SemanticDatabase?, fresh: Bool = false) {
        guard !host.isBusy, let overlay = prOverlay else { return }
        let token = host.beginRun()
        tasks.store(Task {
            // The lease on the run flag: after `reset` it is another run's, and this ends without touching it.
            defer { host.endRun(token) }
            await review(overlay, root: root, db: db, fresh: fresh)
        }, for: "review")
    }

    private func review(_ overlay: PROverlay, root: URL, db: SemanticDatabase?, fresh: Bool) async {
        let source = overlay.source
        host.setStatus("Reviewing \(source.title)…")
        let diff = await currentDiff(of: source, root: root)
        guard !Task.isCancelled else { return }
        let key = SHA256.hash(data: Data(diff.utf8)).map { String(format: "%02x", $0) }.joined()
        reviewKey = (key, db)
        if !fresh, await showCachedReview(key: key, db: db) {
            host.setStatus(nil)
            return
        }
        let request = reviewRequest(title: source.title, diff: diff)
        do {
            let (object, result) = try await AIOperation<CLICompletion.Request, [String: Any]>.object(name: "xray-pr-review").execute(request)
            result.record(in: db)
            guard !Task.isCancelled else { return }
            var next = prOverlay ?? overlay
            next.apply(reviewAnswer: object)
            prOverlay = next
            var persisted = next
            persisted.workflowImpact = nil
            persist(persisted, key: key, db: db)
        } catch is CancellationError {
            return
        } catch {
            host.setError("Review failed: \(error.localizedDescription)")
        }
        host.setStatus(nil)
    }

    /// Shows the review saved for this diff, if there is one.
    private func showCachedReview(key: String, db: SemanticDatabase?) async -> Bool {
        guard let cached = await db?.loadArchitectureReview(key: key),
              !Task.isCancelled,
              let data = cached.data(using: .utf8),
              var reviewed = StoredJSON.decode(PROverlay.self, from: data, owner: "change review cache") else { return false }
        reviewed.info = prOverlay?.info
        reviewed.workflowImpact = prOverlay?.workflowImpact
        prOverlay = reviewed
        return true
    }

    private func reviewRequest(title: String, diff: String) -> CLICompletion.Request {
        let clipped = ChangeDiff.clipped(diff, to: 200_000)
        var request = CLICompletion.Request(
            project: host.project,
            prompt: "Change: \(title)\n\n```diff\n\(clipped)\n```",
            systemPrompt: """
            You are a senior engineer reviewing a code change. For every changed file judge whether the change \
            is correct and complete: verdict ok (no problems), concern (questionable design, missing handling, \
            risky), or bug (a defect that will misbehave). Report concrete findings with the line number in the \
            new file. Work only from the diff. Do not report style nits; keep messages short.
            """ + "\n\n" + ArchitectureStore.graphLanguageLine,
            jsonSchema: Self.reviewSchema)
        request.model = request.xrayModel
        request.effort = "low"
        request.timeout = 600
        return request
    }

    private static var reviewSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "summary": ["type": "string", "description": "2-3 sentences on what the change does and its overall risk."],
                "files": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "path": ["type": "string"],
                            "verdict": ["type": "string", "enum": ["ok", "concern", "bug"]],
                            "risk": ["type": "string", "enum": ["low", "medium", "high"]],
                            "summary": ["type": "string"],
                            "findings": [
                                "type": "array",
                                "items": [
                                    "type": "object",
                                    "properties": [
                                        "line": ["type": "integer", "description": "Line number in the new version of the file."],
                                        "severity": ["type": "string", "enum": ["info", "warning", "bug"]],
                                        "message": ["type": "string"],
                                    ],
                                    "required": ["line", "severity", "message"],
                                ],
                            ],
                        ],
                        "required": ["path", "verdict", "risk", "summary", "findings"],
                    ],
                ],
            ],
            "required": ["summary", "files"],
        ]
    }

    // MARK: Saved reviews

    func saveReviewMarks() {
        guard let (key, db) = reviewKey, var overlay = prOverlay, overlay.reviewed else { return }
        // Only what lasts: no work in progress, no GitHub state (loaded fresh each time).
        overlay.info = nil
        overlay.analyzing = nil
        overlay.fileDiff = nil
        overlay.workflowImpact = nil
        for f in overlay.files.indices {
            overlay.files[f].explaining = nil
            for i in (overlay.files[f].findings ?? []).indices { overlay.files[f].findings?[i].explaining = nil }
        }
        persist(overlay, key: key, db: db)
    }

    private func persist(_ overlay: PROverlay, key: String, db: SemanticDatabase?) {
        let json: String
        do {
            json = String(decoding: try JSONEncoder().encode(overlay), as: UTF8.self)
        } catch {
            // The review stays on screen; only the saved copy is missing.
            let failure = error as NSError
            AppLog.store.error("Could not encode a change review: \(failure.domain, privacy: .public) \(failure.code)")
            return
        }
        saveReview(key: key, json: json, db: db)
    }

    private func saveReview(key: String, json: String, db: SemanticDatabase?) {
        guard let db else { return }
        let previous = reviewSave
        reviewSave = Task {
            await previous?.value
            await db.saveArchitectureReview(key: key, json: json)
        }
    }
}

private extension PROverlay {
    /// The assistant's answer to the review request: a verdict and findings per file, and a summary.
    mutating func apply(reviewAnswer object: [String: Any]) {
        var byPath: [String: [String: Any]] = [:]
        for item in object["files"] as? [[String: Any]] ?? [] {
            if let path = item["path"] as? String { byPath[path.hasPrefix("b/") ? String(path.dropFirst(2)) : path] = item }
        }
        for i in files.indices {
            guard let item = byPath[files[i].path] else { continue }
            files[i].verdict = item["verdict"] as? String
            files[i].risk = item["risk"] as? String
            files[i].summary = item["summary"] as? String
            files[i].findings = (item["findings"] as? [[String: Any]] ?? []).compactMap { finding in
                guard let message = finding["message"] as? String else { return nil }
                return PRFinding(line: finding["line"] as? Int ?? 0,
                                 severity: finding["severity"] as? String ?? "info", message: message)
            }
        }
        reviewed = true
        reviewSummary = object["summary"] as? String
    }
}
