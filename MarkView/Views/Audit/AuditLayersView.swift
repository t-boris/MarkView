import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the Architecture screen shows above the picture while the dependency rule cannot be checked (Project Audit,
/// REQ-004): that the project declares no layers, or why its layers file cannot be used. Asking the assistant to read the
/// code comes first; the draft made from folder names stands below it and is marked as rough.
struct AuditLayersView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    let define: (AuditHost.LayersMode?) -> Void
    let edit: () -> Void
    @State private var draftHidden = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = run.rulesProblem {
                title("The layers file cannot be used")
                Text(problem).uiFont(size: 12).foregroundColor(palette.orange)
                text("Nothing is checked until the layers are valid. Edit them here, correct the file and read it again, or let the assistant propose them.")
                AuditLayersRequestView(host: host, hasDraft: false, define: define, edit: edit)
                HStack(spacing: 8) {
                    Button("Edit layers…", action: edit)
                    Button("Read layers again") { host.readLayersAgain() }
                }
                .controlSize(.small).disabled(!host.canChangeLayers)
            } else {
                title("No layers are declared for this project")
                text("The dependency rule needs to know which folders are inner and which are outer. No dependency rule is checked until layers are saved.")
                AuditLayersRequestView(host: host, hasDraft: run.proposal != nil, define: define, edit: edit)
                if let proposal = run.proposal { draft(proposal) }
            }
        }
        .padding(14).frame(maxWidth: 860, alignment: .leading)
        .background(palette.bgSidebar)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
        .cornerRadius(6)
    }

    private func title(_ title: String) -> some View {
        Text(title).uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
    }

    private func text(_ text: String) -> some View {
        Text(text).uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: The rough draft

    @ViewBuilder
    private func draft(_ proposal: AuditRules) -> some View {
        Divider().background(palette.border).padding(.top, 4)
        if draftHidden {
            Button("Show the rough draft from folder names") { draftHidden = false }.controlSize(.small)
        } else {
            shownDraft(proposal).opacity(0.88)
        }
    }

    private func shownDraft(_ proposal: AuditRules) -> some View {
        let unassigned = run.proposalUnassigned ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("DRAFT FROM FOLDER NAMES").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
                AuditTag(text: "rough", color: palette.yellow)
            }
            Text("Built from the folder structure and the imports, without reading the code. It is often wrong; accept or edit it "
                 + "only if you do not want to ask the assistant.")
                .uiFont(size: 11.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            listing(proposal)
            Text("Saved as \(AuditRules.fileName) in the project folder. \(unassigned.formatted()) \(unassigned == 1 ? "file matches" : "files match") no layer.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
            HStack(spacing: 8) {
                Button("Accept and check") { host.acceptProposal() }
                Button("Edit layers…", action: edit)
                Button("Not now") { draftHidden = true }
            }
            .controlSize(.small).disabled(!host.canChangeLayers)
        }
    }

    /// The drafted layers, inner first, each with its folders.
    private func listing(_ proposal: AuditRules) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 3) {
            ForEach(proposal.layers, id: \.name) { layer in
                GridRow {
                    Text(layer.pure == true ? "\(layer.name) (pure)" : layer.name)
                    Text(layer.paths.joined(separator: ", ")).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .uiFont(size: 11, design: .monospaced).foregroundColor(palette.text).textSelection(.enabled)
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgInput).cornerRadius(4)
    }
}
