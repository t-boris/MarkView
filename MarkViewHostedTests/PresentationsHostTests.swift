import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The Presentations tool on a small project with a scripted assistant (interactive-project-presentation, REQ-001 to REQ-005).
@MainActor
final class PresentationsHostTests: XCTestCase {
    private var scenario: PresentationScenario!

    override func tearDown() async throws {
        scenario?.host.close()
        scenario?.fixture.remove()
        scenario = nil
    }

    private func start(_ pictures: PresentationScenario.Pictures = .notConfigured) throws -> PresentationScenario {
        scenario = try PresentationScenario(pictures: pictures)
        return scenario
    }

    // MARK: REQ-001

    func testANewPresentationIsGeneratedFromTheFilesVersionControlKeepsAndNeverFromSecretOnes() async throws {
        let scenario = try start()
        let host = scenario.host
        XCTAssertEqual(host.screen, .list)
        XCTAssertTrue(host.presentations.isEmpty)

        scenario.script.hold("overview")
        host.createPresentation()
        // No confirmation: the generation runs at once, and the notice names the provider while it does.
        XCTAssertEqual(host.screen, .creating)
        XCTAssertNotNil(host.creating)
        XCTAssertFalse(host.providerName.isEmpty)
        let asked = await scenario.wait { scenario.script.count(of: "overview") == 1 }
        XCTAssertTrue(asked)
        XCTAssertTrue(host.presentations.isEmpty, "nothing is listed before the overview is complete")
        scenario.script.release("overview")
        let shown = await scenario.wait { host.open != nil }
        XCTAssertTrue(shown, host.problem ?? "")
        await host.settle()

        let request = try XCTUnwrap(scenario.script.seen.first)
        for marker in PresentationFixture.publicMarkers { XCTAssertTrue(request.prompt.contains(marker), marker) }
        for marker in PresentationFixture.secretMarkers { XCTAssertFalse(request.prompt.contains(marker), marker) }
        for name in [".env", "credentials.json", "server.pem", "private/notes.md", "private/secret.png"] {
            XCTAssertFalse(request.prompt.contains(name), "\(name) is named in the request")
        }
        XCTAssertNil(request.readableFolder, "the assistant reads the project only through the request")

        let presentation = try XCTUnwrap(host.open)
        let overview = try XCTUnwrap(presentation.overview)
        XCTAssertEqual(overview.slides.map(\.title), ["Purpose", "Start", "Find", "Read"])
        XCTAssertEqual(scenario.position, ReaderStep(deckID: presentation.overviewID, slide: 0))
        // A project image the request offered is shown; a picture from an ignored folder is not on any slide.
        XCTAssertEqual(overview.slides[1].visual?.path, "docs/shot.png")
        XCTAssertNil(overview.slides[2].visual)
        let saved = try String(contentsOf: scenario.savedFile(presentation.id), encoding: .utf8)
        for marker in PresentationFixture.secretMarkers + ["private/secret.png"] { XCTAssertFalse(saved.contains(marker), marker) }
    }

    func testEveryNewPresentationIsAddedWithItsOwnNameAndACancelledOneSavesNothing() async throws {
        let scenario = try start()
        let host = scenario.host
        let first = try await scenario.create()
        let firstFile = try Data(contentsOf: scenario.savedFile(first.id))
        host.showList()
        let second = try await scenario.create()
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(first.name, second.name)
        XCTAssertEqual(host.presentations.map(\.id), [second.id, first.id])
        XCTAssertEqual(host.added, second.id)
        XCTAssertEqual(try Data(contentsOf: scenario.savedFile(first.id)), firstFile, "the earlier presentation is unchanged")

        // A third one is cancelled while its overview is being generated.
        host.showList()
        scenario.script.hold("overview")
        host.createPresentation()
        let asked = await scenario.wait { scenario.script.count(of: "overview") == 3 }
        XCTAssertTrue(asked)
        host.cancelCreation()
        XCTAssertEqual(host.screen, .list)
        let stopped = await scenario.wait { scenario.script.cancellations == 1 }
        XCTAssertTrue(stopped, "the assistant's run is cancelled")
        await host.settle()
        XCTAssertEqual(host.presentations.count, 2)
        let folders = try FileManager.default.contentsOfDirectory(atPath: scenario.fixture.root.appendingPathComponent(".dde/presentations").path)
        XCTAssertEqual(Set(folders), [".gitignore", first.id, second.id])

        // Opening a saved one generates nothing.
        host.open(first.id)
        XCTAssertEqual(host.open?.id, first.id)
        XCTAssertEqual(scenario.script.seen.count, 3)
    }

