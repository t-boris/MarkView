import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - The run: what would be done, and the approval

struct QARunPanel: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: QAModel
    @ObservedObject private var run: QARunModel
    let scenario: QAScenario
    @State private var acknowledged = false
    @State private var permissions = QANativePermissions.current

    init(model: QAModel, scenario: QAScenario) {
        self.model = model
        self.scenario = scenario
        _run = ObservedObject(wrappedValue: model.run)
    }

    var body: some View {
        let plan = model.plan
        VStack(alignment: .leading, spacing: 12) {
            environment
            if let plan { planSections(plan) }
            QARunsList(archive: model.archive, scenarioID: scenario.id, phase: run.phase)
        }
        .onAppear { model.loadSavedLogins() }
        .onChange(of: plan?.fingerprint) { _ in acknowledged = false }
    }

    @ViewBuilder private func planSections(_ plan: QAExecutionPlan) -> some View {
        summary(plan)
        if scenario.appKind == .nativeMacOS, let target = plan.target { startupPolicies(in: target) }
        if !plan.problems.isEmpty { problems(plan) }
        if !plan.preparation.isEmpty { preparation(plan) }
        if plan.isProduction && !plan.confirmations.isEmpty { production(plan) }
        approval(plan)
        start
    }

    private func startupPolicies(in target: QATarget) -> some View {
        ForEach(scenario.apps) { app in
            if let application = target.locations[app.id]?.application {
                Text("\(application.name): \(application.effectiveStartupPolicy.title)")
                    .uiFont(size: 10.5).foregroundColor(palette.textDim)
            }
        }
    }

    private var environment: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Environment to check").uiFont(size: 11.5, weight: .semibold)
            if scenario.targets.isEmpty {
                Text("Add an environment in Setup first.").uiFont(size: 11).foregroundColor(palette.textDim)
            } else {
                targetPicker
            }
        }
    }

    private var targetPicker: some View {
        Picker("", selection: Binding(get: { model.effectiveTargetID ?? "" }, set: { model.targetID = $0.isEmpty ? nil : $0 })) {
            if model.effectiveTargetID == nil { Text("Choose…").tag("") }
            ForEach(scenario.targets) { target in Text("\(target.name) (\(target.kind.rawValue))").tag(target.id) }
        }
        .labelsHidden()
    }

    private func summary(_ plan: QAExecutionPlan) -> some View {
        let count = plan.branches.count
        return Text("\(count) \(count == 1 ? "branch" : "branches") chosen · \(plan.preparation.count) \(plan.preparation.count == 1 ? "step" : "steps") of preparation")
            .uiFont(size: 11).foregroundColor(palette.textDim)
    }

    private func problems(_ plan: QAExecutionPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(plan.problems.enumerated()), id: \.offset) { _, problem in
                Label { Text(problem.message).uiFont(size: 10.5).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: problem.blocks ? "xmark.octagon.fill" : "exclamationmark.triangle.fill").foregroundColor(problem.blocks ? palette.red : palette.orange)
                }
            }
        }
    }

    private func preparation(_ plan: QAExecutionPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Before the checks").uiFont(size: 11.5, weight: .semibold)
            ForEach(plan.preparation) { step in preparationRow(step) }
        }
    }

    private func preparationRow(_ step: QAPreparationStep) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon(step.kind)).foregroundColor(palette.textDim).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.title).uiFont(size: 11)
                if !step.detail.isEmpty { Text(step.detail).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(3) }
                if step.automated { Text("MarkView brings this about itself").uiFont(size: 10).foregroundColor(palette.textDim) }
            }
            Spacer(minLength: 0)
            if step.manual { Text("you do this").uiFont(size: 9.5).foregroundColor(palette.blue) }
            else if step.changesData != .no { Text(step.changesData == .yes ? "changes data" : "may change data").uiFont(size: 9.5).foregroundColor(palette.orange) }
        }
    }

    private func production(_ plan: QAExecutionPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Production", systemImage: "exclamationmark.shield.fill").uiFont(size: 11.5, weight: .semibold).foregroundColor(palette.red)
            Text("These \(plan.confirmations.count) actions may change data on production. Each one asks for your yes when the run reaches it.")
                .uiFont(size: 10.5).fixedSize(horizontal: false, vertical: true)
            ForEach(plan.confirmations) { item in
                Text("• \(item.title) — \(item.reason)").uiFont(size: 10.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            Toggle("I understand and accept that these actions may change data on production", isOn: $acknowledged)
                .toggleStyle(.checkbox).uiFont(size: 10.5)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.red.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.red.opacity(0.5)))
    }

    @ViewBuilder private func approval(_ plan: QAExecutionPlan) -> some View {
        if let gate = model.gate, gate.canPrepare, let at = gate.approvedAt {
            VStack(alignment: .leading, spacing: 6) {
                Label("Approved \(at.formatted(date: .omitted, time: .shortened))", systemImage: "checkmark.seal.fill").uiFont(size: 11.5, weight: .semibold).foregroundColor(palette.green)
                Text("Any change to the steps, players, environment or chosen branches takes the approval back.").uiFont(size: 10.5).foregroundColor(palette.textDim)
                Button("Withdraw approval") { model.withdrawApproval() }.uiFont(size: 11)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Button("Approve preparation and scenario") { model.approve(acknowledgedProduction: acknowledged) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!plan.canBeApproved || (plan.isProduction && !plan.confirmations.isEmpty && !acknowledged))
                Text("Nothing is prepared and nothing is run before you approve.").uiFont(size: 10.5).foregroundColor(palette.textDim)
            }
        }
    }

    /// Starting the check, once the plan is approved: what to record and how closely to review the screens, then the button.
    @ViewBuilder private var start: some View {
        if let gate = model.gate, gate.canPrepare {
            Divider()
            startOptions
        }
    }

    private var startOptions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if scenario.appKind == .api {
                Text("Requests, status codes, response checks and timings are saved in the run report.").uiFont(size: 10.5).foregroundColor(palette.textDim)
            } else {
                recordingOptions
            }
            if scenario.appKind == .nativeMacOS {
                QANativePermissionsView(status: permissions, refresh: { permissions = QANativePermissions.current })
            }
            Text("Starting from a step uses current application state. Earlier steps and preparation are skipped.").uiFont(size: 10.5).foregroundColor(palette.textDim)
            if run.isRunning {
                Button("Show the run") { run.show() }
            } else {
                startButtons
            }
        }
    }

    @ViewBuilder private var recordingOptions: some View {
        Toggle("Record a video with subtitles", isOn: Binding(get: { run.recordVideo }, set: { run.recordVideo = $0 }))
            .toggleStyle(.checkbox).uiFont(size: 11)
            .help("The video shows the players side by side; a band below says what is done, where and why")
        HStack {
            Text("Review the screens").uiFont(size: 11)
            Spacer()
            Picker("", selection: Binding(get: { run.reviewDepth }, set: { run.reviewDepth = $0 })) {
                ForEach(QARunModel.ReviewDepth.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().frame(width: 150)
        }
        .help("After a step the assistant looks at the screen and says what could be better: layout, fonts, missing or superfluous controls, extra stages")
    }

    private var startButtons: some View {
        HStack {
            Menu("Start from step") {
                ForEach(model.plan?.branches ?? []) { branch in branchMenu(branch) }
            }
            Button("Start the check") { run.show(); model.startRun() }.buttonStyle(.borderedProminent)
                .disabled(scenario.appKind == .nativeMacOS && permissions != .granted)
            if run.phase == .finished && run.scenario?.id == scenario.id {
                Button("Show the last run") { run.show() }
            }
        }
    }

    private func branchMenu(_ branch: QABranch) -> some View {
        Menu(scenario.label(of: branch)) {
            ForEach(branch.nodes, id: \.self) { id in
                Button(scenario.node(id)?.title ?? id) {
                    run.show(); model.startRun(from: QAStartPoint(branch: branch.id, node: id))
                }
            }
        }
    }

    private func icon(_ kind: QAPreparationStep.Kind) -> String {
        switch kind {
        case .login: return "person.crop.circle.badge.checkmark"
        case .createAccount: return "person.crop.circle.badge.plus"
        case .baseline: return "arrow.counterclockwise"
        case .condition: return "bolt.horizontal"
        }
    }
}
