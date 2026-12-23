import Foundation

/// The values a session publishes: what the views show of events, requests, turns and comparisons.
extension StudioSession {
    enum Mode: String { case interact, select, record }

    struct EventRecord: Identifiable, Hashable {
        let id = UUID()
        var kind: StudioBridge.Event.Kind
        var detail: String
        var generation: Int
        var date = Date()
        /// The scenario the page showed when the event arrived: a row of an earlier page keeps its Fix while the scenario is the same.
        var scenarioID = ""
    }

    struct RequestRecord: Identifiable, Hashable {
        let id = UUID()
        var method: String
        var url: String
        var contract: String
        /// simulated, allowed, preparing, unresolved, unsupported
        var outcome: String
        var status: Int?
        /// "page", or "server" for a request the development server made through a simulated connection (REQ-007).
        var transport = "page"
        var date = Date()
    }

    /// A question or change request the assistant is working on: shown at the end of the conversation from the moment
    /// it is sent until its turn is in the history, or the work fails or is cancelled.
    struct PendingTurn: Equatable {
        var kind: StudioOperation.Kind
        var request: String
        /// The selected element as the turn will record it (tag and source file).
        var element: String
        /// The images sent with the request, as project-relative paths; filled once they are saved.
        var attachments: [String] = []
        var started = Date()
    }

    struct Comparison: Identifiable {
        let id = UUID()
        var before: StudioCapture
        var after: StudioCapture
        var diffFile: URL?
        var changedRatio: Double?
        var changedBounds: CGRect?
        /// Why the two captures are not comparable; empty when they are.
        var reasons: [String]
    }

    /// What the background screen work is doing now, for its banner.
    struct ScreenWork: Equatable {
        var text: String
        var done = 0
        var total = 0
    }
}
