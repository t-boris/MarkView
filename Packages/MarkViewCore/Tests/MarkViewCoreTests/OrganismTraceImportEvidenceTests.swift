import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismTraceAndComparisonTests {
    private func importEvidence(
        _ spans: [[String: Any]], id: String, repo: URL, commit: String
    ) throws -> OrganismImportedRecording {
        let bundle = try makeTempBundleDir(name: id)
        try writeJSON(["schemaVersion": 1, "gitCommit": commit, "recordingId": id],
                      to: bundle.appendingPathComponent("manifest.json"))
        try writeJSON(makeOTLPPayload(serviceName: "orders", spans: spans), to: bundle.appendingPathComponent("spans.json"))
        return try OrganismTraceImporter.importRecording(bundleURL: bundle, repoRoot: repo)
    }

    private func savedRecording(_ id: String, in repo: URL) -> URL {
        ProjectPaths.organismRecordingsFolder(repo)
            .appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: id) + ".json")
    }

    func testKnownDestinationConflictVetoesDeliveryWithoutBreakingOptionalDestinations() throws {
        let (repo, commit) = try createPaymentGoRepo(name: "destinations")
        func event(_ direction: String, _ topic: String?, id: String? = nil) -> [String: Any] {
            var attributes: [[String: Any]] = []
            if let topic { attributes.append(otlpAttr("messaging.destination.name", string: topic)) }
            if let id { attributes.append(otlpAttr("markview.message.id", string: id)) }
            return ["name": "markview.message." + direction, "timeUnixNano": "2000001", "attributes": attributes]
        }
        let spans = [
            makeSpan(spanId: "a", name: "send", baseNs: 1, startMs: 0, endMs: 10,
                     events: [event("send", "orders.created")]),
            makeSpan(spanId: "b", parentSpanId: "a", name: "wrong", baseNs: 1, startMs: 1, endMs: 5,
                     events: [event("receive", "orders.cancelled")]),
            makeSpan(spanId: "c", parentSpanId: "a", name: "unknown", baseNs: 1, startMs: 1, endMs: 5,
                     events: [event("receive", nil)]),
            makeSpan(spanId: "d", name: "send", baseNs: 1, startMs: 0, endMs: 10,
                     events: [event("send", "jobs", id: "id-1")]),
            makeSpan(spanId: "e", name: "linked", baseNs: 1, startMs: 1, endMs: 5,
                     events: [event("receive", "other", id: "id-1")],
                     links: [["traceId": "4bf92f3577b34da6a3ce929d0e0e4736", "spanId": "d"]]),
            makeSpan(spanId: "f", name: "ambiguous", baseNs: 1, startMs: 0, endMs: 10,
                     events: [event("send", "alpha"), event("send", "beta")]),
            makeSpan(spanId: "g", parentSpanId: "f", name: "no-id", baseNs: 1, startMs: 1, endMs: 5,
                     events: [event("receive", "alpha")])
        ]
        let run = try importEvidence(spans, id: "deliveries", repo: repo, commit: commit)
        let reopened = try XCTUnwrap(OrganismTraceImporter.loadRecording(id: "deliveries", in: repo))
        XCTAssertEqual(run.messageLinks, reopened.messageLinks)
        XCTAssertEqual(run.messageLinks.map(\.destination), ["orders.created"])
        XCTAssertTrue(run.messageLinks.first?.receiveSpanKey.hasSuffix(":c") == true)
        XCTAssertEqual(OrganismPlaybackEngine.evaluate(recording: reopened, at: 5).occurredMessageEvents.count, 8)
    }

    func testStructuredFieldComparisonPreservesElementsTypesAndKeysOnReopen() throws {
        let (repo, commit) = try createPaymentGoRepo(name: "structured")
        func ingest(_ id: String, first: Bool) throws -> OrganismImportedRecording {
            func array(_ values: [[String: Any]]) -> [String: Any] { ["arrayValue": ["values": values]] }
            func list(_ values: [[String: Any]]) -> [String: Any] { ["kvlistValue": ["values": values]] }
            let pair = [otlpAttr("a", string: "b"), otlpAttr("c", string: "d")]
            let values: [String: [String: Any]] = [
                "strings": array((first ? ["a,b"] : ["a", "b"]).map { ["stringValue": $0] }),
                "types": array([first ? ["stringValue": "1"] : ["intValue": "1"]]),
                "keys": list(first ? [otlpAttr("a", string: "b,c=d")] : pair),
                "ordered": list(first ? pair : Array(pair.reversed())),
                "malformed": array(first ? [["unknownValue": "a"]] : []),
                "nested": array([list([otlpAttr("exception.message", string: first ? "private-A" : "private-B")])])
            ]
            var attrs = [otlpAttr("messaging.destination.name", string: "orders.created")]
            for (key, value) in values {
                attrs.append(["key": key, "value": value])
                attrs.append(otlpAttr("markview.payload.field." + key, string: key))
            }
            let event: [String: Any] = ["name": "markview.message.send", "timeUnixNano": "2000001", "attributes": attrs]
            let span = makeSpan(spanId: "a", name: "submit", baseNs: 1, startMs: 0, endMs: 5,
                                attributes: [otlpAttr("markview.step.key", string: "submit"), otlpAttr("markview.attempt", int: 1)],
                                events: [event])
            _ = try importEvidence([span], id: id, repo: repo, commit: commit)
            return try XCTUnwrap(OrganismTraceImporter.loadRecording(id: id, in: repo))
        }
        let a = try ingest("A", first: true)
        let b = try ingest("B", first: false)
        let comparison = try OrganismComparisonEngine.compare(a, b)
        let fields = try XCTUnwrap(comparison.pairs.first?.crossings.first?.fields)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.result) }),
                       ["strings": .changed, "types": .changed, "keys": .changed,
                        "ordered": .unchanged, "nested": .unavailable, "malformed": .unavailable])
        let nested = try XCTUnwrap(a.spans.first?.events.first?.bindings?.first { $0.field == "nested" })
        XCTAssertEqual(nested.valueType, "array")
        XCTAssertEqual(nested.status, .redacted)
        XCTAssertEqual(comparison.divergences.first?.kind, .payloadChanged)
        XCTAssertFalse(try String(contentsOf: savedRecording("A", in: repo), encoding: .utf8).contains("private-A"))

        // The older comma-separated representation could mean either array.
        var legacy = a
        legacy.schemaVersion = 1
        legacy.spans[0].events[0].attributes["strings"] = "[a,b]"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try AtomicFile.write(encoder.encode(legacy), to: savedRecording("A", in: repo))
        let reloaded = try XCTUnwrap(OrganismTraceImporter.loadRecording(id: "A", in: repo))
        let older = try OrganismComparisonEngine.compare(reloaded, b)
        XCTAssertEqual(older.pairs.first?.crossings.first?.fields.first { $0.name == "strings" }?.result, .unavailable)
    }

    func testFreeFormDiagnosticsAreMaskedInArtifactsAndLegacyPlayback() throws {
        let (repo, commit) = try createPaymentGoRepo(name: "error-masking")
        let marker = "private-marker"
        let exception: [String: Any] = [
            "name": "exception", "timeUnixNano": "2000001", "attributes": [
                otlpAttr("exception.type", string: "FailedUpload"),
                otlpAttr("exception.message", string: "document " + marker),
                otlpAttr("exception.stacktrace", string: marker)
            ]
        ]
        let spans = [
            makeSpan(spanId: "a", name: "status", baseNs: 1, startMs: 0, endMs: 10, statusCode: 2,
                     statusMessage: "header " + marker, attributes: [otlpAttr("status.message", string: marker)]),
            makeSpan(spanId: "b", name: "exception", baseNs: 1, startMs: 1, endMs: 5, events: [exception])
        ]
        var run = try importEvidence(spans, id: "errors", repo: repo, commit: commit)
        let saved = savedRecording("errors", in: repo)
        XCTAssertFalse(try String(contentsOf: saved, encoding: .utf8).contains(marker))
        XCTAssertEqual(run.spans.map(\.statusCode), [.error, .error])
        XCTAssertEqual(run.spans.map(\.statusMessage), ["[REDACTED]", "[REDACTED]"])
        XCTAssertEqual(run.spans[1].events.first?.attributes["exception.type"], "FailedUpload")

        run.schemaVersion = 1
        run.spans[0].statusMessage = marker
        run.spans[1].events[0].attributes["exception.message"] = marker
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try AtomicFile.write(encoder.encode(run), to: saved)
        let reopened = try XCTUnwrap(OrganismTraceImporter.loadRecording(id: "errors", in: repo))
        XCTAssertFalse(String(decoding: try encoder.encode(reopened), as: UTF8.self).contains(marker))
        XCTAssertEqual(reopened.spans.map(\.statusMessage), ["[REDACTED]", "[REDACTED]"])
    }

    func testMessageEventsInsidePairedSpansDivergeAndStayUnpaired() throws {
        let (repo, commit) = try createPaymentGoRepo(name: "event-compare")
        let bundle = try makeTempBundleDir(name: "event-compare")
        let key = [otlpAttr("order.key", string: "42"), otlpAttr("markview.payload.field.order.key", string: "id")]
        func send(_ destination: String?, _ ms: Int, _ attributes: [[String: Any]] = []) -> [String: Any] {
            ["name": "markview.message.send", "timeUnixNano": String(ms * 1_000_000 + 1),
             "attributes": (destination.map { [otlpAttr("messaging.destination.name", string: $0)] } ?? []) + attributes]
        }
        func ingest(_ id: String, _ events: [[String: Any]]) throws -> OrganismImportedRecording {
            try writeJSON(["schemaVersion": 1, "gitCommit": commit, "recordingId": id],
                          to: bundle.appendingPathComponent("manifest.json"))
            let span = makeSpan(spanId: "0000000000000001", name: "submit", baseNs: 1, startMs: 0, endMs: 100,
                                attributes: [otlpAttr("markview.step.key", string: "submit"), otlpAttr("markview.attempt", int: 1)],
                                events: events)
            try writeJSON(makeOTLPPayload(serviceName: "orders", spans: [span]), to: bundle.appendingPathComponent("spans.json"))
            return try OrganismTraceImporter.importRecording(bundleURL: bundle, repoRoot: repo)
        }
        func eventId(_ run: OrganismImportedRecording, _ index: Int) -> String {
            run.spans[0].events[index].occurrenceId ?? OrganismPlaybackEngine.eventId(run.spans[0].spanKey, index)
        }
        let runA = try ingest("a", [send("orders.created", 45, key)])

        // Same span interval, status and data: only the send's own time differs.
        let later = try ingest("later", [send("orders.created", 60, key)])
        let timing = try OrganismComparisonEngine.compare(runA, later)
        let pair = try XCTUnwrap(timing.pairs.first)
        XCTAssertEqual([pair.startDeltaMs, pair.durationDeltaMs], [0, 0])
        XCTAssertTrue(pair.statusMatches)
        XCTAssertEqual(pair.crossings.first?.fields.map(\.result), [.unchanged])
        XCTAssertEqual(pair.unpairedEvents, [])
        XCTAssertEqual(timing.divergences.count, 1)
        let first = try XCTUnwrap(timing.divergences.first)
        XCTAssertEqual(first.kind, .timingMismatch)
        XCTAssertEqual(first.run, "both")
        XCTAssertEqual(first.offsetMs, 45, accuracy: 0.000001)
        XCTAssertEqual(first.eventIdA, eventId(runA, 0))
        XCTAssertEqual(first.eventIdB, eventId(later, 0))
        XCTAssertEqual(try OrganismComparisonEngine.compare(runA, runA).divergences, [])

        // A send only run B recorded keeps its own time and event.
        let extra = try ingest("extra", [send("orders.created", 45, key), send("audit.log", 70)])
        let added = try OrganismComparisonEngine.compare(runA, extra)
        XCTAssertEqual(added.pairs.first?.crossings.count, 1)
        XCTAssertEqual(added.pairs.first?.unpairedEvents, [OrganismUnpairedMessageEvent(
            run: "B", eventId: eventId(extra, 1), kind: .messageSend, destination: "audit.log", offsetMs: 70, reason: .noCounterpart
        )])
        XCTAssertEqual(added.divergences.count, 1)
        let only = try XCTUnwrap(added.divergences.first)
        XCTAssertEqual(only.kind, .onlyInB)
        XCTAssertEqual(only.run, "B")
        XCTAssertEqual(only.offsetMs, 70, accuracy: 0.000001)
        XCTAssertNil(only.eventIdA)
        XCTAssertEqual(only.eventIdB, eventId(extra, 1))
        let removed = try XCTUnwrap(OrganismComparisonEngine.compare(extra, runA).divergences.first)
        XCTAssertEqual([removed.kind.rawValue, removed.run, removed.eventIdA], ["onlyInA", "A", eventId(extra, 1)])

        // Repeated sends to one destination: closeness in time and equal values do not choose a counterpart.
        let repeated = try ingest("repeated", [send("orders.created", 45, key), send("orders.created", 46, key)])
        let ambiguous = try OrganismComparisonEngine.compare(runA, repeated)
        let open = try XCTUnwrap(ambiguous.pairs.first?.unpairedEvents)
        XCTAssertEqual(ambiguous.pairs.first?.crossings, [])
        XCTAssertEqual(open.map(\.run), ["A", "B", "B"])
        XCTAssertEqual(open.map(\.offsetMs), [45, 45, 46])
        XCTAssertEqual(open.map(\.eventId), [eventId(runA, 0), eventId(repeated, 0), eventId(repeated, 1)])
        XCTAssertEqual(Set(open.map(\.reason)), [.ambiguousKey])
        XCTAssertEqual(ambiguous.divergences, [])

        // A send without a destination cannot be paired either.
        let unknown = try OrganismComparisonEngine.compare(runA, try ingest("unknown", [send(nil, 45)]))
        XCTAssertEqual(unknown.pairs.first?.unpairedEvents.map(\.reason), [.noCounterpart, .missingFields])
        XCTAssertEqual(unknown.divergences.map(\.kind), [.onlyInA])

        // A value change needs the field bound in both runs, without a conflict.
        func kinds(_ change: (inout OrganismSpanEvent) -> Void) throws -> [OrganismDivergenceKind] {
            var candidate = later
            candidate.spans[0].events[0].attributes["order.key"] = "43"
            change(&candidate.spans[0].events[0])
            return try OrganismComparisonEngine.compare(runA, candidate).divergences.map(\.kind)
        }
        XCTAssertEqual(try kinds { _ in }, [.payloadChanged, .timingMismatch])
        XCTAssertEqual(try kinds { $0.bindings?[0].annotation = nil }, [.timingMismatch])
        XCTAssertEqual(try kinds { $0.bindings?[0].status = .conflict }, [.timingMismatch])
        XCTAssertEqual(try kinds { $0.bindings = [] }, [.timingMismatch])
    }
}
