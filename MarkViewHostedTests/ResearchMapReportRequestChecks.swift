import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapReportSuite {
    func buildSmallMap() {
        small = M.new(id: "release", question: "How should we make releases safer?", created: "2026-11-05", targets: [], attachments: [])
        nBuild = try! small.addChild(parent: "n1", title: "Build")
        nTest = try! small.addChild(parent: "n1", title: "Test")
        nFlow = try! small.addChild(parent: "n1", title: "Deploy flow")
        nShot = try! small.addChild(parent: nFlow, title: "Staging screenshot")
        nBack = try! small.addChild(parent: "n1", title: "Rollback")
        nNotary = try! small.addChild(parent: nBuild, title: "Notarization")
        nRisk = try! small.addChild(parent: "n1", title: "Open risks")
        flowSource = "flowchart LR\n  A[Build] --> B[Test]\n  B --> C[Deploy]"
        setNode(&small, "n1") { $0.description = "Releases are built by one script and published by hand." }
        setNode(&small, nBuild) {
            $0.description = "The build script signs the app."
            $0.evidence = [M.Evidence(label: .projectFact, text: "The script signs the app with the developer identity.", source: "release.sh:12")]
        }
        setNode(&small, nTest) {
            $0.description = "Standalone suites run the pure modules."
            $0.evidence = [M.Evidence(label: .projectFact, text: "Suites live under tools/tests.", source: "tools/tests/run.sh:3"),
                           M.Evidence(label: .aiInference, text: "Coverage of the UI is thin.", source: "")]
        }
        setNode(&small, nFlow) {
            $0.visual = "diagram"
            $0.description = "```mermaid\n\(flowSource)\n```\n\nThe flow in short."
        }
        setNode(&small, nShot) {
            $0.visual = "image"
            $0.description = "![Staging dashboard](images/staging.png)"
        }
        setNode(&small, nBack) {
            $0.description = "A bad release must be undone quickly."
            $0.evidence = [M.Evidence(label: .externalFact, text: "Blue-green deployment allows an instant rollback.", source: "https://example.com/blue-green"),
                           M.Evidence(label: .projectFact, text: "The script can republish the previous build.", source: "release.sh:30")]
        }
        setNode(&small, nNotary) {
            $0.evidence = [M.Evidence(label: .projectFact, text: "Notarization is waited for.", source: "release.sh:45")]
        }
        setNode(&small, nRisk) {
            $0.evidence = [M.Evidence(label: .openAssumption, text: "The notary service stays available.", source: "")]
        }
        smallIDs = small.nodes.map { $0.id }
    }

    func buildSmallDraft() {
        smallDraft = R.Draft(
            title: "Safer releases",
            sections: [
                R.Draft.Section(heading: "Why releases need care", markdown: "Shipping the app is a chain of small steps that one person runs by hand, so a mistake in any of them reaches every user. This report follows the chain from the build to the way back after a bad release and says what is known and what is only assumed.", covers: ["n1"]),
                R.Draft.Section(heading: "Building and testing", markdown: "The build script signs the app with the developer identity and then waits for notarization [1]. The standalone suites under the test folder cover the pure modules [2], although the coverage of the interface looks thin, which is an inference and not something measured.", covers: [nBuild, nTest, nNotary]),
                R.Draft.Section(heading: "Deploying and going back", markdown: "The deployment runs in the order shown below, and a screenshot of the staging dashboard shows what a good run looks like.\n\n{{node:\(nFlow)}}\n\n{{node:\(nShot)}}\n\nIf a release turns out bad, the script can publish the previous build again [1], and a blue-green set-up would make that instant [3].\n\n{{diagram:d1}}", covers: [nFlow, nShot, nBack]),
                R.Draft.Section(heading: "What stays open", markdown: "Everything above assumes that the notary service stays available when a release is made. If it does not, the release waits, and nothing in the process says for how long. That risk is the main open question, and it should be settled before the process is called safe.", covers: [nRisk]),
            ],
            diagrams: [R.Draft.Diagram(id: "d1", kind: "flowchart", what: "The decision to roll back a bad release")])
    }

    func buildBigMap() {
        big = M.new(id: "big", question: "What does the system do?", created: "2026-11-05", targets: [], attachments: [])
        bigBranches = []
        for b in 1...6 {
            let branch = try! big.addChild(parent: "n1", title: "Branch \(b)")
            bigBranches.append(branch)
            setNode(&big, branch) { $0.description = "The \(b). branch." }
            for c in 1...3 {
                addTopic(b, c, under: branch)
            }
        }
    }

    /// A topic of a branch with its fact and its two details.
    private func addTopic(_ b: Int, _ c: Int, under branch: String) {
        let child = try! big.addChild(parent: branch, title: "Topic \(b).\(c)")
        setNode(&big, child) {
            $0.description = "What topic \(b).\(c) found."
            $0.evidence = [M.Evidence(label: .projectFact, text: "Fact \(b).\(c)", source: "src/branch\(b)/file\(c).swift:\(c * 10)")]
        }
        for d in 1...2 {
            let leaf = try! big.addChild(parent: child, title: "Detail \(b).\(c).\(d)")
            setNode(&big, leaf) { $0.evidence = [M.Evidence(label: .aiInference, text: "Inference \(b).\(c).\(d)", source: "")] }
        }
    }

    func checkSources() {
        let smallSources = R.sources(of: small)
        check("sources are the distinct files and addresses of the evidence, numbered in map order", smallSources.map { $0.location } == ["release.sh", "tools/tests/run.sh", "https://example.com/blue-green"] && smallSources.map { $0.number } == [1, 2, 3])
        check("a file keeps the lines that are cited, once each, ascending (the evidence is spread over the map in another order)", smallSources[0].lines == ["12", "30", "45"] && smallSources[2].lines.isEmpty)
        check("a source keeps the label of each piece of evidence", smallSources[0].labels == [.projectFact, .projectFact, .projectFact] && smallSources[2].labels == [.externalFact] && smallSources[2].isWeb && !smallSources[0].isWeb)
        check("evidence without a source is not a source", smallSources.count == 3)
        check("a line range is split off the path", R.splitSource("a/b.swift:10-20").location == "a/b.swift" && R.splitSource("a/b.swift:10-20").lines == "10-20" && R.splitSource("a/b.swift").lines == nil)
        check("a web address keeps its colons", R.splitSource("https://x.org:8080/a").location == "https://x.org:8080/a" && R.splitSource("https://x.org:8080/a").isWeb)
    }

    func checkRequestContents() {
        smallPrompt = R.prompt(map: small, mapName: "release.md")
        check("the request names every node id", smallIDs.allSatisfy { smallPrompt.user.contains("NODE \($0) |") })
        let bigPrompt = R.prompt(map: big, mapName: "big.md")
        check("the request names every node id of a large map", big.nodes.allSatisfy { bigPrompt.user.contains("NODE \($0.id) |") })
        check("the request numbers the sources", smallPrompt.user.contains("[1] release.sh (lines 12, 30, 45)") && smallPrompt.user.contains("[3] https://example.com/blue-green"))
        check("evidence in the request says which source it cites", smallPrompt.user.contains("The script signs the app with the developer identity. [source 1]") && smallPrompt.user.contains("Coverage of the UI is thin.\n") )
        check("the request carries the question and the map's file name", smallPrompt.user.contains("How should we make releases safer?") && smallPrompt.user.contains("MAP FILE: release.md"))
        check("the request lists the diagram and image nodes for placeholders", smallPrompt.user.contains("\(nFlow) \"Deploy flow\" (diagram)") && smallPrompt.user.contains("\(nShot) \"Staging screenshot\" (image)"))
        check("the request does not hand over a diagram's source or an image's path", !smallPrompt.user.contains("flowchart LR") && !smallPrompt.user.contains("images/staging.png") && smallPrompt.user.contains("[the diagram]"))
    }

    func checkRequestInstructions() {
        check("the system prompt forbids a node-by-node outline and a bullet per node", smallPrompt.system.contains("NEVER write a node-by-node outline or a bullet per node"))
        check("the system prompt asks for paragraphs, a conclusion and open questions", smallPrompt.system.contains("narrative") && smallPrompt.system.contains("open questions"))
        check("the system prompt names the placeholders, the diagram limit and the kinds", smallPrompt.system.contains("{{node:ID}}") && smallPrompt.system.contains("{{diagram:d1}}") && smallPrompt.system.contains("At most \(R.maxDiagrams) diagrams") && R.diagramKinds.allSatisfy { smallPrompt.system.contains($0) })
        check("the system prompt asks for citations by number and for JSON only", smallPrompt.system.contains("Cite only numbers from that list") && smallPrompt.system.contains("one JSON object and nothing else"))
        let russianPrompt = R.prompt(map: small, mapName: "release.md", language: "Русский")
        check("with no language chosen the report follows the language of the question", smallPrompt.system.contains("Write the whole report in the language of the question.") && !smallPrompt.system.contains("Write the whole report in Русский") && R.prompt(map: small, mapName: "m", language: "  ").system.contains("in the language of the question"))
        check("a language chosen at export time is the instruction, headings included, and what must not be translated is named", russianPrompt.system.contains("Write the whole report in Русский: the title, the section headings") && russianPrompt.system.contains("Keep node titles you quote, file paths, web addresses, Mermaid code and code identifiers exactly as they are") && !russianPrompt.system.contains("in the language of the question"))
        check("the language does not change the map part of the request", russianPrompt.user == smallPrompt.user)
        check("a map without sources tells the model to cite nothing", R.prompt(map: M.new(id: "e", question: "Q", created: "d", targets: [], attachments: []), mapName: "e.md").user.contains("write no citations"))
    }

    func checkRequestMapBlocks() {
        check("an incomplete map says so in the request", { var m = small; m.markIncomplete("stopped"); return R.prompt(map: m, mapName: "x").user.contains("STATUS: incomplete (stopped)") }())
        check("a long description is cut", { var m = small; setNode(&m, nTest) { $0.description = String(repeating: "word ", count: 1000) }; let p = R.prompt(map: m, mapName: "x").user; return p.count < R.prompt(map: small, mapName: "x").user.count + 1500 && p.contains("…") }())
        check("connections are in the request", { var m = small; try! m.link(nBuild, nTest); let user = R.prompt(map: m, mapName: "x").user; return user.contains("CONNECTIONS") && user.contains("\(nBuild) \"Build\" <-> \(nTest) \"Test\"") }())
        check("a map without connections has no such block", !smallPrompt.user.contains("CONNECTIONS"))
        check("the answer schema is valid JSON Schema data", JSONSerialization.isValidJSONObject(R.answerSchema))
    }
}