    func testAFailedOverviewLeavesTheListAsItWas() async throws {
        let scenario = try start()
        scenario.script.fail("overview")
        scenario.host.createPresentation()
        let failed = await scenario.wait { scenario.host.problem != nil }
        XCTAssertTrue(failed)
        XCTAssertEqual(scenario.host.screen, .list)
        XCTAssertNil(scenario.host.creating)
        XCTAssertTrue(scenario.host.presentations.isEmpty)
        await scenario.host.settle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: scenario.fixture.root.appendingPathComponent(".dde/presentations").path))
    }

    // MARK: REQ-002

    func testIllustrationsAreSavedAsImageFilesAndASlideShowsWithoutTheService() async throws {
        var scenario = try start(.drawn)
        var presentation = try await scenario.create()
        var visual = try XCTUnwrap(presentation.overview?.slides[0].visual)
        XCTAssertEqual(visual.kind, .illustration)
        let file = try XCTUnwrap(visual.file)
        let url = try XCTUnwrap(PresentationFiles(root: scenario.fixture.root).mediaURL(file, of: presentation.id))
        XCTAssertEqual(try Data(contentsOf: url), PresentationFixture.png)
        XCTAssertTrue(scenario.script.seen[0].prompt.contains("\"illustration\""))
        // Diagrams are kept as markup in the presentation's file.
        XCTAssertEqual(presentation.overview?.slides[3].visual?.kind, .diagram)
        XCTAssertTrue(try String(contentsOf: scenario.savedFile(presentation.id), encoding: .utf8).contains("viewBox"))
        try await tearDown()

        // The service fails: the slide keeps its text and has no picture file.
        scenario = try start(.failing)
        presentation = try await scenario.create()
        visual = try XCTUnwrap(presentation.overview?.slides[0].visual)
        XCTAssertNil(visual.file)
        XCTAssertEqual(presentation.overview?.slides[0].title, "Purpose")
        try await tearDown()

        // No service: the assistant is not offered illustrations, and one it sends anyway is dropped.
        scenario = try start(.notConfigured)
        presentation = try await scenario.create()
        XCTAssertFalse(scenario.script.seen[0].prompt.contains("\"illustration\""))
        XCTAssertNil(presentation.overview?.slides[0].visual)
        XCTAssertEqual(presentation.overview?.slides.count, 4)
    }

    func testThePictureOfTheImageServiceIsReadOnlyWhenItIsAPicture() throws {
        func body(_ data: Data) -> Data {
            Data(PresentationAssistantScript.json(["data": [["b64_json": data.base64EncodedString()]]]).utf8)
        }
        XCTAssertEqual(try PresentationIllustrator.picture(in: body(PresentationFixture.png)), PresentationFixture.png)
        XCTAssertThrowsError(try PresentationIllustrator.picture(in: body(Data("<html>not a picture</html>".utf8))))
        XCTAssertThrowsError(try PresentationIllustrator.picture(in: Data("{\"error\": {\"message\": \"no\"}}".utf8)))
        XCTAssertThrowsError(try PresentationIllustrator.picture(in: Data()))
    }

    // MARK: REQ-003

    func testATopicIsGeneratedInTheBackgroundOnceAndOpensOnlyWhenTheReaderOpensIt() async throws {
        let scenario = try start()
        let host = scenario.host
        let created = try await scenario.create()
        let id = created.id
        host.move(by: 2)
        scenario.script.hold("Search")
        host.request("Search")
        // The reader stays on the slide and can go on; the topic is generating on every slide that mentions it.
        XCTAssertEqual(scenario.position, ReaderStep(deckID: "overview", slide: 2))
        XCTAssertEqual(host.state(of: "search", in: created), .generating)
        XCTAssertTrue(host.isGenerating(in: id))
        let asked = await scenario.wait { scenario.script.count(of: "Search") == 1 }
        XCTAssertTrue(asked)
        host.move(by: 1)
        XCTAssertEqual(scenario.position?.slide, 3)
        host.request("search")
        host.request("Search")
        XCTAssertEqual(scenario.script.count(of: "Search"), 1, "asking again from another slide starts no second generation")
        XCTAssertEqual(host.requests[id]?.count, 1)
        XCTAssertNil(host.presentation(id)?.deck(forTopic: "Search"), "nothing is saved while it is generating")

        scenario.script.release("Search")
        let ready = await scenario.wait { host.presentation(id)?.deck(forTopic: "Search") != nil }
        XCTAssertTrue(ready)
        await host.settle()
        var presentation = try XCTUnwrap(host.open)
        XCTAssertEqual(host.state(of: "Search", in: presentation), .ready)
        XCTAssertEqual(scenario.position, ReaderStep(deckID: "overview", slide: 3), "a ready deck does not open by itself")
        let deck = try XCTUnwrap(presentation.deck(forTopic: "Search"))
        XCTAssertEqual(deck.mentions, [SlideMention(deckID: "overview", slide: 2), SlideMention(deckID: "overview", slide: 3)])
        // The topic prompt was built from the same filtered project.
        let prompt = try XCTUnwrap(scenario.script.seen.last?.prompt)
        for marker in PresentationFixture.secretMarkers { XCTAssertFalse(prompt.contains(marker), marker) }

        // REQ-004: opened from slide 4, it returns to slide 4; opened from slide 3, the same deck returns to slide 3.
        host.enter("Search")
        XCTAssertEqual(host.path(of: presentation).map(\.deckID), ["overview", deck.id])
        host.move(by: 1)
        host.back()
        XCTAssertEqual(scenario.position, ReaderStep(deckID: "overview", slide: 3))
        XCTAssertEqual(host.arrival, .returned(slide: 4, from: "Search"))
        host.move(by: -1)
        host.enter("Search")
        XCTAssertEqual(scenario.position, ReaderStep(deckID: deck.id, slide: 0))
        host.back()
        XCTAssertEqual(scenario.position, ReaderStep(deckID: "overview", slide: 2))
        XCTAssertEqual(scenario.script.count(of: "Search"), 1, "the saved deck is reused from every slide")

        // A term that is not among the suggestions can be asked for as well, and a nested deck extends the one chain.
        host.enter("Search")
        host.move(by: 1)
        host.request("  relies on ")
        let nested = await scenario.wait { host.presentation(id)?.deck(forTopic: "relies on") != nil }
        XCTAssertTrue(nested)
        presentation = try XCTUnwrap(host.open)
        host.enter("relies on")
        XCTAssertEqual(host.path(of: presentation).map(\.slide), [2, 1, 0])
        host.back()
        XCTAssertEqual(scenario.position, ReaderStep(deckID: deck.id, slide: 1))
        host.back()
        XCTAssertEqual(scenario.position, ReaderStep(deckID: "overview", slide: 2))
    }

    func testAFailedOrCancelledTopicSavesNothingAndCanBeRequestedAgain() async throws {
        let scenario = try start()
        let host = scenario.host
        let created = try await scenario.create()
        let id = created.id
        let before = try Data(contentsOf: scenario.savedFile(id))
        host.move(by: 2)

        scenario.script.fail("Search")
        host.request("Search")
        let failed = await scenario.wait { if case .failed = host.state(of: "Search", in: created) { return true } else { return false } }
        XCTAssertTrue(failed)
        await host.settle()
        XCTAssertEqual(host.presentation(id)?.decks.count, 1)
        XCTAssertEqual(try Data(contentsOf: scenario.savedFile(id)), before)
        XCTAssertEqual(scenario.position, ReaderStep(deckID: "overview", slide: 2))

        // Cancelled while generating: no deck, no failure, and the topic is as it was before it was asked for.
        scenario.script.fail("Search", false)
        scenario.script.hold("Search")
        host.request("Search")
        XCTAssertEqual(host.state(of: "Search", in: created), .generating)
        let asked = await scenario.wait { scenario.script.count(of: "Search") == 2 }
        XCTAssertTrue(asked)
        host.cancelRequest("Search", in: id)
        XCTAssertEqual(host.state(of: "Search", in: created), .idle)
        let stopped = await scenario.wait { scenario.script.cancellations == 1 }
        XCTAssertTrue(stopped)
        await host.settle()
        XCTAssertEqual(try Data(contentsOf: scenario.savedFile(id)), before)

        // Asked for again, it is generated and saved.
        host.request("Search")
        let ready = await scenario.wait { host.presentation(id)?.deck(forTopic: "Search") != nil }
        XCTAssertTrue(ready)
        XCTAssertEqual(scenario.script.count(of: "Search"), 3)
    }

    func testOnlyAFewTopicsAreGeneratedAtATime() async throws {
        let scenario = try start()
        let host = scenario.host
        let created = try await scenario.create()
        let topics = ["Alpha", "Beta", "Gamma", "Delta"]
        topics.forEach(scenario.script.hold)
        topics.forEach(host.request)
        XCTAssertEqual(host.requests[created.id]?.count, PresentationsHost.topicLimit)
        XCTAssertEqual(host.state(of: "Delta", in: created), .idle)
        XCTAssertNotNil(host.problem)
        topics.forEach(scenario.script.release)
        let ready = await scenario.wait { host.presentation(created.id)?.decks.count == 4 }
        XCTAssertTrue(ready)
    }

    // MARK: REQ-004, REQ-005

    func testThePathIsRestoredOnReopeningAndPresentationsKeepTheirOwnDecks() async throws {
        let scenario = try start()
        var host = scenario.host
        let first = try await scenario.create()
        host.move(by: 2)
        host.request("Search")
        var ready = await scenario.wait { host.presentation(first.id)?.deck(forTopic: "Search") != nil }
        XCTAssertTrue(ready)
        host.enter("Search")
        host.move(by: 1)
        host.request("Indexing")
        ready = await scenario.wait { host.presentation(first.id)?.deck(forTopic: "Indexing") != nil }
        XCTAssertTrue(ready)
        host.enter("Indexing")
        host.move(by: 2)
        let path = host.path(of: try XCTUnwrap(host.open))
        XCTAssertEqual(path.map(\.slide), [2, 1, 2])

        host.showList()
        let second = try await scenario.create()
        host.move(by: 1)
        let asked = scenario.script.seen.count
        let saved = try XCTUnwrap(host.presentation(first.id))

        await scenario.reopen()
        host = scenario.host
        let loaded = await scenario.wait { host.presentations.count == 2 }
        XCTAssertTrue(loaded)
        XCTAssertEqual(host.screen, .list)
        XCTAssertEqual(PresentationScenario.content(host.presentation(first.id)), PresentationScenario.content(saved),
                       "the decks come back as they were saved")
        XCTAssertEqual(host.presentation(second.id)?.decks.count, 1, "a deck of one presentation is not in another")
        XCTAssertNil(host.presentation(second.id)?.deck(forTopic: "Search"))

        host.open(first.id)
        XCTAssertEqual(host.path(of: saved), path)
        XCTAssertEqual(host.arrival, .restored)
        host.back()
        XCTAssertEqual(scenario.position?.slide, 1)
        host.back()
        XCTAssertEqual(scenario.position, ReaderStep(deckID: "overview", slide: 2))
        host.showList()
        host.open(second.id)
        XCTAssertEqual(scenario.position, ReaderStep(deckID: "overview", slide: 1))
        XCTAssertEqual(scenario.script.seen.count, asked, "reopening and reading generate nothing")

        // Version control sees none of it.
        XCTAssertEqual(try scenario.fixture.git(["status", "--porcelain"]), "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: scenario.savedFile(first.id).path))
    }

    func testRegeneratingADeckKeepsItsChildrenAndAttachesThemByTopic() async throws {
        let scenario = try start(.drawn)
        let host = scenario.host
        scenario.script.scriptOverviews([PresentationAssistantScript.overview, PresentationAssistantScript.overviewAgain])
        let created = try await scenario.create()
        let id = created.id
        for topic in ["Workspace", "Search"] {
            host.request(topic)
            let ready = await scenario.wait { host.presentation(id)?.deck(forTopic: topic) != nil }
            XCTAssertTrue(ready)
        }
        host.enter("Workspace")
        host.move(by: 1)
        host.request("Tabs")
        let ready = await scenario.wait { host.presentation(id)?.deck(forTopic: "Tabs") != nil }
        XCTAssertTrue(ready)
        host.back()
        await host.settle()
        let before = try XCTUnwrap(host.presentation(id))
        let oldPicture = try XCTUnwrap(before.overview?.slides[0].visual?.file)
        let files = PresentationFiles(root: scenario.fixture.root)

        // The saved version stays while the new one is generated, and a cancelled regeneration changes nothing.
        scenario.script.hold("overview")
        host.regenerate("overview")
        XCTAssertEqual(host.regenerating[id].map { Array($0.keys) }, ["overview"])
        var asked = await scenario.wait { scenario.script.count(of: "overview") == 2 }
        XCTAssertTrue(asked)
        XCTAssertEqual(host.presentation(id), before)
        host.cancelRegeneration("overview", in: id)
        scenario.script.release("overview")
        await host.settle()
        XCTAssertEqual(host.presentation(id), before)
        XCTAssertEqual(host.regenerating[id], [:])

        // Asked again at once, while the stopped run is still unwinding: the stopped run does not end the new one.
        scenario.script.scriptOverviews([PresentationAssistantScript.overviewAgain])
        scenario.script.hold("overview")
        host.regenerate("overview")
        asked = await scenario.wait { scenario.script.count(of: "overview") == 3 }
        XCTAssertTrue(asked)
        host.cancelRegeneration("overview", in: id)
        host.regenerate("overview")
        asked = await scenario.wait { host.regenerated[id] != nil }
        XCTAssertTrue(asked, host.problem ?? "")
        await host.settle()
        let after = try XCTUnwrap(host.presentation(id))
        XCTAssertEqual(after.overview?.slides.count, 5)
        for topic in ["Workspace", "Search", "Tabs"] {
            XCTAssertEqual(after.deck(forTopic: topic)?.slides, before.deck(forTopic: topic)?.slides, "\(topic) is kept as it was")
            XCTAssertEqual(after.deck(forTopic: topic)?.id, before.deck(forTopic: topic)?.id)
        }
        XCTAssertEqual(after.deck(forTopic: "Search")?.mentions,
                       [SlideMention(deckID: "overview", slide: 1), SlideMention(deckID: "overview", slide: 4)])
        XCTAssertEqual(after.unattachedRoots.map(\.title), ["Workspace"])
        XCTAssertEqual(after.children(of: before.deck(forTopic: "Workspace")?.id ?? "").map(\.title), ["Tabs"])
        let result = try XCTUnwrap(host.regenerated[id])
        XCTAssertEqual(result.change.reattached.map { "\($0.title): \($0.before) -> \($0.after)" }, ["Search: [3, 4] -> [2, 5]"])
        XCTAssertEqual(result.change.unattached, ["Workspace", "Tabs"])
        // The picture of the replaced version is gone from the disk; the new version has none.
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(files.mediaURL(oldPicture, of: id)).path))

        // The unattached deck opens from the list, and its nested deck from its slide.
        let workspace = try XCTUnwrap(after.deck(forTopic: "Workspace")?.id)
        host.show(workspace, in: id)
        XCTAssertEqual(host.path(of: after).map(\.deckID), [workspace])
        host.move(by: 1)
        host.enter("Tabs")
        XCTAssertEqual(scenario.position?.deckID, after.deck(forTopic: "Tabs")?.id)
        host.back()
        XCTAssertEqual(scenario.position, ReaderStep(deckID: workspace, slide: 1))

        // All of it survives a reopening.
        await scenario.reopen()
        let loaded = await scenario.wait { scenario.host.presentations.count == 1 }
        XCTAssertTrue(loaded)
        XCTAssertEqual(PresentationScenario.content(scenario.host.presentation(id)), PresentationScenario.content(after))
    }

    func testADeckWhoseSourcesChangedIsMarked() async throws {
        let scenario = try start()
        let host = scenario.host
        let created = try await scenario.create()
        host.open(created.id)
        var checked = await scenario.wait { host.stale[created.id] != nil }
        XCTAssertTrue(checked)
        XCTAssertEqual(host.stale[created.id], [])
        try scenario.fixture.write("README.md", "# Bike shop\nNow it also sells scooters.\n")
        host.showList()
        host.open(created.id)
        checked = await scenario.wait { host.stale[created.id] == ["overview"] }
        XCTAssertTrue(checked)
        host.regenerate("overview")
        let fresh = await scenario.wait { host.regenerated[created.id] != nil && host.stale[created.id] == [] }
        XCTAssertTrue(fresh)
    }

    func testClosingTheProjectStopsWhatIsBeingGenerated() async throws {
        let scenario = try start()
        let host = scenario.host
        let created = try await scenario.create()
        scenario.script.hold("Search")
        host.request("Search")
        let asked = await scenario.wait { scenario.script.count(of: "Search") == 1 }
        XCTAssertTrue(asked)
        host.projectClosed()
        let stopped = await scenario.wait { scenario.script.cancellations == 1 }
        XCTAssertTrue(stopped)
        XCTAssertTrue(host.presentations.isEmpty)
        await host.settle()
        host.projectOpened(scenario.fixture.root)
        let loaded = await scenario.wait { host.presentations.count == 1 }
        XCTAssertTrue(loaded)
        XCTAssertEqual(host.presentation(created.id)?.decks.count, 1, "the unfinished deck was not saved")
    }

    func testProgressionValidationRepairsInvertedOrPrematureDetailDecks() async throws {
        let scenario = try start()
        let host = scenario.host
        // First overview attempt jumps straight into code/implementation before overview & logical parts;
        // second attempt follows overview -> architecture -> implementation cleanly.
        let inverted = PresentationAssistantScript.json([
            "title": "Premature details",
            "sources": ["README.md", "src/cart.swift"],
            "slides": [
                ["kicker": "Code", "layer": "implementation", "title": "Start with src/cart.swift",
                 "paragraphs": ["func addToCart() runs immediately."], "topics": []],
                ["kicker": "Purpose", "layer": "overview", "title": "What the shop is",
                 "paragraphs": ["A bike shop for riders."], "topics": []],
                ["kicker": "Parts", "layer": "architecture", "title": "Logical parts",
                 "paragraphs": ["Catalog connects to checkout."], "topics": []]
            ]
        ])
        let repaired = PresentationAssistantScript.json([
            "title": "Coherent overview",
            "sources": ["README.md", "src/cart.swift"],
            "slides": [
                ["kicker": "Purpose", "layer": "overview", "title": "A bike shop for riders",
                 "paragraphs": ["The project connects customers with bikes and orders."], "topics": ["Cart"]],
                ["kicker": "Logical structure", "layer": "architecture", "title": "Catalog feeds Cart and Checkout",
                 "paragraphs": ["Catalog supplies products while Cart tracks chosen items."], "topics": []],
                ["kicker": "Code", "layer": "implementation", "title": "Cart state updates in src/cart.swift",
                 "paragraphs": ["Inside the Cart part, addToCart records selected items."], "topics": []]
            ]
        ])
        scenario.script.scriptOverviews([inverted, repaired])
        let presentation = try await scenario.create()
        XCTAssertEqual(scenario.script.count(of: "overview"), 2, "progression failure triggers one targeted repair")
        XCTAssertEqual(presentation.overview?.title, "Coherent overview")
        XCTAssertEqual(presentation.overview?.slides.map(\.layer), [.overview, .architecture, .implementation])
        let firstPrompt = try XCTUnwrap(scenario.script.seen.first?.prompt)
        XCTAssertTrue(firstPrompt.contains("\"overview\""))
        XCTAssertTrue(firstPrompt.contains("\"architecture\""))
        XCTAssertTrue(firstPrompt.contains("\"implementation\""))
        let repairPrompt = try XCTUnwrap(scenario.script.seen.last?.prompt)
        XCTAssertTrue(repairPrompt.contains("progression validation"))
    }
}
