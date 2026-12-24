import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The project tools: their names, what needs the person, and what their descriptions and guides say.
struct ProjectAgentCatalogChecks: ConditionFirstChecks {
    let tools = ProjectAgentTools.tools
    var names: [String] { tools.map(\.name) }

    func toolList() {
        check(names.count == 44 && Set(names).count == 44, "forty-four distinct tools", "\(names)")
        check(names.allSatisfy { $0.hasPrefix("markview_") }, "every tool is prefixed")
        check(tools.allSatisfy { !$0.description.isEmpty && $0.required.allSatisfy { $0.isEmpty == false && tools.isEmpty == false } }, "every tool is described")
        check(tools.allSatisfy { tool in tool.required.allSatisfy { tool.properties[$0] != nil } }, "required arguments are declared")
        let readOnly: Set<String> = ["markview_guide", "markview_project", "markview_get_workflow", "markview_list_features", "markview_get_feature", "markview_list_bugs", "markview_get_bug", "markview_list_prototypes", "markview_get_prototype", "markview_issue_context", "markview_open_questions", "markview_discussions", "markview_get_discussion"]
        check(readOnly.isSubset(of: Set(names)) && names.count - readOnly.count == 31, "thirteen readers, twenty writers, six deployments tools, four cockpit tools and the question to the person")
        check(DiscussionAgentTools.names.count == 4 && DiscussionAgentTools.names.isSubset(of: Set(names)), "the discussions tools are among them")
    }

    func personsAndBugStatusRules() {
        for name in ["markview_update_feature", "markview_update_object", "markview_answer_question", "markview_add_source", "markview_add_discussion_note", "markview_update_bug", "markview_answer_bug_question", "markview_link_issue"] {
            check(names.contains(name), "\(name) exists")
        }
        for name in ["markview_answer_question", "markview_answer_bug_question"] {
            check(tools.first { $0.name == name }!.required.contains("by_user"), "\(name) needs the person's word")
        }
        check(ProjectAgentTools.personsStatuses.isSuperset(of: ["approved", "accepted", "answered"]), "settling statuses need the person")
        let setBug = tools.first { $0.name == "markview_set_bug_status" }!
        check(setBug.required == ["id"] && setBug.properties["status"]?["enum"] == nil && setBug.properties["status"]?["type"] as? String == "string", "a bug status is a status of the project's workflow, not a fixed list")
        var tinyWorkflow = ProjectWorkflow.standard
        tinyWorkflow.name = "Renamed"
        tinyWorkflow.bug.statuses = tinyWorkflow.bug.statuses.map { WorkflowStatus(id: $0.id == "fixing" ? "doing" : $0.id, role: $0.role) }
        check(ProjectAgentTools.guide("lifecycle", workflow: tinyWorkflow).contains("doing"), "the lifecycle guide names the statuses of a project whose workflow differs")
        check(ProjectAgentTools.guide("lifecycle") == IssueLifecycleContext.guidance, "the lifecycle guide is the standard text for the standard workflow")
        check(ProjectAgentTools.guide("bug").contains("markview_set_bug_status"), "the bug guide names the status tool")
    }

    func lifecycleTools() {
        let setBug = tools.first { $0.name == "markview_set_bug_status" }!
        let setStatus = tools.first { $0.name == "markview_set_status" }!
        check(setStatus.properties["reason"] != nil && setStatus.properties["evidence"] != nil && setStatus.properties["session"] != nil && setStatus.properties["tool"] != nil, "set_status carries a reason, evidence and the caller's session")
        check(setBug.properties["reason"] != nil && setBug.properties["evidence"] != nil && setBug.properties["duplicate_of"] != nil, "set_bug_status carries a reason, evidence and the original of a duplicate")
        check(tools.first { $0.name == "markview_attach_issue" }!.required == ["issue"], "attaching a session names the issue")
        check(tools.first { $0.name == "markview_confirm_delivery" }!.required == ["issue", "evidence"], "confirming a delivery names the issue and the evidence")
    }

    func workflowTools() {
        check(tools.first { $0.name == "markview_get_workflow" }!.required.isEmpty, "reading the workflow needs nothing")
        check(tools.first { $0.name == "markview_propose_workflow" }!.required == ["workflow", "summary"] && tools.first { $0.name == "markview_propose_workflow" }!.properties["workflow"]?["type"] as? String == "object",
              "proposing a workflow needs the whole workflow as an object and a summary")
        check(!names.contains { $0.contains("save_workflow") || $0.contains("write_workflow") || $0.contains("set_workflow") || $0.contains("update_workflow") },
              "there is no tool that writes the workflow")
        check(tools.first { $0.name == "markview_propose_workflow" }!.description.contains("You cannot save it"), "the proposal tool says that the assistant cannot save")
        check(ProjectAgentTools.guideTopics.contains("workflow-format") && ProjectAgentTools.guide("workflow-format") == WorkflowFormatGuide.text, "the workflow format has a guide topic")
        check(ProjectAgentTools.guide("workflow").contains("workflow-format") && ProjectAgentTools.guide("workflow").contains("markview_get_workflow"), "the feature workflow guide points to the workflow file")
    }

    func assistantsAndLinkedWork() {
        // Every assistant that MarkView can start gets the project tools registered (Connect Agents): its provider says how.
        check(CLITool.allCases.count >= 5, "the assistants that MarkView knows come from the provider list")
        for tool in CLITool.allCases {
            check(tool.provider.mcp != nil, "Connect Agents registers the MarkView tools for \(tool.rawValue)")
        }
        check(tools.first { $0.name == "markview_create_bug" }!.properties["regression_of"] != nil && tools.first { $0.name == "markview_update_bug" }!.properties["regression_of"] != nil,
              "a bug report can name the work it is a regression of")
        check(tools.first { $0.name == "markview_create_bug" }!.properties["related"] != nil && tools.first { $0.name == "markview_create_feature" }!.properties["related"] != nil,
              "independent new work is created as a new issue linked with related")
        check(ProjectAgentTools.guide("lifecycle").contains("`related`"), "the lifecycle guide says independent new work is a linked new issue")
    }

