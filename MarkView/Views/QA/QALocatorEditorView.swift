import SwiftUI

// MARK: - Inline Locator Editor

struct QALocatorEditorView: View {
    @Environment(\.palette) private var palette
    let title: String
    @Binding var locator: QALocatorSpec

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            titleRow
            HStack(spacing: 8) {
                strategyPicker
                targetFields
            }
            optionsRow
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput.opacity(0.6)))
    }

    private var titleRow: some View {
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
    }

    private var strategyPicker: some View {
        Picker("Strategy", selection: $locator.strategy) {
            ForEach(QALocatorStrategy.allCases, id: \.self) { strategy in
                Text(strategy.title).tag(strategy)
            }
        }
        .labelsHidden()
        .frame(width: 168)
        .accessibilityLabel("\(title) strategy")
    }

    @ViewBuilder
    private var targetFields: some View {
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

    private var optionsRow: some View {
        HStack(spacing: 12) {
            if locator.strategy != .testId && locator.strategy != .css {
                Toggle("Exact match", isOn: $locator.exact)
                    .toggleStyle(.checkbox)
                    .uiFont(size: 10.5)
            }

            nthField
            frameSelectorField
            Spacer(minLength: 0)
        }
    }

    private var nthBinding: Binding<String> {
        Binding(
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
    }

    private var nthField: some View {
        HStack(spacing: 4) {
            Text("nth:")
                .uiFont(size: 10)
                .foregroundColor(palette.textDim)
            TextField("none", text: nthBinding)
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 10.5, design: .monospaced)
                .frame(width: 54)
                .accessibilityLabel("\(title) optional nth index")
        }
    }

    private var frameSelectorBinding: Binding<String> {
        Binding(
            get: { locator.frameSelector ?? "" },
            set: { raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                locator.frameSelector = trimmed.isEmpty ? nil : trimmed
            }
        )
    }

    private var frameSelectorField: some View {
        HStack(spacing: 4) {
            Text("iframe:")
                .uiFont(size: 10)
                .foregroundColor(palette.textDim)
            TextField("optional CSS selector", text: frameSelectorBinding)
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 10.5, design: .monospaced)
                .frame(maxWidth: 180)
                .accessibilityLabel("\(title) optional iframe selector")
        }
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
