import Foundation
import XCTest
@testable import MarkViewCore

/// What a presentation is generated from, what the assistant's answer may become and the page generated markup is shown in.
final class PresentationSourcesTests: XCTestCase {
    func testSecretLikeFilesAreRecognisedByNameAndPlace() {
        let secret = [
            ".env", ".env.local", "config/.env.production", "production.env", ".envrc", "server.pem", "keys/id_rsa", "keys/id_rsa.pub",
            "deploy/key.p12", "credentials", "credentials.json", "config/secrets.yaml", ".aws/config", "home/.ssh/config", ".npmrc",
            "infra/terraform.tfvars", "app/google-service-account.json", "config/api_key.txt", "AuthKey_ABC.p8", "db/passwords.csv",
            "secrets/readme.md"
        ]
        for path in secret { XCTAssertTrue(PresentationSources.isSecretLike(path), path) }
        let plain = [
            "README.md", "Sources/App/PasswordField.swift", "Sources/Auth/CredentialStore.swift", "docs/environment.md", "package.json",
            "src/env.ts", "docs/keys-and-shortcuts.md", "Sources/SecretSanta.swift", "config/settings.json"
        ]
        for path in plain { XCTAssertFalse(PresentationSources.isSecretLike(path), path) }
        XCTAssertTrue(PresentationSources.holdsSecret("-----BEGIN RSA PRIVATE KEY-----\nMIIE"))
        XCTAssertFalse(PresentationSources.holdsSecret("How to make a private key"))
    }

    func testTheDigestHoldsNoSecretLikeFileAndOnlyTheFilesItWasGiven() {
        // The caller lists what version control does not ignore: `ignored/notes.md` is on disk and never listed.
        let disk = [
            "README.md": "# Shop\nA shop for bikes. PUBLIC-README",
            "docs/checkout.md": "Checkout takes a cart to an order. PUBLIC-DOC",
            "src/cart.ts": "export function addToCart() {} // PUBLIC-CODE",
            ".env": "STRIPE_KEY=sk_live_SECRET-ENV",
            "config/credentials.json": "{\"token\": \"SECRET-CREDENTIALS\"}",
            "deploy/notes.txt": "-----BEGIN PRIVATE KEY-----\nSECRET-KEY-BODY",
            "ignored/notes.md": "SECRET-IGNORED",
            "node_modules/lib/index.js": "SECRET-DEPENDENCY",
            "docs/shop.png": "binary",
            "docs/demo.mov": "binary"
        ]
        let listed = disk.keys.filter { $0 != "ignored/notes.md" }
        var read: [String] = []
        let digest = PresentationSources.digest(paths: Array(listed), topic: nil) { path in
            read.append(path)
            return disk[path]
        }
        for marker in ["PUBLIC-README", "PUBLIC-DOC", "PUBLIC-CODE"] { XCTAssertTrue(digest.text.contains(marker), marker) }
        for marker in ["SECRET-ENV", "SECRET-CREDENTIALS", "SECRET-KEY-BODY", "SECRET-IGNORED", "SECRET-DEPENDENCY"] {
            XCTAssertFalse(digest.text.contains(marker), marker)
        }
        // The secret-like files are not even opened, and their names are not listed.
        XCTAssertFalse(read.contains(".env"))
        XCTAssertFalse(read.contains("config/credentials.json"))
        XCTAssertFalse(digest.text.contains(".env"))
        XCTAssertFalse(digest.text.contains("credentials.json"))
        XCTAssertFalse(digest.text.contains("deploy/notes.txt"))
        XCTAssertEqual(Set(digest.included.keys), ["README.md", "docs/checkout.md", "src/cart.ts"])
        XCTAssertEqual(digest.media, [.init(path: "docs/demo.mov", isVideo: true), .init(path: "docs/shop.png", isVideo: false)])
        // The project's own introduction comes first.
        let readme = try? XCTUnwrap(digest.text.range(of: "=== README.md"))
        let code = try? XCTUnwrap(digest.text.range(of: "=== src/cart.ts"))
        if let readme, let code { XCTAssertLessThan(readme.lowerBound, code.lowerBound) }
    }

