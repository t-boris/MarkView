import UserNotifications
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Which sites may show notifications (BUG-190): the person's answer for a site, kept for the whole app as cookies and saved
/// passwords are. A site is a scheme, a host and a port, so a development server on another port is asked about separately.
enum SiteNotificationRules {
    enum Answer: String { case granted, denied }

    /// The site of a page: `https://mail.example.com`, `http://localhost:3000`. nil for what is no site (a file, an opaque
    /// origin) and for a page notifications are not for (plain http outside this machine).
    static func site(scheme: String, host: String, port: Int?) -> String? {
        let scheme = scheme.lowercased(), host = host.lowercased()
        guard !host.isEmpty, BrowserAddress.isSecurePage(scheme: scheme, host: host) else { return nil }
        let ownPort = scheme == "https" ? 443 : 80
        guard let port, port > 0, port != ownPort else { return "\(scheme)://\(host)" }
        return "\(scheme)://\(host):\(port)"
    }

    @MainActor
    static func site(of origin: WKSecurityOrigin) -> String? {
        site(scheme: origin.protocol, host: origin.host, port: origin.port)
    }

    static func site(of url: URL?) -> String? {
        guard let url, let scheme = url.scheme, let host = url.host else { return nil }
        return site(scheme: scheme, host: host, port: url.port)
    }

    /// What a site is called in the question and under its notifications: the host, with its port when it has one.
    static func name(of site: String) -> String {
        site.range(of: "://").map { String(site[$0.upperBound...]) } ?? site
    }

    static func answer(for site: String, _ defaults: UserDefaults = .standard) -> Answer? {
        let settings = Settings(defaults)
        if settings.value(Setting.notificationAllowedSites).contains(site) { return .granted }
        return settings.value(Setting.notificationRefusedSites).contains(site) ? .denied : nil
    }

    /// Remembers the person's answer for `site`; nil forgets it, so the site may ask again.
    static func set(_ answer: Answer?, for site: String, _ defaults: UserDefaults = .standard) {
        let settings = Settings(defaults)
        for (key, kept) in [(Setting.notificationAllowedSites, Answer.granted), (Setting.notificationRefusedSites, Answer.denied)] {
            var sites = Set(settings.value(key))
            let changed = answer == kept ? sites.insert(site).inserted : sites.remove(site) != nil
            if changed { settings.set(sites.sorted(), for: key) }
        }
    }
}

/// A page's notification as macOS shows it.
struct SiteNotification: Equatable {
    /// Its name among the notifications on show: a later one of the same id takes the place of the earlier.
    var id: String
    /// The site's name, shown under the title: a page cannot pass for MarkView or for another site.
    var site: String
    var title: String
    var body: String
    var silent: Bool
}

enum SiteNotificationEvent { case clicked, closed }

/// Whoever showed a notification hears what the person did with it.
@MainActor
protocol SiteNotificationListener: AnyObject {
    func siteNotification(_ id: String, was event: SiteNotificationEvent)
}

/// Where the notifications of pages are shown. The app's place is macOS (`SystemSiteNotifications`); a tab nobody watches (a QA
/// player) has none, and its pages are refused as before.
@MainActor
protocol SiteNotifying: AnyObject {
    /// Shows `notification`. False when it could not be shown: macOS does not let MarkView show notifications.
    func show(_ notification: SiteNotification, for listener: any SiteNotificationListener) async -> Bool
    /// Takes notifications back: the page closed them, or their tab is gone.
    func withdraw(_ ids: [String])
}

/// Page notifications as macOS notifications. A click and a dismissal come back through the app's one notification delegate
/// (`ProjectOperationNotificationRouter`), which calls `answered`.
@MainActor
final class SystemSiteNotifications: SiteNotifying {
    static let shared = SystemSiteNotifications()
    /// The key of the notification's id in a macOS notification's `userInfo`.
    nonisolated static let idKey = "siteNotification"
    private static let category = "site-notification"

    private struct Listener { weak var value: (any SiteNotificationListener)? }
    private var listeners: [String: Listener] = [:]
    private var categoryRegistered = false

    func show(_ notification: SiteNotification, for listener: any SiteNotificationListener) async -> Bool {
        let center = UNUserNotificationCenter.current()
        // The first notification asks macOS for MarkView's own permission; the person's answer there is final.
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        if !categoryRegistered {
            // With the dismiss action macOS tells the app that a notification was closed, and the page hears `close`.
            center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [], intentIdentifiers: [],
                                                                     options: .customDismissAction)])
            categoryRegistered = true
        }
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.subtitle = notification.site
        content.body = notification.body
        content.sound = notification.silent ? nil : .default
        content.categoryIdentifier = Self.category
        content.userInfo = [Self.idKey: notification.id]
        do {
            try await center.add(UNNotificationRequest(identifier: notification.id, content: content, trigger: nil))
        } catch {
            AppLog.browser.error("A page notification could not be shown: \(error.localizedDescription)")
            return false
        }
        listeners[notification.id] = Listener(value: listener)
        return true
    }

    func withdraw(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        for id in ids { listeners[id] = nil }
    }

    /// The person clicked the notification `id`, or dismissed it.
    func answered(_ id: String, dismissed: Bool) {
        listeners.removeValue(forKey: id)?.value?.siteNotification(id, was: dismissed ? .closed : .clicked)
    }
}
