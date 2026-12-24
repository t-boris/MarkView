import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension PrototypeAI {
    /// What an incremental sync found out of date: the baseline it compares with and the units whose sources changed.
    struct Outdated: Sendable {
        var baseline: PrototypeBaseline.Record
        var units: [PrototypeBaseline.UnitStatus]
    }

    private struct ChangedScreen: Sendable {
        var screen: PlannedScreen
        var update: ScreenUpdate
    }

    /// Reconstructs a code-mode prototype again from the current sources, for "Sync from code" (REQ-006,
    /// DEC-005): the same build as creation with the manifest's sources and brief and the scope given. The
    /// live `site` is replaced; the caller must hold it as `versions/v<manifest.version>` (every accepted
    /// version is), and on any failure or cancellation that version is restored, so the prototype is never
    /// left half built. The caller records the result as a new version; earlier versions stay restorable.
    static func sync(folder: URL, manifest: PrototypeFiles.Manifest, codeScope: CodeScope, concurrency: Int = 4,
                     in context: RunContext) async throws -> Built {
        try requireSavedVersion(of: folder, manifest: manifest, otherwise: "build it first")
        let fm = FileManager.default
        let site = PrototypeFiles.site(of: folder)
        context.stage(.step("Clearing the previous files (kept as v\(manifest.version))"))
        if fm.fileExists(atPath: site.path) {
            do {
                try fm.removeItem(at: site)
            } catch {
                // The build goes on and writes over what could not be removed.
                AppLog.workspace.error("Prototype sync could not clear the previous files: \(error.localizedDescription, privacy: .private)")
            }
        }
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        do {
            let order = BuildOrder(folder: folder, brief: manifest.brief, sources: manifest.sources, mode: .code,
                                   codeScope: codeScope, concurrency: concurrency)
            return try await build(order, in: context)
        } catch {
            restorePrevious(of: folder, version: manifest.version)
            throw error
        }
    }

    /// Both syncs need a code-mode prototype whose live version is saved.
    private static func requireSavedVersion(of folder: URL, manifest: PrototypeFiles.Manifest, otherwise advice: String) throws {
        guard manifest.mode == .code else { throw PrototypeFiles.Failure.edits(["Only a prototype reconstructed from code can be synced from it."]) }
        let previous = PrototypeFiles.versionFolder(of: folder, manifest.version)
        guard manifest.version > 0, FileManager.default.fileExists(atPath: previous.path) else {
            throw PrototypeFiles.Failure.edits(["The prototype has no saved version to sync from; \(advice)."])
        }
    }

    /// Puts the saved version back after a failed sync; the caller rethrows the sync's own error.
    private static func restorePrevious(of folder: URL, version: Int) {
        do {
            try PrototypeFiles.restore(folder: folder, version: version)
        } catch {
            AppLog.workspace.error("Prototype v\(version) could not be restored after a failed sync: \(error.localizedDescription, privacy: .private)")
        }
    }

    private static func storedPlan(_ baseline: PrototypeBaseline.Record) throws -> PrototypePlan {
        guard let data = baseline.plan.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let plan = try? PrototypePlan(structured: object, mode: .code) else {
            throw PrototypeFiles.Failure.edits(["The plan stored with the baseline cannot be read; use Rebuild everything."])
        }
        return plan
    }

    /// Brings a code-mode prototype up to date with the code by rebuilding only the units whose source files changed (REQ-010,
    /// REQ-015): the plan stored with the baseline is reused, so the project is not planned again; the foundation files stay; each
    /// changed screen or component is written again by the same writers as a full build, told which files changed and where its
    /// current file is. The original stylesheets are copied again, which needs no assistant. A unit that cannot be rebuilt keeps its
    /// earlier file and is reported. On any other failure, or when stopped, the live version is restored, as in `sync`.
    static func syncChanged(folder: URL, manifest: PrototypeFiles.Manifest, outdated: Outdated, concurrency: Int = 4,
                            in context: RunContext) async throws -> Synced {
        try requireSavedVersion(of: folder, manifest: manifest, otherwise: "rebuild it first")
        let root = context.root, stage = context.stage
        let site = PrototypeFiles.site(of: folder)
        let plan = try storedPlan(outdated.baseline)
        var result = Synced(themes: plan.themes, defaultTheme: plan.defaultTheme)
        do {
            stage(.phase("Step 1 of 2 · Copying the original stylesheets"))
            var originals = PrototypeStyles.Copied()
            if !plan.styles.isEmpty {
                let listed = plan.styles
                originals = await Task.detached { PrototypeStyles.copy(styles: listed, root: root, site: site) }.value
                result.restyled = true
                result.gaps += originals.gaps
            }
            try Task.checkCancellation()

            let changedUnits = outdated.units.filter { $0.unit.kind != .foundation }
            let screens = changedScreens(changedUnits, plan: plan, site: site, root: root)
            let workshop = UnitWorkshop(site: site, plan: plan, foundation: writtenFoundation(of: site), mode: .code,
                                        originalStyles: originals.stylesheets, readLog: PrototypeEmbedded.ReadLog())
            stage(.phase("Step 2 of 2 · Writing the \(changedUnits.count) changed unit\(changedUnits.count == 1 ? "" : "s")"))
            try await rewriteScreens(screens, from: workshop, concurrency: concurrency, into: &result, in: context)

            let pages = mountChangedPages(changedUnits, manifest: manifest, links: originals.links, workshop: workshop, into: &result)
            try await rewritePages(pages, from: workshop, concurrency: concurrency, into: &result, in: context)

            // Nothing could be rebuilt: the version would be the old one again, so this is a failure, not a sync.
            if result.rewritten.isEmpty, !changedUnits.isEmpty {
                let count = changedUnits.count
                throw PrototypeFiles.Failure.edits(["None of the \(count) changed unit\(count == 1 ? "" : "s") could be rebuilt: " +
                                                    (result.failed.first.map { "\($0.name): \($0.reason)" } ?? "no reason was reported")])
            }
            let found = PrototypeFiles.components(in: site, screens: screenRefs(plan.screens))
            result.components = found.filter { PrototypeFiles.isSourceFile(root: root, path: $0.path) }
            return result
        } catch {
            restorePrevious(of: folder, version: manifest.version)
            throw error
        }
    }

    private static func changedScreens(_ units: [PrototypeBaseline.UnitStatus], plan: PrototypePlan, site: URL,
                                       root: URL) -> [ChangedScreen] {
        let siteRelative = relativePath(site, root: root)
        return units.compactMap { item in
            guard item.unit.kind == .screen, let screen = plan.screens.first(where: { $0.id == item.unit.id }) else { return nil }
            let removed = item.unit.sources.filter { !PrototypeFiles.isSourceFile(root: root, path: $0) }
            return ChangedScreen(screen: screen, update: ScreenUpdate(changed: item.changedSources.filter { !removed.contains($0) },
                                                                      removed: removed, current: "\(siteRelative)/screens/\(screen.id).js"))
        }
    }

    private static func rewriteScreens(_ screens: [ChangedScreen], from workshop: UnitWorkshop, concurrency: Int,
                                       into result: inout Synced, in context: RunContext) async throws {
        let stage = context.stage
        for item in screens { stage(.screen(id: item.screen.id, state: .queued)) }
        try await sideBySide(screens, concurrency: concurrency, work: { item in
            stage(.screen(id: item.screen.id, state: .writing))
            try await buildScreen(item.screen, update: item.update, from: workshop, in: context.scoped(item.screen.name))
        }, done: { item, problem in
            if let problem {
                result.failed.append(Synced.Failed(name: item.screen.name, reason: problem))
                stage(.screen(id: item.screen.id, state: .failed(problem)))
            } else {
                result.rewritten.append(item.screen.id)
                result.screens.append(item.screen.name)
                stage(.screen(id: item.screen.id, state: .done))
                stage(.written)
            }
        })
    }

    /// A changed component: a widget or modal page mounts its screen and needs no assistant. Returns the others,
    /// which are written again.
    private static func mountChangedPages(_ units: [PrototypeBaseline.UnitStatus], manifest: PrototypeFiles.Manifest, links: [String],
                                          workshop: UnitWorkshop, into result: inout Synced) -> [PrototypeFiles.Component] {
        let direct = embeddedScreens(workshop.plan.screens)
        var pages: [PrototypeFiles.Component] = []
        for item in units where item.unit.kind == .component {
            guard let component = manifest.components.first(where: { $0.path == item.unit.id }) else { continue }
            guard let screen = direct[component.path] else {
                pages.append(component)
                continue
            }
            do {
                try mountComponent(component.path, on: screen, links: links, site: workshop.site)
                result.rewritten.append(component.path)
            } catch {
                result.failed.append(Synced.Failed(name: component.label, reason: error.localizedDescription))
            }
        }
        return pages
    }

    private static func rewritePages(_ pages: [PrototypeFiles.Component], from workshop: UnitWorkshop, concurrency: Int,
                                     into result: inout Synced, in context: RunContext) async throws {
        let stage = context.stage
        for component in pages { stage(.component(path: component.path, state: .queued)) }
        try await sideBySide(pages, concurrency: concurrency, work: { component in
            stage(.component(path: component.path, state: .writing))
            try await buildComponent(component, from: workshop, in: context.scoped(component.label))
        }, done: { component, problem in
            if let problem {
                result.failed.append(Synced.Failed(name: component.label, reason: problem))
                stage(.component(path: component.path, state: .failed(problem)))
            } else {
                result.rewritten.append(component.path)
                stage(.component(path: component.path, state: .done))
            }
        })
    }
}
