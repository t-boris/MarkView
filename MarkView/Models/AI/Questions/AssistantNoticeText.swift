import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The words of a notice, apart from how they are drawn.
enum AssistantNoticeText {
    enum Tone { case good, assumed, neutral, bad }

    /// How a settled notice ended: a label, the value beside it, and lines of explanation.
    struct Outcome: Equatable {
        let tone: Tone
        let label: String
        var value: String?
        var details: [String] = []
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static func kind(of notice: AssistantNotice) -> String {
        switch notice.content {
        case .question(let question):
            switch question.asker.kind {
            case .background: return question.draft.ownerOnly ? "background call" : "background call \u{00B7} no terminal"
            case .terminal: return "visible terminal"
            case .cockpitStep: return "Cockpit step \u{00B7} autopilot off"
            }
        case .ended: return "background call"
        case .itemsWait: return "run finished \u{00B7} autopilot on"
        }
    }

    /// Under a question that waits: what happens when nobody answers it.
    static func waiting(_ question: AssistantQuestion) -> [String] {
        let name = question.asker.name
        switch question.asker.kind {
        case .background where question.draft.ownerOnly:
            return ["Only you can decide \u{00B7} no recommendation \u{00B7} no time limit", "\(name) is paused until you answer or dismiss this question"]
        case .background:
            return ["Dismiss \u{2192} continues on the recommendation at once"]
        case .terminal, .cockpitStep:
            return ["Waits for your answer \u{00B7} no time limit",
                    "You can also answer in \(place(question.asker.kind)) \u{00B7} the first answer counts. Dismiss \u{2192} the asker receives \u{201C}no answer\u{201D}"]
        }
    }

    static func timer(_ deadline: Date, now: Date) -> String {
        let left = Int(max(0, deadline.timeIntervalSince(now)).rounded(.up))
        return "No answer in \(left / 60):\(String(format: "%02d", left % 60)) \u{2192} continues on the recommendation"
    }

    private static func place(_ kind: AssistantAsker.Kind) -> String { kind == .cockpitStep ? "the step\u{2019}s conversation" : "the terminal" }

    /// nil while the question waits.
    static func outcome(of question: AssistantQuestion) -> Outcome? {
        let name = question.asker.name
        switch question.state {
        case .pending: return nil
        case .answered(let text, let place):
            let where_ = place == .notification ? "the notification" : Self.place(question.asker.kind)
            return Outcome(tone: .good, label: "\u{2713} Answered in \(where_)", value: text,
                           details: ["Delivered to \(name) once \u{00B7} closed, no further answer is accepted"])
        case .assumed(let text, .waited(let seconds)):
            return Outcome(tone: .assumed, label: "Resolved without an answer", value: "Assumption taken: \(text)",
                           details: ["No answer in \(max(1, Int(seconds / 60))) min \u{00B7} \(name) continued on its own recommendation"])
        case .assumed(let text, .dismissed):
            return Outcome(tone: .assumed, label: "Resolved without an answer", value: "Assumption taken: \(text)",
                           details: ["Dismissed by you at \(time(question.settledAt ?? question.askedAt)) \u{00B7} \(name) continued at once on its own recommendation"])
        case .noAnswer:
            return Outcome(tone: .neutral, label: "Dismissed \u{00B7} no answer",
                           details: ["\(name) received an explicit \u{201C}no answer\u{201D} result and decides for itself how to proceed. "
                                     + "No recommendation was applied \u{00B7} can no longer be answered"])
        case .stale(let reason):
            return Outcome(tone: .neutral, label: "No longer relevant", value: reason,
                           details: ["Cannot be answered \u{00B7} no recommendation applied \u{00B7} nothing delivered to the asker"])
        }
    }

    static func outcome(of ending: AssistantNotice.Ending, assumptions: [String], at date: Date) -> Outcome {
        let taken = assumptions.map { "Assumption taken: \($0)" }
        switch ending {
        case .completed:
            let count = assumptions.count
            return Outcome(tone: .good, label: "\u{2713} Completed",
                           value: count == 0 ? nil : "\(count) \(count == 1 ? "assumption" : "assumptions") taken without an answer", details: taken)
        case .failed(let reason):
            return Outcome(tone: .bad, label: "\u{2715} Failed", value: "Reason: \(reason)", details: taken)
        case .cancelled:
            return Outcome(tone: .neutral, label: "\u{25A0} Cancelled", value: "Stopped at \(time(date)) \u{00B7} no result")
        }
    }

    static func itemsWait(_ count: Int) -> String { "Cockpit run finished \u{00B7} \(count) \(count == 1 ? "item waits" : "items wait") for you" }

    static func toAnswer(_ count: Int) -> String { count == 0 ? "nothing to answer" : "\(count) \(count == 1 ? "question" : "questions") to answer" }

    static func status(_ status: AssistantWorkStatus, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(status.startedAt) / 60)
        return "note \(time(status.notedAt)) \u{00B7} running \(minutes < 1 ? "less than a minute" : "\(minutes) min")"
    }
}
