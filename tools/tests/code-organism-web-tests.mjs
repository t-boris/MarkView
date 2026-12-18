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

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-focus.js', root), 'utf8'),
    { filename: 'markview-organism-focus.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-execution.js', root), 'utf8'),
    { filename: 'markview-organism-execution.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-exchange.js', root), 'utf8'),
    { filename: 'markview-organism-exchange.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-atlas.js', root), 'utf8'),
    { filename: 'markview-organism-atlas.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-scenario.js', root), 'utf8'),
    { filename: 'markview-organism-scenario.js' }
);

vm.runInThisContext(
    readFileSync(new URL('MarkView/Resources/Editor/js/markview-organism-simulation.js', root), 'utf8'),
    { filename: 'markview-organism-simulation.js' }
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
      layerLabels.includes('Types') && layerLabels.includes('Security') &&
      layerLabels.includes('Adapters & I/O'),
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

// ---------------------------------------------------------------------------
// 14. Focus sets: Active elements, search, signal propagation and arrangements
// ---------------------------------------------------------------------------
function tradingFile(id, moduleId, path) {
    return { id, moduleId, modulePath: path.split('/').slice(0, -1).join('/'), filePath: path, name: path.split('/').pop(), language: 'go', loc: 120 };
}
function tradingFn(id, fileId, moduleId, name) {
    return { id, fileId, moduleId, name, qualifiedName: name, filePath: '', startLine: 1, endLine: 9 };
}
const tradingModel = {
    snapshotId: 'live:trading',
    sourceKind: 'liveWorkspace',
    modules: [
        { id: 'm:api', modulePath: 'services/api', name: 'api', primaryLanguage: 'go', loc: 900, fileCount: 1, entryPoints: [] },
        { id: 'm:orders', modulePath: 'services/orders', name: 'orders', primaryLanguage: 'go', loc: 1400, fileCount: 2, entryPoints: [] },
        { id: 'm:risk', modulePath: 'services/risk', name: 'risk', primaryLanguage: 'go', loc: 1100, fileCount: 1, entryPoints: [] },
        { id: 'm:ledger', modulePath: 'services/risk/ledger', name: 'ledger', primaryLanguage: 'go', loc: 500, fileCount: 1, entryPoints: [] },
        { id: 'm:store', modulePath: 'pkg/store', name: 'store', primaryLanguage: 'go', loc: 700, fileCount: 1, entryPoints: [] },
        { id: 'm:types', modulePath: 'pkg/types', name: 'types', primaryLanguage: 'go', loc: 300, fileCount: 1, entryPoints: [] }
    ],
    files: [
        tradingFile('f:api', 'm:api', 'services/api/http.go'),
        tradingFile('f:orders', 'm:orders', 'services/orders/submit.go'),
        tradingFile('f:orders-util', 'm:orders', 'services/orders/format.go'),
        tradingFile('f:risk', 'm:risk', 'services/risk/check.go'),
        tradingFile('f:ledger', 'm:ledger', 'services/risk/ledger/book.go'),
        tradingFile('f:store', 'm:store', 'pkg/store/db.go'),
        tradingFile('f:types', 'm:types', 'pkg/types/order.go')
    ],
    functions: [
        tradingFn('fn:submit', 'f:orders', 'm:orders', 'SubmitOrder'),
        tradingFn('fn:format', 'f:orders-util', 'm:orders', 'FormatOrder'),
        tradingFn('fn:onOrder', 'f:risk', 'm:risk', 'OnOrderCreated'),
        tradingFn('fn:record', 'f:ledger', 'm:ledger', 'RecordExposure'),
        tradingFn('fn:save', 'f:store', 'm:store', 'SaveOrder')
    ],
    fileDependencies: [
        { id: 'd:api-orders', sourceFileId: 'f:api', targetFileId: 'f:orders', sourceModuleId: 'm:api', targetModuleId: 'm:orders', evidence: [{ line: 12, snippet: 'orders.SubmitOrder(req)' }] },
        { id: 'd:orders-store', sourceFileId: 'f:orders', targetFileId: 'f:store', sourceModuleId: 'm:orders', targetModuleId: 'm:store', evidence: [{ line: 30, snippet: 'store.SaveOrder(o)' }] },
        { id: 'd:orders-types', sourceFileId: 'f:orders', targetFileId: 'f:types', sourceModuleId: 'm:orders', targetModuleId: 'm:types', evidence: [{ line: 3, snippet: 'import "pkg/types"' }] },
        { id: 'd:risk-ledger', sourceFileId: 'f:risk', targetFileId: 'f:ledger', sourceModuleId: 'm:risk', targetModuleId: 'm:ledger', evidence: [{ line: 44, snippet: 'ledger.RecordExposure(o)' }] }
    ],
    moduleVessels: [
        { id: 'v:api-orders', sourceModuleId: 'm:api', targetModuleId: 'm:orders', confidence: 'confirmed', distinctLineCount: 1, evidence: [] },
        { id: 'v:orders-store', sourceModuleId: 'm:orders', targetModuleId: 'm:store', confidence: 'confirmed', distinctLineCount: 1, evidence: [] },
        { id: 'v:orders-types', sourceModuleId: 'm:orders', targetModuleId: 'm:types', confidence: 'confirmed', distinctLineCount: 1, evidence: [] },
        { id: 'v:risk-ledger', sourceModuleId: 'm:risk', targetModuleId: 'm:ledger', confidence: 'confirmed', distinctLineCount: 1, evidence: [] }
    ],
    anatomy: {
        organs: {
            'm:api': { moduleId: 'm:api', system: 'sensory', organRole: 'API Entry Layer', groupId: 'organ:services/api' },
            'm:orders': { moduleId: 'm:orders', system: 'nervous', organRole: 'Order Logic', groupId: 'organ:services/orders' },
            'm:risk': { moduleId: 'm:risk', system: 'nervous', organRole: 'Risk Logic', groupId: 'organ:services/risk' },
            'm:ledger': { moduleId: 'm:ledger', system: 'digestive', organRole: 'Exposure Book', groupId: 'organ:services/risk' },
            'm:store': { moduleId: 'm:store', system: 'digestive', organRole: 'SQL Store', groupId: 'organ:pkg' },
            'm:types': { moduleId: 'm:types', system: 'connective', organRole: 'Shared Types', groupId: 'organ:pkg' }
        },
        channels: [
            { vesselId: 'v:api-orders', sourceModuleId: 'm:api', targetModuleId: 'm:orders', primaryProtocol: 'inProcess', detectedProtocols: ['inProcess'], channelKind: 'runtimeCall', signalCount: 1 },
            { vesselId: 'v:orders-store', sourceModuleId: 'm:orders', targetModuleId: 'm:store', primaryProtocol: 'storage', detectedProtocols: ['storage'], channelKind: 'runtimeProtocol', signalCount: 1 },
            { vesselId: 'v:orders-types', sourceModuleId: 'm:orders', targetModuleId: 'm:types', primaryProtocol: 'inProcess', detectedProtocols: ['inProcess'], channelKind: 'staticImport', signalCount: 1 },
            { vesselId: 'v:risk-ledger', sourceModuleId: 'm:risk', targetModuleId: 'm:ledger', primaryProtocol: 'inProcess', detectedProtocols: ['inProcess'], channelKind: 'runtimeCall', signalCount: 1 }
        ],
        organGroups: [
            { id: 'organ:services/api', name: 'api', paths: ['services/api'], moduleIds: ['m:api'], loc: 900, center: { x: 0, y: 20, z: 0 }, radius: 6 },
            { id: 'organ:services/orders', name: 'orders', paths: ['services/orders'], moduleIds: ['m:orders'], loc: 1400, center: { x: 0, y: 0, z: 0 }, radius: 7 },
            { id: 'organ:services/risk', name: 'risk', paths: ['services/risk'], moduleIds: ['m:risk', 'm:ledger'], loc: 1600, center: { x: 30, y: 0, z: 0 }, radius: 12 },
            { id: 'organ:pkg', name: 'pkg', paths: ['pkg'], moduleIds: ['m:store', 'm:types'], loc: 1000, center: { x: -30, y: 0, z: 0 }, radius: 11 }
        ],
        externalExchanges: [
            { id: 'ex:http', direction: 'inbound', peerName: 'HTTP Clients', peerKind: 'networkClient', transport: 'httpRpc', connectedModuleIds: ['m:api'], position: { x: 0, y: 40, z: 0 } }
        ],
        messageBuses: [{
            id: 'bus:nats', technology: 'nats', displayName: 'NATS', position: { x: 15, y: 10, z: 0 }, moduleIds: ['m:orders', 'm:risk'],
            subjects: [{
                id: 'subject:nats:orders.created', subject: 'orders.created', symbol: 'SubjectOrderCreated',
                publishers: [{ role: 'publish', moduleId: 'm:orders', fileId: 'f:orders', filePath: 'services/orders/submit.go', line: 31, functionId: 'fn:submit' }],
                subscribers: [{ role: 'subscribe', moduleId: 'm:risk', fileId: 'f:risk', filePath: 'services/risk/check.go', line: 9, functionId: 'fn:onOrder' }]
            }],
            deliveries: [{
                subjectId: 'subject:nats:orders.created', subject: 'orders.created', role: 'publish',
                sourceModuleId: 'm:orders', targetModuleId: 'm:risk', sourceFileId: 'f:orders', targetFileId: 'f:risk',
                sourceFunctionId: 'fn:submit', targetFunctionId: 'fn:onOrder', sourceLine: 31, targetLine: 9
            }]
        }]
    }
};
const tradingLayout = {
    modulePositions: {
        'm:api': { position: { x: 0, y: 20, z: 0 }, radius: 5 },
        'm:orders': { position: { x: 0, y: 0, z: 0 }, radius: 6 },
        'm:risk': { position: { x: 26, y: 0, z: 0 }, radius: 5 },
        'm:ledger': { position: { x: 36, y: 0, z: 0 }, radius: 3 },
        'm:store': { position: { x: -26, y: 0, z: 0 }, radius: 4 },
        'm:types': { position: { x: -36, y: 0, z: 0 }, radius: 3 }
    },
    filePositions: {},
    functionPositions: {}
};
const tIdx = O.indexModel(tradingModel);
const tAll = O.evaluateLayerVisibility(tradingModel, 'all');

// The legacy bus still has a match without evidence of a callback or a specific payload.
const sourceBus = structuredClone(tradingModel.anatomy.messageBuses[0]);
const created = sourceBus.subjects[0];
const send = created.publishers[0];
const firstRoute = O.messageRoute(sourceBus, created, send, tIdx);
check(firstRoute.receivers.length === 1 && !firstRoute.receivers[0].handler && !firstRoute.receivers[0].calls.length,
    'A registration does not imply a handler in an older snapshot');
const alternate = O.messageRoute(sourceBus, created, { ...send, line: 37 }, tIdx);
check(!alternate.receivers.length && alternate.id !== firstRoute.id,
    'Different sends in the same function have different identities and retain only their own match evidence');
const wildcard = { id: 'listener', subject: 'orders.*', subscribers: created.subscribers, publishers: [] };
sourceBus.subjects.push(wildcard);
sourceBus.deliveries[0].subscriptionId = wildcard.id;
check(O.messageRoute(sourceBus, created, send, tIdx).receivers[0].listener.subject === 'orders.*',
    'A pattern match retains the actual subscription even if another topic has the same subscriber file');

const projection = { type: 'types.Order', sentField: 'ID', fields: [{name: 'ID', type: 'string'}, {name: 'Cents', type: 'int64'}] };
const sample = O.orderExample(projection, '42', 1500);
check(sample.wire === '0x34 0x32 · 2 bytes' && sample.decoded === '"42"' && sample.input.includes('Cents: 1500'),
    'Order bytes are produced from the supplied ID only');
const other = O.orderExample(projection, 'é7', 0);
check(other.wire === '0xc3 0xa9 0x37 · 3 bytes' && other.decoded === '"é7"' && other.input.includes('Cents: 0'),
    'Byte length and decoding use UTF-8, not the number of characters or the amount');
check(O.orderExample(projection, '', 1500).decoded === '""' && O.orderExample(projection, '42', 0).wire === sample.wire &&
      O.orderExample(projection, 'a'.repeat(100), 50).wire.endsWith('… · 100 bytes'),
    'Empty input, a different omitted amount and a bounded preview preserve the wire meaning');
check(!O.orderExample(null, '42', 1500) && !O.orderExample({...projection, sentField: 'Ref'}, '42', 1500),
    'An absent or different source projection cannot reuse the example');

// Active set: only what is marked stays, each element with the shells that hold it.
const activeFocus = O.focusFromEntries(tradingModel, tIdx, [{ kind: 'file', id: 'f:risk' }, { kind: 'module', id: 'm:store' }]);
const activeVis = O.evaluateFocusVisibility(tradingModel, tAll, activeFocus);
check(activeVis.moduleActive['m:risk'] === true && activeVis.moduleActive['m:store'] === true &&
      activeVis.moduleActive['m:orders'] === false && activeVis.moduleActive['m:api'] === false &&
      activeVis.moduleEmphasis['m:orders'] === 0,
    'Active only hides every module that holds nothing Active and keeps the module of an Active file');
check(O.focusAllowsFile(activeFocus, tIdx.filesById.get('f:risk')) &&
      O.focusAllowsFile(activeFocus, tIdx.filesById.get('f:store')) &&
      !O.focusAllowsFile(activeFocus, tIdx.filesById.get('f:orders')),
    'An Active file shows itself, an Active module shows all its files, and other files stay hidden');
check(activeVis.exchangeActive['ex:http'] === false && activeVis.vesselActive['v:api-orders'] === false,
    'Outside peers and links of hidden modules are hidden with them');
check(O.focusIsEmpty(O.emptyFocus()) && !O.focusIsEmpty(activeFocus) &&
      O.evaluateFocusVisibility(tradingModel, tAll, null) === tAll,
    'No focus set leaves the layer visibility untouched');

const linkedToOrders = O.linkedEntries(tradingModel, tIdx, { kind: 'module', id: 'm:orders' }).map(e => e.kind + ':' + e.id).sort();
check(linkedToOrders.includes('module:m:api') && linkedToOrders.includes('module:m:store') &&
      linkedToOrders.includes('module:m:risk') && linkedToOrders.includes('messageBus:bus:nats') &&
      !linkedToOrders.includes('module:m:ledger') && !linkedToOrders.includes('module:m:orders'),
    'Linked elements of a module are its import neighbours, the modules it reaches over a bus, and the bus');
const linkedToSubmit = O.linkedEntries(tradingModel, tIdx, { kind: 'function', id: 'fn:submit' }).map(e => e.kind + ':' + e.id);
check(linkedToSubmit.length === 1 && linkedToSubmit[0] === 'function:fn:onOrder',
    'A function that publishes is linked to the function that subscribes');

// Search: names and file contents, each match with its shells; everything else hidden.
const nameSearch = O.searchFocus(tradingModel, tIdx, 'RecordExposure', []);
const nameVis = O.evaluateFocusVisibility(tradingModel, tAll, nameSearch.focus);
check(nameSearch.counts.functions === 1 && nameSearch.total === 1 &&
      nameVis.moduleActive['m:ledger'] === true && nameVis.moduleActive['m:risk'] === false &&
      O.focusAllowsFunction(nameSearch.focus, tIdx.functionsById.get('fn:record')) &&
      !O.focusAllowsFunction(nameSearch.focus, tIdx.functionsById.get('fn:save')),
    'Searching a function name keeps that function with its file and module, and hides the rest');
const contentSearchFocus = O.searchFocus(tradingModel, tIdx, 'exposureLimit', [{ filePath: 'services/risk/check.go', line: 17, count: 3 }]);
check(contentSearchFocus.counts.contentFiles === 1 && contentSearchFocus.focus.fileIds.has('f:risk') &&
      contentSearchFocus.focus.moduleIds.has('m:risk') && contentSearchFocus.focus.moduleIds.size === 1 &&
      contentSearchFocus.contentByFile.get('f:risk').line === 17,
    'A file whose text holds the query is kept with its module although no name matches');
const subjectSearch = O.searchFocus(tradingModel, tIdx, 'orders.created', []);
check(subjectSearch.counts.subjects === 1 && subjectSearch.focus.busIds.has('bus:nats') &&
      subjectSearch.focus.functionIds.has('fn:submit') && subjectSearch.focus.functionIds.has('fn:onOrder') &&
      subjectSearch.focus.moduleIds.has('m:orders') && subjectSearch.focus.moduleIds.has('m:risk') &&
      !subjectSearch.focus.moduleIds.has('m:api'),
    'Searching a bus subject keeps the bus with the code that publishes and subscribes');
check(O.searchFocus(tradingModel, tIdx, 'zzz-no-such-thing', []).total === 0 &&
      O.searchFocus(tradingModel, tIdx, '  ', []).total === 0,
    'A query that matches nothing, or an empty one, has no result');

// Signal: one step after another, over the chosen kinds of links.
const signalGraphT = O.buildSignalGraph(tradingModel);
check(signalGraphT.kindCounts.events === 1 && signalGraphT.kindCounts.calls === 2 &&
      signalGraphT.kindCounts.storage === 1 && signalGraphT.kindCounts.imports === 1,
    'The signal graph tells calls, storage, imports and bus deliveries apart');
const overEvents = O.propagateSignal(signalGraphT, tIdx, { kind: 'module', id: 'm:orders' }, { kinds: ['events'] });
check(overEvents.steps.length === 2 && overEvents.steps[1].moduleIds.length === 1 && overEvents.steps[1].moduleIds[0] === 'm:risk' &&
      overEvents.steps[1].functionIds.includes('fn:onOrder'),
    'Over events only, a signal from orders reaches the subscriber in risk and stops there');
const eventFrame = O.signalFrame(overEvents, 1, tIdx);
const eventVis = O.evaluateFocusVisibility(tradingModel, tAll, eventFrame.focus);
check(eventVis.moduleActive['m:orders'] === true && eventVis.moduleActive['m:risk'] === true &&
      eventVis.moduleActive['m:api'] === false && eventVis.moduleActive['m:store'] === false &&
      eventFrame.focus.busIds.has('bus:nats') && eventFrame.litBusSpokes.has('bus:nats|m:risk') &&
      eventFrame.litModuleIds.has('m:risk') && !eventFrame.litModuleIds.has('m:orders'),
    'A signal step hides everything not reached and lights the newest step: the subscriber and its bus spoke');
const overAll = O.propagateSignal(signalGraphT, tIdx, { kind: 'module', id: 'm:orders' }, { kinds: ['events', 'calls', 'storage'] });
const reachedByStep = overAll.steps.map(st => st.moduleIds.slice().sort().join(','));
check(overAll.steps.length === 3 && reachedByStep[1] === 'm:risk,m:store' && reachedByStep[2] === 'm:ledger',
    'Each step holds what the step before reaches: risk and store first, then the ledger behind risk');
check(!overAll.steps.some(st => st.moduleIds.includes('m:types')) &&
      O.propagateSignal(signalGraphT, tIdx, { kind: 'module', id: 'm:orders' }, { kinds: ['imports'] }).steps[1].moduleIds[0] === 'm:types',
    'Imports are travelled only when chosen');
const upstream = O.propagateSignal(signalGraphT, tIdx, { kind: 'module', id: 'm:ledger' }, { kinds: ['events', 'calls'], direction: 'upstream' });
check(upstream.steps.map(st => st.moduleIds.join(',')).slice(1).join('>') === 'm:risk>m:orders>m:api',
    'Upstream follows the links backwards: who reaches the ledger, step by step');
check(O.signalFrame(overAll, 0, tIdx).litModuleIds.has('m:orders') && O.signalFrame(overAll, 99, tIdx).stepIndex === 2,
    'Step 0 lights the origin and a step past the end is the last one');

// Arrangements: same modules, another neighbourhood rule; nothing overlaps.
function dist3(a, b) { return Math.hypot(a.x - b.x, a.y - b.y, a.z - b.z); }
function arrangedPositions(mode) {
    const out = O.arrangeLayout(tradingModel, tradingLayout, mode);
    const pos = {};
    tradingModel.modules.forEach(m => { pos[m.id] = out.layout.modulePositions[m.id]; });
    return { out, pos };
}
function nothingOverlaps(pos) {
    const ids = Object.keys(pos);
    for (let i = 0; i < ids.length; i++) {
        for (let j = i + 1; j < ids.length; j++) {
            if (dist3(pos[ids[i]].position, pos[ids[j]].position) < pos[ids[i]].radius + pos[ids[j]].radius + 1) return false;
        }
    }
    return true;
}
const organsArr = O.arrangeLayout(tradingModel, tradingLayout, 'organs');
check(organsArr.layout === tradingLayout && organsArr.model.anatomy.regions.length === 4 &&
      organsArr.model.anatomy.regions.some(r => r.kind === 'organ' && r.name === 'risk' && r.moduleIds.length === 2),
    'The organ arrangement is the layout of the app, with one named region per organ');
const atlasOrders = O.organDetail(tradingModel, tIdx, tradingModel.anatomy.organGroups[1]);
const atlasRisk = O.organDetail(tradingModel, tIdx, tradingModel.anatomy.organGroups[2]);
check(atlasOrders.files.map(f => f.id).join() === 'f:orders,f:orders-util' &&
      atlasOrders.modules.length === 1 && !atlasOrders.links.length &&
      atlasOrders.neighbors.map(g => g.name).sort().join() === 'api,pkg,risk',
    'A single module owns only its own file cells. The store and common types have one shared neighbor identity.');
check(atlasOrders.ports.some(p => p.direction === 'outbound' && p.site?.line === 31) &&
      atlasOrders.ports.some(p => p.direction === 'inbound' && p.target.id === 'v:api-orders') &&
      atlasOrders.dependencies[0]?.id === 'v:orders-types' &&
      !atlasOrders.ports.some(p => p.target.id === 'v:orders-types'),
    'The membrane separates subscriptions, calls and publications from static imports');
check(atlasRisk.files.length === 2 && atlasRisk.links.some(l => l.item === tIdx.fileDepsById.get('d:risk-ledger')) &&
      atlasRisk.links.some(l => l.item === tIdx.vesselsById.get('v:risk-ledger')) &&
      atlasRisk.ports.length === 1 && atlasRisk.ports[0].direction === 'inbound' &&
      atlasRisk.ports[0].site.filePath === 'services/risk/check.go' && atlasRisk.ports[0].site.line === 9,
    'Internal file and module links remain selectable without becoming boundary ports');
const scopedRisk = O.filterModelByFolder(tradingModel, tradingLayout, 'services/risk/ledger').model;
const ledger = O.organDetail(scopedRisk, O.indexModel(scopedRisk), scopedRisk.anatomy.organGroups[0]);
check(scopedRisk.anatomy.organGroups[0].id === 'organ:services/risk' &&
      ledger.files.length === 1 && !ledger.ports.length && !ledger.links.length && !ledger.neighbors.length,
    'An isolated member retains its home and cannot expose ports of hidden modules');
const bySystem = arrangedPositions('systems');
check(nothingOverlaps(bySystem.pos) && bySystem.out.model.anatomy.noBody === true &&
      dist3(bySystem.pos['m:orders'].position, bySystem.pos['m:risk'].position) <
          dist3(bySystem.pos['m:orders'].position, bySystem.pos['m:store'].position) &&
      dist3(bySystem.pos['m:store'].position, bySystem.pos['m:ledger'].position) <
          dist3(bySystem.pos['m:store'].position, bySystem.pos['m:api'].position),
    'Arranged by system, modules of one system sit together and apart from the other systems');
check(bySystem.out.model.anatomy.regions.length === 4 &&
      bySystem.out.model.anatomy.regions.every(r => r.kind === 'system' && r.name && r.moduleIds.length > 0),
    'Each system cluster is a named region');
const byEvents = arrangedPositions('events');
check(nothingOverlaps(byEvents.pos) &&
      dist3(byEvents.pos['m:orders'].position, byEvents.pos['m:risk'].position) <
          dist3(byEvents.pos['m:orders'].position, byEvents.pos['m:api'].position),
    'Arranged by events, modules that exchange messages sit closer than modules that do not');
const byStatic = arrangedPositions('static');
const byRuntime = arrangedPositions('runtime');
check(nothingOverlaps(byStatic.pos) && nothingOverlaps(byRuntime.pos) &&
      dist3(byRuntime.pos['m:orders'].position, byRuntime.pos['m:store'].position) <
          dist3(byRuntime.pos['m:orders'].position, byRuntime.pos['m:types'].position),
    'Arranged by runtime calls, a module sits nearer to what it calls than to what it only imports');
const movedBus = byEvents.out.model.anatomy.messageBuses[0].position;
check(Number.isFinite(movedBus.x) && tradingModel.modules.every(m =>
          dist3(movedBus, byEvents.pos[m.id].position) >= byEvents.pos[m.id].radius + O.busRadius(1)),
    'A message bus follows its modules to a free place of the new arrangement');
check(tradingLayout.modulePositions['m:orders'].position.x === 0 && tradingModel.anatomy.regions === undefined,
    'Arranging returns a new model and layout and leaves the ones it was given untouched');

// Layers of the new systems.
const typesOnly = O.evaluateLayerVisibility(tradingModel, 'types');
check(typesOnly.moduleActive['m:types'] === true && typesOnly.moduleActive['m:store'] === false &&
      O.normalizeLayerId('connective') === 'types' && O.normalizeLayerId('immune') === 'security' && O.normalizeLayerId('respiratory') === 'external',
    'Types, security and adapter systems have layers of their own');
const busMembersT = O.busMembers(tradingModel.anatomy.messageBuses[0]);
check(busMembersT.find(m => m.moduleId === 'm:orders').publishes === 1 && busMembersT.find(m => m.moduleId === 'm:risk').subscribes === 1,
    'A bus lists who publishes and who subscribes');

// Atlas cells own functions. A file, a site and an observed occurrence each have their own counting key.
const atlas = structuredClone(tradingModel);
for (const f of atlas.files) {
    f.isParsed = f.id !== 'f:types';
    f.precision = f.isParsed ? 'filesAndFunctions' : 'filesOnly';
}
for (const fn of atlas.functions) {
    fn.filePath = atlas.files.find(f => f.id === fn.fileId).filePath;
    fn.sourceLocation = { filePath: fn.filePath, line: 10, endLine: 16 };
}
const mainPath = 'services/risk/check.go', ledgerPath = 'services/risk/ledger/book.go';
const listener = atlas.functions.find(fn => fn.id === 'fn:onOrder');
const writer = atlas.functions.find(fn => fn.id === 'fn:record');
listener.directCalls = [{ expression: 'ledger.RecordExposure(string(msg.Data))', use: 'stringFromData',
    functionId: writer.id, source: { filePath: mainPath, line: 12 } }];
writer.mutations = [{ name: 'exposure', expression: 'exposure[id]++', declaration: { filePath: ledgerPath, line: 3 },
    source: { filePath: ledgerPath, line: 12 } }];
writer.isPublicInterface = true;
const atlasBus = atlas.anatomy.messageBuses[0], atlasTopic = atlasBus.subjects[0];
atlasTopic.subscribers[0].code = { callback: listener.name, handlerId: listener.id, calls: listener.directCalls };
const resultSite = { ...atlasTopic.subscribers[0], role: 'publish', line: 15, code: { payload: 'msg.Data' } };
atlasBus.subjects.push({ id: 'approved', subject: 'risk.approved', publishers: [resultSite], subscribers: [] });
atlasBus.subjects.push({ id: 'status', subject: 'risk.status', publishers: [{ ...resultSite, role: 'request', line: 16 }], subscribers: [] });
const riskGroup = atlas.anatomy.organGroups.find(g => g.name === 'risk');
const anatomyOf = (m, g) => O.atlasAnatomy(m, O.indexModel(m), g);
const interior = anatomyOf(atlas, riskGroup);
const handlerCell = interior.cells.find(c => c.name === listener.name);
check(handlerCell.files.length === 2 && handlerCell.functions.length === 2 && handlerCell.home === riskGroup.id &&
    handlerCell.triggers.some(t => t.name === 'Registration') && handlerCell.roles.some(r => r.name === 'Public method'),
    'A handler, its registration and a called state writer form one behavioral cell across files');
check(new Set(handlerCell.roles.map(r => r.direction).filter(Boolean)).size === 3 &&
    handlerCell.roles.some(r => r.direction === 'bidirectional' && r.site.line === 16),
    'Inbound, outbound and request/reply sites stay individually selectable');
const outputRoles = handlerCell.roles.filter(r => r.site.line === 15);
check(outputRoles.length === 2 && outputRoles[0].id !== outputRoles[1].id && outputRoles[0].sourceId === outputRoles[1].sourceId &&
    outputRoles[0].facts.some(f => f.precision === 'unresolved'), 'Two roles share an expression with an unresolved other end');
const job = handlerCell.jobs[0];
check(job.name === 'Update exposure' && job.steps[0].fn.id === listener.id && job.fn.id === writer.id &&
    job.facts.some(f => f.origin === 'Heuristic') && job.change.source.line === 12,
    'A suggested job exposes its reason, transformations, call and mutation');
check(interior.proposals.some(p => p.title === 'Merge candidate' && p.before.length === 2 && p.after.length === 1 && p.reason),
    'A cross-package state update can propose one result with the previous and suggested members');
const renamed = anatomyOf(atlas, { ...riskGroup, name: 'Safeguards' });
check(renamed.cells.map(c => c.id).join() === interior.cells.map(c => c.id).join() &&
    renamed.roles.map(r => r.sourceId).join() === interior.roles.map(r => r.sourceId).join(), 'Display names do not define home or source identity');
const split = structuredClone(atlas);
const otherFn = { ...structuredClone(writer), id: 'fn:other', name: 'Stock', qualifiedName: 'Stock',
    moduleId: listener.moduleId, fileId: listener.fileId, filePath: mainPath, sourceLocation: { filePath: mainPath, line: 22, endLine: 30 },
    mutations: [{ name: 'stock', expression: 'stock[id]++', declaration: { filePath: mainPath, line: 2 }, source: { filePath: mainPath, line: 23 } }] };
split.functions.push(otherFn);
split.anatomy.messageBuses[0].subjects.push({ id: 'stock', subject: 'stock.changed', subscribers: [],
    publishers: [{ ...resultSite, line: 24, functionId: otherFn.id }] });
check(anatomyOf(split, riskGroup).proposals.some(p => p.title === 'Split candidate' && p.before.length === 1 &&
    p.after.some(x => x.includes('Stock')) && p.after.some(x => x.includes(listener.name)) && p.reason),
    'Independent entries, state and outputs can suggest a split, retaining the shared source path');
const ambiguous = structuredClone(atlas);
ambiguous.anatomy.messageBuses[0].subjects[0].subscribers[0].code = { callback: 'handle',
    handlerCandidateIds: ['fn:onOrder', 'fn:record'] };
const possible = anatomyOf(ambiguous, riskGroup).roles.find(r => r.name === 'Registration');
check(possible.facts.some(f => f.precision === 'ambiguous') &&
    [mainPath, ledgerPath].every(path => possible.facts.some(f => f.precision === 'function' && f.filePath === path)),
    'Ambiguity keeps both declarations available without choosing a handler');
const layersGroup = { id: 'layers', name: 'X', moduleIds: ['m:risk', 'm:ledger'], paths: ['Models/X', 'Views/X'] };
const layersModel = structuredClone(atlas);
layersGroup.moduleIds.forEach((id, i) => { layersModel.modules.find(m => m.id === id).modulePath = layersGroup.paths[i]; });
const contributions = anatomyOf(layersModel, layersGroup);
check(layersGroup.paths.every((path, i) => contributions.evidence.some(f => f.moduleId === layersGroup.moduleIds[i] && f.label.includes(path))) &&
    contributions.evidence.some(f => f.label.includes('exposure')), 'Each mirrored path explains its module and the state behind the responsibility');

const metricMap = (m, group, vis, recording) => Object.fromEntries(O.atlasCounts(m, group?.id, vis, recording).map(x => [x.name, x]));
const totals = metricMap(atlas);
check(totals.Files.total === 7 && totals.Lines.total === 840 && totals.Functions.total === 5 && totals.Functions.unknown &&
    totals['Files with limited analysis'].rows[0].id === 'f:types', 'Count each source once and identify the unparsed file');
const riskMetrics = metricMap(atlas, riskGroup);
check(riskMetrics.Files.total === 2 && riskMetrics.Lines.total === 240 && riskMetrics['Inbound dependencies'].total === 1 &&
    riskMetrics['Outbound dependencies'].total === 0, 'Only owned files contribute size and internal dependencies do not count as neighbors');
const ordersMetrics = metricMap(atlas, atlas.anatomy.organGroups[1]);
check(ordersMetrics['Outbound dependencies'].total === 2 && ordersMetrics['Outbound dependencies'].rows.find(r => r.id === 'organ:pkg')
    .facts.some(f => f.moduleId === 'm:types') && ordersMetrics['Boundary contracts'].rows.every(r => !r.title.includes('types')),
    'Two shared references to a neighbor yield a single dependency and no type-only contract');
for (let i = 1; i < 10; ++i) {
    atlasTopic.publishers.push({ ...atlasTopic.publishers[0], line: 31 + i });
    atlasBus.deliveries.push({ ...atlasBus.deliveries[0], sourceLine: 31 + i });
}
const repeated = metricMap(atlas, riskGroup);
check(repeated['Event consumers'].total === 1 && repeated['Inbound dependencies'].total === 1 &&
    repeated['Event consumers'].rows[0].facts.some(f => f.line === 40), 'Ten sends have one consumer and all the source sites');
const focusMetrics = metricMap(atlas, null, O.evaluateFocusVisibility(atlas, tAll, nameSearch.focus));
check(focusMetrics.Functions.visible === 1 && focusMetrics.Functions.total === 5 && focusMetrics.Lines.visible === 120 &&
    focusMetrics.Files.total === 7, 'Active visibility and the snapshot total use the same participant lists');
const singleRun = { snapshotId: atlas.snapshotId, spans: [{ spanKey: 'a', resolution: { moduleId: 'm:risk', source: 'projectServiceOnly',
    status: 'mapped', precision: 'module' }, events: [{ kind: 'messageReceive', offsetMs: 5 }, { kind: 'exception' }] }] };
const traffic = metricMap(atlas, riskGroup, null, singleRun)['Recorded message events'];
check(traffic.total === 1 && traffic.rows[0].facts.map(f => f.origin).join() === 'Recorded observation,Project rule' &&
    metricMap({ ...atlas, snapshotId: 'other' }, riskGroup, null, singleRun)['Recorded message events'].unknown,
    'Observation and mapping rule are separate and recordings on other snapshots never count as traffic');
check(Object.values(repeated).every(m => m.total === m.rows.reduce((n, row) => n + row.weight, 0) &&
    m.rows.every(row => row.facts.length > 0)), 'Each counter reconciles with its inspectable participants');

const sharing = structuredClone(atlas);
const helper = { ...structuredClone(listener), id: 'fn:log', name: 'Log', qualifiedName: 'Log',
    directCalls: [], sourceLocation: { filePath: mainPath, line: 41, endLine: 44 } };
const logCall = { functionId: helper.id, source: { filePath: mainPath, line: 36 }, expression: 'Log()' };
sharing.functions.find(f => f.id === listener.id).directCalls.push(logCall);
sharing.functions.push(helper, { ...helper, id: 'fn:audit', name: 'Audit', qualifiedName: 'Audit', directCalls: [logCall],
    sourceLocation: { filePath: mainPath, line: 35, endLine: 39 } });
const sharedCells = anatomyOf(sharing, riskGroup).cells;
check(sharedCells.filter(c => c.functions.some(f => f.id === helper.id)).length === 1 &&
    !sharedCells.find(c => c.name === listener.name).functions.some(f => f.id === 'fn:audit' || f.id === helper.id),
    'Calling a common helper gives it one home without joining the callers');
const api = structuredClone(atlas);
const submission = api.functions.find(f => f.id === 'fn:submit');
submission.directCalls = Array.from({ length: 10 }, (_, i) => ({ expression: 'store.SaveOrder(order)', functionId: 'fn:save',
    source: { filePath: submission.filePath, line: 60 + i } }));
const directCounts = metricMap(api, api.anatomy.organGroups[1]);
const neighbor = directCounts['Outbound dependencies'].rows.find(r => r.id === 'organ:pkg');
check(directCounts['Outbound dependencies'].total === 2 &&
    new Set(neighbor.facts.filter(f => f.label === 'store.SaveOrder(order)').map(f => f.line)).size === 10 &&
    directCounts['Boundary contracts'].rows.filter(r => r.title.includes('SaveOrder')).length === 1,
    'Ten direct calls to the same method retain all ten lines, one contract and one neighbor');
const schemaPath = 'pkg/types/order.go';
api.anatomy.messageBuses[0].subjects[0].publishers[0].code = {
    subjectDefinition: { filePath: schemaPath, line: 3 },
    projection: { type: 'Order', declaration: { filePath: schemaPath, line: 4 }, sentField: 'ID',
        fields: [{ name: 'ID', type: 'string', source: { filePath: schemaPath, line: 5 } },
            { name: 'Cents', type: 'int64', source: { filePath: schemaPath, line: 6 } }] }
};
const sharedSchema = anatomyOf(api, api.anatomy.organGroups[3]);
check(sharedSchema.files.filter(file => file.filePath === schemaPath).length === 1 &&
    ['Sent field', 'Omitted field', 'Input type', 'Subject definition'].every(name =>
        sharedSchema.roles.some(r => r.name === name && r.site.filePath === schemaPath)),
    'A declaration file links back to all assigned roles, including fields that never cross the boundary');
const fileOnly = anatomyOf(atlas, atlas.anatomy.organGroups[3]).roles.find(r => r.name === 'File');
check(fileOnly.site.precision === 'file' && !fileOnly.site.line && fileOnly.site.filePath === schemaPath &&
    interior.roles.some(r => r.site.precision === 'module' && !r.site.filePath),
    'File and module evidence cannot invent a line or a declaration');
const fileObs = O.observation({ spanKey: 'r', resolution: { status: 'mapped', precision: 'file', fileId: 'f:types', line: 1 } }, tIdx);
check(fileObs[1].precision === 'file' && !fileObs[1].line, 'An imprecise recording does not promote a file to a precise line');

// The editor receives the resolver's preview without modifying the current model.
const curated = structuredClone(atlas);
const [, nextOrders, nextRisk] = curated.anatomy.organGroups;
nextOrders.moduleIds.push('m:ledger');
nextOrders.projectDefined = true;
nextRisk.moduleIds = ['m:risk'];
nextRisk.projectDefined = true;
curated.anatomy.organs['m:ledger'].groupId = nextOrders.id;
curated.boundaries = { assignedMembers: ['m:ledger'], document: { rules: [{ members: ['m:ledger'], target: nextOrders.id }] },
    inferredHomes: { 'm:ledger': 'risk', 'm:risk': 'risk', 'm:orders': 'orders' }, reviews: [] };
const changes = O.boundaryImpact(atlas, curated.anatomy.organGroups);
check(changes.members.length === 2 && changes.connections.some(row =>
    row.title.includes('RecordExposure') && row.before === 'Internal · risk' && row.after === 'risk → orders'),
    'Moving a member previews both memberships and the named internal call becoming a crossing');
check(riskGroup.moduleIds.length === 2 && O.boundaryOrigin(riskGroup) === 'Inferred', 'Preview preserves the current map');
const updatedRisk = anatomyOf(curated, nextRisk), updatedOrders = anatomyOf(curated, nextOrders);
check(!updatedRisk.files.some(f => f.filePath === ledgerPath) && updatedOrders.files.filter(f => f.filePath === ledgerPath).length === 1 &&
    updatedOrders.evidence.some(site => site.moduleId === 'm:ledger' && site.origin === 'Project rule'),
    'The file moves to exactly one list and discloses its rule');
check(updatedRisk.ports.some(p => p.direction === 'outbound' && p.title.includes('orders')) &&
    updatedOrders.ports.some(p => p.direction === 'inbound' && p.title.includes('risk')) &&
    !updatedRisk.links.some(link => link.id === 'v:risk-ledger'), 'Former internal vessel is on the two updated membranes');
check(metricMap(curated, nextOrders).Files.total === 3 && metricMap(curated, nextRisk).Files.total === 1 &&
    metricMap(curated, nextRisk)['Outbound dependencies'].rows.some(row => row.id === nextOrders.id),
    'Counts disclose the same files and new peer');
const afterMap = O.arrangeLayout(curated, tradingLayout, 'organs').model.anatomy.regions;
check(afterMap.find(r => r.id === nextOrders.id).moduleIds.includes('m:ledger') &&
    afterMap.find(r => r.id === nextOrders.id).origin === 'Project-defined' &&
    afterMap.find(r => r.id === 'organ:pkg').origin === 'Inferred', 'Map regions have new homes and per-organ provenance');
const storedRun = { snapshotId: atlas.snapshotId, spans: [
    { spanKey: 'a', spanId: '1', traceId: 't', resolution: { status: 'mapped', moduleId: 'm:risk' } },
    { spanKey: 'b', spanId: '2', traceId: 't', parentSpanId: '1', resolution: { status: 'mapped', moduleId: 'm:ledger' } },
    { spanKey: 'c', spanId: '3', traceId: 't', parentSpanId: '2', resolution: { status: 'unmapped' } }
] };
check(O.recordedBoundaries(atlas, storedRun).get('b') === 'Internal · risk (Inferred)' &&
    O.recordedBoundaries(curated, storedRun).get('b') === 'Crossing · risk (Project-defined) → orders (Project-defined)',
    'Recorded call classification comes only from the bound group identities');
check(O.recordedBoundaries(atlas, storedRun).get('c').includes('Unresolved') &&
    !O.recordedBoundaries(atlas, { ...storedRun, snapshotId: 'different' }).size,
    'No classification for absent endpoints or a different snapshot');
const fused = structuredClone(curated.anatomy.organGroups);
fused[1].moduleIds.push(...fused.splice(2, 1)[0].moduleIds);
check(O.boundaryImpact(curated, fused).connections.some(row =>
    row.title.includes('orders.created') && row.after === 'Internal · orders'), 'A merge previews a matched message becoming internal');

// Stable participation, bundles and typed edges are independent of the layout and timeline.
const shop = structuredClone(atlas);
const ship = { filePath: 'services/orders/submit.go', line: 12 };
const incoming = { filePath: mainPath, line: 2 };
const schema = { filePath: 'pkg/types/order.go', line: 3 };
shop.anatomy.sites = {
    ports: [
        { mechanism: 'HTTP', operation: 'POST', direction: 'outbound', source: ship, destination: '/stock', inputType: 'Reserve' },
        { mechanism: 'HTTP', operation: 'POST', direction: 'inbound', source: incoming, destination: '/stock', handler: listener.name },
        { mechanism: 'HTTP', operation: 'GET', direction: 'inbound', source: { ...incoming, line: 3 }, destination: '/stock' },
        { mechanism: 'Bridge', operation: 'Send', direction: 'outbound', source: { ...ship, line: 13 }, destination: 'send' },
        { mechanism: 'Bridge', operation: 'Register', direction: 'inbound', source: { ...incoming, line: 4 }, destination: 'send' },
        { mechanism: 'NATS', operation: 'Open bus connection', direction: 'provider', source: { ...ship, line: 20 } }
    ],
    declarations: [
        { name: 'Reserve', kind: 'interface', source: schema, members: [], uses: [
            { role: 'Signature', source: { ...ship, line: 10 } }, { role: 'Signature', source: listener.sourceLocation }] },
        { name: 'Local', kind: 'struct', isPrivate: true, source: { ...ship, line: 2 }, members: [],
            uses: [{ role: 'References', source: { ...ship, line: 6 } }] },
        { name: 'Mention', kind: 'struct', source: { ...schema, line: 4 }, members: [],
            uses: [{ role: 'References', source: { ...ship, line: 9 } }] }
    ]
};
const shopBefore = JSON.stringify(shop);
const systems = O.systemIndex(shop);
{
    const before = structuredClone(shop);
    const submit = before.functions.find(f => f.id === 'fn:submit');
    const sibling = { ...submit, name: 'Audit', qualifiedName: 'Audit', id: 'fn:audit',
        sourceLocation: { ...ship, line: 40, endLine: 43 } };
    before.functions.push(sibling);
    sibling.directCalls = [{ expression: 'submit()', functionId: submit.id, source: { ...ship, line: 41 } }];
    before.modules.find(m => m.id === submit.moduleId).entryPoints = [
        { id: 'ep:submit', name: submit.name, kind: 'handler', filePath: ship.filePath, line: 10, functionId: submit.id },
        { id: 'ep:script', name: '__main__', kind: 'programEntry', filePath: 'services/orders/format.go', line: 1 }];
    const moved = structuredClone(before);
    const [, orders, risk] = moved.anatomy.organGroups;
    orders.projectDefined = risk.projectDefined = true;
    risk.functionIds = [submit.id];
    moved.boundaries = { inferredHomes: {}, assignedMembers: [submit.id], reviews: [] };
    const preview = O.boundaryImpact(before, moved.anatomy.organGroups);
    check(preview.members.length === 2 && preview.members.every(row => (row.before + row.after).includes(submit.name)) &&
        preview.connections.some(row => row.title.includes('Audit') && row.after === 'orders → risk') &&
        preview.connections.some(row => row.title.includes('POST /stock') && row.after === 'Internal · risk'),
        'Moving only SubmitOrder previews a same-module call and indexed HTTP crossing');
    const from = anatomyOf(moved, orders), to = anatomyOf(moved, risk);
    const hasFn = (detail, id) => detail.cells.some(cell => cell.functions.some(f => f.id === id));
    check(hasFn(from, sibling.id) && !hasFn(from, submit.id) && hasFn(to, submit.id) && !hasFn(to, sibling.id) &&
        from.ports.some(p => p.direction === 'outbound' && p.title.includes('Audit')) &&
        to.ports.some(p => p.direction === 'inbound' && p.title.includes('Audit')) &&
        to.ports.some(p => p.title.includes('orders.created') && p.direction === 'outbound'),
        'Two cells from the same file have separate homes and ports');
    const entryIds = detail => detail.entries.map(ep => ep.id).join();
    const entryPorts = detail => detail.ports.filter(p => p.target.kind === 'entryPoint').map(p => p.target.id).join();
    const home = anatomyOf(before, before.anatomy.organGroups[1]);
    check(entryIds(to) === 'ep:submit' && entryPorts(to) === 'ep:submit' &&
        entryIds(from) === 'ep:script' && entryPorts(from) === 'ep:script' &&
        entryIds(home) === 'ep:submit,ep:script' && entryIds(anatomyOf(before, before.anatomy.organGroups[2])) === '',
        'An entry point follows its pinned cell, a module-precision one stays, and the earlier snapshot keeps both in orders');
    const groupMetrics = [orders, risk].map(g => metricMap(moved, g));
    check(!groupMetrics[0].Functions.rows.some(r => r.id === submit.id) &&
        groupMetrics[1].Functions.rows.some(r => r.id === submit.id) &&
        groupMetrics[0].Lines.total === 233 && groupMetrics[1].Lines.total === 247 &&
        metricMap(moved).Lines.total === metricMap(before).Lines.total,
        'Only the seven source lines of the pinned function change ownership');
    const arranged = O.arrangeLayout(moved, tradingLayout, 'organs');
    check(arranged.layout.functionPositions[submit.id].position.x > 18 && !tradingLayout.functionPositions[submit.id] &&
        O.systemIndex(moved).rows.find(e => e.label === 'POST /stock' && e.layer === 'transport').points[0].home.id === risk.id,
        'The function marker and transport participant both move without changing the original layout');
    const record = { snapshotId: moved.snapshotId, spans: [sibling, submit].map((fn, i) => ({
        traceId: 't', spanId: String(i), spanKey: 't:' + i, parentSpanId: i ? '0' : null,
        resolution: { status: 'mapped', moduleId: fn.moduleId, functionId: fn.id, fileId: fn.fileId }
    })) };
    check(O.recordedBoundaries(before, record).get('t:1').startsWith('Internal · orders') &&
        O.recordedBoundaries(moved, record).get('t:1').startsWith('Crossing · orders'),
        'Recordings resolve the same pair of cells with their own frozen function homes');
    const attempts = [{ id: 'other', source: ship }, { id: 'first', entryId: 'send', source: ship },
        { id: 'retry', entryId: 'send', source: ship }];
    check(O.mapOccurrences(attempts, { kind: 'systemSite', id: 'send', item: { site: ship } })
        .map(row => row.id).join() === 'first,retry' &&
        O.mapOccurrences(attempts, { kind: 'span', id: 'retry' })[0].id === 'retry',
        'A shared port offers each occurrence, while a selected retry keeps its identity');
}
check(systems.views.length === 6 && systems.views[0].roles.has('Provider') && systems.views[0].roles.has('Sender') &&
    systems.views[0].gaps.length > 0, 'System index distinguishes infrastructure, use sites and gaps');
const http = systems.rows.find(e => e.layer === 'transport' && e.label === 'POST /stock');
check(http.points.length === 3 && http.points[2].source.filePath === mainPath &&
    http.points.every(p => ![4, 13].includes(p.source.line)), 'A matched HTTP operation keeps its handler and excludes bridge ports');
check(systems.rows.find(e => e.label === 'GET /stock').gap.includes('Sender'), 'Same path with a different method stays unmatched');
const contract = http.joints[0];
const portChanges = O.boundaryImpact(shop, fused).connections;
check(['HTTP · POST /stock', 'Bridge · send'].every(label => portChanges.some(change =>
    change.title.includes(label) && change.before === 'orders → risk' && change.after === 'Internal · orders')),
    'Boundary previews include indexed HTTP and bridge routes that become internal');
for (const group of [null, ...shop.anatomy.organGroups.slice(1, 4)]) {
    const joints = metricMap(shop, group)['Boundary contracts'].rows.filter(row => row.title.endsWith('· Reserve'));
    check(joints.length === 1 && [schema, ship, incoming].every(site =>
        joints[0].facts.some(f => f.filePath === site.filePath && f.line === site.line)),
        'Reserve counts once and discloses definition and participants in ' + (group?.name || 'the repository'));
}
check(contract.routes[0] === http && contract.points[0].source.filePath === schema.filePath &&
    systems.bySite.get(O.siteKey(ship)).some(p => p.entry === contract), 'Typed intersection connects the HTTP expression to the shared definition');
check(systems.locals.length === 2 && !systems.rows.some(e => ['Local','Mention'].includes(e.label)),
    'Neither a private shape nor an ordinary reference produces a joint');
const privateArgument = structuredClone(shop);
privateArgument.anatomy.sites.ports = [];
privateArgument.anatomy.sites.declarations[0].uses.length = 1;
check(!O.systemIndex(privateArgument).rows.some(e => e.layer === 'contracts' && e.label === 'Reserve'),
    'A type named in a private helper signature needs boundary evidence before it becomes a joint');
const layersOn = new Set(['transport', 'contracts']);
const projected = O.systemBundles(systems, layersOn, contract);
const marked = projected.filter(b => b.emphasis);
check(marked.length === 2 && marked.every(b => b.from === 'm:orders' && b.to === 'm:risk') &&
    new Set(marked.map(b => b.layer)).size === 2, 'Both selections occupy the same directed segment');
const focused = O.systemBundles(systems, layersOn, http, { 'm:orders': true });
check(focused.some(b => b.emphasis && b.hidden === 'risk' && b.to === null), 'An edge names a hidden continuation');
layersOn.delete('contracts');
check(O.systemBundles(systems, layersOn, http).filter(b => b.emphasis).length === 1 &&
    JSON.stringify(shop) === shopBefore, 'Removing Contracts preserves the selected transport and leaves anatomy and execution unchanged');
check(O.deliveryRule({ technology: 'nats' }, { code: { queueGroup: 'workers' } }).includes('one eligible') &&
    O.deliveryRule({ technology: 'kafka' }, {}).includes('unknown'), 'Competing members and unknown routing are distinct');
const branches = O.systemBundles(systems, layersOn, null);
check(branches.some(b => b.entries.length > 1 && b.entries.every(e => e.points.length)),
    'An aggregate retains each individual route and its ports');
const shopCell = anatomyOf(shop, shop.anatomy.organGroups.find(g => g.name === 'orders'));
check(shopCell.cells.some(c => c.roles.some(r => r.name === 'Local type · References' && r.label === 'Local')),
    'Local type references remain selectable at cell scale');
// Rebuild selected cards against the current snapshot, never the old object or a name match.
const historicalShop = structuredClone(shop);
historicalShop.snapshotId = 'earlier';
historicalShop.functions.find(f => f.id === 'fn:submit').sourceLocation.line = 41;
const rebind = (address, model = historicalShop) => O.resolveSelection(model, O.indexModel(model), address);
const goTo = (kind, item, organId) => O.selectionAddress({ kind, id: item.id, item, organId });
const orderHome = shop.anatomy.organGroups.find(g => g.name === 'orders');
const submitAddress = goTo('function', shop.functions.find(fn => fn.id === 'fn:submit'), orderHome.id);
check(rebind(submitAddress).item.sourceLocation.line === 41, 'The same function ID gets the new source line');
const unrelated = structuredClone(historicalShop);
Object.assign(unrelated.functions.find(fn => fn.id === 'fn:submit'), { id: 'fn:other', moduleId: 'm:risk' });
check(!rebind(submitAddress, unrelated), 'A function with the same name in another organ cannot take over selection');
for (const [kind, item] of [['organ', orderHome], ['atlasCell', shopCell.cells[0]], ['atlasRole', shopCell.roles[0]],
    ['organPort', shopCell.ports[0]], ['systemView', systems.views[0]], ['systemSite', contract],
    ['systemBundle', branches.find(b => b.entries.length > 1)]]) {
    const next = rebind(goTo(kind, item, orderHome.id), { ...structuredClone(shop), snapshotId: 'earlier' });
    check(next?.item !== item && next?.item.id === item.id, kind + ' selection is recovered by ID from a new model');
}
const scopedShop = O.filterModelByFolder(shop, null, 'services/risk').model;
check(!rebind(goTo('organPort', shopCell.ports[0], orderHome.id), scopedShop) && !rebind(submitAddress, scopedShop),
    'No stale port or function address after folder filtering');
const selectedPublication = O.messageRoute(atlasBus, atlasTopic, atlasTopic.publishers[0], O.indexModel(shop));
const routeAddress = goTo('messageRoute', selectedPublication, orderHome.id);
check(rebind(routeAddress)?.item.sender !== selectedPublication.sender && !rebind(routeAddress, scopedShop),
    'A route needs the bus, subject and exact publisher');
const reverseFocus = O.systemBundles(systems, layersOn, http, { 'm:risk': true });
check(reverseFocus.some(b => b.emphasis && b.hidden === 'orders' && b.from === null && b.to === 'm:risk'),
    'A hidden incoming continuation retains its origin and direction');
const multiRequest = structuredClone(shop);
multiRequest.anatomy.sites.ports.push(
    { mechanism: 'HTTP', operation: 'GET', direction: 'outbound', source: { ...ship, line: 14 }, destination: '/other' },
    { mechanism: 'HTTP', operation: 'Read response', direction: 'response', source: { ...ship, line: 15 } },
    { mechanism: 'HTTP', operation: 'Encode JSON response', direction: 'response', source: { ...incoming, line: 13 } }
);
const requests = O.systemIndex(multiRequest).rows.filter(e => e.layer === 'transport' && e.mechanism === 'HTTP');
check(requests.find(e => e.label === 'POST /stock').reply[0]?.source.filePath === mainPath &&
    !requests.some(e => e.reply.some(r => r.operation === 'Read response')),
    'Two client requests cannot claim the same response read. The registered handler retains its write');
const unanswered = structuredClone(shop);
unanswered.anatomy.messageBuses[0].deliveries = [];
const unmatched = O.systemIndex(unanswered).rows.filter(r => r.bus);
check(unmatched.every(r => r.layer === 'transport' && (!r.sender || !r.site)) &&
    unmatched.some(r => r.gap === 'No known subscriber') && unmatched.some(r => r.gap === 'No known publisher'),
    'One-sided subjects keep both ports without inventing a joint or delivery');

// Executable paths and row-version evidence in the editor's actual projections.
const parallelGraph = {
    nodes: ['start','left','right','join'].map((id,i) => ({ id, title:id,
        kind: ['fork','action','action','join'][i], explanation: 'Wait for both',
        sources: [{ path: mainPath, line: i + 1, endLine: i + 1 }] })),
    edges: ['left','right'].flatMap(id => [
        { id, from: 'start', to: id, kind: 'parallel', label: 'Fork', sources: [{ path: mainPath, line: 1 }] },
        { id: id + '-end', from: id, to: 'join', kind: 'next', label: id + ' completed', sources: [{ path: mainPath, line: 4 }] }
    ])
};
parallelGraph.edges.push({ id:'again', from:'join', to:'start', kind:'return', label:'Retry', sources:[{ path:mainPath, line:5 }] });
const actions = O.processActions(parallelGraph);
check(new Set(actions.filter(a => a.kind === 'action').map(a => a.lane)).size === 2 &&
    actions.filter(a => a.kind === 'action').every(a => a.lane === a.label), 'Parallel process lanes retain their own identity through a task');
check(actions.some(a => a.kind === 'Join' && a.basis.includes('left completed') && a.basis.includes('right completed')) &&
    actions.some(a => a.kind === 'Return / repeat'), 'The process join cites both incoming edges and an explicit retry stays repeatable');
parallelGraph.edges[3].sources = [];
check(!O.processActions(parallelGraph).some(a => a.kind === 'Join'), 'Missing transition evidence cannot order branches');
const shared = structuredClone(shop);
const relation = { kind: 'Database', name: 'sales.orders', declarations: [ship], accesses: [
    { role: 'Write', operation: 'INSERT', source: { ...ship, line: 21 }, key: 'order_id=42' },
    { role: 'Read', operation: 'SELECT', source: { ...incoming, line: 22 }, key: 'order_id=42', functionId: listener.id },
    { role: 'Read', operation: 'SELECT', source: { ...incoming, line: 23 }, key: 'order_id=17', functionId: listener.id }
]};
shared.anatomy.sites.behavior = { resources: [relation], triggers: [
    { kind: 'Timer', label: 'setInterval', source: incoming, target: listener.id }
]};
const execution = O.systemIndex(shared);
const read42 = execution.rows.find(e => e.access?.role === 'Read' && e.access.key.endsWith('42'));
const storageLinks = O.systemBundles(execution, new Set(['state']), { ...read42, back: ['handler'] });
check(read42.resource.entries.length === 3 && read42.points[0].role === 'Resource' &&
    read42.resource.declaration.home.name === 'orders' && execution.triggers.get(listener.id)[0].mechanism === 'Timer' &&
    storageLinks.some(b => b.emphasis && b.from === 'm:orders' && b.to === 'm:risk'), 'Reads lead from owner to reader and a timer triggers the reader independently');
check(execution.paths.get(listener.id).actions.filter(a => a.entry).length === 2 &&
    !execution.paths.get(listener.id).actions.some(a => a.entry?.access.role === 'Write'),
    'The writer is not in the reader path just because they share a table');
const stateInput = { table: 'sales.orders', namespace: 'shop', role: 'Write', committed: true,
    version: 'v1', key: 'order_id=42', id: 'w1', end: 20 };
const amended = { ...stateInput, version: 'v2', id: 'w2' };
const later = { ...amended, role: 'Read', committed: false, id: 'r', origin: 'Simulated', start: 21 };
const correlate = (fields, rows = [stateInput, amended]) => O.versionLinks([...rows, { ...later, ...fields }])[0];
check(correlate({}).writer === amended && correlate({ version: 'v1' }).writer === stateInput &&
    correlate({}).reason.includes('Simulated · w2 → r'), 'A committed version identifies its own source, even when another write has the same key');
for (const fields of [{ key:'order_id=17' }, { version:'' }, { version:'unknown' }, { key:'' }, { namespace:'elsewhere' }, { table:'invoices' },
    { start:19 }, { failed:true }, { writer:'w1' }]) {
    check(!correlate(fields).writer, 'No version continuation for ' + JSON.stringify(fields));
}
check(!correlate({}, [{ ...amended, committed:false }]).writer &&
    !correlate({}, [{ ...amended, failed:true }]).writer &&
    correlate({}, [amended, { ...amended, id:'other' }]).reason.includes('Ambiguous'),
    'Uncommitted, failed or ambiguous writes stay unresolved');
const capture = (access, spanKey, version) => ({
    spanKey, codeLineNumber: access.source.line, resolution: { status:'mapped', filePath:access.source.filePath },
    startOffsetMs: access.role === 'Read' ? 10 : 0, endOffsetMs: access.role === 'Read' ? 12 : 4,
    attributes: { 'db.collection.name':relation.name, 'db.namespace':'shop', 'db.operation.name':access.operation,
        'markview.state.version':version, 'markview.state.key':access.key,
        'markview.state.committed':String(access.role === 'Write') }
});
const runRows = { snapshotId:'s', spans:relation.accesses.map((op,i) => capture(op, 'span' + i, 'version')) };
const bound = O.observedAccesses(relation, runRows, 's');
check(bound.length === 3 && O.versionLinks(bound).filter(link => link.writer).length === 1 &&
    O.versionLinks(bound)[0].reason.includes('span0 → span1') && O.observedAccesses(relation, runRows, 'other').length === 0,
    'Observed provenance comes only from the active snapshot and names both operation occurrences');
// A redacted namespace, key or version is not an identity (profile 4.6).
const mask = '[REDACTED]';
const captured = version => O.observedAccesses(relation,
    { snapshotId:'s', spans:relation.accesses.map((op, i) => capture(op, 'span' + i, version)) }, 's');
const hiddenRun = captured(mask), hiddenLinks = O.versionLinks(hiddenRun);
check(hiddenRun.map(op => op.role + ' ' + op.id).join() === 'Write span0,Read span1,Read span2' &&
    hiddenRun.every(op => op.version === mask) && hiddenLinks.length === 2 && !hiddenLinks.some(link => link.writer) &&
    hiddenLinks[0].read.id === 'span1' && hiddenLinks[0].reason === 'Version unknown · version redacted',
    'A redacted version on the write and the read of row 42 leaves two separate accesses and no continuation');
const knownLinks = O.versionLinks(captured('v2'));
check(knownLinks[0].writer?.id === 'span0' && knownLinks[0].read.id === 'span1' &&
    knownLinks[0].reason.includes('shop · sales.orders · order_id=42 · committed version v2') &&
    !knownLinks[1].writer && knownLinks[1].read.key === 'order_id=17' && knownLinks[1].reason === 'No write for this row',
    'One committed write of v2 in a known namespace continues to the read of row 42 and not to the read of row 17');
check(!correlate({ version:mask }, [{ ...amended, version:mask }]).writer &&
    correlate({}, [{ ...amended, version:mask }]).reason === 'No matching committed version',
    'A redacted writer version matches no read');
for (const field of ['namespace', 'key']) {
    const both = correlate({ [field]:mask }, [{ ...amended, [field]:mask }]);
    const writerOnly = correlate({}, [{ ...amended, [field]:mask }]);
    check(!both.writer && both.candidates === 0 && both.reason === 'Read or resource unconfirmed · ' + field + ' redacted' &&
        !writerOnly.writer && writerOnly.candidates === 0 && writerOnly.reason === 'No write for this row',
        'A redacted ' + field + ' never groups a writer with a reader');
}
const hiddenKeyRun = { snapshotId:'s', spans:relation.accesses.slice(0, 2).map((op, i) => capture(op, 'span' + i, 'v2')) };
for (const span of hiddenKeyRun.spans) span.attributes['markview.state.key'] = mask;
const hiddenKeyLink = O.versionLinks(O.observedAccesses(relation, hiddenKeyRun, 's'))[0];
check(!hiddenKeyLink.writer && hiddenKeyLink.candidates === 0 && hiddenKeyLink.reason.endsWith('key redacted'),
    'A recorded write and read with a redacted key stay unlinked and say why');
runRows.spans[1].attributes['markview.state.key'] = 'order_id=17';
runRows.spans[2].codeLineNumber = 4242;
check(!O.versionLinks(O.observedAccesses(relation, runRows, 's')).some(link => link.writer),
    'Conflicting keys and unsupported lines do not supply version evidence');

// Physical ports, local checks and evidence from one instrumented occurrence.
const ingress = structuredClone(shop);
const riskAt = line => ({ filePath: mainPath, line });
const guardSite = { kind: 'Authentication', rule: 'authenticate', condition: 'authenticate(request)',
    entry: listener.sourceLocation, source: riskAt(11), functionId: listener.id,
    rejection: { role: 'HTTP 401', source: riskAt(12) }, continuation: { role: 'fetch', source: riskAt(13) } };
ingress.anatomy.sites.checks = [guardSite];
ingress.anatomy.sites.ports.push(
    { mechanism: 'HTTP', direction: 'outbound', operation: 'GET', source: riskAt(13), destination: 'https://quotes.example', binding: 'response' },
    { mechanism: 'HTTP', direction: 'response', operation: 'Read response', source: riskAt(14), response: 'JSON · quote', binding: 'response' },
    { mechanism: 'HTTP', direction: 'outbound', operation: 'GET', source: riskAt(15), destination: 'https://other.example', binding: 'other' },
    { mechanism: 'HTTP', direction: 'response', operation: 'Encode JSON response', source: riskAt(16), response: 'JSON' }
);
ingress.anatomy.security = { controls: [{ title:'requireAuth', evidence:[riskAt(3)] }] };
const portIndex = O.systemIndex(ingress);
const exchanges = portIndex.exchange.entries;
const pricePort = exchanges.find(e => e.label === 'In · POST /stock');
const quoteExit = exchanges.find(e => e.peer === 'https://quotes.example');
const otherExit = exchanges.find(e => e.peer === 'https://other.example');
const [predicate] = pricePort.gates;
check(pricePort.boundary.participant.id === listener.id && pricePort.boundary.replies.length === 1 &&
    pricePort.boundary.replies[0].points[0].source.line === 16, 'Server response pairs with its local registered handler');
check(quoteExit.boundary.opaque && quoteExit.boundary.replies.length === 1 &&
    quoteExit.boundary.replies[0].boundary.initiator === 'risk' && quoteExit.boundary.replies[0].boundary.request === quoteExit &&
    quoteExit.boundary.replies[0].boundary.format === 'JSON · quote' && !otherExit.boundary.replies.length,
    'Only the client binding named by a response gets the reply and its local origin');
check(predicate.check.rejection.source.line === 12 && predicate.next === quoteExit && quoteExit.gates[0] === predicate &&
    !otherExit.gates && !exchanges.find(e => e.label === 'In · GET /stock').gates?.length,
    'Checks guard the precise handler and continuation, never a neighboring port');
check(portIndex.rows.filter(e => e.layer === 'protection').length === 1 &&
    portIndex.exchange.inputs.get(listener.id).includes(pricePort), 'No checks inferred from module hints, source entry retained');
const physical = O.systemBundles(portIndex, new Set(['exchange']), quoteExit);
check(physical.some(b => b.emphasis && b.from === listener.moduleId && !b.to && b.end === quoteExit.peer) &&
    physical.some(b => !b.from && b.to === listener.moduleId && b.start === quoteExit.peer),
    'Separate arrows to and from an opaque endpoint do not lead to local declarations');
check(anatomyOf(ingress, riskGroup).ports.some(port => port.target.item === pricePort) &&
    anatomyOf(ingress, riskGroup).cells.some(cell => cell.roles.some(r => r.name === 'Authentication · Check' && r.site.line === 11)),
    'Cutaway exposes the operation and check at their two distinct sites');
const guardSpan = { spanKey:'recording:1', attributes:{'markview.guard.rule':'authenticate'}, codeLineNumber:11,
    resolution:{ ...riskAt(11), status:'mapped', functionId:listener.id } };
const guardRun = {snapshotId:'snapshot', spans:[guardSpan, { ...guardSpan, spanKey:'recording:2' },
    { ...guardSpan, attributes:{} }, { ...guardSpan, codeLineNumber:10 },
    { ...guardSpan, resolution:{ ...guardSpan.resolution, functionId:'other' } },
    { ...guardSpan, attributes:{'markview.guard.rule':'authorize'} }]};
const reached = O.guardHits(portIndex, guardRun, 'snapshot');
check(reached.size === 1 && reached.get(predicate.id).length === 2 &&
    !O.guardHits(portIndex, guardRun, 'other').size, 'Only explicit matching predicate spans survive source and snapshot checks');
check(O.systemBundles(portIndex, new Set(['protection']), predicate, null, reached).every(b =>
    b.observed && b.emphasis && b.from === listener.moduleId && !b.to), 'The recorded marker belongs to the actual check');
check(execution.exchange.entries.filter(e => e.mechanism === 'Database' && e.boundary.request).length === 2,
    'SQL reads expose their return contracts independently of a particular database row');

// Two top-level callbacks have no enclosing function ID. Their brace ranges
// still give each reply and exit a unique parent.
const inlinePorts = structuredClone(ingress);
inlinePorts.anatomy.sites.ports = [
    { mechanism:'HTTP', operation:'POST', direction:'inbound', destination:'/save', source:riskAt(1), inlineHandler:true, handlerEndLine:6 },
    { mechanism:'HTTP', operation:'Send status', direction:'response', source:riskAt(3), response:'HTTP 401' },
    { mechanism:'HTTP', operation:'Encode JSON response', direction:'response', source:riskAt(5), response:'JSON · saved' },
    { mechanism:'HTTP', operation:'GET', direction:'inbound', destination:'/peek', source:riskAt(7), inlineHandler:true, handlerEndLine:9 },
    { mechanism:'HTTP', operation:'Encode JSON response', direction:'response', source:riskAt(8), response:'JSON · preview' }
];
inlinePorts.anatomy.sites.checks = [{...guardSite, functionId:null, source:riskAt(2), entry:riskAt(1),
    rejection:{role:'HTTP 401', source:riskAt(3)}, continuation:{role:'res.json', source:riskAt(5)}}];
const inlineIndex = O.systemIndex(inlinePorts);
const inboundPorts = inlineIndex.exchange.entries.filter(e => e.mechanism === 'HTTP' && e.boundary.direction === 'inbound');
check(inboundPorts.length === 2 && inboundPorts[0].boundary.replies.length === 2 &&
    inboundPorts[1].boundary.replies[0].boundary.format === 'JSON · preview' && !inboundPorts[1].gates.length,
    'Top-level inline callbacks keep separate checks and responses');
check(inboundPorts[0].boundary.path.actions[0].entry.next.points[0].source.line === 5 &&
    inboundPorts[0].gates[0].protects.includes(inboundPorts[0].boundary.replies[1]),
    'Exploring an inline receptor leads to its check and source-supported continuation');
const aConnection = exchanges.find(e => e.boundary.operation === 'Open bus connection');
const logicalHub = aConnection?.boundary.hub;
check(aConnection?.peer.includes('External broker') && logicalHub?.id === ingress.anatomy.messageBuses[0].id &&
    portIndex.exchange.brokers.get(logicalHub.id).includes(aConnection), 'External broker and project bus have separate identities and a connection site');
const staticOnly = structuredClone(ingress);
delete staticOnly.anatomy.sites.checks;
check(!O.systemIndex(staticOnly).rows.some(e => e.layer === 'protection'),
    'Earlier snapshots with generic module hints cannot acquire a guard marker');

const scenarioFile = { id: 'file:scenario', filePath: 'scenario.ts', moduleId: 'mod:scenario' };
const spot = line => ({ filePath: scenarioFile.filePath, line });
const scenarioFn = { id: 'fn:entry', fileId: scenarioFile.id, name: 'entry', sourceLocation: { ...spot(1), endLine: 9 } };
const workerFn = { id: 'fn:worker', fileId: scenarioFile.id, name: 'worker', sourceLocation: { ...spot(11), endLine: 13 } };
const scenarioModule = { id: scenarioFile.moduleId, name: 'Service' };
const scenarioIndex = {
    byId: new Map(), signatures: new Map(), homes: new Map(), bySite: new Map(), paths: new Map(), rows: [],
    exchange: { inputs: new Map(), callers: new Map() }
};
const scenarioIdx = {
    modulesById: new Map([[scenarioModule.id, scenarioModule]]),
    functionsById: new Map([[scenarioFn.id, scenarioFn], [workerFn.id, workerFn]]),
    functionsByFile: new Map([[scenarioFile.id, [scenarioFn, workerFn]]])
};
const scenarioModel = { snapshotId: 'commit:example', gitRevision: 'example', files: [scenarioFile], anatomy: { sites: { scenario: {
    bodies: {
        [scenarioFn.id]: [
            { kind: 'Decision', source: spot(2), expression: 'ready' },
            { kind: 'Operation', source: spot(3), expression: 'worker()', target: workerFn.id },
            { kind: 'Operation', source: spot(4), expression: 'worker()', target: workerFn.id },
            { kind: 'Else', source: spot(5) },
            { kind: 'Return', source: spot(6), expression: '0', supportedExpression: true },
            { kind: 'End', source: spot(7) },
            { kind: 'Return', source: spot(8), expression: 'receiver.work()', candidates: [workerFn.id], dynamic: true }
        ],
        [workerFn.id]: [{ kind: 'Return', source: spot(12), expression: 'true', supportedExpression: true }]
    }
} } } };
const explored = O.sourceScenario(scenarioModel, scenarioIdx, scenarioIndex,
    { fnId: scenarioFn.id, label: scenarioFn.name, source: spot(2) });
const decisionStep = explored.byId.get(explored.initial);
const alternatives = explored.children.get(decisionStep.id).map(id => explored.byId.get(id));
check(decisionStep.kind === 'Decision' && alternatives.length === 2 && alternatives.every(row => row.kind === 'Alternative') &&
    alternatives[0].lane !== alternatives[1].lane, 'Both conditional alternatives share the exact decision and have separate lanes');
const scenarioVisits = explored.rows.filter(row => row.kind === 'Entry' && row.fnId === workerFn.id);
check(scenarioVisits.length === 3 && new Set(scenarioVisits.map(row => row.id)).size === 3, 'Two calls and an eligible candidate have distinct occurrences');
const dispatchStep = explored.rows.find(row => row.kind === 'Dispatch');
check(explored.children.get(dispatchStep.id).map(id => explored.byId.get(id).kind).join() === 'Call,Gap',
    'Candidate dispatch preserves the unresolved remainder');
check(explored.rows.every(row => !row.span && !row.observed && [row.before, row.after].flat().every(v => v?.representation === undefined)),
    'Source occurrences have expressions without runtime values or spans');
check(!explored.rows.some(row => row.source.line === 8 && row.parents.includes(
    explored.rows.find(candidate => candidate.source.line === 6).id)), 'Early return cannot cause the later call');
const coarseEntry = { id: 'trigger:scenario', label: 'Local input', points: [{ source: spot(1) }],
    boundary: { direction: 'inbound', participant: scenarioFn } };
scenarioIndex.byModule = new Map([[scenarioModule.id, [{ entry: coarseEntry, point: coarseEntry.points[0] }]]]);
const coarse = O.sourceScenario(scenarioModel, scenarioIdx, scenarioIndex,
    { label: scenarioModule.name, moduleId: scenarioModule.id, precision: 'module' });
check(coarse.byId.get(coarse.initial).precision === 'module' &&
    coarse.rows.some(row => row.kind === 'Entry site' && row.entryId === coarseEntry.id) &&
    coarse.rows.some(row => row.kind === 'Decision'), 'Module precision keeps a known entry and its supported control path');
const observed = O.recordedScenario(scenarioModel, { name: 'Example', spans: [
    { spanKey: 't:p', traceId: 't', spanId: 'p', name: 'parent' },
    { spanKey: 't:a', traceId: 't', spanId: 'a', parentSpanId: 'p', name: 'worker' },
    { spanKey: 't:b', traceId: 't', spanId: 'b', parentSpanId: 'p', name: 'worker', retryOfSpanKey: 't:a', statusCode: 'error' }
] });
check(observed.byId.get('t:b').parents.join(',') === 't:p,t:a' && observed.byId.get('t:b').kind === 'Error' &&
    observed.byId.get('t:a').lane !== observed.byId.get('t:b').lane, 'Recorded relationships and sibling lane identities remain explicit');
check(O.previewValue({ representation: '' }) === '""' && O.previewValue({ representation: 0 }) === '0' &&
    O.previewValue({ status: 'empty' }) === 'Empty result' && O.previewValue({}) === 'Unavailable' &&
    O.previewValue({ status: 'error' }) === 'Error' && O.previewValue({ redacted: true, representation: 'hidden' }) === 'Redacted' &&
    O.previewValue({ representation: 'a'.repeat(400) }).length < 220, 'Value previews preserve distinct unavailable, redacted, empty and error states');

// Independently timed messages share the native event ID with the map, including
// simultaneous messages at one port. Only explicit importer links join them.
{
    const timelineRun = structuredClone(recordingB);
    const publish = timelineRun.spans[0].events[0];
    publish.occurrenceId = 'publish';
    publish.attributes = { bytes: 'NDI=', cents: '1500', id: '42', absent: '[REDACTED]', fake: 'secret', text: '', number: '0' };
    const bound = (field, status = 'captured', valueType = 'string') =>
        ({ field, scope: 'event', attribute: field, valueType, status, annotation: 'markview.payload.field.' + field });
    publish.bindings = [bound('bytes', 'captured', 'bytes'), bound('absent', 'redacted'), bound('fake', 'conflict'),
        bound('unknown', 'unavailable'), bound('text'), bound('number', 'captured', 'int64')];
    const received = timelineRun.spans.find(s => s.spanKey === 't1:s5').events[0];
    received.occurrenceId = 'consume';
    received.bindings = [{ ...bound('id'), annotation: null, mappings: [{ snapshotId: timelineRun.snapshotId,
        service: 'ledger', operation: 'LedgerCommit', direction: 'receive' }] }];
    received.attributes = { id: '42' };
    timelineRun.messageLinks[0].sendEventId = 'publish';
    timelineRun.messageLinks[0].receiveEventId = 'consume';
    const playback = O.recordedScenario({ ...scenarioModel, snapshotId: timelineRun.snapshotId }, timelineRun);
    const publication = playback.byId.get('publish'), receipt = playback.byId.get('consume');
    check(publication.offsetMs === 30 && receipt.offsetMs === 90 && receipt.parents.includes('publish') &&
        playback.children.get('publish').includes('consume') && publication.delivery[0].causalKind === 'spanLink',
        'Recorded event edges connect only the linked send and receipt at their exact offsets');
    check(playback.rows.every((r, i) => !i || r.offsetMs >= playback.rows[i-1].offsetMs) &&
        playback.rows.some(r => r.kind === 'Send' && r.outcome === 'No confirmed receive') &&
        playback.rows.some(r => r.kind === 'Receive' && r.outcome.includes('unresolved')) &&
        playback.byId.get('gap-1').gap.durationMs === 70 && playback.byId.get('t1:s6').precision === 'none',
        'Unconfirmed sends, unlinked receipts, gaps and observed unmapped operations remain separate');
    check(publication.after[0].representation === '0x34 0x32 · 2 bytes' &&
        publication.after[0].evidence[0].includes('Producer annotation') && publication.metadata.some(f => f.label === 'event.cents') &&
        receipt.before[0].representation === '42' && receipt.before[0].evidence[0].includes('Project mapping'),
        'Wire bytes, attribute origin, mapping evidence and unbound metadata are independent at either end');
    check(publication.after.slice(1).map(O.previewValue).join('|') === 'Redacted|Conflict · unavailable|Unavailable|""|0' &&
        !publication.after[2].representation, 'A conflict, missing capture, suppressed attribute, empty string and zero stay distinct');
    const early = O.evaluatePlayback(timelineRun, 60), arrived = O.evaluatePlayback(timelineRun, 90);
    check(!early.messageEvents.find(event => event.id === 'consume').active &&
        arrived.messageEvents.find(event => event.id === 'consume').active, 'A receipt marker cannot precede the recorded arrival');
    const singleScope = (precision, ids) => O.evaluatePlayback({ durationMs: 200, spans: [{
        ...timelineRun.spans[0], events: [], resolution: { status: 'mapped', precision, moduleId: 'm', ...ids }
    }] }, 1);
    check(Object.keys(singleScope('module', {}).targetHighlights).join() === 'module:m' &&
        Object.keys(singleScope('file', { fileId: 'f' }).targetHighlights).join() === 'file:f' &&
        Object.keys(singleScope('function', { fileId: 'f', functionId: 'fn' }).targetHighlights).join() === 'function:fn',
        'Playback highlights exactly the mapped scope');
    timelineRun.playbackTimestamps = [0, 1.000001, 1.000002, 10];
    check(O.nextEventTime(O.evaluatePlayback(timelineRun, 0).eventTimestamps, 1.000001) === 1.000002,
        'Next event uses the native transition list without rounding adjacent nanoseconds');
}

// Use the same syntax and site indexes as the shipping timeline. These tests
// run without DOM or a native bridge and reject any attempt to contact a peer.
function simulated(body, args = [], sites = {}, anatomy = {}, other = {}) {
    const model = { ...scenarioModel, modules: [scenarioModule], functions: [scenarioFn, workerFn],
        anatomy: { ...anatomy, sites: { ...sites, scenario: {
            bodies: { [scenarioFn.id]: body, [workerFn.id]: other.body || [] },
            arguments: { [scenarioFn.id]: args, [workerFn.id]: other.args || [] }
        } } } };
    const idx = O.indexModel(model);
    return O.simulationPlan(model, idx, O.systemIndex(model, idx), { label: 'Run', fnId: scenarioFn.id });
}
function configure(path, n, mode, raw = 'null') {
    return { ...path.fixture, choices: new Map(path.fixture.choices).set(path.controls[n].id, { mode, raw }) };
}
const tokenAt = (line, expression, kind = 'Operation', binding = undefined) => ({ kind, source: spot(line), expression, binding });
const guarded = simulated(scenarioModel.anatomy.sites.scenario.bodies[scenarioFn.id], [{ name: 'ready', type: 'boolean' }]);
const denied = guarded.run(guarded.defaults);
check(denied.rows.at(-1).after[0].representation === '0' && !denied.controls.length &&
    denied.rows[1].origin.startsWith('Derived'), 'A known input selects the supported branch without an assumption');
const paused = guarded.run({ ...guarded.defaults, input: '{"ready":true}' });
check(paused.rows.at(-1).kind === 'Gap' && paused.rows.filter(r => r.kind === 'Call').length === 2, 'Pause at unsupported dispatch');
const suppliedResult = guarded.run(configure(paused, 0, 'Modeled result', 'false'));
check(suppliedResult.rows.at(-1).after[0].representation === 'false' &&
    suppliedResult.rows.at(-2).origin.includes('assumption'), 'Modeled dispatch result continues to the return');
const opaquePlan = simulated([tokenAt(2, 'arg.private', 'Return')], [{ name: 'arg', type: 'Unknown' }]);
check(opaquePlan.run(opaquePlan.defaults).errors.has('input') &&
    opaquePlan.run({ ...opaquePlan.defaults, opaque: true, input: '{"arg":{"private":9}}' }).rows.at(-1).kind === 'Gap',
    'Explicit opaque input cannot supply a field to the evaluator');
const mixed = simulated([tokenAt(2, 'known', 'Transform', 'amount'), tokenAt(3, 'opaque.secret', 'Return')],
    [{ name: 'known', type: 'int' }, { name: 'opaque', type: 'Context' }]);
const mixedArgs = { ...mixed.defaults, input: '{"known":7,"opaque":{"secret":1}}' };
const mixedPath = mixed.run({ ...mixedArgs, opaque: true });
check(mixed.run(mixedArgs).errors.has('input') && mixedPath.rows[1].after[0].representation === '7' &&
    mixedPath.rows.at(-1).kind === 'Gap', 'Explicit opacity is scoped to unknown parameters beside a typed argument');
check(mixed.run({ ...mixedArgs, opaque: true, input: '{"known":false}' }).errors.get('input').includes('known'),
    'Opting into an opaque context never bypasses known field validation');
const arithmetic = simulated([tokenAt(2, 'units * 2', 'Transform', 'fee'), tokenAt(3, 'fee + 1', 'Return')],
    [{ name: 'units', type: 'uint8' }]);
check(arithmetic.run({ ...arithmetic.defaults, input: '{"units":4}' }).rows.at(-1).after[0].representation === '9' &&
    arithmetic.run({ ...arithmetic.defaults, input: '{"units":-1}' }).errors.get('input').includes('units'),
    'Typed scalar arguments propagate through supported assignments and arithmetic');

const previousFetch = globalThis.fetch;
let externalRequests = 0;
globalThis.fetch = () => { externalRequests++; throw new Error('Unexpected network operation'); };
try {
    const get = (line, binding) => ({ source: spot(line), mechanism: 'HTTP', direction: 'outbound',
        operation: 'GET', destination: 'https://example.invalid', binding });
    const retryPlan = simulated([tokenAt(2, 'await fetch()', 'Operation', 'first'), tokenAt(3, '(!first.ok)', 'Decision'),
        tokenAt(4, 'await fetch()', 'Operation', 'second'), tokenAt(5, 'second.status', 'Return'),
        tokenAt(6, '', 'End'), tokenAt(7, 'first.status', 'Return')], [], { ports: [get(2, 'first'), get(4, 'second')] });
    const ok = retryPlan.run(retryPlan.defaults);
    const retry = retryPlan.run(configure(ok, 0, 'HTTP 500', '{}'));
    check(ok.controls.length === 1 && retry.controls.length === 2 && retry.rows.at(-1).after[0].representation === '200',
        'Only a source retry on the failing response reaches the second call');
    const fail = retryPlan.run(configure(retry, 1, 'Timeout'));
    check(fail.rows.at(-1).kind === 'Error' && fail.rows.at(-1).label.includes('Timeout') &&
        fail.rows.filter(r => r.kind === 'Send').length === 2, 'The second attempt has independent choices');
    check(retryPlan.run(configure(fail, 0, 'HTTP 200', '{}')).rows.length === ok.rows.length &&
        retryPlan.run(configure(fail, 0, 'Network error')).rows.filter(r => r.kind === 'Send').length === 1 && !externalRequests,
        'Replacing an earlier result removes the retry. Network failures end this path without any fetch');
} finally { globalThis.fetch = previousFetch; }

const database = { kind: 'Database', name: 'orders', client: 'shop', declarations: [], accesses: [2, 3, 4].map(line => ({
    role: line === 4 ? 'Write' : 'Read', operation: line === 4 ? 'UPDATE' : 'SELECT', source: spot(line),
    functionId: scenarioFn.id, key: line === 2 ? 'id=17' : 'id=42'
})) };
const lookup = simulated([tokenAt(2, 'await shop.query()', 'Operation', 'row'), tokenAt(3, '(row === null)', 'Decision'),
    tokenAt(4, '0', 'Return'), tokenAt(5, '', 'End'), tokenAt(6, 'row.total', 'Return')], [],
    { behavior: { resources: [{ ...database, accesses: database.accesses.slice(0, 1) }] } });
const missingRow = lookup.run(configure(lookup.run(lookup.defaults), 0, 'Empty result'));
const foundRow = lookup.run(configure(missingRow, 0, 'Row', '{"total":17}'));
check(missingRow.rows.at(-1).after[0].representation === '0' && foundRow.rows.at(-1).after[0].representation === '17' &&
    foundRow.controls.length === 1, 'An assigned row or empty SQL result selects its own continuation');
const localPlan = simulated([tokenAt(2, 'shop.query()'), tokenAt(3, 'shop.query()'), tokenAt(4, 'shop.exec()'),
    tokenAt(5, 'fs.writeFileSync()'), tokenAt(6, 'child_process.spawn()')], [], {
    behavior: { resources: [database] },
    ports: [{ mechanism: 'File', source: spot(5), operation: 'fs.writeFileSync', direction: 'outbound', destination: 'File' },
        { mechanism: 'Process', source: spot(6), operation: 'spawn', direction: 'outbound', destination: 'fixture' }]
});
const emptyRead = localPlan.run(configure(localPlan.run(localPlan.defaults), 0, 'Empty result'));
const rowRead = localPlan.run(configure(emptyRead, 1, 'Row', '{"total":0}'));
check(rowRead.rows[1].after[0].status === 'empty' && rowRead.rows[2].after[0].representation === '{"total":0}' &&
    rowRead.controls.length === 5, 'SQL reads of 17 and 42 have independent empty and zero-valued results');
check(rowRead.rows.slice(3, 6).map(r => r.mechanism).join() === 'Database,File,Process' &&
    rowRead.rows.slice(3, 6).every(r => r.origin.includes('assumption')), 'SQL updates, files and processes are modeled outcomes');
check(localPlan.run(configure(rowRead, 3, 'Error')).rows.at(-1).mechanism === 'File', 'A failed file operation stops before launch');

const simulationPublisher = { ...spot(2), role: 'publish', fileId: scenarioFile.id, functionId: scenarioFn.id,
    code: { payload: '[]byte(order.ID)', projection: { type: 'types.Order', parameter: 'order', sentField: 'ID',
        fields: [{ name: 'ID', type: 'string' }, { name: 'Cents', type: 'int64' }] } } };
const registrations = [14, 15, 16].map((line, i) => ({ ...spot(line), fileId: scenarioFile.id, role: 'subscribe',
    code: { handlerId: workerFn.id, callback: 'worker', queueGroup: i ? 'jobs' : undefined } }));
const busFixture = { id: 'events', displayName: 'Events', subjects: [{ id: 'order', subject: 'order.created',
    publishers: [simulationPublisher], subscribers: registrations }], deliveries: registrations.map(r => ({ subjectId: 'order',
    sourceFileId: scenarioFile.id, sourceLine: 2, targetFileId: r.fileId, targetLine: r.line })) };
const memoryResource = { kind: 'Memory', name: 'exposure', declarations: [spot(10)], accesses: [
    { role: 'Write', source: spot(12), operation: 'exposure[id]++', key: 'id', functionId: workerFn.id }] };
const deliveries = simulated([tokenAt(2, 'nc.Publish()')], [], { behavior: { resources: [memoryResource] } },
    { messageBuses: [busFixture] }, { args: [{ name: 'msg', type: 'Msg' }], body: [
        tokenAt(11, 'string(msg.Data)', 'Transform', 'id'), tokenAt(12, 'exposure[id]++')] });
const noDelivery = deliveries.run(deliveries.defaults);
const ordered = deliveries.run(configure(noDelivery, 0, 'Delivery order', '[3,1]'));
const writes = ordered.rows.filter(r => r.kind === 'Write');
check(!noDelivery.rows.some(r => r.kind === 'Receive') && ordered.rows.filter(r => r.kind === 'Receive')
    .map(r => r.source.line).join() === '16,14', 'Order is explicit across an independent listener and one competing receiver');
check(ordered.rows[1].after[0].representation === '0x34 0x32 · 2 bytes' && writes[0].before[0].representation === 'Missing' &&
    writes[0].frame.exposure['42'] === 1 && writes[1].frame.exposure['42'] === 2 && !ordered.rows[0].frame.exposure,
    'Wire bytes come from the ID and each write preserves all earlier frames');
assert.deepStrictEqual(deliveries.run(ordered.fixture).rows, ordered.rows);
check(deliveries.run(configure(ordered, 0, 'Delivery order', '[2,3]')).errors.size === 1 &&
    deliveries.run(configure(ordered, 0, 'Delivery order', '[1,1]')).errors.size === 1,
    'Do not duplicate a receiver or deliver to two members of one queue group');
check(deliveries.run({ ...ordered.fixture, input: '{"order":{"ID":"42","Cents":"1500"}}' }).errors.get('input').includes('order.Cents'),
    'A typed order identifies its invalid field');

{
    const actions = [{ kind: 'Wait', label: 'await worker', source: spot(3) }];
    const condition = 'status == "approved"';
    const body = [tokenAt(2, condition, 'Decision'),
        { ...tokenAt(3, 'await worker()'), target: workerFn.id }, tokenAt(4, '', 'End')];
    const model = structuredClone(scenarioModel);
    model.anatomy.sites.scenario.bodies[scenarioFn.id] = body;
    const source = O.sourceScenario(model, scenarioIdx, {
        ...scenarioIndex, paths: new Map([[scenarioFn.id, { actions }]])
    }, { label: 'Load', fnId: scenarioFn.id });
    check(source.rows.filter(r => r.kind === 'Alternative').map(r => r.label).join('|') ===
        'True · status == "approved"|False · status == "approved"', 'Both alternatives retain the predicate literal');
    const plan = simulated(body.slice(1, 2), [], { behavior: { paths: { [scenarioFn.id]: actions } } });
    for (const path of [source, plan.run(plan.defaults)]) {
        const call = path.rows.find(r => r.kind === 'Call'), wait = path.rows.find(r => r.kind === 'Wait');
        const resume = path.rows.find(r => r.kind === 'Resume');
        check(wait?.parents[0] === call.id && wait.source.line === 3 && resume.parents.includes(wait.id) &&
            resume.parents.some(id => path.byId.get(id).kind === 'Return'),
            path.mode + ' requires both the await and a successful return before resuming');
    }
    check(!explored.rows.some(r => r.kind === 'Wait'), 'Unawaited direct calls introduce no wait');
}

{
    const call = line => tokenAt(line, 'http.Get(url)', 'Operation', 'resp, err');
    const plan = simulated([call(2), tokenAt(3, 'err != nil', 'Decision'), call(4), tokenAt(5, 'err != nil', 'Decision'),
        tokenAt(6, '0', 'Return'), tokenAt(7, '', 'End'), tokenAt(8, '', 'End'), tokenAt(9, 'resp.StatusCode', 'Return')],
        [], { ports: [2, 4].map(line => ({ source: spot(line), mechanism: 'HTTP', direction: 'outbound',
            operation: 'GET', destination: 'https://example.invalid', binding: 'resp' })) });
    const ok = plan.run(plan.defaults);
    const status = plan.run(configure(ok, 0, 'HTTP 500', '{}'));
    check(ok.controls.length === 1 && status.controls.length === 1 && status.rows.at(-1).after[0].representation === '500',
        'Go HTTP returns a response and nil error even for an unsuccessful HTTP status');
    for (const mode of ['Timeout', 'Network error']) {
        const retry = plan.run(configure(ok, 0, mode));
        const failed = plan.run(configure(retry, 1, mode));
        check(retry.controls.length === 2 && retry.rows.some(r => r.kind === 'Error' && r.label.startsWith(mode)) &&
            retry.rows.filter(r => r.kind === 'Decision').map(r => r.label).join() === 'True · err != nil,False · err != nil' &&
            retry.rows.at(-1).after[0].representation === '200', mode + ' follows the explicit Go retry and clears err on success');
        check(failed.rows.filter(r => r.kind === 'Send').length === 2 && failed.rows.at(-1).after[0].representation === '0',
            'The second ' + mode + ' takes the source failure return without another attempt');
    }
}

{
    const publish = [tokenAt(2, 'nc.Publish()'), tokenAt(3, '9', 'Return')];
    const listeners = simulated(publish, [], {}, { messageBuses: [busFixture] }, { body: [
        tokenAt(11, 'opaque()', 'Operation', 'result'), tokenAt(12, 'result', 'Return')] });
    const gaps = listeners.run(configure(listeners.run(listeners.defaults), 0, 'Delivery order', '[1,2]'));
    check(gaps.controls.length === 3 && gaps.rows.filter(r => r.kind === 'Gap').length === 2,
        'An unknown output in one receiver leaves independent receiver choices available');
    const resolved = listeners.run(configure(gaps, 2, 'Modeled result', '77'));
    const requests = simulated(publish, [], { ports: [{ mechanism: 'HTTP', direction: 'outbound', source: spot(11),
        operation: 'GET', destination: 'https://example.invalid' }] }, { messageBuses: [busFixture] }, { body: [
        tokenAt(11, 'await fetch()', 'Operation', 'response'), tokenAt(12, 'response.status', 'Return')] });
    const successes = requests.run(configure(requests.run(requests.defaults), 0, 'Delivery order', '[1,2]'));
    const timeout = requests.run(configure(successes, 1, 'Timeout'));
    for (const [path, kind, value] of [[resolved, 'Gap', '77'], [timeout, 'Error', '200']]) {
        const [first, second] = path.rows.filter(r => r.kind === 'Receive' && r.mechanism !== 'HTTP');
        const publisher = path.rows.at(-1);
        check(first.lane !== second.lane && first.parents[0] === second.parents[0] &&
            path.rows.some(r => r.lane === first.lane && r.kind === kind) &&
            path.rows.some(r => r.lane === second.lane && r.kind === 'Return' && r.after[0].representation === value) &&
            publisher.parents[0] === first.parents[0] && publisher.after[0].representation === '9',
            'An independent receiver and the publisher continue after a sibling ' + kind);
    }
    const invalid = listeners.run(configure(gaps, 1, 'Modeled result', '{'));
    check(invalid.errors.size === 1 && invalid.rows.at(-1).lane !== 'main',
        'Invalid assumptions still invalidate the whole simulation');
}

{
    // Promise.all([quote(), reserve()]): each started task keeps its own lane,
    // frames and outcome. Only the combined wait decides the caller's continuation.
    const quoteFn = { ...workerFn, id: 'fn:quote', name: 'quote' };
    const reserveFn = { id: 'fn:reserve', fileId: scenarioFile.id, name: 'reserve', sourceLocation: { ...spot(21), endLine: 25 } };
    const held = { kind: 'Memory', name: 'held', declarations: [spot(20)], accesses: [
        { role: 'Write', source: spot(23), operation: 'held[7]++', key: '7', functionId: reserveFn.id }] };
    const model = { ...scenarioModel, modules: [scenarioModule], functions: [scenarioFn, quoteFn, reserveFn], anatomy: { sites: {
        ports: [11, 22].map(line => ({ source: spot(line), mechanism: 'HTTP', direction: 'outbound',
            operation: 'GET', destination: 'https://example.invalid' })),
        behavior: { resources: [held], paths: { [scenarioFn.id]: [quoteFn, reserveFn].map(fn =>
            ({ kind: 'Task', label: fn.name, source: spot(2), target: fn.id })) } },
        scenario: { arguments: { [scenarioFn.id]: [], [quoteFn.id]: [], [reserveFn.id]: [] }, bodies: {
            [scenarioFn.id]: [tokenAt(2, 'await Promise.all([quote(), reserve()])'), tokenAt(3, '9', 'Return')],
            [quoteFn.id]: [tokenAt(11, 'await fetch()', 'Operation', 'response'), tokenAt(12, 'opaque()', 'Operation', 'price'),
                tokenAt(13, 'price', 'Return')],
            [reserveFn.id]: [tokenAt(22, 'await fetch()', 'Operation', 'response'), tokenAt(23, 'held[7]++'),
                tokenAt(24, 'true', 'Return')]
        } } } } };
    const idx = O.indexModel(model);
    const plan = O.simulationPlan(model, idx, O.systemIndex(model, idx), { label: 'Check', fnId: scenarioFn.id });
    const choose = (path, line, mode, raw = 'null') =>
        configure(path, path.controls.findIndex(c => c.source.line === line), mode, raw);
    const lanes = path => {
        const [quote, reserve] = path.rows.filter(r => r.kind === 'Call').map(r => r.lane);
        const within = lane => path.rows.filter(r => r.lane === lane);
        return { quote: within(quote), reserve: within(reserve), main: within('main'),
            wait: path.rows.find(r => r.kind === 'Wait'), join: path.rows.find(r => r.kind === 'Join') };
    };
    const continued = path => path.rows.some(r => r.lane === 'main' && r.kind === 'Return');
    const reserved = side => side.reserve.some(r => r.kind === 'Write' && r.frame.held['7'] === 1) &&
        side.reserve.at(-1).kind === 'Resume' && side.reserve.at(-2).after[0].representation === 'true';

    const pending = plan.run(plan.defaults);
    const open = lanes(pending);
    check(open.quote.at(-1).kind === 'Gap' && open.quote[0].lane !== open.reserve[0].lane && reserved(open),
        'An unknown result of quote keeps the reserve lane walked to its return');
    check(open.wait.outcome.startsWith('Outcome undetermined · quote') && !open.join && !continued(pending) &&
        open.main.at(-1).kind === 'Gap' && open.main.at(-1).parents.join() === [open.wait.id, open.quote.at(-1).id].join(),
        'The wait stays undetermined after an unknown task result and the caller does not continue');

    const failing = plan.run(choose(pending, 11, 'Timeout'));
    const broken = lanes(failing);
    check(broken.quote.at(-1).kind === 'Error' && reserved(broken) && broken.wait.outcome.startsWith('Rejected · quote'),
        'A rejected quote leaves the reserve lane available and shows the wait as rejected');
    check(!broken.join && !continued(failing) && broken.main.at(-1).kind === 'Error' &&
        broken.main.at(-1).parents.join() === [broken.wait.id, broken.quote.at(-1).id].join() &&
        failing.controls.some(c => c.source.line === 22),
        'The caller follows the rejection of the wait and the sibling keeps its own choices');

    const sibling = lanes(plan.run(choose(pending, 22, 'Timeout')));
    check(sibling.quote.at(-1).kind === 'Gap' && sibling.reserve.at(-1).kind === 'Error' &&
        sibling.wait.outcome.startsWith('Rejected · reserve') && sibling.main.at(-1).parents.includes(sibling.reserve.at(-1).id) &&
        !sibling.main.at(-1).parents.includes(sibling.quote.at(-1).id),
        'A confirmed rejection settles the wait while another task result is unknown');

    const fulfilled = plan.run(choose(pending, 12, 'Modeled result', '10'));
    const whole = lanes(fulfilled);
    check(whole.join.parents.join() === [whole.wait.id, whole.quote.at(-1).id, whole.reserve.at(-1).id].join() &&
        whole.quote.at(-1).label === 'Return from quote' && whole.reserve.at(-1).label === 'Return from reserve' &&
        whole.wait.outcome === 'All tasks fulfilled' && fulfilled.rows.at(-1).after[0].representation === '9',
        'A successful join references both completed tasks before the caller continues');

    for (const path of [pending, failing, fulfilled]) assert.deepStrictEqual(plan.run(path.fixture).rows, path.rows);
    const seeded = lanes(plan.run({ ...failing.fixture, memory: '{"held":{"7":5}}' }));
    const write = seeded.reserve.find(r => r.kind === 'Write');
    check(seeded.quote.every(r => r.frame.held['7'] === 5) && write.frame.held['7'] === 6 &&
        seeded.reserve[seeded.reserve.indexOf(write) - 1].frame.held['7'] === 5 && seeded.main.at(-1).frame.held['7'] === 6 &&
        broken.quote.every(r => !r.frame.held) && failing.rows[0].frame.held === undefined,
        'Each lane occurrence keeps the frame to restore when stepping back across a rejected sibling');
}

const separateBrokers = structuredClone(shop);
const brokerSites = separateBrokers.anatomy.sites.ports.filter(p => p.direction === 'provider');
brokerSites[0].destination = 'east.local:4222';
const westSite = { ...brokerSites[0], source: riskAt(6), destination: 'west.local:4222' };
separateBrokers.anatomy.sites.ports.push(westSite);
const splitBus = separateBrokers.anatomy.messageBuses[0];
splitBus.deliveries = [];
splitBus.subjects[0].publishers[0].code = { connection: brokerSites[0].source, broker: brokerSites[0].destination };
Object.assign(splitBus.subjects[0].subscribers[0].code, { connection: westSite.source, broker: westSite.destination });
const routedBus = O.systemIndex(separateBrokers).exchange;
const linkedPeers = routedBus.entries.filter(e => e.boundary.connections?.length);
check(routedBus.brokers.get(splitBus.id).length === 2 && linkedPeers.length === 2 &&
    linkedPeers.every(e => e.boundary.connections.length === 1 && e.boundary.connections[0].peer === e.peer) &&
    new Set(linkedPeers.map(e => e.peer)).size === 2,
    'Each NATS operation opens only its own broker site, and an unbound receiver inherits no project connection');

const ipc = structuredClone(shop);
ipc.anatomy.sites.returns = { [listener.id]: [riskAt(14), riskAt(15)] };
ipc.anatomy.sites.scenario = { bodies: { [listener.id]: [
    { kind: 'Return', expression: 'order.id', supportedExpression: true, source: riskAt(14) }
] } };
ipc.anatomy.sites.ports = [
    { mechanism: 'IPC', operation: 'invoke', direction: 'outbound', destination: 'receipt', source: ship, request: 'order' },
    { mechanism: 'IPC', operation: 'handle', direction: 'inbound', destination: 'receipt', source: incoming, handler: listener.name },
    { mechanism: 'IPC', operation: 'send', direction: 'outbound', destination: 'receipt', source: { ...ship, line: 13 } },
    { mechanism: 'IPC', operation: 'on', direction: 'inbound', destination: 'receipt', source: riskAt(5), handler: listener.name }
];
const ipcIndex = O.systemIndex(ipc);
const ipcLinks = ipcIndex.rows.filter(e => e.layer === 'transport' && e.mechanism === 'IPC');
const ipcCall = ipcLinks.find(e => e.send?.operation === 'invoke');
const ipcEvent = ipcLinks.find(e => e.send?.operation === 'send');
check(ipcLinks.length === 2 && ipcCall.receive.operation === 'handle' && ipcCall.reply.map(p => p.source.line).join() === '14,15' &&
    ipcEvent.receive.operation === 'on' && !ipcEvent.reply.length, 'IPC handler returns belong to invoke, never to one-way send on the same channel');
const ipcRequest = ipcCall.exchanges[0];
check(ipcRequest.boundary.requestKind && ipcRequest.boundary.format === 'order' && ipcRequest.boundary.replies.length === 2 &&
    ipcRequest.boundary.replies[0].boundary.format === 'order.id · format unknown' &&
    ipcRequest.boundary.replies[1].boundary.format === 'IPC result · format unknown' &&
    ipcRequest.boundary.replies.every(e => e.boundary.direction === 'outbound' && e.boundary.request === ipcRequest) &&
    !ipcEvent.exchanges[0].boundary.replies.length, 'The IPC exchange exposes separate request and return operations');

// Message events inside paired steps (REQ-021, profile §5.4). The comparison has the shape the engine sends;
// each target is opened the way the inspector opens it: by its id in the recorded scenario of its own run.
{
    const run = (name, events) => ({ recordingId: name, name, snapshotId: scenarioModel.snapshotId, spans: [{
        spanKey: 't:1', traceId: 't', spanId: '1', name: 'submit', serviceName: 'orders', startOffsetMs: 0, endOffsetMs: 100,
        statusCode: 'ok', events: events.map(([destination, offsetMs], i) => ({ name: 'markview.message.send',
            kind: 'messageSend', destination, offsetMs, occurrenceId: name + '-' + i, attributes: {} })) }] });
    const pair = { id: 'submit#1', stepKey: 'submit', attemptNumber: 1, spanKeyA: 't:1', spanKeyB: 't:1' };
    const open = (cmp, target) => O.recordedScenario(scenarioModel, cmp['recording' + target.side], target.side).byId.get(target.id);
    const unpairedEvent = (side, eventId, destination, offsetMs, reason) =>
        ({ run: side, eventId, kind: 'messageSend', destination, offsetMs, reason });

    const timing = { recordingA: run('a', [['orders.created', 45]]), recordingB: run('b', [['orders.created', 60]]),
        pairs: [{ ...pair, unpairedEvents: [],
            crossings: [{ eventIdA: 'a-0', eventIdB: 'b-0', offsetMsA: 45, offsetMsB: 60, fields: [] }] }],
        divergences: [{ id: 'div:timingMismatch:submit#1:a-0', kind: 'timingMismatch', offsetMs: 45, run: 'both',
            spanKeyA: 't:1', spanKeyB: 't:1', eventIdA: 'a-0', eventIdB: 'b-0' }] };
    const sides = O.divergenceOccurrences(timing.divergences[0]);
    check(sides.map(t => t.side + t.id + t.event).join() === 'Aa-0true,Bb-0true' &&
        sides.map(t => open(timing, t)).map(row => row.kind + row.side + row.offsetMs).join() === 'SendA45,SendB60',
        'A timing divergence of a paired send opens the send in each run at its own time');
    check(O.divergenceOccurrences({ spanKeyB: 't:1' }).map(t => t.side + t.id + t.event).join() === 'Bt:1false' &&
        !O.unpairedMessageEvents(timing, 'A').length && !O.unpairedMessageEvents(timing, 'B').length,
        'A span divergence still opens its span and a fully paired step lists no unpaired event');

    const added = { recordingA: timing.recordingA, recordingB: run('b', [['orders.created', 45], ['audit.log', 70]]),
        pairs: [{ ...pair, crossings: [], unpairedEvents: [unpairedEvent('B', 'b-1', 'audit.log', 70, 'noCounterpart')] }] };
    const extra = O.unpairedMessageEvents(added, 'B');
    const extraRow = open(added, extra[0]);
    check(extra.length === 1 && !O.unpairedMessageEvents(added, 'A').length && extra[0].offsetMs === 70 &&
        extra[0].label.includes('Send · audit.log') && extra[0].reason.includes('other run') &&
        extraRow.side === 'B' && extraRow.offsetMs === 70 && extraRow.event.destination === 'audit.log' &&
        !open(added, { ...extra[0], side: 'A' }),
        'A send only run B recorded is listed with its own time and opens that event in run B');
    const onlyB = O.divergenceOccurrences({ spanKeyA: 't:1', spanKeyB: 't:1', eventIdB: 'b-1' });
    check(onlyB.map(t => t.side + t.id + t.event).join() === 'At:1false,Bb-1true' && open(added, onlyB[1]).offsetMs === 70 &&
        open(added, onlyB[0]).id === 't:1',
        'Its divergence opens the event in run B and the paired span in run A');

    const repeated = { recordingA: timing.recordingA, recordingB: run('b', [['orders.created', 45], ['orders.created', 46]]),
        pairs: [{ ...pair, crossings: [], unpairedEvents: [unpairedEvent('A', 'a-0', 'orders.created', 45, 'ambiguousKey'),
            unpairedEvent('B', 'b-0', 'orders.created', 45, 'ambiguousKey'),
            unpairedEvent('B', 'b-1', 'orders.created', 46, 'ambiguousKey'),
            unpairedEvent('B', 'b-2', null, 47, 'missingFields')] }] };
    const each = [...O.unpairedMessageEvents(repeated, 'A'), ...O.unpairedMessageEvents(repeated, 'B')];
    check(each.map(t => t.side + t.id + '@' + t.offsetMs).join() === 'Aa-0@45,Bb-0@45,Bb-1@46,Bb-2@47' &&
        each.slice(0, 3).every(t => t.reason === 'Repeated direction and destination' && open(repeated, t).id === t.id &&
            open(repeated, t).offsetMs === t.offsetMs) &&
        each[3].reason === 'Unknown destination' && each[3].label.includes('Unknown destination'),
        'Repeated sends with an ambiguous counterpart stay separate, each opening its own event');
}

// ---------------------------------------------------------------------------
// Readable Shell view (code-organism-readable-shell-view REQ-001): one shape per system, what an organ is made of
// ---------------------------------------------------------------------------
{
    const systems = Object.keys(O.SYSTEM_PALETTE);
    const shapes = systems.map(s => O.systemPalette(s, true).shape);
    check(systems.length === 9 && shapes.every(Boolean) && new Set(shapes).size === 9,
        'Each of the nine systems has a shape and no two systems share one: ' + shapes.join());
    check(new Set(systems.map(s => O.systemPalette(s, true).icon)).size === 9, 'Each system has an icon of its own');
    const anatomy = { organs: {
        a: { system: 'digestive' }, b: { system: 'sensory' }, c: { system: 'sensory' }, d: { system: 'digestive' },
        e: { system: 'immune' }, f: { system: 'not-a-system' }, g: {} } };
    const mix = O.organComposition({ moduleIds: ['a', 'b', 'c', 'd', 'e'] }, anatomy);
    check(mix.total === 5 && mix.dominant === 'sensory' &&
        mix.systems.map(p => p.system + ':' + p.count).join() === 'sensory:2,digestive:2,immune:1',
        'An organ is led by its largest system, a tie by the order of the palette, and lists every system present');
    check(O.organComposition({ moduleIds: ['e', 'a', 'd'] }, anatomy).dominant === 'digestive' &&
        O.organComposition({ moduleIds: ['d', 'a', 'e'] }, anatomy).dominant === 'digestive',
        'The order of the modules does not change what leads an organ');
    const unknown = O.organComposition({ moduleIds: ['f', 'g', 'missing'] }, anatomy);
    check(unknown.dominant === 'nervous' && unknown.systems.length === 1 && unknown.systems[0].count === 3,
        'A module with no known system counts as Core Logic, as it is drawn');
    const empty = O.organComposition({ moduleIds: [] }, anatomy);
    check(empty.total === 0 && empty.systems.length === 0 && empty.dominant === 'nervous', 'An organ with no modules has no arcs');
}

// Readable Shell view REQ-002/REQ-003: a route to the outside names the drawn node of its peer, and what an organ
// sends to a peer and receives from it is one line.
{
    const quiet = O.systemBundles(portIndex, new Set(['exchange']), null);
    const quotes = quiet.filter(b => b.peer === 'https://quotes.example');
    check(quotes.length === 1 && quotes[0].both && quotes[0].entries.length === 2 &&
        (quotes[0].from || quotes[0].to) === listener.moduleId && quotes[0].exchangeId === null,
        'A request and its response are one two-way route; with no drawn peer it names none');
    check(quiet.filter(b => b.peer === 'https://other.example').every(b => !b.both),
        'A route with one direction is not marked two-way');
    const withPeers = structuredClone(ingress);
    const peer = (id, transport, peerKind, extra) => ({ id, transport, peerKind, direction: 'bidirectional',
        peerName: id, connectedModuleIds: [], evidence: [], ...extra });
    withPeers.anatomy.externalExchanges = [
        peer('ext:a-other-http', 'httpRpc', 'externalApi', { connectedModuleIds: [listener.moduleId] }),
        peer('ext:quotes', 'httpRpc', 'externalApi', { evidence: [{ filePath: mainPath, line: 13, snippet: '' }] }),
        peer('ext:bridge', 'bridge', 'user', { connectedModuleIds: ['m:nowhere'] }),
        peer('ext:files', 'storage', 'filesystem', { connectedModuleIds: [listener.moduleId] })
    ];
    const named = O.systemIndex(withPeers).exchange.entries;
    check(named.find(e => e.peer === 'https://quotes.example' && e.boundary.direction === 'outbound').exchangeId === 'ext:quotes',
        'The peer proven on the line of the operation wins over one that only touches the module');
    check(named.find(e => e.peer === 'https://other.example').exchangeId === 'ext:quotes' &&
        named.filter(e => e.mechanism === 'HTTP').every(e => e.exchangeId),
        'Without proof on its line an operation takes the peer of its transport proven in its file');
    check(named.filter(e => e.mechanism === 'Bridge').every(e => e.exchangeId === null),
        'A peer of the same transport that touches another module and another file is not guessed');
    const merged = O.systemBundles(O.systemIndex(withPeers), new Set(['exchange']), null).filter(b => b.exchangeId === 'ext:quotes');
    check(merged.length >= 1 && merged.every(b => b.layer === 'exchange'), 'The bundle carries the node its line ends at');
}

console.log(checks + ' code-organism web checks passed (100k LOC LOD: ' + lodMs.toFixed(2) + ' ms)');
