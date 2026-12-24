import SwiftUI

extension QARegressionStepCard {
    var ambiguityBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            ambiguityTitleRow
            disambiguationRow
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 5).fill(palette.orange.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.orange.opacity(0.45)))
    }

    private var ambiguityTitleRow: some View {
        let count = step.locator?.matchCount ?? 0
        let candidates = step.locator?.candidates ?? []
        return HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(palette.orange)
                .uiFont(size: 11)
            Text("Matches \(count) elements — review & resolve")
                .uiFont(size: 10.5, weight: .semibold)
                .foregroundColor(palette.orange)
            Spacer(minLength: 0)
            if !candidates.isEmpty {
                candidateMenu("Recorded candidates (\(candidates.count))", candidates: candidates)
            }
        }
    }

    private func candidateMenu(_ title: String, candidates: [QALocatorCandidate]) -> some View {
        Menu(title) {
            ForEach(candidates) { candidate in
                Button(candidate.summary) {
                    onSelectCandidate(candidate)
                }
            }
        }
        .controlSize(.small)
    }

    private var disambiguationRow: some View {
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

    var locatorControls: some View {
        let candidates = step.locator?.candidates ?? []
        return VStack(alignment: .leading, spacing: 6) {
            if !candidates.isEmpty && !step.isAmbiguous {
                HStack {
                    Text("Recorded locator alternatives:")
                        .uiFont(size: 10)
                        .foregroundColor(palette.textDim)
                    candidateMenu("Choose recorded candidate (\(candidates.count))", candidates: candidates)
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
}
