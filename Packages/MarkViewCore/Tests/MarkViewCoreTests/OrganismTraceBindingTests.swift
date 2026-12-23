import Foundation
import XCTest
@testable import MarkViewCore

/// One recorded repository and the bundle each capture of the binding scenario is imported from.
private struct BindingCapture {
    let tests: OrganismTraceAndComparisonTests
    let repo: URL
    let commit: String
    let bundle: URL

    func ingest(_ id: String, _ attributes: [[String: Any]]) throws -> OrganismImportedRecording {
        try tests.writeJSON(["schemaVersion": 1, "gitCommit": commit, "recordingId": id],
                            to: bundle.appendingPathComponent("manifest.json"))
        let event: [String: Any] = [
            "name": "markview.message.send", "timeUnixNano": "2000001",
            "attributes": attributes + [tests.otlpAttr("messaging.destination.name", string: "orders.created"),
                                        tests.otlpAttr("order.cents", int: 1500)]
        ]
        let span = TraceSpan(spanId: "0000000000000001", name: "submit", baseNs: 1, startMs: 0, endMs: 10,
                             attributes: [tests.otlpAttr("legacy.span", int: 0), tests.otlpAttr("markview.step.key", string: "submit"),
                                          tests.otlpAttr("markview.attempt", int: 1)], events: [event]).json
        try tests.writeJSON(tests.makeOTLPPayload(serviceName: "orders", spans: [span]), to: bundle.appendingPathComponent("spans.json"))
        return try OrganismTraceImporter.importRecording(bundleURL: bundle, repoRoot: repo)
    }

    /// Replaces the project's payload mappings and returns the old capture's event as it reads with them.
    func load(_ rules: [[String: String]]) throws -> OrganismSpanEvent {
        try tests.writeJSON(["schemaVersion": 1, "payloadMappings": rules], to: ProjectPaths.organismMappingsFile(repo))
        let run = try XCTUnwrap(OrganismTraceImporter.loadRecording(id: "old", in: repo))
        return try XCTUnwrap(run.spans.first?.events.first)
    }

    func newBindings() throws -> [OrganismPayloadBinding] {
        let reopened = try OrganismTraceImporter.loadRecording(id: "new", in: repo)
        return try XCTUnwrap(reopened?.spans.first?.events.first?.bindings)
    }
}

/// The payload mapping the binding scenario starts from, and variations of it.
private struct PayloadRule {
    let base: [String: String]

    func changed(_ fields: [String: String]) -> [String: String] { base.merging(fields) { _, new in new } }
}

extension OrganismTraceAndComparisonTests {
    // MARK: - Test 3: Playback Signals, Seeking & Next-Event Stepping (DEC-009, REQ-005)

    func testMessageBindingsFromOldCaptureAndNewAnnotation() throws {
        let (repo, commit) = try createPaymentGoRepo(name: "binding")
        let capture = BindingCapture(tests: self, repo: repo, commit: commit, bundle: try makeTempBundleDir(name: "capture"))
        try storeOldCapture(capture)

        let snapshot = "commit:" + commit
        let rule = PayloadRule(base: ["snapshotId": snapshot, "service": "orders", "operation": "submit", "direction": "send",
                                      "destination": "orders.created", "attribute": "legacy.order_id", "field": "id"])
        let (mapped, prior) = try assertOldCaptureReadsThroughMappings(capture, rule: rule)
        let (modern, event) = try assertNewCaptureAnnotations(capture, rule: rule, old: mapped, prior: prior)

        let reloaded = try XCTUnwrap(OrganismTraceImporter.loadRecording(id: "old", in: repo))
        let crossing = try assertFieldComparison(reloaded, modern)
        try assertConflictsAndRepeatsStayUnpaired(reloaded, modern, event: event, crossing: crossing)
        try assertDisagreeingClaimsConflict(capture, rule: rule)
    }

    private func storeOldCapture(_ capture: BindingCapture) throws {
        let repo = capture.repo
        let old = try capture.ingest("old", [otlpAttr("legacy.order_id", string: "42")])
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
    }

    private func assertOldCaptureReadsThroughMappings(
        _ capture: BindingCapture, rule: PayloadRule
    ) throws -> (event: OrganismSpanEvent, binding: OrganismPayloadBinding) {
        let snapshot = "commit:" + capture.commit
        let wrong = [["snapshotId": "local:" + capture.commit + ":abcdef"], ["operation": "cancel"], ["direction": "receive"],
                     ["service": "risk"], ["destination": "audit"]].map { rule.changed($0) }
        XCTAssertEqual(try capture.load(wrong).bindings, [])
        let spanRule = rule.changed(["attribute": "legacy.span", "field": "counter", "scope": "span"])
        let mapped = try capture.load(wrong + [rule.base, spanRule])
        let prior = try XCTUnwrap(mapped.bindings?.first { $0.field == "id" })
        XCTAssertEqual(prior.status, .captured)
        XCTAssertNil(prior.valueType)
        XCTAssertNil(prior.annotation)
        XCTAssertEqual(prior.mappings.map(\.snapshotId), [snapshot])
        XCTAssertEqual(mapped.bindings?.first { $0.scope == "span" }?.status, .captured)
        XCTAssertEqual(mapped.attributes[prior.attribute], "42")
        return (mapped, prior)
    }

