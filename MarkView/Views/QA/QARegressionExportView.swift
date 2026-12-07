import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// Sheet for reviewing recorded web steps, resolving missing or ambiguous locators, defining a behavioral
// or approved regional visual expectation, configuring external setup and single-use production approval,
// replaying against the buggy revision, and exporting a standalone Playwright test bundle.

/// Owns the export model for the lifetime of a sheet presentation.
struct QARegressionExportSheet: View {
    @StateObject private var model: QARegressionExportModel
    let onClose: () -> Void

    init(
        finding: QAFinding,
        run: QARunRecord,
        scenario: QAScenario,
        projectRoot: URL?,
        bugFiler: QABugFiler?,
        findingFrameURL: URL?,
        onExported: @escaping (String) -> Void,
        onClose: @escaping () -> Void
    ) {
        _model = StateObject(wrappedValue: QARegressionExportModel(
            finding: finding,
            run: run,
            scenario: scenario,
            projectRoot: projectRoot,
            bugFiler: bugFiler,
            findingFrameURL: findingFrameURL,
            onExported: onExported
        ))
        self.onClose = onClose
    }

    var body: some View {
        QARegressionExportView(model: model, onClose: onClose)
    }
}

struct QARegressionExportView: View {
    private enum PreviewTab: String, CaseIterable, Identifiable {
        case spec
        case readme

        var id: String { rawValue }

        var title: String {
            switch self {
            case .spec: return "Playwright Test"
            case .readme: return "Local & CI Run Instructions"
            }
        }
    }

    @Environment(\.palette) private var palette
    @ObservedObject var model: QARegressionExportModel
    let onClose: () -> Void

