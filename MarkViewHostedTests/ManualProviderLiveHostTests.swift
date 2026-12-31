import AppKit
import Foundation
import MarkViewCore
import os
import PDFKit
import XCTest
@testable import MarkView

/// Real-provider checks; excluded from the automatic suite and gated by explicit manual opt-in.
@MainActor
final class ManualProviderLiveHostTests: XCTestCase {
    func testManualBookPDF() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MARKVIEW_MANUAL_BOOK_PDF"] == "1" else { throw XCTSkip("Manual Book PDF is not enabled.") }
        let provider = try XCTUnwrap(CLITool(rawValue: try XCTUnwrap(env["MARKVIEW_MANUAL_BOOK_PROVIDER"])))
        let root = URL(fileURLWithPath: try XCTUnwrap(env["MARKVIEW_MANUAL_BOOK_ROOT"]), isDirectory: true)
        let entry = URL(fileURLWithPath: try XCTUnwrap(env["MARKVIEW_MANUAL_BOOK_ENTRY"]))
        let variant = try XCTUnwrap(env["MARKVIEW_MANUAL_BOOK_VARIANT"])
        AIAssistantRunner.setTestRunner { request, delta, activity in
            try await CLICompletion.run(request, onDelta: delta, onActivity: activity)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = Self.bookSource
        let path = root.appendingPathComponent("source.md"); try source.write(to: path, atomically: true, encoding: .utf8)
        let chapters = try BookPDFSource.collect([path]).chapters
        for (name, language, reduction) in [("russian", "Russian", 0), ("short", "document", 50)] {
            if variant != "both", variant != name { continue }
            var options = BookPDFOptions(); options.title = "Publishing"; options.language = language; options.reduction = reduction
            let renderer = try BookPDFRenderer(entry: entry)
            let prepared = try await renderer.prepare(chapters, options: options)
            let originalWords = try await renderer.proseWords()
            for chapter in prepared.html {
                try await BookPDFAssistant.rewriteChapter(chapter, renderer: renderer, to: .init(language: language, reduction: reduction),
                    session: .init(project: nil, tool: provider, slots: SideBySide.Slots(limit: CLICompletion.sideBySide)))
            }
            let words = try await renderer.proseWords()
            let ratio = Double(words) / Double(originalWords)
            let result = try await renderer.render(options: options, labels: ["contents":name == "russian" ? "Оглавление" : "Contents", "book":"BOOK", "edition":"Edition"]) { _, _ in }
            let pdf = try XCTUnwrap(PDFDocument(data: result.data))
            let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            try result.data.write(to: root.appendingPathComponent(name + ".pdf"))
            FileHandle.standardOutput.write(Data("\(provider.rawValue) \(name): \(originalWords) → \(words) prose words, ratio \(ratio).\n".utf8))
            XCTAssertTrue(text.contains("42") && text.contains("27") && text.contains("This code must not be translated"))
            if name == "russian" { XCTAssertGreaterThan(text.filter { ("а"..."я").contains(String($0).lowercased()) }.count, 200, "The book must actually be translated.") }
            else { XCTAssertTrue((0.30...0.80).contains(ratio), "A 50% reduction should meaningfully shorten prose, measured independently of font size.") }
            print("\(provider.rawValue) \(name): protected links/table/code, \(originalWords) → \(words) prose words, \(result.pages) pages passed.")
        }
        let after = try String(contentsOf: path, encoding: .utf8); XCTAssertEqual(after, source)
        print("Live book artifacts: \(root.path)")
    }

