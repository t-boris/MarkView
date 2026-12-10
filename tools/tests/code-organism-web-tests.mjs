import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { performance } from 'node:perf_hooks';
import vm from 'node:vm';

const root = new URL('../../', import.meta.url);
const windowObj = globalThis;
globalThis.window = windowObj;

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-model.js', root), 'utf8'),
    { filename: 'markview-organism-model.js' }
);

const O = windowObj.MVOrganism;
assert.ok(O, 'window.MVOrganism must be exported');

let checks = 0;
function check(condition, message) {
    assert.ok(condition, message);
    checks += 1;
}

// ---------------------------------------------------------------------------
// 1. Biological scaling rules (REQ-002)
// ---------------------------------------------------------------------------
check(O.organRadius(100) < O.organRadius(1000) && O.organRadius(1000) < O.organRadius(25000),
    'Organ radius grows monotonically on a compressed scale with LOC');
check(O.organRadius(100000) < O.organRadius(100) * 8,
    'Organ radius scale is compressed so huge organs do not dwarf small ones');
check(O.vesselRadius(1) < O.vesselRadius(4) && O.vesselRadius(4) < O.vesselRadius(20),
    'Vessel thickness reflects distinct dependency line count');

// ---------------------------------------------------------------------------
// 2. Folder-scope filtering preserving repository coordinates (REQ-002, REQ-003, DEC-011)
// ---------------------------------------------------------------------------
const baseModel = {
    snapshotId: 'snap-commit-a1',
    sourceKind: 'committed',
    gitRevision: 'a1b2c3d4e5f6',
    analyzerVersion: '1',
    createdAt: '2026-12-10T01:00:00Z',
    modules: [
        {
            id: 'mod:pay', modulePath: 'services/payments', name: 'payments', parentId: null,
            primaryLanguage: 'go', loc: 1200, fileCount: 2,
            entryPoints: [{ id: 'ep:pay', name: 'ChargeHTTP', kind: 'main', filePath: 'services/payments/handler.go', line: 12, functionId: 'fn:charge' }]
        },
        {
            id: 'mod:ledger', modulePath: 'services/payments/ledger', name: 'ledger', parentId: 'mod:pay',
            primaryLanguage: 'go', loc: 600, fileCount: 1, entryPoints: []
        },
        {
            id: 'mod:auth', modulePath: 'services/auth', name: 'auth', parentId: null,
            primaryLanguage: 'swift', loc: 900, fileCount: 1,
            entryPoints: [{ id: 'ep:auth', name: 'main', kind: 'main', filePath: 'services/auth/main.swift', line: 1, functionId: 'fn:auth' }]
        }
    ],
    files: [
        { id: 'file:handler', moduleId: 'mod:pay', modulePath: 'services/payments', filePath: 'services/payments/handler.go', name: 'handler.go', language: 'go', precision: 'filesAndFunctions', loc: 700, isParsed: true, sourceLocation: { filePath: 'services/payments/handler.go', line: 1, endLine: 700 } },
        { id: 'file:retry', moduleId: 'mod:pay', modulePath: 'services/payments', filePath: 'services/payments/retry.go', name: 'retry.go', language: 'go', precision: 'filesAndFunctions', loc: 500, isParsed: true, sourceLocation: { filePath: 'services/payments/retry.go', line: 1, endLine: 500 } },
        { id: 'file:ledger', moduleId: 'mod:ledger', modulePath: 'services/payments/ledger', filePath: 'services/payments/ledger/store.go', name: 'store.go', language: 'go', precision: 'filesAndFunctions', loc: 600, isParsed: true, sourceLocation: { filePath: 'services/payments/ledger/store.go', line: 1, endLine: 600 } },
        { id: 'file:auth', moduleId: 'mod:auth', modulePath: 'services/auth', filePath: 'services/auth/main.swift', name: 'main.swift', language: 'swift', precision: 'filesAndFunctions', loc: 900, isParsed: true, sourceLocation: { filePath: 'services/auth/main.swift', line: 1, endLine: 900 } }
    ],
    functions: [
        { id: 'fn:charge', fileId: 'file:handler', moduleId: 'mod:pay', modulePath: 'services/payments', filePath: 'services/payments/handler.go', enclosingType: 'PaymentService', name: 'Charge', qualifiedName: 'PaymentService.Charge', language: 'go', loc: 80, sourceLocation: { filePath: 'services/payments/handler.go', line: 12, endLine: 92 }, isEntryPoint: true },
        { id: 'fn:retry', fileId: 'file:retry', moduleId: 'mod:pay', modulePath: 'services/payments', filePath: 'services/payments/retry.go', enclosingType: 'RetryPolicy', name: 'Attempt', qualifiedName: 'RetryPolicy.Attempt', language: 'go', loc: 40, sourceLocation: { filePath: 'services/payments/retry.go', line: 20, endLine: 60 }, isEntryPoint: false },
        { id: 'fn:commit', fileId: 'file:ledger', moduleId: 'mod:ledger', modulePath: 'services/payments/ledger', filePath: 'services/payments/ledger/store.go', enclosingType: 'LedgerStore', name: 'Commit', qualifiedName: 'LedgerStore.Commit', language: 'go', loc: 55, sourceLocation: { filePath: 'services/payments/ledger/store.go', line: 30, endLine: 85 }, isEntryPoint: false },
        { id: 'fn:auth', fileId: 'file:auth', moduleId: 'mod:auth', modulePath: 'services/auth', filePath: 'services/auth/main.swift', enclosingType: null, name: 'Verify', qualifiedName: 'Verify', language: 'swift', loc: 45, sourceLocation: { filePath: 'services/auth/main.swift', line: 10, endLine: 55 }, isEntryPoint: true }
    ],
    fileDependencies: [
        { id: 'fdep:1', sourceFileId: 'file:handler', targetFileId: 'file:ledger', sourceModuleId: 'mod:pay', targetModuleId: 'mod:ledger', confidence: 'confirmed', evidence: [{ sourceFilePath: 'services/payments/handler.go', targetFilePath: 'services/payments/ledger/store.go', line: 6, snippet: 'import "payments/ledger"', confidence: 'confirmed' }] },
        { id: 'fdep:2', sourceFileId: 'file:handler', targetFileId: 'file:auth', sourceModuleId: 'mod:pay', targetModuleId: 'mod:auth', confidence: 'inferred', evidence: [{ sourceFilePath: 'services/payments/handler.go', targetFilePath: 'services/auth/main.swift', line: 44, snippet: 'auth.Verify', confidence: 'inferred' }] }
    ],
    moduleVessels: [
        { id: 'v:pay-ledger', sourceModuleId: 'mod:pay', targetModuleId: 'mod:ledger', confidence: 'confirmed', distinctLineCount: 2, evidence: [{ sourceFilePath: 'services/payments/handler.go', targetFilePath: 'services/payments/ledger/store.go', line: 6, snippet: 'import "payments/ledger"', confidence: 'confirmed' }] },
        { id: 'v:pay-auth', sourceModuleId: 'mod:pay', targetModuleId: 'mod:auth', confidence: 'inferred', distinctLineCount: 1, evidence: [{ sourceFilePath: 'services/payments/handler.go', targetFilePath: 'services/auth/main.swift', line: 44, snippet: 'auth.Verify', confidence: 'inferred' }] }
    ],
    languageReports: [
        { language: 'go', precision: 'filesAndFunctions', fileCount: 3, functionCount: 3, parsedFileCount: 3 },
        { language: 'swift', precision: 'filesAndFunctions', fileCount: 1, functionCount: 1, parsedFileCount: 1 }
    ]
};

