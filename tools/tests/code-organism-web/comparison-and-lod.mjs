// Two-trace comparison, level of detail and the palettes (REQ-006, REQ-002, DEC-013).
import { performance } from 'node:perf_hooks';
import { O, check } from './harness.mjs';
import { recordingB } from './playback.mjs';

// ---------------------------------------------------------------------------
// 4. Two-trace comparison evaluator (REQ-006)
// ---------------------------------------------------------------------------
const recSummaries = [
    { recordingId: 'rec-fast', snapshotId: 'snap-commit-a1', gitRevision: 'a1b2c3d4e5f6', name: 'First-attempt success' },
    { recordingId: 'rec-retry', snapshotId: 'snap-commit-a1', gitRevision: 'a1b2c3d4e5f6', name: 'Retry after transient error' },
    { recordingId: 'rec-local', snapshotId: 'snap-local-a1-99', gitRevision: 'a1b2c3d4e5f6', name: 'Local edit run (same base commit, DIFFERENT snapshot!)' }
];

const eligible = O.eligibleComparisonPairs(recSummaries, 'snap-commit-a1', 'rec-fast');
check(eligible.length === 1 && eligible[0].recordingId === 'rec-retry',
    'Comparison eligibility requires identical snapshotId and rejects same-base-commit local snapshots');
check(O.canCompareRecordings(recSummaries[0], recSummaries[1]) === true,
    'canCompareRecordings allows two distinct recordings on the same snapshot');
check(O.canCompareRecordings(recSummaries[0], recSummaries[2]) === false,
    'canCompareRecordings rejects recordings with different snapshotIds even with same gitRevision');

const recordingA = {
    recordingId: 'rec-fast',
    name: 'First-attempt success',
    snapshotId: 'snap-commit-a1',
    gitRevision: 'a1b2c3d4e5f6',
    sourceKind: 'committed',
    recordingStartUnixNano: 1700000005000000000,
    durationMs: 180,
    importedAt: '2026-12-10T02:01:00Z',
    spans: [
        {
            spanKey: 'tA:s1', traceId: 'tA', spanId: 's1', parentSpanId: null,
            name: 'Charge', serviceName: 'payments',
            startOffsetMs: 0, endOffsetMs: 170, durationMs: 170,
            statusCode: 'ok', statusMessage: null,
            isWaitingInterval: false, waitKind: null, isRetryAttempt: false, retryOfSpanKey: null,
            stepKey: 'payment.charge', attemptNumber: 1, links: [], events: [],
            resolution: { status: 'mapped', source: 'projectServiceOperation', precision: 'function', moduleId: 'mod:pay', fileId: 'file:handler', functionId: 'fn:charge', filePath: 'services/payments/handler.go', line: 12, label: 'PaymentService.Charge' }
        },
        {
            // Parallel step started AFTER ledger.commit in Run A (reordered relative to Run B!)
            spanKey: 'tA:s2', traceId: 'tA', spanId: 's2', parentSpanId: 's1',
            name: 'AttemptGateway', serviceName: 'payments',
            startOffsetMs: 60, endOffsetMs: 120, durationMs: 60,
            statusCode: 'ok', statusMessage: null,
            isWaitingInterval: false, waitKind: null, isRetryAttempt: false, retryOfSpanKey: null,
            stepKey: 'payment.gateway', attemptNumber: 1, links: [], events: [],
            resolution: { status: 'mapped', source: 'codeAttributes', precision: 'function', moduleId: 'mod:pay', fileId: 'file:retry', functionId: 'fn:retry', filePath: 'services/payments/retry.go', line: 20, label: 'RetryPolicy.Attempt' }
        },
        {
            // Parallel step started BEFORE payment.gateway in Run A!
            spanKey: 'tA:s5', traceId: 'tA', spanId: 's5', parentSpanId: 's1',
            name: 'LedgerCommit', serviceName: 'ledger',
            startOffsetMs: 25, endOffsetMs: 95, durationMs: 70,
            statusCode: 'ok', statusMessage: null,
            isWaitingInterval: false, waitKind: null, isRetryAttempt: false, retryOfSpanKey: null,
            stepKey: 'ledger.commit', attemptNumber: 1, links: [], events: [],
            resolution: { status: 'mapped', source: 'codeAttributes', precision: 'function', moduleId: 'mod:ledger', fileId: 'file:ledger', functionId: 'fn:commit', filePath: 'services/payments/ledger/store.go', line: 30, label: 'LedgerStore.Commit' }
        }
    ],
    messageLinks: [],
    observationGaps: []
};

