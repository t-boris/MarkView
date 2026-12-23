import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapDocumentSuite {
    func checkIcons() {
        badges = M.new(id: "b", question: "Q", created: "d", targets: [], attachments: [])
        stepA = try! badges.addChild(parent: "n1", title: "Plan")
        stepB = try! badges.addChild(parent: "n1", title: "Build")
        stepC = try! badges.addChild(parent: "n1", title: "Ship")
        deep = try! badges.addChild(parent: stepB, title: "Compile")
        check("a new node has no icon and no number", badges.node(stepA)!.icon.isEmpty && badges.node(stepA)!.number == nil)
        try! badges.update(id: stepA, .init(icon: "bug", number: .some(1)))
        check("a built-in icon and a number are set", badges.node(stepA)!.icon == "bug" && badges.node(stepA)!.number == 1)
        try! badges.update(id: stepB, .init(icon: "🔥"))
        check("one emoji is an icon", badges.node(stepB)!.icon == "🔥")
        for emoji in ["❤️", "👩‍💻", "🇩🇪", "1️⃣"] { check("\(emoji) is accepted as one emoji", M.isIcon(emoji)) }
        for bad in ["", "a", "1", "ab", "🔥🔥", "nonsense", "<b>", "🔥 x", "bug icon"] { check("'\(bad)' is not an icon", !M.isIcon(bad)) }
        check("an unknown icon is refused with a message", rejected { try badges.update(id: stepC, .init(icon: "nonsense")) } != nil && badges.node(stepC)!.icon.isEmpty)
        check("an icon is trimmed", { var m = badges; try! m.update(id: stepC, .init(icon: "  star \n")); return m.node(stepC)!.icon == "star" }())
        try! badges.update(id: stepA, .init(icon: ""))
        check("an empty icon clears it", badges.node(stepA)!.icon.isEmpty && badges.node(stepA)!.number == 1)
    }

    func checkBadgeNumbers() {
        check("a number outside 1…999 is refused", rejected { try badges.update(id: stepA, .init(number: .some(0))) } != nil && rejected { try badges.update(id: stepA, .init(number: .some(1000))) } != nil && rejected { try badges.update(id: stepA, .init(number: .some(-3))) } != nil && badges.node(stepA)!.number == 1)
        try! badges.update(id: stepA, .init(number: .some(nil)))
        check("a nil number clears it", badges.node(stepA)!.number == nil)
        try! badges.update(id: stepA, .init(title: "Plan it"))
        check("leaving icon and number out changes neither", badges.node(stepB)!.icon == "🔥" && { var m = badges; try! m.update(id: stepB, .init(number: .some(7))); try! m.update(id: stepB, .init(title: "Build it")); return m.node(stepB)!.number == 7 }())
    }

    func checkNumberChildren() {
        let changed = try! badges.numberChildren(of: "n1")
        check("Number children numbers the children 1, 2, 3 in map order and nothing deeper", changed == 3 && [stepA, stepB, stepC].map { badges.node($0)!.number } == [1, 2, 3] && badges.node(deep)!.number == nil && badges.node("n1")!.number == nil)
        check("numbering again changes nothing", try! badges.numberChildren(of: "n1") == 0)
        try! badges.update(id: stepC, .init(number: .some(9)))
        check("a hand-set number is renumbered by the action", try! badges.numberChildren(of: "n1") == 1 && badges.node(stepC)!.number == 3)
        check("Remove numbers clears only the children", try! badges.numberChildren(of: "n1", clear: true) == 3 && [stepA, stepB, stepC].allSatisfy { badges.node($0)!.number == nil })
        check("numbering a node that is gone is refused", rejected { _ = try badges.numberChildren(of: "zz") } != nil)
    }

    func checkBadgePersistence() {
        try! badges.update(id: stepA, .init(icon: "rocket", number: .some(1)))
        try! badges.update(id: stepB, .init(icon: "🔥", number: .some(2)))
        stored = badges.markdown()
        check("the file stores the icon and the number as properties", stored.contains("- icon: rocket") && stored.contains("- number: 1") && stored.contains("- icon: 🔥") && stored.contains("- number: 2"))
        let badgeBack = parsed(stored)
        check("icons and numbers survive a rewrite", badgeBack?.node(stepA)?.icon == "rocket" && badgeBack?.node(stepA)?.number == 1 && badgeBack?.node(stepB)?.icon == "🔥" && badgeBack?.node(stepB)?.number == 2 && badgeBack == badges)
        check("a node without them writes neither line", !stored.components(separatedBy: "\n").contains { $0.hasPrefix("- icon: ") && $0.contains("star") })
    }

    func checkBadgeSanitizing() {
        let hostile = stored.replacingOccurrences(of: "- icon: rocket", with: "- icon: <script>").replacingOccurrences(of: "- number: 2", with: "- number: 99999")
        let sanitised = parsed(hostile)
        check("a bad icon or number in a hand-edited file is dropped on read, the rest is kept", sanitised?.node(stepA)?.icon == "" && sanitised?.node(stepB)?.number == nil && sanitised?.node(stepA)?.number == 1 && sanitised?.node(stepB)?.icon == "🔥")
        check("a map written before icons existed reads as it did", { var m = badges; for i in m.nodes.indices { m.nodes[i].icon = ""; m.nodes[i].number = nil }; let text = m.markdown(); return !text.contains("- icon:") && !text.contains("- number:") && parsed(text) == m }())
    }

    func checkBadgeSnapshot() {
        let badgeSnap = badges.snapshot()
        let snapNodes = badgeSnap["nodes"] as? [[String: Any]] ?? []
        check("the snapshot carries icon and number (null when there is none)", snapNodes.first { ($0["id"] as? String) == stepA }?["number"] as? Int == 1 && snapNodes.first { ($0["id"] as? String) == stepA }?["icon"] as? String == "rocket" && snapNodes.first { ($0["id"] as? String) == "n1" }?["number"] is NSNull)
        check("the snapshot lists the built-in icon ids", (badgeSnap["icons"] as? [String]) == M.iconIDs && Set(M.iconIDs).count == M.iconIDs.count && M.iconIDs.count == 41)
        check("a draft with a number sets it; an invalid one is dropped", { var m = badges; let a = try! m.addNode(parent: "n1", draft: M.Draft(title: "A", number: 4)); let b = try! m.addNode(parent: "n1", draft: M.Draft(title: "B", number: 0)); return m.node(a)!.number == 4 && m.node(b)!.number == nil }())
        check("deleting a node takes its icon and number with it", { var m = badges; _ = try! m.delete(id: stepA); return m.node(stepA) == nil && m.nodes.count == badges.nodes.count - 1 }())
    }

    func checkNewBox() {
        boxes = M.new(id: "s", question: "Q", created: "d", targets: [], attachments: [])
        boxA = try! boxes.addChild(parent: "n1", title: "Decide")
        boxB = try! boxes.addChild(parent: "n1", title: "Build")
        check("a new node has the default shape and an automatic size", boxes.node(boxA)!.shape.isEmpty && boxes.node(boxA)!.width == nil && boxes.node(boxA)!.height == nil)
        check("the shape list starts with the default and has five shapes with distinct ids", M.shapes.first?.id == M.defaultShape && M.shapes.count == 5 && Set(M.shapes.map { $0.id }).count == 5)
        try! boxes.update(id: boxA, .init(shape: "diamond", width: .some(240), height: .some(120)))
        check("a shape, a width and a height are set", boxes.node(boxA)!.shape == "diamond" && boxes.node(boxA)!.width == 240 && boxes.node(boxA)!.height == 120)
    }

    func checkShapeValues() {
        for id in M.shapes.map({ $0.id }) where id != M.defaultShape {
            check("\(id) is stored as it is", { var m = boxes; try! m.update(id: boxB, .init(shape: id)); return m.node(boxB)!.shape == id }())
        }
        check("the default shape is stored as empty", { var m = boxes; try! m.update(id: boxA, .init(shape: "rounded")); return m.node(boxA)!.shape.isEmpty }())
        check("an empty shape restores the default", { var m = boxes; try! m.update(id: boxA, .init(shape: "")); return m.node(boxA)!.shape.isEmpty }())
        check("a shape is trimmed and case-insensitive", { var m = boxes; try! m.update(id: boxB, .init(shape: "  Ellipse \n")); return m.node(boxB)!.shape == "ellipse" }())
        check("an unknown shape is refused with a message", rejected { try boxes.update(id: boxA, .init(shape: "star")) } != nil && boxes.node(boxA)!.shape == "diamond")
    }

    func checkSizeChanges() {
        check("a width outside \(M.widthRange) is refused", rejected { try boxes.update(id: boxA, .init(width: .some(59))) } != nil && rejected { try boxes.update(id: boxA, .init(width: .some(801))) } != nil && rejected { try boxes.update(id: boxA, .init(width: .some(0))) } != nil && boxes.node(boxA)!.width == 240)
        check("a height outside \(M.heightRange) is refused", rejected { try boxes.update(id: boxA, .init(height: .some(27))) } != nil && rejected { try boxes.update(id: boxA, .init(height: .some(601))) } != nil && boxes.node(boxA)!.height == 120)
        check("the limits themselves are accepted", { var m = boxes; try! m.update(id: boxB, .init(width: .some(60), height: .some(28))); try! m.update(id: boxB, .init(width: .some(800), height: .some(600))); return m.node(boxB)!.width == 800 && m.node(boxB)!.height == 600 }())
        check("a refused value changes none of shape, width and height", { var m = boxes; _ = rejected { try m.update(id: boxA, .init(shape: "ellipse", width: .some(300), height: .some(5))) }; return m.node(boxA) == boxes.node(boxA) }())
        try! boxes.update(id: boxA, .init(width: .some(nil)))
        check("a nil width clears only the width", boxes.node(boxA)!.width == nil && boxes.node(boxA)!.height == 120 && boxes.node(boxA)!.shape == "diamond")
        try! boxes.update(id: boxA, .init(title: "Decide now"))
        check("leaving shape and size out changes neither", boxes.node(boxA)!.shape == "diamond" && boxes.node(boxA)!.height == 120)
        try! boxes.update(id: boxA, .init(width: .some(240)))
        try! boxes.update(id: boxB, .init(shape: "pill", height: .some(90)))
    }

    func checkBoxRewrite() {
        boxText = boxes.markdown()
        check("the file stores the shape, the width and the height as properties", boxText.contains("- shape: diamond") && boxText.contains("- width: 240") && boxText.contains("- height: 120") && boxText.contains("- shape: pill") && boxText.contains("- height: 90"))
        let boxBack = parsed(boxText)
        check("shape and size survive a rewrite", boxBack?.node(boxA)?.shape == "diamond" && boxBack?.node(boxA)?.width == 240 && boxBack?.node(boxA)?.height == 120 && boxBack?.node(boxB)?.shape == "pill" && boxBack?.node(boxB)?.width == nil && boxBack == boxes)
    }

    func checkBoxDefaultLook() {
        check("a node with the default look writes none of the lines", !boxText.components(separatedBy: "\n").contains("- shape: rounded") && { var m = boxes; for i in m.nodes.indices { m.nodes[i].shape = ""; m.nodes[i].width = nil; m.nodes[i].height = nil }; let t = m.markdown(); return !t.contains("- shape:") && !t.contains("- width:") && !t.contains("- height:") && parsed(t) == m }())
    }

    func checkBoxSanitizing() {
        let boxHostile = boxText.replacingOccurrences(of: "- shape: diamond", with: "- shape: <script>").replacingOccurrences(of: "- width: 240", with: "- width: 99999").replacingOccurrences(of: "- height: 90", with: "- height: ten")
        let boxClean = parsed(boxHostile)
        check("a bad shape, width or height in a hand-edited file is dropped on read, the rest is kept", boxClean?.node(boxA)?.shape == "" && boxClean?.node(boxA)?.width == nil && boxClean?.node(boxA)?.height == 120 && boxClean?.node(boxB)?.height == nil && boxClean?.node(boxB)?.shape == "pill")
        check("the default shape written by hand reads as the default", parsed(boxText.replacingOccurrences(of: "- shape: pill", with: "- shape: rounded"))?.node(boxB)?.shape == "")
    }

    func checkBoxSnapshot() {
        let boxSnap = boxes.snapshot()
        let boxNodes = boxSnap["nodes"] as? [[String: Any]] ?? []
        let boxNodeA = boxNodes.first { ($0["id"] as? String) == boxA }
        check("the snapshot carries shape, width and height (null when automatic)", boxNodeA?["shape"] as? String == "diamond" && boxNodeA?["width"] as? Int == 240 && boxNodeA?["height"] as? Int == 120 && boxNodes.first { ($0["id"] as? String) == "n1" }?["width"] is NSNull && boxNodes.first { ($0["id"] as? String) == boxB }?["width"] is NSNull)
        check("the snapshot lists the shapes and the size limits", (boxSnap["shapes"] as? [[String: String]])?.map { $0["id"] ?? "" } == M.shapes.map { $0.id } && ((boxSnap["sizeLimits"] as? [String: Any])?["width"] as? [Int]) == [60, 800] && ((boxSnap["sizeLimits"] as? [String: Any])?["height"] as? [Int]) == [28, 600])
    }

    func checkNewBoxLookAndUpdates() {
        check("a node the AI adds has the default look", { var m = boxes; let a = try! m.addNode(parent: "n1", draft: M.Draft(title: "AI")); return m.node(a)!.shape.isEmpty && m.node(a)!.width == nil && m.node(a)!.height == nil }())
        check("an update that names no shape or size leaves a node's look alone", { var m = boxes; try! m.update(id: boxA, .init(title: "Renamed", tags: ["x"], description: "d")); return m.node(boxA)!.shape == "diamond" && m.node(boxA)!.width == 240 && m.node(boxA)!.height == 120 }())
        check("deleting a node takes its shape and size with it", { var m = boxes; _ = try! m.delete(id: boxA); return m.node(boxA) == nil }())
    }

    func checkVisualKinds() {
        vis = M.new(id: "v", question: "Q", created: "d", targets: [], attachments: [])
        visA = try! vis.addChild(parent: "n1", title: "Login flow")
        visB = try! vis.addChild(parent: "n1", title: "Screenshot")
        flowText = "```mermaid\nsequenceDiagram\n  participant U as User\n  participant S as Server\n  U->>S: sign in\n  S-->>U: token\n```\n\nThe flow in short."
        check("a new node is a text node", vis.node(visA)!.visual.isEmpty)
        try! vis.update(id: visA, .init(description: flowText, visual: "diagram"))
        try! vis.update(id: visB, .init(description: "![Login screen](images/login.png)", visual: " Image "))
        check("a diagram and an image node are set (trimmed, case-insensitive)", vis.node(visA)!.visual == "diagram" && vis.node(visB)!.visual == "image")
        check("an unknown visual is refused with a message and changes nothing", rejected { try vis.update(id: visA, .init(visual: "video")) } != nil && vis.node(visA)!.visual == "diagram")
        check("an empty visual turns the node back into a text node and keeps its description", { var m = vis; try! m.update(id: visA, .init(visual: "")); return m.node(visA)!.visual.isEmpty && m.node(visA)!.description == vis.node(visA)!.description }())
        check("leaving visual out changes nothing", { var m = vis; try! m.update(id: visA, .init(title: "Renamed")); return m.node(visA)!.visual == "diagram" }())
    }

    func checkVisualPersistence() {
        let visText = vis.markdown()
        check("the file stores the property", visText.contains("- visual: diagram") && visText.contains("- visual: image"))
        let visBack = parsed(visText)
        check("the visual and the Mermaid fence survive a rewrite", visBack?.node(visA)?.visual == "diagram" && visBack?.node(visA)?.description == vis.node(visA)!.description && visBack == vis)
        check("a text node writes no visual line", { var m = vis; for i in m.nodes.indices { m.nodes[i].visual = "" }; return !m.markdown().contains("- visual:") }())
        check("a bad visual in a hand-edited file is dropped on read, the rest is kept", parsed(visText.replacingOccurrences(of: "- visual: diagram", with: "- visual: <b>"))?.node(visA)?.visual == "" && parsed(visText.replacingOccurrences(of: "- visual: diagram", with: "- visual: <b>"))?.node(visB)?.visual == "image")
    }

    func checkVisualSources() {
        check("the diagram source is the first mermaid fence", M.diagramSource(in: flowText) == "sequenceDiagram\n  participant U as User\n  participant S as Server\n  U->>S: sign in\n  S-->>U: token")
        check("text without a mermaid fence has no diagram source, and neither has an unclosed or an empty one", M.diagramSource(in: "just text") == nil && M.diagramSource(in: "```mermaid\nflowchart LR") == nil && M.diagramSource(in: "```mermaid\n```") == nil && M.diagramSource(in: "```swift\nlet a = 1\n```") == nil)
        check("the image source is the first Markdown image: alt and address, a title is cut off", M.imageSource(in: "intro ![Login screen](images/login.png \"a title\") and ![second](b.png)")?.alt == "Login screen" && M.imageSource(in: "intro ![Login screen](images/login.png \"a title\")")?.src == "images/login.png")
        check("text without an image has no image source", M.imageSource(in: "no picture [link](x.png)") == nil && M.imageSource(in: "![](  )") == nil)
    }

    func checkVisualSnapshot() {
        let visNodes = vis.snapshot()["nodes"] as? [[String: Any]] ?? []
        check("the snapshot carries the visual", visNodes.first { ($0["id"] as? String) == visA }?["visual"] as? String == "diagram" && visNodes.first { ($0["id"] as? String) == "n1" }?["visual"] as? String == "")
        check("the AI describing a text node's description keeps a visual node's kind", { var m = vis; try! m.update(id: visA, .init(description: "A new description.")); return m.node(visA)!.visual == "diagram" }())
        check("a node the AI adds is a text node", { var m = vis; let a = try! m.addNode(parent: "n1", draft: M.Draft(title: "AI")); return m.node(a)!.visual.isEmpty }())
    }
}
