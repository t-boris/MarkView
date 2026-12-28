import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// BUG-178. The overlays of the X-Ray, chosen in the menu of the shipping page over a really scanned project with
/// a real git history: each one has to change what the boxes look like.
@MainActor
final class XRayOverlayHostTests: XCTestCase {
    private static let pricing = "Sources/Billing/Pricing.swift"
    private static let taxTests = "Tests/TaxTests.swift"

    /// A shop whose files differ in every fact an overlay shows: Pricing is long and tangled, Tax has a test and
    /// three bug fixes, Invoice has a document, Product has none of these and has not changed for over a year.
    private func shop() async throws -> DevelopmentPageStand {
        var files = DevelopmentPageStand.shop
        var tangled = "struct Pricing {\n    func price(_ a: Int, _ b: Int) -> Int {\n        var total = 0\n"
        for n in 0..<60 { tangled += "        if a > \(n) && b < \(n) { total += \(n) } else if a == \(n) { total -= 1 }\n" }
        files[Self.pricing] = tangled + "        return total\n    }\n}\n"
        files[Self.taxTests] = "import XCTest\nfinal class TaxTests: XCTestCase {\n    func testRate() { XCTAssertEqual(Tax().rate(\"DE\"), 0.19) }\n}\n"
        files["docs/billing.md"] = "# Billing\n\nThe `Invoice` in Sources/Billing/Invoice.swift sums its lines.\n"
        let stand = try await DevelopmentPageStand(files: files)
        await developmentGit(["init", "-q", "-b", "main"], in: stand.root)
        for setting in [["user.name", "Test User"], ["user.email", "test@example.com"], ["commit.gpgsign", "false"]] {
            await developmentGit(["config"] + setting, in: stand.root)
        }
        await developmentGit(["add", DevelopmentPageStand.product], in: stand.root)
        try await commit("Add the product", in: stand.root, daysAgo: 400)
        await developmentGit(["add", "."], in: stand.root)
        try await commit("Add billing", in: stand.root, daysAgo: 30)
        for round in 1...3 {
            try stand.write("struct Tax {\n    func rate(_ c: String) -> Double {\n        if c == \"DE\" { return 0.19 }\n        return 0.2\(round)\n    }\n}\n",
                            to: DevelopmentPageStand.tax)
            await developmentGit(["add", "."], in: stand.root)
            try await commit("fix: the rate outside Germany (\(round))", in: stand.root, daysAgo: 0)
        }
        try await stand.rescan()
        try await stand.show()
        return stand
    }

    /// A commit whose time, the one the X-Ray reads, lies `daysAgo` days back.
    private func commit(_ subject: String, in root: URL, daysAgo: Int) async throws {
        let time = "\(Int(Date().timeIntervalSince1970) - daysAgo * 86_400) +0000"
        var spec = SubprocessSpec(
            executable: "/usr/bin/env", arguments: ["git", "-C", root.path, "commit", "-q", "-m", subject, "--date", time],
            timeout: 20, maxOutputBytes: 1 << 20)
        spec.environment = ["GIT_COMMITTER_DATE": time]
        let result = await Subprocess.run(spec)
        XCTAssertTrue(result.succeeded, "git commit \(subject): \(result.stderr)")
    }