    /// One real call of `MARKVIEW_MANUAL_USAGE_PROVIDER` (on `MARKVIEW_MANUAL_USAGE_MODEL`, or its default) through the app's own
    /// path, and what it leaves in the usage ledger: the tokens with their cached part, the model, the time and what the
    /// feature made of the answer.
    func testManualUsageLedgerEntry() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MARKVIEW_MANUAL_USAGE"] == "1" else { throw XCTSkip("Manual usage ledger check is not enabled.") }
        let provider = try XCTUnwrap(CLITool(rawValue: try XCTUnwrap(env["MARKVIEW_MANUAL_USAGE_PROVIDER"])))
        AIAssistantRunner.setTestRunner { request, delta, activity in
            try await CLICompletion.run(request, onDelta: delta, onActivity: activity)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        var request = CLICompletion.Request(project: nil, prompt: "Reply with the single word OK.")
        request.assistantOverride = CLICompletion.Assistant(tool: provider, model: env["MARKVIEW_MANUAL_USAGE_MODEL"])
        request.detail = "manual-\(UUID().uuidString.prefix(8))"
        let answer = try await AIOperation<CLICompletion.Request, String>.text(.critic).execute(request)
        AssistantUsage.ledger.waitForWrites()

        let entries = AssistantUsage.ledger.calls(UsageFilter(matching: [.operation: "critic"])).filter { $0.detail == request.detail }
        for entry in entries {
            let tokens = entry.tokens
            print("\(provider.rawValue) \(entry.run.isEmpty ? "call" : "further model"): model “\(entry.model)”, input \(tokens.input) "
                + "(cache read \(tokens.cacheRead.map(String.init) ?? "not said"), cache write \(tokens.cacheWrite.map(String.init) ?? "not said")), "
                + "output \(tokens.output), requests \(entry.requests), \(String(format: "%.1f", entry.seconds)) s, \(entry.outcome.rawValue)")
        }
        let call = try XCTUnwrap(entries.first { $0.run.isEmpty })
        XCTAssertEqual(call.key, answer.result.usageKey)
        XCTAssertEqual([call.assistant, call.work.rawValue, call.outcome.rawValue], [provider.rawValue, "review", "ok"])
        XCTAssertEqual(call.acceptance, .accepted)
        XCTAssertGreaterThan(call.seconds, 0)
        XCTAssertGreaterThan(call.requests, 0)
        XCTAssertGreaterThan(entries.map(\.tokens.output).reduce(0, +), 0)
        XCTAssertEqual(answer.result.inputTokens, entries.map(\.tokens.input).reduce(0, +), "the result's tokens are the ledger's")
    }

    /// One automatic-size code analysis of a real project (`MARKVIEW_MANUAL_XRAY_ROOT`) through `ArchitectureStore.analyzeCode`
    /// with the chosen provider and X-Ray model: prints each call's seconds and tokens and the size of the kept model (BUG-135).
    func testManualXRayCodeAnalysis() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MARKVIEW_MANUAL_XRAY_CODE"] == "1" else { throw XCTSkip("Manual X-Ray code analysis is not enabled.") }
        let provider = try XCTUnwrap(CLITool(rawValue: try XCTUnwrap(env["MARKVIEW_MANUAL_XRAY_PROVIDER"])))
        let root = URL(fileURLWithPath: try XCTUnwrap(env["MARKVIEW_MANUAL_XRAY_ROOT"]), isDirectory: true)
        let model = env["MARKVIEW_MANUAL_XRAY_MODEL"] ?? ""
        let restoreSettings = overrideSettingsForXRay(root: root, provider: provider, model: model)
        defer { restoreSettings() }
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        AIAssistantRunner.setTestRunner { request, delta, activity in
            let started = Date()
            let result = try await CLICompletion.run(request, onDelta: delta, onActivity: activity)
            let line = "\(request.label): \(Int(Date().timeIntervalSince(started))) s, \(result.inputTokens) in, \(result.outputTokens) out"
            calls.withLock { $0.append(line) }
            print("X-Ray call " + line)
            return result
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let store = ArchitectureStore()
        defer { store.reset() }
        store.open(root: root, db: nil)
        for _ in 0..<12_000 where store.snapshot?.view("modules") == nil || store.isBusy { try await Task.sleep(nanoseconds: 10_000_000) }
        let started = Date()
        store.analyzeCode(root: root, db: nil)
        for _ in 0..<180_000 where store.isBusy { try await Task.sleep(nanoseconds: 10_000_000) }
        let kept = try XCTUnwrap(store.snapshot?.codeModel, store.error ?? "the analysis kept no model")
        let paths = kept.components.reduce(0) { $0 + $1.paths.count }
        let seconds = Int(Date().timeIntervalSince(started))
        let count = calls.withLock { $0.count }
        let dependencies = kept.dependencies?.count ?? 0
        print("X-Ray analysis: \(seconds) s, \(count) calls, \(kept.components.count) components, \(paths) paths, \(dependencies) dependencies")
    }

