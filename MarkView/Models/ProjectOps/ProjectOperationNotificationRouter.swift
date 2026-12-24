import AppKit
import UserNotifications

extension Notification.Name {
    /// The notification of a waiting question was clicked. userInfo: `ProjectOperationNotificationRouter.assistantProject`, or none.
    static let assistantQuestionsOpened = Notification.Name("MarkViewAssistantQuestionsOpened")
}

final class ProjectOperationNotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    @MainActor static let shared = ProjectOperationNotificationRouter()

    enum Destination: Equatable, Sendable {
        case cockpit(root: String?, runID: String?)
        case operation(root: String, id: String)
        /// The questions of a project; nil when the asker belongs to none.
        case assistantQuestions(project: String?)
    }

    static let assistantProject = "assistantProject"

    static func destination(for info: [AnyHashable: Any]) -> Destination? {
        if info["cockpitRoot"] != nil {
            return .cockpit(root: info["cockpitRoot"] as? String, runID: info["cockpitRunID"] as? String)
        }
        if let project = info[assistantProject] as? String {
            return .assistantQuestions(project: project.isEmpty ? nil : project)
        }
        guard let root = info["projectOperationRoot"] as? String,
              let id = info["projectOperationID"] as? String else { return nil }
        return .operation(root: root, id: id)
    }

    /// A Cockpit notice and a question are sent when the person is not looking at their window, which can include another window of this app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let info = notification.request.content.userInfo
        completionHandler(info["cockpitRoot"] != nil || info[Self.assistantProject] != nil ? [.banner, .sound] : [])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let destination = Self.destination(for: response.notification.request.content.userInfo) else { return }
        switch destination {
        case .cockpit(let root, let runID): await Self.openCockpit(root: root, runID: runID)
        case .operation(let root, let id): await Self.openOperation(root: root, id: id)
        case .assistantQuestions(let project): await Self.openQuestions(project: project)
        }
    }

    @MainActor
    private static func openCockpit(root: String?, runID: String?) {
        NSApp.activate(ignoringOtherApps: true)
        var userInfo: [String: String] = [:]
        userInfo["cockpitRoot"] = root
        userInfo["cockpitRunID"] = runID
        NotificationCenter.default.post(name: .cockpitNoticeOpened, object: nil, userInfo: userInfo)
    }

    @MainActor
    private static func openQuestions(project: String?) {
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .assistantQuestionsOpened, object: nil, userInfo: project.map { [assistantProject: $0] })
    }

    @MainActor
    private static func openOperation(root: String, id: String) {
        NSApp.activate(ignoringOtherApps: true)
        guard let store = ProjectOperationsStore.existing(rootPath: root), let run = store.runs[id] else { return }
        run.presenter?.operationsHostWindow?.makeKeyAndOrderFront(nil)
        store.openPanel(id: id, presenter: run.presenter)
    }
}
