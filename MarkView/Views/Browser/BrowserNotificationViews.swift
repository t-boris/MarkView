import SwiftUI

/// The bars of a tab about its pages' notifications (BUG-190): the question of a site that asked, and the note that macOS itself
/// does not let MarkView show any.
struct BrowserNotificationBars: View {
    @Environment(\.palette) var palette
    @ObservedObject var notifications: BrowserNotifications

    var body: some View {
        if let question = notifications.question { questionBar(question) }
        if notifications.blockedBySystem { blockedBar }
    }

    private func questionBar(_ question: BrowserNotifications.Question) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "bell.badge.fill").foregroundColor(palette.blue)
            Text("\(question.name) wants to show notifications.")
                .uiFont(size: 11).foregroundColor(palette.text).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Allow") { notifications.answer(.granted) }
            Button("Don't Allow") { notifications.answer(.denied) }
            Button { notifications.answer(nil) } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .help("Not now: the site may ask again")
                .accessibilityLabel("Not now")
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(palette.blue.opacity(0.12))
    }

    private var blockedBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "bell.slash.fill").foregroundColor(palette.orange)
            Text("macOS does not let MarkView show notifications. Turn them on for MarkView in System Settings › Notifications.")
                .uiFont(size: 11).foregroundColor(palette.text).lineLimit(2)
            Spacer()
            Button("Open Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
            }
            Button("Dismiss") { notifications.blockedBySystem = false }
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(palette.orange.opacity(0.14))
    }
}

/// The bell in a tab's toolbar, shown while the site of the page has the person's answer: what it is, and the commands to change it
/// or to forget it.
struct BrowserNotificationBell: View {
    @ObservedObject var notifications: BrowserNotifications
    let url: URL?

    var body: some View {
        if let kept = notifications.kept(forPageAt: url) {
            let name = SiteNotificationRules.name(of: kept.site)
            let allowed = kept.answer == .granted
            Menu {
                Text(allowed ? "\(name) may show notifications" : "\(name) may not show notifications")
                Divider()
                if allowed {
                    Button("Don't Allow Notifications") { notifications.keep(.denied, for: kept.site) }
                } else {
                    Button("Allow Notifications") { notifications.keep(.granted, for: kept.site) }
                }
                Button("Ask Next Time") { notifications.keep(nil, for: kept.site) }
            } label: {
                Image(systemName: allowed ? "bell.fill" : "bell.slash").uiFont(size: 12)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(allowed ? "\(name) may show notifications" : "\(name) may not show notifications")
            .accessibilityLabel("Notifications of this site")
        }
    }
}
