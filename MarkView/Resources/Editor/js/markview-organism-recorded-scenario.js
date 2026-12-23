// Occurrences of one captured run, with the comparison helpers that read them.
(function (O) {
    'use strict';

    function attributePreview(raw, type) {
        if (O.redacted(raw)) return 'Redacted';
        if (raw == null) return 'Unavailable';
        if (type !== 'bytes') return previewValue({ representation: raw });
        return bytesPreview(String(raw));
    }

    function bytesPreview(data) {
        if (!/^(?:[A-Za-z0-9+/]*)(?:={0,2})$/.test(data) || data.length % 4) return 'Invalid Base64';
        const size = data.length / 4 * 3 - base64Padding(data);
        const bytes = Array.from(atob(data.slice(0, 32)), c => '0x' + c.charCodeAt(0).toString(16).padStart(2, '0'));
        return bytes.join(' ') + (size > bytes.length ? '…' : '') + ' · ' + size + ' bytes';
    }

    function base64Padding(data) {
        if (data.endsWith('==')) return 2;
        return data.endsWith('=') ? 1 : 0;
    }

    function capturedMessage(span, event) {
        const bound = new Set();
        const fields = (event.bindings || []).map(binding => capturedField(span, event, binding, bound));
        return { fields, metadata: unboundAttributes(span, event, bound) };
    }

    // Records in `bound` the attributes that a field already shows.
    function capturedField(span, event, binding, bound) {
        const { scope, field, attribute, status, valueType } = binding;
        const raw = attributeValue(scope === 'span' ? span : event, attribute);
        const captured = status === 'captured' && raw != null && !O.redacted(raw);
        if (captured || status === 'redacted') bound.add(scope + '.' + attribute);
        return { expression: field, type: valueType || 'Unknown type', destination: event.destination,
            origin: (captured ? 'Captured attribute · ' : 'Attribute · ') + scope + '.' + attribute,
            evidence: bindingEvidence(binding), status,
            redacted: status === 'redacted' || O.redacted(raw),
            representation: captured ? attributePreview(raw, valueType) : undefined };
    }

    function attributeValue({ attributes }, attribute) {
        return Object.hasOwn(attributes || {}, attribute) ? attributes[attribute] : null;
    }

    function bindingEvidence({ annotation, mappings, scope, field, attribute }) {
        const evidence = [];
        if (annotation) evidence.push('Producer annotation · ' + annotation + ' → ' + field);
        for (const rule of mappings || []) {
            evidence.push('Project mapping · ' + [rule.snapshotId, rule.service, rule.operation, rule.direction,
                rule.destination].filter(Boolean).join(' · ') + ' · ' + scope + '.' + attribute + ' → ' + field);
        }
        return evidence;
    }

    function unboundAttributes(span, event, bound) {
        const metadata = [];
        for (const [scope, source] of [['event', event], ['span', span]]) {
            for (const [key, value] of Object.entries(source.attributes || {})) {
                if (bound.has(scope + '.' + key) || scope === 'event' && key.startsWith('markview.payload.field.')) continue;
                const type = source.attributeTypes?.[key];
                metadata.push({ label: scope + '.' + key, value: attributePreview(value, type), type });
            }
        }
        return metadata;
    }

    function recordedScenario(model, recording, side = 'single') {
        const roots = recording.spans.filter(s => !s.parentSpanId);
        const path = O.scenarioGraph('Recorded run', recording.name + (roots.length === 1 ? ' · ' + roots[0].name : ''), model);
        const spans = new Map(recording.spans.map(span => [span.spanKey, span]));
        const run = { path, side, spans, boundaries: O.recordedBoundaries(model, recording),
            links: messageLinks(recording), children: childSpans(spans) };
        for (const span of spans.values()) addSpan(run, span);
        addGaps(path, recording);
        path.rows.sort((a, b) => a.offsetMs - b.offsetMs);
        path.initial = path.rows[0]?.id;
        return path;
    }

    function pushTo(map, id, item) {
        if (!map.has(id)) map.set(id, []);
        map.get(id).push(item);
    }

    function messageLinks(recording) {
        const links = new Map();
        for (const link of recording.messageLinks || []) {
            if (!link.sendEventId || !link.receiveEventId) continue;
            for (const id of [link.sendEventId, link.receiveEventId]) pushTo(links, id, link);
        }
        return links;
    }

    function parentKey(span) {
        return span.traceId + ':' + span.parentSpanId;
    }

    function childSpans(spans) {
        const children = new Map();
        for (const span of spans.values()) {
            const parent = parentKey(span);
            if (spans.has(parent)) pushTo(children, parent, span.spanKey);
        }
        return children;
    }

    // Siblings run in lanes of their own; a lone child stays on the main path.
    function spanLane(run, span) {
        const parent = parentKey(span);
        const siblings = run.children.get(parent) || [];
        if (siblings.length <= 1) return 'main';
        const position = siblings.indexOf(span.spanKey);
        const lane = 'children:' + parent + ':' + position;
        run.path.lanes.set(lane, 'Child ' + (position + 1) + ' · ' + run.spans.get(parent).name);
        return lane;
    }

    function spanContext(run, span) {
        const target = O.spanTargetInfo(span);
        const source = target.mapped && target.filePath ? { filePath: target.filePath, line: target.line || 1 } : null;
        return { source, moduleId: target.moduleId, precision: target.precision, fnId: target.functionId,
            span, side: run.side, observed: true, boundary: run.boundaries.get(span.spanKey) };
    }

    function spanKind(span) {
        if (span.statusCode === 'error') return 'Error';
        if (span.isWaitingInterval) return 'Wait';
        return span.isRetryAttempt ? 'Retry' : 'Span';
    }

    function spanOutcome(span, kind) {
        if (kind === 'Error') return span.statusMessage || 'Recorded error';
        if (kind === 'Wait') return span.waitKind || 'Recorded wait';
        return 'Span ended · ' + (span.statusCode || 'status unknown');
    }

    function addSpan(run, span) {
        const lane = spanLane(run, span);
        const context = spanContext(run, span);
        const parents = [...new Set([parentKey(span), span.retryOfSpanKey])].filter(id => run.spans.has(id));
        const kind = spanKind(span);
        O.addOccurrence(run.path, { ...context, id: span.spanKey, kind, label: span.name, from: span.serviceName,
            offsetMs: span.startOffsetMs, mechanism: span.isRetryAttempt ? 'Linked retry' : kind,
            outcome: spanOutcome(span, kind) }, parents, { lane });
        for (const [i, event] of (span.events || []).entries()) {
            if (event.kind !== 'messageSend' && event.kind !== 'messageReceive') continue;
            addMessage(run, { span, event, i, context, lane });
        }
    }

    function addMessage(run, { span, event, i, context, lane }) {
        const send = event.kind === 'messageSend';
        const id = event.occurrenceId || span.spanKey + ':event:' + i;
        const delivery = run.links.get(id) || [];
        const causes = send ? [span.spanKey] : [span.spanKey, ...delivery.map(link => link.sendEventId)];
        const destination = event.destination || 'Unknown destination';
        const { fields, metadata } = capturedMessage(span, event);
        O.addOccurrence(run.path, { ...context, id, kind: send ? 'Send' : 'Receive', label: destination,
            from: send ? span.serviceName : destination, to: send ? destination : span.serviceName,
            mechanism: event.name, offsetMs: event.offsetMs, event, delivery, metadata,
            before: send ? [] : fields, after: send ? fields : [],
            outcome: messageOutcome(send, delivery)
        }, causes, { lane, groups: [span.spanKey] });
    }

    function messageOutcome(send, delivery) {
        if (delivery.length) return 'Observed delivery · ' + delivery.map(link => link.causalKind).join(', ');
        return send ? 'No confirmed receive' : 'Observed receipt · source send unresolved';
    }

    function addGaps(path, recording) {
        for (const [i, gap] of (recording.observationGaps || []).entries()) {
            path.lanes.set('gaps', 'Observation gaps');
            O.addOccurrence(path, { id: gap.id || 'gap-' + i, kind: 'Gap', label: 'Observation gap', offsetMs: gap.startOffsetMs,
                origin: 'Recording · coverage gap', outcome: gap.parentSpanKey ? 'No child span observed' : 'No span observed', gap },
                [], { lane: 'gaps' });
        }
    }

    function previewValue(item) {
        const raw = item.representation;
        if (item.status === 'conflict') return 'Conflict · unavailable';
        if (item.redacted) return 'Redacted';
        if (item.status === 'error') return 'Error' + (raw == null ? '' : ' · ' + String(raw).slice(0, 180));
        if (item.status === 'empty') return 'Empty result';
        if (raw == null) return 'Unavailable';
        return clippedText(raw === '' ? '""' : String(raw));
    }

    function clippedText(text) {
        return text.length > 180 ? text.slice(0, 180) + '… · ' + text.length + ' characters' : text;
    }

    /** Each run's occurrence behind a divergence: its message event when the divergence names one, else its span. */
    function divergenceOccurrences(div) {
        return ['A', 'B'].flatMap(side => {
            const event = div['eventId' + side], id = event || div['spanKey' + side];
            return id ? [{ side, id, event: Boolean(event) }] : [];
        });
    }

    const unpairedEventReasons = { missingFields: 'Unknown destination',
        ambiguousKey: 'Repeated direction and destination',
        noCounterpart: 'No event with this direction and destination in the other run' };

    /** Sends and receives of one run that stay unpaired inside its paired steps, each at its own recorded time. */
    function unpairedMessageEvents(cmp, side) {
        return (cmp.pairs || []).flatMap(pair => (pair.unpairedEvents || []).filter(event => event.run === side).map(event => ({
            id: event.eventId, side, offsetMs: event.offsetMs, reason: unpairedEventReasons[event.reason],
            label: (event.kind === 'messageSend' ? 'Send' : 'Receive') + ' · ' + (event.destination || 'Unknown destination') +
                ' · ' + pair.stepKey + ' · attempt ' + pair.attemptNumber
        }))).sort((a, b) => a.offsetMs - b.offsetMs);
    }

    Object.assign(O, { recordedScenario, capturedMessage, previewValue, divergenceOccurrences, unpairedMessageEvents });
})(window["MVOrganism"]);
