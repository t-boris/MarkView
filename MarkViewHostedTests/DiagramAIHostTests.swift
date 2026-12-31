import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private actor DiagramRunnerScript {
    private var answers: [CLICompletion.Result]
    private var prompts: [String] = []
    init(_ answers: [CLICompletion.Result]) { self.answers = answers }
    func answer(_ prompt: String) -> CLICompletion.Result {
        prompts.append(prompt)
        precondition(!answers.isEmpty)
        return answers.count > 1 ? answers.removeFirst() : answers[0]
    }
    func recordedPrompts() -> [String] { prompts }
}

extension EditorHostTests {
    func testDiagramValidationAndRepair() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("diagram-tests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try! "x".write(to: root.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: root) }
        let checks = DiagramChecks(root: root)
        let cleaned = checks.checkValidation()
        checks.checkMermaid(cleaned)
        checks.checkPlainMermaid()
        checks.checkSequenceDiagram()
        checks.checkNodeLanguage()
        await checks.checkRepairRounds()
    }
}

/// What `DiagramAI` accepts, how it writes a diagram and when it asks the assistant again.
private struct DiagramChecks: ConditionFirstChecks {
    let root: URL

    func node(_ id: String, group: String? = nil, source: String? = "A.swift") -> DiagramSpec.Node {
        .init(id: id, label: id.uppercased(), kind: "service", group: group, source: source, note: "does \(id)")
    }
    func spec(nodes: [DiagramSpec.Node], edges: [DiagramSpec.Edge]) -> DiagramSpec {
        .init(title: "T", question: "Q?", takeaway: "A.", direction: "LR", nodes: nodes, edges: edges, omitted: nil)
    }

    func checkValidation() -> DiagramSpec {
        // A good diagram passes untouched.
        let good = spec(nodes: [node("a", group: "Core"), node("b", group: "Core"), node("c", source: nil)],
                        edges: [.init(from: "a", to: "b", label: "calls", evidence: "A.swift:1"),
                                .init(from: "b", to: "c", label: "reads | writes", evidence: nil)])
        let (cleaned, none) = DiagramAI.validate(good, root: root)
        check(none.isEmpty, "a good diagram has no problems: \(none)")
        check(cleaned.edges[1].label == "reads / writes", "a pipe in an edge label is replaced")

        // Problems only the agent can fix are reported.
        let bad = spec(nodes: [node("a"), node("a"), node("b", source: "Missing.swift"), node("lonely")],
                       edges: [.init(from: "a", to: "zzz", label: "calls", evidence: nil),
                               .init(from: "a", to: "b", label: "", evidence: nil)])
        let (_, problems) = DiagramAI.validate(bad, root: root)
        check(problems.contains { $0.contains("used twice") }, "duplicate id")
        check(problems.contains { $0.contains("does not exist") }, "invented source path")
        check(problems.contains { $0.contains("not a node") }, "edge to unknown node")
        check(problems.contains { $0.contains("no label") }, "unlabeled edge")
        check(problems.contains { $0.contains("without any edge") }, "loose node")

        // Too many nodes.
        let many = (0..<30).map { node("n\($0)") }
        let chain = (1..<30).map { DiagramSpec.Edge(from: "n\($0 - 1)", to: "n\($0)", label: "next", evidence: nil) }
        check(DiagramAI.validate(spec(nodes: many, edges: chain), root: root).1.contains { $0.contains("at most 25") }, "node budget")
        return cleaned
    }

