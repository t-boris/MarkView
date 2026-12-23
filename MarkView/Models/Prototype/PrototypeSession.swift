import AppKit
import Foundation
import SwiftUI
import MarkViewCore

/// One open prototype in Prototype Studio: the files on disk, the review conversation, and the
/// run that is changing them. The preview (`PrototypeStudioView`) shows `siteIndex` and reloads when
/// `reloadToken` changes.
@MainActor
final class PrototypeSession: ObservableObject, Identifiable {
    struct Message: Identifiable {
        enum Role { case user, assistant, error }
        let id = UUID()
        var role: Role
        var text: String
        /// Images sent with the message, shown small under the text.
        var images: [NSImage] = []
        /// File names of those images in `attachments/`, so the conversation can be restored.
        var imageNames: [String] = []
        /// The request that failed, so the message can offer to run it again.
        var retry: Request?
    }

    /// One reviewer request: the text, the pointed-at element and the saved images that go with it.
    struct Request {
        var instruction: String
        var pick: PrototypeAI.Pick?
        var files: [(url: URL, note: String)]
        /// What the reviewer aimed the request at (REQ-008); kept by a retry and by an edit of the failed request.
        var target: PrototypeAI.Target?
    }

    /// One screen of a build in progress.
    struct ScreenProgress: Identifiable, Equatable {
        let id: String
        var name: String
        var state: PrototypeAI.ScreenState
    }

    struct ActivityLine: Identifiable {
        let id = UUID()
        let time: Date
        let text: String
    }

    let id = UUID()
    let root: URL
    let folder: URL
    /// The prototype's folder name; the tab bar reads it off the main actor.
    nonisolated let slug: String
    @Published var manifest: PrototypeFiles.Manifest
    @Published var messages: [Message] = [] {
        didSet { saveConversation() }
    }
    /// A request text handed back to the input field after a failure; the studio view takes it.
    @Published var restoredDraft: String?
    /// What the running assistant is doing; nil when idle.
    @Published var stage: String?
    /// What the assistant did during the current run, oldest first.
    @Published var activity: [ActivityLine] = []
    @Published var runStarted: Date?
    /// The stage of a staged build ("Step 2 of 3 · …"); nil otherwise.
    @Published var phase: String?
    /// The screens of the build in progress, with what each is doing.
    @Published var screens: [ScreenProgress] = []
    @Published var reloadToken = 0
    @Published var runtimeErrors: [String] = []
    /// What the last check of the preview still found after the fix round (BUG-062): the header says so, and the reviewer can run the
    /// round again. Empty when the screens are fine, and while a new version has not been checked yet.
    @Published var unresolvedProblems: [String] = []
    /// Code mode: whether each unit of the prototype matches the code, computed locally from the baseline (REQ-014); nil until checked.
    @Published var syncStatus: PrototypeBaseline.Status?
    @Published var checkingSync = false
    /// The hand-off of prototype changes to an agent that changes the code (REQ-012); nil when no hand-off is being offered. Closing
    /// it stops the draft's pictures and descriptions and removes what they made.
    @Published var handoff: Handoff? {
        didSet {
            guard handoff == nil else { return }
            handoffRun?.close()
            handoffRun = nil
        }
    }
    /// The draft of the feature the hand-off creates, with its pictures and descriptions (REQ-016 to REQ-018); nil when there is nothing to hand off.
    @Published var handoffRun: PrototypeHandoffRun?
    @Published var preparingHandoff = false

    struct Handoff: Equatable {
        var changes: PrototypeHandoff.Changes
        /// Empty when there is nothing to hand off.
        var brief: String
    }

    /// What a sync would do, shown for confirmation before anything runs (REQ-011); nil when no sync is being offered.
    @Published var syncPreview: SyncPreview?
    @Published var preparingSync = false

