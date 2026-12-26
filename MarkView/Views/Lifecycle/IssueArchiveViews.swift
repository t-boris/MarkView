import SwiftUI

/// Current / Archive switcher at the top of the Issues sidebar (#597).
struct IssueViewModeSwitcher: View {
    @Environment(\.palette) private var palette
    @Binding var viewMode: IssueListViewMode
    let archivedCount: Int

    var body: some View {
        HStack(spacing: 4) {
            modeButton(.current, title: "Current", symbol: nil, count: nil)
            modeButton(.archive, title: "Archive", symbol: "archivebox", count: archivedCount > 0 ? archivedCount : nil)
        }
        .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 4)
    }

    private func modeButton(_ mode: IssueListViewMode, title: String, symbol: String?, count: Int?) -> some View {
        let selected = viewMode == mode
        return Button(action: { viewMode = mode }) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol).uiFont(size: 9)
                }
                Text(title).uiFont(size: 11, weight: selected ? .semibold : .regular)
                if let count {
                    Text("\(count)")
                        .uiFont(size: 9, design: .monospaced)
                        .foregroundColor(selected ? palette.textBright : palette.textDim)
                }
            }
            .foregroundColor(selected ? palette.textBright : palette.text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(selected ? palette.bgActive : Color.clear)
            .cornerRadius(5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show \(title) issues")
    }
}

/// Bulk archive selection bar pinned at the bottom of Current (#597, DEC-001).
struct BulkArchiveSelectionBar: View {
    @Environment(\.palette) private var palette
    let selectedCount: Int
    let eligibleCount: Int
    let allSelected: Bool
    let onSelectAll: () -> Void
    let onSelectNone: () -> Void
    let onArchiveSelected: () -> Void
    let onExit: () -> Void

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
                    .help("Select all closed issues matching the current search and filters")
                Button("Select None", action: onSelectNone)
                    .buttonStyle(.plain)
                    .uiFont(size: 10, weight: .medium)
                    .foregroundColor(canAct ? palette.text : palette.textDim)
                    .disabled(!canAct)
                    .help("Clear the bulk archive selection")
                Button(action: onExit) {
                    Image(systemName: "xmark").uiFont(size: 9, weight: .semibold)
                        .foregroundColor(palette.textDim)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Exit selection mode")
                .help("Exit bulk archive selection")
            }
            HStack(spacing: 6) {
                SmallButton(title: "Archive Selected", icon: "archivebox", prominent: canAct, action: onArchiveSelected)
                    .disabled(!canAct)
                    .opacity(canAct ? 1 : 0.5)
                    .help(canAct ? "Move the selected closed issues to Archive" : "Select one or more closed issues to archive")
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(palette.bgInput.opacity(0.65))
        .overlay(alignment: .top) { Divider().background(palette.border) }
    }

    private var canSelectAll: Bool { eligibleCount > 0 && !allSelected }
    private var canAct: Bool { selectedCount > 0 }
}

/// Shown when the project's Archive has no archived records yet.
struct IssueArchiveEmptyView: View {
    @Environment(\.palette) private var palette
    let onShowCurrent: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "archivebox")
                .uiFont(size: 18)
                .foregroundColor(palette.textDim)
            Text("No archived issues")
                .uiFont(size: 11, weight: .semibold)
                .foregroundColor(palette.text)
            Text("Archive closed issues from Current.")
                .uiFont(size: 10)
                .foregroundColor(palette.textDim)
                .multilineTextAlignment(.center)
            Button("Show Current", action: onShowCurrent)
                .uiFont(size: 11)
                .padding(.top, 2)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.top, 20)
    }
}

/// Shown when an Archive search matches no archived records (DEC-002).
struct IssueArchiveNoMatchesView: View {
    @Environment(\.palette) private var palette
    let onClearSearchAndResetCurrentFilters: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Text("No matching items")
                .uiFont(size: 11)
                .foregroundColor(palette.textDim)
            Button("Clear Search and Reset Current Filters", action: onClearSearchAndResetCurrentFilters)
                .uiFont(size: 11)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.top, 16)
    }
}
