import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapReportSuite {
    func buildAssembledReport() {
        supplied = ["d1": "flowchart TD\n  Bad[Bad release] --> Undo[Republish previous build]"]
        built = R.assemble(draft: smallDraft, map: small, diagrams: supplied, mapName: "release.md", date: "2026-11-05")
        text = built.markdown
    }

    func checkAssembledLayout() {
        check("the report starts with the title and the byline", text.hasPrefix("# Safer releases\n\n*`release.md` · 2026-11-05*\n\n## Why releases need care\n"))
        check("every section has its heading in order", ["## Why releases need care", "## Building and testing", "## Deploying and going back", "## What stays open", "## Sources"].map { text.range(of: $0)?.lowerBound }.compactMap { $0 }.count == 5 && text.range(of: "## Why releases")! .lowerBound < text.range(of: "## What stays open")!.lowerBound)
        check("a diagram node is placed as its Mermaid block", text.contains("```mermaid\n\(flowSource)\n```"))
        check("an image node is placed as its image line", text.contains("![Staging dashboard](images/staging.png)"))
        check("a requested diagram is placed as a Mermaid block where the placeholder stood", text.contains("```mermaid\nflowchart TD\n  Bad[Bad release] --> Undo[Republish previous build]\n```") && text.contains("instant [3].\n\n```mermaid"))
        check("no placeholder is left in the report", !text.contains("{{") && !text.contains("}}") && built.droppedDiagrams.isEmpty && built.emptyVisuals.isEmpty)
        check("the pictures stand between the sentences they belong to", text.contains("what a good run looks like.\n\n```mermaid\nflowchart LR") && text.contains("```\n\n![Staging dashboard]"))
        check("the Sources list is built from the evidence", text.contains("## Sources\n\n- [1] `release.sh` (12, 30, 45) — Project fact ×3\n- [2] `tools/tests/run.sh` (3) — Project fact\n- [3] <https://example.com/blue-green> — External fact\n"))
        check("citations in the text stay as they are", text.contains("waiting for notarization [1]") || text.contains("waits for notarization [1]"))
    }

    func checkSourcesList() {
        var lying = smallDraft
        lying.sections[3].markdown += "\n\n## Sources\n\n- [9] `invented/path.swift` — Project fact"
        let lied = R.assemble(draft: lying, map: small, diagrams: supplied).markdown
        let liedList = lied.components(separatedBy: "\n## Sources\n").last ?? ""
        check("a Sources list the model wrote is caught by the checks, and the final list comes from the evidence only", has(R.check(draft: lying, map: small), .invented) && liedList.hasPrefix("\n- [1] `release.sh` (12, 30, 45) — Project fact ×3\n") && !liedList.contains("[9]") && lied.components(separatedBy: "\n## Sources\n").count == 2)
        check("headings the model writes are kept below the section's own", { var d = smallDraft; d.sections[1].markdown += "\n\n# Big\n\n## Medium"; let t = R.assemble(draft: d, map: small, diagrams: supplied).markdown; return t.contains("\n### Big\n") && t.contains("\n### Medium\n") && !t.contains("\n# Big") && !t.contains("\n## Medium") }())
    }

    func checkAssembledDiagrams() {
        check("a diagram that was not supplied is dropped quietly and reported", { let a = R.assemble(draft: smallDraft, map: small, diagrams: [:]); return a.droppedDiagrams == ["d1"] && !a.markdown.contains("Undo[") && !a.markdown.contains("{{") && !a.markdown.contains("\n\n\n") }())
        check("a supplied diagram that is empty or unsafe is dropped", { let a = R.assemble(draft: smallDraft, map: small, diagrams: ["d1": "  "]); let b = R.assemble(draft: smallDraft, map: small, diagrams: ["d1": "flowchart LR\n  A --> B\n  click A href \"http://x\""]); return a.droppedDiagrams == ["d1"] && b.droppedDiagrams == ["d1"] && !b.markdown.contains("click A") }())
        check("a supplied diagram that is already fenced is not fenced twice", { let a = R.assemble(draft: smallDraft, map: small, diagrams: ["d1": "```mermaid\nflowchart LR\n  A --> B\n```"]); return a.markdown.contains("```mermaid\nflowchart LR\n  A --> B\n```") && !a.markdown.contains("```mermaid\n```mermaid") && a.droppedDiagrams.isEmpty }())
    }

    func checkPicturePlacement() {
        check("a picture the model did not place goes to the end of the section that covers it", { var d = smallDraft; d.sections[2].markdown = "The deployment runs in the order the map describes and a bad release can be undone [1]; a blue-green set-up would make that instant [3].\n\n{{diagram:d1}}"; let a = R.assemble(draft: d, map: small, diagrams: supplied).markdown; let at = a.range(of: "```mermaid\n\(flowSource)")?.lowerBound; let sec = a.range(of: "## Deploying and going back")!.lowerBound; let next = a.range(of: "## What stays open")!.lowerBound; return at != nil && at! > sec && at! < next && a.contains("![Staging dashboard](images/staging.png)") }())
        check("a picture is placed once even when the model names it twice", { var d = smallDraft; d.sections[2].markdown += "\n\n{{node:\(nFlow)}}"; let a = R.assemble(draft: d, map: small, diagrams: supplied).markdown; return a.components(separatedBy: "flowchart LR\n  A[Build]").count == 2 }())
    }

    func checkAssembledFallbacks() {
        check("a visual node without content is left out and reported", { var m = small; setNode(&m, nFlow) { $0.description = "No diagram here." }; let a = R.assemble(draft: smallDraft, map: m, diagrams: supplied); return a.emptyVisuals == [nFlow] && !a.markdown.contains("flowchart LR\n  A[Build]") }())
        check("an empty title falls back to the map's and the byline is optional", { var d = smallDraft; d.title = " "; let t = R.assemble(draft: d, map: small, diagrams: supplied).markdown; return t.hasPrefix("# How should we make releases safer?\n\n## Why releases need care") }())
        check("the Sources heading is the one in the report's language", { var d = smallDraft; d.sourcesHeading = "Источники"; return R.assemble(draft: d, map: small, diagrams: supplied).markdown.contains("## Источники\n\n- [1]") }())
        check("a map without sources has no Sources section", { var m = small; for i in m.nodes.indices { m.nodes[i].evidence = [] }; return !R.assemble(draft: smallDraft, map: m, diagrams: supplied).markdown.contains("## Sources") }())
        check("the report ends with one newline and never has two blank lines in a row", text.hasSuffix("\n") && !text.hasSuffix("\n\n") && !text.contains("\n\n\n"))
        check("the assembled report passes the same text checks as the model's text", R.unsafeReason(text.replacingOccurrences(of: "<https://example.com/blue-green>", with: "")) == nil)
        check("an alt text cannot break out of the image syntax", { var m = small; setNode(&m, nShot) { $0.description = "![bad ] alt [x](y)](images/staging.png)" }; let line = R.assemble(draft: smallDraft, map: m, diagrams: supplied).markdown.components(separatedBy: "\n").first { $0.hasPrefix("![") } ?? ""; return line.range(of: #"^!\[[^\[\]]*\]\([^)]*\)$"#, options: .regularExpression) != nil }())
        let bigBuilt = R.assemble(draft: narrative(big), map: big, diagrams: [:])
        check("a narrative of the large map assembles with every branch and a Sources list", bigBuilt.markdown.contains("## Branch 6") && bigBuilt.markdown.contains("## Sources") && bigBuilt.markdown.contains("`src/branch1/file1.swift` (10)"))
    }

    func checkRealMap() {
        // A copy of a large real map, given by the environment (RESEARCH_MAP_REAL) or found in the project; the checks are skipped without one.
        let realPath = ProcessInfo.processInfo.environment["RESEARCH_MAP_REAL"] ?? "docs/research/2026-11-05-issues-management.md"
        if let realText = try? String(contentsOfFile: realPath, encoding: .utf8), case .success(let real) = M.parse(realText) {
            check("real map: the request names every node id", R.prompt(map: real, mapName: "real.md").user.contains("NODES: \(real.nodes.count)") && real.nodes.allSatisfy { R.prompt(map: real, mapName: "real.md").user.contains("NODE \($0.id) |") })
            check("real map: a story with a section per branch passes", R.check(draft: narrative(real), map: real).isEmpty)
            check("real map: the old report reshaped into sections is rejected", has(R.check(draft: reshaped(real), map: real), .headingPerNode))
            check("real map: a draft that drops a node is reported", { var d = narrative(real); d.sections[1].covers.removeLast(); return has(R.check(draft: d, map: real), .missingNodes) }())
            check("real map: the assembled report has a Sources list with the files of the project", R.assemble(draft: narrative(real), map: real, diagrams: [:]).markdown.contains("## Sources"))
        } else {
            print("skip  real map copy not found; the generated map stood in for it")
        }
    }
}
