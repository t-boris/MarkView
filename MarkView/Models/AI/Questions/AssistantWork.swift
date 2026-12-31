import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A work of the app that asks the assistant in the background: one `AIOperation`, repairs included. Its questions, progress notes and
/// end are shown under its name.
struct AssistantWork: Sendable {
    let id = UUID()
    let name: String
    let project: URL?
    /// Where its result is read; nil when a job files it under a document or the feature shows the assumptions itself.
    let screen: Screen?

    init(operation: AssistantOperation, project: URL?) {
        name = operation.title
        screen = operation.screen
        self.project = project
    }

    /// The screens that show results of background works beside others: the assumptions of such a work are shown at the top of its screen.
    enum Screen: String, Sendable {
        case qa, cockpit, uiStudio, discussions, presentations, deployments, changeReview, xray, insight, prototype
    }

    var asker: AssistantAsker {
        AssistantAsker(id: id, kind: .background, name: name, project: AssistantQuestions.key(of: project))
    }
}
