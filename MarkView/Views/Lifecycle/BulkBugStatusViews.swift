import SwiftUI

/// Selection bar in `Issues → Bugs` for bulk status changes (#596), separate from the Fix with AI basket.
struct BulkBugSelectionBar: View {
    @Environment(\.palette) private var palette
    let selectedCount: Int
    let visibleCount: Int
    let allSelected: Bool
    let isApplying: Bool
    let pickerOpen: Bool
    let onSelectAll: () -> Void
    let onClear: () -> Void
    let onTogglePicker: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("\(selectedCount) selected")
                    .uiFont(size: 10, weight: .semibold)
                    .foregroundColor(selectedCount > 0 ? palette.textBright : palette.textDim)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("Select All", action: onSelectAll)
                    .buttonStyle(.plain)
                    .uiFont(size: 10, weight: .medium)
                    .foregroundColor(canSelectAll ? palette.blue : palette.textDim)
                    .disabled(!canSelectAll)
                    .help("Select all bugs in the current filtered results")
                Button("Clear", action: onClear)
                    .buttonStyle(.plain)
                    .uiFont(size: 10, weight: .medium)
                    .foregroundColor(canAct ? palette.text : palette.textDim)
                    .disabled(!canAct)
                    .help("Clear the bug status selection")
            }
            HStack(spacing: 6) {
                SmallButton(title: "Change Status", icon: pickerOpen ? "chevron.up" : "chevron.down", prominent: canAct) {
                    onTogglePicker()
                }
                .disabled(!canAct)
                .opacity(canAct ? 1 : 0.5)
                .help(canAct ? "Apply one workflow status to the selected bugs" : "Select one or more bugs to change their status")
                if isApplying {
                    ProgressView().scaleEffect(0.5).frame(width: 14, height: 14)
                    Text("Applying…").uiFont(size: 10).foregroundColor(palette.textDim)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.border, lineWidth: 1))
        .padding(.horizontal, 8).padding(.bottom, 4)
    }

    private var canSelectAll: Bool { !isApplying && visibleCount > 0 && !allSelected }
    private var canAct: Bool { !isApplying && selectedCount > 0 }
}

/// Inline target status picker and shared-reason form for bulk bug status changes (DEC-001).
struct BulkBugStatusPicker: View {
    @Environment(\.palette) private var palette
    let statuses: [WorkflowStatus]
    @Binding var targetStatus: String
    @Binding var sharedReason: String
    let selectedCount: Int
    let isApplying: Bool
    let onCancel: () -> Void
    let onApply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Target status").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
                Picker("", selection: $targetStatus) {
                    Text("Choose a status…").tag("")
                    ForEach(statuses) { status in
                        Text(status.title).tag(status.id)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .disabled(isApplying)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Shared reason").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
                TextField("Enter one reason for the batch", text: $sharedReason)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .uiFont(size: 10)
                    .disabled(isApplying)
                    .onSubmit { if canApply { onApply() } }
                Text("Transitions that require a reason use this text and record it in the report's history. Reports that require a reason are skipped if it is missing or invalid.")
                    .uiFont(size: 9)
                    .foregroundColor(palette.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 6) {
                Spacer()
                SmallButton(title: "Cancel", action: onCancel)
                    .disabled(isApplying)
                SmallButton(title: isApplying ? "Applying…" : "Apply", prominent: true, action: onApply)
                    .disabled(!canApply)
                    .opacity(canApply ? 1 : 0.5)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.border, lineWidth: 1))
        .padding(.horizontal, 8).padding(.bottom, 6)
        .onExitCommand { if !isApplying { onCancel() } }
    }

    private var canApply: Bool { !isApplying && selectedCount > 0 && !targetStatus.isEmpty }
}

/// Summary sheet presented after a bulk bug status change completes (DEC-001, DEC-002).
struct BulkBugStatusSummarySheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let summary: BulkBugStatusSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            totalsRow
            if !summary.pendingHistory.isEmpty || !summary.failed.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !summary.pendingHistory.isEmpty { pendingHistorySection }
                        if !summary.failed.isEmpty { failedSection }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(16)
        .frame(minWidth: 460, idealWidth: 500, minHeight: 260, idealHeight: 400)
        .background(palette.bg)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Status Change Results")
                .uiFont(size: 14, weight: .semibold)
                .foregroundColor(palette.textBright)
            HStack(spacing: 4) {
                Text("Target status:").uiFont(size: 11).foregroundColor(palette.textDim)
                Text(summary.targetTitle).uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright)
                Text("· \(summary.totalCount) selected").uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
    }

    private var totalsRow: some View {
        HStack(spacing: 8) {
            totalCard(count: summary.changedCount, label: "Changed", color: palette.green)
            totalCard(count: summary.alreadyAtTargetCount, label: "Already at target", color: palette.textDim)
            totalCard(count: summary.failedCount, label: "Could not update", color: summary.failedCount > 0 ? palette.red : palette.textDim)
        }
    }

    private func totalCard(count: Int, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(count)")
                .uiFont(size: 18, weight: .bold, design: .monospaced)
                .foregroundColor(count > 0 ? color : palette.textDim)
            Text(label)
                .uiFont(size: 10)
                .foregroundColor(palette.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
    }

    private var pendingHistorySection: some View {
        let count = summary.pendingHistory.count
        let title = count == 1 ? "1 report has pending history" : "\(count) reports have pending history"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .uiFont(size: 11)
                    .foregroundColor(palette.orange)
                Text(title)
                    .uiFont(size: 11, weight: .semibold)
                    .foregroundColor(palette.orange)
            }
            Text("These statuses were saved and are included in Changed. Their history entries are pending and will be recovered automatically.")
                .uiFont(size: 10)
                .foregroundColor(palette.textDim)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(summary.pendingHistory) { item in
                reportCard(key: item.key, title: item.title, reportPath: item.reportPath, badge: nil, badgeColor: palette.orange, detail: item.detail)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.orange.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.orange.opacity(0.3), lineWidth: 1))
    }

    private var failedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Reports that could not be updated")
                .uiFont(size: 11, weight: .semibold)
                .foregroundColor(palette.textBright)
            ForEach(summary.failed) { item in
                reportCard(
                    key: item.key,
                    title: item.title,
                    reportPath: item.reportPath,
                    badge: item.kind.label,
                    badgeColor: item.kind == .stale ? palette.orange : palette.red,
                    detail: item.reason
                )
            }
        }
    }

    private func reportCard(key: String, title: String, reportPath: String, badge: String?, badgeColor: Color, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(key).uiFont(size: 10, weight: .semibold, design: .monospaced).foregroundColor(palette.textDim)
                Text(title).uiFont(size: 11, weight: .medium).foregroundColor(palette.textBright).lineLimit(1)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .uiFont(size: 9, weight: .semibold)
                        .foregroundColor(badgeColor)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(badgeColor.opacity(0.15)))
                }
            }
            if !detail.isEmpty {
                Text(detail)
                    .uiFont(size: 10)
                    .foregroundColor(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(reportPath)
                .uiFont(size: 9, design: .monospaced)
                .foregroundColor(palette.textDim)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.border, lineWidth: 1))
        .textSelection(.enabled)
    }

    private var footer: some View {
        HStack {
            if !summary.failed.isEmpty {
                Text("Workflow exceptions can be made in the individual bug report.")
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
            }
            Spacer()
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
    }
}
