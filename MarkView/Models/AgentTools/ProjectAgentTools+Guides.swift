import Foundation

/// What `markview_guide` answers: one text per topic, the same for the MCP server and the Skill.
extension ProjectAgentTools {
    // MARK: - Guide

    static let guideTopics = ["overview", "feature", "requirement", "decision", "question", "bug", "prototype", "workflow", "workflow-format", "process", "lifecycle", "deployments"]

    /// `workflow` is the project's: the lifecycle guide names its statuses when they differ from the standard ones (feature-3).
    static func guide(_ topic: String?, workflow: ProjectWorkflow = .standard) -> String {
        let topic = topic ?? "overview"
        if topic == "lifecycle" { return IssueLifecycleContext.guidance(for: workflow) }
        return writtenGuides[topic] ?? overviewGuide
    }

    /// The topics whose text does not depend on the project.
    private static var writtenGuides: [String: String] {
        ["feature": featureGuide, "requirement": requirementGuide, "decision": decisionGuide, "question": questionGuide,
         "bug": bugGuide, "prototype": prototypeGuide, "workflow": workflowGuide, "workflow-format": WorkflowFormatGuide.text,
         "process": processGuide, "deployments": deploymentsGuide]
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
}
