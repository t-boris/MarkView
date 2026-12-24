import Foundation

/// The app side of `ProjectAgentTools`: performs one tool call against the project of one window
/// (its `FeatureStore`). Reads show the files as the app understands them; writes go through the
/// store, so ids, links and front matter are the ones the app itself would write. Nothing outside the
/// window's project is ever named by a tool: features are chosen by slug among the project's own.
@MainActor
enum ProjectToolRunner {
    private static let cockpitStepTools = ["markview_cockpit_report_progress", "markview_cockpit_complete_step", "markview_cockpit_findings"]

    static func run(_ tool: String, _ args: [String: Any], store: FeatureStore) -> BrowserAgentTools.Reply {
        guard let root = store.root else { return .error("This window has no project folder open.") }
        // The files may have changed since the app last looked (an agent, git, the user's editor).
        if !cockpitStepTools.contains(tool) { store.reloadSync() }
        do {
            return try dispatch(tool, args, store: store, root: root) ?? .error("Unknown tool \(tool).")
        } catch let invalid as ProjectAgentTools.Invalid {
            return .error(invalid.message)
        } catch {
            return .error(error.localizedDescription)
        }
    }

    /// Each family of tools answers its own names; nil means no family knows the tool.
    private static func dispatch(_ tool: String, _ args: [String: Any], store: FeatureStore, root: URL) throws -> BrowserAgentTools.Reply? {
        try cockpitStepTool(tool, args, root: root)
            ?? overviewTool(tool, args, store: store, root: root)
            ?? specificationTool(tool, args, store: store, root: root)
            ?? creatingTool(tool, args, store: store)
            ?? correctingTool(tool, args, store: store)
    }

    /// The project as a whole: the guide, the summary, the workflow and what is still open.
    private static func overviewTool(_ tool: String, _ args: [String: Any], store: FeatureStore, root: URL) throws -> BrowserAgentTools.Reply? {
        switch tool {
        case "markview_guide": return .init(text: ProjectAgentTools.guide(args["topic"] as? String, workflow: store.lifecycle.workflow))
        case "markview_project": return .init(text: project(store, root))
        case "markview_get_workflow": return getWorkflow(store)
        case "markview_propose_workflow": return try proposeWorkflow(store, args)
        case "markview_open_questions": return try openQuestions(store, args)
        default: return nil
        }
    }

    /// Reading features, bugs and prototypes.
    private static func specificationTool(_ tool: String, _ args: [String: Any], store: FeatureStore, root: URL) throws -> BrowserAgentTools.Reply? {
        switch tool {
        case "markview_list_features": return .init(text: listFeatures(store, status: try ProjectAgentTools.text(args, "status")))
        case "markview_get_feature": return try getFeature(store, args)
        case "markview_list_bugs": return .init(text: listBugs(store, status: try ProjectAgentTools.text(args, "status")))
        case "markview_get_bug": return try getBug(store, args)
        case "markview_list_prototypes": return .init(text: listPrototypes(root))
        case "markview_get_prototype": return try getPrototype(root, args)
        default: return nil
        }
    }

    private static func creatingTool(_ tool: String, _ args: [String: Any], store: FeatureStore) throws -> BrowserAgentTools.Reply? {
        switch tool {
        case "markview_create_feature": return try createFeature(store, args)
        case "markview_add_requirement": return try addRequirement(store, args)
        case "markview_add_decision": return try addDecision(store, args)
        case "markview_add_question": return try addQuestion(store, args)
        case "markview_create_bug": return try createBug(store, args)
        case "markview_add_source": return try addSource(store, args)
        case "markview_add_discussion_note": return try addDiscussionNote(store, args)
        default: return nil
        }
    }

    private static func correctingTool(_ tool: String, _ args: [String: Any], store: FeatureStore) throws -> BrowserAgentTools.Reply? {
        switch tool {
        case "markview_set_status": return try setObjectStatus(store, args)
        case "markview_update_feature": return try updateFeature(store, args)
        case "markview_update_object": return try updateObject(store, args)
        case "markview_answer_question": return try answerQuestion(store, args)
        case "markview_update_bug": return try updateBug(store, args)
        case "markview_answer_bug_question": return try answerBugQuestion(store, args)
        case "markview_link_issue": return try linkIssue(store, args)
        default: return nil
        }
    }

    static let outputLimit = 40_000

    static func clip(_ text: String) -> String {
        text.count <= outputLimit ? text : String(text.prefix(outputLimit)) + "\n… (cut: \(text.count - outputLimit) more characters)"
    }
}
