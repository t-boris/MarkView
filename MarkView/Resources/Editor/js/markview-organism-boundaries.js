// Organ boundaries: what a proposed grouping would change, which boundary a recorded span
// crosses, and which map rows stand for a selected item.
(function (O) {
    'use strict';

    // Read the resolver's groups without replaying rules or matching source names in the page.
    function boundaryOrigin(group) {
        return group.projectDefined ? 'Project-defined' + (group.shared ? ' · Shared' : '') : 'Inferred';
    }

    const groupLabel = group => group.name + (group.shared ? ' (shared)' : '');

    function memberPath(idx, id) {
        const fn = idx.functionsById.get(id);
        return fn ? fn.filePath + ' · ' + (fn.qualifiedName || fn.name) : idx.modulesById.get(id)?.modulePath || id;
    }

    function boundaryImpact(model, nextGroups) {
        const idx = O.indexModel(model), anatomy = model.anatomy;
        const impact = { model, idx, nextGroups,
            before: O.organOwners(anatomy.organGroups), after: O.organOwners(nextGroups),
            affected: new Set(), changed: new Set() };
        movedFunctions(impact);
        movedModules(impact);
        return { members: impactMembers(impact), connections: impactConnections(impact) };
    }

    function movedFunctions({ model, before, after, affected, changed }) {
        for (const fn of model.functions) {
            if (!before.has(fn.id) && !after.has(fn.id)) continue;
            const a = before.get(fn.id) || before.get(fn.moduleId);
            const b = after.get(fn.id) || after.get(fn.moduleId);
            if (!a || !b) continue;
            if (a.id !== b.id || before.has(fn.id) !== after.has(fn.id)) {
                affected.add(a.id);
                affected.add(b.id);
                changed.add(fn.id);
            }
            before.set(fn.id, a);
            after.set(fn.id, b);
        }
    }

    function movedModules({ model, before, after, affected }) {
        for (const mod of model.modules) {
            const a = before.get(mod.id), b = after.get(mod.id);
            if (a.id === b.id && groupLabel(a) === groupLabel(b) && a.projectDefined === b.projectDefined) continue;
            affected.add(a.id);
            affected.add(b.id);
        }
    }

    function impactMembers(impact) {
        const { model, nextGroups, before, after, affected } = impact;
        const members = [];
        for (const group of [...model.anatomy.organGroups, ...nextGroups]) {
            if (!affected.has(group.id) || members.some(row => row.id === group.id)) continue;
            members.push({ id: group.id,
                before: describeGroup(impact, group.id, model.anatomy.organGroups, before),
                after: describeGroup(impact, group.id, nextGroups, after) });
        }
        return members;
    }

    function describeGroup({ idx, changed }, groupId, groups, owners) {
        const g = groups.find(item => item.id === groupId);
        if (!g) return '—';
        const ids = new Set([...g.moduleIds, ...(g.functionIds || [])]);
        for (const id of changed) if (owners.get(id)?.id === g.id) ids.add(id);
        return groupLabel(g) + ' · ' + boundaryOrigin(g) + ' · ' + Array.from(ids, id => memberPath(idx, id)).join(', ');
    }

    function connectionLedger({ idx, before, after }) {
        const connections = [], seen = new Set();
        const endpoint = id => before.has(id) ? id : idx.functionsById.get(id)?.moduleId || id;
        function edge(source, target, title, peer = '', direction = '') {
            const ends = { a: endpoint(source), b: endpoint(target), peer, direction };
            if (!hasOwners(before, after, ends)) return;
            const old = describeEdge(before, ends), next = describeEdge(after, ends);
            if (old === next && sameOwners(before, after, ends)) return;
            const name = title + ' · ' + memberPath(idx, ends.a) + (peer ? '' : ' → ' + memberPath(idx, ends.b));
            if (!seen.has(name)) connections.push({ title: name, before: old, after: next });
            seen.add(name);
        }
        return { connections, edge };
    }

    function hasOwners(before, after, { a, b, peer }) {
        return before.has(a) && after.has(a) && Boolean(peer || (before.has(b) && after.has(b)));
    }

    function sameOwners(before, after, { a, b, peer }) {
        return before.get(a).id === after.get(a).id && Boolean(peer || before.get(b).id === after.get(b).id);
    }

    function describeEdge(owners, { a, b, peer, direction }) {
        const start = owners.get(a), end = owners.get(b);
        if (peer) {
            if (direction === 'inbound' || direction === 'subscribe') return peer + ' → ' + groupLabel(start);
            if (direction === 'outbound' || direction === 'publish') return groupLabel(start) + ' → ' + peer;
            return groupLabel(start) + ' ↔ ' + peer;
        }
        return start.id === end.id ? 'Internal · ' + groupLabel(start) : groupLabel(start) + ' → ' + groupLabel(end);
    }

    function impactConnections(impact) {
        const { model, idx } = impact;
        const ledger = connectionLedger(impact);
        const at = O.memberAt(idx);
        vesselAndCallEdges(model, idx, ledger.edge);
        busEdges(model, at, ledger.edge);
        for (const ex of model.anatomy.externalExchanges || []) {
            for (const id of ex.connectedModuleIds) ledger.edge(id, null, ex.direction, ex.peerName, ex.direction);
        }
        for (const route of O.systemIndex(model, idx).rows) transportEdges(route, at, ledger.edge);
        for (const ep of idx.entryPointsById.values()) ledger.edge(at(ep), null, 'Entry point', ep.name, 'inbound');
        return ledger.connections;
    }

    function vesselAndCallEdges(model, idx, edge) {
        const channels = O.anatomyChannelMap(model);
        for (const v of model.moduleVessels) {
            const ch = O.resolveVesselChannel(v, model, channels);
            edge(v.sourceModuleId, v.targetModuleId, O.classifyChannelInfo(v, ch).badgeLabel);
        }
        for (const fn of model.functions) for (const call of fn.directCalls || []) {
            const to = idx.functionsById.get(call.functionId);
            if (to) edge(fn.id, to.id, fn.name + ' → ' + to.name);
        }
    }

    function busEdges(model, at, edge) {
        for (const bus of model.anatomy.messageBuses || []) {
            const subjects = new Map(bus.subjects.map(t => [t.id, t.subject]));
            for (const route of bus.deliveries) edge(route.sourceFunctionId || route.sourceModuleId,
                route.targetFunctionId || route.targetModuleId,
                bus.displayName + ' · ' + subjects.get(route.subjectId));
            for (const t of bus.subjects) for (const site of [...t.publishers, ...t.subscribers]) {
                edge(at(site), null, site.role + ' · ' + t.subject, bus.displayName, site.role);
            }
        }
    }

    function transportEdges(route, at, edge) {
        if (route.layer !== 'transport' || !(route.send || route.receive)) return;
        const [start, ...ends] = route.points;
        const title = route.mechanism + ' · ' + route.label;
        if (route.send && route.receive) {
            for (const end of ends) edge(at(start.source), at(end.source), title);
        } else {
            edge(at(start.source), null, title, route.peer || route.gap, route.send ? 'outbound' : 'inbound');
        }
    }

    function mapOccurrences(rows, hit) {
        const id = occurrenceId(hit);
        const loc = hit.item?.site || hit.item?.sourceLocation || hit.item?.points?.[0]?.source;
        let matches = rows.filter(row => row.id === id || row.entryId === id || isAtSite(row.source, loc));
        if (!matches.length) matches = rows.filter(row => row.fnId === id || isCitedByCell(row, hit));
        const exact = matches.filter(row => row.id === id);
        if (exact.length) return exact;
        const endpoints = matches.filter(row => row.entryId === id);
        return endpoints.length ? endpoints : matches;
    }

    // A port of an organ stands for the system row behind it.
    function occurrenceId(hit) {
        return hit.kind === 'organPort' && hit.item.target.kind === 'systemSite' ? hit.item.target.item.id : hit.id;
    }

    function isAtSite(source, loc) {
        return loc?.filePath && loc?.line && source?.filePath === loc.filePath && source?.line === loc.line;
    }

    function isCitedByCell(row, hit) {
        return hit.kind === 'atlasCell' && row.source && hit.item.roles.some(role =>
            role.site.filePath === row.source.filePath && role.site.line === row.source.line);
    }

    function recordedBoundaries(model, recording) {
        const rows = new Map();
        if (!recording || model?.snapshotId !== recording.snapshotId) return rows;
        const homes = O.organOwners(model.anatomy?.organGroups || []);
        const spans = recording.spans || [];
        const byId = new Map(spans.map(s => [s.traceId + ':' + s.spanId, s]));
        const home = span => {
            const target = span && O.spanTargetInfo(span);
            return target?.mapped && (homes.get(target.functionId) || homes.get(target.moduleId));
        };
        for (const span of spans) {
            const parent = span.parentSpanId && byId.get(span.traceId + ':' + span.parentSpanId);
            rows.set(span.spanKey, boundaryText(Boolean(span.parentSpanId), home(parent), home(span)));
        }
        return rows;
    }

    const originName = group => group.name + ' (' + boundaryOrigin(group) + ')';

    function boundaryText(hasParent, from, to) {
        const text = to ? originName(to) : 'Unknown boundary';
        if (!hasParent) return text;
        if (!from || !to) return 'Unresolved · ' + (from ? originName(from) : '?') + ' → ' + text;
        return from.id === to.id ? 'Internal · ' + text : 'Crossing · ' + originName(from) + ' → ' + text;
    }

    Object.assign(O, { mapOccurrences, boundaryOrigin, boundaryImpact, recordedBoundaries });
})(window["MVOrganism"]);
