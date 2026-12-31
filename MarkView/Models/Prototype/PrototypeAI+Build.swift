import Foundation

extension PrototypeAI {
    /// What a build is asked to make and where.
    struct BuildOrder: Sendable {
        var folder: URL
        var brief: String
        var sources: [String]
        var mode: PrototypeFiles.Mode = .requirements
        var codeScope = CodeScope()
        var concurrency = 4
    }

    /// The first stage of a build: the plan, and what was known about the sources when it was made.
    private struct Planning {
        var plan: PrototypePlan
        /// Code mode: the files of the reconstruction scope.
        var inventory: PrototypeFiles.Inventory?
        var styleFilesInScope = false
    }

    /// Code mode: the components found in the written files and what could not be attributed or isolated.
    private struct Isolation {
        var components: [PrototypeFiles.Component] = []
        var gaps: [String] = []
        private var unattributed: [String] = []

        /// Only a component whose file is in the sources is linked; a marker the screen writers invented
        /// becomes a gap, reported once (REQ-007). The plan's own components were checked the same way.
        mutating func scan(_ workshop: UnitWorkshop, root: URL) {
            let found = PrototypeFiles.components(in: workshop.site, screens: screenRefs(workshop.plan.screens))
            components = found.filter { component in
                if PrototypeFiles.isSourceFile(root: root, path: component.path) { return true }
                if !unattributed.contains(component.path) {
                    unattributed.append(component.path)
                    gaps.append("Component \(component.path) marked in the files was not found in the sources")
                }
                return false
            }
        }
    }

    /// `PlannedScreen`s as the component scan reads them.
    static func screenRefs(_ screens: [PlannedScreen]) -> [PrototypeFiles.ScreenRef] {
        screens.map { PrototypeFiles.ScreenRef(id: $0.id, name: $0.name, components: $0.components) }
    }

    /// Builds the first versions into `site` in three stages: the plan (reads the requirements, or in code mode
    /// the implementation to reconstruct), the foundation (shell, styles, data, from the plan alone) and the
    /// screens (one run each, `concurrency` at a time). A screen that fails twice is reported in `failed`; the
    /// others stay. Cancelling stops every run. In `.code` mode `sources` are the implementation (empty: the
    /// whole project), `codeScope` lists the detected apps as hints, the result carries the known gaps, and a
    /// fourth stage writes the isolated view of every source component the plan or the files name (REQ-007);
    /// a component that cannot be isolated becomes a gap, not an error. Every run is read-only for the
    /// project: only `site` is written.
    static func build(_ order: BuildOrder, in context: RunContext) async throws -> Built {
        let site = PrototypeFiles.site(of: order.folder)
        let planning = try await planScreens(order, in: context)
        let plan = planning.plan
        let mode = order.mode

        let originals = await copyOriginalStyles(of: plan, mode: mode, site: site, in: context)
        var gaps = plan.gaps + originals.gaps
        if mode == .code, plan.styles.isEmpty, planning.styleFilesInScope {
            gaps.append("The sources hold stylesheets but the plan named none, so the prototype's design is written, not copied from the original.")
        }

        if mode == .requirements {
            return try await buildOnRuntime(folder: order.folder, plan: plan, concurrency: order.concurrency, in: context)
        }

        gaps += try await writeFoundation(of: plan, originals: originals, mode: mode, site: site, in: context)

        let workshop = UnitWorkshop(site: site, plan: plan, foundation: writtenFoundation(of: site), mode: mode,
                                    originalStyles: originals.stylesheets, readLog: PrototypeEmbedded.ReadLog())
        let failed = try await writeScreens(from: workshop, concurrency: order.concurrency, in: context)
        var isolation = Isolation()
        if mode == .code {
            isolation = try await isolateComponents(from: workshop, links: originals.links, failed: failed,
                                                    concurrency: order.concurrency, in: context)
            gaps += isolation.gaps
        }
        let built = plan.screens.map(\.name).filter { !failed.contains($0) }
        let coverage = measureCoverage(planning.inventory, mode: mode, workshop: workshop, failed: failed, in: context)
        if let coverage { gaps.append(coverage.sentence) }
        return Built(title: plan.title, summary: plan.summary, assumptions: plan.assumptions, screens: built, failed: failed,
                     gaps: gaps, components: isolation.components, coverage: coverage, themes: plan.themes,
                     defaultTheme: plan.defaultTheme,
                     baseline: mode == .code ? baselineInput(plan, failed: failed, inventory: planning.inventory) : nil)
    }

