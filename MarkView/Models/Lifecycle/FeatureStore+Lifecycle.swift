import Foundation
import MarkViewCore

/// The one place where the status of a feature or a bug changes (issue-lifecycle-management, REQ-001, plan I-3). It owns the
/// project's `IssueTransitionService` (journal `.dde/lifecycle/transitions.jsonl`, status stored in the Markdown front matter),
/// the session links, and the glue that turns a request from the window, an agent tool, a hand-off or the GitHub sync into
/// evidence and a `TransitionRequest`. Every writer calls `transition` or `request`; a status written any other way is found by
/// `reconcileLocal` and recorded as an unverified external edit (DEC-015).
@MainActor
final class IssueLifecycleCoordinator {
    unowned let store: FeatureStore

    struct Parts {
        var root: String
        var service: IssueTransitionService
        var statuses: MarkdownIssueStatusStore
        var sessions: SessionLinkStore
        var workflowStore: ProjectWorkflowStore
        /// What the workflow file held when it was last read (feature-3, DEC-026).
        var workflow: WorkflowLoad
    }

    var cached: Parts?
    /// Workflow recovery and saves for the same project stay serialized across windows.
    static var recoveringProjects: Set<String> = []
    var retryTask: Task<Void, Never>?
    var reconciling = false
    var preloading = false
    var reconcileRequested = false
    var progressTask: Task<Void, Never>?
    /// When each item under way was last looked at for completion ("bug:BUG-012").
    var lastProgressCheck: [String: Date] = [:]
    static let progressInterval: TimeInterval = 300
    /// Pull requests seen merged since MarkView started: the first look at an item records what is merged and raises nothing
    /// (REQ-004).
    var mergedWatcher = MergedPullRequestWatcher()
    /// True while the step of an event is being made: that step raises no event of its own.
    var makingEventStep = false
    /// The workflow change an assistant proposed, held for the person to review in the Workflow tab; at most one, in memory only
    /// (feature assistants-confirm-delivery-with-evidence-and-propose-workflow, DEC-001, DEC-005).
    var workflowProposal: WorkflowProposal?

    init(store: FeatureStore) { self.store = store }

    var parts: Parts? {
        guard let root = store.root else { return nil }
        let key = root.standardizedFileURL.path
        if let cached, cached.root == key { return cached }
        let folder = ProjectPaths.lifecycleFolder(root)
        let statuses = MarkdownIssueStatusStore(root: root)
        let workflowStore = ProjectWorkflowStore(projectRoot: root)
        let load = readWorkflow(workflowStore, root: root)
        let made = Parts(root: key,
                         service: IssueTransitionService(storage: FileTransitionStorage(url: folder.appendingPathComponent("transitions.jsonl")), statuses: statuses),
                         statuses: statuses,
                         sessions: SessionLinkStore(url: folder.appendingPathComponent("sessions.jsonl")),
                         workflowStore: workflowStore, workflow: load)
        cached = made
        return made
    }

    // MARK: - The project workflow (feature-3)

    /// What the workflow file holds now: loaded, not adopted yet, damaged, or from a newer app.
    var workflowLoad: WorkflowLoad { parts?.workflow ?? .missing }

    /// The workflow that decides transitions now. When the file cannot be used this is the built-in standard workflow, and
    /// `workflowProblem` says so (DEC-026).
    var workflow: ProjectWorkflow { workflowLoad.effective }

    var workflowProblem: String? { workflowLoad.problem }

    var workflowStore: ProjectWorkflowStore? { parts?.workflowStore }

    /// What the workflow file holds. A project that records its lifecycle adopts the standard workflow the first time it is opened
    /// and again whenever an adoption could not be written (DEC-022, DEC-024); a draft that is not a project yet, or a plain folder
    /// opened as a viewer, gets no files.
    private func readWorkflow(_ workflowStore: ProjectWorkflowStore, root: URL) -> WorkflowLoad {
        let load = workflowStore.load()
        if case .missing = load, store.recordsLifecycle {
            return workflowStore.adoptIfMissing(projectRoot: root, newProjectTemplate: WorkflowTemplateStore.shared.defaultTemplate())
        }
        return load
    }

    /// Reads the file again, so that a repair made outside the app takes effect.
    func reloadWorkflow() {
        guard var current = cached ?? parts, let root = store.root else { return }
        current.workflow = readWorkflow(current.workflowStore, root: root)
        cached = current
        store.objectWillChange.send()
    }

