import SwiftUI

/// The toolbar of UI Studio: the application and its state, the preview's mode and rendering conditions, and the page's
/// actions.
struct UIStudioHeader: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    @Binding var panel: UIStudioView.Panel
    @Binding var showingLog: Bool
    /// The zoom the preview really uses, shown in the zoom menu.
    let effectiveScale: Double
    @State private var showingTrust = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "macwindow.and.cursorarrow").uiFont(size: 11).foregroundColor(palette.blue)
            Text("UI Studio").uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
            applicationChoice
            stateBadge
            routeLabel
            UIStudioPullRequestChip(handoff: session.handoff)
            Spacer(minLength: 8)
            modePicker
            recordingSummary
            scenarioMenu
            screensMenu
            viewportMenu
            zoomMenu
            themeButton
            pageActions
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(palette.bgSidebar)
    }

    @ViewBuilder private var applicationChoice: some View {
        if session.targets.count > 1 {
            applicationMenu
        } else if let target = session.target {
            Text(target.label).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1)
        }
    }

    private var applicationMenu: some View {
        Menu(session.target?.label ?? "Choose application") {
            ForEach(session.targets, id: \.folder) { target in
                Button(target.label) { session.start(target) }
            }
        }
        .controlSize(.small).fixedSize()
        .help("The web application of this project the session runs")
    }

    @ViewBuilder private var routeLabel: some View {
        if session.appURL != nil {
            Text(session.route).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1)
                .truncationMode(.middle).frame(maxWidth: 180, alignment: .leading)
                .help("The page's route")
        }
    }

    private var modePicker: some View {
        Picker("", selection: Binding(get: { session.mode }, set: { session.setMode($0) })) {
            Text("Interact").tag(StudioSession.Mode.interact)
            Text("Select").tag(StudioSession.Mode.select)
            Text("Record").tag(StudioSession.Mode.record)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
        .disabled(session.appURL == nil || session.busy != nil)
        .help("Interact uses the application. Select picks an element without running its action. Record writes the steps that rebuild the current state.")
    }

    @ViewBuilder private var recordingSummary: some View {
        if session.mode == .record {
            // What recording has written so far, so it is visible without opening the Scenarios panel (BUG-071).
            HStack(spacing: 4) {
                Circle().fill(palette.red).frame(width: 6, height: 6)
                Text("\(session.recordedSteps.count) step\(session.recordedSteps.count == 1 ? "" : "s")")
                if let last = session.recordedSteps.last {
                    Text("· \(last.action.rawValue) \(last.selector ?? "")").foregroundColor(palette.textDim)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 160, alignment: .leading)
                }
            }
            .uiFont(size: 10)
            .help("Recording: clicks, typing and Enter become steps. Stop with Interact, then save the scenario in the Scenarios panel.")
        }
    }

    private var themeButton: some View {
        Button { session.setTheme(session.scenario.theme == .dark ? .light : .dark) } label: {
            Image(systemName: session.scenario.theme == .dark ? "moon.fill" : "sun.max")
        }
        .buttonStyle(.plain).foregroundColor(palette.textDim)
        .help("Color scheme of the page: \(session.scenario.theme.rawValue)")
    }

    @ViewBuilder private var pageActions: some View {
        Button { session.reset() } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
            .controlSize(.small).fixedSize().disabled(session.appURL == nil || session.busy != nil)
            .help("Back to the scenario's baseline: its data, an empty browser storage, a fresh page and its restoration steps")
        UIStudioLogButton(log: session.sessionLog, shown: $showingLog)
        Button { session.captureNow() } label: { Image(systemName: "camera") }
            .buttonStyle(.plain).foregroundColor(palette.textDim).disabled(session.appURL == nil || session.busy != nil)
            .help("Capture the preview, linked to the code revision, the scenario and the rendering conditions")
        Button { showingTrust.toggle() } label: { Image(systemName: "shield.lefthalf.filled") }
            .buttonStyle(.plain).foregroundColor(palette.orange)
            .popover(isPresented: $showingTrust, arrowEdge: .bottom) { trustPanel.frame(width: 420).padding(14) }
            .help("What runs, with which permissions, and where the application and the assistant may connect")
    }

    private var stateBadge: some View {
        HStack(spacing: 4) {
            Circle().fill(stateColor).frame(width: 7, height: 7)
            Text(session.state.title).uiFont(size: 10, weight: .semibold).foregroundColor(stateColor)
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(stateColor.opacity(0.5)))
        .help(session.stateDetail)
    }

    private var stateColor: Color {
        switch session.state {
        case .ready: return palette.green
        case .degraded: return palette.orange
        case .failed: return palette.red
        case .stopped, .noApplication: return palette.textDim
        case .analyzing, .preparing, .starting: return palette.blue
        }
    }

    private var scenarioMenu: some View {
        Menu {
            builtInScenarios
            savedScenarios
            Divider()
            Button("Save or Record Scenario…") { panel = .scenarios }
        } label: {
            Label(session.scenario.name, systemImage: "square.stack.3d.up")
        }
        .controlSize(.small).fixedSize().disabled(session.appURL == nil || session.busy != nil)
        .help("The scenario: baseline data, role, route, viewport, theme, locale, clock and restoration steps")
    }

    private var builtInScenarios: some View {
        Section("Built in") {
            ForEach(session.presets) { preset in
                Button(preset.name) { session.activate(preset) }
            }
        }
    }

    @ViewBuilder private var savedScenarios: some View {
        if !session.savedScenarios.isEmpty {
            Section("Saved") {
                ForEach(session.savedScenarios) { saved in savedScenarioButton(saved) }
            }
        }
    }

    private func savedScenarioButton(_ saved: StudioScenario) -> some View {
        let problems = session.problems(of: saved)
        return Button(saved.name + (problems.isEmpty ? "" : " (needs update)")) { session.activate(saved) }
    }

    private var viewportMenu: some View {
        Menu {
            ForEach(StudioViewport.presets, id: \.name) { preset in
                Button("\(preset.name) — \(preset.viewport.width)×\(preset.viewport.height)") { session.setViewport(preset.viewport) }
            }

        } label: {
            Text("\(session.viewport.width)×\(session.viewport.height)").uiFont(size: 10, design: .monospaced)
        }
        .controlSize(.small).fixedSize()
        .help("The application's viewport (its window size). Zoom never changes it.")
    }

    private var screensMenu: some View {
        Menu {
            ForEach(session.screens) { screen in
                let state = session.state(of: screen)
                Button(Self.title(of: screen, state: state)) { session.openScreen(screen) }
                    .help(Self.help(of: screen, state: state, failure: session.screenBook.entry(for: screen)?.failure))
            }
            if !session.screens.isEmpty { Divider() }
            Button(session.screens.isEmpty ? "Discover Application Screens…" : "Refresh Application Screens…") {
                session.discoverScreens()
            }
            if !session.screens.isEmpty {
                Button("Prepare Main Screens") { session.prepareMainScreens() }
                    .disabled(session.screenWork != nil)
                    .help("The assistant prepares a scenario for each main screen that is not ready, in the background, without opening the page")
            }
        } label: {
            Label("Screens", systemImage: "rectangle.on.rectangle")
        }
        .controlSize(.small).fixedSize().disabled(session.appURL == nil || session.busy != nil)
        .help("Choose a source-backed application screen, including different states at the same route. Opening one creates and verifies a scenario.")
    }

    /// A screen's line in the menu: its mark, name and route, and its state once it was prepared.
    private static func title(of screen: StudioScreen, state: StudioScreenBook.State) -> String {
        let prepared = state == .notPrepared ? "" : "  ·  \(state.title)"
        return "\(mark(state))\(screen.name) — \(screen.route)\(prepared)"
    }

    private static func help(of screen: StudioScreen, state: StudioScreenBook.State, failure: String?) -> String {
        "\(screen.description)\n\(screen.source)\n\n\(explain(state, failure: failure))"
    }

    private static func mark(_ state: StudioScreenBook.State) -> String {
        switch state {
        case .ready: return "✓ "
        case .prepared: return "○ "
        case .preparing: return "… "
        case .needsRefresh: return "↻ "
        case .failed: return "⚠ "
        case .notPrepared: return "   "
        }
    }

    private static func explain(_ state: StudioScreenBook.State, failure: String?) -> String {
        switch state {
        case .ready: return "Ready: a prepared scenario that reached this screen opens at once."
        case .prepared: return "Prepared: a scenario is saved for it and opens at once; the first opening checks that it reaches the screen."
        case .preparing: return "The assistant is preparing this screen now."
        case .needsRefresh: return "A source file this screen was made from changed: the assistant prepares it again when you open it."
        case .failed: return "Preparing it failed" + (failure.map { ": " + $0 } ?? "") + ". Opening it asks the assistant again."
        case .notPrepared: return "Not prepared yet: opening it asks the assistant, which takes about half a minute."
        }
    }

    private var zoomMenu: some View {
        Menu {
            Button("Fit") { session.zoom = nil }
            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                Button("\(Int(value * 100)) %") { session.zoom = value }
            }
        } label: {
            Text(session.zoom == nil ? "Fit \(Int((effectiveScale * 100).rounded())) %" : "\(Int((effectiveScale * 100).rounded())) %")
                .uiFont(size: 10)
        }
        .controlSize(.small).fixedSize()
        .help("Zoom of the preview only: the page keeps its viewport, media queries and layout")
    }

    // MARK: Trust

    private var trustPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Trusted local projects only").uiFont(size: 13, weight: .semibold).foregroundColor(palette.text)
            Text("Project processes run with your permissions. The development server, its build and the application's code are the "
                 + "project's own and are not isolated from your Mac. Open only projects you trust.")
                .uiFont(size: 11).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            Text("Requests are intercepted inside the page so that they reach the simulation. This keeps the application away from "
                 + "real services; it is not operating-system isolation and does not make a malicious project safe.")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("Application connections").uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
            Text("The page reaches its development server (\(session.appURL?.absoluteString ?? "not running")), local data: and blob: "
                 + "resources and the addresses you allow in Environment. Everything else is blocked; an unknown request is answered by "
                 + "the simulation or ends in a controlled error.")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            Text("Model connections").uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
            Text(StudioModelPolicy.description).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            Text("The simulated user is a test account with test credentials.").uiFont(size: 11).foregroundColor(palette.textDim)
        }
    }
}
