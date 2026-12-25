import XCTest
import MarkViewCore
@testable import MarkView

/// What a work assumed because nobody answered it, from the assistant's answer to the place its result is shown.
@MainActor
final class AssistantAssumptionsHostTests: XCTestCase {
    private var project = URL(fileURLWithPath: "/")
    private var kept: AssistantAssumptions { .shared }

    override func setUp() async throws {
        project = FileManager.default.temporaryDirectory.appendingPathComponent("assumptions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        await kept.finishWrites()
        try FileManager.default.removeItem(at: project)
    }

    /// One call of the app whose answer comes with `assumptions`.
    private func call(_ label: String, assuming assumptions: [String], structured: Bool = true) async throws {
        var request = CLICompletion.Request(project: project, prompt: "p", jsonSchema: structured ? ["type": "object", "properties": [String: Any]()] : nil)
        request.label = label
        _ = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.run(name: label, runner: { _, _, _ in
            var result = try CLICompletion.Result(text: "", structured: [String: Any](), inputTokens: 0, outputTokens: 0, costUSD: nil)
            result.assumptions = assumptions
            return result
        }).execute(request)
    }

    private func texts(at place: AssistantAssumptions.Place) -> [[String]] { kept.entries(of: project, at: place).map(\.assumptions) }

    func testAScreenShowsWhatItsWorksAssumedAndKeepsItOnDisk() async throws {
        try await call("qa-generate", assuming: ["Test accounts exist"])
        try await call("qa-generate", assuming: [])
        try await call("cockpit-plan", assuming: ["One release"])
        try await call("qa-discuss", assuming: ["Said in the text"], structured: false)
        XCTAssertEqual(texts(at: .screen(.qa)), [["Test accounts exist"]], "another scenario's run leaves it, a text says it itself")
        XCTAssertEqual(texts(at: .screen(.cockpit)), [["One release"]])
        await kept.finishWrites()
        let again = AssistantAssumptions()
        again.load(project)
        XCTAssertEqual(again.entries(of: project, at: .screen(.qa)).map(\.work), ["QA scenarios"])
        kept.dismiss(try XCTUnwrap(kept.entries(of: project, at: .screen(.qa)).first).id, in: project)
        XCTAssertEqual(texts(at: .screen(.qa)), [])
    }

    func testADocumentShowsTheAssumptionsOfItsLastRun() async throws {
        let jobs = AIToolJobs(), document = project.appendingPathComponent("code-structure-map.md")
        let place = try XCTUnwrap(AssistantAssumptions.Place.file(document, in: project))
        for assumed in [["Two layers"], []] {
            let done = expectation(description: "done")
            jobs.start(title: "Map", project: project, work: { _ in
                async let first: Void = self.call("codemap:diagram", assuming: assumed)
                async let second: Void = self.call("codemap:diagram", assuming: assumed)
                _ = try await (first, second)
                return document
            }, onDone: { _ in done.fulfill() })
            await fulfillment(of: [done], timeout: 30)
            XCTAssertEqual(texts(at: place), assumed.isEmpty ? [] : [assumed])
        }
    }

    func testAFeatureKeepsWhatEachOfItsWorksAssumed() async throws {
        let feature = project.appendingPathComponent("docs/features/export", isDirectory: true)
        let place = try XCTUnwrap(AssistantAssumptions.Place.file(feature, in: project))
        func ran(_ key: String, _ assumptions: [String]) {
            let job = AssumptionCollector(), work = AssistantWork.name(of: key)
            job.add(assumptions, by: work)
            kept.keep(job, for: feature, in: project, outdated: .work(work))
        }
        ran("explore:export", ["PDF only"])
        ran("review:export", ["No budget limit"])
        ran("explore:export", ["PDF and Word"])
        XCTAssertEqual(texts(at: place), [["PDF and Word"], ["No budget limit"]])
        ran("explore:export", [])
        XCTAssertEqual(texts(at: place), [["No budget limit"]])
    }

    /// Every label a structured call of the app has leads to a screen, or its job files the assumptions itself.
    func testEveryKindOfWorkHasAPlace() {
        for label in ["qa-review", "cockpit-supervisor", "ui-studio:map-group", "presentation", "deployments:prod", "project-operations",
                      "change-review", "prototype:plan", "xray-search", "code-architecture", "process-graph", "importance", "insight-skeleton"] {
            XCTAssertNotNil(AssistantWork.screen(of: label), label)
        }
        for label in ["explore:export", "map-report", "research:plan", "codemap:text", "diagram:edit", "pdf-book:labels", "translate-chunk", "explain-file",
                      "Audit: check findings"] {
            XCTAssertNil(AssistantWork.screen(of: label), label)
        }
    }
}
