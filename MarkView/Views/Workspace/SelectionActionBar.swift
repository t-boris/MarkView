import SwiftUI

struct SelectionActionBar: View {
    @Environment(\.palette) private var palette
    @ObservedObject var coordinator: CodeAndXRayCoordinator

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(coordinator.selectionActions.values.sorted { $0.started > $1.started }) { action in
                    card(action)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
        }
        .background(palette.bgSidebar)
    }

    /// One action: what it is and how far it got, and what was left when it did not finish.
    private func card(_ action: CodeAndXRayCoordinator.SelectionActionState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: action.phase == .running ? "sparkle" :
                      action.phase == .completed ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundColor(action.phase == .failed ? palette.red : palette.blue)
                summary(action)
                controls(action)
            }
            if action.phase == .stopped || action.phase == .failed { unfinished(action) }
        }
        .padding(6)
        .background(palette.bgActive)
        .cornerRadius(5)
    }

    private func summary(_ action: CodeAndXRayCoordinator.SelectionActionState) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(action.title).uiFont(size: 10, weight: .semibold)
            Text("\(action.scope) · \(action.assistant) → Editor popup")
                .uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1)
            Text(action.stage).uiFont(size: 9)
                .foregroundColor(action.phase == .failed ? palette.red : palette.textDim)
                .lineLimit(1)
        }
    }

    /// The running time and Stop while it runs, Dismiss afterwards.
    @ViewBuilder private func controls(_ action: CodeAndXRayCoordinator.SelectionActionState) -> some View {
        if action.phase == .running {
            TimelineView(.periodic(from: action.started, by: 1)) { context in
                Text("\(Int(context.date.timeIntervalSince(action.started)))s")
                    .uiFont(size: 9, design: .monospaced)
            }
            Button("Stop") { coordinator.stopSelectionAction(action.id) }
        } else {
            Button { coordinator.dismissSelectionAction(action.id) } label: {
                Image(systemName: "xmark")
            }
            .help("Dismiss action status")
            .accessibilityLabel("Dismiss action status")
        }
    }

    /// The partial output of a stopped or failed action, and how to try again.
    @ViewBuilder private func unfinished(_ action: CodeAndXRayCoordinator.SelectionActionState) -> some View {
        if !action.partial.isEmpty {
            Text(action.partial.prefix(240))
                .uiFont(size: 9)
                .lineLimit(2)
                .textSelection(.enabled)
            Text("Incomplete output").uiFont(size: 9).foregroundColor(palette.orange)
        }
        Text("Run the selection action again to retry.")
            .uiFont(size: 9).foregroundColor(palette.textDim)
    }
}