    @State private var previewTab: PreviewTab = .spec
    @State private var copiedLabel: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let scopeProblem = model.draft.scopeProblem {
                        scopeBanner(scopeProblem)
                    }
                    stepsSection
                    expectationSection
                    externalSetupSection
                    verificationSection
                    reviewAndExportSection
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 780, idealWidth: 880, minHeight: 620, idealHeight: 740)
        .background(palette.bg)
        .foregroundStyle(palette.text)
        .onDisappear { model.cancel() }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Label("Save as regression test", systemImage: "testtube.2")
                        .uiFont(size: 14, weight: .semibold)
                    targetBadge
                    if let bugID = model.draft.linkedBugID, !bugID.isEmpty {
                        pill(bugID, tint: palette.blue, icon: "ladybug.fill")
                            .help(model.draft.linkedBugPath ?? "Linked bug report")
                    }
                }
                HStack(spacing: 6) {
                    Text(model.draft.finding.title.isEmpty ? model.draft.finding.id : model.draft.finding.title)
                        .uiFont(size: 12, weight: .medium)
                        .lineLimit(2)
                    pill(
                        "\(model.draft.finding.kind.rawValue) · \(model.draft.finding.severity.rawValue)",
                        tint: model.draft.finding.isDefect ? palette.red : palette.orange,
                        icon: nil
                    )
                }
            }
            Spacer(minLength: 8)
            Button("Close") {
                model.cancel()
                onClose()
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close regression export sheet")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(palette.bgSidebar)
    }

    private var targetBadge: some View {
        let kind = model.draft.targetKind
        let tint: Color
        switch kind {
        case .local: tint = palette.green
        case .development: tint = palette.blue
        case .production: tint = palette.orange
        }
        let label = model.draft.targetName.isEmpty ? kind.rawValue : "\(model.draft.targetName) · \(kind.rawValue)"
        return pill(label, tint: tint, icon: kind == .production ? "exclamationmark.shield.fill" : "globe")
    }

    private func scopeBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(palette.orange)
                .uiFont(size: 13)
            VStack(alignment: .leading, spacing: 2) {
                Text("Outside single-user, single-browser web scope")
                    .uiFont(size: 11.5, weight: .semibold)
                    .foregroundColor(palette.orange)
                Text(message)
                    .uiFont(size: 11)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.orange.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.orange.opacity(0.5)))
    }

    // MARK: - Section 1: Target & Recorded Steps

    private var stepsSection: some View {
        sectionCard(title: "1. Target & Recorded Steps", subtitle: "Review recorded browser actions, supply missing locators or test values, and resolve ambiguous targets.") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Target URL (buggy revision for pre-export replay)")
                            .uiFont(size: 10.5, weight: .medium)
                            .foregroundColor(palette.textDim)
                        TextField("https://example.com", text: $model.draft.targetURL)
                            .textFieldStyle(.roundedBorder)
                            .uiFont(size: 11.5, design: .monospaced)
                            .accessibilityLabel("Target URL")
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Target environment")
                            .uiFont(size: 10.5, weight: .medium)
                            .foregroundColor(palette.textDim)
                        Text("\(model.draft.targetName) (\(model.draft.targetKind.rawValue))")
                            .uiFont(size: 11.5, weight: .medium)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.border))
                    }
                }

                HStack {
                    Text("Steps (\(model.draft.steps.count))")
                        .uiFont(size: 11.5, weight: .semibold)
                    Spacer()
                    Button {
                        model.addStep()
                    } label: {
                        Label("Add Step", systemImage: "plus")
                    }
                    .controlSize(.small)
                    .accessibilityLabel("Add regression step")
                }

                if model.draft.steps.isEmpty {
                    Text("No steps recorded yet. Add at least one browser step to reproduce the finding.")
                        .uiFont(size: 11)
                        .foregroundColor(palette.orange)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 5).fill(palette.orange.opacity(0.1)))
                } else {
                    ForEach(Array(model.draft.steps.indices), id: \.self) { index in
                        QARegressionStepCard(
                            index: index,
                            totalCount: model.draft.steps.count,
                            step: model.draft.steps[index],
                            onUpdate: { mutate in model.updateStep(at: index, mutate) },
                            onSelectCandidate: { candidate in model.selectCandidate(candidate, forStepAt: index) },
                            onResolveAmbiguity: { nth in model.resolveAmbiguity(forStepAt: index, nth: nth) },
                            onMoveUp: { model.moveStep(from: index, to: index - 1) },
                            onMoveDown: { model.moveStep(from: index, to: index + 1) },
                            onDelete: { model.removeStep(at: index) }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Section 2: Expected Result

    private var expectationSection: some View {
        sectionCard(title: "2. Expected Result", subtitle: "Define a measurable behavioral/DOM assertion or approve a regional visual reference screenshot.") {
            VStack(alignment: .leading, spacing: 10) {
                Picker(
                    "Expectation Mode",
                    selection: Binding(
                        get: { model.expectationMode },
                        set: { model.setExpectationMode($0) }
                    )
                ) {
                    ForEach(QARegressionExportModel.ExpectationMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Expected result type")

                switch model.draft.expectation {
                case .none:
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(palette.orange)
                            .uiFont(size: 12)
                        Text("This finding stays in the QA feed until you supply a measurable expectation. Choose a behavioral/DOM assertion or approve a reference screenshot of the affected region to unlock verification and export.")
                            .uiFont(size: 11)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(palette.orange.opacity(0.1)))

                case .behavioral(let assertion):
                    behavioralExpectationEditor(assertion)

                case .visual(let visual):
                    visualExpectationEditor(visual)
                }
            }
        }
    }

    private func behavioralExpectationEditor(_ assertion: QABehavioralAssertion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Assertion")
                    .uiFont(size: 11, weight: .medium)
                    .frame(width: 90, alignment: .leading)
                Picker(
                    "Assertion kind",
                    selection: Binding(
                        get: { assertion.kind },
                        set: { kind in model.updateBehavioralAssertion { $0.kind = kind } }
                    )
                ) {
                    ForEach(QABehavioralAssertionKind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .labelsHidden()
                .accessibilityLabel("Behavioral assertion kind")
            }

            if assertion.kind.needsLocator {
                QALocatorEditorView(
                    title: "Assertion target locator",
                    locator: Binding(
                        get: { assertion.locator },
                        set: { updated in model.updateBehavioralAssertion { $0.locator = updated } }
                    )
                )
            }

            if assertion.kind.needsAttributeName {
                HStack(spacing: 10) {
                    Text("Attribute name")
                        .uiFont(size: 11, weight: .medium)
                        .frame(width: 90, alignment: .leading)
                    TextField(
                        "aria-expanded, data-state, href…",
                        text: Binding(
                            get: { assertion.attributeName },
                            set: { text in model.updateBehavioralAssertion { $0.attributeName = text } }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .uiFont(size: 11.5, design: .monospaced)
                    .accessibilityLabel("Expected attribute name")
                }
            }

            if assertion.kind.needsExpectedValue {
                HStack(spacing: 10) {
                    Text("Expected value")
                        .uiFont(size: 11, weight: .medium)
                        .frame(width: 90, alignment: .leading)
                    TextField(
                        assertion.kind == .hasCount ? "1" : "Expected text, value, title, or URL",
                        text: Binding(
                            get: { assertion.expectedValue },
                            set: { text in model.updateBehavioralAssertion { $0.expectedValue = text } }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .uiFont(size: 11.5)
                    .accessibilityLabel("Expected assertion value")
                }
            }

            problemList(assertion.problems)
        }
    }

    private func visualExpectationEditor(_ visual: QAVisualExpectation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                referencePreviewBox(visual)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            chooseReferenceImage()
                        } label: {
                            Label("Choose Reference Image…", systemImage: "photo")
                        }
                        .accessibilityLabel("Choose reference image")

                        if model.findingFrameURL != nil,
                           case .clip(let x, let y, let width, let height) = visual.region {
                            Button("Crop Finding Frame") {
                                model.cropFindingFrameAsReference(x: x, y: y, width: width, height: height)
                            }
                            .controlSize(.small)
                            .help("Crops the clip region from the run screenshot. You must still review and explicitly approve it as the expected appearance.")
                        }
                    }

                    if !visual.sourceImagePath.isEmpty {
                        Text("Source: \(visual.sourceImagePath)")
                            .uiFont(size: 10, design: .monospaced)
                            .foregroundColor(palette.textDim)
                            .lineLimit(2)
                    }

                    Toggle(
                        isOn: Binding(
                            get: { visual.approved },
                            set: { model.setVisualReferenceApproved($0) }
                        )
                    ) {
                        Text("I approve this reference image as showing the expected appearance of the affected region")
                            .uiFont(size: 11, weight: .medium)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .toggleStyle(.checkbox)
                    .disabled(visual.referenceImagePNG == nil || visual.referenceImagePNG?.isEmpty == true)
                    .accessibilityLabel("Approve reference image")
                }
            }

            Divider()

            visualRegionEditor(visual)

            Divider()

            visualRenderingEditor(visual)

            Divider()

            visualToleranceEditor(visual)

            problemList(visual.problems)
        }
    }

    private func referencePreviewBox(_ visual: QAVisualExpectation) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(palette.bgInput)
                if let png = visual.referenceImagePNG, let image = NSImage(data: png) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(4)
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: "photo.badge.plus")
                            .uiFont(size: 18)
                            .foregroundColor(palette.textDim)
                        Text("No reference image")
                            .uiFont(size: 10)
                            .foregroundColor(palette.textDim)
                    }
                }
            }
            .frame(width: 200, height: 116)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(visual.approved ? palette.green : palette.border))

            if let png = visual.referenceImagePNG, let size = QAVisualDiff.imageSize(of: png) {
                Text("\(size.width) × \(size.height) px · \(visual.approved ? "Approved" : "Awaiting approval")")
                    .uiFont(size: 10)
                    .foregroundColor(visual.approved ? palette.green : palette.orange)
            }
        }
    }

    private func visualRegionEditor(_ visual: QAVisualExpectation) -> some View {
        let isElement: Bool
        if case .element = visual.region { isElement = true } else { isElement = false }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Capture region")
                    .uiFont(size: 11, weight: .semibold)
                Picker(
                    "Capture region kind",
                    selection: Binding(
                        get: { isElement },
                        set: { chooseElement in
                            model.updateVisualExpectation { item in
                                if chooseElement {
                                    if case .clip = item.region {
                                        item.region = .element(QALocatorSpec())
                                    }
                                } else {
                                    if case .element = item.region {
                                        item.region = .clip(x: 0, y: 0, width: 400, height: 120)
                                    }
                                }
                            }
                        }
                    )
                ) {
                    Text("Element locator").tag(true)
                    Text("Clip rect").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }

            switch visual.region {
            case .element(let locator):
                QALocatorEditorView(
                    title: "Region element locator",
                    locator: Binding(
                        get: { locator },
                        set: { updated in model.updateVisualExpectation { $0.region = .element(updated) } }
                    )
                )

            case .clip(let x, let y, let width, let height):
                HStack(spacing: 10) {
                    intField(
                        "X",
                        value: Binding(
                            get: { x },
                            set: { val in model.updateVisualExpectation { $0.region = .clip(x: max(0, val), y: y, width: width, height: height) } }
                        )
                    )
                    intField(
                        "Y",
                        value: Binding(
                            get: { y },
                            set: { val in model.updateVisualExpectation { $0.region = .clip(x: x, y: max(0, val), width: width, height: height) } }
                        )
                    )
                    intField(
                        "Width",
                        value: Binding(
                            get: { width },
                            set: { val in model.updateVisualExpectation { $0.region = .clip(x: x, y: y, width: max(1, val), height: height) } }
                        )
                    )
                    intField(
                        "Height",
                        value: Binding(
                            get: { height },
                            set: { val in model.updateVisualExpectation { $0.region = .clip(x: x, y: y, width: width, height: max(1, val)) } }
                        )
                    )
                }
            }
        }
    }

    private func visualRenderingEditor(_ visual: QAVisualExpectation) -> some View {
        let r = visual.rendering
        return VStack(alignment: .leading, spacing: 8) {
            Text("Deterministic rendering settings (applied identically locally and in CI)")
                .uiFont(size: 11, weight: .semibold)
            HStack(spacing: 10) {
                intField(
                    "Viewport W",
                    value: Binding(
                        get: { r.viewportWidth },
                        set: { val in model.updateVisualExpectation { $0.rendering.viewportWidth = val } }
                    )
                )
                intField(
                    "Viewport H",
                    value: Binding(
                        get: { r.viewportHeight },
                        set: { val in model.updateVisualExpectation { $0.rendering.viewportHeight = val } }
                    )
                )
                doubleField(
                    "Scale",
                    value: Binding(
                        get: { r.deviceScaleFactor },
                        set: { val in model.updateVisualExpectation { $0.rendering.deviceScaleFactor = val } }
                    )
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Color scheme").uiFont(size: 10).foregroundColor(palette.textDim)
                    Picker(
                        "Color scheme",
                        selection: Binding(
                            get: { r.colorScheme },
                            set: { val in model.updateVisualExpectation { $0.rendering.colorScheme = val } }
                        )
                    ) {
                        Text("light").tag("light")
                        Text("dark").tag("dark")
                    }
                    .labelsHidden()
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reduced motion").uiFont(size: 10).foregroundColor(palette.textDim)
                    Picker(
                        "Reduced motion",
                        selection: Binding(
                            get: { r.reducedMotion },
                            set: { val in model.updateVisualExpectation { $0.rendering.reducedMotion = val } }
                        )
                    ) {
                        Text("reduce").tag("reduce")
                        Text("no-preference").tag("no-preference")
                    }
                    .labelsHidden()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Animations").uiFont(size: 10).foregroundColor(palette.textDim)
                    Picker(
                        "Animations",
                        selection: Binding(
                            get: { r.animations },
                            set: { val in model.updateVisualExpectation { $0.rendering.animations = val } }
                        )
                    ) {
                        Text("disabled").tag("disabled")
                        Text("allow").tag("allow")
                    }
                    .labelsHidden()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Locale").uiFont(size: 10).foregroundColor(palette.textDim)
                    TextField(
                        "en-US",
                        text: Binding(
                            get: { r.locale },
                            set: { val in model.updateVisualExpectation { $0.rendering.locale = val } }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .uiFont(size: 11, design: .monospaced)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Timezone").uiFont(size: 10).foregroundColor(palette.textDim)
                    TextField(
                        "UTC",
                        text: Binding(
                            get: { r.timezoneId },
                            set: { val in model.updateVisualExpectation { $0.rendering.timezoneId = val } }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .uiFont(size: 11, design: .monospaced)
                }
            }
        }
    }

    private func visualToleranceEditor(_ visual: QAVisualExpectation) -> some View {
        let t = visual.tolerance
        return VStack(alignment: .leading, spacing: 8) {
            Text("Allowed visual difference")
                .uiFont(size: 11, weight: .semibold)
            HStack(spacing: 10) {
                doubleField(
                    "Max diff ratio (0–1)",
                    value: Binding(
                        get: { t.maxDiffPixelRatio },
                        set: { val in model.updateVisualExpectation { $0.tolerance.maxDiffPixelRatio = val } }
                    )
                )
                optionalIntField(
                    "Max diff pixels (optional)",
                    value: Binding(
                        get: { t.maxDiffPixels },
                        set: { val in model.updateVisualExpectation { $0.tolerance.maxDiffPixels = val } }
                    )
                )
                doubleField(
                    "Channel threshold (0–1)",
                    value: Binding(
                        get: { t.threshold },
                        set: { val in model.updateVisualExpectation { $0.tolerance.threshold = val } }
                    )
                )
            }
        }
    }

    // MARK: - Section 3: External State Setup

    private var externalSetupSection: some View {
        sectionCard(title: "3. External State Setup", subtitle: "Non-interactive command run before the first browser step when the scenario depends on state prepared outside the browser.") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Requires state prepared outside the browser", isOn: $model.draft.setup.required)
                    .toggleStyle(.checkbox)

                if model.draft.setup.required {
                    let maintainer = model.draft.setup.maintainer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? QAExternalSetup.defaultMaintainer
                        : model.draft.setup.maintainer
                    HStack(spacing: 6) {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .foregroundColor(palette.blue)
                            .uiFont(size: 10.5)
                        Text("Maintained by: \(maintainer)")
                            .uiFont(size: 11, weight: .semibold)
                            .foregroundColor(palette.blue)
                    }

                    if !model.draft.setup.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Detected dependency: \(model.draft.setup.reason)")
                            .uiFont(size: 10.5)
                            .foregroundColor(palette.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Non-interactive setup command")
                            .uiFont(size: 10.5, weight: .medium)
                            .foregroundColor(palette.textDim)
                        TextField("e.g. ./scripts/seed-qa-fixture.sh", text: $model.draft.setup.command)
                            .textFieldStyle(.roundedBorder)
                            .uiFont(size: 11.5, design: .monospaced)
                            .accessibilityLabel("Non-interactive setup command")
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Working directory (relative to repository root)")
                            .uiFont(size: 10.5, weight: .medium)
                            .foregroundColor(palette.textDim)
                        TextField(".", text: $model.draft.setup.workingDirectory)
                            .textFieldStyle(.roundedBorder)
                            .uiFont(size: 11.5, design: .monospaced)
                            .frame(maxWidth: 280)
                            .accessibilityLabel("Setup working directory")
                    }

                    Toggle("Setup command changes production data", isOn: $model.draft.setup.changesProductionData)
                        .toggleStyle(.checkbox)

                    if model.draft.setup.changesProductionData {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Production data changes summary")
                                .uiFont(size: 10.5, weight: .medium)
                                .foregroundColor(palette.textDim)
                            TextField("Describe the production data modified by setup", text: $model.draft.setup.productionChangeSummary)
                                .textFieldStyle(.roundedBorder)
                                .uiFont(size: 11.5)
                        }
                    }

                    problemList(model.draft.setup.problems)
                }
            }
        }
    }

    // MARK: - Section 4: Pre-Export Verification

    private var verificationSection: some View {
        sectionCard(title: "4. Pre-Export Verification (Buggy Revision)", subtitle: "Replay the completed scenario against the buggy revision. Export unlocks only after replay reaches and fails at the expected check.") {
            VStack(alignment: .leading, spacing: 10) {
                problemList(model.draft.replayBlockingReasons)

                if !model.requiredEnvVars.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Credential environment variables for this replay")
                            .uiFont(size: 11, weight: .semibold)
                        Text("Used in memory only for this pre-export replay — never saved or written to exported Playwright files.")
                            .uiFont(size: 10.5)
                            .foregroundColor(palette.textDim)
                        ForEach(model.requiredEnvVars, id: \.self) { envName in
                            HStack(spacing: 8) {
                                Text(envName)
                                    .uiFont(size: 11, weight: .medium, design: .monospaced)
                                    .frame(width: 180, alignment: .leading)
                                SecureField(
                                    "Enter \(envName) for local replay",
                                    text: Binding(
                                        get: { model.replayEnvValues[envName] ?? "" },
                                        set: { model.replayEnvValues[envName] = $0 }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .uiFont(size: 11.5)
                                .accessibilityLabel("Value for environment variable \(envName)")
                            }
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border))
                }

                if model.draft.requiresProductionApproval {
                    productionApprovalBox
                }

                HStack(spacing: 10) {
                    Button {
                        model.startReplay()
                    } label: {
                        Label("Replay on buggy revision", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canStartReplay)
                    .accessibilityLabel("Replay on buggy revision")

                    if model.isReplaying {
                        Button("Cancel") {
                            model.stopReplay()
                        }
                        .accessibilityLabel("Cancel replay")
                        ProgressView().controlSize(.small)
                        Text(model.replayProgress)
                            .uiFont(size: 11)
                            .foregroundColor(palette.textDim)
                            .lineLimit(2)
                    } else if model.draft.canReplay && model.draft.requiresProductionApproval && !model.productionConfirmedForPendingRun {
                        Text("Confirm production changes for this run above to enable replay.")
                            .uiFont(size: 10.5)
                            .foregroundColor(palette.orange)
                    }
                }

                if let verification = model.draft.verification {
                    verificationBanner(verification)
                }
            }
        }
    }

    private var productionApprovalBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundColor(palette.orange)
                    .uiFont(size: 12)
                Text("Per-run production change approval required")
                    .uiFont(size: 11.5, weight: .semibold)
                    .foregroundColor(palette.orange)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Pending Run ID: \(model.pendingProductionRunID)")
                    .uiFont(size: 10.5, design: .monospaced)
                Text("Production Target: \(model.draft.targetURL)")
                    .uiFont(size: 10.5, design: .monospaced)
            }
            Text("Intended production changes:")
                .uiFont(size: 10.5, weight: .semibold)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(model.draft.intendedProductionChanges) { change in
                    HStack(alignment: .top, spacing: 6) {
                        Text(change.phase == .setup ? "[Setup]" : "[Browser]")
                            .uiFont(size: 10, weight: .semibold, design: .monospaced)
                            .foregroundColor(palette.orange)
                        Text(change.summary)
                            .uiFont(size: 10.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Toggle(isOn: $model.productionConfirmedForPendingRun) {
                Text("I confirm this production target and intended changes for this single run (\(String(model.pendingProductionRunID.prefix(8))))")
                    .uiFont(size: 11, weight: .medium)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.checkbox)
            .disabled(model.isReplaying)
            .accessibilityLabel("Confirm production target and intended changes for this run")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.orange.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.orange.opacity(0.55)))
    }

    private func verificationBanner(_ verification: QARegressionVerification) -> some View {
        let verified = model.draft.isVerifiedForCurrentDraft
        let stale = verification.fingerprint != model.draft.fingerprint
        let tint: Color = verified ? palette.green : (stale ? palette.orange : palette.red)
        let icon: String = verified ? "checkmark.seal.fill" : (stale ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
        let title: String
        if verified {
            title = "Verified on buggy revision — export unlocked"
        } else if stale {
            title = "Edited after verification — replay again before exporting"
        } else {
            title = "Verification did not unlock export"
        }

        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundColor(tint)
                .uiFont(size: 13)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .uiFont(size: 11.5, weight: .semibold)
                    .foregroundColor(tint)
                Text(verification.outcome.summary)
                    .uiFont(size: 11)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Backend: \(verification.backendName) · \(verification.verifiedAt.formatted(date: .omitted, time: .standard))")
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(tint.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(tint.opacity(0.45)))
    }

    // MARK: - Section 5: Review & Export

    private var reviewAndExportSection: some View {
        let preview = model.previewBundle
        let previewText: String = {
            guard let preview else { return "// Preview unavailable." }
            switch previewTab {
            case .spec:
                return preview.files.first(where: { $0.relativePath == preview.specFileName })?.text ?? ""
            case .readme:
                return preview.files.first(where: { $0.relativePath == QARegressionExporter.readmeFileName })?.text ?? ""
            }
        }()

        return sectionCard(title: "5. Review & Export", subtitle: "Inspect the generated Playwright test and local/CI instructions before exporting into your repository.") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Preview", selection: $previewTab) {
                    ForEach(PreviewTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)

                ScrollView([.horizontal, .vertical]) {
                    Text(previewText)
                        .uiFont(size: 11, design: .monospaced)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(minHeight: 170, maxHeight: 240)
                .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Export folder (relative to project root)")
                        .uiFont(size: 10.5, weight: .medium)
                        .foregroundColor(palette.textDim)
                    TextField("tests/qa-regression/my-finding", text: $model.draft.exportRelativeDirectory)
                        .textFieldStyle(.roundedBorder)
                        .uiFont(size: 11.5, design: .monospaced)
                        .accessibilityLabel("Export folder path")
                }

                if !model.draft.canExport {
                    problemList(model.draft.exportBlockingReasons)
                }

                if let exportError = model.exportError {
                    Text(exportError)
                        .uiFont(size: 11)
                        .foregroundColor(palette.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    Button {
                        model.exportTest()
                    } label: {
                        Label("Export Playwright Test", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.draft.canExport || model.projectRoot == nil || model.isReplaying)
                    .accessibilityLabel("Export Playwright Test")

                    if model.projectRoot == nil {
                        Text("Open a project folder to export files.")
                            .uiFont(size: 10.5)
                            .foregroundColor(palette.orange)
                    }
                }

                if let exportedURL = model.exportedSpecURL, let bundle = model.exportedBundle {
                    exportSuccessBanner(specURL: exportedURL, bundle: bundle)
                }
            }
        }
    }

    private func exportSuccessBanner(specURL: URL, bundle: QARegressionExportBundle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(palette.green)
                    .uiFont(size: 13)
                Text("Exported to \(model.exportedSpecRelativePath ?? specURL.path)")
                    .uiFont(size: 11.5, weight: .semibold)
                    .foregroundColor(palette.green)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([specURL])
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }
                .controlSize(.small)
                .accessibilityLabel("Reveal exported test in Finder")
            }

            commandRow(label: "Local command", command: bundle.localRunCommand)
            commandRow(label: "CI command", command: bundle.ciRunCommand)

            if let copiedLabel {
                Text("Copied \(copiedLabel) to clipboard.")
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.green.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.green.opacity(0.45)))
    }

    private func commandRow(label: String, command: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                    .uiFont(size: 10, weight: .semibold)
                    .foregroundColor(palette.textDim)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    copiedLabel = label.lowercased()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .uiFont(size: 10)
                .accessibilityLabel("Copy \(label)")
            }
            Text(command)
                .uiFont(size: 10.5, design: .monospaced)
                .textSelection(.enabled)
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 4).fill(palette.bgInput))
        }
    }

    // MARK: - File Chooser (View-only AppKit panel)

    private func chooseReferenceImage() {
        let panel = NSOpenPanel()
        panel.title = "Choose Visual Reference Screenshot"
        panel.message = "Select a PNG or JPEG showing the expected appearance of the affected region."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg]
        if let root = model.projectRoot {
            panel.directoryURL = root
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url) else { return }
        model.setVisualReferenceImage(data, sourcePath: url.path)
    }

    // MARK: - Reusable Layout Helpers

    private func sectionCard<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).uiFont(size: 12.5, weight: .semibold)
                Text(subtitle).uiFont(size: 10.5).foregroundColor(palette.textDim)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(palette.bgSidebar))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border))
    }

    @ViewBuilder
    private func problemList(_ problems: [String]) -> some View {
        if !problems.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(problems.enumerated()), id: \.offset) { item in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundColor(palette.orange)
                            .uiFont(size: 10.5)
                        Text(item.element)
                            .uiFont(size: 10.5)
                            .foregroundColor(palette.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func pill(_ text: String, tint: Color, icon: String?) -> some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).uiFont(size: 9.5)
            }
            Text(text).uiFont(size: 10, weight: .semibold)
        }
        .foregroundColor(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(tint.opacity(0.15)))
        .overlay(Capsule().stroke(tint.opacity(0.4)))
    }

    private func intField(_ label: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).uiFont(size: 10).foregroundColor(palette.textDim)
            TextField(
                label,
                text: Binding(
                    get: { String(value.wrappedValue) },
                    set: { raw in
                        if let parsed = Int(raw.trimmingCharacters(in: .whitespaces)) {
                            value.wrappedValue = parsed
                        }
                    }
                )
            )
            .textFieldStyle(.roundedBorder)
            .uiFont(size: 11, design: .monospaced)
        }
    }

    private func optionalIntField(_ label: String, value: Binding<Int?>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).uiFont(size: 10).foregroundColor(palette.textDim)
            TextField(
                "None",
                text: Binding(
                    get: { value.wrappedValue.map(String.init) ?? "" },
                    set: { raw in
                        let trimmed = raw.trimmingCharacters(in: .whitespaces)
                        if trimmed.isEmpty {
                            value.wrappedValue = nil
                        } else if let parsed = Int(trimmed) {
                            value.wrappedValue = max(0, parsed)
                        }
                    }
                )
            )
            .textFieldStyle(.roundedBorder)
            .uiFont(size: 11, design: .monospaced)
        }
    }

    private func doubleField(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).uiFont(size: 10).foregroundColor(palette.textDim)
            TextField(
                label,
                text: Binding(
                    get: { String(value.wrappedValue) },
                    set: { raw in
                        if let parsed = Double(raw.trimmingCharacters(in: .whitespaces)), parsed.isFinite {
                            value.wrappedValue = parsed
                        }
                    }
                )
            )
            .textFieldStyle(.roundedBorder)
            .uiFont(size: 11, design: .monospaced)
        }
    }
}

