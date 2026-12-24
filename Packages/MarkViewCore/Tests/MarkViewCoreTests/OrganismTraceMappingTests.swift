import Foundation
import XCTest
@testable import MarkViewCore

/// The repository, commit and spans one Go mapping import is made from.
private struct GoMappingRun {
    let repo: URL
    let commit: String
    let payload: [String: Any]
}

extension OrganismTraceAndComparisonTests {
    // MARK: - Test 2: 3-Tier Mapping Precedence, Multi-Language Parity, Immutability & Observation Gaps

    func testThreeTierMappingPrecedenceMultiLanguageImmutabilityAndObservationGaps() throws {
        // --- A. Go repository ---
        try assertGoMappingPrecedenceAndImmutability()
        // --- B. Python repository (verify identical rules in a second programming language!) ---
        try assertPythonMappingParity()
    }

    private func assertGoMappingPrecedenceAndImmutability() throws {
        let (goRepo, goCommit2) = try makeAmbiguousGoRepo()
        let initialMappings = Self.initialMappings
        try OrganismTraceImporter.saveMappings(initialMappings, in: goRepo)
        XCTAssertEqual(OrganismTraceImporter.loadMappings(in: goRepo), initialMappings)

        let baseNs = Self.mappingStart
        let goSpansPayload = goMappingPayload()
        let goRun = GoMappingRun(repo: goRepo, commit: goCommit2, payload: goSpansPayload)

        let rec1 = try importGoRun(goRun, id: "rec-go-map-1", name: "Go Mapping Precedence 1", bundle: "go-map-1", baseNs: baseNs)
        let byId1 = Dictionary(uniqueKeysWithValues: rec1.spans.map { ($0.spanId, $0) })

        try assertTierPrecedence(byId1)
        try assertServiceFallbacks(byId1)
        try assertUnmappedSpanIsNotAGap(rec1, unmapped: try XCTUnwrap(byId1["0000000000000016"]))
        try assertMappingsAreFrozenAtImport(in: goRepo)
        try assertNewImportUsesEditedMappings(goRun)
    }

    private func makeAmbiguousGoRepo() throws -> PaymentRepo {
        let (goRepo, goCommit) = try createPaymentGoRepo(name: "mapping-go")
        // Add two identically named files in different folders to test ambiguous suffix rejection.
        try writeFile("pkg/alpha/common.go", content: "package alpha\nfunc Shared() {}\n", in: goRepo)
        try writeFile("pkg/beta/common.go", content: "package beta\nfunc Shared() {}\n", in: goRepo)
        let goCommit2 = try commitAll("Add ambiguous common files", in: goRepo)
        XCTAssertNotEqual(goCommit, goCommit2)
        return (goRepo, goCommit2)
    }

    private func importGoRun(
        _ run: GoMappingRun, id: String, name: String, bundle: String, baseNs: Int64
    ) throws -> OrganismImportedRecording {
        let goBundle = try makeTempBundleDir(name: bundle)
        try writeJSON(
            [
                "schemaVersion": 1,
                "gitCommit": run.commit,
                "recordingId": id,
                "name": name,
                "recordingStartUnixNano": String(baseNs),
            ],
            to: goBundle.appendingPathComponent("manifest.json")
        )
        try writeJSON(run.payload, to: goBundle.appendingPathComponent("spans.json"))
        return try OrganismTraceImporter.importRecording(bundleURL: goBundle, repoRoot: run.repo)
    }

    private func goMappingPayload() -> [String: Any] {
        let paymentSpans = [goRootSpan()] + goCodeAttributeSpans() + [goFallbackSpan()] + goExplicitTargetSpans()
        return [
            "resourceSpans": [
                [
                    "resource": ["attributes": [otlpAttr("service.name", string: "payment-service")]],
                    "scopeSpans": [["spans": paymentSpans]],
                ],
                [
                    "resource": ["attributes": [otlpAttr("service.name", string: "ambiguous-service")]],
                    "scopeSpans": [["spans": [goUnmappedSpan()]]],
                ],
            ],
        ]
    }

    private func goRootSpan() -> [String: Any] {
        let baseNs = Self.mappingStart
        // Root parent [0..120ms]: Tier 1 (service+op) overrides Tier 2 code attributes!
        return TraceSpan(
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
        ).json
    }

    private func goCodeAttributeSpans() -> [[String: Any]] {
        let baseNs = Self.mappingStart
        return [
            // Child 1 [5..25ms]: Tier 2 modern attributes with Go receiver `(*Gateway).Charge` & absolute path
            TraceSpan(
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
            ).json,
            // Child 2 [25..45ms]: Tier 2 LEGACY attributes (`code.filepath`, `code.function`, `code.lineno`)
            TraceSpan(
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
            ).json,
        ]
    }

