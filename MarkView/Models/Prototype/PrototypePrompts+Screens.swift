import Foundation

/// The prompts of one screen and of the isolated view of one component.
extension PrototypePrompts {
    static func screenSystem(language: String) -> String {
        craft + """


        You write ONE screen of a prototype whose foundation already exists. Other engineers write the other screens at \
        the same time, so touch only your file. Write `screens/<id>.js` (the id is given): a self-contained script that \
        calls `App.register({id, route, title, render(ctx)})` as documented in app.js, uses the `DB` functions and the \
        CSS classes that exist, and implements everything the plan lists for the screen: every data field, every \
        action with its validation and permission rules, every state. Make links to other screens with their hash \
        routes (`#/route`). If you need a data function that `DB` lacks, define it in your own file (`DB.name = …`) \
        with a name starting with your screen id. Screen-specific CSS goes through `App.addStyles`. `App.load(fn)` returns \
        a container that shows a loading indicator and then holds what `fn` returns: return the content to show (an \
        element or an HTML string), never the container that `App.load` returned or an element that already contains \
        it, or the screen stays blank. Do not clear or replace the children of the element the container is appended to \
        (`root.replaceChildren(...)`, `root.innerHTML = ...`), in the callback or in a function it calls: that removes the \
        container from the page and the screen stays blank. Build the content in a new element and return it. \
        Do not edit other files and do not change global behaviour.
        Answer with the JSON object: `summary` (one sentence) and `files` (exactly one file: path and full content).\(language)
        """
    }

    /// A widget or modal of a docked window or a dialog flow: a screen a host lays out, not a page (BUG-050).
    static func isModal(_ screen: PlannedScreen) -> Bool { screen.route.hasPrefix("/modals/") }

    /// Evidence files of a widget, modal or host that add up to this many bytes are large enough to need the strongest effort.
    static let largeSourceBytes = 40_000

    /// The effort of a screen run: a widget, a modal or a host is written from whole source files, so it gets more than a page,
    /// and one whose evidence files add up to `largeSourceBytes` or more gets the most: with "medium" the OptionDesk widget (84 KB)
    /// came back as a 9 KB look-alike (BUG-059).
    static func screenEffort(_ screen: PlannedScreen, sourceBytes: Int = 0) -> String {
        guard screen.embedded || !screen.hosts.isEmpty else { return "low" }
        return sourceBytes >= largeSourceBytes ? "high" : "medium"
    }

