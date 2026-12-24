// Code Organism view: the playback and comparison timeline.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.syncTimelineStructure = syncTimelineStructure;
    V.applyTimelineInstant = applyTimelineInstant;
    V.seekTo = seekTo;
    V.seekRecording = seekRecording;
    V.startPlayback = startPlayback;
    V.pausePlayback = pausePlayback;

    // ------------------------------------------------------------------ Playback & Comparison Timeline

    function syncTimelineStructure() {
        const st = V.currentState();
        const cmp = st && st.comparison;
        const rec = st && st.activeRecording;

        if (!cmp && !rec) {
            clearTimeline();
            return;
        }

        V.timelineWrap.hidden = false;
        const nextDur = timelineDuration(cmp, rec);
        const tlKey = (st.model?.boundaries?.token || '') + timelineIdentity(cmp, rec, nextDur);

        if (tlKey !== V.renderedTimelineKey) {
            pausePlayback();
            V.renderedTimelineKey = tlKey;
            V.playbackDurationMs = Math.max(1, nextDur);
            V.playbackMs = 0;
            V.scrubber.min = '0';
            V.scrubber.max = String(Math.ceil(V.playbackDurationMs));
            buildTimelineLanes(rec, cmp, V.playbackDurationMs);
        }
        applyTimelineInstant(V.playbackMs);
    }

    function clearTimeline() {
        pausePlayback();
        V.timelineWrap.hidden = true;
        V.tlTracks.replaceChildren();
        V.tlSummaryBadges.replaceChildren();
        V.evaluatedPlayback = null;
        V.evaluatedComparison = null;
        V.renderedTimelineKey = '';
        if (V.sceneApi) V.sceneApi.setPlaybackState(null, null);
    }

    function timelineDuration(cmp, rec) {
        return cmp
            ? Math.max(Number(cmp.totalDurationMs) || 0, Number(cmp.recordingA && cmp.recordingA.durationMs) || 0, Number(cmp.recordingB && cmp.recordingB.durationMs) || 0)
            : Math.max(0, Number(rec.durationMs) || 0);
    }

    function timelineIdentity(cmp, rec, durationMs) {
        return cmp
            ? ('cmp|' + (cmp.snapshotId || '') + '|' + cmp.recordingA.recordingId + '|' + cmp.recordingB.recordingId + '|' + durationMs)
            : ('rec|' + rec.recordingId + '|' + rec.importedAt + '|' + durationMs);
    }

    /**
     * Build the interactive timeline lanes for single recording or aligned two-trace comparison.
     * @param {any} rec
     * @param {any} cmp
     * @param {number} totalMs
     */
    function buildTimelineLanes(rec, cmp, totalMs) {
        V.tlTracks.textContent = '';
        V.tlSummaryBadges.textContent = '';
        const spanDenom = Math.max(1, totalMs);
        if (cmp) buildComparisonLanes(cmp, spanDenom);
        else if (rec) buildRecordingLanes(rec, spanDenom);
    }

    /**
     * @param {string} labelText
     * @param {string=} extraClass
     */
    function createLane(labelText, extraClass) {
        const row = V.mkEl('div', 'organism-lane' + (extraClass ? ' ' + extraClass : ''));
        const lbl = V.mkEl('div', 'organism-lane-label', labelText);
        const track = V.mkEl('div', 'organism-lane-track');
        row.append(lbl, track);
        V.tlTracks.append(row);
        return track;
    }

    /**
     * @param {HTMLElement} bar
     * @param {number} startMs
     * @param {number} endMs
     * @param {number} spanDenom
     */
    function placeBar(bar, startMs, endMs, spanDenom) {
        const leftPct = Math.max(0, Math.min(99.5, (startMs / spanDenom) * 100));
        const widthPct = Math.max(0.8, Math.min(100 - leftPct, ((Math.max(endMs, startMs) - startMs) / spanDenom) * 100));
        bar.style.left = leftPct + '%';
        bar.style.width = widthPct + '%';
    }

    /**
     * One run drawn on the shared time scale.
     * @typedef {{ recording: any, side: 'single'|'A'|'B', spanDenom: number, unpairedKeys?: Set<string> }} TimelineRun
     */

    /**
     * @param {HTMLElement} track
     * @param {TimelineRun} run
     * @param {boolean} mappedOnly
     */
    function populateSpanTrack(track, run, mappedOnly) {
        const { recording } = run;
        const spans = (recording && recording.spans) || [];
        const boundaries = M.recordedBoundaries(V.stateForSide(run.side).model, recording);
        spans.forEach(function (span) {
            const target = M.spanTargetInfo(span);
            if (Boolean(target.mapped) !== mappedOnly) return;
            track.append(spanBar(run, span, target, boundaries.get(span.spanKey) || ''));
            appendMessageTicks(track, run, span);
        });
        if (mappedOnly) appendMessageLinks(track, run);
    }

    /** @param {TimelineRun} run */
    function spanBar(run, span, target, boundary) {
        const bar = /** @type {HTMLButtonElement} */ (document.createElement('button'));
        bar.type = 'button';
        bar.className = spanBarClasses(run, span, target);
        bar.dataset.spanKey = span.spanKey;
        bar.dataset.recordingSide = run.side;
        bar.dataset.startMs = String(span.startOffsetMs || 0);
        bar.dataset.endMs = String(span.endOffsetMs || 0);
        placeBar(bar, span.startOffsetMs || 0, span.endOffsetMs || 0, run.spanDenom);
        bar.dataset.boundaryLabel = boundary;
        if (span.parentSpanId) bar.dataset.parentSpan = span.parentSpanId;
        bar.textContent = spanBarPrefix(span) + (span.name || span.spanKey) + ' · ' + boundary;
        bar.title = spanTimingTitle(span) + spanStateNotes(span) +
            (!target.mapped ? ' — Observed (unmapped)' : '') + ' · ' + boundary;
        bar.setAttribute('aria-label', bar.title);
        bar.addEventListener('click', () => V.chooseRecordedOccurrence(span.spanKey, run.side));
        return bar;
    }

    /** @param {TimelineRun} run */
    function spanBarClasses(run, span, target) {
        const classes = ['organism-span-bar', 'lane-' + run.side];
        if (!target.mapped) classes.push('is-unmapped');
        if (span.isWaitingInterval) classes.push('is-wait');
        if (span.isRetryAttempt) classes.push('is-retry');
        if (span.statusCode === 'error') classes.push('is-error');
        if (run.unpairedKeys && run.unpairedKeys.has(span.spanKey)) classes.push('is-unpaired');
        return classes.join(' ');
    }

    function spanBarPrefix(span) {
        if (span.isWaitingInterval) return '⏳ ';
        return span.isRetryAttempt ? '↻#' + (span.attemptNumber || 2) + ' ' : '';
    }

    function spanTimingTitle(span) {
        return (span.serviceName ? span.serviceName + ' · ' : '') + (span.name || '') +
            ' [' + M.formatMs(span.startOffsetMs) + ' → ' + M.formatMs(span.endOffsetMs) + ', ' + M.formatMs(span.durationMs) + ']';
    }

    function spanStateNotes(span) {
        return (span.isWaitingInterval ? ' (wait: ' + (span.waitKind || 'recorded') + ')' : '') +
            (span.isRetryAttempt ? ' (retry attempt #' + (span.attemptNumber || 2) + ')' : '') +
            (span.statusCode === 'error' ? ' — ERROR: ' + (span.statusMessage || '') : '');
    }

    /**
     * @param {HTMLElement} track
     * @param {TimelineRun} run
     */
    function appendMessageTicks(track, run, span) {
        (span.events || []).forEach(function (ev, i) {
            if (ev.kind !== 'messageSend' && ev.kind !== 'messageReceive') return;
            track.append(messageTick(run, ev, ev.occurrenceId || span.spanKey + ':event:' + i));
        });
    }

    /** @param {TimelineRun} run */
    function messageTick(run, ev, id) {
        const sends = ev.kind === 'messageSend';
        const tick = V.mkButton(sends ? '↗' : '↘', () => V.chooseRecordedOccurrence(id, run.side),
            'organism-msg-tick ' + (sends ? 'is-send' : 'is-recv'));
        tick.dataset.messageEvent = id;
        tick.style.left = Math.max(0, Math.min(99.5, ((ev.offsetMs || 0) / run.spanDenom) * 100)) + '%';
        tick.title = (sends ? 'Message Send' : 'Message Receive') +
            (ev.destination ? ' (' + ev.destination + ')' : '') + ' @ ' + M.formatMs(ev.offsetMs);
        tick.setAttribute('aria-label', tick.title);
        return tick;
    }

    /**
     * @param {HTMLElement} track
     * @param {TimelineRun} run
     */
    function appendMessageLinks(track, run) {
        ((run.recording && run.recording.messageLinks) || []).forEach(function (link) {
            const conn = V.mkEl('div', 'organism-msg-link');
            placeBar(conn, link.sendOffsetMs || 0, link.receiveOffsetMs || link.sendOffsetMs || 0, run.spanDenom);
            conn.title = 'Causal message link (' + (link.causalKind || 'recorded') + '): ' +
                M.formatMs(link.sendOffsetMs) + ' → ' + M.formatMs(link.receiveOffsetMs);
            track.append(conn);
        });
    }

    /**
     * @param {any} cmp
     * @param {number} spanDenom
     */
    function buildComparisonLanes(cmp, spanDenom) {
        const onlyAKeys = new Set((cmp.onlyInA || []).map(function (x) { return x.spanKey; }));
        const onlyBKeys = new Set((cmp.onlyInB || []).map(function (x) { return x.spanKey; }));
        /** @type {TimelineRun} */
        const runA = { recording: cmp.recordingA, side: 'A', spanDenom: spanDenom, unpairedKeys: onlyAKeys };
        /** @type {TimelineRun} */
        const runB = { recording: cmp.recordingB, side: 'B', spanDenom: spanDenom, unpairedKeys: onlyBKeys };

        populateSpanTrack(createLane('● Run A: ' + (cmp.recordingA.name || 'A'), 'is-run-a'), runA, true);
        populateSpanTrack(createLane('◆ Run B: ' + (cmp.recordingB.name || 'B'), 'is-run-b'), runB, true);

        const divergences = cmp.divergences || [];
        buildDivergenceLane(divergences, spanDenom);
        const unmappedA = hasUnmappedSpans(cmp.recordingA), unmappedB = hasUnmappedSpans(cmp.recordingB);
        if (unmappedA) populateSpanTrack(createLane('● Run A · unmapped', 'is-run-a'), runA, false);
        if (unmappedB) populateSpanTrack(createLane('◆ Run B · unmapped', 'is-run-b'), runB, false);

        appendPairingBadges(cmp);
        appendUnpairedButton(cmp, onlyAKeys.size + onlyBKeys.size);
        if (divergences.length) appendFirstDivergenceButton(divergences);
    }

    function hasUnmappedSpans(recording) {
        return (recording.spans || []).some(function (s) { return !M.spanTargetInfo(s).mapped; });
    }

    function buildDivergenceLane(divergences, spanDenom) {
        const divTrack = createLane('✦ Divergences (' + divergences.length + ')', 'is-divergence-lane');
        divergences.forEach(function (div) {
            const pin = /** @type {HTMLButtonElement} */ (document.createElement('button'));
            pin.type = 'button';
            pin.className = 'organism-div-pin';
            pin.style.left = Math.max(0, Math.min(98.5, ((div.offsetMs || 0) / spanDenom) * 100)) + '%';
            pin.textContent = '✦';
            pin.title = (div.summary || div.kind) + ' @ ' + M.formatMs(div.offsetMs);
            pin.addEventListener('click', function () {
                openDivergence(div);
            });
            divTrack.append(pin);
        });
    }

    function openDivergence(div) {
        pausePlayback();
        seekTo(div.offsetMs || 0);
        V.selection = { kind: 'divergence', id: div.id, item: div };
        revealSelection();
    }

    function openRecordedError(span) {
        pausePlayback();
        seekTo(span.startOffsetMs || 0);
        V.selection = { kind: 'span', id: span.spanKey, side: 'single', item: span };
        V.syncScenarioFromMap(V.selection);
        revealSelection();
    }

    function revealSelection() {
        if (V.sceneApi) V.sceneApi.setSelection(V.selection);
        if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
        V.inspectorMode = 'inspect';
        V.syncInspectorHeader();
        V.renderInspector();
    }

    function appendPairingBadges(cmp) {
        V.tlSummaryBadges.append(V.mkEl('span', 'organism-tl-pill is-shared', (cmp.pairs || []).length + ' paired'));
        if ((cmp.onlyInA || []).length) {
            V.tlSummaryBadges.append(V.mkEl('span', 'organism-tl-pill is-run-a', cmp.onlyInA.length + ' unpaired A'));
        }
        if ((cmp.onlyInB || []).length) {
            V.tlSummaryBadges.append(V.mkEl('span', 'organism-tl-pill is-run-b', cmp.onlyInB.length + ' unpaired B'));
        }
    }

    function appendUnpairedButton(cmp, unpairedSpans) {
        const unpairedCount = unpairedSpans +
            M.unpairedMessageEvents(cmp, 'A').length + M.unpairedMessageEvents(cmp, 'B').length;
        if (!unpairedCount) return;
        const button = V.mkButton(unpairedCount + ' unpaired', () => {
            pausePlayback();
            V.selectAndInspect({ kind: 'unpaired', id: 'unpaired', item: cmp }, { focusCamera: false });
        }, 'organism-tl-pill', 'Inspect unpaired occurrences and their recorded outcomes');
        button.dataset.unpairedOccurrences = '';
        V.tlSummaryBadges.append(button);
    }

    function appendFirstDivergenceButton(divergences) {
        const jumpDivBtn = V.mkButton('✦ First divergence', function () {
            const first = divergences[0];
            if (!first) return;
            openDivergence(first);
        }, 'organism-tl-pill is-divergence', 'Jump to first supported divergence');
        V.tlSummaryBadges.append(jumpDivBtn);
    }

    /**
     * @param {any} rec
     * @param {number} spanDenom
     */
    function buildRecordingLanes(rec, spanDenom) {
        /** @type {TimelineRun} */
        const run = { recording: rec, side: 'single', spanDenom: spanDenom };
        populateSpanTrack(createLane('Mapped Execution', 'is-mapped-lane'), run, true);
        if (hasUnmappedSpans(rec)) populateSpanTrack(createLane('Observed (unmapped)', 'is-unmapped-lane'), run, false);

        const gaps = rec.observationGaps || [];
        if (gaps.length) buildGapLane(gaps, spanDenom);

        const errors = (rec.spans || []).filter(function (s) { return s.statusCode === 'error'; });
        if (errors.length) appendErrorJumpButton(errors);
    }

    function buildGapLane(gaps, spanDenom) {
        const gapTrack = createLane('Unobserved Gaps', 'is-gap-lane');
        gaps.forEach(function (gap, i) {
            const gEl = V.mkButton('Observation gap', () => V.chooseScenarioRow(gap.id || 'gap-' + i), 'organism-gap-bar');
            placeBar(gEl, gap.startOffsetMs || 0, gap.endOffsetMs || 0, spanDenom);
            gEl.title = 'Unobserved gap: ' + M.formatMs(gap.startOffsetMs) + ' → ' + M.formatMs(gap.endOffsetMs) +
                (gap.reason ? ' (' + gap.reason + ')' : '');
            gapTrack.append(gEl);
        });
    }

    function appendErrorJumpButton(errors) {
        const errJump = V.mkButton('✸ ' + errors.length + (errors.length === 1 ? ' error' : ' errors'), function () {
            openRecordedError(errors[0]);
        }, 'organism-tl-pill is-error', 'Jump to recorded error');
        V.tlSummaryBadges.append(errJump);
    }

    /** @param {number} targetMs */
    function applyTimelineInstant(targetMs) {
        const st = V.currentState();
        const cmp = st && st.comparison;
        const rec = st && st.activeRecording;
        V.playbackMs = Math.max(0, Math.min(Number(targetMs) || 0, V.playbackDurationMs));

        evaluateInstant(cmp, rec);
        syncPlaybackControls();
        const activeBoundaries = markActiveBars(activeSpanKeys());
        showActiveCalls(activeBoundaries, cmp);
        if (V.sceneApi) {
            V.sceneApi.setPlaybackState(V.evaluatedPlayback, V.evaluatedComparison);
        }
    }

    function evaluateInstant(cmp, rec) {
        if (cmp) {
            V.evaluatedComparison = M.evaluateComparison(cmp, V.playbackMs);
            V.evaluatedPlayback = null;
        } else if (rec) {
            V.evaluatedPlayback = M.evaluatePlayback(rec, V.playbackMs);
            V.evaluatedComparison = null;
        } else {
            V.evaluatedPlayback = null;
            V.evaluatedComparison = null;
        }
    }

    function syncPlaybackControls() {
        const ratio = V.playbackDurationMs > 0 ? Math.max(0, Math.min(1, V.playbackMs / V.playbackDurationMs)) : 0;
        const pct = ratio * 100;
        V.scrubber.value = String(Math.round(V.playbackMs));
        V.scrubber.style.setProperty('--attr-min', '0');
        V.scrubber.style.setProperty('--attr-max', String(Math.max(1, Math.ceil(V.playbackDurationMs))));
        V.scrubber.style.setProperty('--control-value', String(V.playbackMs));
        V.scrubber.style.setProperty('--slider-pct', pct.toFixed(2) + '%');
        V.scrubber.setAttribute('aria-valuetext', M.formatMs(V.playbackMs) + ' of ' + M.formatMs(V.playbackDurationMs));

        V.timeReadout.textContent = 't = ' + M.formatMs(V.playbackMs) + ' / ' + M.formatMs(V.playbackDurationMs);
        V.tlPlayhead.style.setProperty('--playhead-ratio', String(ratio));
    }

    function activeSpanKeys() {
        const activeKeys = new Set();
        if (V.evaluatedComparison) {
            V.evaluatedComparison.runA.activeSpans.forEach(function (s) { activeKeys.add('A:' + s.spanKey); });
            V.evaluatedComparison.runB.activeSpans.forEach(function (s) { activeKeys.add('B:' + s.spanKey); });
        } else if (V.evaluatedPlayback) {
            V.evaluatedPlayback.activeSpans.forEach(function (s) { activeKeys.add('single:' + s.spanKey); });
        }
        return activeKeys;
    }

    // Highlights the running bars and returns the boundary labels of those that have a caller.
    function markActiveBars(activeKeys) {
        const activeBoundaries = new Set();
        const bars = V.tlTracks.querySelectorAll('.organism-span-bar');
        for (let i = 0; i < bars.length; i++) {
            const bar = /** @type {HTMLElement} */ (bars[i]);
            const active = activeKeys.has(bar.dataset.recordingSide + ':' + bar.dataset.spanKey);
            bar.classList.toggle('is-active', active);
            if (active && bar.dataset.parentSpan && bar.dataset.boundaryLabel) activeBoundaries.add(bar.dataset.boundaryLabel);
        }
        return activeBoundaries;
    }

    // An inspected span keeps its own boundary text, except while a comparison is playing.
    function showActiveCalls(activeBoundaries, cmp) {
        if (['span', 'error'].includes(V.selection?.kind) && !(V.isPlaying && cmp)) return;
        const calls = Array.from(activeBoundaries);
        const title = calls.slice(0, 2).join('  /  ') + (calls.length > 2 ? ' +' + (calls.length - 2) : '');
        V.callBoundary.hidden = !title;
        if (V.callBoundary.textContent !== title) V.callBoundary.textContent = title;
    }

    /** @param {number} ms */
    function seekTo(ms) {
        applyTimelineInstant(ms);
    }

    // The elapsed controls and the occurrence sheet share the same inspector.
    // Explicit row picks can distinguish simultaneous events at identical times.
    function seekRecording(ms) {
        seekTo(ms);
        if (!V.scenarioRecord || V.currentState()?.comparison) return;
        if (!V.isPlaying) V.pauseScenario();
        const row = scenarioRowAtPlayhead();
        if (!row || row.id === V.scenarioStep && V.selection?.id === row.id) return;
        followScenarioRow(row);
    }

    function scenarioRowAtPlayhead() {
        return V.scenario.rows.findLast(r => r.offsetMs <= V.playbackMs &&
            (r.event || (r.span || r.gap).endOffsetMs >= V.playbackMs));
    }

    function followScenarioRow(row) {
        for (const group of row.groups) {
            if (V.collapsedCalls.delete(group)) V.renderScenario();
        }
        V.scenarioStep = row.id;
        V.updateScenarioControls();
        V.selectAndInspect(V.stepHit(row), { focusCamera: false, fromScenario: true });
    }

    function startPlayback() {
        if (V.isPlaying || (!V.evaluatedPlayback && !V.evaluatedComparison)) return;
        V.pauseScenario();
        if (V.playbackMs >= V.playbackDurationMs - 0.5) V.playbackMs = 0;
        V.isPlaying = true;
        V.playPauseBtn.textContent = 'Pause';
        V.playLastTickMs = performance.now();
        const step = function (now) {
            if (!V.isPlaying || !V.active) return;
            const dt = Math.min(100, Math.max(0, now - V.playLastTickMs));
            V.playLastTickMs = now;
            const next = V.playbackMs + dt * V.playbackSpeed;
            if (next >= V.playbackDurationMs) {
                seekRecording(V.playbackDurationMs);
                pausePlayback();
                return;
            }
            seekRecording(next);
            V.playRafId = requestAnimationFrame(step);
        };
        V.playRafId = requestAnimationFrame(step);
    }

    function pausePlayback() {
        V.isPlaying = false;
        V.playPauseBtn.textContent = 'Play';
        if (V.playRafId) {
            cancelAnimationFrame(V.playRafId);
            V.playRafId = 0;
        }
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