const baseLayout = {
    snapshotId: 'snap-commit-a1',
    sourceKind: 'committed',
    gitRevision: 'a1b2c3d4e5f6',
    analyzerVersion: '1',
    visualRulesVersion: '1',
    updatedAt: '2026-12-10T01:00:00Z',
    modulePositions: {
        'mod:pay': { position: { x: 10.5, y: 2.25, z: -4.75 }, radius: 4.1 },
        'mod:ledger': { position: { x: 24.0, y: -3.5, z: 6.0 }, radius: 3.3 },
        'mod:auth': { position: { x: -18.0, y: 5.0, z: 12.0 }, radius: 3.7 }
    },
    filePositions: {
        'file:handler': { position: { x: 9.8, y: 2.8, z: -4.2 }, radius: 0.7 },
        'file:retry': { position: { x: 11.4, y: 1.6, z: -5.1 }, radius: 0.6 },
        'file:ledger': { position: { x: 24.1, y: -3.4, z: 6.1 }, radius: 0.65 },
        'file:auth': { position: { x: -18.0, y: 5.1, z: 12.1 }, radius: 0.75 }
    },
    functionPositions: {
        'fn:charge': { position: { x: 9.9, y: 2.9, z: -4.1 }, radius: 0.22 },
        'fn:retry': { position: { x: 11.5, y: 1.5, z: -5.0 }, radius: 0.2 },
        'fn:commit': { position: { x: 24.2, y: -3.3, z: 6.2 }, radius: 0.21 },
        'fn:auth': { position: { x: -18.1, y: 5.2, z: 12.2 }, radius: 0.22 }
    },
    camera: { position: { x: 0, y: 18, z: 54 }, target: { x: 4, y: 1, z: 2 }, fov: 45 }
};

const scoped = O.filterModelByFolder(baseModel, baseLayout, 'services/payments');
check(scoped.filtered === true, 'Folder filter flags filtered=true');
check(scoped.model.modules.length === 2 && !scoped.model.modules.some(m => m.id === 'mod:auth'),
    'Folder scope keeps only modules inside folder and its descendants');
check(scoped.model.files.length === 3 && !scoped.model.files.some(f => f.id === 'file:auth'),
    'Folder scope keeps only files inside folder and its descendants');
check(scoped.model.functions.length === 3 && !scoped.model.functions.some(fn => fn.id === 'fn:auth'),
    'Folder scope keeps only functions inside folder and its descendants');
check(scoped.model.moduleVessels.length === 1 && scoped.model.moduleVessels[0].id === 'v:pay-ledger',
    'Folder scope hides cross-boundary module vessels where either endpoint is outside scope');
check(scoped.model.fileDependencies.length === 1 && scoped.model.fileDependencies[0].id === 'fdep:1',
    'Folder scope hides cross-boundary file dependencies');
assert.deepEqual(
    O.resolveNodeTransform(scoped.model.modules[0], 'module', scoped.model, scoped.layout).position,
    { x: 10.5, y: 2.25, z: -4.75 },
    'Visible organs retain exact saved repository map coordinates under folder filter'
);
checks += 1;

const restored = O.filterModelByFolder(baseModel, baseLayout, null);
check(restored.filtered === false && restored.model.modules.length === 3 && restored.model.moduleVessels.length === 2,
    'Clearing folder scope restores hidden elements and cross-boundary vessels');
assert.deepEqual(
    O.resolveNodeTransform(restored.model.modules[2], 'module', restored.model, restored.layout).position,
    { x: -18.0, y: 5.0, z: 12.0 },
    'Restored elements return at their exact saved repository coordinates'
);
checks += 1;

// ---------------------------------------------------------------------------
// 3. Deterministic playback evaluator (REQ-005)
// ---------------------------------------------------------------------------
const recordingB = {
    recordingId: 'rec-retry',
    name: 'Payment with transient error & retry',
    snapshotId: 'snap-commit-a1',
    gitRevision: 'a1b2c3d4e5f6',
    sourceKind: 'committed',
    recordingStartUnixNano: 1700000000000000000,
    durationMs: 400,
    importedAt: '2026-12-10T02:00:00Z',
    spans: [
        {
            spanKey: 't1:s1', traceId: 't1', spanId: 's1', parentSpanId: null,
            name: 'Charge', serviceName: 'payments',
            startOffsetMs: 0, endOffsetMs: 360, durationMs: 360,
            statusCode: 'ok', statusMessage: null,
            isWaitingInterval: false, waitKind: null, isRetryAttempt: false, retryOfSpanKey: null,
            stepKey: 'payment.charge', attemptNumber: 1, links: [],
            events: [
                { name: 'markview.message.send', kind: 'messageSend', offsetMs: 30, messageId: 'msg-1', destination: 'ledger.queue' },
                // Unlinked message send (must NOT connect to any receive without recording.messageLinks!)
                { name: 'markview.message.send', kind: 'messageSend', offsetMs: 40, messageId: 'msg-orphan', destination: 'audit.queue' }
            ],
            resolution: { status: 'mapped', source: 'projectServiceOperation', precision: 'function', moduleId: 'mod:pay', fileId: 'file:handler', functionId: 'fn:charge', filePath: 'services/payments/handler.go', line: 12, label: 'PaymentService.Charge' }
        },
        {
            // Overlapping child span: attempt 1 fails with transient error
            spanKey: 't1:s2', traceId: 't1', spanId: 's2', parentSpanId: 's1',
            name: 'AttemptGateway', serviceName: 'payments',
            startOffsetMs: 20, endOffsetMs: 110, durationMs: 90,
            statusCode: 'error', statusMessage: '503 gateway timeout',
            isWaitingInterval: false, waitKind: null, isRetryAttempt: false, retryOfSpanKey: null,
            stepKey: 'payment.gateway', attemptNumber: 1, links: [],
            events: [],
            resolution: { status: 'mapped', source: 'codeAttributes', precision: 'function', moduleId: 'mod:pay', fileId: 'file:retry', functionId: 'fn:retry', filePath: 'services/payments/retry.go', line: 20, label: 'RetryPolicy.Attempt' }
        },
        {
            // Explicitly recorded waiting interval (markview.wait)
            spanKey: 't1:s3', traceId: 't1', spanId: 's3', parentSpanId: 's1',
            name: 'BackoffWait', serviceName: 'payments',
            startOffsetMs: 110, endOffsetMs: 190, durationMs: 80,
            statusCode: 'ok', statusMessage: null,
            isWaitingInterval: true, waitKind: 'retryBackoff', isRetryAttempt: false, retryOfSpanKey: null,
            stepKey: 'payment.wait', attemptNumber: 1, links: [],
            events: [],
            resolution: { status: 'mapped', source: 'codeAttributes', precision: 'function', moduleId: 'mod:pay', fileId: 'file:retry', functionId: 'fn:retry', filePath: 'services/payments/retry.go', line: 34, label: 'RetryPolicy.Attempt' }
        },
        {
            // Explicitly linked retry attempt revisiting the SAME cell (fn:retry)!
            spanKey: 't1:s4', traceId: 't1', spanId: 's4', parentSpanId: 's1',
            name: 'AttemptGateway', serviceName: 'payments',
            startOffsetMs: 190, endOffsetMs: 260, durationMs: 70,
            statusCode: 'ok', statusMessage: null,
            isWaitingInterval: false, waitKind: null, isRetryAttempt: true, retryOfSpanKey: 't1:s2',
            stepKey: 'payment.gateway', attemptNumber: 2, links: [{ traceId: 't1', spanId: 's2', isRetry: true }],
            events: [],
            resolution: { status: 'mapped', source: 'codeAttributes', precision: 'function', moduleId: 'mod:pay', fileId: 'file:retry', functionId: 'fn:retry', filePath: 'services/payments/retry.go', line: 20, label: 'RetryPolicy.Attempt' }
        },
        {
            // Causally linked message receive in ledger organ
            spanKey: 't1:s5', traceId: 't1', spanId: 's5', parentSpanId: null,
            name: 'LedgerCommit', serviceName: 'ledger',
            startOffsetMs: 90, endOffsetMs: 210, durationMs: 120,
            statusCode: 'ok', statusMessage: null,
            isWaitingInterval: false, waitKind: null, isRetryAttempt: false, retryOfSpanKey: null,
            stepKey: 'ledger.commit', attemptNumber: 1, links: [],
            events: [
                { name: 'markview.message.receive', kind: 'messageReceive', offsetMs: 90, messageId: 'msg-1', destination: 'ledger.queue' },
                // Unlinked receive event (no causal link!)
                { name: 'markview.message.receive', kind: 'messageReceive', offsetMs: 100, messageId: 'msg-unlinked', destination: 'audit.queue' }
            ],
            resolution: { status: 'mapped', source: 'codeAttributes', precision: 'function', moduleId: 'mod:ledger', fileId: 'file:ledger', functionId: 'fn:commit', filePath: 'services/payments/ledger/store.go', line: 30, label: 'LedgerStore.Commit' }
        },
        {
            // Observed but unmapped span: visible on timeline, NEVER highlights 3D organism!
            spanKey: 't1:s6', traceId: 't1', spanId: 's6', parentSpanId: 's1',
            name: 'ExternalFraudSDK', serviceName: 'vendor-sdk',
            startOffsetMs: 50, endOffsetMs: 130, durationMs: 80,
            statusCode: 'ok', statusMessage: null,
            isWaitingInterval: false, waitKind: null, isRetryAttempt: false, retryOfSpanKey: null,
            stepKey: 'external.fraud', attemptNumber: 1, links: [],
            events: [],
            resolution: { status: 'unmapped', source: 'unmapped', precision: 'none', moduleId: null, fileId: null, functionId: null, filePath: null, line: null, label: 'ExternalFraudSDK' }
        }
    ],
    messageLinks: [
        { id: 'mlink-1', sendSpanKey: 't1:s1', sendOffsetMs: 30, receiveSpanKey: 't1:s5', receiveOffsetMs: 90, causalKind: 'spanLink', messageId: 'msg-1', destination: 'ledger.queue' }
    ],
    observationGaps: [
        { id: 'gap-1', parentSpanKey: 't1:s1', startOffsetMs: 270, endOffsetMs: 340, durationMs: 70, reason: 'Uninstrumented window' }
    ]
};

