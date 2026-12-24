import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismTraceAndComparisonTests {
    // MARK: - Test 4: Two-Trace Comparison, Payment Acceptance Scenario & Local Untracked Edit Navigation

    func testTwoTraceComparisonPaymentScenarioAndUntrackedLocalEditNavigation() throws {
        let fixture = try createPaymentGoRepo(name: "comparison")

        // --- A. Full Payment Acceptance Scenario on committed snapshot (REQ-006, DEC-010) ---
        let (recA, recB) = try importPaymentRuns(fixture)
        assertPaymentBoundariesMap(recA)
        let comparison = try OrganismComparisonEngine.compare(recA, recB)
        try assertPaymentPairs(comparison, snapshotId: recA.snapshotId)
        try assertUnpairedSpans(comparison)
        try assertPaymentDivergences(comparison)

        // --- B. Local-Edits Untracked File Capture, Snapshot Gate & Post-Delete Navigation (DEC-007, REQ-006) ---
        try assertUntrackedLocalEditNavigation(fixture, committed: recA)
    }

    private func importPaymentRuns(
        _ fixture: PaymentRepo
    ) throws -> (first: OrganismImportedRecording, second: OrganismImportedRecording) {
        let (repo, commit) = fixture
        let baseNsA = Self.paymentStartA
        let baseNsB = Self.paymentStartB

        let spansA = makeOTLPPayload(
            serviceName: "payment-service",
            extraResourceAttrs: [otlpAttr("markview.git.commit", string: commit)],
            spans: firstRunHandlingSpans() + firstRunParallelSpans() + firstRunChargeAndSaveSpans() + firstRunUnpairableSpans()
        )

        let spansB = makeOTLPPayload(
            serviceName: "payment-service",
            extraResourceAttrs: [otlpAttr("markview.git.commit", string: commit)],
            spans: retryRunHandlingSpans() + retryRunParallelSpans() + retryRunFailedChargeSpans() + retryRunSuccessSpans()
        )

        let bundleA = try makeTempBundleDir(name: "pay-a")
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "recordingId": "pay-run-a",
                "name": "Payment Run A (First Attempt OK)",
                "recordingStartUnixNano": String(baseNsA),
            ],
            to: bundleA.appendingPathComponent("manifest.json")
        )
        try writeJSON(spansA, to: bundleA.appendingPathComponent("spans.json"))

        let bundleB = try makeTempBundleDir(name: "pay-b")
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "recordingId": "pay-run-b",
                "name": "Payment Run B (Transient Error + Retry)",
                "recordingStartUnixNano": String(baseNsB),
            ],
            to: bundleB.appendingPathComponent("manifest.json")
        )
        try writeJSON(spansB, to: bundleB.appendingPathComponent("spans.json"))

        let recA = try OrganismTraceImporter.importRecording(bundleURL: bundleA, repoRoot: repo)
        let recB = try OrganismTraceImporter.importRecording(bundleURL: bundleB, repoRoot: repo)
        return (recA, recB)
    }

    private func assertPaymentBoundariesMap(_ recA: OrganismImportedRecording) {
        // Verify all four payment boundaries map to their exact function cells!
        let mappedByStepA = Dictionary(
            recA.spans.compactMap { span -> (String, OrganismSpanResolution)? in
                guard let k = span.stepKey else { return nil }
                return (k, span.resolution)
            },
            uniquingKeysWith: { first, _ in first }
        )
        XCTAssertEqual(mappedByStepA["payment.handle"]?.filePath, "internal/payment/handler.go")
        XCTAssertEqual(mappedByStepA["payment.handle"]?.precision, .function)
        XCTAssertEqual(mappedByStepA["payment.authorize"]?.filePath, "internal/payment/service.go")
        XCTAssertEqual(mappedByStepA["payment.authorize"]?.precision, .function)
        XCTAssertEqual(mappedByStepA["payment.gateway.charge"]?.filePath, "internal/adapter/gateway.go")
        XCTAssertEqual(mappedByStepA["payment.gateway.charge"]?.precision, .function)
        XCTAssertEqual(mappedByStepA["payment.db.persist"]?.filePath, "internal/storage/payments_repo.go")
        XCTAssertEqual(mappedByStepA["payment.db.persist"]?.precision, .function)
    }

    private func assertPaymentPairs(_ comparison: OrganismTraceComparison, snapshotId: String) throws {
        XCTAssertEqual(comparison.snapshotId, snapshotId)
        XCTAssertEqual(comparison.totalDurationMs, 240.0, accuracy: 0.01)

        // 6 valid pairs: handle, authorize, p1, p2 (reordered!), gateway attempt 1, db persist!
        XCTAssertEqual(comparison.pairs.count, 6)
        let pairByStep = Dictionary(uniqueKeysWithValues: comparison.pairs.map { ($0.stepKey, $0) })

        let p1 = try XCTUnwrap(pairByStep["payment.parallel.p1"])
        XCTAssertEqual(p1.startOffsetMsA, 15.0, accuracy: 0.01)
        XCTAssertEqual(p1.startOffsetMsB, 25.0, accuracy: 0.01)
        let p2 = try XCTUnwrap(pairByStep["payment.parallel.p2"])
        XCTAssertEqual(p2.startOffsetMsA, 25.0, accuracy: 0.01)
        XCTAssertEqual(p2.startOffsetMsB, 15.0, accuracy: 0.01)

        let charge1 = try XCTUnwrap(pairByStep["payment.gateway.charge"])
        XCTAssertEqual(charge1.attemptNumber, 1)
        XCTAssertEqual(charge1.statusA, .ok)
        XCTAssertEqual(charge1.statusB, .error)
        XCTAssertFalse(charge1.statusMatches)
    }

    private func assertUnpairedSpans(_ comparison: OrganismTraceComparison) throws {
        // Verify unpaired reasons in A and B
        XCTAssertTrue(comparison.onlyInA.contains { $0.name == "unkeyed.debug" && $0.reason == .missingFields })
        XCTAssertEqual(comparison.onlyInA.filter { $0.stepKey == "duplicate.step" && $0.reason == .ambiguousKey }.count, 2)
        XCTAssertEqual(comparison.onlyInB.filter { $0.stepKey == "duplicate.step" && $0.reason == .ambiguousKey }.count, 1)

        // Extra retry attempt 2 in onlyInB with exact recorded elapsed timing on shared t=0 axis!
        let retryUnpaired = try XCTUnwrap(comparison.onlyInB.first { $0.stepKey == "payment.gateway.charge" && $0.attemptNumber == 2 })
        XCTAssertEqual(retryUnpaired.reason, .noCounterpart)
        XCTAssertTrue(retryUnpaired.isRetryAttempt)
        XCTAssertEqual(retryUnpaired.startOffsetMs, 145.0, accuracy: 0.01)
        XCTAssertEqual(retryUnpaired.endOffsetMs, 190.0, accuracy: 0.01)
        XCTAssertEqual(retryUnpaired.durationMs, 45.0, accuracy: 0.01)
        XCTAssertEqual(retryUnpaired.statusCode, .ok)
        XCTAssertEqual(retryUnpaired.resolution.filePath, "internal/adapter/gateway.go")

        // Explicit wait in onlyInB with exact timing
        let waitUnpaired = try XCTUnwrap(comparison.onlyInB.first { $0.isWaitingInterval })
        XCTAssertEqual(waitUnpaired.waitKind, "retry_backoff")
        XCTAssertEqual(waitUnpaired.startOffsetMs, 80.0, accuracy: 0.01)
        XCTAssertEqual(waitUnpaired.endOffsetMs, 145.0, accuracy: 0.01)
    }

    private func assertPaymentDivergences(_ comparison: OrganismTraceComparison) throws {
        // Divergences chronologically ordered and link straight to source!
        let statusDiv = try XCTUnwrap(comparison.divergences.first { $0.kind == .statusMismatch })
        XCTAssertEqual(statusDiv.offsetMs, 50.0, accuracy: 0.01)
        XCTAssertEqual(statusDiv.resolution.filePath, "internal/adapter/gateway.go")
        XCTAssertEqual(statusDiv.resolution.label, "Gateway.Charge")
        XCTAssertEqual(comparison.divergences.first?.kind, .timingMismatch)
        XCTAssertFalse(comparison.divergences.contains { $0.stepKey == "duplicate.step" || $0.summary.contains("unkeyed.debug") })

        let retryDiv = try XCTUnwrap(comparison.divergences.first { $0.kind == .retryAdded })
        XCTAssertEqual(retryDiv.offsetMs, 145.0, accuracy: 0.01)
        XCTAssertEqual(retryDiv.resolution.filePath, "internal/adapter/gateway.go")
        XCTAssertEqual(retryDiv.resolution.line, 5)
    }
}

extension OrganismTraceAndComparisonTests {
    static let paymentStartA: Int64 = 1_733_830_000_000_000_000
    static let paymentStartB: Int64 = 1_733_830_500_000_000_000 // 500 seconds later wall-clock; must align at t=0!
}
