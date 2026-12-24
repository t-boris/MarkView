import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The Development view in the Organism of the shipping page: a real project under the home folder with channels
/// between its modules and an exchange with the outside, the real Organism analysis and a real session whose clock
/// the test moves.
@MainActor
final class DevelopmentOrganismHostTests: XCTestCase {
    private let server = "api/server.go"
    private let charge = "billing/charge.go"
    private let app = "web/app.ts"
    private static let serverText = """
        package api
        import (
            "net/http"
            "shop/billing"
        )
        func Start() {
            http.HandleFunc("/orders", handleOrders)
            _ = http.ListenAndServe(":8080", nil)
        }
        func handleOrders(w http.ResponseWriter, r *http.Request) { _ = billing.Charge(1) }
        """
    /// api calls billing and serves HTTP; web imports lib; legacy and tools stand alone.
    private static let service: [String: String] = [
        "go.mod": "module shop\n\ngo 1.21\n",
        "api/server.go": serverText,
        "billing/charge.go": "package billing\nfunc Charge(amount int) int { return amount * 2 }\n",
        "legacy/old.go": "package legacy\nfunc OldTask() int { return 1 }\n",
        "web/app.ts": "import { price } from '../lib/price';\nexport function show(): number { return price(2); }\n",
        "lib/price.ts": "export function price(n: number): number { return n * 3; }\n",
        "tools/format.ts": "export function format(n: number): string { return n.toFixed(2); }\n"
    ]
    private let securedServer = serverText
        .replacingOccurrences(of: "http.ListenAndServe(\":8080\", nil)", with: "http.ListenAndServeTLS(\":443\", \"cert.pem\", \"key.pem\", nil)")
        .replacingOccurrences(of: "{ _ = billing.Charge(1) }", with: "{\n    _ = r.Header.Get(\"Authorization\")\n    _ = billing.Charge(1)\n}")

    private var stand: DevelopmentPageStand!
    private var time: DevelopmentTestClock!
    private var organism: CodeOrganismStore!

    private func open(git: Bool = false) async throws {
        time = DevelopmentTestClock()
        stand = try await DevelopmentPageStand(files: Self.service, git: git, clock: time.clock)
        organism = CodeOrganismStore(host: OrganismTestHost(project: stand.root))
    }

    override func tearDown() async throws {
        organism?.reset()
        stand?.close()
    }

    private typealias Chip = (text: String, classes: Set<String>)

    private func chips(_ seen: [String: Any]) -> [Chip] {
        (seen["chips"] as? [[String: Any]] ?? []).map {
            (text: $0["text"] as? String ?? "", classes: Set(($0["cls"] as? String ?? "").split(separator: " ").map(String.init)))
        }
    }

    /// The chip of the module `name`: channels and outside peers are told apart by their own classes.
    private func module(_ name: String, in seen: [String: Any]) -> Chip? {
        chips(seen).first {
            $0.classes.isDisjoint(with: ["is-wip-channel", "is-external", "is-channel-mid", "is-packet", "is-security"])
                && $0.text.split(whereSeparator: { !$0.isLetter }).contains(Substring(name))
        }
    }

    /// The channels that carry the badge, by the modules they join. In a crowd the chip is the badge alone; its
    /// tooltip names the channel either way.
    private func channels(in seen: [String: Any]) -> [String] {
        (seen["chips"] as? [[String: Any]] ?? []).filter { ($0["cls"] as? String ?? "").contains("is-wip-channel") }.map {
            XCTAssertTrue(($0["text"] as? String ?? "").hasPrefix("WIP"), "\($0)")
            return String(($0["title"] as? String ?? "").prefix { $0 != ":" })
        }
    }
    private func channel(in seen: [String: Any]) -> [Chip] { chips(seen).filter { $0.classes.contains("is-wip-channel") } }
    private func outside(in seen: [String: Any]) -> [Chip] { chips(seen).filter { $0.classes.contains("is-external") } }

    // MARK: - The Organism without a comparison of its own

