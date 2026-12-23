import Foundation
import MarkViewCore

extension CodeAndXRayCoordinator {
    // MARK: - Code explanations

    private func explainDirectory(for url: URL) -> URL {
        // A pull request's or organism snapshot's copy of a project file keeps its notes with the project's.
        if (architecture.review.prRelativePath(for: url) != nil || architecture.organism.relativePath(for: url) != nil),
           let root = project.root {
            return ProjectPaths.explainCacheFolder(root)
        }
        return project.cacheDirectory(for: url).appendingPathComponent("explain", isDirectory: true)
    }

    /// Project path of a file in the code viewer. A file shown from a fetched pull request
    /// (MarkView's cache) counts as that project path, so its notes, explanations and PR
    /// lens are all about the same file.
    private func codePath(for url: URL) -> String {
        architecture.review.prRelativePath(for: url)
            ?? architecture.organism.relativePath(for: url)
            ?? project.relativePath(of: url)
    }

    /// Load cached notes for a code file that just opened.
    func prepareCodeNotes(for url: URL) {
        codeExplain.load(path: codePath(for: url), directory: explainDirectory(for: url))
        codeNav.sendState(url: url)
    }

    /// The margin panel state for `url`, as a JSON object literal.
    func codeNotesJSON(for url: URL) -> String {
        let content = host?.openTabContent(for: url) ?? ""
        let path = codePath(for: url)
        return codeExplain.payloadJSON(path: path, content: content, filters: aiFilters,
                                       pr: architecture.review.prFileNotes(path: path, content: content),
                                       search: architecture.filters.searchNotes(path: path))
    }

    /// Start an explanation of a file's notes when it has none yet.
    func explainIfNeeded(_ url: URL) {
        prepareCodeNotes(for: url)
        if codeExplain.explanations[codePath(for: url)] == nil {
            handleCodeAction("explain", payload: [:], url: url)
        }
    }

    // MARK: - Explain with AI

    /// "Explain with AI — everything related" on a code element: the X-Ray's ⚡ search for
    /// it, with everything connected to it in red.
    func explainSymbol(name: String, path: String, line: Int) {
        guard project.root != nil, CodeNavigator.isNavigable(name) else { return }
        let criterion = "\(name) — \((path as NSString).lastPathComponent):\(line)"
        architecture.filters.searchSymbols[criterion] = XRaySearch.Symbol(name: name, path: path, line: line)
        setTemporaryFilter(criterion)
        openArchitecture()
        if let id = temporaryFilter?.id { architecture.filters.activate(filterId: id) }
    }

    /// Requests from the code viewer's margin panel.
    func handleCodeAction(_ action: String, payload: [String: Any], url: URL) {
        guard let content = host?.openTabContent(for: url) else { return }
        let root = project.root ?? url.deletingLastPathComponent()
        let path = codePath(for: url)
        switch action {
        case "explain", "rate", "freshness", "explainPR":
            let place = CodeExplainStore.Workplace(root: root, directory: explainDirectory(for: url), db: project.database)
            handleNotesAction(action, payload: payload, file: (path, content), in: place)
        case "createFilter", "tempFilter":
            handleFilterAction(action, payload: payload)
        case "explainSymbol":
            guard let name = payload["name"] as? String else { return }
            explainSymbol(name: name, path: path, line: (payload["line"] as? NSNumber)?.intValue ?? 1)
        case "navDefinition", "navUsages", "navOpen", "navBack", "navForward", "askAI", "askStop":
            handleNavigation(action, payload: payload, url: url, path: path, root: root)
        default:
            break
        }
    }

    /// A new filter from the viewer: kept under its name, or typed once.
    private func handleFilterAction(_ action: String, payload: [String: Any]) {
        let criterion = payload["criterion"] as? String ?? ""
        if action == "createFilter" {
            createFilter(name: payload["name"] as? String ?? "", criterion: criterion)
        } else {
            setTemporaryFilter(criterion)
        }
    }