    /// Resolves the bug report path to scope lifecycle reads/writes to one file: keeps an explicit `reportPath` (never falling
    /// back to another report with the same ID), otherwise resolves the first matching file for key-only callers.
    func resolvedReportPath(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) -> String? {
        guard kind == .bug else { return nil }
        if let reportPath {
            let trimmed = reportPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return parts?.statuses.fileURL(kind: .bug, issue: issue).map { store.relativePath($0) }
    }

    /// The variant assigned to an item, else the default of its type.
    func variant(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) -> RuleVariant? {
        workflow.resolvedVariant(kind, assigned: history(kind, issue, reportPath: reportPath)?.assignedVariant)
    }

    /// The assigned variant id, nil when none was assigned (the item follows the default of its type).
    func assignedVariantID(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) -> String? {
        history(kind, issue, reportPath: reportPath)?.assignedVariant
    }

    /// Records the variant of an item. Only a person picks one (DEC-019); the variant must exist for the type of the item.
    @discardableResult
    func assignVariant(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, to variantID: String,
                       by actor: LifecycleActor, reason: String? = nil) -> Bool {
        guard let parts, actor.kind == .human, let chosen = workflow.variant(variantID), chosen.kind == kind else { return false }
        let path = resolvedReportPath(kind, issue, reportPath: reportPath)
        let previous = parts.service.history(kind, issue, reportPath: path).assignedVariant
        let assignment = VariantAssignment(variant: variantID, previous: previous, reason: reason, workflowRevision: workflow.revision)
        let wrote = parts.service.recordAssignment(kind, issue, reportPath: path, assignment, actor: actor) != nil
        if wrote { store.objectWillChange.send() }
        return wrote || previous == variantID
    }

    /// A feature made by the Quick Feature intake follows the project's Quick feature process when the project has one (BUG-108). The
    /// intake is a person's choice, so the assignment is made in their name; without such a process the feature keeps the default.
    func assignQuickFeatureProcess(_ slug: String) {
        guard workflow.variant(ProcessTemplate.quickFeatureID)?.kind == .feature else { return }
        assignVariant(.feature, slug, to: ProcessTemplate.quickFeatureID, by: .human(store.lifecycleActor),
                      reason: "Created from the Quick Feature intake.")
    }

    /// Gives every item without a variant the standard one of its type, once, when the workflow was adopted (DEC-024). The default
    /// of a type may change later; the items that existed keep how they were treated before. The marker file survives a quit: the
    /// pass is repeated at each start until every item has its variant, and only after the project's items were read at least once.
    nonisolated static func assignExistingItems(parts: Parts, items: [(kind: IssueKind, issue: String, reportPath: String?)], revision: Int) {
        guard parts.workflowStore.assignmentPending else { return }
        let complete = parts.service.recordInitialAssignments(
            items, variantFor: { $0 == .feature ? StandardWorkflow.featureVariantID : StandardWorkflow.bugVariantID },
            actor: .system("MarkView"), reason: "The standard workflow was adopted.", workflowRevision: revision)
        if complete { parts.workflowStore.clearAssignmentPending() }
    }

    /// The statuses of a type with the transitions of the process an item follows: its assigned variant's own, else the type's. With
    /// no item (`issue` nil) the default process of the type answers.
    func lifecycle(_ kind: IssueKind, of issue: String?, reportPath: String? = nil) -> IssueLifecycleDefinition {
        workflow.lifecycle(kind, variant: issue.flatMap { history(kind, $0, reportPath: reportPath)?.assignedVariant })
    }

    /// The status a start moves an item to from `status`, as the workflow has it; nil when it has no start from there.
    func startTarget(_ kind: IssueKind, from status: String, issue: String? = nil, reportPath: String? = nil) -> String? {
        let normalized = LifecycleVocabulary.normalize(status)
        return lifecycle(kind, of: issue, reportPath: reportPath).rules.first { $0.kind == .start && $0.from.contains(normalized) }?.to
    }

    /// The status the workflow lets `actor` end an item in from its status through a step of one of `kinds`: a cancellation
    /// closes a bug that needs no fix or archives a feature; an acceptance closes a fixed bug.
    func endingTarget(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, actor: LifecycleActorKind, via kinds: Set<TransitionKind>) -> String? {
        guard let stored = storedStatus(kind, issue, reportPath: reportPath) else { return nil }
        let normalized = LifecycleVocabulary.normalize(stored)
        return lifecycle(kind, of: issue, reportPath: reportPath).rules.first { kinds.contains($0.kind) && $0.from.contains(normalized) && $0.needs[actor] != nil }?.to
    }

    func cancellationTarget(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, actor: LifecycleActorKind) -> String? {
        endingTarget(kind, issue, reportPath: reportPath, actor: actor, via: [.cancellation])
    }

    /// The status a reopening by MarkView (a regression report) moves a completed item to.
    func regressionTarget(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, from status: String) -> String? {
        let normalized = LifecycleVocabulary.normalize(status)
        return lifecycle(kind, of: issue, reportPath: reportPath).rules.first { $0.kind == .reopen && $0.from.contains(normalized) && $0.needs[.system] != nil }?.to
    }

    var service: IssueTransitionService? { parts?.service }
    var sessions: SessionLinkStore? { parts?.sessions }

    // MARK: - Reading

    func storedStatus(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) -> String? {
        let path = resolvedReportPath(kind, issue, reportPath: reportPath)
        return parts?.statuses.status(kind: kind, issue: issue, reportPath: path)
    }

    func history(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) -> IssueHistory? {
        let path = resolvedReportPath(kind, issue, reportPath: reportPath)
        return parts?.service.history(kind, issue, reportPath: path)
    }

    /// Whether the status of the item is backed by evidence (DEC-010), judged from its history.
    func completion(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, status: String, delivery: DeliveryVerdict? = nil) -> IssueCompletionState {
        guard let history = history(kind, issue, reportPath: reportPath) else { return .unknown("The project has no lifecycle history yet.") }
        return IssueCompletion.state(kind: kind, status: status, history: history, deliveryNow: delivery, workflow: workflow)
    }

    static func label(_ state: IssueCompletionState) -> String {
        switch state {
        case .verified: return "verified completion"
        case .notComplete: return "not complete"
        case .cancelled(let why): return "cancelled (\(why))"
        case .overridden: return "completed by an override, not verified"
        case .unverifiedEdit: return "status edited outside MarkView, not verified"
        case .unknown(let why): return "unknown (\(why))"
        }
    }
}

/// What a single transition carries besides the item, the target status and the actor.
struct TransitionOptions {
    var reason: String?
    /// The person's override.
    var force: Bool = false
    var evidence: LifecycleEvidence = .none
    /// The status the caller saw; nil: the one stored now.
    var seen: String?
    /// Idempotency key of the request.
    var command: String = UUID().uuidString
    /// Whether a refusal is shown in the window.
    var surface: Bool = true
    /// Workspace-relative bug report path, when targeting a specific report file.
    var reportPath: String? = nil
    /// Whether to reload `FeatureStore` immediately after reaching the target status.
    var reload: Bool = true
}

/// What a request that gathers its own evidence carries besides the item, the target status and the actor.
struct TransitionRequestOptions {
    var reason: String?
    var force: Bool = false
    /// What was verified, for an acceptance.
    var acceptance: String?
    var cancellation: CancellationEvidence?
    var command: String = UUID().uuidString
    var surface: Bool = true
    /// Workspace-relative bug report path, when targeting a specific report file.
    var reportPath: String? = nil
    /// The status the caller saw; nil: the status stored when the request starts.
    var seen: String? = nil
    /// Whether to reload `FeatureStore` immediately after reaching the target status.
    var reload: Bool = true
}

extension FeatureStore {
    /// A step between the specification stages, made by the person's click or by the app's own workflow (Explore, Review,
    /// Quick feature). These steps need no evidence; archived, implementing and later statuses are not reached this way.
    @discardableResult
    func moveFeature(_ slug: String, to status: String, by actor: LifecycleActor, reason: String? = nil, surface: Bool = true) -> ApplyResult {
        lifecycle.transition(.feature, slug, to: status, actor: actor, with: TransitionOptions(reason: reason, surface: surface))
    }

    /// A bug status step the app itself makes (a validity verdict, a restore after a failed hand-off).
    @discardableResult
    func moveBug(_ key: String, to status: String, by actor: LifecycleActor, with options: TransitionOptions = TransitionOptions()) -> ApplyResult {
        lifecycle.transition(.bug, key, to: status, actor: actor, with: options)
    }
}