    func testModulesChannelsAndOutsideExchangesOfChangedFilesCarryTheBadgeAndTheRestIsDimmed() async throws {
        try await open()
        await organism.build(root: stand.root)?.value
        XCTAssertNil(organism.state.error)
        try await stand.switchOn()
        try stand.write("package billing\nfunc Charge(amount int) int { return amount * 3 }\n", to: charge)
        try await stand.waitForChanges([charge])
        try await stand.show()

        // The marks follow the files at once: the Organism has not been analysed again.
        var seen = try await stand.lookAtOrganism(organism)
        XCTAssertNil(stand.session.organismDiff)
        // The camera frames the modules; step back so that the peer outside them is in the picture too.
        _ = try await stand.run("""
            const scene = window.MVOrganismView.sceneApi, camera = scene.getCamera();
            const back = axis => camera.target[axis] + (camera.position[axis] - camera.target[axis]) * 2;
            scene.setCamera({ position: { x: back('x'), y: back('y'), z: back('z') }, target: camera.target, fov: camera.fov });
            return 'ok';
            """)
        seen = try await stand.lookAtOrganism(organism)
        let billing = try XCTUnwrap(module("billing", in: seen), "\(seen)")
        XCTAssertTrue(billing.text.hasPrefix("WIP · "), billing.text)
        XCTAssertTrue(billing.classes.isSuperset(of: ["is-wip", "is-wip-active"]), "changed just now: \(billing)")
        XCTAssertEqual(channels(in: seen), ["api → billing"], "the channel derived from the changed file: \(seen)")
        XCTAssertTrue(channel(in: seen).allSatisfy { $0.classes.contains("is-wip-active") })
        XCTAssertFalse(outside(in: seen).isEmpty, "the outside peer is still named: \(seen)")
        XCTAssertTrue(outside(in: seen).allSatisfy { !$0.classes.contains("is-wip") && !$0.text.contains("WIP") }, "its file is the same: \(seen)")
        for same in ["api", "web", "lib", "legacy"] {
            XCTAssertNil(module(same, in: seen), "\(same) is the same as the baseline: dimmed and left unnamed")
        }
        var legend = seen["legend"] as? String ?? ""
        XCTAssertTrue(legend.contains("Differs from the Development session baseline"), legend)
        XCTAssertFalse(legend.contains("Two baselines"), legend)

        // A file with an exchange with the outside changes: the peer and the module carry the badge too.
        try stand.write(securedServer, to: server)
        try await stand.waitForChanges([charge, server])
        try await stand.push()
        seen = try await stand.lookAtOrganism(organism)
        let peer = try XCTUnwrap(outside(in: seen).first, "\(seen)")
        XCTAssertTrue(peer.text.hasPrefix("WIP · "), peer.text)
        XCTAssertTrue(peer.classes.isSuperset(of: ["is-wip", "is-wip-active"]), "\(peer)")
        XCTAssertTrue(try XCTUnwrap(module("api", in: seen), "\(seen)").text.hasPrefix("WIP · "))
        XCTAssertNil(module("web", in: seen))

        // Identical to the baseline again: the module's badge goes at once; the channel keeps it for its other end's file.
        try stand.write(Self.service[charge] ?? "", to: charge)
        try await stand.waitForChanges([server])
        try await stand.push()
        seen = try await stand.lookAtOrganism(organism)
        XCTAssertNil(module("billing", in: seen), "\(seen)")
        XCTAssertEqual(channels(in: seen), ["api → billing"])

        // Sixty seconds without a change: the badges stay and stop moving. The quiet files are analysed by then, so
        // the Organism draws the session as a comparison, with the session's own switch and no exit of its own.
        let revision = stand.session.revision
        time.advance(by: 61)
        try await xrayWait(3000) { self.stand.session.organismDiff != nil && self.stand.session.revision > revision }
        XCTAssertNotNil(stand.session.organismDiff)
        try await stand.push()
        seen = try await stand.lookAtOrganism(organism)
        let api = try XCTUnwrap(module("api", in: seen), "\(seen)")
        XCTAssertTrue(api.classes.contains("is-wip"))
        XCTAssertFalse(api.classes.contains("is-wip-active"), "\(api)")
        XCTAssertTrue(chips(seen).allSatisfy { !$0.classes.contains("is-wip-active") }, "\(seen)")
        XCTAssertTrue((seen["title"] as? String ?? "").hasPrefix("Development · Session baseline"), "\(seen)")
        XCTAssertEqual(seen["exit"] as? Bool, false)
        XCTAssertEqual(seen["toggle"] as? Bool, true)
        legend = seen["legend"] as? String ?? ""
        XCTAssertFalse(legend.contains("Two baselines"), legend)

        // Off: the Organism is as it was.
        stand.session.setOn(false)
        try await stand.push()
        seen = try await stand.lookAtOrganism(organism)
        XCTAssertTrue(chips(seen).allSatisfy { !$0.classes.contains("is-wip") }, "\(seen)")
        XCTAssertEqual(seen["banner"] as? Bool, false)
        XCTAssertTrue(chips(seen).contains { $0.classes.contains("is-region-organ") }, "the organs stand closed again: \(seen)")
        XCTAssertFalse((seen["legend"] as? String ?? "").contains("Development session"), "\(seen)")
    }

    // MARK: - What changed between the parts

