import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The build, test and deployment commands of the project, above the selected environment.
struct BuildDeploymentOperationBar: View {
    @Environment(\.windowCommands) private var window
    @Environment(\.palette) private var palette
    @ObservedObject var operations: ProjectOperationsStore
    let scan: () -> Void
    @State private var showAllOperations = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            notices
            primaryRow
            if showAllOperations {
                allOperationsList
            }
            if let report = operations.discoveryReport {
                discoveryReportView(report)
            }
        }
        .buttonStyle(.bordered).controlSize(.small).padding(10)
    }

    private var header: some View {
        HStack {
            Text("BUILD & DEPLOYMENT COMMANDS").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            Spacer()
            if let phase = operations.discoveryPhase {
                Text("Scanning · " + phase).uiFont(size: 10).foregroundColor(palette.textDim)
                ProgressView().controlSize(.small)
                Button("Cancel") { operations.cancelDiscovery() }
            } else {
                Button("Scan commands") { scan() }.disabled(operations.readOnly)
            }
            Button("Add") { operations.edit(id: nil, presenter: window) }.disabled(operations.readOnly)
        }
    }

    @ViewBuilder private var notices: some View {
        if let error = operations.fileError ?? operations.message {
            Text(error).uiFont(size: 10).foregroundColor(palette.orange).textSelection(.enabled)
        }
        if operations.sourcesChanged {
            Text("Project sources changed. Scan again to update commands.").uiFont(size: 10).foregroundColor(palette.orange)
        }
        if operations.primaryOperations.isEmpty && operations.discoveryPhase == nil {
            Text("Scan the project to find build, test, run, clean and deployment commands.")
                .uiFont(size: 10).foregroundColor(palette.textDim)
        }
    }

    private var primaryRow: some View {
        let primary = operations.primaryOperations
        return ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(primary) { operation in operationButton(operation, store: operations) }
                if operations.operations.count > primary.count {
                    showAllButton
                }
            }
        }
    }

    private var showAllButton: some View {
        Button(showAllOperations ? "Hide all" : "All \(operations.operations.count) commands") {
            showAllOperations.toggle()
        }
    }

    private var allOperationsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(ProjectOperation.primaryKindOrder, id: \.self) { kind in
                    kindSection(kind)
                }
            }
        }.frame(maxHeight: 220)
    }

    @ViewBuilder private func kindSection(_ kind: String) -> some View {
        let items = operations.operations.filter { $0.kind == kind }
            .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
        if !items.isEmpty {
            Text(kind.capitalized).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            ForEach(items) { operation in operationRow(operation) }
        }
    }

    private func operationRow(_ operation: ProjectOperation) -> some View {
        HStack {
            operationButton(operation, store: operations)
            Text(operation.command).uiFont(size: 10).foregroundColor(palette.textDim).textSelection(.enabled)
            Spacer()
            Button("Edit") { operations.edit(id: operation.id, presenter: window) }.disabled(operations.readOnly)
        }
    }

    @ViewBuilder private func discoveryReportView(_ report: ProjectOperationDiscoveryReport) -> some View {
        Text(report.message).uiFont(size: 10).foregroundColor(palette.textDim)
        ForEach(Array(report.proposals.enumerated()), id: \.offset) { index, proposal in
            HStack {
                Text("Proposal: \(proposal.label) · \(proposal.command)").uiFont(size: 10).textSelection(.enabled)
                Button("Accept") { operations.acceptProposal(index: index) }
                Button("Dismiss") { operations.rejectProposal(index: index) }
            }
        }
        ForEach(Array(report.notDetermined.enumerated()), id: \.offset) { index, item in
            HStack {
                Text("\(item.label): \(item.reason)").uiFont(size: 10).foregroundColor(palette.orange)
                Button("Add manually") { operations.addUnknown(index: index, presenter: window) }
            }
        }
    }

    private func operationButton(_ operation: ProjectOperation, store: ProjectOperationsStore) -> some View {
        let running = store.runs[operation.id]?.isActive == true
        return Button {
            if running { store.openPanel(id: operation.id, presenter: window) } else { store.run(id: operation.id, presenter: window) }
        } label: {
            Text(operation.label + (operation.environment.map { " · " + $0 } ?? "")
                + (store.state(id: operation.id).map { " · " + $0.capitalized } ?? ""))
        }
        .disabled(store.unavailability(for: operation) != nil && !running)
        .help(store.unavailability(for: operation) ?? "\(operation.command) · \(operation.cwd)")
    }
}
