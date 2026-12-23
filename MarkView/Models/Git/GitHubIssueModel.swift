import Foundation
import Combine
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - One issue (its editor tab)

@MainActor
final class GitHubIssueModel: ObservableObject {
    let number: Int
    /// The issue's repository (fixed, whatever the Git tab selects later).
    let client: GitHubClient
    private weak var store: GitHubStore?

    @Published private(set) var issue: GHIssue?
    /// Text and comments as GitHub renders them (markdown, images, task lists…).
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
        if client.repo == store.selectedRepo { store.loadIssueMetadata() }
    }

    func refresh() {
        tasks.store(Task {
            do {
                async let details = client.issue(number)
                async let rendered = client.issueHTML(number)
                let (issue, html) = try await (details, rendered)
                guard !Task.isCancelled else { return }
                self.issue = issue
                self.html = html
                error = nil
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }, for: "refresh")
    }

    func close() { tasks.cancelAll() }

    func contentDidChange() {
        refresh()
        store?.refreshIssues()
    }

    /// Run an edit, then reload the issue and the list.
    func act(_ label: String, onSuccess: (() -> Void)? = nil,
             _ action: @escaping (GitHubClient) async throws -> Void) {
        guard let store, !busy else { return }
        busy = true
        tasks.store(Task {
            error = await store.perform(label, client: client, action)
            busy = false
            guard !Task.isCancelled else { return }
            if error == nil { onSuccess?() }
            refresh()
            store.refreshIssues()
        }, for: "act")
    }
}
