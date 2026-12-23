import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismTraceAndComparisonTests {
    // MARK: - Test 1: Manifest & Snapshot Rejection Rules + Artifact Reuse (DEC-006, DEC-007)

    func testManifestAndSnapshotRejectionRulesAndArtifactReuse() throws {
        let fixture = try createPaymentGoRepo(name: "rejections")
        let baseNs: Int64 = 1_733_800_000_000_000_000
        let validSpans = singleHandlerPayload(commit: fixture.commit, baseNs: baseNs)

        try assertIncompleteBundlesAreRejected(fixture, spans: validSpans)
        try assertBadCommitsAreRejected(fixture, spans: validSpans)
        try assertUnusableLocalEditBundlesAreRejected(fixture, spans: validSpans)
        try assertUnmatchedLocalSourcesAreRejected(fixture, spans: validSpans)

        // Fail-closed verification: zero recordings or snapshots persisted during rejected imports!
        XCTAssertTrue(OrganismTraceImporter.loadRecordings(in: fixture.repo).isEmpty)
        XCTAssertTrue(OrganismStorage.listSnapshots(in: fixture.repo).isEmpty)

        try assertCommittedImportsShareOneSnapshot(fixture, spans: validSpans, baseNs: baseNs)
    }

    private func singleHandlerPayload(commit: String, baseNs: Int64) -> [String: Any] {
        return makeOTLPPayload(
            serviceName: "payment-service",
            extraResourceAttrs: [otlpAttr("markview.git.commit", string: commit)],
            spans: [
                TraceSpan(
                    spanId: "0000000000000001",
                    name: "POST /v1/payments",
                    baseNs: baseNs,
                    startMs: 5,
                    endMs: 50,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/handler.go"),
                        otlpAttr("code.function.name", string: "CreatePayment"),
                        otlpAttr("code.line.number", intString: 5),
                    ]
                ).json,
            ]
        )
    }

    private func assertIncompleteBundlesAreRejected(_ fixture: PaymentRepo, spans validSpans: [String: Any]) throws {
        let (repo, commit) = fixture
        // 1. Missing manifest.json
        let missingManifestDir = try makeTempBundleDir(name: "missing-manifest")
        try writeJSON(validSpans, to: missingManifestDir.appendingPathComponent("spans.json"))
        XCTAssertThrowsError(try OrganismTraceImporter.importRecording(bundleURL: missingManifestDir, repoRoot: repo)) { err in
            guard case OrganismTraceImportError.missingManifest = err else {
                return XCTFail("Expected missingManifest, got \(err)")
            }
        }

        // 2. Missing spans.json
        let missingSpansDir = try makeTempBundleDir(name: "missing-spans")
        try writeJSON(["schemaVersion": 1, "gitCommit": commit], to: missingSpansDir.appendingPathComponent("manifest.json"))
        XCTAssertThrowsError(try OrganismTraceImporter.importRecording(bundleURL: missingSpansDir, repoRoot: repo)) { err in
            guard case OrganismTraceImportError.missingSpans = err else {
                return XCTFail("Expected missingSpans, got \(err)")
            }
        }

        // 3. Missing schemaVersion
        let missingSchemaDir = try makeTempBundleDir(name: "missing-schema")
        try writeJSON(["gitCommit": commit], to: missingSchemaDir.appendingPathComponent("manifest.json"))
        try writeJSON(validSpans, to: missingSchemaDir.appendingPathComponent("spans.json"))
        XCTAssertThrowsError(try OrganismTraceImporter.importRecording(bundleURL: missingSchemaDir, repoRoot: repo)) { err in
            XCTAssertEqual(err as? OrganismTraceImportError, .invalidManifestSchemaVersion(nil))
        }

        // 4. Wrong schemaVersion == 2
        let wrongSchemaDir = try makeTempBundleDir(name: "wrong-schema")
        try writeJSON(["schemaVersion": 2, "gitCommit": commit], to: wrongSchemaDir.appendingPathComponent("manifest.json"))
        try writeJSON(validSpans, to: wrongSchemaDir.appendingPathComponent("spans.json"))
        XCTAssertThrowsError(try OrganismTraceImporter.importRecording(bundleURL: wrongSchemaDir, repoRoot: repo)) { err in
            XCTAssertEqual(err as? OrganismTraceImportError, .invalidManifestSchemaVersion(2))
        }
    }

    private func assertBadCommitsAreRejected(_ fixture: PaymentRepo, spans validSpans: [String: Any]) throws {
        let (repo, commit) = fixture
        // 5. Missing / short / non-hex / unknown gitCommit
        for badCommit in ["", String(commit.prefix(8)), commit.uppercased(), "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"] {
            let badDir = try makeTempBundleDir(name: "bad-commit")
            var manifest: [String: Any] = ["schemaVersion": 1]
            if !badCommit.isEmpty { manifest["gitCommit"] = badCommit }
            try writeJSON(manifest, to: badDir.appendingPathComponent("manifest.json"))
            try writeJSON(validSpans, to: badDir.appendingPathComponent("spans.json"))
            XCTAssertThrowsError(try OrganismTraceImporter.importRecording(bundleURL: badDir, repoRoot: repo)) { err in
                guard case OrganismTraceImportError.missingOrInvalidGitCommit = err else {
                    return XCTFail("Expected missingOrInvalidGitCommit for '\(badCommit)', got \(err)")
                }
            }
        }

        // 6. Conflicting markview.git.commit and vcs.revision.id resource attributes
        let otherCommit = "0123456789abcdef0123456789abcdef01234567"
        for attrKey in ["markview.git.commit", "vcs.revision.id"] {
            let conflictDir = try makeTempBundleDir(name: "conflict-\(attrKey)")
            try writeJSON(["schemaVersion": 1, "gitCommit": commit], to: conflictDir.appendingPathComponent("manifest.json"))
            let conflictSpans = makeOTLPPayload(
                serviceName: "payment-service",
                extraResourceAttrs: [otlpAttr(attrKey, string: otherCommit)],
                spans: []
            )
            try writeJSON(conflictSpans, to: conflictDir.appendingPathComponent("spans.json"))
            XCTAssertThrowsError(try OrganismTraceImporter.importRecording(bundleURL: conflictDir, repoRoot: repo)) { err in
                XCTAssertEqual(
                    err as? OrganismTraceImportError,
                    .conflictingGitCommit(manifest: commit, spanMetadata: otherCommit)
                )
            }
        }
    }

    private func assertUnusableLocalEditBundlesAreRejected(_ fixture: PaymentRepo, spans validSpans: [String: Any]) throws {
        let (repo, commit) = fixture
        let otherCommit = "0123456789abcdef0123456789abcdef01234567"
        // 7. Local-edits missing sourceSnapshotId
        let missingSnapIdDir = try makeTempBundleDir(name: "local-missing-id")
        try writeJSON(
            ["schemaVersion": 1, "gitCommit": commit, "sourceMode": "local-edits"],
            to: missingSnapIdDir.appendingPathComponent("manifest.json")
        )
        try writeJSON(validSpans, to: missingSnapIdDir.appendingPathComponent("spans.json"))
        XCTAssertThrowsError(try OrganismTraceImporter.importRecording(bundleURL: missingSnapIdDir, repoRoot: repo)) { err in
            XCTAssertEqual(err as? OrganismTraceImportError, .missingSourceSnapshotId)
        }

        // 8. Local-edits mismatched base commit in sourceSnapshotId
        let mismatchedBaseDir = try makeTempBundleDir(name: "local-bad-base")
        let wrongBaseSnapId = "local:\(otherCommit):0123456789abcdef01234567"
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "sourceMode": "local-edits",
                "sourceSnapshotId": wrongBaseSnapId,
            ],
            to: mismatchedBaseDir.appendingPathComponent("manifest.json")
        )
        try writeJSON(validSpans, to: mismatchedBaseDir.appendingPathComponent("spans.json"))
        XCTAssertThrowsError(try OrganismTraceImporter.importRecording(bundleURL: mismatchedBaseDir, repoRoot: repo)) { err in
            XCTAssertEqual(
                err as? OrganismTraceImportError,
                .snapshotBaseCommitMismatch(snapshotId: wrongBaseSnapId, gitCommit: commit)
            )
        }
    }

    private func assertUnmatchedLocalSourcesAreRejected(_ fixture: PaymentRepo, spans validSpans: [String: Any]) throws {
        let (repo, commit) = fixture
        // 9. Local-edits referencing non-existent snapshot (no source/ overlay and not stored)
        let missingLocalSnapDir = try makeTempBundleDir(name: "local-missing-snap")
        let nonexistentSnapId = "local:\(commit):deadbeefdeadbeefdeadbeef"
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "sourceMode": "local-edits",
                "sourceSnapshotId": nonexistentSnapId,
            ],
            to: missingLocalSnapDir.appendingPathComponent("manifest.json")
        )
        try writeJSON(validSpans, to: missingLocalSnapDir.appendingPathComponent("spans.json"))
        XCTAssertThrowsError(try OrganismTraceImporter.importRecording(bundleURL: missingLocalSnapDir, repoRoot: repo)) { err in
            XCTAssertEqual(err as? OrganismTraceImportError, .snapshotNotFound(nonexistentSnapId))
        }

        // 10. Local-edits tampered source/ digest mismatch
        let tamperedDir = try makeTempBundleDir(name: "local-tampered")
        try writeFile(
            "source/internal/adapter/gateway.go",
            content: "package adapter\ntype Gateway struct{}\nfunc (g *Gateway) Charge(amount int) error { return nil }\n// edited\n",
            in: tamperedDir
        )
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "sourceMode": "local-edits",
                "sourceSnapshotId": nonexistentSnapId,
                "capturedFiles": ["internal/adapter/gateway.go"],
            ],
            to: tamperedDir.appendingPathComponent("manifest.json")
        )
        try writeJSON(validSpans, to: tamperedDir.appendingPathComponent("spans.json"))
        XCTAssertThrowsError(try OrganismTraceImporter.importRecording(bundleURL: tamperedDir, repoRoot: repo)) { err in
            guard case OrganismTraceImportError.sourceDigestMismatch(let expected, let actual) = err else {
                return XCTFail("Expected sourceDigestMismatch, got \(err)")
            }
            XCTAssertEqual(expected, nonexistentSnapId)
            XCTAssertTrue(actual.hasPrefix("local:\(commit):"))
            XCTAssertNotEqual(actual, expected)
        }
    }

    private func assertCommittedImportsShareOneSnapshot(
        _ fixture: PaymentRepo, spans validSpans: [String: Any], baseNs: Int64
    ) throws {
        let (repo, commit) = fixture
        // 11. Valid committed imports: two recordings reuse ONE snapshot and write separate local artifacts.
        let bundle1 = try makeTempBundleDir(name: "committed-run-1")
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "recordingId": "rec-committed-1",
                "name": "Committed Run 1",
                "recordingStartUnixNano": String(baseNs),
                "sourceMode": "committed",
            ],
            to: bundle1.appendingPathComponent("manifest.json")
        )
        try writeJSON(validSpans, to: bundle1.appendingPathComponent("spans.json"))

        let rec1 = try OrganismTraceImporter.importRecording(bundleURL: bundle1, repoRoot: repo)
        let expectedCommittedSnap = OrganismSnapshotIdentity.committedId(gitRevision: commit)
        XCTAssertEqual(rec1.snapshotId, expectedCommittedSnap)
        XCTAssertEqual(rec1.sourceKind, .committed)
        XCTAssertEqual(rec1.gitRevision, commit)

        // Customize saved camera on the snapshot to prove second import reuses it without overwriting.
        let customCamera = OrganismCameraState(
            position: OrganismVec3(x: 11, y: 22, z: 33),
            target: OrganismVec3(x: 1, y: 2, z: 3),
            fov: 52
        )
        try OrganismStorage.updateCamera(customCamera, snapshotId: expectedCommittedSnap, in: repo)

        let bundle2 = try makeTempBundleDir(name: "committed-run-2")
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "recordingId": "rec-committed-2",
                "name": "Committed Run 2",
                "recordingStartUnixNano": baseNs, // Also verify numeric integer recordingStartUnixNano
                "sourceMode": "committed",
            ],
            to: bundle2.appendingPathComponent("manifest.json")
        )
        try writeJSON(validSpans, to: bundle2.appendingPathComponent("spans.json"))
        let rec2 = try OrganismTraceImporter.importRecording(bundleURL: bundle2, repoRoot: repo)
        XCTAssertEqual(rec2.snapshotId, expectedCommittedSnap)

        try assertSharedSnapshotArtifacts(repo: repo, first: rec1, snapshotId: expectedCommittedSnap, camera: customCamera)
    }

    private func assertSharedSnapshotArtifacts(
        repo: URL, first rec1: OrganismImportedRecording, snapshotId expectedCommittedSnap: String, camera customCamera: OrganismCameraState
    ) throws {
        // Verify ONE shared snapshot artifact with preserved camera, and TWO separate recording artifacts.
        let snapshots = OrganismStorage.listSnapshots(in: repo)
        XCTAssertEqual(snapshots.count, 1)
        let loadedSnapshot = try XCTUnwrap(try OrganismStorage.loadSnapshot(snapshotId: expectedCommittedSnap, in: repo))
        XCTAssertEqual(loadedSnapshot.layout.camera, customCamera)

        let recordings = OrganismTraceImporter.loadRecordings(in: repo)
        XCTAssertEqual(recordings.count, 2)
        XCTAssertEqual(Set(recordings.map(\.recordingId)), ["rec-committed-1", "rec-committed-2"])

        let snapshotFiles = try FileManager.default.contentsOfDirectory(atPath: ProjectPaths.organismSnapshotsFolder(repo).path)
            .filter { $0.hasSuffix(".json") }
        let recordingFiles = try FileManager.default.contentsOfDirectory(atPath: ProjectPaths.organismRecordingsFolder(repo).path)
            .filter { $0.hasSuffix(".json") }
        XCTAssertEqual(snapshotFiles.count, 1)
        XCTAssertEqual(recordingFiles.count, 2)

        // Verify loadRecording + deleteRecording.
        let reloaded = try XCTUnwrap(try OrganismTraceImporter.loadRecording(id: "rec-committed-1", in: repo))
        XCTAssertEqual(reloaded.recordingId, "rec-committed-1")
        XCTAssertNil(rec1.boundaryRules)
        XCTAssertEqual(reloaded.boundaryRules, OrganismBoundaryRules(snapshotId: expectedCommittedSnap),
                       "Pre-Atlas recordings must not inherit later snapshot edits")
        try OrganismTraceImporter.deleteRecording(id: "rec-committed-1", in: repo)
        XCTAssertNil(try OrganismTraceImporter.loadRecording(id: "rec-committed-1", in: repo))
        XCTAssertEqual(OrganismTraceImporter.loadRecordings(in: repo).count, 1)
    }
}