    func testATopicDigestPutsTheFilesThatSpeakOfTheTopicFirstWithinItsBudget() {
        var disk = ["README.md": "# Shop\nA shop."]
        for index in 0..<30 { disk["src/module\(index).ts"] = String(repeating: "filler text ", count: 300) }
        disk["src/deep/indexing.ts"] = "// Indexing splits documents. indexing indexing"
        var limits = PresentationSources.Limits()
        limits.total = 6_000
        let digest = PresentationSources.digest(paths: Array(disk.keys), topic: "Indexing", limits: limits) { disk[$0] }
        XCTAssertNotNil(digest.included["README.md"])
        XCTAssertNotNil(digest.included["src/deep/indexing.ts"])
        XCTAssertLessThan(digest.included.count, 6)
        XCTAssertLessThan(digest.text.count, 12_000)
    }

    func testADeckIsStaleWhenARecordedSourceChangedOrIsGone() {
        let sources = [DeckSource(path: "README.md", fingerprint: PresentationSources.fingerprint("one")),
                       DeckSource(path: "docs/a.md", fingerprint: PresentationSources.fingerprint("two")),
                       DeckSource(path: "docs/b.md", fingerprint: PresentationSources.fingerprint("three"))]
        let now = ["README.md": "one", "docs/a.md": "two, edited"]
        XCTAssertEqual(PresentationSources.changed(sources, read: { now[$0] }), ["docs/a.md", "docs/b.md"])
        XCTAssertEqual(PresentationSources.changed(Array(sources.prefix(1)), read: { now[$0] }), [])
    }

    // MARK: The assistant's answer

    private func offer(topic: String? = nil) -> PresentationDeckAnswer.Offer {
        .init(topic: topic, media: [.init(path: "docs/shop.png", isVideo: false), .init(path: "docs/demo.mov", isVideo: true)],
              included: ["README.md", "src/cart.ts"])
    }

    private func answer(_ slides: [[String: Any]], extra: [String: Any] = [:]) throws -> String {
        var root: [String: Any] = ["title": "Project overview", "slides": slides]
        root.merge(extra) { $1 }
        return String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
    }

    private func plain(_ title: String, visual: [String: Any]? = nil, topics: [String] = []) -> [String: Any] {
        var slide: [String: Any] = ["kicker": "Purpose", "title": title, "paragraphs": ["A paragraph."], "topics": topics]
        if let visual { slide["visual"] = visual }
        return slide
    }

    func testAnAnswerBecomesSlidesWithOnlyTheVisualsTheRulesAllow() throws {
        let json = try answer([
            plain("One", visual: ["kind": "animation", "markup": "<svg><circle r='4'/></svg>", "caption": "Runs"], topics: ["Cart", " cart ", "Checkout"]),
            plain("Two", visual: ["kind": "image", "path": "docs/shop.png"]),
            plain("Three", visual: ["kind": "video", "path": "docs/demo.mov"]),
            // A file the request did not offer, a picture named as a video, a secret path, a generated video file and an unknown kind.
            plain("Four", visual: ["kind": "image", "path": "private/keys.png"]),
            plain("Five", visual: ["kind": "video", "path": "docs/shop.png"]),
            plain("Six", visual: ["kind": "image", "path": ".env"]),
            plain("Seven", visual: ["kind": "generated-video", "path": "out.mp4"]),
            plain("Eight", visual: ["kind": "diagram", "markup": "no markup here"]),
            ["title": "", "paragraphs": ["No title."]],
            ["title": "No text", "paragraphs": []]
        ], extra: ["sources": ["README.md", "/etc/passwd", ".env"]])
        let deck = try PresentationDeckAnswer.parse(json, offer: offer())
        XCTAssertEqual(deck.slides.map(\.title), ["One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight"])
        XCTAssertEqual(deck.slides.map { $0.visual?.kind }, [.animation, .image, .video, nil, nil, nil, nil, nil])
        XCTAssertEqual(deck.slides[0].topics, ["Cart", "Checkout"])
        XCTAssertEqual(deck.slides[0].visual?.caption, "Runs")
        XCTAssertEqual(deck.sources, ["README.md"])
    }

