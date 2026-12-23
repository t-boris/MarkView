import Foundation

/// The prompts of the parts every screen builds on: the data backend, the shell, the stylesheet and the seed records.
extension PrototypePrompts {
    /// The data contract both foundation parts rely on, so they can be written at the same time.
    private static let dataContract = """
    The `DB` contract (generic, so the shell and the screens can be written without seeing data.js): \
    `DB.list(entity, {q, filter, sort, dir, page, pageSize})` returns `{items, total, page, pageSize}`; \
    `DB.get(entity, id)`; `DB.create(entity, record)`; `DB.update(entity, id, patch)`; `DB.remove(entity, id)`; \
    `DB.reset()`; `DB.user` helpers are not part of it. `entity` is the entity's `name` exactly as in the plan. \
    Domain functions (metrics, status changes, rules) are extra functions on `DB` with clear names.
    """

    static func dataSystem(language: String) -> String {
        craft + """


        You write data.js, the fake backend of the prototype. The shell and the screens are written at the same time by \
        other engineers, so follow this contract exactly. \(dataContract)
        data.js defines the global `DB`: the entities of the plan with realistic seed data (compact: 6 to 12 records per \
        entity, long and short values, every status represented, dates relative to now), the generic functions above, and \
        the domain functions the plan's rules and screens need. State is kept in memory and in localStorage; \
        `DB.reset()` restores the seed. Enforce the rules of the plan (validation, status changes, permissions by role \
        where the plan says so). Keep the file under 60 KB.
        Answer with the JSON object: `summary` (one sentence) and `files` (exactly one file: data.js).\(language)
        """
    }

    /// The shell contract both shell parts share: the markup/script part and the stylesheet part
    /// are written at the same time, so each must know exactly what the other provides.
    private static let shellContract = """
    The shell is split between engineers working at the same time: one writes index.html and app.js, \
    another writes styles.css, and the screens are written afterwards. \(classContract) index.html and app.js use \
    exactly these class names and define no styles of their own beyond `App.addStyles`.
    """

    /// The classes styles.css provides, for every shell.
    private static let classContract = """
    styles.css provides the design \
    system — tokens as CSS variables and classes for the layout shell (`app-header`, `app-nav`, \
    `app-main`), buttons (`btn`, `btn-primary`, `btn-ghost`, `btn-danger`), cards (`card`, \
    `card-header`, `card-body`), tables (`table`), forms and fields with error text (`form`, `field`, \
    `input`, `select`, `field-error`), badges (`badge`, with status modifiers), tabs (`tabs`, `tab`, \
    `is-active`), toolbars (`toolbar`), modals (`modal`, `modal-card`, `modal-actions`), toasts \
    (`toast`, with kind modifiers), skeleton loading (`skeleton`), empty states (`empty`) and \
    pagination (`pagination`).
    """

    /// What the shell must also provide when the plan has widget and modal screens that a host screen lays out (BUG-050).
    static let embeddedShellContract = """
    This plan has widget and modal screens (`embedded` true in the plan; the host screen's `hosts` lists them). A host \
    renders them; nobody navigates to them. So: `App.plan` carries `embedded` and `hosts` for every screen. The \
    navigation lists only screens whose `embedded` is false, and when exactly one such screen exists the shell shows \
    no navigation list, only a thin toolbar with the Prototype menu, and that screen fills the rest of the window \
    (`app-main` without padding, full height, no page scroll). `App.register` accepts `embedded: true`. \
    `App.renderScreen(id, extra)` renders a registered screen into a new element and returns it, always an element \
    (a string returned by `render` is wrapped): `ctx` is the one of a routed screen with `params: {}`, `query: {}` and \
    `embedded: true` plus the keys of `extra`. It works before and without `App.start()`, never throws, and returns \
    a panel saying that the widget is still being built, or failed, when the screen is not registered or its `render` \
    throws. Visiting the route of an embedded screen shows it alone in `app-main` through the same call. \
    The box that holds a widget in a host (a panel body) is a flex or grid cell with `min-height:0` inside a box that has \
    a definite height, and the element `App.renderScreen` returns fills it: a widget whose own CSS sizes its body with \
    `flex:1` or `height:100%` collapses to 0 px, and its content is cut off, inside a box of automatic height. \
    `App.modal({title, body, actions})` accepts an element or an HTML string as `body`.
    """

