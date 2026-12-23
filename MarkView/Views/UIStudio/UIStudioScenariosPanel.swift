import SwiftUI

// MARK: - Scenarios

struct UIStudioScenariosPanel: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    @State private var name = ""
    @State private var kind: StudioScenario.Kind = .custom
    @State private var locale = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                scenarioFacts
                localeForm

                UIStudioBrowserSettings(session: session)

                recordingSection
                saveForm
                scenarioLists
            }
            .padding(10)
        }
        .onAppear { locale = session.scenario.locale }
    }

    private var scenarioFacts: some View {
        FactRows(rows: [("Scenario", session.scenario.name), ("Kind", session.scenario.kind.title),
                        ("Revision", String(session.scenario.revision)), ("Route", session.scenario.route),
                        ("Role", session.scenario.role.name), ("Viewport", "\(session.viewport.width)×\(session.viewport.height)"),
                        ("Theme", session.scenario.theme.rawValue), ("Locale", session.scenario.locale),
                        ("Time zone", session.scenario.timeZone ?? TimeZone.current.identifier),
                        ("Clock", ISO8601DateFormatter().string(from: session.scenario.testTime)),
                        ("Random seed", String(session.scenario.seed)),
                        ("Steps", String(session.scenario.steps.count))])
    }

    private var localeForm: some View {
        HStack {
            TextField("Locale, e.g. de-DE", text: $locale).textFieldStyle(.roundedBorder).uiFont(size: 11)
            Button("Apply") { session.setLocale(locale) }.disabled(locale.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .controlSize(.small)
    }

    @ViewBuilder private var recordingSection: some View {
        StudioSectionTitle("Record restoration steps")
        Text("Recording starts from the scenario's baseline. Use the application; clicks, typing and Enter become steps that "
             + "rebuild this state after every Reset. Typed passwords are replaced by a test value.")
            .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        recordingControls
        ForEach(Array(session.recordedSteps.enumerated()), id: \.offset) { _, step in
            Text("\(step.action.rawValue) \(step.selector ?? "") \(step.text ?? "")").uiFont(size: 9, design: .monospaced)
                .foregroundColor(palette.textDim).lineLimit(1)
        }
    }

    private var recordingControls: some View {
        HStack {
            if session.mode == .record {
                Button("Stop recording") { session.setMode(.interact) }
                Text("\(session.recordedSteps.count) step\(session.recordedSteps.count == 1 ? "" : "s")").uiFont(size: 10)
            } else {
                Button("Record") { session.setMode(.record) }.disabled(session.appURL == nil || session.busy != nil)
                if !session.recordedSteps.isEmpty { Text("\(session.recordedSteps.count) recorded").uiFont(size: 10) }
            }
        }
        .controlSize(.small)
    }

    @ViewBuilder private var saveForm: some View {
        StudioSectionTitle("Save the current scenario")
        TextField("Name", text: $name).textFieldStyle(.roundedBorder).uiFont(size: 11)
        Picker("Kind", selection: $kind) {
            ForEach(StudioScenario.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .uiFont(size: 11)
        Button("Save in .markview/studio/scenarios") {
            session.saveScenario(name: name, kind: kind)
            name = ""
        }
        .controlSize(.small).disabled(session.busy != nil)
    }

    @ViewBuilder private var scenarioLists: some View {
        StudioSectionTitle("Built in")
        ForEach(session.presets) { preset in
            scenarioRow(preset, problems: [])
        }
        if !session.savedScenarios.isEmpty {
            StudioSectionTitle("Saved")
            ForEach(session.savedScenarios) { saved in
                scenarioRow(saved, problems: session.problems(of: saved))
            }
        }
    }

    private func scenarioRow(_ scenario: StudioScenario, problems: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            scenarioTitle(scenario)
            if let description = scenario.description, !description.isEmpty {
                Text(description).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(2)
                    .help(description)
            }
            if !problems.isEmpty { updateNeeded(scenario, problems: problems) }
        }
    }

    private func scenarioTitle(_ scenario: StudioScenario) -> some View {
        HStack {
            Image(systemName: scenario.id == session.scenario.id ? "largecircle.fill.circle" : "circle").uiFont(size: 10)
                .foregroundColor(palette.blue)
            Text(scenario.name).uiFont(size: 11).foregroundColor(palette.text)
            Text(scenario.kind.title).uiFont(size: 9).foregroundColor(palette.textDim)
            Spacer()
            Button("Open") { session.activate(scenario) }.controlSize(.small).disabled(session.busy != nil)
            if !scenario.id.hasPrefix("builtin-") {
                Button { session.deleteScenario(scenario.id) } label: { Image(systemName: "trash") }.buttonStyle(.plain)
                    .foregroundColor(palette.textDim).help("Delete the saved scenario")
            }
        }
    }

    @ViewBuilder private func updateNeeded(_ scenario: StudioScenario, problems: [String]) -> some View {
        ForEach(problems, id: \.self) { problem in
            Text(problem).uiFont(size: 10).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
        }
        Button("Update to the current contracts") { session.updateScenario(scenario) }.controlSize(.small)
            .help("Writes a new revision of the scenario that fits the current entities; what changed is reported")
    }
}
