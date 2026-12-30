
/// Agents learn what a MarkView project is — features, requirements, decisions, questions, bugs,
/// prototypes — and add to it through the running app (`ProjectToolRunner`), never by writing the files
/// themselves. Two front doors lead to the same tools: the MCP server `MarkView --mcp-project`, and the
/// command `MarkView --project-call <tool> '<json>'` that a Skill (`SKILL.md`) points agents to when their
/// organisation does not allow MCP servers.
///
/// Both need the app: with no MarkView running there are no tools and no files are touched. Writes go
/// to the project of the window the agent works in, nowhere else.
enum ProjectAgentTools {
    static let serverName = "markview"

    static let instructions = """
    MarkView is the documentation environment of this project. These tools read and extend features, bugs and \
    prototypes in the window selected from the authenticated process and its working folder. A legacy project_folder \
    can only restrict a call: a mismatch is refused, never used to choose a window. Call \
    markview_guide first (topic "overview") to learn what features, requirements, decisions, questions, \
    bugs and prototypes are and how they are written. Always add features and bugs with the markview_add_* \
    and markview_create_* tools: the app writes the Markdown files in the exact format it reads, with \
    correct ids and links. Do not create or edit files under docs/features or docs/bugs by hand. To turn a \
    prototype into features: markview_get_prototype, then markview_create_feature, then one \
    markview_add_requirement per behaviour (with acceptance criteria). markview_deployments* tools show where the \
    project runs and how each place is doing, and run commands there (read-only ones at once, anything else only after \
    the person approves it in the app); read markview_guide topic "deployments" before using them. When you cannot go on \
    without a decision of the person, ask with markview_ask: it reaches them wherever they are in MarkView.
    """

    static let unavailableNote = "MarkView project tools: MarkView is not running for this project, so nothing is available."

    // MARK: - Tools

    private static var feature: [String: Any] { ["type": "string", "description": "Feature slug, as markview_list_features shows it"] }
    private static var changesUI: [String: Any] {
        ["type": "boolean", "description": "Whether the feature changes what a user sees (UI and backend work together counts as a UI change). A UI change needs an HTML preview before ready and before implementation: markview_guide topic \"feature\""]
    }

    private static func strings(_ description: String) -> [String: Any] {
        ["type": "array", "items": ["type": "string"], "description": description]
    }

    private static func tool(_ name: String, _ description: String, _ properties: [String: [String: Any]] = [:],
                             required: [String] = []) -> BrowserAgentTools.Tool {
        BrowserAgentTools.Tool(name: name, description: description, properties: properties, required: required)
    }

    static var tools: [BrowserAgentTools.Tool] {
        [askTools, cockpitStepTools, cockpitSupervisorTools, readingTools, creatingTools, lifecycleTools, workflowTools, correctingTools,
         DiscussionAgentTools.tools, DeploymentAgentTools.tools].flatMap { $0 }
    }

