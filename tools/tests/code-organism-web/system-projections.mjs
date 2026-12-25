// System participation, bundles, typed edges and selections rebound to a snapshot.
import { O, check } from './harness.mjs';
import { tradingLayout } from './focus-and-arrangements.mjs';
import { atlas, mainPath, listener, anatomyOf, metricMap, fused, atlasBus, atlasTopic } from './atlas.mjs';

// Stable participation, bundles and typed edges are independent of the layout and timeline.
export const shop = structuredClone(atlas);
export const ship = { filePath: 'services/orders/submit.go', line: 12 };
export const incoming = { filePath: mainPath, line: 2 };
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
export const systems = O.systemIndex(shop);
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
const unresolved = structuredClone(shop);
unresolved.anatomy.organGroups = [{
    id: 'organ:unassigned', name: 'Unassigned code', moduleIds: unresolved.modules.map(m => m.id)
}];
const unresolvedRoute = O.systemIndex(unresolved).rows.find(row => row.layer === 'transport' && row.label === 'POST /stock');
check(unresolvedRoute.joints.some(joint => joint.label === 'Reserve'),
    'Matched wire and signature keep the contract visible before the endpoints have component homes');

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
export const requests = O.systemIndex(multiRequest).rows.filter(e => e.layer === 'transport' && e.mechanism === 'HTTP');
check(requests.find(e => e.label === 'POST /stock').reply[0]?.source.filePath === mainPath &&
    !requests.some(e => e.reply.some(r => r.operation === 'Read response')),
    'Two client requests cannot claim the same response read. The registered handler retains its write');
const unanswered = structuredClone(shop);
unanswered.anatomy.messageBuses[0].deliveries = [];
const unmatched = O.systemIndex(unanswered).rows.filter(r => r.bus);
check(unmatched.every(r => r.layer === 'transport' && (!r.sender || !r.site)) &&
    unmatched.some(r => r.gap === 'No known subscriber') && unmatched.some(r => r.gap === 'No known publisher'),
    'One-sided subjects keep both ports without inventing a joint or delivery');
