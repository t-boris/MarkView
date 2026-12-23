import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Asks the person before a command that is not read-only runs.
struct ApprovalSheet: View {
    @Environment(\.palette) private var palette
    @ObservedObject var store: DeploymentStore
    let request: DeploymentApproval

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill").foregroundColor(palette.orange).font(.system(size: 18))
                Text("\(request.origin) \(request.origin == "You" ? "want" : "wants") to run a command").uiFont(size: 14, weight: .semibold)
            }
            Text("On \(request.environment.name) (\(request.environment.kind == .ssh ? request.environment.destination : request.environment.kind == .local ? "this Mac" : request.environment.provider))")
                .uiFont(size: 11).foregroundColor(palette.textDim)
            Text(request.command).uiFont(size: 12, design: .monospaced).textSelection(.enabled)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgInput).cornerRadius(5)
            if !request.purpose.isEmpty { Text("For: \(request.purpose)").uiFont(size: 11).fixedSize(horizontal: false, vertical: true) }
            Text("Why you are asked: \(request.reason)").uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Don't run") { store.answer(false) }.keyboardShortcut(.cancelAction)
                Button("Run it") { store.answer(true) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18).frame(width: 520)
        .interactiveDismissDisabled()
    }
}