    func testTheSummaryListsChannelExchangeAndSecurityChangesOnceTheQuietFilesAreAnalysed() async throws {
        try await open()
        await organism.build(root: stand.root)?.value
        try await stand.switchOn()
        // TLS and an authorization check; web stops using lib and calls a service outside; lib starts using tools.
        try stand.write(securedServer, to: server)
        try stand.write("export async function show(): Promise<number> {\n    const answer = await fetch('https://prices.example.com/v1/price');\n    return (await answer.json()).price;\n}\n", to: app)
        let price = "lib/price.ts"
        try stand.write("import { format } from '../tools/format';\nexport function price(n: number): number { return Number(format(n * 3)); }\n", to: price)
        try await stand.waitForChanges([server, app, price])
        try await stand.show()

        // The files changed a moment ago: the marks are there, what changed between the parts is still being worked out.
        var panel = try await stand.panel(selecting: nil)
        XCTAssertNil(stand.session.organismDiff)
        XCTAssertEqual((panel["files"] as? [String])?.count, 3, "\(panel)")
        XCTAssertTrue((panel["text"] as? String ?? "").contains("channels and security: data updating"), "\(panel)")
        XCTAssertFalse((panel["text"] as? String ?? "").uppercased().contains("CHANNELS\n"))

        // Five quiet seconds later the project is analysed once, off the main thread, and the summary lists it.
        time.advance(by: DevelopmentSession.organismQuiet + 1)
        try await xrayWait(3000) { self.stand.session.organismDiff != nil }
        XCTAssertNotNil(stand.session.organismDiff)
        try await stand.push()
        panel = try await stand.panel(selecting: nil)
        let text = panel["text"] as? String ?? ""
        XCTAssertFalse(text.contains("data updating"), text)
        XCTAssertTrue(text.contains("Added lib → tools"), text)
        XCTAssertTrue(text.contains("Removed web → lib"), text)
        XCTAssertTrue(text.uppercased().contains("EXTERNAL EXCHANGES"), text)
        XCTAssertTrue(text.contains("Added control: TLS / HTTPS Transport Encryption"), text)
        XCTAssertTrue(text.contains("Added now protected: HTTP / REST Clients"), text)
    }

    // MARK: - The Organism with its own revision comparison

    func testTheOrganismsOwnComparisonKeepsItsColoursAndGetsDimmingBadgesAndBothBaselines() async throws {
        try await open(git: true)
        let first = await developmentGit(["rev-parse", "HEAD"], in: stand.root)
        try stand.write("import { price } from '../lib/price';\nexport function show(): number { return price(4); }\n", to: app)
        await developmentGit(["commit", "-q", "-am", "Second"], in: stand.root)
        await organism.build(root: stand.root)?.value

        // The session starts after the second commit: web differs from the first commit, not from the session baseline.
        try await stand.switchOn()
        try stand.write("package billing\nfunc Charge(amount int) int { return amount * 3 }\n", to: charge)
        try await stand.waitForChanges([charge])
        await organism.compareRevisions(baseRevision: first, targetRevision: "live", root: stand.root)?.value
        XCTAssertNil(organism.state.error)
        XCTAssertNotNil(organism.state.revisionDiff, "the Organism shows its own comparison")
        try await stand.show()

        var seen = try await stand.lookAtOrganism(organism)
        XCTAssertTrue((seen["title"] as? String ?? "").hasPrefix("⇄"), "the comparison's own banner: \(seen)")
        XCTAssertEqual(seen["exit"] as? Bool, true, "and its own exit")
        let billing = try XCTUnwrap(module("billing", in: seen), "\(seen)")
        XCTAssertTrue(billing.text.hasPrefix("WIP · ~ billing"), billing.text)
        XCTAssertTrue(billing.classes.isSuperset(of: ["is-diff-modified", "is-wip", "is-wip-active"]), "\(billing)")
        let web = try XCTUnwrap(module("web", in: seen), "the comparison's change keeps its chip: \(seen)")
        XCTAssertTrue(web.text.hasPrefix("~ web"), web.text)
        XCTAssertTrue(web.classes.contains("is-diff-modified"))
        XCTAssertFalse(web.classes.contains("is-wip"), "the same as the session baseline: no badge")
        XCTAssertEqual(channels(in: seen), ["api → billing"])
        for same in ["api", "lib", "legacy"] { XCTAssertNil(module(same, in: seen), "\(same): \(seen)") }
        var legend = seen["legend"] as? String ?? ""
        XCTAssertTrue(legend.contains("Two baselines"), legend)
        XCTAssertTrue(legend.contains("Development session baseline of"), legend)
        XCTAssertTrue(legend.contains("Modified"), "the comparison's own legend stays: \(legend)")
        XCTAssertEqual(seen["toggle"] as? Bool, true)

        // Sixty seconds on, the badge stops moving.
        let revision = stand.session.revision
        time.advance(by: 61)
        try await xrayWait(1000) { self.stand.session.revision > revision }
        try await stand.push()
        seen = try await stand.lookAtOrganism(organism)
        let quiet = try XCTUnwrap(module("billing", in: seen), "\(seen)")
        XCTAssertTrue(quiet.classes.contains("is-wip"))
        XCTAssertFalse(quiet.classes.contains("is-wip-active"), "\(quiet)")
        XCTAssertTrue((seen["title"] as? String ?? "").hasPrefix("⇄"), "the session's diff never replaces the comparison: \(seen)")

        // Off: the comparison alone.
        stand.session.setOn(false)
        try await stand.push()
        seen = try await stand.lookAtOrganism(organism)
        XCTAssertTrue(chips(seen).allSatisfy { !$0.classes.contains("is-wip") && !$0.text.contains("WIP") }, "\(seen)")
        XCTAssertTrue(try XCTUnwrap(module("billing", in: seen), "\(seen)").text.hasPrefix("~ billing"))
        legend = seen["legend"] as? String ?? ""
        XCTAssertFalse(legend.contains("Two baselines"), legend)
    }
}
