import AppKit
import MarkViewCore
import UserNotifications
import WebKit
import XCTest
@testable import MarkView

/// Where a tab's notifications would reach macOS: it keeps what the tab showed and took back, and says what the person did.
@MainActor private final class RecordingSiteNotifications: SiteNotifying {
    /// False stands for a person who turned MarkView's notifications off in System Settings.
    var allows = true
    private(set) var shown: [SiteNotification] = []
    private(set) var withdrawn: [String] = []
    private var listeners: [String: any SiteNotificationListener] = [:]

    func show(_ notification: SiteNotification, for listener: any SiteNotificationListener) async -> Bool {
        guard allows else { return false }
        shown.append(notification)
        listeners[notification.id] = listener
        return true
    }

    func withdraw(_ ids: [String]) { withdrawn += ids }

    func person(_ event: SiteNotificationEvent, on id: String) { listeners[id]?.siteNotification(id, was: event) }
}

/// The window of the tab, as far as a notification needs it: it is told to bring the tab to the front.
@MainActor private final class RecordingBrowserWindow: BrowserSessionHost {
    private(set) var broughtToFront = 0
    func browserSession(_ session: BrowserSession, openInNewTab url: URL, activate: Bool) {}
    func browserSession(_ session: BrowserSession, picked element: PickedElement, screenshot: URL?) {}
    func browserSession(_ session: BrowserSession, startWebApp target: WebAppTarget) {}
    func browserSessionShowTerminal(_ session: BrowserSession) {}
    func browserSessionBringToFront(_ session: BrowserSession) { broughtToFront += 1 }
}

/// A browser tab outside every screen with a page of `https://example.com`, and the answers kept in a store of the test's own.
@MainActor private final class NotifyingTab {
    static let page = URL(string: "https://example.com/app/")!
    let suite = "markview-notifications-" + UUID().uuidString
    let defaults: UserDefaults
    let center = RecordingSiteNotifications()
    let host = RecordingBrowserWindow()
    let session: BrowserSession
    let notifications: BrowserNotifications?
    let window = QAWebWindow(contentRect: NSRect(x: -30000, y: -30000, width: 900, height: 600), styleMask: [.borderless],
                             backing: .buffered, defer: false)

    /// `watched` false is a tab nobody watches (a QA player): it is given no notifications.
    init(watched: Bool = true) {
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        self.defaults = defaults
        notifications = watched ? BrowserNotifications(center: center, defaults: defaults) : nil
        session = BrowserSession(url: nil, dataStore: .nonPersistent(), host: host, prompts: NoPrompts(), notifications: notifications)
        window.isReleasedWhenClosed = false
        session.webView.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        window.contentView = session.webView
        window.orderBack(nil)
    }

    func close() {
        session.close()
        window.contentView = nil
        window.close()
        defaults.removePersistentDomain(forName: suite)
    }

