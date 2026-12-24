import MarkViewCore
import XCTest
@testable import MarkView

/// Model checks of the browser profile, kept browser data and evidence packages; they use the same app-hosted XCTest class as
/// the session lifetime suite.
extension UIStudioLifetimeHostTests {
    @MainActor func testBrowserProfileModel() throws {
        let checks = try BrowserProfileChecks()
        defer { checks.cleanUp() }
        checks.olderFiles()
        checks.savedProfile()
        let outcome = checks.collected()
        checks.kept(outcome)
        checks.skipped(outcome)
        checks.savedInEnvironment(outcome)
        checks.setAgain(outcome)
        checks.pageReports()
        checks.browserEvents()
    }

    @MainActor func testEvidencePackageModel() throws {
        let checks = try EvidencePackageChecks()
        defer { checks.cleanUp() }
        checks.pictureDifference()
        checks.comparability()
        checks.packageAndRevalidation()
    }
}

@MainActor
private final class BrowserProfileChecks: StudioAssertionChecking {
    let app = "http://localhost:5173"
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mv-studio-model-" + UUID().uuidString, isDirectory: true)
    lazy var root: URL = tmp.appendingPathComponent("browser")
    let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"
    let hexID = "4f9a1c2e8b7d6a5f3e2d1c0b9a8f7e6d"
    let base64ID = "Qm9yaXNTZWNyZXRWYWx1ZTEyMzQ1Njc4OTA="
    let now = Date(timeIntervalSince1970: 1_780_000_000)

