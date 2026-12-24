import CoreGraphics
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif
/// Every prompt of the prototype assistant: the system and user texts of the plan, the foundation, the screens, the components, the
/// revisions and the specification. They only build text from their arguments; the runs that send them are in `PrototypeAI`.
enum PrototypePrompts {
    typealias PlannedScreen = PrototypeAI.PlannedScreen
    typealias Pick = PrototypeAI.Pick
    typealias Target = PrototypeAI.Target
    typealias CodeScope = PrototypeAI.CodeScope
    typealias ScreenUpdate = PrototypeAI.ScreenUpdate
    typealias Attachment = PrototypeAI.Attachment

    static let craft = """
    You build clickable HTML prototypes that a team approves before any implementation starts, so the prototype \
    must behave like the real product, not look like a picture of it.

    Rules for the files you write:
    - Plain HTML, CSS and JavaScript, no build step, no framework download, no network request, no external font, \
    image or script. It must work when index.html is opened from disk. Use inline SVG or CSS for icons and charts.
    - Everything that looks interactive works: buttons, links, tabs, menus, modals, forms with validation and error \
    messages, create/edit/delete with confirmation, search, filter, sort, pagination, toggles, drag only if the \
    requirements ask for it. A control that cannot work yet is not drawn.
    - Show the states the requirements imply: empty, loading (short fake delay), error, success, disabled, \
    permission-restricted. A toolbar switch labelled "Prototype" lets the reviewer force the empty and error states.
    - State lives in memory and is written to localStorage so a reload keeps it; a "Reset demo data" action in the \
    Prototype switch restores the sample data.
    - Sample data is specific and plausible (real-looking names, dates, amounts, long and short values), never \
    "Lorem ipsum" or "Item 1".
    - Visual quality: one coherent design system (spacing scale, type scale, a restrained palette, focus rings), \
    responsive down to a phone width, keyboard accessible, readable contrast.
    - Use the vocabulary of the requirements for every label, field and entity. Do not invent features; where the \
    requirements are silent and you had to decide, say so in the assumptions list.
    - Keep each file under 150 KB.
    """

    static func planSystem(language: String) -> String {
        """
        You plan a clickable prototype of a product that a team approves before any implementation starts. Read the \
        requirement sources with your tools, then answer with the plan only; the screens are written afterwards by \
        engineers who will NOT see the requirements, so each screen entry must carry everything they need.

        Answer with the JSON object: `title` (short product name), `summary` (what the prototype shows, two sentences), \
        `assumptions` (decisions the requirements did not make), `roles` (who uses it and what each role may do), \
        `entities` (name, fields with types, notes such as statuses and relations), and `screens`: at most 10, each with \
        `id` (short lowercase words joined by dashes), `name`, `route` (hash route such as /tickets or /tickets/:id), \
        `purpose`, `data` (what it shows, field by field), `actions` (every control and exactly what it does, with \
        validation and permission rules), `states` (empty, loading, error and special states), `rules` (business rules \
        the screen demonstrates) and `requirements` (the requirements it covers, quoted or referenced). Put modal \
        flows inside the screen that opens them, not in screens of their own. Use the vocabulary of the requirements. \
        Do not invent features the requirements do not ask for.\(language)
        """
    }

    static func planPrompt(brief: String, sources: [String]) -> String {
        let list = sources.isEmpty ? "the whole project folder" : sources.map { "- \($0)" }.joined(separator: "\n")
        return """
        Plan the prototype of the product described by these requirement sources (files or folders, relative to the \
        project root; read all of them, and any code or documents they refer to):
        \(list)

        What the reviewer asks for:
        \(brief.isEmpty ? "A complete prototype of everything the sources describe." : brief)
        """
    }

