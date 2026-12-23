import CoreGraphics
import Foundation

/// The assistant side of Prototype Studio: builds a clickable HTML prototype from requirements,
/// revises it on request, and writes the specification that goes with the export. Runs are headless
/// and read-only (`CLICompletion`); the assistant answers with files and edits, and
/// `PrototypeFiles.apply` is the only code that writes them.
enum PrototypeAI {
    /// A scoped assistant boundary for isolated runs; child tasks inherit it without changing other runs.
    typealias AssistantRunner = @Sendable (CLICompletion.Request, AIOperation<CLICompletion.Request, CLICompletion.Result>.Delta?,
                                           AIOperation<CLICompletion.Request, CLICompletion.Result>.Activity?) async throws -> CLICompletion.Result
    @TaskLocal static var assistantRunner: AssistantRunner?

    struct Outcome {
        var summary: String
        var screens: [String]
        var assumptions: [String]
        var written: [String]
    }

    /// What the user pointed at in the preview.
    struct Pick: Equatable {
        var selector: String
        var tag: String
        var text: String
        var html: String
        var screen: String
        /// The element's box in the preview, in points from the top left of the visible page.
        var rect = CGRect.zero
        /// Code mode: the source component of the element or its nearest marked ancestor
        /// (`data-mv-component`, REQ-007); nil when no ancestor carries a marker.
        var component: String? = nil
    }

    /// What a change request is about besides the whole prototype and a pointed-at element (REQ-008).
    enum Target: Equatable, Sendable {
        case screen(id: String, name: String)
        /// A source component of a prototype made from code: its source file, its label, its isolated page (relative to the
        /// site) when there is one, and the names of the screens that reproduce it.
        case component(path: String, label: String, page: String?, screens: [String])

        /// "Screen" or "Component": the kind shown next to the message field.
        var kind: String {
            switch self {
            case .screen: return "Screen"
            case .component: return "Component"
            }
        }

        var name: String {
            switch self {
            case .screen(_, let name): return name
            case .component(_, let label, _, _): return label
            }
        }

        /// The source file for a component, shown next to its name when known.
        var detail: String? {
            if case .component(let path, _, _, _) = self { return path }
            return nil
        }
    }

    enum ScreenState: Sendable, Equatable {
        case queued, writing, done
        case failed(String)
    }

    struct PlannedScreen: Sendable, Equatable {
        var id: String
        var name: String
        var route: String
        var purpose: String
        /// Code mode: the source files (relative to the project root) the screen reproduces.
        var evidence: [String] = []
        /// Code mode: the component files among them (REQ-007), as the screen writer must mark them.
        var components: [String] = []
        /// Code mode: a widget of a docked window or a modal, written as a screen of its own and laid out or opened by a host screen (BUG-050).
        var embedded = false
        /// Code mode: the ids of the widget and modal screens this screen lays out or opens, in layout order; empty for an ordinary screen.
        var hosts: [String] = []
    }

    /// The reconstruction scope of code mode as the caller found it with the project's web-app discovery;
    /// PrototypeAI never reads WebAppPreview itself. The detected apps are hints in the prompt, not the
    /// scope: the sources (or the whole project) are (DEC-003).
    struct CodeScope: Sendable, Equatable {
        struct App: Sendable, Equatable {
            /// The app's folder relative to the project root; "" or "." for the root.
            var path: String
            /// Shown beside the path ("web", "apps/site").
            var label: String
            /// An Electron app: only its renderer (the browser part) is reconstructed.
            var isElectron: Bool
        }
        var apps: [App] = []

        /// A detected web app as the caller's discovery reports it: its folder and label, and whether it is Electron.
        typealias Detected = (folder: URL, label: String, isElectron: Bool)