    func testIllustrationsAreLimitedAndSourcesDefaultToWhatTheRequestHeld() throws {
        let picture: [String: Any] = ["kind": "illustration", "prompt": "A bike shop window", "caption": "The shop"]
        let json = try answer([plain("One", visual: picture), plain("Two", visual: picture), plain("Three", visual: picture),
                               plain("Four", visual: ["kind": "illustration", "prompt": "  "])])
        let deck = try PresentationDeckAnswer.parse(json, offer: offer())
        XCTAssertEqual(deck.slides.map { $0.visual?.kind }, [.illustration, .illustration, nil, nil])
        XCTAssertNil(deck.slides[0].visual?.file)
        XCTAssertEqual(deck.sources, ["README.md", "src/cart.ts"])
    }

    func testATopicDeckDoesNotSuggestItsOwnTopicAndLongAnswersAreCut() throws {
        let long = String(repeating: "word ", count: 400)
        let slides = (0..<20).map { index in
            ["title": "Slide \(index)", "paragraphs": [long, "b", "c", "d", "e"], "topics": ["Search", "Ranking"]] as [String: Any]
        }
        let deck = try PresentationDeckAnswer.parse(try answer(slides, extra: ["title": ""]), offer: offer(topic: "search"))
        XCTAssertEqual(deck.slides.count, 12)
        XCTAssertEqual(deck.slides[0].paragraphs.count, 4)
        XCTAssertLessThanOrEqual(deck.slides[0].paragraphs[0].count, 900)
        XCTAssertEqual(deck.slides[0].topics, ["Ranking"])
        XCTAssertEqual(deck.title, "search")
    }

    func testAnAnswerWithoutEnoughSlidesOrWithoutJSONIsRejected() throws {
        XCTAssertThrowsError(try PresentationDeckAnswer.parse("Here is your deck!", offer: offer())) {
            XCTAssertEqual($0 as? PresentationDeckAnswer.Problem, .notJSON)
        }
        XCTAssertThrowsError(try PresentationDeckAnswer.parse(try answer([plain("One"), plain("Two")]), offer: offer())) {
            XCTAssertEqual($0 as? PresentationDeckAnswer.Problem, .tooFewSlides(found: 2, needed: 3))
        }
    }