    func checkMermaid(_ cleaned: DiagramSpec) {
        // Mermaid: strict subset the editor's canvas reads.
        let mermaid = DiagramAI.mermaid(cleaned)
        check(mermaid.hasPrefix("%%INTERACTIVE\nflowchart LR"), "interactive marker and direction")
        check(mermaid.contains("subgraph g1[\"Core\"]"), "group")
        check(mermaid.contains("  a[\"A\"]:::service"), "node line with class")
        check(mermaid.contains("a -->|calls| b"), "edge line")
        check(mermaid.contains("%% src a A.swift:1") == false && mermaid.contains("%% src a A.swift"), "source comment")
        check(mermaid.contains("%% evidence a b A.swift:1"), "evidence comment")

        // Markdown legend and free file names.
        let md = DiagramAI.markdown(cleaned)
        check(md.contains("**Question:** Q?") && md.contains("## Components"), "markdown sections")
        let first = DiagramAI.freeURL(in: root, base: "graph-x")
        try! "x".write(to: first, atomically: true, encoding: .utf8)
        check(DiagramAI.freeURL(in: root, base: "graph-x").lastPathComponent == "graph-x-2.md", "existing file is not overwritten")
    }

    func checkPlainMermaid() {
        // Plain Mermaid for the page renderer: no comment lines, edge labels quoted so brackets cannot break the parser.
        let branching = spec(nodes: [node("a"), node("b")], edges: [.init(from: "a", to: "b", label: "ask (twice) \"now\"", evidence: "A.swift:1")])
        let plain = DiagramAI.plainMermaid(branching, kind: .flowchart)
        check(!plain.contains("%%") && !plain.contains("%%INTERACTIVE"), "plain Mermaid has no comment lines")
        check(plain.contains("a -->|\"ask (twice) 'now'\"| b"), "plain Mermaid quotes the edge label and replaces quotes inside it: \(plain)")
        check(plain.contains("  a[\"A\"]:::service") || plain.contains("a[\"A\"]:::service"), "plain Mermaid keeps the node lines")
        check(DiagramAI.mermaid(branching).contains("a -->|ask (twice) \"now\"| b"), "the editor's own Mermaid keeps bare edge labels")
    }

    func checkSequenceDiagram() {
        // A sequence diagram: one participant per node, one message per edge, and no model text that could add a statement or markup.
        let hostile = spec(nodes: [node("a"), .init(id: "b", label: "B\nparticipant evil as <script>;", kind: "service", group: nil, source: nil, note: "n")],
                           edges: [.init(from: "a", to: "b", label: "1. place order", evidence: "A.swift:1"), .init(from: "a", to: "missing", label: "2. dropped", evidence: nil)])
        let sequence = DiagramAI.plainMermaid(hostile, kind: .sequence)
        check(sequence.hasPrefix("sequenceDiagram\nparticipant p0 as A\n") && sequence.contains("p0->>p1: 1. place order") && !sequence.contains("dropped"),
              "a sequence diagram names its participants and messages and leaves out an edge to a node that is not there")
        check(!sequence.contains("<script>") && !sequence.contains("\nparticipant evil"), "model labels cannot inject Mermaid statements or HTML into a sequence diagram")
    }
}

// MARK: The language of a node, and the check of a drawn diagram against it

extension DiagramChecks {

    private var englishSpec: DiagramSpec {
        labelled(("Explore trigger", "Store status", "writes the new status", "The run writes the new status of the feature after the exploration has finished."))
    }

    private var germanSpec: DiagramSpec {
        labelled(("Aufrufer", "Status speichern", "schreibt den neuen Status", "Der Lauf schreibt den neuen Status der Funktion, nachdem die Untersuchung abgeschlossen ist."))
    }

    private func labelled(_ texts: (a: String, b: String, edge: String, note: String)) -> DiagramSpec {
        let (a, b, edge, note) = texts
        var s = spec(nodes: [.init(id: "a", label: a, kind: "service", group: nil, source: nil, note: note),
                             .init(id: "b", label: b, kind: "service", group: nil, source: nil, note: note)],
                     edges: [.init(from: "a", to: "b", label: edge, evidence: nil)])
        s.title = a + " " + b; s.question = note; s.takeaway = note
        return s
    }

