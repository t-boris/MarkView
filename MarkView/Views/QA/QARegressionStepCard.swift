import SwiftUI

// MARK: - Step Editor Card

struct QARegressionStepCard: View {
    private static let webActionKinds: [QAActionKind] = [
        .navigate, .click, .fill, .select, .key, .scroll, .wait
    ]

    @Environment(\.palette) var palette
    let index: Int
    let totalCount: Int
    let step: QARecordedStep
    let onUpdate: ((inout QARecordedStep) -> Void) -> Void
    let onSelectCandidate: (QALocatorCandidate) -> Void
    let onResolveAmbiguity: (Int?) -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    @State var disambiguationIndexText: String = "0"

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

            descriptionField
            actionKindPicker
            dataChangePicker
            orderButtons
        }
    }

    private var descriptionField: some View {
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
    }

    private var actionKindBinding: Binding<QAActionKind> {
        Binding(
            get: { step.kind },
            set: { kind in changeActionKind(to: kind) }
        )
    }

    private func changeActionKind(to kind: QAActionKind) {
        onUpdate { item in
            item.kind = kind
            if item.needsLocator && item.locator == nil {
                item.locator = QALocatorSpec()
            }
        }
    }

    private var actionKindPicker: some View {
        Picker("Action", selection: actionKindBinding) {
            ForEach(availableKinds, id: \.self) { kind in
                Text(actionKindTitle(kind)).tag(kind)
            }
        }
        .labelsHidden()
        .frame(width: 112)
        .accessibilityLabel("Step \(index + 1) action kind")
    }

    private var dataChangePicker: some View {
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
    }

    private var orderButtons: some View {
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

    @ViewBuilder
    private var statusBadges: some View {
        let missing = step.missingFields
        if !missing.isEmpty || step.isAmbiguous {
            VStack(alignment: .leading, spacing: 6) {
                if !missing.isEmpty {
                    missingFieldBadges(missing)
                }
                if step.isAmbiguous {
                    ambiguityBanner
                }
            }
        }
    }

    private func missingFieldBadges(_ missing: [QAMissingStepField]) -> some View {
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
