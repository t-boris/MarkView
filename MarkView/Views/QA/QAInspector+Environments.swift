import SwiftUI
import AppKit
import UniformTypeIdentifiers
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Where the applications of a scenario run, and the state each check starts from.
extension QAInspector {
    var environmentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer()
                addEnvironmentMenu
            }
            if scenario.targets.isEmpty {
                Text("Say where the applications run: on this Mac, on a development server or in production.").uiFont(size: 10.5).foregroundColor(palette.textDim)
            }
            ForEach(scenario.targets) { target in environmentCard(target) }
        }
    }

    private var addEnvironmentMenu: some View {
        Menu {
            Button("Local") { addEnvironment(.local) }
            Button("Development") { addEnvironment(.development) }
            Button("Production") { addEnvironment(.production) }
        } label: { Label("Add environment", systemImage: "plus") }
            .menuStyle(.borderlessButton).fixedSize().uiFont(size: 11)
    }

    private func environmentCard(_ target: QATarget) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            environmentHeader(target)
            if target.kind == .production {
                Label("Actions that change data need your confirmation", systemImage: "exclamationmark.shield").uiFont(size: 10).foregroundColor(palette.orange)
            }
            ForEach(scenario.apps) { app in
                locationRow(target, app)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput.opacity(0.5)))
    }

    private func environmentHeader(_ target: QATarget) -> some View {
        HStack {
            TextField("Name", text: targetNameBinding(target)).textFieldStyle(.roundedBorder)
            Picker("", selection: targetKindBinding(target)) {
                Text("Local").tag(QATargetKind.local)
                Text("Development").tag(QATargetKind.development)
                Text("Production").tag(QATargetKind.production)
            }
            .labelsHidden().frame(width: 130)
            Button { removeEnvironment(target.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove this environment")
        }
    }

    private func targetNameBinding(_ target: QATarget) -> Binding<String> {
        Binding(get: { target.name }, set: { value in editTarget(target.id) { $0.name = value } })
    }

    private func targetKindBinding(_ target: QATarget) -> Binding<QATargetKind> {
        Binding(get: { target.kind }, set: { value in editTarget(target.id) { $0.kind = value } })
    }

    private func locationRow(_ target: QATarget, _ app: QAApp) -> some View {
        let location = target.locations[app.id]
        return HStack(spacing: 6) {
            if scenario.apps.count > 1 { Text(app.name).uiFont(size: 10.5).foregroundColor(palette.textDim).frame(width: 90, alignment: .leading).lineLimit(1) }
            if scenario.appKind != .nativeMacOS {
                TextField("https://…", text: addressBinding(target.id, app.id, location: location)).textFieldStyle(.roundedBorder)
            } else {
                installedApplication(target.id, app.id, location: location)
            }
        }
    }

    private func addressBinding(_ target: String, _ app: String, location: QALocation?) -> Binding<String> {
        Binding(get: { location?.url ?? "" }, set: { value in
            editTarget(target) { $0.locations[app] = QALocation(url: value.isEmpty ? nil : value) }
        })
    }

    @ViewBuilder private func installedApplication(_ target: String, _ app: String, location: QALocation?) -> some View {
        Button { chooseApplication(target, app) } label: {
            Label(location?.application.map { "\($0.name) (\($0.bundleIdentifier))" } ?? "Choose an installed application…", systemImage: "app.dashed").uiFont(size: 10.5).lineLimit(1)
        }
        .buttonStyle(.bordered)
        if let application = location?.application {
            Picker("Startup", selection: startupPolicyBinding(target, app, application: application)) {
                ForEach(QANativeStartupPolicy.allCases, id: \.self) { policy in Text(policy.title).tag(policy) }
            }.labelsHidden().help("Attach uses the current application state; it does not reset or sign in.")
        }
    }

    private func startupPolicyBinding(_ target: String, _ app: String, application: QAApplication) -> Binding<QANativeStartupPolicy> {
        Binding(get: { application.effectiveStartupPolicy }, set: { value in
            editTarget(target) { $0.locations[app]?.application?.startupPolicy = value }
        })
    }

    private func addEnvironment(_ kind: QATargetKind) {
        model.edit { s in
            let base = kind.rawValue
            var id = base, number = 2
            while s.targets.contains(where: { $0.id == id }) { id = base + String(number); number += 1 }
            var target = QATarget(id: id, kind: kind, name: kind == .local ? "Local" : (kind == .development ? "Development" : "Production"))
            if s.appKind != .nativeMacOS && kind == .local { for app in s.apps { target.locations[app.id] = QALocation(url: "http://localhost:3000") } }
            s.targets.append(target)
            s.updated = Date()
        }
    }

    private func removeEnvironment(_ id: String) {
        model.edit { s in
            s.targets.removeAll { $0.id == id }
            s.updated = Date()
        }
    }

    private func editTarget(_ id: String, _ change: (inout QATarget) -> Void) {
        model.edit { s in
            guard let i = s.targets.firstIndex(where: { $0.id == id }) else { return }
            change(&s.targets[i])
            s.updated = Date()
        }
    }

    /// A native application is chosen from the installed ones; MarkView launches it for each check (DEC-008).
    private func chooseApplication(_ target: String, _ app: String) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the installed application to check"
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier else { return }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? FileManager.default.displayName(atPath: url.path)
        editTarget(target) { $0.locations[app] = QALocation(application: QAApplication(bundleIdentifier: identifier, name: name)) }
    }

    // Baseline

    var baselineSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The checks run one after another and each starts from the same state. Say how the application is brought back to it, and how to tell that it is.")
                .uiFont(size: 10.5).foregroundColor(palette.textDim)
            Toggle("Restore a baseline before each check", isOn: restoresBaselineBinding)
            if let baseline = scenario.baseline { baselineFields(baseline) }
        }
        .uiFont(size: 11)
    }

    @ViewBuilder private func baselineFields(_ baseline: QACondition) -> some View {
        Toggle("I restore it myself", isOn: manualBaselineBinding(baseline))
            .help("For what the application's pages cannot do (restoring a snapshot, seeding a database): the run asks you to do it before each check and does not try itself")
        TextField(baseline.manual == true ? "What you do to restore it" : "How to restore it", text: baselineEstablishBinding(baseline), axis: .vertical)
            .textFieldStyle(.roundedBorder).lineLimit(1...3)
        TextField("How to confirm it", text: baselineVerifyBinding(baseline), axis: .vertical)
            .textFieldStyle(.roundedBorder).lineLimit(1...3)
    }

    private var restoresBaselineBinding: Binding<Bool> {
        Binding(get: { scenario.baseline != nil }, set: { on in
            model.edit { s in s.baseline = on ? QACondition(kind: .state, establish: "", verify: "") : nil; s.updated = Date() }
        })
    }

    private func manualBaselineBinding(_ baseline: QACondition) -> Binding<Bool> {
        Binding(get: { baseline.manual == true }, set: { on in editBaseline { $0?.manual = on ? true : nil } })
    }

    private func baselineEstablishBinding(_ baseline: QACondition) -> Binding<String> {
        Binding(get: { baseline.establish }, set: { value in editBaseline { $0?.establish = value } })
    }

    private func baselineVerifyBinding(_ baseline: QACondition) -> Binding<String> {
        Binding(get: { baseline.verify }, set: { value in editBaseline { $0?.verify = value } })
    }

    private func editBaseline(_ change: (inout QACondition?) -> Void) {
        model.edit { s in
            change(&s.baseline)
            s.updated = Date()
        }
    }
}
