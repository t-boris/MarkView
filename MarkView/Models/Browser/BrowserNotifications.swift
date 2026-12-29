import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The notifications of one tab's pages (BUG-190). It answers the page side (`BrowserNotificationScript`): what the permission is,
/// a request for it, a notification to show and one to close. A request the person has not answered for the site becomes a
/// question in the tab; an allowed site's notification is shown (`SiteNotifying`), and what the person did with it goes back
/// to the page. Everything is decided by the origin WebKit reports for the frame, never by what the page says about itself.
@MainActor
final class BrowserNotifications: NSObject, ObservableObject, WKScriptMessageHandlerWithReply, SiteNotificationListener {
    static let handlerName = "markviewNotifications"
    /// How many notifications of a tab stay on show; an older one is taken back when a page shows more.
    static let limit = 50

    /// A site asked whether it may show notifications, and the person has not answered yet.
    struct Question: Equatable {
        let site: String
        var name: String { SiteNotificationRules.name(of: site) }
    }

    @Published private(set) var question: Question?
    /// macOS did not let MarkView show an allowed site's notification; the tab says so until that changes or it is dismissed.
    @Published var blockedBySystem = false
    weak var session: BrowserSession?

    private struct Shown {
        let id: String
        /// The page's own name for the notification.
        let page: String
        weak var webView: WKWebView?
        let frame: WKFrameInfo
    }

    private let center: any SiteNotifying
    private let defaults: UserDefaults
    /// Keeps this tab's notifications apart from another tab's of the same site.
    private let tab = UUID().uuidString
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var shown: [Shown] = []
    private var isClosed = false
    private var answers: SettingsObserver?

    init(center: any SiteNotifying, defaults: UserDefaults = .standard) {
        self.center = center
        self.defaults = defaults
        super.init()
        answers = SettingsObserver([Setting.notificationAllowedSites.erased, Setting.notificationRefusedSites.erased], defaults: defaults) { [weak self] in
            MainActor.assumeIsolated { self?.answersChanged() }
        }
    }

    /// An answer was kept or forgotten, in this tab or in another: a question it settles goes, and the bell shows what holds now.
    private func answersChanged() {
        if let question, SiteNotificationRules.answer(for: question.site, defaults) != nil { settle() }
        objectWillChange.send()
    }

    // MARK: - The page side

    /// What `Notification.permission` is for a page of `origin`: the person's answer for its site, "default" while there is none.
    func permission(for origin: WKSecurityOrigin) -> String {
        guard let site = SiteNotificationRules.site(of: origin) else { return SiteNotificationRules.Answer.denied.rawValue }
        return SiteNotificationRules.answer(for: site, defaults)?.rawValue ?? "default"
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else {
            return (nil, "Not a notification message.")
        }
        switch kind {
        case "request":
            // The page reads the permission again once this returns, so the answer has one source.
            await request(from: message.frameInfo)
            return (nil, nil)
        case "show":
            return (await show(body, from: message), nil)
        case "close":
            close(page: body["id"] as? String ?? "", of: message.webView)
            return (nil, nil)
        default:
            return (nil, "Not a notification message.")
        }
    }

    /// Returns once the page may read its answer. Only the page of a tab is asked about: a frame inside it, and a page an agent
    /// is driving (nobody may be at the screen), keep what they have.
    private func request(from frame: WKFrameInfo) async {
        guard !isClosed, let site = SiteNotificationRules.site(of: frame.securityOrigin),
              SiteNotificationRules.answer(for: site, defaults) == nil,
              frame.isMainFrame, session?.isAutomating != true else { return }
        if let question, question.site != site { return }
        question = Question(site: site)
        await withCheckedContinuation { waiting.append($0) }
    }

    private func show(_ body: [String: Any], from message: WKScriptMessage) async -> Bool {
        let frame = message.frameInfo
        let page = Self.text(body["id"], limit: 120)
        guard !isClosed, !page.isEmpty, let site = SiteNotificationRules.site(of: frame.securityOrigin),
              SiteNotificationRules.answer(for: site, defaults) == .granted else { return false }
        let tag = Self.text(body["tag"], limit: 120)
        // A tag names one notification of a site in this tab: the next one with the tag takes the place of the one on show.
        let id = "site-\(tab)-" + (tag.isEmpty ? page : "\(site)#\(tag)")
        let notification = SiteNotification(id: id, site: SiteNotificationRules.name(of: site), title: Self.text(body["title"], limit: 200),
                                            body: Self.text(body["body"], limit: 1000), silent: body["silent"] as? Bool ?? false)
        let wasShown = await center.show(notification, for: self)
        guard !isClosed else {
            if wasShown { center.withdraw([id]) }
            return false
        }
        blockedBySystem = !wasShown
        guard wasShown else { return false }
        if let index = shown.firstIndex(where: { $0.id == id }) { tell(shown.remove(at: index), "close") }
        shown.append(Shown(id: id, page: page, webView: message.webView, frame: frame))
        if shown.count > Self.limit {
            let oldest = shown.removeFirst()
            center.withdraw([oldest.id])
            tell(oldest, "close")
        }
        return true
    }

    private func close(page: String, of webView: WKWebView?) {
        guard let index = shown.firstIndex(where: { $0.page == page && $0.webView === webView }) else { return }
        center.withdraw([shown.remove(at: index).id])
    }

    /// Fires `type` on the page's own object of a notification. A page that has gone since has no such object, and nothing happens.
    private func tell(_ notification: Shown, _ type: String) {
        notification.webView?.callAsyncJavaScript("return window.__mvNotificationEvent ? window.__mvNotificationEvent(id, type) : false;",
                                                  arguments: ["id": notification.page, "type": type],
                                                  in: notification.frame, in: .page, completionHandler: nil)
    }

    private static func text(_ value: Any?, limit: Int) -> String {
        String((value as? String ?? "").prefix(limit))
    }

    // MARK: - The person

    /// The person's answer to the question: allow, refuse, or (nil) not now, which keeps nothing and lets the site ask again.
    func answer(_ answer: SiteNotificationRules.Answer?) {
        guard let question else { return }
        if let answer { SiteNotificationRules.set(answer, for: question.site, defaults) }
        settle()
    }

    /// The answer kept for the site of the page at `url`, for the tab's bell.
    func kept(forPageAt url: URL?) -> (site: String, answer: SiteNotificationRules.Answer)? {
        guard let site = SiteNotificationRules.site(of: url), let answer = SiteNotificationRules.answer(for: site, defaults) else { return nil }
        return (site, answer)
    }

    /// The person changed the answer for `site` from the bell; nil forgets it.
    func keep(_ answer: SiteNotificationRules.Answer?, for site: String) {
        SiteNotificationRules.set(answer, for: site, defaults)
        if answer != .granted { blockedBySystem = false }
    }

    func siteNotification(_ id: String, was event: SiteNotificationEvent) {
        guard let index = shown.firstIndex(where: { $0.id == id }) else { return }
        let notification = shown.remove(at: index)
        if event == .clicked {
            session?.bringToFront(pageIn: notification.webView)
            tell(notification, "click")
        }
        // macOS takes a clicked notification away, as it does a dismissed one.
        tell(notification, "close")
    }

    // MARK: - The tab

    /// Another page loaded in the tab: the question of the page before it goes with that page.
    func pageChanged() { settle() }

    /// The tab is closing: nothing waits for an answer any more, and its notifications leave the screen.
    func close() {
        isClosed = true
        settle()
        center.withdraw(shown.map(\.id))
        shown = []
    }

    private func settle() {
        question = nil
        let asked = waiting
        waiting = []
        for continuation in asked { continuation.resume() }
    }
}
