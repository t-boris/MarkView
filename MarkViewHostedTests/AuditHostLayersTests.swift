import MarkViewCore
import SwiftUI
import XCTest
@testable import MarkView

/// The assistant that is asked for layers: it answers when the test says so, and keeps what it was asked.
private final class LayersScript: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [CLICompletion.Request] = []
    private var answers: [Result<String, Error>] = []
    private var ended = 0

    /// Lets the oldest call that waits answer.
    func answer(_ text: String) { lock.withLock { answers.append(.success(text)) } }
    /// What the assistant went on with when nobody answered its question.
    var assumptions: [String] = []
    func fail(_ error: Error) { lock.withLock { answers.append(.failure(error)) } }
    var seen: [CLICompletion.Request] { lock.withLock { requests } }
    /// Calls that returned to the app, an ignored cancellation included.
    var finished: Int { lock.withLock { ended } }

    /// Waits for the answer whatever happens to the task, as a process that answers late does.
    func run(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        lock.withLock { requests.append(request) }
        while true {
            if let next = lock.withLock({ answers.isEmpty ? nil : answers.removeFirst() }) {
                lock.withLock { ended += 1 }
                var result = try CLICompletion.Result(text: next.get(), structured: nil, inputTokens: 0, outputTokens: 0, costUSD: nil)
                result.assumptions = assumptions
                return result
            }
            await withCheckedContinuation { wait in
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(5)) { wait.resume() }
            }
        }
    }
}