    /// The planning run of code mode (Previews from Existing Code): the selected implementation is the
    /// reference, every screen maps to a real view of the code and names its evidence, and what the
    /// prototype cannot reproduce is listed as gaps (REQ-001, DEC-001).
    static func codePlanSystem(language: String) -> String {
        """
        You plan a clickable prototype that reconstructs an EXISTING web interface from its source code, so a team \
        can review and edit a faithful stand-in for what is implemented today. The selected implementation is the \
        reference: read its sources with your tools (routes, pages, views, components, templates, stylesheets, \
        navigation, state and event handlers) and plan screens that reproduce its layout, styling, navigation and \
        interactions. Do not design a new interface, and do not add screens, controls or features the code does not \
        have. The screens are written afterwards by engineers who see only the plan and the files you name, so each \
        screen entry must carry everything they need.

        Answer with the JSON object: `title` (the product's name as the code shows it), `summary` (what the prototype \
        reproduces, two sentences), `assumptions` (what the code left you to decide, such as the data a backend would \
        return), `roles` (users and permissions the code distinguishes, if any), `entities` (from the code's models, \
        types, stores or API payloads: name, fields with types, notes), `gaps` (behaviour of the original that the \
        prototype cannot reproduce and must simulate: backend and network calls, authentication, Electron preload or \
        `ipcRenderer` calls, native dialogs, file system and OS access, third-party widgets; one sentence each, naming \
        the source file), `styles` (the original stylesheet files the interface loads, relative to the project root, in the \
        order its entry file, root component or HTML page imports or links them: global CSS, themes, variables, fonts and \
        the CSS of the widgets; only files of the front end you plan, seen in the listing, plain `.css` only; the \
        prototype loads them unchanged, and the stylesheets they import from installed packages come along, so the \
        screens must use the original class names), `themes` (when the interface lets the user switch themes: the ids of all \
        its themes as the application names them, in its own order, including the theme whose look is the base styles \
        with no attribute selector of its own; otherwise empty), `defaultTheme` (the id the application starts with, read \
        from its settings code; empty when unknown or without themes), and `screens`: at most \(PrototypePlan.maxCodeScreens), each \
        with `id` (short lowercase words joined by dashes), `name`, \
        `route` (the real route or view path of the code, as a hash route such as /orders or /orders/:id), `purpose`, \
        `data` (what it shows, field by field, as the code renders it), `actions` (every control and exactly what it \
        does in the code, with validation and permission rules), `states` (empty, loading, error and special states \
        the code handles), `rules` (business rules the code enforces on that screen), `requirements` (what the code \
        establishes for the screen: the component, template or view it reproduces, one sentence each), `evidence` \
        (the source files you read for this screen, relative to the project root) and `components` (the component \
        files among the evidence that the screen reproduces: React, Vue, Svelte or Angular component files, or the \
        template or HTML file of a plain page; the same relative paths, only files you have read). Every screen maps \
        to a real route, page, view or window of the code. When the selected folder holds more than one front end (a \
        legacy static page, a debug console or an admin page beside the application's main renderer), plan only the one \
        the application's main window loads, name the other front end in `gaps` with its folder, and neither plan its \
        screens nor list its stylesheets. Put small confirmation and alert dialogs inside the screen that opens them. A \
        window made of docked panels, widgets, panes or tabs (a trading desk, a dashboard, an editor workspace) has no \
        routes: give every widget that has its own source file an entry of its own with `embedded` true and the route \
        `/widgets/<id>`, and one host entry with `embedded` false whose `hosts` lists, in layout order, the ids of the \
        widgets it lays out as the original layout code arranges them (default layout, tabs, docking, toolbar). A modal, \
        drawer or overlay that is a substantial interface of its own (settings, a detail view, a wizard, an assistant) \
        and has its own source file gets an entry as well: `embedded` true, the route `/modals/<id>`, listed in `hosts` \
        after the widgets; the host opens it from the control that opens it in the code. Never merge several widgets or \
        modals into one entry and never plan one you have not read; keep the fields of such an entry to a line each, \
        its writer reads the source file itself. `embedded` is false and `hosts` empty on every ordinary screen. Use the \
        labels and vocabulary of the code's own UI. An Electron app is in scope only as its renderer, the browser part: \
        the main process is not reproduced, and every `window.electron`, `window.api` or `ipcRenderer` call is \
        simulated and listed in `gaps`.\(language)
        """
    }

