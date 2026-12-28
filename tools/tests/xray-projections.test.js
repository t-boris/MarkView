#!/usr/bin/env node
// Exercise the shipping projection, viewport and aggregate links without an app window.
'use strict';
const assert = require('node:assert/strict');
const path = require('node:path');
const noop = () => null;
const ui = { view: 'code', overlay: 'none', expanded: { code: new Set(), logical: new Set() }, drill: {}, focus: {} };
const A = {
    ready: true, ui, roleColor: {}, cy: { width: () => 1200, height: () => 780 },
    bookColor: noop, bookImportance: noop, bookText: noop, changeFacts: noop, isHidden: noop, codeModelOf: noop,
    nodeDescription: noop, overlayApplies: noop, overlayColor: noop, overlayFlag: noop, overlayInfo: noop, overlayRange: noop,
    sizeArea: () => 1,
    palette: noop, requestRatings: noop, development: { withGhosts: view => view, nodeData: noop, edgeData: noop }
};
global.window = { MVArchitecture: A };
for (const part of ['views', 'elements']) {
    require(path.resolve(__dirname, '../../MarkView/Resources/Editor/js/markview-architecture-' + part + '.js'));
}
const code = { id: 'code', nodes: [{id: 'code:', kind: 'root'}], edges: [] };
for (const role of ['Order routing', 'Market data', 'indexed']) {
    const parent = 'code:layer:' + role;
    code.nodes.push({ id: parent, name: role, role, parent: 'code:', kind: 'layer' });
    for (let i = 0; i < (role === 'indexed' ? 400 : 2); i++) {
        const id = role + i;
        code.nodes.push({ id, parent, kind: 'component', name: id }, { id: id + ':file', parent: id, kind: 'file' });
    }
}
const functional = { id: 'functional', nodes: [
    { id: 'root', kind: 'root' },
    { id: 'trade', parent: 'root', kind: 'layer', role: 'Trading' },
    { id: 'order', parent: 'trade', kind: 'component' },
    { id: 'create', parent: 'order', kind: 'component' },
    { id: 'validate', parent: 'create', kind: 'reference', reference: 'risk' },
    { id: 'risk', parent: 'root', kind: 'component' }
], edges: [{ source: 'create', target: 'risk', weight: 3 }, { source: 'order', target: 'risk', weight: 8 }] };
ui.payload = { snapshot: { views: [code, { id: 'logical', nodes: [], edges: [] }, functional] } };
const nodes = () => new Map(A.buildElements().filter(e => e.group === 'nodes').map(e => [e.data.id, e.data]));
const overview = nodes();
assert.ok(overview.has('Order routing0') && overview.has('Market data0'));
assert.notEqual(overview.get('Order routing0').fill, overview.get('Market data0').fill);
assert.ok(overview.size < 50);
ui.expanded.code = new Set(['code:layer:Order routing', 'Order routing0', 'code:layer:Market data', 'Market data1']);
assert.ok(nodes().has('Market data1:file') && nodes().has('Order routing0:file'));
ui.view = 'logical';
assert.equal(A.currentView(), functional);
assert.equal(nodes().get('order').parent, 'trade');
assert.equal(A.buildElements().find(e => e.group === 'edges').data.weight, 11);
ui.expanded.logical = new Set(['trade', 'order', 'create']);
ui.drill.logical = 'order';
assert.deepEqual([...nodes().keys()], ['order', 'create', 'validate']);
assert.equal(A.indexView(functional).byId.get('validate').reference, 'risk');
const file = { id: 'code:f:order.ts', kind: 'file', path: 'order.ts', parent: 'Order routing0' };
code.nodes.push(file, { id: 'declaration', path: file.path, kind: 'entity', parent: file.id });
functional.nodes.find(n => n.id === 'risk').implementations = ['declaration'];
functional.nodes.find(n => n.id === 'create').implementations = ['declaration'];
A.beginSnapshot();
assert.deepEqual(A.representedFiles('trade', A.indexView(functional)), [file]);
ui.drill.logical = null;
ui.expanded.logical.clear();
for (let i = 0; i < 120; i++) {
    functional.nodes.push({ id: 'layer' + i, kind: 'layer', parent: 'root' },
        { id: 'action' + i, kind: 'component', parent: 'layer' + i });
}
A.beginSnapshot();
const large = nodes();
assert.ok(large.size < 50 && [...large.keys()].some(id => id.startsWith('action')));

// BUG-169: Code overview keeps every root layer visible alongside standalone root components.
ui.view = 'code';
ui.expanded.code.clear();
code.nodes.push(
    { id: 'code:layer:application', name: 'Application', role: 'application', parent: 'code:', kind: 'layer' },
    { id: 'code:layer:data', name: 'Data', role: 'data', parent: 'code:', kind: 'layer' },
    { id: 'app0', parent: 'code:layer:application', kind: 'component', name: 'App' },
    { id: 'data0', parent: 'code:layer:data', kind: 'component', name: 'Store' },
    { id: 'prior0', parent: 'code:', kind: 'component', name: 'Previous analysis', tech: 'Previous analysis' }
);
A.beginSnapshot();
const layeredOverview = nodes();
assert.ok(layeredOverview.has('code:layer:application') && layeredOverview.has('code:layer:data')
    && layeredOverview.has('code:layer:Order routing') && layeredOverview.has('prior0'),
    'Code overview must keep all root layers alongside standalone components');
console.log('Independent projections, custom layers, navigation, clipping and interaction aggregation passed');