    /// Chooses `overlay` in the menu of `view` and reads the boxes of the drawing.
    private func boxes(_ stand: DevelopmentPageStand, view: String, overlay: String) async throws -> [String: Any] {
        try await stand.facts("""
            const A = window.MVArchitecture, select = document.getElementById('arch-overlay');
            const wait = ms => new Promise(r => setTimeout(r, ms));
            if (A.ui.view !== view) { document.querySelector('[data-arch-view="' + view + '"]').click(); await wait(700); }
            select.value = overlay; select.dispatchEvent(new Event('change', { bubbles: true }));
            await wait(500);
            const lines = n => { const m = /([0-9.]+k?) lines/.exec(n.data('label') || ''); return m ? parseFloat(m[1]) * (m[1].endsWith('k') ? 1000 : 1) : 0; };
            const drawn = {};
            A.cy.nodes().forEach(n => {
                drawn[n.id()] = { kind: n.data('kind'), fill: n.data('fill') || '', area: n.data('w') * n.data('h'), box: n.isParent(),
                    strength: Number(n.style('background-opacity')), label: n.data('label') || '', lines: lines(n) };
            });
            const seen = A.cy.extent(), all = A.cy.nodes().boundingBox();
            const token = name => MarkViewThemes.token('--arch-' + name);
            return JSON.stringify({ boxes: drawn, legend: document.getElementById('arch-legend').innerText,
                whole: all.x1 >= seen.x1 && all.x2 <= seen.x2 && all.y1 >= seen.y1 && all.y2 <= seen.y2,
                colors: { ok: token('ok'), warn: token('warn'), bad: token('bad'), info: token('info'), mute: token('mute') } });
            """, ["view": view, "overlay": overlay])
    }

    private func box(_ facts: [String: Any], _ path: String) throws -> [String: Any] {
        let boxes = try XCTUnwrap(facts["boxes"] as? [String: [String: Any]])
        return try XCTUnwrap(boxes["m:" + path], "the Structure view draws \(path): \(boxes.keys.sorted())")
    }

    private func fill(_ facts: [String: Any], _ path: String) throws -> String { try XCTUnwrap(box(facts, path)["fill"] as? String) }
    private func color(_ facts: [String: Any], _ name: String) throws -> String {
        try XCTUnwrap((facts["colors"] as? [String: String])?[name])
    }

    /// Each overlay colours a file by its own fact, from the good end of its scale to the bad one.
    func testEveryOverlayColoursTheFilesByItsFact() async throws {
        let stand = try await shop()
        defer { stand.close() }
        let product = DevelopmentPageStand.product, tax = DevelopmentPageStand.tax, invoice = DevelopmentPageStand.invoice

        let plain = try await boxes(stand, view: "modules", overlay: "none")
        XCTAssertEqual(try fill(plain, product), "", "without an overlay a file of the Structure view has no colour")

        let complexity = try await boxes(stand, view: "modules", overlay: "complexity")
        XCTAssertEqual(try fill(complexity, Self.pricing), try color(complexity, "bad"), "the tangled function is at the bad end")
        XCTAssertEqual(try fill(complexity, product), try color(complexity, "ok"), "a file of one-line functions is at the good end")

        let tests = try await boxes(stand, view: "modules", overlay: "tests")
        XCTAssertEqual(try fill(tests, tax), try color(tests, "ok"), "the file a test covers")
        XCTAssertEqual(try fill(tests, product), try color(tests, "bad"), "the file no test covers")

        let documentation = try await boxes(stand, view: "modules", overlay: "coverage")
        XCTAssertEqual(try fill(documentation, invoice), try color(documentation, "ok"), "the file a document describes")
        XCTAssertEqual(try fill(documentation, product), try color(documentation, "bad"), "the file no document names")

        let bugs = try await boxes(stand, view: "modules", overlay: "bugs")
        XCTAssertEqual(try fill(bugs, tax), try color(bugs, "warn"), "three bug-fix commits")
        XCTAssertEqual(try fill(bugs, product), try color(bugs, "ok"), "no bug-fix commit")
        XCTAssertGreaterThan(try XCTUnwrap(box(bugs, tax)["strength"] as? Double), 0.3, "under an overlay a box wears its colour")
    }