    init() throws {
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: tmp)
    }

    func olderFiles() {
        // Files saved before REQ-008 have neither `browser` nor `keptBrowserData`: they still load, with the default profile.
        let oldScenario = #"""
        {"contractFingerprint":"","id":"checkout","kind":"custom","locale":"en-US","name":"Checkout","overrides":[],"revision":3,
         "role":{"name":"tester","token":"markview-test-token","user":{"id":"user-1","name":"Test User"}},"route":"/checkout",
         "seed":1,"steps":[{"action":"click","selector":"#buy"}],"testTime":"2026-01-01T00:00:00Z","theme":"light",
         "updated":"2026-11-01T10:00:00Z","viewport":{"height":800,"width":1280}}
        """#
        let decoded = try? StudioStore.decoder.decode(StudioScenario.self, from: Data(oldScenario.utf8))
        check("REQ-008 a scenario saved before browser settings still loads", decoded?.name == "Checkout" && decoded?.steps.count == 1
              && decoded?.browser == nil && decoded?.browserProfile == StudioBrowserProfile())
        let oldEnvironment = #"""
        {"allowedRequests":["/locales/*"],"confidentialFields":["password","token"],"dependencies":[],"entities":[],
         "rules":[{"evidence":[],"id":"me","method":"GET","operation":"session","origin":"project","path":"/api/me","version":1}],
         "schemaVersion":1,"seed":{}}
        """#
        let environment = try? StudioStore.decoder.decode(StudioEnvironmentSpec.self, from: Data(oldEnvironment.utf8))
        check("REQ-008 an environment saved before kept browser data still loads", environment?.rules.first?.id == "me"
              && environment?.allowedRequests == ["/locales/*"] && environment?.keptBrowserData == nil)
    }

    func savedProfile() {
        // The profile is saved with the scenario and read back; a file edited by hand keeps the defaults of what it leaves out.
        var scenario = StudioScenario(id: "nearest-city", name: "Nearest city")
        scenario.updated = Date(timeIntervalSince1970: 1_780_000_000)
        scenario.browser = StudioBrowserProfile(location: .place(.init(latitude: 41.8781, longitude: -87.6298, accuracy: 30, label: "Chicago")),
                                                clipboardText: "SAVE20", media: .testStream, notifications: .granted)
        try? StudioStore.saveScenario(scenario, root: root)
        check("REQ-008 a scenario's browser settings are saved and loaded", StudioStore.loadScenarios(root).first == scenario)
        let partial = try? StudioStore.decoder.decode(StudioBrowserProfile.self, from: Data(#"{"location":{"kind":"unavailable"},"media":"x"}"#.utf8))
        check("REQ-008 browser settings edited by hand keep the defaults of what they leave out",
              partial == StudioBrowserProfile(location: .unavailable))
        let config = StudioBrowserProfile(location: .place(.init(latitude: .nan, longitude: 1, label: "Nowhere")), clipboardText: "x").runtimeConfig
        check("REQ-008 a place that is not valid reaches the page as unavailable and the configuration always serializes",
              (config["location"] as? [String: Any])?["kind"] as? String == "unavailable" && JSONSerialization.isValidJSONObject(config))
    }

    func collected() -> StudioKeptBrowserData.Outcome {
        let cookies = [
            StudioKeptCookie(name: "cookie_consent", value: "accepted", domain: "localhost"),
            StudioKeptCookie(name: "theme", value: "dark", domain: "127.0.0.1", httpOnly: true, sameSite: "lax"),
            StudioKeptCookie(name: "next-auth.session-token", value: "short", domain: "localhost"),
            StudioKeptCookie(name: "connect.sid", value: "s%3Aabc", domain: "localhost"),
            StudioKeptCookie(name: "prefs", value: jwt, domain: "localhost"),
            StudioKeptCookie(name: "device", value: hexID, domain: ".localhost"),
            StudioKeptCookie(name: "sidebar-collapsed", value: "true", domain: "localhost"),
            StudioKeptCookie(name: "old", value: "1", domain: "localhost", expires: now.addingTimeInterval(-60)),
            StudioKeptCookie(name: "elsewhere", value: "1", domain: "example.org"),
        ]
        let storage = [
            StudioKeptStorageEntry(key: "consent", value: "yes"),
            StudioKeptStorageEntry(key: "city", value: #"{"name":"Chicago","updatedAt":"2026-11-01"}"#),
            StudioKeptStorageEntry(key: "sb-project-auth-token", value: #"{"user":"ann"}"#),
            StudioKeptStorageEntry(key: "settings", value: #"{"theme":"dark","api":{"accessToken":"abc"}}"#),
            StudioKeptStorageEntry(key: "draft", value: "Order " + base64ID),
            StudioKeptStorageEntry(key: "big", value: String(repeating: "x", count: StudioKeptBrowserData.maxValue + 1)),
        ]
        let outcome = StudioKeptBrowserData.collect(cookies: cookies, storage: storage,
                                                    from: .init(host: "localhost", origin: "http://localhost:3000"),
                                                    redactor: StudioRedactor(), now: now)
        return outcome
    }

    func kept(_ outcome: StudioKeptBrowserData.Outcome) {
        // Keeping: cookies of the application's host only; entries whose name or value look confidential are skipped and
        // named, never with their values.
        check("REQ-008 ordinary cookies of the application's host are kept, httpOnly ones too",
              outcome.kept.cookies.map(\.name).sorted() == ["cookie_consent", "sidebar-collapsed", "theme"]
              && outcome.kept.cookies.first { $0.name == "theme" }?.httpOnly == true, outcome.kept.cookies.map(\.name).joined(separator: ","))
        check("REQ-008 ordinary localStorage entries are kept", outcome.kept.localStorage.map(\.key) == ["city", "consent"],
              outcome.kept.localStorage.map(\.key).joined(separator: ","))
    }

    func skipped(_ outcome: StudioKeptBrowserData.Outcome) {
        let skippedNames = ["next-auth.session-token", "connect.sid", "prefs", "device", "sb-project-auth-token", "settings", "draft", "big"]
        check("REQ-008 confidential cookies and storage entries are skipped and listed",
              skippedNames.allSatisfy { name in outcome.skipped.contains { $0.contains(" \(name) (") } } && outcome.skipped.count == skippedNames.count,
              outcome.skipped.joined(separator: " | "))
        let listing = outcome.skipped.joined(separator: "\n")
        check("REQ-008 the list of skipped entries never holds their values",
              ![jwt, hexID, base64ID, "s%3Aabc", "accessToken", "abc\""].contains { listing.contains($0) }, listing)
        check("REQ-008 expired cookies and other hosts' cookies are left out silently",
              !listing.contains("old") && !listing.contains("elsewhere") && !outcome.kept.cookies.contains { $0.name == "old" || $0.name == "elsewhere" })
        check("REQ-008 random-looking values are told from words", StudioRedactor.looksRandom(hexID) && StudioRedactor.looksRandom("Qm9yaXNTZWNyZXRWYWx1ZTEy")
              && !StudioRedactor.looksRandom("dark-theme-preference-enabled-v2") && !StudioRedactor.looksRandom("someLongPreferenceNameForTheme12")
              && !StudioRedactor.looksRandom("GA1.2.1234567890.1700000000"))
    }

    func savedInEnvironment(_ outcome: StudioKeptBrowserData.Outcome) {
        // Kept data round trip in the environment, and the cookies set again (loopback names are one server).
        var spec = StudioEnvironmentSpec()
        spec.keptBrowserData = outcome.kept
        try? StudioStore.saveEnvironment(spec, root: root)
        let saved = (try? String(contentsOf: StudioStore.environmentURL(root), encoding: .utf8)) ?? ""
        check("REQ-008 kept browser data is saved in the environment", StudioStore.loadEnvironment(root)?.keptBrowserData == outcome.kept
              && saved.contains("cookie_consent") && !saved.contains(jwt))
        let lenient = #"{"cookies":[{"name":"a","value":"1","domain":"localhost"},{"value":"no name"}],"localStorage":[{"key":"k","value":"v"}]}"#
        let loose = try? StudioStore.decoder.decode(StudioKeptBrowserData.self, from: Data(lenient.utf8))
        check("REQ-008 a kept entry that does not decode is dropped, not the environment", loose?.cookies.map(\.name) == ["a"]
              && loose?.cookies.first?.path == "/" && loose?.localStorage.count == 1)
    }

    func setAgain(_ outcome: StudioKeptBrowserData.Outcome) {
        let theme = outcome.kept.cookies.first { $0.name == "theme" }?.httpCookie(appHost: "localhost", now: now)
        check("REQ-008 a kept cookie is set again with its flags, on the loopback name the server uses now",
              theme?.domain == "localhost" && theme?.isHTTPOnly == true && theme?.sameSitePolicy == .sameSiteLax && theme?.value == "dark",
              "\(theme?.domain ?? "nil") \(theme?.isHTTPOnly ?? false)")
        check("REQ-008 an expired kept cookie is not set again",
              StudioKeptCookie(name: "x", value: "1", domain: "localhost", expires: now).httpCookie(appHost: "localhost", now: now) == nil)
        let fromHTTP = HTTPCookie(properties: [.name: "sid2", .value: "v", .domain: "localhost", .path: "/app", .secure: "TRUE",
                                               HTTPCookiePropertyKey("HttpOnly"): "TRUE"]).map(StudioKeptCookie.init)
        check("REQ-008 a WebKit cookie is read with its path and flags", fromHTTP?.path == "/app" && fromHTTP?.secure == true && fromHTTP?.httpOnly == true)
    }

    func pageReports() {
        // The page's storage report is checked at the boundary.
        let reported = StudioKeptBrowserData.storageEntries([["key": "a", "value": "1"], ["key": 2, "value": "x"], "junk", ["key": "b"]])
        check("REQ-008 the page's storage report keeps string entries only", reported == [StudioKeptStorageEntry(key: "a", value: "1")])
    }

    func browserEvents() {
        // Browser events: a known feature is accepted; anything else is malformed.
        let origin = StudioBridge.Origin(url: URL(string: app)!)!
        let expectation = StudioBridge.Expectation(session: "s-1", generation: 3, origin: origin)
        func event(_ detail: String) -> [String: Any] { ["kind": "event", "session": "s-1", "generation": 3, "type": "browser", "detail": detail] }
        if case .success(.event(let parsed)) = StudioBridge.validate(event("geolocation: place \"Chicago\""), isMainFrame: true, origin: origin,
                                                                    expecting: expectation) {
            check("REQ-008 a browser event is accepted", parsed.kind == .browser && StudioBridge.browserFeature(of: parsed.detail) == "geolocation")
        } else {
            check("REQ-008 a browser event is accepted", false)
        }
        let unknown = StudioBridge.validate(event("bluetooth: paired"), isMainFrame: true, origin: origin, expecting: expectation)
        let empty = StudioBridge.validate(event("clipboard:"), isMainFrame: true, origin: origin, expecting: expectation)
        check("REQ-008 a browser event of an unknown feature or without detail is malformed",
              unknown == .failure(.malformed("browser feature")) && empty == .failure(.malformed("browser feature")))
    }
}

@MainActor
private final class EvidencePackageChecks: StudioAssertionChecking {
    let fm = FileManager.default
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mv-studio-model-" + UUID().uuidString, isDirectory: true)
    let base = StudioScenario(id: "populated", name: "Populated", kind: .populated)
    let redactor = StudioRedactor()
    let rendering = StudioRendering(engine: "WebKit 621", os: "macOS 26.0", viewport: StudioViewport(width: 1280, height: 800), devicePixelRatio: 2,
                                    fonts: ["Inter"], locale: "en-US", timeZone: "UTC", colorScheme: "light")
    let revision = StudioRevision(id: "abc", head: "123", changedFiles: 0, editorBuffers: 0)

    init() throws {
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func image(_ width: Int, _ height: Int, mark: Bool) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        if mark { blacken(&pixels, width: width) }
        return StudioImageDiff.makeImage(pixels, width: width, height: height)!
    }

    private func blacken(_ pixels: inout [UInt8], width: Int) {
        for y in 2..<5 { for x in 3..<7 { let i = (y * width + x) * 4; pixels[i] = 0; pixels[i + 1] = 0; pixels[i + 2] = 0 } }
    }

    func pictureDifference() {
        let plain = image(10, 8, mark: false), marked = image(10, 8, mark: true)
        check("identical captures have no difference", StudioImageDiff.compare(plain, plain)?.changed == 0)
        let difference = StudioImageDiff.compare(plain, marked)
        check("CAP-04 the difference counts and bounds the changed pixels", difference?.changed == 12 && difference?.bounds == CGRect(x: 3, y: 2, width: 4, height: 3), "\(String(describing: difference?.bounds))")
        check("pictures of different sizes are not compared", StudioImageDiff.compare(plain, image(9, 8, mark: false)) == nil)
        let file = tmp.appendingPathComponent("diff.png")
        check("the difference is written as PNG", difference.map { StudioImageDiff.writePNG($0.image, to: file) } == true && StudioImageDiff.load(file)?.width == 10)
    }

    func comparability() {
        let a = StudioCapture(id: "c1", label: "Before", file: "c1.png", revision: revision, scenarioId: "populated", scenarioRevision: 1, contractFingerprint: "f", rendering: rendering)
        var b = a; b.id = "c2"; b.label = "After"; b.revision.id = "def"
        check("CAP-01 captures of the same scenario and rendering are comparable", StudioImageDiff.incomparability(a, b).isEmpty)
        var c = b; c.rendering.viewport = StudioViewport(width: 390, height: 844); c.scenarioRevision = 2
        check("different viewport or scenario revision is not comparable", StudioImageDiff.incomparability(a, c).count == 2)
    }

    func packageAndRevalidation() {
        // CAP-05 / CAP-06: package contents and revalidation after a later change of its files.
        let root = tmp.appendingPathComponent("pkg")
        try! fm.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        try! "a { color: blue; }".write(to: root.appendingPathComponent("src/x.css"), atomically: true, encoding: .utf8)
        var finalRevision = revision; finalRevision.id = "def"
        var scenario = base
        scenario.data = ["users": [.object(["id": .number(1), "name": .string("Ann"), "password": .string("hunter2")])]]
        let package = StudioPackage(id: "badge-color", featureSlug: "badge-color", title: "Badge colour", summary: "Blue badges",
                                    requests: ["make the badge blue, token=sk-ant-abcdefghijklmnopqrstuv"], operations: ["op-1"], scenario: scenario,
                                    baselineRevision: revision, finalRevision: finalRevision,
                                    files: StudioRevisionProbe.currentHashes(["src/x.css"], root: root),
                                    patch: "-a { color: red; }\n+a { color: blue; }", rendering: rendering,
                                    pictures: [StudioPackage.Picture(label: "Before", captureId: "c1", file: ".dde/studio/captures/c1.png", inFeature: false, bytes: 900_000)],
                                    checks: [StudioCheck(name: "Build", passed: true)])
        let overview = package.overview(redactor: redactor)
        check("CAP-05 the overview holds revisions, scenario, rendering, captures, checks and patch",
              overview.contains("Baseline code revision") && overview.contains("Final code revision") && overview.contains("Scenario: Populated")
              && overview.contains("WebKit 621") && overview.contains("kept out of Git") && overview.contains("[x] Build") && overview.contains("```diff"))
        check("secrets stay out of exported evidence", !overview.contains("sk-ant-abcdefghijklmnopqrstuv"))
        check("a fresh package is current", package.revalidated(root: root).status == .current)
        try! "a { color: green; }".write(to: root.appendingPathComponent("src/x.css"), atomically: true, encoding: .utf8)
        let stalePackage = package.revalidated(root: root)
        check("CAP-06 a later change of its files requires revalidation", stalePackage.status == .revalidationRequired && stalePackage.changedSince == ["src/x.css"])
        check("CAP-06 historical captures are kept", stalePackage.pictures == package.pictures)
    }
}