    func spin(_ seconds: Double = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    /// Loads a new document at `url`; `script` runs while the page loads, as the site's own script does.
    func load(_ url: URL = NotifyingTab.page, script: String = "") {
        let title = "page-" + UUID().uuidString
        session.webView.loadHTMLString("<!doctype html><title>\(title)</title><script>window.events = []; \(script)</script><p>page</p>", baseURL: url)
        spin { !session.webView.isLoading && session.title == title }
        XCTAssertEqual(session.title, title, "the page loads")
    }

    /// Runs `body` as the page's own script and waits for what it returns.
    func page(_ body: String, in webView: WKWebView? = nil) -> Any? {
        var value: Any?
        var done = false
        (webView ?? session.webView).callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { result in
            if case .success(let answer) = result { value = answer } else if case .failure(let error) = result { value = "script error: \(error)" }
            done = true
        }
        spin { done }
        return value
    }

    func text(_ body: String) -> String { page(body) as? String ?? "" }
    func events() -> [String] { page("return window.events;") as? [String] ?? [] }

    /// Starts a request for the permission the way a site does, without waiting for the person.
    func ask() { _ = page("window.asked = null; Notification.requestPermission().then(function (s) { window.asked = s; }); return true;") }
    func asked() -> String? { page("return window.asked;") as? String }

    func allow() { SiteNotificationRules.set(.granted, for: "https://example.com", defaults) }
}

final class BrowserNotificationsHostTests: XCTestCase {
    /// BUG-190: a site asks, the tab puts the question to the person, and Allow holds for the site's pages from then on.
    @MainActor func testASiteAsksOnceAndAllowIsKeptForItsPages() throws {
        let tab = NotifyingTab()
        defer { tab.close() }
        let notifications = try XCTUnwrap(tab.notifications)
        tab.load()
        XCTAssertEqual(tab.text("return Notification.permission;"), "default", "a site the person was never asked about")

        tab.ask()
        tab.spin { notifications.question != nil }
        XCTAssertEqual(notifications.question?.name, "example.com", "the tab asks, and names the site")
        XCTAssertNil(tab.asked(), "the site waits for the person")

        notifications.answer(.granted)
        tab.spin { tab.asked() != nil }
        XCTAssertEqual(tab.asked(), "granted")
        XCTAssertNil(notifications.question, "the question is gone once answered")
        XCTAssertEqual(notifications.kept(forPageAt: NotifyingTab.page)?.answer, .granted, "the bell shows the site as allowed")

        // A new page of the site reads the answer while it loads, and asking again brings no question.
        tab.load(script: "window.atLoad = Notification.permission;")
        XCTAssertEqual(tab.text("return window.atLoad;"), "granted")
        tab.ask()
        tab.spin { tab.asked() != nil }
        XCTAssertEqual(tab.asked(), "granted")
        XCTAssertNil(notifications.question)
        XCTAssertEqual(tab.text("return (await navigator.permissions.query({ name: 'notifications' })).state;"), "granted",
                       "the Permissions interface gives the same answer")

        // The answer is the site's: a page of another site, and of another port of this one, has none.
        tab.load(try XCTUnwrap(URL(string: "https://other.example/")), script: "window.atLoad = Notification.permission;")
        XCTAssertEqual(tab.text("return window.atLoad;"), "default")
        tab.load(try XCTUnwrap(URL(string: "https://example.com:8443/")), script: "window.atLoad = Notification.permission;")
        XCTAssertEqual(tab.text("return window.atLoad;"), "default")
        XCTAssertNil(notifications.kept(forPageAt: URL(string: "https://example.com:8443/")), "and the bell is not shown for it")
    }

    /// Don't Allow is kept as well; closing the question keeps nothing, and the site may ask again.
    @MainActor func testARefusalIsKeptAndNotNowKeepsNothing() throws {
        let tab = NotifyingTab()
        defer { tab.close() }
        let notifications = try XCTUnwrap(tab.notifications)
        tab.load()

        tab.ask()
        tab.spin { notifications.question != nil }
        notifications.answer(nil)
        tab.spin { tab.asked() != nil }
        XCTAssertEqual(tab.asked(), "default", "not now is no answer")
        XCTAssertNil(notifications.kept(forPageAt: NotifyingTab.page))

        tab.ask()
        tab.spin { notifications.question != nil }
        XCTAssertNotNil(notifications.question, "so the site may ask again")
        notifications.answer(.denied)
        tab.spin { tab.asked() != nil }
        XCTAssertEqual(tab.asked(), "denied")

        _ = tab.page("var n = new Notification('Hello'); ['show', 'error'].forEach(function (t) { n.addEventListener(t, function () { window.events.push(t); }); }); return true;")
        tab.spin { !tab.events().isEmpty }
        XCTAssertEqual(tab.events(), ["error"], "a refused site's notification fails")
        XCTAssertTrue(tab.center.shown.isEmpty, "and nothing is shown")

        // The bell's commands: forgetting the answer makes the site unasked again, allowing it lets it show.
        notifications.keep(nil, for: "https://example.com")
        XCTAssertEqual(tab.text("return Notification.permission;"), "default")
        notifications.keep(.granted, for: "https://example.com")
        XCTAssertEqual(tab.text("return Notification.permission;"), "granted")
    }