/// The assistant defines the layers from the code (REQ-013, REQ-014, REQ-015).
extension AuditHostTests {
    private static let proposal = #"""
        {"layers": [
          {"name": "Domain", "paths": ["App/Domain/**"], "pure": true, "reason": "Rules without a screen."},
          {"name": "UI", "paths": ["App/UI/**", "App/Pages/**"], "pure": false, "reason": "Everything that draws."}
        ]}
        """#

    /// A small measured project, its host and the scripted assistant.
    @MainActor private func withLayersScene(rules: String? = nil,
                                            _ body: (AuditHost, LayersScript, URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("audit-define-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try write("import Foundation\nstruct Order {\n    let screen: OrderScreen? = nil\n}\n", to: "App/Domain/Order.swift", in: root)
        try write("import SwiftUI\nstruct OrderScreen {\n    let order: Order\n}\n", to: "App/UI/OrderScreen.swift", in: root)
        try write("struct Tool {}\n", to: "Scripts/tool.swift", in: root)
        if let rules { try write(rules, to: AuditRules.fileName, in: root) }
        // The assistant is on this Mac whatever the machine of the tests has.
        let tool = CLICompletion.Assistant.project(root).tool
        let before = CLIToolLocator.override(for: tool)
        CLIToolLocator.setOverride("/usr/bin/true", for: tool)
        defer { CLIToolLocator.setOverride(before, for: tool) }
        let script = LayersScript()
        AIAssistantRunner.setTestRunner { request, _, _ in try await script.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let host = makeHost(root)
        host.prepare(root)
        host.start()
        await waitUntil("the project is measured") { host.stage == nil && host.run != nil }
        try await body(host, script, root)
        host.close()
    }

    private static let saved = AuditRules(layers: [
        AuditLayer(name: "Core", paths: ["App/Domain"], pure: true), AuditLayer(name: "Screens", paths: ["App/UI/**", "Scripts/**"]),
    ])

    @MainActor private func rulesText(_ root: URL) -> String? { try? String(contentsOf: AuditHost.rulesFile(root), encoding: .utf8) }

    @MainActor private func isEnded(_ host: AuditHost, _ ending: AuditHost.LayersEnding) -> Bool {
        if case .ended(_, let now) = host.layersRequest { return now == ending }
        return false
    }

    // MARK: Asking

    @MainActor func testLayersAreDefinedFromTheCodeOnlyWhenAskedAndSavedOnlyByThePerson() async throws {
        try await withLayersScene { host, script, root in
            XCTAssertEqual(host.layersRequest, .idle)
            XCTAssertTrue(script.seen.isEmpty, "REQ-013: measuring a project asks nobody")
            XCTAssertNotNil(host.run?.proposal, "the draft from the folders is still offered")

            host.defineLayers()
            await waitUntil("the assistant is asked") { script.seen.count == 1 }
            let request = try XCTUnwrap(script.seen.first)
            let assistant = CLICompletion.Assistant.project(root)
            XCTAssertEqual(request.assistantOverride?.tool, assistant.tool, "the assistant the project chose")
            XCTAssertEqual(request.assistantOverride?.model, assistant.model)
            XCTAssertEqual(request.readableFolder, root, "it reads the folder on its own")
            XCTAssertFalse(request.readsLinkedFolders, "REQ-013: the project folder only")
            XCTAssertNil(request.timeout, "a large project is not cut off")
            XCTAssertFalse(request.allowWeb)
            XCTAssertNotNil(request.jsonSchema)
            for listed in ["App/Domain", "Order.swift", "Scripts", "3 files"] {
                XCTAssertFalse((request.prompt + (request.systemPrompt ?? "")).contains(listed), "DEC: the request lists nothing of the project: \(listed)")
            }
            host.defineLayers()
            guard case .reading(let run) = host.layersRequest else { return XCTFail("the run is shown") }
            XCTAssertNil(run.mode)

            script.assumptions = ["App/Pages holds screens."]
            script.answer(Self.proposal)
            await waitUntil("the proposal is in review") { host.layersReview != nil }
            XCTAssertEqual(host.layersReview?.assumptions, ["App/Pages holds screens."], "an assumption is part of the result")
            XCTAssertEqual(script.seen.count, 1, "a second press while it reads starts nothing")
            let review = try XCTUnwrap(host.layersReview)
            XCTAssertEqual(review.answer.layers.map(\.reason), ["Rules without a screen.", "Everything that draws."])
            XCTAssertEqual(review.answer.rules.layers.map(\.paths), [["App/Domain/**"], ["App/UI/**", "App/Pages/**"]], "an invented folder stays in it")
            XCTAssertNil(review.saved)
            XCTAssertEqual(Set(review.projectFiles), ["App/Domain/Order.swift", "App/UI/OrderScreen.swift", "Scripts/tool.swift"])
            XCTAssertNil(self.rulesText(root), "REQ-014: nothing is written before the person saves")

            XCTAssertTrue(host.saveRules(review.answer.rules))
            XCTAssertEqual(host.layersRequest, .idle, "the review is over")
            await waitUntil("the check with the saved layers ends") { host.stage == nil && host.run?.layers != nil }
            XCTAssertEqual(host.run?.layers?.layers, ["Domain", "UI"])
            XCTAssertEqual(host.run?.layers?.violations.map(\.path), ["App/Domain/Order.swift"], "saving checks the project at once")
            let text = try XCTUnwrap(self.rulesText(root))
            XCTAssertTrue(text.contains("Rules without a screen.") && text.contains("Everything that draws."), "the reasons are saved with the layers: \(text)")
        }
    }

    /// BUG-160: the layers file edited outside the layer editor is noticed, and can be read again by hand.
    @MainActor func testLayersEditedInTheFileAreReadAgain() async throws {
        try await withLayersScene(rules: Self.saved.text()) { host, script, root in
            XCTAssertEqual(host.run?.layers?.violations.map(\.path), ["App/Domain/Order.swift"])
            XCTAssertFalse(host.layersFileChanged)
            let reversed = AuditRules(layers: Array(Self.saved.layers.reversed()))
            try self.write(reversed.text(), to: AuditRules.fileName, in: root)
            XCTAssertTrue(host.layersFileChanged)
            host.followLayersFile()
            await self.waitUntil("the edited layers are checked") { host.stage == nil && host.run?.layers?.layers == ["Screens", "Core"] }
            XCTAssertEqual(host.run?.layers?.violations.filter { $0.rule == .outward }.map(\.path), ["App/UI/OrderScreen.swift"], "the problems follow the file")
            XCTAssertEqual(host.run?.architecture?.layers, ["Screens", "Core"], "and so does the picture")
            XCTAssertFalse(host.layersFileChanged)

            try self.write("{ not json", to: AuditRules.fileName, in: root)
            host.readLayersAgain()
            await self.waitUntil("an unusable file is named") { host.stage == nil && host.run?.rulesProblem != nil }
            XCTAssertNil(host.run?.layers)
            XCTAssertFalse(host.layersFileChanged, "it is not read again and again")
            XCTAssertTrue(script.seen.isEmpty, "no assistant is asked")
        }
    }

    @MainActor func testAProjectWithLayersAsksForTheModeAndOnlyRefineSendsThem() async throws {
        try await withLayersScene(rules: Self.saved.text()) { host, script, root in
            let before = try XCTUnwrap(self.rulesText(root))
            host.defineLayers()
            XCTAssertEqual(host.layersRequest, .idle, "REQ-015: without a choice nothing starts")

            host.defineLayers(.again)
            await waitUntil("a fresh proposal is asked for") { script.seen.count == 1 }
            script.answer(Self.proposal)
            await waitUntil("the fresh proposal is in review") { host.layersReview?.run.mode == .again }
            XCTAssertEqual(host.layersReview?.saved, Self.saved, "the review compares with the saved layers")
            host.closeLayersReview()
            XCTAssertEqual(host.layersRequest, .idle)
            XCTAssertEqual(self.rulesText(root), before, "closing the review writes nothing")

            host.defineLayers(.refine)
            await waitUntil("a correction is asked for") { script.seen.count == 2 }
            script.answer(Self.proposal)
            await waitUntil("the correction is in review") { host.layersReview?.run.mode == .refine }
            let again = script.seen[0].prompt, refine = script.seen[1].prompt
            XCTAssertFalse(again.contains("Screens") || again.contains("App/UI/**\""), "the fresh request does not send the saved layers")
            XCTAssertTrue(refine.contains(Self.saved.text()), "the other one sends them as they are")
            for prompt in [again, refine] { XCTAssertTrue(prompt.contains("reason: one to three sentences"), "both ask for a reason per layer") }
            XCTAssertEqual(self.rulesText(root), before)
        }
    }

    @MainActor func testAFileWithoutLayersIsNoChoiceAndAnUnreadableOneIsKeptUntilThePersonSaves() async throws {
        try await withLayersScene(rules: #"{"layers": []}"#) { host, script, root in
            XCTAssertNotNil(host.run?.proposal, "an empty list is a project without layers")
            host.defineLayers()
            await waitUntil("the assistant is asked without a mode") { script.seen.count == 1 }
            script.fail(AuditScript.Failed())
            await waitUntil("the run failed") { self.isEnded(host, .failed("The assistant returned no answer.")) }
            host.acceptProposal()
            await waitUntil("the accepted draft is checked") { host.stage == nil && host.run?.layers != nil }
            XCTAssertEqual(host.layersRequest, .idle, "the notice of the failed run is answered")

            let broken = "{ not json"
            try broken.write(to: AuditHost.rulesFile(root), atomically: true, encoding: .utf8)
            host.start()
            await waitUntil("the broken file is reported") { host.stage == nil && host.run?.rulesProblem != nil }
            host.defineLayers()
            await waitUntil("the assistant is asked") { script.seen.count == 2 }
            script.answer(Self.proposal)
            await waitUntil("the proposal is in review") { host.layersReview != nil }
            host.acceptProposal()
            XCTAssertEqual(self.rulesText(root), broken, "only the person's Save replaces the file")
            await waitUntil("the check that accepting starts has ended") { host.stage == nil }
            let rules = try XCTUnwrap(host.layersReview?.answer.rules)
            XCTAssertTrue(host.saveRules(rules))
            XCTAssertEqual(host.savedLayers, rules)
        }
    }

    // MARK: Ending without a proposal

    @MainActor func testAFailedOrUnusableRunSaysWhyAndChangesNothing() async throws {
        try await withLayersScene(rules: Self.saved.text()) { host, script, root in
            let file = self.rulesText(root), run = host.run
            let endings: [(Result<String, Error>, AuditHost.LayersEnding)] = [
                (.failure(AuditScript.Failed()), .failed("The assistant returned no answer.")),
                (.success("I could not decide."), .unusable("the answer could not be parsed.")),
                (.success(#"{"layers": []}"#), .unusable("the answer contains no layers.")),
                (.success(#"{"layers": [{"name": "A", "paths": ["App"], "pure": true, "reason": "r"}, {"name": "B", "paths": [], "pure": true, "reason": "r"}]}"#),
                 .unusable("the answer is malformed — the layer “B” has no folder pattern.")),
            ]
            for (index, (answer, ending)) in endings.enumerated() {
                host.defineLayers(.refine)
                await waitUntil("run \(index) is asked") { script.seen.count == index + 1 }
                switch answer {
                case .success(let text): script.answer(text)
                case .failure(let error): script.fail(error)
                }
                await waitUntil("run \(index) ends with \(ending)") { self.isEnded(host, ending) }
                XCTAssertNil(host.layersReview, "no part of a broken answer is opened")
            }
            XCTAssertEqual(script.seen.count, endings.count, "nothing is asked again by itself")
            XCTAssertEqual(self.rulesText(root), file)
            XCTAssertEqual(host.run, run)
        }
    }

    @MainActor func testTheLateAnswerOfACancelledRunOrOfAnotherProjectChangesNothing() async throws {
        try await withLayersScene { host, script, root in
            host.defineLayers()
            await waitUntil("the first run is asked") { script.seen.count == 1 }
            host.cancelLayers()
            XCTAssertTrue(self.isEnded(host, .cancelled))
            // Asked again at once: the answer that comes for the first run is not taken for the second.
            host.defineLayers()
            await waitUntil("the second run is asked") { script.seen.count == 2 }
            guard case .reading(let second) = host.layersRequest else { return XCTFail("the second run reads") }
            host.cancelLayers()
            script.answer(Self.proposal)
            script.answer(Self.proposal)
            await waitUntil("both late answers arrived") { script.finished == 2 }
            await self.letTheMainActorRun()
            XCTAssertEqual(host.layersRequest, .ended(second, .cancelled))

            // The window goes to another project while the assistant reads this one.
            host.defineLayers()
            await waitUntil("the third run is asked") { script.seen.count == 3 }
            let other = root.appendingPathComponent("App", isDirectory: true)
            host.prepare(other)
            XCTAssertEqual(host.layersRequest, .idle)
            script.answer(Self.proposal)
            await waitUntil("the answer for the project that was left arrived") { script.finished == 3 }
            await self.letTheMainActorRun()
            XCTAssertEqual(host.layersRequest, .idle)
            XCTAssertNil(self.rulesText(root))
            XCTAssertNil(self.rulesText(other))

            host.prepare(root)
            host.defineLayers()
            await waitUntil("the fourth run is asked") { script.seen.count == 4 }
            host.close()
            script.answer(Self.proposal)
            await waitUntil("the answer after closing arrived") { script.finished == 4 }
            await self.letTheMainActorRun()
            XCTAssertEqual(host.layersRequest, .idle, "a closed tool opens nothing")
        }
    }

    /// Lets work that is already due on the main actor finish.
    @MainActor private func letTheMainActorRun() async {
        for _ in 0..<20 { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    @MainActor func testACheckAndTheAssistantRunSideBySideAndNeitherReplacesTheLayers() async throws {
        try await withLayersScene(rules: Self.saved.text()) { host, script, root in
            let file = self.rulesText(root)
            host.defineLayers(.again)
            await waitUntil("the assistant is asked") { script.seen.count == 1 }
            XCTAssertFalse(host.canChangeLayers)
            XCTAssertFalse(host.saveRules(AuditRules(layers: [AuditLayer(name: "All", paths: ["**"])])), "nothing is saved under the assistant")
            try self.write("struct Late {}\n", to: "App/Domain/Late.swift", in: root)
            host.start()
            await waitUntil("a check started while the assistant reads ends with the new file") {
                host.stage == nil && host.run?.files.contains { $0.path == "App/Domain/Late.swift" } == true
            }
            XCTAssertTrue(host.isReadingForLayers, "the check did not end the assistant")
            XCTAssertEqual(host.run?.layers?.layers, ["Core", "Screens"], "and used the saved layers")

            // The reverse: the proposal arrives while a check runs; it opens, and is saved when the check has ended.
            try self.write("struct Later {}\n", to: "App/Domain/Later.swift", in: root)
            host.start()
            XCTAssertTrue(host.isBusy)
            XCTAssertFalse(host.saveRules(Self.saved), "nothing is saved under a check")
            script.answer(Self.proposal)
            await waitUntil("the proposal is in review") { host.layersReview != nil }
            await waitUntil("the check ends with the newest file") {
                host.stage == nil && host.run?.files.contains { $0.path == "App/Domain/Later.swift" } == true
            }
            XCTAssertNotNil(host.layersReview, "the end of the check keeps the review")
            XCTAssertEqual(self.rulesText(root), file)
        }
    }

    // MARK: The screens

    @MainActor private func labels(of view: some View, press target: String? = nil) async throws -> [String] {
        // SwiftUI builds its accessibility tree only for a client that asks for it.
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let window = OffscreenProbeWindow(view.frame(width: 900, height: 900), width: 900, height: 900)
        defer { window.close() }
        try await Task.sleep(nanoseconds: 300_000_000)
        var labels: [String] = [], pressable: NSObject?
        AccessibilityProbe.walk(window.hosting, target: "", labels: &labels, pressable: &pressable)
        if let target {
            let button = try XCTUnwrap(AccessibilityProbe.button(target, in: window.hosting), "\(target) is a button")
            XCTAssertTrue(try AccessibilityProbe.press(button), "\(target) can be pressed")
        }
        return labels
    }

    @MainActor func testTheScreenNamesTheAssistantOrSaysThatThereIsNone() async throws {
        try await withLayersScene { host, script, root in
            let run = try XCTUnwrap(host.run)
            func screen(press: String? = nil) async throws -> String {
                try await self.labels(of: AuditLayersView(host: host, run: run, define: { host.defineLayers($0) }, edit: {}), press: press)
                    .joined(separator: "\n")
            }
            let tool = CLICompletion.Assistant.project(root).tool
            var text = try await screen()
            XCTAssertTrue(text.contains("No layers are declared for this project"), text)
            XCTAssertTrue(text.contains(tool.displayName), "who would read the code")
            XCTAssertTrue(text.contains("DRAFT FROM FOLDER NAMES") && text.contains("rough") && text.contains("Accept and check"), text)
            _ = try await screen(press: AuditLayersRequestView.action)
            await waitUntil("the button asks the assistant") { script.seen.count == 1 }
            text = try await screen(press: "Cancel")
            XCTAssertTrue(text.contains("is reading the project folder"), text)
            XCTAssertTrue(self.isEnded(host, .cancelled))
            text = try await screen()
            XCTAssertTrue(text.contains("Cancelled") && text.contains("Nothing was changed.") && text.contains("Retry"), text)
            script.answer(Self.proposal)

            CLIToolLocator.setOverride("/nonexistent/assistant", for: tool)
            host.close()
            text = try await screen()
            XCTAssertTrue(text.contains("No assistant is configured for this project"), text)
            XCTAssertTrue(text.contains("Edit layers…") && text.contains("Accept and check"), "the draft and the manual editor stay: \(text)")
        }
    }

    @MainActor func testTheReviewShowsReasonsWarningsAndDifferencesAndTheManualEditorNone() async throws {
        try await withLayersScene(rules: Self.saved.text()) { host, script, _ in
            host.defineLayers(.again)
            script.answer(Self.proposal)
            await waitUntil("the proposal is in review") { host.layersReview != nil }
            let run = try XCTUnwrap(host.run)
            var closed = 0
            let review = try await self.labels(of: AuditLayersEditor(host: host, run: run, review: host.layersReview) { closed += 1 }).joined(separator: "\n")
            for shown in ["Rules without a screen.", "Everything that draws.", "matches no file in the project.", "1 source file is assigned to no layer",
                          "renamed from Core", "in the saved layers, not in the proposal", "Propose again", "The reasons are saved with the layers."] {
                XCTAssertTrue(review.contains(shown), "\(shown) in: \(review)")
            }
            let manual = try await self.labels(of: AuditLayersEditor(host: host, run: run, review: nil) { closed += 1 }).joined(separator: "\n")
            for hidden in ["Rules without a screen.", "WHY", "matches no file", "renamed from", "Compared with"] {
                XCTAssertFalse(manual.contains(hidden), hidden)
            }
            XCTAssertTrue(manual.contains("App/UI/**"), manual)

            _ = try await self.labels(of: AuditLayersEditor(host: host, run: run, review: host.layersReview) { closed += 1 }, press: "Save and check")
            XCTAssertEqual(closed, 1)
            await waitUntil("the saved proposal is checked") { host.stage == nil && host.run?.layers?.layers == ["Domain", "UI"] }
            let checked = try XCTUnwrap(host.run)
            let later = try await self.labels(of: AuditLayersEditor(host: host, run: checked, review: nil) { closed += 1 }).joined(separator: "\n")
            XCTAssertTrue(later.contains("WHY") && later.contains("Rules without a screen."), "the saved reasons are shown later: \(later)")
        }
    }
}
