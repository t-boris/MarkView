import Foundation

struct RawOTLPEvent: Sendable {
    let name: String
    let timeUnixNano: Int64
    let typedAttributes: [String: OrganismOTLPValue]
    let attributes: [String: String]
}

struct RawOTLPLink: Sendable {
    let traceId: String
    let spanId: String
    let isRetry: Bool
    let attributes: [String: String]
}

struct RawOTLPSpan: Sendable {
    let traceId: String
    let spanId: String
    let parentSpanId: String?
    let name: String
    let serviceName: String
    let startUnixNano: Int64
    let endUnixNano: Int64
    let statusCode: OrganismSpanStatusCode
    let statusMessage: String?
    let typedAttributes: [String: OrganismOTLPValue]
    let attributes: [String: String]
    let links: [RawOTLPLink]
    let events: [RawOTLPEvent]
}

struct ParsedOTLPPayload: Sendable {
    let spans: [RawOTLPSpan]
    let resourceRecordingStartUnixNano: Int64?
    let earliestSpanStartUnixNano: Int64?
}

/// Gathers the spans of every resource group and checks what must agree across groups.
private struct OTLPSpanCollector {
    let expectedGitCommit: String
    private var spans: [RawOTLPSpan] = []
    private var identities = Set<String>()
    private var resourceStartNs: Int64?
    private var earliestSpanStartNs: Int64?

    init(expectedGitCommit: String) {
        self.expectedGitCommit = expectedGitCommit
    }

    var payload: ParsedOTLPPayload {
        ParsedOTLPPayload(
            spans: spans,
            resourceRecordingStartUnixNano: resourceStartNs,
            earliestSpanStartUnixNano: earliestSpanStartNs
        )
    }

    mutating func addResourceGroup(_ rawRS: Any) throws {
        guard let rsDict = rawRS as? [String: Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("Each resourceSpans entry must be an object")
        }
        let resourceAttrs = try OrganismOTLPParser.parseAttributes((rsDict["resource"] as? [String: Any])?["attributes"])
        try checkRevision(resourceAttrs.typed)
        try noteRecordingStart(resourceAttrs.typed)

        let serviceName = resourceAttrs.flat["service.name"] ?? ""
        let rawScopeSpans = rsDict["scopeSpans"] ?? rsDict["instrumentationLibrarySpans"]
        guard let rawScopeSpans, !(rawScopeSpans is NSNull) else { return }
        guard let scopeSpansArray = rawScopeSpans as? [Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("scopeSpans must be an array")
        }
        for rawSS in scopeSpansArray {
            try addScope(rawSS, serviceName: serviceName)
        }
    }

    /// Enforces revision consistency across every resource group (Profile §3 check #4).
    private func checkRevision(_ attributes: [String: OrganismOTLPValue]) throws {
        for revKey in ["markview.git.commit", "vcs.revision.id"] {
            guard let val = attributes[revKey] else { continue }
            let text = try val.stringRepresentation().trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty && text != expectedGitCommit {
                throw OrganismTraceImportError.conflictingGitCommit(manifest: expectedGitCommit, spanMetadata: text)
            }
        }
    }

    private mutating func noteRecordingStart(_ attributes: [String: OrganismOTLPValue]) throws {
        guard let startVal = attributes["markview.recording.start_unix_nano"] else { return }
        guard let parsedStart = startVal.int64Value, parsedStart > 0 else {
            throw OrganismTraceImportError.invalidComparisonFields("markview.recording.start_unix_nano must be a positive integer.")
        }
        if let existing = resourceStartNs, existing != parsedStart {
            throw OrganismTraceImportError.invalidComparisonFields("Conflicting markview.recording.start_unix_nano across resources.")
        }
        resourceStartNs = parsedStart
    }

    private mutating func addScope(_ rawSS: Any, serviceName: String) throws {
        guard let ssDict = rawSS as? [String: Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("Each scopeSpans entry must be an object")
        }
        guard let rawSpans = ssDict["spans"], !(rawSpans is NSNull) else { return }
        guard let spansArray = rawSpans as? [Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("spans must be an array")
        }
        for rawSpan in spansArray {
            try add(OrganismOTLPParser.parseSpan(rawSpan, serviceName: serviceName))
        }
    }