    private static var cockpitStepTools: [BrowserAgentTools.Tool] { [
        tool("markview_cockpit_report_progress", "Report live progress for the Cockpit step identified by its ticket. Do not invent coverage, fixes or evidence.",
             ["ticket": ["type": "string", "description": "Ticket supplied with the assignment"],
              "passNumber": ["type": "integer", "description": "Current pass number, starting at 1"],
              "activity": ["type": "string", "description": "Current activity"],
              "scenarioCoverage": ["type": "array", "items": ["type": "string"], "description": "Scenario coverage known so far"],
              "bugs": ["type": "array", "items": ["type": "string"], "description": "MarkView bug ids"],
              "fixes": ["type": "array", "items": ["type": "string"], "description": "Confirmed fixes"],
              "latestChange": ["type": "string", "description": "Latest change"],
              "blockers": ["type": "array", "items": ["type": "string"], "description": "Current blockers"],
              "criteriaResults": ["type": "array", "items": ["type": "object", "properties": ["criterion": ["type": "string"], "met": ["type": "boolean"], "evidence": ["type": "string"]], "required": ["criterion", "met", "evidence"]], "description": "Evidence for each stated success criterion"],
              "resolvedFailures": ["type": "array", "items": ["type": "string"], "description": "Earlier recorded step failures or bug IDs explicitly verified resolved"],
              "buildLogPath": ["type": "string", "description": "Project-relative path of the build log, if known"]],
             required: ["ticket", "passNumber"]),
        tool("markview_cockpit_complete_step", "Report the outcome of the specific Cockpit assignment that supplied this one-use ticket. Call once after finishing the assigned work; this ends the agent session.",
             ["ticket": ["type": "string", "description": "One-use ticket supplied with the assignment"],
              "passed": ["type": "boolean", "description": "Whether the assigned completion condition was met"],
              "detail": ["type": "string", "description": "Results, evidence and blockers for the next step"],
              "build": ["type": "string", "description": "Identifier of the build under which the result was obtained, or empty"],
              "neededInput": ["type": "string", "description": "When passed is false, the specific input, credentials, or decision needed from the person before retrying"],
              "failureCause": [
                  "type": "string",
                  "enum": CockpitFailureCause.allCases.map(\.rawValue),
                  "description": "When passed is false, optional typed cause of the failure (authentication_required only for an actual login/MFA/credential/external authorization challenge; needs_input when the person must supply or confirm something; control_blocked when a control of the run refused a call; agent_unavailable when the agent itself cannot work; otherwise lint_failure, test_failure, build_failure, ci_failure, transient_failure, missing_evidence, approval_required, unknown_side_effects, or other). MarkView acts on this value and does not read the cause from the words of detail"
              ],
              "findings": ["type": "array", "items": ["type": "object", "properties": [
                  "title": ["type": "string"], "detail": ["type": "string"],
                  "basis": ["type": "string", "enum": ["criterion", "rule"], "description": "An acceptance criterion of the feature, or a mandatory project rule"],
                  "reference": ["type": "string", "description": "The violated criterion or rule, in its own words"]],
                  "required": ["title", "detail", "basis", "reference"]],
                  "description": "Review steps of a managed run: every confirmed violation found in the changes examined"],
              "findingChecks": ["type": "array", "items": ["type": "object", "properties": [
                  "id": ["type": "string", "description": "The finding id, e.g. R1"], "fixed": ["type": "boolean"], "evidence": ["type": "string"]],
                  "required": ["id", "fixed", "evidence"]],
                  "description": "Fix and re-verification steps of a managed run: each finding checked at the current revision"],
              "delegates": ["type": "array", "items": ["type": "object", "properties": [
                  "work": ["type": "string", "description": "What was delegated"],
                  "outcome": ["type": "string", "enum": ["finished", "stopped", "outstanding"]]],
                  "required": ["work", "outcome"]],
                  "description": "Every piece of work this step handed to its own subagents, and how it ended"]],
             required: ["ticket", "passed", "detail"]),
    ] }

    /// `markview_ask` for an assistant in a terminal; a one-shot call has it on a server of its own (`AssistantToolRunner.callProfile`).
    private static var askTools: [BrowserAgentTools.Tool] { [
        tool("markview_ask", "Ask the person a question and wait for the answer, as long as it takes. MarkView shows it as a notification with your options, so use it when "
             + "you cannot go on without a decision that only they can make: they may not be looking at your terminal. They can also answer by typing here; the first "
             + "answer counts. Do not repeat the question in your terminal. Only in a terminal of MarkView; in a managed Cockpit step it goes to whoever answers for the run.",
             AssistantToolRunner.question, required: ["question"]),
    ] }

    private static var cockpitSupervisorTools: [BrowserAgentTools.Tool] { [
        tool("markview_cockpit_ask", "Ask a question about the Cockpit step you are working on and get its answer. "
             + "Use it when you need a decision you cannot make from the assignment and the controls. The run's supervisor (the Copilot that approved its "
             + "plan) answers at once; in a run without a supervisor the person answers and the call waits for them, however long it takes. "
             + "An answer that says the matter is outside the plan means: do not do it, and record it as a blocker in your step report.",
             ["ticket": ["type": "string", "description": "Ticket supplied with the assignment"],
              "question": ["type": "string", "description": "The decision you need, with the context needed to judge it"],
              "options": ["type": "array", "items": ["type": "string"], "description": "The choices you see, if there are some"],
              "proposed": ["type": "string", "description": "The answer you would give yourself, if you have one"]],
             required: ["ticket", "question"]),
        tool("markview_cockpit_findings", "The review findings of the managed Cockpit run your step belongs to: each with its id (R1, R2, …), its state (open, fixed, verified, accepted), "
             + "what it violates, where it was found and the evidence of its fix. Read it at the start of a step that fixes or re-verifies findings; report findingChecks by these ids.",
             ["ticket": ["type": "string", "description": "Ticket supplied with the assignment"]],
             required: ["ticket"]),
    ] }

