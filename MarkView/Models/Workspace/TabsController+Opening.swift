import AppKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Opening a tab of the kind a file, a scope or a GitHub item asks for.
extension TabsController {
    // MARK: - Opening

    /// Shows `url` in a tab: the one that shows it already, or a new one of the kind the file asks for. A text file is read in the
    /// background and its tab appears when the text is there. With `previous` (a step from one feature to the next), the tab showing
    /// `previous` gives way when it holds no unsaved changes: the text of `url` takes its place, or it closes when `url` is open already.
    func openDocument(_ url: URL, inPlaceOf previous: URL? = nil) {
        let leaving = previous == url ? nil : openTabs.first { $0.url == previous && $0.isFileBacked && !$0.isModified }?.id
        if firstIndex(of: url) != nil {
            if let leaving, let index = openTabs.firstIndex(where: { $0.id == leaving }) { removeTab(at: index) }
            selectTab(matching: url)
            return
        }

        guard let kind = viewerKind(for: url) else {
            tasks.store(Task { await openTextFile(url, inPlaceOf: leaving) }, for: "open:" + url.path)
            return
        }
        appendDocumentTab(url, kind: kind)
        if case .data = kind {
            openFileDates[url] = BackgroundFileScans.modificationDate(of: url)
            startWatchingOpenFiles()
        }
    }

    /// The viewer that shows `url` and reads the file itself; nil for a file that opens as text.
    private func viewerKind(for url: URL) -> TabKind? {
        if FileType.from(url: url) == .pdf { return .pdf(PDFReaderController()) }
        // The archive view lists the entries; nothing is unpacked until one is clicked.
        if Archive.isArchive(url) { return .archive }
        // The page's viewers read data files themselves (they may be binary or very large).
        if FileType.isData(url) { return .data }
        if FileType.isImage(url) { return .image }
        return nil
    }

    /// Brings the X-Ray tab of `scope` (the project's, a folder's or the pull request's) to the front, opening it under `root` when it
    /// is not there yet.
    func showArchitectureTab(scope: String, root: URL) {
        let isThisTab = { (tab: OpenTab) -> Bool in
            if case .architecture(let shown) = tab.kind { return shown == scope }
            return false
        }
        if let index = openTabs.firstIndex(where: isThisTab) {
            activeTabIndex = index
        } else {
            let marker = ProjectPaths.placeholderName(scope.isEmpty ? "architecture"
                : scope == XRayScope.pullRequest ? "pr-xray"
                : "architecture-" + String(ContentHash.of(scope).prefix(12)))
            var tab = OpenTab(url: root.appendingPathComponent(marker), content: "", originalContent: "")
            tab.kind = .architecture(scope: scope)
            appendTab(tab)
        }
    }

    /// Brings the tab of a GitHub issue, pull request or workflow run of the project at `root` to the front, opening it when it is not
    /// there yet.
    func showGitHubTab(_ item: GitHubItem, root: URL) {
        let url = root.appendingPathComponent(item.marker)
        if selectTab(matching: url) != nil { return }
        var tab = OpenTab(url: url, content: "", originalContent: "")
        tab.kind = .github(item)
        appendTab(tab)
    }

    /// The text the open tab for `url` holds, unsaved edits included; nil when the file is not open.
    func content(ofOpen url: URL) -> String? {
        openTabs.first { $0.url.standardizedFileURL == url.standardizedFileURL }?.content
    }

    private func appendDocumentTab(_ url: URL, kind: TabKind) {
        var tab = OpenTab(url: url, content: "", originalContent: "")
        tab.kind = kind
        appendTab(tab)
    }

    /// Reads `url` as text and opens its tab, in place of the tab `leaving` when that tab is still open and still holds no unsaved
    /// changes. A window that was emptied meanwhile (another folder opened) does not get the tab.
    func openTextFile(_ url: URL, inPlaceOf leaving: UUID? = nil) async {
        guard selectTab(matching: url) == nil else { return }
        let opening = generation
        do {
            let content = try await Self.readText(at: url)
            guard opening == generation, selectTab(matching: url) == nil else { return }
            var tab = OpenTab(url: url, content: content, originalContent: content)

            // Extract headings from markdown
            if url.pathExtension.lowercased() == "md" {
                tab.headings = Self.headings(in: content)
            }

            if let leaving, let index = openTabs.firstIndex(where: { $0.id == leaving && !$0.isModified }) {
                updateTab(at: index) { $0 = tab }
                activeTabIndex = index
                scroll.removeTab(leaving)
            } else {
                appendTab(tab)
            }
        } catch is CancellationError {
            return
        } catch {
            showReadError(error, url: url)
        }
    }

    /// A file cannot be shown as text: offers to open it in the app the system picks.
    func showReadError(_ error: Error, url: URL) {
        if offerDefaultApp(url, error) { NSWorkspace.shared.open(url) }
    }

    /// The image viewer's arrows and slideshow: the image tab of `url` shows `target` instead.
    func showImage(_ target: URL, replacing url: URL) {
        guard let index = firstIndex(of: url), case .image = openTabs[index].kind else { return }
        updateTab(at: index) { $0.url = target }
    }

    /// The image viewer's "Source" (SVG): replace the image tab with the file as text.
    func openImageAsText(_ url: URL) {
        if let index = firstIndex(of: url), case .image = openTabs[index].kind {
            removeTab(at: index)
        }
        tasks.store(Task { await openTextFile(url) }, for: "open:" + url.path)
    }

    /// Extract headings from markdown content
    nonisolated static func headings(in markdown: String) -> [HeadingItem] {
        var headings: [HeadingItem] = []
        for line in markdown.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("#") else { continue }
            let level = trimmed.prefix(while: { $0 == "#" }).count
            let text = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)
            if level >= 1 && level <= 6 && !text.isEmpty {
                headings.append(HeadingItem(id: UUID().uuidString, level: level, text: String(text)))
            }
        }
        return headings
    }

    /// The disk read of a text file, off the main thread (it is a nonisolated async function) and cancelled with its caller.
    nonisolated static func readText(at url: URL) async throws -> String {
        try FileType.readText(at: url)
    }
}
