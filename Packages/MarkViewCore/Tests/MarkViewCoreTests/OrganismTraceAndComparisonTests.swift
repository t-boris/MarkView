import Foundation
import XCTest
@testable import MarkViewCore

final class OrganismTraceAndComparisonTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempGitRepo(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-organism-trace-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        try runGit(["init", "-b", "main"], in: dir)
        try runGit(["config", "user.name", "Organism Trace Test"], in: dir)
        try runGit(["config", "user.email", "organism-trace@example.com"], in: dir)
        return dir
    }

    func makeTempBundleDir(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-organism-bundle-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    @discardableResult
    private func runGit(_ args: [String], in dir: URL) throws -> String {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git",
            arguments: ["-C", dir.path] + args,
            timeout: 20
        ))
        guard res.succeeded else {
            throw XCTSkip("git \(args.joined(separator: " ")) failed: \(res.stderr)")
        }
        return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func writeFile(_ relPath: String, content: String, in root: URL) throws {
        try AtomicFile.write(content, to: root.appendingPathComponent(relPath))
    }

    @discardableResult
    private func commitAll(_ message: String, in repo: URL) throws -> String {
        try runGit(["add", "-A"], in: repo)
        try runGit(["commit", "-m", message], in: repo)
        return try runGit(["rev-parse", "HEAD"], in: repo)
    }

    func writeJSON(_ object: Any, to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try AtomicFile.write(data, to: url)
    }

    func otlpAttr(_ key: String, string value: String) -> [String: Any] {
        ["key": key, "value": ["stringValue": value]]
    }

    private func otlpAttr(_ key: String, intString value: Int64) -> [String: Any] {
        ["key": key, "value": ["intValue": String(value)]]
    }

    func otlpAttr(_ key: String, int value: Int) -> [String: Any] {
        ["key": key, "value": ["intValue": value]]
    }

    private func otlpAttr(_ key: String, bool value: Bool) -> [String: Any] {
        ["key": key, "value": ["boolValue": value]]
    }

    private func otlpAttr(_ key: String, double value: Double) -> [String: Any] {
        ["key": key, "value": ["doubleValue": value]]
    }

    func makeOTLPPayload(
        serviceName: String,
        extraResourceAttrs: [[String: Any]] = [],
        spans: [[String: Any]]
    ) -> [String: Any] {
        var resAttrs: [[String: Any]] = [otlpAttr("service.name", string: serviceName)]
        resAttrs.append(contentsOf: extraResourceAttrs)
        return [
            "resourceSpans": [
                [
                    "resource": ["attributes": resAttrs],
                    "scopeSpans": [
                        [
                            "scope": ["name": "test-instrumentation", "version": "1.0.0"],
                            "spans": spans,
                        ],
                    ],
                ],
            ],
        ]
    }

    func makeSpan(
        traceId: String = "4bf92f3577b34da6a3ce929d0e0e4736",
        spanId: String,
        parentSpanId: String? = nil,
        name: String,
        baseNs: Int64,
        startMs: Int64,
        endMs: Int64,
        statusCode: Any = 1,
        statusMessage: String? = nil,
        attributes: [[String: Any]] = [],
        events: [[String: Any]] = [],
        links: [[String: Any]] = []
    ) -> [String: Any] {
        var span: [String: Any] = [
            "traceId": traceId,
            "spanId": spanId,
            "name": name,
            "kind": 1,
            "startTimeUnixNano": String(baseNs + startMs * 1_000_000),
            "endTimeUnixNano": String(baseNs + endMs * 1_000_000),
            "attributes": attributes,
            "events": events,
            "links": links,
        ]
        if let parentSpanId {
            span["parentSpanId"] = parentSpanId
        }
        var status: [String: Any] = ["code": statusCode]
        if let statusMessage {
            status["message"] = statusMessage
        }
        span["status"] = status
        return span
    }

    func createPaymentGoRepo(name: String) throws -> (repo: URL, commit: String) {
        let repo = try makeTempGitRepo(name: name)
        try writeFile("go.mod", content: "module example.com/payments\n\ngo 1.22\n", in: repo)
        try writeFile(
            "internal/payment/handler.go",
            content: """
            package payment

            import "example.com/payments/internal/storage"

            func CreatePayment(repo *storage.Repo, amount int) error {
                svc := &Service{repo: repo}
                return svc.Authorize(amount)
            }
            """,
            in: repo
        )
        try writeFile(
            "internal/payment/service.go",
            content: """
            package payment

            import (
                "example.com/payments/internal/adapter"
                "example.com/payments/internal/storage"
            )

            type Service struct {
                repo    *storage.Repo
                gateway *adapter.Gateway
            }

            func (s *Service) Authorize(amount int) error {
                if err := s.CheckFraud(amount); err != nil {
                    return err
                }
                if err := s.CheckBalance(amount); err != nil {
                    return err
                }
                if err := s.gateway.Charge(amount); err != nil {
                    return err
                }
                return s.repo.InsertPayment(amount)
            }

            func (s *Service) CheckFraud(amount int) error {
                return nil
            }

            func (s *Service) CheckBalance(amount int) error {
                return nil
            }
            """,
            in: repo
        )
        try writeFile(
            "internal/adapter/gateway.go",
            content: """
            package adapter

            type Gateway struct{}

            func (g *Gateway) Charge(amount int) error {
                return nil
            }
            """,
            in: repo
        )
        try writeFile(
            "internal/storage/payments_repo.go",
            content: """
            package storage

            type Repo struct{}

            func (r *Repo) InsertPayment(amount int) error {
                return nil
            }
            """,
            in: repo
        )
        try writeFile(
            "internal/audit/logger.go",
            content: """
            package audit

            func RecordEvent(event string) {}
            """,
            in: repo
        )
        let commit = try commitAll("Initial Go payment service", in: repo)
        return (repo, commit)
    }

    // MARK: - Test 1: Manifest & Snapshot Rejection Rules + Artifact Reuse (DEC-006, DEC-007)

    func testManifestAndSnapshotRejectionRulesAndArtifactReuse() throws {
        let (repo, commit) = try createPaymentGoRepo(name: "rejections")
        let baseNs: Int64 = 1_733_800_000_000_000_000
        let validSpans = makeOTLPPayload(
            serviceName: "payment-service",
            extraResourceAttrs: [otlpAttr("markview.git.commit", string: commit)],
            spans: [
                makeSpan(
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
                ),
            ]
        )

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

        // Fail-closed verification: zero recordings or snapshots persisted during rejected imports!
        XCTAssertTrue(OrganismTraceImporter.loadRecordings(in: repo).isEmpty)
        XCTAssertTrue(OrganismStorage.listSnapshots(in: repo).isEmpty)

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

    // MARK: - Test 2: 3-Tier Mapping Precedence, Multi-Language Parity, Immutability & Observation Gaps

    func testThreeTierMappingPrecedenceMultiLanguageImmutabilityAndObservationGaps() throws {
        // --- A. Go repository ---
        let (goRepo, goCommit) = try createPaymentGoRepo(name: "mapping-go")
        // Add two identically named files in different folders to test ambiguous suffix rejection.
        try writeFile("pkg/alpha/common.go", content: "package alpha\nfunc Shared() {}\n", in: goRepo)
        try writeFile("pkg/beta/common.go", content: "package beta\nfunc Shared() {}\n", in: goRepo)
        let goCommit2 = try commitAll("Add ambiguous common files", in: goRepo)
        XCTAssertNotEqual(goCommit, goCommit2)

        let initialMappings = OrganismMappingTable(
            serviceOperations: [
                OrganismServiceOperationMapping(
                    id: "op-fn",
                    service: "payment-service",
                    operation: "override.to.audit",
                    targetKind: "function",
                    filePath: "internal/audit/logger.go",
                    functionName: "RecordEvent"
                ),
                OrganismServiceOperationMapping(
                    id: "op-file",
                    service: "payment-service",
                    operation: "map.to.file",
                    targetKind: "file",
                    filePath: "internal/storage/payments_repo.go",
                    line: 5
                ),
                OrganismServiceOperationMapping(
                    id: "op-mod",
                    service: "payment-service",
                    operation: "map.to.module",
                    targetKind: "module",
                    modulePath: "internal/adapter"
                ),
            ],
            serviceModules: [
                OrganismServiceModuleMapping(
                    id: "svc-mod",
                    service: "payment-service",
                    modulePath: "internal/payment"
                ),
                // Ambiguous service-only mapping (two different modules for the same service) must NOT guess.
                OrganismServiceModuleMapping(
                    id: "ambig-1",
                    service: "ambiguous-service",
                    modulePath: "pkg/alpha"
                ),
                OrganismServiceModuleMapping(
                    id: "ambig-2",
                    service: "ambiguous-service",
                    modulePath: "pkg/beta"
                ),
            ]
        )
        try OrganismTraceImporter.saveMappings(initialMappings, in: goRepo)
        XCTAssertEqual(OrganismTraceImporter.loadMappings(in: goRepo), initialMappings)

        let baseNs: Int64 = 1_733_810_000_000_000_000
        let goSpansPayload: [String: Any] = [
            "resourceSpans": [
                [
                    "resource": ["attributes": [otlpAttr("service.name", string: "payment-service")]],
                    "scopeSpans": [[
                        "spans": [
                            // Root parent [0..120ms]: Tier 1 (service+op) overrides Tier 2 code attributes!
                            makeSpan(
                                spanId: "0000000000000010",
                                name: "override.to.audit",
                                baseNs: baseNs,
                                startMs: 0,
                                endMs: 120,
                                attributes: [
                                    otlpAttr("code.file.path", string: "internal/payment/handler.go"),
                                    otlpAttr("code.function.name", string: "CreatePayment"),
                                    otlpAttr("code.line.number", intString: 5),
                                ]
                            ),
                            // Child 1 [5..25ms]: Tier 2 modern attributes with Go receiver `(*Gateway).Charge` & absolute path
                            makeSpan(
                                spanId: "0000000000000011",
                                parentSpanId: "0000000000000010",
                                name: "gateway.charge",
                                baseNs: baseNs,
                                startMs: 5,
                                endMs: 25,
                                attributes: [
                                    otlpAttr("code.file.path", string: "/Users/dev/payments/internal/adapter/gateway.go"),
                                    otlpAttr("code.function.name", string: "example.com/payments/internal/adapter.(*Gateway).Charge"),
                                    otlpAttr("code.line.number", int: 6),
                                ]
                            ),
                            // Child 2 [25..45ms]: Tier 2 LEGACY attributes (`code.filepath`, `code.function`, `code.lineno`)
                            makeSpan(
                                spanId: "0000000000000012",
                                parentSpanId: "0000000000000010",
                                name: "repo.insert",
                                baseNs: baseNs,
                                startMs: 25,
                                endMs: 45,
                                attributes: [
                                    otlpAttr("code.filepath", string: "internal/storage/payments_repo.go"),
                                    otlpAttr("code.function", string: "InsertPayment"),
                                    otlpAttr("code.lineno", intString: 5),
                                ]
                            ),
                            // Child 3 [45..60ms]: Tier 3 service-only fallback (no Tier 1 match, ambiguous code.filepath)
                            makeSpan(
                                spanId: "0000000000000013",
                                parentSpanId: "0000000000000010",
                                name: "unlisted.op",
                                baseNs: baseNs,
                                startMs: 45,
                                endMs: 60,
                                attributes: [
                                    otlpAttr("code.filepath", string: "common.go"),
                                ]
                            ),
                            // Child 4 [60..75ms]: Tier 1 file precision & module precision checks
                            makeSpan(
                                spanId: "0000000000000014",
                                parentSpanId: "0000000000000010",
                                name: "map.to.file",
                                baseNs: baseNs,
                                startMs: 60,
                                endMs: 75
                            ),
                            // [75..100ms]: UNOBSERVED GAP (no child span recorded!)
                            // Child 5 [100..115ms]: Tier 1 module precision
                            makeSpan(
                                spanId: "0000000000000015",
                                parentSpanId: "0000000000000010",
                                name: "map.to.module",
                                baseNs: baseNs,
                                startMs: 100,
                                endMs: 115
                            ),
                        ],
                    ]],
                ],
                [
                    "resource": ["attributes": [otlpAttr("service.name", string: "ambiguous-service")]],
                    "scopeSpans": [[
                        "spans": [
                            // Unmapped child of root [60..75ms] -> overlaps child 4; wait: place at [75..85ms] to distinguish
                            // unmapped span [75..85ms] from true unobserved gap [85..100ms]!
                            makeSpan(
                                spanId: "0000000000000016",
                                parentSpanId: "0000000000000010",
                                name: "external.opaque.call",
                                baseNs: baseNs,
                                startMs: 75,
                                endMs: 85,
                                attributes: [
                                    otlpAttr("code.file.path", string: "common.go"),
                                ]
                            ),
                        ],
                    ]],
                ],
            ],
        ]

        let goBundle1 = try makeTempBundleDir(name: "go-map-1")
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": goCommit2,
                "recordingId": "rec-go-map-1",
                "name": "Go Mapping Precedence 1",
                "recordingStartUnixNano": String(baseNs),
            ],
            to: goBundle1.appendingPathComponent("manifest.json")
        )
        try writeJSON(goSpansPayload, to: goBundle1.appendingPathComponent("spans.json"))

        let rec1 = try OrganismTraceImporter.importRecording(bundleURL: goBundle1, repoRoot: goRepo)
        let byId1 = Dictionary(uniqueKeysWithValues: rec1.spans.map { ($0.spanId, $0) })

        // Verify Tier 1 beat Tier 2!
        let s10 = try XCTUnwrap(byId1["0000000000000010"])
        XCTAssertEqual(s10.resolution.status, .mapped)
        XCTAssertEqual(s10.resolution.source, .projectServiceOperation)
        XCTAssertEqual(s10.resolution.precision, .function)
        XCTAssertEqual(s10.resolution.filePath, "internal/audit/logger.go")
        XCTAssertEqual(s10.resolution.label, "RecordEvent")

        // Verify Tier 2 modern attributes + Go receiver + absolute path
        let s11 = try XCTUnwrap(byId1["0000000000000011"])
        XCTAssertEqual(s11.resolution.source, .codeAttributes)
        XCTAssertEqual(s11.resolution.precision, .function)
        XCTAssertEqual(s11.resolution.filePath, "internal/adapter/gateway.go")
        XCTAssertEqual(s11.resolution.label, "Gateway.Charge")
        XCTAssertEqual(s11.resolution.line, 6)

        // Verify Tier 2 legacy attributes (`code.filepath`, `code.function`, `code.lineno`)
        let s12 = try XCTUnwrap(byId1["0000000000000012"])
        XCTAssertEqual(s12.resolution.source, .codeAttributes)
        XCTAssertEqual(s12.resolution.precision, .function)
        XCTAssertEqual(s12.resolution.filePath, "internal/storage/payments_repo.go")
        XCTAssertEqual(s12.resolution.label, "Repo.InsertPayment")

        // Verify Tier 3 service-only module fallback when code attrs are ambiguous
        let s13 = try XCTUnwrap(byId1["0000000000000013"])
        XCTAssertEqual(s13.resolution.source, .projectServiceOnly)
        XCTAssertEqual(s13.resolution.precision, .module)
        XCTAssertEqual(s13.resolution.moduleId, "mod:internal/payment")
        XCTAssertNil(s13.resolution.fileId)
        XCTAssertNil(s13.resolution.functionId)

        // Verify Tier 1 file precision & module precision
        let s14 = try XCTUnwrap(byId1["0000000000000014"])
        XCTAssertEqual(s14.resolution.source, .projectServiceOperation)
        XCTAssertEqual(s14.resolution.precision, .file)
        XCTAssertEqual(s14.resolution.filePath, "internal/storage/payments_repo.go")
        XCTAssertNil(s14.resolution.functionId)

        let s15 = try XCTUnwrap(byId1["0000000000000015"])
        XCTAssertEqual(s15.resolution.source, .projectServiceOperation)
        XCTAssertEqual(s15.resolution.precision, .module)
        XCTAssertEqual(s15.resolution.moduleId, "mod:internal/adapter")

        // Verify ambiguous service-only + ambiguous code path stays UNMAPPED!
        let s16 = try XCTUnwrap(byId1["0000000000000016"])
        XCTAssertEqual(s16.resolution.status, .unmapped)
        XCTAssertEqual(s16.resolution.source, .none)
        XCTAssertEqual(s16.resolution.precision, .none)

        // Verify unmapped span [75..85ms] is DISTINCT from unobserved gaps ([0..5ms], [85..100ms], [115..120ms])!
        let frameAtUnmapped = OrganismPlaybackEngine.evaluate(recording: rec1, at: 80.0)
        XCTAssertEqual(frameAtUnmapped.activeUnmappedSpanKeys, [s16.spanKey])
        XCTAssertTrue(frameAtUnmapped.activeGapIds.isEmpty, "Unmapped observed span must NOT appear as an observation gap")

        let frameAtGap = OrganismPlaybackEngine.evaluate(recording: rec1, at: 92.0)
        XCTAssertTrue(frameAtGap.activeUnmappedSpanKeys.isEmpty)
        XCTAssertEqual(frameAtGap.activeGapIds.count, 1)
        let gap85to100 = try XCTUnwrap(rec1.observationGaps.first { $0.id == frameAtGap.activeGapIds[0] })
        XCTAssertEqual(gap85to100.startOffsetMs, 85.0, accuracy: 0.01)
        XCTAssertEqual(gap85to100.endOffsetMs, 100.0, accuracy: 0.01)

        // Verify IMMUTABILITY after import: edit `.dde/organism/trace-mappings.json`, reload rec1 -> UNCHANGED!
        let editedMappings = OrganismMappingTable(
            serviceOperations: [
                OrganismServiceOperationMapping(
                    id: "op-fn-changed",
                    service: "payment-service",
                    operation: "override.to.audit",
                    targetKind: "function",
                    filePath: "internal/payment/handler.go",
                    functionName: "CreatePayment"
                ),
            ],
            serviceModules: []
        )
        try OrganismTraceImporter.saveMappings(editedMappings, in: goRepo)

        let reloadedRec1 = try XCTUnwrap(try OrganismTraceImporter.loadRecording(id: "rec-go-map-1", in: goRepo))
        let reloadedS10 = try XCTUnwrap(reloadedRec1.spans.first { $0.spanId == "0000000000000010" })
        let reloadedS13 = try XCTUnwrap(reloadedRec1.spans.first { $0.spanId == "0000000000000013" })
        XCTAssertEqual(reloadedS10.resolution.filePath, "internal/audit/logger.go", "Editing mappings after import must NOT alter existing recording")
        XCTAssertEqual(reloadedS13.resolution.source, .projectServiceOnly, "Existing recording must keep its frozen Tier 3 mapping")
        XCTAssertEqual(reloadedRec1.appliedMappings, initialMappings)

        // Importing a NEW recording after the edit uses the updated project mappings.
        let goBundle2 = try makeTempBundleDir(name: "go-map-2")
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": goCommit2,
                "recordingId": "rec-go-map-2",
                "name": "Go Mapping Precedence 2",
                "recordingStartUnixNano": String(baseNs),
            ],
            to: goBundle2.appendingPathComponent("manifest.json")
        )
        try writeJSON(goSpansPayload, to: goBundle2.appendingPathComponent("spans.json"))
        let rec2 = try OrganismTraceImporter.importRecording(bundleURL: goBundle2, repoRoot: goRepo)
        let rec2S10 = try XCTUnwrap(rec2.spans.first { $0.spanId == "0000000000000010" })
        let rec2S13 = try XCTUnwrap(rec2.spans.first { $0.spanId == "0000000000000013" })
        XCTAssertEqual(rec2S10.resolution.filePath, "internal/payment/handler.go")
        XCTAssertEqual(rec2S13.resolution.status, .unmapped)

        // --- B. Python repository (verify identical rules in a second programming language!) ---
        let pyRepo = try makeTempGitRepo(name: "mapping-python")
        try writeFile(
            "payments/api.py",
            content: """
            from payments.gateway import StripeAdapter

            def create_payment(amount: int) -> bool:
                adapter = StripeAdapter()
                return adapter.charge(amount)
            """,
            in: pyRepo
        )
        try writeFile(
            "payments/gateway.py",
            content: """
            class StripeAdapter:
                def charge(self, amount: int) -> bool:
                    return amount > 0
            """,
            in: pyRepo
        )
        try writeFile("notes/readme.custom", content: "unparsed text file\nline 2\n", in: pyRepo)
        let pyCommit = try commitAll("Initial Python payment service", in: pyRepo)

        // Also test profile-doc §6.1 JSON authoring format for `.dde/organism/trace-mappings.json`.
        let profileFormatMappingsJSON: [String: Any] = [
            "schemaVersion": 1,
            "mappings": [
                [
                    "service": "py-payments",
                    "operation": "POST /pay",
                    "target": [
                        "kind": "function",
                        "filePath": "payments/api.py",
                        "functionName": "create_payment",
                    ],
                ],
                [
                    "service": "py-payments",
                    "target": [
                        "kind": "module",
                        "modulePath": "payments",
                    ],
                ],
            ],
        ]
        try writeJSON(profileFormatMappingsJSON, to: ProjectPaths.organismMappingsFile(pyRepo))

        let pySpansPayload = makeOTLPPayload(
            serviceName: "py-payments",
            spans: [
                // Tier 1 service+op
                makeSpan(spanId: "1000000000000001", name: "POST /pay", baseNs: baseNs, startMs: 0, endMs: 50),
                // Tier 2 modern attributes (`code.file.path`, `code.function.name`, `code.line.number`)
                makeSpan(
                    spanId: "1000000000000002",
                    parentSpanId: "1000000000000001",
                    name: "stripe.charge",
                    baseNs: baseNs,
                    startMs: 5,
                    endMs: 20,
                    attributes: [
                        otlpAttr("code.file.path", string: "/srv/app/payments/gateway.py"),
                        otlpAttr("code.function.name", string: "payments.gateway.StripeAdapter.charge"),
                        otlpAttr("code.line.number", int: 3),
                    ]
                ),
                // Tier 2 legacy attributes (`code.filepath`, `code.lineno` without function name -> upgrades via line range!)
                makeSpan(
                    spanId: "1000000000000003",
                    parentSpanId: "1000000000000001",
                    name: "legacy.line.only",
                    baseNs: baseNs,
                    startMs: 20,
                    endMs: 30,
                    attributes: [
                        otlpAttr("code.filepath", string: "payments/gateway.py"),
                        otlpAttr("code.lineno", intString: 3),
                    ]
                ),
                // Tier 2 file-only precision on unparsed file
                makeSpan(
                    spanId: "1000000000000004",
                    parentSpanId: "1000000000000001",
                    name: "read.custom",
                    baseNs: baseNs,
                    startMs: 30,
                    endMs: 40,
                    attributes: [
                        otlpAttr("code.file.path", string: "notes/readme.custom"),
                        otlpAttr("code.line.number", int: 2),
                    ]
                ),
                // Tier 3 service-only fallback
                makeSpan(
                    spanId: "1000000000000005",
                    parentSpanId: "1000000000000001",
                    name: "misc.work",
                    baseNs: baseNs,
                    startMs: 40,
                    endMs: 48
                ),
            ]
        )

        let pyBundle = try makeTempBundleDir(name: "py-map")
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": pyCommit,
                "recordingId": "rec-py-map",
                "name": "Python Mapping Test",
                "recordingStartUnixNano": String(baseNs),
            ],
            to: pyBundle.appendingPathComponent("manifest.json")
        )
        try writeJSON(pySpansPayload, to: pyBundle.appendingPathComponent("spans.json"))

        let pyRec = try OrganismTraceImporter.importRecording(bundleURL: pyBundle, repoRoot: pyRepo)
        let pyById = Dictionary(uniqueKeysWithValues: pyRec.spans.map { ($0.spanId, $0) })

        XCTAssertEqual(pyById["1000000000000001"]?.resolution.source, .projectServiceOperation)
        XCTAssertEqual(pyById["1000000000000001"]?.resolution.precision, .function)
        XCTAssertEqual(pyById["1000000000000001"]?.resolution.filePath, "payments/api.py")

        XCTAssertEqual(pyById["1000000000000002"]?.resolution.source, .codeAttributes)
        XCTAssertEqual(pyById["1000000000000002"]?.resolution.precision, .function)
        XCTAssertEqual(pyById["1000000000000002"]?.resolution.label, "StripeAdapter.charge")
        XCTAssertEqual(pyById["1000000000000002"]?.resolution.line, 3)

        XCTAssertEqual(pyById["1000000000000003"]?.resolution.source, .codeAttributes)
        XCTAssertEqual(pyById["1000000000000003"]?.resolution.precision, .function)
        XCTAssertEqual(pyById["1000000000000003"]?.resolution.label, "StripeAdapter.charge")

        XCTAssertEqual(pyById["1000000000000004"]?.resolution.source, .codeAttributes)
        XCTAssertEqual(pyById["1000000000000004"]?.resolution.precision, .file)
        XCTAssertEqual(pyById["1000000000000004"]?.resolution.filePath, "notes/readme.custom")
        XCTAssertEqual(pyById["1000000000000004"]?.resolution.line, 2)

        XCTAssertEqual(pyById["1000000000000005"]?.resolution.source, .projectServiceOnly)
        XCTAssertEqual(pyById["1000000000000005"]?.resolution.precision, .module)
        XCTAssertEqual(pyById["1000000000000005"]?.resolution.moduleId, "mod:payments")
    }

    // MARK: - Test 3: Playback Signals, Seeking & Next-Event Stepping (DEC-009, REQ-005)

    func testMessageBindingsFromOldCaptureAndNewAnnotation() throws {
        let (repo, commit) = try createPaymentGoRepo(name: "binding")
        let bundle = try makeTempBundleDir(name: "capture")
        let snapshot = "commit:" + commit
        func ingest(_ id: String, _ attributes: [[String: Any]]) throws -> OrganismImportedRecording {
            try writeJSON(["schemaVersion": 1, "gitCommit": commit, "recordingId": id],
                          to: bundle.appendingPathComponent("manifest.json"))
            let event: [String: Any] = [
                "name": "markview.message.send", "timeUnixNano": "2000001",
                "attributes": attributes + [otlpAttr("messaging.destination.name", string: "orders.created"),
                                            otlpAttr("order.cents", int: 1500)]
            ]
            let span = makeSpan(spanId: "0000000000000001", name: "submit", baseNs: 1, startMs: 0, endMs: 10,
                                attributes: [otlpAttr("legacy.span", int: 0), otlpAttr("markview.step.key", string: "submit"),
                                             otlpAttr("markview.attempt", int: 1)], events: [event])
            try writeJSON(makeOTLPPayload(serviceName: "orders", spans: [span]), to: bundle.appendingPathComponent("spans.json"))
            return try OrganismTraceImporter.importRecording(bundleURL: bundle, repoRoot: repo)
        }
        let old = try ingest("old", [otlpAttr("legacy.order_id", string: "42")])
        XCTAssertEqual(old.spans.first?.events.first?.bindings, [])
        // Exercise the original persisted shape, before attribute types and field evidence.
        var legacy = old
        legacy.spans[0].events[0].attributeTypes = nil
        legacy.spans[0].events[0].bindings = nil
        let file = ProjectPaths.organismRecordingsFolder(repo)
            .appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: "old") + ".json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try AtomicFile.write(encoder.encode(legacy), to: file)
        let rule = ["snapshotId": snapshot, "service": "orders", "operation": "submit", "direction": "send",
                    "destination": "orders.created", "attribute": "legacy.order_id", "field": "id"]
        func changed(_ fields: [String: String]) -> [String: String] { rule.merging(fields) { _, new in new } }
        let wrong = [["snapshotId": "local:" + commit + ":abcdef"], ["operation": "cancel"], ["direction": "receive"],
                     ["service": "risk"], ["destination": "audit"]].map { changed($0) }
        let path = ProjectPaths.organismMappingsFile(repo)
        func load(_ rules: [[String: String]]) throws -> OrganismSpanEvent {
            try writeJSON(["schemaVersion": 1, "payloadMappings": rules], to: path)
            let run = try XCTUnwrap(OrganismTraceImporter.loadRecording(id: "old", in: repo))
            return try XCTUnwrap(run.spans.first?.events.first)
        }
        XCTAssertEqual(try load(wrong).bindings, [])
        let spanRule = changed(["attribute": "legacy.span", "field": "counter", "scope": "span"])
        let mapped = try load(wrong + [rule, spanRule])
        let prior = try XCTUnwrap(mapped.bindings?.first { $0.field == "id" })
        XCTAssertEqual(prior.status, .captured)
        XCTAssertNil(prior.valueType)
        XCTAssertNil(prior.annotation)
        XCTAssertEqual(prior.mappings.map(\.snapshotId), [snapshot])
        XCTAssertEqual(mapped.bindings?.first { $0.scope == "span" }?.status, .captured)
        XCTAssertEqual(mapped.attributes[prior.attribute], "42")
        _ = try load([rule]) // Keep the older alias active for both recordings.
        let modern = try ingest("new", [
            otlpAttr("order.key", string: "42"), otlpAttr("markview.payload.field.order.key", string: "id"),
            otlpAttr("markview.payload.field.missing", string: "address"),
            otlpAttr("http.request.header.authorization", string: "private-marker"),
            otlpAttr("markview.payload.field.http.request.header.authorization", string: "auth"),
            otlpAttr("document.body", string: "private-marker"),
            otlpAttr("zero", int: 0), otlpAttr("markview.payload.field.zero", string: "count"),
            otlpAttr("empty", string: ""), otlpAttr("markview.payload.field.empty", string: "text"),
            ["key": "data", "value": ["bytesValue": "NDI="]], otlpAttr("markview.payload.field.data", string: "wire")
        ])
        let event = try XCTUnwrap(modern.spans.first?.events.first)
        let bindings = try XCTUnwrap(event.bindings)
        let current = try XCTUnwrap(bindings.first { $0.field == prior.field })
        XCTAssertEqual(current.annotation, "markview.payload.field.order.key")
        XCTAssertTrue(current.mappings.isEmpty)
        XCTAssertEqual(current.status, .captured)
        XCTAssertEqual(event.attributes[current.attribute], mapped.attributes[prior.attribute])
        XCTAssertEqual(bindings.first { $0.field == "address" }?.status, .unavailable)
        XCTAssertEqual(bindings.first { $0.field == "auth" }?.status, .redacted)
        XCTAssertEqual(bindings.first { $0.field == "wire" }?.valueType, "bytes")
        XCTAssertEqual(bindings.filter { $0.status == .captured }.count, 4)
        XCTAssertEqual(event.attributes["order.cents"], "1500")
        XCTAssertFalse(bindings.contains { $0.attribute == "order.cents" })
        XCTAssertFalse(String(decoding: try encoder.encode(modern), as: UTF8.self).contains("private-marker"))
        let reloaded = try XCTUnwrap(OrganismTraceImporter.loadRecording(id: "old", in: repo))
        func compareCrossing(_ candidate: OrganismImportedRecording) throws -> OrganismMessageComparison {
            try XCTUnwrap(OrganismComparisonEngine.compare(reloaded, candidate).pairs.first?.crossings.first)
        }
        let crossing = try compareCrossing(modern)
        let results = Dictionary(uniqueKeysWithValues: crossing.fields.map { ($0.name, $0.result) })
        XCTAssertEqual(results, ["id": .unchanged, "address": .unavailable, "auth": .unavailable,
                                 "count": .unavailable, "text": .unavailable, "wire": .unavailable])
        var changedValue = modern
        changedValue.spans[0].events[0].attributes["order.key"] = ""
        XCTAssertEqual(try compareCrossing(changedValue).fields.first { $0.name == "id" }?.result, .changed)
        let divergence = try XCTUnwrap(OrganismComparisonEngine.compare(reloaded, changedValue).divergences.first)
        XCTAssertEqual(divergence.kind, .payloadChanged)
        XCTAssertEqual(divergence.eventIdA, crossing.eventIdA)
        XCTAssertEqual(divergence.eventIdB, crossing.eventIdB)
        XCTAssertEqual(divergence.offsetMs, 2, accuracy: 0.000001)
        changedValue.spans[0].events[0].attributes.removeValue(forKey: "order.key")
        XCTAssertEqual(try compareCrossing(changedValue).fields.first { $0.name == "id" }?.result, .unavailable)
        var conflicting = modern
        if let index = conflicting.spans[0].events[0].bindings?.firstIndex(where: { $0.field == "id" }) {
            conflicting.spans[0].events[0].bindings?[index].status = .conflict
        }
        XCTAssertEqual(try compareCrossing(conflicting).fields.first { $0.name == "id" }?.result, .unavailable)
        var repeated = modern
        repeated.spans[0].events.append(event)
        XCTAssertEqual(try OrganismComparisonEngine.compare(reloaded, repeated).pairs.first?.crossings, [])
        repeated.spans[0].events[1].kind = .messageReceive
        XCTAssertEqual(try compareCrossing(repeated), crossing)
        repeated.spans[0].events[0].destination = "another.topic"
        XCTAssertEqual(try OrganismComparisonEngine.compare(reloaded, repeated).pairs.first?.crossings, [])
        XCTAssertEqual(try load([rule, changed(["field": "amount"])]).bindings?.map(\.status), [.conflict, .conflict])
        _ = try load([changed(["attribute": "order.key"])])
        func newClaims() throws -> [OrganismPayloadBinding] {
            let reopened = try OrganismTraceImporter.loadRecording(id: "new", in: repo)
            return try XCTUnwrap(reopened?.spans.first?.events.first?.bindings)
        }
        let agreed = try XCTUnwrap(try newClaims().first { $0.field == "id" })
        XCTAssertEqual(agreed.status, .captured)
        XCTAssertNotNil(agreed.annotation)
        XCTAssertEqual(agreed.mappings.count, 1)
        _ = try load([changed(["attribute": "order.cents"])])
        XCTAssertEqual(try newClaims().filter { $0.field == "id" }.map(\.status), [.conflict, .conflict])
    }

    func testEventIdentityAndAmbiguousDeliveriesAcrossReopen() throws {
        let (repo, commit) = try createPaymentGoRepo(name: "multiple")
        let bundle = try makeTempBundleDir(name: "messages")
        try writeJSON(["schemaVersion": 1, "gitCommit": commit, "recordingId": "multiple"],
                      to: bundle.appendingPathComponent("manifest.json"))
        func message(_ direction: String, _ id: String?, _ ms: Int) -> [String: Any] {
            ["name": "markview.message." + direction, "timeUnixNano": String(ms * 1_000_000 + 1),
             "attributes": id.map { [otlpAttr("markview.message.id", string: $0)] } ?? []]
        }
        let parent = "0000000000000001"
        let spans = [
            makeSpan(spanId: parent, name: "publish", baseNs: 1, startMs: 0, endMs: 10, events: [
                message("send", "alpha", 3), message("send", "beta", 3), message("send", nil, 8),
                message("send", "duplicate", 9), message("send", "duplicate", 9)
            ]),
            makeSpan(spanId: "0000000000000002", parentSpanId: parent, name: "process", baseNs: 1,
                     startMs: 15, endMs: 30, events: [
                         message("receive", "beta", 16), message("receive", nil, 17), message("receive", "alpha", 19),
                         message("receive", "duplicate", 20)
                     ]),
            makeSpan(spanId: "0000000000000003", name: "unrelated", baseNs: 1, startMs: 31, endMs: 35,
                     events: [message("receive", "alpha", 32)])
        ]
        try writeJSON(makeOTLPPayload(serviceName: "orders", spans: spans), to: bundle.appendingPathComponent("spans.json"))
        let run = try OrganismTraceImporter.importRecording(bundleURL: bundle, repoRoot: repo)
        let reopened = try XCTUnwrap(OrganismTraceImporter.loadRecording(id: "multiple", in: repo))
        XCTAssertEqual(run.messageLinks, reopened.messageLinks)
        XCTAssertEqual(run.messageLinks.map(\.messageId), ["beta", "alpha"])
        let sent = OrganismPlaybackEngine.evaluate(recording: reopened, at: 3).occurredMessageEvents
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(run.messageLinks.compactMap(\.sendEventId), sent.reversed().map(\.id))
        XCTAssertEqual(run.messageLinks.map(\.receiveOffsetMs), [16, 19])
        XCTAssertEqual(run.playbackTimestamps, OrganismPlaybackEngine.eventTimestamps(for: run))
        XCTAssertTrue(run.observationGaps.contains { $0.startOffsetMs == 10 && $0.endOffsetMs == 15 && $0.parentSpanKey == nil })
    }

    func testPlaybackSignalsSeekingAndStepping() throws {
        let (repo, commit) = try createPaymentGoRepo(name: "playback")
        let baseNs: Int64 = 1_733_820_000_000_000_000
        let traceId = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

        let spansPayload = makeOTLPPayload(
            serviceName: "payment-service",
            spans: [
                // Root handler [0..220ms]
                makeSpan(
                    traceId: traceId,
                    spanId: "0000000000000001",
                    name: "POST /v1/payments",
                    baseNs: baseNs,
                    startMs: 0,
                    endMs: 220,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/handler.go"),
                        otlpAttr("code.function.name", string: "CreatePayment"),
                    ]
                ),
                // Authorize [10..210ms] emits BOTH a causally linked send (msg-linked) AND an unlinked send (msg-unlinked)
                makeSpan(
                    traceId: traceId,
                    spanId: "0000000000000002",
                    parentSpanId: "0000000000000001",
                    name: "payment.authorize",
                    baseNs: baseNs,
                    startMs: 10,
                    endMs: 210,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/service.go"),
                        otlpAttr("code.function.name", string: "Authorize"),
                    ],
                    events: [
                        [
                            "name": "markview.message.send",
                            "timeUnixNano": String(baseNs + 20 * 1_000_000),
                            "attributes": [
                                otlpAttr("markview.message.id", string: "msg-linked"),
                                otlpAttr("messaging.destination.name", string: "payments.dispatch"),
                            ],
                        ],
                        [
                            "name": "markview.message.send",
                            "timeUnixNano": String(baseNs + 22 * 1_000_000),
                            "attributes": [
                                otlpAttr("markview.message.id", string: "msg-unlinked"),
                                otlpAttr("messaging.destination.name", string: "audit.topic"),
                            ],
                        ],
                    ]
                ),
                // Overlapping normal slow DB span [15..95ms] — NOT a markview.wait!
                makeSpan(
                    traceId: traceId,
                    spanId: "0000000000000003",
                    parentSpanId: "0000000000000002",
                    name: "db.slow_lookup",
                    baseNs: baseNs,
                    startMs: 15,
                    endMs: 95,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/storage/payments_repo.go"),
                        otlpAttr("code.function.name", string: "InsertPayment"),
                    ]
                ),
                // Gateway attempt 1 [30..80ms]: receives msg-linked via explicit span link (different traceId to test spanLink!)
                // and fails with status ERROR + exception event.
                makeSpan(
                    traceId: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
                    spanId: "0000000000000004",
                    name: "gateway.charge",
                    baseNs: baseNs,
                    startMs: 30,
                    endMs: 80,
                    statusCode: "STATUS_CODE_ERROR",
                    statusMessage: "503 transient timeout",
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                        otlpAttr("code.function.name", string: "Charge"),
                        otlpAttr("markview.step.key", string: "payment.gateway.charge"),
                        otlpAttr("markview.attempt", intString: 1),
                    ],
                    events: [
                        [
                            "name": "markview.message.receive",
                            "timeUnixNano": String(baseNs + 34 * 1_000_000),
                            "attributes": [
                                otlpAttr("markview.message.id", string: "msg-linked"),
                                otlpAttr("messaging.destination.name", string: "payments.dispatch"),
                            ],
                        ],
                        [
                            "name": "exception",
                            "timeUnixNano": String(baseNs + 78 * 1_000_000),
                            "attributes": [
                                otlpAttr("exception.type", string: "TransientGatewayTimeout"),
                                otlpAttr("exception.message", string: "upstream 503"),
                            ],
                        ],
                    ],
                    links: [
                        ["traceId": traceId, "spanId": "0000000000000002"],
                    ]
                ),
                // Unrelated span [28..45ms] receiving msg-unlinked with NO parent-child & NO span link!
                makeSpan(
                    traceId: "cccccccccccccccccccccccccccccccc",
                    spanId: "0000000000000005",
                    name: "audit.consume",
                    baseNs: baseNs,
                    startMs: 28,
                    endMs: 45,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/audit/logger.go"),
                        otlpAttr("code.function.name", string: "RecordEvent"),
                    ],
                    events: [
                        [
                            "name": "markview.message.receive",
                            "timeUnixNano": String(baseNs + 32 * 1_000_000),
                            "attributes": [
                                otlpAttr("markview.message.id", string: "msg-unlinked"),
                                otlpAttr("messaging.destination.name", string: "audit.topic"),
                            ],
                        ],
                    ]
                ),
                // Explicit waiting interval [80..145ms]
                makeSpan(
                    traceId: traceId,
                    spanId: "0000000000000006",
                    parentSpanId: "0000000000000002",
                    name: "markview.wait",
                    baseNs: baseNs,
                    startMs: 80,
                    endMs: 145,
                    attributes: [
                        otlpAttr("markview.wait.kind", string: "retry_backoff"),
                    ]
                ),
                // Explicitly linked retry attempt 2 [145..190ms] revisiting the same Charge cell!
                makeSpan(
                    traceId: traceId,
                    spanId: "0000000000000007",
                    parentSpanId: "0000000000000002",
                    name: "gateway.charge",
                    baseNs: baseNs,
                    startMs: 145,
                    endMs: 190,
                    statusCode: 1,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                        otlpAttr("code.function.name", string: "Charge"),
                        otlpAttr("markview.step.key", string: "payment.gateway.charge"),
                        otlpAttr("markview.attempt", intString: 2),
                    ],
                    links: [
                        [
                            "traceId": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
                            "spanId": "0000000000000004",
                            "attributes": [otlpAttr("markview.retry", bool: true)],
                        ],
                    ]
                ),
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

        let rec = try OrganismTraceImporter.importRecording(bundleURL: bundle, repoRoot: repo)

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

    // MARK: - Test 4: Two-Trace Comparison, Payment Acceptance Scenario & Local Untracked Edit Navigation

    func testTwoTraceComparisonPaymentScenarioAndUntrackedLocalEditNavigation() throws {
        let (repo, commit) = try createPaymentGoRepo(name: "comparison")

        // --- A. Full Payment Acceptance Scenario on committed snapshot (REQ-006, DEC-010) ---
        let baseNsA: Int64 = 1_733_830_000_000_000_000
        let baseNsB: Int64 = 1_733_830_500_000_000_000 // 500 seconds later wall-clock; must align at t=0!
        let traceA = "11111111111111111111111111111111"
        let traceB = "22222222222222222222222222222222"

        let spansA = makeOTLPPayload(
            serviceName: "payment-service",
            extraResourceAttrs: [otlpAttr("markview.git.commit", string: commit)],
            spans: [
                makeSpan(
                    traceId: traceA, spanId: "a000000000000001", name: "POST /v1/payments",
                    baseNs: baseNsA, startMs: 5, endMs: 120,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/handler.go"),
                        otlpAttr("code.function.name", string: "CreatePayment"),
                        otlpAttr("code.line.number", int: 5),
                        otlpAttr("markview.step.key", string: "payment.handle"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                makeSpan(
                    traceId: traceA, spanId: "a000000000000002", parentSpanId: "a000000000000001", name: "payment.authorize",
                    baseNs: baseNsA, startMs: 10, endMs: 115,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/service.go"),
                        otlpAttr("code.function.name", string: "Authorize"),
                        otlpAttr("code.line.number", int: 13),
                        otlpAttr("markview.step.key", string: "payment.authorize"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                // Parallel steps in order P1 then P2
                makeSpan(
                    traceId: traceA, spanId: "a000000000000003", parentSpanId: "a000000000000002", name: "payment.fraud",
                    baseNs: baseNsA, startMs: 15, endMs: 35,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/service.go"),
                        otlpAttr("code.function.name", string: "CheckFraud"),
                        otlpAttr("markview.step.key", string: "payment.parallel.p1"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                makeSpan(
                    traceId: traceA, spanId: "a000000000000004", parentSpanId: "a000000000000002", name: "payment.balance",
                    baseNs: baseNsA, startMs: 25, endMs: 45,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/service.go"),
                        otlpAttr("code.function.name", string: "CheckBalance"),
                        otlpAttr("markview.step.key", string: "payment.parallel.p2"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                // Gateway first-attempt success
                makeSpan(
                    traceId: traceA, spanId: "a000000000000005", parentSpanId: "a000000000000002", name: "gateway.charge",
                    baseNs: baseNsA, startMs: 50, endMs: 85, statusCode: 1,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                        otlpAttr("code.function.name", string: "Charge"),
                        otlpAttr("code.line.number", int: 5),
                        otlpAttr("markview.step.key", string: "payment.gateway.charge"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                // DB persistence
                makeSpan(
                    traceId: traceA, spanId: "a000000000000006", parentSpanId: "a000000000000002", name: "db.save_payment",
                    baseNs: baseNsA, startMs: 90, endMs: 110, statusCode: 1,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/storage/payments_repo.go"),
                        otlpAttr("code.function.name", string: "InsertPayment"),
                        otlpAttr("code.line.number", int: 5),
                        otlpAttr("markview.step.key", string: "payment.db.persist"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                // Span missing stepKey -> must stay unpaired with reason .missingFields
                makeSpan(
                    traceId: traceA, spanId: "a000000000000007", parentSpanId: "a000000000000002", name: "unkeyed.debug",
                    baseNs: baseNsA, startMs: 111, endMs: 114
                ),
                // Duplicate key in A (two occurrences of duplicate.step#1) -> must be unpaired with .ambiguousKey
                makeSpan(
                    traceId: traceA, spanId: "a000000000000008", parentSpanId: "a000000000000002", name: "dup.work",
                    baseNs: baseNsA, startMs: 46, endMs: 48,
                    attributes: [
                        otlpAttr("markview.step.key", string: "duplicate.step"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                makeSpan(
                    traceId: traceA, spanId: "a000000000000009", parentSpanId: "a000000000000002", name: "dup.work",
                    baseNs: baseNsA, startMs: 48, endMs: 49,
                    attributes: [
                        otlpAttr("markview.step.key", string: "duplicate.step"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
            ]
        )

        let spansB = makeOTLPPayload(
            serviceName: "payment-service",
            extraResourceAttrs: [otlpAttr("markview.git.commit", string: commit)],
            spans: [
                makeSpan(
                    traceId: traceB, spanId: "b000000000000001", name: "POST /v1/payments",
                    baseNs: baseNsB, startMs: 5, endMs: 240,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/handler.go"),
                        otlpAttr("code.function.name", string: "CreatePayment"),
                        otlpAttr("code.line.number", int: 5),
                        otlpAttr("markview.step.key", string: "payment.handle"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                makeSpan(
                    traceId: traceB, spanId: "b000000000000002", parentSpanId: "b000000000000001", name: "payment.authorize",
                    baseNs: baseNsB, startMs: 12, endMs: 225,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/service.go"),
                        otlpAttr("code.function.name", string: "Authorize"),
                        otlpAttr("code.line.number", int: 13),
                        otlpAttr("markview.step.key", string: "payment.authorize"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                // Parallel steps in REVERSED order: P2 starts at 15ms, P1 starts at 25ms!
                makeSpan(
                    traceId: traceB, spanId: "b000000000000004", parentSpanId: "b000000000000002", name: "payment.balance",
                    baseNs: baseNsB, startMs: 15, endMs: 35,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/service.go"),
                        otlpAttr("code.function.name", string: "CheckBalance"),
                        otlpAttr("markview.step.key", string: "payment.parallel.p2"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                makeSpan(
                    traceId: traceB, spanId: "b000000000000003", parentSpanId: "b000000000000002", name: "payment.fraud",
                    baseNs: baseNsB, startMs: 25, endMs: 45,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/payment/service.go"),
                        otlpAttr("code.function.name", string: "CheckFraud"),
                        otlpAttr("markview.step.key", string: "payment.parallel.p1"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                // Gateway attempt 1 hits transient error
                makeSpan(
                    traceId: traceB, spanId: "b000000000000005", parentSpanId: "b000000000000002", name: "gateway.charge",
                    baseNs: baseNsB, startMs: 50, endMs: 80, statusCode: 2, statusMessage: "upstream 503",
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                        otlpAttr("code.function.name", string: "Charge"),
                        otlpAttr("code.line.number", int: 5),
                        otlpAttr("markview.step.key", string: "payment.gateway.charge"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                // Explicit backoff wait [80..145ms]
                makeSpan(
                    traceId: traceB, spanId: "b000000000000006", parentSpanId: "b000000000000002", name: "markview.wait",
                    baseNs: baseNsB, startMs: 80, endMs: 145, statusCode: 1,
                    attributes: [
                        otlpAttr("markview.wait.kind", string: "retry_backoff"),
                        otlpAttr("markview.step.key", string: "payment.gateway.backoff"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                // Explicitly linked retry attempt 2 [145..190ms] succeeds!
                makeSpan(
                    traceId: traceB, spanId: "b000000000000007", parentSpanId: "b000000000000002", name: "gateway.charge",
                    baseNs: baseNsB, startMs: 145, endMs: 190, statusCode: 1,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                        otlpAttr("code.function.name", string: "Charge"),
                        otlpAttr("code.line.number", int: 5),
                        otlpAttr("markview.step.key", string: "payment.gateway.charge"),
                        otlpAttr("markview.attempt", intString: 2),
                    ],
                    links: [
                        [
                            "traceId": traceB,
                            "spanId": "b000000000000005",
                            "attributes": [otlpAttr("markview.retry", bool: true)],
                        ],
                    ]
                ),
                // DB persistence [192..220ms]
                makeSpan(
                    traceId: traceB, spanId: "b000000000000008", parentSpanId: "b000000000000002", name: "db.save_payment",
                    baseNs: baseNsB, startMs: 192, endMs: 220, statusCode: 1,
                    attributes: [
                        otlpAttr("code.file.path", string: "internal/storage/payments_repo.go"),
                        otlpAttr("code.function.name", string: "InsertPayment"),
                        otlpAttr("code.line.number", int: 5),
                        otlpAttr("markview.step.key", string: "payment.db.persist"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
                // Single occurrence in B of duplicate.step#1 -> ambiguous because A has 2!
                makeSpan(
                    traceId: traceB, spanId: "b000000000000009", parentSpanId: "b000000000000002", name: "dup.work",
                    baseNs: baseNsB, startMs: 46, endMs: 48,
                    attributes: [
                        otlpAttr("markview.step.key", string: "duplicate.step"),
                        otlpAttr("markview.attempt", intString: 1),
                    ]
                ),
            ]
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

        let comparison = try OrganismComparisonEngine.compare(recA, recB)
        XCTAssertEqual(comparison.snapshotId, recA.snapshotId)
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

        // --- B. Local-Edits Untracked File Capture, Snapshot Gate & Post-Delete Navigation (DEC-007, REQ-006) ---
        let untrackedRelPath = "internal/adapter/retry_policy_experiment.go"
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
        let overlayStage = try makeTempBundleDir(name: "local-overlay-stage")
        try writeFile(untrackedRelPath, content: originalUntrackedSource, in: overlayStage)
        let (localSnapId1, _) = try OrganismModelBuilder.materializeLocalOverlaySnapshot(
            repoRoot: repo,
            baseCommit: commit,
            overlayDirectory: overlayStage
        )
        XCTAssertTrue(localSnapId1.hasPrefix("local:\(commit):"))
        XCTAssertNotEqual(localSnapId1, recA.snapshotId)

        let localSpansA = makeOTLPPayload(
            serviceName: "payment-service",
            extraResourceAttrs: [otlpAttr("markview.git.commit", string: commit)],
            spans: [
                makeSpan(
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
                ),
            ]
        )

        let localSpansB = makeOTLPPayload(
            serviceName: "payment-service",
            extraResourceAttrs: [otlpAttr("markview.git.commit", string: commit)],
            spans: [
                makeSpan(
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
                ),
                // Retry policy span executing inside the UNTRACKED file at line 7!
                makeSpan(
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
                ),
            ]
        )

        let localBundleA = try makeTempBundleDir(name: "local-a")
        try writeFile("source/\(untrackedRelPath)", content: originalUntrackedSource, in: localBundleA)
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "recordingId": "local-rec-a",
                "name": "Local Edits Run A",
                "recordingStartUnixNano": String(baseNsA),
                "sourceMode": "local-edits",
                "sourceSnapshotId": localSnapId1,
                "capturedFiles": [untrackedRelPath],
            ],
            to: localBundleA.appendingPathComponent("manifest.json")
        )
        try writeJSON(localSpansA, to: localBundleA.appendingPathComponent("spans.json"))

        let localBundleB = try makeTempBundleDir(name: "local-b")
        try writeFile("source/\(untrackedRelPath)", content: originalUntrackedSource, in: localBundleB)
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "recordingId": "local-rec-b",
                "name": "Local Edits Run B",
                "recordingStartUnixNano": String(baseNsB),
                "sourceMode": "local-edits",
                "sourceSnapshotId": localSnapId1,
                "capturedFiles": [untrackedRelPath],
            ],
            to: localBundleB.appendingPathComponent("manifest.json")
        )
        try writeJSON(localSpansB, to: localBundleB.appendingPathComponent("spans.json"))

        let localRecA = try OrganismTraceImporter.importRecording(bundleURL: localBundleA, repoRoot: repo)
        let localRecB = try OrganismTraceImporter.importRecording(bundleURL: localBundleB, repoRoot: repo)
        XCTAssertEqual(localRecA.snapshotId, localSnapId1)
        XCTAssertEqual(localRecB.snapshotId, localSnapId1)
        XCTAssertEqual(localRecA.sourceKind, .localEdits)

        // Snapshot comparison gate: MUST reject comparing committed vs local-edits AND two distinct local-edits
        // snapshots at the SAME gitRevision!
        XCTAssertEqual(recA.gitRevision, localRecA.gitRevision)
        XCTAssertThrowsError(try OrganismComparisonEngine.compare(recA, localRecA)) { err in
            XCTAssertEqual(
                err as? OrganismTraceImportError,
                .incompatibleSnapshotsForComparison(snapshotA: recA.snapshotId, snapshotB: localRecA.snapshotId)
            )
        }

        let overlayStage2 = try makeTempBundleDir(name: "local-overlay-stage-2")
        let modifiedUntrackedSource = originalUntrackedSource.replacingOccurrences(of: "65", with: "120")
        try writeFile(untrackedRelPath, content: modifiedUntrackedSource, in: overlayStage2)
        let (localSnapId2, _) = try OrganismModelBuilder.materializeLocalOverlaySnapshot(
            repoRoot: repo,
            baseCommit: commit,
            overlayDirectory: overlayStage2
        )
        XCTAssertNotEqual(localSnapId1, localSnapId2)
        let localBundleC = try makeTempBundleDir(name: "local-c")
        try writeFile("source/\(untrackedRelPath)", content: modifiedUntrackedSource, in: localBundleC)
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": commit,
                "recordingId": "local-rec-c",
                "name": "Local Edits Different Content",
                "recordingStartUnixNano": String(baseNsA),
                "sourceMode": "local-edits",
                "sourceSnapshotId": localSnapId2,
                "capturedFiles": [untrackedRelPath],
            ],
            to: localBundleC.appendingPathComponent("manifest.json")
        )
        try writeJSON(localSpansA, to: localBundleC.appendingPathComponent("spans.json"))
        let localRecC = try OrganismTraceImporter.importRecording(bundleURL: localBundleC, repoRoot: repo)
        XCTAssertEqual(localRecA.gitRevision, localRecC.gitRevision)
        XCTAssertThrowsError(try OrganismComparisonEngine.compare(localRecA, localRecC)) { err in
            XCTAssertEqual(
                err as? OrganismTraceImportError,
                .incompatibleSnapshotsForComparison(snapshotA: localSnapId1, snapshotB: localSnapId2)
            )
        }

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

        let reopened = try OrganismTraceImporter.loadRecording(id: localRecA.recordingId, in: repo)
        XCTAssertEqual(reopened?.snapshotId, localSnapId1)
        try AtomicFile.write("package adapter\n// damaged cache\n", to: capturedURL)
        XCTAssertThrowsError(try OrganismTraceImporter.loadRecording(id: localRecA.recordingId, in: repo)) { error in
            guard case let OrganismTraceImportError.sourceDigestMismatch(expected, actual) = error else {
                return XCTFail("Expected a snapshot digest mismatch")
            }
            XCTAssertEqual(expected, localSnapId1)
            XCTAssertNotEqual(actual, expected)
        }
        let capture = ProjectPaths.organismSourcesFolder(repo)
            .appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: localSnapId1))
        try FileManager.default.removeItem(at: capture)
        XCTAssertThrowsError(try OrganismTraceImporter.loadRecording(id: localRecA.recordingId, in: repo)) { error in
            XCTAssertEqual(error as? OrganismTraceImportError, .snapshotNotFound(localSnapId1))
        }
    }

    // MARK: - Test 5: End-to-End Interoperability with tools/organism/capture-recording.sh

    func testCaptureScriptInteroperabilityForCommittedAndUntrackedLocalEdits() throws {
        let scriptURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MarkViewCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // MarkViewCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("tools/organism/capture-recording.sh")
        guard FileManager.default.isExecutableFile(atPath: scriptURL.path) else {
            throw XCTSkip("tools/organism/capture-recording.sh not present")
        }

        let (repo, commit) = try createPaymentGoRepo(name: "capture-cli")
        try writeFile(".gitignore", content: "\(ProjectPaths.localFolderName)/\n", in: repo)
        let cleanCommit = try commitAll("Ignore local folder", in: repo)
        XCTAssertNotEqual(commit, cleanCommit)

        let baseNs: Int64 = 1_733_840_000_000_000_000
        let rawSpansURL = try makeTempBundleDir(name: "raw-spans").appendingPathComponent("spans.json")
        try writeJSON(
            makeOTLPPayload(
                serviceName: "payment-service",
                extraResourceAttrs: [otlpAttr("markview.git.commit", string: cleanCommit)],
                spans: [
                    makeSpan(
                        spanId: "e000000000000001",
                        name: "gateway.charge",
                        baseNs: baseNs,
                        startMs: 10,
                        endMs: 40,
                        attributes: [
                            otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                            otlpAttr("code.function.name", string: "Charge"),
                        ]
                    ),
                ]
            ),
            to: rawSpansURL
        )

        // 1. Package clean committed bundle with capture-recording.sh and import directly.
        let committedOut = try makeTempBundleDir(name: "cli-committed")
        let res1 = Subprocess.runBlocking(SubprocessSpec(
            executable: scriptURL.path,
            arguments: [
                "--repo", repo.path,
                "--spans", rawSpansURL.path,
                "--out", committedOut.path,
                "--name", "CLI Committed",
                "--recording-id", "cli-committed-1",
                "--start-unix-nano", String(baseNs),
                "--overwrite",
            ],
            timeout: 20
        ))
        XCTAssertTrue(res1.succeeded, "capture-recording.sh committed failed: \(res1.stderr)")
        let importedCommitted = try OrganismTraceImporter.importRecording(bundleURL: committedOut, repoRoot: repo)
        XCTAssertEqual(importedCommitted.sourceKind, .committed)
        XCTAssertEqual(importedCommitted.snapshotId, OrganismSnapshotIdentity.committedId(gitRevision: cleanCommit))

        // 2. Add an untracked Go file, package local-edits bundle with capture-recording.sh, and import directly!
        let untrackedPath = "internal/adapter/experimental_retry.go"
        let untrackedCode = "package adapter\n\nfunc ExperimentalRetry() bool {\n    return true\n}\n"
        try writeFile(untrackedPath, content: untrackedCode, in: repo)

        let localOut = try makeTempBundleDir(name: "cli-local")
        let res2 = Subprocess.runBlocking(SubprocessSpec(
            executable: scriptURL.path,
            arguments: [
                "--repo", repo.path,
                "--spans", rawSpansURL.path,
                "--out", localOut.path,
                "--name", "CLI Local Edits",
                "--recording-id", "cli-local-1",
                "--start-unix-nano", String(baseNs),
                "--overwrite",
            ],
            timeout: 20
        ))
        XCTAssertTrue(res2.succeeded, "capture-recording.sh local-edits failed: \(res2.stderr)")
        let importedLocal = try OrganismTraceImporter.importRecording(bundleURL: localOut, repoRoot: repo)
        XCTAssertEqual(importedLocal.sourceKind, .localEdits)
        XCTAssertTrue(importedLocal.snapshotId.hasPrefix("local:\(cleanCommit):"))

        // Verify the captured untracked file was persisted under the local-edits snapshot!
        let savedUntracked = try XCTUnwrap(
            OrganismStorage.capturedSourceFileURL(
                snapshotId: importedLocal.snapshotId,
                relativePath: untrackedPath,
                in: repo
            )
        )
        XCTAssertEqual(try String(contentsOf: savedUntracked, encoding: .utf8), untrackedCode)
    }
}
