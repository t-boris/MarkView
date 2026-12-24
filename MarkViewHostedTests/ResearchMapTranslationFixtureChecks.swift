import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapTranslationSuite {
    func parsed(_ text: String) -> M? {
        if case .success(let map) = M.parse(text) { return map }
        return nil
    }

    func fakeMermaidLine(_ line: String) -> String {
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("%%") { return line }
        var text = line
        for (pattern, template) in [("\"([^\"]*)\"", "\"$1 EN\""), ("\\|([^|]*)\\|", "|$1 EN|"), ("( as )(.+)$", "$1$2 EN"), ("(: )(.+)$", "$1$2 EN")] {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return text
    }

    func fakeText(_ text: String) -> String {
        var inFence: String?
        var out: [String] = []
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence = inFence == nil ? trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased() : nil
                out.append(line)
            } else if let language = inFence {
                out.append(language == "mermaid" ? fakeMermaidLine(line) : line)
            } else {
                out.append(trimmed.isEmpty ? line : line + " (EN)")
            }
        }
        return out.joined(separator: "\n")
    }

    func fakeAnswer(_ map: M, ids: [String]) -> T.Answer {
        T.Answer(title: map.title + " (EN)", question: map.question + " (EN)", nodes: ids.compactMap { map.node($0) }.map { node in
            T.Answer.Node(id: node.id, title: node.title + " (EN)", tags: node.tags.map { $0 + " en" }, description: fakeText(node.description),
                          evidence: node.evidence.map { $0.text + " (EN)" })
        })
    }

    func translateAll(_ map: M, size: Int = 20) -> (map: M, applied: [T.Applied]) {
        var result = map
        var all: [T.Applied] = []
        for ids in T.batches(of: map, size: size) { all.append(T.apply(answer: fakeAnswer(result, ids: ids), to: &result, ids: ids)) }
        return (result, all)
    }

    /// Everything of a map that is not text to translate, as comparable lines.
    func structure(_ map: M) -> [String] {
        nodeStructure(map) + fileStructure(map)
    }

    private func nodeStructure(_ map: M) -> [String] {
        var lines: [String] = ["id=\(map.id)", "created=\(map.created)", "status=\(map.status.rawValue)", "targets=\(map.targets)", "attachments=\(map.attachments)",
                               "queries=\(map.webQueries)", "extra=\(map.extraSections)", "links=\(map.links.map { "\($0.from)>\($0.to)" })"]
        for n in map.nodes {
            lines.append("\(n.id)|\(n.parent)|\(n.color)|\(n.icon)|\(n.number.map(String.init) ?? "")|\(n.shape)|\(n.width.map(String.init) ?? "")|\(n.height.map(String.init) ?? "")|\(n.visual)|\(n.layout)|\(n.x.map(String.init) ?? "")|\(n.y.map(String.init) ?? "")")
            for e in n.evidence { lines.append("  ev \(e.label.rawValue)|\(e.source)") }
        }
        return lines
    }

    /// The file's own non-text lines: the property lines and the node headings' ids.
    private func fileStructure(_ map: M) -> [String] {
        var lines: [String] = []
        let prefixes = ["- color:", "- icon:", "- number:", "- shape:", "- width:", "- height:", "- visual:", "- layout:", "- position:"]
        for line in map.markdown().components(separatedBy: "\n") {
            if prefixes.contains(where: { line.hasPrefix($0) }) { lines.append(line) }
            if line.hasPrefix("### "), let open = line.range(of: "{#", options: .backwards) { lines.append(String(line[open.lowerBound...])) }
            if line.hasPrefix("## ") || line.hasPrefix("type:") || line.hasPrefix("id:") || line.hasPrefix("created:") || line.hasPrefix("status:") { lines.append(line) }
        }
        return lines
    }

    func broken(_ id: String, _ change: (inout T.Answer.Node) -> Void) -> Broken {
        var a = handAnswer
        change(&a.nodes[a.nodes.firstIndex { $0.id == id }!])
        var m = hand
        let r = T.apply(answer: a, to: &m, ids: allIDs)
        return (T.check(answer: a, map: hand, ids: allIDs), m, r)
    }

    func buildHandMap() {
        hand = M.new(id: "2026-11-05-auth", question: "How should login work?\nAnd what about sessions?", created: "2026-11-05", targets: ["docs/auth.md"], attachments: [])
        try! hand.update(id: "n1", .init(description: "Overview of the login design. See [the spec](https://example.com/spec) and `Session.start()`."))
        nFlow = try! hand.addNode(parent: "n1", draft: M.Draft(title: "Architecture", description: fenced(flowSource) + "\n\nThe gateway checks tokens.", tags: ["design", "Security"],
            evidence: [M.Evidence(label: .projectFact, text: "The gateway verifies the token before routing", source: "Sources/Gateway.swift:42"),
                       M.Evidence(label: .externalFact, text: "OAuth 2.0 defines the token exchange", source: "https://www.rfc-editor.org/rfc/rfc6749")]))
        nSeq = try! hand.addNode(parent: "n1", draft: M.Draft(title: "Login flow", description: fenced(sequenceSource) + "\n\nTwo steps.\n\nSecond diagram:\n\n" + fenced(flowSource)))
        nImg = try! hand.addNode(parent: "n1", draft: M.Draft(title: "Screenshot", description: "The login screen.\n\n![Login screen](images/login.png)\n\n```swift\nlet token = try await login()\n```\n\nCall `login()` first.", tags: ["ui"]))
        nEmpty = try! hand.addNode(parent: "n1", draft: M.Draft(title: "Empty node"))
        try! hand.update(id: nFlow, .init(color: "#ff8800", icon: "shield", number: .some(2), shape: "diamond", width: .some(200), height: .some(80), visual: "diagram"))
        try! hand.update(id: nImg, .init(visual: "image"))
        hand.nodes[hand.index(of: nSeq)!].x = 120
        hand.nodes[hand.index(of: nSeq)!].y = -40
        hand.nodes[hand.index(of: nSeq)!].layout = "right"
        hand.links.append(M.Link(from: nFlow, to: nSeq))
        allIDs = hand.nodes.map(\.id)
    }

    func checkBatches() {
        var big = M.new(id: "b", question: "Q", created: "d", targets: [], attachments: [])
        for i in 1...24 { _ = try! big.addChild(parent: "n1", title: "Node \(i)") }
        let bigBatches = T.batches(of: big, size: 10)
        check("25 nodes in batches of 10 make 10, 10 and 5", bigBatches.map(\.count) == [10, 10, 5])
        check("batches keep the map order and the first holds the root", bigBatches.flatMap { $0 } == big.nodes.map(\.id) && bigBatches[0][0] == "n1")
        check("a batch size of zero is one node per batch, the default is 20", T.batches(of: big, size: 0).count == 25 && T.batches(of: big).map(\.count) == [20, 5])
    }

    func checkRequest() {
        let request = T.prompt(map: hand, ids: Array(allIDs.prefix(3)), language: "German")
        check("the prompt names the language in the rules and in the input", request.system.contains("German") && request.user.contains("German"))
        check("the prompt holds every id of the batch and none of the others", allIDs.prefix(3).allSatisfy { request.user.contains("\"id\":\"\($0)\"") } && !request.user.contains("\"id\":\"\(nImg)\""))
        check("the first batch carries the title and the question of the map", request.user.contains("\"question\":") && request.user.contains("How should login work?") && request.user.contains("\"title\":\"How should login work?\""))
        let later = T.prompt(map: hand, ids: [nImg, nEmpty], language: "German")
        check("a later batch has no question and says so", !later.user.contains("How should login work?") && later.user.contains("not part of this input"))
        check("evidence label and source are shown as context", request.user.contains("Project fact") && request.user.contains("Sources/Gateway.swift:42"))
        check("the rules keep addresses, code and Mermaid structure and forbid summaries", request.system.contains("mermaid") && request.system.contains("web addresses") && request.system.contains("do not summarise"))
    }

    func checkRequestSchema() {
        check("the schema asks for title, question and nodes with id, title, tags, description and evidence", {
            let required = (T.schema["required"] as? [String]) ?? []
            let node = (((T.schema["properties"] as? [String: Any])?["nodes"] as? [String: Any])?["items"] as? [String: Any])?["required"] as? [String] ?? []
            return Set(required) == ["title", "question", "nodes"] && Set(node) == ["id", "title", "tags", "description", "evidence"] && JSONSerialization.isValidJSONObject(T.schema)
        }())
    }

    func checkAnswerShapes() {
        let json = #"{"title":"T","question":"Q?","nodes":[{"id":"n1","title":"A","tags":["x"],"description":"d","evidence":["e1","e2"]},{"id":"n2","title":"B","tags":[],"description":"","evidence":[]}]}"#
        if case .success(let a) = T.parse(answer: json) {
            check("a bare JSON answer is read", a.title == "T" && a.question == "Q?" && a.nodes.map(\.id) == ["n1", "n2"] && a.nodes[0].evidence == ["e1", "e2"] && a.nodes[0].tags == ["x"])
        } else { check("a bare JSON answer is read", false) }
        check("a fenced JSON answer is read", { if case .success(let a) = T.parse(answer: "```json\n\(json)\n```") { return a.nodes.count == 2 }; return false }())
        check("JSON between words is read", { if case .success(let a) = T.parse(answer: "Here is the translation:\n\(json)\nHope it helps!") { return a.nodes.count == 2 }; return false }())
        check("a bare list of nodes is read", { if case .success(let a) = T.parse(answer: #"[{"id":"n1","title":"A"}]"#) { return a.nodes.count == 1 && a.title == nil }; return false }())
    }

    func checkAnswerFieldShapes() {
        check("evidence given as objects with text is read", { if case .success(let a) = T.parse(answer: #"{"nodes":[{"id":"n1","title":"A","evidence":[{"text":"one"},"two"]}]}"#) { return a.nodes[0].evidence == ["one", "two"] }; return false }())
        check("an empty title or question reads as nothing", { if case .success(let a) = T.parse(answer: #"{"title":"","question":" ","nodes":[{"id":"n1","title":"A"}]}"#) { return a.title == nil && a.question == nil }; return false }())
    }

    func checkAnswerFailures() {
        check("garbage is a failure with a message", { if case .failure(let f) = T.parse(answer: "I could not do that.") { return !f.message.isEmpty }; return false }())
        check("JSON without nodes is a failure", { if case .failure = T.parse(answer: #"{"title":"x"}"#) { return true }; return false }())
        check("nodes without ids are a failure", { if case .failure = T.parse(answer: #"{"nodes":[{"title":"x"}]}"#) { return true }; return false }())
    }
}

extension ResearchMapTranslationSuite {
    func prepareHandTranslation() {
        handBefore = structure(hand)
        handDescriptions = hand.nodes.map(\.description)
        handTranslated = hand
        handAnswer = fakeAnswer(hand, ids: allIDs)
        let handProblems = T.check(answer: handAnswer, map: hand, ids: allIDs)
        check("a perfect translation has no problem that needs a repair", T.repairable(handProblems).isEmpty)
        check("its only reports are warnings", handProblems.allSatisfy { $0.severity == .warning })
    }

    func checkPerfectAnswerApplies() {
        handApplied = T.apply(answer: handAnswer, to: &handTranslated, ids: allIDs)
        check("every node is translated and none is kept", handApplied.translatedCount == allIDs.count && handApplied.keptOriginal.isEmpty && handApplied.diagramKept.isEmpty && handApplied.ignored.isEmpty)
        check("titles, tags and descriptions are in the new language", handTranslated.node(nFlow)!.title == "Architecture (EN)" && handTranslated.node(nFlow)!.tags == ["design en", "Security en"]
              && handTranslated.node(nImg)!.description.contains("The login screen. (EN)") && handTranslated.node("n1")!.description.contains("(EN)"))
    }

    func checkPerfectTranslationContent() {
        check("evidence texts are translated, labels and sources are not", handTranslated.node(nFlow)!.evidence.map(\.text) == ["The gateway verifies the token before routing (EN)", "OAuth 2.0 defines the token exchange (EN)"]
              && handTranslated.node(nFlow)!.evidence.map(\.source) == ["Sources/Gateway.swift:42", "https://www.rfc-editor.org/rfc/rfc6749"]
              && handTranslated.node(nFlow)!.evidence.map(\.label) == [.projectFact, .externalFact])
        check("the title of the map and its question are translated", handTranslated.title == hand.title + " (EN)" && handTranslated.question.hasSuffix("(EN)") && handApplied.titleTranslated && handApplied.questionTranslated)
        check("the structure is the same afterwards: ids, parents, order, links, numbers, colours, icons, shapes, sizes, positions, layout, visual, evidence labels and sources", structure(handTranslated) == handBefore)
        check("the translated map is still a map: it writes and reads back equal", parsed(handTranslated.markdown()) == handTranslated)
        check("a Mermaid block with translated labels is taken as translated", handTranslated.node(nFlow)!.description.contains("\"API gateway EN\"") && handTranslated.node(nSeq)!.description.contains("as Client EN"))
        check("the original map is untouched", hand.nodes.map(\.description) == handDescriptions && structure(hand) == handBefore)
    }

    func checkAnswerDoesNotInvent() {
        check("a node without a description gets none from the answer", { var m = hand; var a = handAnswer; a.nodes[a.nodes.firstIndex { $0.id == nEmpty }!].description = "Invented text"; T.apply(answer: a, to: &m, ids: allIDs); return m.node(nEmpty)!.description.isEmpty }())
        check("tags are not invented for a node without them", { var m = hand; var a = handAnswer; a.nodes[a.nodes.firstIndex { $0.id == nEmpty }!].tags = ["invented"]; T.apply(answer: a, to: &m, ids: allIDs); return m.node(nEmpty)!.tags.isEmpty }())
        check("the answer's order does not matter", { var m = hand; var a = handAnswer; a.nodes.reverse(); let r = T.apply(answer: a, to: &m, ids: allIDs); return r.translatedCount == allIDs.count && m.node(nFlow)!.title == "Architecture (EN)" }())
    }
}
