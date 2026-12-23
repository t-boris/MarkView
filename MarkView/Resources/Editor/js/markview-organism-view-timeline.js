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
            pausePlayback();
            V.timelineWrap.hidden = true;
            V.tlTracks.replaceChildren();
            V.tlSummaryBadges.replaceChildren();
            V.evaluatedPlayback = null;
            V.evaluatedComparison = null;
            V.renderedTimelineKey = '';
            if (V.sceneApi) V.sceneApi.setPlaybackState(null, null);
            return;
        }

        V.timelineWrap.hidden = false;
        const nextDur = cmp
            ? Math.max(Number(cmp.totalDurationMs) || 0, Number(cmp.recordingA && cmp.recordingA.durationMs) || 0, Number(cmp.recordingB && cmp.recordingB.durationMs) || 0)
            : Math.max(0, Number(rec.durationMs) || 0);
        const tlKey = (st.model?.boundaries?.token || '') + (cmp
            ? ('cmp|' + (cmp.snapshotId || '') + '|' + cmp.recordingA.recordingId + '|' + cmp.recordingB.recordingId + '|' + nextDur)
            : ('rec|' + rec.recordingId + '|' + rec.importedAt + '|' + nextDur));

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
         */
        function placeBar(bar, startMs, endMs) {
            const leftPct = Math.max(0, Math.min(99.5, (startMs / spanDenom) * 100));
            const widthPct = Math.max(0.8, Math.min(100 - leftPct, ((Math.max(endMs, startMs) - startMs) / spanDenom) * 100));
            bar.style.left = leftPct + '%';
            bar.style.width = widthPct + '%';
        }

        /**
         * @param {HTMLElement} track
         * @param {any} recording
         * @param {'single'|'A'|'B'} laneKind
         * @param {boolean} mappedOnly
         * @param {Set<string>=} unpairedKeys
         */
        function populateSpanTrack(track, recording, laneKind, mappedOnly, unpairedKeys) {
            const spans = (recording && recording.spans) || [];
            const boundaries = M.recordedBoundaries(V.stateForSide(laneKind).model, recording);
            spans.forEach(function (span) {
                const target = M.spanTargetInfo(span);
                if (mappedOnly && !target.mapped) return;
                if (!mappedOnly && target.mapped) return;

                const isUnpaired = Boolean(unpairedKeys && unpairedKeys.has(span.spanKey));
                const classes = ['organism-span-bar', 'lane-' + laneKind];
                if (!target.mapped) classes.push('is-unmapped');
                if (span.isWaitingInterval) classes.push('is-wait');
                if (span.isRetryAttempt) classes.push('is-retry');
                if (span.statusCode === 'error') classes.push('is-error');
                if (isUnpaired) classes.push('is-unpaired');

                const bar = /** @type {HTMLButtonElement} */ (document.createElement('button'));
                bar.type = 'button';
                bar.className = classes.join(' ');
                bar.dataset.spanKey = span.spanKey;
                bar.dataset.recordingSide = laneKind;
                bar.dataset.startMs = String(span.startOffsetMs || 0);
                bar.dataset.endMs = String(span.endOffsetMs || 0);
                placeBar(bar, span.startOffsetMs || 0, span.endOffsetMs || 0);
                const prefix = span.isWaitingInterval ? '⏳ ' : (span.isRetryAttempt ? '↻#' + (span.attemptNumber || 2) + ' ' : '');
                const boundary = boundaries.get(span.spanKey) || '';
                bar.dataset.boundaryLabel = boundary;
                if (span.parentSpanId) bar.dataset.parentSpan = span.parentSpanId;
                bar.textContent = prefix + (span.name || span.spanKey) + ' · ' + boundary;
                bar.title = (span.serviceName ? span.serviceName + ' · ' : '') + (span.name || '') +
                    ' [' + M.formatMs(span.startOffsetMs) + ' → ' + M.formatMs(span.endOffsetMs) + ', ' + M.formatMs(span.durationMs) + ']' +
                    (span.isWaitingInterval ? ' (wait: ' + (span.waitKind || 'recorded') + ')' : '') +
                    (span.isRetryAttempt ? ' (retry attempt #' + (span.attemptNumber || 2) + ')' : '') +
                    (span.statusCode === 'error' ? ' — ERROR: ' + (span.statusMessage || '') : '') +
                    (!target.mapped ? ' — Observed (unmapped)' : '') + ' · ' + boundary;
                bar.setAttribute('aria-label', bar.title);
                bar.addEventListener('click', () => V.chooseRecordedOccurrence(span.spanKey, laneKind));
                track.append(bar);

                (span.events || []).forEach(function (ev, i) {
                    if (ev.kind !== 'messageSend' && ev.kind !== 'messageReceive') return;
                    const id = ev.occurrenceId || span.spanKey + ':event:' + i;
                    const tick = V.mkButton(ev.kind === 'messageSend' ? '↗' : '↘', () => V.chooseRecordedOccurrence(id, laneKind),
                        'organism-msg-tick ' + (ev.kind === 'messageSend' ? 'is-send' : 'is-recv'));
                    tick.dataset.messageEvent = id;
                    tick.style.left = Math.max(0, Math.min(99.5, ((ev.offsetMs || 0) / spanDenom) * 100)) + '%';
                    tick.title = (ev.kind === 'messageSend' ? 'Message Send' : 'Message Receive') +
                        (ev.destination ? ' (' + ev.destination + ')' : '') + ' @ ' + M.formatMs(ev.offsetMs);
                    tick.setAttribute('aria-label', tick.title);
                    track.append(tick);
                });
            });

            if (mappedOnly) {
                ((recording && recording.messageLinks) || []).forEach(function (link) {
                    const conn = V.mkEl('div', 'organism-msg-link');
                    placeBar(conn, link.sendOffsetMs || 0, link.receiveOffsetMs || link.sendOffsetMs || 0);
                    conn.title = 'Causal message link (' + (link.causalKind || 'recorded') + '): ' +
                        M.formatMs(link.sendOffsetMs) + ' → ' + M.formatMs(link.receiveOffsetMs);
                    track.append(conn);
                });
            }
        }

        if (cmp) {
            const onlyAKeys = new Set((cmp.onlyInA || []).map(function (x) { return x.spanKey; }));
            const onlyBKeys = new Set((cmp.onlyInB || []).map(function (x) { return x.spanKey; }));

            const trackA = createLane('● Run A: ' + (cmp.recordingA.name || 'A'), 'is-run-a');
            populateSpanTrack(trackA, cmp.recordingA, 'A', true, onlyAKeys);

            const trackB = createLane('◆ Run B: ' + (cmp.recordingB.name || 'B'), 'is-run-b');
            populateSpanTrack(trackB, cmp.recordingB, 'B', true, onlyBKeys);

            const divergences = cmp.divergences || [];
            const divTrack = createLane('✦ Divergences (' + divergences.length + ')', 'is-divergence-lane');
            divergences.forEach(function (div) {
                const pin = /** @type {HTMLButtonElement} */ (document.createElement('button'));
                pin.type = 'button';
                pin.className = 'organism-div-pin';
                pin.style.left = Math.max(0, Math.min(98.5, ((div.offsetMs || 0) / spanDenom) * 100)) + '%';
                pin.textContent = '✦';
                pin.title = (div.summary || div.kind) + ' @ ' + M.formatMs(div.offsetMs);
                pin.addEventListener('click', function () {
                    pausePlayback();
                    seekTo(div.offsetMs || 0);
                    V.selection = { kind: 'divergence', id: div.id, item: div };
                    if (V.sceneApi) V.sceneApi.setSelection(V.selection);
                    if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
                    V.inspectorMode = 'inspect';
                    V.syncInspectorHeader();
                    V.renderInspector();
                });
                divTrack.append(pin);
            });

            const unmappedA = (cmp.recordingA.spans || []).filter(function (s) { return !M.spanTargetInfo(s).mapped; });
            const unmappedB = (cmp.recordingB.spans || []).filter(function (s) { return !M.spanTargetInfo(s).mapped; });
            if (unmappedA.length) {
                populateSpanTrack(createLane('● Run A · unmapped', 'is-run-a'), cmp.recordingA, 'A', false, onlyAKeys);
            }
            if (unmappedB.length) {
                populateSpanTrack(createLane('◆ Run B · unmapped', 'is-run-b'), cmp.recordingB, 'B', false, onlyBKeys);
            }

            V.tlSummaryBadges.append(V.mkEl('span', 'organism-tl-pill is-shared', (cmp.pairs || []).length + ' paired'));
            if ((cmp.onlyInA || []).length) {
                V.tlSummaryBadges.append(V.mkEl('span', 'organism-tl-pill is-run-a', cmp.onlyInA.length + ' unpaired A'));
            }
            if ((cmp.onlyInB || []).length) {
                V.tlSummaryBadges.append(V.mkEl('span', 'organism-tl-pill is-run-b', cmp.onlyInB.length + ' unpaired B'));
            }
            const unpairedCount = onlyAKeys.size + onlyBKeys.size +
                M.unpairedMessageEvents(cmp, 'A').length + M.unpairedMessageEvents(cmp, 'B').length;
            if (unpairedCount) {
                const button = V.mkButton(unpairedCount + ' unpaired', () => {
                    pausePlayback();
                    V.selectAndInspect({ kind: 'unpaired', id: 'unpaired', item: cmp }, { focusCamera: false });
                }, 'organism-tl-pill', 'Inspect unpaired occurrences and their recorded outcomes');
                button.dataset.unpairedOccurrences = '';
                V.tlSummaryBadges.append(button);
            }
            if (divergences.length) {
                const jumpDivBtn = V.mkButton('✦ First divergence', function () {
                    const first = divergences[0];
                    if (!first) return;
                    pausePlayback();
                    seekTo(first.offsetMs || 0);
                    V.selection = { kind: 'divergence', id: first.id, item: first };
                    if (V.sceneApi) V.sceneApi.setSelection(V.selection);
                    if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
                    V.inspectorMode = 'inspect';
                    V.syncInspectorHeader();
                    V.renderInspector();
                }, 'organism-tl-pill is-divergence', 'Jump to first supported divergence');
                V.tlSummaryBadges.append(jumpDivBtn);
            }
        } else if (rec) {
            const mappedTrack = createLane('Mapped Execution', 'is-mapped-lane');
            populateSpanTrack(mappedTrack, rec, 'single', true);

            const hasUnmapped = (rec.spans || []).some(function (s) { return !M.spanTargetInfo(s).mapped; });
            if (hasUnmapped) {
                const unmappedTrack = createLane('Observed (unmapped)', 'is-unmapped-lane');
                populateSpanTrack(unmappedTrack, rec, 'single', false);
            }

            const gaps = rec.observationGaps || [];
            if (gaps.length) {
                const gapTrack = createLane('Unobserved Gaps', 'is-gap-lane');
                gaps.forEach(function (gap, i) {
                    const gEl = V.mkButton('Observation gap', () => V.chooseScenarioRow(gap.id || 'gap-' + i), 'organism-gap-bar');
                    placeBar(gEl, gap.startOffsetMs || 0, gap.endOffsetMs || 0);
                    gEl.title = 'Unobserved gap: ' + M.formatMs(gap.startOffsetMs) + ' → ' + M.formatMs(gap.endOffsetMs) +
                        (gap.reason ? ' (' + gap.reason + ')' : '');
                    gapTrack.append(gEl);
                });
            }

            const errors = (rec.spans || []).filter(function (s) { return s.statusCode === 'error'; });
            if (errors.length) {
                const errJump = V.mkButton('✸ ' + errors.length + (errors.length === 1 ? ' error' : ' errors'), function () {
                    const firstErr = errors[0];
                    pausePlayback();
                    seekTo(firstErr.startOffsetMs || 0);
                    V.selection = { kind: 'span', id: firstErr.spanKey, side: 'single', item: firstErr };
                    V.syncScenarioFromMap(V.selection);
                    if (V.sceneApi) V.sceneApi.setSelection(V.selection);
                    if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
                    V.inspectorMode = 'inspect';
                    V.syncInspectorHeader();
                    V.renderInspector();
                }, 'organism-tl-pill is-error', 'Jump to recorded error');
                V.tlSummaryBadges.append(errJump);
            }
        }
    }

    /** @param {number} targetMs */
    function applyTimelineInstant(targetMs) {
        const st = V.currentState();
        const cmp = st && st.comparison;
        const rec = st && st.activeRecording;
        V.playbackMs = Math.max(0, Math.min(Number(targetMs) || 0, V.playbackDurationMs));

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

        const activeKeys = new Set();
        if (V.evaluatedComparison) {
            V.evaluatedComparison.runA.activeSpans.forEach(function (s) { activeKeys.add('A:' + s.spanKey); });
            V.evaluatedComparison.runB.activeSpans.forEach(function (s) { activeKeys.add('B:' + s.spanKey); });
        } else if (V.evaluatedPlayback) {
            V.evaluatedPlayback.activeSpans.forEach(function (s) { activeKeys.add('single:' + s.spanKey); });
        }
        const activeBoundaries = new Set();
        const bars = V.tlTracks.querySelectorAll('.organism-span-bar');
        for (let i = 0; i < bars.length; i++) {
            const bar = /** @type {HTMLElement} */ (bars[i]);
            const active = activeKeys.has(bar.dataset.recordingSide + ':' + bar.dataset.spanKey);
            bar.classList.toggle('is-active', active);
            if (active && bar.dataset.parentSpan && bar.dataset.boundaryLabel) activeBoundaries.add(bar.dataset.boundaryLabel);
        }

        if (!['span', 'error'].includes(V.selection?.kind) || V.isPlaying && cmp) {
            const calls = Array.from(activeBoundaries);
            const title = calls.slice(0, 2).join('  /  ') + (calls.length > 2 ? ' +' + (calls.length - 2) : '');
            V.callBoundary.hidden = !title;
            if (V.callBoundary.textContent !== title) V.callBoundary.textContent = title;
        }
        if (V.sceneApi) {
            V.sceneApi.setPlaybackState(V.evaluatedPlayback, V.evaluatedComparison);
        }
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
        const row = V.scenario.rows.findLast(r => r.offsetMs <= V.playbackMs &&
            (r.event || (r.span || r.gap).endOffsetMs >= V.playbackMs));
        if (!row || row.id === V.scenarioStep && V.selection?.id === row.id) return;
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