    /// `ownsStructure`: MarkView writes the page structure (a prototype from code, BUG-060), so the writers are told it is not theirs.
    static func shellSystem(language: String, widgets: Bool = false, ownsStructure: Bool = false) -> String {
        craft + """


        You write the markup and the script of the prototype's shell: the files every screen builds on. \
        The data backend (data.js), the stylesheet (styles.css) and the screens are written at the same \
        time by other engineers, using only what you document, so the API must be complete and exact. \
        \(dataContract) \(shellContract) \(ownsStructure ? PrototypeShellStructure.contract + " " : "")Write only index.html and app.js — not styles.css, not data.js, \
        not any screen.
        Write these files:
        - index.html: `<div id="app"></div>`, `<link rel="stylesheet" href="styles.css">`, then the scripts `data.js` and \
        `app.js`, then the exact comment `<!--SCREENS-->` on its own line (the screen scripts are inserted there), then \
        `<script>App.start()</script>`. No inline styles or other scripts.
        - app.js: the global `App`. It starts with a header comment documenting the API for the screen authors, then \
        provides: `App.register({id, route, title, render(ctx)})` where route may have `:params` and `render` returns an \
        element or an HTML string (`ctx` has `params`, `query`, `user`, `proto`); a hash router with Back support and an \
        unknown-route redirect to the first screen; the shell (header and navigation built from the plan's screens, the \
        current screen highlighted); `App.h(tag, attrs, ...children)` for building elements; `App.navigate(path)`; \
        `App.toast(message, kind)`; `App.modal({title, body, actions})`; `App.confirm(message)` returning a promise; \
        `App.addStyles(css)`; `App.user()` and `App.can(permission)` with a "Signed in as" switch for the roles of the \
        plan; `App.load(fn)` that shows the skeleton for about 350 ms before rendering. The toolbar "Prototype" menu has \
        "Force empty state", "Force error state" (both exposed as `ctx.proto.empty` and `ctx.proto.error`, and \
        `App.load` shows the error card with Retry when it is on) and "Reset demo data" (calls `DB.reset()`). A route \
        whose screen is not registered (yet) shows the panel "This screen is still being built." The screens of the \
        plan are listed in `App.plan` (id, name, route) for the navigation. \(widgets ? embeddedShellContract + " " : "")Keep app.js under 60 KB.
        Answer with the JSON object: `summary` (one sentence) and `files` (exactly two files: index.html and app.js).\(language)
        """
    }

    static func stylesSystem(language: String, originals: Bool = false, ownsStructure: Bool = false) -> String {
        if originals { return stylesBridgeSystem(language: language, ownsStructure: ownsStructure) }
        return craft + """


        You write styles.css, the design system of the prototype. The markup and script (index.html, app.js), the data \
        backend and the screens are written at the same time by other engineers, so the class names are fixed and you \
        must provide all of them. \(shellContract) \(ownsStructure ? PrototypeShellStructure.contract + " " : "")Write only styles.css.
        styles.css holds the design tokens as CSS variables (colours, typography, spacing, radii, shadows), a reset, the \
        layout shell, and every class listed above in a light and a dark variant where the plan asks for one, plus \
        focus-visible and disabled states and a responsive layout down to a narrow window. Screens use these classes and \
        add only their own small rules through `App.addStyles`. Keep the file under 20 KB and write no JavaScript and no \
        HTML.
        Answer with the JSON object: `summary` (one sentence) and `files` (exactly one file: styles.css).\(language)
        """
    }

    /// Requirements mode (BUG-056): styles.css for the shell MarkView writes itself, while the seed and the screens are written.
    static func runtimeStylesSystem(language: String) -> String {
        craft + """


        You write styles.css, the design system of the prototype. The shell (index.html, app.js) and the data runtime are \
        MarkView's own and already exist; the sample data and the screens are written at the same time by other engineers, \
        so the class names are fixed and you must provide all of them. \(classContract) The shell builds this markup:
        \(PrototypeRuntime.shellMarkup)
        styles.css holds the design tokens as CSS variables (colours, typography, spacing, radii, shadows), a reset, the \
        shell above, and every class listed in a light and a dark variant where the plan asks for one, plus focus-visible \
        and disabled states, status modifiers for `badge` that fit the plan's statuses, and a responsive layout down to a \
        narrow window. Screens use these classes and add only their own small rules through `App.addStyles`. Keep the \
        file under 20 KB and write no JavaScript and no HTML. Do not read any file: the plan is all you need.
        Answer with the JSON object: `summary` (one sentence) and `files` (exactly one file: styles.css).\(language)
        """
    }

