import Foundation
import MarkViewCore

extension CodeAndXRayCoordinator {
    // MARK: - X-Ray tabs

    /// The store behind an X-Ray tab.
    func xrayStore(for scope: String) -> ArchitectureStore {
        if scope.isEmpty || scope == XRayScope.pullRequest { return architecture }
        if let store = folderXRays[scope] { return store }
        let store = ArchitectureStore()
        store.projectRoot = project.root
        if let root = project.root {
            // Kept in the project's .dde, never inside the folder itself.
            let key = String(ContentHash.of(scope).prefix(24))
            let base = ProjectPaths.xrayFoldersFolder(root)
            store.persistenceFile = base.appendingPathComponent(key + ".json")
            store.cacheDirectory = ProjectPaths.xrayCacheFolder(root)
        }
        store.filters.temporaryFilter = temporaryFilter
        folderXRays[scope] = store
        return store
    }

    /// Every X-Ray store that exists (the project's and the folders').
    var allXRayStores: [ArchitectureStore] { [architecture] + folderXRays.values }

    /// Root folder and database of an X-Ray scope (folder X-Rays keep no database).
    func xrayContext(_ scope: String) -> (root: URL, db: SemanticDatabase?)? {
        guard let root = project.root else { return nil }
        if scope.isEmpty || scope == XRayScope.pullRequest { return (root, project.database) }
        return (root.appendingPathComponent(scope), nil)
    }

    /// Open (or switch to) the project's X-Ray. The first time the folder is scanned;
    /// later openings show the stored result.
    func openArchitecture() {
        openXRayTab(scope: "")
    }

    func openXRayTab(scope: String) {
        guard let root = project.root, let context = xrayContext(scope) else { return }
        host?.showXRayTab(scope: scope, root: root)
        xrayStore(for: scope).open(root: context.root, db: context.db)
    }

    /// A restored X-Ray tab shows what was cached, without a new scan or review during launch.
    func restoreCachedXRay(scope: String) {
        guard let context = xrayContext(scope) else { return }
        xrayStore(for: scope).restoreCached(root: context.root, db: context.db)
    }

    /// The PR X-Ray tab: the project's X-Ray seen through one change — what it touches,
    /// the links it adds or removes, and the AI's architectural reading of it.
    func openPRXRay(source: String?) {
        guard let root = project.root else { return }
        openXRayTab(scope: XRayScope.pullRequest)
        if let source, !source.isEmpty {
            architecture.review.refreshPRSources(root: root)
            // A comparison with an earlier commit can span months of work: it is shown, and analysed when asked.
            architecture.review.analyzeWhenLoaded = HistoricalBaseline.commitHash(fromSourceId: source) == nil
            architecture.review.showPR(source, root: root, db: project.database)
        } else {
            // Nothing chosen yet: everything on this branch vs main, uncommitted included.
            architecture.review.selectDefaultSource = true
            architecture.review.refreshPRSources(root: root)
        }
    }

    /// "Review" on a pull request: its PR X-Ray, with the AI review started once it loads
    /// (unless turned off in Settings).
    func reviewPullRequest(_ number: Int) {
        architecture.review.reviewWhenLoaded = GitHubSettings.autoReview
        openPRXRay(source: "gh:\(number)")
    }

    /// Compare this checkout with another branch in the PR X-Ray. `reverse` shows what `ref` has that this
    /// branch lacks (read from `ref`, nothing is checked out); otherwise this branch's commits and uncommitted
    /// changes against `ref`.
    func compareBranch(_ ref: String, reverse: Bool) {
        guard let root = project.root, GitClient.isPlausibleBranchName(ref) else { return }
        let branch = host?.gitBranch ?? ""
        let current = branch.isEmpty ? "this checkout" : branch
        let title = reverse ? "\(ref) vs \(current): what \(ref) adds"
                            : "\(current) vs \(ref) (commits + uncommitted)"
        openXRayTab(scope: XRayScope.pullRequest)
        // No AI run until asked: Analyze and Review are buttons in the view.
        architecture.review.showComparison(id: (reverse ? "rev:" : "cmp:") + ref, title: title, root: root, db: project.database)
        architecture.review.refreshPRSources(root: root)
    }

    /// X-Ray from the file tree. A folder gets its own X-Ray tab — its own structure,
    /// found and named inside it as if it were the project. A file opens with Explain
    /// (its sections, importance, freshness and filters).
    func openXRay(for url: URL) {
        guard let root = project.root?.standardizedFileURL else { return }
        let target = url.standardizedFileURL
        let isFolder = (try? target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        guard isFolder else {
            host?.explainFile(target)
            return
        }
        openXRayTab(scope: target.path == root.path ? "" : project.relativePath(of: target))
    }

    /// "I need to understand …": the X-Ray's ⚡ search for the question — what takes part is
    /// marked in every view, the answer and its places are on the right, and a file opened from
    /// there shows the places inside it.
    func understandInXRay(_ question: String, attachments: [URL] = []) {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let root = project.root, !text.isEmpty else { return }
        setTemporaryFilter(text)
        openArchitecture()
        if let filter = temporaryFilter {
            architecture.filters.understand(filter: filter, root: root, db: project.database, attachments: attachments)
            architecture.filters.activate(filterId: filter.id)
        }
    }
}
