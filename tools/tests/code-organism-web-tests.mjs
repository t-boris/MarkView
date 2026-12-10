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

console.log(checks + ' code-organism web checks passed (100k LOC LOD: ' + lodMs.toFixed(2) + ' ms)');
