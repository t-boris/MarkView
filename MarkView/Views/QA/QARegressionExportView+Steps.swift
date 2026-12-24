import SwiftUI

// MARK: - Section 1: Target & Recorded Steps

extension QARegressionExportView {
    var stepsSection: some View {
        sectionCard(title: "1. Target & Recorded Steps", subtitle: "Review recorded browser actions, supply missing locators or test values, and resolve ambiguous targets.") {
            VStack(alignment: .leading, spacing: 10) {
                targetRow
                stepsHeader
                stepList
            }
        }
    }

    private var targetRow: some View {
        HStack(spacing: 10) {
            targetURLField
            targetEnvironmentBox
        }
    }

    private var targetURLField: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Target URL (buggy revision for pre-export replay)")
                .uiFont(size: 10.5, weight: .medium)
                .foregroundColor(palette.textDim)
            TextField("https://example.com", text: $model.draft.targetURL)
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11.5, design: .monospaced)
                .accessibilityLabel("Target URL")
        }
    }

    private var targetEnvironmentBox: some View {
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

    private var stepsHeader: some View {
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
    }

    @ViewBuilder
    private var stepList: some View {
        if model.draft.steps.isEmpty {
            Text("No steps recorded yet. Add at least one browser step to reproduce the finding.")
                .uiFont(size: 11)
                .foregroundColor(palette.orange)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 5).fill(palette.orange.opacity(0.1)))
        } else {
            ForEach(Array(model.draft.steps.indices), id: \.self) { index in
                stepCard(at: index)
            }
        }
    }

    private func stepCard(at index: Int) -> some View {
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
