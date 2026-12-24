import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One notice: a question to answer, what became of one, the end of a background work, or a Cockpit run that left items.
struct AssistantNoticeCard: View {
    @Environment(\.palette) private var palette
    let notice: AssistantNotice
    /// In the list under the bell the card lies flat on the list's own background.
    var listed = false
    @Binding var draft: AssistantAnswerDraft
    /// Puts the card away under the bell; nil in the list.
    var tuck: (() -> Void)?
    let openRun: (UUID) -> Void
    private let questions = AssistantQuestions.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            content
        }
        .padding(.leading, 14).padding(.trailing, 11).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(listed ? palette.bgSidebar : palette.bgBanner)
        .overlay(alignment: .leading) { Rectangle().fill(edge).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(palette.border))
        .shadow(color: .black.opacity(listed ? 0 : 0.35), radius: listed ? 0 : 10, y: listed ? 0 : 5)
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: notice.name).uiFont(size: 12, weight: .semibold).foregroundColor(palette.textBright).lineLimit(1)
            Text(AssistantNoticeText.kind(of: notice)).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1).layoutPriority(-1)
            if notice.needsAnswer, notice.question?.draft.ownerOnly == true { ownerTag }
            Spacer(minLength: 4)
            Text(AssistantNoticeText.time(notice.date)).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize()
            if let tuck {
                Button(action: tuck) { Image(systemName: "xmark").uiFont(size: 8).foregroundColor(palette.textDim) }
                    .buttonStyle(.plain).help("Keep it under the bell").accessibilityLabel("Keep it under the bell")
            }
        }
    }

    private var ownerTag: some View {
        Text("ONLY YOU").uiFont(size: 8, weight: .medium).foregroundColor(palette.textBright).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(Capsule().stroke(palette.red.opacity(0.7)))
    }

    @ViewBuilder private var content: some View {
        switch notice.content {
        case .question(let question): questionBody(question)
        case .ended(let ending, let assumptions): outcomeView(AssistantNoticeText.outcome(of: ending, assumptions: assumptions, at: notice.date))
        case .itemsWait(let count, let run, let summary): itemsWait(count, run: run, summary: summary)
        }
    }

    @ViewBuilder private func questionBody(_ question: AssistantQuestion) -> some View {
        let outcome = AssistantNoticeText.outcome(of: question)
        // A question may be as long as its asker likes: the card scrolls it rather than growing past the window.
        ScrollView {
            Text(verbatim: question.draft.text).uiFont(size: 12).foregroundColor(outcome == nil ? palette.text : palette.textDim)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 150).fixedSize(horizontal: false, vertical: true)
        if let outcome {
            outcomeView(outcome)
        } else {
            AssistantAnswerForm(question: question, draft: $draft, send: { questions.answer(question.id, with: $0) },
                                dismiss: { questions.dismiss(question.id) })
            if let deadline = question.deadline { AssistantWaitLine(askedAt: question.askedAt, deadline: deadline) }
            ForEach(AssistantNoticeText.waiting(question), id: \.self) { footnote($0) }
        }
    }

    private func itemsWait(_ count: Int, run: UUID, summary: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AssistantNoticeText.itemsWait(count)).uiFont(size: 12, weight: .semibold).foregroundColor(palette.textBright)
            Text(verbatim: summary).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            SmallButton(title: "Open the run") { openRun(run) }
            footnote("Informational \u{00B7} nothing to answer here. A parked item is taken up by reopening the parked steps as a new plan.")
        }
    }

    private func outcomeView(_ outcome: AssistantNoticeText.Outcome) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(outcome.label.uppercased()).uiFont(size: 10, weight: .semibold).foregroundColor(color(outcome.tone))
            if let value = outcome.value {
                Text(verbatim: value).uiFont(size: 11).foregroundColor(palette.text).textSelection(.enabled)
                    .lineLimit(8).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(outcome.details.enumerated()), id: \.offset) { _, line in footnote(line) }
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(verbatim: text).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
    }

    private var edge: Color {
        switch notice.content {
        case .question(let question): return AssistantNoticeText.outcome(of: question).map { color($0.tone) } ?? palette.blue
        case .ended(let ending, let assumptions): return color(AssistantNoticeText.outcome(of: ending, assumptions: assumptions, at: notice.date).tone)
        case .itemsWait: return palette.orange
        }
    }

    private func color(_ tone: AssistantNoticeText.Tone) -> Color {
        switch tone {
        case .good: return palette.green
        case .assumed: return palette.orange
        case .neutral: return palette.textDim
        case .bad: return palette.red
        }
    }
}

/// How long a background question still waits.
private struct AssistantWaitLine: View {
    @Environment(\.palette) private var palette
    let askedAt: Date
    let deadline: Date
    private static let barWidth: CGFloat = 56

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 6) {
                Text(AssistantNoticeText.timer(deadline, now: context.date)).uiFont(size: 10).monospacedDigit().foregroundColor(palette.orange).fixedSize()
                Capsule().fill(palette.bgActive).frame(width: Self.barWidth, height: 3).overlay(alignment: .leading) {
                    Capsule().fill(palette.orange).frame(width: Self.barWidth * share(context.date), height: 3)
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func share(_ now: Date) -> Double {
        min(1, max(0, deadline.timeIntervalSince(now) / max(1, deadline.timeIntervalSince(askedAt))))
    }
}
