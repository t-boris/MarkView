import SwiftUI

// MARK: - Section 2: Expected Result

extension QARegressionExportView {
    var expectationSection: some View {
        sectionCard(title: "2. Expected Result", subtitle: "Define a measurable behavioral/DOM assertion or approve a regional visual reference screenshot.") {
            VStack(alignment: .leading, spacing: 10) {
                expectationModePicker
                expectationEditor
            }
        }
    }

    private var expectationModePicker: some View {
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
    }

    @ViewBuilder
    private var expectationEditor: some View {
        switch model.draft.expectation {
        case .none:
            missingExpectationNotice

        case .behavioral(let assertion):
            behavioralExpectationEditor(assertion)

        case .visual(let visual):
            visualExpectationEditor(visual)
        }
    }

    private var missingExpectationNotice: some View {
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
    }

    private func behavioralExpectationEditor(_ assertion: QABehavioralAssertion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            assertionKindRow(assertion)

            if assertion.kind.needsLocator {
                QALocatorEditorView(
                    title: "Assertion target locator",
                    locator: assertionBinding(assertion, \.locator)
                )
            }

            if assertion.kind.needsAttributeName {
                attributeNameRow(assertion)
            }

            if assertion.kind.needsExpectedValue {
                expectedValueRow(assertion)
            }

            problemList(assertion.problems)
        }
    }

    /// Reads a field from the assertion on screen and writes it back through the model.
    private func assertionBinding<Value>(
        _ assertion: QABehavioralAssertion,
        _ field: WritableKeyPath<QABehavioralAssertion, Value>
    ) -> Binding<Value> {
        Binding(
            get: { assertion[keyPath: field] },
            set: { updated in model.updateBehavioralAssertion { $0[keyPath: field] = updated } }
        )
    }

    private func assertionKindRow(_ assertion: QABehavioralAssertion) -> some View {
        HStack(spacing: 10) {
            Text("Assertion")
                .uiFont(size: 11, weight: .medium)
                .frame(width: 90, alignment: .leading)
            Picker("Assertion kind", selection: assertionBinding(assertion, \.kind)) {
                ForEach(QABehavioralAssertionKind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .labelsHidden()
            .accessibilityLabel("Behavioral assertion kind")
        }
    }

    private func attributeNameRow(_ assertion: QABehavioralAssertion) -> some View {
        HStack(spacing: 10) {
            Text("Attribute name")
                .uiFont(size: 11, weight: .medium)
                .frame(width: 90, alignment: .leading)
            TextField(
                "aria-expanded, data-state, href…",
                text: assertionBinding(assertion, \.attributeName)
            )
            .textFieldStyle(.roundedBorder)
            .uiFont(size: 11.5, design: .monospaced)
            .accessibilityLabel("Expected attribute name")
        }
    }

    private func expectedValueRow(_ assertion: QABehavioralAssertion) -> some View {
        HStack(spacing: 10) {
            Text("Expected value")
                .uiFont(size: 11, weight: .medium)
                .frame(width: 90, alignment: .leading)
            TextField(
                assertion.kind == .hasCount ? "1" : "Expected text, value, title, or URL",
                text: assertionBinding(assertion, \.expectedValue)
            )
            .textFieldStyle(.roundedBorder)
            .uiFont(size: 11.5)
            .accessibilityLabel("Expected assertion value")
        }
    }
}