    private mutating func add(_ span: RawOTLPSpan) throws {
        if earliestSpanStartNs.map({ span.startUnixNano < $0 }) ?? true {
            earliestSpanStartNs = span.startUnixNano
        }
        guard identities.insert(span.traceId + ":" + span.spanId).inserted else {
            throw OrganismTraceImportError.invalidOTLPJSON("Duplicate span identity in recording")
        }
        spans.append(span)
    }
}

/// Reads an OTLP/JSON `spans.json` into raw spans, failing closed on anything it cannot validate.
enum OrganismOTLPParser {
    static func parse(at spansURL: URL, expectedGitCommit: String) throws -> ParsedOTLPPayload {
        let data: Data
        do { data = try Data(contentsOf: spansURL) } catch {
            throw OrganismTraceImportError.missingSpans(spansURL.path)
        }
        let jsonObject: Any
        do { jsonObject = try JSONSerialization.jsonObject(with: data, options: []) } catch {
            throw OrganismTraceImportError.invalidOTLPJSON("spans.json is not valid JSON: \(error.localizedDescription)")
        }
        guard let root = jsonObject as? [String: Any], let resourceSpansArray = root["resourceSpans"] as? [Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("spans.json must be an OTLP object with a resourceSpans array")
        }


        var collector = OTLPSpanCollector(expectedGitCommit: expectedGitCommit)
        for rawRS in resourceSpansArray {
            try collector.addResourceGroup(rawRS)
        }
        return collector.payload
    }

    static func parseSpan(_ raw: Any, serviceName: String) throws -> RawOTLPSpan {
        guard let dict = raw as? [String: Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("Each span must be an object")
        }
        guard let traceId = dict["traceId"] as? String, !traceId.isEmpty,
              let spanId = dict["spanId"] as? String, !spanId.isEmpty else {
            throw OrganismTraceImportError.invalidOTLPJSON("Span is missing non-empty traceId or spanId")
        }
        guard let startNs = OrganismTraceJSON.int64(dict["startTimeUnixNano"]), startNs >= 0,
              let endNs = OrganismTraceJSON.int64(dict["endTimeUnixNano"]), endNs >= startNs else {
            throw OrganismTraceImportError.invalidOTLPJSON("Span \(spanId) has invalid start/end timestamps")
        }

        let spanAttrs = try parseAttributes(dict["attributes"])
        let links = try parseLinks(dict["links"])
        let events = try parseEvents(dict["events"])

        var (statusCode, statusMessage) = parseStatus(dict["status"])
        if let exceptionEvent = events.first(where: { $0.name == "exception" }) {
            statusCode = .error
            if statusMessage == nil {
                statusMessage = OrganismTraceRedaction.screenedMessage(exceptionEvent.attributes["exception.message"])
            }
        }

        return RawOTLPSpan(
            traceId: traceId, spanId: spanId, parentSpanId: OrganismTraceJSON.nonEmpty(dict["parentSpanId"] as? String),
            name: (dict["name"] as? String) ?? "", serviceName: serviceName,
            startUnixNano: startNs, endUnixNano: endNs, statusCode: statusCode, statusMessage: statusMessage,
            typedAttributes: spanAttrs.typed, attributes: spanAttrs.flat, links: links, events: events
        )
    }

    private static func parseStatus(_ raw: Any?) -> (OrganismSpanStatusCode, String?) {
        guard let dict = raw as? [String: Any] else { return (.unset, nil) }
        let message = OrganismTraceRedaction.screenedMessage(dict["message"] as? String)
        if let intCode = OrganismTraceJSON.strictInt(dict["code"]) {
            return (intCode == 1 ? .ok : (intCode == 2 ? .error : .unset), message)
        }
        if let strCode = dict["code"] as? String {
            switch strCode {
            case "STATUS_CODE_OK", "OK": return (.ok, message)
            case "STATUS_CODE_ERROR", "ERROR": return (.error, message)
            default: return (.unset, message)
            }
        }
        return (.unset, message)
    }

    private static func parseLinks(_ raw: Any?) throws -> [RawOTLPLink] {
        guard let raw, !(raw is NSNull) else { return [] }
        guard let arr = raw as? [Any] else { throw OrganismTraceImportError.invalidOTLPJSON("span.links must be an array") }
        return try arr.map { item in
            guard let dict = item as? [String: Any] else {
                throw OrganismTraceImportError.invalidOTLPJSON("Each span link must be an object")
            }
            let traceId = (dict["traceId"] as? String) ?? ""
            let spanId = (dict["spanId"] as? String) ?? ""
            let attrs = try parseAttributes(dict["attributes"])
            let isRetry = !traceId.isEmpty && !spanId.isEmpty && attrs.typed["markview.retry"] == .bool(true)
            return RawOTLPLink(traceId: traceId, spanId: spanId, isRetry: isRetry, attributes: attrs.flat)
        }
    }

