import SwiftUI

// MARK: - Reusable Layout Helpers

extension QARegressionExportView {
    func sectionCard<Content: View>(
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
    func problemList(_ problems: [String]) -> some View {
        if !problems.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(problems.enumerated()), id: \.offset) { item in
                    problemRow(item.element)
                }
            }
        }
    }

    private func problemRow(_ problem: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundColor(palette.orange)
                .uiFont(size: 10.5)
            Text(problem)
                .uiFont(size: 10.5)
                .foregroundColor(palette.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func pill(_ text: String, tint: Color, icon: String?) -> some View {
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

    func intField(_ label: String, value: Binding<Int>) -> some View {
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

    func optionalIntField(_ label: String, value: Binding<Int?>) -> some View {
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

    func doubleField(_ label: String, value: Binding<Double>) -> some View {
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