    /// The files every screen and component writer is shown.
    static func writtenFoundation(of site: URL) -> [PrototypeFiles.File] {
        PrototypeFiles.read(site: site).filter { ["app.js", "data.js", "styles.css"].contains($0.path) }
    }

    private static func planScreens(_ order: BuildOrder, in context: RunContext) async throws -> Planning {
        let root = context.root, mode = order.mode, stage = context.stage
        let reading = mode == .code ? "the code" : "the requirements"
        let steps = mode == .code ? 4 : 2

        stage(.phase("Step 1 of \(steps) · Reading \(reading) and planning the screens"))
        stage(.status("Reading \(reading)"))
        let system: String
        let prompt: String
        var styleFilesInScope = false
        var scopeInventory: PrototypeFiles.Inventory?
        if mode == .code {
            let inventory = PrototypeFiles.inventory(root: root, sources: order.sources)
            scopeInventory = inventory
            styleFilesInScope = inventory.entries.contains { ["css", "scss", "less"].contains(($0.path as NSString).pathExtension.lowercased()) }
            system = PrototypePrompts.codePlanSystem(language: context.language)
            prompt = PrototypePrompts.codePlanPrompt(brief: order.brief, sources: order.sources, scope: order.codeScope, inventory: inventory)
        } else {
            system = PrototypePrompts.planSystem(language: context.language)
            prompt = PrototypePrompts.planPrompt(brief: order.brief, sources: order.sources)
        }
        let ask = Ask(system: system, prompt: prompt, schema: PrototypeSchemas.planSchema, operation: .prototypePlan, reading: reading)
        let planned = try await call(ask, in: context.scoped(nil, status: true))
        let plan = try PrototypePlan(structured: planned.structured, mode: mode, sourceExists: { PrototypeFiles.isSourceFile(root: root, path: $0) })
        stage(.plan(title: plan.title, summary: plan.summary, assumptions: plan.assumptions, screens: plan.screens))
        return Planning(plan: plan, inventory: scopeInventory, styleFilesInScope: styleFilesInScope)
    }

    /// Code mode: the app's own stylesheets are copied as they are, not rewritten (BUG-050).
    private static func copyOriginalStyles(of plan: PrototypePlan, mode: PrototypeFiles.Mode, site: URL,
                                           in context: RunContext) async -> PrototypeStyles.Copied {
        guard mode == .code, !plan.styles.isEmpty else { return PrototypeStyles.Copied() }
        context.stage(.step("Copying the original stylesheets"))
        let listed = plan.styles, root = context.root
        let originals = await Task.detached { PrototypeStyles.copy(styles: listed, root: root, site: site) }.value
        context.stage(.log("Copied \(originals.stylesheets.count) stylesheet\(originals.stylesheets.count == 1 ? "" : "s") and " +
                           "\(originals.assets.count) font\(originals.assets.count == 1 ? "" : "s") and image\(originals.assets.count == 1 ? "" : "s")"))
        return originals
    }

