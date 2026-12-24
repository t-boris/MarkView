import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What a change to a research map file came to.
enum ResearchMapChange {
    /// The file and the tab that holds it now have this text.
    case done(String)
    /// A rule refused the change (its reason is one line); nothing changed.
    case rejected(String)
    /// The file is not a readable research map (the reason is one line); nothing changed.
    case unreadable(String)
}

/// The text a tab holds for a file, and whether the person has unsaved edits in it.
struct ResearchTabText {
    var text: String
    var isModified: Bool
}

/// What the research features read of the window and do to its tabs and files. `WorkspaceManager` conforms: the maps and the jobs
/// never see the window itself.
@MainActor
protocol ResearchHost: AnyObject, Sendable {
    /// The tab that holds `file`: its text (unsaved edits included) and whether it has unsaved edits; nil when no tab holds it.
    func researchTab(for file: URL) -> ResearchTabText?
    /// The tab that holds `file` takes `text` as what is saved on disk.
    func researchTabSaved(_ file: URL, text: String)
    /// The file of the editor tab a message from the page belongs to (`documentID` nil: the selected tab); nil when that tab is
    /// gone or is not a file.
    func researchEditorFile(documentID: UUID?, event: String) -> URL?
    /// Edits saved in another editor appear in the open tabs.
    func researchWatchOpenFiles()
    func openFile(_ url: URL)
    func openFile(_ url: URL, line: Int?, endLine: Int?)
    func refreshFileTree()
    /// Before a research job reads `file`: unsaved edits in its tab are saved, or the person cancels. True when the disk is current.
    func saveBeforeResearch(_ file: URL, action: String) -> Bool
    /// A research job rewrote `file` on disk: its tab shows the new text; a tab with unsaved edits gets `applyToEdited` applied.
    /// False when that tab has unsaved edits that conflict with the change: it is left as it was.
    func researchDocumentChanged(_ file: URL, content: String, applyToEdited: (String) -> String?) -> Bool
    /// The report of the research map `mapFile` (Markdown) is printed as a PDF, and the person is asked where to save it.
    func exportResearchPDF(_ markdown: String, fileName: String, near mapFile: URL)
}

/// The research maps of one window (feature mind-map, DEC-006, DEC-009): the single writer of a map file, the snapshot the page
/// draws, the actions the page sends, and the AI jobs that work on maps and research documents (`jobs`). It owns what a job
/// hands to the next snapshot (the node it added, the notice it ends with). The window
/// is reached only through `ResearchHost` and the open project through `ProjectProviding` (its folder, and its database where the
/// assistant's runs are recorded); the jobs' tasks are in the window's `TaskBag`.
@MainActor
final class ResearchMapController {
    /// The answer to a map action: the snapshot for the page and the text the tab holds now.
    struct Reply {
        var json: String
        var content: String?
    }

    private(set) weak var host: ResearchHost?
    let project: any ProjectProviding
    private let tasks: TaskBag
    private let prompts: any UserPrompts

    /// The jobs bar of the window: new research, follow-ups, comments and the map jobs.
    private(set) lazy var jobs = ResearchJobs(host: host, project: project, maps: self, tasks: tasks, prompts: prompts)

    /// The id of the node an AI job just added to a map (by map path); the next snapshot of that map carries it to the page.
    var jobCreated: [String: String] = [:]
    /// What an AI job tells the person when it ends (by map path); the next snapshot of that map carries it to the page as a notice.
    var jobNotice: [String: String] = [:]

    init(host: ResearchHost, project: any ProjectProviding, tasks: TaskBag, prompts: any UserPrompts = NoPrompts()) {
        self.host = host
        self.project = project
        self.tasks = tasks
        self.prompts = prompts
    }

    // MARK: - The map file

    /// The current text of a map file: the tab that holds it (unsaved edits included), else the disk.
    func text(of file: URL) -> String? {
        if let tab = host?.researchTab(for: file) { return tab.text }
        return try? String(contentsOf: file, encoding: .utf8)
    }

    /// Applies `change` to the map in `file` and writes the file at once, atomically. The tab that holds the
    /// file takes the new text as saved, so a map is never shown as modified. A refused change leaves the
    /// file and the tab as they were. The only writer of a map: the page's actions and the AI jobs go here.
    @discardableResult
    func update(_ file: URL, _ change: (inout ResearchMap) throws -> Void) -> ResearchMapChange {
        guard FileManager.default.fileExists(atPath: file.path) else { return .unreadable("The map file no longer exists.") }
        guard let text = currentText(of: file) else { return .unreadable("The file cannot be read.") }
        var map: ResearchMap
        switch ResearchMap.parse(text) {
        case .success(let parsed): map = parsed
        case .failure(let problem): return .unreadable(problem.message)
        }
        do {
            try change(&map)
        } catch let rejection as ResearchMap.Rejection {
            return .rejected(rejection.message)
        } catch {
            return .rejected(error.localizedDescription)
        }
        return save(map.markdown(), over: text, to: file)
    }