    func checkNodeLanguage() {
        let english = "The explore run reads the project, writes its understanding and the open questions, and sets the feature status to exploring."
        let russian = "Запуск исследования читает проект, записывает понимание и открытые вопросы и переводит feature в статус exploring."
        check(DiagramAI.language(of: english)?.code == "en" && DiagramAI.language(of: english)?.name == "English", "English text is recognised")
        check(DiagramAI.language(of: russian)?.code == "ru", "Russian text is recognised")
        check(DiagramAI.language(of: "ok") == nil, "a short text has no language")
        check(DiagramAI.mapLanguage(title: "Explore", nodeText: russian, evidence: [])?.code == "ru", "a node takes the language of its text")
        let englishSpec = self.englishSpec
        let germanSpec = self.germanSpec
        check(DiagramAI.languageProblem(englishSpec, expected: "en") == nil, "labels in the expected language pass")
        check(DiagramAI.languageProblem(germanSpec, expected: "en")?.contains("German") == true, "German labels are reported when English is expected")
        check(DiagramAI.languageProblem(germanSpec, expected: nil) == nil, "no expected language, no check")
    }
}

// MARK: `generate` asks again for a wrong language and for too many nodes, with the problem in the prompt

extension DiagramChecks {

    func answer(_ s: DiagramSpec) -> CLICompletion.Result {
        let data = try! JSONEncoder().encode(s)
        return try! .init(text: "", structured: try! JSONSerialization.jsonObject(with: data), inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
    func run(_ answers: [CLICompletion.Result], language: String?, maxNodes: Int?) async -> (DiagramSpec?, Int, String) {
        let script = DiagramRunnerScript(answers)
        var result: DiagramSpec?
        var failure = ""
        do {
            result = try await DiagramAI.generate(
                DiagramAI.Order(prompt: "P", root: root, operation: .diagram, detail: "t", expectedLanguage: language, maxNodes: maxNodes),
                observers: DiagramAI.Observers(onStage: { _ in }, record: { _ in }), runner: { request, _, _ in
                    await script.answer(request.prompt)
                })
        } catch { failure = "\(error)" }
        let prompts = await script.recordedPrompts()
        return (result, prompts.count, failure.isEmpty ? (prompts.last ?? "") : failure)
    }

    func checkRepairRounds() async {
        await checkLanguageRounds()
        await checkNodeBudgetRounds()
    }

    private func checkLanguageRounds() async {
        let englishSpec = self.englishSpec
        let germanSpec = self.germanSpec
        let fixedLanguage = await run([answer(germanSpec), answer(englishSpec)], language: "en", maxNodes: nil)
        check(fixedLanguage.0 == englishSpec && fixedLanguage.1 == 2 && fixedLanguage.2.contains("German"), "a wrong language is sent back once and the corrected diagram is used")
        let stubbornLanguage = await run([answer(germanSpec)], language: "en", maxNodes: nil)
        check(stubbornLanguage.0 == germanSpec && stubbornLanguage.1 == 3, "a language that cannot be fixed is accepted after the last round instead of failing the diagram")
        let rightAtOnce = await run([answer(englishSpec)], language: "en", maxNodes: 10)
        check(rightAtOnce.0 == englishSpec && rightAtOnce.1 == 1, "a good diagram costs one run")
    }

    private func checkNodeBudgetRounds() async {
        let chainOf = { (count: Int) -> DiagramSpec in
            spec(nodes: (0..<count).map { node("n\($0)", source: nil) },
                 edges: (1..<count).map { DiagramSpec.Edge(from: "n\($0 - 1)", to: "n\($0)", label: "next", evidence: nil) })
        }
        let shrunk = await run([answer(chainOf(14)), answer(chainOf(9))], language: nil, maxNodes: 10)
        check(shrunk.0 == chainOf(9) && shrunk.1 == 2 && shrunk.2.contains("14 nodes") && shrunk.2.contains("at most 10"), "a diagram with more nodes than a page holds is sent back")
        let tooBig = await run([answer(chainOf(14))], language: nil, maxNodes: 10)
        check(tooBig.0 == nil && tooBig.1 == 3, "a diagram that stays too big fails after three runs")
        let unbounded = await run([answer(chainOf(14))], language: nil, maxNodes: nil)
        check(unbounded.0 == chainOf(14) && unbounded.1 == 1, "without a budget the usual limit applies")
    }
}

/// The assistant of a codebase audit with one document that needs a diagram: plans it, then holds the document's text and its
/// diagram until both are with it (or a few seconds have passed), so an audit that draws the diagram after the text never has
/// both in flight.
private actor DiagramAuditAssistant {
    private var running = 0
    private(set) var peak = 0

    func run(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        switch request.label {
        case "audit:plan":
            let documents = [["file": "01-overview.md", "title": "Overview", "brief": "What the app is made of.", "diagram": "architecture"]]
            return try CLICompletion.Result(text: "", structured: ["documents": documents], inputTokens: 0, outputTokens: 0, costUSD: nil)
        case "audit:01-overview.md", "audit:diagram:01-overview.md":
            running += 1
            peak = max(peak, running)
            for _ in 0..<150 where running < 2 { try await Task.sleep(nanoseconds: 20_000_000) }
            running -= 1
            guard request.label == "audit:diagram:01-overview.md" else {
                return try CLICompletion.Result(text: "# Overview\n\nThe app has a store and a view.", structured: nil,
                                                inputTokens: 0, outputTokens: 0, costUSD: nil)
            }
            let spec = DiagramSpec(title: "Parts", question: "What calls what?", takeaway: "The view reads the store.", direction: "LR",
                                   nodes: [.init(id: "view", label: "View", kind: "service", group: nil, source: nil, note: nil),
                                           .init(id: "store", label: "Store", kind: "service", group: nil, source: nil, note: nil)],
                                   edges: [.init(from: "view", to: "store", label: "reads", evidence: nil)], omitted: nil)
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(spec))
            return try CLICompletion.Result(text: "", structured: object, inputTokens: 0, outputTokens: 0, costUSD: nil)
        default:
            throw CLICompletion.Failure.invalidOutput(try XCTUnwrap(CLITool(rawValue: "claude")), "not part of the audit: \(request.label)")
        }
    }
}

extension EditorHostTests {
    /// An audit document's diagram is drawn from its brief, not its text: both calls run at the same time, and the document holds
    /// the diagram.
    @MainActor func testAuditDocumentAndItsDiagramAreWrittenSideBySide() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("audit-" + UUID().uuidString, isDirectory: true)
        let project = folder.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "struct Store {}\n".write(to: project.appendingPathComponent("Store.swift"), atomically: true, encoding: .utf8)
        let settings = Settings.standard
        let oldAuto = settings.stored(Setting.autoAnalyze)
        let oldGitHub = settings.stored(Setting.gitHubEnabled)
        settings.set(false, for: Setting.autoAnalyze)
        settings.set(false, for: Setting.gitHubEnabled)
        defer {
            settings.set(oldAuto, for: Setting.autoAnalyze)
            settings.set(oldGitHub, for: Setting.gitHubEnabled)
        }
        let assistant = DiagramAuditAssistant()
        AIAssistantRunner.setTestRunner { request, _, _ in try await assistant.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let workspace = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: folder.appendingPathComponent("recent.json"))
        workspace.openFolder(project)
        for _ in 0..<500 where workspace.project.root == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotNil(workspace.project.root)
        workspace.runAudit()
        for _ in 0..<1500 where workspace.aiJobs.isRunning(title: "Codebase audit") { try await Task.sleep(nanoseconds: 10_000_000) }
        let peak = await assistant.peak
        XCTAssertEqual(peak, 2, "the document and its diagram are with the assistant at the same time")
        let document = try String(contentsOf: project.appendingPathComponent("docs/generated-architecture/01-overview.md"), encoding: .utf8)
        XCTAssertTrue(document.hasPrefix("# Overview"), "the document is written")
        XCTAssertTrue(document.contains("## Diagram") && document.contains("```mermaid"), "and holds its diagram")
    }
}
