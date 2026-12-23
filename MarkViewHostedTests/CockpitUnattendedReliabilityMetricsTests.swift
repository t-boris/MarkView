import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitUnattendedReliabilityHostTests {
    func testReliabilityMetricsMeasureVerifiedUnattendedCompletionsAndRetryOnlyPausesAgainstBaseline() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_100_000)

        let baselineRuns = [
            try makeFallbackBRun(autonomous: false, at: t0),
            try makeNoCredsLintRun(autonomous: false, at: t0),
            try makeMissingEvidenceRun(autonomous: false, at: t0),
            try makeGenuineAuthRun(at: t0),
            try makeWriteApprovalRun(at: t0)
        ]
        let candidateRuns = [
            try makeFallbackBRun(autonomous: true, at: t0),
            try makeNoCredsLintRun(autonomous: true, at: t0),
            try makeMissingEvidenceRun(autonomous: true, at: t0),
            try makeGenuineAuthRun(at: t0),
            try makeWriteApprovalRun(at: t0)
        ]

        let baseline = CockpitReliabilityMetrics.evaluate(baselineRuns)
        let candidate = CockpitReliabilityMetrics.evaluate(candidateRuns)
        let comparison = CockpitReliabilityMetrics.compare(baseline: baseline, candidate: candidate)

        XCTAssertEqual(baseline.totalRuns, 5)
        XCTAssertEqual(baseline.finishedRuns, 5)
        XCTAssertEqual(baseline.verifiedCompletions, 5)
        XCTAssertEqual(baseline.verifiedUnattendedCompletions, 0)
        XCTAssertEqual(baseline.pausesResolvedByRetryAlone, 3)

        XCTAssertEqual(candidate.totalRuns, 5)
        XCTAssertEqual(candidate.finishedRuns, 5)
        XCTAssertEqual(candidate.verifiedCompletions, 5)
        XCTAssertEqual(candidate.verifiedUnattendedCompletions, 3)
        XCTAssertEqual(candidate.pausesResolvedByRetryAlone, 0)

        XCTAssertEqual(comparison.verifiedUnattendedDelta, 3)
        XCTAssertEqual(comparison.retryOnlyPausesDelta, -3)
        XCTAssertEqual(comparison.verifiedUnattendedRateDelta, 0.6, accuracy: 0.0001)
        XCTAssertTrue(comparison.improved)

        checkTelemetryReliabilityFields(baselineRuns: baselineRuns, candidateRuns: candidateRuns, startedAt: t0)
    }

    private func checkTelemetryReliabilityFields(baselineRuns: [CockpitRun], candidateRuns: [CockpitRun], startedAt t0: Date) {
        // Verify CockpitRunTelemetry.build(...) surfaces per-run reliability fields accurately.
        let baselineRetryTelemetry = CockpitRunTelemetry.build(run: baselineRuns[0], live: false, now: t0.addingTimeInterval(600))
        XCTAssertFalse(baselineRetryTelemetry.verifiedUnattendedCompletion)
        XCTAssertEqual(baselineRetryTelemetry.pausesResolvedByRetryAlone, 1)

        let candidateUnattendedTelemetry = CockpitRunTelemetry.build(run: candidateRuns[0], live: false, now: t0.addingTimeInterval(600))
        XCTAssertTrue(candidateUnattendedTelemetry.verifiedUnattendedCompletion)
        XCTAssertEqual(candidateUnattendedTelemetry.pausesResolvedByRetryAlone, 0)

        let genuineAuthTelemetry = CockpitRunTelemetry.build(run: candidateRuns[3], live: false, now: t0.addingTimeInterval(600))
        XCTAssertFalse(genuineAuthTelemetry.verifiedUnattendedCompletion)
        XCTAssertEqual(genuineAuthTelemetry.pausesResolvedByRetryAlone, 0)

        let writeApprovalTelemetry = CockpitRunTelemetry.build(run: candidateRuns[4], live: false, now: t0.addingTimeInterval(600))
        XCTAssertFalse(writeApprovalTelemetry.verifiedUnattendedCompletion)
        XCTAssertEqual(writeApprovalTelemetry.pausesResolvedByRetryAlone, 0)
    }
}
