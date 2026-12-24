// Project source sites onto the current organ boundaries. A logical route can
// have two physical ports. The peer has no implied implementation or execution.
(function (O) {
    'use strict';

    // `survey` is the source site scan of the Systems projection: model, idx, sites,
    // files and the add, point and enclosing functions.
    function indexExchange(survey, rows, paths) {
        const book = exchangeBook(survey, paths);
        addProtectionGates(book);
        addBrokers(book);
        for (const link of rows.filter(e => e.layer === 'transport')) addLinkExchanges(book, link);
        addDatabaseExchanges(book);
        const byOperation = connectParticipants(book);
        for (const chain of book.gates.values()) chainGates(chain, byOperation);
        const { entries, brokers, inputs, callers } = book;
        return { entries, brokers, inputs, callers };
    }

    function attach(map, key, item) {
        if (!key) return;
        if (!map.has(key)) map.set(key, []);
        if (!map.get(key).includes(item)) map.get(key).push(item);
    }

    function exchangeBook(survey, paths) {
        const { model, sites, files } = survey;
        const anatomy = model.anatomy || {};
        return { ...survey, anatomy, paths,
            entries: [], gates: new Map(), inputs: new Map(), callers: callersOfPaths(paths),
            at: loc => loc && files.has(loc.filePath),
            resources: fileResources(sites), types: declaredTypes(sites),
            outside: (anatomy.externalExchanges || []).slice().sort((a, b) => a.id < b.id ? -1 : 1),
            brokers: new Map(), connections: new Map(), operations: new Map() };
    }

    function callersOfPaths(paths) {
        const callers = new Map();
        for (const path of paths.values()) {
            for (const action of path.actions) if (action.kind === 'Call') attach(callers, action.target, path);
        }
        return callers;
    }

    function fileResources(sites) {
        const resources = new Map();
        for (const resource of sites.behavior?.resources || []) {
            if (resource.kind !== 'File') continue;
            for (const access of resource.accesses) attach(resources, O.siteKey(access.source), resource.name);
        }
        return resources;
    }

    function declaredTypes(sites) {
        const types = new Map();
        for (const type of sites.declarations || []) {
            attach(types, type.source.filePath + '|' + type.name, type);
        }
        return types;
    }

    function addProtectionGates(book) {
        const { sites, idx, at, add, point, gates } = book;
        for (const check of sites.checks || []) {
            if (!at(check.source) || !at(check.entry)) continue;
            const fn = idx.functionsById.get(check.functionId);
            if (check.functionId && !fn) continue;
            const name = fn?.name || 'Inline handler';
            const gate = add('protection', check.kind, check.rule + ' · ' + name,
                [point('Check', check.source, check.condition)], { check, handlerId: fn?.id, protects: [] });
            attach(gates, O.siteKey(check.entry), gate);
        }
    }

    // The drawn outside node of a boundary operation. The anatomy names its outside peers by transport, by the
    // modules they touch and by the source lines that prove them; an operation belongs to the peer of its own
    // transport that is proven on its line, else in its file, else that touches its module. No peer: no node.
    const carriers = { HTTP: 'httpRpc', gRPC: 'grpc', Bridge: 'bridge', Queue: 'ipcQueue', IPC: 'ipcQueue',
        Database: 'storage', File: 'storage' };
    const stores = { Database: 'database', File: 'filesystem' };

    function carrierPeers(outside, { kind, hub }) {
        const carrier = hub ? 'messageBus' : carriers[kind];
        return outside.filter(e => e.transport === carrier && (!stores[kind] || e.peerKind === stores[kind]));
    }

    // Whether the peer has evidence in this file, or with `exact` on this line.
    function provenAt(e, source, exact) {
        return (e.evidence || []).some(v => v.filePath === source.filePath && (!exact || v.line === source.line));
    }

    function outsideNode(outside, what, actor) {
        const { direction } = what;
        const source = actor.source;
        const way = e => e.direction === direction || e.direction === 'bidirectional';
        const proof = (e, exact) => provenAt(e, source, exact);
        const peers = carrierPeers(outside, what);
        const pick = test => peers.find(e => way(e) && test(e)) || peers.find(test);
        return (pick(e => proof(e, true)) || pick(e => proof(e, false)) ||
            pick(e => (e.connectedModuleIds || []).includes(actor.moduleId)))?.id || null;
    }

    // Records one boundary operation. `what` is kind, operation, peer, direction, source and format.
    function exchange(book, what, options = {}) {
        const { kind, operation, direction, source } = what;
        if (!book.at(source)) return null;
        const peer = peerName(book, what);
        const actor = book.point(direction, source, operation);
        const label = (direction === 'inbound' ? 'In · ' : 'Out · ') + operation;
        const key = JSON.stringify([kind, label, O.siteKey(source), peer]);
        if (book.operations.has(key)) return book.operations.get(key);
        const participant = options.handler || (!options.registration && book.enclosing(source));
        const points = boundaryPoints(book, what, { actor, participant, inline: options.inline });
        const boundary = boundaryRecord(book, { ...what, peer }, { actor, participant }, options);
        const entry = book.add('exchange', kind, label, points, { peer, boundary,
            exchangeId: outsideNode(book.outside, { kind, direction, hub: options.hub }, actor),
            gap: exchangeGap(options, participant) });
        if (!entry) return null;
        book.entries.push(entry);
        book.operations.set(key, entry);
        if (direction === 'inbound' && !options.request) guardInput(book, entry, participant, { source, options });
        if (options.request) options.request.boundary.replies.push(entry);
        return entry;
    }

    function peerName({ resources }, { kind, source, peer }) {
        const names = kind === 'File' && resources.get(O.siteKey(source));
        return names?.length === 1 ? peer + ' · ' + names[0] : peer;
    }

    function boundaryPoints({ point }, { direction, source }, { actor, participant, inline }) {
        const points = [actor];
        if (participant) points.push(point(direction === 'inbound' ? 'Handler' : 'Caller', participant.sourceLocation, participant.name));
        if (inline) points.push(point('Handler', source, 'Inline handler'));
        return points;
    }

    function boundaryRecord(book, what, { actor, participant }, options) {
        const { direction, operation, peer, format } = what;
        return { direction, operation, format: format || 'Format unknown', participant,
            declaration: localDeclaration(book, what, options),
            initiator: direction === 'inbound' ? peer : actor.home?.name, replies: [], ...options };
    }

    // The declaration must be local and unique. Cross-module types
    // already have their own resolved contract links.
    function localDeclaration({ types }, { source, format }, options) {
        const type = options.input || (options.request && /: *(\w+)$/.exec(format || '')?.[1]);
        const declarations = type && types.get(source.filePath + '|' + type);
        return declarations?.length === 1 ? declarations[0] : null;
    }

    function exchangeGap(options, participant) {
        return options.gap || (options.registration && !participant && !options.inline ? 'Handler unresolved' : '');
    }

    function guardInput({ inputs, gates }, entry, participant, { source, options }) {
        attach(inputs, participant?.id, entry);
        const handler = options.handler;
        const start = options.inline ? source : handler?.sourceLocation;
        if (start) entry.gates = (gates.get(O.siteKey(start)) || []).filter(g =>
            options.inline ? !g.check.functionId : g.check.functionId === handler.id);
        for (const guard of entry.gates || []) guard.protects.push(entry);
    }

    function addBrokers(book) {
        const { sites, anatomy, at, brokers, connections } = book;
        for (const port of sites.ports || []) {
            if (!at(port.source) || port.direction !== 'provider') continue;
            const bus = anatomy.messageBuses?.find(b => b.technology === port.mechanism.toLowerCase());
            const broker = exchange(book, { kind: port.mechanism, operation: port.operation,
                peer: 'External broker · ' + (port.destination || 'address unknown'),
                direction: 'outbound', source: port.source, format: 'Connection' },
                { hub: bus, gap: !port.destination ? 'Broker address unknown' : '' });
            if (broker && bus) {
                attach(brokers, bus.id, broker);
                connections.set(O.siteKey(port.source), broker);
            }
        }
    }

    function addLinkExchanges(book, link) {
        if (link.bus) {
            addMessage(book, link, { endpoint: link.sender, subject: link.subject, inbound: false });
            addMessage(book, link, { endpoint: link.site, subject: link.listener || link.subject, inbound: true });
            return;
        }
        if (!link.send && !link.receive) return;
        addInboundLink(book, link);
        addOutboundLink(book, link);
    }

    function addMessage(book, link, { endpoint, subject, inbound }) {
        if (!endpoint) return;
        const { bus } = link;
        const handler = book.idx.functionsById.get(endpoint.code?.handlerId);
        const operation = endpoint.role + ' · ' + subject.subject;
        const connection = endpoint.code?.connection && book.connections.get(O.siteKey(endpoint.code.connection));
        const entry = exchange(book, { kind: bus.displayName, operation,
            peer: 'External broker · ' + (endpoint.code?.broker || bus.displayName),
            direction: inbound ? 'inbound' : 'outbound', source: endpoint, format: messageFormat(bus, endpoint) },
            { hub: bus, handler, registration: inbound,
                gap: subject.unresolved ? 'Dynamic subject' : '', connections: connection ? [connection] : [] });
        if (entry) (link.exchanges ||= []).push(entry);
    }

    function messageFormat(bus, endpoint) {
        return endpoint.code?.payload || (bus.technology === 'nats' ? 'Message bytes' : 'Message format unknown');
    }

    const protocol = new Set(['HTTP', 'gRPC', 'Bridge', 'Queue', 'IPC']);
    const interfaceSignature = receive => receive?.direction === 'interface' ? receive : null;

    function inboundPeer({ mechanism, receive }) {
        if (!protocol.has(mechanism)) return receive.destination;
        if (mechanism === 'HTTP') return 'HTTP client';
        return mechanism === 'Queue' ? 'External broker · Queue' : mechanism + ' sender';
    }

    function addInboundLink(book, link) {
        const { send, receive, mechanism, label } = link;
        if (!receive || interfaceSignature(receive)) return;
        const physical = protocol.has(mechanism);
        const target = book.idx.functionsById.get(link.receiverId);
        const ipcRequest = mechanism === 'IPC' && receive.operation === 'handle';
        const format = inboundFormat(receive, send, ipcRequest);
        const request = exchange(book, { kind: mechanism, operation: physical ? label : receive.operation,
            peer: inboundPeer(link), direction: 'inbound', source: receive.source, format },
            { handler: target, registration: isRegistration(receive, physical),
                inline: receive.inlineHandler, contract: receive.contractSource, transport: link, input: receive.inputType,
                route: receive.destination, requestKind: mechanism === 'HTTP' || ipcRequest });
        if (request) (link.exchanges ||= []).push(request);
        addReplies(book, request, link, true);
    }

    // An IPC handler without a declared type takes what the matched sender sends.
    function inboundFormat(receive, send, ipcRequest) {
        return receive.request || receive.format || (ipcRequest && send?.request);
    }

    function isRegistration(receive, physical) {
        return !!(physical || receive.handler || receive.inlineHandler);
    }

    function hasLocalReceiver({ receive, mechanism }) {
        return receive && !interfaceSignature(receive) && mechanism !== 'Queue';
    }

    function outboundPeer({ send, mechanism }) {
        return mechanism === 'Queue' ? 'External broker · Queue' : send.destination || 'Unknown peer';
    }

    // A matching local route is a transport candidate. A protobuf
    // declaration alone never resolves a remote service implementation.
    function addOutboundLink(book, link) {
        const { send, receive, mechanism, label } = link;
        const signature = interfaceSignature(receive);
        if (!send || hasLocalReceiver(link)) return;
        const opaque = mechanism === 'gRPC' || mechanism === 'HTTP';
        const request = exchange(book, { kind: mechanism, operation: protocol.has(mechanism) ? label : send.operation,
            peer: outboundPeer(link),
            direction: 'outbound', source: send.source, format: outboundFormat(send, signature) },
            { signature, transport: link, opaque, input: send.inputType, requestKind: opaque,
                gap: !send.destination ? 'Destination unknown' : '' });
        if (request) (link.exchanges ||= []).push(request);
        addReplies(book, request, link, false);
    }

    function outboundFormat(send, signature) {
        return signature ? signature.request + ' · Protobuf' : send.request || send.format;
    }

    function addReplies(book, request, link, inward) {
        if (!request) return;
        const { mechanism, receive, send } = link;
        const answer = { request, mechanism, inward };
        for (const item of link.reply || []) {
            if (inward !== (item.operation === 'Read response')) {
                addReply(book, answer, { source: item.source, format: item.response, operation: item.operation });
            }
        }
        if (mechanism === 'gRPC' && receive?.response && send) {
            addReply(book, answer, { source: send.source, format: receive.response + ' · Protobuf',
                operation: 'Declared response · ' + receive.pattern });
        }
    }

    function addReply(book, { request, mechanism, inward }, { source, format, operation }) {
        const data = request.boundary;
        exchange(book, { kind: mechanism, operation: 'Response · ' + data.operation, peer: request.peer,
            direction: inward ? 'outbound' : 'inbound', source, format },
            { request, initiator: data.initiator, responseOperation: operation,
                signature: data.signature, opaque: data.opaque });
    }

    function addDatabaseExchanges(book) {
        for (const resource of book.sites.behavior?.resources || []) {
            if (resource.kind !== 'Database') continue;
            for (const access of resource.accesses) addQueryExchange(book, resource, access);
        }
    }

    function addQueryExchange(book, resource, access) {
        const peer = (resource.client || 'Database') + ' · ' + resource.name;
        const query = exchange(book, { kind: 'Database', operation: access.operation + ' · ' + resource.name, peer,
            direction: 'outbound', source: access.source, format: 'SQL' },
            { opaque: true, requestKind: access.role === 'Read', gap: 'Hosting unknown' });
        if (query && access.role === 'Read') exchange(book, { kind: 'Database', operation: 'Result · ' + resource.name, peer,
            direction: 'inbound', source: access.source, format: 'Rows · shape unknown' },
            { request: query, initiator: query.boundary.initiator, responseOperation: 'Query result', opaque: true });
    }

    // Links each operation to the execution path that performs or receives it.
    function connectParticipants(book) {
        const byOperation = new Map();
        for (const entry of book.entries) {
            attach(byOperation, O.siteKey(entry.points[0].source), entry);
            const { participant, transport, request } = entry.boundary;
            if (transport?.joints) entry.joints = transport.joints;
            if (request) continue;
            if (participant) joinPath(book, entry, participant);
            else if (entry.boundary.direction === 'inbound') addExternalInput(book, entry);
        }
        return byOperation;
    }

    function addExternalInput({ add }, entry) {
        const actions = (entry.gates || []).map(g => ({ kind: 'Check', label: g.check.rule, source: g.check.source, entry: g }));
        entry.boundary.path = add('control', 'External input', entry.label, entry.points,
            { actions, gap: actions.length ? '' : 'No further supported operation' });
    }

    function joinPath({ paths, add, point }, entry, participant) {
        if (!paths.has(participant.id)) {
            const label = participant.qualifiedName || participant.name;
            const path = add('control', 'Function', label, [point('Entry', participant.sourceLocation, label)],
                { fn: participant, actions: [], gap: 'No further supported operation' });
            if (path) paths.set(participant.id, path);
        }
        const path = paths.get(participant.id);
        if (path) (path.exchanges ||= []).push(entry);
    }

    function chainGates(chain, byOperation) {
        for (const [i, gate] of chain.entries()) {
            const next = gate.check.continuation;
            if (!next) continue;
            const key = O.siteKey(next.source);
            const following = chain[i + 1];
            if (following && O.siteKey(following.check.source) === key) gate.next = following;
            else protectOperation(chain, gate, byOperation.get(key) || []);
        }
    }

    function protectOperation(chain, gate, operations) {
        const options = operations.filter(e => e.boundary.direction === 'outbound');
        if (options.length !== 1) return;
        gate.next = options[0];
        gate.next.gates = chain;
        for (const guard of chain) guard.protects.push(gate.next);
    }

    // A mapped location by itself may be an enclosing request span. The
    // producer must identify the predicate that ran, at its exact source line.
    function guardHits(index, recording, snapshot) {
        const matches = new Map();
        if (!recording || recording.snapshotId !== snapshot) return matches;
        for (const span of recording.spans || []) {
            const id = guardOfSpan(index, span);
            if (id === null) continue;
            if (!matches.has(id)) matches.set(id, []);
            matches.get(id).push(span);
        }
        return matches;
    }

    function guardOfSpan(index, span) {
        const rule = span.attributes?.['markview.guard.rule'], res = span.resolution;
        if (!rule || !isExactLine(span, res)) return null;
        const candidates = (index.bySite.get(O.siteKey(res)) || []).filter(({ entry }) =>
            entry.check?.rule === rule && (!entry.check.functionId || entry.check.functionId === res.functionId));
        return candidates.length === 1 ? candidates[0].entry.id : null;
    }

    function isExactLine(span, res) {
        return span.codeLineNumber && res?.status === 'mapped' && res.filePath && res.line === span.codeLineNumber;
    }

    Object.assign(O, { indexExchange, guardHits });
})(window["MVOrganism"]);