// At t = 60ms: Charge (s1), AttemptGateway#1 (s2), ExternalFraudSDK (s6 unmapped), and causal message link (30->90) are active simultaneously!
const pb60 = O.evaluatePlayback(recordingB, 60);
check(pb60.activeMappedSpans.length === 2, 'Overlapping mapped spans glow simultaneously at t=60ms');
check(pb60.activeWaitingSpans.length === 0, 'Non-waiting spans never emit waiting state');
check(pb60.activeUnmappedSpans.length === 1 && pb60.activeUnmappedSpans[0].spanKey === 't1:s6',
    'Unmapped observed span stays visible in activeUnmappedSpans');
check(!Object.values(pb60.targetHighlights).some(h => h.spanKeys.includes('t1:s6')),
    'Unmapped spans never highlight the 3D organism');
check(pb60.activeGaps.length === 0, 'Unmapped span is distinct from observation gaps');
check(pb60.messageEvents.filter(e => e.kind === 'messageSend').length === 2 &&
      pb60.messageEvents.filter(e => e.kind === 'messageReceive').length === 2,
    'Message send and receive events appear separately');
check(pb60.connectedMessagePairs.length === 1 && pb60.connectedMessagePairs[0].id === 'mlink-1',
    'Only causally linked send->receive pairs are connected; unlinked pairs are rejected');
check(pb60.activePulses.some(p => p.kind === 'message' && Math.abs(p.progress - 0.5) < 0.01),
    'Causally linked message emits traveling synaptic pulse at exact progress (0.5 at 60ms between 30ms and 90ms)');

// At t = 140ms: explicit markview.wait interval (s3) is active!
const pb140 = O.evaluatePlayback(recordingB, 140);
check(pb140.activeWaitingSpans.length === 1 && pb140.activeWaitingSpans[0].spanKey === 't1:s3',
    'Explicitly recorded waiting interval activates stasis highlight');
check(pb140.targetHighlights['function:fn:retry'] && pb140.targetHighlights['function:fn:retry'].wait > 0.5,
    'Waiting target receives calm stasis weight distinct from active execution');

// At t = 215ms: explicitly linked retry attempt (s4) produces repeated retry pulse!
const pb215 = O.evaluatePlayback(recordingB, 215);
check(pb215.activePulses.some(p => p.spanKey === 't1:s4' && p.isRetry === true && p.attemptNumber === 2),
    'Explicitly linked retry attempt emits dedicated retry pulse');

// At t = 300ms: observation gap (gap-1) is active while unmapped spans are not!
const pb300 = O.evaluatePlayback(recordingB, 300);
check(pb300.activeGaps.length === 1 && pb300.activeGaps[0].id === 'gap-1' && pb300.activeUnmappedSpans.length === 0,
    'Observation gaps are tracked separately from unmapped spans');

// At t = 400ms (after playback completes): recorded error marker persists!
const pbEnd = O.evaluatePlayback(recordingB, 400);
check(pbEnd.errorMarkers.length === 1 && pbEnd.errorMarkers[0].spanKey === 't1:s2',
    'Recorded error leaves persistent inspectable marker after playback completes');

// Seeking back to 60ms produces exact deterministic state!
const pbSeekBack = O.evaluatePlayback(recordingB, 60);
assert.deepEqual(
    { spans: pbSeekBack.activeSpans.map(s => s.spanKey), pulses: pbSeekBack.activePulses.map(p => [p.id, p.progress]), errors: pbSeekBack.errorMarkers.map(e => e.spanKey) },
    { spans: pb60.activeSpans.map(s => s.spanKey), pulses: pb60.activePulses.map(p => [p.id, p.progress]), errors: pb60.errorMarkers.map(e => e.spanKey) },
    'Seeking restores exact deterministic playback state'
);
checks += 1;

// Event stepping
const ts = pb60.eventTimestamps;
check(O.nextEventTime(ts, 0) === 20 && O.nextEventTime(ts, 20) === 30 && O.prevEventTime(ts, 30) === 20,
    'Next-event and prev-event stepping advance cleanly across exact recorded timestamps');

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
const lodMs = performance.now() - tStart;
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
const requiredSystems = ['sensory', 'nervous', 'circulatory', 'digestive', 'skeletal', 'muscular'];
check(requiredSystems.every(s => Boolean(O.SYSTEM_PALETTE[s] && O.systemPalette(s, true).membrane && O.systemPalette(s, false).membrane)),
    'All 6 physiological organ systems have dark and light palettes');

const requiredProtocols = ['inProcess', 'bridge', 'httpRpc', 'grpc', 'ipcQueue', 'storage'];
check(requiredProtocols.every(p => {
    const st = O.PROTOCOL_STYLES[p];
    return Boolean(st && st.colorDark && st.colorLight && st.shape && st.speed > 0 && O.protocolStyle(p, true).color);
}), 'All 6 transport protocols define distinct colors, packet shapes, and speeds');

const requiredPeers = ['user', 'networkClient', 'externalApi', 'filesystem', 'database', 'subprocess', 'queue', 'mcp', 'browser'];
check(requiredPeers.every(k => Boolean(O.PEER_KIND_META[k] && O.peerKindMeta(k).label)),
    'All 9 external peer kinds have visual metadata');

