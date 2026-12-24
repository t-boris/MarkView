// Code Organism: the comparison of two recordings of one source snapshot on a shared time axis (REQ-006).
(function (O) {
    'use strict';

    const { COMPARISON_ENCODING, spanTargetInfo, isIntervalActive, evaluatePlayback } = O;

    /**
     * Check whether two recordings are eligible for two-trace comparison (REQ-006).
     * Both MUST reference the exact same source snapshot identity.
     * @param {any} recA
     * @param {any} recB
     * @returns {boolean}
     */
    function canCompareRecordings(recA, recB) {
        if (!recA || !recB) return false;
        if (!recA.snapshotId || !recB.snapshotId) return false;
        if (recA.snapshotId !== recB.snapshotId) return false;
        if (recA.recordingId && recB.recordingId && recA.recordingId === recB.recordingId) return false;
        return true;
    }

    /**
     * Return recordings eligible to compare on `snapshotId` (REQ-006).
     * Strictly rejects recordings referencing any other snapshotId, even with the same gitRevision.
     * @param {any[]} recordings
     * @param {string|null|undefined} snapshotId
     * @param {string|null=} excludeRecordingId
     * @returns {any[]}
     */
    function eligibleComparisonPairs(recordings, snapshotId, excludeRecordingId) {
        if (!snapshotId || !Array.isArray(recordings)) return [];
        return recordings.filter(function (rec) {
            if (!rec || rec.snapshotId !== snapshotId) return false;
            if (excludeRecordingId && rec.recordingId === excludeRecordingId) return false;
            return true;
        });
    }

    /**
     * Track each visit to every mapped target cell inside one recording so a second
     * visit or retry stays visible as its own numbered occurrence (REQ-006).
     * @param {any} recording
     * @param {number} elapsedMs
     * @returns {any[]}
     */
    function computeVisitOccurrences(recording, elapsedMs) {
        if (!recording || !Array.isArray(recording.spans)) return [];
        const sorted = recording.spans.slice().sort(function (a, b) {
            return (a.startOffsetMs - b.startOffsetMs) || String(a.spanKey).localeCompare(String(b.spanKey));
        });
        /** @type {Map<string, number>} */
        const counts = new Map();
        /** @type {any[]} */
        const visits = [];
        sorted.forEach(function (span) {
            const target = spanTargetInfo(span);
            if (!target.mapped || !target.targetId) return;
            const prev = counts.get(target.targetId) || 0;
            const occurrenceIndex = prev + 1;
            counts.set(target.targetId, occurrenceIndex);
            visits.push({
                spanKey: span.spanKey,
                targetId: target.targetId,
                target: target,
                occurrenceIndex: occurrenceIndex,
                isRepeatedVisit: occurrenceIndex > 1,
                isRetryAttempt: Boolean(span.isRetryAttempt),
                isWaitingInterval: Boolean(span.isWaitingInterval),
                stepKey: span.stepKey || null,
                attemptNumber: span.attemptNumber || 1,
                startOffsetMs: span.startOffsetMs,
                endOffsetMs: span.endOffsetMs,
                active: isIntervalActive(span.startOffsetMs, span.endOffsetMs, elapsedMs),
                occurred: (Number(span.startOffsetMs) || 0) <= elapsedMs + 0.0001
            });
        });
        return visits;
    }

    function comparisonDuration(comparison) {
        return Math.max(
            Number(comparison.totalDurationMs) || 0,
            Number(comparison.recordingA.durationMs) || 0,
            Number(comparison.recordingB.durationMs) || 0
        );
    }

    function activeSharedPairs(pairs, runA, runB) {
        const activeKeysA = new Set(runA.activeSpans.map(function (s) { return s.spanKey; }));
        const activeKeysB = new Set(runB.activeSpans.map(function (s) { return s.spanKey; }));
        /** @type {any[]} */
        const sharedActive = [];
        pairs.forEach(function (pair) {
            const activeOnA = activeKeysA.has(pair.spanKeyA);
            const activeOnB = activeKeysB.has(pair.spanKeyB);
            if (activeOnA || activeOnB) {
                sharedActive.push(Object.assign({}, pair, {
                    activeOnA: activeOnA,
                    activeOnB: activeOnB,
                    bothActiveNow: activeOnA && activeOnB
                }));
            }
        });
        return sharedActive;
    }

    function activeAt(items, t) {
        return (items || []).filter(function (item) {
            return isIntervalActive(item.startOffsetMs, item.endOffsetMs, t);
        });
    }

    /** Merge sorted unique event timestamps from both runs + divergence points. */
    function comparisonTimestamps(totalDurationMs, runs, divergences) {
        /** @type {Set<number>} */
        const stampSet = new Set();
        stampSet.add(0);
        stampSet.add(Math.round(totalDurationMs * 1000) / 1000);
        runs.forEach(function (run) {
            run.eventTimestamps.forEach(function (s) { stampSet.add(s); });
        });
        divergences.forEach(function (d) {
            if (typeof d.offsetMs === 'number' && Number.isFinite(d.offsetMs)) {
                stampSet.add(Math.round(d.offsetMs * 1000) / 1000);
            }
        });
        return Array.from(stampSet).sort(function (a, b) { return a - b; });
    }

    function sortedDivergences(comparison) {
        return (comparison.divergences || []).slice().sort(function (a, b) {
            return (Number(a.offsetMs) || 0) - (Number(b.offsetMs) || 0);
        });
    }

    function comparisonSnapshotId(comparison) {
        return comparison.snapshotId || comparison.recordingA.snapshotId || null;
    }

    /**
     * Deterministically evaluate a two-trace comparison on the shared elapsed-time axis
     * (`t = 0` = start of both recordings) (REQ-006).
     * @param {any} comparison
     * @param {number} elapsedMs
     */
    function evaluateComparison(comparison, elapsedMs) {
        if (!comparison || !comparison.recordingA || !comparison.recordingB) {
            return null;
        }
        const totalDurationMs = comparisonDuration(comparison);
        const t = Math.max(0, Math.min(Number(elapsedMs) || 0, totalDurationMs));

        const runA = evaluatePlayback(comparison.recordingA, t);
        const runB = evaluatePlayback(comparison.recordingB, t);

        const pairs = comparison.pairs || [];
        const sharedActive = activeSharedPairs(pairs, runA, runB);

        const allDivergences = sortedDivergences(comparison);
        const divergencesAtOrBefore = allDivergences.filter(function (div) {
            return (Number(div.offsetMs) || 0) <= t + 0.0001;
        });
        const eventTimestamps = comparisonTimestamps(totalDurationMs, [runA, runB], allDivergences);

        return {
            snapshotId: comparisonSnapshotId(comparison),
            elapsedMs: t,
            totalDurationMs: totalDurationMs,
            encoding: COMPARISON_ENCODING,
            runA: runA,
            runB: runB,
            pairs: pairs,
            sharedActive: sharedActive,
            onlyInA: comparison.onlyInA || [],
            onlyInB: comparison.onlyInB || [],
            onlyAActive: activeAt(comparison.onlyInA, t),
            onlyBActive: activeAt(comparison.onlyInB, t),
            allDivergences: allDivergences,
            divergencesAtOrBefore: divergencesAtOrBefore,
            visitsA: computeVisitOccurrences(comparison.recordingA, t),
            visitsB: computeVisitOccurrences(comparison.recordingB, t),
            eventTimestamps: eventTimestamps
        };
    }

    Object.assign(O, {
        canCompareRecordings: canCompareRecordings,
        eligibleComparisonPairs: eligibleComparisonPairs,
        computeVisitOccurrences: computeVisitOccurrences,
        evaluateComparison: evaluateComparison
    });
})(window['MVOrganism']);