    /// Freshness and size have no threshold of their own: the boxes on screen are compared with each other, so a
    /// project where everything changed this month is not one colour.
    func testFreshnessAndSizeCompareTheBoxesOnScreen() async throws {
        let stand = try await shop()
        defer { stand.close() }
        let product = DevelopmentPageStand.product, tax = DevelopmentPageStand.tax, invoice = DevelopmentPageStand.invoice

        let freshness = try await boxes(stand, view: "modules", overlay: "freshness")
        XCTAssertEqual(try fill(freshness, tax), try color(freshness, "warn"), "the file changed today is the warm end")
        XCTAssertEqual(try fill(freshness, product), try color(freshness, "mute"), "the file that rested longest is the grey end")
        let month = try fill(freshness, invoice)
        XCTAssertFalse([try color(freshness, "warn"), try color(freshness, "mute"), ""].contains(month),
                       "a file changed a month ago lies between them: \(month)")
        XCTAssertTrue((freshness["legend"] as? String ?? "").contains("today"), "the legend names the newest: \(freshness["legend"] ?? "")")

        let size = try await boxes(stand, view: "modules", overlay: "size")
        XCTAssertEqual(try fill(size, Self.pricing), try color(size, "bad"), "the longest file is the red end")
        XCTAssertNotEqual(try fill(size, product), try fill(size, Self.pricing), "a short file has another colour")
        let long = try XCTUnwrap(box(size, Self.pricing)["area"] as? Double), short = try XCTUnwrap(box(size, product)["area"] as? Double)
        XCTAssertGreaterThan(long, short * 2, "the longest file is drawn much larger than a short one")
        XCTAssertTrue((size["legend"] as? String ?? "").contains("Lines of code"), "\(size["legend"] ?? "")")
    }

    /// The Code view places its boxes by hand in layers. There the Size overlay changed nothing, and the facts of an
    /// overlay made the titles of the layers run into each other and pushed the map out of the window.
    func testTheLayeredCodeViewShowsTheOverlays() async throws {
        let stand = try await shop()
        defer { stand.close() }
        func parts(_ facts: [String: Any]) throws -> [[String: Any]] {
            let boxes = try XCTUnwrap(facts["boxes"] as? [String: [String: Any]])
            return boxes.values.filter { ($0["kind"] as? String) == "component" && ($0["box"] as? Bool) == false }
                .sorted { ($0["lines"] as? Double ?? 0) < ($1["lines"] as? Double ?? 0) }
        }
        let plain = try await boxes(stand, view: "code", overlay: "none")
        let size = try await boxes(stand, view: "code", overlay: "size")
        let sized = try parts(size)
        let smallest = try XCTUnwrap(sized.first), largest = try XCTUnwrap(sized.last)
        XCTAssertGreaterThan(sized.count, 1, "the fixture has parts to compare")
        XCTAssertGreaterThan(try XCTUnwrap(largest["lines"] as? Double), 4 * (try XCTUnwrap(smallest["lines"] as? Double)), "and they differ in size")
        XCTAssertGreaterThan(try XCTUnwrap(largest["area"] as? Double), 1.5 * (try XCTUnwrap(smallest["area"] as? Double)),
                             "the part with the most code is drawn larger: \(sized)")
        XCTAssertNotEqual(largest["fill"] as? String, smallest["fill"] as? String, "and in another colour")
        XCTAssertEqual(size["whole"] as? Bool, true, "the map is still whole in the window")
        XCTAssertLessThan(try XCTUnwrap(parts(plain).first?["strength"] as? Double), 0.2, "without an overlay the colour is a hint of the role")

        let complexity = try await boxes(stand, view: "code", overlay: "complexity")
        let layers = try XCTUnwrap(complexity["boxes"] as? [String: [String: Any]]).values.filter { ($0["kind"] as? String) == "layer" }
        XCTAssertFalse(layers.isEmpty)
        for layer in layers {
            let label = layer["label"] as? String ?? ""
            XCTAssertEqual(label.split(separator: "\n").count, 2, "a layer's title is its name and the overlay's fact: \(label)")
            XCTAssertTrue(label.contains("max "), label)
        }
        XCTAssertEqual(complexity["whole"] as? Bool, true, "the map is whole in the window under an overlay with longer labels")
    }
}