// ---------------------------------------------------------------------------
// 7. Anatomical Atlas Layer filtering including external exchanges (DEC-013)
// ---------------------------------------------------------------------------
const anatomyModel = {
    snapshotId: 'live:anatomy-test',
    sourceKind: 'liveWorkspace',
    modules: [
        { id: 'mod:ui', modulePath: 'app/ui', name: 'UI', primaryLanguage: 'swift', loc: 900, fileCount: 4, entryPoints: [] },
        { id: 'mod:brain', modulePath: 'app/core', name: 'Orchestrator', primaryLanguage: 'swift', loc: 1400, fileCount: 6, entryPoints: [] },
        { id: 'mod:bridge', modulePath: 'app/bridge', name: 'Bridge', primaryLanguage: 'typescript', loc: 700, fileCount: 3, entryPoints: [] },
        { id: 'mod:db', modulePath: 'app/storage', name: 'Database', primaryLanguage: 'swift', loc: 800, fileCount: 3, entryPoints: [] },
        { id: 'mod:spine', modulePath: 'app/shared', name: 'SharedCore', primaryLanguage: 'swift', loc: 600, fileCount: 2, entryPoints: [] },
        { id: 'mod:worker', modulePath: 'app/worker', name: 'Worker', primaryLanguage: 'go', loc: 750, fileCount: 3, entryPoints: [] }
    ],
    files: [],
    functions: [],
    fileDependencies: [],
    moduleVessels: [
        { id: 'v:ui-bridge', sourceModuleId: 'mod:ui', targetModuleId: 'mod:bridge', confidence: 'confirmed', distinctLineCount: 3, evidence: [{ sourceFilePath: 'app/ui/View.swift', targetFilePath: 'app/bridge/WebBridge.ts', line: 14, snippet: 'postMessage', confidence: 'confirmed' }] },
        { id: 'v:bridge-brain', sourceModuleId: 'mod:bridge', targetModuleId: 'mod:brain', confidence: 'confirmed', distinctLineCount: 4, evidence: [{ sourceFilePath: 'app/bridge/WebBridge.ts', targetFilePath: 'app/core/Store.swift', line: 28, snippet: 'dispatch', confidence: 'confirmed' }] },
        { id: 'v:brain-bridge-cycle', sourceModuleId: 'mod:brain', targetModuleId: 'mod:bridge', confidence: 'confirmed', distinctLineCount: 2, evidence: [] },
        { id: 'v:brain-db', sourceModuleId: 'mod:brain', targetModuleId: 'mod:db', confidence: 'confirmed', distinctLineCount: 5, evidence: [{ sourceFilePath: 'app/core/Store.swift', targetFilePath: 'app/storage/DB.swift', line: 88, snippet: 'db.query', confidence: 'confirmed' }] },
        { id: 'v:brain-worker', sourceModuleId: 'mod:brain', targetModuleId: 'mod:worker', confidence: 'confirmed', distinctLineCount: 2, evidence: [] },
        { id: 'v:brain-spine', sourceModuleId: 'mod:brain', targetModuleId: 'mod:spine', confidence: 'confirmed', distinctLineCount: 6, evidence: [] }
    ],
    anatomy: {
        profile: {
            archetype: 'nativeDesktop',
            archetypeLabel: 'Native Desktop Application',
            summary: 'Desktop workbench with SwiftUI/WebView bridge, SQLite persistence, and CLI subprocess workers.',
            complexityScore: 74,
            complexityBand: 'Deep Multi-System',
            systemBreakdown: [],
            protocolBreakdown: [],
            excludedFilesCount: 18,
            excludedSummary: 'Excluded 18 test & doc files'
        },
        organs: {
            'mod:ui': { moduleId: 'mod:ui', system: 'sensory', organRole: 'UI Cortex', anatomicalZone: 'cranial', dominantProtocols: ['bridge'], cellMembraneStyle: 'dermal', complexityWeight: 0.6, pulseRateHz: 0.9 },
            'mod:brain': { moduleId: 'mod:brain', system: 'nervous', organRole: 'App Orchestrator', anatomicalZone: 'cranial', dominantProtocols: ['inProcess', 'storage'], cellMembraneStyle: 'neural', complexityWeight: 0.9, pulseRateHz: 1.0 },
            'mod:bridge': { moduleId: 'mod:bridge', system: 'circulatory', organRole: 'JS-Swift Bridge', anatomicalZone: 'thoracic', dominantProtocols: ['bridge', 'httpRpc'], cellMembraneStyle: 'vascular', complexityWeight: 0.7, pulseRateHz: 1.25 },
            'mod:db': { moduleId: 'mod:db', system: 'digestive', organRole: 'SQLite Store', anatomicalZone: 'visceral', dominantProtocols: ['storage'], cellMembraneStyle: 'visceral', complexityWeight: 0.65, pulseRateHz: 0.7 },
            'mod:spine': { moduleId: 'mod:spine', system: 'skeletal', organRole: 'Shared Models', anatomicalZone: 'dorsal', dominantProtocols: ['inProcess'], cellMembraneStyle: 'cartilage', complexityWeight: 0.5, pulseRateHz: 0.5 },
            'mod:worker': { moduleId: 'mod:worker', system: 'muscular', organRole: 'CLI Runner', anatomicalZone: 'flank', dominantProtocols: ['ipcQueue'], cellMembraneStyle: 'striated', complexityWeight: 0.55, pulseRateHz: 1.1 }
        },
        channels: [
            { vesselId: 'v:ui-bridge', sourceModuleId: 'mod:ui', targetModuleId: 'mod:bridge', primaryProtocol: 'bridge', detectedProtocols: ['bridge'], physiologicalSystem: 'circulatory', payloadLabel: 'JSON bridge envelope', signalCount: 3, isBidirectional: true },
            { vesselId: 'v:bridge-brain', sourceModuleId: 'mod:bridge', targetModuleId: 'mod:brain', primaryProtocol: 'httpRpc', detectedProtocols: ['httpRpc'], physiologicalSystem: 'circulatory', payloadLabel: 'REST command', signalCount: 4, isBidirectional: false },
            { vesselId: 'v:brain-bridge-cycle', sourceModuleId: 'mod:brain', targetModuleId: 'mod:bridge', primaryProtocol: 'inProcess', detectedProtocols: ['inProcess'], physiologicalSystem: 'nervous', payloadLabel: 'State push', signalCount: 2, isBidirectional: false },
            { vesselId: 'v:brain-db', sourceModuleId: 'mod:brain', targetModuleId: 'mod:db', primaryProtocol: 'storage', detectedProtocols: ['storage'], physiologicalSystem: 'digestive', payloadLabel: 'SQLite query', signalCount: 5, isBidirectional: false },
            { vesselId: 'v:brain-worker', sourceModuleId: 'mod:brain', targetModuleId: 'mod:worker', primaryProtocol: 'ipcQueue', detectedProtocols: ['ipcQueue'], physiologicalSystem: 'muscular', payloadLabel: 'PTY / CLI job', signalCount: 2, isBidirectional: false },
            { vesselId: 'v:brain-spine', sourceModuleId: 'mod:brain', targetModuleId: 'mod:spine', primaryProtocol: 'inProcess', detectedProtocols: ['inProcess'], physiologicalSystem: 'skeletal', payloadLabel: 'Core types', signalCount: 6, isBidirectional: false }
        ],
        externalExchanges: [
            {
                id: 'ex:user', direction: 'inbound', peerName: 'User & Desktop UI', peerKind: 'user',
                transport: 'bridge', dataFormat: 'SwiftUI / DOM Events', summary: 'User gestures and editor commands',
                connectedModuleIds: ['mod:ui'], evidence: [{ filePath: 'app/ui/View.swift', line: 5, snippet: 'onClick' }],
                position: { x: 0, y: 26, z: 8 }
            },
            {
                id: 'ex:sqlite', direction: 'outbound', peerName: 'SQLite Database', peerKind: 'database',
                transport: 'storage', dataFormat: 'SQL Rows & Wal', summary: 'Persistent local storage',
                connectedModuleIds: ['mod:db'], evidence: [{ filePath: 'app/storage/DB.swift', line: 22, snippet: 'sqlite3_step' }],
                position: { x: -18, y: -16, z: 4 }
            },
            {
                id: 'ex:cli', direction: 'outbound', peerName: 'OS Subprocess', peerKind: 'subprocess',
                transport: 'ipcQueue', dataFormat: 'PTY / CLI Stream', summary: 'Spawns external git & compiler tools',
                connectedModuleIds: ['mod:worker'], evidence: [{ filePath: 'app/worker/Run.go', line: 41, snippet: 'exec.Command' }],
                position: { x: 20, y: -6, z: 4 }
            }
        ],
        vitalFlows: [
            {
                id: 'flow:save',
                title: 'User Command → SQLite Persistence',
                entryPointName: 'UserClick',
                entryModuleId: 'mod:ui',
                entryFilePath: 'app/ui/View.swift',
                entryLine: 14,
                protocols: ['bridge', 'httpRpc', 'storage'],
                involvedModuleIds: ['mod:ui', 'mod:bridge', 'mod:brain', 'mod:db'],
                inboundExchangeId: 'ex:user',
                outboundExchangeIds: ['ex:sqlite'],
                cycleDurationSec: 5.0,
                steps: [
                    { index: 0, fromModuleId: 'mod:ui', toModuleId: 'mod:bridge', vesselId: 'v:ui-bridge', transport: 'bridge', actionLabel: 'UI → Bridge JSON', sourcePath: 'app/ui/View.swift', line: 14, startPhase: 0.18, endPhase: 0.42 },
                    { index: 1, fromModuleId: 'mod:bridge', toModuleId: 'mod:brain', vesselId: 'v:bridge-brain', transport: 'httpRpc', actionLabel: 'Bridge → Orchestrator', sourcePath: 'app/bridge/WebBridge.ts', line: 28, startPhase: 0.42, endPhase: 0.64 },
                    { index: 2, fromModuleId: 'mod:brain', toModuleId: 'mod:db', vesselId: 'v:brain-db', transport: 'storage', actionLabel: 'Orchestrator → SQLite', sourcePath: 'app/core/Store.swift', line: 88, startPhase: 0.64, endPhase: 0.82 }
                ]
            }
        ],
        spineAxis: [{ x: 0, y: 15, z: -4 }, { x: 0, y: 0, z: -6 }, { x: 0, y: -15, z: -3 }],
        bodyBounds: { center: { x: 0, y: 0, z: 0 }, radii: { x: 14, y: 18, z: 10 } }
    }
};

