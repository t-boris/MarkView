import Foundation

/// The rules of topics in a presentation: when two wordings are the same topic, when a slide mentions a topic, and which topics a
/// slide offers (interactive-project-presentation, REQ-003, DEC-009).
public enum PresentationTopics {
    /// The longest topic a reader can request.
    public static let maxLength = 80

    /// What identifies a topic: its words in lower case, without the punctuation around it and with single spaces. "Search", "search"
    /// and " “Search”. " are one topic.
    public static func key(_ topic: String) -> String {
        let words = topic.lowercased().split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        let joined = words.joined(separator: " ")
        return joined.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols).union(.whitespacesAndNewlines))
    }

    /// A topic as the reader asked for it, ready to be requested: nil when the text is not a meaningful term (no letter or digit, a
    /// single character, or longer than `maxLength`).
    public static func requestable(_ text: String) -> String? {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        let trimmed = words.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols).union(.whitespaces))
        guard trimmed.count >= 2, trimmed.count <= maxLength, trimmed.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return trimmed
    }

    /// Whether `slide` mentions `topic`: it suggests the topic, or its text holds the topic as whole words (letter case aside).
    public static func isMentioned(_ topic: String, on slide: PresentationSlide) -> Bool {
        let wanted = key(topic)
        guard !wanted.isEmpty else { return false }
        if slide.topics.contains(where: { key($0) == wanted }) { return true }
        return !ranges(of: [topic], in: slide.text).isEmpty
    }

    /// Where `topics` occur in `text` as whole words, in the order of the text and without overlaps (a longer topic wins over a
    /// shorter one that starts at the same place). Each range comes with the topic it stands for.
    public static func ranges(of topics: [String], in text: String) -> [(range: Range<String.Index>, topic: String)] {
        var found: [(range: Range<String.Index>, topic: String)] = []
        for topic in topics.sorted(by: { $0.count > $1.count }) {
            let phrase = topic.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key(phrase).isEmpty else { continue }
            var search = text.startIndex..<text.endIndex
            while let hit = text.range(of: phrase, options: [.caseInsensitive, .diacriticInsensitive], range: search) {
                search = hit.upperBound..<text.endIndex
                guard isWholeWord(hit, in: text), !found.contains(where: { $0.range.overlaps(hit) }) else { continue }
                found.append((hit, topic))
            }
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func isWholeWord(_ range: Range<String.Index>, in text: String) -> Bool {
        func isWordCharacter(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        if range.lowerBound > text.startIndex, isWordCharacter(text[text.index(before: range.lowerBound)]) { return false }
        if range.upperBound < text.endIndex, isWordCharacter(text[range.upperBound]) { return false }
        return true
    }

    /// The topics a slide of `deck` offers, in order and each once: the suggested ones, then every topic of `known` (the saved decks
    /// and the requests of this session) that the slide mentions. The deck's own topic is never offered on its own slides.
    public static func offered(on slide: PresentationSlide, of deck: PresentationDeck, known: [String]) -> [String] {
        let own = deck.topic.map(key) ?? ""
        var seen: Set<String> = [own, ""]
        var offered: [String] = []
        for topic in slide.topics + known.filter({ isMentioned($0, on: slide) }) where seen.insert(key(topic)).inserted {
            offered.append(topic)
        }
        return offered
    }
}

/// The reader's place in a presentation: a single chain of decks, each with the slide the reader is on. The last step is the deck
/// on screen; returning removes it and shows the step before, which is the slide the reader came from (REQ-004, DEC-009).
public struct ReaderStep: Codable, Equatable, Sendable {
    public var deckID: String
    /// The slide's index in the deck, from 0.
    public var slide: Int

    public init(deckID: String, slide: Int = 0) {
        self.deckID = deckID
        self.slide = slide
    }
}

public enum ReaderPath {
    /// A saved path made valid for the presentation as it is now: it ends before the first deck that no longer exists, every slide
    /// position lies inside its deck, and an empty path starts at the first slide of the overview.
    public static func restored(_ path: [ReaderStep], in presentation: Presentation) -> [ReaderStep] {
        var valid: [ReaderStep] = []
        for step in path {
            guard let deck = presentation.deck(step.deckID), !deck.slides.isEmpty else { break }
            valid.append(ReaderStep(deckID: deck.id, slide: min(max(step.slide, 0), deck.slides.count - 1)))
        }
        return valid.isEmpty ? [ReaderStep(deckID: presentation.overviewID)] : valid
    }

    /// The path after the reader opens `deckID` from the slide they are on: one more level, at its first slide.
    public static func entering(_ deckID: String, from path: [ReaderStep]) -> [ReaderStep] {
        path + [ReaderStep(deckID: deckID)]
    }

    /// The path after returning one level; the first level stays.
    public static func returned(_ path: [ReaderStep]) -> [ReaderStep] {
        path.count > 1 ? Array(path.dropLast()) : path
    }

    /// The path cut back to `level` (0 is the first deck of the chain).
    public static func returned(_ path: [ReaderStep], toLevel level: Int) -> [ReaderStep] {
        guard level >= 0, level < path.count else { return path }
        return Array(path.prefix(level + 1))
    }

    /// The path with the current deck moved by `delta` slides, inside the deck.
    public static func moved(_ path: [ReaderStep], by delta: Int, in presentation: Presentation) -> [ReaderStep] {
        guard var last = path.last, let deck = presentation.deck(last.deckID), !deck.slides.isEmpty else { return path }
        last.slide = min(max(last.slide + delta, 0), deck.slides.count - 1)
        return Array(path.dropLast()) + [last]
    }

    /// The path of a deck opened from the list of unattached decks: the deck alone.
    public static func standalone(_ deckID: String) -> [ReaderStep] { [ReaderStep(deckID: deckID)] }

    /// The path that shows a deck picked from the list of decks rather than from a slide. A deck already on the path is returned
    /// to, with the positions the reader had. Any other deck is reached the way a reader would reach it: from the overview (or
    /// from the unattached deck it hangs under) through the first slide of each deck that mentions the next one.
    public static func route(to deckID: String, in presentation: Presentation, from path: [ReaderStep]) -> [ReaderStep] {
        if let level = path.firstIndex(where: { $0.deckID == deckID }) { return Array(path.prefix(level + 1)) }
        for start in [presentation.overviewID] + presentation.unattachedRoots.map(\.id) {
            if let chain = chain(from: start, to: deckID, in: presentation) { return chain }
        }
        return standalone(deckID)
    }

    private static func chain(from start: String, to target: String, in presentation: Presentation) -> [ReaderStep]? {
        var openedFrom: [String: SlideMention] = [:]
        var seen: Set<String> = [start]
        var queue = [start]
        while !queue.isEmpty, !seen.contains(target) {
            let current = queue.removeFirst()
            for child in presentation.children(of: current) where seen.insert(child.id).inserted {
                openedFrom[child.id] = child.mentions.first { $0.deckID == current }
                queue.append(child.id)
            }
        }
        guard seen.contains(target) else { return nil }
        var steps = [ReaderStep(deckID: target)]
        while let mention = openedFrom[steps[0].deckID] {
            steps.insert(ReaderStep(deckID: mention.deckID, slide: mention.slide), at: 0)
        }
        return steps
    }
}
