import Foundation

/// Converts raw OTLP spans into imported spans: timing, profile signals, events and source resolution.
struct OrganismImportedSpanBuilder {
    let recordingStartUnixNano: Int64
    let model: OrganismProgramModel
    let mappings: OrganismMappingTable

    /// The imported spans in start, end and key order.
    func spans(from rawSpans: [RawOTLPSpan]) -> [OrganismImportedSpan] {
        rawSpans.map(importedSpan).sorted { lhs, rhs in
            if lhs.startUnixNano != rhs.startUnixNano { return lhs.startUnixNano < rhs.startUnixNano }
            if lhs.endUnixNano != rhs.endUnixNano { return lhs.endUnixNano < rhs.endUnixNano }
            return lhs.spanKey < rhs.spanKey
        }
    }

    private func importedSpan(_ raw: RawOTLPSpan) -> OrganismImportedSpan {
        let links = raw.links.map { OrganismSpanLink(traceId: $0.traceId, spanId: $0.spanId, isRetry: $0.isRetry, attributes: $0.attributes) }
        let events = raw.events.map(importedEvent)
            .sorted { $0.timeUnixNano != $1.timeUnixNano ? $0.timeUnixNano < $1.timeUnixNano : $0.name < $1.name }
        let code = codeLocation(raw)
        let resolution = OrganismSpanResolver.resolve(
            OrganismSpanQuery(serviceName: raw.serviceName, operationName: raw.name, attributes: raw.attributes, code: code),
            against: model, mappings: mappings
        )
        return OrganismImportedSpan(
            identity: OrganismSpanIdentity(
                traceId: raw.traceId, spanId: raw.spanId, parentSpanId: raw.parentSpanId,
                name: raw.name, serviceName: raw.serviceName
            ),
            timing: OrganismSpanTiming(
                startUnixNano: raw.startUnixNano, endUnixNano: raw.endUnixNano,
                recordingStartUnixNano: recordingStartUnixNano
            ),
            signals: signals(raw, links: links),
            evidence: OrganismSpanEvidence(
                code: code, links: links, events: events, attributes: raw.attributes,
                attributeTypes: raw.typedAttributes.mapValues(\.typeName)
            ),
            resolution: resolution
        )
    }

    private func signals(_ raw: RawOTLPSpan, links: [OrganismSpanLink]) -> OrganismSpanSignals {
        let wait = raw.name == "markview.wait"
            ? OrganismWaitSignal(kind: OrganismTraceJSON.nonEmpty(raw.attributes["markview.wait.kind"]))
            : nil
        let retryLink = links.first { $0.isRetry }
        return OrganismSpanSignals(
            status: OrganismSpanStatus(code: raw.statusCode, message: raw.statusMessage),
            wait: wait,
            retryOfSpanKey: retryLink.map { "\($0.traceId):\($0.spanId)" },
            attemptNumber: raw.typedAttributes["markview.attempt"]?.int64Value.flatMap { $0 >= 1 ? Int($0) : nil },
            stepKey: OrganismTraceJSON.nonEmpty(raw.attributes["markview.step.key"])
        )
    }

    private func codeLocation(_ raw: RawOTLPSpan) -> OrganismSpanCodeLocation {
        let codeFilePath = OrganismTraceJSON.nonEmpty(raw.attributes["code.file.path"]) ?? OrganismTraceJSON.nonEmpty(raw.attributes["code.filepath"])
        let codeFunctionName = OrganismTraceJSON.nonEmpty(raw.attributes["code.function.name"]) ?? OrganismTraceJSON.nonEmpty(raw.attributes["code.function"])
        let codeLineNumber = (raw.typedAttributes["code.line.number"]?.int64Value ?? raw.typedAttributes["code.lineno"]?.int64Value)
            .flatMap { $0 >= 1 ? Int($0) : nil }
        return OrganismSpanCodeLocation(filePath: codeFilePath, functionName: codeFunctionName, lineNumber: codeLineNumber)
    }

    private func importedEvent(_ ev: RawOTLPEvent) -> OrganismSpanEvent {
        let kind: OrganismSpanEventKind = switch ev.name {
        case "markview.message.send": .messageSend
        case "markview.message.receive": .messageReceive
        case "exception": .exception
        default: .other
        }
        var event = OrganismSpanEvent(
            name: ev.name, kind: kind,
            time: OrganismEventTime(
                unixNano: ev.timeUnixNano,
                offsetMs: Double(ev.timeUnixNano - recordingStartUnixNano) / 1_000_000.0
            ),
            message: OrganismMessageAddress(
                messageId: OrganismTraceJSON.nonEmpty(ev.attributes["markview.message.id"]) ?? OrganismTraceJSON.nonEmpty(ev.attributes["messaging.message.id"]),
                destination: OrganismTraceJSON.nonEmpty(ev.attributes["messaging.destination.name"])
            ),
            attributes: ev.attributes
        )
        event.attributeTypes = ev.typedAttributes.mapValues(\.typeName)
        return event
    }
}