    /// A question of a page goes with that page, and one a second tab asks goes when the first tab's answer settles it.
    @MainActor func testAQuestionEndsWithItsPageAndWithAnAnswerGivenElsewhere() throws {
        let tab = NotifyingTab()
        defer { tab.close() }
        let notifications = try XCTUnwrap(tab.notifications)
        tab.load()
        tab.ask()
        tab.spin { notifications.question != nil }
        XCTAssertNotNil(notifications.question)
        tab.load(try XCTUnwrap(URL(string: "https://other.example/")))
        XCTAssertNil(notifications.question, "another page loaded: the question of the page before it is gone")

        tab.load()
        tab.ask()
        tab.spin { notifications.question != nil }
        // The person answers in another tab of the same site.
        SiteNotificationRules.set(.granted, for: "https://example.com", tab.defaults)
        tab.spin { tab.asked() != nil }
        XCTAssertEqual(tab.asked(), "granted")
        XCTAssertNil(notifications.question)
    }

    /// An allowed site's notification reaches macOS with the site's name, and the page hears what the person did with it.
    @MainActor func testAnAllowedSiteShowsANotificationAndHearsWhatThePersonDid() throws {
        let tab = NotifyingTab()
        defer { tab.close() }
        tab.allow()
        tab.load()
        let listen = "['show', 'click', 'close', 'error'].forEach(function (t) { n.addEventListener(t, function () { window.events.push(name + ':' + t); }); });"
        func notify(_ name: String, _ options: String) {
            _ = tab.page("var name = '\(name)'; var n = window[name] = new Notification('Build finished', \(options)); \(listen) n.onclick = function () { window.events.push(name + ':onclick'); }; return true;")
        }

        notify("first", "{ body: '3 tests failed', data: { run: 7 } }")
        tab.spin { tab.events() == ["first:show"] }
        XCTAssertEqual(tab.events(), ["first:show"])
        let first = try XCTUnwrap(tab.center.shown.first)
        XCTAssertEqual([first.title, first.body, first.site], ["Build finished", "3 tests failed", "example.com"])
        XCTAssertFalse(first.silent)
        XCTAssertEqual(tab.text("return first.title + '|' + first.body + '|' + first.data.run;"), "Build finished|3 tests failed|7")

        // The person clicks it: the tab comes to the front, and the page hears the click and that the notification is gone.
        tab.center.person(.clicked, on: first.id)
        tab.spin { tab.events().count == 4 }
        XCTAssertEqual(tab.events(), ["first:show", "first:onclick", "first:click", "first:close"])
        XCTAssertEqual(tab.host.broughtToFront, 1)

        // A notification with a tag takes the place of the one on show with that tag; a silent one is silent.
        notify("second", "{ tag: 'build' }")
        tab.spin { tab.events().last == "second:show" }
        notify("third", "{ tag: 'build', silent: true }")
        tab.spin { Set(tab.events().suffix(2)) == ["third:show", "second:close"] }
        XCTAssertEqual(Set(tab.events().suffix(2)), ["third:show", "second:close"], "the one on show is closed for the page")
        XCTAssertEqual(tab.center.shown.count, 3)
        XCTAssertEqual(tab.center.shown[1].id, tab.center.shown[2].id, "the same place on the screen")
        XCTAssertNotEqual(tab.center.shown[0].id, tab.center.shown[1].id)
        XCTAssertTrue(tab.center.shown[2].silent)

        // The person dismisses it: the page hears `close` only, and the tab stays where it is.
        tab.center.person(.closed, on: tab.center.shown[2].id)
        tab.spin { tab.events().last == "third:close" }
        XCTAssertEqual(tab.events().last, "third:close")
        XCTAssertFalse(tab.events().contains("third:click"))
        XCTAssertEqual(tab.host.broughtToFront, 1)

        // The page closes its own notification: macOS takes it back.
        notify("fourth", "{}")
        tab.spin { tab.events().last == "fourth:show" }
        let fourth = try XCTUnwrap(tab.center.shown.last)
        _ = tab.page("fourth.close(); return true;")
        tab.spin { tab.center.withdrawn.contains(fourth.id) && tab.events().last == "fourth:close" }
        XCTAssertTrue(tab.center.withdrawn.contains(fourth.id))
        XCTAssertEqual(tab.events().last, "fourth:close")

        // A page written for phones shows through its service worker's registration.
        let sent = tab.text("await ServiceWorkerRegistration.prototype.showNotification.call(Object.create(ServiceWorkerRegistration.prototype), 'New message', { body: 'from a registration' }); return 'sent';")
        XCTAssertEqual(sent, "sent")
        XCTAssertEqual(tab.center.shown.last?.body, "from a registration")

        // The tab closes: what it still shows leaves the screen.
        let last = try XCTUnwrap(tab.center.shown.last)
        tab.session.close()
        XCTAssertTrue(tab.center.withdrawn.contains(last.id))
    }

