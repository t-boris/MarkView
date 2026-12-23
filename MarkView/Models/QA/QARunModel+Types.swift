import AppKit
import MarkViewCore

// End-to-End QA: what the state of a run on screen is made of.

extension QARunModel {
    enum Phase: Equatable {
        case idle
        case running
        case finished
    }

    /// How closely the screens are reviewed (DEC-021): not at all, once for the last screen of each step, or for every new screen.
    enum ReviewDepth: String, CaseIterable {
        case off
        case steps
        case screens

        var title: String {
            switch self {
            case .off: return "Not at all"
            case .steps: return "After each step"
            case .screens: return "Every new screen"
            }
        }
    }

    /// The page of one player of one branch in progress (`tile`).
    struct Player: Identifiable {
        let id: String
        let branch: String
        /// The player's id, or `setupPlayer` for the session that prepares data.
        let actor: String
        var name: String
        var address = ""
        var title = ""
        var picture: NSImage?
    }

    struct FeedItem: Identifiable {
        var id: Int
        /// Seconds from the start of the run.
        let time: Double
        let kind: QATimelineEntry.Kind
        let actor: String?
        let node: String?
        var text: String
        let picture: NSImage?
        /// The screen the picture is a thumbnail of, as the page was (PNG), and its number in the run (a finding's own screen has a negative one):
        /// the viewer shows it at full size.
        var screenshot: Data? = nil
        var screen = 0
        var finding: QAFinding? = nil
    }

    struct ReviewJob {
        var event: QAScreenEvent
        /// True for the screen a step ended on; false for a screen shown while the step was still being carried out.
        var endOfStep: Bool
        /// Seconds from the start of the run at which the screen was shown: where it is in the recording, whenever the review ends.
        var shownAt: Double
    }

    struct PendingScreen {
        var event: QAScreenEvent
        var shownAt: Double
    }

    /// The recording of one branch in progress: the latest picture of each of its players and the subtitle that is current.
    struct Recording {
        var writer: QAVideoWriter
        /// The players shown side by side in its frames.
        var slots: [String]
        var start: Date
        var pictures: [String: CGImage] = [:]
        var subtitle: String?
    }

    /// What a run is started from.
    struct Launch {
        var scenario: QAScenario
        var plan: QAExecutionPlan
        var gate: QAGate
        var root: URL
        var assistant: CLICompletion.Assistant? = nil
        /// The step to continue from, when the run is not started from the beginning.
        var startPoint: QAStartPoint? = nil
    }
}
