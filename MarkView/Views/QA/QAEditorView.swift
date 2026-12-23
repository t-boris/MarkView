import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - The editor

enum QAPanel: String, Hashable { case branches, step, setup, run }

struct QAEditorView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: QAModel
    @ObservedObject private var run: QARunModel
    @ObservedObject private var archive: QARunArchive
    let wide: Bool
    /// Which part of the inspector is open. It belongs to the window and survives a switch to another tab of the window and back.
    @WindowStorage(Setting.qaPanel) private var panelName: String
    @WindowStorage(Setting.qaInspectorWidth) private var inspectorWidth: Double
    private var panel: QAPanel {
        get { QAPanel(rawValue: panelName) ?? .branches }
        nonmutating set { panelName = newValue.rawValue }
    }
    private var panelBinding: Binding<QAPanel> { Binding(get: { panel }, set: { panel = $0 }) }
    @State private var dragStartWidth: CGFloat?

    init(model: QAModel, wide: Bool) {
        self.model = model
        self.wide = wide
        _run = ObservedObject(wrappedValue: model.run)
        _archive = ObservedObject(wrappedValue: model.archive)
    }

    var body: some View {
        if let scenario = model.current {
            VStack(spacing: 0) {
                header(scenario)
                Divider()
                content(scenario)
            }
            .overlay(alignment: .bottom) { noticeBanner }
            .onChange(of: model.selectedNode) { if $0 != nil { panel = .step } }
            .onChange(of: model.selectedEdge) { if $0 != nil { panel = .step } }
        }
    }

    /// What is under the header: the run that is going on, an earlier run's report, or the graph with its inspector.
    @ViewBuilder private func content(_ scenario: QAScenario) -> some View {
        if showsLiveRun(of: scenario) {
            QALiveRunView(run: run, onClose: { run.dismiss() }, onRestart: { model.startRun(from: $0) })
        } else if let opened = archive.opened, opened.scenarioID == scenario.id {
            QARunReportView(archive: archive, scenario: scenario, record: opened) { archive.close() }
        } else if wide {
            wideContent(scenario)
        } else {
            narrowContent(scenario)
        }
    }

    private func showsLiveRun(of scenario: QAScenario) -> Bool {
        run.phase != .idle && run.scenario?.id == scenario.id && !run.dismissed
    }

    @ViewBuilder private var noticeBanner: some View {
        if let notice = model.notice {
            Text(notice).uiFont(size: 10.5).foregroundColor(palette.text)
                .padding(8).background(palette.bgInput).textSelection(.enabled)
        }
    }

    private func wideContent(_ scenario: QAScenario) -> some View {
        GeometryReader { geometry in
            let width = clampedInspectorWidth(inspectorWidth, in: geometry.size.width)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    QAGraphCanvas(model: model, scenario: scenario)
                    Divider()
                    QABranchList(model: model, scenario: scenario).frame(height: 190)
                }
                .frame(minWidth: 380, maxWidth: .infinity)
                resizeHandle(width: width, total: geometry.size.width)
                inspectorColumn(scenario).frame(width: width)
            }
        }
    }

    /// The inspector is at least 320 points wide and leaves the graph its own minimum beside the handle.
    private func clampedInspectorWidth(_ wanted: CGFloat, in total: CGFloat) -> CGFloat {
        min(max(320, wanted), max(320, total - 387))
    }

    private func resizeHandle(width: CGFloat, total: CGFloat) -> some View {
        Rectangle().fill(palette.border).frame(width: 1)
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(resizeDrag(width: width, total: total))
            .accessibilityElement()
            .accessibilityLabel("Resize QA inspector")
            .accessibilityValue("\(Int(width)) points")
            .help("Drag to resize the QA inspector")
    }

    private func resizeDrag(width: CGFloat, total: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let start = dragStartWidth ?? width
                dragStartWidth = start
                inspectorWidth = clampedInspectorWidth(start - value.translation.width, in: total)
            }
            .onEnded { _ in dragStartWidth = nil }
    }

    private func inspectorColumn(_ scenario: QAScenario) -> some View {
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { panel == .branches ? .step : panel }, set: { panel = $0 })) {
                Text("Step").tag(QAPanel.step)
                Text("Setup").tag(QAPanel.setup)
                Text("Run").tag(QAPanel.run)
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 10).padding(.vertical, 6)
            QAInspector(model: model, scenario: scenario, panel: panel == .branches ? .step : panel)
        }
    }

    /// The graph and the panel under it share the height; the person drags the divider to give either more.
    private func narrowContent(_ scenario: QAScenario) -> some View {
        VSplitView {
            QAGraphCanvas(model: model, scenario: scenario).frame(minHeight: 180)
            VStack(spacing: 0) {
                Picker("", selection: panelBinding) {
                    Text("Branches").tag(QAPanel.branches)
                    Text("Step").tag(QAPanel.step)
                    Text("Setup").tag(QAPanel.setup)
                    Text("Run").tag(QAPanel.run)
                }
                .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 10).padding(.vertical, 6)
                switch panel {
                case .branches: QABranchList(model: model, scenario: scenario)
                case .step, .setup, .run: QAInspector(model: model, scenario: scenario, panel: panel)
                }
            }
            .frame(minHeight: 160, idealHeight: 320)
        }
    }

    private func header(_ scenario: QAScenario) -> some View {
        let problems = scenario.problems()
        return VStack(alignment: .leading, spacing: 6) {
            titleRow(scenario)
            summaryRow(scenario)
            if let error = model.summaryError { Text(error).uiFont(size: 10.5).foregroundColor(palette.orange) }
            if !problems.isEmpty { problemList(problems, of: scenario) }
        }
        .padding(12)
    }

    private func titleRow(_ scenario: QAScenario) -> some View {
        HStack {
            if !wide {
                Button { model.close() } label: { Label("Scenarios", systemImage: "chevron.left") }.buttonStyle(.borderless).uiFont(size: 11)
            }
            TextField("Title", text: Binding(get: { scenario.title }, set: { value in model.edit { $0.title = value } }))
                .textFieldStyle(.plain).uiFont(size: 15, weight: .semibold)
            Spacer()
            Button { model.reloadCurrent() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).help("Reload scenario from disk")
                .accessibilityLabel("Reload scenario from disk")
            Button { model.duplicate(scenario.id) } label: { Image(systemName: "plus.square.on.square") }
                .buttonStyle(.borderless)
                .help("Duplicate this scenario: the copy opens at once and the original stays as it is")
                .accessibilityLabel("Duplicate this scenario")
            appKindPicker(scenario)
        }
    }

    private func appKindPicker(_ scenario: QAScenario) -> some View {
        Picker("", selection: Binding(get: { scenario.appKind }, set: { value in model.edit { $0.appKind = value } })) {
            Text("Web").tag(QAAppKind.web)
            Text("macOS app").tag(QAAppKind.nativeMacOS)
            Text("HTTP API").tag(QAAppKind.api)
        }
        .pickerStyle(.menu).frame(width: 130).labelsHidden()
        .help("All applications of a scenario are of one type")
    }

    private func summaryRow(_ scenario: QAScenario) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if let summary = QASummary.current(scenario) {
                Text(summary).uiFont(size: 11.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else {
                Text(model.summaryBusy ? "Writing scenario summary…" : "The scenario summary needs an update.")
                    .uiFont(size: 11.5).foregroundColor(palette.textDim)
            }
            Spacer(minLength: 0)
            Button { model.refreshSummary(force: true) } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).disabled(model.summaryBusy)
                .accessibilityLabel("Refresh scenario summary").help("Ask AI to summarize the current scenario")
        }
    }

    private func problemList(_ problems: [QAProblem], of scenario: QAScenario) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                    problemRow(problem, of: scenario)
                }
            }
        } label: {
            Label("\(problems.count) \(problems.count == 1 ? "thing" : "things") to fix before this can run", systemImage: "exclamationmark.triangle.fill")
                .uiFont(size: 11, weight: .medium).foregroundColor(palette.orange)
        }
    }

    private func problemRow(_ problem: QAProblem, of scenario: QAScenario) -> some View {
        Text("• " + problem.message).uiFont(size: 10.5).foregroundColor(palette.text)
            .onTapGesture { if scenario.node(problem.subject) != nil { model.selectedNode = problem.subject } }
    }
}
