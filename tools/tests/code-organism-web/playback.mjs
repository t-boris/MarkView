// Scaling, the folder scope and deterministic playback (REQ-002, REQ-003, REQ-005).
import assert from 'node:assert/strict';
import { O, check, counted } from './harness.mjs';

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
counted();

const restored = O.filterModelByFolder(baseModel, baseLayout, null);
check(restored.filtered === false && restored.model.modules.length === 3 && restored.model.moduleVessels.length === 2,
    'Clearing folder scope restores hidden elements and cross-boundary vessels');
assert.deepEqual(
    O.resolveNodeTransform(restored.model.modules[2], 'module', restored.model, restored.layout).position,
    { x: -18.0, y: 5.0, z: 12.0 },
    'Restored elements return at their exact saved repository coordinates'
);
counted();

// ---------------------------------------------------------------------------
// 3. Deterministic playback evaluator (REQ-005)
// ---------------------------------------------------------------------------
export const recordingB = {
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
counted();

// Event stepping
const ts = pb60.eventTimestamps;
check(O.nextEventTime(ts, 0) === 20 && O.nextEventTime(ts, 20) === 30 && O.prevEventTime(ts, 30) === 20,
    'Next-event and prev-event stepping advance cleanly across exact recorded timestamps');
