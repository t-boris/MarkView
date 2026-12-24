import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The presentations of the project and, for the one being read, its decks: the overview, the decks opened from it by topic,
/// the topics being generated and the decks no slide mentions any more (interactive-project-presentation, REQ-005).
struct PresentationsSidebar: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: PresentationsHost
    @AppStorage(Setting.presentationIllustrations) private var illustrations: Bool

    /// A deck in the tree of a presentation.
    private struct Node: Identifiable {
        let deck: PresentationDeck
        let depth: Int
        /// Where the deck is opened from, in words.
        let origin: String
        var id: String { deck.id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("PRESENTATIONS").uiFont(size: 11, weight: .semibold).kerning(0.5).foregroundColor(palette.textDim)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                Button { host.createPresentation() } label: {
                    Text("+ New").uiFont(size: 11)
                        .padding(.horizontal, 7).padding(.vertical, 1)
                        .foregroundColor(palette.accent)
                        .background(palette.accent.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.accent.opacity(0.4), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(host.creating != nil)
                .help("New presentation")
                .accessibilityLabel("New presentation from the list of decks")
            }
            .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if host.presentations.isEmpty && host.creating == nil {
                        Text("No presentations yet").uiFont(size: 12).foregroundColor(palette.textDim)
                            .padding(.horizontal, 14).padding(.vertical, 2)
                    } else {
                        row(icon: "list.bullet", title: "All presentations", isCurrent: host.screen == .list) { host.showList() }
                    }
                    if let creating = host.creating {
                        row(icon: "chevron.down", title: creating.name, isCurrent: host.screen == .creating) { host.showCreation() }
                        pending("generating overview…", note: nil, depth: 1)
                    }
                    ForEach(host.presentations) { presentation in
                        let isOpen = host.screen == .reader(presentation.id)
                        row(icon: isOpen ? "chevron.down" : "chevron.right", title: presentation.name,
                            count: presentation.decks.count, isCurrent: isOpen) { host.open(presentation.id) }
                        if isOpen { tree(presentation) }
                    }
                    if !host.presentations.isEmpty {
                        Text("One deck per topic, attached to every slide that mentions it. Saved in the project folder, excluded "
                             + "from version control. Only on this Mac — not shared with teammates. Decks reopen without "
                             + "regeneration.")
                            .uiFont(size: 12).foregroundColor(palette.textDim).lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 14).padding(.top, 10)
                    }
                }
            }
            Divider().overlay(palette.border)
            illustrationChoice
        }
        .background(palette.bgSidebar)
    }

    /// Whether new decks get pictures from the external image model (DEC-004). Off, a deck has diagrams, animations and the
    /// project's own media only.
    private var illustrationChoice: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $illustrations) {
                Text("Illustrations by OpenAI").uiFont(size: 12).foregroundColor(palette.text)
            }
            .toggleStyle(.checkbox)
            Text(illustrations
                 ? "New decks get up to two pictures from OpenAI's image model, with the OpenAI key set for dictation. Only a short "
                    + "description of each picture is sent. Without a key the slides show without pictures."
                 : "Off: new decks use diagrams, animations and the project's own images and videos.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: The decks of the open presentation

    @ViewBuilder private func tree(_ presentation: Presentation) -> some View {
        let current = host.path(of: presentation).last?.deckID
        ForEach(nodes(from: presentation.overviewID, in: presentation, depth: 1)) { node in
            deckRow(node, in: presentation, current: current)
        }
        ForEach((host.requests[presentation.id] ?? [:]).values.sorted { $0.topic < $1.topic }, id: \.topic) { request in
            pending(request.topic, note: "generating… · not saved yet", depth: 2)
        }
        let roots = presentation.unattachedRoots
        if !roots.isEmpty {
            let unattached = roots.flatMap { nodes(from: $0.id, in: presentation, depth: 1, nests: true) }
            Divider().overlay(palette.border).padding(.leading, 28).padding(.top, 6)
            HStack(spacing: 6) {
                Text("UNATTACHED DECKS").uiFont(size: 11, weight: .semibold).kerning(0.5).foregroundColor(palette.textDim)
                    .lineLimit(1).minimumScaleFactor(0.8)
                PresentationCount(count: unattached.count)
            }
            .padding(.leading, 28).padding(.top, 8).padding(.bottom, 6)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Unattached decks, \(unattached.count)")
            ForEach(unattached) { node in
                deckRow(node, in: presentation, current: current)
            }
        }
    }

    /// The deck `start` and every deck reached from it, each once, in the order a reader meets them.
    /// The decks attached to the overview are one list, each saying where it is opened from; an unattached deck has the decks
    /// opened from it under it (`nests`), because nothing else leads to them.
    private func nodes(from start: String, in presentation: Presentation, depth: Int, nests: Bool = false) -> [Node] {
        var seen: Set<String> = [start]
        var result: [Node] = []
        func visit(_ deck: PresentationDeck, depth: Int, parent: PresentationDeck?) {
            result.append(Node(deck: deck, depth: depth, origin: Self.origin(of: deck, parent: parent)))
            for child in presentation.children(of: deck.id) where seen.insert(child.id).inserted {
                visit(child, depth: nests ? depth + 1 : depth, parent: deck)
            }
        }
        if let deck = presentation.deck(start) { visit(deck, depth: depth, parent: nil) }
        return result
    }

    private static let unmentioned = "topic no longer mentioned"

    private static func origin(of deck: PresentationDeck, parent: PresentationDeck?) -> String {
        guard let topic = deck.topic else { return "" }
        guard let parent else { return unmentioned }
        let slides = deck.mentions.filter { $0.deckID == parent.id }.map { String($0.slide + 1) }.joined(separator: ", ")
        return "topic “\(topic)” · \(parent.title) \(slides)"
    }

    private func deckRow(_ node: Node, in presentation: Presentation, current: String?) -> some View {
        let isCurrent = node.deck.id == current
        return Button { host.show(node.deck.id, in: presentation.id) } label: {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "rectangle.on.rectangle").font(.system(size: 10))
                    .foregroundColor(node.origin == Self.unmentioned ? palette.textDim : palette.accent).padding(.top, 3)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(node.deck.title).uiFont(size: 13, weight: isCurrent ? .semibold : .regular)
                            .foregroundColor(isCurrent ? palette.textBright : palette.text).lineLimit(1)
                        PresentationCount(count: node.deck.slides.count)
                        if host.stale[presentation.id]?.contains(node.deck.id) == true {
                            Circle().fill(palette.orange).frame(width: 6, height: 6)
                                .help("Sources changed since this deck was generated")
                                .accessibilityLabel("Sources changed")
                        }
                    }
                    if !node.origin.isEmpty {
                        (Text(node.origin).foregroundColor(palette.textDim)
                            + Text(wasReattached(node.deck, in: presentation) ? " re-attached" : "").bold().foregroundColor(palette.green))
                            .uiFont(size: 11).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(14 + node.depth * 14)).padding(.trailing, 8).padding(.vertical, 5)
            .background(isCurrent ? palette.bgActive : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Deck \(node.deck.title)")
    }

    /// Whether the regeneration whose result is on screen moved this deck to other slides.
    private func wasReattached(_ deck: PresentationDeck, in presentation: Presentation) -> Bool {
        host.regenerated[presentation.id]?.change.reattached.contains { $0.title == deck.title } == true
    }

    /// A deck that is being generated: it is in the tree, and not saved yet.
    private func pending(_ text: String, note: String?, depth: Int) -> some View {
        HStack(alignment: .top, spacing: 6) {
            ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 10, height: 10).padding(.top, 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(text).uiFont(size: note == nil ? 12 : 13).italic().foregroundColor(palette.textDim).lineLimit(1)
                if let note { Text(note).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1) }
            }
        }
        .padding(.leading, CGFloat(14 + depth * 14)).padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private func row(icon: String, title: String, count: Int? = nil, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 10)).foregroundColor(palette.textDim).frame(width: 12)
                Text(title).uiFont(size: 13, weight: isCurrent ? .semibold : .regular)
                    .foregroundColor(isCurrent ? palette.textBright : palette.text).lineLimit(1)
                if let count { PresentationCount(count: count) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
            .background(isCurrent && icon == "list.bullet" ? palette.bgActive : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("List entry \(title)")
    }
}
