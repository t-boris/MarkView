import AppKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The fields of a map action as the page sent them.
private struct ResearchMapFields {
    let raw: [String: Any]

    subscript(_ key: String) -> Any? { raw[key] }
    func string(_ key: String) -> String { (raw[key] as? String) ?? "" }
    func integer(_ key: String) -> Int? {
        guard let value = (raw[key] as? NSNumber)?.doubleValue, value.isFinite, abs(value) < 1e9 else { return nil }
        return Int(value.rounded())
    }
    /// An integer that may be cleared: absent leaves it alone, null clears it, a number sets it. Anything else
    /// becomes 0, which the map refuses with its own message.
    func clearableInteger(_ key: String) -> Int?? {
        guard let value = raw[key] else { return nil }
        if value is NSNull { return .some(nil) }
        return .some(integer(key) ?? 0)
    }
}

/// What an action came to, for the answer to the page.
private struct ResearchMapActionResult {
    var created = ""
    var notice: String
    var change: ResearchMapChange?
}

/// The actions the map view sends.
extension ResearchMapController {
    /// One action of the map view (bridge message "researchMap"). Validation of every field happens here, at
    /// the boundary; the rules of the map itself are in `ResearchMap`. Returns the answer for the page, or nil
    /// when the tab the page names is gone.
    /// `carriedNotice`: a one-line message that is already known (the result of a picture saved off the main thread).
    func handleAction(_ action: String, payload: [String: Any], documentID: UUID?, carriedNotice: String = "") -> Reply? {
        // The action name comes from the page: it is logged only as plain letters.
        let loggedAction = String(action.filter { $0.isLetter }.prefix(24))
        guard let file = host?.researchEditorFile(documentID: documentID, event: "research map \(loggedAction)") else { return nil }
        // Edits saved in another editor appear in the map: the watcher reloads the tab (DEC-006).
        host?.researchWatchOpenFiles()
        settleInterrupted(file, stopping: action == "cancel")

        let fields = ResearchMapFields(raw: payload)
        var result = ResearchMapActionResult(notice: carriedNotice)
        switch action {
        case "snapshot":
            break
        case "addChild", "update", "numberChildren", "delete":
            editNode(action, fields: fields, file: file, result: &result)
        case "move", "moveVisual", "link", "unlink", "layout":
            arrange(action, fields: fields, file: file, result: &result)
        case "develop", "describe", "correct", "investigate", "draw":
            result.notice = startNodeJob(action, fields: fields, file: file)
        case "export", "translate", "continue":
            result.notice = startMapJob(action, fields: fields, file: file)
        case "cancel":
            jobs.cancelJobs(on: file)   // the map of a job that no longer exists was settled above
        case "open":
            result.notice = openSource(fields.string("source")) ?? ""
        default:
            AppLog.workspace.debug("unknown research map action \(loggedAction)")
            return nil
        }

        switch result.change {
        case .rejected(let reason)?, .unreadable(let reason)?: result.notice = reason
        default: break
        }
        let current = self.text(of: file) ?? ""
        return Reply(json: snapshotJSON(text: current, file: file, created: result.created, notice: result.notice), content: current)
    }

    private func editNode(_ action: String, fields: ResearchMapFields, file: URL, result: inout ResearchMapActionResult) {
        switch action {
        case "addChild":
            var created = result.created
            result.change = update(file) { created = try $0.addChild(parent: fields.string("parent"), title: fields.string("title")) }
            result.created = created
        case "update":
            result.change = updateNode(fields, file: file)
        case "numberChildren":
            let clear = (fields["clear"] as? Bool) ?? false
            result.change = update(file) { _ = try $0.numberChildren(of: fields.string("id"), clear: clear) }
        default:
            result.change = update(file) { _ = try $0.delete(id: fields.string("id")) }
        }
    }

