// Atlas cells, roles, counts and the boundaries of a curated map.
import { O, check } from './harness.mjs';
import { tradingModel, tAll, nameSearch, tIdx, tradingLayout } from './focus-and-arrangements.mjs';

// Atlas cells own functions. A file, a site and an observed occurrence each have their own counting key.
export const atlas = structuredClone(tradingModel);
for (const f of atlas.files) {
    f.isParsed = f.id !== 'f:types';
    f.precision = f.isParsed ? 'filesAndFunctions' : 'filesOnly';
}
for (const fn of atlas.functions) {
    fn.filePath = atlas.files.find(f => f.id === fn.fileId).filePath;
    fn.sourceLocation = { filePath: fn.filePath, line: 10, endLine: 16 };
}
export const mainPath = 'services/risk/check.go', ledgerPath = 'services/risk/ledger/book.go';
export const listener = atlas.functions.find(fn => fn.id === 'fn:onOrder');
const writer = atlas.functions.find(fn => fn.id === 'fn:record');
listener.directCalls = [{ expression: 'ledger.RecordExposure(string(msg.Data))', use: 'stringFromData',
    functionId: writer.id, source: { filePath: mainPath, line: 12 } }];
writer.mutations = [{ name: 'exposure', expression: 'exposure[id]++', declaration: { filePath: ledgerPath, line: 3 },
    source: { filePath: ledgerPath, line: 12 } }];
writer.isPublicInterface = true;
export const atlasBus = atlas.anatomy.messageBuses[0], atlasTopic = atlasBus.subjects[0];
atlasTopic.subscribers[0].code = { callback: listener.name, handlerId: listener.id, calls: listener.directCalls };
const resultSite = { ...atlasTopic.subscribers[0], role: 'publish', line: 15, code: { payload: 'msg.Data' } };
atlasBus.subjects.push({ id: 'approved', subject: 'risk.approved', publishers: [resultSite], subscribers: [] });
atlasBus.subjects.push({ id: 'status', subject: 'risk.status', publishers: [{ ...resultSite, role: 'request', line: 16 }], subscribers: [] });
export const riskGroup = atlas.anatomy.organGroups.find(g => g.name === 'risk');
export const anatomyOf = (m, g) => O.atlasAnatomy(m, O.indexModel(m), g);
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

export const metricMap = (m, group, vis, recording) => Object.fromEntries(O.atlasCounts(m, group?.id, vis, recording).map(x => [x.name, x]));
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
export const repeated = metricMap(atlas, riskGroup);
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
export const fused = structuredClone(curated.anatomy.organGroups);
fused[1].moduleIds.push(...fused.splice(2, 1)[0].moduleIds);
check(O.boundaryImpact(curated, fused).connections.some(row =>
    row.title.includes('orders.created') && row.after === 'Internal · orders'), 'A merge previews a matched message becoming internal');
