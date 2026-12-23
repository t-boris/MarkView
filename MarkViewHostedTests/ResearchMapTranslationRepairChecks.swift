import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapTranslationSuite {
    func checkRealMap() {
        // A copy of a large real map, given by the environment (RESEARCH_MAP_REAL) or found in the project; the checks are skipped without one.
        let realPath = ProcessInfo.processInfo.environment["RESEARCH_MAP_REAL"] ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/research/2026-11-05-issues-management.md").path
        if let text = try? String(contentsOfFile: realPath, encoding: .utf8), let real = parsed(text) {
            let (done, applied) = translateAll(real)
            check("the real map is translated batch by batch: every node counted once (\(real.nodes.count) nodes)", applied.map(\.translatedCount).reduce(0, +) == real.nodes.count && applied.allSatisfy { $0.keptOriginal.isEmpty })
            check("the real map keeps its whole structure", structure(done) == structure(real))
            check("the real map still writes and reads back equal", parsed(done.markdown()) == done)
            check("every node of the real map changed its title and its description", real.nodes.allSatisfy { n in done.node(n.id)!.title == n.title + " (EN)" && (n.description.isEmpty || done.node(n.id)!.description != n.description) })
        } else {
            print("skip the real map (\(realPath) not found)")
        }
    }

    func checkMissingNode() {
        var a = handAnswer
        a.nodes.removeAll { $0.id == nFlow }
        let problems = T.check(answer: a, map: hand, ids: allIDs)
        check("a node the answer leaves out is an error with the code missing", problems.contains { $0.node == nFlow && $0.code == "missing" && $0.severity == .error })
        var m = hand
        let r = T.apply(answer: a, to: &m, ids: allIDs)
        check("it keeps its original text and is counted", r.keptOriginal == [nFlow] && m.node(nFlow) == hand.node(nFlow) && r.translatedCount == allIDs.count - 1)
        check("the other nodes are translated", m.node(nImg)!.title == "Screenshot (EN)" && structure(m) == handBefore)
        check("repair asks for exactly that node", T.repairIds(problems) == [nFlow])
    }

    func checkUnknownNodes() {
        var a = handAnswer
        a.nodes.append(T.Answer.Node(id: "zz", title: "Ghost", tags: [], description: "", evidence: []))
        a.nodes.append(a.nodes[0])
        let problems = T.check(answer: a, map: hand, ids: allIDs)
        check("an unknown id and a double answer are warnings", problems.contains { $0.code == "unknown" && $0.node == "zz" && $0.severity == .warning } && problems.contains { $0.code == "duplicate" && $0.severity == .warning })
        var m = hand
        let r = T.apply(answer: a, to: &m, ids: allIDs)
        check("the unknown id is ignored and reported, nothing is added to the map", r.ignored == ["zz"] && m.nodes.count == hand.nodes.count && m.node("zz") == nil && r.translatedCount == allIDs.count)
        check("a node of another batch is not applied", { var m2 = hand; let r2 = T.apply(answer: handAnswer, to: &m2, ids: [nImg]); return r2.translatedCount == 1 && m2.node(nFlow) == hand.node(nFlow) && r2.ignored.count == allIDs.count - 1 }())
    }

    func checkChangedAddresses() {
        url = broken("n1") { $0.description = $0.description.replacingOccurrences(of: "https://example.com/spec", with: "https://example.com/spec-ru") }
        check("a changed link target is an error and the node keeps its text", url.problems.contains { $0.node == "n1" && $0.code == "address" && $0.severity == .error } && url.map.node("n1")!.description == hand.node("n1")!.description && url.applied.keptOriginal == ["n1"])
        let image = broken(nImg) { $0.description = $0.description.replacingOccurrences(of: "images/login.png", with: "images/вход.png") }
        check("a changed image address is an error", image.problems.contains { $0.node == nImg && $0.code == "address" } && image.map.node(nImg) == hand.node(nImg))
        let lost = broken("n1") { $0.description = "Обзор. Спецификация и Session.start()." }
        check("a lost link is an error", lost.problems.contains { $0.node == "n1" && $0.code == "address" })
        let bare = broken(nFlow) { $0.evidence[1] = "OAuth 2.0 defines the exchange, see https://example.com/other" }
        check("a bare web address that changed is an error", bare.problems.contains { $0.node == nFlow && $0.code == "address" })
        let moved = broken("n1") { $0.description = "Overview. Spec: (https://example.com/spec) and `Session.start()`." }
        check("a link target written as a plain address instead is fine", !moved.problems.contains { $0.code == "address" })
    }

    func checkChangedCodeAndEvidence() {
        let code = broken("n1") { $0.description = $0.description.replacingOccurrences(of: "`Session.start()`", with: "`Session.begin()`") }
        check("changed inline code is an error", code.problems.contains { $0.node == "n1" && $0.code == "code" && $0.severity == .error } && code.map.node("n1")!.description == hand.node("n1")!.description)
        let block = broken(nImg) { $0.description = $0.description.replacingOccurrences(of: "try await login()", with: "try await anmelden()") }
        check("a changed fenced code block is an error", block.problems.contains { $0.node == nImg && $0.code == "code" } && block.map.node(nImg) == hand.node(nImg))
        let evidenceCount = broken(nFlow) { $0.evidence.removeLast() }
        check("a missing evidence text is an error and no evidence text of the node changes", evidenceCount.problems.contains { $0.node == nFlow && $0.code == "evidence" && $0.severity == .error } && evidenceCount.map.node(nFlow) == hand.node(nFlow))
        let emptyEvidence = broken(nFlow) { $0.evidence[0] = "  " }
        check("an empty evidence text is an error", emptyEvidence.problems.contains { $0.node == nFlow && $0.code == "evidence" })
    }

    func checkLostFieldsAndRepairTargets() {
        let emptyTitle = broken(nImg) { $0.title = "   " }
        check("an empty title is an error", emptyTitle.problems.contains { $0.node == nImg && $0.code == "title" && $0.severity == .error })
        let longTitle = broken(nImg) { $0.title = String(repeating: "word ", count: 30) }
        check("a title over the limit is an error", longTitle.problems.contains { $0.node == nImg && $0.code == "title" })
        let emptyDescription = broken(nImg) { $0.description = "" }
        check("an empty description for a described node is an error", emptyDescription.problems.contains { $0.node == nImg && $0.code == "description" })
        let noTags = broken(nImg) { $0.tags = [] }
        check("lost tags are an error", noTags.problems.contains { $0.node == nImg && $0.code == "tags" })
        check("an error on one node leaves the others translated", url.applied.translatedCount == allIDs.count - 1 && url.map.node(nFlow)!.title == "Architecture (EN)")
        check("repair is asked for the failing node only", T.repairIds(url.problems) == ["n1"])
    }

    func checkMermaidStructureLoss() {
        // Labels translated: fine (covered above). Structure changed: the original block comes back, the prose is translated.
        let changed = broken(nFlow) { $0.description = $0.description.replacingOccurrences(of: "auth -->|reads user EN| db\n", with: "") }
        let diagramProblem = changed.problems.first { $0.node == nFlow && $0.code == "diagram" }
        check("a Mermaid block that lost an edge is a diagram problem", diagramProblem != nil)
        check("a diagram problem asks for a repair but does not fail the node", diagramProblem.map { T.repairable([$0]).count == 1 && $0.severity == .warning } == true && !changed.problems.contains { $0.node == nFlow && $0.severity == .error })
        check("the original block comes back and the prose is still translated", changed.map.node(nFlow)!.description.contains(fenced(flowSource)) && changed.map.node(nFlow)!.description.hasSuffix("The gateway checks tokens. (EN)") && changed.map.node(nFlow)!.title == "Architecture (EN)")
        check("the node is counted as translated and as diagram-kept", changed.applied.diagramKept == [nFlow] && changed.applied.translated.contains(nFlow) && changed.applied.keptOriginal.isEmpty)
        check("the structure stays the same with a diagram kept", structure(changed.map) == handBefore)
    }

    func checkDamagedOneOfTwoBlocks() {
        // Two blocks in one description: only the damaged one is restored.
        let second = broken(nSeq) { $0.description = $0.description.replacingOccurrences(of: "gw -->|validates token EN| auth", with: "gw -->|validates token EN| db") }
        let seqDescription = second.map.node(nSeq)!.description
        check("only the damaged one of two blocks is restored", seqDescription.contains("\"API gateway EN\"") == false || seqDescription.contains(fenced(flowSource)) == true)
        check("the undamaged block keeps its translation", seqDescription.contains("as Client EN") && seqDescription.contains(fenced(flowSource)) && second.applied.diagramKept == [nSeq])

        // Another number of blocks cannot be paired: the whole node keeps its text.
        let fewer = broken(nSeq) { $0.description = "```mermaid\n" + fakeMermaidLine(sequenceSource) + "\n```\n\nTwo steps. (EN)" }
        check("a different number of Mermaid blocks is an error and the node keeps its text", fewer.problems.contains { $0.node == nSeq && $0.code == "fences" && $0.severity == .error } && fewer.map.node(nSeq) == hand.node(nSeq))
    }

    func checkFlowchartSkeleton() {
        // Skeletons.
        let flowTranslated = flowSource.components(separatedBy: "\n").map(fakeMermaidLine).joined(separator: "\n")
        check("the skeleton of the flowchart DiagramAI writes ignores comments and label text", T.skeleton(ofMermaid: flowSource) == T.skeleton(ofMermaid: flowTranslated))
        check("the skeleton of the flowchart keeps the type, direction, ids, shapes, classes and arrows", T.skeleton(ofMermaid: flowSource).hasPrefix("flowchart LR\nclassDef service") && T.skeleton(ofMermaid: flowSource).contains("auth[_]:::service") && T.skeleton(ofMermaid: flowSource).contains("gw -->|_| auth") && T.skeleton(ofMermaid: flowSource).contains("subgraph g1[_]"))
        check("a changed id, arrow, direction or class changes the flowchart skeleton", [
            flowSource.replacingOccurrences(of: "gw -->|validates token| auth", with: "gw -->|validates token| db"),
            flowSource.replacingOccurrences(of: "gw -->|validates token| auth", with: "gw ---|validates token| auth"),
            flowSource.replacingOccurrences(of: "flowchart LR", with: "flowchart TB"),
            flowSource.replacingOccurrences(of: "auth[\"Auth service\"]:::service", with: "auth[\"Auth service\"]:::database"),
            flowSource.replacingOccurrences(of: "db[\"User store\"]:::service\n", with: ""),
        ].allSatisfy { T.skeleton(ofMermaid: $0) != T.skeleton(ofMermaid: flowSource) })
        check("brackets inside a quoted label do not confuse the skeleton", T.skeleton(ofMermaid: "flowchart LR\nA[\"Check (a) [b]\"]:::x") == T.skeleton(ofMermaid: "flowchart LR\nA[\"Проверка (а)\"]:::x"))
    }

    func checkOtherDiagramSkeletons() {
        let sequenceTranslated = sequenceSource.components(separatedBy: "\n").map(fakeMermaidLine).joined(separator: "\n")
        check("the skeleton of the sequence diagram CodeArchitecture writes ignores label text", T.skeleton(ofMermaid: sequenceSource) == T.skeleton(ofMermaid: sequenceTranslated) && sequenceTranslated != sequenceSource)
        check("the skeleton of a sequence diagram keeps participants, arrows, notes and loops", T.skeleton(ofMermaid: sequenceSource) == "sequenceDiagram\nparticipant p0 as _\nparticipant p1 as _\np0->>p1: _\np1-->>p0: _\nNote over p0,p1: _\nloop _\np0->>p1: _\nend")
        check("a changed arrow or participant changes the sequence skeleton", [
            sequenceSource.replacingOccurrences(of: "p1-->>p0", with: "p1->>p0"),
            sequenceSource.replacingOccurrences(of: "p0->>p1: 3. refresh", with: "p1->>p0: 3. refresh"),
            sequenceSource.replacingOccurrences(of: "participant p1 as Auth service\n", with: ""),
        ].allSatisfy { T.skeleton(ofMermaid: $0) != T.skeleton(ofMermaid: sequenceSource) })
        check("whitespace does not matter to the skeleton", T.skeleton(ofMermaid: "flowchart LR\n  A[\"x\"]   -->   B[\"y\"]") == T.skeleton(ofMermaid: "flowchart LR\nA[\"x\"] --> B[\"y\"]"))
        check("an entity-relationship diagram keeps entities and cardinality", T.skeleton(ofMermaid: "erDiagram\nUSER ||--o{ ORDER : places") == T.skeleton(ofMermaid: "erDiagram\nUSER ||--o{ ORDER : размещает") && T.skeleton(ofMermaid: "erDiagram\nUSER ||--o{ ORDER : places") != T.skeleton(ofMermaid: "erDiagram\nUSER ||--|{ ORDER : places"))
        check("an empty block has an empty skeleton", T.skeleton(ofMermaid: "") == "" && T.skeleton(ofMermaid: "%% only a comment") == "")
    }

    func checkUntranslatedWarnings() {
        let same = broken(nImg) { $0.description = $0.description.replacingOccurrences(of: " (EN)", with: "") }
        let untranslated = same.problems.first { $0.node == nImg && $0.code == "untranslated" }
        check("an untranslated long description is only a warning and is applied", untranslated?.severity == .warning && same.applied.translated.contains(nImg) && T.repairIds(same.problems).isEmpty)
        var a = handAnswer
        a.nodes[a.nodes.firstIndex { $0.id == nFlow }!].evidence[0] = hand.node(nFlow)!.evidence[0].text
        check("an untranslated long evidence text is only a warning", T.check(answer: a, map: hand, ids: allIDs).contains { $0.node == nFlow && $0.code == "untranslated" && $0.severity == .warning })
        check("a node that is only a diagram is not reported as untranslated", !T.check(answer: T.Answer(title: nil, question: nil, nodes: [T.Answer.Node(id: "n1", title: "A", tags: [], description: fenced(flowSource), evidence: [])]),
              map: { var m = M.new(id: "q", question: "Q", created: "d", targets: [], attachments: []); try! m.update(id: "n1", .init(title: "A", description: fenced(flowSource))); return m }(), ids: ["n1"]).contains { $0.code == "untranslated" })
    }

    func checkMapTitle() {
        var a = handAnswer
        a.nodes.removeAll { $0.id == "n1" }
        var m = hand
        let r = T.apply(answer: a, to: &m, ids: allIDs)
        check("when the root is missing the answer's own title still translates the map's title", r.keptOriginal == ["n1"] && r.titleTranslated && m.title == hand.title + " (EN)" && m.node("n1")!.description == hand.node("n1")!.description)
        var b = handAnswer
        b.title = nil
        b.question = nil
        var m2 = hand
        let r2 = T.apply(answer: b, to: &m2, ids: allIDs)
        check("without a question in the answer the question stays", !r2.questionTranslated && m2.question == hand.question)
        var m3 = hand
        T.apply(answer: handAnswer, to: &m3, ids: [nImg])
        check("a batch without the root leaves the title and the question alone", m3.title == hand.title && m3.question == hand.question)
    }

    func checkRepairHelpers() {
        var a = handAnswer
        a.nodes.removeAll { $0.id == nImg }
        a.nodes[a.nodes.firstIndex { $0.id == nFlow }!].evidence.removeLast()
        a.nodes[a.nodes.firstIndex { $0.id == nSeq }!].description = a.nodes[a.nodes.firstIndex { $0.id == nSeq }!].description.replacingOccurrences(of: "p0->>p1: 1. send credentials EN", with: "p1->>p0: 1. send credentials EN")
        let problems = T.check(answer: a, map: hand, ids: allIDs)
        let ids = T.repairIds(problems)
        check("repair ids are the failing nodes in order, once each", ids == allIDs.filter { [nFlow, nSeq, nImg].contains($0) })
        let text = T.repairPrompt(problems: problems)
        check("the repair prompt lists each problem under its node and names the nodes to answer", ids.allSatisfy { text.contains("- \($0):") && text.contains($0) } && text.contains("ONLY the nodes"))
        let repair = T.Answer(title: nil, question: nil, nodes: fakeAnswer(hand, ids: ids).nodes)
        let merged = T.merged(a, with: repair)
        check("a repair answer replaces the nodes it holds and keeps the others", merged.nodes.count == allIDs.count && T.repairable(T.check(answer: merged, map: hand, ids: allIDs)).isEmpty && merged.title == a.title)
        var m = hand
        let r = T.apply(answer: merged, to: &m, ids: allIDs)
        check("after the repair the whole map is translated", r.translatedCount == allIDs.count && r.keptOriginal.isEmpty && structure(m) == handBefore)
    }

    func checkTranslatedFileNames() {
        check("a translated map is named with the language code", T.translatedFileName(for: "plan.md", code: "en") == "plan-en.md")
        check("a language code the name already ends with is replaced", T.translatedFileName(for: "plan-ru.md", code: "en") == "plan-en.md" && T.translatedFileName(for: "docs/plan-de.md", code: "fr") == "docs/plan-fr.md")
        check("a hyphen that is not a language code stays", T.translatedFileName(for: "my-map.md", code: "ru") == "my-map-ru.md" && T.translatedFileName(for: "2026-11-05-issues.md", code: "en") == "2026-11-05-issues-en.md")
    }

    func checkBackupAndPlainNames() {
        check("a name without an extension is named too", T.translatedFileName(for: "plan", code: "en") == "plan-en")
        check("the backup name says it was made before the translation", T.backupFileName(for: "plan.md") == "plan-before-translation.md" && T.backupFileName(for: "docs/plan-ru.md") == "docs/plan-ru-before-translation.md")
    }

    func checkLanguageCodes() {
        check("the language code comes from its name", T.languageCode(for: "English") == "en" && T.languageCode(for: " Русский ") == "ru" && T.languageCode(for: "deutsch") == "de" && T.languageCode(for: "fr") == "fr")
    }

    func checkUnknownLanguages() {
        check("an unknown language becomes a short slug and nothing becomes translated", T.languageCode(for: "Klingon") == "klingon" && T.languageCode(for: "Ελληνικά") == "translated" && T.languageCode(for: "") == "translated")
    }

    func checkOfferedLanguages() {
        check("the app offers English, Russian, German, Spanish and French with their codes", T.languages.map(\.name) == ["English", "Russian", "German", "Spanish", "French"] && T.languages.allSatisfy { T.languageCode(for: $0.name) == $0.code })
    }
}