    private static var readingTools: [BrowserAgentTools.Tool] { [
        tool("markview_guide", "What MarkView features, requirements, decisions, questions, bugs and prototypes are, their fields, statuses and the workflow. Read the overview first.",
             ["topic": ["type": "string", "enum": guideTopics, "description": "Default: overview"]]),
        tool("markview_project", "The project of this window: folder, number of features, bugs and prototypes."),
        tool("markview_list_features", "The features of the project: slug, title, status, readiness, counts.",
             ["status": ["type": "string", "description": "Only features with this status"]]),
        tool("markview_get_feature", "One feature: header (owner, dates, GitHub issues, plan), readiness conditions, what is outdated or still to apply, overview and every requirement, decision, question and finding with id, title, status and links. With `id`, the full text of that object; with `full`, the text of all of them; with `section`, the implementation plan, the discussion log, the lifecycle history (the stays in each status, rounds, measured durations and data-quality notes, from the workflow journal) or the readiness details.",
             ["feature": feature, "id": ["type": "string", "description": "An object id such as REQ-003 or DEC-002"],
              "full": ["type": "boolean", "description": "Include the full text of every object"],
              "section": ["type": "string", "enum": ["plan", "discussion", "lifecycle", "readiness"]]], required: ["feature"]),
        tool("markview_list_bugs", "The bug reports of the project: id, title, status, severity, the feature and GitHub issues it is linked to, duplicate_of, ready_to_fix and open investigation questions.",
             ["status": ["type": "string"]]),
        tool("markview_get_bug", "One bug report in full.", ["id": ["type": "string", "description": "BUG-007"]], required: ["id"]),
        tool("markview_list_prototypes", "The prototypes made in Prototype Studio: slug, title, version, screens, whether approved, and each one's reference (markview://prototype/<slug>)."),
        tool("markview_get_prototype", "A prototype: title, latest version, reference, mode and known gaps when recorded, screens, assumptions, the source components it reproduces (code mode: path, screens, isolated page), review history, its file list and SPEC.md when it was exported. With `file`, the text of one prototype file. A reference markview://prototype/<slug> is what a person copies from Prototype Studio to hand the prototype to you; it always resolves to the latest saved version in this project checkout (docs/prototypes/<slug>/, committed with the project), not a public link.",
             ["prototype": ["type": "string", "description": "Prototype slug, or its reference in any form: markview://prototype/<slug>, docs/prototypes/<slug> (or the legacy .dde/prototypes/<slug>), or an absolute path to that folder (a /site or /versions/vN suffix is accepted and ignored: the reference means the latest version)"],
              "file": ["type": "string", "description": "A path under the prototype's site, e.g. screens/tickets.js"]],
             required: ["prototype"]),
    ] }

