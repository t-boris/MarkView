import Foundation
import XCTest
@testable import MarkViewCore

/// The recordings of one untracked file's capture, and what they were captured from.
private struct UntrackedCapture {
    let fixture: OrganismTraceAndComparisonTests.PaymentRepo
    let snapshotId: String
    let source: String
}

extension OrganismTraceAndComparisonTests {
    func assertUntrackedLocalEditNavigation(_ fixture: PaymentRepo, committed recA: OrganismImportedRecording) throws {
        let capture = try captureUntrackedRetryPolicy(fixture)
        XCTAssertNotEqual(capture.snapshotId, recA.snapshotId)
        let (localRecA, localRecB) = try importLocalRuns(capture)

        try assertComparisonRejectsCommitted(recA, localRecA)
        try assertComparisonRejectsOtherLocalSource(capture, against: localRecA)
        let captured = try assertDivergenceOpensCapturedFile(localRecA, localRecB, capture: capture)
        try assertDamagedOrMissingCaptureIsRejected(recordingId: localRecA.recordingId, capture: capture, file: captured)
    }

    private func captureUntrackedRetryPolicy(_ fixture: PaymentRepo) throws -> UntrackedCapture {
        let (repo, commit) = fixture
        let untrackedRelPath = Self.untrackedRetryPolicyPath
        let originalUntrackedSource = """
        package adapter

        type RetryPolicy struct {
            MaxAttempts int
        }

        func (p *RetryPolicy) EvaluateBackoff(attempt int) int {
            return attempt * 65
        }
        """
        // Write untracked file in working tree (never git-added or committed!).
        try writeFile(untrackedRelPath, content: originalUntrackedSource, in: repo)

        // Prepare overlay directory for local-edits bundle 1 & bundle 2 (exact same local source!).
        let localSnapId1 = try materializeOverlay(of: originalUntrackedSource, stage: "local-overlay-stage", fixture: fixture)
        XCTAssertTrue(localSnapId1.hasPrefix("local:\(commit):"))
        return UntrackedCapture(fixture: fixture, snapshotId: localSnapId1, source: originalUntrackedSource)
    }

    private func materializeOverlay(of source: String, stage: String, fixture: PaymentRepo) throws -> String {
        let overlayStage = try makeTempBundleDir(name: stage)
        try writeFile(Self.untrackedRetryPolicyPath, content: source, in: overlayStage)
        return try OrganismModelBuilder.materializeLocalOverlaySnapshot(
            repoRoot: fixture.repo,
            baseCommit: fixture.commit,
            overlayDirectory: overlayStage
        ).snapshotId
    }

    private func importLocalRuns(
        _ capture: UntrackedCapture
    ) throws -> (first: OrganismImportedRecording, second: OrganismImportedRecording) {
        let localSpansA = localPayload(commit: capture.fixture.commit, spans: [firstLocalChargeSpan()])
        let localSpansB = localPayload(commit: capture.fixture.commit, spans: [retryLocalChargeSpan(), retryPolicySpan()])

        let localRecA = try importLocalRun(
            LocalRun(bundle: "local-a", recordingId: "local-rec-a", name: "Local Edits Run A", startNs: Self.paymentStartA),
            spans: localSpansA, capture: capture)
        let localRecB = try importLocalRun(
            LocalRun(bundle: "local-b", recordingId: "local-rec-b", name: "Local Edits Run B", startNs: Self.paymentStartB),
            spans: localSpansB, capture: capture)
        XCTAssertEqual(localRecA.snapshotId, capture.snapshotId)
        XCTAssertEqual(localRecB.snapshotId, capture.snapshotId)
        XCTAssertEqual(localRecA.sourceKind, .localEdits)
        return (localRecA, localRecB)
    }

    private func localPayload(commit: String, spans: [[String: Any]]) -> [String: Any] {
        makeOTLPPayload(
            serviceName: "payment-service",
            extraResourceAttrs: [otlpAttr("markview.git.commit", string: commit)],
            spans: spans
        )
    }

