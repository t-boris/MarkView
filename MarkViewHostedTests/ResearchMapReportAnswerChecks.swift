import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapReportSuite {
    func checkAnswerParsing() {
        let smallJSON = json(smallDraft)
        check("plain JSON is read back to the same draft", parsedDraft(smallJSON) == smallDraft)
        check("a fenced json block with prose around it is read", parsedDraft("Here is the report:\n\n```json\n\(smallJSON)\n```\n\nI hope it helps.") == smallDraft)
        check("prose with braces before the object does not hide it", parsedDraft("The {map} has {{x}} nodes. Answer: \(smallJSON)") == smallDraft)
        check("placeholders and braces inside strings do not end the object early", parsedDraft(smallJSON)?.sections[2].markdown.contains("{{diagram:d1}}") == true)
        check("garbage has no JSON", failure("no json at all") == .noJSON && failure("") == .noJSON && failure("{ \"title\": ") == .noJSON)
        check("an object without sections is not an answer", failure("{\"title\": \"x\"}") == .noJSON)
    }

    func checkAnswerShapes() {
        check("empty sections are malformed", { if case .malformed? = failure("{\"sections\": []}") { return true }; return false }())
        check("a section of the wrong shape is malformed and says which", { if case .malformed(let why)? = failure("{\"sections\": [{\"heading\": \"a\", \"markdown\": \"b\", \"covers\": []}, {\"heading\": 3}]}") { return why.contains("section 2") }; return false }())
        check("covers of the wrong type are malformed", { if case .malformed? = failure("{\"sections\": [{\"heading\": \"a\", \"markdown\": \"b\", \"covers\": \"n1\"}]}") { return true }; return false }())
        check("a missing covers list is an empty one", parsedDraft("{\"sections\": [{\"heading\": \"a\", \"markdown\": \"b\"}]}")?.sections.first?.covers == [])
        check("a diagram of the wrong shape is malformed", { if case .malformed? = failure("{\"sections\": [{\"heading\": \"a\", \"markdown\": \"b\"}], \"diagrams\": [{\"id\": \"d1\"}]}") { return true }; return false }())
        check("the diagram kind is lower-cased and trimmed", parsedDraft("{\"sections\": [{\"heading\": \"a\", \"markdown\": \"b\"}], \"diagrams\": [{\"id\": \" d1 \", \"kind\": \" Flowchart \", \"what\": \"x\"}]}")?.diagrams.first == R.Draft.Diagram(id: "d1", kind: "flowchart", what: "x"))
        check("a null diagrams list is none", parsedDraft("{\"sections\": [{\"heading\": \"a\", \"markdown\": \"b\"}], \"diagrams\": null}")?.diagrams == [])
        check("the Sources heading is kept when it is plain and dropped when it is not", parsedDraft("{\"sections\": [{\"heading\": \"a\", \"markdown\": \"b\"}], \"sourcesHeading\": \"Источники\"}")?.sourcesHeading == "Источники" && parsedDraft("{\"sections\": [{\"heading\": \"a\", \"markdown\": \"b\"}], \"sourcesHeading\": \"<b>Sources</b>\"}")?.sourcesHeading == "")
        check("a failure has a message for the repair round", R.Failure.noJSON.message.contains("JSON") && R.Failure.malformed("x").message.contains("x"))
    }

    func checkGoodNarratives() {
        check("a narrative of the small map passes every check", R.check(draft: smallDraft, map: small).isEmpty)
        check("a narrative of the large map passes every check", R.check(draft: narrative(big), map: big).isEmpty)
    }

    func checkOutlineRejected() {
        let bigOutline = reshaped(big)
        check("the old numbered-heading report reshaped into the answer format is rejected as an outline", has(R.check(draft: bigOutline, map: big), .headingPerNode))
        check("the rejection says how many headings there are and what to do", message(R.check(draft: bigOutline, map: big), .headingPerNode).contains("61 nodes") && message(R.check(draft: bigOutline, map: big), .headingPerNode).contains("fewer sections"))
        var smallOutlineMap = small
        setNode(&smallOutlineMap, nFlow) { $0.visual = ""; $0.description = "How the deployment runs." }
        setNode(&smallOutlineMap, nShot) { $0.visual = ""; $0.description = "The staging dashboard." }
        let smallOutline = reshaped(smallOutlineMap)
        check("the old report of a small map reshaped the same way is rejected too", has(R.check(draft: smallOutline, map: smallOutlineMap), .headingPerNode))
    }

    func checkBulletDrafts() {
        func bullets(_ count: Int) -> String { (1...count).map { "- Finding number \($0) is stated here as a short line of about eighty characters long" }.joined(separator: "\n") }
        let listDraft = R.Draft(title: "t", sections: [
            R.Draft.Section(heading: "Introduction", markdown: "This report lists what the map found about releases and how sure we are of each point in it.\n\n" + bullets(6), covers: ["n1", nBuild]),
            R.Draft.Section(heading: "Body", markdown: "The findings of the body of the map follow in the list below, one line each, in map order.\n\n" + bullets(8), covers: [nTest, nFlow, nShot]),
            R.Draft.Section(heading: "Conclusions", markdown: "The open points are listed here, and each of them needs a decision before the release process is changed.\n\n" + bullets(6), covers: [nBack, nNotary, nRisk]),
        ], diagrams: [])
        let listProblems = R.check(draft: listDraft, map: small)
        check("a draft that is mostly bullet points is rejected", has(listProblems, .nodeList) && !has(listProblems, .headingPerNode))
        check("the bullet rejection gives the share", message(listProblems, .nodeList).contains("% of the text is bullet points"))
        check("a short list inside a narrative is fine", { var d = smallDraft; d.sections[3].markdown += "\n\n- First, ask the notary service for its limits.\n- Second, decide how long a release may wait.\n- Third, write the answer into the process."; return R.check(draft: d, map: small).isEmpty }())
        check("a list continued on indented lines still counts as one list", { var d = listDraft; d.sections = d.sections.map { var s = $0; s.markdown = s.markdown.replacingOccurrences(of: "long", with: "long\n  and a second line of the same item"); return s }; return has(R.check(draft: d, map: small), .nodeList) }())
    }

    func checkThinDrafts() {
        let thinDraft = R.Draft(title: "t", sections: [
            R.Draft.Section(heading: "Introduction", markdown: "The question and the answer in brief, written in a couple of sentences so that the introduction has prose to start with.", covers: ["n1", nBuild, nTest]),
            R.Draft.Section(heading: "A", markdown: "Short.", covers: [nFlow]),
            R.Draft.Section(heading: "B", markdown: "Short.", covers: [nShot, nBack]),
            R.Draft.Section(heading: "C", markdown: "Short.", covers: [nNotary, nRisk]),
        ], diagrams: [])
        check("sections with almost no prose are rejected", has(R.check(draft: thinDraft, map: small), .thinProse))
        check("a report too short for its map is rejected", has(R.check(draft: thinDraft, map: small), .tooShort) && has({ var d = narrative(big); d.sections = d.sections.map { var s = $0; s.markdown = String(s.markdown.prefix(150)); return s }; return R.check(draft: d, map: big) }(), .tooShort))
    }

    func checkCoverage() {
        check("fewer than three sections is rejected", has(R.check(draft: R.Draft(title: "t", sections: Array(smallDraft.sections.prefix(2)), diagrams: []), map: small), .structure))
        check("an empty introduction is rejected", { var d = smallDraft; d.sections[0].markdown = ""; return has(R.check(draft: d, map: small), .structure) }())
        check("a section without a heading is rejected", { var d = smallDraft; d.sections[1].heading = ""; return has(R.check(draft: d, map: small), .structure) }())
        check("a dropped node is reported with its id and title", { var d = smallDraft; d.sections[1].covers = [nBuild, nTest]; let p = R.check(draft: d, map: small); return has(p, .missingNodes) && message(p, .missingNodes).contains("\(nNotary) \"Notarization\"") && !message(p, .missingNodes).contains("\(nTest) \"Test\"") }())
        check("a node that is covered twice is fine", { var d = smallDraft; d.sections[3].covers.append(nBuild); return R.check(draft: d, map: small).isEmpty }())
        check("an id that is not a node is reported", { var d = smallDraft; d.sections[3].covers.append("n99"); let p = R.check(draft: d, map: small); return has(p, .unknownNodes) && message(p, .unknownNodes).contains("n99") }())
        check("a large map reports how many nodes are missing beyond the list", { var d = narrative(big); d.sections = [d.sections[0], d.sections[1]]; return message(R.check(draft: d, map: big), .missingNodes).contains("and 10 more") }())
    }

    func checkCitations() {
        check("a citation of a source the map does not have is reported", { var d = smallDraft; d.sections[1].markdown += " It was also said elsewhere [47]."; let p = R.check(draft: d, map: small); return has(p, .badCitation) && message(p, .badCitation).contains("[47]") && message(p, .badCitation).contains("[1] to [3]") }())
        check("citation [0] is reported", { var d = smallDraft; d.sections[1].markdown += " Zero [0]."; return has(R.check(draft: d, map: small), .badCitation) }())
        check("several citations in one bracket and ranges are checked one by one", { var d = smallDraft; d.sections[1].markdown += " Both [1, 2] and [1-3] are fine."; let ok = R.check(draft: d, map: small).isEmpty; d.sections[1].markdown += " But [2, 5] and [3-6] are not."; return ok && has(R.check(draft: d, map: small), .badCitation) }())
        check("the numbers of a citation are read from the text", R.citations(in: "A [1] b [2, 3] c [4-6] d [7](http://x.org) e `x[9]`") == [1, 2, 3, 4, 5, 6])
        check("code and links are not citations", { var d = smallDraft; d.sections[1].markdown += " The array `items[7]` and [8](https://example.com/blue-green) are no citations.\n\n```\nlet a = b[12]\n```"; return !has(R.check(draft: d, map: small), .badCitation) }())
        check("a map without sources allows no citation", { var d = smallDraft; d.sections[1].markdown = "Plain text without sources is fine and long enough to be prose for the check [1]."; return has(R.check(draft: d, map: M.new(id: "e", question: "Q", created: "d", targets: [], attachments: [])), .badCitation) }())
    }

    func checkPlaceholderSyntax() {
        check("a placeholder of an unknown kind is malformed", has(with { $0.sections[1].markdown += "\n\n{{picture:x}}" }, .badPlaceholder))
        check("a placeholder without an id is malformed", has(with { $0.sections[1].markdown += "\n\n{{node}}" }, .badPlaceholder))
        check("the old placeholder with a pipe is malformed", has(with { $0.sections[1].markdown += "\n\n{{diagram:flowchart|the flow}}" }, .badPlaceholder))
        check("a placeholder inside a sentence is malformed", has(with { $0.sections[1].markdown += " See {{node:\(nFlow)}} for the flow." }, .badPlaceholder))
        check("an unclosed placeholder is malformed", has(with { $0.sections[1].markdown += "\n\n{{node:\(nFlow)" }, .badPlaceholder))
        check("{{node:ID}} of a node without a picture is reported", { let p = with { $0.sections[1].markdown += "\n\n{{node:\(nTest)}}" }; return has(p, .badNodePlaceholder) && message(p, .badNodePlaceholder).contains(nTest) }())
        check("{{node:ID}} of a node that does not exist is reported", has(with { $0.sections[1].markdown += "\n\n{{node:n99}}" }, .badNodePlaceholder))
        check("{{node:ID}} of the same picture twice is allowed", with { $0.sections[2].markdown += "\n\n{{node:\(nFlow)}}" }.isEmpty)
    }

    func checkDiagramRequests() {
        check("a diagram requested and not placed is reported", { let p = with { $0.sections[2].markdown = $0.sections[2].markdown.replacingOccurrences(of: "{{diagram:d1}}", with: "") }; return has(p, .diagramNotPlaced) && message(p, .diagramNotPlaced).contains("d1") }())
        check("a diagram placed twice is reported", { let p = with { $0.sections[3].markdown += "\n\n{{diagram:d1}}" }; return has(p, .diagramPlacedTwice) && message(p, .diagramPlacedTwice).contains("2 times") }())
        check("a placeholder for a diagram that was never requested is reported", has(with { $0.sections[3].markdown += "\n\n{{diagram:d7}}" }, .badDiagramRequest))
        check("a diagram with an unknown kind is reported", has(with { $0.diagrams[0].kind = "mindmap" }, .badDiagramRequest))
        check("a diagram with a bad id, no description or a repeated id is reported", has(with { $0.diagrams[0].id = "flow" }, .badDiagramRequest) && has(with { $0.diagrams[0].what = "" }, .badDiagramRequest) && has(with { $0.diagrams.append($0.diagrams[0]) }, .badDiagramRequest))
        check("every diagram kind that DiagramKind knows is accepted", R.diagramKinds.allSatisfy { kind in with { $0.diagrams[0].kind = kind }.isEmpty })
        check("more than the maximum of diagrams is reported", { let p = with { d in for n in 2...(R.maxDiagrams + 1) { d.diagrams.append(R.Draft.Diagram(id: "d\(n)", kind: "flowchart", what: "x")); d.sections[3].markdown += "\n\n{{diagram:d\(n)}}" } }; return has(p, .tooManyDiagrams) && R.maxDiagrams == 8 }())
        check("exactly the maximum is fine", with { d in for n in 2...R.maxDiagrams { d.diagrams.append(R.Draft.Diagram(id: "d\(n)", kind: "pipeline", what: "x")); d.sections[3].markdown += "\n\n{{diagram:d\(n)}}" } }.isEmpty)
        check("a placeholder inside a code block is not one", { let p = with { $0.sections[1].markdown += "\n\n```\n{{broken\n```" }; return !has(p, .badPlaceholder) }())
    }

    func checkUnsafeContent() {
        check("an HTML tag is reported", has(with { $0.sections[1].markdown += " <div class=\"x\">boxed</div>" }, .unsafe))
        check("a script tag is reported", has(with { $0.sections[1].markdown += " <script>alert(1)</script>" }, .unsafe))
        check("a javascript: link is reported", has(with { $0.sections[1].markdown += " [click](javascript:alert(1))" }, .unsafe))
        check("a click directive is reported", has(with { $0.sections[1].markdown += "\n\nclick A href \"http://evil.example\"" }, .unsafe))
        check("HTML in a heading or in the title is reported", has(with { $0.sections[1].heading = "<b>Build</b>" }, .unsafe) && has(with { $0.title = "<img src=x>" }, .unsafe))
        check("an autolink, a comparison and code with angle brackets are fine", with { $0.sections[1].markdown += " See <https://example.com/blue-green> for it; 3 < 4 and a > b hold, and `List<Int>` is code." }.isEmpty)
        check("a Mermaid block written by the model is reported", has(with { $0.sections[1].markdown += "\n\n```mermaid\nflowchart LR\n A --> B\n```" }, .rawDiagram))
        check("an image written by the model is reported", has(with { $0.sections[1].markdown += "\n\n![x](images/x.png)" }, .rawImage))
    }

    func checkInventedContent() {
        check("a link to an address that is not in the map is reported", { let p = with { $0.sections[1].markdown += " Read [this](https://invented.example/page)." }; return has(p, .invented) && message(p, .invented).contains("invented.example") }())
        check("a bare address that is not in the map is reported", has(with { $0.sections[1].markdown += " See https://invented.example/page." }, .invented))
        check("a file path that is not in the map is reported", { let p = with { $0.sections[1].markdown += " The code is in `Sources/Invented.swift:12`." }; return has(p, .invented) && message(p, .invented).contains("Sources/Invented.swift") }())
        check("an address and a path that the map names are fine", with { $0.sections[1].markdown += " See https://example.com/blue-green and `tools/tests/run.sh:3` and `release.sh`." }.isEmpty)
        check("a path that a description names is fine", { var m = small; setNode(&m, nTest) { $0.description = "Suites live in docs/features/slug/overview.md too." }; var d = smallDraft; d.sections[1].markdown += " See `docs/features/slug/overview.md`."; return R.check(draft: d, map: m).isEmpty }())
    }

    func checkRepairPrompt() {
        let repairProblems = with { $0.sections[1].covers = [nBuild]; $0.sections[1].markdown += " <b>x</b>" }
        let repair = R.repairPrompt(problems: repairProblems, previousAnswer: "{\"old\": true}")
        check("the repair prompt lists every problem and the previous answer", repairProblems.count >= 2 && repairProblems.enumerated().allSatisfy { repair.contains("\($0.offset + 1). \($0.element.message)") } && repair.contains("YOUR PREVIOUS ANSWER:") && repair.contains("{\"old\": true}"))
        check("the repair prompt without a previous answer has no such block", !R.repairPrompt(problems: repairProblems).contains("PREVIOUS ANSWER"))
    }
}
