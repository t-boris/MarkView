import Foundation
import XCTest
@testable import MarkView

extension PrototypeDeadlineChecks {
    /// The original policy check: every stage runs without a wall-clock limit. Requirements mode builds on MarkView's own
    /// runtime (BUG-056): no shell or data run, the styles, the records and the screens written beside each other.
    static func requirementsMode() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mv-prototype-deadline-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        await PrototypeAssistantFixture.audit.set(variant: "runtime")
        defer { Task { await PrototypeAssistantFixture.audit.set(variant: "") } }
        let folder = PrototypeFiles.folder(root: root, slug: "fixture")
        try await assertRuntimeBuild(root: root, folder: folder)
        try await assertRevisionAndSpecification(root: root, folder: folder)
        try await assertBrokenSeedBecomesGap(root: root)
        await PrototypeAssistantFixture.audit.set(variant: "")
        print("Prototype deadline policy: plan, styles and seed beside the screens on the built-in runtime, revision and specification complete without wall-clock limits.")
    }

    private static func text(of path: String, in site: URL) -> String {
        (try? String(contentsOf: site.appendingPathComponent(path), encoding: .utf8)) ?? ""
    }

    private static func assertRuntimeBuild(root: URL, folder: URL) async throws {
        let site = PrototypeFiles.site(of: folder)
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        let built = try await PrototypeAI.build(.init(folder: folder, brief: "One screen", sources: []), in: prototypeRunContext(root))
        XCTAssertTrue(built.screens == ["Home"] && built.failed.isEmpty && built.gaps.isEmpty && built.components.isEmpty,
                     "requirements mode has no gaps or components, whatever the planner filled in: \(built.gaps)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: site.appendingPathComponent("screens/home.js").path))
        assertRuntimeFiles(site)
        let screenPrompt = await PrototypeAssistantFixture.audit.prompts["prototype:screen:home"] ?? ""
        XCTAssertTrue(screenPrompt.contains("App.register({id, route, title, render(ctx)})") && screenPrompt.contains("DB.list(entity")
                     && !screenPrompt.contains("function append(element, child)"), "the screen sees the API, not the runtime code")
    }

    private static func assertRuntimeFiles(_ site: URL) {
        func read(_ path: String) -> String { text(of: path, in: site) }
        let index = read("index.html")
        XCTAssertTrue(index.contains("<script src=\"seed.js\"></script>") && index.contains("<script src=\"screens/home.js\"></script>")
                     && index.contains("<meta name=\"mv-prototype\" content=\"fixture\">"), index)
        XCTAssertTrue(read("app.js").contains("App.configure({\"plan\":[{\"embedded\":false,\"hosts\":[],\"id\":\"home\""), "the plan is configured")
        XCTAssertTrue(read("app.js").contains("\"roles\":[\"Owner\"]"), "the roles are configured")
        XCTAssertTrue(read("data.js").contains("DB.seed = function") && read("seed.js").contains("DB.days(-2)")
                     && read("styles.css") == "body { color: black; }")
    }

    private static func assertRevisionAndSpecification(root: URL, folder: URL) async throws {
        _ = try await PrototypeAI.revise(.init(folder: folder, instruction: "Revise title"), in: prototypeRunContext(root))
        let contents = text(of: "index.html", in: PrototypeFiles.site(of: folder))
        XCTAssertTrue(contents.contains("Revised fixture") && contents.contains("screens/home.js"))
        let manifest = PrototypeFiles.Manifest(title: "Fixture", slug: "fixture", brief: "", sources: [])
        let spec = try await PrototypeAI.specification(folder: folder, manifest: manifest, in: prototypeRunContext(root))
        XCTAssertTrue(spec.contains("Fixture specification"))
        let labels = await PrototypeAssistantFixture.audit.labels
        XCTAssertTrue(labels == ["prototype:plan", "prototype:foundation:styles", "prototype:foundation:seed",
                                "prototype:screen:home", "prototype:revise", "prototype:spec"], "labels: \(labels.sorted())")
        let planPrompt = await PrototypeAssistantFixture.audit.prompts["prototype:plan"] ?? ""
        XCTAssertTrue(planPrompt.contains("requirement sources") && !planPrompt.contains("Reconstruct"))
    }

    // A seed that does not run is asked for twice, then left as the placeholder and reported; the screens still stand.
    private static func assertBrokenSeedBecomesGap(root: URL) async throws {
        await PrototypeAssistantFixture.audit.reset()
        await PrototypeAssistantFixture.audit.set(variant: "broken-seed")
        let broken = PrototypeFiles.folder(root: root, slug: "broken")
        try FileManager.default.createDirectory(at: PrototypeFiles.site(of: broken), withIntermediateDirectories: true)
        let rebuilt = try await PrototypeAI.build(.init(folder: broken, brief: "One screen", sources: []), in: prototypeRunContext(root))
        let seedCalls = await PrototypeAssistantFixture.audit.calls["prototype:foundation:seed"]
        XCTAssertTrue(rebuilt.screens == ["Home"] && seedCalls == 2 && rebuilt.gaps.count == 1 && rebuilt.gaps[0].contains("seed.js does not run"),
                     "a broken seed becomes a gap: \(rebuilt.gaps), \(String(describing: seedCalls))")
        let placeholder = (try? String(contentsOf: PrototypeFiles.site(of: broken).appendingPathComponent("seed.js"), encoding: .utf8)) ?? ""
        XCTAssertTrue(placeholder.contains("DB.seed({});"), "the placeholder stays")
    }
}
