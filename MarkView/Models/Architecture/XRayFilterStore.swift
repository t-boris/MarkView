import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The filters of the X-Ray: the importance rating and the person's own filters (a criterion rated over the project as the person
/// zooms in), the quick search ("Search with AI"), and the answers of "I need to understand": their state while the assistant works,
/// their ratings and sources, the notes the code viewer shows for a search, and what is saved from them. It owns that state; what is
/// shared with the rest of the X-Ray (the snapshot and where it is committed, the status line, the error, the project and the answer
/// cache) it asks of the host.
@MainActor
final class XRayFilterStore {
    unowned let host: ArchitectureHost

    init(host: ArchitectureHost) {
        self.host = host
    }

    /// Containers whose children are being rated for importance, and filters being searched.
    var rating: Set<String> = []
    /// The work this store starts (`AR-19`), one key per job: "rate:<filter>|<view>|<parent>", "search:<filter>" (the keyword search and
    /// the AI's confirmation), "ai-search:<filter>", "understand:<filter>" (an "I need to understand" answer), and the waits that
    /// show a streamed answer as it grows: "live-search:<filter>" and "live-ratings:<filter>". A new start of a key replaces the old
    /// one, deleting a filter ends its jobs, and `reset` (a project switch, the window's close) ends them all.
    let tasks = TaskBag()
    /// The importance ratings asked for as the map is zoomed run `CLICompletion.sideBySide` at a time; the rest wait their turn.
    let ratingSlots = SideBySide.Slots(limit: CLICompletion.sideBySide)

    // State of the "I need to understand" answers (`XRayFilterStore+Understanding.swift`).
    var understandingAnswers: [String: UnderstandingState] = [:]
    var understandingRatings: [String: [String: ImportanceRater.Rating]] = [:]
    var understandingTokens: [String: UUID] = [:]
    var understandingAttachmentFolders: [String: URL] = [:]
    var understandingInputAttachments: [String: [URL]] = [:]

    // State of the searches (`XRayFilterStore+AISearch.swift`, `+SearchAnswers.swift`).
    /// Code elements behind search queries ("Explain with AI — everything related"), by criterion.
    var searchSymbols: [String: XRaySearch.Symbol] = [:]
    /// What the AI said about the search as a whole, by filter id (shown in the details panel).
    var searchSummaries: [String: String] = [:]
    var searchAnswers: [String: SearchAnswer] = [:]
    var searchFocusPaths: Set<String> = []

    // Streamed answers, shown before they are complete (`XRayFilterStore+Live.swift`).
    var liveSearch: [String: String] = [:]
    var liveSearchPending: Set<String> = []
    var liveRatings: [String: String] = [:]
    var liveRatingsPending: Set<String> = []

    /// The window's one-off filter (`WorkspaceManager.setTemporaryFilter` hands it to every store of the window).
    var temporaryFilter: ImportanceRater.Filter?
    var allFilters: [ImportanceRater.Filter] { ImportanceRater.allFilters(temporary: temporaryFilter) }

    /// Tells the X-Ray to switch to this filter (a search started outside the X-Ray).
    private(set) var activateFilter: String?
    private var activateToken = 0

    /// A new workspace, or the window's close: answers, ratings and live text of the old one are dropped and their jobs stopped, and
    /// nothing of them is written after. The window's one-off filter, the code elements of a search and the filter to switch to belong
    /// to the window, not to the workspace, and stay.
    func reset() {
        clearUnderstandingAttachments()
        tasks.cancelAll()
        rating = []
        liveSearchPending = []
        liveRatingsPending = []
        liveRatings = [:]
        understandingTokens = [:]
        understandingAnswers = [:]
        understandingInputAttachments = [:]
        understandingRatings = [:]
        searchAnswers = [:]
        searchSummaries = [:]
        liveSearch = [:]
    }

    /// Show the filter `id` in the X-Ray (the next payload switches the overlay to it).
    func activate(filterId: String) {
        activateToken += 1
        activateFilter = "\(filterId)|\(activateToken)"
        host.bump()
    }

    /// Filters changed elsewhere (created in the code viewer); re-render.
    func filtersChanged() { host.bump() }

    /// Drop this project's ratings for a deleted filter.
    func forgetRatings(filterId: String, db: SemanticDatabase?) {
        clearUnderstandingAttachments(filterId: filterId)
        understandingTokens[filterId] = nil
        for kind in ["understand:", "search:", "ai-search:", "live-search:", "live-ratings:"] { tasks.cancel(key: kind + filterId) }
        rating.remove("search|" + filterId)
        understandingAnswers[filterId] = nil
        understandingInputAttachments[filterId] = nil
        understandingRatings[filterId] = nil
        searchAnswers[filterId] = nil
        searchSummaries[filterId] = nil
        liveSearch[filterId] = nil
        guard var next = host.snapshot, next.ratings[filterId] != nil else { host.bump(); return }
        next.ratings[filterId] = nil
        host.commit(next, db: db)
    }
}
