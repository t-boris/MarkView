// Code Organism: deterministic playback of one recording (REQ-005).
(function (O) {
    'use strict';

    /** @param {any} res */
    function resolutionKind(res) {
        if (res.functionId) return 'function';
        if (res.fileId) return 'file';
        return res.moduleId ? 'module' : 'none';
    }

    /**
     * @param {any} res
     * @param {any} span
     */
    function unmappedTarget(res, span) {
        const known = res || {};
        return {
            mapped: false,
            precision: 'none',
            source: known.source || 'unmapped',
            moduleId: null,
            fileId: null,
            functionId: null,
            targetId: null,
            filePath: known.filePath || null,
            line: known.line || null,
            label: known.label || (span && span.name) || 'Unmapped span'
        };
    }

    /** The module, file and function a mapped resolution names; absent ones are null. */
    function resolutionIds(res) {
        return { moduleId: res.moduleId || null, fileId: res.fileId || null, functionId: res.functionId || null };
    }

    function mappedTarget(res, span) {
        const kind = resolutionKind(res);
        const targetId = kind === 'none' ? null : kind + ':' + res[kind + 'Id'];
        const ids = resolutionIds(res);
        return {
            mapped: Boolean(targetId),
            precision: res.precision || kind,
            source: res.source || 'mapping',
            moduleId: ids.moduleId,
            fileId: ids.fileId,
            functionId: ids.functionId,
            targetId: targetId,
            filePath: res.filePath || null,
            line: typeof res.line === 'number' ? res.line : null,
            label: res.label || span.name || ''
        };
    }

    /**
     * Extract target information for a span strictly from its import-time resolution (REQ-005).
     * Never invents targets for unmapped spans.
     * @param {any} span
     */
    function spanTargetInfo(span) {
        const res = span && span.resolution;
        if (!res || res.status !== 'mapped') return unmappedTarget(res, span);
        return mappedTarget(res, span);
    }

    /**
     * Collect sorted unique event timestamps (ms) for next/prev event stepping (REQ-005).
     * @param {any} recording
     * @returns {number[]}
     */
    function collectEventTimestamps(recording) {
        if (!recording) return [];
        if (recording.playbackTimestamps?.length) return recording.playbackTimestamps[0] > 0 ?
            [0, ...recording.playbackTimestamps] : recording.playbackTimestamps;
        /** @type {Set<number>} */
        const stamps = new Set();
        stamps.add(0);
        const add = function (v) {
            if (typeof v === 'number' && Number.isFinite(v) && v >= 0) {
                stamps.add(v);
            }
        };
        add(recording.durationMs);
        (recording.spans || []).forEach(function (span) {
            add(span.startOffsetMs);
            add(span.endOffsetMs);
            (span.events || []).forEach(function (ev) { add(ev.offsetMs); });
        });
        (recording.messageLinks || []).forEach(function (link) {
            add(link.sendOffsetMs);
            add(link.receiveOffsetMs);
        });
        (recording.observationGaps || []).forEach(function (gap) {
            add(gap.startOffsetMs);
            add(gap.endOffsetMs);
        });
        return Array.from(stamps).sort(function (a, b) { return a - b; });
    }

    /**
     * Step forward to the next distinct event timestamp.
     * @param {number[]} timestamps
     * @param {number} currentMs
     * @returns {number}
     */
    function nextEventTime(timestamps, currentMs) {
        if (!timestamps || !timestamps.length) return currentMs || 0;
        const cur = Number(currentMs) || 0;
        for (let i = 0; i < timestamps.length; i++) {
            if (timestamps[i] > cur + 1e-9) return timestamps[i];
        }
        return timestamps[timestamps.length - 1];
    }

    /**
     * Step backward to the previous distinct event timestamp.
     * @param {number[]} timestamps
     * @param {number} currentMs
     * @returns {number}
     */
    function prevEventTime(timestamps, currentMs) {
        if (!timestamps || !timestamps.length) return 0;
        const cur = Number(currentMs) || 0;
        for (let i = timestamps.length - 1; i >= 0; i--) {
            if (timestamps[i] < cur - 1e-9) return timestamps[i];
        }
        return timestamps[0];
    }

    /**
     * Check whether an interval [start, end] is active at instant `t`.
     * @param {number} start
     * @param {number} end
     * @param {number} t
     * @returns {boolean}
     */
    function isIntervalActive(start, end, t) {
        const s = Number(start) || 0;
        const e = Math.max(s, Number(end) || 0);
        if (e === s) return Math.abs(t - s) <= 1e-9;
        return t >= s - 1e-9 && t < e - 1e-9;
    }

    /**
     * The state of one instant, filled in while the recording is walked.
     * @param {number} t
     * @param {number} durationMs
     * @param {number[]} timestamps
     */
    function emptyPlayback(t, durationMs, timestamps) {
        return {
            elapsedMs: t,
            durationMs: durationMs,
            /** @type {any[]} */ activeSpans: [],
            /** @type {any[]} */ activeMappedSpans: [],
            /** @type {any[]} */ activeWaitingSpans: [],
            /** @type {any[]} */ activeUnmappedSpans: [],
            /** @type {any[]} */ activeGaps: [],
            /** @type {any[]} */ activePulses: [],
            /** @type {any[]} */ messageEvents: [],
            /** @type {any[]} */ connectedMessagePairs: [],
            /** @type {any[]} */ errorMarkers: [],
            /** @type {Record<string, any>} */ targetHighlights: {},
            eventTimestamps: timestamps
        };
    }

    /** Lookups over a recording's spans. */
    function indexSpans(spans) {
        const index = {
            /** @type {Map<string, any>} */ spanByKey: new Map(),
            /** @type {Map<string, any>} */ spanByTraceAndId: new Map(),
            /** @type {Map<string, any>} */ targetBySpanKey: new Map()
        };
        spans.forEach(function (span) {
            index.spanByKey.set(span.spanKey, span);
            if (span.traceId && span.spanId) {
                index.spanByTraceAndId.set(span.traceId + ':' + span.spanId, span);
            }
            index.targetBySpanKey.set(span.spanKey, spanTargetInfo(span));
        });
        return index;
    }

    /**
     * Ensure a highlight bucket exists for a mapped target ID.
     * @param {Record<string, any>} targetHighlights
     * @param {any} target
     */
    function ensureHighlight(targetHighlights, target) {
        const id = target.targetId;
        let bucket = targetHighlights[id];
        if (!bucket) {
            bucket = {
                targetId: id,
                moduleId: target.moduleId,
                fileId: target.fileId,
                functionId: target.functionId,
                precision: target.precision,
                activeCount: 0,
                waitCount: 0,
                retryCount: 0,
                hasError: false,
                excite: 0,
                wait: 0,
                spanKeys: []
            };
            targetHighlights[id] = bucket;
        }
        return bucket;
    }

    /** Separate message send & receive events preserved from OTLP profile (REQ-005). */
    function recordMessageEvent(state, span, target, event) {
        const ev = event.ev;
        if (ev.kind !== 'messageSend' && ev.kind !== 'messageReceive') return;
        const t = state.elapsedMs;
        const offset = Number(ev.offsetMs) || 0;
        const eventActive = offset <= t && t <= Math.max(offset + 45, span.endOffsetMs || offset);
        state.messageEvents.push({
            id: ev.occurrenceId || span.spanKey + ':event:' + event.index,
            spanKey: span.spanKey,
            kind: ev.kind,
            name: ev.name || ev.kind,
            offsetMs: offset,
            messageId: ev.messageId || null,
            destination: ev.destination || null,
            target: target,
            occurred: offset <= t,
            active: eventActive
        });
    }

    /** Recorded errors leave persistent inspectable markers after playback (REQ-005). */
    function recordErrorMarker(state, span, target) {
        if (span.statusCode !== 'error' || !((Number(span.startOffsetMs) || 0) <= state.elapsedMs + 0.0001)) return;
        state.errorMarkers.push({
            id: 'err:' + span.spanKey,
            spanKey: span.spanKey,
            name: span.name,
            serviceName: span.serviceName,
            statusMessage: span.statusMessage || 'Recorded error',
            startOffsetMs: span.startOffsetMs,
            endOffsetMs: span.endOffsetMs,
            stepKey: span.stepKey || null,
            attemptNumber: span.attemptNumber || 1,
            target: target,
            mapped: target.mapped,
            resolution: span.resolution || null
        });
        if (target.mapped && target.targetId) {
            ensureHighlight(state.targetHighlights, target).hasError = true;
        }
    }

    function highlightActiveSpan(state, entry) {
        const span = entry.span;
        const bucket = ensureHighlight(state.targetHighlights, entry.target);
        if (entry.isWaitingInterval) {
            state.activeWaitingSpans.push(entry);
            bucket.waitCount += 1;
            bucket.wait = Math.min(1, bucket.wait + 0.85);
            bucket.spanKeys.push(span.spanKey);
        } else {
            state.activeMappedSpans.push(entry);
            bucket.activeCount += 1;
            bucket.excite = Math.min(1, bucket.excite + 0.9);
            bucket.spanKeys.push(span.spanKey);
            if (entry.isRetryAttempt) bucket.retryCount += 1;
        }
    }

    function pulseKind(entry) {
        if (entry.isRetryAttempt) return 'retry';
        return entry.isWaitingInterval ? 'wait' : 'call';
    }

    /** The parent span and its target, when both exist and the target is mapped. */
    function mappedParent(index, span) {
        if (!span.parentSpanId || !span.traceId) return null;
        const parentSpan = index.spanByTraceAndId.get(span.traceId + ':' + span.parentSpanId);
        const parentTarget = parentSpan ? index.targetBySpanKey.get(parentSpan.spanKey) : null;
        if (!parentSpan || !parentTarget || !parentTarget.mapped) return null;
        return { span: parentSpan, target: parentTarget };
    }

    /** Parent -> child causal pulse between mapped cells/organs (REQ-005). */
    function addCallPulse(state, index, entry) {
        const span = entry.span;
        const parent = mappedParent(index, span);
        if (!parent) return;
        const pulseDur = Math.max(1, Math.min(280, Math.max(40, (span.durationMs || 80) * 0.65)));
        const elapsedInSpan = Math.max(0, state.elapsedMs - span.startOffsetMs);
        const progress = Math.max(0, Math.min(1, elapsedInSpan / pulseDur));
        state.activePulses.push({
            id: 'call:' + parent.span.spanKey + '->' + span.spanKey,
            kind: pulseKind(entry),
            spanKey: span.spanKey,
            sourceSpanKey: parent.span.spanKey,
            sourceTarget: parent.target,
            target: entry.target,
            progress: progress,
            isRetry: entry.isRetryAttempt,
            attemptNumber: span.attemptNumber || 1,
            retryOfSpanKey: span.retryOfSpanKey || null,
            stepKey: span.stepKey || null
        });
    }

    /** The target of the attempt a retry repeats, or the retry's own when that one is unmapped. */
    function retrySourceTarget(index, entry) {
        const retryOfKey = entry.span.retryOfSpanKey;
        const retryOf = retryOfKey ? index.spanByKey.get(retryOfKey) : null;
        const source = retryOf ? index.targetBySpanKey.get(retryOf.spanKey) : null;
        return source && source.mapped ? source : entry.target;
    }

    /** Explicitly linked retry attempts repeat a pulse at the target cell even without a different parent (REQ-005, REQ-006). */
    function addRetryPulse(state, index, entry) {
        const span = entry.span;
        const sourceTarget = retrySourceTarget(index, entry);
        const alreadyAdded = state.activePulses.some(function (p) { return p.spanKey === span.spanKey && p.isRetry; });
        if (alreadyAdded) return;
        state.activePulses.push({
            id: 'retry:' + span.spanKey,
            kind: 'retry',
            spanKey: span.spanKey,
            sourceSpanKey: span.retryOfSpanKey || span.spanKey,
            sourceTarget: sourceTarget,
            target: entry.target,
            progress: entry.progress,
            isRetry: true,
            attemptNumber: span.attemptNumber || 2,
            retryOfSpanKey: span.retryOfSpanKey || null,
            stepKey: span.stepKey || null
        });
    }

    function playSpan(state, index, span) {
        const t = state.elapsedMs;
        const target = index.targetBySpanKey.get(span.spanKey);
        const active = isIntervalActive(span.startOffsetMs, span.endOffsetMs, t);

        (span.events || []).forEach(function (ev, evIdx) {
            recordMessageEvent(state, span, target, { ev: ev, index: evIdx });
        });
        recordErrorMarker(state, span, target);

        if (!active) return;

        const entry = {
            span: span,
            spanKey: span.spanKey,
            target: target,
            isWaitingInterval: Boolean(span.isWaitingInterval),
            isRetryAttempt: Boolean(span.isRetryAttempt),
            progress: span.durationMs > 0 ? Math.max(0, Math.min(1, (t - span.startOffsetMs) / span.durationMs)) : 1
        };
        state.activeSpans.push(entry);

        if (!target.mapped) {
            // Spans without a unique target remain visible on the timeline without highlighting the organism (REQ-005).
            state.activeUnmappedSpans.push(entry);
            return;
        }

        highlightActiveSpan(state, entry);
        addCallPulse(state, index, entry);
        if (entry.isRetryAttempt) addRetryPulse(state, index, entry);
    }

    /** The mapped-or-not target of the span `key`, or null when the recording has no such span. */
    function linkedTarget(index, key) {
        const span = index.spanByKey.get(key);
        return span ? index.targetBySpanKey.get(span.spanKey) : null;
    }

    function messageTiming(link, t) {
        const sendT = Number(link.sendOffsetMs) || 0;
        const recvT = Math.max(sendT, Number(link.receiveOffsetMs) || sendT);
        const active = recvT > sendT
            ? (t >= sendT && t < recvT)
            : (Math.abs(t - sendT) <= 1e-9);
        const progress = recvT > sendT ? Math.max(0, Math.min(1, (t - sendT) / (recvT - sendT))) : 1;
        return { sendT: sendT, recvT: recvT, active: active, progress: progress };
    }

    function messagePair(index, link, t) {
        const timing = messageTiming(link, t);
        return {
            id: link.id || ('msg:' + link.sendSpanKey + '->' + link.receiveSpanKey),
            sendSpanKey: link.sendSpanKey,
            receiveSpanKey: link.receiveSpanKey,
            sendOffsetMs: timing.sendT,
            receiveOffsetMs: timing.recvT,
            causalKind: link.causalKind || 'spanLink',
            messageId: link.messageId || null,
            destination: link.destination || null,
            sendTarget: linkedTarget(index, link.sendSpanKey),
            receiveTarget: linkedTarget(index, link.receiveSpanKey),
            active: timing.active,
            occurred: timing.sendT <= t + 0.0001,
            progress: timing.progress
        };
    }

    /** Connect message send -> receive ONLY when recorded trace context or causal link supports it (REQ-005). */
    function playMessageLink(state, index, link) {
        const pair = messagePair(index, link, state.elapsedMs);
        state.connectedMessagePairs.push(pair);

        const sendTarget = pair.sendTarget;
        const recvTarget = pair.receiveTarget;
        if (!(pair.active && sendTarget && sendTarget.mapped && recvTarget && recvTarget.mapped)) return;
        state.activePulses.push({
            id: 'msgpulse:' + pair.id,
            kind: 'message',
            spanKey: link.receiveSpanKey,
            sourceSpanKey: link.sendSpanKey,
            sourceTarget: sendTarget,
            target: recvTarget,
            progress: pair.progress,
            isRetry: false,
            causalKind: pair.causalKind,
            messageId: pair.messageId,
            destination: pair.destination
        });
    }

    /**
     * Deterministically evaluate the complete playback state of a single recording
     * at instant `elapsedMs` (REQ-005).
     * Seeking to any instant produces the exact same state regardless of history.
     * @param {any} recording
     * @param {number} elapsedMs
     */
    function evaluatePlayback(recording, elapsedMs) {
        const durationMs = recording && typeof recording.durationMs === 'number' ? Math.max(0, recording.durationMs) : 0;
        const t = Math.max(0, Math.min(Number(elapsedMs) || 0, durationMs));
        const state = emptyPlayback(t, durationMs, collectEventTimestamps(recording));
        if (!recording) return state;

        const spans = recording.spans || [];
        const index = indexSpans(spans);
        spans.forEach(function (span) { playSpan(state, index, span); });
        (recording.messageLinks || []).forEach(function (link) { playMessageLink(state, index, link); });

        // Observation gaps (unobserved periods) remain distinct from unmapped spans (REQ-005).
        (recording.observationGaps || []).forEach(function (gap) {
            if (isIntervalActive(gap.startOffsetMs, gap.endOffsetMs, t)) {
                state.activeGaps.push(gap);
            }
        });

        return state;
    }

    Object.assign(O, {
        spanTargetInfo: spanTargetInfo,
        collectEventTimestamps: collectEventTimestamps,
        nextEventTime: nextEventTime,
        prevEventTime: prevEventTime,
        evaluatePlayback: evaluatePlayback,
        isIntervalActive: isIntervalActive
    });
})(window['MVOrganism']);
