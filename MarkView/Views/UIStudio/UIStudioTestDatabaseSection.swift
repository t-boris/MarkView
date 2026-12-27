import SwiftUI

/// The application's own database (DEC-016): whether the server runs on the test database Studio built or on the project's own,
/// why, the command that builds the tables, and the actions that build or fill it again.
struct UIStudioTestDatabaseSection: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    @State private var command = ""

    var body: some View {
        if let state = session.databaseState {
            StudioSectionTitle("Test database")
            verdict(state)
            FactRows(rows: rows(state))
            if let notes = session.spec.database?.notes, !notes.isEmpty {
                Text(notes).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            migration(state)
            actions(state)
        }
    }

    @ViewBuilder private func verdict(_ state: StudioDatabaseState) -> some View {
        switch state.status {
        case .test:
            Text(state.seeded
                 ? "The server reads and writes a separate test database with test data. The project's own database is not touched."
                 : "The server runs on a separate, empty test database: the application's tables without data. Studio fills it with test data.")
                .uiFont(size: 10).foregroundColor(state.seeded ? palette.textDim : palette.orange).fixedSize(horizontal: false, vertical: true)
        case .real(let reason):
            Text("The server reads the project's own database, so its data is not simulated: " + reason)
                .uiFont(size: 10).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func rows(_ state: StudioDatabaseState) -> [(String, String)] {
        var rows: [(String, String)] = [("Project's database", state.source)]
        if state.usesTestDatabase { rows.append(("Test database", state.testName)) }
        if let users = session.spec.database?.users, !users.isEmpty {
            rows.append(("Test users", users.compactMap { $0["email"]?.stringValue }.joined(separator: ", ")))
        }
        return rows
    }

    private func migration(_ state: StudioDatabaseState) -> some View {
        HStack {
            TextField(state.migrate ?? "The command that builds the tables, e.g. npm run db:migrate", text: $command)
                .textFieldStyle(.roundedBorder).uiFont(size: 10)
                .help("The project's command that builds its tables in an empty database. MarkView runs it with the database variables pointing at the test database. Empty: the command MarkView finds in package.json.")
            Button("Use") {
                session.setDatabaseMigration(command)
                command = ""
            }
            .disabled(session.busy != nil || !session.ownsServer
                      || command.trimmingCharacters(in: .whitespaces) == (session.spec.database?.migrate ?? ""))
        }
        .controlSize(.small)
    }

    @ViewBuilder private func actions(_ state: StudioDatabaseState) -> some View {
        HStack {
            Button("Build Again") { session.rebuildTestDatabase() }
                .help("Drops the test database, builds its tables with the project's command, fills it with the saved test data and restarts the server. What the application wrote into it is lost.")
            if state.usesTestDatabase {
                Button("Prepare Test Data Again") { session.prepareDatabaseSeedAgain() }
                    .help("The assistant reads the application's code and writes the test data again: the test users' accounts and the records the screens show.")
            }
        }
        .controlSize(.small).disabled(session.busy != nil || !session.ownsServer)
    }
}
