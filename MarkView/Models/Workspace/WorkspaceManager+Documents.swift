import Foundation
import AppKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// The window's commands that open a document, each in its own way: a tab, the Explain notes, a line, a PDF page, a link.
extension WorkspaceManager {
    /// Open a file in a new tab or switch to existing tab
    func openFile(_ url: URL) { openFile(url, inPlaceOf: nil) }

    /// Open a file in the tab of `previous` when that tab holds no unsaved changes, else as `openFile(_:)` does.
    func openFile(_ url: URL, inPlaceOf previous: URL?) {
        layout.workspaceArea = .files
        // Always init workspace for .md files if DB is missing or file is from different dir —
        // unless a project folder is open: a Markdown file from elsewhere (an agent's report in
        // /tmp, a terminal link) opens as a tab and must not replace the project's search
        // database, git client and AI root.
        let isMD = url.pathExtension.lowercased() == "md"
        if isMD && !project.rootOpenedAsFolder && !isFileInCurrentWorkspace(url) {
            initSingleFileWorkspace(fileURL: url)
        }
        if let feature = flow.features.locate(url)?.feature {
            flow.showFeatureContext(feature.slug)
        }

        tabs.openDocument(url, inPlaceOf: previous)
    }

    // MARK: - Opening documents

    /// Show a text file's Explain notes, or return to its dedicated viewer.
    func setNotesView(_ show: Bool, explain: Bool = false) {
        guard let tab = activeTab else { return }
        if case .data = tab.kind {
            guard FileType.hasTextSource(tab.url) else { return }
            if show {
                readIntoNotesView(tab.url, explain: explain)
            } else {
                tabs.updateActiveTab { $0.notesView = false }
            }
        } else if tab.isFileBacked {
            tabs.updateActiveTab { $0.notesView = show }
            if show && explain { codeXRay.explainIfNeeded(tab.url) }
        }
    }

    /// A data file's tab holds no text: read it, then show the tab's notes view over it.
    private func readIntoNotesView(_ url: URL, explain: Bool) {
        taskBag.store(Task {
            do {
                let text = try await Task.detached(priority: .userInitiated) { try FileType.readText(at: url) }.value
                guard activeTab?.url == url, let index = tabs.firstIndex(of: url) else { return }
                tabs.updateTab(at: index) { tab in
                    tab.content = text
                    tab.originalContent = text
                    tab.notesView = true
                }
                if explain { codeXRay.explainIfNeeded(url) }
            } catch { tabs.showReadError(error, url: url) }
        }, for: "notes:" + url.path)
    }

    /// Open a file with its Explain notes, starting an explanation if there is none yet.
    func explainFile(_ url: URL) {
        layout.workspaceArea = .files
        guard !FileType.isImage(url), !Archive.isArchive(url), FileType.hasTextSource(url) else {
            openFile(url)
            return
        }
        taskBag.store(Task {
            if FileType.isData(url) {
                openFile(url)
            } else {
                await tabs.openTextFile(url)
            }
            guard activeTab?.url == url else { return }
            setNotesView(true, explain: true)
        }, for: "explain:" + url.path)
    }

    /// Open `url` and, for code, reveal `line`…`endLine` in the code viewer.
    func openFile(_ url: URL, line: Int?, endLine: Int? = nil) {
        openFile(url)
        guard let line, line > 0 else { return }
        NotificationCenter.default.post(.revealCodeLine, for: self, userInfo:
            ["url": url, "line": line, "endLine": endLine ?? line])
    }

    /// Open the PDF at `url` at `page`.
    func openPDF(_ url: URL, page: Int) {
        openFile(url)
        if case .pdf(let reader)? = tabs.activeTab?.kind { reader.openPageWhenReady(page) }
    }

    /// Open a saved PDF passage citation referenced from `noteURL` and highlight its passage.
    func openPDFCitation(id: String, fromNote noteURL: URL?) {
        pdfCitations.openCitation(id: id, fromNote: noteURL)
    }

    /// Show a key of a JSON / YAML file picked in the Contents panel: the file's tab comes forward and
    /// its tree viewer scrolls to the node (a source view to the line).
    func revealStructure(_ url: URL, item: StructureOutline.Item) {
        openFile(url)
        NotificationCenter.default.post(.revealStructure, for: self,
                                        userInfo: ["url": url, "path": item.pathJSON, "line": item.line])
    }

