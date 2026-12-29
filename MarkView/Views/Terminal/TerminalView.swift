import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Hosts a session's web view. The view belongs to the session, so it keeps its
/// screen when SwiftUI rebuilds this host (tab or panel switches).
struct TerminalHostView: NSViewRepresentable {
    @ObservedObject var session: TerminalSession
    @EnvironmentObject private var theme: WindowTheme
    @Environment(\.appFontScale) private var fontScale

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        applyTheme()
        attach(to: container)
        session.setFontScale(fontScale)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if session.webView.superview !== container { attach(to: container) }
        applyTheme()
        session.setFontScale(fontScale)
        DispatchQueue.main.async { session.refit() }
    }

    private func applyTheme() {
        session.applyTheme(arguments: theme.webArguments, firstPaint: theme.firstPaintScript)
    }

    private func attach(to container: NSView) {
        let view = session.webView
        view.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        DispatchQueue.main.async {
            applyTheme()
            session.refit()
        }
    }
}

/// Microphone for a terminal: dictated text is typed at the prompt, not sent —
/// check it and press Enter yourself.
struct TerminalDictationButton: View {
    @Environment(\.palette) private var palette
    let session: TerminalSession?

    var body: some View {
        if let session {
            SessionDictationButton(session: session, whisper: session.dictation)
        } else {
            Image(systemName: "mic").uiFont(size: 12).foregroundColor(palette.textDim.opacity(0.5))
        }
    }
}

/// The microphone of one session: the recording lives in the session, so switching tabs or
/// panels keeps it going; the text is typed into the terminal the recording was started for.
private struct SessionDictationButton: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: TerminalSession
    @ObservedObject var whisper: WhisperClient
    /// The last transcript held no words: not an error of the recorder, but the person is told why it may be.
    @State private var nothingHeard: TranscriptionFailure?

    var body: some View {
        Button(action: toggle) {
            Image(systemName: whisper.isRecording ? "mic.fill" : session.transcribing ? "waveform" : "mic")
                .uiFont(size: 12)
                .foregroundColor(whisper.isRecording ? palette.red : palette.textDim)
        }
        .buttonStyle(.plain)
        .disabled(session.transcribing)
        .help(help)
        .popover(isPresented: noticeShown, arrowEdge: .bottom) { notice }
    }

    private var help: String {
        if whisper.isRecording {
            return "Recording" + (whisper.language.map { " in \($0)" } ?? "") + " — click to stop and insert the text"
        }
        return whisper.error ?? "Dictate: the text is typed at the prompt"
    }

    /// A failure or an empty transcript stays in view until it is dismissed: a hover tooltip alone left
    /// "nothing happened" as the only thing to see.
    private var message: String? { whisper.isRecording || session.transcribing ? nil : (whisper.error ?? nothingHeard?.message) }

    private var noticeShown: Binding<Bool> {
        Binding(get: { message != nil },
                set: { if !$0 { whisper.error = nil; nothingHeard = nil } })
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle").foregroundColor(palette.orange)
                Text(message ?? "").textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            noticeActions
        }
        .uiFont(.caption)
        .padding(12)
        .frame(width: 320)
    }

    private var noticeActions: some View {
        HStack {
            if WhisperClient.microphoneStatus == .denied || WhisperClient.microphoneStatus == .restricted {
                Button("Open Microphone Settings") { DictationStatusView.openPrivacySettings("Privacy_Microphone") }
            } else if WhisperClient.engine == .onDevice,
                      OnDeviceSpeech.authorization == .denied || OnDeviceSpeech.authorization == .restricted {
                Button("Open Speech Recognition Settings") { DictationStatusView.openPrivacySettings("Privacy_SpeechRecognition") }
            }
            Spacer(minLength: 0)
            Button("OK") { whisper.error = nil; nothingHeard = nil }
        }
    }

    private func toggle() {
        if whisper.isRecording {
            let whisper = self.whisper
            session.startFinishingDictation { nothingHeard = whisper.nothingHeard }
        } else {
            nothingHeard = nil
            whisper.startRecording()
        }
    }
}

