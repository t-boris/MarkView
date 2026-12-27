import Foundation

/// When the automatic code analysis of a project may refresh after its files changed
/// (DEC-003 of automatic-code-architecture): a local rescan after 60 seconds of quiet, an
/// AI run at most once per 15 minutes, nothing while a run is active, nothing with the
/// switch off or above the size cap. Pure: timestamps in, a decision out. `ArchitectureStore`
/// keeps the clock and acts on the decision; the core package tests cover the decision table.
public struct AutoAnalysisScheduler: Equatable {
    /// Quiet time after the last change before anything runs.
    public static let quietPeriod: TimeInterval = 60
    /// Least time between two AI runs of one project; local rescans are not bound by it.
    public static let aiRunInterval: TimeInterval = 15 * 60
    /// The code of a project with more source files is analyzed only by the manual Refresh. Its part names and its map of
    /// applications are read for any size, when the project is opened.
    public static let maximumSourceFiles = 5000

    /// What to do now, as `decision(at:)` answers it.
    public enum Decision: Equatable {
        /// Nothing to do, and why (switch off, size cap, no change recorded).
        case nothing(reason: String)
        /// A run is active: decide again when it ends.
        case waitForRun
        /// The quiet period is not over: decide again at this date.
        case wait(until: Date)
        /// Rescan locally now; an AI run is allowed again at this date.
        case rescan(aiAllowedAt: Date)
        /// Rescan and, when the source changed, run the AI analysis.
        case analyze
    }

    /// The `xray.autoAnalyze` switch.
    public var enabled = true
    /// Source files counted by the last scan; nil before the first scan.
    public var sourceFileCount: Int? = nil
    /// Last change of the project's files that no AI run has handled yet.
    public var lastChange: Date? = nil
    /// When the last local rescan for `lastChange` started; nil before the first one.
    public var lastRescan: Date? = nil
    /// When the last AI run started; nil before the first one.
    public var lastAIRun: Date? = nil
    /// A scan or analysis is in progress.
    public var runActive = false

    /// When the things the decision depends on last happened; nil for what has not happened yet.
    public struct Times: Equatable {
        public var lastChange: Date?
        public var lastRescan: Date?
        public var lastAIRun: Date?

        /// A new project has none of them.
        public init(lastChange: Date? = nil, lastRescan: Date? = nil, lastAIRun: Date? = nil) {
            self.lastChange = lastChange
            self.lastRescan = lastRescan
            self.lastAIRun = lastAIRun
        }
    }

    /// The state the next decision is made from.
    public init(enabled: Bool = true, sourceFileCount: Int? = nil, times: Times = Times(), runActive: Bool = false) {
        self.enabled = enabled
        self.sourceFileCount = sourceFileCount
        self.lastChange = times.lastChange
        self.lastRescan = times.lastRescan
        self.lastAIRun = times.lastAIRun
        self.runActive = runActive
    }

    /// A run was requested while one was active (the X-Ray tab's scan at project open):
    /// record a change older than any quiet period, so the decision once the active run
    /// ends is to run at once.
    public mutating func requestRun() { lastChange = .distantPast }

    public static let switchOffReason = "Automatic analysis is off in Settings"

    /// Why nothing ran above the size cap; `CodeArchitecture.coverage` repeats it in the
    /// "What was understood" reasons (DEC-003).
    public static func sizeCapReason(_ count: Int) -> String {
        "Project has \(count) source files; automatic code analysis stops at \(maximumSourceFiles), use Refresh"
    }

    /// Whether a project of `count` source files is analyzed automatically.
    public static func exceedsSizeCap(_ count: Int) -> Bool { count > maximumSourceFiles }

    /// The decision at `now`, from the recorded changes and runs.
    public func decision(at now: Date) -> Decision {
        guard enabled else { return .nothing(reason: Self.switchOffReason) }
        if let count = sourceFileCount, Self.exceedsSizeCap(count) { return .nothing(reason: Self.sizeCapReason(count)) }
        guard let lastChange else { return .nothing(reason: "No change recorded") }
        if runActive { return .waitForRun }
        let quietUntil = lastChange.addingTimeInterval(Self.quietPeriod)
        if now < quietUntil { return .wait(until: quietUntil) }
        guard let lastAIRun else { return .analyze }
        let aiAllowedAt = lastAIRun.addingTimeInterval(Self.aiRunInterval)
        if now >= aiAllowedAt { return .analyze }
        // Within the interval: one local rescan per change, then wait for the AI slot.
        if let lastRescan, lastRescan >= lastChange { return .wait(until: aiAllowedAt) }
        return .rescan(aiAllowedAt: aiAllowedAt)
    }
}
