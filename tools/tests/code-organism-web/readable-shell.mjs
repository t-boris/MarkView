// The Readable Shell view: shapes, outside routes and what an organ is made of.
import { O, check } from './harness.mjs';
import { listener, mainPath } from './atlas.mjs';
import { systems } from './system-projections.mjs';
import { portIndex, ingress } from './execution-evidence.mjs';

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
