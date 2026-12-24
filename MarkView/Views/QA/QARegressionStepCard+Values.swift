import SwiftUI

extension QARegressionStepCard {
    @ViewBuilder
    var valueControls: some View {
        switch step.kind {
        case .fill:
            fillValueControls
        case .navigate:
            textValueRow("URL", placeholder: "https://example.com/path or /path", design: .monospaced)
        case .select:
            textValueRow("Option", placeholder: "Option label or value")
        case .key:
            textValueRow("Key", placeholder: "Enter, Tab, Escape…", design: .monospaced)
        case .scroll:
            scrollRow
        case .wait:
            waitRow
        case .click:
            fileUploadNote
        case .inspect, .http:
            Text("Non-browser action (\(step.kind.rawValue)) is skipped in Playwright replay.")
                .uiFont(size: 10.5)
                .foregroundColor(palette.orange)
        }
    }

    private var stepValueBinding: Binding<String> {
        Binding(
            get: { step.value },
            set: { text in onUpdate { $0.value = text } }
        )
    }

    private func valueLabel(_ label: String) -> some View {
        Text(label)
            .uiFont(size: 10.5, weight: .medium)
            .foregroundColor(palette.textDim)
            .frame(width: 52, alignment: .leading)
    }

    private func textValueRow(_ label: String, placeholder: LocalizedStringKey, design: Font.Design = .default) -> some View {
        HStack(spacing: 8) {
            valueLabel(label)
            TextField(placeholder, text: stepValueBinding)
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11, design: design)
        }
    }

    private var scrollRow: some View {
        HStack(spacing: 8) {
            valueLabel("Scroll")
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
    }

    private var waitRow: some View {
        HStack(spacing: 8) {
            valueLabel("Wait ms")
            TextField("500", text: waitAmountBinding)
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11, design: .monospaced)
                .frame(width: 90)
        }
    }

    private var waitAmountBinding: Binding<String> {
        Binding(
            get: { String(step.amount) },
            set: { raw in
                if let parsed = Int(raw.trimmingCharacters(in: .whitespaces)) {
                    onUpdate { $0.amount = max(0, parsed) }
                }
            }
        )
    }

    @ViewBuilder
    private var fileUploadNote: some View {
        if step.valueKind == .fileUpload {
            Text("Uploads built-in test image (\(QATestImage.fileName)).")
                .uiFont(size: 10.5)
                .foregroundColor(palette.textDim)
        }
    }

    private var fillValueControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            fillModeRow

            switch step.valueKind {
            case .plain:
                plainValueField

            case .envVar:
                envVarRow

            case .fileUpload:
                Text("Uploads bundled PNG test image (\(QATestImage.fileName)).")
                    .uiFont(size: 10.5)
                    .foregroundColor(palette.textDim)
            }
        }
    }

    private var fillModeRow: some View {
        HStack(spacing: 8) {
            valueLabel("Input")
            Picker("Value mode", selection: valueKindBinding) {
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
    }

    private var valueKindBinding: Binding<QARecordedValueKind> {
        Binding(
            get: { step.valueKind },
            set: { kind in changeValueKind(to: kind) }
        )
    }

    /// Switching to an environment variable drops the typed value and suggests a variable name when there is none.
    private func changeValueKind(to kind: QARecordedValueKind) {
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

    @ViewBuilder
    private var plainValueField: some View {
        TextField("Plain test input value", text: stepValueBinding)
            .textFieldStyle(.roundedBorder)
            .uiFont(size: 11)
            .accessibilityLabel("Step \(index + 1) input value")

        let leaks = QASecretGuard.detectLeakedSecrets(in: step.value)
        if !leaks.isEmpty {
            Text("Possible secret detected (\(leaks.joined(separator: ", "))) — switch to Environment Variable so credentials stay out of the exported test.")
                .uiFont(size: 10)
                .foregroundColor(palette.red)
        }
    }

    private var envVarRow: some View {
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
    }
}
