import CryptoKit
import Foundation
import XCTest
import MarkViewCore
@testable import MarkView

@MainActor extension PrototypeFilesHostTests {
    func checkRequirementsPrompts() {
        checkPinnedPrompts()
        checkPinnedSpecAndReadme()
    }

    func checkPinnedPrompts() {
        let screen = PrototypeAI.PlannedScreen(id: "home", name: "Home", route: "/home", purpose: "p")
        let files = [PrototypeFiles.File(path: "app.js", content: "x")]
        let pinned: [(String, String, String)] = [
            ("planSystem", PrototypePrompts.planSystem(language: ""), "5e396efba058a77fb33e1a8bb28feb31569dc9ff1edcc9a98410095289d4809e"),
            ("planSystem with language", PrototypePrompts.planSystem(language: " Answer in French."), "e036ad8be91345ed6de6bd6c7c12d4c1b347d1cdec1a1cb2ad5dc9d2b63fbe79"),
            ("planPrompt whole project", PrototypePrompts.planPrompt(brief: "", sources: []), "fd70176cc8d68cf232da0df9f162179932ffba6cb13b7f9b01404975de9e9e90"),
            ("planPrompt sources", PrototypePrompts.planPrompt(brief: "Only tickets", sources: ["docs/a.md", "docs/b"]), "e30e91fc3a3ce128b2f507a0b2ffb392f1ae719b703eec58c4b69e75245bf263"),
            ("dataSystem", PrototypePrompts.dataSystem(language: ""), "0831ffa248985aa5ccec0515fee43ccc22c1b6a3c4ca31660920a99bd0400fee"),
            ("shellSystem", PrototypePrompts.shellSystem(language: ""), "8222f48f1287ffd53a754ab368d241ed1658ab087ab5296e815f2f6ebcda505e"),
            ("stylesSystem", PrototypePrompts.stylesSystem(language: ""), "1826c6bd4ce96575b11ba81605f33840b08ae65021905f22c395226f92b1a0ee"),
            // Changed on purpose by BUG-053 (the sentence on what the callback of App.load returns) and BUG-062 (do not clear the element the
            // container is appended to).
            ("screenSystem", PrototypePrompts.screenSystem(language: ""), "329a4dbbdd88b30affd6cf6ffa0e74e9204788f5b7380308596d35f9774fffa7"),
            // Changed on purpose by BUG-051: the `remaining` paragraph (a request for many files is revised file by file).
            ("reviseSystem", PrototypePrompts.reviseSystem(language: ""), "31abde9e8392f5063365002697bd0b3e5a3dbb15da99b00c5bf9edd944bf6023"),
            ("foundationPrompt", PrototypePrompts.foundationPrompt(plan: "{plan}", failure: "bad"), "97fed5ee5fa21774cd81a51a96520b245e334c98258563edc5dc71cfbe4a1e0e"),
            ("screenPrompt", PrototypePrompts.screenPrompt(plan: "{plan}", screen: screen, foundation: files, failure: "bad"), "f7fdd93d414cdeb3b3b13ad41ac08f939988dfb430620eb3ce11cacb1547f228"),
            ("revisePrompt", PrototypePrompts.revisePrompt(.init(instruction: "do", attachments: [.init(path: "a.png", note: "n")], runtimeErrors: ["e"]),
                                                      of: .init(siteRelative: ".dde/prototypes/x/site", files: files), after: .init(failure: "pf")),
             "eb7e24aa369b6d4d2b7b4f9edd7459c26172314336f583a1a12460b7c69e0c0e"),
            ("specSystem", PrototypePrompts.specSystem, "286eaf7fb14e6cd7eafdc948900374470d1135d0459ddbbde101e0852e8c1e51"),
        ]
        for (name, text, digest) in pinned { check(sha(text) == digest, "requirements-mode \(name) is unchanged") }
    }

    func checkPinnedSpecAndReadme() {
        // The spec request and the README of requirements mode, pinned as text.
        var m = PrototypeFiles.Manifest(title: "Desk", slug: "desk", brief: "", sources: ["docs/req.md"])
        m.version = 2
        m.assumptions = ["Tickets have one owner"]
        m.history = [.init(version: 1, instruction: "", summary: "Built", date: Date()), .init(version: 2, instruction: "Add filters", summary: "Filters added", date: Date())]
        let expectedSpec = """
        Write SPEC.md for the approved prototype "Desk" (version 2). The prototype files are in `.dde/prototypes/desk/site/`; the requirement sources are:
        - docs/req.md

        Sections, in this order:
        1. Purpose and users (from the requirements).
        2. Screens: for each, its route, purpose, the data it shows, every control and what it does, and its empty, loading, error and permission states.
        3. Navigation and flows: the transitions between screens as a table (from, trigger, to, condition).
        4. Data model: entities, fields, types, relations, validation rules and the sample data shape used by data.js.
        5. Business rules and behaviours the prototype demonstrates (numbered, testable statements).
        6. Requirements traceability: a table of requirement (quote or reference to the source) → screens and rules that satisfy it, and requirements not covered.
        7. Decisions made during review (below), and assumptions the requirements did not settle.
        8. Out of scope for the prototype, and what the real implementation must add (authentication, persistence, integrations).

        Decisions made during review:
        - v1: initial build → Built
        - v2: Add filters → Filters added

        Assumptions recorded at the first build:
        - Tickets have one owner
        """
        check(PrototypePrompts.specPrompt(manifest: m, siteRelative: ".dde/prototypes/desk/site", language: "") == expectedSpec, "requirements-mode spec prompt is unchanged")
        let expectedReadme = """
        # Desk — approved prototype (v2)

        - `prototype/index.html` — open it in a browser; it is self-contained and needs no server.
        - `SPEC.md` — screens, states, flows, data, rules and requirement traceability.
        - `CHANGES.md` — the review requests that shaped this version.

        The prototype is the agreed behaviour and look. Implement the product to match it; where the prototype and SPEC.md differ, ask before choosing.

        """
        check(PrototypeExport.readme(manifest: m) == expectedReadme, "requirements-mode README is unchanged")

        // The plan schema is additive: gaps at the top, evidence per screen, both required so Codex's strict schema is the same.
    }

    func sha(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
}
