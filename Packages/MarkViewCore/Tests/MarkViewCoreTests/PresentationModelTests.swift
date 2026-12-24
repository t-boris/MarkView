import Foundation
import XCTest
@testable import MarkViewCore

/// The saved form of a presentation: one deck per topic, attachment by topic, the unattached list and the reader's path.
final class PresentationModelTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    private func slide(_ title: String, _ text: String, topics: [String] = []) -> PresentationSlide {
        PresentationSlide(title: title, paragraphs: [text], topics: topics)
    }

    private func deck(_ id: String, topic: String?, _ slides: [PresentationSlide]) -> PresentationDeck {
        PresentationDeck(id: id, topic: topic, title: topic ?? "Project overview", slides: slides, generatedAt: day)
    }

    /// An overview whose slides 3 and 4 mention Search and whose slide 1 mentions Workspace, as in the preview.
    private func tour() -> Presentation {
        Presentation(id: "p1", name: "Project tour", createdAt: day, overview: deck("overview", topic: nil, [
            slide("Purpose", "MarkView turns a folder into a workspace.", topics: ["Workspace"]),
            slide("Start", "Open the folder."),
            slide("Scenario", "A teammate runs Search for a term.", topics: ["Search"]),
            slide("Documents meet code", "A document found through search is read by the scanner.")
        ]))
    }

    func testTopicKeyTreatsCaseSpacesAndPunctuationAsTheSameTopic() {
        XCTAssertEqual(PresentationTopics.key("Search"), PresentationTopics.key("  “search”. "))
        XCTAssertEqual(PresentationTopics.key("Architecture   Scanner"), "architecture scanner")
        XCTAssertNotEqual(PresentationTopics.key("Search"), PresentationTopics.key("Searching"))
        XCTAssertEqual(PresentationTopics.requestable("  path\n mentions, "), "path mentions")
        XCTAssertNil(PresentationTopics.requestable("—"))
        XCTAssertNil(PresentationTopics.requestable("a"))
        XCTAssertNil(PresentationTopics.requestable(String(repeating: "word ", count: 40)))
    }

    func testASlideMentionsATopicAsWholeWordsOrAsASuggestion() {
        let text = slide("Scenario", "A teammate runs Search for a term; researchers do not.")
        XCTAssertTrue(PresentationTopics.isMentioned("search", on: text))
        XCTAssertFalse(PresentationTopics.isMentioned("research", on: slide("S", "A teammate runs Search.")))
        XCTAssertFalse(PresentationTopics.isMentioned("Sear", on: text))
        XCTAssertTrue(PresentationTopics.isMentioned("Indexing", on: slide("S", "Nothing here.", topics: ["indexing"])))
        let ranges = PresentationTopics.ranges(of: ["Scanner", "Architecture Scanner"], in: "The Architecture Scanner, a scanner.")
        XCTAssertEqual(ranges.map(\.topic), ["Architecture Scanner", "Scanner"])
    }

    func testADeckIsAttachedToEverySlideThatMentionsItsTopicAndThereIsOneDeckPerTopic() {
        var tour = tour()
        XCTAssertTrue(tour.add(deck("search", topic: "Search", [slide("Results", "Indexing happens in the background.")])))
        XCTAssertEqual(tour.deck("search")?.mentions, [SlideMention(deckID: "overview", slide: 2), SlideMention(deckID: "overview", slide: 3)])
        // The same topic in another wording is the same deck: nothing is added.
        XCTAssertFalse(tour.add(deck("search-2", topic: " search ", [slide("Other", "Text.")])))
        XCTAssertEqual(tour.decks.map(\.id), ["overview", "search"])
        XCTAssertEqual(tour.deck(forTopic: "SEARCH")?.id, "search")
        // A deck without a topic is not a topic deck.
        XCTAssertFalse(tour.add(deck("loose", topic: nil, [slide("x", "y")])))
    }

    func testADeckMentionedInSeveralDecksIsReachableFromEachOfThem() {
        var tour = tour()
        tour.add(deck("search", topic: "Search", [slide("Results", "Indexing happens when the Workspace opens.")]))
        tour.add(deck("workspace", topic: "Workspace", [slide("One window", "Documents in tabs.")]))
        XCTAssertEqual(Set(tour.deck("workspace")?.mentions.map(\.deckID) ?? []), ["overview", "search"])
        XCTAssertEqual(tour.children(of: "search").map(\.id), ["workspace"])
        XCTAssertTrue(tour.unattachedRoots.isEmpty)
    }

    func testRegeneratingAParentKeepsChildrenAndAttachesThemByTopic() {
        var tour = tour()
        tour.add(deck("search", topic: "Search", [slide("Results", "Indexing happens in the background.")]))
        tour.add(deck("indexing", topic: "Indexing", [slide("Entries", "Each document becomes entries.")]))
        tour.add(deck("workspace", topic: "Workspace", [slide("One window", "Documents in Tabs.")]))
        tour.add(deck("tabs", topic: "Tabs", [slide("Tabs", "One per document.")]))
        let before = tour
        // The new overview has other slide numbers for Search and does not mention Workspace any more.
        let version = deck("ignored", topic: nil, [
            slide("Purpose", "MarkView is a place for thinking."),
            slide("Open", "Open the folder."),
            slide("Read", "Read a document."),
            slide("Find", "The teammate types a term into Search."),
            slide("Follow", "Follow a link."),
            slide("Again", "Search again from the document.")
        ])
        XCTAssertTrue(tour.regenerate("overview", with: version))

        XCTAssertEqual(tour.decks.map(\.id), ["overview", "search", "indexing", "workspace", "tabs"])
        for id in ["search", "indexing", "workspace", "tabs"] {
            XCTAssertEqual(tour.deck(id)?.slides, before.deck(id)?.slides, "\(id) keeps its content")
        }
        XCTAssertEqual(tour.deck("search")?.mentions, [SlideMention(deckID: "overview", slide: 3), SlideMention(deckID: "overview", slide: 5)])
        XCTAssertEqual(tour.deck("workspace")?.mentions, [])
        // Workspace is unattached and brings its nested deck; Tabs is not listed on its own.
        XCTAssertEqual(tour.unattachedRoots.map(\.id), ["workspace"])
        XCTAssertEqual(tour.children(of: "workspace").map(\.id), ["tabs"])
        XCTAssertEqual(tour.attachedDeckIDs, ["overview", "search", "indexing"])

        let summary = PresentationReattachment(deckID: "overview", before: before, after: tour)
        XCTAssertEqual(summary.reattached, [.init(title: "Search", before: [3, 4], after: [4, 6])])
        XCTAssertEqual(summary.unattached, ["Workspace", "Tabs"])
    }

    func testDecksThatOnlyMentionEachOtherAreStillListedAsUnattached() {
        var tour = tour()
        tour.add(deck("a", topic: "Alpha", [slide("Alpha", "Leads to Beta.")]))
        tour.add(deck("b", topic: "Beta", [slide("Beta", "Leads back to Alpha.")]))
        XCTAssertEqual(tour.unattachedRoots.map(\.id), ["a"])
        XCTAssertEqual(tour.reachable(from: ["a"]), ["a", "b"])
    }

    func testThePathIsOneChainAndReturningLeadsToTheSlideTheReaderCameFrom() {
        var tour = tour()
        tour.add(deck("search", topic: "Search", [slide("A", "Indexing."), slide("B", "Indexing again.")]))
        tour.add(deck("indexing", topic: "Indexing", [slide("Entries", "Text.")]))
        var path = ReaderPath.restored([], in: tour)
        XCTAssertEqual(path, [ReaderStep(deckID: "overview", slide: 0)])
        path = ReaderPath.moved(path, by: 2, in: tour)
        path = ReaderPath.entering("search", from: path)
        path = ReaderPath.moved(path, by: 1, in: tour)
        path = ReaderPath.entering("indexing", from: path)
        XCTAssertEqual(path.map(\.deckID), ["overview", "search", "indexing"])
        path = ReaderPath.returned(path)
        XCTAssertEqual(path.last, ReaderStep(deckID: "search", slide: 1))
        path = ReaderPath.returned(path)
        XCTAssertEqual(path, [ReaderStep(deckID: "overview", slide: 2)])
        // The same deck from another slide: returning leads to that slide, not to the first one it was opened from.
        path = ReaderPath.entering("search", from: ReaderPath.moved(path, by: 1, in: tour))
        XCTAssertEqual(ReaderPath.returned(path), [ReaderStep(deckID: "overview", slide: 3)])
        // The first level never goes away, and a slide never leaves its deck.
        XCTAssertEqual(ReaderPath.returned(ReaderPath.returned(path)).count, 1)
        XCTAssertEqual(ReaderPath.moved(path, by: 50, in: tour).last?.slide, 1)
        XCTAssertEqual(ReaderPath.moved(path, by: -50, in: tour).last?.slide, 0)
        XCTAssertEqual(ReaderPath.returned(path, toLevel: 0).map(\.deckID), ["overview"])
    }

    func testASavedPathIsRestoredForThePresentationAsItIsNow() {
        var tour = tour()
        tour.add(deck("search", topic: "Search", [slide("A", "Text."), slide("B", "Text.")]))
        let saved = [ReaderStep(deckID: "overview", slide: 9), ReaderStep(deckID: "search", slide: 1), ReaderStep(deckID: "gone", slide: 0),
                     ReaderStep(deckID: "search", slide: 0)]
        XCTAssertEqual(ReaderPath.restored(saved, in: tour),
                       [ReaderStep(deckID: "overview", slide: 3), ReaderStep(deckID: "search", slide: 1)])
        XCTAssertEqual(ReaderPath.restored([ReaderStep(deckID: "gone")], in: tour), [ReaderStep(deckID: "overview")])
        XCTAssertEqual(ReaderPath.standalone("search"), [ReaderStep(deckID: "search")])
    }

    func testADeckPickedFromTheListIsReachedThroughTheSlidesThatMentionIt() {
        var tour = tour()
        tour.add(deck("search", topic: "Search", [slide("A", "Text."), slide("B", "Indexing here.")]))
        tour.add(deck("indexing", topic: "Indexing", [slide("Entries", "Text.")]))
        tour.add(deck("alpha", topic: "Alpha", [slide("Alpha", "Leads to Beta.")]))
        tour.add(deck("beta", topic: "Beta", [slide("Beta", "Text.")]))
        let start = [ReaderStep(deckID: "overview", slide: 1)]
        XCTAssertEqual(ReaderPath.route(to: "indexing", in: tour, from: start),
                       [ReaderStep(deckID: "overview", slide: 2), ReaderStep(deckID: "search", slide: 1), ReaderStep(deckID: "indexing")])
        // A deck already on the path keeps the positions of the levels before it.
        let deep = [ReaderStep(deckID: "overview", slide: 3), ReaderStep(deckID: "search", slide: 1), ReaderStep(deckID: "indexing")]
        XCTAssertEqual(ReaderPath.route(to: "search", in: tour, from: deep), Array(deep.prefix(2)))
        XCTAssertEqual(ReaderPath.route(to: "overview", in: tour, from: deep), Array(deep.prefix(1)))
        // An unattached deck is its own start, and its nested deck opens from it.
        XCTAssertEqual(ReaderPath.route(to: "beta", in: tour, from: deep), [ReaderStep(deckID: "alpha"), ReaderStep(deckID: "beta")])
        XCTAssertEqual(ReaderPath.route(to: "overview", in: tour, from: [ReaderStep(deckID: "alpha")]), [ReaderStep(deckID: "overview")])
    }

    func testOfferedTopicsAreTheSuggestedOnesAndTheKnownOnesTheSlideMentions() {
        var tour = tour()
        tour.add(deck("search", topic: "Search", [slide("Results", "Search runs while Indexing goes on.", topics: ["Ranking", "search"])]))
        let overview = tour.decks[0], search = tour.decks[1]
        XCTAssertEqual(PresentationTopics.offered(on: overview.slides[3], of: overview, known: ["Search", "Indexing"]), ["Search"])
        // A deck never offers its own topic, and a topic is offered once.
        XCTAssertEqual(PresentationTopics.offered(on: search.slides[0], of: search, known: ["Search", "Indexing", "ranking"]),
                       ["Ranking", "Indexing"])
    }

    func testAPresentationSurvivesItsSavedForm() throws {
        var tour = tour()
        var visual = SlideVisual(kind: .animation, markup: "<svg></svg>", caption: "The scenario")
        tour.decks[0].slides[2].visual = visual
        visual = SlideVisual(kind: .illustration, file: "overview-0.png", prompt: "A workspace", caption: "")
        tour.decks[0].slides[0].visual = visual
        tour.decks[0].sources = [DeckSource(path: "README.md", fingerprint: "abc")]
        tour.add(deck("search", topic: "Search", [slide("A", "Text.")]))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(Presentation.self, from: encoder.encode(tour)), tour)
    }
}
