import Foundation

/// What the coordinator needs of the window it works in: the tabs it reads and opens, the files, the assistant terminal and the
/// pull-request and insight features that start from an X-Ray. `WorkspaceManager` is the one implementation; the coordinator holds no
/// reference to it beyond this.
@MainActor
protocol CodeXRayHost: AnyObject {
    /// The scope of the X-Ray tab on show (`XRayScope`); nil when the tab on show is not an X-Ray.
    var activeXRayScope: String? { get }
    var activeTabURL: URL? { get }
    /// The text the open tab for `url` holds (unsaved edits included); nil when the file is not open.
    func openTabContent(for url: URL) -> String?
    /// Open `url` and reveal `line`…`endLine` in the code viewer.
    func openFile(_ url: URL, line: Int?, endLine: Int?)
    /// Show the X-Ray tab of `scope` (the project's, a folder's or the pull request's), opening it when it is not there yet.
    func showXRayTab(scope: String, root: URL)
    /// Open the tab that shows file changes line by line (the review of observed file changes).
    func showFileChangeViewer()
    /// Open the QA tool tab and select the scenario with `id` (`DEC-002`).
    func openQAScenario(_ id: String)
    /// Open a text file with its Explain notes.
    func explainFile(_ url: URL)
    /// Scroll the open document to `text`.
    func scrollToText(_ text: String)
    func refreshFileTree()
    /// The window presenting an operation initiated from this X-Ray.
    var operationsPresenter: (any ProjectOperationsPresenter)? { get }
    var projectOperations: ProjectOperationsStore? { get }
    func startRecursiveInsight(at target: URL?, title: String?)
    /// Type work at the assistant's prompt, with the request to run its independent `work` in parallel; `submit` presses Enter.
    func sendToAssistant(_ prompt: String, submit: Bool, work: ParallelWork) -> TerminalSession?
    /// Send a fix request for a pull request's code to the assistant, after checking its branch out. Returns an error to show.
    func fixInPullRequest(_ number: Int?, prompt: String, work: ParallelWork) async -> String?
    /// The branch checked out, empty when there is none.
    var gitBranch: String { get }
    /// Who a saved answer is written for.
    var defaultAuthor: String { get }
}
