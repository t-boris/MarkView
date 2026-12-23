import SwiftUI

// MARK: - History

struct UIStudioHistoryPanel: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    let openFile: (URL) -> Void
    var showEvidence: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if session.history.isEmpty {
                    Text("Answers, new scenarios and code changes appear here with their verification. Each change can be undone on its "
                         + "own: a code change is removed from the sources, a new scenario gives way to the one it was made from.")
                        .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(session.history.reversed()) { operation in
                    UIStudioOperationRow(session: session, operation: operation, compact: false, openFile: openFile, showEvidence: showEvidence)
                    Divider().background(palette.border)
                }
            }
            .padding(10)
        }
    }
}
