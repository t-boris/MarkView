import SwiftUI

/// A tinted box for what an assistant does or did; without a tint, a plain one.
struct TintedBox<Content: View>: View {
    @Environment(\.palette) private var palette
    let tint: Color?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(tint?.opacity(0.12) ?? palette.bgInput)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(tint?.opacity(0.5) ?? palette.border, lineWidth: 1))
            .cornerRadius(6)
    }
}

/// What the assistant assumed because nobody answered its question, as part of the result it gave; nothing when it assumed nothing.
struct AssumptionsBox: View {
    @Environment(\.palette) private var palette
    let assumptions: [String]
    /// The work and when it ended, where results of several works are shown together.
    var source: String?
    /// Takes the box away once the person has read it; nil where it is a part of the result itself.
    var hide: (() -> Void)?

    var body: some View {
        if !assumptions.isEmpty {
            TintedBox(tint: palette.orange) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(assumptions.count == 1 ? "Assumption taken without an answer" : "Assumptions taken without an answer")
                        .uiFont(size: 11.5, weight: .semibold).foregroundColor(palette.orange)
                    if let source { Text(verbatim: source).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1) }
                    Spacer(minLength: 0)
                    if let hide { Button("Hide", action: hide).controlSize(.small) }
                }
                ForEach(Array(assumptions.enumerated()), id: \.offset) { _, text in
                    Text(verbatim: text).uiFont(size: 11.5).foregroundColor(palette.textBright).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Written by the assistant itself: nobody answered its question, so it went on with its own recommendation.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The assumptions kept for a result, over that result: one box for each work that took any, newest first.
struct KeptAssumptionsView: View {
    let project: URL?
    let place: AssistantAssumptions.Place?
    var padding: CGFloat = 0
    @ObservedObject private var kept = AssistantAssumptions.shared

    var body: some View {
        if let project, let place {
            let entries = kept.entries(of: project, at: place)
            // Reads the project's file once, also while there is nothing to show.
            Color.clear.frame(height: 0).task(id: project) { kept.load(project) }
            if !entries.isEmpty {
                HeightCap(height: 220) {
                    ViewThatFits(in: .vertical) {
                        boxes(entries, project)
                        ScrollView { boxes(entries, project) }
                    }
                }
            }
        }
    }

    private func boxes(_ entries: [AssistantAssumptions.Entry], _ project: URL) -> some View {
        VStack(spacing: 6) {
            ForEach(entries) { entry in
                AssumptionsBox(assumptions: entry.assumptions,
                               source: "\(entry.work) · \(entry.date.formatted(date: .abbreviated, time: .shortened))",
                               hide: { kept.dismiss(entry.id, in: project) })
            }
        }
        .padding(padding)
    }
}

/// As high as its content, up to `height`: the result stays in view under many assumptions.
private struct HeightCap: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: size.width, height: min(size.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
