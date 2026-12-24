// The trading model: focus sets, search, signal propagation and arrangements.
import { O, check } from './harness.mjs';

// ---------------------------------------------------------------------------
// 14. Focus sets: Active elements, search, signal propagation and arrangements
// ---------------------------------------------------------------------------
function tradingFile(id, moduleId, path) {
    return { id, moduleId, modulePath: path.split('/').slice(0, -1).join('/'), filePath: path, name: path.split('/').pop(), language: 'go', loc: 120 };
}
function tradingFn(id, fileId, moduleId, name) {
    return { id, fileId, moduleId, name, qualifiedName: name, filePath: '', startLine: 1, endLine: 9 };
}
export const tradingModel = {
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
export const tradingLayout = {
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
export const tIdx = O.indexModel(tradingModel);
export const tAll = O.evaluateLayerVisibility(tradingModel, 'all');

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
export const other = O.orderExample(projection, 'é7', 0);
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
export const nameSearch = O.searchFocus(tradingModel, tIdx, 'RecordExposure', []);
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