    private static var creatingTools: [BrowserAgentTools.Tool] { [
        tool("markview_create_feature", "Create a feature (docs/features/<slug>/overview.md). Returns its slug; then add requirements, decisions and questions to it.",
             ["title": ["type": "string"], "idea": ["type": "string", "description": "The idea in a few sentences: problem, who needs it, scope"],
              "status": ["type": "string", "enum": ["idea", "exploring", "draft", "review", "ready"], "description": "Default: exploring (idea when there is no idea text)"],
              "understanding": ["type": "object", "description": "Dimension → known|partial|unknown|n/a, for what the sources already settle. Dimensions: \(FeatureVocabulary.understanding.joined(separator: ", "))"],
              "source": ["type": "string", "description": "Where it comes from, e.g. \"prototype event-workspace v16\""],
              "related": ["type": "string", "description": "Feature slug or BUG-007 whose finished work this one follows from: independent new work is a new feature linked this way, not a reopening of the finished one"],
              "changes_ui": changesUI,
              "priority": ["type": "string", "enum": FeatureVocabulary.featurePriorities, "description": "How urgent the feature is; the Issues list sorts by it"]],
             required: ["title"]),
        tool("markview_add_requirement", "Add a requirement to a feature: one testable behaviour with acceptance criteria.",
             ["feature": feature, "title": ["type": "string"], "statement": ["type": "string", "description": "\"The system shall …\""],
              "acceptance_criteria": strings("Testable criteria, one per item"),
              "req_type": ["type": "string", "enum": FeatureVocabulary.requirementTypes],
              "status": ["type": "string", "enum": ["draft", "approved"], "description": "Default: draft"],
              "depends_on": strings("Requirement ids of this feature, e.g. REQ-001"), "decisions": strings("Decision ids that shape it"),
              "source": ["type": "string"]],
             required: ["feature", "title", "statement", "acceptance_criteria"]),
        tool("markview_add_decision", "Record a decision of a feature: context, alternatives, the choice and why.",
             ["feature": feature, "title": ["type": "string"], "context": ["type": "string"], "decision": ["type": "string"],
              "reason": ["type": "string"], "alternatives": strings("Other options considered"), "consequences": ["type": "string"],
              "status": ["type": "string", "enum": ["proposed", "accepted"], "description": "Default: proposed"]],
             required: ["feature", "title", "decision", "reason"]),
        tool("markview_add_question", "Ask an open question of a feature, with options and a recommended answer when you have them.",
             ["feature": feature, "question": ["type": "string"], "why": ["type": "string", "description": "Why the answer matters"],
              "q_type": ["type": "string", "enum": FeatureVocabulary.questionTypes], "blocking": ["type": "boolean"],
              "options": ["type": "array", "items": ["type": "object", "properties": ["label": ["type": "string"], "text": ["type": "string"]]]],
              "recommended": ["type": "string"]],
             required: ["feature", "question"]),
        tool("markview_create_bug", "Write a bug report (docs/bugs/BUG-nnn-….md).",
             ["title": ["type": "string"], "summary": ["type": "string"], "severity": ["type": "string", "enum": ["critical", "high", "medium", "low"]],
              "steps": strings("Steps to reproduce"), "expected": ["type": "string"], "actual": ["type": "string"], "environment": ["type": "string"],
              "regression_of": ["type": "string", "description": "Feature slug or BUG-007 whose finished work this report says came back. It is the evidence that lets an AI reopen that work (a person reopens it in the app with a reason)"],
              "related": ["type": "string", "description": "Feature slug or BUG-007 whose finished work this report follows from without being a regression of it: independent new work is a new issue linked this way, not a reopening"]],
             required: ["title", "summary"]),
    ] }

    private static var lifecycleTools: [BrowserAgentTools.Tool] { [
        tool("markview_set_status", "Change the status of a feature, or of one of its objects when `id` is given. Statuses are checked against the object's kind. approved, accepted and rejected need by_user: true (the person said so). A feature's own status follows the lifecycle rules of MarkView: starting needs a hand-off or markview_attach_issue; implemented needs associated implementation on the default branch; verified needs `evidence` and every acceptance criterion ticked; reopening needs a regression bug report. A refused change says what is missing; read markview_issue_context first. by_user never overrides these rules.",
             ["feature": feature, "id": ["type": "string"], "status": ["type": "string"],
              "reason": ["type": "string", "description": "Why, for the history"],
              "evidence": ["type": "string", "description": "For verified: what was checked and how"],
              "session": ["type": "string", "description": "Your session label, as given to markview_attach_issue"],
              "tool": ["type": "string", "description": "Your assistant's name, for the history"],
              "by_user": ["type": "boolean", "description": "true when the person decided this in the conversation (objects only)"]], required: ["feature", "status"]),
        tool("markview_set_bug_status", "Change the status of a bug report under the lifecycle rules of MarkView and the project's workflow (the standard statuses are open, fixing, fixed, closed; markview_issue_context lists the steps open from the current one): fixing needs a hand-off or markview_attach_issue; fixed is recorded only when merge, checks and the required release are evidenced; closing a fixed bug needs `evidence`; closing an unfixed bug needs `duplicate_of` or `evidence` that it is invalid. Read markview_issue_context for what is missing.",
             ["id": ["type": "string", "description": "BUG-007"], "status": ["type": "string", "description": "A status of this project's bug workflow"],
              "duplicate_of": ["type": "string", "description": "BUG-006; closes this bug as a duplicate of it"],
              "reason": ["type": "string", "description": "Why, for the history"],
              "evidence": ["type": "string", "description": "What was verified (closing after a fix) or why the report is invalid (closing without a fix)"],
              "session": ["type": "string", "description": "Your session label, as given to markview_attach_issue"],
              "tool": ["type": "string", "description": "Your assistant's name, for the history"]],
             required: ["id"]),
        tool("markview_issue_context", "The lifecycle of one feature or bug: its status, what work and evidence MarkView has found, the next steps you may take and what each still needs, the recent history, blocked requests, discrepancies and attached sessions. Without `issue` it lists the issues in progress. Call it before changing a status.",
             ["issue": ["type": "string", "description": "Feature slug or BUG-007"],
              "session": ["type": "string", "description": "Your session label"], "tool": ["type": "string"]]),
        tool("markview_attach_issue", "Tell MarkView that this session works on a feature or a bug. It is the start evidence for markview_set_status implementing / markview_set_bug_status fixing, and it lets MarkView show that the work is being done. Repeating it for the same session changes nothing.",
             ["issue": ["type": "string", "description": "Feature slug or BUG-007"],
              "session": ["type": "string", "description": "A label for this session; one is made up and returned when omitted"],
              "tool": ["type": "string", "description": "Your assistant's name, e.g. Claude Code"]],
             required: ["issue"]),
        tool("markview_confirm_delivery", "Confirm the delivery event that the process of a feature or a bug names (for example \u{201C}Installed on mac\u{201D}) when you have verified it yourself, with the evidence of what you verified and how. Works only when the process lets an AI confirm (markview_issue_context says which event is waiting and who may confirm it); otherwise it is refused and the person confirms in the MarkView window. After it, MarkView completes the item itself when the rest of the delivery evidence is there; you do not set the status.",
             ["issue": ["type": "string", "description": "Feature slug or BUG-007"],
              "evidence": ["type": "string", "description": "What you verified and how, for example the installed version, the signature check and the running process. Required."],
              "session": ["type": "string", "description": "Your session label, as given to markview_attach_issue"],
              "tool": ["type": "string", "description": "Your assistant's name, for the history"]],
             required: ["issue", "evidence"]),
    ] }

