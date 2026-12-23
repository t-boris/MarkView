import AppKit
import Foundation
import UserNotifications

final class ProjectOperationNotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    @MainActor static let shared = ProjectOperationNotificationRouter()

    enum Destination: Equatable, Sendable {
        case cockpit(root: String?, runID: String?)
        case operation(root: String, id: String)
    }

    static func destination(for info: [AnyHashable: Any]) -> Destination? {
        if info["cockpitRoot"] != nil {
            return .cockpit(root: info["cockpitRoot"] as? String, runID: info["cockpitRunID"] as? String)
        }
        guard let root = info["projectOperationRoot"] as? String,
              let id = info["projectOperationID"] as? String else { return nil }
        return .operation(root: root, id: id)
    }

    /// A Cockpit notice is sent when the person is not looking at the run, which can include another window of this app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.content.userInfo["cockpitRoot"] != nil ? [.banner, .sound] : [])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let destination = Self.destination(for: response.notification.request.content.userInfo) else { return }
        switch destination {
        case .cockpit(let root, let runID): await Self.openCockpit(root: root, runID: runID)
        case .operation(let root, let id): await Self.openOperation(root: root, id: id)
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
    private static func openOperation(root: String, id: String) {
        NSApp.activate(ignoringOtherApps: true)
        guard let store = ProjectOperationsStore.existing(rootPath: root), let run = store.runs[id] else { return }
        run.presenter?.operationsHostWindow?.makeKeyAndOrderFront(nil)
        store.openPanel(id: id, presenter: run.presenter)
    }
}
