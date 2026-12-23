import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The order shop of `tools/tests/fixtures/code-architecture`: its files, a source-backed code model and the snapshot the checks build up.
struct CodeArchitectureChecks {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("tools/tests/fixtures/code-architecture", isDirectory: true)
    let paths = ["api.py", "service.py", "repository.py", "schema.sql", "web/app.js"]
    let modules: ArchView
    let model: CodeArchitectureModel
    /// The shipping tables say python/javascript/swift extract dependencies and outline declarations, java outlines
    /// but (here) extracts nothing, sql has neither.
    let capabilities = CodeCoverage.Capabilities(dependencyLanguages: ["python", "javascript", "swift"],
                                                 outlineLanguages: ["python", "javascript", "swift", "java"])
    var snapshot: ArchitectureSnapshot

    init() {
        var files = paths.map { path in ArchNode(id: "m:" + path, parent: "m:", kind: "file", name: (path as NSString).lastPathComponent, path: path,
                                                language: path.hasSuffix(".py") ? "python" : path.hasSuffix(".sql") ? "sql" : "javascript", loc: 20, files: 1) }
        files.append(ArchNode(id: "m:README.md", parent: "m:", kind: "file", name: "README.md", path: "README.md", language: "markdown"))
        modules = ArchView(id: "modules", nodes: [ArchNode(id: "m:", kind: "root", name: "Shop", signature: "sig1")] + files,
                               edges: [.init(source: "m:api.py", target: "m:service.py", kind: "imports"),
                                       .init(source: "m:api.py", target: "m:repository.py", kind: "imports"),
                                       .init(source: "m:README.md", target: "m:api.py", kind: "links")])
        snapshot = ArchitectureSnapshot(views: [modules], coverage: [:], deploymentHints: [], scannedAt: Date())
        model = CodeArchitectureModel(name: "Order shop", purpose: "Places orders through a web API and saves them in SQLite.", components: [
            .init(id: "server", name: "Order backend", purpose: "Accepts and stores orders", parent: "", layer: "application", paths: ["api.py", "service.py", "repository.py"], evidence: "api.py:8"),
            .init(id: "api", name: "Order API", purpose: "Accepts HTTP orders", parent: "server", layer: "application", paths: ["api.py"], evidence: "api.py:9"),
            .init(id: "service", name: "Order rules", purpose: "Validates quantity and calculates total", parent: "server", layer: "domain", paths: ["service.py"], evidence: "service.py:5"),
            .init(id: "data", name: "Order storage", purpose: "Persists orders in SQLite", parent: "server", layer: "data", paths: ["repository.py", "schema.sql"], evidence: "repository.py:8"),
            .init(id: "web", name: "Order client", purpose: "Submits orders", parent: "", layer: "presentation", paths: ["web"], evidence: "web/app.js:2")
        ], signature: "sig1", analyzedAt: Date(), dependencies: [
            .init(source: "web", target: "api", label: "posts order", evidence: "web/app.js:2"),
            .init(source: "api", target: "service", label: "validates order", evidence: "api.py:16"),
            .init(source: "service", target: "data", label: "saves order", evidence: "service.py:9")
        ])
    }

    func check(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, message, file: file, line: line)
    }

    func treeIsValid(_ view: ArchView) -> Bool {
        let ids = Set(view.nodes.map(\.id)), parents = Dictionary(view.nodes.map { ($0.id, $0.parent) }, uniquingKeysWith: { a, _ in a })
        guard ids.count == view.nodes.count else { return false }
        for node in view.nodes {
            var current = node.parent, seen = Set([node.id])
            while let id = current {
                guard ids.contains(id), seen.insert(id).inserted else { return false }
                current = parents[id] ?? nil
            }
        }
        return true
    }

    func problem(_ broken: CodeArchitectureModel) -> String {
        do { try CodeArchitecture.validateModel(broken, modules: modules, root: fixture); return "" }
        catch { return CodeArchitecture.repairFeedback(for: error) }
    }
}