const layAll = O.evaluateLayerVisibility(anatomyModel, 'all');
check(!layAll.isFiltered && layAll.moduleEmphasis['mod:db'] === 1.0 && layAll.exchangeEmphasis['ex:sqlite'] === 1.0,
    'Atlas layer "all" shows every organ, vessel, and external exchange at full emphasis');

const layNervous = O.evaluateLayerVisibility(anatomyModel, 'nervous');
check(layNervous.moduleActive['mod:brain'] === true && layNervous.moduleEmphasis['mod:brain'] === 1.0 &&
      layNervous.moduleActive['mod:ui'] === false && layNervous.moduleActive['mod:db'] === false &&
      layNervous.vesselActive['v:bridge-brain'] === true && layNervous.vesselDangling['v:bridge-brain'] === true &&
      layNervous.vesselActive['v:brain-db'] === true && layNervous.vesselDangling['v:brain-db'] === true &&
      layNervous.vesselActive['v:ui-bridge'] === false &&
      layNervous.exchangeActive['ex:user'] === false && layNervous.exchangeActive['ex:sqlite'] === false,
    'Atlas layer "nervous" (Core Logic) isolates only core modules while keeping dangling connections radiating outward');

const layCirc = O.evaluateLayerVisibility(anatomyModel, 'circulatory');
check(layCirc.moduleActive['mod:bridge'] === true && layCirc.moduleEmphasis['mod:bridge'] === 1.0 &&
      layCirc.moduleActive['mod:ui'] === false && layCirc.moduleActive['mod:brain'] === false &&
      layCirc.vesselActive['v:ui-bridge'] === true && layCirc.vesselDangling['v:ui-bridge'] === true &&
      layCirc.vesselActive['v:bridge-brain'] === true && layCirc.vesselDangling['v:bridge-brain'] === true &&
      layCirc.vesselActive['v:brain-worker'] === false &&
      layCirc.exchangeActive['ex:user'] === false && layCirc.exchangeActive['ex:cli'] === false,
    'Atlas layer "circulatory" (Transport) hides non-transport modules and keeps dangling transport vessels');

const layLymph = O.evaluateLayerVisibility(anatomyModel, 'lymphatic');
check(layLymph.moduleActive['mod:worker'] === true && layLymph.moduleActive['mod:brain'] === false &&
      layLymph.vesselActive['v:brain-worker'] === true && layLymph.vesselDangling['v:brain-worker'] === true &&
      layLymph.exchangeActive['ex:cli'] === false && layLymph.exchangeStreamActive['ex:cli'] === true &&
      layLymph.exchangeStreamActive['ex:sqlite'] === false,
    'Atlas layer "lymphatic" (Runtime) shows only runtime modules with dangling vessels & boundary streams');

const layNutrient = O.evaluateLayerVisibility(anatomyModel, 'nutrient');
check(layNutrient.moduleActive['mod:db'] === true && layNutrient.moduleActive['mod:worker'] === false &&
      layNutrient.vesselActive['v:brain-db'] === true && layNutrient.vesselDangling['v:brain-db'] === true &&
      layNutrient.exchangeActive['ex:sqlite'] === false && layNutrient.exchangeStreamActive['ex:sqlite'] === true &&
      layNutrient.exchangeStreamActive['ex:cli'] === false,
    'Atlas layer "nutrient" (Data) shows only storage modules with dangling vessels & database boundary stream');

const laySkeletal = O.evaluateLayerVisibility(anatomyModel, 'skeletal');
check(laySkeletal.moduleActive['mod:spine'] === true && laySkeletal.spineEmphasis === 1.0 &&
      laySkeletal.vesselActive['v:brain-spine'] === true && laySkeletal.vesselDangling['v:brain-spine'] === true &&
      laySkeletal.moduleActive['mod:db'] === false,
    'Atlas layer "skeletal" (Foundation) shows foundation modules, dorsal spine, and dangling dependent links');

// ---------------------------------------------------------------------------
// 8. Living Vital Flow continuous evaluation & Inbound/Outbound boundary packets (DEC-014)
// ---------------------------------------------------------------------------
// At t = 0.45s of 5.0s cycle => phase = 0.09 (inside inbound boundary window 0.0..0.18!)
const vfInbound = O.evaluateVitalFlow(anatomyModel.anatomy, 'flow:save', null, 0.45, anatomyModel);
check(vfInbound.mode === 'singleFlow' &&
      vfInbound.activePackets.some(p => p.isBoundary === true && p.boundaryDirection === 'inbound' && p.exchangeId === 'ex:user' && p.dataFormat === 'SwiftUI / DOM Events'),
    'Vital flow emits inbound boundary packet with dataFormat during phase 0.0..0.18');

// At t = 2.6s of 5.0s cycle => phase = 0.52 (inside internal step 1: bridge -> brain via httpRpc!)
const vfInternal = O.evaluateVitalFlow(anatomyModel.anatomy, 'flow:save', null, 2.6, anatomyModel);
check(vfInternal.activePackets.some(p => !p.isBoundary && p.transport === 'httpRpc' && p.shape === 'corpuscle' && p.vesselId === 'v:bridge-brain') &&
      vfInternal.activeOrganExcitation['mod:bridge'] >= 0 && vfInternal.activeStep && vfInternal.activeStep.transport === 'httpRpc',
    'Vital flow emits protocol-styled internal packets and active step readout mid-cycle');

