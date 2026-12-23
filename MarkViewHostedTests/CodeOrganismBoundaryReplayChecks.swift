import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The recorded and committed runs replayed against the saved boundaries.
struct OrganismReplay {
    let history: OrganismBoundaryHistory
    let bundleParent: URL
    let restored: CodeOrganismStore
}

private let organismTraceId = "11111111111111111111111111111111"
private let organismParentSpanId = "aaaa000000000001"

/// Imports the two recorded runs, moves one cell, and checks what each replay and comparison shows.
extension OrganismBoundaryChecks {
    func checkRecordedReplays(_ history: OrganismBoundaryHistory, bundleParent: URL) async throws -> CodeOrganismStore {
        let captured = history.captured, formatPath = organismFormatPath
        try await importRun("orders", key: "legacy.order_id", history: history, bundleParent: bundleParent)
        XCTAssertEqual(store.state.activeRecording?.spans.first?.events.first?.bindings, [])
        let mappings: [[String: String]] = [
            ["snapshotId": captured, "service": "orders", "operation": "submit", "direction": "send",
             "destination": "orders.created", "attribute": "legacy.order_id", "field": "id"],
            ["snapshotId": captured, "service": "orders", "operation": "submit", "direction": "send",
             "destination": "orders.created", "attribute": "legacy.version", "field": "version"],
            ["snapshotId": captured, "service": "orders", "operation": "submit", "direction": "send",
             "destination": "orders.created", "attribute": "note", "field": "memo"]
        ]
        // The same source can be imported twice with different project boundaries.
        await store.selectRecording(recordingId: nil, root: repo)?.value
        let encode = try XCTUnwrap(store.state.model?.functions.first { $0.name == "Encode" })
        let assignment = try await moveEncodeCell(encode)
        try await importRun("modern", key: "order.key", history: history, bundleParent: bundleParent)
        await store.selectRecording(recordingId: nil, root: repo)?.value
        try await apply(.init(kind: .remove, ruleId: assignment.id))
        try AtomicFile.write("package format\nfunc Encode() { /* newer */ }\n", to: repo.appendingPathComponent(formatPath))
        await store.build(root: repo)?.value
        try await apply(.init(kind: .move, source: orders, target: risk, members: [organismFormatModule]))
        let restored = try await restoreSavedSnapshots(history, mappings: mappings)
        let replay = OrganismReplay(history: history, bundleParent: bundleParent, restored: restored)
        try await checkReplays(replay)
        try await checkSourceExploration(replay)
        try await checkIncompatibleRun(replay)
        try await checkComparedRuns(replay, encodeId: encode.id)
        return restored
    }

    /// Imports one recorded run; the annotated one carries the producer's own field annotations.
    private func importRun(_ name: String, key: String, history: OrganismBoundaryHistory, bundleParent: URL) async throws {
        let annotated = name == "modern"
        let base: Int64 = annotated ? 1_733_900_000_000_000_000 : 1_733_800_000_000_000_000
        let spans = recordedSpans(base: base, annotated: annotated, events: messageEvents(base: base, key: key, annotated: annotated))
        let bundle = try OrganismHostFixture.writeBundle(in: bundleParent, name: name, manifest: [
            "schemaVersion": 1, "gitCommit": history.commit, "recordingId": name, "name": name,
            "recordingStartUnixNano": String(base), "sourceMode": "local-edits", "sourceSnapshotId": history.captured
        ], spans: ["resourceSpans": [["resource": ["attributes": [OrganismHostFixture.strAttr("service.name", "orders")]],
                                      "scopeSpans": [["spans": spans]]]]])
        await store.importTrace(bundleURL: bundle, root: repo)?.value
        XCTAssertNil(store.state.error)
        XCTAssertEqual(store.state.activeRecording?.spans.count, annotated ? 6 : 5)
    }