    func testProgressionValidationRequiresGeneralToSpecificOrderAndCleanOpeningOverview() throws {
        let validSlides: [PresentationSlide] = [
            PresentationSlide(kicker: "Purpose", layer: .overview, title: "Why the bike shop exists",
                              paragraphs: ["The shop connects riders with inventory and orders."]),
            PresentationSlide(kicker: "Logical parts", layer: .architecture, title: "Catalog and checkout collaborate",
                              paragraphs: ["Catalog indexes bikes and hands selections to Checkout."]),
            PresentationSlide(kicker: "Code", layer: .implementation, title: "Cart state in src/cart.swift",
                              paragraphs: ["func addToCart() updates the session store."])
        ]
        XCTAssertNoThrow(try PresentationDeckAnswer.validateProgression(validSlides, topic: nil))

        // Starting with implementation instead of overview is rejected.
        let badStart = [
            PresentationSlide(kicker: "Code", layer: .implementation, title: "Start in code", paragraphs: ["Details first."]),
            validSlides[0], validSlides[1]
        ]
        XCTAssertThrowsError(try PresentationDeckAnswer.validateProgression(badStart, topic: nil)) {
            XCTAssertEqual($0 as? PresentationDeckAnswer.ProgressionProblem, .missingOpeningOverview)
        }

        // Regressing from implementation back to overview is rejected.
        let regressed = [validSlides[0], validSlides[1], validSlides[2], validSlides[0]]
        XCTAssertThrowsError(try PresentationDeckAnswer.validateProgression(regressed, topic: nil)) {
            XCTAssertEqual($0 as? PresentationDeckAnswer.ProgressionProblem,
                           .regressedLayer(slide: 4, from: .implementation, to: .overview))
        }

        // Jumping straight from overview to implementation without logical architecture is rejected.
        let skippedArch = [validSlides[0], validSlides[2], validSlides[2]]
        XCTAssertThrowsError(try PresentationDeckAnswer.validateProgression(skippedArch, topic: "Cart")) {
            XCTAssertEqual($0 as? PresentationDeckAnswer.ProgressionProblem, .implementationBeforeArchitecture(slide: 2))
        }

        // Leaking a source file path or code declaration into an overview slide is rejected.
        let leakyOverview = [
            PresentationSlide(kicker: "Purpose", layer: .overview, title: "How it starts",
                              paragraphs: ["Open MarkView/Models/CartStore.swift to see the flow."]),
            validSlides[1], validSlides[2]
        ]
        XCTAssertThrowsError(try PresentationDeckAnswer.validateProgression(leakyOverview, topic: nil)) {
            XCTAssertEqual($0 as? PresentationDeckAnswer.ProgressionProblem,
                           .prematureCodeDetails(slide: 1, sample: "MarkView/Models/CartStore.swift"))
        }

        // Parsing preserves layer values while legacy JSON without layer still decodes cleanly.
        let layeredJSON = try answer([
            ["kicker": "Purpose", "layer": "overview", "title": "Big picture", "paragraphs": ["Overview text."]],
            ["kicker": "Parts", "layer": "architecture", "title": "Logical parts", "paragraphs": ["Architecture text."]],
            ["kicker": "Code", "layer": "implementation", "title": "Internals", "paragraphs": ["Code text."]]
        ])
        let parsed = try PresentationDeckAnswer.parse(layeredJSON, offer: offer())
        XCTAssertEqual(parsed.slides.map(\.layer), [.overview, .architecture, .implementation])
        let legacyJSON = #"{"kicker":"Purpose","title":"Old","paragraphs":["Text."],"topics":[]}"#
        let decodedLegacy = try JSONDecoder().decode(PresentationSlide.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decodedLegacy.layer)
    }

    // MARK: The page of a generated visual

    func testTheMarkupPageAllowsNothingButInlineStylesAndEmbeddedPictures() {
        let markup = """
        <svg viewBox="0 0 10 10"><circle r="4"/></svg><script>fetch('https://example.com')</script>
        <SCRIPT src="https://example.com/a.js"></SCRIPT><link rel="dns-prefetch" href="//example.com">
        <meta http-equiv="refresh" content="0;url=https://example.com"><base href="https://example.com/">
        <iframe src="https://example.com"></iframe><form action="https://example.com"><input></form>
        """
        let page = PresentationMarkup.document(for: markup)
        XCTAssertTrue(page.contains("<circle r=\"4\"/>"))
        for gone in ["<script", "<SCRIPT", "dns-prefetch", "http-equiv=\"refresh\"", "<base", "<iframe", "<form"] {
            XCTAssertFalse(page.contains(gone), gone)
        }
        // The one policy of the page is the first thing in it, before any generated markup.
        let policy = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(PresentationMarkup.contentSecurityPolicy)\">"
        XCTAssertEqual(page.components(separatedBy: "Content-Security-Policy").count, 2)
        XCTAssertTrue(page.contains(policy))
        XCTAssertTrue(PresentationMarkup.contentSecurityPolicy.hasPrefix("default-src 'none'"))
    }
}
