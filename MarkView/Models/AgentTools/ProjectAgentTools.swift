import Foundation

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
    the person approves it in the app); read markview_guide topic "deployments" before using them.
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

    static var tools: [BrowserAgentTools.Tool] { [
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
                  "description": "When passed is false, optional typed cause of the failure (prefer authentication_required only for an actual login/MFA/credential/external authorization challenge; use lint_failure, test_failure, build_failure, ci_failure, transient_failure, missing_evidence, approval_required, control_blocked, unknown_side_effects, needs_input, or other)"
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
        tool("markview_cockpit_ask", "Ask the Cockpit supervisor (the Copilot that approved this run's plan) a question about the step you are working on and get its answer at once. "
             + "Use it when you need a decision you cannot make from the assignment and the controls. Nobody else is asked and nothing waits for a person; "
             + "an answer that says the matter is outside the plan means: do not do it, and record it as a blocker in your step report.",
             ["ticket": ["type": "string", "description": "Ticket supplied with the assignment"],
              "question": ["type": "string", "description": "The decision you need, with the context the supervisor needs to judge it"],
              "options": ["type": "array", "items": ["type": "string"], "description": "The choices you see, if there are some"],
              "proposed": ["type": "string", "description": "The answer you would give yourself, if you have one"]],
             required: ["ticket", "question"]),
        tool("markview_cockpit_findings", "The review findings of the managed Cockpit run your step belongs to: each with its id (R1, R2, …), its state (open, fixed, verified, accepted), "
             + "what it violates, where it was found and the evidence of its fix. Read it at the start of a step that fixes or re-verifies findings; report findingChecks by these ids.",
             ["ticket": ["type": "string", "description": "Ticket supplied with the assignment"]],
             required: ["ticket"]),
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
        tool("markview_get_workflow", "The workflow of this project: the statuses of features and bugs, the steps between them and who may make each (a person, an assistant, MarkView) with what evidence, the events after which MarkView takes a step itself, and the processes (how work is started, delivered and accepted). Returns the file as JSON and the same in words, with its revision. Read the guide topic workflow-format before you change it, then send the whole changed workflow to markview_propose_workflow.",
             [:]),
        tool("markview_propose_workflow", "Propose a change of the workflow when the person asked for one in words (for example that a bug moves to review by itself when its investigation finishes). Send the WHOLE workflow as markview_get_workflow returned it, changed, on the same revision. MarkView checks it like Save does and answers with every problem or with the differences in words. A sound proposal is only held in the person's window; they review it in the Workflow tab and press Save. You cannot save it and nothing changes until they do.",
             ["workflow": ["type": "object", "description": "The whole workflow in the file format (guide topic workflow-format), with the revision you read"],
              "summary": ["type": "string", "description": "One sentence: what the change is for"],
              "tool": ["type": "string", "description": "Your assistant's name, shown to the person"]],
             required: ["workflow", "summary"]),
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
    ] + DiscussionAgentTools.tools + DeploymentAgentTools.tools }

    static let toolNames: Set<String> = Set(tools.map(\.name))

    static var profile: BrowserAgentTools.MCPProfile { BrowserAgentTools.MCPProfile(serverName: serverName, instructions: instructions, unavailableNote: unavailableNote,
                                    tools: tools, probeTool: "markview_project", rechecksApp: true) }

    // MARK: - Guide

    static let guideTopics = ["overview", "feature", "requirement", "decision", "question", "bug", "prototype", "workflow", "workflow-format", "process", "lifecycle", "deployments"]

    /// `workflow` is the project's: the lifecycle guide names its statuses when they differ from the standard ones (feature-3).
    static func guide(_ topic: String?, workflow: ProjectWorkflow = .standard) -> String {
        switch topic ?? "overview" {
        case "feature": return featureGuide
        case "requirement": return requirementGuide
        case "decision": return decisionGuide
        case "question": return questionGuide
        case "bug": return bugGuide
        case "prototype": return prototypeGuide
        case "workflow": return workflowGuide
        case "workflow-format": return WorkflowFormatGuide.text
        case "process": return processGuide
        case "lifecycle": return IssueLifecycleContext.guidance(for: workflow)
        case "deployments": return deploymentsGuide
        default: return overviewGuide
        }
    }

    static let deploymentsGuide = """
    Deployments is the part of MarkView that shows where a project runs and how each place is doing: servers over SSH, \
    this Mac, cloud services (through their CLIs). The person sees CPU, memory, disks, containers, services, checks and logs \
    as gauges; you can see the same and act on it.

    1. Learn what exists: markview_deployments. If nothing is set up, find out where the project runs: read the CI (.github/workflows), \
    the platform files (vercel.json, fly.toml, Procfile, docker-compose, k8s/, terraform), the docs and scripts, ~/.ssh/config, and with \
    `gh` the repository's environments and recent deployments. Do not read or print secret values (only their names), and never ask \
    for a password in chat: MarkView connects with the person's SSH agent or key file.
    2. Propose what you found with markview_deployments_propose (evidence = file and line; `notes` = what you could not find out). \
    Ask the person what is missing (the host, the user, which key). They add the environment in the app.
    3. Look: markview_deployments_status. Then read logs with markview_deployments_logs, or run read-only commands with \
    markview_deployments_run (uptime, df, docker ps, journalctl -u app -n 200 --no-pager, systemctl status, kubectl get, vercel ls…).
    4. Changes (restart a service, edit a file, deploy): call markview_deployments_run with a `purpose`. The app shows the person the \
    exact command and the host and asks; if they refuse you get that answer. Do not try another route to the same effect. Commands that \
    shut a machine down, wipe a disk or pipe a download into a shell never run. After a change, look again with markview_deployments_status \
    and tell the person what the platform shows now.
    5. Databases: a PostgreSQL database the person connected (a Neon project, a managed or self-hosted Postgres) appears as a "database" \
    line in markview_deployments. markview_deployments_db with action overview gives its size, connections and tables; action table gives \
    columns, indexes and a few rows; action query runs one SQL statement. Reads run at once in a transaction the server keeps read-only \
    (20 s limit, 500 rows): ask for counts and aggregates, not whole tables. Anything that writes is shown to the person and runs only if \
    they approve. You never see the connection password; do not ask for it.
    """

    static let overviewGuide = """
    MarkView keeps a project's product knowledge as plain Markdown with YAML front matter in the repository.

    - Feature: a folder docs/features/<slug>/ with overview.md and requirements/REQ-nnn.md, decisions/DEC-nnn.md, \
    questions/Q-nnn.md, findings/F-nnn.md, research and references, implementation/plan.md. It starts as an idea \
    and moves idea → exploring → draft → review → resolving → ready → implementing → implemented → verified.
    - Requirement (REQ): one testable behaviour: a statement ("The system shall …") and acceptance criteria.
    - Decision (DEC): a choice with context, alternatives, the decision, the reason and consequences.
    - Question (Q): something unknown that blocks or shapes the feature; answered in the app, then it settles decisions.
    - Finding (F): a problem a review found in the specification (the app's reviewer writes these).
    - Bug: docs/bugs/BUG-nnn-<slug>.md with summary, steps, expected, actual, severity.
    - Prototype: a clickable HTML prototype made in Prototype Studio, in docs/prototypes/<slug>/ (site/, prototype.json, SPEC.md after approval).

    Rules: never write these files by hand; use the markview_add_* / markview_create_* tools to make things and the \
    markview_update_* / markview_answer_* / markview_set_* / markview_link_issue tools to correct them: they write the exact format, \
    unique ids and valid links. What records the person's decision (approved, accepted, rejected, an answer) needs by_user: true, \
    only when the person said it in the conversation. Nothing is deleted through the tools; a feature can be archived. \
    markview_open_questions and markview_get_feature (full, section) show what is still to settle; markview_discussions and \
    markview_get_discussion show what the person thought through before a feature existed. Read before you add (markview_list_features, markview_get_feature) so you do not duplicate \
    what exists. Everything you write is for the project of the window you work in. Other topics: \
    \(guideTopics.filter { $0 != "overview" }.joined(separator: ", ")).
    """

    static let featureGuide = """
    A feature is one product capability that can be specified and implemented on its own (a screen flow, a rule set, an \
    integration), small enough for one pull request series. Create it with markview_create_feature: a short title and the \
    idea (problem, who needs it, scope). Set `understanding` for the dimensions your sources already settle \
    (\(FeatureVocabulary.understanding.joined(separator: ", "))): known, partial, unknown or n/a; the rest stays unknown and the \
    app's Explore asks about it. Then add requirements, decisions and questions. Status: leave "exploring" unless the \
    requirements are complete, then "draft"; the app's Review moves it on. Implementing and later statuses follow the lifecycle rules (topic "lifecycle").

    \(previewGuide)
    """

    static let previewGuide = """
    HTML preview. A feature records whether it changes what a user sees (`changes_ui`; UI and backend work together is a UI \
    change). A feature that changes the UI needs an HTML preview before it becomes ready and before it is handed to \
    implementation: a static mock-up that opens from disk with no build and no network, stored with its local assets in the \
    feature folder (docs/features/<slug>/preview/index.html) and linked from the overview. It shows every new or changed \
    component in the screen it belongs to and lets a reviewer reach every affected screen and every visually distinct state the \
    requirements name. This is the one kind of file you write into a feature folder yourself: save the files, then call \
    markview_update_feature(feature, changes_ui: true, preview: "preview/index.html"). MarkView checks that the link opens \
    the file and that every script its pages run parses (a syntax error leaves the page blank: the link is refused with the file \
    and line); a person inspects the rendering before the hand-off and returns the feature when it is stale or broken. When the UI \
    requirements change, update the preview to match. A feature with no visible change records changes_ui: false and needs none; \
    a feature that was ready before this rule needs none until its UI requirements change; UI Studio features need none.
    """

    static let requirementGuide = """
    markview_add_requirement: title (short noun phrase), statement ("The system shall …", one behaviour, no implementation \
    detail an implementer should decide), acceptance_criteria (each testable, observable, with concrete values), req_type \
    (\(FeatureVocabulary.requirementTypes.joined(separator: ", "))). depends_on lists requirement ids of the same feature; \
    decisions lists the decision ids that shape it. Status draft until the team approves it; use approved only when the \
    source (an approved prototype and its SPEC.md) already settles it. One behaviour per requirement: a screen with five \
    rules is five requirements.
    """

    static let decisionGuide = """
    markview_add_decision: a choice that was made or is proposed: context (why it came up), alternatives (the other options), \
    decision (what was chosen), reason, consequences. Status proposed unless the source states it as settled (accepted). \
    Do not record implementation trivia; record what would be expensive to reverse or that the team might argue about.
    """

    static let questionGuide = """
    markview_add_question: a question only a person can answer, not something the documents or prototype already show. Give \
    `why` it matters, `options` (label A, B… and text) and a `recommended` label when you have a view. blocking: true only \
    when the feature cannot be built correctly without the answer. The user answers in MarkView's Explore.
    """

    static let bugGuide = """
    markview_create_bug: title, summary, severity (critical = data loss, security or outage; high = main flow broken; medium; \
    low), steps (numbered, reproducible), expected, actual, environment. Read markview_list_bugs first to avoid duplicates. \
    The app writes docs/bugs/BUG-nnn-<slug>.md and numbers it. markview_update_bug corrects its fields and sections, \
    markview_answer_bug_question records the person's answer to an investigation question, markview_link_issue links GitHub issues. \
    markview_set_bug_status changes a bug's status \
    (open, fixing, fixed, closed) under the lifecycle rules (topic "lifecycle"); a duplicate is closed with duplicate_of set to the bug that stays. \
    A report that a finished piece of work came back carries `regression_of` (the feature slug or bug id).
    """

    static let prototypeGuide = """
    Prototypes are made and reviewed by people in Prototype Studio (AI Tools → Prototype). You can read them: \
    markview_list_prototypes, then markview_get_prototype (screens, assumptions, review history, files, SPEC.md). \
    A person hands you a prototype as its reference, markview://prototype/<slug>, copied from Prototype Studio: pass it \
    to markview_get_prototype as `prototype` (the slug, the reference or the docs/prototypes/<slug> path all work). \
    The reference names the prototype, not a version: it always resolves to the latest saved version, so it stays valid \
    after every accepted edit; older versions are listed in the review history. It resolves in a checkout of the project \
    that holds docs/prototypes/<slug>/ (the folder is committed with the project), so it works for agents with the same \
    project open and is not a link to publish. A missing prototype is reported with the list of existing ones. Reading a prototype changes no \
    application source: implementation changes stay yours to make from what it shows. \
    To turn a prototype into features: read it and its SPEC.md, group the screens and flows into features (one per \
    capability, not one per screen), create each with markview_create_feature (source: "prototype <slug> v<n>"), then \
    add a requirement per rule or behaviour the prototype shows (markview_add_requirement), with acceptance criteria taken from its states, validations \
    and permissions. Record the choices the review history shows as decisions (accepted), and anything the prototype leaves \
    open as questions. Name the screen or file in the requirement text so the trace back to the prototype stays visible.
    """

    static let workflowGuide = """
    Explore (the app asks questions until the feature is understood) → Review (the app reviews the specification from many \
    perspectives and the findings are resolved into the requirements) → Build (a plan of issues, then implementation by an \
    agent, with status, commits and pull requests tracked). Your part is usually to create or extend the specification and \
    to implement a ready feature; the app does Explore and Review. When you implement, treat approved requirements and \
    accepted decisions as binding, and answered questions as settled. (This is how a feature is specified and built. The project's \
    workflow of statuses and steps is another thing: read it with markview_get_workflow and learn its format from the guide topic \
    workflow-format.)
    """

    /// How work on a MarkView project is done, as MarkView tracks it. The project's own rules (CLAUDE.md, AGENTS.md,
    /// CONTRIBUTING.md) come first and may differ; this is the default.
    static let processGuide = """
    The project's own instructions (CLAUDE.md, AGENTS.md, CONTRIBUTING.md) come first; where they are silent, work like this.

    1. Read first: the feature (markview_get_feature) with its approved requirements, accepted decisions and answered questions \
    are binding. Open questions are not yours to settle; ask the user, or add the question with markview_add_question.
    2. Branch: one branch per feature or bug, from an up-to-date main: feat/<feature-slug>, fix/<BUG-id>-<slug>, docs/<slug>. \
    Never commit to main directly.
    3. Work in the branch in small commits; keep the change within the feature's requirements. A decision you must make that the \
    specification does not cover: record it with markview_add_decision (status proposed) instead of burying it in code.
    4. Verify: build and run the project's checks and tests, then check each acceptance criterion of the requirements you implemented.
    5. Pull request: one per feature or bug, into main; describe the change, link the feature (slug and REQ ids), the version if the \
    project has one, and the test plan. Merge it after the checks pass if the project's rules say so.
    6. Statuses: attach your session with markview_attach_issue before you start; MarkView completes implemented / fixed itself from \
    delivery evidence, and you may ask for them with markview_set_status / markview_set_bug_status once \
    markview_issue_context says the evidence is complete. Write "Feature: <slug>" on a line of its own in every commit message and \
    pull request description of a feature (a bug's id at the start of the message) so MarkView finds the work. Never edit the \
    status in the Markdown files. Mark requirements approved only when the user did.
    7. Report: say what you did, the pull request link, whether it is merged, and anything left open.
    """

    // MARK: - Writing the files

    static func decisionBody(context: String, alternatives: [String], decision: String, reason: String, consequences: String) -> String {
        """
        ## Context

        \(context)

        ## Alternatives

        \(alternatives.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))

        ## Decision

        \(decision)

        ## Reason

        \(reason)

        ## Consequences

        \(consequences)
        """
    }

    static func questionBody(question: String, why: String, options: [(label: String, text: String)], recommended: String) -> String {
        var body = "## Question\n\n\(question)\n\n## Why it matters\n\n\(why)\n"
        if !options.isEmpty {
            body += "\n## Options\n\n" + options.map { "- **\($0.label)**: \($0.text)" }.joined(separator: "\n") + "\n"
        }
        if !recommended.isEmpty { body += "\n## Recommended\n\n\(recommended)\n" }
        return body
    }

    static func bugBody(title: String, summary: String, steps: [String], expected: String, actual: String, environment: String) -> String {
        var sections: [(String, String)] = [
            ("Summary", summary),
            ("Steps to reproduce", steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")),
            ("Expected", expected), ("Actual", actual),
            ("Environment", environment.isEmpty ? "Unknown" : environment),
        ]
        sections.removeAll { $0.1.isEmpty }
        return "# \(title)\n\n" + sections.map { "## \($0.0)\n\n\($0.1)" }.joined(separator: "\n\n")
    }

    // MARK: - Arguments

    /// Why an argument is wrong, in words for the agent; nil when it is fine.
    struct Invalid: Error { let message: String }

    static let maxText = 20_000

    static func text(_ args: [String: Any], _ key: String, required: Bool = false) throws -> String {
        let value = (args[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if required && value.isEmpty { throw Invalid(message: "`\(key)` is required.") }
        if value.count > maxText { throw Invalid(message: "`\(key)` is too long (\(value.count) characters; the limit is \(maxText)).") }
        return value
    }

    static func list(_ args: [String: Any], _ key: String, limit: Int = 40) throws -> [String] {
        guard let raw = args[key] else { return [] }
        guard let items = raw as? [String] else { throw Invalid(message: "`\(key)` must be an array of strings.") }
        let cleaned = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if cleaned.count > limit { throw Invalid(message: "`\(key)` has \(cleaned.count) items; the limit is \(limit).") }
        if let long = cleaned.first(where: { $0.count > 2_000 }) { throw Invalid(message: "An item of `\(key)` is too long: \(long.prefix(60))…") }
        return cleaned
    }

    static func choice(_ args: [String: Any], _ key: String, in allowed: [String], default fallback: String) throws -> String {
        guard let value = (args[key] as? String)?.trimmingCharacters(in: .whitespaces).lowercased(), !value.isEmpty else { return fallback }
        guard allowed.contains(value) else { throw Invalid(message: "`\(key)` must be one of: \(allowed.joined(separator: ", ")).") }
        return value
    }

    /// The `priority` of a feature tool: nil when it is not given, "" to clear it (only where `clearable`; elsewhere an empty
    /// value is as if not given), else one of `FeatureVocabulary.featurePriorities`.
    static func priority(_ args: [String: Any], clearable: Bool) throws -> String? {
        guard let raw = args["priority"] else { return nil }
        let allowed = FeatureVocabulary.featurePriorities.joined(separator: ", ")
        guard let text = raw as? String else { throw Invalid(message: "`priority` must be one of: \(allowed).") }
        let value = text.trimmingCharacters(in: .whitespaces).lowercased()
        if value.isEmpty { return clearable ? "" : nil }
        guard FeatureVocabulary.featurePriorities.contains(value) else {
            throw Invalid(message: "`priority` must be one of: \(allowed)" + (clearable ? "; an empty string clears it." : "."))
        }
        return value
    }

    /// A feature slug exactly as listed: no path parts.
    static func isPlainName(_ value: String) -> Bool {
        !value.isEmpty && !value.contains("/") && !value.contains("\\") && !value.hasPrefix(".") && !value.contains("..")
    }

    /// An issue named in `regression_of` or `related`: a feature slug or a bug key of the project.
    enum IssueName: Equatable {
        /// Empty: nothing named (clears the field when updating).
        case empty
        case feature(String)
        case bug(String)
        /// A bug naming itself.
        case itself
        case unknown(String)
    }

    static func issueName(_ raw: String, features: [String], bugs: [String], own: String? = nil) -> IssueName {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .empty }
        if isPlainName(name), features.contains(name) { return .feature(name) }
        guard let key = bugs.first(where: { $0.uppercased() == name.uppercased() }) else { return .unknown(name) }
        return key.uppercased() == own?.uppercased() ? .itself : .bug(key)
    }

    /// Valid statuses for the object an id names ("REQ-003" → requirement statuses); nil for an unknown id.
    static func statuses(forObjectID id: String) -> [String]? {
        switch id.split(separator: "-").first.map(String.init) {
        case "REQ": return FeatureVocabulary.requirementStatuses
        case "Q": return FeatureVocabulary.questionStatuses
        case "DEC": return FeatureVocabulary.decisionStatuses
        case "F": return FeatureVocabulary.findingStatuses
        default: return nil
        }
    }

    /// Statuses an agent may set on a feature: never the implementation stages, which the app records.
    static let agentFeatureStatuses = ["idea", "exploring", "draft", "review", "ready"]
    /// Statuses that record a decision of the person: an agent sets them only when told to.
    static let personsStatuses: Set<String> = ["approved", "accepted", "rejected", "answered", "superseded"]
    /// Front matter keys of an object that hold ids of the same feature.
    static let linkKeys = ["depends_on", "decisions", "supersedes", "related", "blocking", "requirements", "questions", "produces", "refs"]

    // MARK: - Command line

    /// `MarkView --project-call <tool> ['<json>']`: one tool call from a shell, for agents that cannot use MCP
    /// servers. Prints the reply; exit status 1 when the call failed.
    static func runCall(arguments: [String]) -> Never {
        guard let flag = arguments.firstIndex(of: "--project-call"), flag + 1 < arguments.count else {
            print("usage: MarkView --project-call <tool> ['<json arguments>']   (tools: \(tools.map(\.name).joined(separator: ", ")))")
            exit(2)
        }
        let name = arguments[flag + 1]
        var args: [String: Any] = [:]
        if flag + 2 < arguments.count, !arguments[flag + 2].hasPrefix("--") {
            guard let data = arguments[flag + 2].data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                print("The arguments are not a JSON object.")
                exit(2)
            }
            args = object
        }
        guard toolNames.contains(name) else {
            print("Unknown tool. Tools: \(tools.map(\.name).joined(separator: ", "))")
            exit(2)
        }
        let reply = BrowserAgentTools.callApp(profile: profile, arguments: arguments, tool: name, args: args)
        print(reply.text)
        exit(reply.isError ? 1 : 0)
    }

    // MARK: - Skill

    /// The text of the Skill (`SKILL.md`) that teaches agents the same, for those without MCP.
    static func skillText(executable: String) -> String {
        """
        ---
        name: markview
        description: Read and extend the MarkView project you are working in: features, requirements, decisions, questions, bugs and prototypes. Use it to turn a prototype or an idea into MarkView features, to add requirements or bugs, or to see what the project's specification says.
        ---

        # MarkView project tools

        MarkView is the documentation environment of this project. Its features, bugs and prototypes are Markdown files in the \
        repository, and MarkView must write them so that they keep its exact format. You do that by running the command below; \
        never create or edit files under docs/features or docs/bugs by hand.

        The command works only while MarkView is running with this project open; otherwise it prints that nothing is available \
        and touches nothing. It writes only to the project of the window you work in.

        ```
        "\(executable)" --project-call <tool> '<json arguments>'
        ```

        Start with `--project-call markview_guide '{"topic":"overview"}'`, then read before you add.

        Tools: \(tools.map { "`\($0.name)`" }.joined(separator: ", ")).

        Each tool's arguments:
        \(tools.map { "- `\($0.name)`: " + $0.description + " Arguments: " + argumentSummary($0) }.joined(separator: "\n"))

        ## Turning a prototype into features

        1. `markview_list_prototypes`, then `markview_get_prototype` with `{"prototype":"<slug>"}` (read SPEC.md and screens).
        2. `markview_list_features` to see what already exists.
        3. For each capability (not each screen): `markview_create_feature`, then one `markview_add_requirement` per behaviour, with \
        testable acceptance criteria; `markview_add_decision` for choices; `markview_add_question` for what the prototype leaves open.
        4. Report the slugs you created.

        ## A prototype handed to you as a reference

        A person copies a prototype's reference from Prototype Studio, `markview://prototype/<slug>`, and gives it to you as \
        the basis for implementation changes. Pass it to `markview_get_prototype` as `prototype` (the slug, the reference or \
        the `docs/prototypes/<slug>` path all work): you get its latest saved version, files, assumptions, known gaps, review \
        history and SPEC.md when it was exported. The reference names the prototype, not a version, so it always resolves to \
        the latest saved version and stays valid after further edits. It resolves in a checkout of the project that holds \
        `docs/prototypes/<slug>/` (committed with the project): it works for agents with the same project open and is not a \
        link to publish. \
        Reading it changes no source file; the implementation is yours to make from what the prototype shows.

        ## Deployments

        `deployments` in the guide (`--project-call markview_guide '{"topic":"deployments"}'`): where the project runs and how each place \
        is doing. `markview_deployments` shows it, `markview_deployments_propose` suggests a place you found, `markview_deployments_status` \
        looks now, `markview_deployments_logs` and `markview_deployments_run` read logs and run commands, `markview_deployments_db` looks into a \
        connected PostgreSQL database (size, tables, rows, read-only queries). Read-only commands run at once; \
        anything else waits for the person's yes in the app. Never put a password, token or key into a call.

        ## How work is done

        The project's own instructions (CLAUDE.md, AGENTS.md, CONTRIBUTING.md) come first. Where they are silent: read the feature \
        and treat approved requirements, accepted decisions and answered questions as binding; work on one branch per feature or bug \
        (feat/<slug>, fix/<BUG-id>-<slug>), never on main; verify against the acceptance criteria; open one pull request per feature or \
        bug; leave status changes after "ready" to MarkView, which records them from git and GitHub. The full text: \
        `--project-call markview_guide '{"topic":"process"}'`.
        """
    }

    private static func argumentSummary(_ tool: BrowserAgentTools.Tool) -> String {
        if tool.properties.isEmpty { return "none." }
        return tool.properties.keys.sorted().map { $0 + (tool.required.contains($0) ? " (required)" : "") }.joined(separator: ", ") + "."
    }
}