    /// A tab behind another tab has no window, and that is when a site has something to say: its page still reads the answer
    /// and its notification is shown.
    @MainActor func testATabBehindAnotherStillNotifies() throws {
        let tab = NotifyingTab()
        defer { tab.close() }
        tab.allow()
        tab.load()
        tab.window.contentView = nil
        XCTAssertNil(tab.session.webView.window)
        XCTAssertEqual(tab.text("return Notification.permission;"), "granted")
        _ = tab.page("setTimeout(function () { new Notification('While you were away', { body: 'One new message' }); }, 50); return true;")
        tab.spin { !tab.center.shown.isEmpty }
        XCTAssertEqual(tab.center.shown.first?.title, "While you were away")
        tab.center.person(.clicked, on: try XCTUnwrap(tab.center.shown.first).id)
        XCTAssertEqual(tab.host.broughtToFront, 1, "a click brings the tab back")
    }

    /// The person turned MarkView's notifications off in System Settings: the page hears an error and the tab says why.
    @MainActor func testMacOSRefusingIsSaidInTheTab() throws {
        let tab = NotifyingTab()
        defer { tab.close() }
        let notifications = try XCTUnwrap(tab.notifications)
        tab.allow()
        tab.center.allows = false
        tab.load()
        _ = tab.page("var n = new Notification('Hello'); ['show', 'error'].forEach(function (t) { n.addEventListener(t, function () { window.events.push(t); }); }); return true;")
        tab.spin { !tab.events().isEmpty }
        XCTAssertEqual(tab.events(), ["error"])
        XCTAssertTrue(notifications.blockedBySystem)

        tab.center.allows = true
        _ = tab.page("new Notification('Again').onshow = function () { window.events.push('show'); }; return true;")
        tab.spin { tab.events().count == 2 }
        XCTAssertEqual(tab.events(), ["error", "show"])
        XCTAssertFalse(notifications.blockedBySystem, "the note goes once a notification is shown")
    }

    /// Only the page of a tab is asked about, and only while a person may be there: a frame inside it and a page an agent
    /// drives get no question; a frame that is no site is refused.
    @MainActor func testAFrameAndAnAgentDrivenPageBringNoQuestion() throws {
        let tab = NotifyingTab()
        defer { tab.close() }
        let notifications = try XCTUnwrap(tab.notifications)
        tab.load()
        let frame = """
        return await new Promise(function (resolve) {
          window.addEventListener('message', function (e) { if (typeof e.data === 'string' && e.data.indexOf('answer:') === 0) resolve(e.data.slice(7)); });
          var f = document.createElement('iframe');
          f.SOURCE = '<script>Notification.requestPermission().then(function (s) { parent.postMessage("answer:" + Notification.permission + "/" + s, "*"); });<\\/script>';
          document.body.appendChild(f);
        });
        """
        XCTAssertEqual(tab.text(frame.replacingOccurrences(of: "f.SOURCE", with: "f.srcdoc")), "default/default", "a frame of the site itself")
        XCTAssertNil(notifications.question)
        let opaque = frame.replacingOccurrences(of: "f.SOURCE = '", with: "f.src = 'data:text/html,")
        XCTAssertEqual(tab.text(opaque), "denied/denied", "a frame that belongs to no site")
        XCTAssertNil(notifications.question)

        tab.session.beginAutomation(background: false)
        tab.ask()
        tab.spin { tab.asked() != nil }
        tab.session.endAutomation(background: false)
        XCTAssertEqual(tab.asked(), "default", "an agent's page is answered at once")
        XCTAssertNil(notifications.question, "and nobody is asked")

        // The answer the person gave before still holds for a page an agent drives.
        tab.allow()
        tab.session.beginAutomation(background: false)
        XCTAssertEqual(tab.text("return Notification.permission;"), "granted")
        tab.session.endAutomation(background: false)
    }