    func issueNames() {
        let known = (features: ["export-pdf", "dark-mode"], bugs: ["BUG-007", "BUG-012"])
        func name(_ raw: String, own: String? = nil) -> ProjectAgentTools.IssueName { ProjectAgentTools.issueName(raw, features: known.features, bugs: known.bugs, own: own) }
        check(name("export-pdf") == .feature("export-pdf") && name("  dark-mode ") == .feature("dark-mode"), "a feature slug names the feature")
        check(name("BUG-007") == .bug("BUG-007") && name("bug-012") == .bug("BUG-012"), "a bug key names the bug, whatever its case")
        check(name("") == .empty && name("   ") == .empty, "an empty name clears the field")
        check(name("BUG-099") == .unknown("BUG-099") && name("nothing") == .unknown("nothing"), "an unknown name is refused")
        check(name("../export-pdf") == .unknown("../export-pdf") && name("a/b") == .unknown("a/b"), "a path is no feature name")
        check(name("BUG-007", own: "bug-007") == .itself && name("BUG-012", own: "BUG-007") == .bug("BUG-012"), "a bug cannot name itself")
    }

    func lifecycleAndDeploymentTools() {
        check(tools.first { $0.name == "markview_issue_context" }!.required.isEmpty, "the issue context also lists the issues in progress")
        check(ProjectAgentTools.guideTopics.contains("lifecycle") && ProjectAgentTools.guide("lifecycle") == IssueLifecycleContext.guidance, "there is a lifecycle guide")
        check(ProjectAgentTools.guide("lifecycle").contains("markview_issue_context") && ProjectAgentTools.guide("lifecycle").contains("by_user"), "the lifecycle guide names the context tool and what by_user does not grant")
        check(DeploymentAgentTools.names.count == 6 && DeploymentAgentTools.names.isSubset(of: Set(names)), "the deployments tools are among them")
        check(ProjectAgentTools.guide("deployments").contains("never run") && ProjectAgentTools.guideTopics.contains("deployments"), "there is a deployments guide")
        let requirement = tools.first { $0.name == "markview_add_requirement" }!
        check((requirement.properties["req_type"]?["enum"] as? [String]) == FeatureVocabulary.requirementTypes, "requirement types come from the app's vocabulary")
        check(requirement.required == ["feature", "title", "statement", "acceptance_criteria"], "a requirement needs criteria")
        let createFeature = tools.first { $0.name == "markview_create_feature" }!
        check((createFeature.properties["status"]?["enum"] as? [String])?.contains("implementing") == false, "an agent cannot create a feature as implementing")
        check(ProjectAgentTools.agentFeatureStatuses == ["idea", "exploring", "draft", "review", "ready"], "feature statuses an agent may set")
    }

    func guides() {
        for topic in ProjectAgentTools.guideTopics { check(ProjectAgentTools.guide(topic).count > 200, "guide \(topic) has text") }
        check(ProjectAgentTools.guideTopics.contains("process") && ProjectAgentTools.guide("process").contains("pull request"), "there is a process guide")
        check(Set(ProjectAgentTools.guideTopics.map { ProjectAgentTools.guide($0) }).count == ProjectAgentTools.guideTopics.count, "guide topics differ")
        check(ProjectAgentTools.guide(nil) == ProjectAgentTools.guide("overview") && ProjectAgentTools.guide("zzz") == ProjectAgentTools.guide("overview"), "the overview is the default")
        check(ProjectAgentTools.guide("overview").contains("docs/features/<slug>/") && ProjectAgentTools.guide("overview").contains("never write these files by hand"), "the overview names the folder and forbids hand-written files")
        check(ProjectAgentTools.guide("prototype").contains("markview_get_prototype") && ProjectAgentTools.guide("prototype").contains("markview_add_requirement"), "the prototype guide shows the way to features")
    }

    func prototypeReference() {
        let prototypeGuide = ProjectAgentTools.guide("prototype")
        check(prototypeGuide.contains("markview://prototype/<slug>") && prototypeGuide.contains("latest saved version") && prototypeGuide.contains("same project"),
              "the prototype guide explains the reference, that it means the latest version and that it is local to the project")
        let getPrototype = tools.first { $0.name == "markview_get_prototype" }!
        check(getPrototype.description.contains("markview://prototype/<slug>") && getPrototype.description.contains("latest saved version") && getPrototype.description.contains("checkout"),
              "markview_get_prototype describes the reference and where it resolves")
        check((getPrototype.properties["prototype"]?["description"] as? String)?.contains("markview://prototype/<slug>") == true
              && (getPrototype.properties["prototype"]?["description"] as? String)?.contains("docs/prototypes/<slug>") == true, "the prototype argument takes the reference in its forms")
        check(tools.first { $0.name == "markview_list_prototypes" }!.description.contains("markview://prototype/<slug>"), "markview_list_prototypes shows each reference")
    }

    /// Every check of the catalog, in order.
    func run() {
        toolList()
        personsAndBugStatusRules()
        lifecycleTools()
        workflowTools()
        assistantsAndLinkedWork()
        issueNames()
        lifecycleAndDeploymentTools()
        guides()
        prototypeReference()
    }
}