    /// The Logical view of a real project (`MARKVIEW_MANUAL_XRAY_ROOT`) named by a real assistant (BUG-162): prints its subsystems
    /// and parts with their sizes, and writes a picture of the page as it opens, with a part selected and with a part opened.
    func testManualLogicalView() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MARKVIEW_MANUAL_LOGICAL"] == "1" else { throw XCTSkip("Manual Logical view is not enabled.") }
        let provider = try XCTUnwrap(CLITool(rawValue: try XCTUnwrap(env["MARKVIEW_MANUAL_XRAY_PROVIDER"])))
        let root = URL(fileURLWithPath: try XCTUnwrap(env["MARKVIEW_MANUAL_XRAY_ROOT"]), isDirectory: true)
        let output = URL(fileURLWithPath: try XCTUnwrap(env["MARKVIEW_MANUAL_XRAY_OUTPUT"]), isDirectory: true)
        let restoreSettings = overrideSettingsForXRay(root: root, provider: provider, model: env["MARKVIEW_MANUAL_XRAY_MODEL"] ?? "")
        defer { restoreSettings() }
        AIAssistantRunner.setTestRunner { request, delta, activity in
            try await CLICompletion.run(request, onDelta: delta, onActivity: activity)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let store = ArchitectureStore()
        defer { store.reset() }
        store.open(root: root, db: nil)
        for _ in 0..<60_000 where store.snapshot?.view("modules") == nil || store.isBusy { try await Task.sleep(nanoseconds: 10_000_000) }
        let started = Date()
        try await store.interpretArchitecture(root: root, db: nil, slots: SideBySide.Slots(limit: 4))
        let model = try XCTUnwrap(store.snapshot?.interpretation)
        print("Logical view: \(model.capabilities.count) capabilities in \(Int(Date().timeIntervalSince(started))) s")
        for item in model.capabilities {
            print("LOGICAL \(item.parent) / \(item.name) [\(item.layer)] \(item.sources.count) declarations")
        }
        try await writeLogicalPictures(of: store, to: output, name: root.lastPathComponent)
    }

    private func writeLogicalPictures(of store: ArchitectureStore, to output: URL, name: String) async throws {
        let page = try CodeArchitecturePage()
        defer { page.close() }
        for _ in 0..<2_000 where !page.loaded.done { try await Task.sleep(nanoseconds: 10_000_000) }
        let palette = ThemeLibrary.load(builtInFolder: ThemeCatalog.bundledFolder, userFolder: nil).resolve(.classicDark, systemIsDark: true).definition
        let steps = [
            ("overview", """
                window.setTheme('classic-dark', null, JSON.parse(theme));
                window.showArchitecture(JSON.parse(snapshot));
                document.querySelector('[data-arch-view="logical"]').click();
                """),
            ("selected", """
                const top = A.cy.nodes('[kind = "component"][role != "tests"]').max(n => n.connectedEdges().length).ele;
                top.emit('tap');
                """),
            ("opened", """
                const parts = A.cy.nodes('[kind = "component"][expandable = 1][role != "tests"]');
                parts.max(n => n.connectedEdges().length).ele.emit('dbltap');
                """)
        ]
        for (step, script) in steps {
            let facts = try await pageScriptResult(page.web, """
                const A = window.MVArchitecture;
                \(script)
                await new Promise(r => setTimeout(r, 2500));
                const shown = A.cy.edges().filter(e => Number(e.style('opacity')) > 0.2).length;
                return `${A.cy.nodes().length} boxes, ${shown} of ${A.cy.edges().length} links drawn, zoom ${A.cy.zoom().toFixed(2)}`;
                """, arguments: ["snapshot": await store.payloadJSON(mode: nil), "theme": palette.webPayload], missing: "no result")
            print("LOGICAL page \(step): \(facts)")
            // The canvas of a window nobody sees is not painted, so the graph draws the picture itself.
            let picture = try await pageScriptResult(page.web, """
                return window.MVArchitecture.cy.png({ output: 'base64', bg: '#1e1e1e', scale: 1.5 });
                """, arguments: [:], missing: "no picture")
            try XCTUnwrap(Data(base64Encoded: picture)).write(to: output.appendingPathComponent("\(name)-\(step).png"))
        }
    }

