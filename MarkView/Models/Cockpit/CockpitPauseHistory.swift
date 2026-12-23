import Foundation

/// One time a run stopped for its owner: where in the journal it began, the steps it stopped on and the later lines that belong to it.
struct CockpitPauseEpisode {
    var startIndex: Int
    var pauseAt: Date
    var stepIDs: Set<String>
    var absorbedIndices: Set<Int>
}

/// Reads the pause episodes out of a run's journal.
struct CockpitPauseHistory {
    private static let continuedAfterFailureMarker = " The run goes on with step "
    private static let recoveryAttemptStartPrefixes = [
        "Prerequisite failed; attempting recovery (",
        "Final verification failed; attempting recovery ("
    ]
    private static let recoveryAttemptFailedPrefix = "Recovery attempt "

    private let run: CockpitRun
    private let events: [CockpitRunEvent]
    private var nonRecoveryFailureResults: [String: [CockpitRun.StepResult]] = [:]
    private var nonRecoveryStepFailedIndices: [String: [Int]] = [:]
    private var parallelGroupByStepID: [String: Int] = [:]

    init(run: CockpitRun, events: [CockpitRunEvent]) {
        self.run = run
        self.events = events
        for result in run.allResults where !result.passed && result.recoveryAttempt == nil {
            nonRecoveryFailureResults[result.stepID.uuidString, default: []].append(result)
        }
        for (index, event) in events.enumerated()
        where event.kind == .stepFailed && !event.text.hasPrefix(Self.recoveryAttemptFailedPrefix) {
            if let stepID = event.stepID {
                nonRecoveryStepFailedIndices[stepID, default: []].append(index)
            }
        }
        for (groupIndex, range) in run.plan.parallelGroups.enumerated() {
            for stepIndex in range where run.plan.steps.indices.contains(stepIndex) {
                parallelGroupByStepID[run.plan.steps[stepIndex].id.uuidString] = groupIndex
            }
        }
    }

    func episodes() -> [CockpitPauseEpisode] {
        var episodes: [CockpitPauseEpisode] = []
        var consumedIndices = Set<Int>()
        for index in events.indices where !consumedIndices.contains(index) {
            let event = events[index]
            if event.kind == .paused {
                episodes.append(episode(startingAt: index))
            } else if event.kind == .stepFailed, didStepFailedPauseRun(at: index) {
                let failure = failureEpisode(startingAt: index)
                consumedIndices.formUnion(failure.absorbedIndices)
                episodes.append(failure)
            }
        }
        return episodes
    }

    private func episode(startingAt index: Int) -> CockpitPauseEpisode {
        let event = events[index]
        return CockpitPauseEpisode(startIndex: index, pauseAt: event.at, stepIDs: event.stepID.map { [$0] } ?? [], absorbedIndices: [])
    }

    /// The episode a failed step opened, with the pause and the failures of its group that the same stop covers.
    private func failureEpisode(startingAt index: Int) -> CockpitPauseEpisode {
        var opened = episode(startingAt: index)
        for nextIndex in (index + 1)..<events.count {
            guard extend(&opened, with: nextIndex, startedBy: events[index]) else { break }
        }
        return opened
    }

    /// Looks at one later line of the journal; false when the episode ended before it.
    private func extend(_ episode: inout CockpitPauseEpisode, with index: Int, startedBy event: CockpitRunEvent) -> Bool {
        let next = events[index]
        switch next.kind {
        case .stepStarted, .resumed, .revised, .stopped, .recovered, .substituted, .finished:
            return false
        case .stepPassed:
            return !isSameStep(event.stepID, next.stepID)
        case .paused:
            guard pause(next, belongsTo: episode, startedBy: event) else { return false }
            episode.absorbedIndices.insert(index)
        case .stepFailed:
            guard let nextStepID = next.stepID,
                  !episode.stepIDs.contains(nextStepID),
                  isSameParallelGroup(event.stepID, nextStepID),
                  didStepFailedPauseRun(at: index) else { return false }
            episode.stepIDs.insert(nextStepID)
            episode.absorbedIndices.insert(index)
        default:
            break
        }
        return true
    }

