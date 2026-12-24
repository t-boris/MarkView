import SwiftUI

/// The parts the screens of the Presentations tool share, laid out as the feature's preview draws them: the bar above the slide,
/// the stage with the slide's card in its middle, the bar below it, and the small controls on them.

/// The area a slide is shown in: the card sits in the middle of it, as wide as a slide and at least as tall as a 16:9 one. A
/// slide with more text than the area has room for grows, and the stage scrolls.
///
/// The stage does not read the size of its area to size the card: with a card as tall as the area inside a scroll view, the
/// bars under the slide left the window as soon as a notice appeared above it.
struct PresentationStage<Content: View>: View {
    @Environment(\.palette) private var palette
    @ViewBuilder let content: () -> Content

    /// The width of a slide's card.
    static var cardWidth: CGFloat { 820 }

    var body: some View {
        ViewThatFits(in: .vertical) {
            card.frame(maxWidth: .infinity, maxHeight: .infinity)
            ScrollView { card.frame(maxWidth: .infinity) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.bgSidebar)
    }

    private var card: some View {
        content()
            .padding(.horizontal, 36).padding(.vertical, 30)
            .frame(maxWidth: Self.cardWidth, minHeight: Self.cardWidth * 9 / 16)
            .background(palette.bgInput)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.10), radius: 7, y: 4)
            .padding(22)
    }
}

/// A button of the tool's bars: bordered, in the size of the text around it.
struct PresentationButtonStyle: ButtonStyle {
    enum Kind {
        /// Previous, Next, Back.
        case regular
        /// The one action a screen is for.
        case primary
        /// An action at the end of the path bar.
        case small
    }

    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    var kind: Kind = .regular

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uiFont(size: kind == .small ? 12 : 13, weight: kind == .primary ? .semibold : .regular)
            .lineLimit(1)
            .padding(.horizontal, kind == .small ? 9 : 12).padding(.vertical, kind == .small ? 3 : 6)
            .foregroundColor(kind == .primary ? palette.onAccent : palette.text)
            .background(kind == .primary ? palette.accent : (configuration.isPressed ? palette.bgActive : palette.bgInput))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(kind == .primary ? palette.accent : palette.border, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// A short note at the end of the path bar: a rounded label in the colour of what it says.
struct PresentationPill: View {
    let text: String
    let color: Color
    var isBusy = false
    /// In a narrow tab the note takes the lines it needs instead of the width.
    var wraps = false

    var body: some View {
        HStack(spacing: 6) {
            if isBusy { ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 10, height: 10) }
            Text(text).uiFont(size: 12).lineLimit(wraps ? 3 : 1).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 2)
        .foregroundColor(color)
        .background(color.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(color.opacity(0.40), lineWidth: 1))
    }
}

/// How many presentations or slides a row of the tree stands for.
struct PresentationCount: View {
    @Environment(\.palette) private var palette
    let count: Int

    var body: some View {
        Text("\(count)").uiFont(size: 11)
            .padding(.horizontal, 6)
            .foregroundColor(palette.textDim)
            .background(palette.bgHover)
            .clipShape(Capsule())
    }
}

/// The position in a deck: one mark per slide, the current one in the accent colour.
struct PresentationPosition: View {
    @Environment(\.palette) private var palette
    let title: String
    let slide: Int
    let count: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(0..<count, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2).fill(index == slide ? palette.accent : palette.border)
                            .frame(width: count > 14 ? 9 : 18, height: 4)
                    }
                }
                .accessibilityHidden(true)
                place
            }
            place
        }
    }

    private var place: some View {
        Text("\(title) · \(slide + 1) of \(count)").uiFont(size: 13, weight: .semibold).foregroundColor(palette.text).lineLimit(1)
    }
}

/// A slide's text and its visual: side by side in a card wide enough for two columns, the visual under the text in a narrow one.
struct PresentationSlideColumns: Layout {
    /// The narrowest card that still holds two readable columns.
    static let sideBySideWidth: CGFloat = 560
    /// The width of the columns in a card of full width.
    static let fullWidth: CGFloat = 748

    private func frames(in width: CGFloat, subviews: Subviews) -> [CGRect] {
        guard subviews.count > 1 else {
            return subviews.map { CGRect(origin: .zero, size: $0.sizeThatFits(ProposedViewSize(width: width, height: nil))) }
        }
        if width >= Self.sideBySideWidth {
            let column = (width - 28) / 2
            let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)) }
            let height = sizes.map(\.height).max() ?? 0
            return sizes.enumerated().map { index, size in
                CGRect(x: CGFloat(index) * (column + 28), y: (height - size.height) / 2, width: column, height: size.height)
            }
        }
        var top: CGFloat = 0
        return subviews.map { subview in
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            defer { top += size.height + 18 }
            return CGRect(x: 0, y: top, width: width, height: size.height)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? Self.fullWidth
        return CGSize(width: width, height: frames(in: width, subviews: subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(in: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

extension View {
    /// A bar above or below the stage.
    func presentationBar(_ palette: AppPalette, minHeight: CGFloat = 0) -> some View {
        self.padding(.horizontal, 20).padding(.vertical, minHeight > 0 ? 8 : 10)
            .frame(minHeight: minHeight)
            .background(palette.bg)
    }
}
