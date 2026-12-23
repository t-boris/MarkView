import Foundation
import XCTest
@testable import MarkViewCore

/// The spans of the two payment runs the comparison scenario reads: a first-attempt success and a retried charge.
extension OrganismTraceAndComparisonTests {
    func firstRunHandlingSpans() -> [[String: Any]] {
        let baseNsA = Self.paymentStartA
        let traceA = Self.paymentTraceA
        return [
            TraceSpan(
                traceId: traceA, spanId: "a000000000000001", name: "POST /v1/payments",
                baseNs: baseNsA, startMs: 5, endMs: 120,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/payment/handler.go"),
                    otlpAttr("code.function.name", string: "CreatePayment"),
                    otlpAttr("code.line.number", int: 5),
                    otlpAttr("markview.step.key", string: "payment.handle"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
            TraceSpan(
                traceId: traceA, spanId: "a000000000000002", parentSpanId: "a000000000000001", name: "payment.authorize",
                baseNs: baseNsA, startMs: 10, endMs: 115,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/payment/service.go"),
                    otlpAttr("code.function.name", string: "Authorize"),
                    otlpAttr("code.line.number", int: 13),
                    otlpAttr("markview.step.key", string: "payment.authorize"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
        ]
    }

    func firstRunParallelSpans() -> [[String: Any]] {
        let baseNsA = Self.paymentStartA
        let traceA = Self.paymentTraceA
        return [
            // Parallel steps in order P1 then P2
            TraceSpan(
                traceId: traceA, spanId: "a000000000000003", parentSpanId: "a000000000000002", name: "payment.fraud",
                baseNs: baseNsA, startMs: 15, endMs: 35,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/payment/service.go"),
                    otlpAttr("code.function.name", string: "CheckFraud"),
                    otlpAttr("markview.step.key", string: "payment.parallel.p1"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
            TraceSpan(
                traceId: traceA, spanId: "a000000000000004", parentSpanId: "a000000000000002", name: "payment.balance",
                baseNs: baseNsA, startMs: 25, endMs: 45,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/payment/service.go"),
                    otlpAttr("code.function.name", string: "CheckBalance"),
                    otlpAttr("markview.step.key", string: "payment.parallel.p2"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
        ]
    }

    func firstRunChargeAndSaveSpans() -> [[String: Any]] {
        let baseNsA = Self.paymentStartA
        let traceA = Self.paymentTraceA
        return [
            // Gateway first-attempt success
            TraceSpan(
                traceId: traceA, spanId: "a000000000000005", parentSpanId: "a000000000000002", name: "gateway.charge",
                baseNs: baseNsA, startMs: 50, endMs: 85, statusCode: 1,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                    otlpAttr("code.function.name", string: "Charge"),
                    otlpAttr("code.line.number", int: 5),
                    otlpAttr("markview.step.key", string: "payment.gateway.charge"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
            // DB persistence
            TraceSpan(
                traceId: traceA, spanId: "a000000000000006", parentSpanId: "a000000000000002", name: "db.save_payment",
                baseNs: baseNsA, startMs: 90, endMs: 110, statusCode: 1,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/storage/payments_repo.go"),
                    otlpAttr("code.function.name", string: "InsertPayment"),
                    otlpAttr("code.line.number", int: 5),
                    otlpAttr("markview.step.key", string: "payment.db.persist"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
        ]
    }

    func firstRunUnpairableSpans() -> [[String: Any]] {
        let baseNsA = Self.paymentStartA
        let traceA = Self.paymentTraceA
        return [
            // Span missing stepKey -> must stay unpaired with reason .missingFields
            TraceSpan(
                traceId: traceA, spanId: "a000000000000007", parentSpanId: "a000000000000002", name: "unkeyed.debug",
                baseNs: baseNsA, startMs: 111, endMs: 114
            ).json,
            // Duplicate key in A (two occurrences of duplicate.step#1) -> must be unpaired with .ambiguousKey
            TraceSpan(
                traceId: traceA, spanId: "a000000000000008", parentSpanId: "a000000000000002", name: "dup.work",
                baseNs: baseNsA, startMs: 46, endMs: 48,
                attributes: [
                    otlpAttr("markview.step.key", string: "duplicate.step"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
            TraceSpan(
                traceId: traceA, spanId: "a000000000000009", parentSpanId: "a000000000000002", name: "dup.work",
                baseNs: baseNsA, startMs: 48, endMs: 49,
                attributes: [
                    otlpAttr("markview.step.key", string: "duplicate.step"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
        ]
    }

    func retryRunHandlingSpans() -> [[String: Any]] {
        let baseNsB = Self.paymentStartB
        let traceB = Self.paymentTraceB
        return [
            TraceSpan(
                traceId: traceB, spanId: "b000000000000001", name: "POST /v1/payments",
                baseNs: baseNsB, startMs: 5, endMs: 240,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/payment/handler.go"),
                    otlpAttr("code.function.name", string: "CreatePayment"),
                    otlpAttr("code.line.number", int: 5),
                    otlpAttr("markview.step.key", string: "payment.handle"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
            TraceSpan(
                traceId: traceB, spanId: "b000000000000002", parentSpanId: "b000000000000001", name: "payment.authorize",
                baseNs: baseNsB, startMs: 12, endMs: 225,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/payment/service.go"),
                    otlpAttr("code.function.name", string: "Authorize"),
                    otlpAttr("code.line.number", int: 13),
                    otlpAttr("markview.step.key", string: "payment.authorize"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
        ]
    }

    func retryRunParallelSpans() -> [[String: Any]] {
        let baseNsB = Self.paymentStartB
        let traceB = Self.paymentTraceB
        return [
            // Parallel steps in REVERSED order: P2 starts at 15ms, P1 starts at 25ms!
            TraceSpan(
                traceId: traceB, spanId: "b000000000000004", parentSpanId: "b000000000000002", name: "payment.balance",
                baseNs: baseNsB, startMs: 15, endMs: 35,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/payment/service.go"),
                    otlpAttr("code.function.name", string: "CheckBalance"),
                    otlpAttr("markview.step.key", string: "payment.parallel.p2"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
            TraceSpan(
                traceId: traceB, spanId: "b000000000000003", parentSpanId: "b000000000000002", name: "payment.fraud",
                baseNs: baseNsB, startMs: 25, endMs: 45,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/payment/service.go"),
                    otlpAttr("code.function.name", string: "CheckFraud"),
                    otlpAttr("markview.step.key", string: "payment.parallel.p1"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
        ]
    }

    func retryRunFailedChargeSpans() -> [[String: Any]] {
        let baseNsB = Self.paymentStartB
        let traceB = Self.paymentTraceB
        return [
            // Gateway attempt 1 hits transient error
            TraceSpan(
                traceId: traceB, spanId: "b000000000000005", parentSpanId: "b000000000000002", name: "gateway.charge",
                baseNs: baseNsB, startMs: 50, endMs: 80, statusCode: 2, statusMessage: "upstream 503",
                attributes: [
                    otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                    otlpAttr("code.function.name", string: "Charge"),
                    otlpAttr("code.line.number", int: 5),
                    otlpAttr("markview.step.key", string: "payment.gateway.charge"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
            // Explicit backoff wait [80..145ms]
            TraceSpan(
                traceId: traceB, spanId: "b000000000000006", parentSpanId: "b000000000000002", name: "markview.wait",
                baseNs: baseNsB, startMs: 80, endMs: 145, statusCode: 1,
                attributes: [
                    otlpAttr("markview.wait.kind", string: "retry_backoff"),
                    otlpAttr("markview.step.key", string: "payment.gateway.backoff"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
        ]
    }

    func retryRunSuccessSpans() -> [[String: Any]] {
        let baseNsB = Self.paymentStartB
        let traceB = Self.paymentTraceB
        return [
            // Explicitly linked retry attempt 2 [145..190ms] succeeds!
            TraceSpan(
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
            ).json,
            // DB persistence [192..220ms]
            TraceSpan(
                traceId: traceB, spanId: "b000000000000008", parentSpanId: "b000000000000002", name: "db.save_payment",
                baseNs: baseNsB, startMs: 192, endMs: 220, statusCode: 1,
                attributes: [
                    otlpAttr("code.file.path", string: "internal/storage/payments_repo.go"),
                    otlpAttr("code.function.name", string: "InsertPayment"),
                    otlpAttr("code.line.number", int: 5),
                    otlpAttr("markview.step.key", string: "payment.db.persist"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
            // Single occurrence in B of duplicate.step#1 -> ambiguous because A has 2!
            TraceSpan(
                traceId: traceB, spanId: "b000000000000009", parentSpanId: "b000000000000002", name: "dup.work",
                baseNs: baseNsB, startMs: 46, endMs: 48,
                attributes: [
                    otlpAttr("markview.step.key", string: "duplicate.step"),
                    otlpAttr("markview.attempt", intString: 1),
                ]
            ).json,
        ]
    }
}

extension OrganismTraceAndComparisonTests {
    private static let paymentTraceA = "11111111111111111111111111111111"
    private static let paymentTraceB = "22222222222222222222222222222222"
}