    private func pause(_ pause: CockpitRunEvent, belongsTo episode: CockpitPauseEpisode, startedBy event: CockpitRunEvent) -> Bool {
        guard let failedStepID = event.stepID, let pausedStepID = pause.stepID else { return true }
        return pausedStepID == failedStepID
            || episode.stepIDs.contains(pausedStepID)
            || isSameParallelGroup(failedStepID, pausedStepID)
    }

    private func isSameParallelGroup(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs,
              let leftGroup = parallelGroupByStepID[lhs],
              let rightGroup = parallelGroupByStepID[rhs] else {
            return false
        }
        return leftGroup == rightGroup
    }

    private func isRecoveryAttemptStart(_ event: CockpitRunEvent) -> Bool {
        Self.recoveryAttemptStartPrefixes.contains { event.text.hasPrefix($0) }
    }

    private func isContinuedAfterFailure(at index: Int) -> Bool {
        let event = events[index]
        guard event.kind == .stepFailed else { return false }
        if event.text.contains(Self.continuedAfterFailureMarker) { return true }
        if event.text.hasPrefix(Self.recoveryAttemptFailedPrefix) || isRecoveryAttemptStart(event) { return false }
        guard let stepID = event.stepID,
              let failures = nonRecoveryFailureResults[stepID], !failures.isEmpty else {
            return false
        }
        return recordedContinuation(of: event, at: index, among: failures, stepID: stepID)
    }

    /// Whether the step's saved results say the run went on after the failure the journal line at `index` reports.
    private func recordedContinuation(of event: CockpitRunEvent, at index: Int, among failures: [CockpitRun.StepResult],
                                      stepID: String) -> Bool {
        let indices = nonRecoveryStepFailedIndices[stepID] ?? []
        if failures.count == indices.count, let ordinal = indices.firstIndex(of: index) {
            return failures[ordinal].continuedAfterFailure == true
        }
        if failures.allSatisfy({ $0.continuedAfterFailure == true }) {
            return true
        }
        return failures.contains { result in
            guard result.continuedAfterFailure == true else { return false }
            let firstLine = CockpitText.firstLine(result.detail)
            return !firstLine.isEmpty && (event.text == firstLine || event.text.hasPrefix(firstLine))
        }
    }

    private func didStepFailedPauseRun(at index: Int) -> Bool {
        let event = events[index]
        guard event.kind == .stepFailed, !isRecoveryAttemptStart(event), !isContinuedAfterFailure(at: index) else { return false }
        for nextIndex in (index + 1)..<events.count {
            if let paused = verdict(of: events[nextIndex], afterFailureOf: event.stepID) { return paused }
        }
        return isPausedNow(on: event.stepID)
    }

    /// Whether a later line shows that the failure of `stepID` paused the run; nil when it says nothing about it.
    private func verdict(of next: CockpitRunEvent, afterFailureOf stepID: String?) -> Bool? {
        let isExactSameStep = isSameStep(stepID, next.stepID)
        let sameGroup = isSameParallelGroup(stepID, next.stepID)
        switch next.kind {
        case .recovered, .stepPassed: return isExactSameStep ? false : nil
        case .substituted, .stepStarted, .finished: return false
        case .stepFailed: return sameGroup && next.stepID != stepID ? nil : false
        case .paused: return isExactSameStep || sameGroup
        case .resumed, .revised, .stopped: return true
        default: return nil
        }
    }

    /// A line without a step belongs to every step.
    private func isSameStep(_ lhs: String?, _ rhs: String?) -> Bool {
        lhs == nil || rhs == nil || lhs == rhs
    }

    /// A journal that ends at the failure: the run's own state says whether it waits on that step.
    private func isPausedNow(on stepID: String?) -> Bool {
        guard run.status == .paused else { return false }
        guard let stepID else { return true }
        let members = run.currentMembers
        if members.isEmpty { return true }
        return members.contains { run.steps[$0].stepID.uuidString == stepID }
    }
}

