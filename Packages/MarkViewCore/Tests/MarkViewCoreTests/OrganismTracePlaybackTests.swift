import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismTraceAndComparisonTests {
    func testPlaybackSignalsSeekingAndStepping() throws {
        let rec = try importPlaybackRecording()

        try assertCausalLinksAndRetry(rec)
        assertFramesDuringTheFirstAttempt(rec)
        assertFramesFromTheWaitToTheEnd(rec)
        assertSeekingAndStepping(rec)
    }

    private func importPlaybackRecording() throws -> OrganismImportedRecording {
        let (repo, commit) = try createPaymentGoRepo(name: "playback")
        let baseNs = Self.playbackStart

        let spansPayload = makeOTLPPayload(
            serviceName: "payment-service",
            spans: [
                playbackHandlerSpan(),
                playbackAuthorizeSpan(),
                playbackSlowLookupSpan(),
                playbackFailedChargeSpan(),
                playbackUnlinkedConsumerSpan(),
                playbackWaitSpan(),
                playbackRetrySpan(),
            ]
        )

        let bundle = try makeTempBundleDir(name: "playback-signals")
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "recordingId": "rec-playback",
                "name": "Playback Signals Recording",
                "recordingStartUnixNano": String(baseNs),
            ],
            to: bundle.appendingPathComponent("manifest.json")
        )
        try writeJSON(spansPayload, to: bundle.appendingPathComponent("spans.json"))

        return try OrganismTraceImporter.importRecording(bundleURL: bundle, repoRoot: repo)
    }

    private func assertCausalLinksAndRetry(_ rec: OrganismImportedRecording) throws {
        let traceId = Self.playbackTrace
        // 1. Causal message link check: ONLY msg-linked is connected; msg-unlinked has NO causal link!
        XCTAssertEqual(rec.messageLinks.count, 1)
        XCTAssertEqual(rec.messageLinks[0].messageId, "msg-linked")
        XCTAssertEqual(rec.messageLinks[0].causalKind, .spanLink)
        XCTAssertEqual(rec.messageLinks[0].sendOffsetMs, 20.0, accuracy: 0.01)
        XCTAssertEqual(rec.messageLinks[0].receiveOffsetMs, 34.0, accuracy: 0.01)

        // 2. Retry link preservation
        let attempt1Key = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb:0000000000000004"
        let attempt2Key = "\(traceId):0000000000000007"
        let attempt2Span = try XCTUnwrap(rec.spans.first { $0.spanKey == attempt2Key })
        XCTAssertTrue(attempt2Span.isRetryAttempt)
        XCTAssertEqual(attempt2Span.retryOfSpanKey, attempt1Key)
        XCTAssertEqual(attempt2Span.attemptNumber, 2)
    }

    private func assertFramesDuringTheFirstAttempt(_ rec: OrganismImportedRecording) {
        let traceId = Self.playbackTrace
        let attempt1Key = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb:0000000000000004"
        // 3. Evaluate at t = 25ms: message in flight, overlapping spans active, slow span NOT a wait!
        let f25 = OrganismPlaybackEngine.evaluate(recording: rec, at: 25.0)
        XCTAssertTrue(f25.activeSpanKeys.contains("\(traceId):0000000000000001"))
        XCTAssertTrue(f25.activeSpanKeys.contains("\(traceId):0000000000000002"))
        XCTAssertTrue(f25.activeSpanKeys.contains("\(traceId):0000000000000003"))
        XCTAssertTrue(f25.activeWaitingSpanKeys.isEmpty, "Normal slow span must NOT be treated as a wait")
        XCTAssertTrue(f25.errorMarkerSpanKeys.isEmpty, "Error span has not started yet at t=25ms")
        // Message pulse for msg-linked is active in flight; NO pulse for msg-unlinked.
        let msgPulses25 = f25.activePulses.filter { $0.kind == .message }
        XCTAssertEqual(msgPulses25.count, 1)
        XCTAssertEqual(msgPulses25[0].fromSpanKey, "\(traceId):0000000000000002")
        XCTAssertEqual(msgPulses25[0].toSpanKey, attempt1Key)

        // 4. Evaluate at t = 40ms: all 4 separate send/receive events occurred (even unlinked ones!), overlapping spans active.
        let f40 = OrganismPlaybackEngine.evaluate(recording: rec, at: 40.0)
        XCTAssertEqual(f40.occurredMessageEvents.count, 4)
        XCTAssertEqual(f40.occurredMessageEvents.filter { $0.kind == .messageSend }.count, 2)
        XCTAssertEqual(f40.occurredMessageEvents.filter { $0.kind == .messageReceive }.count, 2)
        XCTAssertTrue(f40.activeSpanKeys.contains(attempt1Key))
        XCTAssertTrue(f40.activeSpanKeys.contains("\(traceId):0000000000000003"))
        XCTAssertEqual(f40.errorMarkerSpanKeys, [attempt1Key])
    }

    private func assertFramesFromTheWaitToTheEnd(_ rec: OrganismImportedRecording) {
        let traceId = Self.playbackTrace
        let attempt1Key = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb:0000000000000004"
        let attempt2Key = "\(traceId):0000000000000007"
        // 5. Evaluate at t = 100ms: ONLY explicit markview.wait is in activeWaitingSpanKeys!
        let waitKey = "\(traceId):0000000000000006"
        let f100 = OrganismPlaybackEngine.evaluate(recording: rec, at: 100.0)
        XCTAssertEqual(f100.activeWaitingSpanKeys, [waitKey])

        // 6. Evaluate at t = 160ms: retry attempt 2 emits a .retry pulse at the same Charge cell!
        let f160 = OrganismPlaybackEngine.evaluate(recording: rec, at: 160.0)
        XCTAssertTrue(f160.activeWaitingSpanKeys.isEmpty)
        let retryPulses = f160.activePulses.filter { $0.kind == .retry }
        XCTAssertEqual(retryPulses.count, 1)
        XCTAssertEqual(retryPulses[0].fromSpanKey, attempt1Key)
        XCTAssertEqual(retryPulses[0].toSpanKey, attempt2Key)
        XCTAssertEqual(retryPulses[0].fromResolution.functionId, retryPulses[0].toResolution.functionId)
        XCTAssertEqual(retryPulses[0].toResolution.label, "Gateway.Charge")

        // 7. After playback completes (t = 500ms > durationMs): no active spans, persistent error marker remains!
        let fAfter = OrganismPlaybackEngine.evaluate(recording: rec, at: rec.durationMs + 500.0)
        XCTAssertTrue(fAfter.activeSpanKeys.isEmpty)
        XCTAssertTrue(fAfter.activePulses.isEmpty)
        XCTAssertEqual(fAfter.errorMarkerSpanKeys, [attempt1Key])
    }

    private func assertSeekingAndStepping(_ rec: OrganismImportedRecording) {
        let f25 = OrganismPlaybackEngine.evaluate(recording: rec, at: 25.0)
        // 8. Seeking backward from t = 500ms to t = 25ms restores exact deterministic state!
        let f25Again = OrganismPlaybackEngine.evaluate(recording: rec, at: 25.0)
        XCTAssertEqual(f25Again, f25)

        // 9. Next-event stepping traverses all timestamps strictly ascending.
        let allTimestamps = OrganismPlaybackEngine.eventTimestamps(for: rec)
        XCTAssertFalse(allTimestamps.isEmpty)
        var stepped: [Double] = []
        var cursor = -1.0
        while let next = OrganismPlaybackEngine.nextEventTimestamp(in: rec, after: cursor) {
            stepped.append(next)
            cursor = next
        }
        XCTAssertEqual(stepped, allTimestamps)
        XCTAssertNil(OrganismPlaybackEngine.nextEventTimestamp(in: rec, after: cursor))
    }
}

extension OrganismTraceAndComparisonTests {
    static let playbackStart: Int64 = 1_733_820_000_000_000_000
    static let playbackTrace = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
}
