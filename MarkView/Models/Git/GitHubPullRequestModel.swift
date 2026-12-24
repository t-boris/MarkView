import Foundation
import Combine
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One pull request's tab: its details, checks and conversation, and the actions on it.
@MainActor
final class GitHubPullRequestModel: ObservableObject {
    let number: Int
    let client: GitHubClient
    private weak var store: GitHubStore?

    @Published private(set) var pullRequest: GHPullRequest?
    /// Description, comments, reviews and code comments as GitHub renders them.
    @Published private(set) var html: GHIssueHTML?
    @Published var error: String?
    @Published private(set) var busy = false
    /// The model's read and its actions; the store closes the model when its repository goes.
    private let tasks = TaskBag()

    init(number: Int, client: GitHubClient, store: GitHubStore) {
        self.number = number
        self.client = client
        self.store = store
        refresh()
    }

    func refresh() {
        tasks.store(Task {
            do {
                async let details = client.pullRequest(number)
                async let rendered = client.pullRequestHTML(number)
                let (pr, html) = try await (details, rendered)
                guard !Task.isCancelled else { return }
                pullRequest = pr
                self.html = html
                error = nil
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }, for: "refresh")
    }

    func close() { tasks.cancelAll() }

    /// Run an action, then reload the pull request and the list.
    func act(_ label: String, _ action: @escaping (GitHubClient) async throws -> Void) {
        guard let store else { return }
        busy = true
        tasks.store(Task {
            error = await store.perform(label, client: client, action)
            busy = false
            guard !Task.isCancelled else { return }
            refresh()
            store.refreshPullRequests()
        }, for: "act")
    }
}