/// "Restart" in a terminal header: ends the session (and whatever runs in it) and starts anew.
struct TerminalRestartButton: View {
    @Environment(\.palette) private var palette
    let help: String
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if compact { Image(systemName: "arrow.clockwise") }
                else { Label("Restart", systemImage: "arrow.clockwise") }
            }
                .uiFont(size: 10, weight: .medium)
                .foregroundColor(palette.text)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(palette.border.opacity(0.6)))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel("Restart terminal")
    }
}

struct TerminalStopButton: View {
    @ObservedObject var session: TerminalSession
    var compact = false

    var body: some View {
        if session.isRunning {
            Button { session.terminate() } label: {
                if compact { Image(systemName: "stop.fill") }
                else { Label("Stop", systemImage: "stop.fill") }
            }
                .help("End the terminal process. Files and remote actions are not rolled back.")
                .accessibilityLabel("Stop terminal")
        }
    }
}

/// Shared terminal area: session tabs for assistant CLIs or a plain shell.
struct AITerminalPanel: View {
    @Environment(\.palette) private var palette
    @ObservedObject var terminals: AITerminalsController
    /// A folder is open in the window (its terminal root may follow a moment later).
    let folderOpen: Bool
    @Environment(\.appFontScale) private var fontScale
    /// This window's project choice when last seen ("tool|model"): the terminal follows only its own
    /// project's changes, never another window's (BUG-021).
    @State private var seenChoice: (tool: String, model: String)?
    @State private var showRemoteConnections = false
    /// What the ‹ › buttons need to know about the strip of terminals.
    @StateObject private var scroller = TabStripScroller()

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 420 * max(1, fontScale)
            panelContent(compact: compact, height: geometry.size.height)
        }
        .background(palette.bg)
        .sheet(isPresented: $showRemoteConnections) { RemoteConnectionsView(terminals: terminals) }
        .onAppear {
            terminals.ensureAITerminal()
            // This panel exists only while its navigator tab is open, so a model picked in the
            // toolbar meanwhile never reached the observer below: apply it now (a no-op when the
            // shown terminal already runs the chosen model).
            terminals.aiModelChanged()
            seenChoice = currentChoice()
        }
        // At launch the last folder reopens after the panel appeared.
        .onChange(of: terminals.workspaceRoot) { _ in
            terminals.ensureAITerminal()
            seenChoice = currentChoice()
        }
        .onReceive(SettingsObserver.changes(of: AIAssistantPreferences.observedKeys)) { _ in
            let now = currentChoice()
            defer { seenChoice = now }
            guard let seen = seenChoice else { return }
            if now.tool != seen.tool { terminals.aiBackendChanged() }
            else if now.model != seen.model { terminals.aiModelChanged() }
        }
    }

    private func panelContent(compact: Bool, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            tabBar(compact: compact)
            AgentActivityBanner(monitor: terminals.activity, terminalID: terminals.shown?.id)
            Divider().background(palette.border)
            if let session = terminals.shown { accessNotice(session, compact: compact) }
            if let session = terminals.shown {
                TerminalHostView(session: session).id(session.id)
            } else {
                placeholder(height: max(0, height - 40))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The line above a terminal that says what the session may touch and where it runs.
    private func accessNotice(_ session: TerminalSession, compact: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.shield")
            if session.isRemote {
                Text("Local files and commands").fixedSize()
                Text(session.directory.path).lineLimit(1).truncationMode(.middle)
                    .help(session.directory.path)
            } else {
                Text(compact ? "Unrestricted · \(session.title)" : "Unrestricted · \(session.title) · \(session.directory.path)")
                    .lineLimit(1).truncationMode(.middle)
                    .help(session.directory.path)
            }
            Spacer(minLength: 0)
            if !compact { Text("Changes: review below") }
        }
        .uiFont(size: 9).foregroundColor(palette.textDim)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(palette.bgSidebar)
    }

    private func currentChoice() -> (tool: String, model: String) {
        let project = terminals.project
        let tool = AIAssistantPreferences.backend(project: project)
        return (tool.rawValue, AIAssistantPreferences.model(for: tool, project: project) ?? "")
    }

    private func tabBar(compact: Bool) -> some View {
        Group {
            if terminals.sessions.count == 1, let session = terminals.sessions.first {
                singleTabBar(session, compact: compact)
            } else {
                scrollingTabBar(compact: compact)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(palette.bgSidebar)
    }

    /// One terminal: its tab beside the controls, or above them when both do not fit in a line.
    private func singleTabBar(_ session: TerminalSession, compact: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                terminalTab(session, compact: false).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                terminalControls(compact: compact)
            }
            VStack(alignment: .leading, spacing: 4) {
                terminalTab(session, compact: false)
                trailingControls(compact: compact)
            }
        }
    }

    private func trailingControls(compact: Bool) -> some View {
        HStack {
            Spacer(minLength: 0)
            terminalControls(compact: compact)
        }
    }

    /// Several terminals: they scroll sideways (trackpad, the plain mouse wheel, or the ‹ › buttons that appear while they do not
    /// fit), and the shown one is kept in view.
    private func scrollingTabBar(compact: Bool) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                if scroller.overflows { TabStripScrollButton(scroller: scroller, side: .left, height: 18, background: palette.bgSidebar) }
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { tabStrip(compact: compact) }
                        .background(TabStripScrollHook(scroller: scroller))
                        .onChange(of: terminals.shownID) { _ in revealShownTab(proxy, animated: true) }
                        // The buttons take room from the strip when they appear: keep the shown terminal in view.
                        .onChange(of: scroller.overflows) { _ in revealShownTab(proxy, animated: false) }
                        .onAppear { revealShownTab(proxy, animated: false) }
                }
                if scroller.overflows { TabStripScrollButton(scroller: scroller, side: .right, height: 18, background: palette.bgSidebar) }
            }
            terminalControls(compact: compact)
        }
    }

    private func revealShownTab(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let id = terminals.shown?.id else { return }
        if animated { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } } else { proxy.scrollTo(id) }
    }

    private func tabStrip(compact: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(terminals.sessions) { session in
                terminalTab(session, compact: compact).id(session.id)
            }
        }
    }

    private func terminalTab(_ session: TerminalSession, compact: Bool) -> some View {
        TerminalPanelTab(session: session, monitor: terminals.activity,
                         compact: compact, isActive: session.id == terminals.shown?.id,
                         select: { terminals.shownID = session.id },
                         close: { terminals.closeAITerminal(session.id) })
            .contextMenu { tabMenu(session) }
    }

    /// A terminal tab's menu. Whether a terminal is inactive changes while the menu is not looked at, so Close Inactive is
    /// offered whenever there is another terminal and closes those that are inactive when it is chosen.
    @ViewBuilder private func tabMenu(_ session: TerminalSession) -> some View {
        Button("Close") { terminals.closeAITerminal(session.id) }
        Button("Close All to the Left") { terminals.closeAITerminals(.leftOf(session.id)) }
            .disabled(terminals.sessions.first?.id == session.id)
        Button("Close Inactive") { terminals.closeAITerminals(.inactive) }
            .disabled(terminals.sessions.count < 2)
        Button("Close All") { terminals.closeAITerminals(.all) }
    }

    private func terminalControls(compact: Bool) -> some View {
        HStack(spacing: 6) {
            newTerminalMenu
            if let session = terminals.shown, session.profile != .shell, !session.isRemote {
                AgentModelMenu(session: session, monitor: terminals.activity) { model in
                    terminals.switchModel(of: session, to: model)
                }
            }
            TerminalDictationButton(session: terminals.shown)
            if let session = terminals.shown { TerminalStopButton(session: session, compact: compact) }
            TerminalRestartButton(help: "Start the shown terminal again (with the model chosen in the toolbar)", compact: compact) {
                terminals.restartAITerminal()
            }
            .disabled(terminals.shown == nil || terminals.shown?.isRemote == true)
        }
        .fixedSize()
    }

    private var newTerminalMenu: some View {
        Menu {
            ForEach(TerminalProfile.allCases) { profile in
                Button { terminals.openAITerminal(profile) } label: { Label(profile.title, systemImage: profile.icon) }
            }
            Divider()
            Button { showRemoteConnections = true } label: { Label("Connect to Home…", systemImage: "network") }
        } label: {
            Image(systemName: "plus").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textDim)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("New terminal: Claude Code, Codex, Cline, Copilot, Antigravity, or shell")
    }

    private func placeholder(height: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                placeholderHeading
                if terminals.workspaceRoot == nil && !folderOpen {
                    Text("Open a folder to start a terminal.")
                        .uiFont(size: 12).foregroundColor(palette.textDim)
                        .multilineTextAlignment(.center)
                        .padding(.top, 6)
                } else {
                    profileChoice
                }
            }
            .frame(maxWidth: 500)
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var placeholderHeading: some View {
        Image(systemName: "terminal")
            .uiFont(size: 24, weight: .medium)
            .foregroundColor(palette.accent)
            .frame(width: 56, height: 56)
            .background(palette.accent.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(.bottom, 18)

        Text("Start a session")
            .uiFont(size: 17, weight: .semibold)
            .foregroundColor(palette.textBright)
    }

    @ViewBuilder private var profileChoice: some View {
        Text("Choose an assistant or open a shell in your project.")
            .uiFont(size: 12).foregroundColor(palette.textDim)
            .multilineTextAlignment(.center)
            .padding(.top, 6)
            .padding(.bottom, 22)

        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145 * min(fontScale, 1.5)), spacing: 8)], spacing: 8) {
            ForEach(TerminalProfile.allCases) { profile in profileButton(profile) }
        }
    }

    private func profileButton(_ profile: TerminalProfile) -> some View {
        Button { terminals.openAITerminal(profile) } label: {
            HStack(spacing: 10) {
                Image(systemName: profile.icon)
                    .foregroundColor(palette.accent)
                    .frame(width: 20)
                Text(profile.title).foregroundColor(palette.text)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .uiFont(size: 9, weight: .semibold)
                    .foregroundColor(palette.textDim)
            }
            .uiFont(size: 12, weight: .medium)
            .padding(.horizontal, 12).padding(.vertical, 12)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One terminal in the AI panel's tab bar.
private struct TerminalPanelTab: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: TerminalSession
    let monitor: AgentActivityMonitor
    let compact: Bool
    let isActive: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false

    /// The tab's name. On a narrow panel "Claude Code" shortens to "Claude", keeping the number and
    /// the model ("Claude 2 · opus"), so the tab still shows what it runs.
    private var label: String {
        guard compact, !session.isRemote, let tool = session.profile.tool, session.title.hasPrefix(tool.displayName) else { return session.title }
        return tool.provider.compactName + session.title.dropFirst(tool.displayName.count)
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: session.profile.icon).uiFont(size: 9).help(session.title)
            Text(label)
                .uiFont(size: 10, weight: isActive ? .semibold : .regular)
                .lineLimit(1)
                .help(session.title)
            if let remote = session.remoteConnectionState {
                Circle().fill(remote.phase == .online ? Color.green : Color.orange).frame(width: 6, height: 6)
                    .help(remote.detail)
                Text(remote.detail).uiFont(size: 9).lineLimit(1).frame(maxWidth: 170).help(remote.detail)
            } else if !session.isRunning {
                Circle().fill(palette.textDim).frame(width: 5, height: 5).help("Exited")
            } else {
                AgentTabDot(monitor: monitor, terminalID: session.id)
            }
            Button(action: close) {
                Image(systemName: "xmark").uiFont(size: 8, weight: .bold)
            }
            .buttonStyle(.plain)
            .opacity(hovering || isActive ? 1 : 0)
            .help("Close this terminal (ends what runs in it)")
        }
        .foregroundColor(isActive ? palette.text : palette.textDim)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 4).fill(isActive ? palette.border.opacity(0.7) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
    }
}

/// An editor tab showing a terminal opened in a folder.
struct TerminalTabView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: TerminalSession

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal").uiFont(size: 10).foregroundColor(palette.textDim)
                Text(session.directory.path).uiFont(size: 10).foregroundColor(palette.textDim)
                    .lineLimit(1).truncationMode(.head)
                Spacer()
                TerminalDictationButton(session: session)
                TerminalStopButton(session: session)
                TerminalRestartButton(help: "End this shell and start a new one in the same folder") {
                    session.restart()
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(palette.bgSidebar)
            Divider().background(palette.border)
            TerminalHostView(session: session)
        }
        .onAppear { DispatchQueue.main.async { session.focus() } }
    }
}
