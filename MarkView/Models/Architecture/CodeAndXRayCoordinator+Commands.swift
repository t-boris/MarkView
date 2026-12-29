import AppKit

extension CodeAndXRayCoordinator {
    /// The X-Ray a command runs on.
    struct XRayTarget {
        let scope: String
        let root: URL
        let db: SemanticDatabase?
        let store: ArchitectureStore
    }

    // MARK: - Requests from an X-Ray page

    /// Requests from an X-Ray tab's web view, for the X-Ray of the active tab.
    func handleArchitectureAction(_ action: String, payload: [String: Any]) {
        guard let command = XRayCommand.parse(action, payload: payload) else { return }
        perform(command)
    }

    /// Carries out `command` on the X-Ray of the active tab (the project's when the active tab is not an X-Ray).
    func perform(_ command: XRayCommand) {
        // The X-Ray the active tab shows; nil when the active tab is not an X-Ray at all.
        let activeScope = host?.activeXRayScope
        let scope = activeScope ?? ""
        guard command.isAllowed(inScope: activeScope), let (root, db) = xrayContext(scope) else { return }
        let target = XRayTarget(scope: scope, root: root, db: db, store: xrayStore(for: scope))
        switch command {
        case .operation, .openFile, .openURL:
            performOpening(command, on: target)
        case .development(let request):
            performDevelopment(request)
        case .rescan, .livingBuild, .livingSearch, .livingExplain, .livingRevisions, .livingCompare, .livingScenario, .livingSource, .livingRegroup, .livingContact, .bookBuild, .bookStop, .analyze, .describeBook, .recursiveInsight, .cancelAnalysis, .refreshCode, .traceCode:
            performAnalysis(command, on: target)
        case .setComponent, .outlineFile, .explainEdge, .describe:
            performElementRequest(command, on: target)
        case .askBook, .temporaryFilter, .filterSearch, .rateImportance, .createFilter, .deleteFilter, .saveSearchAnswer,
             .retryUnderstanding, .openUnderstandingSource:
            performSearch(command, on: target)
        case .openPRXRay, .analyzePR, .historyCommits, .compareWithCommit, .showPR, .reviewPR, .refreshPRSources, .prAction,
             .prFileDiff, .explainPRFile, .askPR, .prTasksToTerminal, .copyPRTasks, .prFindingFix, .prFixAll,
             .prFindingExplain, .prFindingComment, .prFindingIssue, .prFindingDismiss:
            performPullRequest(command, on: target)
        case .traceProcess, .discoverProcesses, .translateProcess, .processLevel, .processSource, .setProcessStepQALink,
             .removeProcessStepQALink, .openQAScenario:
            performProcess(command, on: target)

        }
    }

    /// Operations of the project, files and links the page opens.
    private func performOpening(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        switch command {
        case .operation(let operation):
            perform(operation, deploymentNodes: { architecture.snapshot?.view("deployment")?.nodes.filter { $0.kind != "step" } ?? [] })
        case .openFile(let request):
            openFile(request, root: target.root, architecture: architecture)
        case .openURL(let url):
            NSWorkspace.shared.open(url)
        default:
            break
        }
    }

    /// The Development view's controls. The view belongs to the project, not to the tab that asked.
    private func performDevelopment(_ request: XRayCommand.Development) {
        switch request {
        case .turn(let on):
            development.setOn(on)
        case .startOver:
            development.startOver()
        case .openDiff(let path):
            if development.inspect(path) { host?.showFileChangeViewer() }
        case .wholeProject:
            openArchitecture()
        }
    }

    private func performPullRequest(_ command: XRayCommand, on target: XRayTarget) {
        switch command {
        case .prFileDiff, .explainPRFile, .askPR, .prTasksToTerminal, .copyPRTasks:
            performPullRequestFiles(command, on: target)
        case .prFindingFix, .prFixAll, .prFindingExplain, .prFindingComment, .prFindingIssue, .prFindingDismiss:
            performPullRequestFinding(command, on: target)
        case .analyzePR, .reviewPR, .prAction:
            performPullRequestReview(command, on: target)
        default:
            performPullRequestComparison(command, on: target)
        }
    }

