// Project source sites onto the current organ boundaries. A logical route can
// have two physical ports. The peer has no implied implementation or execution.
(function (O) {
    'use strict';

    function indexExchange(model, idx, files, rows, paths, add, point, enclosing) {
        const anatomy = model.anatomy || {}, sites = anatomy.sites || {};
        const entries = [], gates = new Map(), inputs = new Map(), callers = new Map();
        const at = loc => loc && files.has(loc.filePath);
        function attach(map, key, item) {
            if (!key) return;
            if (!map.has(key)) map.set(key, []);
            if (!map.get(key).includes(item)) map.get(key).push(item);
        }
        for (const path of paths.values()) {
            for (const action of path.actions) if (action.kind === 'Call') attach(callers, action.target, path);
        }
        for (const check of sites.checks || []) {
            if (!at(check.source) || !at(check.entry)) continue;
            const fn = idx.functionsById.get(check.functionId);
            if (check.functionId && !fn) continue;
            const name = fn?.name || 'Inline handler';
            const gate = add('protection', check.kind, check.rule + ' · ' + name,
                [point('Check', check.source, check.condition)], { check, handlerId: fn?.id, protects: [] });
            attach(gates, O.siteKey(check.entry), gate);
        }
        const resources = new Map(), types = new Map();
        for (const resource of sites.behavior?.resources || []) {
            if (resource.kind !== 'File') continue;
            for (const access of resource.accesses) attach(resources, O.siteKey(access.source), resource.name);
        }
        for (const type of sites.declarations || []) {
            attach(types, type.source.filePath + '|' + type.name, type);
        }
        const protocol = new Set(['HTTP', 'gRPC', 'Bridge', 'Queue', 'IPC']);
        // The drawn outside node of a boundary operation. The anatomy names its outside peers by transport, by the
        // modules they touch and by the source lines that prove them; an operation belongs to the peer of its own
        // transport that is proven on its line, else in its file, else that touches its module. No peer: no node.
        const carriers = { HTTP: 'httpRpc', gRPC: 'grpc', Bridge: 'bridge', Queue: 'ipcQueue', IPC: 'ipcQueue',
            Database: 'storage', File: 'storage' };
        const stores = { Database: 'database', File: 'filesystem' };
        const outside = (anatomy.externalExchanges || []).slice().sort((a, b) => a.id < b.id ? -1 : 1);
        function outsideNode(kind, direction, actor, hub) {
            const carrier = hub ? 'messageBus' : carriers[kind];
            const source = actor.source;
            const way = e => e.direction === direction || e.direction === 'bidirectional';
            const proof = (e, exact) => (e.evidence || []).some(v =>
                v.filePath === source.filePath && (!exact || v.line === source.line));
            const peers = outside.filter(e => e.transport === carrier && (!stores[kind] || e.peerKind === stores[kind]));
            const pick = test => peers.find(e => way(e) && test(e)) || peers.find(test);
            return (pick(e => proof(e, true)) || pick(e => proof(e, false)) ||
                pick(e => (e.connectedModuleIds || []).includes(actor.moduleId)))?.id || null;
        }
        const brokers = new Map(), connections = new Map();
        const operations = new Map();
        function exchange(kind, operation, peer, direction, source, format, options = {}) {
            if (!at(source)) return null;
            const names = kind === 'File' && resources.get(O.siteKey(source));
            if (names?.length === 1) peer += ' · ' + names[0];
            const actor = point(direction, source, operation);
            const inbound = direction === 'inbound';
            const label = (inbound ? 'In · ' : 'Out · ') + operation;
            const key = JSON.stringify([kind, label, O.siteKey(source), peer]);
            if (operations.has(key)) return operations.get(key);
            const local = enclosing(source);
            const handler = options.handler;
            const participant = handler || (!options.registration && local);
            const points = [actor];
            if (participant) points.push(point(inbound ? 'Handler' : 'Caller', participant.sourceLocation, participant.name));
            if (options.inline) points.push(point('Handler', source, 'Inline handler'));
            // The declaration must be local and unique. Cross-module types
            // already have their own resolved contract links.
            const type = options.input || (options.request && /: *(\w+)$/.exec(format || '')?.[1]);
            const declarations = type && types.get(source.filePath + '|' + type);
            const boundary = { direction, operation, format: format || 'Format unknown', participant,
                declaration: declarations?.length === 1 ? declarations[0] : null,
                initiator: inbound ? peer : actor.home?.name, replies: [], ...options };
            const entry = add('exchange', kind, label, points, { peer, boundary,
                exchangeId: outsideNode(kind, direction, actor, options.hub),
                gap: options.gap || (options.registration && !participant && !options.inline ? 'Handler unresolved' : '') });
            if (!entry) return null;
            entries.push(entry);
            operations.set(key, entry);
            if (inbound && !options.request) {
                attach(inputs, participant?.id, entry);
                const start = options.inline ? source : handler?.sourceLocation;
                if (start) entry.gates = (gates.get(O.siteKey(start)) || []).filter(g =>
                    options.inline ? !g.check.functionId : g.check.functionId === handler.id);
                for (const guard of entry.gates || []) guard.protects.push(entry);
            }
            if (options.request) options.request.boundary.replies.push(entry);
            return entry;
        }
        const links = rows.filter(e => e.layer === 'transport');
        for (const port of sites.ports || []) {
            if (!at(port.source) || port.direction !== 'provider') continue;
            const bus = anatomy.messageBuses?.find(b => b.technology === port.mechanism.toLowerCase());
            const broker = exchange(port.mechanism, port.operation, 'External broker · ' + (port.destination || 'address unknown'),
                'outbound', port.source, 'Connection', { hub: bus, gap: !port.destination ? 'Broker address unknown' : '' });
            if (broker && bus) {
                attach(brokers, bus.id, broker);
                connections.set(O.siteKey(port.source), broker);
            }
        }
        function message(link, endpoint, subject, inbound) {
            if (!endpoint) return;
            const { bus } = link;
            const handler = idx.functionsById.get(endpoint.code?.handlerId);
            const operation = endpoint.role + ' · ' + subject.subject;
            const format = endpoint.code?.payload || (bus.technology === 'nats' ? 'Message bytes' : 'Message format unknown');
            const connection = endpoint.code?.connection && connections.get(O.siteKey(endpoint.code.connection));
            const entry = exchange(bus.displayName, operation, 'External broker · ' + (endpoint.code?.broker || bus.displayName),
                inbound ? 'inbound' : 'outbound', endpoint, format, { hub: bus, handler, registration: inbound,
                    gap: subject.unresolved ? 'Dynamic subject' : '', connections: connection ? [connection] : [] });
            if (entry) (link.exchanges ||= []).push(entry);
        }
        function replies(request, link, inward) {
            if (!request) return;
            const { mechanism, receive, send } = link;
            const data = request.boundary;
            function reply(source, format, operation) {
                exchange(mechanism, 'Response · ' + data.operation, request.peer, inward ? 'outbound' : 'inbound',
                    source, format, { request, initiator: data.initiator, responseOperation: operation,
                        signature: data.signature, opaque: data.opaque });
            }
            for (const item of link.reply || []) {
                if (inward !== (item.operation === 'Read response')) reply(item.source, item.response, item.operation);
            }
            if (mechanism === 'gRPC' && receive?.response && send) {
                reply(send.source, receive.response + ' · Protobuf', 'Declared response · ' + receive.pattern);
            }
        }
        for (const link of links) {
            const { send, receive, mechanism, label } = link;
            if (link.bus) {
                message(link, link.sender, link.subject, false);
                message(link, link.site, link.listener || link.subject, true);
                continue;
            }
            if (!send && !receive) continue;
            const signature = receive?.direction === 'interface' ? receive : null;
            const target = idx.functionsById.get(link.receiverId);
            const physical = protocol.has(mechanism);
            if (receive && !signature) {
                const peer = !physical ? receive.destination : mechanism === 'HTTP' ? 'HTTP client' :
                    mechanism === 'Queue' ? 'External broker · Queue' : mechanism + ' sender';
                const ipcRequest = mechanism === 'IPC' && receive.operation === 'handle';
                const request = exchange(mechanism, physical ? label : receive.operation, peer, 'inbound', receive.source,
                    receive.request || receive.format || (ipcRequest && send?.request), { handler: target, registration: !!(physical || receive.handler || receive.inlineHandler),
                        inline: receive.inlineHandler, contract: receive.contractSource, transport: link, input: receive.inputType,
                        route: receive.destination, requestKind: mechanism === 'HTTP' || ipcRequest });
                if (request) (link.exchanges ||= []).push(request);
                replies(request, link, true);
            }
            // A matching local route is a transport candidate. A protobuf
            // declaration alone never resolves a remote service implementation.
            if (!send || receive && !signature && mechanism !== 'Queue') continue;
            const peer = mechanism === 'Queue' ? 'External broker · Queue' : send.destination || 'Unknown peer';
            const operation = physical ? label : send.operation;
            const format = signature ? signature.request + ' · Protobuf' : send.request || send.format;
            const opaque = mechanism === 'gRPC' || mechanism === 'HTTP';
            const request = exchange(mechanism, operation, peer, 'outbound', send.source, format, {
                signature, transport: link, opaque, input: send.inputType, requestKind: opaque,
                gap: !send.destination ? 'Destination unknown' : '' });
            if (request) (link.exchanges ||= []).push(request);
            replies(request, link, false);
        }
        for (const resource of sites.behavior?.resources || []) {
            if (resource.kind !== 'Database') continue;
            for (const access of resource.accesses) {
                const peer = (resource.client || 'Database') + ' · ' + resource.name;
                const query = exchange('Database', access.operation + ' · ' + resource.name, peer, 'outbound',
                    access.source, 'SQL', { opaque: true, requestKind: access.role === 'Read', gap: 'Hosting unknown' });
                if (query && access.role === 'Read') exchange('Database', 'Result · ' + resource.name, peer, 'inbound',
                    access.source, 'Rows · shape unknown', { request: query, initiator: query.boundary.initiator,
                        responseOperation: 'Query result', opaque: true });
            }
        }
        const byOperation = new Map();
        for (const entry of entries) {
            attach(byOperation, O.siteKey(entry.points[0].source), entry);
            const { participant, transport, request } = entry.boundary;
            if (transport?.joints) entry.joints = transport.joints;
            if (request) continue;
            if (!participant) {
                if (entry.boundary.direction !== 'inbound') continue;
                const actions = (entry.gates || []).map(g => ({ kind: 'Check', label: g.check.rule, source: g.check.source, entry: g }));
                entry.boundary.path = add('control', 'External input', entry.label, entry.points,
                    { actions, gap: actions.length ? '' : 'No further supported operation' });
                continue;
            }
            if (!paths.has(participant.id)) {
                const label = participant.qualifiedName || participant.name;
                const path = add('control', 'Function', label, [point('Entry', participant.sourceLocation, label)],
                    { fn: participant, actions: [], gap: 'No further supported operation' });
                if (path) paths.set(participant.id, path);
            }
            const path = paths.get(participant.id);
            if (path) (path.exchanges ||= []).push(entry);
        }
        for (const chain of gates.values()) {
            for (const [i, gate] of chain.entries()) {
                const next = gate.check.continuation;
                if (!next) continue;
                const key = O.siteKey(next.source);
                const following = chain[i + 1];
                if (following && O.siteKey(following.check.source) === key) gate.next = following;
                else {
                    const options = (byOperation.get(key) || []).filter(e => e.boundary.direction === 'outbound');
                    if (options.length === 1) {
                        gate.next = options[0];
                        gate.next.gates = chain;
                        for (const guard of chain) guard.protects.push(gate.next);
                    }
                }
            }
        }
        return { entries, brokers, inputs, callers };
    }

    // A mapped location by itself may be an enclosing request span. The
    // producer must identify the predicate that ran, at its exact source line.
    function guardHits(index, recording, snapshot) {
        const matches = new Map();
        if (!recording || recording.snapshotId !== snapshot) return matches;
        for (const span of recording.spans || []) {
            const rule = span.attributes?.['markview.guard.rule'], res = span.resolution;
            if (!rule || !span.codeLineNumber || res?.status !== 'mapped' || !res.filePath ||
                res.line !== span.codeLineNumber) continue;
            const candidates = (index.bySite.get(O.siteKey(res)) || []).filter(({ entry }) =>
                entry.check?.rule === rule && (!entry.check.functionId || entry.check.functionId === res.functionId));
            if (candidates.length !== 1) continue;
            const id = candidates[0].entry.id;
            if (!matches.has(id)) matches.set(id, []);
            matches.get(id).push(span);
        }
        return matches;
    }

    Object.assign(O, { indexExchange, guardHits });
})(window["MVOrganism"]);
