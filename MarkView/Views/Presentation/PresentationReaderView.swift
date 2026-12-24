import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A presentation being read: what is being generated for it, the reader's path, the slide and the way to the next one
/// (interactive-project-presentation, REQ-003, REQ-004).
struct PresentationReaderView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: PresentationsHost
    let presentation: Presentation
    let root: URL

    private var path: [ReaderStep] { host.path(of: presentation) }

    var body: some View {
        let path = path
        if let step = path.last, let deck = presentation.deck(step.deckID), deck.slides.indices.contains(step.slide) {
            let isRegenerating = host.regenerating[presentation.id]?[deck.id] != nil
            VStack(spacing: 0) {
                if isRegenerating {
                    regenerationBanner(deck)
                    PresentationSendNotice(provider: host.providerName, purpose: nil, big: true)
                }
                pathBar(path, deck: deck, isRegenerating: isRegenerating)
                Divider().overlay(palette.border)
                if !isRegenerating { topicNotice }
                if let result = host.regenerated[presentation.id] { regenerationResult(result) }
                PresentationStage {
                    PresentationSlideView(host: host, presentation: presentation, deck: deck, index: step.slide, root: root,
                                          placeHint: placeHint(path, deck: deck))
                }
                Divider().overlay(palette.border)
                footer(deck, slide: step.slide)
            }
        }
    }

    /// What the slide says about the reader's place: where Back leads, or that the deck is attached to no slide.
    private func placeHint(_ path: [ReaderStep], deck: PresentationDeck) -> String? {
        if path.count > 1, let parent = presentation.deck(path[path.count - 2].deckID) {
            return "Back returns to \(parent.title) slide \(path[path.count - 2].slide + 1) — the slide you came from."
        }
        guard path.first?.deckID != presentation.overviewID else { return nil }
        let nested = presentation.children(of: deck.id).map { "“\($0.title)”" }
        return "Saved deck, shown as it was generated."
            + (nested.isEmpty ? "" : " \(nested.joined(separator: ", ")) \(nested.count == 1 ? "stays" : "stay") available from here.")
    }

    // MARK: What is being generated

    private func regenerationBanner(_ deck: PresentationDeck) -> some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("Regenerating “\(deck.title)” in “\(presentation.name)”… The current version stays until the new one is complete.")
                .uiFont(size: 13).foregroundColor(palette.accent)
            Spacer()
            Button("Cancel") { host.cancelRegeneration(deck.id, in: presentation.id) }
                .buttonStyle(.plain).uiFont(size: 13).foregroundColor(palette.accent).fixedSize()
                .accessibilityLabel("Cancel regeneration")
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(palette.accent.opacity(0.12))
    }

    /// The notice that project content is leaving this Mac, shown for as long as a topic of this presentation is generated
    /// (DEC-010).
    @ViewBuilder private var topicNotice: some View {
        let topics = (host.requests[presentation.id] ?? [:]).values.map(\.topic).sorted()
        if !topics.isEmpty || host.isGenerating(in: presentation.id) {
            PresentationSendNotice(provider: host.providerName,
                                   purpose: topics.isEmpty ? nil : topics.map { "“\($0)”" }.joined(separator: ", "), big: false)
        }
    }

    private func regenerationResult(_ result: PresentationsHost.RegenerationResult) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("“\(result.deckTitle)” regenerated · \(result.slides) slides.").fontWeight(.semibold)
                ForEach(result.change.reattached, id: \.title) { moved in
                    Text("\(moved.title) re-attached by topic: was on " + Self.slides(moved.before) + " → now on "
                         + Self.slides(moved.after) + ".")
                }
                if !result.change.unattached.isEmpty {
                    Text(result.change.unattached.joined(separator: ", ")
                         + (result.change.unattached.count == 1 ? " is" : " are")
                         + " no longer mentioned on any slide — moved to Unattached decks.")
                }
                Text("No child deck was deleted or regenerated. Other presentations are unchanged.")
            }
            .uiFont(size: 12).foregroundColor(palette.green)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Dismiss") { host.dismissRegenerationResult(of: presentation.id) }
                .buttonStyle(.plain).uiFont(size: 12).foregroundColor(palette.green).fixedSize()
                .accessibilityLabel("Dismiss regeneration result")
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(palette.green.opacity(0.10))
        .accessibilityElement(children: .contain)
    }

    private static func slides(_ numbers: [Int]) -> String {
        numbers.isEmpty ? "no slide" : (numbers.count == 1 ? "slide " : "slides ") + numbers.map(String.init).joined(separator: ", ")
    }

    // MARK: The path

    /// The path and what is going on around the deck, in one row; in a tab too narrow for that, the notes go under the path
    /// and wrap, so the bar never asks for more width than the tab has.
    private func pathBar(_ path: [ReaderStep], deck: PresentationDeck, isRegenerating: Bool) -> some View {
        let isUnattached = path.first?.deckID != presentation.overviewID
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                trail(path, deck: deck, isUnattached: isUnattached)
                Spacer(minLength: 8)
                notes(path, deck: deck, isRegenerating: isRegenerating, isUnattached: isUnattached, wraps: false)
                regenerateButton(deck, isRegenerating: isRegenerating)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    trail(path, deck: deck, isUnattached: isUnattached)
                    Spacer(minLength: 8)
                    regenerateButton(deck, isRegenerating: isRegenerating)
                }
                notes(path, deck: deck, isRegenerating: isRegenerating, isUnattached: isUnattached, wraps: true)
            }
        }
        .presentationBar(palette, minHeight: 44)
    }

    /// Where the reader is: the way back, the decks passed through and the deck on screen.
    @ViewBuilder
    private func trail(_ path: [ReaderStep], deck: PresentationDeck, isUnattached: Bool) -> some View {
        if path.count == 1 { PresentationListLink(host: host) }
        if path.count > 1, let parent = presentation.deck(path[path.count - 2].deckID) {
            Button(Self.backTitle(to: parent, slide: path[path.count - 2].slide + 1, isFirst: path.count == 2 && !isUnattached)) {
                host.back()
            }
            .buttonStyle(PresentationButtonStyle(kind: .small))
            .help("Return to the slide you opened this deck from")
        }
        if isUnattached {
            Text("Unattached decks").uiFont(size: 13).foregroundColor(palette.textDim).lineLimit(1)
            separator
        }
        ForEach(Array(path.dropLast().enumerated()), id: \.offset) { level, step in
            if let crumb = presentation.deck(step.deckID) {
                Button { host.back(toLevel: level) } label: {
                    (Text(crumb.title) + Text(" \(step.slide + 1)/\(crumb.slides.count)").font(.system(size: 11))
                        .foregroundColor(palette.textDim))
                        .uiFont(size: 13).lineLimit(1)
                }
                .buttonStyle(.plain).foregroundColor(palette.accent)
                .accessibilityLabel("Return to \(crumb.title) slide \(step.slide + 1)")
                separator
            }
        }
        Text(deck.title).uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright).lineLimit(1)
    }

    /// What is going on around the deck: topics generating elsewhere, how the reader got here, and the deck's own state.
    @ViewBuilder
    private func notes(_ path: [ReaderStep], deck: PresentationDeck, isRegenerating: Bool, isUnattached: Bool,
                       wraps: Bool) -> some View {
        background(deck, slide: (path.last?.slide ?? 0) + 1, wraps: wraps)
        arrivalNote(wraps: wraps)
        if isUnattached, path.count == 1, let topic = deck.topic {
            PresentationPill(text: "Not attached to any slide — “\(topic)” is no longer mentioned in this presentation",
                             color: palette.orange, wraps: wraps)
        }
        if host.stale[presentation.id]?.contains(deck.id) == true, !isRegenerating {
            PresentationPill(text: "Sources changed", color: palette.orange, wraps: wraps)
                .help("Files this deck was generated from have changed since. Regenerate the deck to bring it up to date.")
        }
    }

    @ViewBuilder
    private func regenerateButton(_ deck: PresentationDeck, isRegenerating: Bool) -> some View {
        if isRegenerating {
            Button("↻ Regenerating…") {}.buttonStyle(PresentationButtonStyle(kind: .small)).disabled(true).fixedSize()
        } else {
            Button("↻ Regenerate deck") { host.regenerate(deck.id) }
                .buttonStyle(PresentationButtonStyle(kind: .small))
                .help("Generate this deck again. Starts at once; the decks opened from it are kept.")
                .accessibilityLabel("Regenerate deck")
                .fixedSize()
        }
    }

    /// "Back to slide 3" from the first level, "Back to Search · 2" from a deeper one.
    private static func backTitle(to parent: PresentationDeck, slide: Int, isFirst: Bool) -> String {
        isFirst ? "‹ Back to slide \(slide)" : "‹ Back to \(parent.title) · \(slide)"
    }

    private var separator: some View { Text("›").uiFont(size: 13).foregroundColor(palette.textDim) }

    /// The topics being generated that were asked for somewhere else than on this slide.
    @ViewBuilder private func background(_ deck: PresentationDeck, slide: Int, wraps: Bool) -> some View {
        let elsewhere = (host.requests[presentation.id] ?? [:]).values
            .filter { $0.deckTitle != deck.title || $0.slide != slide }.sorted { $0.topic < $1.topic }
        ForEach(elsewhere, id: \.topic) { request in
            PresentationPill(text: "Generating “\(request.topic)” · requested on slide \(request.slide)", color: palette.accent,
                             isBusy: true, wraps: wraps)
        }
    }

    @ViewBuilder private func arrivalNote(wraps: Bool) -> some View {
        switch host.arrival {
        case .returned(let slide, let from):
            PresentationPill(text: "Returned to slide \(slide) — the slide you opened “\(from)” from", color: palette.green,
                             wraps: wraps)
        case .restored:
            PresentationPill(text: "Your path and slide positions were restored", color: palette.green, wraps: wraps)
        case nil:
            EmptyView()
        }
    }

    // MARK: The slides

    private func footer(_ deck: PresentationDeck, slide: Int) -> some View {
        HStack {
            Button("‹ Previous") { host.move(by: -1) }
                .buttonStyle(PresentationButtonStyle())
                .disabled(slide == 0)
                .accessibilityLabel("Previous slide")
                .fixedSize()
            Spacer(minLength: 8)
            PresentationPosition(title: deck.title, slide: slide, count: deck.slides.count)
            Spacer(minLength: 8)
            Button("Next ›") { host.move(by: 1) }
                .buttonStyle(PresentationButtonStyle())
                .disabled(slide >= deck.slides.count - 1)
                .accessibilityLabel("Next slide")
                .fixedSize()
        }
        .presentationBar(palette)
    }
}

