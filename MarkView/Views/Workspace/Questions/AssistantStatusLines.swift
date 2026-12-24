import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One line at the bottom of the window per background work that reports what it is doing: its latest note, replaced in place.
struct AssistantStatusLines: View {
    @Environment(\.palette) private var palette
    @ObservedObject private var questions = AssistantQuestions.shared
    let project: String?

    var body: some View {
        let statuses = questions.inbox.statuses(for: project)
        if !statuses.isEmpty {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 0) {
                    ForEach(statuses) { status in
                        Divider()
                        line(status, now: context.date)
                    }
                }
            }
            .background(palette.bgSidebar)
        }
    }

    private func line(_ status: AssistantWorkStatus, now: Date) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini)
            Text(verbatim: status.name).uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright).fixedSize()
            Text(verbatim: status.note).uiFont(size: 11).foregroundColor(palette.text).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            Text(AssistantNoticeText.status(status, now: now)).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize()
        }
        .padding(.horizontal, 12).frame(minHeight: 24)
        .accessibilityElement(children: .combine)
    }
}
