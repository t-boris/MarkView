import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The list of a project's presentations (interactive-project-presentation, REQ-001, REQ-005): each has a name the reader can
/// change, and one can be removed without touching the others.
@MainActor
final class PresentationsListHostTests: XCTestCase {
    private var scenario: PresentationScenario!

    override func setUp() async throws { scenario = try PresentationScenario() }

    override func tearDown() async throws {
        await scenario.host.settle()
        scenario.host.close()
        scenario.fixture.remove()
    }

    private func folder(_ id: String) -> String {
        scenario.fixture.root.appendingPathComponent(".dde/presentations/\(id)").path
    }

    func testAPresentationIsRenamedAndKeepsANameOfItsOwn() async throws {
        let first = try await scenario.create()
        scenario.host.showList()
        let second = try await scenario.create()
        let host = scenario.host
        let before = PresentationScenario.content(host.presentation(second.id))

        XCTAssertTrue(host.rename(first.id, to: "  Tour for Ann\n"))
        XCTAssertEqual(host.presentation(first.id)?.name, "Tour for Ann")
        XCTAssertEqual(host.presentation(first.id)?.decks, first.decks, "renaming changes the name only")
        XCTAssertEqual(PresentationScenario.content(host.presentation(second.id)), before)

        // An empty name and the name of another presentation are refused, with the reason for the second.
        XCTAssertFalse(host.rename(first.id, to: "   "))
        XCTAssertNil(host.problem)
        XCTAssertFalse(host.rename(first.id, to: second.name))
        XCTAssertEqual(host.problem, "Another presentation is named “\(second.name)”. Choose a different name.")
        XCTAssertEqual(host.presentation(first.id)?.name, "Tour for Ann")
        XCTAssertTrue(host.rename(first.id, to: String(repeating: "n", count: 200)))
        XCTAssertEqual(host.presentation(first.id)?.name.count, PresentationsHost.nameLimit)
        XCTAssertTrue(host.rename(first.id, to: "Tour for Ann"))

        // The name is saved: a reopened project shows it, and the reader's place in the presentation is kept.
        await scenario.reopen()
        let loaded = await scenario.wait { self.scenario.host.presentations.count == 2 }
        XCTAssertTrue(loaded)
        XCTAssertEqual(scenario.host.presentation(first.id)?.name, "Tour for Ann")
        XCTAssertEqual(scenario.host.presentation(second.id)?.name, second.name)
        XCTAssertEqual(Set(scenario.host.presentations.map(\.name)).count, 2)
    }

    func testADeletedPresentationIsRemovedWithItsFolderAndWhatWasGeneratedForItStops() async throws {
        let kept = try await scenario.create()
        scenario.host.request("Search")
        var ready = await scenario.wait { self.scenario.host.presentation(kept.id)?.deck(forTopic: "Search") != nil }
        XCTAssertTrue(ready)
        scenario.host.showList()
        let doomed = try await scenario.create()
        let host = scenario.host
        await host.settle()
        let keptContent = PresentationScenario.content(host.presentation(kept.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder(doomed.id)))

        // Deleted while a topic of it is being generated: the generation stops, and its answer saves nothing.
        scenario.script.hold("Workspace")
        host.request("Workspace")
        let asked = await scenario.wait { self.scenario.script.count(of: "Workspace") == 1 }
        XCTAssertTrue(asked)
        host.delete(doomed.id)
        XCTAssertEqual(host.screen, .list)
        XCTAssertEqual(host.presentations.map(\.id), [kept.id])
        XCTAssertFalse(host.isGenerating(in: doomed.id))
        scenario.script.release("Workspace")
        ready = await scenario.wait { self.scenario.script.cancellations == 1 }
        XCTAssertTrue(ready, "the generation for the deleted presentation was cancelled")
        await host.settle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder(doomed.id)), "the folder of the presentation is gone")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder(kept.id)))
        XCTAssertEqual(PresentationScenario.content(host.presentation(kept.id)), keptContent)
        XCTAssertNil(host.problem)

        // The other presentation opens as before, and a reopened project has only that one.
        host.open(kept.id)
        XCTAssertEqual(host.open?.id, kept.id)
        await scenario.reopen()
        let loaded = await scenario.wait { !self.scenario.host.presentations.isEmpty }
        XCTAssertTrue(loaded)
        XCTAssertEqual(PresentationScenario.content(scenario.host.presentations.first), keptContent)
        XCTAssertEqual(scenario.host.presentations.count, 1)
        XCTAssertEqual(PresentationListView.deletionWarning(doomed),
                       "Its deck and generated pictures are removed from the project folder. This cannot be undone. "
                       + "The other presentations are not touched.")
    }
}