    /// Explanations, ratings and freshness of the file in the viewer.
    private func handleNotesAction(_ action: String, payload: [String: Any], file: (path: String, content: String),
                                   in place: CodeExplainStore.Workplace) {
        switch action {
        case "explain":
            codeExplain.explain(path: file.path, content: file.content, root: place.root, directory: place.directory, db: place.db)
        case "rate":
            let id = payload["filter"] as? String ?? ImportanceRater.importance.id
            guard let filter = aiFilters.first(where: { $0.id == id }) else { return }
            codeExplain.rate(path: file.path, content: file.content, filter: filter, in: place)
        case "freshness":
            codeExplain.freshness(path: file.path, root: place.root, directory: place.directory)
        case "explainPR":
            architecture.review.explainPRFile(path: file.path, root: place.root, db: place.db)
        default:
            break
        }
    }

    /// Go to definition, find usages, history and AI questions from the code viewer.
    private func handleNavigation(_ action: String, payload: [String: Any], url: URL, path: String, root: URL) {
        let line = (payload["line"] as? NSNumber)?.intValue ?? 1
        let here = CodeNavigationStore.Place(url: url.standardizedFileURL, line: line)
        switch action {
        case "navDefinition", "navUsages":
            guard let name = payload["name"] as? String else { return }
            if action == "navUsages" {
                codeNav.findUsages(name: name, url: url, path: path, root: root)
            } else {
                let site = CodeNavigationStore.SymbolSite(name: name, line: line, url: url, path: path, root: root)
            codeNav.goToDefinition(site, open: navigationOpener)
            }
        case "navOpen":
            openNavigationResult(payload, from: here, path: path, root: root)
        case "navBack":
            codeNav.goBack(current: here, open: navigationOpener)
        case "navForward":
            codeNav.goForward(current: here, open: navigationOpener)
        case "askAI":
            askAboutCode(payload, url: url, path: path, root: root)
        case "askStop":
            if let id = payload["id"] as? String { codeNav.stopAnswer(id: id) }
        default:
            break
        }
    }

    private var navigationOpener: (URL, Int) -> Void {
        { [weak self] target, line in self?.host?.openFile(target, line: line, endLine: nil) }
    }

    /// A result from the viewer's list or a `path:line` in an AI answer: a file inside
    /// the project only. A bare or partial path is looked up by its ending.
    private func openNavigationResult(_ payload: [String: Any], from here: CodeNavigationStore.Place, path: String, root: URL) {
        guard let target = payload["path"] as? String, let targetLine = (payload["target"] as? NSNumber)?.intValue else { return }
        let open = navigationOpener
        let base = root.standardizedFileURL.path + "/"
        let file = root.appendingPathComponent(target).standardizedFileURL
        if file.path.hasPrefix(base), FileManager.default.fileExists(atPath: file.path) {
            codeNav.jump(from: here, to: file, line: targetLine, open: open)
            return
        }
        let suffix = "/" + target.trimmingCharacters(in: CharacterSet(charactersIn: "./"))
        tasks.store(Task {
            let match = await Task.detached(priority: .userInitiated) {
                Self.nearestFile(endingWith: suffix, root: root, to: path)
            }.value
            guard let match, !Task.isCancelled else { return }
            codeNav.jump(from: here, to: root.appendingPathComponent(match), line: targetLine, open: open)
        }, for: "navOpen")
    }

    /// Of the project files ending with `suffix`, the one nearest to the file the question was about.
    private nonisolated static func nearestFile(endingWith suffix: String, root: URL, to current: String) -> String? {
        let candidates = ArchitectureScanner.listFiles(root: root).filter { ("/" + $0).hasSuffix(suffix) }
        let folder = (current as NSString).deletingLastPathComponent
        return candidates.max { a, b in
            a.commonPrefix(with: folder).count < b.commonPrefix(with: folder).count
        }
    }

    private func askAboutCode(_ payload: [String: Any], url: URL, path: String, root: URL) {
        guard let id = payload["id"] as? String, let question = payload["question"] as? String,
              let snippet = payload["text"] as? String, !snippet.isEmpty else { return }
        let start = (payload["start"] as? NSNumber)?.intValue ?? 1
        let history = (payload["history"] as? [[String: String]]) ?? []
        let selection = CodeNavigationStore.SelectionQuestion(
            id: id, question: question, snippet: snippet, start: start,
            end: (payload["end"] as? NSNumber)?.intValue ?? start, path: path,
            language: FileType.codeLanguage(for: url), history: history, url: url, root: root)
        codeNav.ask(selection, db: project.database)
    }
}