    /// Code mode: the shell, the styles and the sample data, written at once and saved together. Returns the gaps found.
    private static func writeFoundation(of plan: PrototypePlan, originals: PrototypeStyles.Copied, mode: PrototypeFiles.Mode,
                                        site: URL, in context: RunContext) async throws -> [String] {
        let stage = context.stage, language = context.language
        stage(.phase("Step 2 of 4 · Building the shell, styles and sample data (three parts at once)"))
        stage(.status("Writing the shell, the styles and the data"))
        let hasWidgets = mode == .code && plan.screens.contains(where: \.embedded)
        let source = FoundationSource(plan: plan, mode: mode, originalStyles: originals.stylesheets)
        async let shell = foundationPart(FoundationPart(system: PrototypePrompts.shellSystem(language: language, widgets: hasWidgets, ownsStructure: true),
                                                        label: "shell", allowed: ["index.html", "app.js"], required: ["index.html", "app.js"]),
                                         of: source, in: context.scoped("Shell"))
        async let styles = foundationPart(FoundationPart(system: PrototypePrompts.stylesSystem(language: language, originals: !originals.stylesheets.isEmpty, ownsStructure: true),
                                                         label: "styles", allowed: ["styles.css"], required: ["styles.css"]),
                                          of: source, in: context.scoped("Styles"))
        async let data = foundationPart(FoundationPart(system: PrototypePrompts.dataSystem(language: language),
                                                       label: "data", allowed: ["data.js"], required: ["data.js"]),
                                        of: source, in: context.scoped("Data"))
        var shellChange = try await shell
        let stylesChange = try await styles
        let dataChange = try await data
        var gaps = linkShell(&shellChange, plan: plan, links: originals.links)
        stage(.step("Saving the foundation"))
        try PrototypeFiles.apply(PrototypeFiles.Change(files: shellChange.files + stylesChange.files + dataChange.files), to: site)
        // The page structure is MarkView's, not the shell writers' (BUG-060); written before the baseline, so it is part of the build.
        if try PrototypeShellStructure.ensure(site: site) == .unlinkable {
            gaps.append("index.html has no place for the page structure (no styles.css link and no head), so a widget that fills its box may collapse.")
        }
        stage(.milestone("The shell, navigation and sample data for \(plan.screens.count) screens; the screens follow."))
        return gaps
    }

    /// Adds the screen scripts and the original stylesheets to the shell's `index.html`.
    private static func linkShell(_ shell: inout PrototypeFiles.Change, plan: PrototypePlan, links: [String]) -> [String] {
        var gaps: [String] = []
        for index in shell.files.indices where shell.files[index].path == "index.html" {
            shell.files[index].content = PrototypeFiles.insertScreenScripts(into: shell.files[index].content,
                                                                            ids: plan.screens.map(\.id)) ?? shell.files[index].content
            if let linked = PrototypeStyles.insertLinks(into: shell.files[index].content, hrefs: links) {
                shell.files[index].content = linked
            } else {
                gaps.append("index.html has no place for the original stylesheets (no styles.css link and no head); they are copied but not loaded.")
            }
        }
        return gaps
    }

    /// Writes every planned screen and returns the names of those that failed.
    private static func writeScreens(from workshop: UnitWorkshop, concurrency: Int, in context: RunContext) async throws -> [String] {
        let stage = context.stage, screens = workshop.plan.screens
        stage(.phase("Step 3 of \(workshop.mode == .code ? 4 : 2) · Writing the screens"))
        var failed: [String] = []
        for screen in screens { stage(.screen(id: screen.id, state: .queued)) }
        try await sideBySide(screens, concurrency: concurrency, work: { screen in
            stage(.screen(id: screen.id, state: .writing))
            try await buildScreen(screen, from: workshop, in: context.scoped(screen.name))
        }, done: { screen, problem in
            if let problem {
                failed.append(screen.name)
                stage(.screen(id: screen.id, state: .failed(problem)))
            } else {
                stage(.screen(id: screen.id, state: .done))
                stage(.written)
            }
        })
        return failed
    }

