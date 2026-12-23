import SwiftUI

// MARK: - Section 3: External State Setup

extension QARegressionExportView {
    var externalSetupSection: some View {
        sectionCard(title: "3. External State Setup", subtitle: "Non-interactive command run before the first browser step when the scenario depends on state prepared outside the browser.") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Requires state prepared outside the browser", isOn: $model.draft.setup.required)
                    .toggleStyle(.checkbox)

                if model.draft.setup.required {
                    setupDependency
                    setupCommandField
                    setupWorkingDirectoryField
                    setupProductionChange
                    problemList(model.draft.setup.problems)
                }
            }
        }
    }

    @ViewBuilder
    private var setupDependency: some View {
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
    }

    private var setupCommandField: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Non-interactive setup command")
                .uiFont(size: 10.5, weight: .medium)
                .foregroundColor(palette.textDim)
            TextField("e.g. ./scripts/seed-qa-fixture.sh", text: $model.draft.setup.command)
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11.5, design: .monospaced)
                .accessibilityLabel("Non-interactive setup command")
        }
    }

    private var setupWorkingDirectoryField: some View {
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
    }

    @ViewBuilder
    private var setupProductionChange: some View {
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
    }
}
