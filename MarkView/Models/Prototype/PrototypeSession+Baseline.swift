import Foundation
import MarkViewCore

/// The sync baseline of each version, the comparison with the code as it is now, and the themes read from the copied stylesheets.
extension PrototypeSession {
    // MARK: - Sync baseline

    /// Saves the baseline of the version a build or a sync just made: the fingerprints of the scope's source files, the source files and
    /// prototype files of every unit, and the plan (REQ-009). Hashing reads files, so it runs off the main actor.
    func writeBaseline(_ built: PrototypeAI.Built) async {
        guard let input = built.baseline else { return }
        let root = self.root, site = siteFolder, version = manifest.version, components = manifest.components
        let record = await Task.detached { () -> PrototypeBaseline.Record in
            let named = input.scope + input.styles + input.screens.flatMap(\.sources) + components.map(\.path)
            return PrototypeBaseline.make(version: version, build: .init(plan: input.plan, styles: input.styles, screens: input.screens),
                                          components: components,
                                          now: .init(scope: PrototypeBaseline.fingerprints(root: root, paths: named),
                                                     site: PrototypeBaseline.siteFingerprints(site: site)),
                                          sourceExists: { PrototypeFiles.isSourceFile(root: root, path: $0) })
        }.value
        saveBaseline(record, version: version)
        await refreshSyncStatus()
    }

    /// Starts the check below for the status panel; a check still running is replaced by this one.
    func startSyncStatusCheck() {
        tasks.store(Task { [weak self] in await self?.refreshSyncStatus() }, for: "sync-status")
    }

    /// Compares the code and the prototype as they are now with the baseline of the live version: no assistant run, no network (REQ-014).
    /// Safe to call at any time.
    func refreshSyncStatus() async {
        guard manifest.mode == .code, manifest.version > 0 else { return }
        syncCheckGeneration += 1
        let generation = syncCheckGeneration
        checkingSync = true
        let root = self.root, site = siteFolder, folder = self.folder, version = manifest.version, sources = manifest.sources
        let status = await Task.detached { () -> PrototypeBaseline.Status in
            guard let record = PrototypeBaseline.load(folder: folder, version: version) else {
                return PrototypeBaseline.status(record: nil, scope: [:], site: [:])
            }
            let inventory = PrototypeFiles.inventory(root: root, sources: sources)
            let paths = Array(Set(record.scope.keys).union(inventory.entries.map(\.path)))
            return PrototypeBaseline.status(record: record, scope: PrototypeBaseline.fingerprints(root: root, paths: paths),
                                            site: PrototypeBaseline.siteFingerprints(site: site))
        }.value
        // The latest check wins: an older one that finishes late must not replace a newer answer.
        guard generation == syncCheckGeneration, !Task.isCancelled else { return }
        syncStatus = status
        checkingSync = false
    }

    /// The baseline of the version an incremental sync just made (REQ-009): rewritten units get new prototype fingerprints, a source file moves
    /// only when every unit that lists it is current, the rest stays as it was.
    func writeAdvancedBaseline(_ previous: PrototypeBaseline.Record, rewritten: Set<String>, refreshed: Set<String>) async {
        let root = self.root, site = siteFolder, version = manifest.version, sources = manifest.sources
        let record = await Task.detached { () -> PrototypeBaseline.Record in
            let inventory = PrototypeFiles.inventory(root: root, sources: sources)
            let paths = Array(Set(previous.scope.keys).union(inventory.entries.map(\.path)))
            return PrototypeBaseline.advanced(previous, version: version, rewritten: rewritten, refreshed: refreshed,
                                              now: .init(scope: PrototypeBaseline.fingerprints(root: root, paths: paths),
                                                         site: PrototypeBaseline.siteFingerprints(site: site)))
        }.value
        saveBaseline(record, version: version)
        await refreshSyncStatus()
    }

    /// Without a saved baseline the version shows as not comparable and a sync offers a full rebuild.
    private func saveBaseline(_ record: PrototypeBaseline.Record, version: Int) {
        do {
            try PrototypeBaseline.save(record, folder: folder, version: version)
        } catch {
            AppLog.workspace.error("Could not save the prototype baseline: \(error.localizedDescription, privacy: .private)")
        }
    }

    // MARK: - Themes

    /// Finds the themes of the original in the copied stylesheets and records them in the manifest (REQ-001). `planned` are the ids
    /// the planner read from the source (nil keeps the earlier ones), `defaultID` the theme the application starts with. The scan
    /// reads files, so it runs off the main actor; `persist` is false when the caller saves the manifest itself.
    func refreshThemes(planned: [String]? = nil, defaultID: String? = nil, persist: Bool = true) async {
        guard manifest.mode == .code else { return }
        let site = siteFolder
        let found = await Task.detached { PrototypeThemes.scan(site: site) }.value
        let updated = PrototypeThemes.record(found: found, planned: planned ?? manifest.themes?.ids ?? [],
                                             defaultID: defaultID, previous: manifest.themes)
        guard updated != manifest.themes else { return }
        manifest.themes = updated
        if persist { saveThemeChoice() }
    }

    /// The reviewer's theme for the preview: an id, nil for the default, "" for the original look without an attribute (REQ-002).
    func chooseTheme(_ id: String?) {
        guard var record = manifest.themes, record.chosen != id else { return }
        record.chosen = id
        manifest.themes = record
        saveThemeChoice()
    }

    /// The themes stay in effect for this session when the manifest cannot be written; a reopened prototype reads the earlier ones.
    private func saveThemeChoice() {
        do {
            try PrototypeFiles.saveManifest(manifest, in: folder)
        } catch {
            AppLog.workspace.error("Could not save the prototype themes: \(error.localizedDescription, privacy: .private)")
        }
    }
}
