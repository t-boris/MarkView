import SwiftUI

/// The development server's own requests to other services (REQ-007): each address simulated or real, secrets with
/// test values or kept real. A change restarts the server MarkView started.
struct UIStudioServerConnections: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession

    var body: some View {
        StudioSectionTitle("Server connections")
        ownershipNote
        if session.serverConnections.isEmpty {
            Text("No service addresses found in the env files or the code.").uiFont(size: 10).foregroundColor(palette.textDim)
        }
        ForEach(session.serverConnections) { connection in connectionRow(connection) }
        secrets
        ForEach(session.serverNotes, id: \.self) { note in
            Text(note).uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var ownershipNote: some View {
        if !session.ownsServer, session.appURL != nil {
            Text("This development server was started outside MarkView: its requests to other services are real and its clock is the "
                 + "real clock. Stop it and open UI Studio again to let MarkView start it with simulated connections and the scenario's clock.")
                .uiFont(size: 10).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("The server's requests to these addresses are answered by the simulation, like the page's. Requests to addresses "
                 + "written in the code itself and other protocols stay real. A PostgreSQL database of this computer is replaced by a "
                 + "test database (see Test database).")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func connectionRow(_ connection: StudioServerConnection) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(connection.variable).uiFont(size: 10, design: .monospaced).foregroundColor(palette.text)
                Text(connection.origin + connection.basePath + "  ·  " + connection.foundIn).uiFont(size: 9).foregroundColor(palette.textDim)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Picker("", selection: Binding(get: { connection.mode }, set: { session.setConnectionMode(connection.variable, $0) })) {
                Text("Simulated").tag(StudioServerConnection.Mode.simulated)
                Text("Real").tag(StudioServerConnection.Mode.real)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.mini)
            .disabled(session.busy != nil || !session.ownsServer)
        }
    }

    @ViewBuilder private var secrets: some View {
        if !session.serverSecrets.isEmpty {
            Text("Secrets get test values; the real ones never reach the server while it is simulated.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            ForEach(session.serverSecrets, id: \.self) { name in secretToggle(name) }
        }
    }

    private func secretToggle(_ name: String) -> some View {
        Toggle(isOn: Binding(get: { (session.spec.keptSecrets ?? []).contains(name) },
                             set: { session.setSecretKeptReal(name, $0) })) {
            Text("Keep \(name) real").uiFont(size: 10, design: .monospaced)
        }
        .toggleStyle(.checkbox).controlSize(.small).disabled(session.busy != nil || !session.ownsServer)
    }
}
