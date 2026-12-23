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

    case operation(Operation)
    case openFile(OpenFile)
    case rescan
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

    /// The command a page message stands for, or nil for an unknown action or a request missing what it needs.
    static func parse(_ action: String, payload p: [String: Any]) -> XRayCommand? {
        func text(_ key: String) -> String { p[key] as? String ?? "" }
        func again() -> Bool { p["again"] as? Bool == true }
        func finding() -> Finding { Finding(path: text("path"), index: p["index"] as? Int ?? -1) }
        func id() -> String? { p["id"] as? String }
        func index() -> Int? { p["index"] as? Int }
        switch action {
        case "operationRun": return id().map { .operation(.run(id: $0)) }
        case "operationOpen": return id().map { .operation(.open(id: $0)) }
        case "operationEdit": return id().map { .operation(.edit(id: $0)) }
        case "operationAdd": return .operation(.add)
        case "operationAdopt": return id().map { .operation(.adopt(id: $0)) }
        case "operationDiscover": return .operation(.discover)
        case "operationCancelDiscovery": return .operation(.cancelDiscovery)
        case "operationDismissReport": return .operation(.dismissReport)
        case "operationAcceptProposal": return index().map { .operation(.acceptProposal(index: $0)) }
        case "operationRejectProposal": return index().map { .operation(.rejectProposal(index: $0)) }
        case "operationAddUnknown": return index().map { .operation(.addUnknown(index: $0)) }
        case "openFile":
            guard let path = p["path"] as? String, !path.isEmpty else { return nil }
            return .openFile(OpenFile(path: path, line: p["line"] as? Int, endLine: p["endLine"] as? Int, find: p["find"] as? String,
                                      fromSearch: p["fromSearch"] as? Bool == true, fromPR: p["fromPR"] as? Bool == true,
                                      explain: p["explain"] as? Bool == true))
        case "rescan": return .rescan
        case "analyze": return .analyze
        case "describeBook": return .describeBook(path: p["path"] as? String)
        case "recursiveInsight": return .recursiveInsight(path: text("path"))
        case "askBook":
            // A question about the book, answered like "I need to understand": what, why, how, origin, with sources.
            let question = text("question").trimmingCharacters(in: .whitespacesAndNewlines)
            return question.isEmpty ? nil : .askBook(question: question)
        case "cancelAnalysis": return .cancelAnalysis
        case "tempFilter": return .temporaryFilter(criterion: text("criterion"))
        case "openPRXRay": return .openPRXRay(source: p["source"] as? String)
        case "openPRNumber":
            // "123", "#123" or a GitHub link ".../pull/123".
            let typed = text("text").trimmingCharacters(in: .whitespaces)
            let number = typed.range(of: #"(\d+)\s*$|pull/(\d+)"#, options: .regularExpression)
                .map { String(typed[$0]).filter(\.isNumber) } ?? ""
            return number.isEmpty ? nil : .openPRXRay(source: "gh:" + number)
        case "analyzePR": return .analyzePR(again: again())
        case "historyCommits": return .historyCommits(day: text("day"))
        case "compareWithCommit": return .compareWithCommit(sha: text("sha"))
        case "prFileDiff": return .prFileDiff(path: text("path"))
        case "explainPRFile": return .explainPRFile(path: text("path"))
        case "askPR":
            let path = p["path"] as? String
            return .askPR(question: text("question"), path: path?.isEmpty == true ? nil : path)
        case "filterSearch": return .filterSearch(filter: text("filter"))
        case "showPR": return .showPR(source: text("source"))
        case "reviewPR": return .reviewPR(again: again())
        case "prTasksToTerminal": return .prTasksToTerminal
        case "copyPRTasks": return .copyPRTasks
        case "refreshPRSources": return .refreshPRSources
        case "prAction":
            // op: approve | requestChanges | comment | merge | close; method: merge | squash | rebase.
            let op = text("op")
            guard prOperations.contains(op) else { return nil }
            return .prAction(op: op, body: text("body"), method: p["method"] as? String ?? "squash")
        case "prFindingFix": return .prFindingFix(finding())
        case "prFixAll": return .prFixAll
        case "prFindingExplain": return .prFindingExplain(finding())
        case "prFindingComment": return .prFindingComment(finding())
        case "prFindingIssue": return .prFindingIssue(finding())
        case "prFindingDismiss": return .prFindingDismiss(finding())
        case "openURL":
            // Only GitHub links, opened in the browser.
            guard let link = URL(string: text("url")), link.scheme == "https", link.host == "github.com" else { return nil }
            return .openURL(link)
        case "setComponent": return .setComponent(path: text("path"), component: text("component"))
        case "rateImportance":
            return .rateImportance(view: p["view"] as? String ?? "modules", parent: text("parent"),
                                   filter: p["filter"] as? String ?? "importance")
        case "createFilter": return .createFilter(name: text("name"), criterion: text("criterion"))
        case "deleteFilter": return .deleteFilter(id: text("id"))
        case "outlineFile":
            guard let path = p["path"] as? String, !path.isEmpty else { return nil }
            return .outlineFile(path: path)
        case "saveSearchAnswer": return .saveSearchAnswer(filter: text("filter"))
        case "retryUnderstanding": return .retryUnderstanding(filter: text("filter"))
        case "openUnderstandingSource": return .openUnderstandingSource(filter: text("filter"), source: text("source"))
        case "explainEdge":
            guard let source = p["source"] as? String, let target = p["target"] as? String else { return nil }
            return .explainEdge(view: p["view"] as? String ?? "modules", source: source, target: target,
                                kind: p["kind"] as? String ?? "uses", label: p["label"] as? String, again: again())
        case "refreshCode": return .refreshCode
        case "traceCode":
            guard let scope = p["scope"] as? String, let question = p["question"] as? String else { return nil }
            return .traceCode(scope: scope, question: question)
        case "discoverProcesses", "translateProcess", "traceProcess":
            let language = p["language"] as? String ?? ActionOutputLanguage.documentLanguage
            guard let target = ProcessTarget.parse(p), ActionOutputLanguage.options.contains(where: { $0.value == language }) else { return nil }
            if action == "discoverProcesses" { return .discoverProcesses(target, language: language) }
            if action == "translateProcess" {
                let scenario = text("scenario")
                guard !scenario.isEmpty, scenario.count <= 128, language != ActionOutputLanguage.documentLanguage else { return nil }
                return .translateProcess(scenario, target: target, language: language)
            }
            let question = text("question").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !question.isEmpty, question.count <= 4000 else { return nil }
            return .traceProcess(question: question, target: target, language: language)
        case "processLevel":
            let scenario = text("scenario")
            guard !scenario.isEmpty, scenario.count <= 128 else { return nil }
            let parent = p["parent"] as? String
            guard (parent?.count ?? 0) <= 96 else { return nil }
            return .processLevel(scenario: scenario, parent: parent?.isEmpty == true ? nil : parent)
        case "processSource":
            let scenario = text("scenario"), node = text("node")
            guard !scenario.isEmpty, scenario.count <= 128, !node.isEmpty, node.count <= 96,
                  let index = p["index"] as? Int, (0..<8).contains(index) else { return nil }
            return .processSource(scenario: scenario, node: node, index: index)
        case "setProcessStepQALink":
            let workflowID = text("workflowID"), stepID = text("stepID"), scenarioID = text("scenarioID")
            guard !workflowID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, workflowID.count <= 128,
                  WorkflowQALinkStore.isValidStepID(stepID),
                  !scenarioID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, scenarioID.count <= 128 else {
                return nil
            }
            return .setProcessStepQALink(workflowID: workflowID, stepID: stepID, scenarioID: scenarioID)
        case "removeProcessStepQALink":
            let workflowID = text("workflowID"), stepID = text("stepID")
            guard !workflowID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, workflowID.count <= 128,
                  WorkflowQALinkStore.isValidStepID(stepID) else { return nil }
            return .removeProcessStepQALink(workflowID: workflowID, stepID: stepID)
        case "openQAScenario":
            let scenarioID = text("id")
            guard !scenarioID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, scenarioID.count <= 128 else {
                return nil
            }
            return .openQAScenario(id: scenarioID)
        case "describe": return .describe(view: p["view"] as? String ?? "modules", id: text("id"))
        case "organismBuild":
            let modeRaw = (p["mode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let mode: String?
            if let modeRaw, !modeRaw.isEmpty {
                guard modeRaw == "live" || modeRaw == "commit" else { return nil }
                mode = modeRaw
            } else {
                mode = nil
            }
            let includeTestsAndDocs = p["includeTestsAndDocs"] as? Bool == true
            let rev = (p["gitRevision"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let rev, !rev.isEmpty {
                guard rev.count <= 128, !rev.hasPrefix("-") else { return nil }
                return .organismBuild(mode: mode, gitRevision: rev, includeTestsAndDocs: includeTestsAndDocs)
            }
            return .organismBuild(mode: mode, gitRevision: nil, includeTestsAndDocs: includeTestsAndDocs)
        case "organismSelectSnapshot":
            let snapId = text("snapshotId").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !snapId.isEmpty, snapId.count <= 256 else { return nil }
            return .organismSelectSnapshot(snapshotId: snapId)
        case "organismBoundaryPreview", "organismBoundaryApply":
            let snapshot = text("snapshotId"), token = text("token")
            guard !snapshot.isEmpty, snapshot.utf8.count <= 256, UUID(uuidString: token) != nil else { return nil }
            if action == "organismBoundaryApply" { return .organismBoundaryApply(snapshotId: snapshot, token: token) }
            guard let kind = OrganismBoundaryRules.Edit.Kind(rawValue: text("kind")),
                  let ids = (p["members"] ?? [String]()) as? [String], ids.count <= 50_000,
                  ids.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 4096 }),
                  ["source", "target", "name", "ruleId"].allSatisfy({ p[$0] == nil || (p[$0] is String && text($0).utf8.count <= 4096) })
            else { return nil }
            let edit = kind == .remove || kind == .repair
                ? OrganismBoundaryRules.Edit(kind: kind, source: text("source"), target: text("target"),
                                             ruleId: text("ruleId"))
                : OrganismBoundaryRules.Edit(kind: kind, source: text("source"), target: text("target"),
                                             name: text("name"), members: ids)
            guard kind == .remove || !edit.source.isEmpty else { return nil }
            switch kind {
            case .rename: guard !edit.name.isEmpty else { return nil }
            case .split, .share: guard !edit.name.isEmpty && !ids.isEmpty else { return nil }
            case .move: guard !edit.target.isEmpty && !ids.isEmpty else { return nil }
            case .merge: guard !edit.target.isEmpty else { return nil }
            case .remove: guard UUID(uuidString: edit.ruleId) != nil else { return nil }
            case .repair: guard UUID(uuidString: edit.ruleId) != nil && !edit.target.isEmpty else { return nil }
            }
            return .organismBoundaryPreview(snapshotId: snapshot, token: token, edit: edit)
        case "organismCaptureLocal":
            return .organismCaptureLocal
        case "organismCamera":
            let snapId = text("snapshotId").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !snapId.isEmpty, snapId.count <= 256,
                  let pos = Self.parseVec3(p["position"]),
                  let target = Self.parseVec3(p["target"]) else { return nil }
            let fov = Self.parseDouble(p["fov"]) ?? 45.0
            guard fov.isFinite, fov >= 10, fov <= 120 else { return nil }
            return .organismCamera(snapshotId: snapId, camera: OrganismCameraState(position: pos, target: target, fov: fov))
        case "organismImportTrace":
            let path = (p["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let path, !path.isEmpty {
                guard path.count <= 2048 else { return nil }
                return .organismImportTrace(path: path)
            }
            return .organismImportTrace(path: nil)
        case "organismSelectRecording":
            let recId = (p["recordingId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let recId, !recId.isEmpty {
                guard recId.count <= 256 else { return nil }
                return .organismSelectRecording(recordingId: recId)
            }
            return .organismSelectRecording(recordingId: nil)
        case "organismCompare":
            let idA = text("recordingIdA").trimmingCharacters(in: .whitespacesAndNewlines)
            let idB = text("recordingIdB").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !idA.isEmpty, !idB.isEmpty, idA.count <= 256, idB.count <= 256 else { return nil }
            return .organismCompare(recordingIdA: idA, recordingIdB: idB)
        case "organismCompareRevisions":
            let baseRaw = (p["baseRevision"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let targetRaw = (p["targetRevision"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let base: String? = (baseRaw?.isEmpty == false) ? baseRaw : nil
            let target: String? = (targetRaw?.isEmpty == false) ? targetRaw : nil
            if let base, base.count > 128 || base.hasPrefix("-") { return nil }
            if let target, target.count > 128 || target.hasPrefix("-") { return nil }
            let includeTestsAndDocs = p["includeTestsAndDocs"] as? Bool == true
            return .organismCompareRevisions(
                baseRevision: base,
                targetRevision: target,
                includeTestsAndDocs: includeTestsAndDocs
            )
        case "organismDeleteRecording":
            let recId = text("recordingId").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !recId.isEmpty, recId.count <= 256 else { return nil }
            return .organismDeleteRecording(recordingId: recId)
        case "organismSearchContent":
            // An empty query clears the result; a longer one than any name or phrase is not a search.
            guard let raw = p["query"] as? String, raw.count <= 200 else { return nil }
            return .organismSearchContent(query: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        case "organismOpenSource":
            let path = text("path").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty, path.count <= 2048,
                  !path.hasPrefix("/"),
                  !path.split(separator: "/").contains("..") else { return nil }
            let snapId = text("snapshotId").trimmingCharacters(in: .whitespacesAndNewlines)
            guard snapId.count <= 256 else { return nil }
            let line = (p["line"] as? Int) ?? (p["line"] as? Double).map { Int($0) }
            let endLine = (p["endLine"] as? Int) ?? (p["endLine"] as? Double).map { Int($0) }
            return .organismOpenSource(OrganismOpenSource(
                snapshotId: snapId,
                path: path,
                line: line.flatMap { $0 > 0 ? $0 : nil },
                endLine: endLine.flatMap { $0 > 0 ? $0 : nil }
            ))
        case "organismSaveMapping":
            guard let kind = OrganismMappingKind(rawValue: text("kind")) else { return nil }
            let service = text("service").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !service.isEmpty, service.count <= 256 else { return nil }
            let cleanOpt: (String) -> String? = { key in
                guard let raw = p[key] as? String else { return nil }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : String(trimmed.prefix(1024))
            }
            let targetKind = cleanOpt("targetKind")
            if kind == .serviceOperation {
                guard let op = cleanOpt("operation"), !op.isEmpty else { return nil }
                if let targetKind, !["module", "file", "function"].contains(targetKind) { return nil }
                let line = (p["line"] as? Int) ?? (p["line"] as? Double).map { Int($0) }
                return .organismSaveMapping(OrganismMappingSave(
                    kind: kind,
                    id: cleanOpt("id"),
                    service: service,
                    operation: op,
                    targetKind: targetKind ?? "module",
                    modulePath: cleanOpt("modulePath"),
                    filePath: cleanOpt("filePath"),
                    enclosingType: cleanOpt("enclosingType"),
                    functionName: cleanOpt("functionName"),
                    line: line.flatMap { $0 > 0 ? $0 : nil }
                ))
            } else {
                guard let modulePath = cleanOpt("modulePath"), !modulePath.isEmpty else { return nil }
                return .organismSaveMapping(OrganismMappingSave(
                    kind: kind,
                    id: cleanOpt("id"),
                    service: service,
                    operation: nil,
                    targetKind: "module",
                    modulePath: modulePath,
                    filePath: nil,
                    enclosingType: nil,
                    functionName: nil,
                    line: nil
                ))
            }
        case "organismDeleteMapping":
            guard let kind = OrganismMappingKind(rawValue: text("kind")) else { return nil }
            let id = text("id").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, id.count <= 256 else { return nil }
            return .organismDeleteMapping(kind: kind, id: id)
        default: return nil
        }
    }

    private static func parseDouble(_ value: Any?) -> Double? {
        if let d = value as? Double, d.isFinite { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
    }

    private static func parseVec3(_ value: Any?) -> OrganismVec3? {
        guard let dict = value as? [String: Any],
              let x = parseDouble(dict["x"]),
              let y = parseDouble(dict["y"]),
              let z = parseDouble(dict["z"]) else { return nil }
        return OrganismVec3(x: x, y: y, z: z)
    }
}