extension CodeArchitectureChecks {
    /// Every model check in the order the snapshot is built up, then the payload the web page is shown.
    mutating func makePayload() throws -> String {
        checkDraftView()
        checkModelView()
        checkUnownedFilesKeepFolders()
        checkInvalidModelsRejected()
        checkCitationFeedback()
        checkGrounding()
        try checkRepairRequest()
        checkDeeperHierarchyAndTags()
        let withSymbols = checkSymbolDrillDown()
        try checkSourceLocations()
        let (diagram, mermaid) = checkSequenceDiagram()
        let coverage = checkCoverage()
        let accepted = checkScenarios()
        let untraced = checkTraceAndSizeReasons(accepted: accepted, analyzed: coverage.analyzed)
        let sequences = checkSequenceStaleness(diagram)
        try checkPersistence(sequences: sequences, untraced: untraced, coverage: coverage, accepted: accepted)
        try checkAnswerDecoding()
        return try payload(withSymbols: withSymbols, mermaid: mermaid)
    }

    private func checkDraftView() {
        let draft = CodeArchitecture.view(snapshot)
        check(draft.nodes.filter { $0.kind == "file" }.count == 5, "code-only view includes every language and excludes documents")
        check(draft.nodes.contains { $0.kind == "layer" && $0.role == "data" }, "SQL appears in the data layer without AI")
        check(draft.edges.count == 2, "code dependencies retained; document links excluded")
        check(treeIsValid(draft), "draft hierarchy has unique ids, valid parents and no cycles")
    }

    private mutating func checkModelView() {
        check((try? CodeArchitecture.validateModel(model, modules: modules, root: fixture)) != nil, "source-backed nested model accepted")
        snapshot.codeModel = model
        let modelView = CodeArchitecture.view(snapshot)
        check(treeIsValid(modelView), "cross-layer nested components remain a valid tree")
        check(modelView.edges.filter { $0.evidence != nil }.count == 3, "cross-language component dependencies retain their source citations")
        check(modelView.nodes.filter { $0.kind == "file" }.count == 5, "AI projection does not duplicate or drop files")
        let serviceFile = modelView.nodes.first { $0.path == "service.py" && $0.kind == "file" }!
        check(serviceFile.role == "domain" && serviceFile.parent!.contains("service"), "most specific, deepest component wins over subsystem ownership")
        check(modelView.nodes.first { $0.id == "code:layer:data" }?.files == 2, "layer metrics count source files once")
    }

    private func checkUnownedFilesKeepFolders() {
        // BUG-066: a file no component owns keeps its folders, so a layer shows one folder box instead of
        // one box per loose file (hundreds of migrations collapsed every band of a real project).
        var looseModules = modules
        looseModules.nodes += [ArchNode(id: "m:scripts", parent: "m:", kind: "dir", name: "scripts", path: "scripts"),
                               ArchNode(id: "m:scripts/migrations", parent: "m:scripts", kind: "dir", name: "migrations", path: "scripts/migrations")]
        looseModules.nodes += ["001.sql", "002.sql"].map { name in
            ArchNode(id: "m:scripts/migrations/" + name, parent: "m:scripts/migrations", kind: "file", name: name,
                     path: "scripts/migrations/" + name, language: "sql", loc: 10, files: 1)
        }
        var looseSnapshot = snapshot
        looseSnapshot.views = [looseModules]
        let looseView = CodeArchitecture.view(looseSnapshot)
        let looseParents = Dictionary(looseView.nodes.map { ($0.id, $0.parent) }, uniquingKeysWith: { a, _ in a })
        check(looseParents["code:f:scripts/migrations/001.sql"] == "code:data:m:scripts/migrations"
              && looseParents["code:data:m:scripts/migrations"] == "code:data:m:scripts"
              && looseParents["code:data:m:scripts"] == "code:layer:data",
              "an unowned file stays in its folders inside its layer")
        check(treeIsValid(looseView) && looseView.nodes.filter { $0.kind == "file" }.count == 7
              && looseView.nodes.filter { $0.parent == "code:layer:data" }.count == 2
              && looseView.nodes.first { $0.id == "code:data:m:scripts" }?.files == 2,
              "unowned files are neither duplicated nor dropped; the layer holds the component and one folder")
    }

