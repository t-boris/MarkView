import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// What the coverage checks computed, for the checks that compare later reports with it.
struct CodeArchitectureCoverageResult {
    let analyzed: CodeCoverage
    let skips: [CodeCoverage.Skipped]
    let skipped: CodeCoverage
}

/// The sequences the staleness checks built.
struct CodeArchitectureSequences {
    let manual: CodeSequence
    let traced: CodeSequence
}

/// Sequences, coverage reports and scenarios.
extension CodeArchitectureChecks {
    func checkSequenceDiagram() -> (DiagramSpec, String) {
        let diagram = DiagramSpec(title: "Place an order", question: "How is an order saved?", takeaway: "The API validates quantity through OrderService and persists the order through OrderRepository.", direction: "LR", nodes: [
            .init(id: "api", label: "Order API", kind: "api", source: "api.py:9"),
            .init(id: "service", label: "OrderService", kind: "service", source: "service.py:5"),
            .init(id: "repository", label: "OrderRepository", kind: "database", source: "repository.py:8")
        ], edges: [
            .init(from: "api", to: "service", label: "1. place order", evidence: "api.py:16"),
            .init(from: "service", to: "repository", label: "2. save order", evidence: "service.py:9")
        ], omitted: "One successful static path. Invalid quantity raises ValueError before the insert.")
        check((try? CodeArchitecture.validateSequence(diagram, root: fixture)) != nil, "sequence with ordered, source-backed messages accepted")
        var badSequence = diagram; badSequence.edges[0].label = "2. out of order"
        check((try? CodeArchitecture.validateSequence(badSequence, root: fixture)) == nil, "unordered sequence rejected")
        badSequence = diagram; badSequence.edges[0].evidence = "missing.py:1"
        check((try? CodeArchitecture.validateSequence(badSequence, root: fixture)) == nil, "sequence with invented evidence rejected")
        let mermaid = DiagramAI.sequenceMermaid(diagram)
        check(mermaid.hasPrefix("sequenceDiagram\n") && mermaid.contains("p0->>p1: 1. place order"), "sequence is a time-axis Mermaid diagram")
        var unsafe = diagram; unsafe.nodes[0].label = "API\nparticipant evil as <script>;"
        check(!DiagramAI.sequenceMermaid(unsafe).contains("<script>") && !DiagramAI.sequenceMermaid(unsafe).contains("\nparticipant evil"), "model labels cannot inject Mermaid statements or HTML")
        return (diagram, mermaid)
    }

    func language(_ report: CodeCoverage, _ id: String) -> CodeCoverage.Language? { report.languages.first { $0.language == id } }

    func checkCoverage() -> CodeArchitectureCoverageResult {
        let scanOnly = CodeArchitecture.coverage(modules: modules, model: nil, skipped: [], capabilities: capabilities)
        check(scanOnly.version == CodeCoverage.currentVersion && !scanOnly.hasModel, "coverage carries its format version and whether a model informed it")
        check(scanOnly.languages.map(\.language) == ["javascript", "python", "sql"], "coverage lists the project's code languages in a stable order and leaves documents out")
        check(scanOnly.languages.allSatisfy { $0.level == .partial && $0.full == 0 } && language(scanOnly, "python")?.partial == 3, "without a model every language is at most partial")
        check(scanOnly.unassignedFiles == 0 && scanOnly.reasons.contains { $0.hasPrefix("No code model yet") }, "a scan-only report says the model is missing instead of counting files as unassigned")
        check(scanOnly.reasons.contains("sql: no import or type-reference extraction (1 file)") && scanOnly.reasons.contains("sql: no declaration outline (1 file)")
              && !scanOnly.reasons.contains { $0.hasPrefix("python:") }, "missing scanner capabilities are named per language")
        let analyzed = checkAnalyzedCoverage()
        checkStrayFileCoverage()
        let (skips, skipped) = checkSkippedFileCoverage()
        return CodeArchitectureCoverageResult(analyzed: analyzed, skips: skips, skipped: skipped)
    }