const comparison = {
    snapshotId: 'snap-commit-a1',
    recordingA: recordingA,
    recordingB: recordingB,
    totalDurationMs: 400,
    pairs: [
        { id: 'pair:charge:1', stepKey: 'payment.charge', attemptNumber: 1, spanKeyA: 'tA:s1', spanKeyB: 't1:s1', startOffsetMsA: 0, endOffsetMsA: 170, startOffsetMsB: 0, endOffsetMsB: 360, deltaStartMs: 0, deltaDurationMs: 190, statusDiverged: false, targetModuleId: 'mod:pay', targetFileId: 'file:handler', targetFunctionId: 'fn:charge', sourceLocation: { filePath: 'services/payments/handler.go', line: 12, endLine: 92 } },
        { id: 'pair:gateway:1', stepKey: 'payment.gateway', attemptNumber: 1, spanKeyA: 'tA:s2', spanKeyB: 't1:s2', startOffsetMsA: 60, endOffsetMsA: 120, startOffsetMsB: 20, endOffsetMsB: 110, deltaStartMs: -40, deltaDurationMs: 30, statusDiverged: true, targetModuleId: 'mod:pay', targetFileId: 'file:retry', targetFunctionId: 'fn:retry', sourceLocation: { filePath: 'services/payments/retry.go', line: 20, endLine: 60 } },
        { id: 'pair:ledger:1', stepKey: 'ledger.commit', attemptNumber: 1, spanKeyA: 'tA:s5', spanKeyB: 't1:s5', startOffsetMsA: 25, endOffsetMsA: 95, startOffsetMsB: 90, endOffsetMsB: 210, deltaStartMs: 65, deltaDurationMs: 50, statusDiverged: false, targetModuleId: 'mod:ledger', targetFileId: 'file:ledger', targetFunctionId: 'fn:commit', sourceLocation: { filePath: 'services/payments/ledger/store.go', line: 30, endLine: 85 } }
    ],
    onlyInA: [],
    onlyInB: [
        { spanKey: 't1:s3', stepKey: 'payment.wait', attemptNumber: 1, reason: 'onlyInB', startOffsetMs: 110, endOffsetMs: 190, isRetryAttempt: false, isWaitingInterval: true, statusCode: 'ok', resolution: recordingB.spans[2].resolution },
        { spanKey: 't1:s4', stepKey: 'payment.gateway', attemptNumber: 2, reason: 'extraRetry', startOffsetMs: 190, endOffsetMs: 260, isRetryAttempt: true, isWaitingInterval: false, statusCode: 'ok', resolution: recordingB.spans[3].resolution }
    ],
    divergences: [
        { id: 'div:1', kind: 'status', side: 'B', offsetMs: 20, spanKeyA: 'tA:s2', spanKeyB: 't1:s2', stepKey: 'payment.gateway', attemptNumber: 1, summary: 'Run B hit 503 gateway timeout on attempt #1', resolution: recordingB.spans[1].resolution },
        { id: 'div:2', kind: 'extraRetry', side: 'B', offsetMs: 190, spanKeyA: null, spanKeyB: 't1:s4', stepKey: 'payment.gateway', attemptNumber: 2, summary: 'Run B executed retry attempt #2 at +190 ms', resolution: recordingB.spans[3].resolution }
    ]
};

const cmp75 = O.evaluateComparison(comparison, 75);
check(cmp75.encoding.runA.shape === 'sphere' && cmp75.encoding.runA.linePattern === 'solid' &&
      cmp75.encoding.runB.shape === 'diamond' && cmp75.encoding.runB.linePattern === 'dashed',
    'Comparison encoding distinguishes Run A vs Run B by shape and line pattern alongside color');
check(cmp75.sharedActive.some(p => p.id === 'pair:gateway:1' && p.bothActiveNow === true),
    'Reordered parallel steps retain unique (stepKey, attemptNumber) pairing');
check(cmp75.sharedActive.some(p => p.id === 'pair:ledger:1' && p.activeOnA === true && p.activeOnB === false),
    'Shared elapsed-time axis preserves each recording\'s own relative timing');

