// The simulation of a scenario from the indexed syntax.
import assert from 'node:assert/strict';
import { O, check } from './harness.mjs';
import { other } from './focus-and-arrangements.mjs';
import { listener, repeated } from './atlas.mjs';
import { requests, shop, ship, incoming } from './system-projections.mjs';
import {
    scenarioModel, scenarioModule, scenarioFn, workerFn, spot, scenarioFile, actions, scenarioIdx,
    scenarioIndex, explored, riskAt,
} from './execution-evidence.mjs';

// Use the same syntax and site indexes as the shipping timeline. These tests
// run without DOM or a native bridge and reject any attempt to contact a peer.
function simulated(body, args = [], sites = {}, anatomy = {}, other = {}) {
    const scenario = {
        bodies: { [scenarioFn.id]: body, [workerFn.id]: other.body || [] },
        arguments: { [scenarioFn.id]: args, [workerFn.id]: other.args || [] }
    };
    const model = { ...scenarioModel, modules: [scenarioModule], functions: [scenarioFn, workerFn],
        anatomy: { ...anatomy, sites: { ...sites, scenario } } };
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
    const tasks = [quoteFn, reserveFn].map(fn => ({ kind: 'Task', label: fn.name, source: spot(2), target: fn.id }));
    const bodies = {
        [scenarioFn.id]: [tokenAt(2, 'await Promise.all([quote(), reserve()])'), tokenAt(3, '9', 'Return')],
        [quoteFn.id]: [tokenAt(11, 'await fetch()', 'Operation', 'response'), tokenAt(12, 'opaque()', 'Operation', 'price'),
            tokenAt(13, 'price', 'Return')],
        [reserveFn.id]: [tokenAt(22, 'await fetch()', 'Operation', 'response'), tokenAt(23, 'held[7]++'),
            tokenAt(24, 'true', 'Return')]
    };
    const noArguments = { [scenarioFn.id]: [], [quoteFn.id]: [], [reserveFn.id]: [] };
    const behavior = { resources: [held], paths: { [scenarioFn.id]: tasks } };
    const model = { ...scenarioModel, modules: [scenarioModule], functions: [scenarioFn, quoteFn, reserveFn], anatomy: { sites: {
        ports: [11, 22].map(line => ({ source: spot(line), mechanism: 'HTTP', direction: 'outbound',
            operation: 'GET', destination: 'https://example.invalid' })),
        behavior,
        scenario: { arguments: noArguments, bodies } } } };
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
