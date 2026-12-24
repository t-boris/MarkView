// Executable paths, row versions, physical ports and the recorded timeline.
import { O, check } from './harness.mjs';
import { recordingB } from './playback.mjs';
import { mainPath, listener, anatomyOf, riskGroup } from './atlas.mjs';
import { shop, ship, incoming } from './system-projections.mjs';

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
export const actions = O.processActions(parallelGraph);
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
export const ingress = structuredClone(shop);
export const riskAt = line => ({ filePath: mainPath, line });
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
export const portIndex = O.systemIndex(ingress);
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

export const scenarioFile = { id: 'file:scenario', filePath: 'scenario.ts', moduleId: 'mod:scenario' };
export const spot = line => ({ filePath: scenarioFile.filePath, line });
export const scenarioFn = { id: 'fn:entry', fileId: scenarioFile.id, name: 'entry', sourceLocation: { ...spot(1), endLine: 9 } };
export const workerFn = { id: 'fn:worker', fileId: scenarioFile.id, name: 'worker', sourceLocation: { ...spot(11), endLine: 13 } };
export const scenarioModule = { id: scenarioFile.moduleId, name: 'Service' };
export const scenarioIndex = {
    byId: new Map(), signatures: new Map(), homes: new Map(), bySite: new Map(), paths: new Map(), rows: [],
    exchange: { inputs: new Map(), callers: new Map() }
};
export const scenarioIdx = {
    modulesById: new Map([[scenarioModule.id, scenarioModule]]),
    functionsById: new Map([[scenarioFn.id, scenarioFn], [workerFn.id, workerFn]]),
    functionsByFile: new Map([[scenarioFile.id, [scenarioFn, workerFn]]])
};
export const scenarioModel = { snapshotId: 'commit:example', gitRevision: 'example', files: [scenarioFile], anatomy: { sites: { scenario: {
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
export const explored = O.sourceScenario(scenarioModel, scenarioIdx, scenarioIndex,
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
