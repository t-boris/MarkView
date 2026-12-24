import Foundation
import XCTest
@testable import MarkView

extension PrototypeDeadlineChecks {
    /// The site of version 3 that a failing sync must restore.
    private struct FragmentedSite {
        let root: URL
        let folder: URL
        let original: PrototypeFiles.Change
        let manifest: PrototypeFiles.Manifest
        var site: URL { PrototypeFiles.site(of: folder) }

        init(root: URL) throws {
            let fm = FileManager.default
            self.root = root
            for path in ["src/index.html", "src/app.js", "src/styles.css", "src/toolbar.html"] {
                let url = root.appendingPathComponent(path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try "/* source fixture */".write(to: url, atomically: true, encoding: .utf8)
            }
            folder = PrototypeFiles.folder(root: root, slug: "orders")
            let site = PrototypeFiles.site(of: folder)
            try fm.createDirectory(at: site, withIntermediateDirectories: true)
            original = PrototypeFiles.Change(files: [
                .init(path: "index.html", content: "<h1>Version 3</h1>\n<!--SCREENS-->\n"),
                .init(path: "data.js", content: "window.DB = { version: 3 };"),
            ])
            try PrototypeFiles.apply(original, to: site)
            try PrototypeFiles.snapshot(folder: folder, version: 3)
            var manifest = PrototypeFiles.Manifest(title: "Orders", slug: "orders", brief: "", sources: ["src"], mode: .code)
            manifest.version = 3
            self.manifest = manifest
        }

        func sync() async throws -> PrototypeAI.Built {
            try await PrototypeAI.sync(folder: folder, manifest: manifest, codeScope: PrototypeAI.CodeScope(), in: prototypeRunContext(root))
        }
    }

    /// Full code sync survives truncated foundation, screen and component answers; failure or cancellation
    /// halfway through a file keeps the complete previous snapshot, never the unfinished fragments.
    static func fragmentedSync() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("mv-prototype-fragments-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let fixture = try FragmentedSite(root: root)
        await PrototypeAssistantFixture.audit.reset()
        await PrototypeAssistantFixture.audit.set(variant: "fragments")
        try await assertFragmentsRejoined(fixture)
        try await assertFailedFragmentsRestore(fixture)
        await PrototypeAssistantFixture.audit.reset()
        await PrototypeAssistantFixture.audit.set(variant: "")
        print("Prototype fragmented sync: truncated foundation, screens and components recover; failed or cancelled parts restore v3.")
    }

    private static func assertFragmentsRejoined(_ fixture: FragmentedSite) async throws {
        let site = fixture.site
        let built = try await fixture.sync()
        XCTAssertTrue(built.screens == ["Orders"] && built.failed.isEmpty, "A truncated screen must be rebuilt from fragments.")
        for path in ["app.js", "data.js", "styles.css", "screens/orders.js", "components/src-index-html.html"] {
            let actual = try String(contentsOf: site.appendingPathComponent(path), encoding: .utf8)
            XCTAssertTrue(actual == PrototypeAssistantFixture.fragmentFiles[path], "Fragments must join byte-for-byte: \(path)")
        }
        let index = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        XCTAssertTrue(index.contains("screens/orders.js") && index.contains("original/src/styles.css"), "The generated shell still receives scripts and copied styles.")
        let labels = await PrototypeAssistantFixture.audit.labels
        XCTAssertTrue(labels.contains("prototype:foundation:data:part:data.js:3"), "A large data file requires multiple bounded responses.")
        XCTAssertTrue(labels.contains("prototype:component:src-index-html:part:components/src-index-html.html:1"))
        let shellPeak = await PrototypeAssistantFixture.audit.shellFilesPeak
        XCTAssertEqual(shellPeak, 2, "The shell's two files are rebuilt in parts at the same time.")
    }

    private static func assertFailedFragmentsRestore(_ fixture: FragmentedSite) async throws {
        for variant in ["fragments-fail", "fragments-cancel"] {
            await PrototypeAssistantFixture.audit.set(variant: variant)
            do {
                _ = try await fixture.sync()
                XCTFail("An incomplete fragment must fail the sync.")
            } catch is CancellationError {
                XCTAssertTrue(variant == "fragments-cancel")
            } catch {
                XCTAssertTrue(variant == "fragments-fail", "\(error)")
            }
            let restored = PrototypeFiles.read(site: fixture.site)
            XCTAssertTrue(restored == fixture.original.files.sorted { $0.path < $1.path }, "The failed sync must restore v3 exactly.")
        }
    }
}