    private static var workflowTools: [BrowserAgentTools.Tool] { [
        tool("markview_get_workflow", "The workflow of this project: the statuses of features and bugs, the steps between them and who may make each (a person, an assistant, MarkView) with what evidence, the events after which MarkView takes a step itself, and the processes (how work is started, delivered and accepted). Returns the file as JSON and the same in words, with its revision. Read the guide topic workflow-format before you change it, then send the whole changed workflow to markview_propose_workflow.",
             [:]),
        tool("markview_propose_workflow", "Propose a change of the workflow when the person asked for one in words (for example that a bug moves to review by itself when its investigation finishes). Send the WHOLE workflow as markview_get_workflow returned it, changed, on the same revision. MarkView checks it like Save does and answers with every problem or with the differences in words. A sound proposal is only held in the person's window; they review it in the Workflow tab and press Save. You cannot save it and nothing changes until they do.",
             ["workflow": ["type": "object", "description": "The whole workflow in the file format (guide topic workflow-format), with the revision you read"],
              "summary": ["type": "string", "description": "One sentence: what the change is for"],
              "tool": ["type": "string", "description": "Your assistant's name, shown to the person"]],
             required: ["workflow", "summary"]),
    ] }

    private static var correctingTools: [BrowserAgentTools.Tool] { [
        tool("markview_update_feature", "Change a feature's title, its idea text, its understanding, its priority, whether it changes the UI, or its HTML preview link. Status goes through markview_set_status.",
             ["feature": feature, "title": ["type": "string"], "idea": ["type": "string", "description": "Replaces the Idea section of the overview"],
              "understanding": ["type": "object", "description": "Dimension → known|partial|unknown|n/a"],
              "changes_ui": changesUI,
              "priority": ["type": "string", "enum": FeatureVocabulary.featurePriorities + [""], "description": "How urgent the feature is; the Issues list sorts by it. An empty string clears it"],
              "preview": ["type": "string", "description": "Path of the feature's HTML preview inside its folder, e.g. preview/index.html. Save the HTML and its local assets there first; MarkView links it from the overview (section Preview) and refuses a path that does not open or whose script does not parse"]],
             required: ["feature"]),
        tool("markview_update_object", "Correct a requirement, decision, question or finding: its title, any body section (replaced as a whole), its links, or a few fields. Read it first with markview_get_feature (id). Settling it (approved, accepted, answered) is the person's: see markview_set_status and markview_answer_question.",
             ["feature": feature, "id": ["type": "string", "description": "REQ-003, DEC-002, Q-004, F-001"], "title": ["type": "string"],
              "sections": ["type": "object", "description": "Section name → new text, e.g. {\"Statement\": \"The system shall …\", \"Acceptance Criteria\": \"- [ ] one\\n- [ ] two\"}"],
              "links": ["type": "object", "description": "Link key → ids of this feature, replacing the list. Keys: \(linkKeys.joined(separator: ", "))"],
              "criteria_done": ["type": "array", "items": ["type": "integer"], "description": "Requirement: 1-based numbers of the acceptance criteria that are met; the rest are unchecked"],
              "req_type": ["type": "string", "enum": FeatureVocabulary.requirementTypes],
              "severity": ["type": "string", "enum": FeatureVocabulary.severities, "description": "Finding"],
              "dismissed_reason": ["type": "string", "description": "Finding: why it is dismissed"]],
             required: ["feature", "id"]),
        tool("markview_answer_question", "Record the person's answer to an open question of a feature. Only with by_user: true, when the person gave this answer in the conversation; never answer on their behalf. MarkView's Explore turns answers into decisions and requirement changes.",
             ["feature": feature, "id": ["type": "string", "description": "Q-004"], "answer": ["type": "string"],
              "by_user": ["type": "boolean", "description": "true: the person said this"]],
             required: ["feature", "id", "answer", "by_user"]),
        tool("markview_add_source", "Add a source to a feature: a note, a link or a quote that the specification rests on.",
             ["feature": feature, "title": ["type": "string"], "origin": ["type": "string", "description": "Where it comes from: a URL, a document, a person"],
              "content": ["type": "string"], "role": ["type": "string", "enum": FeatureVocabulary.sourceRoles]],
             required: ["feature", "title", "origin"]),
        tool("markview_add_discussion_note", "Append a turn to a feature's discussion log (discussion.md), for a conclusion the person and you reached.",
             ["feature": feature, "speaker": ["type": "string", "description": "Default: Agent"], "text": ["type": "string"]], required: ["feature", "text"]),
        tool("markview_update_bug", "Correct a bug report: title, severity, the feature it belongs to, ready_to_fix, or any body section (Summary, Steps to Reproduce, Expected, Actual, Environment, replaced as a whole). Status goes through markview_set_bug_status.",
             ["id": ["type": "string", "description": "BUG-007"], "title": ["type": "string"],
              "severity": ["type": "string", "enum": ["critical", "high", "medium", "low"]],
              "feature": ["type": "string", "description": "Slug of the feature it belongs to; empty to detach"],
              "ready_to_fix": ["type": "boolean"],
              "regression_of": ["type": "string", "description": "Feature slug or BUG-007 whose finished work this report says came back; empty to clear"],
              "sections": ["type": "object", "description": "Section name → new text"]],
             required: ["id"]),
        tool("markview_answer_bug_question", "Answer, or skip, a question MarkView's investigation asked about a bug (see markview_get_bug). Only with by_user: true, when the person gave the answer.",
             ["id": ["type": "string", "description": "BUG-007"], "question": ["type": "string", "description": "The question's id, as markview_get_bug shows it"],
              "answer": ["type": "string"], "skip": ["type": "boolean", "description": "The person does not know"], "by_user": ["type": "boolean"]],
             required: ["id", "question", "by_user"]),
        tool("markview_link_issue", "Link GitHub issue numbers to a feature (slug) or a bug (BUG-007). The links are kept and shown beside it; nothing is created on GitHub.",
             ["target": ["type": "string", "description": "A feature slug or BUG-007"], "issues": ["type": "array", "items": ["type": "integer"]],
              "remove": ["type": "boolean", "description": "Unlink instead of link"]],
             required: ["target", "issues"]),
        tool("markview_open_questions", "Every open question of every feature (or of one): id, text, options, recommended answer, whether it blocks. Read-only."  ,
             ["feature": feature]),
    ] }

    static let toolNames: Set<String> = Set(tools.map(\.name))

    static var profile: BrowserAgentTools.MCPProfile { BrowserAgentTools.MCPProfile(serverName: serverName, instructions: instructions, unavailableNote: unavailableNote,
                                    tools: tools, probeTool: "markview_project", rechecksApp: true) }
}
