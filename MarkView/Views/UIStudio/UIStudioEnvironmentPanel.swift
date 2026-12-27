import SwiftUI

// MARK: - Environment

struct UIStudioEnvironmentPanel: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    @ObservedObject var queue: StudioPreparationQueue
    @State private var allowed = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                serverFacts
                errorSettings
                applicationConnections

                UIStudioServerConnections(session: session)

                UIStudioTestDatabaseSection(session: session)

                UIStudioMapSection(session: session, mapper: session.mapping)

                StudioSectionTitle("Model connections")
                Text(StudioModelPolicy.description).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)

                UIStudioEnvironmentActivity(session: session, queue: queue)
            }
            .padding(10)
        }
    }

    @ViewBuilder private var serverFacts: some View {
        Text("Project processes run with your permissions.").uiFont(size: 11, weight: .semibold).foregroundColor(palette.orange)
        FactRows(rows: serverRows)
        ForEach(session.disclosures, id: \.self) { note in
            Label(note, systemImage: "info.circle").uiFont(size: 10).foregroundColor(palette.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !session.removedEnvironment.isEmpty {
            Text("Not passed to the server: " + session.removedEnvironment.sorted().joined(separator: ", "))
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var errorSettings: some View {
        StudioSectionTitle("Errors")
        Toggle("Repair errors automatically", isOn: Binding(get: { session.spec.repairsAutomatically },
                                                          set: { session.setAutoRepair($0) }))
            .toggleStyle(.switch).controlSize(.small).uiFont(size: 10)
            .help("When the application opens and when the page reports an error: corrects the simulated records that caused it, prepares missing rules, signs the test user in. Never more than three repairs per open.")
        Text("Studio repairs what simulated data, a missing rule or a sign-in page causes, shows what it did and keeps Undo. Code errors and blocked services are only reported.")
            .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)

        Toggle("Prepare the main screens ahead", isOn: Binding(get: { session.spec.preparesScreens }, set: { session.setPrepareScreens($0) }))
            .toggleStyle(.switch).controlSize(.small).uiFont(size: 10)
            .help("After the application opens, the assistant lists its screens and prepares a scenario for each main one in the background (about 30 seconds and $0.30 each, up to 8). Without it a screen is prepared when you open it.")
    }

    @ViewBuilder private var applicationConnections: some View {
        StudioSectionTitle("Application connections")
        Text("Allowed: the development server, data: and blob: resources, and these addresses. Everything else is blocked.")
            .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        ForEach(session.spec.allowedRequests, id: \.self) { pattern in allowedRow(pattern) }
        HStack {
            TextField("https://fonts.googleapis.com/*", text: $allowed).textFieldStyle(.roundedBorder).uiFont(size: 10)
            Button("Allow") {
                session.allow(allowed)
                allowed = ""
            }
            .disabled(allowed.trimmingCharacters(in: .whitespaces).isEmpty || session.busy != nil)
        }
        .controlSize(.small)
    }

    private func allowedRow(_ pattern: String) -> some View {
        HStack {
            Text(pattern).uiFont(size: 10, design: .monospaced).foregroundColor(palette.text)
            Spacer()
            Button { session.disallow(pattern) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain)
                .foregroundColor(palette.textDim).disabled(session.busy != nil)
        }
    }

    private var serverRows: [(String, String)] {
        var rows: [(String, String)] = [("State", session.state.title), ("Detail", session.stateDetail)]
        if let target = session.target {
            rows.append(("Application", target.label))
            rows.append(("Command", target.command))
            if target.isElectron {
                rows.append(("Electron preload bridge", StudioIPC.summary(session.spec, globals: session.electronGlobals)))
            }
        }
        if let url = session.appURL { rows.append(("Address", url.absoluteString)) }
        rows.append(("Server", session.appURL == nil ? "—" : session.ownsServer
                     ? "Started by this session; stopped when it closes" : "Already running; left running when the session closes"))
        return rows
    }
}
