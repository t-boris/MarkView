import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapDocumentSuite {
    static let handEdited = """
    ---
    type: research-map
    id: hand
    title: Old title
    created: 2026-11-04
    status: complete
    owner: boris
    ---

    # Anything

    Some intro text that is not a section.

    ## Question

    Why?

    ## Map

    - [Root](#n1)
      - [First](#n2)
      - A new idea typed by hand
        - [Deeper](#n7)
    * [Second top level](#n9)
    - [Clone of root](#n1)

    ## Notes

    My own notes stay.

    ## Connections

    - [First](#n2) ↔ [Deeper](#n7)
    - [First](#n2) ↔ [First](#n2)
    - [Deeper](#n7) ↔ [First](#n2)
    - [First](#n2) ↔ [Ghost](#n55)
    - plain text

    ## Nodes

    ### Root {#n1}

    - tags: a, b
    - color: #112233

    Root text.

    ### First {#n2}

    - layout: zigzag
    - position: 10, nope

    First text
    ### Plain heading
    still First.

    ### Orphan {#n40}

    Orphan text.
    """

    func checkHandEditedStructure() {
        hand = parsed(Self.handEdited)!
        check("hand edit: root", hand.root?.id == "n1" && hand.root?.title == "Root")
        check("hand edit: item without id gets a fresh id above every id in the file, orphan sections included", hand.nodes.contains { $0.title == "A new idea typed by hand" && $0.id == "n41" })
        check("hand edit: nested under its parent", hand.node("n41")?.parent == "n1" && hand.node("n7")?.parent == "n41")
        check("hand edit: second top-level item hangs under the root", hand.nodes.first { $0.title == "Second top level" }?.parent == "n1")
        check("hand edit: repeated id gets a new one", hand.nodes.filter { $0.title == "Clone of root" }.count == 1 && hand.node("n1")?.title == "Root")
        check("hand edit: outline order is a pre-order", hand.nodes.map(\.title) == ["Root", "First", "A new idea typed by hand", "Deeper", "Second top level", "Clone of root"])
        check("hand edit: properties", hand.node("n1")?.tags == ["a", "b"] && hand.node("n1")?.color == "#112233")
        check("hand edit: unknown layout ignored, bad position ignored", hand.node("n2")?.layout == "" && hand.node("n2")?.x == nil)
    }

    func checkHandEditedContent() {
        check("hand edit: a heading without an id stays in the description", hand.node("n2")?.description == "First text\n### Plain heading\nstill First.")
        check("hand edit: orphan section dropped with its text", !hand.nodes.contains { $0.id == "n40" } && !hand.markdown().contains("Orphan text"))
        check("hand edit: plain headings are not escaped on rewrite", hand.markdown().contains("\n### Plain heading\n"))
        check("hand edit: only valid distinct connections", hand.links == [M.Link(from: "n2", to: "n7")])
        check("hand edit: unknown section kept", hand.extraSections == ["## Notes\n\nMy own notes stay."])
        check("hand edit: unknown front matter kept", hand.markdown().contains("owner: boris"))
        check("hand edit: rewritten file reads back the same", parsed(hand.markdown()) == hand)
        check("hand edit: question from its section", hand.question == "Why?")
        check("hand edit: rewritten file keeps the note section", hand.markdown().contains("## Notes\n\nMy own notes stay."))
    }

    func checkNotAMap() {
        check("other front matter is not a map", { if case .failure = M.parse("---\ntype: research\n---\n\n# T\n") { return true }; return false }())
        check("no front matter is not a map", { if case .failure = M.parse("# T\n\n## Map\n\n- a\n") { return true }; return false }())
        check("no map list is not a map", { if case .failure(let p) = M.parse("---\ntype: research-map\n---\n\n# T\n"), p.message.contains("Map") { return true }; return false }())
        check("empty map list is not a map", { if case .failure = M.parse("---\ntype: research-map\n---\n\n## Map\n\nnothing\n") { return true }; return false }())
        check("front matter with a comment is refused", { if case .failure = M.parse("---\ntype: research-map\n# comment\n---\n\n## Map\n\n- a\n") { return true }; return false }())
        check("isMap only for the map type", !M.isMap("---\ntype: research\n---\n") && M.isMap("---\ntype: research-map\n---\n"))
        check("CRLF files read", parsed("---\r\ntype: research-map\r\n---\r\n\r\n## Map\r\n\r\n- [A](#n1)\r\n  - [B](#n2)\r\n")?.nodes.count == 2)
        check("tabs indent the outline", parsed("---\ntype: research-map\n---\n\n## Map\n\n- [A](#n1)\n\t- [B](#n2)\n")?.node("n2")?.parent == "n1")
    }

    func checkEvidenceVerification() {
        let files: Set<String> = ["src/tree.swift"]
        let exists: (String) -> Bool = { files.contains($0) }
        check("project fact with an existing file stays", M.verified(label: .projectFact, text: "Built here", source: "src/tree.swift:3", pathExists: exists).label == .projectFact)
        let ghost = M.verified(label: .projectFact, text: "Built there", source: "src/ghost.swift", pathExists: exists)
        check("project fact with a missing file becomes inference", ghost.label == .aiInference && ghost.text.contains("labelled as inference"))
        check("external fact without a URL becomes inference", M.verified(label: .externalFact, text: "It is so", source: "", pathExists: exists).label == .aiInference)
        check("external fact with a URL stays", M.verified(label: .externalFact, text: "It is so", source: "https://example.com/a", pathExists: exists).label == .externalFact)
        check("inference stays", M.verified(label: .aiInference, text: "I think", source: "", pathExists: exists).label == .aiInference)
    }

    func checkSnapshot() {
        let snap = rich.snapshot(job: M.JobInfo(kind: "research", label: "Research: x", step: "Reading", startedAt: 5), created: "n4", notice: "hello")
        let snapJSON = M.json(snap)
        let back = try! JSONSerialization.jsonObject(with: Data(snapJSON.utf8)) as! [String: Any]
        check("snapshot is ok with the title", back["ok"] as? Bool == true && back["title"] as? String == rich.title)
        check("snapshot lists nodes in outline order", (back["nodes"] as? [[String: Any]])?.map { $0["id"] as! String } == rich.nodes.map(\.id))
        check("snapshot nodes carry null positions", ((back["nodes"] as? [[String: Any]])?.first?["x"]) is NSNull)
        check("snapshot carries evidence labels", ((back["nodes"] as? [[String: Any]])?.first { $0["id"] as? String == "n2" }?["evidence"] as? [[String: String]])?.first?["label"] == "Project fact")
        check("snapshot carries links, layouts, queries", (back["links"] as? [Any])?.count == 1 && (back["layouts"] as? [Any])?.count == 7 && (back["webQueries"] as? [String])?.count == 2)
        check("snapshot carries the job and the answer fields", (back["job"] as? [String: Any])?["step"] as? String == "Reading" && back["created"] as? String == "n4" && back["notice"] as? String == "hello")
        check("snapshot without a job has null", (try! JSONSerialization.jsonObject(with: Data(M.json(rich.snapshot()).utf8)) as! [String: Any])["job"] is NSNull)
        let bad = try! JSONSerialization.jsonObject(with: Data(M.json(M.unreadableSnapshot(problem: "No map")).utf8)) as! [String: Any]
        check("unreadable snapshot says why", bad["ok"] as? Bool == false && bad["problem"] as? String == "No map")
        check("line separators are escaped for JavaScript", !M.json(["a": "x\u{2028}y"]).contains("\u{2028}"))
    }

    func checkStatus() {
        var status = M.new(id: "x", question: "Q", created: "d", targets: [], attachments: [])
        status.markIncomplete("cancelled\nafter 1:02")
        check("incomplete keeps the reason on one line", status.status == .incomplete && status.incompleteReason == "cancelled after 1:02")
        status.markResearching()
        check("researching clears the reason", status.status == .researching && status.incompleteReason.isEmpty)
        status.markComplete()
        check("complete", status.status == .complete && parsed(status.markdown())?.status == .complete)
    }
}
