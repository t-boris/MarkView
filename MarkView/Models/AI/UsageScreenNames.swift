import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// How the AI Usage screen calls what the ledger stores: a stored value is an id, a folder or a raw name.
extension UsageScreenModel {
    /// The name of a value of a breakdown.
    func name(of key: UsageRowKey, by dimension: UsageDimension) -> String {
        let value = key.value
        switch dimension {
        case .work: return UsageWork(rawValue: value)?.title ?? value
        case .project: return Self.projectName(value)
        case .task:
            guard let task = UsageTask(key: value) else { return "Not assigned" }
            return title(of: task, in: project(of: key, in: query))
        case .model: return value.isEmpty ? "The assistant's default model" : value
        case .assistant: return CLITool(rawValue: value)?.displayName ?? value
        case .operation: return Self.operationName(value)
        case .source: return MarkViewCore.UsageSource(rawValue: value)?.title ?? value
        case .session: return value
        }
    }

    /// What is said beside the name, smaller: the kind of a task and, among several projects, whose it is; the folder of a project.
    func note(of key: UsageRowKey, by dimension: UsageDimension) -> String? {
        switch dimension {
        case .task:
            let kind = UsageTask(key: key.value).map { Self.kindName($0.kind) }
            let whose = key.project.map(Self.projectName)
            let parts = [kind, whose].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .project:
            return key.value.isEmpty ? nil : (key.value as NSString).abbreviatingWithTildeInPath
        default:
            return nil
        }
    }

    /// The title of a task: the one its feature, bug, scenario or run has in this window's project, else what the ledger
    /// stores of it.
    func title(of task: UsageTask, in project: String?) -> String {
        if project == self.project, let title = knownTitle(of: task) { return title }
        return task.kind == UsageTask.Kind.cockpit ? "Cockpit run " + task.id.prefix(8) : task.id
    }

    /// The task a row stands for, when it is one of this window's project: the row can be opened.
    func ownTask(of key: UsageRowKey) -> UsageTask? {
        guard let task = UsageTask(key: key.value), project(of: key, in: query) == project else { return nil }
        return task
    }

    static func projectName(_ folder: String) -> String {
        folder.isEmpty ? "No project" : URL(fileURLWithPath: folder).lastPathComponent
    }

    static func operationName(_ id: String) -> String {
        if let title = AssistantOperation.title(ofStored: id) { return title }
        switch id {
        case SessionLogFold.operation: return "Assistant session"
        case SessionLogFold.subagent: return "Subagent of a session"
        default: return id
        }
    }

    static func kindName(_ kind: String) -> String {
        switch kind {
        case UsageTask.Kind.feature: return "Feature"
        case UsageTask.Kind.bug: return "Bug"
        case UsageTask.Kind.cockpit: return "Cockpit run"
        case UsageTask.Kind.qa: return "QA scenario"
        default: return kind
        }
    }
}