    private func updateNode(_ fields: ResearchMapFields, file: URL) -> ResearchMapChange {
        // A number, a width and a height are set with an integer and cleared with null; an absent key leaves it alone.
        let number = fields.clearableInteger("number"), width = fields.clearableInteger("width"), height = fields.clearableInteger("height")
        return update(file) { map in
            try map.update(id: fields.string("id"), .init(
                title: fields["title"] as? String,
                tags: fields["tags"] as? [String],
                color: fields["color"] as? String,
                description: fields["description"] as? String,
                icon: fields["icon"] as? String,
                image: fields["image"] as? String,
                number: number,
                shape: fields["shape"] as? String,
                width: width,
                height: height,
                visual: fields["visual"] as? String))
        }
    }

    private func arrange(_ action: String, fields: ResearchMapFields, file: URL, result: inout ResearchMapActionResult) {
        switch action {
        case "move":
            // An arrow dragged from the new parent onto a node (REQ-015): the node and its subtree become the parent's last child.
            result.change = update(file) { try $0.move(id: fields.string("id"), to: fields.string("parent")) }
        case "moveVisual":
            guard let x = fields.integer("x"), let y = fields.integer("y") else {
                result.notice = "That position is not valid."
                return
            }
            result.change = update(file) { try $0.moveVisual(id: fields.string("id"), x: x, y: y) }
        case "link":
            result.change = update(file) { try $0.link(fields.string("from"), fields.string("to")) }
        case "unlink":
            result.change = update(file) { $0.unlink(fields.string("from"), fields.string("to")) }
        default:
            result.change = update(file) { try $0.applyLayout(id: fields.string("id"), layout: fields.string("layout")) }
        }
    }

    /// Starts the AI job on one node; returns the notice for the page.
    private func startNodeJob(_ action: String, fields: ResearchMapFields, file: URL) -> String {
        let node = fields.string("id")
        switch action {
        case "develop":
            // Expand topic: the direction is optional (empty: the assistant chooses the sub-topics).
            let direction = fields.string("direction").trimmingCharacters(in: .whitespacesAndNewlines)
            return jobs.developMap(file: file, node: node, direction: String(direction.prefix(2000))) ?? ""
        case "describe":
            return jobs.describeMap(file: file, node: node) ?? ""
        case "correct":
            let note = fields.string("note").trimmingCharacters(in: .whitespacesAndNewlines)
            if note.isEmpty { return "Say what is wrong with this node." }
            return jobs.correctMap(file: file, node: node, note: String(note.prefix(2000))) ?? ""
        case "investigate":
            return jobs.investigateMap(file: file, node: node) ?? ""
        default:
            return jobs.drawMap(file: file, node: node, kindID: fields.string("kind"), instruction: fields.string("instruction")) ?? ""
        }
    }

    /// Starts the AI job on the whole map; returns the notice for the page.
    private func startMapJob(_ action: String, fields: ResearchMapFields, file: URL) -> String {
        switch action {
        case "export":
            let kind = fields.string("kind")
            guard kind == "markdown" || kind == "pdf" else { return "Choose Markdown report or PDF." }
            return jobs.reportMap(file: file, kind: kind, language: fields.string("language")) ?? ""
        case "translate":
            return jobs.translateMap(file: file, language: fields.string("language"), mode: fields.string("mode")) ?? ""
        default:
            return jobs.continueMap(file: file) ?? ""
        }
    }

    /// Opens the source of a finding: a web address in the browser, a project file (with an optional
    /// `:line` or `:from-to` suffix) in a tab. Returns a one-line reason when it cannot.
    private func openSource(_ source: String) -> String? {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let url = URL(string: text) else { return "That web address is not valid." }
            NSWorkspace.shared.open(url)
            return nil
        }
        guard let root = project.root?.standardizedFileURL else { return "No project is open." }
        var path = text
        var line: Int?
        var endLine: Int?
        if let match = text.range(of: #":(\d+)(?:-(\d+))?$"#, options: .regularExpression) {
            let numbers = text[match].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            line = numbers.first
            endLine = numbers.count > 1 ? numbers[1] : nil
            path = String(text[..<match.lowerBound])
        }
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return "Only files inside the project can be opened." }
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let url = base.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard url.path.hasPrefix(base.path + "/"), FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return "The file \(path) does not exist in the project." }
        host?.openFile(url, line: line, endLine: endLine)
        return nil
    }
}
