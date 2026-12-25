import Foundation

// The saved form of a project presentation (interactive-project-presentation, REQ-005): a named presentation with its own decks. One
// deck is the overview; every other deck belongs to a topic, and there is at most one deck per topic in a presentation (DEC-009,
// DEC-011). A topic deck is linked to its parents by topic: `mentions` lists the slides that mention the topic, and is computed
// again whenever the decks change (`PresentationTopics`), so no single originating slide is stored (DEC-005).

/// What a slide shows beside its text.
public struct SlideVisual: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A diagram generated as HTML/SVG/CSS, saved as markup.
        case diagram
        /// A scripted animation generated as HTML/SVG/CSS, saved as markup (the first version generates no video files, DEC-004).
        case animation
        /// An image file of the project.
        case image
        /// A video file of the project.
        case video
        /// A static illustration made by the external generative model, saved as an image file.
        case illustration

        /// Whether the visual is generated markup rendered in the isolated web view.
        public var isMarkup: Bool { self == .diagram || self == .animation }
    }

    public var kind: Kind
    /// The HTML/SVG/CSS of a diagram or an animation.
    public var markup: String?
    /// The path of a project image or video, relative to the project folder.
    public var path: String?
    /// The file of a generated illustration in the presentation's media folder; nil when the illustration was not generated.
    public var file: String?
    /// What the illustration was asked to show.
    public var prompt: String?
    public var caption: String

    public init(kind: Kind, markup: String? = nil, path: String? = nil, file: String? = nil, prompt: String? = nil, caption: String = "") {
        self.kind = kind
        self.markup = markup
        self.path = path
        self.file = file
        self.prompt = prompt
        self.caption = caption
    }
}

/// The abstraction level of a presentation slide, ordered from general to specific.
public enum SlideLayer: String, Codable, Equatable, Comparable, Sendable, CaseIterable {
    /// High-level picture, purpose, end-to-end flow, and main system relationships.
    case overview
    /// Logical parts, responsibilities, and how components connect before code details.
    case architecture
    /// Internal design and code grounded in concepts already introduced.
    case implementation

    private var rank: Int {
        switch self {
        case .overview: return 0
        case .architecture: return 1
        case .implementation: return 2
        }
    }

    public static func < (lhs: SlideLayer, rhs: SlideLayer) -> Bool { lhs.rank < rhs.rank }

    /// Short reader-facing name for this abstraction level.
    public var label: String {
        switch self {
        case .overview: return "Overview"
        case .architecture: return "Logical structure"
        case .implementation: return "Code & internals"
        }
    }
}

public struct PresentationSlide: Codable, Equatable, Sendable {
    /// The short line above the title ("Purpose", "End-to-end scenario").
    public var kicker: String
    /// The slide's abstraction level in the general-to-specific progression; nil on legacy saved decks.
    public var layer: SlideLayer?
    public var title: String
    public var paragraphs: [String]
    /// The topics the generator suggests exploring from this slide.
    public var topics: [String]
    public var visual: SlideVisual?

    public init(kicker: String = "", layer: SlideLayer? = nil, title: String, paragraphs: [String] = [], topics: [String] = [],
                visual: SlideVisual? = nil) {
        self.kicker = kicker
        self.layer = layer
        self.title = title
        self.paragraphs = paragraphs
        self.topics = topics
        self.visual = visual
    }

    private enum CodingKeys: String, CodingKey {
        case kicker, layer, title, paragraphs, topics, visual
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kicker = try container.decodeIfPresent(String.self, forKey: .kicker) ?? ""
        layer = try container.decodeIfPresent(SlideLayer.self, forKey: .layer)
        title = try container.decode(String.self, forKey: .title)
        paragraphs = try container.decodeIfPresent([String].self, forKey: .paragraphs) ?? []
        topics = try container.decodeIfPresent([String].self, forKey: .topics) ?? []
        visual = try container.decodeIfPresent(SlideVisual.self, forKey: .visual)
    }

    /// The text a topic can be mentioned in.
    public var text: String { ([title] + paragraphs).joined(separator: "\n") }
}

/// A project file a deck relied on when it was generated, and what the file held then (DEC-005).
public struct DeckSource: Codable, Equatable, Sendable {
    public var path: String
    public var fingerprint: String

    public init(path: String, fingerprint: String) {
        self.path = path
        self.fingerprint = fingerprint
    }
}

/// One slide of the presentation that mentions a deck's topic.
public struct SlideMention: Codable, Equatable, Hashable, Sendable {
    public var deckID: String
    /// The slide's index in that deck, from 0.
    public var slide: Int

    public init(deckID: String, slide: Int) {
        self.deckID = deckID
        self.slide = slide
    }
}

public struct PresentationDeck: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// The topic the deck is about; nil for the overview.
    public var topic: String?
    public var title: String
    public var slides: [PresentationSlide]
    public var sources: [DeckSource]
    public var generatedAt: Date
    /// The deck's attachment: every slide of another deck that mentions its topic. Empty for the overview.
    public var mentions: [SlideMention]

    public init(id: String, topic: String?, title: String, slides: [PresentationSlide], sources: [DeckSource] = [],
                generatedAt: Date, mentions: [SlideMention] = []) {
        self.id = id
        self.topic = topic
        self.title = title
        self.slides = slides
        self.sources = sources
        self.generatedAt = generatedAt
        self.mentions = mentions
    }
}