    private func firstLocalChargeSpan() -> [String: Any] {
        let baseNsA = Self.paymentStartA
        return TraceSpan(
            traceId: "33333333333333333333333333333333",
            spanId: "c000000000000001",
            name: "gateway.charge",
            baseNs: baseNsA,
            startMs: 10,
            endMs: 40,
            statusCode: 1,
            attributes: [
                otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                otlpAttr("code.function.name", string: "Charge"),
                otlpAttr("markview.step.key", string: "payment.gateway.charge"),
                otlpAttr("markview.attempt", intString: 1),
            ]
        ).json
    }

    private func retryLocalChargeSpan() -> [String: Any] {
        let baseNsB = Self.paymentStartB
        return TraceSpan(
            traceId: "44444444444444444444444444444444",
            spanId: "d000000000000001",
            name: "gateway.charge",
            baseNs: baseNsB,
            startMs: 10,
            endMs: 35,
            statusCode: 2,
            attributes: [
                otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                otlpAttr("code.function.name", string: "Charge"),
                otlpAttr("markview.step.key", string: "payment.gateway.charge"),
                otlpAttr("markview.attempt", intString: 1),
            ]
        ).json
    }

    private func retryPolicySpan() -> [String: Any] {
        let baseNsB = Self.paymentStartB
        let untrackedRelPath = Self.untrackedRetryPolicyPath
        // Retry policy span executing inside the UNTRACKED file at line 7!
        return TraceSpan(
            traceId: "44444444444444444444444444444444",
            spanId: "d000000000000002",
            parentSpanId: "d000000000000001",
            name: "retry.evaluate_backoff",
            baseNs: baseNsB,
            startMs: 36,
            endMs: 50,
            statusCode: 1,
            attributes: [
                otlpAttr("code.file.path", string: untrackedRelPath),
                otlpAttr("code.function.name", string: "(*RetryPolicy).EvaluateBackoff"),
                otlpAttr("code.line.number", int: 7),
                otlpAttr("markview.step.key", string: "payment.retry.policy"),
                otlpAttr("markview.attempt", intString: 2),
            ],
            links: [
                [
                    "traceId": "44444444444444444444444444444444",
                    "spanId": "d000000000000001",
                    "attributes": [otlpAttr("markview.retry", bool: true)],
                ],
            ]
        ).json
    }

