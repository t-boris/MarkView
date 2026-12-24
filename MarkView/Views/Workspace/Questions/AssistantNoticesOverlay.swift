import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The notices of a window's project over its panes: cards at the top right while there is something to answer or something just
/// happened, and the whole list when the bell is pressed.
struct AssistantNoticesOverlay: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var chrome: WindowChrome
    @ObservedObject private var questions = AssistantQuestions.shared
    let project: String?
    let height: CGFloat

    /// Unsent answers, kept while the card moves between the stack and the list.
    @State private var drafts: [UUID: AssistantAnswerDraft] = [:]
    /// What the person put away under the bell, or what has been shown long enough.
    @State private var tucked: Set<String> = []
    @State private var openedAt = Date()

    private static let width: CGFloat = 372
    private static let stackLimit = 3
    /// How long the end of something stays on screen by itself.
    private static let newsSeconds: UInt64 = 12

    var body: some View {
        let notices = questions.inbox.list(for: project)
        Group {
            if chrome.showNotifications { list(notices) } else { stack(notices.filter(isShown)) }
        }
        .frame(width: Self.width)
        .padding(.top, 6).padding(.trailing, 12)
        .onReceive(NotificationCenter.default.publisher(for: .assistantQuestionsOpened)) { note in
            let asked = note.userInfo?[ProjectOperationNotificationRouter.assistantProject] as? String
            if asked == nil || asked == project { chrome.showNotifications = true }
        }
    }

    /// A question that is settled is news again, though it was put away while it waited.
    private func key(_ notice: AssistantNotice) -> String { "\(notice.id)/\(notice.needsAnswer)" }

    private func isShown(_ notice: AssistantNotice) -> Bool {
        !tucked.contains(key(notice)) && (notice.needsAnswer || notice.changedAt > openedAt)
    }

    // MARK: Cards

    private func stack(_ shown: [AssistantNotice]) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(shown.prefix(Self.stackLimit)) { notice in
                card(notice, listed: false)
                    .task(id: key(notice)) { await putAway(notice) }
            }
            if shown.count > Self.stackLimit {
                SmallButton(title: "\(shown.count - Self.stackLimit) more under the bell") { chrome.showNotifications = true }
            }
        }
        .animation(.easeOut(duration: 0.15), value: shown.map(key))
    }

    private func putAway(_ notice: AssistantNotice) async {
        if notice.needsAnswer { return }
        if case .itemsWait = notice.content { return }
        do { try await Task.sleep(nanoseconds: Self.newsSeconds * 1_000_000_000) } catch { return }
        tucked.insert(key(notice))
    }

    private func card(_ notice: AssistantNotice, listed: Bool) -> some View {
        AssistantNoticeCard(notice: notice, listed: listed,
                            draft: Binding(get: { drafts[notice.id] ?? AssistantAnswerDraft() }, set: { drafts[notice.id] = $0 }),
                            tuck: listed ? nil : { tucked.insert(key(notice)) }, openRun: openRun)
            .onChange(of: notice.needsAnswer) { waits in if !waits { drafts[notice.id] = nil } }
    }

    private func openRun(_ run: UUID) {
        chrome.showNotifications = false
        questions.inbox.notices.forEach { if case .itemsWait(_, run, _) = $0.content { tucked.insert(key($0)) } }
        guard let project else { return }
        NotificationCenter.default.post(name: .cockpitNoticeOpened, object: nil, userInfo: ["cockpitRoot": project, "cockpitRunID": run.uuidString])
    }

    // MARK: The list

    private func list(_ notices: [AssistantNotice]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Notifications").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright)
                Spacer()
                Text(AssistantNoticeText.toAnswer(notices.filter(\.needsAnswer).count)).uiFont(size: 10).foregroundColor(palette.textDim)
            }
            if notices.isEmpty { empty } else { cards(notices) }
        }
        .padding(8)
        .background(palette.bgBanner)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        .onDisappear { tucked.formUnion(questions.inbox.list(for: project).filter { !$0.needsAnswer }.map(key)) }
        .onExitCommand { chrome.showNotifications = false }
    }

    private func cards(_ notices: [AssistantNotice]) -> some View {
        ScrollView {
            VStack(spacing: 8) { ForEach(notices) { card($0, listed: true) } }
        }
        .frame(maxHeight: max(160, height - 60)).fixedSize(horizontal: false, vertical: true)
    }

    private var empty: some View {
        VStack(spacing: 4) {
            Text("No notifications").uiFont(size: 12, weight: .semibold).foregroundColor(palette.text)
            Text("Questions from assistants and the end of long background work appear here.").uiFont(size: 11).foregroundColor(palette.textDim)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 28).padding(.horizontal, 10)
    }
}

/// The bell of the window's top bar with the number of questions that wait.
struct AssistantBell: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var chrome: WindowChrome
    @ObservedObject private var questions = AssistantQuestions.shared
    let project: String?
    let width: CGFloat

    var body: some View {
        let count = questions.inbox.list(for: project).filter(\.needsAnswer).count
        Button { chrome.showNotifications.toggle() } label: {
            Image(systemName: "bell").uiFont(size: 14)
                .foregroundColor(chrome.showNotifications ? palette.blue : palette.text)
                .frame(width: width, height: width)
                .background(chrome.showNotifications ? palette.bgActive : Color.clear)
                .overlay(alignment: .topTrailing) { if count > 0 { badge(count) } }
                .cornerRadius(6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Notifications: \(AssistantNoticeText.toAnswer(count))")
        .accessibilityLabel("Notifications")
        .accessibilityValue(AssistantNoticeText.toAnswer(count))
    }

    private func badge(_ count: Int) -> some View {
        Text("\(min(count, 99))").uiFont(size: 9, weight: .semibold).foregroundColor(.white)
            .padding(.horizontal, 3).frame(minWidth: 13, minHeight: 13)
            .background(Capsule().fill(palette.red)).padding(.top, 1)
    }
}