    private func checkAnalyzedCoverage() -> CodeCoverage {
        let analyzed = CodeArchitecture.coverage(modules: modules, model: model, skipped: [], capabilities: capabilities)
        check(language(analyzed, "python")?.level == .full && language(analyzed, "python")?.full == 3
              && language(analyzed, "javascript")?.level == .full, "languages with dependencies, outlines and component ownership are fully understood")
        check(language(analyzed, "sql")?.level == .partial && language(analyzed, "sql")?.partial == 1, "a language the scanner cannot parse stays partial even when the model owns its files")
        check(analyzed.hasModel && analyzed.unassignedFiles == 0 && !analyzed.reasons.contains { $0.hasPrefix("No code model") }, "a complete model leaves no unassigned files")
        return analyzed
    }

    private func checkStrayFileCoverage() {
        var withStrays = modules
        withStrays.nodes += [ArchNode(id: "m:scripts/tool.py", parent: "m:", kind: "file", name: "tool.py", path: "scripts/tool.py", language: "python"),
                             ArchNode(id: "m:Model.java", parent: "m:", kind: "file", name: "Model.java", path: "Model.java", language: "java")]
        let strays = CodeArchitecture.coverage(modules: withStrays, model: model, skipped: [], capabilities: capabilities)
        check(language(strays, "python")?.level == .full && language(strays, "python")?.notAnalyzed == 1 && language(strays, "python")?.full == 3,
              "files outside the model count as not analyzed without hiding the understood ones")
        check(language(strays, "java")?.level == .notAnalyzed && strays.unassignedFiles == 2
              && strays.reasons.contains("2 scanned files not owned by any component of the code model"), "a language the model ignores entirely is reported as not analyzed")
    }

    private func checkSkippedFileCoverage() -> ([CodeCoverage.Skipped], CodeCoverage) {
        let skips = [CodeCoverage.Skipped(language: "javascript", reason: .tooLarge, files: 2),
                     CodeCoverage.Skipped(language: "javascript", reason: .generatedBundle, files: 1),
                     CodeCoverage.Skipped(language: "toml", reason: .configFormat, files: 4)]
        let skipped = CodeArchitecture.coverage(modules: modules, model: model, skipped: skips, capabilities: capabilities)
        check(language(skipped, "javascript")?.level == .full && language(skipped, "javascript")?.notAnalyzed == 3 && language(skipped, "javascript")?.files == 4,
              "large and bundled files are counted as not analyzed next to the understood files of their language")
        check(language(skipped, "toml")?.level == .notAnalyzed && language(skipped, "toml")?.notAnalyzed == 4, "configuration formats appear as not analyzed languages")
        check(skipped.reasons.contains("2 javascript files: larger than the 512 KB parse limit")
              && skipped.reasons.contains("1 javascript file: minified or bundled third-party code")
              && skipped.reasons.contains("4 toml files: configuration, build or plain-text formats without a dependency graph")
              && skipped.skipped == skips, "skipped files keep their reasons per language and the raw groups for a later recomputation")
        let emptyModules = ArchView(id: "modules", nodes: [ArchNode(id: "m:", kind: "root", name: "Empty")], edges: [])
        let empty = CodeArchitecture.coverage(modules: emptyModules, model: nil, skipped: [], capabilities: capabilities)
        check(empty.languages.isEmpty && empty.unassignedFiles == 0 && empty.reasons.isEmpty, "an empty project has an empty report rather than a missing-model complaint")
        return (skips, skipped)
    }

    func checkScenarios() -> CodeArchitectureModel {
        // Automatic scenarios: the analysis answer proposes them; invalid ones are dropped, each
        // with a reason the coverage report repeats, and at most five are kept.
        check((CodeArchitecture.schema["required"] as? [String])?.contains("scenarios") == true
              && CodeArchitecture.prompt(root: fixture, files: paths).contains("return scenarios: 3 interaction scenarios (at most 5)"),
              "the analysis request asks for 3 to 5 scenarios chosen from the entry points")
        let suggested = suggestedScenarioModel()
        let accepted = CodeArchitecture.withAcceptedScenarios(suggested, modules: modules)
        check(accepted.scenarios?.map(\.title) == ["Place an order", "Submit from the web", "Validate", "Persist", "Create schema"],
              "scenarios keep their order; duplicates by title, empty fields, outside or unknown scopes and the sixth are dropped")
        check(accepted.scenarios?.allSatisfy { $0.title == $0.title.trimmingCharacters(in: .whitespaces) } == true, "accepted scenario fields are trimmed")
        checkScenarioNotes(accepted.scenarioNotes ?? [])
        checkScenarioShortage(accepted: accepted)
        return accepted
    }

