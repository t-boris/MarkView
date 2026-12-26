// REQ-008 browser settings, the stand-in SDKs and the dependency install.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// REQ-008 in a real session: the scenario's browser settings reach the page and its uses are listed; kept cookies
/// (httpOnly included) and localStorage survive Reset, the kept localStorage is written once per generation, and
/// confidential entries are not kept.
@MainActor
func browserChecks(_ stage: StudioStageRun) async {
    let run = StudioBrowserChecks(stage)
    await run.checkBrowserSettings()
    await run.checkKeptCookiesAndStorage()
    await run.checkKeptDataReturnsAfterReset()
    await run.checkKeptStorageOnReload()
    await run.checkKeptDataAcrossScenarios()
}

@MainActor
final class StudioBrowserChecks: StudioStageRun {
    var bannerShown: String?
    var cookieStore: WKHTTPCookieStore!

    func environmentFile() -> String { (try? String(contentsOf: StudioStore.environmentURL(root), encoding: .utf8)) ?? "" }
}

extension StudioBrowserChecks {
    func checkBrowserSettings() async {
        watchdog.reached("REQ-008 browser settings in a session")
        let selector = #selector(WKUIDelegate.webView(_:requestMediaCapturePermissionFor:initiatedByFrame:type:decisionHandler:))
        studioCheck("REQ-008 the session answers WebKit's camera and microphone requests (with a denial)", session.responds(to: selector))
        try? keepHTML.write(to: web.appendingPathComponent("keep.html"), atomically: true, encoding: .utf8)
        var keepScenario = session.scenario
        keepScenario.id = "keep"
        keepScenario.name = "Keep"
        keepScenario.route = "/keep.html"
        keepScenario.steps = []
        session.activate(keepScenario)
        _ = await idle()
        let chicago = StudioBrowserProfile.Place(latitude: 41.8781, longitude: -87.6298, accuracy: 30, label: "Chicago")
        session.setBrowserProfile(StudioBrowserProfile(location: .place(chicago), clipboardText: "SAVE20"))
        _ = await idle()
        let located = await text("""
            const p = await new Promise((resolve, reject) => navigator.geolocation.getCurrentPosition(resolve, reject));
            await navigator.clipboard.writeText('private text');
            return p.coords.latitude + ',' + p.coords.longitude + ' ' + await navigator.clipboard.readText();
            """)
        studioCheck("REQ-008 the scenario's place and clipboard reach the page", located == "41.8781,-87.6298 private text", located ?? "nil")
        _ = await studioWaitUntil(5) { session.dependencies.contains { $0.id == "browser:clipboard" } }
        studioCheck("REQ-008 the page's uses are listed as browser dependencies of the session",
              session.dependencies.contains { $0.id == "browser:geolocation" && $0.mode == .simulated && $0.note.contains("Chicago") }
              && session.dependencies.contains { $0.id == "browser:clipboard" }, session.dependencies.map(\.id).joined(separator: ", "))
        studioCheck("REQ-008 a clipboard write is shown in Studio without its contents",
              session.events.contains { $0.kind == .browser && $0.detail == "clipboard: write (12 chars)" }
              && !session.events.contains { $0.detail.contains("private text") })
        studioCheck("REQ-008 the browser settings stay with the scenario", session.scenario.browser?.location == .place(chicago))
    }

