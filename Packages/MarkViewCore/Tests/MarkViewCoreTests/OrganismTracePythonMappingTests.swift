import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismTraceAndComparisonTests {
    func assertPythonMappingParity() throws {
        let (pyRepo, pyCommit) = try makePythonRepo()

        // Also test profile-doc §6.1 JSON authoring format for `.dde/organism/trace-mappings.json`.
        try writeJSON(profileFormatMappings(), to: ProjectPaths.organismMappingsFile(pyRepo))

        let baseNs = Self.mappingStart
        let pySpansPayload = makeOTLPPayload(
            serviceName: "py-payments",
            spans: pythonOperationAndModernSpans() + pythonLegacyAndFallbackSpans()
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

        assertPythonServiceAndModernResolutions(pyById)
        assertPythonLegacyAndFallbackResolutions(pyById)
    }

    private func makePythonRepo() throws -> PaymentRepo {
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
        return (pyRepo, pyCommit)
    }

    private func profileFormatMappings() -> [String: Any] {
        return [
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
    }

    private func pythonOperationAndModernSpans() -> [[String: Any]] {
        let baseNs = Self.mappingStart
        return [
            // Tier 1 service+op
            TraceSpan(spanId: "1000000000000001", name: "POST /pay", baseNs: baseNs, startMs: 0, endMs: 50).json,
            // Tier 2 modern attributes (`code.file.path`, `code.function.name`, `code.line.number`)
            TraceSpan(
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
            ).json,
            // Tier 2 legacy attributes (`code.filepath`, `code.lineno` without function name -> upgrades via line range!)
            TraceSpan(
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
            ).json,
        ]
    }

    private func pythonLegacyAndFallbackSpans() -> [[String: Any]] {
        let baseNs = Self.mappingStart
        return [
            // Tier 2 file-only precision on unparsed file
            TraceSpan(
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
            ).json,
            // Tier 3 service-only fallback
            TraceSpan(
                spanId: "1000000000000005",
                parentSpanId: "1000000000000001",
                name: "misc.work",
                baseNs: baseNs,
                startMs: 40,
                endMs: 48
            ).json,
        ]
    }

    private func assertPythonServiceAndModernResolutions(_ pyById: [String: OrganismImportedSpan]) {
        XCTAssertEqual(pyById["1000000000000001"]?.resolution.source, .projectServiceOperation)
        XCTAssertEqual(pyById["1000000000000001"]?.resolution.precision, .function)
        XCTAssertEqual(pyById["1000000000000001"]?.resolution.filePath, "payments/api.py")

        XCTAssertEqual(pyById["1000000000000002"]?.resolution.source, .codeAttributes)
        XCTAssertEqual(pyById["1000000000000002"]?.resolution.precision, .function)
        XCTAssertEqual(pyById["1000000000000002"]?.resolution.label, "StripeAdapter.charge")
        XCTAssertEqual(pyById["1000000000000002"]?.resolution.line, 3)
    }

    private func assertPythonLegacyAndFallbackResolutions(_ pyById: [String: OrganismImportedSpan]) {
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
}