    private func suggestedScenarioModel() -> CodeArchitectureModel {
        var suggested = model
        suggested.scenarios = [
            .init(title: "Place an order", question: "How is an order saved?", scope: "api.py"),
            .init(title: " place an ORDER ", question: "How is an order saved, again?", scope: "service.py"),
            .init(title: "", question: "How is the schema created?", scope: "schema.sql"),
            .init(title: "Load the page", question: "   ", scope: "web/app.js"),
            .init(title: "Escape", question: "How does it escape?", scope: "../api.py"),
            .init(title: "Ghost", question: "How is a ghost traced?", scope: "missing.py"),
            .init(title: "Submit from the web", question: "How does the browser post an order?", scope: "web/app.js"),
            .init(title: "Validate", question: "How is quantity validated?", scope: "service.py"),
            .init(title: "Persist", question: "How is a row inserted?", scope: "repository.py"),
            .init(title: "Create schema", question: "How is the table created?", scope: "schema.sql"),
            .init(title: "Sixth", question: "How is the sixth flow handled?", scope: "api.py")
        ]
        return suggested
    }

    private func checkScenarioNotes(_ notes: [String]) {
        check(notes.count == 6 && notes.contains("Dropped a duplicate scenario: place an ORDER")
              && notes.filter { $0 == "Dropped a suggested scenario without a title or question" }.count == 2
              && notes.contains { $0.hasPrefix("Dropped the scenario \"Escape\"") && $0.hasSuffix("../api.py") }
              && notes.contains { $0.hasPrefix("Dropped the scenario \"Ghost\"") }
              && notes.contains("Dropped the scenario \"Sixth\": at most 5 automatic scenarios are traced"),
              "every dropped scenario is explained once")
        check(!notes.contains { $0.contains("expected") }, "five accepted scenarios raise no shortage note")
    }

    private func checkScenarioShortage(accepted: CodeArchitectureModel) {
        var few = model
        few.scenarios = [.init(title: "One", question: "How is one done?", scope: "api.py"), .init(title: "Two", question: "How is two done?", scope: "web/app.js")]
        check(CodeArchitecture.withAcceptedScenarios(few, modules: modules).scenarioNotes == ["The analysis suggested 2 scenarios to trace automatically; 3 were expected"],
              "fewer than three scenarios are reported, not refused")
        check(CodeArchitecture.withAcceptedScenarios(model, modules: modules).scenarioNotes == ["The analysis suggested no scenario to trace automatically"]
              && CodeArchitecture.withAcceptedScenarios(model, modules: modules).scenarios == [], "an answer without scenarios is reported as such")
    }

    func checkTraceAndSizeReasons(accepted: CodeArchitectureModel, analyzed: CodeCoverage) -> CodeArchitectureModel {
        let notes = accepted.scenarioNotes ?? []
        checkScenarioCoverage(accepted: accepted, notes: notes, analyzed: analyzed)
        // Failed automatic traces and the size cap of the automatic analysis are coverage reasons too.
        var untraced = accepted
        untraced.tracedSignature = "sig1"
        untraced.traceNotes = ["Could not trace the scenario \"Place an order\": the assistant is signed out"]
        let untracedCoverage = CodeArchitecture.coverage(modules: modules, model: untraced, skipped: [], capabilities: capabilities)
        check(untracedCoverage.reasons.suffix(7) == (notes + untraced.traceNotes!)[...], "trace failures follow the scenario notes in the coverage reasons")
        let cappedReason = "Project has 5001 source files; automatic analysis stops at 5000, use Refresh"
        let capped = CodeArchitecture.coverage(modules: modules, model: model, skipped: [], capabilities: capabilities, sourceFileCount: 5001)
        check(capped.reasons.contains(cappedReason) && capped.reasons.last == cappedReason
              && !CodeArchitecture.coverage(modules: modules, model: model, skipped: [], capabilities: capabilities, sourceFileCount: 5000).reasons.contains(cappedReason)
              && !analyzed.reasons.contains { $0.hasPrefix("Project has") },
              "the size cap is a coverage reason only above 5000 source files of a project X-Ray")
        return untraced
    }