/// The way back to the list of presentations, at the start of the path bar.
struct PresentationListLink: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: PresentationsHost

    var body: some View {
        HStack(spacing: 10) {
            Button { host.showList() } label: { Text("☰ Presentations").uiFont(size: 12).lineLimit(1) }
                .buttonStyle(.plain).foregroundColor(palette.textDim)
                .accessibilityLabel("All presentations")
            Rectangle().fill(palette.border).frame(width: 1, height: 16)
        }
    }
}

/// Tells the reader that project content is being sent to the provider, and what is left out (DEC-010). No answer is asked for.
struct PresentationSendNotice: View {
    @Environment(\.palette) private var palette
    let provider: String
    /// What is being generated, when it is not the whole deck on screen.
    let purpose: String?
    let big: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "arrow.up.doc").font(.system(size: 16)).foregroundColor(palette.orange)
            (Text("Project content is being sent to the selected provider (\(provider))").fontWeight(.semibold)
                + Text(purpose.map { " to generate \($0)." } ?? ".")
                + Text(big ? " Files ignored by .gitignore and secret-like files (keys, .env, credentials) are excluded — they are "
                       + "not sent and never appear on slides."
                       : " Files ignored by .gitignore and secret-like files are excluded."))
                .uiFont(size: big ? 13 : 12).foregroundColor(palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, big ? 11 : 8)
        .background(palette.orange.opacity(0.12))
        .overlay(alignment: .bottom) { Rectangle().fill(palette.orange.opacity(0.45)).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}