public struct Presentation: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var createdAt: Date
    /// The deck the presentation opens with.
    public var overviewID: String
    public var decks: [PresentationDeck]

    public init(id: String, name: String, createdAt: Date, overview: PresentationDeck) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        overviewID = overview.id
        decks = [overview]
    }

    public func deck(_ id: String) -> PresentationDeck? { decks.first { $0.id == id } }

    public var overview: PresentationDeck? { deck(overviewID) }

    /// The saved deck of a topic, however the topic is written (`PresentationTopics.key`).
    public func deck(forTopic topic: String) -> PresentationDeck? {
        let key = PresentationTopics.key(topic)
        guard !key.isEmpty else { return nil }
        return decks.first { $0.topic.map(PresentationTopics.key) == key }
    }

    /// Adds the deck of a topic and attaches every topic deck again. Returns false, and adds nothing, when the topic already has a deck
    /// or the deck names no topic: a presentation never holds two decks for one topic.
    @discardableResult
    public mutating func add(_ deck: PresentationDeck) -> Bool {
        guard let topic = deck.topic, !PresentationTopics.key(topic).isEmpty, self.deck(forTopic: topic) == nil,
              self.deck(deck.id) == nil else { return false }
        decks.append(deck)
        attach()
        return true
    }

    /// Replaces the content of a saved deck with a new version of it. The deck keeps its identity and its topic, no other deck is
    /// touched, and every topic deck is attached again by topic.
    @discardableResult
    public mutating func regenerate(_ id: String, with version: PresentationDeck) -> Bool {
        guard let index = decks.firstIndex(where: { $0.id == id }) else { return false }
        decks[index].title = version.title
        decks[index].slides = version.slides
        decks[index].sources = version.sources
        decks[index].generatedAt = version.generatedAt
        attach()
        return true
    }

    /// Computes every topic deck's attachment again: the slides of the other decks that mention its topic.
    public mutating func attach() {
        for index in decks.indices {
            guard let topic = decks[index].topic else {
                decks[index].mentions = []
                continue
            }
            let own = decks[index].id
            decks[index].mentions = decks.filter { $0.id != own }.flatMap { parent in
                parent.slides.indices.filter { PresentationTopics.isMentioned(topic, on: parent.slides[$0]) }
                    .map { SlideMention(deckID: parent.id, slide: $0) }
            }
        }
    }

    /// The decks the reader can reach from the overview by following topics.
    public var attachedDeckIDs: Set<String> { reachable(from: [overviewID]) }

    /// The decks that can be reached from `start` through the slides that mention topics, `start` included.
    public func reachable(from start: [String]) -> Set<String> {
        var seen = Set(start.filter { deck($0) != nil })
        var queue = Array(seen)
        while let parent = queue.popLast() {
            for child in decks where !seen.contains(child.id) && child.mentions.contains(where: { $0.deckID == parent }) {
                seen.insert(child.id)
                queue.append(child.id)
            }
        }
        return seen
    }

    /// The decks no slide reachable from the overview mentions any more, as the list of unattached decks shows them: each entry is a
    /// deck that is opened from the list, and its nested decks stay reachable from its own slides (DEC-005).
    public var unattachedRoots: [PresentationDeck] {
        let attached = attachedDeckIDs
        let loose = decks.filter { !attached.contains($0.id) }
        let looseIDs = Set(loose.map(\.id))
        var covered: Set<String> = []
        var roots: [PresentationDeck] = []
        // First the decks nothing mentions, then one deck of every group that only mentions itself in a circle.
        let unmentioned = loose.filter { deck in !deck.mentions.contains { looseIDs.contains($0.deckID) } }
        for deck in unmentioned + loose where !covered.contains(deck.id) {
            roots.append(deck)
            covered.formUnion(reachable(from: [deck.id]))
        }
        return roots
    }

    /// The topic decks a deck leads to: the ones a slide of `deckID` mentions.
    public func children(of deckID: String) -> [PresentationDeck] {
        decks.filter { $0.id != deckID && $0.mentions.contains { $0.deckID == deckID } }
    }
}

/// What changed for the child decks when a deck was regenerated: where each one is attached now.
public struct PresentationReattachment: Equatable, Sendable {
    public struct Moved: Equatable, Sendable {
        public let title: String
        /// Slide numbers (from 1) of the regenerated deck that mentioned the topic before and mention it now.
        public let before: [Int]
        public let after: [Int]
    }

    /// The child decks whose topic the new version still mentions.
    public let reattached: [Moved]
    /// The child decks that are not reachable from the overview any more (their nested decks included).
    public let unattached: [String]

    /// Compares the attachments of `deckID`'s children before and after its regeneration.
    public init(deckID: String, before: Presentation, after: Presentation) {
        func slides(_ deck: PresentationDeck) -> [Int] {
            deck.mentions.filter { $0.deckID == deckID }.map { $0.slide + 1 }.sorted()
        }
        reattached = before.children(of: deckID).compactMap { old in
            guard let new = after.deck(old.id) else { return nil }
            let now = slides(new)
            return now.isEmpty ? nil : Moved(title: old.title, before: slides(old), after: now)
        }
        let wasAttached = before.attachedDeckIDs
        let isAttached = after.attachedDeckIDs
        unattached = after.decks.filter { wasAttached.contains($0.id) && !isAttached.contains($0.id) }.map(\.title)
    }
}