    private func messageEvents(base: Int64, key: String, annotated: Bool) -> [[String: Any]] {
        let attr = OrganismHostFixture.strAttr
        var fields = [
            attr("messaging.destination.name", "orders.created"), attr("markview.message.id", "publish-42"),
            attr(key, "42"), OrganismHostFixture.intAttr("order.cents", 1500),
            attr(annotated ? "order.version" : "legacy.version", annotated ? "v2" : "v1"),
            attr("document.body", "private-body-marker"), attr("http.request.header.authorization", "credential-marker")
        ]
        if annotated {
            fields.append(attr("markview.payload.field." + key, "id"))
            fields.append(attr("markview.payload.field.document.body", "body"))
            fields.append(attr("markview.payload.field.absent", "price"))
            fields.append(attr("markview.payload.field.note", "note"))
            fields.append(attr("note", "test"))
            fields.append(attr("markview.payload.field.order.version", "version"))
        }
        let events: [[String: Any]] = [
            ["name": "markview.message.send", "timeUnixNano": String(base + 45_000_000), "attributes": fields],
            ["name": "markview.message.send", "timeUnixNano": String(base + 46_000_000),
             "attributes": [attr("messaging.destination.name", "audit"), attr("markview.message.id", "audit-1")]]
        ]
        return events
    }