// At t = 4.5s of 5.0s cycle => phase = 0.90 (inside outbound boundary window 0.82..1.0!)
const vfOutbound = O.evaluateVitalFlow(anatomyModel.anatomy, 'flow:save', null, 4.5, anatomyModel);
check(vfOutbound.activePackets.some(p => p.isBoundary === true && p.boundaryDirection === 'outbound' && p.exchangeId === 'ex:sqlite' && p.dataFormat === 'SQL Rows & Wal'),
    'Vital flow emits outbound boundary packet with dataFormat leaving to external sink during phase 0.82..1.0');

// Baseline 'all' mode runs living physiology across flows and ambient external boundaries
const vfBaseline = O.evaluateVitalFlow(anatomyModel.anatomy, 'all', null, 2.5, anatomyModel);
check(vfBaseline.mode === 'baseline' && vfBaseline.activePackets.length >= 2,
    'Baseline physiology mode animates continuous internal and external boundary packets');

// ---------------------------------------------------------------------------
// 9. Interactive organ & external boundary stimulation without cycles (DEC-014)
// ---------------------------------------------------------------------------
// Stimulate mod:ui — graph has cycle bridge <-> brain; BFS must terminate cleanly and reach db/worker!
const stimOrgan = O.evaluateVitalFlow(anatomyModel.anatomy, 'all', 'mod:ui', 0.4, anatomyModel);
check(stimOrgan.mode === 'stimulated' &&
      stimOrgan.cascadedModuleIds[0] === 'mod:ui' &&
      stimOrgan.cascadedModuleIds.includes('mod:bridge') &&
      stimOrgan.cascadedModuleIds.includes('mod:brain') &&
      stimOrgan.cascadedModuleIds.includes('mod:db') &&
      new Set(stimOrgan.cascadedModuleIds).size === stimOrgan.cascadedModuleIds.length,
    'Interactive organ stimulation cascades downstream across protocol channels without duplicate cycle loops');

// Stimulate external exchange 'ex:user' — emits inbound boundary packet at start of cycle!
const stimBoundary = O.evaluateVitalFlow(anatomyModel.anatomy, 'all', 'ex:user', 0.15, anatomyModel);
check(stimBoundary.mode === 'stimulated' &&
      stimBoundary.activePackets.some(p => p.isBoundary === true && p.boundaryDirection === 'inbound' && p.exchangeId === 'ex:user') &&
      stimBoundary.cascadedModuleIds.includes('mod:ui') &&
      stimBoundary.cascadedModuleIds.includes('mod:brain'),
    'Stimulating an external exchange pulses across the outer dermis membrane and cascades into internal organs');

// ---------------------------------------------------------------------------
// 10. DEC-016: Engineering layer names, neighbor isolation, search & module metrics
// ---------------------------------------------------------------------------
const forbiddenBioTerms = /\b(circulatory|lymphatic|nutrient|skeleton|skeletal|digestive|muscular|sensory|nervous)\b/i;
const layerLabels = O.ATLAS_LAYERS.map(l => l.label);
const systemLabels = Object.values(O.SYSTEM_PALETTE).map(s => s.label);
check(layerLabels.every(lbl => !forbiddenBioTerms.test(lbl)) &&
      systemLabels.every(lbl => !forbiddenBioTerms.test(lbl)) &&
      layerLabels.includes('Interface') && layerLabels.includes('Core Logic') &&
      layerLabels.includes('Transport') && layerLabels.includes('Data') &&
      layerLabels.includes('Runtime') && layerLabels.includes('Foundation') &&
      layerLabels.includes('External I/O'),
    'Layer and system display labels use clean engineering names with zero biological jargon');

const layTransport = O.evaluateLayerVisibility(anatomyModel, 'transport');
const layData = O.evaluateLayerVisibility(anatomyModel, 'data');
const layRuntime = O.evaluateLayerVisibility(anatomyModel, 'runtime');
const layFoundation = O.evaluateLayerVisibility(anatomyModel, 'foundation');
const layExternal = O.evaluateLayerVisibility(anatomyModel, 'external');
check(layTransport.moduleActive['mod:bridge'] === true && layTransport.moduleActive['mod:ui'] === false &&
      layData.moduleActive['mod:db'] === true && layData.exchangeStreamActive['ex:sqlite'] === true &&
      layRuntime.moduleActive['mod:worker'] === true && layRuntime.exchangeStreamActive['ex:cli'] === true &&
      layFoundation.moduleActive['mod:spine'] === true &&
      layExternal.exchangeActive['ex:user'] === true && layExternal.exchangeActive['ex:sqlite'] === true &&
      layExternal.moduleActive['mod:ui'] === false,
    'Engineering layer IDs (transport, data, runtime, foundation, external) strictly filter matching elements and keep dangling streams');

const isoBrain = O.evaluateNeighborIsolation(anatomyModel, { kind: 'module', id: 'mod:db' });
check(isoBrain.isFiltered === true &&
      isoBrain.moduleEmphasis['mod:db'] === 1.0 &&
      isoBrain.moduleEmphasis['mod:brain'] === 0.85 &&
      isoBrain.moduleEmphasis['mod:worker'] === 0.10 &&
      isoBrain.exchangeActive['ex:sqlite'] === true &&
      isoBrain.exchangeActive['ex:cli'] === false,
    'Neighbor isolation highlights focused module, direct neighbors, and touching external I/O while dimming unrelated modules');

const combinedVis = O.combineVisibility(layData, isoBrain);
check(combinedVis.isFiltered === true && combinedVis.moduleEmphasis['mod:db'] === 1.0 && combinedVis.moduleEmphasis['mod:worker'] <= 0.12,
    'combineVisibility intersects layer filter and neighbor isolation cleanly');

const searchSql = O.searchOrganism(anatomyModel, 'sqlite', 10);
check(searchSql.some(h => h.kind === 'externalExchange' && h.id === 'ex:sqlite') &&
      searchSql.some(h => h.kind === 'module' && h.id === 'mod:db'),
    'searchOrganism matches external I/O peers, data formats, and modules by query');

const idxAnatomy = O.indexModel(anatomyModel);
const brainMetrics = O.computeModuleMetrics(anatomyModel.modules[1], anatomyModel, idxAnatomy);
check(brainMetrics.inDegree >= 1 && brainMetrics.outDegree >= 3 &&
      brainMetrics.locSharePct > 0 && brainMetrics.flows.length === 1,
    'computeModuleMetrics computes coupling degrees, LOC share, and flows for System Inspector');

// ---------------------------------------------------------------------------
// 11. DEC-017: Shell modes & centered Inside-Only interior expansion
// ---------------------------------------------------------------------------
check(Array.isArray(O.SHELL_MODES) &&
      O.SHELL_MODES.map(s => s.id).join(',') === 'shell,peel,inside',
    'SHELL_MODES defines shell, peel, and inside inspection modes');

const modCenter = { x: 10, y: -4, z: 6 };
const fileTf = { position: { x: 12, y: -2, z: 8 }, radius: 0.6 };
const expandedFile = O.expandInteriorTransform(fileTf, modCenter, 1.4, 1.3);
check(Math.abs(expandedFile.position.x - 12.8) < 1e-6 &&
      Math.abs(expandedFile.position.y - (-1.2)) < 1e-6 &&
      Math.abs(expandedFile.position.z - 8.8) < 1e-6 &&
      Math.abs(expandedFile.radius - 0.78) < 1e-6,
    'expandInteriorTransform deterministically expands file positions outward from module center and scales radius');

