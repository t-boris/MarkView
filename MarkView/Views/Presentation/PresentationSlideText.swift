import AppKit
import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A term the reader selected in a slide's text, and where it is in the text view (for the button shown under it).
struct SelectedTerm: Equatable {
    let text: String
    let rect: CGRect
}

/// The text of a slide: its title and paragraphs as one selectable text, so any term or phrase in it can be selected and asked for
/// (interactive-project-presentation, REQ-003). The topics the slide offers are links in the text, coloured by their state.
struct PresentationSlideText: NSViewRepresentable {
    /// How a topic looks in the text.
    enum Mark: Equatable {
        case idle, generating, ready, failed
    }

    struct Colors: Equatable {
        let title, text, accent, generating, ready, failed: NSColor
    }

    let slide: PresentationSlide
    /// The topics to mark in the text, each with its state.
    let topics: [(topic: String, mark: Mark)]
    let colors: Colors
    let scale: CGFloat
    @Binding var selection: SelectedTerm?
    let onTopic: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        view.delegate = context.coordinator
        view.setAccessibilityLabel("Slide text")
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.parent = self
        // Compared with what was last put into the view, not with the view's storage: the text system adjusts the attributes it
        // stores, so the storage never equals the text it was given, and a reader's selection would be dropped on every update.
        let text = attributed()
        if context.coordinator.shown?.isEqual(to: text) != true {
            context.coordinator.shown = text
            view.textStorage?.setAttributedString(text)
            view.setSelectedRange(NSRange(location: 0, length: 0))
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        let width = max(120, proposal.width ?? 480)
        let bounds = attributed().boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                               options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: width, height: ceil(bounds.height) + 2)
    }

    /// The title, then the paragraphs, with the topics marked.
    private func attributed() -> NSAttributedString {
        let result = NSMutableAttributedString()
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.paragraphSpacing = 12 * scale
        titleStyle.lineHeightMultiple = 1.05
        let bodyStyle = NSMutableParagraphStyle()
        bodyStyle.paragraphSpacing = 12 * scale
        bodyStyle.lineHeightMultiple = 1.3
        let bodyFont = NSFont.systemFont(ofSize: 14 * scale)
        let title: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 22 * scale, weight: .bold), .foregroundColor: colors.title, .paragraphStyle: titleStyle
        ]
        let body: [NSAttributedString.Key: Any] = [.font: bodyFont, .foregroundColor: colors.text, .paragraphStyle: bodyStyle]
        result.append(marked(slide.title, attributes: title))
        for paragraph in slide.paragraphs {
            result.append(NSAttributedString(string: "\n", attributes: body))
            result.append(marked(paragraph, attributes: body))
        }
        return result
    }

    /// One paragraph with the topics it mentions made into links.
    private func marked(_ text: String, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let piece = NSMutableAttributedString(string: text, attributes: attributes)
        for found in PresentationTopics.ranges(of: topics.map(\.topic), in: text) {
            let mark = topics.first { $0.topic == found.topic }?.mark ?? .idle
            piece.addAttributes(self.attributes(of: mark, topic: found.topic), range: NSRange(found.range, in: text))
        }
        return piece
    }

    private func attributes(of mark: Mark, topic: String) -> [NSAttributedString.Key: Any] {
        let color: NSColor
        let line: NSUnderlineStyle
        let spoken: String
        switch mark {
        case .idle: (color, line, spoken) = (colors.accent, [.single, .patternDash], "topic, no deck yet")
        case .generating: (color, line, spoken) = (colors.generating, [.single, .patternDot], "topic, deck is generating")
        case .ready: (color, line, spoken) = (colors.ready, .single, "topic, deck ready")
        case .failed: (color, line, spoken) = (colors.failed, [.single, .patternDash], "topic, generation failed")
        }
        // The state is a colour and a line on screen; a screen reader hears it in words.
        return [.link: topic, .foregroundColor: color, .underlineStyle: line.rawValue, .underlineColor: color,
                .accessibilityCustomText: "\(topic), \(spoken)"]
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PresentationSlideText
        /// The text the view shows now.
        var shown: NSAttributedString?

        init(_ parent: PresentationSlideText) { self.parent = parent }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let topic = link as? String { parent.onTopic(topic) }
            return true
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            let range = view.selectedRange()
            var term: SelectedTerm?
            if range.length > 0, let layout = view.layoutManager, let container = view.textContainer,
               let text = PresentationTopics.requestable((view.string as NSString).substring(with: range)) {
                let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                term = SelectedTerm(text: text, rect: layout.boundingRect(forGlyphRange: glyphs, in: container))
            }
            guard term != parent.selection else { return }
            let selection = parent.$selection
            // The selection changes while the view is being laid out as well: the state is written after this pass.
            DispatchQueue.main.async { selection.wrappedValue = term }
        }
    }
}
