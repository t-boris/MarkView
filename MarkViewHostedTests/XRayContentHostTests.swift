import Foundation
import XCTest
import MarkViewCore
@testable import MarkView

final class XRayContentHostTests: XCTestCase {
    func testContentHierarchy() throws {
        let tally = XRayContentTally()
        XRayContentChecks.sparseOutlines(tally)
        XRayContentChecks.denseOutline(tally)
        XRayContentChecks.loneAndUnnamedGroups(tally)

        // BUG-015: the shipping index.html used to enter the 300-second AI queue on every
        // analysis without a successful outline cache, despite its useful local structure.
        let html = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor")), encoding: .utf8)
        XRayContentChecks.structureOutlines(html: html, tally: tally)
        try XRayContentChecks.savedOutlineCache(html: html, tally: tally)

        let check = tally.check
        struct TestTimeout: LocalizedError {
            var errorDescription: String? { "Codex did not finish within 60 s." }
        }
        let message = XRayContent.outlineFailureMessage(path: "src/index.html", error: TestTimeout())
        check("AI timeout is identified as outlining rather than reading",
              message.contains("Could not outline index.html") && message.contains("60 s") &&
              !message.contains("Could not read"))

        print("X-Ray content hosted checks: \(tally.checks)")
        XCTAssertEqual(tally.failures, 0)
    }
}

/// Counts the content checks and prints each one.
private final class XRayContentTally {
    private(set) var failures = 0
    private(set) var checks = 0

    func check(_ name: String, _ condition: Bool) {
        print("\(condition ? "ok" : "FAIL")  \(name)")
        checks += 1
        if !condition { failures += 1 }
    }
}

private func item(_ name: String, _ line: Int) -> XRayContent.Item {
    .init(name: name, line: line, summary: nil, anchor: nil)
}
private func group(_ name: String, _ items: [XRayContent.Item]) -> XRayContent.Group {
    .init(name: name, items: items)
}
private func part(_ name: String, _ groups: [XRayContent.Group]) -> XRayContent.Collection {
    .init(name: name, summary: nil, groups: groups)
}
private func outline(_ collections: [XRayContent.Collection]) -> XRayContent.Outline {
    .init(signature: "fixture", collections: collections, source: "ai", language: "English")
}

/// How a file's outline is grouped, read locally and cached.
private enum XRayContentChecks {
    static func sparseOutlines(_ tally: XRayContentTally) {
        let check = tally.check

        let local = XRayContent.codeOutline(text: "func first() {}\nfunc second() {}\nfunc third() {}", language: "swift", signature: "fixture")!
        let localNodes = XRayContent.nodes(for: local, path: "Small.swift", fileId: "file")
        check("short code keeps all declarations directly under file",
              localNodes.count == 3 && localNodes.allSatisfy { $0.kind == "entity" && $0.parent == "file" })

        let sparse = outline([
            part("State", [group("Helpers", [item("parse", 10), item("clean", 20)])]),
            part("Actions", [group("Functions", [item("start", 30), item("stop", 40)])]),
        ])
        let sparseNodes = XRayContent.nodes(for: sparse, path: "Module.swift", fileId: "file")
        check("sparse AI parts and groups add no levels",
              sparseNodes.count == 4 && sparseNodes.allSatisfy { $0.kind == "entity" && $0.parent == "file" })
        check("sparse items keep source lines", sparseNodes.compactMap(\.line) == [10, 20, 30, 40])
        check("flattened items keep stable IDs", sparseNodes.map(\.id) == [
            "l:e:Module.swift#0.0.0", "l:e:Module.swift#0.0.1",
            "l:e:Module.swift#1.0.0", "l:e:Module.swift#1.0.1",
        ])
    }

    static func denseOutline(_ tally: XRayContentTally) {
        let check = tally.check
        let dense = outline([
            part("Parsing", [group("Helpers", [item("a", 1), item("b", 2), item("c", 3), item("d", 4)]),
                             group("Functions", [item("e", 5), item("f", 6)])]),
            part("Output", [group("Rendering", [item("g", 7), item("h", 8), item("i", 9), item("j", 10)])]),
        ])
        let denseNodes = XRayContent.nodes(for: dense, path: "Module.swift", fileId: "file")
        let byName = Dictionary(uniqueKeysWithValues: denseNodes.map { ($0.name, $0) })
        check("useful parts stay visible", byName["Parsing"]?.parent == "file" && byName["Output"]?.parent == "file")
        check("four-item group stays visible", byName["Helpers"]?.parent == byName["Parsing"]?.id)
        check("two-item group is flattened", byName["Functions"] == nil && byName["e"]?.parent == byName["Parsing"]?.id)
        check("single group adds no redundant level", byName["Rendering"] == nil && byName["g"]?.parent == byName["Output"]?.id)
        check("every item is reachable", denseNodes.filter { $0.kind == "entity" }.count == 10 &&
              denseNodes.filter { $0.kind == "entity" }.allSatisfy { $0.line != nil })
    }