    private func checkInvalidModelsRejected() {
        let badCycle = CodeArchitectureModel(name: "Bad", purpose: "", components: [
            .init(id: "a", name: "A", purpose: "", parent: "b", layer: "data", paths: ["api.py"], evidence: "api.py:1"),
            .init(id: "b", name: "B", purpose: "", parent: "a", layer: "data", paths: ["api.py"], evidence: "api.py:1")])
        check((try? CodeArchitecture.validateModel(badCycle, modules: modules, root: fixture)) == nil, "cyclic AI hierarchy rejected")
        var badDependency = model; badDependency.dependencies![0].target = "invented"
        check((try? CodeArchitecture.validateModel(badDependency, modules: modules, root: fixture)) == nil, "dependencies to invented components rejected")
        badDependency = model; badDependency.dependencies![0].evidence = "schema.sql:9999"
        check((try? CodeArchitecture.validateModel(badDependency, modules: modules, root: fixture)) == nil, "dependencies with invalid citations rejected")
        badDependency = model; badDependency.dependencies![1].evidence = "web/app.js:2"
        check((try? CodeArchitecture.validateModel(badDependency, modules: modules, root: fixture)) == nil, "a real file in an unrelated component cannot prove a dependency")
        var subsystemDependency = model
        subsystemDependency.dependencies = [.init(source: "web", target: "server", label: "posts order", evidence: "api.py:9")]
        check((try? CodeArchitecture.validateModel(subsystemDependency, modules: modules, root: fixture)) != nil, "a nested implementation can support its containing subsystem's dependency")
        var badModel = model; badModel.components[0].paths = ["missing.py"]
        check((try? CodeArchitecture.validateModel(badModel, modules: modules, root: fixture)) == nil, "invented component paths rejected")
        badModel = model; badModel.components[0].evidence = "api.py:99999"
        check((try? CodeArchitecture.validateModel(badModel, modules: modules, root: fixture)) == nil, "invalid component source lines rejected")
        badModel = model; badModel.components[0].id = "api"
        check((try? CodeArchitecture.validateModel(badModel, modules: modules, root: fixture)) == nil, "duplicate component ids rejected")
    }

    private func checkCitationFeedback() {
        // BUG-046: a citation must be usable, the answer must be told exactly why it is not, and an
        // otherwise valid model is not thrown away over a line number.
        var citationFormats = model
        citationFormats.components[0].evidence = "api.py:8-19"
        check((try? CodeArchitecture.validateModel(citationFormats, modules: modules, root: fixture)) != nil, "a line range cites one line of one file")
        citationFormats.components[0].evidence = "api.py:8:5"
        check((try? CodeArchitecture.validateModel(citationFormats, modules: modules, root: fixture)) != nil, "a line:column citation names its line")
        citationFormats.components[0].evidence = "api.py"
        check((try? CodeArchitecture.validateModel(citationFormats, modules: modules, root: fixture)) == nil, "a whole-file citation is still not evidence")
        checkRepairFeedbackNamesUsableCitations()
    }

    private func checkRepairFeedbackNamesUsableCitations() {
        var citation = model; citation.components[1].evidence = "api.py:900"
        check(problem(citation).contains("line 900 is past the end of api.py, which has 24 lines"),
              "a line past the end of the file says so, with the real length")
        check(problem(citation).contains("A usable citation in that code is api.py:8"),
              "the repair request names a real definition line in the component's own code")
        citation = model; citation.components[1].evidence = "service.py:5"
        check(problem(citation).contains("service.py is not one of its own paths (api.py)"),
              "a citation outside the component's paths names the paths it may use")
        citation = model; citation.components[1].evidence = "docs/design.md:3"
        check(problem(citation).contains("is not a source file of this project"), "a citation outside the inventory says so")
        citation = model; citation.components[1].evidence = ""
        check(problem(citation).contains("no citation was given"), "a missing citation says so")
        citation = model; citation.dependencies![0].evidence = "web/app.js:900"
        check(problem(citation).contains("past the end of web/app.js") && problem(citation).contains("A usable citation"),
              "a dependency citation is explained the same way")
    }