    /// The size of a screen's evidence files that exist under `root`; what is missing counts as nothing.
    static func evidenceBytes(_ screen: PlannedScreen, root: URL) -> Int {
        screen.evidence.reduce(0) { total, path in
            let attributes = try? FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(path).path)
            return total + ((attributes?[.size] as? Int) ?? 0)
        }
    }

    /// How one screen is to be written, beyond the plan and the foundation.
    struct ScreenOptions {
        var mode = PrototypeFiles.Mode.requirements
        /// Code mode: the original stylesheets the prototype already loads.
        var originalStyles: [String] = []
        /// Code mode: the screens this one lays out as their host.
        var hosted: [PlannedScreen] = []
        /// Code mode: set when a sync writes a screen that already exists.
        var update: ScreenUpdate? = nil
        /// What else the writer must know about the foundation.
        var note: String? = nil
    }

    static func screenPrompt(plan: String, screen: PlannedScreen, foundation: [PrototypeFiles.File], failure: String?,
                             options: ScreenOptions = ScreenOptions()) -> String {
        var out = "The plan of the whole prototype:\n\(plan)\n\nThe foundation files (the API you build on):\n"
        for file in foundation { out += "\n=== \(file.path) ===\n\(file.content)\n" }
        if let note = options.note { out += "\n\(note)\n" }
        out += "\nWrite the screen `\(screen.id)` (\(screen.name), route \(screen.route)) as `screens/\(screen.id).js`."
        if options.mode == .code {
            out += reproductionRules(screen, originalStyles: options.originalStyles)
            if screen.embedded { out += embeddedRules(screen) }
            if !options.hosted.isEmpty { out += hostRules(options.hosted) }
            if let update = options.update { out += updateRules(update) }
        }
        if let failure { out += "\n\nYour previous answer was not usable:\n\(failure)" }
        return out
    }

    /// Code mode: what every screen reproduces the original from.
    private static func reproductionRules(_ screen: PlannedScreen, originalStyles: [String]) -> String {
        var out = "\n\nThis prototype reconstructs an existing interface. Reproduce the original screen, not a redesign: "
        if screen.evidence.isEmpty {
            out += "find its source files with your tools (the plan's `requirements` name the view) and copy their markup " +
                "structure, class names, labels, CSS tokens and interactions as closely as the foundation allows."
        } else {
            out += "read these source files with your tools and copy their markup structure, class names, labels, CSS " +
                "tokens and interactions as closely as the foundation allows:\n"
            for path in screen.evidence { out += "- \(path)\n" }
        }
        out += "\nWhat the original gets from a backend, the Electron main process or native APIs is simulated with " +
            "`DB` and sample data; the standalone rules still apply (no network request, no framework download).\n\n"
        let note = originalStylesNote(originalStyles)
        if !note.isEmpty { out += note + "\n\n" }
        out += componentRule
        if !screen.components.isEmpty {
            out += "\nThe component files of this screen, as the plan names them:\n"
            for path in screen.components { out += "- \(path)\n" }
        }
        return out
    }

    /// A widget or modal is rendered by its host, not navigated to.
    private static func embeddedRules(_ screen: PlannedScreen) -> String {
        let kind = isModal(screen) ? "modal" : "widget"
        return "\n\nThis screen is a \(kind) rendered inside another screen (`App.renderScreen('\(screen.id)')` in the host's " +
            "\(isModal(screen) ? "dialog" : "panel")), not a page: register it with `embedded: true`, add no page header, no outer " +
            "padding and no navigation, let it fill its container (height 100%, scrolling inside itself) and read `ctx.embedded`. " +
            "Read the whole source file with your tools, not an excerpt, and every file of the same \(kind) that it imports " +
            "(subcomponents, hooks, domain helpers, constants): reproduce every control, column, tab, toolbar, state, label and " +
            "number format they define. Keep the data it needs in `DB` functions named with your screen id. Do not shorten it " +
            "to a sample."
    }

    /// The host lays out the widgets and opens the modals that other runs write.
    private static func hostRules(_ hosted: [PlannedScreen]) -> String {
        var out = "\n\nThis screen is the HOST of the window. It lays out these screens, which other engineers write at the same " +
            "time, by calling `App.renderScreen(id)` for each and placing the returned element in the panel, tab or dialog " +
            "where the original puts it."
        // A separate statement: a long chain of + makes the Swift 6.0 type checker give up.
        out += " Give every panel that receives a widget a definite height (a grid or flex cell with `min-height:0` inside a " +
            "container that has a height) and let the returned element fill it (`height:100%`): a widget whose original CSS " +
            "sizes its body with `flex:1` collapses to 0 px, and its content is cut off, inside a panel of automatic height:\n"
        for item in hosted { out += "- \(item.id) — \(item.name) (\(item.route))\n" }
        out += "Reproduce the original arrangement as its layout code defines it (read that code with your tools: toolbar, " +
            "default panel layout and sizes, tab groups, which widgets share a tab strip, what is visible at start). A " +
            "docking library of the original is not available in the prototype: build the layout with CSS grid or flex and a " +
            "small tab strip, using the original class names and the loaded stylesheets. Do not re-implement a widget or copy " +
            "its markup. The screens under `/modals/` are opened with `App.modal({title, body: App.renderScreen(id)})` from " +
            "the control that opens them in the original (toolbar button, menu item, double click); do not place them in " +
            "the layout. The host registers with `embedded: false`, and the shell shows it at start."
        return out
    }

    /// What a sync adds when it writes a screen again.
    private static func updateRules(_ update: ScreenUpdate) -> String {
        var out = "\n\nThis is an UPDATE of a screen that already exists: the code changed after the prototype was last synced. "
        if !update.changed.isEmpty {
            out += "These source files changed since then; read them first:\n"
            for path in update.changed { out += "- \(path)\n" }
        }
        if !update.removed.isEmpty {
            out += "These source files no longer exist; drop what depended only on them:\n"
            for path in update.removed { out += "- \(path)\n" }
        }
        out += "The current prototype screen is `\(update.current)`: read it, and keep everything the changes do not touch as it is. " +
            "Write the complete screen again, not a patch. The shell, the styles and the sample data (`data.js`, the `DB` object) are NOT " +
            "rewritten by this update: use what they already provide, and when the changed code needs sample data or a field that `DB` " +
            "does not have, define it inside this screen's script instead of relying on a change to `data.js`."
        return out
    }

    /// Code mode: the isolated view of one component (REQ-007 criterion 4), written after the screens.
    static func componentSystem(language: String) -> String {
        craft + """


        You write ONE page of a prototype whose foundation and screens already exist: the isolated view of a source \
        component, `components/<name>.html` (the path is given). The page shows only that component, rendered with \
        simulated data, so a reviewer can look at it on its own and edit it like a screen. It lives one folder below \
        the prototype's root, so it loads the shared files with relative paths (`../styles.css`, `../data.js`, \
        `../app.js`, and the `../screens/<id>.js` scripts that build the component's markup); it does not call \
        `App.start()` and does not show the shell navigation. Render the component into `<main id="component">` with \
        the markup, class names and the `\(PrototypeFiles.componentMarker)` marker the screens use for it: reuse the \
        screen's rendering code where it is reachable (a function on `App` or `DB`, or the registered screen's \
        `render`), otherwise copy the component's markup from the screen into the page's own script. Show a short \
        caption with the component's source path above it. Do not edit other files.
        Answer with the JSON object: `summary` (one sentence) and `files` (exactly one file: path and full content).\(language)
        """
    }

    /// The isolated view to be written.
    struct ComponentView {
        /// The component's source file, relative to the project root.
        var component: String
        /// Where its page goes, relative to `site/`.
        var page: String
        /// The screens that render it.
        var screens: [PlannedScreen]
    }

    static func componentPrompt(plan: String, view: ComponentView, foundation: [PrototypeFiles.File], failure: String?) -> String {
        let component = view.component, page = view.page, screens = view.screens
        var out = "The plan of the whole prototype:\n\(plan)\n\nThe foundation files (the API you build on):\n"
        for file in foundation { out += "\n=== \(file.path) ===\n\(file.content)\n" }
        out += "\nWrite the isolated view of the component `\(component)` as `\(page)`."
        if screens.isEmpty {
            out += "\nNo screen script names it: read the component's source file with your tools and reproduce its markup, " +
                "class names and labels with the foundation's CSS classes."
        } else {
            out += "\nThe screens that render it (read their scripts with your tools and reuse their markup for the component):\n"
            for screen in screens { out += "- \(screen.name): screens/\(screen.id).js\n" }
        }
        out += "\nRead the component's source file `\(component)` with your tools as well, so the view shows the whole " +
            "component (every state its props or inputs allow) with plausible simulated data."
        if let failure { out += "\n\nYour previous answer was not usable:\n\(failure)" }
        return out
    }
}