    struct SyncPreview: Equatable {
        var plan: PrototypeBaseline.SyncPlan
        var status: PrototypeBaseline.Status
        var version: Int
    }
    /// Bumped to ask the preview to open every screen and report the blank, stuck and placeholder ones (BUG-053).
    @Published var auditToken = 0
    var auditReport: PrototypeAudit.Report?
    var auditActive = false
    var auditAcknowledged = false
    /// Screens of the last build that could not be written: the build reply names them, the fix round skips them.
    var failedScreens: Set<String> = []
    @Published var archive: URL?
    /// A screen or a source component the next request is about; nil means the whole prototype (or the pointed-at element, `pick`).
    @Published var target: PrototypeAI.Target? {
        didSet { if target != nil { pick = nil } }
    }

    /// The screens a request can be aimed at: the scripts in `screens/`, named from the manifest when a name matches the file.
    var screenTargets: [PrototypeAI.Target] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: siteFolder.appendingPathComponent("screens").path)) ?? []
        let ids = files.filter { $0.hasSuffix(".js") }.map { String($0.dropLast(3)) }
        let known = manifest.screens
        let ordered = ids.sorted { lhs, rhs in
            let l = known.firstIndex { PrototypePlan.slug($0) == lhs } ?? Int.max
            let r = known.firstIndex { PrototypePlan.slug($0) == rhs } ?? Int.max
            return l == r ? lhs < rhs : l < r
        }
        return ordered.map { id in .screen(id: id, name: known.first { PrototypePlan.slug($0) == id } ?? id) }
    }

    /// The source components a request can be aimed at; empty unless the prototype records components (REQ-008).
    var componentTargets: [PrototypeAI.Target] {
        manifest.components.map { .component(path: $0.path, label: $0.label, page: $0.page, screens: $0.screens) }
    }

    @Published var pick: PrototypeAI.Pick? {
        didSet {
            if pick != nil { target = nil }
            if pick == nil { pickShot = nil }
            // A pick selects its component in the Components list (REQ-007); a pick without one leaves the list alone.
            if let component = pick?.component, !component.isEmpty { selectedComponent = component }
        }
    }
    /// The component selected in the Components list, by source path: its instances are outlined in the preview.
    @Published var selectedComponent: String?
    /// How many elements of `selectedComponent` the loaded page holds; nil until the preview counted them.
    @Published var highlightedInstances: Int?
    /// The page the preview shows instead of `index.html`: a component's isolated view, relative to `site/`
    /// ("View alone"); nil shows the screens.
    @Published var shownPage: String?
    /// A screenshot of the pointed-at element, taken when it was clicked.
    @Published var pickShot: Data?
    /// The images waiting to be sent with the next request (REQ-005); the request box edits them through a binding.
    @Published var attachments = ImageAttachmentList()
    @Published var pickMode = false

    /// Adds a finished run to the workspace's usage counter.
    var record: PrototypeAI.Record = { _ in }
    /// Appended to prompts when the person chose an output language (empty: "Document language").
    var languageNote = ""
    /// What every build, sync, revision and fix round gets as its language part: `languageNote`, or for a prototype
    /// made from code the rule to keep the labels of the original (BUG-052).
    var promptLanguage: String { PrototypePrompts.languageNote(explicit: languageNote, mode: manifest.mode) }
    /// Code mode: the detected web apps, as hints for the planner (the caller maps them from WebAppPreview).
    var codeScope = PrototypeAI.CodeScope()

    var task: Task<Void, Never>?
    /// What the session started besides its run: the hand-off, the sync preview and the checks of the code against the last sync. Keyed, so
    /// a newer one replaces an older one; the session going away (its tab closed) ends them with the bag.
    let tasks = TaskBag()
    /// Runs of the assistant that fix reported errors by themselves, per request.
    static let autoFixRounds = 1
    /// Counts the sync-status checks, so only the latest one is applied.
    var syncCheckGeneration = 0

    var isBusy: Bool { stage != nil }
    var siteIndex: URL { PrototypeFiles.site(of: folder).appendingPathComponent("index.html") }
    var siteFolder: URL { PrototypeFiles.site(of: folder) }
    var hasSite: Bool { FileManager.default.fileExists(atPath: siteIndex.path) }
    /// "Sync from code" applies to a code-mode prototype that has a saved version (REQ-006).
    var canSyncFromCode: Bool { manifest.mode == .code && manifest.version > 0 && hasSite }

    /// The component record of a source path, when the manifest lists it.
    func component(at path: String) -> PrototypeFiles.Component? {
        manifest.components.first { $0.path == path }
    }

    /// The source file of a component, when it exists in the project (an "Open source" target).
    func sourceURL(of path: String) -> URL? {
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let url = base.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard ProjectPaths.containsStrictly(url, root: base), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// Shows a component's isolated page in the preview, or the screens again with nil.
    func show(page: String?) {
        guard page != shownPage else { return }
        shownPage = page
        reloadToken += 1
    }

    /// A prototype that does not exist yet; `generate()` builds it. In `.code` mode the sources are the
    /// existing web-interface code to reconstruct (Previews from Existing Code).
    init(root: URL, title: String, brief: String, sources: [String], mode: PrototypeFiles.Mode = .requirements) {
        self.root = root.standardizedFileURL
        let slug = PrototypeFiles.slug(for: title, existing: Set(PrototypeFiles.existingSlugs(root: root)))
        self.slug = slug
        folder = PrototypeFiles.folder(root: self.root, slug: slug)
        manifest = PrototypeFiles.Manifest(title: title, slug: slug, brief: brief, sources: sources, mode: mode)
        let scope = sources.isEmpty ? "the project" : sources.joined(separator: ", ")
        let opening = mode == .code ? "Reconstruct the web interface of \(scope)." : "Build a prototype of \(scope)."
        messages = [Message(role: .user, text: brief.isEmpty ? opening : brief)]
    }

    /// A prototype saved earlier; nil when its manifest is missing.
    init?(root: URL, slug: String) {
        let folder = PrototypeFiles.folder(root: root.standardizedFileURL, slug: slug)
        guard let manifest = PrototypeFiles.loadManifest(folder) else { return nil }
        self.root = root.standardizedFileURL
        self.folder = folder
        self.slug = slug
        self.manifest = manifest
        if let stored = PrototypeFiles.loadConversation(folder) {
            let attachments = folder.appendingPathComponent("attachments", isDirectory: true)
            messages = stored.map { item in
                let names = item.images.filter { !$0.contains("/") }
                return Message(role: item.role == "user" ? .user : item.role == "error" ? .error : .assistant, text: item.text,
                               images: names.compactMap { NSImage(contentsOf: attachments.appendingPathComponent($0)) }, imageNames: names)
            }
        } else {
            for entry in manifest.history {
                if !entry.instruction.isEmpty { messages.append(Message(role: .user, text: entry.instruction)) }
                messages.append(Message(role: .assistant, text: "v\(entry.version): \(entry.summary)"))
            }
        }
    }

    /// Saves the whole review conversation beside the manifest, so a reopened prototype shows all of it.
    private func saveConversation() {
        let stored = messages.map { message in
            PrototypeFiles.StoredMessage(role: message.role == .user ? "user" : message.role == .error ? "error" : "assistant",
                                         text: message.text, images: message.imageNames)
        }
        PrototypeFiles.saveConversation(stored, in: folder)
    }
}

extension PrototypeAI.CodeScope {
    /// The reconstruction scope of `sources` under `root`, from the project's web-app discovery: the one call
    /// the creator sheet and "Sync from code" share, so a sync sees the hints creation saw (REQ-006). Reads
    /// the file system; the caller keeps it off the main thread.
    static func detect(root: URL, sources: [String]) -> PrototypeAI.CodeScope {
        let found = WebAppPreview.targets(root: root).map { ($0.folder, $0.label, $0.isElectron) as Detected }
        return PrototypeAI.CodeScope(root: root, sources: sources, detected: found)
    }
}
