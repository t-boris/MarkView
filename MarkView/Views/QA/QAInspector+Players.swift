import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The applications and players of a scenario, and the logins the players sign in with.
extension QAInspector {
    var appsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer()
                Button { addApp() } label: { Label("Add application", systemImage: "plus") }.buttonStyle(.borderless).uiFont(size: 11)
                    .disabled(scenario.apps.count >= QAGeneration.maxApps)
            }
            ForEach(scenario.apps) { app in appCard(app) }
        }
    }

    private func appCard(_ app: QAApp) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            appNameRow(app)
            appProfileRow(app)
            DisclosureGroup("Review requirements") {
                TextEditor(text: requirementsBinding(app))
                    .uiFont(size: 10.5).frame(height: 100)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
            }
            .uiFont(size: 10.5)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput.opacity(0.35)))
    }

    private func appNameRow(_ app: QAApp) -> some View {
        HStack {
            TextField("Name", text: appNameBinding(app))
                .textFieldStyle(.roundedBorder)
            if scenario.apps.count > 1 {
                Button { removeApp(app.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    .help("Remove this application")
            }
        }
    }

    private func appProfileRow(_ app: QAApp) -> some View {
        HStack {
            Text("Review as").uiFont(size: 10.5).foregroundColor(palette.textDim)
            Spacer()
            Picker("", selection: profileBinding(app)) {
                ForEach(QAReviewProfile.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().frame(width: 150)
            .help("What this application is reviewed against")
        }
    }

    private func appNameBinding(_ app: QAApp) -> Binding<String> {
        Binding(get: { app.name }, set: { value in editApp(app.id) { $0.name = value } })
    }

    private func profileBinding(_ app: QAApp) -> Binding<QAReviewProfile> {
        Binding(get: { app.profile }, set: { value in editApp(app.id) { $0.profile = value } })
    }

    /// Shows the profile's preset while the person has written nothing of their own, and stores the preset as nothing.
    private func requirementsBinding(_ app: QAApp) -> Binding<String> {
        Binding(get: { app.requirements.isEmpty ? app.profile.presetRequirements : app.requirements },
                set: { value in editApp(app.id) { $0.requirements = value == app.profile.presetRequirements ? "" : value } })
    }

    private func editApp(_ id: String, _ change: (inout QAApp) -> Void) {
        model.edit { s in
            guard let i = s.apps.firstIndex(where: { $0.id == id }) else { return }
            change(&s.apps[i])
        }
    }

    var actorsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer()
                Button { addActor() } label: { Label("Add player", systemImage: "plus") }.buttonStyle(.borderless).uiFont(size: 11)
                    .disabled(scenario.actors.count >= QAGeneration.maxActors)
            }
            ForEach(scenario.actors) { actor in actorCard(actor) }
            Text("A login is chosen from the passwords the browser saved, or added here: it is saved in the macOS Keychain, the same place. Passwords are never copied into the scenario.")
                .uiFont(size: 10).foregroundColor(palette.textDim)
        }
        .onAppear { model.loadSavedLogins() }
    }

    private func actorCard(_ actor: QAActor) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            actorNameRow(actor)
            if scenario.apps.count > 1 { actorApplicationRow(actor) }
            actorLoginRow(actor)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput.opacity(0.35)))
    }

    private func actorNameRow(_ actor: QAActor) -> some View {
        HStack {
            TextField("Name", text: actorNameBinding(actor))
                .textFieldStyle(.roundedBorder)
            Button { removeActor(actor.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                .disabled(scenario.nodes.contains { $0.actor == actor.id })
                .help(scenario.nodes.contains { $0.actor == actor.id } ? "This player has steps" : "Remove this player")
        }
    }

    private func actorApplicationRow(_ actor: QAActor) -> some View {
        HStack {
            Text("Application").uiFont(size: 10.5).foregroundColor(palette.textDim)
            Picker("", selection: actorAppBinding(actor)) {
                Text("—").tag("")
                ForEach(scenario.apps) { Text($0.name).tag($0.id) }
            }
            .labelsHidden().frame(maxWidth: .infinity)
            .help("The application this player uses")
        }
    }

    private func actorLoginRow(_ actor: QAActor) -> some View {
        HStack(spacing: 8) {
            loginMenu(actor)
                .popover(isPresented: loginFormShown(for: actor), arrowEdge: .bottom) { loginForm(for: actor) }
            Toggle("Test account", isOn: testAccountBinding(actor))
                .toggleStyle(.checkbox).uiFont(size: 10.5)
                .fixedSize(horizontal: true, vertical: false)
                .help("Create an account that exists only for this test, instead of signing in with a saved login")
                .disabled(actor.login != nil)
        }
    }

    private func loginFormShown(for actor: QAActor) -> Binding<Bool> {
        Binding(get: { loginDraft?.actor == actor.id }, set: { if !$0 { loginDraft = nil } })
    }

    @ViewBuilder private func loginForm(for actor: QAActor) -> some View {
        if let draft = loginDraft {
            QALoginForm(draft: draft, onCancel: { loginDraft = nil }) { host, username, password in
                await addLogin(to: actor.id, host: host, username: username, password: password)
            }
        }
    }

    /// Saves a typed login in the Keychain and gives it to the player; false when the Keychain refused it.
    private func addLogin(to actor: String, host: String, username: String, password: String) async -> Bool {
        let saved = await model.saveLogin(host: host, username: username, password: password)
        if saved {
            setLogin(actor, QALoginReference(host: host, username: username))
            loginDraft = nil
        }
        return saved
    }

    private func actorNameBinding(_ actor: QAActor) -> Binding<String> {
        Binding(get: { actor.name }, set: { value in editActor(actor.id) { $0.name = value } })
    }

    private func actorAppBinding(_ actor: QAActor) -> Binding<String> {
        Binding(get: { actor.app ?? "" }, set: { value in editActor(actor.id) { $0.app = value.isEmpty ? nil : value } })
    }

    private func testAccountBinding(_ actor: QAActor) -> Binding<Bool> {
        Binding(get: { actor.createTestAccount }, set: { value in editActor(actor.id) { $0.createTestAccount = value } })
    }

    private func editActor(_ id: String, _ change: (inout QAActor) -> Void) {
        model.edit { s in
            guard let i = s.actors.firstIndex(where: { $0.id == id }) else { return }
            change(&s.actors[i])
        }
    }

    /// The hosts the player's application runs on, from the addresses of the environments.
    private func hosts(of actor: QAActor) -> [String] {
        let appID = actor.app ?? scenario.apps.first?.id
        var seen: [String] = []
        for target in scenario.targets {
            let urls = appID.flatMap { target.locations[$0]?.url }.map { [$0] } ?? target.locations.values.compactMap(\.url)
            for url in urls {
                if let host = PasswordRules.host(fromInput: url), !seen.contains(host) { seen.append(host) }
            }
        }
        return seen
    }

    private func loginMenu(_ actor: QAActor) -> some View {
        let current = actor.login
        let own = hosts(of: actor)
        // The logins of this player's own hosts first, then the rest of what the browser saved.
        let mine = model.savedLogins.filter { own.contains($0.host) }
        let others = model.savedLogins.filter { !own.contains($0.host) }
        func item(_ login: SavedLogin) -> some View {
            Button("\(login.username.isEmpty ? "(no user name)" : login.username) — \(login.host)") { setLogin(actor.id, QALoginReference(host: login.host, username: login.username)) }
        }
        return Menu {
            Button("No login") { setLogin(actor.id, nil) }
            Button("Add login…") { loginDraft = QALoginDraft(actor: actor.id, host: own.first ?? "") }
            Divider()
            if model.savedLogins.isEmpty {
                Text("No saved logins yet")
            }
            ForEach(mine) { item($0) }
            if !mine.isEmpty && !others.isEmpty { Divider() }
            ForEach(others) { item($0) }
        } label: {
            Label(current.map { "\($0.username) — \($0.host)" } ?? "No login", systemImage: "key")
                .uiFont(size: 10.5).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(current.map { "\($0.username) — \($0.host)" } ?? "The saved login this player signs in with")
    }

    private func setLogin(_ id: String, _ login: QALoginReference?) {
        model.edit { s in
            guard let i = s.actors.firstIndex(where: { $0.id == id }) else { return }
            s.actors[i].login = login
            if login != nil { s.actors[i].createTestAccount = false }
            s.updated = Date()
        }
    }

    private func addApp() {
        model.edit { s in
            var number = s.apps.count + 1
            while s.apps.contains(where: { $0.id == "app\(number)" }) { number += 1 }
            s.apps.append(QAApp(id: "app\(number)", name: "Application \(number)"))
            s.updated = Date()
        }
    }

    private func removeApp(_ id: String) {
        model.edit { s in
            s.apps.removeAll { $0.id == id }
            for index in s.actors.indices where s.actors[index].app == id { s.actors[index].app = nil }
            for index in s.nodes.indices where s.nodes[index].app == id { s.nodes[index].app = nil }
            for index in s.targets.indices { s.targets[index].locations[id] = nil }
            s.updated = Date()
        }
    }

    private func addActor() {
        model.edit { s in
            var number = s.actors.count + 1
            while s.actors.contains(where: { $0.id == "player\(number)" }) { number += 1 }
            s.actors.append(QAActor(id: "player\(number)", name: "Player \(number)", app: s.apps.count == 1 ? s.apps[0].id : nil))
            s.updated = Date()
        }
    }

    private func removeActor(_ id: String) {
        model.edit { s in
            s.actors.removeAll { $0.id == id }
            s.updated = Date()
        }
    }
}