    static func loneAndUnnamedGroups(_ tally: XRayContentTally) {
        let check = tally.check
        let lone = outline([part("Declarations", [group("Types", [item("A", 1), item("B", 2), item("C", 3), item("D", 4)])])])
        let loneNodes = XRayContent.nodes(for: lone, path: "Types.swift", fileId: "file")
        check("one part with one group adds no redundant levels",
              loneNodes.count == 4 && loneNodes.allSatisfy { $0.kind == "entity" && $0.parent == "file" })

        let untyped = outline([part("Mixed", [group("", [item("a", 1), item("b", 2), item("c", 3), item("d", 4)]),
                                              group("Public API", [item("e", 5), item("f", 6), item("g", 7), item("h", 8)])])])
        let untypedNodes = XRayContent.nodes(for: untyped, path: "Mixed.swift", fileId: "file")
        check("unnamed group does not become Other", !untypedNodes.contains { $0.kind == "group" && $0.name == "Other" })
        check("useful named group remains under file", untypedNodes.first { $0.name == "Public API" }?.parent == "file")
    }

    static func structureOutlines(html: String, tally: XRayContentTally) {
        let check = tally.check
        let htmlOutline = XRayContent.localOutline(text: html, language: "html", signature: "fixture")
        let htmlItems = htmlOutline?.collections.flatMap(\.groups).flatMap(\.items) ?? []
        check("shipping index.html has local regions", htmlOutline?.source == "structure" && htmlItems.count >= 10)
        // The expected line is read from the file: index.html grows above the region over time.
        let archContainerLine = (html.editorLines.firstIndex { $0.contains("id=\"arch-container\"") } ?? -2) + 1
        check("HTML regions retain exact lines", htmlItems.contains { $0.name == "arch-container" && $0.line == archContainerLine })
        let simpleHTML = "<html>\n<h1>Overview</h1>\n<section>Text</section>\n<h2>Details</h2>\n</html>"
        let headingItems = XRayContent.localOutline(text: simpleHTML, language: "html", signature: "fixture")?
            .collections.flatMap(\.groups).flatMap(\.items) ?? []
        check("HTML without IDs uses headings", headingItems.map(\.name) == ["Overview", "Details"])
        let longSwift = Array(repeating: "// filler", count: 250).joined(separator: "\n") + "\nfunc one() {}\nfunc two() {}"
        check("long code has a local outline",
              XRayContent.localOutline(text: longSwift, language: "swift", signature: "fixture")?.source == "structure")
        let markdown = "# Title\n\n~~~swift\n# Not a heading\n~~~\n\n## First\nText\n## Second\n"
        let markdownItems = XRayContent.localOutline(text: markdown, language: "markdown", signature: "fixture")?
            .collections.flatMap(\.groups).flatMap(\.items) ?? []
        check("Markdown headings are outlined locally without code fences",
              markdownItems.map(\.name) == ["Title", "First", "Second"] &&
              markdownItems.map(\.line) == [1, 7, 9])
    }

    static func savedOutlineCache(html: String, tally: XRayContentTally) throws {
        let check = tally.check
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xray-content-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("index.html")
        try html.write(to: file, atomically: true, encoding: .utf8)
        let signature = XRayContent.signature(of: file)!
        let cached = XRayContent.localOutline(text: html, language: "html", signature: signature)!
        XRayContent.save(cached, root: root, path: "index.html")
        check("unchanged file reuses saved outline",
              XRayContent.loadFresh(root: root, paths: ["index.html"])["index.html"]?.signature == signature)
        try (html + "\n").write(to: file, atomically: true, encoding: .utf8)
        check("changed file invalidates saved outline",
              XRayContent.loadFresh(root: root, paths: ["index.html"]).isEmpty)
        try damagedSavedOutline(html: html, file: file, root: root, tally: tally)
    }

    private static func damagedSavedOutline(html: String, file: URL, root: URL, tally: XRayContentTally) throws {
        let check = tally.check
        // A saved outline that cannot be read is a miss that is logged, not a crash and not a stale outline; the next save replaces it (AR-36).
        try html.write(to: file, atomically: true, encoding: .utf8)
        // The signature holds the modification time in milliseconds, so the rewrite above has a new one: the outline is made for it. A URL
        // value caches its resource values, so the signature is read through a new URL, as the store does for every file.
        let signatureNow = XRayContent.signature(of: root.appendingPathComponent("index.html"))!
        let cachedNow = XRayContent.localOutline(text: html, language: "html", signature: signatureNow)!
        XRayContent.save(cachedNow, root: root, path: "index.html")
        let cacheFolder = XRayContent.cacheDirectory(root: root)
        let cacheFiles = ((try? FileManager.default.contentsOfDirectory(atPath: cacheFolder.path)) ?? []).filter { $0.hasSuffix(".json") }
        check("the saved outline is one file of the cache", cacheFiles.count == 1)
        if let name = cacheFiles.first {
            let outlineFile = cacheFolder.appendingPathComponent(name)
            try Data("{ \"signature\": ".utf8).write(to: outlineFile)
            check("a damaged saved outline is a miss", XRayContent.loadFresh(root: root, paths: ["index.html"]).isEmpty)
            XRayContent.save(cachedNow, root: root, path: "index.html")
            check("and the next save replaces it", XRayContent.loadFresh(root: root, paths: ["index.html"])["index.html"]?.signature == signatureNow)
        }
    }
}