    /// Requirements mode (BUG-056): seed.js, the records the built-in `DB` starts with.
    static func seedSystem(language: String) -> String {
        craft + """


        You write seed.js, the sample records of the prototype. The data runtime (data.js, the global `DB`) is MarkView's \
        own and already exists; the screens are written at the same time by other engineers who know only the plan, so \
        every name must be the plan's exactly.
        seed.js is one statement: `DB.seed({ "<entity name>": [ { … }, … ], … });` with every entity of the plan under its \
        `name` exactly. Each record has a short string `id` (such as "t-104") and the plan's fields, each named as the plan \
        writes it before any type or note (`priority (Low/Medium/High)` gives `priority`). A field that refers to another \
        record holds that record's `id`. Write 5 to 8 records per entity: realistic and varied, long and short values, \
        every status and option of the plan represented, consistent references. Dates are `DB.days(n)` (an ISO date-time \
        n days from today, negative for the past) or `DB.days(n, hour)`, never fixed dates. Only data and `DB.days` calls: \
        no functions, no other statements. Keep the file under 30 KB. Do not read any file: the plan is all you need.
        Answer with the JSON object: `summary` (one sentence) and `files` (exactly one file: seed.js).\(language)
        """
    }

    /// Requirements mode (BUG-056): what a screen writer must know about the parts written at the same time.
    static let runtimeScreenNote = """
    app.js and data.js are MarkView's runtime; their documented API is above and is all there is. styles.css (the classes \
    the app.js header lists) and seed.js (the records: every entity of the plan under its exact name, fields named exactly \
    as the plan writes them, string ids, references by id) are written at the same time as your screen: do not look for \
    them, rely on the plan's names, and render a missing field or reference gracefully. The domain rules your screen \
    needs (validation, status changes, totals, permissions with `App.allow`) belong in your own file. Wrap every list and \
    detail load in `App.load`, so loading and the forced error state work, and show `App.empty` for an empty result.
    """

    /// styles.css when the app's own stylesheets are loaded before it (BUG-050): only the bridge, not a design system.
    private static func stylesBridgeSystem(language: String, ownsStructure: Bool) -> String {
        craft + """


        You write styles.css, the small bridge between the prototype's shell and the app's own stylesheets, which are \
        already copied into the prototype and loaded before styles.css. The markup and script (index.html, app.js), the \
        data backend and the screens are written at the same time by other engineers, so the class names are fixed. \
        \(shellContract) \(ownsStructure ? PrototypeShellStructure.contract + " " : "")Write only styles.css.
        Do not write a design system and do not restyle anything the original stylesheets already style. Read their custom \
        properties, fonts and class names with your tools and write only what the original does not define for the \
        classes above: the layout shell (`app-header`, `app-nav`, `app-main`; a full-window `app-main` when the shell \
        has no navigation), toasts, skeleton loading, empty states, the Prototype menu and a modal frame that matches the \
        original's dialogs, each built from the original's own variables (`var(--…)`) so it blends in. Keep the file \
        under 8 KB and write no JavaScript and no HTML.
        Answer with the JSON object: `summary` (one sentence) and `files` (exactly one file: styles.css).\(language)
        """
    }

    /// Code mode, when the app's own stylesheets were copied (BUG-050): what the writers must know about them.
    static func originalStylesNote(_ styles: [String]) -> String {
        guard !styles.isEmpty else { return "" }
        return "The original stylesheets are already copied into the prototype unchanged and index.html links them before styles.css " +
            "(project paths: \(styles.joined(separator: ", "))). Do not copy, restate or restyle them; read them with your tools and " +
            "use their class names, custom properties and fonts in the markup. styles.css only adds what they lack for the " +
            "prototype's own controls (the Prototype menu, toasts, skeletons, the shell around the screens), and is short."
    }

    static func foundationPrompt(plan: String, failure: String?, mode: PrototypeFiles.Mode = .requirements,
                                 originalStyles: [String] = []) -> String {
        var out = "The plan of the prototype:\n\(plan)"
        if mode == .code {
            out += "\n\nThis prototype reconstructs an existing interface; the plan's `evidence` lists its source files. Read the " +
                "stylesheets, layout templates and navigation among them with your tools and reproduce the original design " +
                "tokens (colours, fonts, spacing, radii), shell layout and navigation instead of inventing a design system. " +
                "The entities and the seed data mirror what the code renders; what the original gets from a backend or " +
                "native APIs is simulated. " + componentRule
            let note = originalStylesNote(originalStyles)
            if !note.isEmpty { out += "\n\n" + note }
        }
        if let failure { out += "\n\nYour previous answer was not usable:\n\(failure)\nWrite the files again, complete." }
        return out
    }
}