    private func goFallbackSpan() -> [String: Any] {
        let baseNs = Self.mappingStart
        // Child 3 [45..60ms]: Tier 3 service-only fallback (no Tier 1 match, ambiguous code.filepath)
        return TraceSpan(
            spanId: "0000000000000013",
            parentSpanId: "0000000000000010",
            name: "unlisted.op",
            baseNs: baseNs,
            startMs: 45,
            endMs: 60,
            attributes: [
                otlpAttr("code.filepath", string: "common.go"),
            ]
        ).json
    }

    private func goExplicitTargetSpans() -> [[String: Any]] {
        let baseNs = Self.mappingStart
        return [
            // Child 4 [60..75ms]: Tier 1 file precision & module precision checks
            TraceSpan(
                spanId: "0000000000000014",
                parentSpanId: "0000000000000010",
                name: "map.to.file",
                baseNs: baseNs,
                startMs: 60,
                endMs: 75
            ).json,
            // [75..100ms]: UNOBSERVED GAP (no child span recorded!)
            // Child 5 [100..115ms]: Tier 1 module precision
            TraceSpan(
                spanId: "0000000000000015",
                parentSpanId: "0000000000000010",
                name: "map.to.module",
                baseNs: baseNs,
                startMs: 100,
                endMs: 115
            ).json,
        ]
    }

    private func goUnmappedSpan() -> [String: Any] {
        let baseNs = Self.mappingStart
        // Unmapped child of root [60..75ms] -> overlaps child 4; wait: place at [75..85ms] to distinguish
        // unmapped span [75..85ms] from true unobserved gap [85..100ms]!
        return TraceSpan(
            spanId: "0000000000000016",
            parentSpanId: "0000000000000010",
            name: "external.opaque.call",
            baseNs: baseNs,
            startMs: 75,
            endMs: 85,
            attributes: [
                otlpAttr("code.file.path", string: "common.go"),
            ]
        ).json
    }

    private func assertTierPrecedence(_ byId1: [String: OrganismImportedSpan]) throws {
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
    }

    private func assertServiceFallbacks(_ byId1: [String: OrganismImportedSpan]) throws {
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
    }

    private func assertUnmappedSpanIsNotAGap(_ rec1: OrganismImportedRecording, unmapped s16: OrganismImportedSpan) throws {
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
    }

    private func assertMappingsAreFrozenAtImport(in goRepo: URL) throws {
        let initialMappings = Self.initialMappings
        // Verify IMMUTABILITY after import: edit `.dde/organism/trace-mappings.json`, reload rec1 -> UNCHANGED!
        let editedMappings = OrganismMappingTable(
            serviceOperations: [
                OrganismServiceOperationMapping(
                    id: "op-fn-changed",
                    service: "payment-service",
                    operation: "override.to.audit",
                    target: OrganismMappingTarget(
                        kind: "function",
                        filePath: "internal/payment/handler.go",
                        symbol: .init(functionName: "CreatePayment")
                    )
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
    }

    private func assertNewImportUsesEditedMappings(_ run: GoMappingRun) throws {
        // Importing a NEW recording after the edit uses the updated project mappings.
        let rec2 = try importGoRun(run, id: "rec-go-map-2", name: "Go Mapping Precedence 2", bundle: "go-map-2", baseNs: Self.mappingStart)
        let rec2S10 = try XCTUnwrap(rec2.spans.first { $0.spanId == "0000000000000010" })
        let rec2S13 = try XCTUnwrap(rec2.spans.first { $0.spanId == "0000000000000013" })
        XCTAssertEqual(rec2S10.resolution.filePath, "internal/payment/handler.go")
        XCTAssertEqual(rec2S13.resolution.status, .unmapped)
    }
}

extension OrganismTraceAndComparisonTests {
    static let mappingStart: Int64 = 1_733_810_000_000_000_000

    private static let initialMappings = OrganismMappingTable(
        serviceOperations: [
            OrganismServiceOperationMapping(
                id: "op-fn",
                service: "payment-service",
                operation: "override.to.audit",
                target: OrganismMappingTarget(
                    kind: "function",
                    filePath: "internal/audit/logger.go",
                    symbol: .init(functionName: "RecordEvent")
                )
            ),
            OrganismServiceOperationMapping(
                id: "op-file",
                service: "payment-service",
                operation: "map.to.file",
                target: OrganismMappingTarget(
                    kind: "file",
                    filePath: "internal/storage/payments_repo.go",
                    symbol: .init(line: 5)
                )
            ),
            OrganismServiceOperationMapping(
                id: "op-mod",
                service: "payment-service",
                operation: "map.to.module",
                target: OrganismMappingTarget(
                    kind: "module",
                    modulePath: "internal/adapter"
                )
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
}