    /// Open `url`, honouring a PDF `#page=N` fragment or a GitHub-style line fragment (`L42` or `L40-L60`).
    func openFile(_ url: URL, lineFragment fragment: String?) {
        let target = URL(fileURLWithPath: url.path)
        if FileType.from(url: target) == .pdf, let page = PDFCitationLink.pageNumber(in: fragment) {
            openPDF(target, page: page)
            return
        }
        guard let fragment,
              let match = fragment.range(of: #"^L(\d+)(?:-L?(\d+))?$"#, options: .regularExpression) else {
            openFile(target)
            return
        }
        let numbers = fragment[match].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        openFile(target, line: numbers.first, endLine: numbers.count > 1 ? numbers[1] : nil)
    }

    /// Open the note a wikilink names (`[[Note]]`, `[[folder/Note#Heading]]`), the way
    /// Obsidian resolves it: a path from the vault root, else a file with that name —
    /// preferring the current note's folder, then the shortest path.
    func openWikiLink(note: String, heading: String?) {
        guard let root = rootNode?.url.standardizedFileURL, !note.isEmpty, !note.contains("..") else { return }
        let hasExtension = !(note as NSString).pathExtension.isEmpty && FileType.isSupported(URL(fileURLWithPath: note))
        let fileName = hasExtension ? note : note + ".md"
        let currentFolder = activeTab?.url.deletingLastPathComponent().standardizedFileURL.path
        taskBag.store(Task {
            let found = await Task.detached { Self.wikiLinkTarget(fileName, under: root, from: currentFolder) }.value
            guard !Task.isCancelled else { return }
            guard let found else {
                NSSound.beep()
                return
            }
            openFile(found)
            await scrollToWikiHeading(heading)
        }, for: "wikilink:" + note)
    }

    /// The file a wikilink names under `root`; walks the whole tree, so never on the main thread.
    private nonisolated static func wikiLinkTarget(_ fileName: String, under root: URL, from currentFolder: String?) -> URL? {
        if fileName.contains("/") {
            let direct = root.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: direct.path) { return direct }
        }
        let matches = files(named: (fileName as NSString).lastPathComponent.lowercased(), under: root)
        return WikiLinkResolver.choose(candidates: matches.map(\.path), from: currentFolder)
            .map { URL(fileURLWithPath: $0) }
    }

    /// Files under `root` whose lowercased name is `wanted`, outside Git, MarkView and dependency folders.
    private nonisolated static func files(named wanted: String, under root: URL) -> [URL] {
        var matches: [URL] = []
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                        options: [.skipsPackageDescendants])
        while let url = enumerator?.nextObject() as? URL {
            let name = url.lastPathComponent
            if name == ".git" || name == ProjectPaths.localFolderName || name == "node_modules" { enumerator?.skipDescendants(); continue }
            if name.lowercased() == wanted { matches.append(url.standardizedFileURL) }
        }
        return matches
    }

    /// Scrolls the note just opened to the wikilink's heading, once its page had time to render.
    private func scrollToWikiHeading(_ heading: String?) async {
        guard let heading, !heading.isEmpty else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard !Task.isCancelled else { return }
        NotificationCenter.default.post(.scrollToText, for: self, object: heading, userInfo: ["heading": true])
    }

    /// Open a file referenced by a JSON Canvas file-node. Canvas paths are
    /// vault-root-relative (Obsidian convention); resolve against the workspace
    /// root first, then fall back to the canvas file's own directory. Files the
    /// app can't render are handed to the system default app.
    func openCanvasFileReference(_ path: String) {
        // Reject absolute/escaping paths — canvas files are untrusted input.
        guard !path.hasPrefix("/"), !path.contains("..") else { return }

        var candidates: [URL] = []
        if let root = rootNode?.url {
            candidates.append(root.appendingPathComponent(path))
        }
        if tabs.activeTabIndex >= 0, tabs.activeTabIndex < tabs.openTabs.count {
            let canvasDir = tabs.openTabs[tabs.activeTabIndex].url.deletingLastPathComponent()
            candidates.append(canvasDir.appendingPathComponent(path))
        }

        guard let target = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            AppLog.workspace.error("Canvas file reference not found: \(path)")
            return
        }

        if FileType.isOpenable(target) {
            openFile(target)
        } else {
            NSWorkspace.shared.open(target)
        }
    }

    /// Check if a file belongs to the currently open workspace
    private func isFileInCurrentWorkspace(_ url: URL) -> Bool {
        guard project.hasWorkspace else { return false }
        // A pull request's copy of a project file (MarkView's cache, opened from the PR
        // X-Ray) belongs to the open project: it must not turn it into a single-file workspace.
        if codeXRay.architecture.review.prRelativePath(for: url) != nil { return true }
        return project.contains(url)
    }
}
