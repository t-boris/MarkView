import Foundation

/// Handing the changes of the prototype to an agent that changes the code.
extension PrototypeSession {
    /// "Hand off to code" (REQ-012): compares the prototype with its baseline and builds the brief for an agent. Nothing is written to the
    /// project and nothing is sent; the person reads and edits the brief first.
    func prepareHandoff() {
        guard manifest.mode == .code, manifest.version > 0, !preparingHandoff else { return }
        preparingHandoff = true
        tasks.store(Task { [weak self] in await self?.buildHandoff() }, for: "handoff")
    }

    private func buildHandoff() async {
        defer { preparingHandoff = false }
        await refreshSyncStatus()
        let status = syncStatus ?? PrototypeBaseline.status(record: nil, scope: [:], site: [:])
        let site = siteFolder, history = manifest.history
        let changes = await Task.detached { Self.handoffChanges(status: status, history: history, site: site) }.value
        guard !Task.isCancelled else { return }
        offerHandoff(changes, site: site)
    }

    /// Reads the component markers of the changed files; runs off the main actor.
    private nonisolated static func handoffChanges(status: PrototypeBaseline.Status, history: [PrototypeFiles.Entry],
                                                   site: URL) -> PrototypeHandoff.Changes {
        PrototypeHandoff.changes(status: status, history: history, markers: { path in
            guard let text = try? String(contentsOf: site.appendingPathComponent(path), encoding: .utf8) else { return [] }
            return PrototypeFiles.componentMarkers(in: text)
        })
    }

    private func offerHandoff(_ changes: PrototypeHandoff.Changes, site: URL) {
        let relative = site.path.replacingOccurrences(of: root.standardizedFileURL.path + "/", with: "")
        let subject = PrototypeHandoff.BriefSubject(title: manifest.title, reference: PrototypeReference.string(slug: slug),
                                                    version: manifest.version, siteRelative: relative)
        let brief = changes.isEmpty ? "" : PrototypeHandoff.brief(for: subject, changes: changes)
        handoffRun?.close()
        handoffRun = nil
        if !changes.isEmpty { startHandoffRun(changes, siteRelative: relative) }
        handoff = Handoff(changes: changes, brief: brief)
    }

    private func startHandoffRun(_ changes: PrototypeHandoff.Changes, siteRelative: String) {
        let theme = manifest.themes.flatMap { record in record.effective.map { PrototypeScreenshots.Theme(attribute: record.attribute, id: $0) } }
        let run = PrototypeHandoffRun(
            context: .init(root: root, folder: folder, slug: slug, title: manifest.title, version: manifest.version,
                           components: manifest.components, theme: theme, changes: changes,
                           reference: PrototypeReference.string(slug: slug), siteRelative: siteRelative),
            record: record)
        handoffRun = run
        run.start()
    }
}