    private func importLocalRun(
        _ run: LocalRun, spans: [String: Any], capture: UntrackedCapture
    ) throws -> OrganismImportedRecording {
        let untrackedRelPath = Self.untrackedRetryPolicyPath
        let bundle = try makeTempBundleDir(name: run.bundle)
        try writeFile("source/\(untrackedRelPath)", content: capture.source, in: bundle)
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": capture.fixture.commit,
                "recordingId": run.recordingId,
                "name": run.name,
                "recordingStartUnixNano": String(run.startNs),
                "sourceMode": "local-edits",
                "sourceSnapshotId": capture.snapshotId,
                "capturedFiles": [untrackedRelPath],
            ],
            to: bundle.appendingPathComponent("manifest.json")
        )
        try writeJSON(spans, to: bundle.appendingPathComponent("spans.json"))
        return try OrganismTraceImporter.importRecording(bundleURL: bundle, repoRoot: capture.fixture.repo)
    }

    private func assertComparisonRejectsCommitted(_ recA: OrganismImportedRecording, _ localRecA: OrganismImportedRecording) throws {
        // Snapshot comparison gate: MUST reject comparing committed vs local-edits AND two distinct local-edits
        // snapshots at the SAME gitRevision!
        XCTAssertEqual(recA.gitRevision, localRecA.gitRevision)
        XCTAssertThrowsError(try OrganismComparisonEngine.compare(recA, localRecA)) { err in
            XCTAssertEqual(
                err as? OrganismTraceImportError,
                .incompatibleSnapshotsForComparison(snapshotA: recA.snapshotId, snapshotB: localRecA.snapshotId)
            )
        }
    }

    private func assertComparisonRejectsOtherLocalSource(
        _ capture: UntrackedCapture, against localRecA: OrganismImportedRecording
    ) throws {
        let modifiedUntrackedSource = capture.source.replacingOccurrences(of: "65", with: "120")
        let localSnapId2 = try materializeOverlay(of: modifiedUntrackedSource, stage: "local-overlay-stage-2", fixture: capture.fixture)
        XCTAssertNotEqual(capture.snapshotId, localSnapId2)
        let localRecC = try importLocalRun(
            LocalRun(bundle: "local-c", recordingId: "local-rec-c", name: "Local Edits Different Content", startNs: Self.paymentStartA),
            spans: localPayload(commit: capture.fixture.commit, spans: [firstLocalChargeSpan()]),
            capture: UntrackedCapture(fixture: capture.fixture, snapshotId: localSnapId2, source: modifiedUntrackedSource))
        XCTAssertEqual(localRecA.gitRevision, localRecC.gitRevision)
        XCTAssertThrowsError(try OrganismComparisonEngine.compare(localRecA, localRecC)) { err in
            XCTAssertEqual(
                err as? OrganismTraceImportError,
                .incompatibleSnapshotsForComparison(snapshotA: capture.snapshotId, snapshotB: localSnapId2)
            )
        }
    }

    private func assertDivergenceOpensCapturedFile(
        _ localRecA: OrganismImportedRecording, _ localRecB: OrganismImportedRecording, capture: UntrackedCapture
    ) throws -> URL {
        let repo = capture.fixture.repo
        let untrackedRelPath = Self.untrackedRetryPolicyPath
        let originalUntrackedSource = capture.source
        // Same local-edits snapshot comparison succeeds!
        let localComparison = try OrganismComparisonEngine.compare(localRecA, localRecB)
        let untrackedDiv = try XCTUnwrap(localComparison.divergences.first { $0.kind == .retryAdded })
        XCTAssertEqual(untrackedDiv.resolution.filePath, untrackedRelPath)
        XCTAssertEqual(untrackedDiv.resolution.line, 7)
        XCTAssertEqual(untrackedDiv.resolution.label, "RetryPolicy.EvaluateBackoff")

        // Now MODIFY and then DELETE the untracked file in the working tree!
        let workingTreeFile = repo.appendingPathComponent(untrackedRelPath)
        try AtomicFile.write("package adapter\n// overwritten working tree\n", to: workingTreeFile)
        try FileManager.default.removeItem(at: workingTreeFile)
        XCTAssertFalse(FileManager.default.fileExists(atPath: workingTreeFile.path))

        // Navigation from the divergence point STILL opens the exact captured untracked file at line 7!
        let capturedURL = try XCTUnwrap(
            OrganismStorage.capturedSourceFileURL(
                snapshotId: localComparison.snapshotId,
                relativePath: try XCTUnwrap(untrackedDiv.resolution.filePath),
                in: repo
            )
        )
        let capturedContent = try String(contentsOf: capturedURL, encoding: .utf8)
        XCTAssertEqual(capturedContent, originalUntrackedSource)
        let capturedLines = capturedContent.components(separatedBy: "\n")
        XCTAssertTrue(capturedLines[6].contains("EvaluateBackoff"))
        return capturedURL
    }

    private func assertDamagedOrMissingCaptureIsRejected(recordingId: String, capture: UntrackedCapture, file capturedURL: URL) throws {
        let repo = capture.fixture.repo
        let localSnapId1 = capture.snapshotId
        let reopened = try OrganismTraceImporter.loadRecording(id: recordingId, in: repo)
        XCTAssertEqual(reopened?.snapshotId, localSnapId1)
        try AtomicFile.write("package adapter\n// damaged cache\n", to: capturedURL)
        XCTAssertThrowsError(try OrganismTraceImporter.loadRecording(id: recordingId, in: repo)) { error in
            guard case let OrganismTraceImportError.sourceDigestMismatch(expected, actual) = error else {
                return XCTFail("Expected a snapshot digest mismatch")
            }
            XCTAssertEqual(expected, localSnapId1)
            XCTAssertNotEqual(actual, expected)
        }
        let folder = ProjectPaths.organismSourcesFolder(repo)
            .appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: localSnapId1))
        try FileManager.default.removeItem(at: folder)
        XCTAssertThrowsError(try OrganismTraceImporter.loadRecording(id: recordingId, in: repo)) { error in
            XCTAssertEqual(error as? OrganismTraceImportError, .snapshotNotFound(localSnapId1))
        }
    }
}

/// What tells one local-edits bundle from another.
private struct LocalRun {
    let bundle: String
    let recordingId: String
    let name: String
    let startNs: Int64
}

extension OrganismTraceAndComparisonTests {
    private static let untrackedRetryPolicyPath = "internal/adapter/retry_policy_experiment.go"
}
