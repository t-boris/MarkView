import Foundation

/// The assistant's side of a feature's HTML preview (feature required-html-previews-for-ui-features, DEC-001): the first
/// preview is generated from the specification, an attached HTML file is taken as the preview instead, and a UI change agreed in
/// the discussion is drawn into the preview again.
extension FeatureAssistant {
    static let previewSchema: [String: Any] = ["type": "object", "properties": [
        "summary": ["type": "string"],
        "files": ["type": "array", "items": ["type": "object",
                                             "properties": ["path": ["type": "string"], "content": ["type": "string"]],
                                             "required": ["path", "content"]]]
    ], "required": ["summary", "files"]]

    /// What the intake and the apply prompts ask about a specification, in one place so both mean the same thing.
    static let changesUIRule = """
    `changes_ui`: true when this changes anything a user sees (a new or changed screen, window, component, text, layout or \
    visible state), also when it combines UI and backend work; false when nothing visible changes.
    """

    /// Generates the feature's HTML preview from its specification and links it from the overview; an existing generated
    /// preview is revised. Returns nil when the overview link opens the new preview, else what went wrong (also in `error`).
    @discardableResult
    func generatePreview(_ slug: String) async -> String? {
        guard let feature = store.feature(slug) else { return "The feature \(slug) was not found." }
        let requirements = feature.activeRequirements.map { requirement in
            "### \(requirement.id) \(requirement.title)\n\(requirement.section("Statement").prefix(2_000))\n"
                + requirement.acceptanceCriteria.map { "- \($0.text)" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        let entry = feature.folder.appendingPathComponent(FeaturePreview.entryLink)
        let current = (try? String(contentsOf: entry, encoding: .utf8)) ?? ""
        let prompt = """
        # Feature: \(feature.title)

        \(feature.overviewBody.prefix(30_000))
        \(requirements.isEmpty ? "" : "\n## Requirements\n\n" + requirements.prefix(60_000))
        \(current.isEmpty ? "" : "\n## The current preview (\(FeaturePreview.entryName)), to revise\n\n```html\n" + current.prefix(60_000) + "\n```")

        Task: make the HTML preview of this feature: a static mock-up that shows a reviewer what the proposed UI will look \
        like before anything is built. Read the project's code and styles (read-only) so the preview looks like the product \
        it belongs to: its colours, type, spacing and the screen around the change.
        - Show every new or visibly changed component in context, inside the screen or window it belongs to, not alone on \
        an empty page.
        - When the feature touches several screens or is a new application, the reviewer must reach every affected screen.
        - The reviewer must reach every visually distinct state the specification names (for example loading, empty, error, \
        selected, disabled), also when only one screen changes. Links or lightweight controls (tabs, buttons) are enough.
        - Static HTML is enough: no real behaviour, no data loading, no build step.
        - It must open from disk from a fresh checkout: no network, no CDN, no external fonts or images; use CSS and inline \
        SVG. Every local file it needs is returned in `files` and referenced by a relative path.
        - `files`: the entry page is `\(FeaturePreview.entryName)`; other files (css, js, svg) are optional, with relative \
        paths beside it. Return every file in full, also the ones you did not change.
        - `summary`: one or two sentences on which screens and states the preview shows.
        """
        guard let object = await structured("preview:" + slug, prompt: prompt, schema: Self.previewSchema, effort: "medium", timeout: 900) else {
            return fail("The HTML preview was not generated: \(error ?? "the assistant did not answer.")")
        }
        let files = (object["files"] as? [[String: Any]] ?? []).compactMap { file -> (path: String, content: String)? in
            guard let path = file["path"] as? String, let content = file["content"] as? String else { return nil }
            return (path, content)
        }
        guard let folder = store.feature(slug)?.folder else { return fail("The feature \(slug) was closed before its preview was saved.") }
        do {
            try await Task.detached { try FeaturePreview.write(files: files, to: folder) }.value
        } catch {
            return fail("The HTML preview was not saved: \(error.localizedDescription)")
        }
        return linkPreview(slug)
    }

    /// Takes the first HTML file among `attachments` as the feature's preview, with the other attached web assets beside it under
    /// their own names, and links it from the overview. Returns nil when there was no HTML attachment or the link opens, else the
    /// problem.
    func importPreview(_ slug: String, from attachments: [URL]) async -> String? {
        guard let page = attachments.first(where: { FeaturePreview.isPage($0) }), let folder = store.feature(slug)?.folder else { return nil }
        let assets = attachments.filter { $0 != page && FeaturePreview.isAsset($0) }
        do {
            try await Task.detached { try FeaturePreview.importFiles(page: page, assets: assets, to: folder) }.value
        } catch {
            return fail("The attached HTML preview was not saved: \(error.localizedDescription)")
        }
        return linkPreview(slug)
    }

    /// Records the UI change, writes the Preview section of the overview and checks that its link opens.
    private func linkPreview(_ slug: String) -> String? {
        store.updateFeature(slug) { front, body in
            FeaturePreview.record(true, in: &front)
            if FeaturePreview.link(in: body) != FeaturePreview.entryLink {
                body = FeaturePreview.settingLink(FeaturePreview.entryLink, in: body)
            }
        }
        guard let feature = store.feature(slug) else { return fail("The feature \(slug) could not be read back.") }
        if let problem = FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder).problem { return fail(problem) }
        return nil
    }

    private func fail(_ message: String) -> String {
        error = message
        return message
    }

    /// After settlements changed the specification: a change of what the user sees is recorded on the feature, which also ends
    /// the exemption of a feature that was ready before the rule (DEC-003), and a preview MarkView keeps (`preview/index.html`,
    /// or none yet) is drawn again so it matches before the hand-off (DEC-001). A preview the author linked elsewhere is theirs
    /// to update; the discussion says so.
    func previewAfterSpecificationChange(_ slug: String) async {
        guard let feature = store.feature(slug), feature.front.string("intake") != FeaturePreview.uiStudioIntake else { return }
        if FeaturePreview.changesUI(feature.front) != true {
            store.updateFeature(slug) { front, _ in FeaturePreview.record(true, in: &front) }
        }
        let link = FeaturePreview.link(in: feature.overviewBody)
        guard link == nil || link == FeaturePreview.entryLink else {
            store.appendDiscussion(slug, speaker: "AI updated the requirements",
                                   text: "The UI requirements changed. Update the HTML preview (\(link ?? "")) to match before the hand-off.")
            return
        }
        if let problem = await generatePreview(slug) {
            store.appendDiscussion(slug, speaker: "AI updated the requirements",
                                   text: "The UI requirements changed, but the HTML preview was not updated: \(problem)")
        } else {
            store.appendDiscussion(slug, speaker: "AI updated the requirements", text: "The HTML preview was updated to match.")
        }
    }
}