    private static func parseEvents(_ raw: Any?) throws -> [RawOTLPEvent] {
        guard let raw, !(raw is NSNull) else { return [] }
        guard let arr = raw as? [Any] else { throw OrganismTraceImportError.invalidOTLPJSON("span.events must be an array") }
        return try arr.map { item in
            guard let dict = item as? [String: Any] else {
                throw OrganismTraceImportError.invalidOTLPJSON("Each span event must be an object")
            }
            let name = (dict["name"] as? String) ?? ""
            guard let timeNs = OrganismTraceJSON.int64(dict["timeUnixNano"]), timeNs >= 0 else {
                throw OrganismTraceImportError.invalidOTLPJSON("Span event '\(name)' is missing valid timeUnixNano")
            }
            let attrs = try parseAttributes(dict["attributes"])
            return RawOTLPEvent(name: name, timeUnixNano: timeNs, typedAttributes: attrs.typed, attributes: attrs.flat)
        }
    }

    static func parseAttributes(_ raw: Any?) throws -> (typed: [String: OrganismOTLPValue], flat: [String: String]) {
        guard let raw, !(raw is NSNull) else { return ([:], [:]) }
        guard let arr = raw as? [Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("OTLP attributes must be an array of KeyValue objects")
        }
        var typed: [String: OrganismOTLPValue] = [:]
        var flat: [String: String] = [:]
        for item in arr {
            guard let kv = item as? [String: Any], let key = kv["key"] as? String,
                  let rawVal = kv["value"], !(rawVal is NSNull),
                  let parsed = parseAnyValue(rawVal) else { continue }
            guard typed[key] == nil else {
                throw OrganismTraceImportError.invalidOTLPJSON("Duplicate OTLP attribute key")
            }
            typed[key] = parsed
            flat[key] = try parsed.stringRepresentation()
        }
        return (typed, OrganismTraceRedaction.screened(flat))
    }

    private static func parseAnyValue(_ raw: Any) -> OrganismOTLPValue? {
        guard let dict = raw as? [String: Any] else { return nil }
        return parseScalarValue(dict) ?? parseCollectionValue(dict)
    }

    private static func parseScalarValue(_ dict: [String: Any]) -> OrganismOTLPValue? {
        if let s = dict["stringValue"] as? String { return .string(s) }
        if let b = OrganismTraceJSON.strictBool(dict["boolValue"]) { return .bool(b) }
        if let i = OrganismTraceJSON.int64(dict["intValue"]) { return .int(i) }
        if let d = OrganismTraceJSON.strictDouble(dict["doubleValue"]) { return .double(d) }
        if let bytes = dict["bytesValue"] as? String { return .bytes(bytes) }
        return nil
    }

    private static func parseCollectionValue(_ dict: [String: Any]) -> OrganismOTLPValue? {
        if let arrDict = dict["arrayValue"] as? [String: Any], let values = arrDict["values"] as? [Any] {
            return parseArrayValue(values)
        }
        if let kvDict = dict["kvlistValue"] as? [String: Any], let values = kvDict["values"] as? [Any] {
            return parseKeyValueList(values)
        }
        return nil
    }

    private static func parseArrayValue(_ values: [Any]) -> OrganismOTLPValue? {
        let items = values.compactMap { parseAnyValue($0) }
        guard items.count == values.count else { return nil }
        return .array(items)
    }

    private static func parseKeyValueList(_ values: [Any]) -> OrganismOTLPValue? {
        let pairs: [(String, OrganismOTLPValue)] = values.compactMap { item in
            guard let entry = item as? [String: Any], let key = entry["key"] as? String,
                  let valObj = entry["value"], let parsed = parseAnyValue(valObj) else { return nil }
            return (key, OrganismTraceRedaction.sensitive(key) ? .string("[REDACTED]") : parsed)
        }
        guard pairs.count == values.count, Set(pairs.map(\.0)).count == pairs.count else { return nil }
        return .kvList(pairs)
    }
}
