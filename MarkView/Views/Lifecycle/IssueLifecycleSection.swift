import SwiftUI

/// The Lifecycle section of a feature or a bug (issue-lifecycle-management, REQ-001, REQ-004, REQ-005): where the issue stands, what
/// the history says about every change (who, when, why, on what evidence), which requests were refused and why, what differs
/// from the observed work, and how the GitHub writes ended. A person can accept or reopen from here and ask MarkView to check the
/// delivery evidence; the status menus of the panels cover the other changes.
struct IssueLifecycleSection: View {
    @Environment(\.palette) private var palette
    @ObservedObject var store: FeatureStore
    let kind: IssueKind
    let issue: String
    var reportPath: String? = nil
    let status: String

    @State private var model: IssueLifecycleDisplay?
    @State private var delivery: DeliveryVerdict?
    @State private var checkNote: String?
    @State private var checking = false
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if expanded, let model {
                variantPicker(model)
                actions(model)
                if let delivery { deliveryBlock(delivery) }
                if !model.discrepancies.isEmpty { discrepancyBlock(model.discrepancies) }
                rows("History", model.history, empty: "No change recorded yet.")
                if !model.blocked.isEmpty { rows("Blocked requests", model.blocked, empty: "") }
                if !model.github.isEmpty { rows("GitHub", model.github, empty: "") }
            }
        }
        // A verdict and its note belong to the status they were read for; the caller gives each issue its own identity, so the
        // state of another issue is never shown here.
        .task(id: status) {
            delivery = nil
            checkNote = nil
            reload()
        }
    }

    private func reload() {
        model = store.lifecycle.display(kind, issue, reportPath: reportPath, delivery: delivery)
    }

    // MARK: Header

    private var header: some View {
        Button(action: { expanded.toggle() }) {
            HStack(spacing: 5) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right").uiFont(size: 8).foregroundColor(palette.textDim).frame(width: 10)
                Text("LIFECYCLE").uiFont(size: 9, weight: .bold).foregroundColor(palette.textDim)
                if let model { headerSummary(model) }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Status history, evidence, blocked requests and differences between the status and the observed work")
    }

    @ViewBuilder
    private func headerSummary(_ model: IssueLifecycleDisplay) -> some View {
        Text(model.completion).uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1)
        if !model.discrepancies.isEmpty {
            Text("· \(model.discrepancies.count) to reconcile").uiFont(size: 9, weight: .semibold).foregroundColor(palette.orange)
        }
    }

    // MARK: Actions

    private func actions(_ model: IssueLifecycleDisplay) -> some View {
        FlowButtons {
            startByNoteButton(model)
            confirmEventButton(model)
            checkEvidenceButton(model)
            acceptButton(model)
            reopenButton(model)
            SmallButton(title: "Refresh", icon: "arrow.clockwise") { reload() }
                .help("Read the history again")
        }
    }

    @ViewBuilder
    private func startByNoteButton(_ model: IssueLifecycleDisplay) -> some View {
        if model.canStartWithNote {
            SmallButton(title: "Start by note…", icon: "square.and.pencil") {
                if LifecycleStatusChange.startByNote(store: store, kind: kind, issue: issue, reportPath: reportPath) { reload() }
            }
            .help("Manual work has started: your note is the start evidence under this rule variant.")
        }
    }

    @ViewBuilder
    private func confirmEventButton(_ model: IssueLifecycleDisplay) -> some View {
        if let event = model.eventToConfirm, !model.eventConfirmed {
            SmallButton(title: "Confirm “\(event)”…", icon: "checkmark.shield") {
                LifecycleStatusChange.startConfirmDelivery(store: store, kind: kind, issue: issue, reportPath: reportPath, event: event) { reload() }
            }
            .help("This rule variant counts the work as delivered when you confirm that “\(event)” happened.")
        }
    }

    @ViewBuilder
    private func checkEvidenceButton(_ model: IssueLifecycleDisplay) -> some View {
        if model.canCheckEvidence || LifecycleVocabulary.isActiveStatus(kind, model.status, in: store.lifecycle.workflow) {
            SmallButton(title: checking ? "Checking…" : "Check evidence", icon: "checkmark.seal") { check() }
                .disabled(checking)
                .help("Reads git and, with the GitHub integration on, GitHub: merge, checks and the required release. A completed status that the evidence backs is confirmed.")
        }
    }

    @ViewBuilder
    private func acceptButton(_ model: IssueLifecycleDisplay) -> some View {
        if let target = model.acceptTarget {
            SmallButton(title: "Accept", icon: "checkmark.circle") {
                LifecycleStatusChange.start(store: store, kind: kind, issue: issue, reportPath: reportPath, to: target) { reload() }
            }
            .help(kind == .feature ? "Mark the feature verified: you checked that it works" : "Close the bug: you checked that the fix works")
        }
    }

    @ViewBuilder
    private func reopenButton(_ model: IssueLifecycleDisplay) -> some View {
        if let target = model.reopenTarget {
            SmallButton(title: "Reopen…", icon: "arrow.uturn.backward") {
                LifecycleStatusChange.startReopen(store: store, kind: kind, issue: issue, reportPath: reportPath, to: target) { reload() }
            }
            .help("The work came back: it goes back to \(target). Asks for a reason, which the history keeps.")
        }
    }

    /// The rule variant of the item: how its start, delivery and acceptance are judged. A person picks another at any time (DEC-019);
    /// the workflow's current rules apply to the next transition (DEC-020).
    private func variantPicker(_ model: IssueLifecycleDisplay) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("Rule variant").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
                variantMenu(model)
            }
            if !model.variantSummary.isEmpty {
                Text(model.variantSummary).uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func variantMenu(_ model: IssueLifecycleDisplay) -> some View {
        let variants = store.lifecycle.workflow.variants(for: kind)
        return Picker("", selection: variantSelection(model)) {
            ForEach(variants) { Text($0.name).tag($0.id) }
        }
        .labelsHidden().fixedSize().controlSize(.small)
        .help("Which conditions this \(kind.rawValue) must meet to start, to count as delivered and to be accepted")
    }

    private func variantSelection(_ model: IssueLifecycleDisplay) -> Binding<String> {
        Binding(get: { model.variantID }, set: { chosen in
            if store.lifecycle.assignVariant(kind, issue, reportPath: reportPath, to: chosen, by: .human(store.lifecycleActor)) { reload() }
        })
    }

    /// The check reads git and GitHub; it runs as a job of the store (one per item, ended by closing the folder), and shows its verdict here.
    private func check() {
        checking = true
        let started = store.jobs.start("evidence:\(kind.rawValue):\(reportPath ?? issue)") {
            let result = await store.lifecycle.checkEvidence(kind, issue, reportPath: reportPath)
            delivery = result.verdict
            checkNote = result.confirmed ? "The evidence backs the status: it is now confirmed." : nil
            checking = false
            reload()
        }
        // A check of this item that still runs shows its own progress; this click has nothing to wait for.
        if !started { checking = false }
    }

    // MARK: Blocks

    private func deliveryBlock(_ verdict: DeliveryVerdict) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Delivery evidence: \(verdict.label)").uiFont(size: 10, weight: .semibold)
                .foregroundColor(verdict.isComplete ? palette.green : palette.orange)
            if let checkNote { Text(checkNote).uiFont(size: 10).foregroundColor(palette.green) }
            ForEach(Array(verdict.lines.enumerated()), id: \.offset) { _, line in
                Text("• " + line).uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            }
            if case .unknown = verdict {
                Text("Unknown is never completion: MarkView does not record it as done.").uiFont(size: 9).foregroundColor(palette.textDim)
            }
        }
        .textSelection(.enabled)
    }

    private func discrepancyBlock(_ notes: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("To reconcile").uiFont(size: 10, weight: .semibold).foregroundColor(palette.orange)
            ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                Text("• " + note).uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(6).frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.orange.opacity(0.08)).cornerRadius(5)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func rows(_ title: String, _ rows: [LifecycleRow], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            if rows.isEmpty {
                Text(empty).uiFont(size: 10).foregroundColor(palette.textDim)
            }
            ForEach(rows) { row in LifecycleRowView(row: row) }
        }
    }
}

/// One history, blocked or GitHub row: the headline, who and when, then the reason, evidence and bypassed conditions.
private struct LifecycleRowView: View {
    @Environment(\.palette) private var palette
    let row: LifecycleRow

    private var color: Color {
        switch row.tone {
        case .normal: return palette.textBright
        case .success: return palette.green
        case .override, .external, .unconfirmed: return palette.orange
        case .blocked, .failure: return palette.red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(row.headline).uiFont(size: 10, weight: .semibold).foregroundColor(color)
            Text("\(IssueLifecycleDisplay.stamp(row.time)) · \(row.actor)").uiFont(size: 9).foregroundColor(palette.textDim)
            ForEach(Array(row.notes.enumerated()), id: \.offset) { _, note in
                Text(note).uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 8)
        .overlay(alignment: .leading) { Rectangle().fill(color.opacity(0.6)).frame(width: 2) }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
