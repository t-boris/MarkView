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
        /// A notification of a page in a browser tab (BUG-190).
        case site(id: String)
    }

    static let assistantProject = "assistantProject"

    static func destination(for info: [AnyHashable: Any]) -> Destination? {
        if info["cockpitRoot"] != nil {
            return .cockpit(root: info["cockpitRoot"] as? String, runID: info["cockpitRunID"] as? String)
        }
        if let id = info[SystemSiteNotifications.idKey] as? String { return .site(id: id) }
        if let project = info[assistantProject] as? String {
            return .assistantQuestions(project: project.isEmpty ? nil : project)
        }
        guard let root = info["projectOperationRoot"] as? String,
              let id = info["projectOperationID"] as? String else { return nil }
        return .operation(root: root, id: id)
    }

    /// How a notification is presented while MarkView is the app in front. A Cockpit notice and a question are sent when the person is
    /// not looking at their window, which can include another window of this app. A page's notification is shown whatever is in
    /// front, as a browser shows it (the page decides when it has something to say), and it stays in Notification Center after
    /// its banner has gone, so a person who was away from the screen finds it.
    static func presentation(for info: [AnyHashable: Any]) -> UNNotificationPresentationOptions {
        if info[SystemSiteNotifications.idKey] != nil { return [.banner, .list, .sound] }
        return info["cockpitRoot"] != nil || info[assistantProject] != nil ? [.banner, .sound] : []
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(Self.presentation(for: notification.request.content.userInfo))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let destination = Self.destination(for: response.notification.request.content.userInfo) else { return }
        switch destination {
        case .cockpit(let root, let runID): await Self.openCockpit(root: root, runID: runID)
        case .operation(let root, let id): await Self.openOperation(root: root, id: id)
        case .assistantQuestions(let project): await Self.openQuestions(project: project)
        case .site(let id): await Self.siteAnswered(id, dismissed: response.actionIdentifier == UNNotificationDismissActionIdentifier)
        }
    }

    /// A click brings the page's tab to the front and reaches the page as `click`; a dismissal reaches it as `close`.
    @MainActor
    private static func siteAnswered(_ id: String, dismissed: Bool) {
        if !dismissed { NSApp.activate(ignoringOtherApps: true) }
        SystemSiteNotifications.shared.answered(id, dismissed: dismissed)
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