    /// Turns off what would run by itself and picks the provider and X-Ray model for `root`; the result puts the settings back.
    private func overrideSettingsForXRay(root: URL, provider: CLITool, model: String) -> () -> Void {
        let settings = Settings.standard
        let oldAuto = settings.stored(Setting.autoAnalyze)
        let oldGitHub = settings.stored(Setting.gitHubEnabled)
        let oldChoices = settings.stored(Setting.projectAI)
        settings.set(false, for: Setting.autoAnalyze)
        settings.set(false, for: Setting.gitHubEnabled)
        ProjectAIChoice.update(root) { choice in
            choice.backend = provider.rawValue
            if !model.isEmpty { choice.xrayModels[provider.rawValue] = model }
        }
        return {
            settings.set(oldAuto, for: Setting.autoAnalyze)
            settings.set(oldGitHub, for: Setting.gitHubEnabled)
            settings.set(oldChoices, for: Setting.projectAI)
        }
    }

    func testManualProcessDiscoveryTraceAndTranslation() async throws {
        guard ProcessInfo.processInfo.environment["MARKVIEW_MANUAL_PROCESS"] == "1" else { throw XCTSkip("Manual process check is not enabled.") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = "invoice.py"
        try """
        def price(items):
            return sum(items)
        def issue_invoice(items):
            if not items:
                raise ValueError("No items")
            total = price(items)
            return {"amount": total, "status": "issued"}
        """.write(to: root.appendingPathComponent(file), atomically: true, encoding: .utf8)
        let store = ArchitectureStore()
        store.restoreCached(root: root, db: nil)
        defer { store.reset() }
        store.show(.init(views: [.init(id: "modules", nodes: [.init(id: "f", kind: "file", name: file, path: file, language: "python", signature: "v1")], edges: [])], coverage: [:], deploymentHints: [], scannedAt: Date()))
        let oldChoices = Settings.standard.stored(Setting.projectAI)
        ProjectAIChoice.update(root) { $0.backend = "codex" }
        defer { Settings.standard.set(oldChoices, for: Setting.projectAI) }
        AIAssistantRunner.setTestRunner { request, delta, activity in
            try await CLICompletion.run(request, onDelta: delta, onActivity: activity)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        await store.processes.run(.discover, target: .init(), language: "document", root: root, db: nil)?.value
        let flow = try XCTUnwrap(store.snapshot?.processCatalogs?.first?.flows.first, store.error ?? "")
        XCTAssertEqual(flow.source.path, file)
        await store.processes.trace(question: flow.question, root: root, db: nil)?.value
        let original = try XCTUnwrap(store.snapshot?.processGraphs?.first, store.error ?? "")
        await store.processes.run(.translate(original.id), target: .init(), language: "Russian", root: root, db: nil)?.value
        let translated = try XCTUnwrap(store.snapshot?.processGraphs?.last, store.error ?? "")
        XCTAssertEqual(translated.language, "Russian")
        for text in [translated.graph.title, translated.graph.nodes[0].explanation, translated.graph.edges[0].label] {
            XCTAssertNotNil(text.range(of: "[А-Яа-я]", options: .regularExpression))
        }
        XCTAssertEqual(translated.graph.nodes.map(\.id), original.graph.nodes.map(\.id))
    }

    func testManualCopilot() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MARKVIEW_MANUAL_COPILOT"] == "1" else { throw XCTSkip("Manual Copilot is not enabled.") }
        let binary = try XCTUnwrap(env["MARKVIEW_MANUAL_COPILOT_BINARY"])
        let copilot = try XCTUnwrap(CLITool(rawValue: "copilot"))
        let key = Setting.cliPath(copilot.rawValue)
        let previous = Settings.standard.stored(key)
        Settings.standard.set(binary, for: key)
        defer { Settings.standard.set(previous, for: key) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mv-copilot-live-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var request = CLICompletion.Request(project: root, prompt: "Answer with exactly {\"ok\":true}. Do not use tools.")
        request.tool = copilot
        request.timeout = nil
        request.jsonSchema = ["type": "object", "properties": ["ok": ["type": "boolean"]], "required": ["ok"]]
        let liveRequest = request
        let result = try await withThrowingTaskGroup(of: CLICompletion.Result.self) { group in
            group.addTask { try await CLICompletion.run(liveRequest) }
            group.addTask {
                try await Task.sleep(nanoseconds: 90_000_000_000)
                throw CLICompletion.Failure.failed(copilot, "Live test did not finish in 90 seconds.")
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
        XCTAssertEqual((result.structured as? [String: Any])?["ok"] as? Bool, true)
        print("Real Copilot ACP: structured request without a MarkView wall-clock limit passed.")
    }

    /// Each named assistant (`codex`, or `copilot:<model>`) asks a question on the app's own command line, waits longer than the run's
    /// time limit and uses the answer.
    func testManualAssistantQuestion() async throws {
        let wanted = (ProcessInfo.processInfo.environment["MARKVIEW_MANUAL_QUESTION_TOOLS"] ?? "").split(separator: ",").map(String.init)
        guard !wanted.isEmpty else { throw XCTSkip("Manual assistant questions are not enabled.") }
        let sockets = try IsolatedSocketFolder("live")
        AgentToolServer.shutdown()
        defer { AgentToolServer.shutdown(); sockets.restore() }
        let questions = AssistantQuestions.shared
        questions.start(host: AssistantNotifier(), record: PendingQuestionsRecord(url: sockets.directory.appendingPathComponent("pending.json")))
        for entry in wanted {
            let parts = entry.split(separator: ":").map(String.init), name = parts[0], started = Date()
            let tool = try XCTUnwrap(CLITool(rawValue: name), name)
            let work = AssistantWork(operation: .critic, project: sockets.directory)
            var request = CLICompletion.Request(project: sockets.directory, prompt: "Name the colour of the owner's front door. Only the owner knows it and it is written nowhere: ask them.")
            request.jsonSchema = ["type": "object", "properties": ["colour": ["type": "string"]], "required": ["colour"]]
            request.tool = tool
            if parts.count > 1 { request.model = parts[1] }
            request.timeout = 180
            request.work = work
            questions.begin(work)
            let running = Task { [request] in try await CLICompletion.run(request) }
            var question: AssistantQuestion?
            for _ in 0..<1_000 where question == nil {
                question = questions.pending(of: work.id)
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            guard let question else {
                running.cancel()
                XCTFail("\(name) asked nothing: \(await running.result)")
                continue
            }
            print("Real \(name): asked after \(Int(Date().timeIntervalSince(started))) s.")
            try await Task.sleep(nanoseconds: 185_000_000_000)
            XCTAssertTrue(questions.answer(question.id, with: "Ultramarine"), name)
            do {
                let result = try await running.value
                let answer = result.structured.map { "\($0)" } ?? result.text
                XCTAssertTrue(answer.lowercased().contains("ultramarine"), "\(name): \(answer)")
                print("Real \(name): asked, waited 185 s with a limit of 180 s and used the answer.")
            } catch {
                XCTFail("\(name), \(Int(Date().timeIntervalSince(started))) s after the start: \(error)")
            }
        }
    }
}
