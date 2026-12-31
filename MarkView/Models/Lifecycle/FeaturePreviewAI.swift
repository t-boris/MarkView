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
    /// preview is revised, its broken scripts included. A generated preview whose script does not parse gets one repair round
    /// and is never saved broken: the earlier preview stays (BUG-151). Returns nil when the overview link opens the new
    /// preview, else what went wrong (also in `error`).
    /// The preview reflects the feature's discussion; `instruction` is what the person asks of the preview now (BUG-153).
    @discardableResult
    func generatePreview(_ slug: String, instruction: String = "") async -> String? {
        guard let feature = store.feature(slug) else { return "The feature \(slug) was not found." }
        let prompt = await previewPrompt(feature, instruction: instruction)
        guard let drawn = await previewFiles(slug, prompt: prompt) else {
            return fail("The HTML preview was not generated: \(error ?? "the assistant did not answer.")")
        }
        let files: [PreviewFile]
        switch await runnableFiles(drawn, slug: slug, prompt: prompt) {
        case .files(let runnable): files = runnable
        case .refused(let why): return fail(why)
        }
        guard let folder = store.feature(slug)?.folder else { return fail("The feature \(slug) was closed before its preview was saved.") }
        do {
            try await Task.detached { try FeaturePreview.write(files: files, to: folder) }.value
        } catch {
            return fail("The HTML preview was not saved: \(error.localizedDescription)")
        }
        return linkPreview(slug)
    }

    private typealias PreviewFile = (path: String, content: String)

    /// The drawn files once every script parses, or why they are not saved.
    private enum RunnablePreview {
        case files([PreviewFile])
        case refused(String)
    }

    private func previewPrompt(_ feature: Feature, instruction: String) async -> String {
        let requirements = feature.activeRequirements.map { requirement in
            "### \(requirement.id) \(requirement.title)\n\(requirement.section("Statement").prefix(2_000))\n"
                + requirement.acceptanceCriteria.map { "- \($0.text)" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        let previewFolder = feature.folder.appendingPathComponent(FeaturePreview.folderName, isDirectory: true)
        let current = await Task.detached { FeaturePreview.textFiles(in: previewFolder, limit: 80_000) }.value
        let currentProblems = await Task.detached { FeaturePreviewScripts.problems(in: current) }.value
        let discussion = store.discussion(feature.slug, limit: 16_000)
        return """
        # Feature: \(feature.title)

        \(feature.overviewBody.prefix(30_000))
        \(requirements.isEmpty ? "" : "\n## Requirements\n\n" + requirements.prefix(60_000))
        \(current.isEmpty ? "" : "\n## The current preview (\(FeaturePreview.folderName)/), to revise\n\n" + Self.listing(current)
            + (currentProblems.isEmpty ? "" : "\nIt opens blank because a script does not parse; fix it:\n" + Self.listing(currentProblems)))
        \(discussion.isEmpty ? "" : "\n## The discussion\n\nWhat the team said about this feature, oldest first. The preview shows "
            + "everything asked for here; where a later message changes an earlier one, the later one counts.\n\n" + discussion)
        \(instruction.isEmpty ? "" : "\n## Asked of the preview now\n\n" + instruction)

        Task: make the HTML preview of this feature: a static mock-up that shows a reviewer what the proposed UI will look \
        like before anything is built. Read the project's code and styles (read-only) so the preview looks like the product \
        it belongs to: its colours, type, spacing and the screen around the change.
        - Show every new or visibly changed component in context, inside the screen or window it belongs to, not alone on \
        an empty page.
        - When the feature touches several screens or is a new application, the reviewer must reach every affected screen.
        - The reviewer must reach every visually distinct state the specification names (for example loading, empty, error, \
        selected, disabled), also when only one screen changes. Links or lightweight controls (tabs, buttons) are enough.
        - Show what the discussion asked for, and do first what is asked of the preview now.
        - Static HTML is enough: no real behaviour, no data loading, no build step.
        - It must open from disk from a fresh checkout: no network, no CDN, no external fonts or images; use CSS and inline \
        SVG. Every local file it needs is returned in `files` and referenced by a relative path.
        - `files`: the entry page is `\(FeaturePreview.entryName)`; other files (css, js, svg) are optional, with relative \
        paths beside it. Return every file in full, also the ones you did not change.
        - Every script must parse: MarkView parses each one before saving and refuses a preview that does not.
        - `summary`: one or two sentences on which screens and states the preview shows.
        """
    }

    /// A drawing whose script does not parse gets one repair round; it is refused when that does not fix it (BUG-151).
    private func runnableFiles(_ files: [PreviewFile], slug: String, prompt: String) async -> RunnablePreview {
        let problems = await Task.detached { FeaturePreviewScripts.problems(in: files) }.value
        guard !problems.isEmpty else { return .files(files) }
        let repair = prompt + """


        ## Your answer does not run

        A script of the files you returned does not parse, so the page would open blank:
        \(Self.listing(problems))

        The files you returned:

        \(Self.listing(files, limit: 160_000))

        Task: return every file again in full with these scripts fixed. Change nothing else.
        """
        guard let repaired = await previewFiles(slug, prompt: repair) else {
            return .refused("The HTML preview was not saved: its script does not parse (\(Self.inline(problems))), and the repair "
                            + "was not answered: \(error ?? "the assistant did not answer."). The earlier preview is kept.")
        }
        let stillBroken = await Task.detached { FeaturePreviewScripts.problems(in: repaired) }.value
        guard stillBroken.isEmpty else {
            return .refused("The HTML preview was not saved: its script still does not parse after one repair "
                            + "(\(Self.inline(stillBroken))). The earlier preview is kept.")
        }
        return .files(repaired)
    }

    /// The files of one preview answer, or nil when the call failed (see `error`).
    private func previewFiles(_ slug: String, prompt: String) async -> [(path: String, content: String)]? {
        guard let object = await structured("preview:" + slug, as: .featurePreview, for: .feature(slug), prompt: prompt, schema: Self.previewSchema,
                                            options: AskOptions(effort: "medium", timeout: 900)) else {
            return nil
        }
        return (object["files"] as? [[String: Any]] ?? []).compactMap { file -> (path: String, content: String)? in
            guard let path = file["path"] as? String, let content = file["content"] as? String else { return nil }
            return (path, content)
        }
    }

    /// Preview files for a prompt, each under its path, up to `limit` characters in all.
    private static func listing(_ files: [(path: String, content: String)], limit: Int = 80_000) -> String {
        var left = limit
        return files.map { file in
            let content = String(file.content.prefix(max(0, left)))
            left -= content.count
            let language = (file.path as NSString).pathExtension.lowercased()
            return "### \(file.path)\n\n```\(language)\n\(content)\n```"
        }.joined(separator: "\n\n")
    }

    private static func listing(_ problems: [FeaturePreviewScripts.Problem]) -> String {
        problems.map { "- \($0.text)" }.joined(separator: "\n")
    }

    private static func inline(_ problems: [FeaturePreviewScripts.Problem]) -> String {
        problems.prefix(3).map(\.text).joined(separator: "; ") + (problems.count > 3 ? "; and \(problems.count - 3) more" : "")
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
