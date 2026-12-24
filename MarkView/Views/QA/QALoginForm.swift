import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Adding a login

/// A sign-in being typed for a player. The password is held in memory only until it is saved or the form is closed.
struct QALoginDraft: Identifiable, Equatable {
    let id = UUID()
    var actor: String
    var host: String
    var username = ""
    var password = ""
}

/// Host, user name and password of a login. It saves into the browser's Keychain store through `save`; a scenario keeps only host and user name.
struct QALoginForm: View {
    @Environment(\.palette) private var palette
    @State var draft: QALoginDraft
    let onCancel: () -> Void
    /// Returns false when the Keychain refused the login.
    let save: (String, String, String) async -> Bool
    @State private var saving = false
    @State private var failed = false
    /// Asks for the save; the `.task` that follows it ends with the form, and a newer request replaces an older one.
    @State private var submission: UUID?

    private var host: String? { PasswordRules.host(fromInput: draft.host) }
    private var valid: Bool { host != nil && !draft.username.isEmpty && !draft.password.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add a login").uiFont(size: 12, weight: .semibold)
            TextField("Site, e.g. dev.example.com", text: $draft.host).textFieldStyle(.roundedBorder)
            TextField("User name", text: $draft.username).textFieldStyle(.roundedBorder).textContentType(.username)
            SecureField("Password", text: $draft.password).textFieldStyle(.roundedBorder).textContentType(.password)
            if !draft.host.isEmpty, host == nil {
                Text("That is not a site address.").uiFont(size: 10).foregroundColor(palette.red)
            }
            if failed {
                Text("The Keychain did not accept this login.").uiFont(size: 10).foregroundColor(palette.red)
            }
            Text("Saved in the macOS Keychain with the browser's passwords. The scenario keeps only the site and the user name.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Save") { submission = UUID() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!valid || saving)
            }
        }
        .padding(12)
        .frame(width: 300)
        .task(id: submission) { await submit() }
    }

    private func submit() async {
        guard submission != nil, let host, valid else { return }
        saving = true; failed = false
        let saved = await save(host, draft.username, draft.password)
        guard !Task.isCancelled else { return }
        saving = false
        failed = !saved
    }
}