/// Which pause episodes ended by a retry alone: resumed with no change by the owner, and the steps then passed.
struct CockpitRetryOutcomes {
    private let events: [CockpitRunEvent]
    private let loggedStepResponseDates: Set<Date>
    private let loggedOwnerManagedDates: Set<Date>
    private let stepResponseNotes: [CockpitCuratorNote]
    private let decisions: [CockpitGateDecision]
    private let acceptanceDates: [Date]

    init(events: [CockpitRunEvent], notes: [CockpitCuratorNote], decisions: [CockpitGateDecision], findings: [CockpitReviewFinding]) {
        self.events = events
        loggedStepResponseDates = Set(events.filter(\.isStepResponse).map(\.at))
        loggedOwnerManagedDates = Set(events.filter(\.isOwnerManaged).map(\.at))
        stepResponseNotes = notes.filter { $0.kind == .stepResponse }
        self.decisions = decisions
        acceptanceDates = findings.compactMap(\.acceptance).map(\.at)
    }

    func resolvedByRetryAlone(_ episodes: [CockpitPauseEpisode]) -> Int {
        var count = 0
        for (episodeIndex, episode) in episodes.enumerated() {
            let bound = episodeIndex + 1 < episodes.count ? episodes[episodeIndex + 1].startIndex : events.count
            guard let resumeIndex = unchangedResume(of: episode, before: bound),
                  !hasUnloggedOwnerRecord(from: episode.pauseAt, to: events[resumeIndex].at),
                  let passedAt = passDate(of: episode, resumedAt: resumeIndex, before: bound),
                  !hasUnloggedOwnerRecord(from: episode.pauseAt, to: passedAt) else { continue }
            count += 1
        }
        return count
    }

    private func hasUnloggedOwnerRecord(from pauseAt: Date, to endAt: Date) -> Bool {
        func within(_ date: Date) -> Bool { date >= pauseAt && date <= endAt }
        return stepResponseNotes.contains { !loggedStepResponseDates.contains($0.at) && within($0.at) }
            || decisions.contains { !loggedOwnerManagedDates.contains($0.at) && within($0.at) }
            || acceptanceDates.contains { !loggedOwnerManagedDates.contains($0) && within($0) }
    }

    private func isOwnerChange(_ event: CockpitRunEvent) -> Bool {
        switch event.kind {
        case .revised, .switched: return true
        case .note: return event.isStepResponse
        case .managed: return event.isOwnerManaged
        default: return false
        }
    }

    /// The line that resumed the episode, when the owner changed nothing before it.
    private func unchangedResume(of episode: CockpitPauseEpisode, before bound: Int) -> Int? {
        for index in (episode.startIndex + 1)..<bound where !episode.absorbedIndices.contains(index) {
            let event = events[index]
            if isOwnerChange(event) || event.kind == .stopped { return nil }
            if event.kind == .resumed { return index }
        }
        return nil
    }

    /// When every step of the episode had passed after the resume, with nothing in between that the owner did or that failed.
    private func passDate(of episode: CockpitPauseEpisode, resumedAt resumeIndex: Int, before bound: Int) -> Date? {
        var remaining = episode.stepIDs
        if remaining.isEmpty, let resumedStepID = events[resumeIndex].stepID {
            remaining = [resumedStepID]
        }
        for index in (resumeIndex + 1)..<bound {
            let event = events[index]
            if isOwnerChange(event) { return nil }
            switch event.kind {
            case .paused, .stopped:
                return nil
            case .stepFailed:
                if concerns(event, remaining) { return nil }
            case .stepPassed:
                if settles(event, &remaining) { return event.at }
            default:
                break
            }
        }
        return nil
    }

    private func concerns(_ event: CockpitRunEvent, _ stepIDs: Set<String>) -> Bool {
        guard !stepIDs.isEmpty, let stepID = event.stepID else { return true }
        return stepIDs.contains(stepID)
    }

    /// Takes a passed step off what is awaited; true when nothing is awaited any more.
    private func settles(_ event: CockpitRunEvent, _ remaining: inout Set<String>) -> Bool {
        guard !remaining.isEmpty, let stepID = event.stepID else { return true }
        return remaining.remove(stepID) != nil && remaining.isEmpty
    }
}
