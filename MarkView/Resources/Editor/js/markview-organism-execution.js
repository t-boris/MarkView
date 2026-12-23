// Evidence shared by the Systems inspector and map. Keep source paths independent
// of any recording or simulated version chosen in the inspector.
(function (O) {
    'use strict';

    const location = s => ({ filePath: s.path, line: s.line, endLine: s.endLine });

    function graphEdges(graph, nodes) {
        const incoming = new Map(graph.nodes.map(n => [n.id, []]));
        const outgoing = new Map(graph.nodes.map(n => [n.id, []]));
        for (const edge of graph.edges) {
            if (!nodes.has(edge.from) || !nodes.has(edge.to)) continue;
            outgoing.get(edge.from).push(edge);
            if (edge.kind !== 'return') incoming.get(edge.to).push(edge);
        }
        return { incoming, outgoing };
    }

    function processActions(graph) {
        const nodes = new Map(graph.nodes.map(n => [n.id, n]));
        const { incoming, outgoing } = graphEdges(graph, nodes);
        // Carry the lane through straight-line operations. Only an explicit join
        // with cited transitions closes the lanes. A return can point backwards.
        const pending = new Map(graph.nodes.map(n => [n.id, incoming.get(n.id).length]));
        const ready = graph.nodes.filter(n => !pending.get(n.id));
        const lanes = new Map(), actions = [];
        for (const node of ready) {
            const before = incoming.get(node.id);
            const lane = before.length === 1 ? lanes.get(before[0].id) : null;
            actions.push(nodeAction(node, { before, lane, nodes }));
            for (const edge of outgoing.get(node.id)) {
                const target = nodes.get(edge.to);
                const nextLane = edge.kind === 'parallel' ? edge.id : lane;
                lanes.set(edge.id, nextLane);
                actions.push(edgeAction(node, edge, target, nextLane));
                if (edge.kind === 'return') continue;
                pending.set(edge.to, pending.get(edge.to) - 1);
                if (!pending.get(edge.to)) ready.push(target);
            }
        }
        return actions;
    }

    function closesLanes(node, before) {
        return node.kind === 'join' && before.length > 1 && node.sources.length &&
            before.every(e => e.sources.length && e.label);
    }

    function nodeAction(node, { before, lane, nodes }) {
        const join = closesLanes(node, before);
        const source = node.sources[0] && location(node.sources[0]);
        const basis = join ? 'ProcessGraph · ' + before.map(e => nodes.get(e.from).title + ' → ' + e.label).join(' · ') +
            ' · ' + node.explanation : node.explanation;
        return { kind: nodeKind(node, join), label: node.title, source, lane, basis,
            evidence: node.sources.slice(1).map(location) };
    }

    function nodeKind(node, join) {
        if (node.kind !== 'join') return node.kind;
        return join ? 'Join' : 'Order unknown';
    }

    function edgeAction(node, edge, target, lane) {
        return { kind: edge.kind === 'return' ? 'Return / repeat' : edge.kind,
            label: node.title + ' → ' + target.title, lane,
            source: edge.sources[0] && location(edge.sources[0]), basis: edge.label,
            evidence: edge.sources.slice(1).map(location) };
    }

    function attach(map, id, value) {
        if (!id) return;
        if (!map.has(id)) map.set(id, []);
        map.get(id).push(value);
    }

    // `survey` is the source site scan of the Systems projection: model, idx, sites,
    // files and the add, point and enclosing functions.
    function indexBehavior(survey) {
        const behavior = survey.sites.behavior || {};
        const scan = { ...survey, behavior, at: loc => loc && survey.files.has(loc.filePath),
            paths: new Map(), accesses: new Map(), triggers: new Map() };
        addProcesses(scan);
        addTriggers(scan);
        addResources(scan);
        const byFunction = functionActions(scan);
        addPortActions(scan, byFunction);
        addFunctionPaths(scan, byFunction);
        const { paths, accesses, triggers } = scan;
        return { paths, accesses, triggers };
    }

    function addProcesses({ sites, at, add, point }) {
        for (const graph of sites.processes || []) {
            const actions = processActions(graph);
            const points = actions.filter(a => at(a.source)).map(a => point(a.kind, a.source, a.label));
            if (!points.length) continue;
            add('control', 'ProcessGraph', graph.title, points, { actions,
                reason: 'Saved process · matched source hashes. Edge labels provide the order.' });
        }
    }

    function addTriggers({ behavior, idx, at, add, point, triggers }) {
        for (const trigger of behavior.triggers || []) {
            const target = idx.functionsById.get(trigger.target);
            if (!at(trigger.source)) continue;
            const points = [point('Registration', trigger.source, trigger.label)];
            if (target) points.push(point('Handler', target.sourceLocation, target.name));
            const entry = add('control', trigger.kind, trigger.label, points,
                { handlerId: target?.id, gap: target ? '' : 'Handler unresolved' });
            attach(triggers, target?.id, entry);
        }
    }

    function addResources(scan) {
        for (const raw of scan.behavior.resources || []) {
            const members = raw.accesses.filter(a => scan.at(a.source));
            if (members.length) addResource(scan, raw, members);
        }
    }

    function addResource({ at, add, point, accesses }, raw, members) {
        const known = raw.declarations.length === 1 && at(raw.declarations[0]);
        const declaration = known ? point('Resource', raw.declarations[0], raw.name) : null;
        const resource = { ...raw, accesses: members, declaration, entries: [] };
        const gap = known ? '' : ownerGap(raw);
        for (const access of members) {
            const action = point(access.role, access.source, access.operation + (access.key ? ' · ' + access.key : ''));
            const points = access.role === 'Write' ? [action, declaration] : [declaration, action];
            const entry = add('state', raw.kind, raw.name, points, { access, resource, gap });
            resource.entries.push(entry);
            attach(accesses, access.functionId, entry);
        }
    }

    function ownerGap(raw) {
        return raw.declarations.length > 1 ? 'Owner ambiguous' : 'Owner unknown in scope';
    }

    function functionActions(scan) {
        const byFunction = new Map();
        for (const fn of scan.model.functions) {
            const actions = actionsOf(scan, fn);
            if (actions.length) byFunction.set(fn.id, actions);
        }
        return byFunction;
    }

    // The recorded path of a function, its resolved calls and its resource accesses.
    function actionsOf({ behavior, accesses }, fn) {
        const actions = [...behavior.paths?.[fn.id] || []];
        for (const call of fn.directCalls || []) {
            if (!call.functionId || actions.some(a => a.kind === 'Call' && a.source.line === call.source.line)) continue;
            actions.push({ kind: 'Call', source: call.source, target: call.functionId, label: call.expression });
        }
        for (const entry of accesses.get(fn.id) || []) {
            const { access } = entry;
            actions.push({ kind: access.role, label: access.operation, source: access.source, entry });
        }
        return actions;
    }

    function addPortActions({ sites, at, enclosing }, byFunction) {
        for (const port of sites.ports || []) {
            if (port.direction !== 'outbound' || !at(port.source)) continue;
            const fn = enclosing(port.source);
            attach(byFunction, fn?.id, { kind: port.mechanism === 'Queue' ? 'Enqueue' : 'Send',
                source: port.source, label: port.operation + ' · ' + (port.destination || 'Unknown destination') });
        }
    }

    function addFunctionPaths(scan, byFunction) {
        for (const fn of scan.model.functions) {
            const actions = byFunction.get(fn.id) || [];
            if (scan.at(fn.sourceLocation) && hasPath(scan, fn, actions)) addFunctionPath(scan, fn, actions);
        }
    }

    function hasPath({ triggers }, fn, actions) {
        return actions.length || fn.isPublicInterface || fn.isEntryPoint || triggers.has(fn.id);
    }

    function addFunctionPath({ add, point, paths }, fn, actions) {
        actions.sort((a, b) => a.source.line - b.source.line);
        const label = fn.qualifiedName || fn.name;
        const points = [point('Entry', fn.sourceLocation, label), ...actions.map(a => point(a.kind, a.source, a.label))];
        const path = add('control', fn.isPublicInterface ? 'Public method' : 'Function', label, points,
            { fn, actions, gap: actions.length ? '' : 'No further supported operation' });
        paths.set(fn.id, path);
    }

    // Both inputs are scoped to one table and one run. A matching key, elapsed
    // time, common caller or COMMIT statement alone never establishes a read.
    // The importer and producers write this in place of a suppressed value.
    // A redacted value is never an identity: two of them cannot be compared.
    const redacted = value => value === '[REDACTED]';

    function knownToken(value) {
        return typeof value === 'string' && !!value.trim() && !redacted(value.trim()) &&
            !/^(?:unknown|unresolved|null|undefined|\?)$/i.test(value.trim());
    }

    const rowKey = op => JSON.stringify([op.namespace, op.table, op.key]);
    const identified = op => [op.namespace, op.table, op.key].every(knownToken);
    const hidden = (op, fields) => fields.filter(field => redacted(op[field]?.trim?.())).map(field => field + ' redacted').join(' · ');

    function writersByRow(occurrences) {
        const writers = new Map();
        for (const op of occurrences) {
            if (op.role !== 'Write' || !identified(op)) continue;
            attach(writers, rowKey(op), op);
        }
        return writers;
    }

    function versionLinks(occurrences) {
        const writers = writersByRow(occurrences);
        return occurrences.filter(op => op.role === 'Read').map(read => versionLink(read, writers));
    }

    function versionLink(read, writers) {
        const group = identified(read) && writers.get(rowKey(read)) || [];
        const matches = group.filter(op => !op.failed && op.committed && op.version === read.version);
        const doubt = linkDoubt(read, group, matches);
        if (doubt) {
            const [reason, fields = []] = doubt;
            return { read, candidates: group.length, reason: [reason, hidden(read, fields)].filter(Boolean).join(' · ') };
        }
        const writer = matches[0];
        return { read, writer, candidates: group.length, reason: read.origin + ' · ' + writer.id + ' → ' + read.id +
            ' · ' + read.namespace + ' · ' + read.table + ' · ' + read.key + ' · committed version ' + read.version };
    }

    // Why no single writer can be named: the reason and the fields that may be redacted.
    function linkDoubt(read, group, matches) {
        if (!identified(read) || read.failed) return ['Read or resource unconfirmed', ['namespace', 'table', 'key']];
        if (!group.length) return ['No write for this row'];
        if (!knownToken(read.version)) return ['Version unknown', ['version']];
        if (matches.length > 1) return ['Ambiguous committed version'];
        if (!matches.length) return ['No matching committed version'];
        return writerDoubt(read, matches[0]);
    }

    function writerDoubt(read, writer) {
        if (read.writer && read.writer !== writer.id) return ['Conflicting writer identifier'];
        if (writer.end > read.start || read.span && (!Number.isFinite(writer.end) || !Number.isFinite(read.start))) return ['Commit order unconfirmed'];
        return null;
    }

    function observedAccesses(resource, recording, snapshot) {
        if (!recording || recording.snapshotId !== snapshot) return [];
        const result = [];
        for (const span of recording.spans || []) {
            const access = observedOperation(resource, span);
            if (access) result.push(observedAccess(resource, access, span));
        }
        return result;
    }

    // The one source operation a mapped span ran against this resource.
    function observedOperation(resource, span) {
        const a = span.attributes || {}, res = span.resolution || {};
        if (a['db.collection.name'] !== resource.name || res.status !== 'mapped') return null;
        const matches = resource.accesses.filter(op => op.source.filePath === res.filePath &&
            op.source.line === span.codeLineNumber && (!res.functionId || res.functionId === op.functionId) &&
            op.operation === a['db.operation.name']?.toUpperCase());
        return matches.length === 1 ? matches[0] : null;
    }

    function observedAccess(resource, access, span) {
        const a = span.attributes || {};
        const key = a['markview.state.key'];
        return { id: span.spanKey, span, origin: 'Observed · span attributes', access, role: access.role,
            namespace: a['db.namespace'], table: resource.name, key, version: a['markview.state.version'],
            committed: a['markview.state.committed'] === 'true', writer: a['markview.state.writer'],
            failed: conflicts(access, key) || spanFailed(span), start: span.startOffsetMs, end: span.endOffsetMs };
    }

    function conflicts(access, key) {
        return access.key && key !== access.key || access.transaction?.some(s => s.role === 'ROLLBACK');
    }

    function spanFailed(span) {
        return span.statusCode === 'error' || span.events?.some(e => e.name === 'exception');
    }

    Object.assign(O, { indexBehavior, processActions, redacted, versionLinks, observedAccesses });
})(window["MVOrganism"]);
