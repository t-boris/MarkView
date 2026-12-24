import AppKit
import UserNotifications
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Connects the questions of the assistants to this app: the tool server they come through, the windows that show them, and the macOS
/// notification for a question whose project has no window in front. That one names the work and nothing of the question.
struct AssistantNotifier: AssistantQuestionsHost {
    static func start() {
        AssistantQuestions.shared.start(host: AssistantNotifier(), record: .standard)
        if UNUserNotificationCenter.current().delegate == nil {
            UNUserNotificationCenter.current().delegate = ProjectOperationNotificationRouter.shared
        }
    }

    var endpoint: AssistantQuestions.Endpoint? { AgentToolServer.callEndpoint }

    func isInFront(_ project: String?) -> Bool {
        guard NSApp.isActive else { return false }
        return AgentToolServer.liveWindows().contains { _, window, workspace in
            guard workspace.hostWindow?.isKeyWindow == true else { return false }
            return project == nil || AssistantQuestions.key(of: window.root()) == project
        }
    }

    func announce(_ question: AssistantQuestion) {
        guard !isInFront(question.asker.project) else { return }
        // The first question asks for the permission; the notification is added once the person has decided.
        // task: one notification; it only talks to the notification centre and holds nothing of a window
        Task { @MainActor in
            guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true else { return }
            let request = UNNotificationRequest(identifier: "assistant-\(question.id.uuidString)", content: Self.content(for: question), trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    static func content(for question: AssistantQuestion) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = question.asker.name
        content.body = "A question is waiting for your answer."
        content.userInfo = [ProjectOperationNotificationRouter.assistantProject: question.asker.project ?? ""]
        return content
    }
}
