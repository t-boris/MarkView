import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One slide: its text with the topics it offers, and its visual beside it (interactive-project-presentation, REQ-002, REQ-003).
struct PresentationSlideView: View {
    @Environment(\.palette) private var palette
    @Environment(\.appFontScale) private var scale
    @ObservedObject var host: PresentationsHost
    let presentation: Presentation
    let deck: PresentationDeck
    let index: Int
    let root: URL
    /// What the slide says about the reader's place in the presentation, under its topics.
    var placeHint: String?
    @State private var selection: SelectedTerm?

    private var slide: PresentationSlide { deck.slides[index] }

    private var topics: [String] {
        PresentationTopics.offered(on: slide, of: deck, known: host.knownTopics(in: presentation))
    }

    var body: some View {
        let topics = topics
        PresentationSlideColumns {
            VStack(alignment: .leading, spacing: 0) {
                if !slide.kicker.isEmpty || slide.layer != nil {
                    HStack(spacing: 8) {
                        if !slide.kicker.isEmpty {
                            let kickerText = slide.kicker.uppercased()
                            Text(kickerText).uiFont(size: 11, weight: .semibold).kerning(0.7).foregroundColor(palette.accent)
                        }
                        if let layer = slide.layer {
                            Text(layer.label.uppercased()).uiFont(size: 10, weight: .medium).kerning(0.5)
                                .foregroundColor(palette.textDim)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(palette.textDim.opacity(0.14))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.bottom, 8)
                }
                text(topics)
                if !topics.isEmpty { chips(topics).padding(.top, 14) }
                ForEach(hints(topics), id: \.text) { hint in
                    Text(hint.text).uiFont(size: 12).foregroundColor(hint.isError ? palette.red : palette.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
            }
            .frame(maxWidth: slide.visual == nil ? 640 : .infinity, alignment: .leading)
            if let visual = slide.visual {
                PresentationVisualView(visual: visual, root: root) { file in
                    PresentationFiles(root: root).mediaURL(file, of: presentation.id)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id("\(deck.id)-\(index)")
    }

    // MARK: Text

    private func text(_ topics: [String]) -> some View {
        PresentationSlideText(slide: slide, topics: topics.map { ($0, mark(of: $0)) }, colors: colors, scale: scale,
                              selection: $selection, onTopic: activate)
            .overlay(alignment: .topLeading) {
                if let selection { selectionButton(selection) }
            }
            .zIndex(1)
    }

    /// The button under a selected term: it asks for the term's deck, or opens the deck the presentation already has for it.
    private func selectionButton(_ term: SelectedTerm) -> some View {
        let state = host.state(of: term.text, in: presentation)
        let title: String
        switch state {
        case .ready: title = "Open “\(term.text)” ›"
        case .generating: title = "“\(term.text)” is generating…"
        case .idle, .failed: title = "Generate presentation about “\(term.text)”"
        }
        return Button {
            activate(term.text)
            selection = nil
        } label: {
            Label(title, systemImage: "rectangle.on.rectangle").uiFont(size: 12)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundColor(palette.bg)
                .background(palette.textBright)
                .cornerRadius(6)
                .shadow(color: .black.opacity(0.3), radius: 6, y: 4)
        }
        .buttonStyle(.plain)
        .disabled(state == .generating)
        .fixedSize()
        .accessibilityLabel(title)
        .offset(x: max(0, term.rect.minX), y: term.rect.maxY + 6)
    }

    private var colors: PresentationSlideText.Colors {
        .init(title: NSColor(palette.textBright), text: NSColor(palette.text), accent: NSColor(palette.accent),
              generating: NSColor(palette.textDim), ready: NSColor(palette.green), failed: NSColor(palette.red))
    }

    private func mark(of topic: String) -> PresentationSlideText.Mark {
        switch host.state(of: topic, in: presentation) {
        case .idle: return .idle
        case .generating: return .generating
        case .ready: return .ready
        case .failed: return .failed
        }
    }

    /// What pressing a topic does: a ready deck opens, a topic without one is asked for, a generating one is left alone.
    private func activate(_ topic: String) {
        switch host.state(of: topic, in: presentation) {
        case .ready: host.enter(topic)
        case .idle, .failed: host.request(topic)
        case .generating: break
        }
    }

    // MARK: Topics

    private func chips(_ topics: [String]) -> some View {
        FlowLayout(spacing: 6) {
            Text("Explore:").uiFont(size: 12).foregroundColor(palette.textDim).padding(.vertical, 4)
            ForEach(topics, id: \.self) { chip($0) }
        }
    }

    /// The chip of a topic. Its accessibility label names what pressing it does, so it is told apart from the topic's link in the
    /// text, whose label is the topic itself.
    @ViewBuilder private func chip(_ topic: String) -> some View {
        switch host.state(of: topic, in: presentation) {
        case .idle:
            Button { host.request(topic) } label: { Text(topic).uiFont(size: 12).chipShape(palette.accent) }
                .buttonStyle(.plain)
                .help("Generate a deck about “\(topic)” in the background")
                .accessibilityLabel("Request topic \(topic)")
        case .generating:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 10, height: 10)
                Text("\(topic) · generating…").uiFont(size: 12)
                    .accessibilityLabel("Topic \(topic) is generating")
                chipAction("Cancel", label: "Cancel topic \(topic)") { host.cancelRequest(topic, in: presentation.id) }
            }
            .chipShape(palette.textDim)
        case .ready:
            Button { host.enter(topic) } label: {
                Text("✓ \(topic) · ready · Open ›").uiFont(size: 12, weight: .semibold).chipShape(palette.green)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open topic \(topic)")
        case .failed:
            HStack(spacing: 5) {
                Text("! \(topic) · failed").uiFont(size: 12)
                    .accessibilityLabel("Topic \(topic) failed")
                chipAction("Request again", label: "Request topic \(topic) again") { host.request(topic) }
            }
            .chipShape(palette.red)
        }
    }

    /// The action inside a chip, after a thin rule.
    private func chipAction(_ title: String, label: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(palette.border).frame(width: 1, height: 12)
            Button(title, action: action)
                .buttonStyle(.plain).uiFont(size: 12, weight: .semibold).foregroundColor(palette.accent)
                .accessibilityLabel(label)
        }
        .padding(.leading, 4)
    }

    // MARK: Hints

    private struct Hint {
        let text: String
        var isError = false
    }

    /// What the reader is told under the topics: one line per topic that failed or is being generated, else how topics work.
    private func hints(_ topics: [String]) -> [Hint] {
        var hints: [Hint] = []
        var ready: [String] = []
        for topic in topics {
            switch host.state(of: topic, in: presentation) {
            case .failed(let reason):
                hints.append(Hint(text: "“\(topic)” could not be generated. No deck was saved. You can request it again.",
                                  isError: true))
                hints.append(Hint(text: "What went wrong with “\(topic)”: \(reason)", isError: true))
            case .generating:
                hints.append(Hint(text: generatingHint(topic)))
            case .ready:
                ready.append(topic)
            case .idle:
                break
            }
        }
        if hints.isEmpty, let placeHint { hints.append(Hint(text: placeHint)) }
        if hints.isEmpty, let topic = ready.first {
            hints.append(Hint(text: "“\(topic)” is ready and saved. It opens only when you open it — from this slide or any other "
                              + "slide that mentions it."))
        }
        if hints.isEmpty, !topics.isEmpty {
            hints.append(Hint(text: "Requesting a topic starts generating its deck in the background, without a confirmation — you "
                              + "stay on this slide. Any term in the text can be selected and requested too."))
        }
        return hints
    }

    private func generatingHint(_ topic: String) -> String {
        let request = host.requests[presentation.id]?[PresentationTopics.key(topic)]
        if let request, request.deckTitle != deck.title || request.slide != index + 1 {
            return "“\(topic)” was requested on \(request.deckTitle) slide \(request.slide) and is already generating. "
                + "Requesting it here does not start a second generation."
        }
        return "“\(topic)” is being generated in the background. Keep reading — it will not open by itself. Cancelling saves nothing."
    }
}

private extension View {
    /// The outline of a topic chip in the colour of its state.
    func chipShape(_ color: Color) -> some View {
        self.lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundColor(color)
            .background(color.opacity(0.10))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(color.opacity(0.45), lineWidth: 1))
            .contentShape(Capsule())
    }
}
