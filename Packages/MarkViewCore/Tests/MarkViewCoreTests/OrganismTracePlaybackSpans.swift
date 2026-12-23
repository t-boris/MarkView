import Foundation
import XCTest
@testable import MarkViewCore

/// The spans of the playback recording: overlapping work, a failed charge, a wait and its linked retry.
extension OrganismTraceAndComparisonTests {
    func playbackHandlerSpan() -> [String: Any] {
        let baseNs = Self.playbackStart
        let traceId = Self.playbackTrace
        // Root handler [0..220ms]
        return TraceSpan(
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
        ).json
    }

    func playbackAuthorizeSpan() -> [String: Any] {
        let baseNs = Self.playbackStart
        let traceId = Self.playbackTrace
        // Authorize [10..210ms] emits BOTH a causally linked send (msg-linked) AND an unlinked send (msg-unlinked)
        return TraceSpan(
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
        ).json
    }

    func playbackSlowLookupSpan() -> [String: Any] {
        let baseNs = Self.playbackStart
        let traceId = Self.playbackTrace
        // Overlapping normal slow DB span [15..95ms] — NOT a markview.wait!
        return TraceSpan(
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
        ).json
    }

    func playbackFailedChargeSpan() -> [String: Any] {
        let baseNs = Self.playbackStart
        let traceId = Self.playbackTrace
        // Gateway attempt 1 [30..80ms]: receives msg-linked via explicit span link (different traceId to test spanLink!)
        // and fails with status ERROR + exception event.
        return TraceSpan(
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
        ).json
    }

    func playbackUnlinkedConsumerSpan() -> [String: Any] {
        let baseNs = Self.playbackStart
        // Unrelated span [28..45ms] receiving msg-unlinked with NO parent-child & NO span link!
        return TraceSpan(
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
        ).json
    }

    func playbackWaitSpan() -> [String: Any] {
        let baseNs = Self.playbackStart
        let traceId = Self.playbackTrace
        // Explicit waiting interval [80..145ms]
        return TraceSpan(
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
        ).json
    }

    func playbackRetrySpan() -> [String: Any] {
        let baseNs = Self.playbackStart
        let traceId = Self.playbackTrace
        // Explicitly linked retry attempt 2 [145..190ms] revisiting the same Charge cell!
        return TraceSpan(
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
        ).json
    }
}