    private func checkGrounding() {
        var ungrounded = model
        ungrounded.components[1].evidence = "api.py:900"
        ungrounded.components[4].evidence = "service.py:5"
        ungrounded.dependencies![0].evidence = "nowhere.js:1"
        check((try? CodeArchitecture.validateModel(ungrounded, modules: modules, root: fixture)) == nil, "unusable citations are rejected first")
        let regrounded = CodeArchitecture.groundEvidence(ungrounded, modules: modules, root: fixture)
        check((try? CodeArchitecture.validateModel(regrounded, modules: modules, root: fixture)) != nil,
              "grounding repairs the citations of an otherwise valid model")
        check(regrounded.components[1].evidence.hasPrefix("api.py:") && regrounded.components[4].evidence.hasPrefix("web/app.js:"),
              "a replaced citation stays inside the component's own paths")
        check(regrounded.dependencies![0].evidence.hasPrefix("web/app.js:"), "a replaced dependency citation belongs to an endpoint")
        check(regrounded.components[0].evidence == model.components[0].evidence && regrounded.components.count == model.components.count,
              "grounding changes nothing else: valid citations and the assistant's structure stay")
        var invented = model; invented.components[0].paths = ["missing.py"]
        check((try? CodeArchitecture.validateModel(CodeArchitecture.groundEvidence(invented, modules: modules, root: fixture),
                                                   modules: modules, root: fixture)) == nil,
              "grounding does not rescue invented ownership")
        checkSourceExcerpts()
    }

    private func checkSourceExcerpts() {
        let excerpts = CodeArchitecture.sourceEvidence(root: fixture, modules: modules)
        check(excerpts.contains("FILE repository.py") && excerpts.contains("INSERT INTO orders"), "analysis receives storage implementation evidence, not only file names")
        check(excerpts.contains("9:         return self.repository.save"), "source excerpts preserve exact implementation line numbers")
        check(CodeArchitecture.sourceEvidence(root: fixture, modules: modules, limit: 350).count <= 350, "source evidence respects the analysis context budget")
    }

    private func checkRepairRequest() throws {
        var incompletePaths = model
        for i in incompletePaths.components.indices { incompletePaths.components[i].paths = ["missing-\(i).py"] }
        do {
            try CodeArchitecture.validateModel(incompletePaths, modules: modules, root: fixture)
            check(false, "invalid ownership must request repair")
        } catch {
            let feedback = CodeArchitecture.repairFeedback(for: error)
            check((0..<model.components.count).allSatisfy { feedback.contains("missing-\($0).py") }, "repair feedback includes affected paths beyond the three user-facing errors")
            let previous = String(decoding: try JSONEncoder().encode(incompletePaths), as: UTF8.self)
            let repair = CodeArchitecture.repairPrompt(base: "Read the source", answer: previous, error: error)
            check(repair.contains(previous) && repair.contains("missing-4.py"), "the repair request retains the complete prior model and its component identities")
        }
    }

