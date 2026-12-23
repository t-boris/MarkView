import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the Architecture screen shows while the dependency rule cannot be checked (Project Audit, REQ-004): the proposal
/// while the project declares no layers, or why its layers file cannot be used.
struct AuditLayersView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    @State private var proposalHidden = false

    var body: some View {
        if let problem = run.rulesProblem {
            box {
                Text("The layers file cannot be used").uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
                Text(problem).uiFont(size: 12).foregroundColor(palette.orange)
                Text("Nothing is checked until the file is valid. Correct it and check again.").uiFont(size: 12).foregroundColor(palette.text)
                Button("Edit layers…") { host.editRules() }.controlSize(.small)
            }
        } else if let proposal = run.proposal {
            if proposalHidden {
                Text("The dependency rule is not checked: no layers are declared for this project.").uiFont(size: 12).foregroundColor(palette.text)
                Button("Show the proposal") { proposalHidden = false }.controlSize(.small).padding(.top, 6)
            } else {
                proposed(proposal)
            }
        }
    }

    // MARK: Proposal

    private func proposed(_ proposal: AuditRules) -> some View {
        box {
            Text("No layers are declared for this project").uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
            Text("The dependency rule needs to know which folders are inner and which are outer. This is a proposal from the folder "
                 + "structure and the imports; nothing is checked until you accept or edit it. Inner layers come first: a layer must "
                 + "not depend on a layer below it, and a pure layer must not use UI, storage, network or process frameworks. "
                 + "A file belongs to the layer of the longest path that matches it.")
                .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            Text(proposal.text()).uiFont(size: 11, design: .monospaced).foregroundColor(palette.text).textSelection(.enabled)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgInput).cornerRadius(4)
            let unassigned = run.proposalUnassigned ?? 0
            Text("Saved as \(AuditRules.fileName) in the project folder. \(unassigned.formatted()) \(unassigned == 1 ? "file matches" : "files match") no layer.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
            HStack(spacing: 8) {
                Button("Accept and check") { host.acceptProposal() }.controlSize(.small).keyboardShortcut(.defaultAction)
                Button("Edit the file…") { host.editRules() }.controlSize(.small)
                Button("Not now") { proposalHidden = true }.controlSize(.small)
            }
            .disabled(host.isBusy)
        }
    }

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(14).frame(maxWidth: 860, alignment: .leading)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
    }
}
