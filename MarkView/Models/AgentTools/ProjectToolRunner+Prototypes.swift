import Foundation

/// The tools that show the prototypes of the project.
extension ProjectToolRunner {
    static func listPrototypes(_ root: URL) -> String {
        let slugs = PrototypeFiles.existingSlugs(root: root)
        guard !slugs.isEmpty else { return "No prototypes yet. They are made in Prototype Studio (AI Tools → Prototype)." }
        let rows = slugs.compactMap { slug -> String? in
            guard let m = PrototypeFiles.loadManifest(PrototypeFiles.folder(root: root, slug: slug)) else { return nil }
            let approved = m.approved ? " (approved)" : ""
            let historical = m.mode == .code ? " · historical reconstruction of existing code (the current interface opens in UI Studio)" : ""
            var row = "\(slug) — \(m.title) v\(m.version)\(approved)\(historical) · \(m.screens.count) screens: \(m.screens.joined(separator: ", "))"
            row += " · \(PrototypeReference.string(slug: slug))"
            return row
        }
        return rows.joined(separator: "\n")
    }

    /// "Changes since the last sync" of a prototype made from code (REQ-013): the prototype files that differ from the baseline, the
    /// source components they reproduce, the review requests since then, and whether the components named in the result changed in the
    /// code. Reading changes nothing on disk.
    private static func changesSection(root: URL, folder: URL, site: URL, manifest m: PrototypeFiles.Manifest) -> String {
        var status = PrototypeBaseline.status(record: nil, scope: [:], site: [:])
        if let record = PrototypeBaseline.load(folder: folder, version: m.version) {
            let inventory = PrototypeFiles.inventory(root: root, sources: m.sources)
            let paths = Array(Set(record.scope.keys).union(inventory.entries.map(\.path)))
            status = PrototypeBaseline.status(record: record, scope: PrototypeBaseline.fingerprints(root: root, paths: paths),
                                              site: PrototypeBaseline.siteFingerprints(site: site))
        }
        let changes = PrototypeHandoff.changes(status: status, history: m.history, markers: { path in
            guard let text = try? String(contentsOf: site.appendingPathComponent(path), encoding: .utf8) else { return [] }
            return PrototypeFiles.componentMarkers(in: text)
        })
        return PrototypeHandoff.section(changes, componentPaths: m.components.map(\.path))
    }

    static func getPrototype(_ root: URL, _ args: [String: Any]) throws -> BrowserAgentTools.Reply {
        let reference = try prototypeNamed(root, args)
        let slug = reference.slug
        let folder = PrototypeFiles.folder(root: root, slug: slug)
        let site = PrototypeFiles.site(of: folder)
        let file = try ProjectAgentTools.text(args, "file")
        if !file.isEmpty { return try prototypeFile(file, site: site) }
        guard let m = PrototypeFiles.loadManifest(folder) else { throw ProjectAgentTools.Invalid(message: "The prototype has no manifest.") }
        var out = prototypeHeader(slug: slug, askedVersion: reference.version, manifest: m)
        out += prototypeScope(m)
        out += prototypeComponents(m.components)
        if m.mode == .code, m.version > 0 {
            // Changes since the sync baseline (REQ-013): read only, computed from the files as they are now.
            out += "\n" + changesSection(root: root, folder: folder, site: site, manifest: m) + "\n"
        }
        out += prototypeHistory(m)
        out += prototypeContents(folder: folder, site: site)
        return .init(text: clip(out))
    }

    /// `prototype` is a slug or a reference in any form PrototypeReference reads; the slug it names must be listed.
    private static func prototypeNamed(_ root: URL, _ args: [String: Any]) throws -> (slug: String, version: Int?) {
        let given = try ProjectAgentTools.text(args, "prototype", required: true)
        guard let reference = PrototypeReference.components(given), ProjectAgentTools.isPlainName(reference.slug),
              PrototypeFiles.existingSlugs(root: root).contains(reference.slug) else {
            var message = "No prototype \"\(given)\". "
            if PrototypeReference.parse(given) == nil {
                message += "Name a prototype by its slug or its reference \(PrototypeReference.string(slug: "<slug>")). "
            }
            throw ProjectAgentTools.Invalid(message: message + listPrototypes(root))
        }
        return (reference.slug, reference.version)
    }