    private func recordedSpans(base: Int64, annotated: Bool, events: [[String: Any]]) -> [[String: Any]] {
        let attr = OrganismHostFixture.strAttr
        let trace = organismTraceId, parent = organismParentSpanId, formatPath = organismFormatPath
        var spans = [
            OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: trace, spanId: parent),
                name: "submit",
                SpanTiming(startNs: base, endNs: base + 80_000_000, statusCode: annotated ? 0 : 1),
                SpanDetail(attributes: [attr("code.file.path", "services/orders/main.go"),
                             attr("markview.step.key", "submit"), OrganismHostFixture.intAttr("markview.attempt", 1),
                             attr("code.function.name", "submit"), OrganismHostFixture.intAttr("code.line.number", 15)], events: events)
            ),
            OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: trace, spanId: "aaaa000000000002", parentSpanId: parent),
                name: "Encode",
                SpanTiming(startNs: base + 10_000_000, endNs: base + 40_000_000),
                SpanDetail(attributes: [attr("code.file.path", formatPath), attr("code.function.name", "Encode")])
            ),
            OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: trace, spanId: "aaaa000000000003", parentSpanId: parent),
                name: "Opaque",
                SpanTiming(startNs: base + 50_000_000, endNs: base + 54_000_000, statusCode: 2)
            ),
            OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: trace, spanId: "aaaa000000000004", parentSpanId: parent),
                name: "markview.wait",
                SpanTiming(startNs: base + 54_000_000, endNs: base + 62_000_000),
                SpanDetail(attributes: [attr("markview.wait.kind", "retry_backoff")])
            ),
            OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: trace, spanId: "aaaa000000000005", parentSpanId: parent),
                name: "Opaque",
                SpanTiming(startNs: base + 62_000_000, endNs: base + 76_000_000),
                SpanDetail(attributes: [OrganismHostFixture.intAttr("markview.attempt", 2)], links: [["traceId": trace, "spanId": "aaaa000000000003",
                         "attributes": [["key": "markview.retry", "value": ["boolValue": true]]]]])
            )
        ]
        if annotated {
            spans.append(OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: trace, spanId: "aaaa000000000006", parentSpanId: parent),
                name: "Retry once more",
                SpanTiming(startNs: base + 76_000_000, endNs: base + 79_000_000, statusCode: 2),
                SpanDetail(attributes: [attr("markview.step.key", "publish.retry"), OrganismHostFixture.intAttr("markview.attempt", 3)], links: [["traceId": trace, "spanId": "aaaa000000000005",
                         "attributes": [OrganismHostFixture.boolAttr("markview.retry", true)]]])
            ))
        }
        return spans
    }

    private func moveEncodeCell(_ encode: OrganismFunction) async throws -> OrganismBoundaryRules.Rule {
        let moveStart = bridge.messages.count
        _ = try await page(store.state, moveCellScript)
        try await receive("organismBoundaryPreview", since: moveStart)
        _ = try await page(store.state, applyCellScript)
        try await receive("organismBoundaryApply", since: moveStart)
        let assignment = try XCTUnwrap(store.state.model?.boundaries?.document.rules.last)
        XCTAssertEqual(assignment.members, [encode.id])
        _ = try await page(store.state, movedCellScript)
        return assignment
    }

    private func restoreSavedSnapshots(_ history: OrganismBoundaryHistory, mappings: [[String: String]]) async throws -> CodeOrganismStore {
        let savedCommit = history.savedCommit, format = organismFormatModule, captured = history.captured
        let restored = CodeOrganismStore(host: host)
        await restored.build(root: repo)?.value
        XCTAssertEqual(restored.state.model?.anatomy?.organs[format]?.groupId, risk)
        await restored.selectSnapshot(snapshotId: savedCommit, root: repo)?.value
        XCTAssertEqual(restored.state.model?.anatomy?.organs[ledger]?.groupId, orders)
        XCTAssertEqual(restored.state.model?.anatomy?.organs[format]?.groupId, orders)
        XCTAssertEqual(restored.state.model?.anatomy?.organGroups?.first { $0.id == orders }?.name, "orders")
        try installPayloadMappings(mappings)
        await restored.selectRecording(recordingId: "orders", root: repo)?.value
        XCTAssertEqual(restored.state.currentSnapshotId, captured)
        XCTAssertEqual(restored.state.model?.anatomy?.organs[ledger]?.groupId, risk)
        XCTAssertEqual(restored.state.model?.anatomy?.organs[format]?.groupId, orders)
        XCTAssertEqual(restored.state.model?.boundaries?.document.rules.count, 1)
        return restored
    }

    private func installPayloadMappings(_ rules: [[String: String]]) throws {
        let data = try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "payloadMappings": rules])
        try AtomicFile.write(data, to: ProjectPaths.organismMappingsFile(repo))
    }

    private func checkReplays(_ replay: OrganismReplay) async throws {
        let restored = replay.restored, captured = replay.history.captured, localText = replay.history.localText
        let formatPath = organismFormatPath
        let beforeOpens = bridge.messages.count
        for run in ["orders", "modern"] {
            if run == "modern" {
                await restored.selectRecording(recordingId: run, root: repo)?.value
            }
            let replayed = try await page(restored.state, replayScript)
            XCTAssertEqual(replayed, "ok")
        }
        let opens = bridge.messages.dropFirst(beforeOpens).compactMap { $0["payload"] as? [String: Any] }
            .filter { ($0["action"] as? String) == "organismOpenSource" }
        XCTAssertEqual(opens.count, 4)
        for request in opens {
            XCTAssertEqual(request["snapshotId"] as? String, captured)
            XCTAssertEqual(request["path"] as? String, formatPath)
            XCTAssertEqual(request["line"] as? Int, 4)
        }
        let url = await restored.resolveSourceURL(snapshotId: captured, path: formatPath, root: repo)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(url), encoding: .utf8), localText)
        try await checkSwitchToSource(replay, since: beforeOpens)
    }

    private func checkSwitchToSource(_ replay: OrganismReplay, since beforeOpens: Int) async throws {
        let restored = replay.restored
        let modeChange = try await page(restored.state, """
            view.querySelector('[data-scenario-row][data-operation="Send"]').click();
            body.querySelector('[data-explore-source]').click();
            return 'requested';
            """)
        XCTAssertEqual(modeChange, "requested")
        XCTAssertTrue(bridge.messages.dropFirst(beforeOpens).contains {
            ($0["payload"] as? [String: Any])?["action"] as? String == "organismSelectRecording"
        })
        await restored.selectRecording(recordingId: nil, root: repo)?.value
    }

    private func checkSourceExploration(_ replay: OrganismReplay) async throws {
        let restored = replay.restored
        let explored = try await page(restored.state, exploredSourceScript)
        XCTAssertEqual(explored, "source")
    }

    private func checkIncompatibleRun(_ replay: OrganismReplay) async throws {
        let restored = replay.restored, commit = replay.history.commit, savedCommit = replay.history.savedCommit
        let trace = organismTraceId, parent = organismParentSpanId, bundleParent = replay.bundleParent
        let separate = try OrganismHostFixture.writeBundle(in: bundleParent, name: "committed", manifest: [
            "schemaVersion": 1, "gitCommit": commit, "recordingId": "committed", "sourceSnapshotId": savedCommit
        ], spans: ["resourceSpans": [["scopeSpans": [["spans": [OrganismHostFixture.makeSpan(
            SpanIdentity(traceId: trace, spanId: parent),
            name: "submit",
            SpanTiming(startNs: 1, endNs: 2)
        )]]]]]])
        await restored.importTrace(bundleURL: separate, root: repo)?.value
        XCTAssertNil(restored.state.error)
        await restored.selectRecording(recordingId: "orders", root: repo)?.value
        try await selectComparison("committed", in: restored)
        XCTAssertNil(restored.state.comparison)
        XCTAssertEqual(restored.state.activeRecording?.recordingId, "orders")
        _ = try await page(restored.state, """
            must(view.querySelector('.organism-status.is-error')?.textContent.includes('different source snapshots'),
                'Incompatible snapshot explanation');
            must(!view.querySelector('.is-run-b'), 'Incompatible run must remain separate');
            return 'explained';
            """)
    }

    private func selectComparison(_ other: String, in restored: CodeOrganismStore) async throws {
        let start = bridge.messages.count
        _ = try await page(restored.state, """
            const picker = view.querySelector('#organism-compare-select');
            const option = Array.from(picker.options).find(o => o.value === kind);
            must(option && (kind !== 'committed' || option.textContent.includes('different source snapshot')), 'Compare option');
            picker.value = kind;
            picker.dispatchEvent(new Event('change', { bubbles: true }));
            return 'requested';
            """, kind: other)
        for _ in 0..<50 {
            let payload = bridge.messages.dropFirst(start).compactMap { $0["payload"] as? [String: Any] }
                .first { $0["action"] as? String == "organismCompare" }
            if let payload, case .organismCompare(let a, let b) = XRayCommand.parse("organismCompare", payload: payload) {
                XCTAssertEqual(a, "orders")
                XCTAssertEqual(b, other)
                await restored.compareRecordings(recordingIdA: a, recordingIdB: b, root: repo)?.value
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Missing organismCompare request")
    }

    private func checkComparedRuns(_ replay: OrganismReplay, encodeId: String) async throws {
        let restored = replay.restored
        try await selectComparison("modern", in: restored)
        XCTAssertNil(restored.state.error)
        let compare = try XCTUnwrap(restored.state.comparison)
        XCTAssertEqual(compare.placementB?.groups.first { $0.id == risk }?.functionIds, [encodeId])
        XCTAssertEqual(compare.pairs.count, 1)
        XCTAssertEqual(compare.divergences.map(\.kind), [.statusMismatch, .payloadChanged, .retryAdded])
        XCTAssertEqual(compare.onlyInB.first { $0.attemptNumber == 3 }?.durationMs, 3)
        let compared = try await page(restored.state, comparedRunsScript)
        XCTAssertEqual(compared, "compared")
    }

    // Even an explicit subsequent revision of this same snapshot's rules cannot
    // reclassify the imported occurrence. Leaving playback restores the newer edit.
    func checkNewerRulesAndStalePreview(_ history: OrganismBoundaryHistory, second restored: CodeOrganismStore) async throws {
        let captured = history.captured, format = organismFormatModule
        await store.selectSnapshot(snapshotId: captured, root: repo)?.value
        try await apply(.init(kind: .move, source: orders, target: risk, members: [format]))
        XCTAssertEqual(store.state.model?.anatomy?.organs[format]?.groupId, risk)
        await store.selectRecording(recordingId: "orders", root: repo)?.value
        XCTAssertEqual(store.state.model?.anatomy?.organs[format]?.groupId, orders)
        await store.selectRecording(recordingId: nil, root: repo)?.value
        XCTAssertEqual(store.state.model?.anatomy?.organs[format]?.groupId, risk)
        try await checkStalePreview(second: restored)
    }

    // Two windows opened the same live model. A stale preview cannot replace the winner.
    private func checkStalePreview(second restored: CodeOrganismStore) async throws {
        await store.build(root: repo)?.value
        await restored.build(root: repo)?.value
        let stale = try XCTUnwrap(restored.state.model)
        await restored.changeBoundary(snapshotId: stale.snapshotId, token: try XCTUnwrap(stale.boundaries?.token),
            edit: .init(kind: .rename, source: risk, name: "Other"), root: repo)?.value
        let oldPreview = try XCTUnwrap(restored.state.boundaryPreview)
        try await apply(.init(kind: .rename, source: risk, name: "Risk"))
        await restored.changeBoundary(snapshotId: stale.snapshotId, token: oldPreview.token, root: repo)?.value
        XCTAssertNotNil(restored.state.error)
        await restored.build(root: repo)?.value
        XCTAssertEqual(restored.state.model?.anatomy?.organGroups?.first { $0.id == risk }?.name, "Risk")
        XCTAssertEqual(try originals(), before)
    }
}
