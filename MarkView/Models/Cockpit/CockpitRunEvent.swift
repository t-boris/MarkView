import Foundation

/// One thing that happened in a run, for its timeline.
struct CockpitRunEvent: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case started, stepStarted, stepPassed, stepFailed, report, question, bug, fix, refusal, limit, paused, resumed, stopped, finished, recovered, revised, substituted, switched, note, managed
    }
    var at: Date
    var kind: Kind
    /// The step it belongs to (`CockpitStep.id.uuidString`), or nil for the run as a whole.
    var stepID: String?
    var text: String

    /// A run keeps its latest events, and each is a line, not a document.
    static let capacity = 1_000
    static let textLimit = 300

    static func appending(_ event: CockpitRunEvent, to events: [CockpitRunEvent]) -> [CockpitRunEvent] {
        var event = event
        if event.text.count > textLimit { event.text = String(event.text.prefix(textLimit - 1)) + "…" }
        let next = events + [event]
        return next.count > capacity ? Array(next.suffix(capacity)) : next
    }
}