    private static func isolateComponents(from workshop: UnitWorkshop, links: [String], failed: [String], concurrency: Int,
                                          in context: RunContext) async throws -> Isolation {
        let stage = context.stage
        stage(.phase("Step 4 of 4 · Isolating the source components"))
        var isolation = Isolation()
        isolation.scan(workshop, root: context.root)
        let components = isolation.components
        if components.isEmpty {
            stage(.step("No source component could be attributed to a source file; nothing to isolate"))
            isolation.gaps.append("No component could be attributed to a source file")
            return isolation
        }
        for component in components { stage(.component(path: component.path, state: .queued)) }
        // A component that is a widget or modal screen needs no assistant: its page mounts that screen alone.
        let direct = embeddedScreens(workshop.plan.screens.filter { !failed.contains($0.name) })
        var written = 0
        for component in components {
            guard let screen = direct[component.path] else { continue }
            stage(.component(path: component.path, state: .writing))
            do {
                try mountComponent(component.path, on: screen, links: links, site: workshop.site)
                written += 1
                stage(.component(path: component.path, state: .done))
            } catch {
                isolation.gaps.append("Could not isolate component \(component.path): \(error.localizedDescription)")
                stage(.component(path: component.path, state: .failed(error.localizedDescription)))
            }
        }
        if written > 0 { stage(.log("Wrote \(written) isolated page\(written == 1 ? "" : "s") for widgets and modals without the assistant")) }
        let remaining = components.filter { direct[$0.path] == nil }
        if !remaining.isEmpty { stage(.status("Writing the isolated component views")) }
        try await sideBySide(remaining, concurrency: concurrency, work: { component in
            stage(.component(path: component.path, state: .writing))
            try await buildComponent(component, from: workshop, in: context.scoped(component.label))
        }, done: { component, problem in
            if let problem {
                isolation.gaps.append("Could not isolate component \(component.path): \(problem)")
                stage(.component(path: component.path, state: .failed(problem)))
            } else {
                stage(.component(path: component.path, state: .done))
            }
        })
        // Scanned again: the pages that were written are now linked from the components.
        isolation.scan(workshop, root: context.root)
        return isolation
    }

    /// The widget or modal screen that reproduces each component path: the first one that names it.
    static func embeddedScreens(_ screens: [PlannedScreen]) -> [String: PlannedScreen] {
        var direct: [String: PlannedScreen] = [:]
        for screen in screens where screen.embedded {
            for path in screen.components where direct[path] == nil { direct[path] = screen }
        }
        return direct
    }

    /// Writes the isolated page of a component that is itself a screen.
    static func mountComponent(_ path: String, on screen: PlannedScreen, links: [String], site: URL) throws {
        let wanted = PrototypeFiles.componentPage(for: path)
        let page = PrototypeEmbedded.page(screenID: screen.id, name: screen.name, componentPath: path, links: links)
        try PrototypeFiles.apply(PrototypeFiles.Change(files: [PrototypeFiles.File(path: wanted, content: page)]), to: site)
    }

    /// What the build reproduced of the source, from what the plan names and the writers read (BUG-050).
    private static func measureCoverage(_ inventory: PrototypeFiles.Inventory?, mode: PrototypeFiles.Mode, workshop: UnitWorkshop,
                                        failed: [String], in context: RunContext) -> PrototypeEmbedded.Coverage? {
        guard mode == .code, let inventory,
              let coverage = PrototypeEmbedded.coverage(inventory: inventory,
                                                        screens: workshop.plan.screens.filter { !failed.contains($0.name) },
                                                        read: workshop.readLog?.all ?? [])
        else { return nil }
        context.stage(.milestone(coverage.sentence))
        return coverage
    }

    private static func baselineInput(_ plan: PrototypePlan, failed: [String], inventory: PrototypeFiles.Inventory?) -> Built.BaselineInput {
        Built.BaselineInput(plan: plan.json, styles: plan.styles,
                            screens: plan.screens.filter { !failed.contains($0.name) }
                                .map { (id: $0.id, name: $0.name, sources: $0.evidence + $0.components) },
                            scope: inventory?.entries.map(\.path) ?? [])
    }
}