// Uniform dilation preserves relative function-to-file offset direction and scales cleanly
const fnTf = { position: { x: 12.2, y: -1.8, z: 8.1 }, radius: 0.2 };
const expandedFn = O.expandInteriorTransform(fnTf, modCenter, 1.4, 1.35);
check(Math.abs((expandedFn.position.x - expandedFile.position.x) - 0.28) < 1e-6 &&
      Math.abs((expandedFn.position.y - expandedFile.position.y) - 0.28) < 1e-6 &&
      Math.abs(expandedFn.radius - 0.27) < 1e-6,
    'expandInteriorTransform preserves child function alignment inside its expanded parent file cell');

// ---------------------------------------------------------------------------
// 12. DEC-018: Static Import vs Runtime Channel classification, live channel packets & backbone isolation
// ---------------------------------------------------------------------------
const staticVessel = {
    id: 'v:static-test',
    sourceModuleId: 'mod:ui',
    targetModuleId: 'mod:spine',
    confidence: 'confirmed',
    distinctLineCount: 4,
    evidence: [
        { sourceFilePath: 'app/ui/View.swift', targetFilePath: 'app/shared/Types.swift', line: 1, snippet: 'import SharedCore', confidence: 'confirmed' }
    ]
};
const staticInfo = O.classifyChannelInfo(staticVessel, { primaryProtocol: 'inProcess', channelKind: 'staticImport', flowingElements: [{ name: 'import SharedCore', kind: 'import', sourceFilePath: 'app/ui/View.swift', targetFilePath: 'app/shared/Types.swift', line: 1, snippet: 'import SharedCore' }] }, true);
check(staticInfo.isStaticImport === true && staticInfo.isRuntime === false && staticInfo.badgeLabel === 'Static Import',
    'classifyChannelInfo identifies pure compile-time static imports distinctly from runtime calls');
const staticSpotlight = O.buildSelectedChannelPackets(staticVessel, { primaryProtocol: 'inProcess', channelKind: 'staticImport' }, 1.2, true);
check(staticSpotlight.isStaticImport === true && staticSpotlight.packets.length === 0 && staticSpotlight.midpointLabel.includes('Static Import'),
    'Selected static import emits zero runtime packets and displays a compile-time midpoint label');

const httpVessel = anatomyModel.moduleVessels[1]; // bridge -> brain (httpRpc)
const httpCh = Object.assign({}, anatomyModel.anatomy.channels[1], {
    channelKind: 'runtimeProtocol',
    flowingElements: [
        { name: 'POST /charge', kind: 'http', sourceFilePath: 'app/bridge/WebBridge.ts', targetFilePath: 'app/core/Store.swift', line: 28, snippet: 'fetch("/charge")' },
        { name: 'Store.dispatch()', kind: 'call', sourceFilePath: 'app/bridge/WebBridge.ts', targetFilePath: 'app/core/Store.swift', line: 34, snippet: 'Store.dispatch(cmd)' }
    ]
});
const httpSpotlight = O.buildSelectedChannelPackets(httpVessel, httpCh, 0.8, true);
check(httpSpotlight.isStaticImport === false &&
      httpSpotlight.packets.length >= 3 &&
      httpSpotlight.packets.every(p => p.vesselId === httpVessel.id && p.isChannelSpotlight === true) &&
      httpSpotlight.packets.some(p => p.elementName === 'POST /charge'),
    'Selected runtime channel streams labeled live packets carrying concrete elements along that exact channel');

const isoBackbone = O.evaluateNeighborIsolation(anatomyModel, { kind: 'backbone', id: 'backbone:spine' });
check(isoBackbone.isFiltered === true && isoBackbone.spineEmphasis === 1.0 &&
      isoBackbone.moduleEmphasis['mod:spine'] === 1.0 &&
      isoBackbone.moduleEmphasis['mod:brain'] === 0.85,
    'Backbone isolation emphasizes structural spine, anchored Foundation modules, and relying dependents');

const isoVessel = O.evaluateNeighborIsolation(anatomyModel, { kind: 'vessel', id: 'v:brain-db' });
check(isoVessel.isFiltered === true && isoVessel.vesselEmphasis['v:brain-db'] === 1.0 &&
      isoVessel.moduleEmphasis['mod:brain'] === 1.0 && isoVessel.moduleEmphasis['mod:db'] === 1.0 &&
      isoVessel.moduleEmphasis['mod:worker'] === 0.10,
    'Vessel isolation isolates both channel endpoints and dims unrelated modules');

// ---------------------------------------------------------------------------
// 13. DEC-019: Security layer visibility, module controls & search
// ---------------------------------------------------------------------------
const secAnatomyModel = Object.assign({}, anatomyModel, {
    anatomy: Object.assign({}, anatomyModel.anatomy, {
        security: {
            controls: [
                {
                    id: 'sec:csp',
                    category: 'perimeterIsolation',
                    title: 'Content Security Policy (CSP)',
                    threatMitigated: 'XSS & Script Injection',
                    summary: 'Restricts script and origin execution',
                    moduleIds: ['mod:ui'],
                    protectedExchangeIds: ['ex:user'],
                    evidence: [{ filePath: 'app/ui/View.swift', line: 1, snippet: 'Content-Security-Policy' }]
                }
            ],
            boundaryAssessments: [
                {
                    exchangeId: 'ex:user',
                    peerName: 'User & Desktop UI',
                    peerKind: 'user',
                    direction: 'inbound',
                    status: 'protected',
                    controlIds: ['sec:csp'],
                    connectedModuleIds: ['mod:ui'],
                    gapSummary: null
                },
                {
                    exchangeId: 'ex:sqlite',
                    peerName: 'SQLite Database',
                    peerKind: 'database',
                    direction: 'outbound',
                    status: 'exposed',
                    controlIds: [],
                    connectedModuleIds: ['mod:db'],
                    gapSummary: 'No parameterized SQL guard detected'
                }
            ],
            protectedBoundaryCount: 1,
            partialBoundaryCount: 0,
            exposedBoundaryCount: 1,
            guardedModuleIds: ['mod:ui'],
            exposedModuleIds: ['mod:db'],
            summary: '1 security control · 1/2 boundaries protected, 1 exposed.'
        }
    })
});

check(O.ATLAS_LAYERS.some(l => l.id === 'security' && l.label === 'Security') &&
      Boolean(O.SECURITY_STATUS_META.protected && O.SECURITY_STATUS_META.exposed),
    'ATLAS_LAYERS includes Security layer and SECURITY_STATUS_META defines protection states');

const laySec = O.evaluateLayerVisibility(secAnatomyModel, 'security');
check(laySec.isFiltered === true &&
      laySec.moduleEmphasis['mod:ui'] === 1.0 &&
      laySec.moduleEmphasis['mod:db'] === 1.0 &&
      laySec.moduleEmphasis['mod:spine'] <= 0.2 &&
      laySec.exchangeActive['ex:user'] === true &&
      laySec.exchangeActive['ex:sqlite'] === true,
    'Security layer emphasizes guarded modules, exposed modules, and all external boundaries while dimming unrelated internal modules');

const uiSec = O.securityControlsForModule(secAnatomyModel, 'mod:ui');
check(uiSec.controls.length === 1 && uiSec.controls[0].id === 'sec:csp' && uiSec.assessments.length === 1,
    'securityControlsForModule returns controls and boundary assessments owned by a module');

const secSearch = O.searchOrganism(secAnatomyModel, 'csp', 10);
check(secSearch.some(h => h.kind === 'securityControl' && h.id === 'sec:csp'),
    'searchOrganism matches security controls by title and threat');