    /// Code mode: how the files link what they reproduce to the source components (REQ-007, DEC-005). Part of
    /// the foundation, screen and component prompts, so every marker rests on a file the assistant has read.
    static let componentRule = "Mark every element that reproduces a source component with the attribute " +
        "`\(PrototypeFiles.componentMarker)=\"<path>\"` on the outermost element it reproduces, where <path> is the component " +
        "file relative to the project root exactly as the plan names it (a React, Vue, Svelte or Angular component file, or " +
        "the template or HTML file of a plain page). A component nested in another keeps its own marker. Only mark what you " +
        "have read in the sources: never invent a marker, and leave an element unmarked when you cannot tell which file it " +
        "comes from."

    /// Code mode: a reconstruction keeps the labels of the original, so nothing is translated (BUG-052). The summary,
    /// assumptions and gaps are saved in the project's files, so they are English. The global output language does not
    /// replace this rule: it is meant for explanations and documents, and with it set to Russian every label of an
    /// English application came out in Russian (BUG-057).
    static let sourceLanguageRule = "\n\nLanguage: copy every visible label, message, tooltip and placeholder from the source " +
        "exactly as the source writes it, in the source's own language; never translate them. Text the source does not provide " +
        "(sample data, the empty and error states you have to write) is in the language of the source's interface, English when " +
        "the source has no visible text. Set the `lang` attribute of index.html to that language. Write `summary`, `assumptions`, " +
        "`gaps` and the purpose of each screen in English. A request of the reviewer that asks for another language overrides all of this."

    /// The language part of every prompt of a run: the source's own language for a prototype made from code, whatever
    /// the output language setting says (BUG-057); for requirements the explicit output language the person chose, or
    /// nothing (the documents' language).
    static func languageNote(explicit: String, mode: PrototypeFiles.Mode) -> String {
        mode == .code ? sourceLanguageRule : explicit
    }

    /// The code-mode planning prompt: the sources (or the whole project), the detected apps as hints, the
    /// inventory of web-interface files (paths and sizes only; the assistant reads them with its tools).
    static func codePlanPrompt(brief: String, sources: [String], scope: CodeScope, inventory: PrototypeFiles.Inventory) -> String {
        var out = "Reconstruct the existing web interface implemented by these sources (files or folders, relative to the " +
            "project root; read them with your tools and follow their imports to the components, templates, styles and " +
            "routes they use):\n"
        if sources.isEmpty {
            out += "- the whole project folder: find the web interface in it yourself\n"
        } else {
            for source in sources { out += "- \(source)\n" }
        }
        if !scope.apps.isEmpty {
            out += "\nWeb applications detected in the project (hints to where the interface lives; the sources above are the scope):\n"
            for app in scope.apps {
                let path = app.path.isEmpty ? "." : app.path
                var kind = "web application"
                if app.isElectron {
                    kind = "Electron renderer: only the browser part is in scope; `window.electron`/`ipcRenderer` calls must " +
                        "be simulated and listed as gaps"
                }
                out += "- \(path) (\(app.label)) — \(kind)\n"
            }
        }
        if inventory.isEmpty {
            out += "\nNo web-interface files (HTML, CSS, JavaScript, TypeScript, Vue, Svelte) were found in the scope by name; " +
                "look for the interface yourself and list in `gaps` what you could not find.\n"
        } else {
            out += "\nWeb-interface files in the scope (\(inventory.entries.count) listed; read the ones you need, never guess " +
                "their content):\n"
            out += inventory.lines.joined(separator: "\n") + "\n"
        }
        out += "\nWhat the reviewer asks for:\n"
        out += brief.isEmpty ? "A faithful reconstruction of everything the sources implement." : brief
        return out
    }
}