    private func checkScenarioCoverage(accepted: CodeArchitectureModel, notes: [String], analyzed: CodeCoverage) {
        let scenarioCoverage = CodeArchitecture.coverage(modules: modules, model: accepted, skipped: [], capabilities: capabilities)
        check(scenarioCoverage.reasons.suffix(6) == notes[...] && scenarioCoverage.languages == analyzed.languages,
              "the coverage report repeats the scenario notes after the language reasons")
    }

    func checkSequenceStaleness(_ diagram: DiagramSpec) -> CodeArchitectureSequences {
        // Sequences: per-sequence staleness through the cited files, automatic ones replaced as a set.
        var signed = modules
        for i in signed.nodes.indices where signed.nodes[i].kind == "file" { signed.nodes[i].signature = "s-" + signed.nodes[i].path! }
        let traced = CodeSequence(scope: "code:", diagram: diagram, modules: signed, auto: true)
        check(traced.auto && traced.signature == "sig1" && traced.citedPaths == ["api.py", "repository.py", "service.py"]
              && traced.citedSignatures == ["api.py": "s-api.py", "repository.py": "s-repository.py", "service.py": "s-service.py"],
              "a sequence records the files its participants and messages cite with their signatures")
        var lineless = diagram
        lineless.nodes.append(.init(id: "browser", label: "Browser", kind: "external", source: "web/app.js"))
        check(CodeSequence.citedPaths(of: lineless) == ["api.py", "repository.py", "service.py", "web/app.js"], "citations with and without a line number are both paths")
        checkStaleness(of: traced, signed: signed)
        let manual = checkManualSequence(diagram, signed: signed)
        checkAutomaticReplacement(traced: traced, manual: manual)
        return CodeArchitectureSequences(manual: manual, traced: traced)
    }

    private func checkStaleness(of traced: CodeSequence, signed: ArchView) {
        check(!traced.isStale(modules: signed), "a sequence is fresh while its cited files are unchanged")
        check(!traced.isStale(modules: staleElsewhere(signed)), "a root change caused by an uncited file does not stale the sequence")
        var citedChanged = signed
        citedChanged.nodes[signed.nodes.firstIndex { $0.path == "service.py" }!].signature = "changed"
        check(traced.isStale(modules: citedChanged), "a changed cited file stales the sequence")
        var citedRemoved = signed
        citedRemoved.nodes.removeAll { $0.path == "service.py" }
        check(traced.isStale(modules: citedRemoved), "a vanished cited file stales the sequence")
    }

    private func staleElsewhere(_ signed: ArchView) -> ArchView {
        var elsewhere = signed
        elsewhere.nodes[0].signature = "sig2"
        elsewhere.nodes[signed.nodes.firstIndex { $0.path == "web/app.js" }!].signature = "changed"
        return elsewhere
    }

    private func checkManualSequence(_ diagram: DiagramSpec, signed: ArchView) -> CodeSequence {
        let elsewhere = staleElsewhere(signed)
        let manual = CodeSequence(scope: "code:", signature: "sig1", diagram: diagram, createdAt: Date())
        check(!manual.auto && manual.citedPaths.isEmpty && !manual.isStale(modules: signed) && manual.isStale(modules: elsewhere),
              "a sequence without cited paths is manual and falls back to the root signature")
        return manual
    }

    private func checkAutomaticReplacement(traced: CodeSequence, manual: CodeSequence) {
        var oldAuto = traced; oldAuto.diagram.title = "Old automatic"
        var newAuto = traced; newAuto.diagram.title = "New automatic"
        let replaced = CodeArchitecture.replacingAutoSequences(in: [oldAuto, manual], with: [newAuto, manual])
        check(replaced.map(\.diagram.title) == ["New automatic", "Place an order"] && replaced.map(\.auto) == [true, false],
              "an automatic refresh replaces automatic sequences and keeps the manual trace")
        check(CodeArchitecture.replacingAutoSequences(in: [oldAuto, manual], with: []).map(\.diagram.title) == ["Place an order"],
              "an automatic refresh without results removes nothing manual")
    }

}