        /// The scope of a reconstruction from the apps the discovery found under `root`: each app's folder as a
        /// project-relative path ("" for the root), keeping only the apps inside `sources` (`PrototypeFiles.isInScope`).
        /// The one mapping the creator sheet and "Sync from code" share, so both runs see the same hints (REQ-006).
        init(root: URL, sources: [String], detected: [Detected]) {
            let base = root.standardizedFileURL.path
            let prefix = base + "/"
            apps = detected.compactMap { app -> App? in
                let full = app.folder.standardizedFileURL.path
                let path: String
                if full == base {
                    path = ""
                } else if full.hasPrefix(prefix) {
                    path = String(full.dropFirst(prefix.count))
                } else {
                    return nil
                }
                guard PrototypeFiles.isInScope(appPath: path, sources: sources) else { return nil }
                return App(path: path, label: app.label, isElectron: app.isElectron)
            }
        }

        init(apps: [App] = []) { self.apps = apps }
    }

    /// What the studio shows while a run is going: `status` replaces the current line, `log` adds a line to the
    /// activity list, `step` does both. The rest report the stages of a build.
    enum Event: Sendable {
        case status(String)
        case log(String)
        case step(String)
        /// A new stage of the build ("Step 2 of 3 · …").
        case phase(String)
        /// The plan is ready: what will be built.
        case plan(title: String, summary: String, assumptions: [String], screens: [PlannedScreen])
        case screen(id: String, state: ScreenState)
        /// Code mode: the isolated view of one component (named by its source path) is queued, written or done.
        case component(path: String, state: ScreenState)
        /// Files changed on disk: the preview should reload.
        case written
        /// A usable version exists (the text is its summary): the studio records it.
        case milestone(String)
    }
    typealias Stage = @Sendable (Event) -> Void
    /// Adds a finished run to the usage counter.
    typealias Record = @MainActor @Sendable (CLICompletion.Result) -> Void

    /// A screen rebuilt because its source files changed after the last sync (REQ-010): what changed, and where the current screen is.
    struct ScreenUpdate: Sendable, Equatable {
        var changed: [String]
        var removed: [String]
        /// The current screen file, relative to the project root, so the writer can keep what did not change.
        var current: String
    }

    /// An image the reviewer sent with the request: where it is (relative to the project root) and what it is.
    struct Attachment: Equatable {
        var path: String
        var note: String
    }

    struct Built {
        var title: String
        var summary: String
        var assumptions: [String]
        var screens: [String]
        var failed: [String]
        /// Known reconstruction gaps: code mode only, where they also name the components dropped for lack of a
        /// source file; a plan cut at `PrototypePlan.maxScreens` adds one in any mode.
        var gaps: [String] = []
        /// Code mode: the source components the files reproduce, with their isolated pages (REQ-007).
        var components: [PrototypeFiles.Component] = []
        /// Code mode: how much of the interface's source the plan names or the writers read (BUG-050).
        var coverage: PrototypeEmbedded.Coverage?
        /// Code mode: the themes the planner read from the original (ids, default); the stylesheets decide which exist.
        var themes: [String] = []
        var defaultTheme = ""
        /// Code mode: what the sync baseline is made from (REQ-009); nil in requirements mode.
        var baseline: BaselineInput?

        struct BaselineInput: Sendable {
            var plan: String
            var styles: [String]
            /// The written screens and the source files each was built from.
            var screens: [(id: String, name: String, sources: [String])]
            /// The files of the reconstruction scope that the inventory listed.
            var scope: [String]
        }
    }

    /// What an incremental sync did (REQ-010).
    struct Synced: Sendable {
        /// Names of the screens that were written again.
        var screens: [String] = []
        /// Unit ids (screen ids, component paths) whose prototype files were written now.
        var rewritten: [String] = []
        /// Units that could not be rebuilt and keep their earlier files, with the reason.
        var failed: [Failed] = []
        /// The source components linked after the sync, with their isolated pages.
        var components: [PrototypeFiles.Component] = []
        /// New gaps found while syncing (never repeated from the build).
        var gaps: [String] = []
        /// The stylesheets of the original were copied again.
        var restyled = false
        var themes: [String] = []
        var defaultTheme = ""

        struct Failed: Sendable, Equatable {
            var name: String
            var reason: String
        }
    }
}