    private func checkDeeperHierarchyAndTags() {
        var deeper = snapshot
        var deeperModel = model
        deeperModel.components.append(.init(id: "order-logic", name: "Order processing", purpose: "Coordinates rules and persistence", parent: "server", layer: "application", paths: ["service.py", "repository.py", "schema.sql"], evidence: "service.py:5"))
        for i in deeperModel.components.indices where ["service", "data"].contains(deeperModel.components[i].id) { deeperModel.components[i].parent = "order-logic" }
        deeper.codeModel = deeperModel
        let deeperView = CodeArchitecture.view(deeper)
        let deeperIndex = Dictionary(deeperView.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var cursor = deeperView.nodes.first { $0.kind == "file" && $0.path == "service.py" }?.parent
        var componentDepth = 0
        while let id = cursor, let node = deeperIndex[id] { if node.kind == "component" { componentDepth += 1 }; cursor = node.parent }
        check(treeIsValid(deeperView) && componentDepth == 3, "three nested responsibility levels survive the layer projection")
        var untagged = snapshot
        untagged.codeModel = nil
        untagged.views[0].nodes.append(ArchNode(id: "m:tests/order_test.py", parent: "m:", kind: "file", name: "order_test.py", path: "tests/order_test.py", language: "python"))
        let tagged = CodeArchitecture.view(untagged)
        check(tagged.nodes.first { $0.path == "tests/order_test.py" && $0.kind == "file" }?.tags?.contains("tests") == true, "tests can be hidden before Logical analysis has assigned any tags")
        check(CodePathTags.tags("src/OrderTests.swift", isFile: true, language: "swift").contains("tests"), "tests beside production code keep their shared path classification")
        check(CodePathTags.tags("vendor/glue.js", isFile: true, language: "javascript").contains("generated"), "unminified vendor glue is classified as generated code")
    }

    private func checkSymbolDrillDown() -> ArchitectureSnapshot {
        var withSymbols = snapshot
        withSymbols.views[0].nodes += [ArchNode(id: "symbol:type", parent: "m:service.py", kind: "group", name: "OrderService", path: "service.py"),
                                      ArchNode(id: "symbol:method", parent: "symbol:type", kind: "entity", name: "place_order", path: "service.py", line: 5)]
        let symbols = CodeArchitecture.view(withSymbols)
        check(treeIsValid(symbols) && symbols.nodes.contains { $0.kind == "entity" && $0.line == 5 }, "symbol drill-down retains source line and all intermediate levels")
        return withSymbols
    }

    private func checkSourceLocations() throws {
        check(CodeArchitecture.sourceLocation("../api.py:1", root: fixture) == nil && CodeArchitecture.sourceLocation("/etc/passwd:1", root: fixture) == nil, "outside evidence paths rejected")
        check(CodeArchitecture.sourceLocation("api.py:0", root: fixture) == nil && CodeArchitecture.sourceLocation("api.py:99999", root: fixture) == nil, "zero and out-of-range evidence rejected")
        let symlinkRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: symlinkRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkRoot.appendingPathComponent("outside.py"), withDestinationURL: fixture.appendingPathComponent("api.py"))
        check(CodeArchitecture.sourceLocation("outside.py:1", root: symlinkRoot) == nil, "symlink escaping the project rejected")
        let escaping = ArchView(id: "modules", nodes: [ArchNode(id: "m:outside.py", kind: "file", name: "outside.py", path: "outside.py", language: "python")], edges: [])
        check(CodeArchitecture.sourceEvidence(root: symlinkRoot, modules: escaping).isEmpty, "source excerpts do not follow a symlink outside the selected root")
        try "let first = 1\r\nlet second = 2\r\n".write(to: symlinkRoot.appendingPathComponent("lines.swift"), atomically: true, encoding: .utf8)
        let crlf = ArchView(id: "modules", nodes: [ArchNode(id: "m:lines.swift", kind: "file", name: "lines.swift", path: "lines.swift", language: "swift")], edges: [])
        check(CodeArchitecture.sourceEvidence(root: symlinkRoot, modules: crlf).contains("2: let second = 2"), "CRLF source excerpts use the editor's physical line numbers")
        check(CodeArchitecture.sourceLocation("lines.swift:4", root: symlinkRoot) == nil, "CRLF evidence cannot cite a line past the editor's file end")
        try FileManager.default.removeItem(at: symlinkRoot)
    }

}