    /// Writes `updated` when it differs from `text`, the map's current text.
    private func save(_ updated: String, over text: String, to file: URL) -> ResearchMapChange {
        guard updated != text else {
            // The tab may still show older text than the disk (see `currentText`): bring it up to date without a write.
            if let tab = host?.researchTab(for: file), tab.text != text, !tab.isModified { host?.researchTabSaved(file, text: text) }
            return .done(text)
        }
        do {
            try AtomicFile.write(Data(updated.utf8), to: file)
        } catch {
            return .rejected("The map could not be saved: \(error.localizedDescription)")
        }
        host?.researchTabSaved(file, text: updated)
        return .done(updated)
    }

    /// The text a change goes onto. A tab without unsaved edits may be behind the disk (another editor or a terminal
    /// saved the map less than the watcher's two seconds ago): the change goes onto what is on disk, never over it.
    private func currentText(of file: URL) -> String? {
        guard let text = self.text(of: file) else { return nil }
        if let tab = host?.researchTab(for: file), !tab.isModified,
           let onDisk = try? String(contentsOf: file, encoding: .utf8), onDisk != text {
            return onDisk
        }
        return text
    }

    // MARK: - The page

    /// The snapshot the page draws for `text`, with the AI job working on `file`.
    func snapshotJSON(text: String, file: URL, created: String = "", notice: String = "") -> String {
        // A node an AI job added (Draw): the first snapshot after it tells the page to show and select the node.
        let created = created.isEmpty ? (jobCreated.removeValue(forKey: file.standardizedFileURL.path) ?? "") : created
        let notice = notice.isEmpty ? (jobNotice.removeValue(forKey: file.standardizedFileURL.path) ?? "") : notice
        // `markdown` is the text of the tab: the page shows it in the Source view of the map document.
        var snapshot: [String: Any]
        switch ResearchMap.parse(text) {
        case .success(let map):
            snapshot = map.snapshot(job: jobs.mapJobInfo(for: file), created: created, notice: notice)
        case .failure(let problem):
            snapshot = ResearchMap.unreadableSnapshot(problem: problem.message)
        }
        snapshot["markdown"] = text
        return ResearchMap.json(snapshot)
    }

    /// A picture the page was given for a node (chosen, dropped or pasted, REQ-017): saved into `images/` beside the map
    /// off the main thread, then set on the node through the map's single writer. Returns a one-line reason when it
    /// fails, or an empty text.
    func attachImage(_ payload: [String: Any], documentID: UUID?) async -> String {
        guard let file = host?.researchEditorFile(documentID: documentID, event: "research map attachImage") else { return "" }
        let id = (payload["id"] as? String) ?? ""
        let name = String(((payload["name"] as? String) ?? "").prefix(200))
        let encoded = (payload["data"] as? String) ?? ""
        guard !id.isEmpty else { return "That node no longer exists." }
        let stored = await Self.storeImage(base64: encoded, suggestedName: name, besideMap: file)
        switch stored {
        case .failure(let failure):
            return failure.message
        case .success(let path):
            // The tab may have been closed while the file was written: then the picture stays in images/ and nothing else happens.
            guard host?.researchTab(for: file) != nil else { return "" }
            switch update(file, { try $0.update(id: id, .init(image: path)) }) {
            case .rejected(let reason), .unreadable(let reason): return reason
            case .done: return ""
            }
        }
    }

    /// Blocking file work, run off the main actor: the caller's task waits for it.
    private nonisolated static func storeImage(base64: String, suggestedName: String, besideMap map: URL) async -> Result<String, ResearchMapImages.Failure> {
        ResearchMapImages.store(base64: base64, suggestedName: suggestedName, besideMap: map)
    }

    /// A map that says "researching" while no job of this window works on it was interrupted (the app quit
    /// mid-run, or the last update of a run could not be written): it becomes incomplete, so Continue is offered
    /// and Stop never does nothing.
    func settleInterrupted(_ file: URL, stopping: Bool) {
        guard !jobs.isRunning(on: file), let text = self.text(of: file),
              case .success(let map) = ResearchMap.parse(text), map.status == .researching else { return }
        update(file) { $0.markIncomplete(stopping ? "stopped" : "the research was interrupted") }
    }
}