    private func assertNewCaptureAnnotations(
        _ capture: BindingCapture, rule: PayloadRule, old mapped: OrganismSpanEvent, prior: OrganismPayloadBinding
    ) throws -> (run: OrganismImportedRecording, event: OrganismSpanEvent) {
        _ = try capture.load([rule.base]) // Keep the older alias active for both recordings.
        let modern = try capture.ingest("new", [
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
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        XCTAssertFalse(String(decoding: try encoder.encode(modern), as: UTF8.self).contains("private-marker"))
        return (modern, event)
    }

    private func crossing(
        of candidate: OrganismImportedRecording, against reloaded: OrganismImportedRecording
    ) throws -> OrganismMessageComparison {
        try XCTUnwrap(OrganismComparisonEngine.compare(reloaded, candidate).pairs.first?.crossings.first)
    }

    private func assertFieldComparison(
        _ reloaded: OrganismImportedRecording, _ modern: OrganismImportedRecording
    ) throws -> OrganismMessageComparison {
        let crossing = try self.crossing(of: modern, against: reloaded)
        let results = Dictionary(uniqueKeysWithValues: crossing.fields.map { ($0.name, $0.result) })
        XCTAssertEqual(results, ["id": .unchanged, "address": .unavailable, "auth": .unavailable,
                                 "count": .unavailable, "text": .unavailable, "wire": .unavailable])
        var changedValue = modern
        changedValue.spans[0].events[0].attributes["order.key"] = ""
        XCTAssertEqual(try self.crossing(of: changedValue, against: reloaded).fields.first { $0.name == "id" }?.result, .changed)
        let divergence = try XCTUnwrap(OrganismComparisonEngine.compare(reloaded, changedValue).divergences.first)
        XCTAssertEqual(divergence.kind, .payloadChanged)
        XCTAssertEqual(divergence.eventIdA, crossing.eventIdA)
        XCTAssertEqual(divergence.eventIdB, crossing.eventIdB)
        XCTAssertEqual(divergence.offsetMs, 2, accuracy: 0.000001)
        changedValue.spans[0].events[0].attributes.removeValue(forKey: "order.key")
        XCTAssertEqual(try self.crossing(of: changedValue, against: reloaded).fields.first { $0.name == "id" }?.result, .unavailable)
        return crossing
    }

    private func assertConflictsAndRepeatsStayUnpaired(
        _ reloaded: OrganismImportedRecording, _ modern: OrganismImportedRecording,
        event: OrganismSpanEvent, crossing: OrganismMessageComparison
    ) throws {
        var conflicting = modern
        if let index = conflicting.spans[0].events[0].bindings?.firstIndex(where: { $0.field == "id" }) {
            conflicting.spans[0].events[0].bindings?[index].status = .conflict
        }
        XCTAssertEqual(try self.crossing(of: conflicting, against: reloaded).fields.first { $0.name == "id" }?.result, .unavailable)
        var repeated = modern
        repeated.spans[0].events.append(event)
        XCTAssertEqual(try OrganismComparisonEngine.compare(reloaded, repeated).pairs.first?.crossings, [])
        repeated.spans[0].events[1].kind = .messageReceive
        XCTAssertEqual(try self.crossing(of: repeated, against: reloaded), crossing)
        repeated.spans[0].events[0].destination = "another.topic"
        XCTAssertEqual(try OrganismComparisonEngine.compare(reloaded, repeated).pairs.first?.crossings, [])
    }

    private func assertDisagreeingClaimsConflict(_ claims: BindingCapture, rule: PayloadRule) throws {
        XCTAssertEqual(try claims.load([rule.base, rule.changed(["field": "amount"])]).bindings?.map(\.status), [.conflict, .conflict])
        _ = try claims.load([rule.changed(["attribute": "order.key"])])
        let agreed = try XCTUnwrap(try claims.newBindings().first { $0.field == "id" })
        XCTAssertEqual(agreed.status, .captured)
        XCTAssertNotNil(agreed.annotation)
        XCTAssertEqual(agreed.mappings.count, 1)
        _ = try claims.load([rule.changed(["attribute": "order.cents"])])
        XCTAssertEqual(try claims.newBindings().filter { $0.field == "id" }.map(\.status), [.conflict, .conflict])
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
            TraceSpan(spanId: parent, name: "publish", baseNs: 1, startMs: 0, endMs: 10, events: [
                message("send", "alpha", 3), message("send", "beta", 3), message("send", nil, 8),
                message("send", "duplicate", 9), message("send", "duplicate", 9)
            ]).json,
            TraceSpan(spanId: "0000000000000002", parentSpanId: parent, name: "process", baseNs: 1,
                     startMs: 15, endMs: 30, events: [
                         message("receive", "beta", 16), message("receive", nil, 17), message("receive", "alpha", 19),
                         message("receive", "duplicate", 20)
                     ]).json,
            TraceSpan(spanId: "0000000000000003", name: "unrelated", baseNs: 1, startMs: 31, endMs: 35,
                     events: [message("receive", "alpha", 32)]).json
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
}
