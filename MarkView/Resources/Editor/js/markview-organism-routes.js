// The transport rows of the Systems projection: matched ports and message bus subjects.
(function (O) {
    'use strict';

    const { siteKey } = O;

    function push(map, key, item) {
        if (!map.has(key)) map.set(key, []);
        map.get(key).push(item);
    }

    const ipcChannel = { invoke: 'request', handle: 'request', send: 'event', on: 'event', Dial: 'socket', Listen: 'socket' };

    function portKey(p) {
        let detail = '';
        if (p.mechanism === 'HTTP') detail = p.operation;
        else if (p.mechanism === 'IPC') detail = ipcChannel[p.operation];
        return JSON.stringify([p.mechanism, p.destination, detail]);
    }

    // Inline registrations need a scope of their own, including at top level.
    function scopeOf({ enclosing }, inline, loc) {
        const fn = enclosing(loc);
        const body = inline.get(loc.filePath)?.find(p => p.source.line < loc.line && loc.line <= p.handlerEndLine &&
            (!fn || p.source.line >= fn.sourceLocation.line));
        return body ? siteKey(body.source) : fn?.id;
    }

    // Adds the execution rows and then the port routes. The behavior rows go first.
    function addPortRoutes(survey) {
        const ports = (survey.sites.ports || []).filter(p => survey.files.has(p.source.filePath));
        const inline = new Map();
        for (const p of ports) if (p.inlineHandler && p.handlerEndLine) push(inline, p.source.filePath, p);
        const execution = O.indexBehavior(survey);
        const table = { ...portTable(survey, ports, inline), inline, matched: new Set(), wires: new Map() };
        for (const port of ports) addOutboundPort(survey, table, port);
        for (const port of ports) {
            if (['inbound', 'interface'].includes(port.direction) && !table.matched.has(port)) crossing(survey, table, null, port);
        }
        return { execution, wires: table.wires };
    }

    function portTable(survey, ports, inline) {
        const handlers = new Map(), endpoints = new Map(), responses = new Map(), requests = new Map();
        const scope = loc => scopeOf(survey, inline, loc);
        for (const fn of survey.model.functions) push(handlers, fn.moduleId + ':' + fn.name, fn);
        for (const port of ports) {
            if (port.direction === 'response') push(responses, scope(port.source), port);
            else if (port.mechanism === 'HTTP' && port.direction === 'outbound') push(requests, scope(port.source), port);
            else if (port.destination && ['inbound', 'interface'].includes(port.direction)) push(endpoints, portKey(port), port);
        }
        return { handlers, endpoints, responses, requests };
    }

    function addOutboundPort(survey, table, port) {
        if (port.direction === 'provider') {
            survey.add('transport', port.mechanism, port.operation, [survey.point('Provider', port.source, port.operation)]);
        } else if (port.direction === 'outbound') {
            const matches = table.endpoints.get(portKey(port)) || [];
            if (!matches.length) crossing(survey, table, port, null);
            for (const receiver of matches) crossing(survey, table, port, receiver);
        }
    }

    function resolveHandler(survey, table, receive) {
        const candidates = receive?.handler && table.handlers.get(survey.moduleAt(receive.source) + ':' + receive.handler)
            ?.filter(fn => sharesRuntime(survey, fn, receive));
        return candidates?.length === 1 && candidates[0];
    }

    function sharesRuntime({ files }, fn, receive) {
        const lang = files.get(receive.source.filePath)?.language;
        return files.get(fn.filePath)?.language === lang &&
            (!['typescript', 'javascript'].includes(lang) || fn.filePath === receive.source.filePath);
    }

    function crossingPoints({ point }, { send, receive, handler }, title) {
        const points = [];
        if (send) points.push(point('Sender', send.source, send.operation + ' · ' + title));
        if (receive) points.push(point(receive.direction === 'interface' ? 'Service signature' : 'Registration',
            receive.source, receive.operation + ' · ' + title));
        if (handler) points.push(point('Handler', handler.sourceLocation, handler.name));
        if (receive?.inlineHandler) points.push(point('Handler', receive.source, 'Inline handler'));
        return points;
    }

    // The server writes and the client reads. Never attach one response read to
    // several requests merely because they share an enclosing function.
    function crossingReplies(survey, table, link) {
        const { send, receive, handler } = link;
        const kind = (send || receive).mechanism;
        if (kind === 'IPC' && receive?.operation === 'handle' && handler) return ipcReplies(survey, handler);
        return kind === 'HTTP' ? httpReplies(survey, table, link) : [];
    }

    function ipcReplies({ sites }, handler) {
        const body = sites.scenario?.bodies?.[handler.id];
        return (sites.returns?.[handler.id] || []).map(source => {
            const value = body?.find(s => s.kind === 'Return' && s.supportedExpression && siteKey(s.source) === siteKey(source));
            return { mechanism: 'IPC', operation: 'Handler return', source,
                response: (value?.expression || 'IPC result') + ' · format unknown' };
        });
    }

    function httpReplies(survey, table, { send, receive, handler }) {
        const reply = [];
        const server = receive?.inlineHandler ? siteKey(receive.source) : handler?.id;
        const client = send && scopeOf(survey, table.inline, send.source);
        if (server) reply.push(...(table.responses.get(server) || []).filter(p =>
            p.operation === 'Encode JSON response' || p.operation === 'Send status'));
        if (client) reply.push(...clientReads(table, client, send));
        return reply;
    }

    function clientReads(table, client, send) {
        const operations = table.requests.get(client) || [];
        const unique = operations.filter(op => op.binding === send.binding).length === 1;
        return (table.responses.get(client) || []).filter(p =>
            p.operation === 'Read response' && p.source.line > send.source.line &&
            (p.binding ? unique && p.binding === send.binding : operations.length === 1));
    }

    function crossingGap({ send, receive, handler }) {
        if (!send) return 'Sender unknown or external';
        if (!receive) return 'Receiver unknown or external';
        if (receive.direction === 'interface') return 'Implementation unknown';
        return receive.handler && !handler ? 'Handler unresolved' : '';
    }

    function crossing(survey, table, send, receive) {
        const port = send || receive, kind = port.mechanism;
        const title = (kind === 'HTTP' ? port.operation + ' ' : '') + (port.destination || 'Destination unknown');
        const link = { send, receive, handler: resolveHandler(survey, table, receive) };
        const points = crossingPoints(survey, link, title);
        const sourceFn = send && survey.enclosing(send.source);
        const reply = crossingReplies(survey, table, link);
        const gap = crossingGap(link);
        const peer = (!receive || !send) && port.destination;
        const entry = survey.add('transport', kind, title, points, { send, receive, reply, gap, peer, receiverId: link.handler?.id });
        if (receive) table.matched.add(receive);
        addCrossingControls(survey, link, { kind, title, points, gap });
        for (const type of new Set([send?.inputType, receive?.request, receive?.response].filter(Boolean))) {
            push(table.wires, type, { entry, send, receive, sourceFn });
        }
    }

    function addCrossingControls({ add }, { send, receive, handler }, { kind, title, points, gap }) {
        if (receive?.handler || receive?.inlineHandler) add('control', 'Registration', receive.handler || title,
            points.slice(send ? 1 : 0), { handlerId: handler?.id, trigger: title, gap: handler || receive.inlineHandler ? '' : 'Handler unresolved' });
        if (kind === 'Queue' && send) add('control', 'Enqueue', title, points,
            { handlerId: handler?.id, gap, reason: 'Deferred work · queue match only. Execution requires delivery.' });
    }

    function addBusRoutes(survey, bus) {
        const topics = new Map(bus.subjects.map(topic => [topic.id, topic]));
        const deliveries = new Map(), registered = new Set();
        for (const d of bus.deliveries || []) push(deliveries, d.subjectId + '|' + d.sourceFileId + ':' + d.sourceLine, d);
        for (const subject of bus.subjects) {
            for (const sender of subject.publishers) {
                const matches = deliveries.get(subject.id + '|' + sender.fileId + ':' + sender.line) || [];
                const start = survey.point(sender.role === 'request' ? 'Request' : 'Publisher', sender, subject.subject);
                addSenderRoutes(survey, { bus, topics, registered, subject, sender, start }, matches);
            }
        }
        for (const subject of bus.subjects) {
            for (const site of subject.subscribers) addSubscriberRoutes(survey, { bus, registered, subject }, site);
        }
    }

    function addSenderRoutes(survey, origin, matches) {
        for (const d of matches) {
            const listener = origin.topics.get(d.subscriptionId || d.subjectId);
            const site = listener?.subscribers.find(s => s.fileId === d.targetFileId && s.line === d.targetLine);
            if (site) addBranch(survey, origin, listener, site);
        }
        if (!matches.length) addBranch(survey, origin, null, null);
    }

    function addBranch(survey, { bus, registered, subject, sender, start }, listener, site) {
        const { idx, add, point, owner } = survey;
        const points = [start];
        if (site) {
            registered.add(site);
            points.push(point('Registration', site, listener.subject));
            const handler = idx.functionsById.get(site.code?.handlerId);
            if (handler) points.push(point('Handler', handler.sourceLocation, handler.name));
        }
        const gap = branchGap(subject, site);
        const options = { bus, subject, sender, listener, site, gap };
        const route = add('transport', bus.displayName, subject.subject, points, options);
        if (sender.code?.payload && site && owner(site)?.id !== owner(sender)?.id) {
            const wire = add('contracts', 'Wire expression', sender.code.payload, points, { ...options, route });
            route.contract = wire;
        }
    }

    function branchGap(subject, site) {
        if (subject.unresolved) return 'Dynamic subject · unresolved';
        return !site ? 'No known subscriber' : '';
    }

    function addSubscriberRoutes({ idx, add, point }, { bus, registered, subject }, site) {
        const points = [point('Registration', site, subject.subject)];
        const handler = idx.functionsById.get(site.code?.handlerId);
        if (handler) points.push(point('Handler', handler.sourceLocation, handler.name));
        add('control', 'Callback', site.code?.callback || subject.subject, points,
            { handlerId: handler?.id, trigger: subject.subject, gap: handler ? '' : 'Handler unknown' });
        if (!registered.has(site)) add('transport', bus.displayName, subject.subject, points,
            { bus, subject, site, gap: subject.unresolved ? 'Dynamic subject · unresolved' : 'No known publisher' });
    }

    Object.assign(O, { addPortRoutes, addBusRoutes });
})(window["MVOrganism"]);