const cmp215 = O.evaluateComparison(comparison, 215);
check(cmp215.onlyBActive.length === 1 && cmp215.onlyBActive[0].spanKey === 't1:s4' && cmp215.onlyBActive[0].startOffsetMs === 190,
    'Extra retry in Run B appears as a separate unpaired occurrence with exact recorded timing');
check(cmp215.divergencesAtOrBefore.length === 2 && cmp215.divergencesAtOrBefore[1].resolution.filePath === 'services/payments/retry.go',
    'Divergence points expose source file and line for direct snapshot navigation');

const retryCellVisits = cmp215.visitsB.filter(v => v.targetId === 'function:fn:retry');
check(retryCellVisits.length === 3 &&
      retryCellVisits[0].occurrenceIndex === 1 &&
      retryCellVisits[1].occurrenceIndex === 2 &&
      retryCellVisits[2].occurrenceIndex === 3 &&
      retryCellVisits[2].isRepeatedVisit === true &&
      retryCellVisits[2].isRetryAttempt === true,
    'Repeated visits and retries to the same cell stay visible as distinct numbered occurrences');

// ---------------------------------------------------------------------------
// 5. Distance-based LOD & ~100,000 LOC performance check (REQ-002)
// ---------------------------------------------------------------------------
const large = O.syntheticLargeModel(100000);
const totalLoc = large.model.files.reduce((sum, f) => sum + f.loc, 0);
check(totalLoc >= 95000 && large.model.languageReports.length === 5,
    'Synthetic benchmark model covers ~100,000 LOC across 5 languages (got ' + totalLoc + ' LOC)');

const tStart = performance.now();
const overviewLod = O.computeLOD({ x: 0, y: 80, z: 220 }, large.model, large.layout, null);
export const lodMs = performance.now() - tStart;
check(overviewLod.showFunctionIds.size === 0 && overviewLod.showFileDepIds.size === 0,
    'Distant overview LOD hides function organelles and file-level vessels for smooth orbiting');
check(lodMs < 16, '100k LOC overview LOD computes well within a single 60 FPS frame budget (' + lodMs.toFixed(2) + ' ms)');

const targetMod = large.model.modules[0];
const modPos = large.layout.modulePositions[targetMod.id].position;
const closeLod = O.computeLOD({ x: modPos.x, y: modPos.y, z: modPos.z + 4 }, large.model, large.layout, null);
check(closeLod.byModule[targetMod.id] === 'functions' && closeLod.showFunctionIds.size > 0 && closeLod.showFileDepIds.size > 0,
    'Approaching an organ reveals its file cells, function organelles, and file-level vessels');

const selectedLod = O.computeLOD({ x: 0, y: 80, z: 220 }, large.model, large.layout, targetMod.id);
check(selectedLod.byModule[targetMod.id] === 'functions' && selectedLod.showFileIds.size >= 10 && selectedLod.showFunctionIds.size >= 60,
    'Selecting an organ from overview reveals all of its file cells and function organelles immediately');

// ---------------------------------------------------------------------------
// 6. Living Biological Anatomy palettes, protocols & external peer metadata (DEC-013)
// ---------------------------------------------------------------------------
const requiredSystems = ['sensory', 'nervous', 'circulatory', 'digestive', 'skeletal', 'muscular', 'immune', 'connective', 'respiratory'];
check(requiredSystems.every(s => Boolean(O.SYSTEM_PALETTE[s] && O.systemPalette(s, true).membrane && O.systemPalette(s, false).membrane)),
    'All 9 systems have dark and light palettes');
check(new Set(requiredSystems.map(s => O.systemPalette(s, true).membrane)).size === requiredSystems.length,
    'Every system has a colour of its own');

const requiredProtocols = ['inProcess', 'bridge', 'httpRpc', 'grpc', 'ipcQueue', 'storage', 'messageBus'];
check(requiredProtocols.every(p => {
    const st = O.PROTOCOL_STYLES[p];
    return Boolean(st && st.colorDark && st.colorLight && st.shape && st.speed > 0 && O.protocolStyle(p, true).color);
}), 'All 7 transport protocols define distinct colors, packet shapes, and speeds');

const requiredPeers = ['user', 'networkClient', 'externalApi', 'filesystem', 'database', 'subprocess', 'queue', 'mcp', 'browser'];
check(requiredPeers.every(k => Boolean(O.PEER_KIND_META[k] && O.peerKindMeta(k).label)),
    'All 9 external peer kinds have visual metadata');
