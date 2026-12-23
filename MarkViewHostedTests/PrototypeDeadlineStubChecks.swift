import Foundation
import XCTest
@testable import MarkView

extension PrototypeDeadlineChecks {
    /// A build of one screen and the script it wrote.
    private typealias StubBuild = (built: PrototypeAI.Built, screen: URL)

    private static func stubBuild(_ variant: String) async throws -> StubBuild {
        let fm = FileManager.default
        await PrototypeAssistantFixture.audit.reset(); await PrototypeAssistantFixture.audit.set(variant: variant)
        let root = fm.temporaryDirectory.appendingPathComponent("mv-prototype-stub-" + UUID().uuidString)
        let folder = PrototypeFiles.folder(root: root, slug: "fixture")
        try fm.createDirectory(at: PrototypeFiles.site(of: folder), withIntermediateDirectories: true)
        let built = try await PrototypeAI.build(.init(folder: folder, brief: "One screen", sources: []), in: prototypeRunContext(root))
        return (built, PrototypeFiles.site(of: folder).appendingPathComponent("screens/home.js"))
    }

    /// Deletes the temporary project's prototype storage (`docs/`), five levels above the screen's script.
    private static func removeProject(of screen: URL) {
        var root = screen
        for _ in 0..<5 { root.deleteLastPathComponent() }
        try? FileManager.default.removeItem(at: root)
    }

    /// A screen that comes back as a stub (BUG-053): a comment-only file is not saved; the second try is told why and
    /// runs at medium effort; a screen that is still a stub is reported as failed and no file is written for it.
    static func stubMode() async throws {
        try await assertStubRetried()
        try await assertStubReported()
        try await assertClearingLoaderAskedAgain()
        print("Prototype stub screens: a comment-only screen is asked again once with the reason, a stub that stays is reported as failed and not saved; a loader that clears its container is asked again once and then saved for the preview check to judge.")
    }

    private static func assertStubRetried() async throws {
        let once = try await stubBuild("stub-once")
        defer { removeProject(of: once.screen) }
        XCTAssertTrue(once.built.screens == ["Home"] && once.built.failed.isEmpty, "the retry produced the screen: \(once.built.screens) \(once.built.failed)")
        XCTAssertTrue((try? String(contentsOf: once.screen, encoding: .utf8))?.contains("App.register") == true, "the real screen was saved")
        let calls = await PrototypeAssistantFixture.audit.calls["prototype:screen:home"]
        let prompt = await PrototypeAssistantFixture.audit.prompts["prototype:screen:home"] ?? ""
        let effort = await PrototypeAssistantFixture.audit.efforts["prototype:screen:home"]
        XCTAssertTrue(calls == 2, "a stub is asked again once: \(String(describing: calls))")
        XCTAssertTrue(prompt.contains("is not a finished screen") && prompt.contains("the file has no code, only comments or nothing"), "the retry says why: \(prompt.suffix(300))")
        XCTAssertTrue(effort == "medium", "the retry runs at medium effort: \(String(describing: effort))")
    }

    private static func assertStubReported() async throws {
        let fm = FileManager.default
        let always = try await stubBuild("stub-always")
        defer { removeProject(of: always.screen) }
        XCTAssertTrue(always.built.screens.isEmpty && always.built.failed == ["Home"], "a screen that stays a stub is failed: \(always.built.screens) \(always.built.failed)")
        XCTAssertTrue(!fm.fileExists(atPath: always.screen.path), "no file is written for a stub")
        let again = await PrototypeAssistantFixture.audit.calls["prototype:screen:home"]
        XCTAssertTrue(again == 2, "two tries, no more: \(String(describing: again))")
    }

    // BUG-062: a loader that clears its own container is asked again once with the reason; if the second answer still has it, the
    // screen is saved as it is (the check is a text scan) and the preview check decides.
    private static func assertClearingLoaderAskedAgain() async throws {
        let fm = FileManager.default
        let loaderOnce = try await stubBuild("loader-once")
        defer { removeProject(of: loaderOnce.screen) }
        let loaderCalls = await PrototypeAssistantFixture.audit.calls["prototype:screen:home"]
        let loaderPrompt = await PrototypeAssistantFixture.audit.prompts["prototype:screen:home"] ?? ""
        XCTAssertTrue(loaderCalls == 2 && loaderPrompt.contains("would stay empty") && loaderPrompt.contains("through draw()"), "asked again with the reason: \(loaderPrompt.suffix(400))")
        XCTAssertTrue(loaderOnce.built.screens == ["Home"] && loaderOnce.built.failed.isEmpty, "the retry produced the screen")
        XCTAssertTrue((try? String(contentsOf: loaderOnce.screen, encoding: .utf8))?.contains("return App.load(() => h('p'") == true, "the corrected screen was saved")
        let loaderAlways = try await stubBuild("loader-always")
        defer { removeProject(of: loaderAlways.screen) }
        let loaderTwice = await PrototypeAssistantFixture.audit.calls["prototype:screen:home"]
        XCTAssertTrue(loaderTwice == 2 && loaderAlways.built.failed.isEmpty && fm.fileExists(atPath: loaderAlways.screen.path),
                     "two tries, then saved as it is and not failed: \(String(describing: loaderTwice)) \(loaderAlways.built.failed)")
    }
}
