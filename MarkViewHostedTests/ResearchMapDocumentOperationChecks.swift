import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapDocumentSuite {
    func checkNewMap() {
        map = M.new(id: "2026-11-04-docs", question: "How do we make the docs easier?\nSecond line", created: "2026-11-04",
                        targets: ["docs/a.md"], attachments: [])
        check("new map has one root", map.nodes.count == 1 && map.nodes[0].id == "n1" && map.nodes[0].parent.isEmpty)
        check("root titled by the first line of the question", map.title == "How do we make the docs easier?")
        check("new map is researching", map.status == .researching)
        check("blank question gets a title", M.new(id: "x", question: "  ", created: "d", targets: [], attachments: []).title == "Research")
    }

    func checkAddingNodes() {
        nav = try! map.addChild(parent: "n1", title: "Navigation")
        search = try! map.addChild(parent: "n1", title: "Search")
        large = try! map.addChild(parent: nav, title: "Large repositories")
        check("ids count up", nav == "n2" && search == "n3" && large == "n4")
        check("outline order keeps a branch together", map.nodes.map(\.id) == ["n1", "n2", "n4", "n3"])
        check("empty title refused", rejected { try map.addChild(parent: "n1", title: "   ") } != nil)
        check("unknown parent refused", rejected { try map.addChild(parent: "n99", title: "x") } != nil)
        check("title cut to 120", { var m = map; let id = try! m.addChild(parent: "n1", title: String(repeating: "a", count: 300)); return m.node(id)!.title.count == 120 }())
        check("depth", map.depth(of: large) == 2 && map.depth(of: "n1") == 0)
        check("descendants", map.descendants(of: "n2") == ["n4"] && map.descendants(of: "n1").count == 3)
    }

    func checkProperties() {
        try! map.update(id: nav, .init(title: "Project navigation", tags: ["ux", "UX", " docs ", ""], color: "#AABBCC", description: "Find things fast.\n"))
        check("update title", map.node(nav)!.title == "Project navigation")
        check("tags are trimmed and deduplicated", map.node(nav)!.tags == ["ux", "docs"])
        check("colour lower-cased", map.node(nav)!.color == "#aabbcc")
        check("description trimmed", map.node(nav)!.description == "Find things fast.")
        check("bad colour refused", rejected { try map.update(id: nav, .init(color: "red")) } != nil)
        check("empty colour clears", { var m = map; try! m.update(id: nav, .init(color: "")); return m.node(nav)!.color.isEmpty }())
        check("empty title refused on update", rejected { try map.update(id: nav, .init(title: " ")) } != nil)
        check("root rename renames the map", { var m = map; try! m.update(id: "n1", .init(title: "Docs")); return m.title == "Docs" }())
        check("oversized description refused", rejected { try map.update(id: nav, .init(description: String(repeating: "x", count: M.descriptionLimit + 1))) } != nil)
    }

    func checkVisualMoveAndConnections() {
        try! map.moveVisual(id: search, x: 120, y: -40)
        check("visual move keeps the parent", map.node(search)!.parent == "n1" && map.node(search)!.x == 120 && map.node(search)!.y == -40)
        check("visual move outside the map refused", rejected { try map.moveVisual(id: search, x: 5_000_000, y: 0) } != nil)

        // MARK: Operations: connections

        try! map.link(nav, search)
        check("connection added", map.links == [M.Link(from: nav, to: search)])
        check("same pair refused", rejected { try map.link(nav, search) } == "This connection already exists.")
        check("reverse pair refused", rejected { try map.link(search, nav) } == "This connection already exists.")
        check("self connection refused", rejected { try map.link(nav, nav) } != nil)
        check("connection to a missing node refused", rejected { try map.link(nav, "n44") } != nil)
        check("unlink either direction", { var m = map; m.unlink(search, nav); return m.links.isEmpty }())
    }

    func checkDelete() {
        var cascade = map
        try! cascade.link(large, "n1")
        let removed = try! cascade.delete(id: nav)
        check("delete removes the branch", removed == 2 && cascade.nodes.map(\.id) == ["n1", "n3"])
        check("delete removes the connections of removed nodes", cascade.links.isEmpty)
        check("root cannot be deleted", rejected { try map.delete(id: "n1") } != nil)
        check("delete keeps other connections", { var m = map; try! m.link(search, "n1"); try! m.delete(id: large); return m.links.count == 2 }())
    }

    func moveBranchUnderSearch() {
        reparent = map
        grandchild = try! reparent.addChild(parent: large, title: "Grandchild")          // n5 under n4 under n2
        sibling2 = try! reparent.addChild(parent: search, title: "Sibling two")        // n6 under n3
        try! reparent.moveVisual(id: nav, x: 10, y: 20)
        try! reparent.moveVisual(id: large, x: 30, y: 40)
        try! reparent.moveVisual(id: search, x: 50, y: 60)
        try! reparent.update(id: nav, .init(color: "#112233"))
        reparent.nodes[reparent.index(of: nav)!].evidence = [M.Evidence(label: .projectFact, text: "A fact.", source: "docs/a.md:3")]
        before = reparent
        try! reparent.link(grandchild, sibling2)
        linksBefore = reparent.links
        try! reparent.move(id: nav, to: search)
    }

    func checkMovedBranch() {
        check("a moved branch becomes the last child of the new parent, with its subtree", reparent.nodes.map(\.id) == ["n1", "n3", "n6", "n2", "n4", "n5"] && reparent.node(nav)!.parent == search)
        check("the descendants keep their parents", reparent.node(large)!.parent == nav && reparent.node(grandchild)!.parent == large)
        check("the moved nodes lose their hand-placed positions and the others keep theirs", reparent.node(nav)!.x == nil && reparent.node(large)!.y == nil && reparent.node(search)!.x == 50 && reparent.node("n1")!.x == nil)
        check("the other properties and the evidence stay", reparent.node(nav)!.color == "#112233" && reparent.node(nav)!.evidence.count == 1 && reparent.node(nav)!.title == "Project navigation")
        check("the logical connections stay", reparent.links == linksBefore)
        check("depth follows the new place", reparent.depth(of: nav) == 2 && reparent.depth(of: grandchild) == 4)
        check("the old parent keeps its other children in order", { var m = before; let a = try! m.addChild(parent: "n1", title: "A"); try! m.move(id: search, to: a); return m.children(of: "n1").map(\.id) == ["n2", a] }())
        check("a moved node is the last child, after the children the parent already has", reparent.children(of: search).map(\.id) == [sibling2, nav])
        check("moving a leaf under a branch puts it after the branch's subtree", { var m = before; try! m.move(id: search, to: nav); return m.nodes.map(\.id) == ["n1", "n2", "n4", "n5", "n3", "n6"] }())
    }

    func checkRefusedMoves() {
        let unchanged = reparent
        check("the root cannot be moved", rejected { var m = reparent; try m.move(id: "n1", to: search) } == "The root node cannot be moved.")
        check("a node cannot become its own child", rejected { var m = reparent; try m.move(id: nav, to: nav) } == "A node cannot become its own child.")
        check("a node cannot be moved under its own descendant", rejected { var m = reparent; try m.move(id: nav, to: grandchild) } == "A node cannot be moved under one of its own descendants.")
        check("moving under the current parent is refused", rejected { var m = reparent; try m.move(id: nav, to: search) }?.contains("already the parent") == true)
        check("an unknown node or parent is refused", rejected { var m = reparent; try m.move(id: "n99", to: search) } != nil && rejected { var m = reparent; try m.move(id: nav, to: "n99") } != nil)
        check("a refused move changes nothing", { var m = reparent; _ = rejected { try m.move(id: nav, to: grandchild) }; return m == unchanged }())
        check("the new parent survives a file round trip", { if case .success(let again) = M.parse(reparent.markdown()) { return again.nodes.map(\.id) == reparent.nodes.map(\.id) && again.nodes.map(\.parent) == reparent.nodes.map(\.parent) && again.links == reparent.links } else { return false } }())
    }

    func checkPictureProperty() {
        pictured = map
        try! pictured.update(id: nav, .init(icon: "🧭", image: "images/nav.png"))
        check("a node keeps both its icon and its picture", pictured.node(nav)!.icon == "🧭" && pictured.node(nav)!.image == "images/nav.png")
        check("the picture is one property line", pictured.markdown().contains("- image: images/nav.png"))
        check("a map without pictures writes no image line", !map.markdown().contains("- image:"))
        check("the picture survives a file round trip with the icon", { if case .success(let again) = M.parse(pictured.markdown()) { return again.node(nav)!.image == "images/nav.png" && again.node(nav)!.icon == "🧭" && again == pictured } else { return false } }())
        check("the picture is in the snapshot for the page", ((pictured.snapshot()["nodes"] as? [[String: Any]])?.first { ($0["id"] as? String) == nav }?["image"] as? String) == "images/nav.png")
        check("an https address is accepted", { var m = pictured; try! m.update(id: nav, .init(image: "https://example.com/a.png")); return m.node(nav)!.image == "https://example.com/a.png" }())
        check("an empty value clears the picture and keeps the icon", { var m = pictured; try! m.update(id: nav, .init(image: "")); return m.node(nav)!.image.isEmpty && m.node(nav)!.icon == "🧭" }())
        check("an absent value leaves the picture alone", { var m = pictured; try! m.update(id: nav, .init(title: "Renamed")); return m.node(nav)!.image == "images/nav.png" }())
    }

    func checkPictureAddresses() {
        for bad in ["../secret.png", "images/../../secret.png", "/etc/passwd", "~/a.png", "file:///etc/passwd", "http://example.com/a.png", "javascript:alert(1)", "data:image/png;base64,AAAA", "images\\a.png", "images//a.png", "images/a.png?x=1", "https://", String(repeating: "a", count: 400)] {
            check("a picture address is refused: \(bad.prefix(30))", rejected { var m = pictured; try m.update(id: nav, .init(image: bad)) } == "A picture is a file inside the project or an https address.")
        }
        check("a refused picture changes nothing", { var m = pictured; _ = rejected { try m.update(id: nav, .init(title: "Changed", image: "../x.png")) }; return m == pictured }())
        check("a hand-written bad address is dropped when the file is read", { let text = pictured.markdown().replacingOccurrences(of: "- image: images/nav.png", with: "- image: ../secret.png"); if case .success(let again) = M.parse(text) { return again.node(nav)!.image.isEmpty } else { return false } }())
        check("a path with a space is allowed", M.isImageAddress("images/my picture.png"))
    }

    func checkLayouts() {
        layouts = map
        try! layouts.applyLayout(id: nav, layout: "radial")
        try! layouts.moveVisual(id: large, x: 1, y: 1)
        try! layouts.applyLayout(id: large, layout: "down")
        try! layouts.applyLayout(id: "n1", layout: "right")
        check("layout stored on the branch", layouts.node("n1")!.layout == "right")
        check("layout of nested branches replaced", layouts.node(nav)!.layout.isEmpty && layouts.node(large)!.layout.isEmpty)
        check("manual positions below the branch removed", layouts.node(large)!.x == nil && layouts.node(search)!.x == nil)
        check("the branch node keeps its own position", { var m = map; try! m.moveVisual(id: nav, x: 5, y: 6); try! m.applyLayout(id: nav, layout: "up"); return m.node(nav)!.x == 5 }())
        check("layout does not touch siblings", { var m = map; try! m.applyLayout(id: nav, layout: "up"); return m.node(search)!.x == 120 }())
        check("unknown layout refused", rejected { try layouts.applyLayout(id: nav, layout: "zigzag") } != nil)
        check("empty layout clears", { var m = layouts; try! m.applyLayout(id: "n1", layout: ""); return m.node("n1")!.layout.isEmpty }())
        check("seven presets", M.layouts.count == 7 && Set(M.layouts.map(\.id)) == ["balanced", "right", "left", "down", "up", "radial", "outline"])
    }

    func buildRichMap() {
        rich = map
        try! rich.update(id: nav, .init(description: "Intro paragraph.\n\n## A heading in the description\n### Another {#n2}\n#### Evidence\n\n```sh\n## not structure inside a fence\n```\n\nEnd."))
        rich.nodes[rich.index(of: nav)!].evidence = [
            M.Evidence(label: .projectFact, text: "The tree is built here.", source: "src/tree.swift:42"),
            M.Evidence(label: .externalFact, text: "Mind maps have a centre.", source: "https://example.com/mind-maps"),
            M.Evidence(label: .aiInference, text: "Probably useful, maybe", source: ""),
            M.Evidence(label: .openAssumption, text: "Users have large repos.", source: ""),
        ]
        try! rich.applyLayout(id: search, layout: "outline")
        try! rich.update(id: search, .init(title: "Search [and] filters"))
        try! rich.moveVisual(id: large, x: -30, y: 70)
        rich.addWebQueries(["mind map research", "mind map research", "docs navigation"])
        rich.markIncomplete("timed out after 20 min")
        rich.question = "How do we make the docs easier?\nSecond line"
        rich.targets = ["docs/a.md"]
        rich.attachments = ["docs/research/assets/x/y.png"]
        rich.created = "2026-11-04"
        rich.id = "2026-11-04-docs"
    }

    func checkRoundTrip() {
        text = rich.markdown()
        again = parsed(text)
        check("written map is a map", M.isMap(text))
        check("round trip equal", again == rich)
        check("round trip is stable", again?.markdown() == text)
        check("round trip keeps the structural lines of a description", again?.node(nav)?.description == rich.node(nav)!.description)
        check("round trip keeps evidence", again?.node(nav)?.evidence == rich.node(nav)!.evidence)
        check("round trip keeps titles with brackets", again?.node(search)?.title == "Search [and] filters")
        check("round trip keeps status and reason", again?.status == .incomplete && again?.incompleteReason == "timed out after 20 min")
        check("round trip keeps queries once", again?.webQueries == ["mind map research", "docs navigation"])
        check("round trip keeps positions and layouts", again?.node(large)?.x == -30 && again?.node(search)?.layout == "outline")
    }

    func checkWrittenText() {
        check("front matter has the map type", text.hasPrefix("---\ntype: research-map\n"))
        check("outline is a nested list with anchors", text.contains("- [How do we make the docs easier?](#n1)\n  - [Project navigation](#n2)\n    - [Large repositories](#n4)\n  - [Search \\[and\\] filters](#n3)"))
        check("connection written with both anchors", text.contains("- [Project navigation](#n2) ↔ [Search \\[and\\] filters](#n3)"))
        check("evidence written with its labels and sources", text.contains("- [Project fact] The tree is built here. — `src/tree.swift:42`") && text.contains("— <https://example.com/mind-maps>"))
        check("a dash in evidence without a source is normalised", { var m = rich; m.nodes[1].evidence = [M.Evidence(label: .aiInference, text: "a — b", source: "")]; return parsed(m.markdown())?.nodes[1].evidence.first?.text == "a – b" }())
        check("a dash inside the text of a sourced finding survives", { var m = rich; m.nodes[1].evidence = [M.Evidence(label: .projectFact, text: "a — b — c", source: "src/tree.swift:1")]; return parsed(m.markdown())?.nodes[1].evidence == m.nodes[1].evidence }())
        check("empty connection section omitted", !M(front: FrontMatter(), nodes: [M.Node(id: "n1", parent: "", title: "A")]).markdown().contains("## Connections"))
    }
}