// ---------------------------------------------------------------------------
// 13. DEC-020: Revision / Branch / PR Diff indexing & visual grammar
// ---------------------------------------------------------------------------
const revDiffSample = {
    baseLabel: 'main',
    targetLabel: 'Live Local',
    modules: [
        { moduleId: 'mod:new', name: 'NewSvc', modulePath: 'svc/new', status: 'added', locDelta: 80, addedFiles: ['svc/new/a.swift'] },
        { moduleId: 'mod:brain', name: 'Brain', modulePath: 'app/brain', status: 'modified', locDelta: 12, modifiedFiles: ['app/brain/core.swift'] },
        { moduleId: 'mod:old', name: 'Legacy', modulePath: 'app/old', status: 'removed', locDelta: -50, removedFiles: ['app/old/dead.swift'] },
        { moduleId: 'mod:ui', name: 'UI', modulePath: 'app/ui', status: 'unchanged', locDelta: 0 }
    ],
    files: [
        {
            fileId: 'file:app/brain/core.swift',
            moduleId: 'mod:brain',
            filePath: 'app/brain/core.swift',
            name: 'core.swift',
            status: 'modified',
            locDelta: 12,
            functions: [
                { functionId: 'fn:run', filePath: 'app/brain/core.swift', name: 'run', qualifiedName: 'Brain.run', status: 'modified', locDelta: 12 },
                { functionId: 'fn:old', filePath: 'app/brain/core.swift', name: 'old', qualifiedName: 'Brain.old', status: 'removed', locDelta: -8 }
            ]
        }
    ],
    channels: [{ vesselId: 'v:new', status: 'added', sourceName: 'NewSvc', targetName: 'Brain' }],
    externalExchanges: [{ exchangeId: 'ex:api', status: 'added', peerName: 'Billing API' }]
};
const diffIdx = O.indexRevisionDiff(revDiffSample);
check(Boolean(O.DIFF_STATUS_META.added && O.DIFF_STATUS_META.modified && O.DIFF_STATUS_META.removed) &&
      diffIdx.addedModules.length === 1 &&
      diffIdx.modifiedModules.length === 1 &&
      diffIdx.removedModules.length === 1 &&
      diffIdx.byModuleId.get('mod:brain').status === 'modified' &&
      diffIdx.byFilePath.get('app/brain/core.swift').status === 'modified' &&
      diffIdx.byFunctionId.get('fn:run').status === 'modified' &&
      diffIdx.functionsByFilePath.get('app/brain/core.swift').length === 2 &&
      diffIdx.byVesselId.get('v:new').status === 'added' &&
      diffIdx.byExchangeId.get('ex:api').status === 'added',
    'indexRevisionDiff indexes added, modified, removed modules, files, functions, channels, and external I/O');

// ---------------------------------------------------------------------------
// 14. DEC-021: Multi-level Breadcrumbs, Shell Outline Interfaces & Channel Security/Interface Links
// ---------------------------------------------------------------------------
const secIdx = O.indexModel(secAnatomyModel);
const crumbsFn = O.buildDrillBreadcrumbs(
    { level: 'module', moduleId: 'mod:ui', fileId: null, functionId: null },
    secAnatomyModel,
    secIdx
);
check(crumbsFn.length === 2 && crumbsFn[0].level === 'system' && crumbsFn[1].level === 'module' && crumbsFn[1].id === 'mod:ui',
    'buildDrillBreadcrumbs constructs clickable System -> Module trail');

const uiPorts = O.collectUnitInterfaces(secAnatomyModel, secIdx, 'module', 'mod:ui', true);
check(uiPorts.some(p => p.portKind === 'externalBoundary' && p.relatedExchangeId === 'ex:user' && p.securityStatus === 'protected') &&
      uiPorts.some(p => p.portKind === 'moduleChannel' && p.relatedVesselId === 'v:ui-bridge'),
    'collectUnitInterfaces returns external boundaries with security posture and module channels for Shell Outline');

const chanAnalysis = O.analyzeChannelSecurityAndInterfaces(
    secAnatomyModel.moduleVessels.find(v => v.id === 'v:ui-bridge'),
    'vessel',
    secAnatomyModel,
    secIdx,
    true
);
check(chanAnalysis.securityStatus === 'protected' &&
      chanAnalysis.controls.some(c => c.id === 'sec:csp') &&
      chanAnalysis.interfaces.some(i => i.kind === 'externalExchange' && i.id === 'ex:user'),
    'analyzeChannelSecurityAndInterfaces surfaces security controls and linked interfaces for a selected channel');

const exposedChan = O.analyzeChannelSecurityAndInterfaces(
    secAnatomyModel.moduleVessels.find(v => v.id === 'v:brain-db'),
    'vessel',
    secAnatomyModel,
    secIdx,
    true
);
check(exposedChan.securityStatus === 'exposed' &&
      exposedChan.interfaces.some(i => i.kind === 'externalExchange' && i.id === 'ex:sqlite'),
    'analyzeChannelSecurityAndInterfaces flags channels touching an exposed external boundary');

// ---------------------------------------------------------------------------
// 15. DEC-022: Distinct 8-Layer Palette & Multi-Select Layer Filtering with Dangling Links
// ---------------------------------------------------------------------------
const darkLayerColors = O.ATLAS_LAYERS.map(l => l.colorDark.toLowerCase());
const lightLayerColors = O.ATLAS_LAYERS.map(l => l.colorLight.toLowerCase());
check(new Set(darkLayerColors).size === O.ATLAS_LAYERS.length &&
      new Set(lightLayerColors).size === O.ATLAS_LAYERS.length,
    'All 9 top-bar architecture layer items (All + 8 layers) use unique distinct colors in both dark and light themes');

const multiTD = O.evaluateLayerVisibility(anatomyModel, ['transport', 'data']);
check(multiTD.isFiltered === true && multiTD.layerFiltered === true &&
      multiTD.moduleActive['mod:bridge'] === true && multiTD.moduleActive['mod:db'] === true &&
      multiTD.moduleActive['mod:ui'] === false && multiTD.moduleActive['mod:brain'] === false &&
      multiTD.moduleActive['mod:worker'] === false && multiTD.moduleActive['mod:spine'] === false &&
      multiTD.vesselActive['v:ui-bridge'] === true && multiTD.vesselDangling['v:ui-bridge'] === true &&
      multiTD.vesselActive['v:brain-db'] === true && multiTD.vesselDangling['v:brain-db'] === true &&
      multiTD.vesselActive['v:brain-worker'] === false &&
      multiTD.exchangeActive['ex:sqlite'] === false && multiTD.exchangeStreamActive['ex:sqlite'] === true &&
      multiTD.spineEmphasis === 0 && multiTD.dermisEmphasis === 0,
    'Multi-select filter [transport, data] hides non-matching layers, keeps dangling links & boundary streams, and hides dermis/spine');

const withoutInterface = O.evaluateLayerVisibility(
    anatomyModel,
    O.FILTERABLE_LAYER_IDS.filter(id => id !== 'interface')
);
check(withoutInterface.isFiltered === true &&
      withoutInterface.moduleActive['mod:ui'] === false &&
      withoutInterface.moduleActive['mod:brain'] === true &&
      withoutInterface.moduleActive['mod:bridge'] === true &&
      withoutInterface.vesselActive['v:ui-bridge'] === true &&
      withoutInterface.vesselDangling['v:ui-bridge'] === true &&
      withoutInterface.exchangeActive['ex:user'] === true,
    'Disabling one layer (Interface) from All hides only Interface modules while keeping other 7 layers and dangling links');

const allEightSet = O.evaluateLayerVisibility(anatomyModel, new Set(O.FILTERABLE_LAYER_IDS));
check(allEightSet.isFiltered === false && allEightSet.activeLayer === 'all' &&
      allEightSet.moduleActive['mod:ui'] === true && allEightSet.dermisEmphasis === 1.0,
    'Enabling all 8 filterable layers normalizes cleanly back to full unfiltered All mode');

console.log(checks + ' code-organism web checks passed (100k LOC LOD: ' + lodMs.toFixed(2) + ' ms)');
