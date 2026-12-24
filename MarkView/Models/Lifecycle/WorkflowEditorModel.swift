import Combine
import Foundation
import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Which transition table the diagram edits: the one of a work-item type, or the own one of a process.
enum WorkflowScope: Hashable {
    case type(IssueKind)
    case process(String)
}

/// The state of the Workflow tab (BUG-108). The window keeps it, not the view, so edits that are not saved yet survive a switch
/// to another tab and back. The draft is the workflow being edited; the graphical view and the source view are two ways of editing
/// the same draft, and saving goes through the same checks and the same replacement of items as before (DEC-021).
@MainActor
final class WorkflowEditorModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case visual = "Visual", source = "Source"
        var id: String { rawValue }
    }

    enum Page: String, CaseIterable, Identifiable {
        case features = "Features", bugs = "Bugs", processes = "Processes"
        var id: String { rawValue }
    }

    private let tasks = TaskBag()

    @Published var draft = ProjectWorkflow.standard
    @Published var mode = Mode.visual
    @Published var page = Page.features
    /// The draft as JSON while the source view is open; what the person types there.
    @Published var sourceText = ""
    /// Why the source text is not a workflow; nil when it is.
    @Published var sourceError: String?
    @Published var impact = WorkflowImpact()
    @Published var statusChoices: [String: String] = [:]
    @Published var variantChoices: [String: String] = [:]
    @Published var message: String?
    @Published var newStatus = ""
    /// The processes whose own transitions are open.
    @Published var expanded: Set<String> = []
    /// The project's own Definition of Done, read off the main thread; nil when it has none (REQ-001: no checklist, no warning).
    @Published var checklist: DefinitionOfDone?

    /// The project the draft was read for, and the workflow as it was when read: a draft equal to it has no unsaved change.
    private var projectKey: String?
    private var base: ProjectWorkflow?

    var isDirty: Bool { base.map { $0 != draft } ?? false }

    private static let blankVariant = VariantTemplate.directToMain.variant(kind: .feature, id: "")

    /// A binding to one process of the draft, for the Processes page and for the card of an arrow in the diagram. A process that is
    /// gone (removed from the source view meanwhile) reads as a blank one and writes nothing.
    func variantBinding(_ id: String) -> Binding<RuleVariant> {
        Binding(get: { [unowned self] in
            draft.variants.first { $0.id == id } ?? Self.blankVariant
        }, set: { [unowned self] value in
            guard let index = draft.variants.firstIndex(where: { $0.id == id }) else { return }
            draft.variants[index] = value
        })
    }

    /// Remove a process without leaving its type without a default. With several alternatives,
    /// the person chooses the new default before the process is removed from the draft.
    @discardableResult
    func removeProcess(_ id: String, replacementDefault: String? = nil) -> Bool {
        guard let process = draft.variant(id) else { return false }
        let remaining = draft.variants(for: process.kind).filter { $0.id != id }
        guard let first = remaining.first else { return false }
        var updated = draft
        if draft.defaultVariantID(process.kind) == id {
            let replacement = if let replacementDefault {
                remaining.first { $0.id == replacementDefault }
            } else {
                remaining.count == 1 ? first : nil
            }
            guard let replacement else { return false }
            if process.kind == .feature {
                updated.defaultFeatureVariant = replacement.id
            } else {
                updated.defaultBugVariant = replacement.id
            }
        }
        updated.variants.removeAll { $0.id == id }
        draft = updated
        expanded.remove(id)
        return true
    }

    // MARK: Reading

    /// Called when the tab is shown. A different project starts a new draft; the same project keeps unsaved edits and, when there
    /// are none, takes up whatever the file holds now (a repair by hand, a pull from git).
    func attach(to store: FeatureStore) {
        let key = store.root?.standardizedFileURL.path
        if key != projectKey || base == nil {
            projectKey = key
            reload(from: store)
        } else if !isDirty {
            reload(from: store)
        }
    }

    /// Reads the file again and drops every unsaved edit.
    func reload(from store: FeatureStore) {
        store.lifecycle.reloadWorkflow()
        let loaded = store.lifecycle.workflow
        draft = loaded
        base = loaded
        impact = WorkflowImpact()
        statusChoices = [:]
        variantChoices = [:]
        message = nil
        sourceError = nil
        if mode == .source { sourceText = Self.sourceText(for: store) ?? ProjectWorkflowStore.text(of: loaded) }
        loadChecklist(root: store.root)
    }

    /// Reads the project's Definition of Done in the background: the file is small, but file reads stay off the main thread.
    private func loadChecklist(root: URL?) {
        guard let root else { checklist = nil; return }
        // A later read replaces this one, and the editor going away ends it.
        tasks.store(Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { DefinitionOfDone.loadIfPresent(root: root) }.value
            guard !Task.isCancelled else { return }
            self?.checklist = loaded
        }, for: "checklist")
    }

    /// The processes whose settings decide the steps of `scope`: those of a type that follow its transitions, or the process itself.
    func followers(of scope: WorkflowScope) -> [RuleVariant] {
        switch scope {
        case .type(let kind): return draft.variants(for: kind).filter { $0.rules == nil }
        case .process(let id): return draft.variant(id).map { [$0] } ?? []
        }
    }

    /// What the source view shows for a workflow file that cannot be used: the file itself, so that the person sees what is wrong.
    private static func sourceText(for store: FeatureStore) -> String? {
        guard !store.lifecycle.workflowLoad.isEditable, let url = store.lifecycle.workflowStore?.url else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    // MARK: Graphical and source views

    func switchMode(_ new: Mode, store: FeatureStore) {
        guard new != mode else { return }
        switch new {
        case .source:
            sourceText = Self.sourceText(for: store) ?? ProjectWorkflowStore.text(of: draft)
            sourceError = nil
            mode = .source
        case .visual:
            if let sourceError {
                message = "The source is not a workflow yet, so the graphical view cannot show it: " + sourceError
                return
            }
            message = nil
            mode = .visual
        }
    }

    /// The source text changed: the draft follows it while it parses; while it does not, the draft keeps its last good state and
    /// saving is off.
    func sourceChanged() {
        guard mode == .source else { return }
        switch ProjectWorkflowStore.parse(Data(sourceText.utf8)) {
        case .success(let workflow):
            sourceError = nil
            if workflow != draft { draft = workflow }
        case .failure(let load):
            switch load {
            case .unsupported(let schema): sourceError = "schema \(schema) is newer than this app understands (\(ProjectWorkflow.currentSchema))"
            case .damaged(let reason): sourceError = reason
            case .missing, .loaded: sourceError = "the text is not a workflow"
            }
        }
    }

    func resetToStandard() {
        var standard = ProjectWorkflow.standard
        standard.revision = draft.revision
        draft = standard
        if mode == .source { sourceText = ProjectWorkflowStore.text(of: standard) }
    }

    /// The flow the draft is on, by the ids and roles of its statuses; nil for a flow someone changed.
    var currentFlow: WorkflowFlow? { WorkflowFlow.matching(draft) }

    /// Loads a classic flow into the draft (REQ-003). Nothing is stored: Save checks the whole workflow and asks what replaces each
    /// status or process that work items still use (DEC-021), and "Reload from file" brings the old one back.
    func apply(_ flow: WorkflowFlow) {
        load(into: flow.applied(to: draft), message: "\(flow.title) is loaded into the draft. Nothing is saved yet: check the Features and Bugs pages, then press Save. Work items whose status is not in this flow will ask what replaces it.")
    }

    /// Loads a saved template into the draft as a whole: states, transitions and processes (feature workflow-templates, REQ-002). Like
    /// a flow it stores nothing; Save asks what replaces each status and process that work items use and the template does not have.
    func apply(_ template: WorkflowTemplate) {
        load(into: template.applied(to: draft), message: "The template “\(template.name)” is loaded into the draft: states, transitions and processes. Nothing is saved yet: check the Features, Bugs and Processes pages, then press Save. Work items whose status or process is not in this template will ask what replaces it.")
    }

    /// Loads the workflow an assistant proposed into the draft as a whole (feature
    /// assistants-confirm-delivery-with-evidence-and-propose-workflow, REQ-003). Like a flow or a template it stores nothing: Save checks
    /// it, asks what replaces each status and process that work items use and the proposal lacks, and refuses it if the file moved on.
    func apply(_ proposal: WorkflowProposal) {
        load(into: proposal.workflow, message: "The proposal by \(proposal.proposedBy) is loaded into the draft: \u{201C}\(proposal.summary)\u{201D}. Nothing is saved yet: check the Features, Bugs and Processes pages, then press Save. “Reload from file” brings the current workflow back.")
    }

    private func load(into workflow: ProjectWorkflow, message text: String) {
        draft = workflow
        page = .features
        impact = WorkflowImpact()
        statusChoices = [:]
        variantChoices = [:]
        expanded = []
        message = text
        if mode == .source { sourceText = ProjectWorkflowStore.text(of: draft) }
    }

    // MARK: Saving

    func save(in store: FeatureStore) {
        message = nil
        impact = store.lifecycle.workflowImpact(of: draft)
        switch store.lifecycle.saveWorkflow(draft, statusReplacements: chosenStatusReplacements(),
                                            variantReplacements: chosenVariantReplacements(), by: .human(store.lifecycleActor)) {
        case .success(let report): adopt(report)
        case .failure(let error): message = explanation(of: error)
        }
    }

    private func chosenStatusReplacements() -> [IssueKind: [String: String]] {
        var replacements: [IssueKind: [String: String]] = [:]
        for (kind, removed) in impact.statuses {
            for status in removed.keys {
                if let chosen = statusChoices["\(kind.rawValue):\(status)"], !chosen.isEmpty { replacements[kind, default: [:]][status] = chosen }
            }
        }
        return replacements
    }

    private func chosenVariantReplacements() -> [String: String] {
        var replacements: [String: String] = [:]
        for variant in impact.variants.keys {
            if let chosen = variantChoices[variant], !chosen.isEmpty { replacements[variant] = chosen }
        }
        return replacements
    }

    private func adopt(_ report: IssueLifecycleCoordinator.WorkflowSaveReport) {
        draft = report.workflow
        base = report.workflow
        impact = WorkflowImpact()
        statusChoices = [:]
        variantChoices = [:]
        if mode == .source { sourceText = ProjectWorkflowStore.text(of: report.workflow) }
        message = report.failures.isEmpty
            ? "Saved as revision \(report.workflow.revision)."
            : "The workflow is saved, but not every item could be moved:\n" + report.failures.prefix(5).joined(separator: "\n")
    }

    private func explanation(of error: WorkflowStoreError) -> String {
        if case .invalid = error, !impact.isEmpty {
            return "Choose a replacement for each item listed above, then save again."
        }
        if case .stale(let current) = error {
            return "The workflow was changed elsewhere meanwhile (it is now revision \(current)), so this edit was not saved over it. Use “Reload from file”, then repeat your change."
        }
        return error.localizedDescription
    }
}
