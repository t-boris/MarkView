import SwiftUI

/// The application in the session's web view, or what stands in for it while it does not run or does not build.
struct UIStudioPreview: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    @Binding var effectiveScale: Double
    @State private var showLivePage = false

    var body: some View {
        if session.appURL == nil {
            startingPlaceholder
        } else {
            ZStack(alignment: .top) {
                UIStudioWebHost(session: session) { scale in effectiveScale = scale }
                if let error = session.buildError, let stale = session.stalePreview, !showLivePage {
                    stalePreview(stale, error: error)
                }
            }
        }
    }

    /// The last working picture while the change does not build (EDIT-08, AC-15).
    private func stalePreview(_ capture: StudioCapture, error: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.octagon.fill").foregroundColor(palette.red)
                Text("Stale preview: the application does not build after the change. This is the last working capture.")
                    .uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
                Spacer()
                Button("Show the error page") { showLivePage = true }.controlSize(.small)
            }
            .padding(8).background(palette.bgBanner)
            Text(error).uiFont(size: 10, design: .monospaced).foregroundColor(palette.red).lineLimit(6)
                .frame(maxWidth: .infinity, alignment: .leading).padding(8).background(palette.bgSidebar).textSelection(.enabled)
            StudioCaptureImage(url: session.url(of: capture)).opacity(0.55).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.bg)
        .onDisappear { showLivePage = false }
    }

    private var startingPlaceholder: some View {
        VStack(spacing: 12) {
            if [.analyzing, .starting, .preparing].contains(session.state) { ProgressView() }
            Text(session.state.title).uiFont(size: 14, weight: .semibold).foregroundColor(palette.text)
            Text(session.stateDetail).uiFont(size: 11).foregroundColor(palette.textDim).multilineTextAlignment(.center)
                .frame(maxWidth: 520)
            targetChoices
            if session.state == .failed {
                Button("Try again") { session.start(session.target) }
            }
            if session.state == .noApplication {
                Button("Look again") { session.start() }
            } else {
                serverOutput
                Text("Project processes run with your permissions.").uiFont(size: 10).foregroundColor(palette.orange)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var targetChoices: some View {
        if session.target == nil, session.targets.count > 1 {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(session.targets, id: \.folder) { target in targetButton(target) }
            }
        }
    }

    private func targetButton(_ target: WebAppTarget) -> some View {
        Button { session.start(target) } label: {
            Label("\(target.label) — \(target.command)", systemImage: target.isElectron ? "macwindow" : "globe")
        }
        .buttonStyle(.plain).foregroundColor(palette.blue)
    }

    @ViewBuilder private var serverOutput: some View {
        if !session.serverLog.isEmpty {
            ScrollView {
                Text(session.serverLog).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim)
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            .frame(maxWidth: 700, maxHeight: 240).padding(8).background(palette.bgSidebar)
        }
    }
}

// MARK: - Web host

/// Puts the session's web view into the zoom container (`StudioPreviewScrollView`).
struct UIStudioWebHost: NSViewRepresentable {
    @ObservedObject var session: StudioSession
    var onScale: (Double) -> Void

    func makeNSView(context: Context) -> StudioPreviewScrollView {
        let view = StudioPreviewScrollView(webView: session.webView)
        view.onScale = { scale in DispatchQueue.main.async { onScale(scale) } }
        update(view)
        return view
    }

    func updateNSView(_ view: StudioPreviewScrollView, context: Context) {
        view.onScale = { scale in DispatchQueue.main.async { onScale(scale) } }
        update(view)
    }

    private func update(_ view: StudioPreviewScrollView) {
        view.attach(session.webView)
        view.viewport = CGSize(width: session.viewport.width, height: session.viewport.height)
        view.zoom = session.zoom
    }
}
