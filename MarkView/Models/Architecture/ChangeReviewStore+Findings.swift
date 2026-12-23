import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the reviewer does with a finding: fix prompt, dismiss, explain, comment, issue.
extension ChangeReviewStore {
    // MARK: - Finding actions

    private func findingIndex(path: String, index: Int) -> (Int, Int)? {
        guard let f = prOverlay?.files.firstIndex(where: { $0.path == path }),
              let findings = prOverlay?.files[f].findings, findings.indices.contains(index) else { return nil }
        return (f, index)
    }

    /// The prompt that asks the AI terminal to fix one finding.
    func findingFixPrompt(path: String, index: Int) -> String? {
        guard let (f, i) = findingIndex(path: path, index: index), let overlay = prOverlay,
              let finding = overlay.files[f].findings?[i] else { return nil }
        var prompt = "Fix this problem found by the review of \(overlay.source.title):\n\n"
        prompt += "\(path)\(finding.line > 0 ? ":\(finding.line)" : "") (\(finding.severity)) — \(finding.message)\n"
        if let explanation = finding.explanation, !explanation.isEmpty { prompt += "\nExplanation:\n\(explanation)\n" }
        prompt += "\nCheck that it is a real problem first; if it is not, say why and change nothing. Keep the fix focused."
        return prompt
    }

    func dismissFinding(path: String, index: Int) {
        guard let (f, i) = findingIndex(path: path, index: index) else { return }
        let dismissed = prOverlay?.files[f].findings?[i].dismissed == true
        prOverlay?.files[f].findings?[i].dismissed = dismissed ? nil : true
        host.bump()
        saveReviewMarks()
    }

    private func updateFinding(_ ref: FindingRef, _ change: (inout PRFinding) -> Void) {
        guard prOverlay?.source.id == ref.source, let (f, i) = findingIndex(path: ref.path, index: ref.index),
              var finding = prOverlay?.files[f].findings?[i] else { return }
        change(&finding)
        prOverlay?.files[f].findings?[i] = finding
    }

    /// Explain one finding inline: why it is a problem and how to fix it (streamed).
    func explainFinding(path: String, index: Int, db: SemanticDatabase?) {
        guard let (f, i) = findingIndex(path: path, index: index), let overlay = prOverlay,
              let finding = overlay.files[f].findings?[i], finding.explaining != true else { return }
        prOverlay?.files[f].findings?[i].explaining = true
        prOverlay?.files[f].findings?[i].explanation = ""
        host.bump()
        let diff = prFileDiffs[path] ?? ""
        let clipped = ChangeDiff.clipped(diff, to: 60_000)
        var request = CLICompletion.Request(
            project: host.project,
            prompt: "Change: \(overlay.source.title)\nFinding in \(path) line \(finding.line) (\(finding.severity)): \(finding.message)\n\n```diff\n\(clipped)\n```",
            systemPrompt: """
            You are a senior engineer explaining one code review finding to the author. Say concretely why it is \
            (or is not) a problem, what input or situation triggers it, and the smallest fix, quoting the code. \
            Short paragraphs or bullets; plain text, no headings.
            """ + "\n\n" + ActionOutputLanguage.explanationLine())
        request.model = request.xrayModel
        request.effort = "low"
        request.timeout = 300
        let ref = FindingRef(source: overlay.source.id, path: path, index: index)
        tasks.store(Task {
            await streamExplanation(request, of: ref, db: db)
        }, for: "finding:" + ref.key)
    }

    private func streamExplanation(_ request: CLICompletion.Request, of ref: FindingRef, db: SemanticDatabase?) async {
        let streamed = StreamedText()
        do {
            let (answer, result) = try await AIOperation<CLICompletion.Request, String>.text(name: "xray-finding").execute(request, onDelta: { text in
                Task { @MainActor in self.receive(text, into: streamed, of: ref) }
            })
            result.record(in: db)
            let text = answer.isEmpty ? streamed.value : answer
            updateFinding(ref) { $0.explanation = text }
        } catch is CancellationError {
            // `reset` ended it: the review is not this task's any more, and its marks are not saved from here.
            return
        } catch {
            let message = "Failed: \(error.localizedDescription)"
            updateFinding(ref) { $0.explanation = message }
        }
        updateFinding(ref) { $0.explaining = nil }
        host.bump()
        saveReviewMarks()
    }

    private func receive(_ delta: String, into streamed: StreamedText, of ref: FindingRef) {
        streamed.value += delta
        updateFinding(ref) { $0.explanation = streamed.value }
        tasks.coalesce(key: "finding-refresh:" + ref.key) { self.host.bump() }
    }

    /// Post a finding to the pull request as a comment on its line.
    func commentFinding(path: String, index: Int, root: URL) {
        guard let number = shownPRNumber, let client = githubClient(root: root),
              let (f, i) = findingIndex(path: path, index: index), let finding = prOverlay?.files[f].findings?[i],
              let commit = prOverlay?.info?.headOid ?? prCheckout?.head, !commit.isEmpty else {
            host.setError("Only a pull request fetched from GitHub can get line comments.")
            host.bump()
            return
        }
        var body = "**\(finding.severity.capitalized):** \(finding.message)"
        if let explanation = finding.explanation, !explanation.isEmpty { body += "\n\n" + explanation }
        let ref = FindingRef(source: prOverlay?.source.id ?? "", path: path, index: index)
        tasks.store(Task {
            do {
                if finding.line > 0 {
                    try await client.lineComment(number, commit: commit, path: path, line: finding.line, body: body)
                } else {
                    try await client.commentPR(number, body: "`\(path)`: " + body)
                }
                updateFinding(ref) { $0.commented = true }
                saveReviewMarks()
            } catch is CancellationError {
                return
            } catch {
                host.setError("Comment failed: \(error.localizedDescription)")
            }
            host.bump()
        }, for: "comment:\(path)|\(index)")
    }

    /// Create a GitHub issue from a finding.
    func issueFromFinding(path: String, index: Int, root: URL) {
        guard let client = githubClient(root: root), let overlay = prOverlay,
              let (f, i) = findingIndex(path: path, index: index), let finding = overlay.files[f].findings?[i] else {
            host.setError("No GitHub repository for this folder.")
            host.bump()
            return
        }
        let title = String(finding.message.prefix(90))
        var body = "Found by the review of \(overlay.source.title)"
        if let url = overlay.info?.url { body += " (\(url))" }
        body += ".\n\n`\(path)\(finding.line > 0 ? ":\(finding.line)" : "")` — \(finding.severity)\n\n\(finding.message)"
        if let explanation = finding.explanation, !explanation.isEmpty { body += "\n\n" + explanation }
        let ref = FindingRef(source: overlay.source.id, path: path, index: index)
        tasks.store(Task {
            do {
                let url = try await client.createIssue(title: title, body: body)
                updateFinding(ref) { $0.issueURL = url }
                saveReviewMarks()
            } catch is CancellationError {
                return
            } catch {
                host.setError("Issue failed: \(error.localizedDescription)")
            }
            host.bump()
        }, for: "issue:\(path)|\(index)")
    }
}

/// One finding of the review of the change `source`.
private struct FindingRef: Sendable {
    let source: String
    let path: String
    let index: Int

    var key: String { "\(path)|\(index)" }
}