    /// One element of a view: its component, outline, link or description.
    private func performElementRequest(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        let db = target.db
        switch command {
        case .setComponent(let path, let component):
            architecture.setComponent(path: path, component: component, db: db)
        case .outlineFile(let path):
            architecture.outlineFile(path: path, root: root, db: db)
        case .explainEdge(let view, let source, let target, let kind, let label, let again):
            let link = ArchitectureStore.EdgeLink(view: view, source: source, target: target, kind: kind, label: label)
            architecture.explainEdge(link, root: root, db: db, fresh: again)
        case .describe(let view, let id):
            architecture.describe(viewId: view, nodeId: id, root: root, db: db)
        default:
            break
        }
    }

    /// Scanning, analysis and the book.
    private func performAnalysis(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        let db = target.db
        switch command {
        case .rescan:
            architecture.scan(root: root, db: db)
        case .bookBuild:
            architecture.living.writeBook(root: root, scope: target.scope, context: architecture.bookContext(root: root))
        case .bookStop:
            architecture.living.stopBook()
        case .livingBuild:
            architecture.living.build(root: root, scope: target.scope)
        case .livingSearch(let query, let ask):
            architecture.living.search(query, ask: ask, root: root, scope: target.scope)
        case .livingExplain(let target):
            architecture.living.explain(target, root: root)
        case .livingRevisions, .livingCompare, .livingScenario, .livingSource, .livingRegroup, .livingContact:
            performLivingTool(command, living: architecture.living, root: root)
        case .analyze:
            architecture.analyze(root: root, db: db)
        case .describeBook(let path):
            // Book view: "Describe this chapter" (path) or "Describe remaining chapters" (no path).
            architecture.describeBook(path: path, root: root, db: db)
        case .recursiveInsight(let relative):
            // Book panel: the insight of a part (folder) or chapter (document) of this X-Ray.
            guard let part = XRayCommand.insightTarget(relative, root: root) else { return }
            host?.startRecursiveInsight(at: part, title: nil)
        case .cancelAnalysis:
            architecture.cancelAnalysis()
        case .refreshCode:
            // The Code view's Refresh (DEC-002): the automatic pipeline now, forced.
            architecture.refreshCode(root: root, db: db)
        case .traceCode(let traceScope, let question):
            architecture.traceCode(scope: traceScope, question: question, root: root, db: db)
        default:
            break
        }
    }

    private func performLivingTool(_ command: XRayCommand, living: LivingMapStore, root: URL) {
        switch command {
        case .livingRevisions: living.revisions(root: root)
        case .livingCompare(let base, let target): living.compare(base: base, target: target, root: root)
        case .livingScenario(let brick): living.scenario(from: brick, root: root)
        case .livingSource(let brick): living.source(of: brick, root: root)
        case .livingRegroup(let rule): living.regroup(rule, root: root)
        case .livingContact(let change): living.change(contact: change, root: root)
        default: break
        }
    }

    /// A question typed into the Book: a temporary filter that is understood and switched on.
    private func askBook(_ question: String, on target: XRayTarget) {
        setTemporaryFilter(question)
        guard let filter = temporaryFilter else { return }
        target.store.filters.understand(filter: filter, root: target.root, db: target.db)
        target.store.filters.activate(filterId: filter.id)
    }

    /// The ⚡ search, AI filters and ratings.
    private func performSearch(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        let db = target.db
        switch command {
        case .askBook(let question):
            askBook(question, on: target)
        case .temporaryFilter(let criterion):
            setTemporaryFilter(criterion)
        case .filterSearch(let filter):
            architecture.filters.searchFilter(filterId: filter, root: root, db: db)
        case .rateImportance(let view, let parent, let filter):
            architecture.filters.rateImportance(viewId: view, parentId: parent, filterId: filter, root: root, db: db)
        case .createFilter(let name, let criterion):
            createFilter(name: name, criterion: criterion)
        case .deleteFilter(let id):
            deleteFilter(id: id)
        case .saveSearchAnswer(let filterId):
            saveSearchAnswer(filterId: filterId, root: root, architecture: architecture)
        case .retryUnderstanding(let filter):
            architecture.filters.retryUnderstanding(filterId: filter, root: root, db: db)
        case .openUnderstandingSource(let filter, let sourceId):
            openUnderstandingSource(filterId: filter, sourceId: sourceId, root: root, architecture: architecture)
        default:
            break
        }
    }
}