// MARK: - Step Editor Card

private struct QARegressionStepCard: View {
    private static let webActionKinds: [QAActionKind] = [
        .navigate, .click, .fill, .select, .key, .scroll, .wait
    ]

    @Environment(\.palette) private var palette
    let index: Int
    let totalCount: Int
    let step: QARecordedStep
    let onUpdate: ((inout QARecordedStep) -> Void) -> Void
    let onSelectCandidate: (QALocatorCandidate) -> Void
    let onResolveAmbiguity: (Int?) -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    @State private var disambiguationIndexText: String = "0"

    private var availableKinds: [QAActionKind] {
        Self.webActionKinds.contains(step.kind) ? Self.webActionKinds : Self.webActionKinds + [step.kind]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerRow
            statusBadges
            if step.needsLocator {
                locatorControls
            }
            valueControls
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bg))
        .overlay(
            RoundedRectangle(cornerRadius: 6).stroke(
                step.isIncomplete ? palette.red.opacity(0.6) : (step.isAmbiguous ? palette.orange.opacity(0.7) : palette.border)
            )
        )
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text("Step \(index + 1)")
                .uiFont(size: 11, weight: .semibold, design: .monospaced)
                .foregroundColor(palette.textDim)
                .frame(width: 52, alignment: .leading)

            TextField(
                "Step description",
                text: Binding(
                    get: { step.description },
                    set: { text in onUpdate { $0.description = text } }
                )
            )
            .textFieldStyle(.roundedBorder)
            .uiFont(size: 11)
            .accessibilityLabel("Step \(index + 1) description")

            Picker(
                "Action",
                selection: Binding(
                    get: { step.kind },
                    set: { kind in
                        onUpdate { item in
                            item.kind = kind
                            if item.needsLocator && item.locator == nil {
                                item.locator = QALocatorSpec()
                            }
                        }
                    }
                )
            ) {
                ForEach(availableKinds, id: \.self) { kind in
                    Text(actionKindTitle(kind)).tag(kind)
                }
            }
            .labelsHidden()
            .frame(width: 112)
            .accessibilityLabel("Step \(index + 1) action kind")

            Picker(
                "Data change",
                selection: Binding(
                    get: { step.changesData },
                    set: { change in onUpdate { $0.changesData = change } }
                )
            ) {
                Text("No write").tag(QADataChange.no)
                Text("Changes data").tag(QADataChange.yes)
                Text("Unknown write").tag(QADataChange.unknown)
            }
            .labelsHidden()
            .frame(width: 118)
            .accessibilityLabel("Step \(index + 1) data change classification")

            HStack(spacing: 2) {
                Button(action: onMoveUp) {
                    Image(systemName: "chevron.up").uiFont(size: 10)
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)
                .accessibilityLabel("Move step \(index + 1) up")
                .help("Move step up")

                Button(action: onMoveDown) {
                    Image(systemName: "chevron.down").uiFont(size: 10)
                }
                .buttonStyle(.borderless)
                .disabled(index >= totalCount - 1)
                .accessibilityLabel("Move step \(index + 1) down")
                .help("Move step down")

                Button(action: onDelete) {
                    Image(systemName: "trash").uiFont(size: 10.5).foregroundColor(palette.textDim)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Delete step \(index + 1)")
                .help("Delete step")
            }
        }
    }

    @ViewBuilder
    private var statusBadges: some View {
        let missing = step.missingFields
        if !missing.isEmpty || step.isAmbiguous {
            VStack(alignment: .leading, spacing: 6) {
                if !missing.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(missing, id: \.self) { field in
                            Label(field.label, systemImage: "exclamationmark.circle.fill")
                                .uiFont(size: 10, weight: .semibold)
                                .foregroundColor(palette.red)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(palette.red.opacity(0.14)))
                        }
                    }
                }
                if step.isAmbiguous {
                    ambiguityBanner
                }
            }
        }
    }

    private var ambiguityBanner: some View {
        let count = step.locator?.matchCount ?? 0
        let candidates = step.locator?.candidates ?? []
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(palette.orange)
                    .uiFont(size: 11)
                Text("Matches \(count) elements — review & resolve")
                    .uiFont(size: 10.5, weight: .semibold)
                    .foregroundColor(palette.orange)
                Spacer(minLength: 0)
                if !candidates.isEmpty {
                    Menu("Recorded candidates (\(candidates.count))") {
                        ForEach(candidates) { candidate in
                            Button(candidate.summary) {
                                onSelectCandidate(candidate)
                            }
                        }
                    }
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Text("Disambiguate with index (optional):")
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
                TextField("0", text: $disambiguationIndexText)
                    .textFieldStyle(.roundedBorder)
                    .uiFont(size: 10.5, design: .monospaced)
                    .frame(width: 50)
                    .accessibilityLabel("Disambiguation element index")
                Button("Use index & resolve") {
                    let parsed = Int(disambiguationIndexText.trimmingCharacters(in: .whitespaces)) ?? 0
                    onResolveAmbiguity(max(0, parsed))
                }
                .controlSize(.small)
                Button("Mark target resolved") {
                    onResolveAmbiguity(nil)
                }
                .controlSize(.small)
                .help("Mark this target resolved after refining the locator to match uniquely")
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 5).fill(palette.orange.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.orange.opacity(0.45)))
    }

    private var locatorControls: some View {
        let candidates = step.locator?.candidates ?? []
        return VStack(alignment: .leading, spacing: 6) {
            if !candidates.isEmpty && !step.isAmbiguous {
                HStack {
                    Text("Recorded locator alternatives:")
                        .uiFont(size: 10)
                        .foregroundColor(palette.textDim)
                    Menu("Choose recorded candidate (\(candidates.count))") {
                        ForEach(candidates) { candidate in
                            Button(candidate.summary) {
                                onSelectCandidate(candidate)
                            }
                        }
                    }
                    .controlSize(.small)
                    Spacer()
                }
            }

            QALocatorEditorView(
                title: "Target locator",
                locator: Binding(
                    get: { step.locator ?? QALocatorSpec() },
                    set: { updated in onUpdate { $0.locator = updated } }
                )
            )
        }
    }

    @ViewBuilder
    private var valueControls: some View {
        switch step.kind {
        case .fill:
            fillValueControls
        case .navigate:
            HStack(spacing: 8) {
                Text("URL")
                    .uiFont(size: 10.5, weight: .medium)
                    .foregroundColor(palette.textDim)
                    .frame(width: 52, alignment: .leading)
                TextField(
                    "https://example.com/path or /path",
                    text: Binding(
                        get: { step.value },
                        set: { text in onUpdate { $0.value = text } }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11, design: .monospaced)
            }
        case .select:
            HStack(spacing: 8) {
                Text("Option")
                    .uiFont(size: 10.5, weight: .medium)
                    .foregroundColor(palette.textDim)
                    .frame(width: 52, alignment: .leading)
                TextField(
                    "Option label or value",
                    text: Binding(
                        get: { step.value },
                        set: { text in onUpdate { $0.value = text } }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11)
            }
        case .key:
            HStack(spacing: 8) {
                Text("Key")
                    .uiFont(size: 10.5, weight: .medium)
                    .foregroundColor(palette.textDim)
                    .frame(width: 52, alignment: .leading)
                TextField(
                    "Enter, Tab, Escape…",
                    text: Binding(
                        get: { step.value },
                        set: { text in onUpdate { $0.value = text } }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11, design: .monospaced)
            }
        case .scroll:
            HStack(spacing: 8) {
                Text("Scroll")
                    .uiFont(size: 10.5, weight: .medium)
                    .foregroundColor(palette.textDim)
                    .frame(width: 52, alignment: .leading)
                Picker(
                    "Direction",
                    selection: Binding(
                        get: { step.direction.lowercased() == "up" ? "up" : "down" },
                        set: { dir in onUpdate { $0.direction = dir } }
                    )
                ) {
                    Text("Down").tag("down")
                    Text("Up").tag("up")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 130)
            }
        case .wait:
            HStack(spacing: 8) {
                Text("Wait ms")
                    .uiFont(size: 10.5, weight: .medium)
                    .foregroundColor(palette.textDim)
                    .frame(width: 52, alignment: .leading)
                TextField(
                    "500",
                    text: Binding(
                        get: { String(step.amount) },
                        set: { raw in
                            if let parsed = Int(raw.trimmingCharacters(in: .whitespaces)) {
                                onUpdate { $0.amount = max(0, parsed) }
                            }
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11, design: .monospaced)
                .frame(width: 90)
            }
        case .click:
            if step.valueKind == .fileUpload {
                Text("Uploads built-in test image (\(QATestImage.fileName)).")
                    .uiFont(size: 10.5)
                    .foregroundColor(palette.textDim)
            }
        case .inspect, .http:
            Text("Non-browser action (\(step.kind.rawValue)) is skipped in Playwright replay.")
                .uiFont(size: 10.5)
                .foregroundColor(palette.orange)
        }
    }

    private var fillValueControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Input")
                    .uiFont(size: 10.5, weight: .medium)
                    .foregroundColor(palette.textDim)
                    .frame(width: 52, alignment: .leading)
                Picker(
                    "Value mode",
                    selection: Binding(
                        get: { step.valueKind },
                        set: { kind in
                            onUpdate { item in
                                item.valueKind = kind
                                if kind == .envVar {
                                    item.value = ""
                                    if (item.envVarName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        item.envVarName = QASecretGuard.suggestedEnvVarName(forField: item.locator?.value)
                                    }
                                }
                            }
                        }
                    )
                ) {
                    Text("Plain").tag(QARecordedValueKind.plain)
                    Text("Environment Variable").tag(QARecordedValueKind.envVar)
                    if step.valueKind == .fileUpload {
                        Text("File Upload").tag(QARecordedValueKind.fileUpload)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)

                if step.valueKind == .envVar {
                    let varName = (step.envVarName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    Text("process.env.\(varName.isEmpty ? "QA_SECRET" : varName)")
                        .uiFont(size: 10.5, design: .monospaced)
                        .foregroundColor(palette.blue)
                }
            }

            switch step.valueKind {
            case .plain:
                TextField(
                    "Plain test input value",
                    text: Binding(
                        get: { step.value },
                        set: { text in onUpdate { $0.value = text } }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11)
                .accessibilityLabel("Step \(index + 1) input value")

                let leaks = QASecretGuard.detectLeakedSecrets(in: step.value)
                if !leaks.isEmpty {
                    Text("Possible secret detected (\(leaks.joined(separator: ", "))) — switch to Environment Variable so credentials stay out of the exported test.")
                        .uiFont(size: 10)
                        .foregroundColor(palette.red)
                }

            case .envVar:
                HStack(spacing: 8) {
                    TextField(
                        "QA_PASSWORD",
                        text: Binding(
                            get: { step.envVarName ?? "" },
                            set: { text in onUpdate { $0.envVarName = text.uppercased() } }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .uiFont(size: 11, design: .monospaced)
                    .frame(maxWidth: 240)
                    .accessibilityLabel("Step \(index + 1) environment variable name")

                    Text("Secret value stays out of generated files; supply it in memory below or via CI secrets.")
                        .uiFont(size: 10)
                        .foregroundColor(palette.textDim)
                }

            case .fileUpload:
                Text("Uploads bundled PNG test image (\(QATestImage.fileName)).")
                    .uiFont(size: 10.5)
                    .foregroundColor(palette.textDim)
            }
        }
    }

    private func actionKindTitle(_ kind: QAActionKind) -> String {
        switch kind {
        case .navigate: return "Navigate"
        case .click: return "Click"
        case .fill: return "Fill"
        case .select: return "Select"
        case .key: return "Press Key"
        case .scroll: return "Scroll"
        case .wait: return "Wait"
        case .inspect: return "Inspect"
        case .http: return "HTTP"
        }
    }
}

// MARK: - Inline Locator Editor

private struct QALocatorEditorView: View {
    @Environment(\.palette) private var palette
    let title: String
    @Binding var locator: QALocatorSpec

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .uiFont(size: 10, weight: .semibold)
                    .foregroundColor(palette.textDim)
                Spacer(minLength: 0)
                if !locator.isEmpty {
                    Text(locator.playwrightExpression())
                        .uiFont(size: 10, design: .monospaced)
                        .foregroundColor(palette.textDim)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            HStack(spacing: 8) {
                Picker("Strategy", selection: $locator.strategy) {
                    ForEach(QALocatorStrategy.allCases, id: \.self) { strategy in
                        Text(strategy.title).tag(strategy)
                    }
                }
                .labelsHidden()
                .frame(width: 168)
                .accessibilityLabel("\(title) strategy")

                if locator.strategy == .role {
                    TextField("Role (button, textbox…)", text: $locator.role)
                        .textFieldStyle(.roundedBorder)
                        .uiFont(size: 11, design: .monospaced)
                        .frame(width: 140)
                        .accessibilityLabel("\(title) ARIA role")
                    TextField("Accessible name", text: $locator.value)
                        .textFieldStyle(.roundedBorder)
                        .uiFont(size: 11)
                        .accessibilityLabel("\(title) accessible name")
                } else if locator.strategy == .testId {
                    TextField("Test ID value", text: $locator.value)
                        .textFieldStyle(.roundedBorder)
                        .uiFont(size: 11, design: .monospaced)
                        .accessibilityLabel("\(title) test ID value")
                    TextField("data-testid", text: $locator.attribute)
                        .textFieldStyle(.roundedBorder)
                        .uiFont(size: 10.5, design: .monospaced)
                        .frame(width: 115)
                        .accessibilityLabel("\(title) test ID attribute")
                } else {
                    TextField(valuePlaceholder, text: $locator.value)
                        .textFieldStyle(.roundedBorder)
                        .uiFont(size: 11, design: locator.strategy == .css ? .monospaced : .default)
                        .accessibilityLabel("\(title) value")
                }
            }

            HStack(spacing: 12) {
                if locator.strategy != .testId && locator.strategy != .css {
                    Toggle("Exact match", isOn: $locator.exact)
                        .toggleStyle(.checkbox)
                        .uiFont(size: 10.5)
                }

                HStack(spacing: 4) {
                    Text("nth:")
                        .uiFont(size: 10)
                        .foregroundColor(palette.textDim)
                    TextField(
                        "none",
                        text: Binding(
                            get: { locator.nth.map(String.init) ?? "" },
                            set: { raw in
                                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                                if trimmed.isEmpty {
                                    locator.nth = nil
                                } else if let parsed = Int(trimmed) {
                                    locator.nth = max(0, parsed)
                                }
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .uiFont(size: 10.5, design: .monospaced)
                    .frame(width: 54)
                    .accessibilityLabel("\(title) optional nth index")
                }

                HStack(spacing: 4) {
                    Text("iframe:")
                        .uiFont(size: 10)
                        .foregroundColor(palette.textDim)
                    TextField(
                        "optional CSS selector",
                        text: Binding(
                            get: { locator.frameSelector ?? "" },
                            set: { raw in
                                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                                locator.frameSelector = trimmed.isEmpty ? nil : trimmed
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .uiFont(size: 10.5, design: .monospaced)
                    .frame(maxWidth: 180)
                    .accessibilityLabel("\(title) optional iframe selector")
                }
                Spacer(minLength: 0)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput.opacity(0.6)))
    }

    private var valuePlaceholder: String {
        switch locator.strategy {
        case .label: return "Control label text"
        case .placeholder: return "Input placeholder text"
        case .text: return "Visible element text"
        case .css: return "CSS selector (e.g. #checkout-submit)"
        case .testId, .role: return "Value"
        }
    }
}
