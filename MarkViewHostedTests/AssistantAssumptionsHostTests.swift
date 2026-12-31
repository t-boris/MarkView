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
    private func call(_ operation: AssistantOperation, assuming assumptions: [String], structured: Bool = true) async throws {
        let request = CLICompletion.Request(project: project, prompt: "p", jsonSchema: structured ? ["type": "object", "properties": [String: Any]()] : nil)
        _ = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.run(operation, runner: { _, _, _ in
            var result = try CLICompletion.Result(text: "", structured: [String: Any](), inputTokens: 0, outputTokens: 0, costUSD: nil)
            result.assumptions = assumptions
            return result
        }).execute(request)
    }

    private func texts(at place: AssistantAssumptions.Place) -> [[String]] { kept.entries(of: project, at: place).map(\.assumptions) }

    func testAScreenShowsWhatItsWorksAssumedAndKeepsItOnDisk() async throws {
        try await call(.qaGenerate, assuming: ["Test accounts exist"])
        try await call(.qaGenerate, assuming: [])
        try await call(.cockpitPlan, assuming: ["One release"])
        try await call(.qaDiscuss, assuming: ["Said in the text"], structured: false)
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
                async let first: Void = self.call(.codeMap, assuming: assumed)
                async let second: Void = self.call(.codeMap, assuming: assumed)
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
        func ran(_ operation: AssistantOperation, _ assumptions: [String]) {
            let job = AssumptionCollector(), work = operation.title
            job.add(assumptions, by: work)
            kept.keep(job, for: feature, in: project, outdated: .work(work))
        }
        ran(.explore, ["PDF only"])
        ran(.featureReview, ["No budget limit"])
        ran(.explore, ["PDF and Word"])
        XCTAssertEqual(texts(at: place), [["PDF and Word"], ["No budget limit"]])
        ran(.explore, [])
        XCTAssertEqual(texts(at: place), [["No budget limit"]])
    }

    /// An operation whose result is read on a screen beside others leads to that screen; the others file the assumptions themselves.
    func testEveryKindOfWorkHasAPlace() {
        let shown: [AssistantOperation: AssistantWork.Screen] = [
            .qaReview: .qa, .cockpitSupervisor: .cockpit, .uiStudioMapGroup: .uiStudio, .presentationTopic: .presentations,
            .deploymentsAsk: .deployments, .projectOperations: .deployments, .changeReview: .changeReview, .prototypePlan: .prototype,
            .xraySearch: .xray, .codeArchitecture: .xray, .processGraph: .xray, .importance: .xray, .insightSkeleton: .insight,
        ]
        for (operation, screen) in shown { XCTAssertEqual(operation.screen, screen, operation.rawValue) }
        let filed: [AssistantOperation] = [.explore, .mapReport, .researchPlan, .codeMap, .diagram, .pdfBook, .translateChunk, .explainFile,
                                           .auditFindings]
        for operation in filed { XCTAssertNil(operation.screen, operation.rawValue) }
    }

    /// The ids the ledger and the records of earlier versions hold. A shipped id is never renamed or removed: its calls would be
    /// filed under a name nobody declares. A new operation adds its id here.
    private static let shippedOperationIDs: Set<String> = [
        "Audit: check findings", "Audit: check own rules", "Audit: define layers", "Audit: read a slice", "Audit: review the rules", "action",
        "answer", "apply", "audit", "basket:suggest", "bug", "change-review", "chat", "cockpit-plan", "cockpit-supervisor",
        "cockpit-supervisor-conversation", "cockpit-supervisor-decision", "code-architecture", "code-question", "code-sequence", "codemap",
        "consolidate", "create-dec", "create-q", "create-req", "criteria", "critic", "decide", "decideall", "decompose", "deployments-ask",
        "diagram", "discuss:bug", "discussion", "explain-file", "explore", "github-explain-failure", "importance", "ingest", "insight-classify",
        "insight-section", "insight-section-retry", "insight-skeleton", "intake:bug", "intake:feature", "intake:quick-feature", "living-explain",
        "living-names", "living-question", "living-rating", "map-draw", "map-report", "map-report-diagram", "map-translate", "options", "outdated",
        "pdf-book", "presentation:overview", "presentation:topic", "preview", "process-discovery", "process-graph", "process-translation",
        "project-operations", "pros", "prototype:component", "prototype:foundation", "prototype:handoff", "prototype:plan", "prototype:revise",
        "prototype:screen", "prototype:spec", "qa-discuss", "qa-generate", "qa-review", "qa-step", "qa-summary", "research", "research:branch",
        "research:comment", "research:followup", "research:map", "research:plan", "research:retry", "research:verify", "resolve", "resolveopts",
        "review", "search-terms", "selection-action", "translate-chunk", "ui-studio:database-seed", "ui-studio:edit", "ui-studio:fix-data",
        "ui-studio:map", "ui-studio:map-group", "ui-studio:map-refill", "ui-studio:prepare", "ui-studio:review", "ui-studio:screen",
        "ui-studio:screens", "ui-studio:start", "understand", "understand-scope", "validity:bug", "xray-actions", "xray-book", "xray-deployment",
        "xray-describe", "xray-finding", "xray-interpretation", "xray-link", "xray-outline", "xray-pr-analysis", "xray-pr-file", "xray-pr-question",
        "xray-pr-review", "xray-search", "xray-system-boundary", "xray-system-inventory"
    ]

    func testTheStoredIdOfAnOperationStays() {
        let declared = Set(AssistantOperation.allCases.map(\.rawValue))
        XCTAssertEqual(Self.shippedOperationIDs.subtracting(declared).sorted(), [], "an id that shipped is gone or renamed")
        XCTAssertEqual(declared.subtracting(Self.shippedOperationIDs).sorted(), [], "a new operation is not in the list of shipped ids yet")
        for operation in AssistantOperation.allCases { XCTAssertFalse(operation.title.isEmpty, operation.rawValue) }
    }
}
