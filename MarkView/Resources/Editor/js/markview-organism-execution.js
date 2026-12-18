// Evidence shared by the Systems inspector and map. Keep source paths independent
// of any recording or simulated version chosen in the inspector.
(function (O) {
    'use strict';

    const location = s => ({ filePath: s.path, line: s.line, endLine: s.endLine });
    function processActions(graph) {
        const nodes = new Map(graph.nodes.map(n => [n.id, n]));
        const incoming = new Map(graph.nodes.map(n => [n.id, []]));
        const outgoing = new Map(graph.nodes.map(n => [n.id, []]));
        for (const edge of graph.edges) {
            if (!nodes.has(edge.from) || !nodes.has(edge.to)) continue;
            outgoing.get(edge.from).push(edge);
            if (edge.kind !== 'return') incoming.get(edge.to).push(edge);
        }
        // Carry the lane through straight-line operations. Only an explicit join
        // with cited transitions closes the lanes. A return can point backwards.
        const pending = new Map(graph.nodes.map(n => [n.id, incoming.get(n.id).length]));
        const ready = graph.nodes.filter(n => !pending.get(n.id));
        const lanes = new Map(), actions = [];
        for (const node of ready) {
            const before = incoming.get(node.id);
            const join = node.kind === 'join' && before.length > 1 && node.sources.length &&
                before.every(e => e.sources.length && e.label);
            const lane = before.length === 1 ? lanes.get(before[0].id) : null;
            const source = node.sources[0] && location(node.sources[0]);
            const kind = node.kind === 'join' ? (join ? 'Join' : 'Order unknown') : node.kind;
            actions.push({ kind, label: node.title, source, lane, basis: join ?
                'ProcessGraph · ' + before.map(e => nodes.get(e.from).title + ' → ' + e.label).join(' · ') +
                    ' · ' + node.explanation : node.explanation,
                evidence: node.sources.slice(1).map(location) });
            for (const edge of outgoing.get(node.id)) {
                const target = nodes.get(edge.to);
                const nextLane = edge.kind === 'parallel' ? edge.id : lane;
                lanes.set(edge.id, nextLane);
                actions.push({ kind: edge.kind === 'return' ? 'Return / repeat' : edge.kind,
                    label: node.title + ' → ' + target.title, lane: nextLane,
                    source: edge.sources[0] && location(edge.sources[0]), basis: edge.label,
                    evidence: edge.sources.slice(1).map(location) });
                if (edge.kind === 'return') continue;
                pending.set(edge.to, pending.get(edge.to) - 1);
                if (!pending.get(edge.to)) ready.push(target);
            }
        }
        return actions;
    }

    function indexBehavior(model, idx, sites, files, add, point, enclosing) {
        const behavior = sites.behavior || {};
        const paths = new Map(), accesses = new Map(), triggers = new Map();
        const byFunction = new Map();
        const at = loc => loc && files.has(loc.filePath);
        function attach(map, id, value) {
            if (!id) return;
            if (!map.has(id)) map.set(id, []);
            map.get(id).push(value);
        }
        for (const graph of sites.processes || []) {
            const actions = processActions(graph);
            const points = actions.filter(a => at(a.source)).map(a => point(a.kind, a.source, a.label));
            if (!points.length) continue;
            add('control', 'ProcessGraph', graph.title, points, { actions,
                reason: 'Saved process · matched source hashes. Edge labels provide the order.' });
        }
        for (const trigger of behavior.triggers || []) {
            const target = idx.functionsById.get(trigger.target);
            if (!at(trigger.source)) continue;
            const points = [point('Registration', trigger.source, trigger.label)];
            if (target) points.push(point('Handler', target.sourceLocation, target.name));
            const entry = add('control', trigger.kind, trigger.label, points,
                { handlerId: target?.id, gap: target ? '' : 'Handler unresolved' });
            attach(triggers, target?.id, entry);
        }
        for (const raw of behavior.resources || []) {
            const members = raw.accesses.filter(a => at(a.source));
            if (!members.length) continue;
            const known = raw.declarations.length === 1 && at(raw.declarations[0]);
            const declaration = known ? point('Resource', raw.declarations[0], raw.name) : null;
            const resource = { ...raw, accesses: members, declaration, entries: [] };
            for (const access of members) {
                const action = point(access.role, access.source, access.operation + (access.key ? ' · ' + access.key : ''));
                const points = access.role === 'Write' ? [action, declaration] : [declaration, action];
                const entry = add('state', raw.kind, raw.name, points, {
                    access, resource, gap: known ? '' : raw.declarations.length > 1 ? 'Owner ambiguous' : 'Owner unknown in scope'
                });
                resource.entries.push(entry);
                attach(accesses, access.functionId, entry);
            }
        }
        for (const fn of model.functions) {
            const actions = [...behavior.paths?.[fn.id] || []];
            for (const call of fn.directCalls || []) {
                if (!call.functionId || actions.some(a => a.kind === 'Call' && a.source.line === call.source.line)) continue;
                actions.push({ kind: 'Call', source: call.source, target: call.functionId, label: call.expression });
            }
            for (const entry of accesses.get(fn.id) || []) {
                const { access } = entry;
                actions.push({ kind: access.role, label: access.operation, source: access.source, entry });
            }
            if (actions.length) byFunction.set(fn.id, actions);
        }
        for (const port of sites.ports || []) {
            if (port.direction !== 'outbound' || !at(port.source)) continue;
            const fn = enclosing(port.source);
            attach(byFunction, fn?.id, { kind: port.mechanism === 'Queue' ? 'Enqueue' : 'Send',
                source: port.source, label: port.operation + ' · ' + (port.destination || 'Unknown destination') });
        }
        for (const fn of model.functions) {
            const actions = byFunction.get(fn.id) || [];
            if (!at(fn.sourceLocation) || !(actions.length || fn.isPublicInterface || fn.isEntryPoint || triggers.has(fn.id))) continue;
            actions.sort((a, b) => a.source.line - b.source.line);
            const label = fn.qualifiedName || fn.name;
            const points = [point('Entry', fn.sourceLocation, label), ...actions.map(a => point(a.kind, a.source, a.label))];
            const path = add('control', fn.isPublicInterface ? 'Public method' : 'Function', label, points,
                { fn, actions, gap: actions.length ? '' : 'No further supported operation' });
            paths.set(fn.id, path);
        }
        return { paths, accesses, triggers };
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

    function versionLinks(occurrences) {
        const row = op => JSON.stringify([op.namespace, op.table, op.key]);
        const identified = op => [op.namespace, op.table, op.key].every(knownToken);
        const hidden = (op, fields) => fields.filter(field => redacted(op[field]?.trim?.())).map(field => field + ' redacted').join(' · ');
        const writers = new Map();
        for (const op of occurrences) {
            if (op.role !== 'Write' || !identified(op)) continue;
            const id = row(op);
            if (!writers.has(id)) writers.set(id, []);
            writers.get(id).push(op);
        }
        return occurrences.filter(op => op.role === 'Read').map(read => {
            const group = identified(read) && writers.get(row(read)) || [];
            const missing = (reason, fields = []) => ({ read, candidates: group.length,
                reason: [reason, hidden(read, fields)].filter(Boolean).join(' · ') });
            if (!identified(read) || read.failed) return missing('Read or resource unconfirmed', ['namespace', 'table', 'key']);
            if (!group.length) return missing('No write for this row');
            if (!knownToken(read.version)) return missing('Version unknown', ['version']);
            const matches = group.filter(op => !op.failed && op.committed && op.version === read.version);
            if (matches.length > 1) return missing('Ambiguous committed version');
            if (!matches.length) return missing('No matching committed version');
            const writer = matches[0];
            if (read.writer && read.writer !== writer.id) return missing('Conflicting writer identifier');
            if (writer.end > read.start || read.span && (!Number.isFinite(writer.end) || !Number.isFinite(read.start))) return missing('Commit order unconfirmed');
            return { read, writer, candidates: group.length, reason: read.origin + ' · ' + writer.id + ' → ' + read.id +
                ' · ' + read.namespace + ' · ' + read.table + ' · ' + read.key + ' · committed version ' + read.version };
        });
    }

    function observedAccesses(resource, recording, snapshot) {
        if (!recording || recording.snapshotId !== snapshot) return [];
        const result = [];
        for (const span of recording.spans || []) {
            const a = span.attributes || {}, res = span.resolution || {};
            if (a['db.collection.name'] !== resource.name || res.status !== 'mapped') continue;
            const matches = resource.accesses.filter(op => op.source.filePath === res.filePath &&
                op.source.line === span.codeLineNumber && (!res.functionId || res.functionId === op.functionId) &&
                op.operation === a['db.operation.name']?.toUpperCase());
            if (matches.length !== 1) continue;
            const access = matches[0], key = a['markview.state.key'];
            const conflict = access.key && key !== access.key || access.transaction?.some(s => s.role === 'ROLLBACK');
            result.push({ id: span.spanKey, span, origin: 'Observed · span attributes', access, role: access.role,
                namespace: a['db.namespace'], table: resource.name, key, version: a['markview.state.version'],
                committed: a['markview.state.committed'] === 'true', writer: a['markview.state.writer'],
                failed: conflict || span.statusCode === 'error' || span.events?.some(e => e.name === 'exception'), start: span.startOffsetMs, end: span.endOffsetMs });
        }
        return result;
    }

    Object.assign(O, { indexBehavior, processActions, redacted, versionLinks, observedAccesses });
})(window["MVOrganism"]);
