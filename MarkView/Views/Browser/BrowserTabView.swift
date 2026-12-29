import SwiftUI

/// A browser tab in the centre: navigation, address field, "Save as Markdown" into the
/// project, and the Preview Web App states shown until the app's page is up.
struct BrowserTabView: View {
    @Environment(\.palette) var palette
    @EnvironmentObject var fileTree: WorkspaceFileTreeStore
    @Environment(\.windowCommands) var window
    @ObservedObject var session: BrowserSession
    /// The window's browser: the other browser tabs (names agents call them by) and Preview Web App.
    let browser: BrowserHost
    @State private var address = ""
    @State private var editingAddress = false
    @FocusState private var addressFocused: Bool
    @State var saved: URL?
    @State var savedHideTask: Task<Void, Never>?
    @State private var showPasswords = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            loadingLine
            BrowserAgentBar(session: session)
            if let notifications = session.notifications { BrowserNotificationBars(notifications: notifications) }
            signInBars
            activityBars
            pageArea
        }
        .background(palette.bg)
        .onAppear {
            address = session.url?.absoluteString ?? ""
            if session.url == nil && session.preview == nil { addressFocused = true }
        }
        .onChange(of: session.url) { url in
            if !addressFocused { address = url?.absoluteString ?? "" }
        }
        .sheet(item: saveRequest) { request in
            SavePageMarkdownSheet(session: session, mode: request.mode, format: session.saveFormat,
                                  root: fileTree.rootNode?.url) { url in
                didSave(url)
            }
        }
        .sheet(isPresented: $showPasswords) { BrowserPasswordsSheet() }
    }

    /// The load progress, or the line under the toolbar once the page is there.
    @ViewBuilder
    private var loadingLine: some View {
        if session.isLoading {
            GeometryReader { geometry in
                Rectangle().fill(palette.blue)
                    .frame(width: geometry.size.width * max(0.05, session.progress), height: 2)
            }
            .frame(height: 2)
        } else {
            Divider().background(palette.border)
        }
    }

    /// The bars about signing in: waiting popups and saved passwords.
    @ViewBuilder
    private var signInBars: some View {
        if !session.pendingPopups.isEmpty { pendingPopupsBar }
        if let notice = session.unavailablePopupNotice { unavailablePopupBar(notice) }
        if let prompt = session.passwordPrompt { passwordPromptBar(prompt) }
        if let offer = session.fillOffer, session.passwordPrompt == nil { fillOfferBar(offer) }
    }

    /// The bars about downloads, saved documents and element picking.
    @ViewBuilder
    private var activityBars: some View {
        if let download = session.download { downloadBanner(download) }
        if let saved { savedBanner(saved) }
        if session.isPicking { noticeBar("Click an element to send it to the AI — Esc cancels", symbol: "cursorarrow.rays", color: palette.blue) }
        if let notice = session.pickNotice { noticeBar(notice, symbol: "checkmark.circle.fill", color: palette.green, dismiss: true) }
    }

    private var pageArea: some View {
        ZStack {
            BrowserWebViewRepresentable(session: session)
            if let preview = session.preview {
                placeholder { previewContent(preview) }
            } else if let error = session.loadError {
                placeholder { errorContent(error) }
            } else if session.url == nil {
                placeholder { emptyContent }
            }
        }
    }

    private var saveRequest: Binding<SaveRequest?> {
        Binding(get: { session.saveRequest.map(SaveRequest.init) },
                set: { session.saveRequest = $0?.mode; if $0 == nil { session.saveFormat = .markdown } })
    }

    private struct SaveRequest: Identifiable {
        let mode: PageCapture.Mode
        var id: String { mode.rawValue }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 6) {
            navigationButtons
            addressField
            pickButton
            saveMenu
            passwordsMenu
            if let notifications = session.notifications { BrowserNotificationBell(notifications: notifications, url: session.url) }
            agentNameButton
            iconButton("safari", "Open in the default browser", disabled: session.url == nil) {
                if let url = session.url { NSWorkspace.shared.open(url) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(palette.bgSidebar)
    }

    @ViewBuilder
    private var navigationButtons: some View {
        iconButton("chevron.left", "Back", disabled: !session.canGoBack) { session.goBack() }
        iconButton("chevron.right", "Forward", disabled: !session.canGoForward) { session.goForward() }
        if session.isLoading {
            iconButton("xmark", "Stop loading") { session.stopLoading() }
        } else {
            iconButton("arrow.clockwise", "Reload (⌘R)") { session.reload() }
                .keyboardShortcut("r", modifiers: .command)
        }
    }

    private var addressField: some View {
        HStack(spacing: 5) {
            Image(systemName: lockSymbol).uiFont(size: 10).foregroundColor(palette.textDim)
            TextField("Address, localhost:5173, or search", text: $address)
                .textFieldStyle(.plain)
                .uiFont(size: 11, design: .monospaced)
                .focused($addressFocused)
                .onSubmit(go)
                .onExitCommand {
                    address = session.url?.absoluteString ?? ""
                    addressFocused = false
                }
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 5).fill(palette.bg))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(addressFocused ? palette.blue : palette.border, lineWidth: 1))
    }

    private var pickButton: some View {
        Button {
            if session.isPicking { session.cancelPick() } else { session.startPickElement() }
        } label: {
            Image(systemName: "cursorarrow.rays").uiFont(size: 12)
                .foregroundColor(session.isPicking ? palette.blue : palette.text)
        }
        .buttonStyle(.plain)
        .disabled(session.url == nil)
        .help(session.isPicking ? "Cancel picking (Esc)"
              : "Pick an element on the page: its screenshot and HTML go into the AI's input")
    }

    private var saveMenu: some View {
        Menu {
            Button("Save Selection as Markdown…") { session.saveRequest = .selection }
            Button("Save Page as Markdown…") { session.saveRequest = .page }
            Divider()
            Button("Save Page as PDF…") { session.saveFormat = .pdf; session.saveRequest = .page }
        } label: {
            Image(systemName: "square.and.arrow.down").uiFont(size: 12)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(session.url == nil)
        .help("Save the selected text as Markdown, or the whole page as a Markdown document or a PDF")
    }

    private var passwordsMenu: some View {
        Menu {
            if let offer = session.fillOffer {
                fillItems(offer)
            }
            Button("Saved Passwords…") { showPasswords = true }
        } label: {
            Image(systemName: session.fillOffer == nil ? "key" : "key.fill").uiFont(size: 12)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Saved passwords: fill a login form, manage logins, import them from Chrome")
    }

    @ViewBuilder
    private func fillItems(_ offer: PasswordFillOffer) -> some View {
        ForEach(offer.usernames, id: \.self) { name in
            Button("Fill \(name.isEmpty ? "saved login" : name)") { session.startFillPassword(username: name) }
        }
        Divider()
    }

    private var agentNameButton: some View {
        Button { renameTab() } label: {
            Text(session.agentName).uiFont(size: 10, weight: .semibold, design: .monospaced)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(palette.bgActive).cornerRadius(4)
        }
        .buttonStyle(.plain)
        .help("This tab's name for agents (\"use tab \(session.agentName)\") — click to rename, e.g. Jira")
    }

    private var lockSymbol: String {
        guard let url = session.url else { return "globe" }
        if let host = url.host, BrowserAddress.isLocal(host) { return "desktopcomputer" }
        return url.scheme == "https" ? "lock.fill" : "globe"
    }

    private func go() {
        guard let url = BrowserAddress.url(from: address) else { return }
        address = url.absoluteString
        addressFocused = false
        session.load(url)
    }

    /// Rename the tab for agents: a short unique name ("Jira", "Billing").
    private func renameTab() {
        let alert = NSAlert()
        alert.messageText = "Name this tab"
        alert.informativeText = "Tell an agent to use it by this name, e.g. \"in tab Jira, create the ticket\"."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        input.stringValue = session.agentName
        alert.accessoryView = input
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = input.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let taken = browser.sessions.filter { $0 !== session }.map { $0.agentName.lowercased() }
        session.agentName = taken.contains(name.lowercased()) ? name + " 2" : name
    }

    private func iconButton(_ symbol: String, _ help: String, disabled: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).uiFont(size: 12)
                .foregroundColor(disabled ? palette.textDim.opacity(0.5) : palette.text)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Hosts the session's web view, which outlives this view while the tab is open.
private struct BrowserWebViewRepresentable: NSViewRepresentable {
    let session: BrowserSession

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if session.webView.superview !== container { attach(to: container) }
    }

    private func attach(to container: NSView) {
        let webView = session.webView
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}

/// The tab bar's title of a browser tab, following the page title.
struct BrowserTabTitle: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: BrowserSession

    var body: some View {
        HStack(spacing: 4) {
            // The name agents and the user call the tab by.
            Text(session.agentName)
                .uiFont(size: 9, weight: .semibold, design: .monospaced)
                .padding(.horizontal, 3)
                .background(session.agentStopped ? palette.orange.opacity(0.25) : palette.bgActive)
                .cornerRadius(3)
            if session.hasPendingPopup {
                Image(systemName: "lock.shield.fill")
                    .uiFont(size: 9)
                    .foregroundColor(palette.orange)
                    .help("Pending sign-in window in tab \(session.agentName)")
            }
            Text(session.displayTitle)
        }
    }
}

/// While an agent drives the tab (or the user stopped agents): who, and Stop / Allow.
struct BrowserAgentBar: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: BrowserSession

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            if session.agentStopped {
                bar(icon: "hand.raised.fill", text: "Agents are stopped for tab \(session.agentName).", color: palette.orange,
                    button: "Allow") { session.agentStopped = false }
            } else if let last = session.agentLastUsed, context.date.timeIntervalSince(last) < 120 {
                bar(icon: "sparkles", text: "An agent is using this tab (\(session.agentName)).", color: palette.blue,
                    button: "Stop") { session.agentStopped = true }
            }
        }
    }

    private func bar(icon: String, text: String, color: Color, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).uiFont(size: 10).foregroundColor(color)
            Text(text).uiFont(size: 11).foregroundColor(palette.text)
            Spacer()
            Button(button, action: action).controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(color.opacity(0.12))
    }
}
