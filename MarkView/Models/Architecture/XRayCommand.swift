import Foundation
import MarkViewCore

/// What an X-Ray tab's page asks for, parsed from its bridge message (`AR-14` step 11). The page sends an action name and a loose
/// payload; this turns them into one case with typed arguments, so what the page may ask is listed in one place and a request that is
/// malformed (a missing id, an unknown pull-request operation, no pull-request number) is dropped before it reaches a store.
/// `CodeAndXRayCoordinator` performs a command; nothing here knows a store, a tab or the window.
enum XRayCommand: Equatable {
    /// What the project's operations strip (Run, Open, Edit, discovery) can do; only the project's own X-Ray has the strip.
    enum Operation: Equatable {
        case run(id: String), open(id: String), edit(id: String), add
        case adopt(id: String), discover, cancelDiscovery, dismissReport
        case acceptProposal(index: Int), rejectProposal(index: Int), addUnknown(index: Int)
    }

    /// Opening a file from the page: the places inside it to show and, for Markdown, the text to scroll to.
    struct OpenFile: Equatable {
        var path: String
        var line: Int?
        var endLine: Int?
        var find: String?
        /// From the ⚡ search's answer: the viewer opens on the search's places in the file.
        var fromSearch: Bool
        /// From the PR X-Ray: the viewer opens on the change.
        var fromPR: Bool
        var explain = false
    }

    /// An answer's source (document, pull request or commit) the person opened.
    struct Finding: Equatable {
        var path: String
        var index: Int
    }

    enum OrganismMappingKind: String, Equatable, Sendable {
        case serviceOperation
        case serviceOnly
    }

    struct OrganismMappingSave: Equatable, Sendable {
        var kind: OrganismMappingKind
        var id: String?
        var service: String
        var operation: String?
        var targetKind: String?
        var modulePath: String?
        var filePath: String?
        var enclosingType: String?
        var functionName: String?
        var line: Int?
    }

    struct OrganismOpenSource: Equatable, Sendable {
        var snapshotId: String
        var path: String
        var line: Int?
        var endLine: Int?
    }

    /// What the Development view's controls ask for; the view is one per open project, so every X-Ray tab follows.
    enum Development: Equatable {
        case turn(on: Bool)
        case startOver
        /// The line-by-line difference of a differing file from the session baseline, by its path in the project.
        case openDiff(path: String)
        /// Leave a folder's or a change's tab for the X-Ray of the whole project.
        case wholeProject
    }

    case operation(Operation)
    case development(Development)
    case openFile(OpenFile)
    case rescan
    /// The Living view asks for its map of the code.
    case livingBuild
    case livingSearch(query: String, ask: Bool)
    /// The Living view asks what a selected element is about; `target` is its JSON (title and source ranges).
    case livingExplain(target: String)
    case analyze
    case describeBook(path: String?)
    case recursiveInsight(path: String)
    case askBook(question: String)
    case cancelAnalysis
    case temporaryFilter(criterion: String)
    case openPRXRay(source: String?)
    case analyzePR(again: Bool)
    case historyCommits(day: String)
    case compareWithCommit(sha: String)
    case prFileDiff(path: String)
    case explainPRFile(path: String)
    case askPR(question: String, path: String?)
    case filterSearch(filter: String)
    case showPR(source: String)
    case reviewPR(again: Bool)
    case prTasksToTerminal
    case copyPRTasks
    case refreshPRSources
    case prAction(op: String, body: String, method: String)
    case prFindingFix(Finding)
    case prFixAll
    case prFindingExplain(Finding)
    case prFindingComment(Finding)
    case prFindingIssue(Finding)
    case prFindingDismiss(Finding)
    case openURL(URL)
    case setComponent(path: String, component: String)
    case rateImportance(view: String, parent: String, filter: String)
    case createFilter(name: String, criterion: String)
    case deleteFilter(id: String)
    case outlineFile(path: String)
    case saveSearchAnswer(filter: String)
    case retryUnderstanding(filter: String)
    case openUnderstandingSource(filter: String, source: String)
    case explainEdge(view: String, source: String, target: String, kind: String, label: String?, again: Bool)
    case refreshCode
    case traceCode(scope: String, question: String)
    case traceProcess(question: String, target: ProcessTarget = .init(), language: String = "document")
    case discoverProcesses(ProcessTarget, language: String)
    case translateProcess(String, target: ProcessTarget, language: String)
    case processLevel(scenario: String, parent: String?)
    case processSource(scenario: String, node: String, index: Int)
    case setProcessStepQALink(workflowID: String, stepID: String, scenarioID: String)
    case removeProcessStepQALink(workflowID: String, stepID: String)
    case openQAScenario(id: String)
    case describe(view: String, id: String)
    case organismBuild(mode: String?, gitRevision: String?, includeTestsAndDocs: Bool)
    case organismSelectSnapshot(snapshotId: String)
    case organismCaptureLocal
    case organismBoundaryPreview(snapshotId: String, token: String, edit: OrganismBoundaryRules.Edit)
    case organismBoundaryApply(snapshotId: String, token: String)
    case organismCamera(snapshotId: String, camera: OrganismCameraState)
    case organismImportTrace(path: String?)
    case organismSelectRecording(recordingId: String?)
    case organismCompare(recordingIdA: String, recordingIdB: String)
    case organismCompareRevisions(baseRevision: String?, targetRevision: String?, includeTestsAndDocs: Bool)
    case organismDeleteRecording(recordingId: String)
    case organismOpenSource(OrganismOpenSource)
    case organismSearchContent(query: String)
    case organismSaveMapping(OrganismMappingSave)
    case organismDeleteMapping(kind: OrganismMappingKind, id: String)

    /// The pull-request operations the page may ask for.
    static let prOperations: Set<String> = ["approve", "requestChanges", "comment", "merge", "close"]

    /// Whether the command may run for the X-Ray the active tab shows (`activeScope`: "" for the project's, a folder's path, the pull
    /// request's scope, nil when the active tab is no X-Ray). The operations strip belongs to the project's own X-Ray.
    func isAllowed(inScope activeScope: String?) -> Bool {
        if case .operation = self { return activeScope == "" }
        return true
    }

    /// The file a page's path names, relative to the X-Ray's folder or absolute. Only a file inside that folder or, for a folder
    /// X-Ray's answer, inside the open project qualifies.
    static func file(at path: String, root: URL, projectRoot: URL) -> URL? {
        let url = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)).standardizedFileURL
        let inside = { (folder: URL) in url.path.hasPrefix(folder.standardizedFileURL.path + "/") }
        return inside(root) || inside(projectRoot) ? url : nil
    }

    /// The part (folder) or chapter (document) the book panel asked for, inside the X-Ray's folder and on disk; the folder itself for an
    /// empty path.
    static func insightTarget(_ relative: String, root: URL) -> URL? {
        let target = relative.isEmpty ? root : root.appendingPathComponent(relative).standardizedFileURL
        guard target.path == root.standardizedFileURL.path || target.path.hasPrefix(root.standardizedFileURL.path + "/"),
              FileManager.default.fileExists(atPath: target.path) else { return nil }
        return target
    }
}
