// The lines of the Systems map and the address of the selected item.
(function (O) {
    'use strict';

    const { unique, siteKey } = O;

    function systemBundles(index, layers, selected, visible, reached = null) {
        const bundles = new Map();
        const route = selected?.route || selected?.routes?.[0] || selected;
        // A navigation breadcrumb may wrap the entry. Map emphasis follows the
        // underlying operation even when the inspector has its own return stack.
        const paired = new Set([route, route?.contract, ...route?.joints || []].map(item => item?.id));
        const map = { bundles, route, paired, visible, reached };
        for (const row of index.rows) {
            if (layers.has(row.layer)) bundleRow(map, row);
        }
        return Array.from(bundles.values()).sort((a, b) =>
            Number(b.emphasis) - Number(a.emphasis) || Number(!!b.observed) - Number(!!a.observed) || b.entries.length - a.entries.length);
    }

    // The points a row is drawn between, and which way the line runs.
    function rowShape(row, route) {
        // A selected joint and its carrier occupy exactly the same segment.
        const crossing = (row.routes?.includes(route) ? route : row.routes?.[0]) || row.route;
        const points = crossing?.points || row.points;
        const inbound = !crossing && isInbound(row, points);
        return { head: points[0], inbound, ends: rowEnds(row, { crossing, points, inbound }) };
    }

    function isInbound(row, points) {
        return row.access && points.length === 1 && row.access.role !== 'Write' || row.receive && !row.send ||
            row.site && !row.sender || points[0].role === 'inbound';
    }

    function rowEnds(row, { crossing, points, inbound }) {
        if (row.boundary) return [null];
        if (row.actions) return [points[0]];
        const joint = row.layer === 'contracts' || row.layer === 'foundation';
        if (joint && !crossing && points.length > 1) return unique(points.slice(1), p => p.home?.id);
        return [inbound ? null : points[1]];
    }

    function bundleRow(map, row) {
        const { head, inbound, ends } = rowShape(row, map.route);
        for (const end of ends) {
            const line = inbound ? lineBetween(map, row, end, head) : lineBetween(map, row, head, end);
            if (line) addToBundle(map, row, { ...line, head });
        }
    }

    // Null when the filter hides both ends.
    function lineBetween({ visible, paired }, row, a, b) {
        const shown = p => p && (!visible || visible[p.moduleId]);
        if (!shown(a) && !shown(b)) return null;
        const from = shown(a) ? a.moduleId : null, to = shown(b) ? b.moduleId : null;
        return { a, b, from, to, hidden: hiddenName(a, b, from, to), emphasis: paired.has(row.id) };
    }

    function hiddenName(a, b, from, to) {
        if (!from) return a?.home?.name;
        return !to ? b?.home?.name : '';
    }

    function addToBundle({ bundles, reached }, row, line) {
        const key = bundleKey(row, line);
        if (!bundles.has(key)) bundles.set(key, newBundle(key, row, line, reached));
        const bundle = bundles.get(key);
        bundle.entries.push(row);
        // The second direction of a merged pair: the organ end stays where it is, the line reads both ways.
        if (row.boundary && !!line.from !== !!bundle.from) bundle.both = true;
    }

    // What an organ sends to an outside peer and what it receives from it is one line between the two:
    // the key names the organ and the peer, not the direction.
    function bundleKey(row, { a, b, hidden, emphasis, head }) {
        if (row.boundary && !emphasis) {
            const local = a || b;
            return JSON.stringify([row.layer, local?.home?.id, row.exchangeId || row.peer, row.mechanism]);
        }
        return JSON.stringify([row.layer, a?.home?.id, b?.home?.id, emphasis ? row.id : row.mechanism, hidden, row.boundary && row.peer,
            bundleDetail(row, head)]);
    }

    function bundleDetail(row, head) {
        if (row.access) return [row.access.role, row.label];
        return row.layer === 'protection' || row.layer === 'state' ? siteKey(head.source) : null;
    }

    function newBundle(key, row, { a, b, from, to, hidden, emphasis }, reached) {
        return { id: key, from, to, layer: row.layer, emphasis, entries: [],
            fromFunction: from && a.pin, toFunction: to && b.pin,
            observed: row.check && reached ? reached.has(row.id) : undefined,
            ...boundaryPeer(row),
            start: endName(a, row), end: endName(b, row), hidden };
    }

    function boundaryPeer(row) {
        if (!row.boundary) return { exchangeId: undefined, peer: undefined };
        return { exchangeId: row.exchangeId || null, peer: row.peer };
    }

    function endName(point, row) {
        return point?.home?.name || row.peer || 'Unknown';
    }

    // Keep only addresses while the selected item is outside the current scope.
    // Recreate its content from the current index, including every source link.
    function selectionAddress(hit) {
        if (!hit) return null;
        const { kind, id, organId, item, side } = hit;
        const address = { kind, id, organId, side };
        if (kind === 'messageSubject') address.busId = item.busId;
        if (kind === 'messageRoute') Object.assign(address, {
            busId: item.bus.id, topic: item.subject.id, line: item.sender.line, fileId: item.sender.fileId,
            transport: hit.transport, contracts: hit.contracts
        });
        if (kind === 'systemSite') address.routeId = item.route?.id;
        if (kind === 'systemBundle') address.layer = item.layer;
        if (kind === 'shellInterface') Object.assign(address, { moduleId: item.moduleId, fileId: item.fileId });
        return address;
    }

    const byId = (selection, list) => list?.find(item => item.id === selection.address.id);
    const addressedBus = ({ anatomy, address }) => anatomy.messageBuses?.find(b => b.id === address.busId);

    function selectedSubject(selection) {
        const bus = addressedBus(selection);
        const subject = bus && byId(selection, bus.subjects);
        return subject && { ...subject, busId: bus.id, busName: bus.displayName };
    }

    function selectedRoute(selection) {
        const { address, idx } = selection;
        const bus = addressedBus(selection);
        const topic = bus?.subjects.find(t => t.id === address.topic);
        const sender = topic?.publishers.find(p => p.fileId === address.fileId && p.line === address.line);
        return sender && O.messageRoute(bus, topic, sender, idx);
    }

    const ATLAS_LISTS = { organPort: 'ports', atlasCell: 'cells', atlasRole: 'roles', atlasJob: 'jobs' };

    function selectedInOrgan(selection) {
        const { model, idx, address, home } = selection;
        if (!home) return undefined;
        return byId(selection, O.atlasAnatomy(model, idx, home)[ATLAS_LISTS[address.kind]]);
    }

    function selectedSite({ model, idx, address }) {
        const item = O.systemIndex(model, idx).byId.get(address.id);
        const route = item?.routes?.find(r => r.id === address.routeId);
        return route ? { ...item, route } : item;
    }

    const bareSelection = ({ address }) => ({ id: address.id });

    /** @type {Map<string, (selection: any) => any>} */
    const SELECTION_FINDERS = new Map([
        ['module', ({ idx, address }) => idx.modulesById.get(address.id)],
        ['file', ({ idx, address }) => idx.filesById.get(address.id)],
        ['function', ({ idx, address }) => idx.functionsById.get(address.id)],
        ['vessel', ({ idx, address }) => idx.vesselsById.get(address.id)],
        ['fileDependency', ({ idx, address }) => idx.fileDepsById.get(address.id)],
        ['entryPoint', ({ idx, address }) => idx.entryPointsById.get(address.id)],
        ['organ', s => byId(s, s.anatomy.organGroups)],
        ['externalExchange', s => byId(s, s.anatomy.externalExchanges)],
        ['securityControl', s => byId(s, s.anatomy.security?.controls)],
        ['securityBoundary', s => s.anatomy.security?.boundaryAssessments?.find(a => a.exchangeId === s.address.id)],
        ['messageBus', s => byId(s, s.anatomy.messageBuses)],
        ['shellInterface', s => byId(s, O.collectUnitInterfaces(s.model, s.idx,
            s.address.fileId ? 'file' : 'module', s.address.fileId || s.address.moduleId))],
        ['messageSubject', selectedSubject],
        ['messageRoute', selectedRoute],
        ...Object.keys(ATLAS_LISTS).map(kind => /** @type {[string, (selection: any) => any]} */ ([kind, selectedInOrgan])),
        ['systemView', s => byId(s, O.systemIndex(s.model, s.idx).views)],
        ['systemSite', selectedSite],
        ['systemBundle', s => byId(s, systemBundles(O.systemIndex(s.model, s.idx), new Set([s.address.layer]), null, s.visibility))],
        ['outline', bareSelection], ['systemIndex', bareSelection], ['backbone', bareSelection]
    ]);

    function resolveSelection(model, idx, address, visibility = null) {
        if (!model || !address) return null;
        const { kind } = address;
        const anatomy = model.anatomy || {};
        const home = address.organId && anatomy.organGroups?.find(group => group.id === address.organId);
        const item = SELECTION_FINDERS.get(kind)?.({ model, idx, address, visibility, anatomy, home });
        if (!item) return null;
        const mod = kind === 'module' ? item.id : item.moduleId;
        const organId = home && (!mod || home.moduleIds.includes(mod)) ? home.id : null;
        return { ...address, organId, item };
    }

    Object.assign(O, { systemBundles, selectionAddress, resolveSelection });
})(window["MVOrganism"]);
