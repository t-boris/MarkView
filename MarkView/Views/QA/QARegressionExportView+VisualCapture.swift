import SwiftUI

extension QARegressionExportView {
    func visualRegionEditor(_ visual: QAVisualExpectation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            captureRegionRow(visual)

            switch visual.region {
            case .element(let locator):
                QALocatorEditorView(
                    title: "Region element locator",
                    locator: elementLocatorBinding(locator)
                )

            case .clip(let x, let y, let width, let height):
                clipRectFields(x: x, y: y, width: width, height: height)
            }
        }
    }

    private func elementLocatorBinding(_ locator: QALocatorSpec) -> Binding<QALocatorSpec> {
        Binding(
            get: { locator },
            set: { updated in model.updateVisualExpectation { $0.region = .element(updated) } }
        )
    }

    private func captureRegionRow(_ visual: QAVisualExpectation) -> some View {
        HStack(spacing: 10) {
            Text("Capture region")
                .uiFont(size: 11, weight: .semibold)
            Picker("Capture region kind", selection: elementRegionBinding(visual)) {
                Text("Element locator").tag(true)
                Text("Clip rect").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
        }
    }

    /// Whether the captured region is an element (true) or a clip rectangle. Switching replaces the region with that kind's default.
    private func elementRegionBinding(_ visual: QAVisualExpectation) -> Binding<Bool> {
        let isElement: Bool
        if case .element = visual.region { isElement = true } else { isElement = false }
        return Binding(
            get: { isElement },
            set: { chooseElement in chooseRegionKind(element: chooseElement) }
        )
    }

    private func chooseRegionKind(element chooseElement: Bool) {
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

    private func clipRectFields(x: Int, y: Int, width: Int, height: Int) -> some View {
        HStack(spacing: 10) {
            intField(
                "X",
                value: clipBinding(x) { val in .clip(x: max(0, val), y: y, width: width, height: height) }
            )
            intField(
                "Y",
                value: clipBinding(y) { val in .clip(x: x, y: max(0, val), width: width, height: height) }
            )
            intField(
                "Width",
                value: clipBinding(width) { val in .clip(x: x, y: y, width: max(1, val), height: height) }
            )
            intField(
                "Height",
                value: clipBinding(height) { val in .clip(x: x, y: y, width: width, height: max(1, val)) }
            )
        }
    }

    private func clipBinding(_ current: Int, region: @escaping (Int) -> QACaptureRegion) -> Binding<Int> {
        Binding(
            get: { current },
            set: { val in model.updateVisualExpectation { $0.region = region(val) } }
        )
    }

    func visualRenderingEditor(_ visual: QAVisualExpectation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Deterministic rendering settings (applied identically locally and in CI)")
                .uiFont(size: 11, weight: .semibold)
            viewportRow(visual.rendering)
            mediaRow(visual.rendering)
        }
    }

    /// Reads a rendering setting from the expectation on screen and writes it back through the model.
    private func renderingBinding<Value>(
        _ rendering: QARenderingSettings,
        _ field: WritableKeyPath<QARenderingSettings, Value>
    ) -> Binding<Value> {
        Binding(
            get: { rendering[keyPath: field] },
            set: { val in model.updateVisualExpectation { $0.rendering[keyPath: field] = val } }
        )
    }

    private func viewportRow(_ r: QARenderingSettings) -> some View {
        HStack(spacing: 10) {
            intField("Viewport W", value: renderingBinding(r, \.viewportWidth))
            intField("Viewport H", value: renderingBinding(r, \.viewportHeight))
            doubleField("Scale", value: renderingBinding(r, \.deviceScaleFactor))
            renderingChoice("Color scheme", selection: renderingBinding(r, \.colorScheme), options: ["light", "dark"])
        }
    }

    private func mediaRow(_ r: QARenderingSettings) -> some View {
        HStack(spacing: 10) {
            renderingChoice("Reduced motion", selection: renderingBinding(r, \.reducedMotion), options: ["reduce", "no-preference"])
            renderingChoice("Animations", selection: renderingBinding(r, \.animations), options: ["disabled", "allow"])
            renderingTextField("Locale", placeholder: "en-US", text: renderingBinding(r, \.locale))
            renderingTextField("Timezone", placeholder: "UTC", text: renderingBinding(r, \.timezoneId))
        }
    }

    private func renderingChoice(_ label: String, selection: Binding<String>, options: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).uiFont(size: 10).foregroundColor(palette.textDim)
            Picker(label, selection: selection) {
                ForEach(options, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
            .labelsHidden()
        }
    }

    private func renderingTextField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).uiFont(size: 10).foregroundColor(palette.textDim)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11, design: .monospaced)
        }
    }

    func visualToleranceEditor(_ visual: QAVisualExpectation) -> some View {
        let t = visual.tolerance
        return VStack(alignment: .leading, spacing: 8) {
            Text("Allowed visual difference")
                .uiFont(size: 11, weight: .semibold)
            HStack(spacing: 10) {
                doubleField("Max diff ratio (0–1)", value: toleranceBinding(t, \.maxDiffPixelRatio))
                optionalIntField("Max diff pixels (optional)", value: toleranceBinding(t, \.maxDiffPixels))
                doubleField("Channel threshold (0–1)", value: toleranceBinding(t, \.threshold))
            }
        }
    }

    private func toleranceBinding<Value>(
        _ tolerance: QAVisualTolerance,
        _ field: WritableKeyPath<QAVisualTolerance, Value>
    ) -> Binding<Value> {
        Binding(
            get: { tolerance[keyPath: field] },
            set: { val in model.updateVisualExpectation { $0.tolerance[keyPath: field] = val } }
        )
    }
}