    private static func prototypeFile(_ file: String, site: URL) throws -> BrowserAgentTools.Reply {
        let path = try PrototypeFiles.validate(path: file)
        guard let text = try? String(contentsOf: site.appendingPathComponent(path), encoding: .utf8) else {
            throw ProjectAgentTools.Invalid(message: "The prototype has no file \(path).")
        }
        return .init(text: clip(text))
    }

    private static func prototypeHeader(slug: String, askedVersion: Int?, manifest m: PrototypeFiles.Manifest) -> String {
        let approval = m.approved ? " (approved)" : " (not approved yet)"
        var out = "\(slug) — \(m.title) v\(m.version)\(approval)\n"
        out += "Reference: \(PrototypeReference.string(slug: slug)) (resolves to the latest saved version in this project checkout)\n"
        if let asked = askedVersion {
            out += "Note: references always resolve to the latest version (v\(m.version)); the versions/v\(asked) folder in the reference was ignored.\n"
        }
        out += "Mode: \(m.mode.rawValue)"
            + (m.mode == .code ? " (historical reconstruction saved before UI Studio; it is not the current application)" : "") + "\n"
        return out
    }

    /// The brief, the sources, the screens, and what was assumed or left out.
    private static func prototypeScope(_ m: PrototypeFiles.Manifest) -> String {
        var out = m.brief.isEmpty ? "" : "\nBrief: \(m.brief)\n"
        // The sources are requirement documents, or in code mode the implementation that was reconstructed.
        let sourcesLabel = m.mode == .code ? "Reconstruction sources" : "Requirement sources"
        out += "\(sourcesLabel): \(m.sources.isEmpty ? "the project folder" : m.sources.joined(separator: ", "))\n"
        out += "\nScreens: \(m.screens.joined(separator: ", "))\n"
        if !m.assumptions.isEmpty {
            let assumptions = m.assumptions.map { "- \($0)" }
            out += "\nAssumptions:\n\(assumptions.joined(separator: "\n"))\n"
        }
        if !m.gaps.isEmpty {
            let gaps = m.gaps.map { "- \($0)" }
            out += "\nKnown gaps:\n\(gaps.joined(separator: "\n"))\n"
        }
        return out
    }

    /// Source component → the screens that reproduce it, and its isolated page (REQ-007).
    private static func prototypeComponents(_ components: [PrototypeFiles.Component]) -> String {
        guard !components.isEmpty else { return "" }
        // Built with `+=` so the Swift 6.0 compiler (CI) type-checks it in reasonable time.
        var lines: [String] = []
        for component in components {
            var line = "- \(component.path) → "
            line += component.screens.isEmpty ? "no screen named" : component.screens.joined(separator: ", ")
            if let page = component.page { line += "; isolated page \(page)" }
            lines.append(line)
        }
        var out = "\nComponents (source files the prototype reproduces; elements carry \(PrototypeFiles.componentMarker)=\"<path>\"):\n"
        out += lines.joined(separator: "\n") + "\n"
        return out
    }

    private static func prototypeHistory(_ m: PrototypeFiles.Manifest) -> String {
        guard !m.history.isEmpty else { return "" }
        // Split up: the Swift 6.0 compiler (CI) cannot type-check this as one concatenation in reasonable time.
        let entries = m.history.map { entry -> String in
            let instruction = entry.instruction.isEmpty ? "(build)" : entry.instruction
            return "- v\(entry.version): \(instruction) → \(entry.summary)"
        }
        return "\nReview history:\n\(entries.joined(separator: "\n"))\n"
    }

    /// The files of the prototype and its exported specification.
    private static func prototypeContents(folder: URL, site: URL) -> String {
        let files = PrototypeFiles.read(site: site).map { "- \($0.path) (\($0.content.utf8.count) bytes)" }
        var out = "\nFiles (read one with `file`):\n\(files.joined(separator: "\n"))\n"
        if let spec = try? String(contentsOf: folder.appendingPathComponent("SPEC.md"), encoding: .utf8) {
            out += "\n=== SPEC.md ===\n\(spec)"
        } else {
            out += "\nNo SPEC.md yet: the prototype was not exported. Work from the screens, files and review history."
        }
        return out
    }
}