    func checkKeptCookiesAndStorage() async {
        // The consent banner comes back after every restore until its answer is kept.
        watchdog.reached("REQ-008 kept cookies and storage survive Reset")
        bannerShown = await text("return String(document.querySelector('.consent') !== null);")
        await clickElement(".accept")
        for _ in 0..<100 {
            if await text("return String(document.querySelector('.consent') === null);") == "true" { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let host = session.appURL?.host ?? "127.0.0.1"
        cookieStore = session.webView.configuration.websiteDataStore.httpCookieStore
        if let serverCookie = HTTPCookie(properties: [.name: "prefs", .value: "compact", .domain: host, .path: "/",
                                                      .expires: Date().addingTimeInterval(86_400), HTTPCookiePropertyKey("HttpOnly"): "TRUE"]) {
            await cookieStore.setCookie(serverCookie)
        }
        session.keptData.keepBrowserData()
        _ = await idle()
        let kept = session.spec.keptBrowserData
        studioCheck("REQ-008 the page's cookies, httpOnly ones too, and its localStorage are kept",
              kept?.cookies.map(\.name).sorted() == ["cookie_consent", "prefs"] && kept?.cookies.first { $0.name == "prefs" }?.httpOnly == true
              && kept?.localStorage.map(\.key) == ["consent"], "\(kept?.cookies.map(\.name) ?? []) \(kept?.localStorage.map(\.key) ?? [])")
        studioCheck("REQ-008 confidential entries are not kept and are listed",
              session.keptData.keptSkipped.contains { $0.hasPrefix("cookie session_id ") } && session.keptData.keptSkipped.contains { $0.hasPrefix("localStorage auth-token ") },
              session.keptData.keptSkipped.joined(separator: " | "))
        _ = await studioWaitUntil(3) { environmentFile().contains("cookie_consent") }
        let file = environmentFile()
        studioCheck("REQ-008 the kept data is in environment.json, without the confidential values",
              file.contains("cookie_consent") && file.contains("\"consent\"") && !file.contains(keepSessionID) && !file.contains("eyJhbGciOiJIUzI1NiJ9"))
    }

    func checkKeptDataReturnsAfterReset() async {
        session.reset()
        _ = await idle()
        // Cookie names and one comparison only: test output never holds cookie values.
        let afterReset = await text("""
            const names = document.cookie.split('; ').map(c => c.split('=')[0]).filter(Boolean).sort().join(',');
            return [String(document.querySelector('.consent') === null), String(window.consentAtStart),
                    String(document.cookie.split('; ').includes('cookie_consent=accepted')), names].join(' ');
            """)
        studioCheck("REQ-008 the banner shown while nothing was kept is gone after Reset: the kept answer is there before the page's scripts",
              bannerShown == "true" && afterReset == "true yes true cookie_consent", afterReset ?? "nil")
        let restored = await cookieStore.allCookies()
        studioCheck("REQ-008 a kept httpOnly cookie is set again", restored.contains { $0.name == "prefs" && $0.isHTTPOnly && $0.value == "compact" },
              restored.map(\.name).joined(separator: ","))
    }

    func checkKeptStorageOnReload() async {
        // Once per generation: a reload of the same generation keeps what the application changed; Reset writes it again.
        watchdog.reached("REQ-008 kept localStorage is written once per generation")
        _ = await text("localStorage.setItem('consent', 'later'); return 'ok';")
        session.reload()
        _ = await idle()
        let reloaded = await text("return String(window.consentAtStart);")
        session.reset()
        _ = await idle()
        let again = await text("return String(window.consentAtStart);")
        studioCheck("REQ-008 a reload in the same generation keeps what the application changed; Reset writes the kept entry again",
              reloaded == "later" && again == "yes", "\(reloaded ?? "nil") \(again ?? "nil")")
    }

    func checkKeptDataAcrossScenarios() async {
        // A scenario switch keeps them too; forgetting brings the question back.
        var other = session.scenario
        other.id = "keep-other"
        other.name = "Keep other"
        session.activate(other)
        _ = await idle()
        let switched = await text("return String(document.querySelector('.consent') === null);")
        studioCheck("REQ-008 kept data survives a scenario switch", switched == "true", switched ?? "nil")
        session.keptData.forgetKeptStorage("consent")
        session.reset()
        _ = await idle()
        let forgotten = await text("return String(document.querySelector('.consent') !== null);")
        studioCheck("REQ-008 a forgotten entry is no longer set again", switched == "true" && forgotten == "true"
              && session.spec.keptBrowserData?.localStorage.isEmpty != false
              && session.spec.keptBrowserData?.cookies.isEmpty == false, forgotten ?? "nil")
        session.keptData.forgetKeptBrowserData()
        let removed = await studioWaitUntil(3) { !environmentFile().contains("cookie_consent") }
        studioCheck("REQ-008 forgetting everything removes the kept data", session.spec.keptBrowserData == nil && removed
              && StudioStore.loadEnvironment(root)?.keptBrowserData == nil)
    }
}

/// BUG-103 in a real session: a page that loads Stripe.js opens, the SDK is listed as a simulated dependency (not an unsupported
/// one, so the session is not degraded), nothing is reported as a failure, and the scenario decides whether the card is declined.
@MainActor
func standInChecks(_ session: StudioSession, web: URL, text: (String) async -> String?, idle: () async -> Bool) async {
    watchdog.reached("BUG-103 stand-ins in a session")
    try? sdkHTML.write(to: web.appendingPathComponent("sdk.html"), atomically: true, encoding: .utf8)
    var pay = session.scenario
    pay.id = "sdk"
    pay.name = "SDK"
    pay.kind = .populated
    pay.route = "/sdk.html"
    pay.steps = []
    session.activate(pay)
    _ = await idle()
    _ = await studioWaitUntil(5) { session.dependencies.contains { $0.id == "sdk:stripe" } }
    let paid = await text("""
        const stripe = await window.stripeReady;
        const elements = stripe.elements({ clientSecret: 'pi_41_secret_x' });
        elements.create('payment').mount('#pay');
        const r = await stripe.confirmPayment({ elements, redirect: 'if_required', confirmParams: { return_url: location.origin + '/done' } });
        return (r.paymentIntent ? r.paymentIntent.status : r.error.code) + ' ' + (document.querySelector('[data-markview-standin]') ? 'shown' : 'missing');
        """)
    studioCheck("BUG-103 a page that loads Stripe.js opens in a session and its payment succeeds", paid == "succeeded shown", paid ?? "nil")
    studioCheck("BUG-103 the SDK is a simulated dependency, never an unsupported one",
          session.dependencies.contains { $0.id == "sdk:stripe" && $0.mode == .simulated && $0.note.contains("no card is charged") }
          && !session.dependencies.contains { $0.mode == .unsupported && $0.id.contains("stripe") },
          session.dependencies.map { "\($0.id)=\($0.mode.rawValue)" }.joined(separator: ", "))
    studioCheck("BUG-103 no blocked script and no error is logged for it, so Fix data has nothing to be asked about",
          !session.events.contains { ($0.kind == .blocked || $0.kind == .runtimeError) && $0.detail.contains("Stripe") }
          && session.events.contains { $0.kind == .standIn && $0.detail.hasPrefix("stripe:") },
          session.events.map { "\($0.kind.rawValue): \($0.detail.prefix(80))" }.joined(separator: " | "))

    var failing = pay
    failing.id = "sdk-error"
    failing.name = "SDK error"
    failing.kind = .error
    session.activate(failing)
    _ = await idle()
    let declined = await text("""
        const stripe = await window.stripeReady;
        const elements = stripe.elements({ clientSecret: 'pi_42_secret_x' });
        elements.create('payment').mount('#pay');
        const r = await stripe.confirmPayment({ elements, redirect: 'if_required', confirmParams: { return_url: location.origin + '/done' } });
        return r.paymentIntent ? r.paymentIntent.status : r.error.code;
        """)
    studioCheck("BUG-103 an error scenario declines the card", declined == "card_declined", declined ?? "nil")
}

/// A fresh checkout installs its local dependency before the actual development script starts.
@MainActor
func dependencyInstallChecks() async {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("studio-install-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root.appendingPathComponent("dep"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let port = studioFreePort()
    let package = """
    {"name":"studio-install-test","version":"1.0.0","scripts":{"dev":"node server.js"},"dependencies":{"local-dep":"file:dep"}}
    """
    try? package.write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try? "{\"name\":\"local-dep\",\"version\":\"1.0.0\"}".write(to: root.appendingPathComponent("dep/package.json"), atomically: true, encoding: .utf8)
    try? "require('http').createServer((q,s)=>s.end('installed')).listen(\(port), '127.0.0.1')".write(to: root.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "fresh", command: "npm run dev", ports: [port]))
    let finished = await studioWaitUntil(90) { session.state == .ready || session.state == .failed }
    studioCheck("fresh Node project installs dependencies and opens", finished && session.state == .ready
          && fm.fileExists(atPath: root.appendingPathComponent("node_modules/local-dep/package.json").path),
          "\(session.stateDetail) \(session.serverLog.suffix(400))")
    await session.close()
}
