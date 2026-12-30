import SwiftUI

/// What stands over the web view until there is a page: the Preview Web App states, a load error and the empty tab.
extension BrowserTabView {
    // MARK: - Placeholders

    func placeholder<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 12) {
            Spacer()
            content()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .background(palette.bg)
    }

    @ViewBuilder
    func previewContent(_ state: WebPreviewState) -> some View {
        switch state {
        case .searching:
            ProgressView().controlSize(.small)
            Text("Looking for the project's web app…").uiFont(size: 12).foregroundColor(palette.textDim)
        case .choose(let targets):
            chooseContent(targets)
        case .starting(let target, let started):
            startingContent(target, started: started)
        case .timedOut(let target):
            timedOutContent(target)
        case .portInUse(let target, let port):
            portInUseContent(target, port: port)
        case .noApp(let problem):
            noAppContent(problem)
        }
    }

    @ViewBuilder
    private func chooseContent(_ targets: [WebAppTarget]) -> some View {
        Image(systemName: "macwindow.on.rectangle").uiFont(size: 26).foregroundColor(palette.textDim)
        Text("Which app should be previewed?").uiFont(size: 13, weight: .semibold).foregroundColor(palette.text)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(targets, id: \.folder) { target in
                targetButton(target)
            }
        }
    }

    private func targetButton(_ target: WebAppTarget) -> some View {
        Button { session.host?.browserSession(session, startWebApp: target) } label: {
            HStack {
                Text(target.label).uiFont(size: 12, weight: .medium)
                Spacer(minLength: 16)
                Text(target.command).uiFont(size: 11, design: .monospaced).foregroundColor(palette.textDim)
            }
            .frame(minWidth: 320)
        }
    }

    @ViewBuilder
    private func startingContent(_ target: WebAppTarget, started: Bool) -> some View {
        ProgressView().controlSize(.small)
        Text(started ? "Starting \(target.label)…" : "Checking \(target.label)…")
            .uiFont(size: 13, weight: .semibold).foregroundColor(palette.text)
        Text(started
             ? "`\(target.command)` runs in a terminal tab. The app opens here as soon as the server answers."
             : "Looking for a running server on port \(target.ports.map(String.init).joined(separator: ", ")).")
            .uiFont(size: 11).foregroundColor(palette.textDim).multilineTextAlignment(.center)
        if target.isElectron {
            Text("An Electron app: only its web part runs here, Electron itself is not started.")
                .uiFont(size: 11).foregroundColor(palette.textDim).multilineTextAlignment(.center)
        }
        if started { Button("Show Terminal") { session.host?.browserSessionShowTerminal(session) } }
    }

    @ViewBuilder
    private func timedOutContent(_ target: WebAppTarget) -> some View {
        Image(systemName: "exclamationmark.triangle").uiFont(size: 24).foregroundColor(palette.orange)
        Text("\(target.label) did not answer yet").uiFont(size: 13, weight: .semibold).foregroundColor(palette.text)
        Text("Check the dev server's terminal for errors, or type its address above.")
            .uiFont(size: 11).foregroundColor(palette.textDim)
        HStack {
            Button("Show Terminal") { session.host?.browserSessionShowTerminal(session) }
            Button("Try Again") { session.host?.browserSession(session, startWebApp: target) }
        }
    }

    @ViewBuilder
    private func portInUseContent(_ target: WebAppTarget, port: Int) -> some View {
        Image(systemName: "exclamationmark.triangle").uiFont(size: 24).foregroundColor(palette.orange)
        Text("Port \(port) is already in use").uiFont(size: 13, weight: .semibold).foregroundColor(palette.text)
        Text("Stop the other server or choose a free port, then try again.")
            .uiFont(size: 11).foregroundColor(palette.textDim)
        Button("Try Again") { session.host?.browserSession(session, startWebApp: target) }
    }

    @ViewBuilder
    private func noAppContent(_ problem: WebAppPreview.ConfigurationProblem?) -> some View {
        Image(systemName: "globe").uiFont(size: 26).foregroundColor(palette.textDim)
        Text("No web app found in this project").uiFont(size: 13, weight: .semibold).foregroundColor(palette.text)
        Text(problem.map { "\(WebAppPreview.configurationFile) cannot be used: \($0.reason).\nWrite it as \(WebAppPreview.configurationExample), or type the address of your server above." }
             ?? "No supported web app was found. Add \(WebAppPreview.configurationFile), e.g. \(WebAppPreview.configurationExample),\nor type the address of your server above, e.g. localhost:3000.")
            .uiFont(size: 11).foregroundColor(palette.textDim).multilineTextAlignment(.center)
    }

    @ViewBuilder
    func errorContent(_ error: String) -> some View {
        Image(systemName: "wifi.exclamationmark").uiFont(size: 24).foregroundColor(palette.orange)
        Text(error).uiFont(size: 12).foregroundColor(palette.text).multilineTextAlignment(.center)
        HStack {
            Button("Retry") { session.reload() }
            if session.previewTerminalID != nil { Button("Show Terminal") { session.host?.browserSessionShowTerminal(session) } }
        }
    }

    @ViewBuilder
    var emptyContent: some View {
        Image(systemName: "globe").uiFont(size: 26).foregroundColor(palette.textDim)
        Text("Type an address above").uiFont(size: 13, weight: .semibold).foregroundColor(palette.text)
        Text("localhost:5173 or any site. Selected text or the whole page can be saved as Markdown into the project.")
            .uiFont(size: 11).foregroundColor(palette.textDim).multilineTextAlignment(.center)
        if fileTree.rootNode != nil {
            Button("Preview Web App") { browser.previewWebApp() }
        }
    }
}
