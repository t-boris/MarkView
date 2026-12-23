import Foundation
import MarkViewCore

/// Bringing a prototype made from code up to date with that code: the offer, the incremental sync and the full rebuild.
extension PrototypeSession {
    /// "Sync from code" (REQ-010, REQ-011): compares the code with the baseline and offers what a sync would do before anything runs.
    /// The offer is the changed units, or a full rebuild with the reason when the changes cannot be told apart; nothing runs until
    /// the person confirms.
    func previewSync() {
        guard !isBusy, canSyncFromCode, !preparingSync else { return }
        preparingSync = true
        tasks.store(Task { [weak self] in
            guard let self else { return }
            defer { preparingSync = false }
            await refreshSyncStatus()
            let folder = self.folder, version = manifest.version
            let baseline = await Task.detached { PrototypeBaseline.load(folder: folder, version: version) }.value
            guard !Task.isCancelled else { return }
            let status = syncStatus ?? PrototypeBaseline.status(record: nil, scope: [:], site: [:])
            syncPreview = SyncPreview(plan: PrototypeBaseline.syncPlan(status: status, record: baseline), status: status, version: version)
        }, for: "sync-preview")
    }

    /// Incremental sync: writes again only the screens and components whose source files changed, with the stored plan, and records
    /// a new version (REQ-010, REQ-015). A unit that cannot be rebuilt keeps its earlier file and still shows as changed; Stop or a
    /// failure restores the previous version.
    func syncChangedUnits() {
        guard !isBusy, canSyncFromCode, let preview = syncPreview, preview.plan.mode == .incremental else { return }
        let plan = preview.plan
        syncPreview = nil
        beginRun("Reading the changed code")
        let before = manifest
        show(page: nil)
        task = Task { [self] in
            defer { endRun() }
            do {
                let root = self.root, folder = self.folder
                guard let baseline = await Task.detached(operation: { PrototypeBaseline.load(folder: folder, version: before.version) }).value else {
                    throw PrototypeFiles.Failure.edits(["The baseline of v\(before.version) is missing; use Rebuild everything."])
                }
                let synced = try await PrototypeAI.syncChanged(
                    folder: folder, manifest: before, outdated: PrototypeAI.Outdated(baseline: baseline, units: plan.units),
                    in: PrototypeAI.RunContext(root: root, language: promptLanguage, record: record,
                                               stage: stageReporter(milestones: false)))
                manifest.components = synced.components
                for gap in synced.gaps where !manifest.gaps.contains(gap) { manifest.gaps.append(gap) }
                if synced.restyled { await refreshThemes(planned: synced.themes, defaultID: synced.defaultTheme, persist: false) }
                let rebuilt = synced.screens.isEmpty ? "no screen" : synced.screens.joined(separator: ", ")
                try accept(instruction: "Synced changed code", summary: "Updated from the changed code; screens written again: \(rebuilt).")
                await writeAdvancedBaseline(baseline, rewritten: Set(synced.rewritten),
                                            refreshed: Set(synced.rewritten).union(synced.restyled ? ["shell"] : []))
                messages.append(Message(role: .assistant, text: incrementalReply(synced, plan: plan, previous: before.version)))
                await settleFixAndCompare(language: promptLanguage, only: Set(synced.rewritten))
            } catch is CancellationError {
                keepPrevious(before, note: "Stopped. The prototype is unchanged (v\(before.version)).")
            } catch {
                keepPrevious(before, note: "Sync from code failed; the prototype is unchanged (v\(before.version)). \(error.localizedDescription)")
            }
        }
    }

    private func incrementalReply(_ synced: PrototypeAI.Synced, plan: PrototypeBaseline.SyncPlan, previous: Int) -> String {
        var text = "Synced the changed code as v\(manifest.version) (from v\(previous)). "
        text += synced.screens.isEmpty ? "No screen was written again" : "Screens written again: \(synced.screens.joined(separator: ", "))"
        let pages = synced.rewritten.count - synced.screens.count
        if pages > 0 { text += "; \(pages) component page\(pages == 1 ? "" : "s") written again" }
        text += synced.restyled ? ". The original stylesheets were copied again." : "."
        text += " Changed source files: \(PrototypeBaseline.list(plan.changedSources, limit: 8))."
        let replaced = plan.overwrites.filter { synced.rewritten.contains($0.unit.id) }.map(\.unit.name)
        if !replaced.isEmpty {
            text += "\n\nStudio edits to these were replaced, because the code changed too: \(replaced.joined(separator: ", ")). v\(previous) still has them; the version menu goes back."
        }
        if !synced.failed.isEmpty {
            text += "\n\nCould not be rebuilt (they keep their earlier files and still show as changed): "
                + synced.failed.map { "\($0.name) (\($0.reason))" }.joined(separator: "; ") + "."
        }
        for note in plan.notes { text += "\n\n" + note }
        text += "\n\nThe plan, the shell, the sample data and the coverage line in the gaps are from the last full build; Rebuild everything refreshes them."
        return text
    }

    /// Reconstructs a code-mode prototype again from the current sources and saves the result as a new version
    /// (REQ-006, DEC-005), reading and planning the whole project: the separate, confirmed "Rebuild everything"
    /// (REQ-010). The scope is found again from the project, as the creator sheet found it; the
    /// conversation stays and gets the summary; the earlier versions, with any edits, remain restorable. A
    /// failure or Stop restores the previous version and changes nothing.
    func rebuildEverything() {
        guard !isBusy, canSyncFromCode else { return }
        syncPreview = nil
        beginRun("Reading the code")
        let before = manifest
        show(page: nil)
        task = Task { [self] in
            defer { endRun() }
            do {
                let root = self.root, sources = manifest.sources
                codeScope = await Task.detached { PrototypeAI.CodeScope.detect(root: root, sources: sources) }.value
                let context = PrototypeAI.RunContext(root: root, language: promptLanguage, record: record,
                                                     stage: stageReporter(milestones: false))
                let built = try await PrototypeAI.sync(folder: folder, manifest: before, codeScope: codeScope, in: context)
                adopt(built)
                await refreshThemes(planned: built.themes, defaultID: built.defaultTheme, persist: false)
                let screens = built.screens.isEmpty ? "no screen could be written" : "screens: \(built.screens.joined(separator: ", "))"
                try accept(instruction: "Synced from code", summary: "Reconstructed again from the current code; \(screens).")
                await writeBaseline(built)
                messages.append(Message(role: .assistant, text: reply(for: built, opening: "Synced from the current code as v\(manifest.version).")))
                await settleFixAndCompare(language: promptLanguage)
            } catch is CancellationError {
                keepPrevious(before, note: "Stopped. The prototype is unchanged (v\(before.version)).")
            } catch {
                keepPrevious(before, note: "Sync from code failed; the prototype is unchanged (v\(before.version)). \(error.localizedDescription)")
            }
        }
    }

    /// A sync that did not end as a saved version leaves the previous one live: the build restores its files
    /// when it fails itself, but `accept` can fail after a successful build, with the new files in `site/` and
    /// no copy of them, so the files are restored here as well and the manifest is what it was.
    private func keepPrevious(_ before: PrototypeFiles.Manifest, note: String) {
        do {
            try PrototypeFiles.restore(folder: folder, version: before.version)
        } catch {
            // The note below is still shown and the manifest still goes back; the version menu can restore the files again.
            AppLog.workspace.error("Could not restore the prototype files after a sync: \(error.localizedDescription, privacy: .private)")
        }
        manifest = before
        reload()
        messages.append(Message(role: .error, text: note))
    }
}
