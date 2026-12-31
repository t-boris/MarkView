import Foundation

extension PrototypeAI {
    /// What the parts of one foundation are written from.
    struct FoundationSource: Sendable {
        var plan: PrototypePlan
        var mode: PrototypeFiles.Mode
        var originalStyles: [String] = []
    }

    /// One part of the foundation: `allowed` are the files it may write, `required` must be there.
    struct FoundationPart: Sendable {
        var system: String
        var label: String
        var allowed: Set<String>
        var required: [String]
    }

    /// A part written beside the screens on the runtime: one file.
    private struct RuntimePart: Sendable {
        var label: String
        var name: String
        var file: String
        var system: String
    }

    /// What the screen and component writers of one build or sync share.
    struct UnitWorkshop: Sendable {
        var site: URL
        var plan: PrototypePlan
        var foundation: [PrototypeFiles.File]
        var mode: PrototypeFiles.Mode
        var originalStyles: [String] = []
        var readLog: PrototypeEmbedded.ReadLog?
        var note: String?
    }

    /// Requirements mode (BUG-056): MarkView writes the shell and the data runtime itself, then the styles, the sample
    /// records and the screens are written at the same time. No answer carries a runtime, so none comes near the output
    /// limit, and the screens start right after the plan instead of after the slowest foundation part. A screen sees the
    /// documented API, not the files. Styles or records that fail twice leave their placeholder and become a gap: the
    /// prototype still runs, and a revision can write them.
    static func buildOnRuntime(folder: URL, plan: PrototypePlan, concurrency: Int, in context: RunContext) async throws -> Built {
        let site = PrototypeFiles.site(of: folder), stage = context.stage
        let object = (try? JSONSerialization.jsonObject(with: Data(plan.json.utf8))) as? [String: Any]
        let roles = PrototypeRuntime.roleNames(object?["roles"] as? [String] ?? [])
        stage(.step("Writing the prototype shell and data runtime"))
        try PrototypeFiles.apply(PrototypeFiles.Change(files: PrototypeRuntime.files(plan: plan, key: folder.lastPathComponent, roles: roles)),
                                 to: site)
        stage(.milestone("The shell and navigation for \(plan.screens.count) screens; the styles, sample data and screens follow."))

        stage(.phase("Step 2 of 2 · Writing the styles, the sample data and the screens at once"))
        stage(.status("Writing the styles, the sample data and the screens"))
        // Each part is saved as soon as it is written, so the preview fills in while the screens are still being written.
        async let styles = runtimePart(RuntimePart(label: "styles", name: "Styles", file: "styles.css",
                                                   system: PrototypePrompts.runtimeStylesSystem(language: context.language)),
                                       site: site, plan: plan, in: context)
        async let seed = runtimePart(RuntimePart(label: "seed", name: "Data", file: "seed.js",
                                                 system: PrototypePrompts.seedSystem(language: context.language)),
                                     site: site, plan: plan, in: context)

        let workshop = UnitWorkshop(site: site, plan: plan, foundation: PrototypeRuntime.apiFiles, mode: .requirements,
                                    note: PrototypePrompts.runtimeScreenNote)
        var failed: [String] = []
        for screen in plan.screens { stage(.screen(id: screen.id, state: .queued)) }
        try await sideBySide(plan.screens, concurrency: concurrency, work: { screen in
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
        let gaps = [await styles, await seed].compactMap { $0 }
        try Task.checkCancellation()
        return Built(title: plan.title, summary: plan.summary, assumptions: plan.assumptions,
                     screens: plan.screens.map(\.name).filter { !failed.contains($0) }, failed: failed, gaps: gaps,
                     components: [], coverage: nil, themes: plan.themes, defaultTheme: plan.defaultTheme, baseline: nil)
    }

    /// One part written beside the screens on the runtime: nil when it was saved, else the gap to report.
    private static func runtimePart(_ part: RuntimePart, site: URL, plan: PrototypePlan, in context: RunContext) async -> String? {
        let file = part.file, stage = context.stage
        do {
            let change = try await foundationPart(FoundationPart(system: part.system, label: part.label, allowed: [file], required: [file]),
                                                  of: FoundationSource(plan: plan, mode: .requirements), in: context.scoped(part.name))
            try PrototypeFiles.apply(change, to: site)
            stage(.log("Saved \(file)"))
            stage(.written)
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            stage(.log("\(file) could not be written: \(error.localizedDescription)"))
            return "\(file) could not be written (\(error.localizedDescription)); the prototype uses its placeholder. Ask for it again in a revision."
        }
    }

    /// One part of the foundation: the answer is tried twice. A shell answer must also contain the `<!--SCREENS-->` line.
    static func foundationPart(_ part: FoundationPart, of source: FoundationSource, in context: RunContext) async throws -> PrototypeFiles.Change {
        var failure: String?
        for attempt in 0..<2 {
            let prompt = PrototypePrompts.foundationPrompt(plan: source.plan.json, failure: failure, mode: source.mode,
                                                           originalStyles: source.originalStyles)
            var change = try await generatedFiles(FileRequest(system: part.system, prompt: prompt, paths: part.required,
                                                              operation: .prototypeFoundation, detail: part.label, effort: "low"),
                                                  in: context)
            change.files = change.files.filter { part.allowed.contains($0.path) }
            guard let problem = foundationProblem(change, required: part.required) else { return change }
            failure = problem
            if attempt == 1 { throw PrototypeFiles.Failure.edits([problem]) }
        }
        throw PrototypeFiles.Failure.edits([failure ?? "The foundation could not be written."])
    }

    /// Why a foundation answer cannot be used, or nil.
    private static func foundationProblem(_ change: PrototypeFiles.Change, required: [String]) -> String? {
        let missing = required.filter { name in !change.files.contains { $0.path == name } }
        if !missing.isEmpty {
            return "These files are required: \(missing.joined(separator: ", "))."
        } else if let html = change.files.first(where: { $0.path == "index.html" })?.content,
                  PrototypeFiles.insertScreenScripts(into: html, ids: []) == nil {
            return "index.html lacks the line <!--SCREENS--> where the screen scripts go."
        } else if let seed = change.files.first(where: { $0.path == "seed.js" })?.content {
            return PrototypeRuntime.seedProblem(seed)
        }
        return nil
    }

    /// One screen: a run that answers with `screens/<id>.js`; the answer is tried twice. `update` is set when a sync writes it again.
    static func buildScreen(_ screen: PlannedScreen, update: ScreenUpdate? = nil, from workshop: UnitWorkshop,
                            in context: RunContext) async throws {
        let plan = workshop.plan, mode = workshop.mode, stage = context.stage
        let hosted = screen.hosts.compactMap { id in plan.screens.first { $0.id == id } }
        let wanted = "screens/\(screen.id).js"
        var failure: String?
        var effort = mode == .code
            ? PrototypePrompts.screenEffort(screen, sourceBytes: PrototypePrompts.evidenceBytes(screen, root: context.root)) : "low"
        for attempt in 0..<2 {
            let options = PrototypePrompts.ScreenOptions(mode: mode, originalStyles: workshop.originalStyles,
                                                         hosted: hosted, update: update, note: workshop.note)
            let prompt = PrototypePrompts.screenPrompt(plan: plan.json, screen: screen, foundation: workshop.foundation,
                                                       failure: failure, options: options)
            let change = try await generatedFiles(FileRequest(system: PrototypePrompts.screenSystem(language: context.language),
                                                              prompt: prompt, paths: [wanted], operation: .prototypeScreen, detail: screen.id,
                                                              effort: effort, readLog: workshop.readLog),
                                                  in: context)
            guard let file = change.files.first(where: { (try? PrototypeFiles.validate(path: $0.path)) == wanted }) else {
                let problem = "The answer must contain exactly one file, \(wanted)."
                failure = problem
                if attempt == 1 { throw PrototypeFiles.Failure.edits([problem]) }
                continue
            }
            // A comment that says "not implemented", or a file that never registers the screen, is not an answer (BUG-053):
            // the second try gets the reason and more effort, and a screen that is still a stub is reported as failed.
            if let problem = PrototypeAudit.stubProblem(id: screen.id, content: file.content) {
                let reason = "\(wanted) is not a finished screen: \(problem). Write the complete screen with everything the plan lists for it."
                failure = reason
                if effort == "low" { effort = "medium" }
                if attempt == 1 { throw PrototypeFiles.Failure.edits([reason]) }
                stage(.log("\(wanted) was a stub (\(problem)); asking again"))
                continue
            }
            // A loader that clears its own container shows nothing and throws nothing (BUG-062): the first answer is sent back with
            // the reason; the second is saved as it is, because the check is a text scan and the preview check has the last word.
            if let problem = PrototypeAudit.loadProblem(id: screen.id, content: file.content) {
                if attempt == 0 {
                    failure = "\(wanted) would stay empty: \(problem)"
                    stage(.log("\(wanted) would stay empty; asking again"))
                    continue
                }
                stage(.log("\(wanted) still looks like it would stay empty; the preview check will say"))
            }
            stage(.log("Saving \(wanted)"))
            try PrototypeFiles.apply(PrototypeFiles.Change(files: [PrototypeFiles.File(path: wanted, content: file.content)]),
                                     to: workshop.site)
            return
        }
    }

    /// The isolated view of one component, `components/<slug>.html`; the answer is tried twice (code mode, REQ-007).
    static func buildComponent(_ component: PrototypeFiles.Component, from workshop: UnitWorkshop, in context: RunContext) async throws {
        let wanted = PrototypeFiles.componentPage(for: component.path)
        let slug = ((wanted as NSString).lastPathComponent as NSString).deletingPathExtension
        let screens = workshop.plan.screens.filter { component.screens.contains($0.name) }
        var failure: String?
        for attempt in 0..<2 {
            let view = PrototypePrompts.ComponentView(component: component.path, page: wanted, screens: screens)
            let prompt = PrototypePrompts.componentPrompt(plan: workshop.plan.json, view: view, foundation: workshop.foundation,
                                                          failure: failure)
            let change = try await generatedFiles(FileRequest(system: PrototypePrompts.componentSystem(language: context.language),
                                                              prompt: prompt, paths: [wanted], operation: .prototypeComponent, detail: slug,
                                                              effort: "low", reading: "the code", readLog: workshop.readLog),
                                                  in: context)
            guard let file = change.files.first(where: { (try? PrototypeFiles.validate(path: $0.path)) == wanted }) else {
                let problem = "The answer must contain exactly one file, \(wanted)."
                failure = problem
                if attempt == 1 { throw PrototypeFiles.Failure.edits([problem]) }
                continue
            }
            context.stage(.log("Saving \(wanted)"))
            try PrototypeFiles.apply(PrototypeFiles.Change(files: [PrototypeFiles.File(path: wanted, content: file.content)]),
                                     to: workshop.site)
            return
        }
    }
}
