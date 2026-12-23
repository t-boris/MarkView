import Foundation

/// One span of a test recording, as the OTLP JSON a bundle's `spans.json` carries.
struct TraceSpan {
    var traceId: String = "4bf92f3577b34da6a3ce929d0e0e4736"
    var spanId: String
    var parentSpanId: String? = nil
    var name: String
    var baseNs: Int64
    var startMs: Int64
    var endMs: Int64
    var statusCode: Any = 1
    var statusMessage: String? = nil
    var attributes: [[String: Any]] = []
    var events: [[String: Any]] = []
    var links: [[String: Any]] = []

    var json: [String: Any] {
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
}