    /// A window the page opened (a sign-in, a call) runs the tab's scripts: its page has the site's answer too, and its
    /// notification is the tab's.
    @MainActor func testAPopupOfThePageHasTheSitesAnswer() throws {
        let tab = NotifyingTab()
        defer { tab.close() }
        tab.allow()
        tab.load()
        // Opened while an agent drives the tab, the popup stays hidden (DEC-002), so the test shows no window.
        tab.session.beginAutomation(background: false)
        _ = tab.page("window.child = window.open('about:blank', 'child', 'width=320,height=320'); return true;")
        tab.spin { tab.session.openPopupCount == 1 }
        tab.session.endAutomation(background: false)
        let popup = try XCTUnwrap(tab.session.pendingPopups.last.flatMap { tab.session.livePopup(id: $0.id) })
        XCTAssertFalse(popup.isVisible)
        XCTAssertEqual(tab.page("return Notification.permission;", in: popup.webView) as? String, "granted")
        _ = tab.page("new Notification('From the popup'); return true;", in: popup.webView)
        tab.spin { !tab.center.shown.isEmpty }
        XCTAssertEqual(tab.center.shown.last?.title, "From the popup")
        XCTAssertEqual(tab.center.shown.last?.site, "example.com")
    }

    /// A tab nobody watches is given no notifications: its pages get WebKit's own refusal, which was every tab's answer before
    /// the fix (the cause of BUG-190).
    @MainActor func testATabNobodyWatchesKeepsWebKitsRefusal() {
        let tab = NotifyingTab(watched: false)
        defer { tab.close() }
        tab.load()
        tab.ask()
        tab.spin { tab.asked() != nil }
        XCTAssertEqual(tab.asked(), "denied")
        XCTAssertTrue(tab.center.shown.isEmpty)
    }

    /// The rules that name a site, and where a clicked notification of a page goes.
    @MainActor func testSitesAndTheNotificationRoute() {
        XCTAssertEqual(SiteNotificationRules.site(of: URL(string: "https://Mail.Example.com/inbox?x=1")), "https://mail.example.com")
        XCTAssertEqual(SiteNotificationRules.site(of: URL(string: "https://example.com:443/")), "https://example.com")
        XCTAssertEqual(SiteNotificationRules.site(of: URL(string: "http://localhost:3000/")), "http://localhost:3000")
        XCTAssertNil(SiteNotificationRules.site(of: URL(string: "http://example.com/")), "plain http outside this machine")
        XCTAssertNil(SiteNotificationRules.site(of: URL(fileURLWithPath: "/tmp/page.html")))
        XCTAssertEqual(SiteNotificationRules.name(of: "http://localhost:3000"), "localhost:3000")
        XCTAssertEqual(ProjectOperationNotificationRouter.destination(for: [SystemSiteNotifications.idKey: "site-1"]), .site(id: "site-1"))
        // With MarkView in front a page's notification is still shown, and it stays in Notification Center afterwards.
        XCTAssertEqual(ProjectOperationNotificationRouter.presentation(for: [SystemSiteNotifications.idKey: "site-1"]), [.banner, .list, .sound])
        XCTAssertEqual(ProjectOperationNotificationRouter.presentation(for: ["cockpitRoot": "/project"]), [.banner, .sound])
        XCTAssertEqual(ProjectOperationNotificationRouter.presentation(for: ["projectOperationRoot": "/project", "projectOperationID": "build"]), [])
    }
}

extension EditorHostTests {
    /// A window's browser tabs can show notifications, and a clicked notification of a tab behind another brings its tab back.
    @MainActor func testAWindowsTabComesToTheFrontForItsNotification() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-notify-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let first = window.browser.open(nil)
        _ = window.browser.open(nil)
        XCTAssertNotNil(first.notifications, "a tab of a window is given notifications")
        XCTAssertEqual(window.tabs.activeTabIndex, 1)
        window.chrome.showCenter = false
        window.layout.workspaceArea = .work

        first.bringToFront(pageIn: first.webView)
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
        XCTAssertEqual(window.layout.workspaceArea, .files)
        XCTAssertTrue(window.chrome.showCenter)
    }
}
