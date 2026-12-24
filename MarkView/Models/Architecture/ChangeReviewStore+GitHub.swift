import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The pull request on GitHub behind the shown change: its header and the actions on it.
extension ChangeReviewStore {
    // MARK: - Pull request on GitHub: header and actions

    /// The shown pull request's repository; for local changes, the selected one (issues).
    func githubClient(root: URL) -> GitHubClient? {
        (prRepo ?? gitHubRepo).map { GitHubClient(root: root, repo: $0) }
    }

    /// The pull request number of the change shown, when it is one on GitHub.
    var shownPRNumber: Int? {
        guard let id = prOverlay?.source.id, id.hasPrefix("gh:") else { return nil }
        return Int(id.dropFirst(3))
    }

    /// State, checks and review decision of pull request `number`, for the panel's header.
    func loadPRInfo(_ number: Int, root: URL) {
        guard let client = githubClient(root: root) else { return }
        tasks.store(Task {
            guard let pr = try? await client.pullRequest(number), !Task.isCancelled, shownPRNumber == number else { return }
            let checks = pr.checks
            let info = PRInfo(number: number, url: pr.url, state: pr.state, isDraft: pr.isDraft ?? false,
                              author: pr.author?.login ?? "", head: pr.headRefName, base: pr.baseRefName,
                              reviewDecision: pr.reviewDecision ?? "", checksPassed: pr.passedChecks,
                              checksFailed: checks.filter { $0.outcome == .failure }.count, checksTotal: checks.count,
                              mergeable: pr.mergeable ?? "UNKNOWN", headOid: pr.headRefOid ?? prCheckout?.head ?? "",
                              busy: nil, message: prOverlay?.info?.message, ok: prOverlay?.info?.ok)
            prOverlay?.info = info
            host.bump()
        }, for: "info")
    }

    /// Approve, request changes, comment, merge or close the pull request shown.
    func prAction(_ action: String, body: String, method: String, root: URL) {
        guard let number = shownPRNumber, let client = githubClient(root: root), prOverlay?.info?.busy != true else { return }
        prOverlay?.info?.busy = true
        prOverlay?.info?.message = nil
        prOverlay?.info?.ok = nil
        host.bump()
        tasks.store(Task {
            var message: String
            var ok = true
            do {
                switch action {
                case "approve":
                    try await client.review(number, action: "approve", body: body); message = "Approved."
                case "requestChanges":
                    try await client.review(number, action: "request-changes", body: body); message = "Changes requested."
                case "comment":
                    try await client.commentPR(number, body: body); message = "Comment posted."
                case "merge":
                    try await client.merge(number, method: method); message = "Merged (\(method))."
                case "close":
                    try await client.closePR(number); message = "Closed."
                default: message = ""
                }
            } catch { message = error.localizedDescription; ok = false }
            guard !Task.isCancelled, shownPRNumber == number else { return }
            prOverlay?.info?.busy = nil
            prOverlay?.info?.message = message
            prOverlay?.info?.ok = ok
            host.bump()
            loadPRInfo(number, root: root)
        }, for: "action")
    }
}
