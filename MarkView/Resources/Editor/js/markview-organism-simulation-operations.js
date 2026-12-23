// What one source operation does inside a simulation run: messages, HTTP,
// isolated boundaries, simulated memory and calls.
(function (O) {
    'use strict';

    const K = O.simulationKit;
    const { supplied, derived, unknown, key, own, object, show, value, bytes, schemaFor, seed, validate, evaluate } = K;
    const { emit, halt, independent, invalid, choice, modeled, invoke, enter } = K;
    /** Returned by a step that does not apply, since any value can be a result. */
    const unhandled = Symbol('unhandled');

    function operation(r, ctx, token) {
        const source = token.source;
        const entries = r.plan.at(source);
        const routes = publishingRoutes(entries, source);
        if (routes.length) return publish(r, ctx, token, routes);
        const port = r.plan.ports.get(key(source));
        const transport = entries.find(e => e.layer === 'transport' && e.send === port && port);
        const state = stateAccess(entries, source);
        const effect = externalEffect(r, ctx, token, { port, state, transport });
        if (effect !== unhandled) return effect;
        const tx = r.transactions.get(key(source));
        if (tx) return boundary(r, ctx, token, { port: tx, state: null, transport: null });
        return actionStep(r, ctx, token);
    }

    function publishingRoutes(entries, source) {
        return entries.filter(e => e.layer === 'transport' && (e.sender && key(e.sender) === key(source) ||
            e.mechanism === 'Queue' && e.send && key(e.send.source) === key(source)));
    }

    // A durable access wins over a cache access recorded at the same site.
    function stateAccess(entries, source) {
        const accesses = e => e.access && key(e.access.source) === key(source);
        return entries.find(e => accesses(e) && e.mechanism !== 'Cache') || entries.find(accesses);
    }

    function externalEffect(r, ctx, token, { port, state, transport }) {
        if (state && ['Memory', 'Cache'].includes(state.mechanism) && !port) return storage(r, ctx, token, state);
        if (state?.mechanism === 'Database' || ['File', 'CLI', 'Stream', 'Process'].includes(port?.mechanism)) {
            return boundary(r, ctx, token, { port, state: state?.mechanism === 'Cache' ? null : state, transport });
        }
        if (port?.mechanism === 'HTTP') return httpStep(r, ctx, token, { port, transport });
        return unhandled;
    }

    function httpStep(r, ctx, token, { port, transport }) {
        if (port.direction === 'outbound') return request(r, ctx, token, port, transport);
        if (port.operation === 'Read response') return readResponse(r, ctx, token, port);
        if (port.direction === 'response') return respond(r, ctx, token, port);
        return unhandled;
    }

    function readResponse(r, ctx, token, port) {
        const response = ctx.env.get(port.binding);
        if (!own(response, 'body')) return modeled(r, ctx, token, 'Read unbound HTTP response');
        emit(r, ctx, token.source, { kind: 'Transform', label: port.operation, mechanism: 'HTTP',
            before: [value(port.binding, response.body, supplied, port.format)],
            after: [value(token.binding, response.body, derived, port.response)] });
        return response.body;
    }

    function respond(r, ctx, token, port) {
        const arg = token.expression?.match(/(?:json|send|sendStatus)\(([\w.]+)\)/)?.[1];
        const raw = evaluate(arg, ctx.env);
        emit(r, ctx, token.source, { kind: 'Boundary exit', label: port.operation, mechanism: 'HTTP',
            outcome: port.response, after: [value(arg, raw, derived, port.response, 'Request origin')] });
        ctx.finished = true;
        return raw;
    }

    function publish(r, ctx, token, routes) {
        const route = routes[0], sender = route.sender?.code;
        const destination = route.subject?.subject || route.send?.destination;
        const payload = publishedPayload(ctx, token, sender, destination);
        const candidates = routes.filter(item => item.site || item.receive);
        const label = route.label;
        const order = candidates.length ? deliveryOrder(r, ctx, token, { candidates, label }) : [];
        const send = emit(r, ctx, token.source, { kind: 'Send', label, entryId: route.id,
            mechanism: route.mechanism, to: destination, before: payload.before, after: payload.after, origin: supplied,
            outcome: publishOutcome(candidates, order) });
        for (const [i, n] of order.entries()) {
            deliver(r, ctx, token, { send, route, receiver: candidates[n - 1], n, i, total: order.length, payload });
        }
        return unknown;
    }

    function publishOutcome(candidates, order) {
        if (!candidates.length) return 'Modeled publish · no known subscriber';
        return order.length ? 'Modeled delivery order ' + JSON.stringify(order) : 'Assumed no delivery';
    }

    function publishedPayload(ctx, token, sender, destination) {
        const projection = sender?.projection;
        const before = [], after = [];
        /** @type {symbol|Uint8Array} */ let data = unknown;
        if (projection) {
            data = projectedData(ctx, projection, destination, before);
        } else if (sender?.sendsParameterData) {
            data = evaluate(sender.payload, ctx.env);
        }
        if (!projection && typeof sender?.payload === 'string') data = convertedData(ctx, sender.payload, data);
        if (data instanceof Uint8Array) after.push(bytes(sender.payload, data, destination));
        else after.push(value(sender?.payload || token.expression, unknown, derived, '', destination));
        return { data, before, after };
    }

    // Only the projected field leaves the function; the rest is named as omitted.
    function projectedData(ctx, projection, destination, before) {
        const input = ctx.env.get(projection.parameter), field = projection.sentField;
        if (!own(input, field) || typeof input[field] !== 'string') return unknown;
        const data = new TextEncoder().encode(input[field]);
        const ignored = projection.fields.filter(f => f.name !== field).map(f => f.name);
        before.push({ ...value(projection.parameter, input, ctx.inputOrigin, projection.type, destination),
            note: 'Only ' + field + ' contributes.' + (ignored.length ? ' Omitted · ' + ignored.join(', ') : '') });
        return data;
    }

    function convertedData(ctx, payload, data) {
        const field = payload.match(/^\[\]byte\((\w+)\)$/)?.[1];
        const raw = evaluate(field, ctx.env);
        return typeof raw === 'string' ? new TextEncoder().encode(raw) : data;
    }

    function receiverHint(candidate, i) {
        return (i + 1) + ' · ' +
            (candidate.site?.code?.callback || candidate.receive?.handler || key(candidate.site || candidate.receive.source)) +
            (candidate.site?.code?.queueGroup ? ' · group ' + candidate.site.code.queueGroup : '');
    }

    function deliveryOrder(r, ctx, token, { candidates, label }) {
        const hint = candidates.map(receiverHint).join('\n');
        const answer = choice(r, ctx, token, { label: 'Deliver ' + label, options: ['Delivery order', 'No delivery'],
            initial: candidates.length === 1 ? '[1]' : '[]',
            hint: hint + '\nEnter receiver numbers in order, e.g. [2,1]. At most one per competing group.' });
        const order = answer.mode === 'No delivery' ? [] : answer.read();
        checkOrder(r, answer.id, order, candidates);
        return order;
    }

    function checkOrder(r, id, order, candidates) {
        const seen = new Set();
        if (!Array.isArray(order) || order.length > candidates.length) invalid(r, id, 'Expected an array of receiver numbers');
        for (const n of order) {
            const candidate = candidates[n - 1];
            if (!Number.isInteger(n) || !candidate) invalid(r, id, 'Unknown receiver number');
            const group = candidate.site?.code?.queueGroup || n;
            if (seen.has(group)) invalid(r, id, 'Duplicate receiver or competing group');
            seen.add(group);
        }
    }

    function deliver(r, ctx, token, delivery) {
        const { send, route, receiver, n, i, total, payload } = delivery;
        const site = receiver.site || receiver.receive.source;
        const target = r.plan.idx.functionsById.get(receiver.site?.code?.handlerId || receiver.receiverId);
        const lane = send.id + '/' + n;
        r.path.lanes.set(lane, 'Delivery ' + (i + 1) + ' · ' + (target?.name || receiver.label));
        const branch = { ...ctx, parents: [send.id], lane, address: [...ctx.address, key(token.source), key(site)] };
        const received = emit(r, branch, site, { kind: 'Receive', label: 'Modeled receive · ' + receiver.label,
            mechanism: route.mechanism, entryId: receiver.id, origin: supplied, before: payload.after,
            outcome: 'Assumed delivery ' + (i + 1) + ' of ' + total });
        if (!target) {
            emit(r, branch, site, { kind: 'Gap', label: 'Receiver body unresolved', outcome: 'Output unknown' });
            return;
        }
        const data = payload.data;
        independent(r, () => enter(r, target, branch, { args: [receiver.site ? { Data: data } : data], group: received.id }));
    }

    function request(r, ctx, token, port, transport) {
        const label = port.operation + ' ' + (port.destination || 'HTTP');
        const contract = responseContract(r, transport);
        const answer = choice(r, ctx, token, { label, options: ['HTTP 200', 'Timeout', 'Network error', 'HTTP 500'],
            initial: JSON.stringify(contract.schema ? seed(contract.schema) : {}),
            hint: contract.type || 'Response body · JSON' });
        const send = sendRequest(r, ctx, token, { port, transport, label });
        // Go's HTTP functions return (response, error). A non-2xx
        // status is still a response. Only source code can retry it.
        const pair = /^http\.(Get|Post)\(/.test(token.expression) && token.binding?.match(/^(\w+)\s*,\s*(\w+)$/);
        const exchange = { port, send, answer, pair, contract };
        if (!answer.mode.startsWith('HTTP ')) return requestFailed(r, ctx, token, exchange);
        return responded(r, ctx, token, exchange);
    }

    function responseContract(r, transport) {
        const reader = transport?.reply?.find(p => p.operation === 'Read response');
        const type = reader?.response?.match(/:\s*(\w+)$/)?.[1];
        return { type, schema: type && schemaFor(type, reader.source, r.plan.sites) };
    }

    function sendRequest(r, ctx, token, { port, transport, label }) {
        const raw = evaluate(port.argument, ctx.env);
        return emit(r, ctx, token.source, { kind: 'Send', label, entryId: transport?.id,
            mechanism: 'HTTP', to: port.destination, outcome: 'Modeled request',
            before: [value(port.argument, raw, ctx.inputOrigin, port.inputType, port.destination)],
            after: [value(port.request, port.request?.startsWith('JSON.stringify(') ? show(raw) : raw,
                derived, port.request ? 'JSON' : '', port.destination)] });
    }

    function bindPair(ctx, pair, response, error) {
        if (pair[1] !== '_') ctx.env.set(pair[1], response);
        if (pair[2] !== '_') ctx.env.set(pair[2], error);
    }

    function requestFailed(r, ctx, token, { send, answer, pair }) {
        const reason = answer.mode + ' · request failed';
        const failure = { origin: supplied, entryId: send.entryId, mechanism: 'HTTP',
            after: [{ status: 'error', representation: answer.mode, origin: supplied, destination: pair?.[2] }] };
        if (!pair) halt(r, ctx, token, { label: reason, kind: 'Error', extra: failure });
        bindPair(ctx, pair, null, { error: answer.mode });
        emit(r, ctx, token.source, { ...failure, kind: 'Error', label: reason, outcome: reason });
        return null;
    }

    function responded(r, ctx, token, { port, send, answer, pair, contract }) {
        const body = answer.read(), status = Number(answer.mode.slice(5));
        if (contract.schema && status === 200) {
            const error = validate(body, contract.schema, contract.type);
            if (error) invalid(r, answer.id, error);
        }
        const reply = { status, ok: status === 200, body };
        if (pair) bindPair(ctx, pair, { StatusCode: status, body }, null);
        emit(r, ctx, token.source, { kind: 'Receive', label: answer.mode, entryId: send.entryId,
            mechanism: 'HTTP', origin: supplied, outcome: 'Modeled response from ' + port.destination,
            after: [value('Body', body, supplied, contract.type || 'JSON', pair ? pair[1] : token.binding)] });
        return reply;
    }

    function boundaryOperation({ port, state }) {
        const access = state?.access;
        return { mechanism: state?.mechanism || port.mechanism, access,
            operation: access?.operation || port.operation,
            peer: state?.label || port.destination,
            read: access ? access.role === 'Read' : port.direction === 'inbound' };
    }

    function boundaryAnswer(r, ctx, token, { label, database, read }) {
        const options = database && read ? ['Row', 'Empty result', 'Error'] :
            read ? ['Read value', 'Error'] : ['Success', 'Error'];
        return choice(r, ctx, token, { label, options, initial: database ? '{}' : read ? '""' : 'null' });
    }

    function boundaryKind(read, mechanism) {
        if (read) return 'Read';
        return mechanism === 'Process' ? 'Launch' : 'Write';
    }

    function boundaryFailed(r, ctx, token, { label, meta }) {
        const extra = { ...meta, after: [{ status: 'error', origin: supplied }] };
        halt(r, ctx, token, { label: label + ' · error', kind: 'Error', extra });
    }

    function boundary(r, ctx, token, { port, state, transport }) {
        const { mechanism, access, operation, peer, read } = boundaryOperation({ port, state });
        const label = [operation, peer, access?.key].filter(Boolean).join(' · ');
        const database = mechanism === 'Database';
        const answer = boundaryAnswer(r, ctx, token, { label, database, read });
        const meta = { mechanism, entryId: state?.id || transport?.id, origin: supplied };
        if (answer.mode === 'Error') boundaryFailed(r, ctx, token, { label, meta });
        const empty = answer.mode === 'Empty result';
        const raw = empty ? null : answer.read();
        if (database && read && !empty && !object(raw)) invalid(r, answer.id, 'Row expects a JSON object');
        const item = value(token.binding || operation, raw, supplied, answer.mode);
        emit(r, ctx, token.source, { ...meta, kind: boundaryKind(read, mechanism), label,
            to: peer, before: [value(token.expression, unknown)], after: [empty ? { ...item, status: 'empty' } : item],
            outcome: 'Modeled ' + answer.mode.toLowerCase() + ' · isolated fixture' });
        return raw;
    }

    function storage(r, ctx, token, entry) {
        const { resource, access } = entry;
        const name = resource.declarations.length === 1 ? r.plan.names.get(key(resource.declarations[0])) : undefined;
        const slot = evaluate(access.key, ctx.env);
        const op = access.operation;
        if (name === undefined || !['string', 'number'].includes(typeof slot)) return modeled(r, ctx, token, op);
        const map = own(r.frame, name) ? r.frame[name] : {};
        const exists = own(map, slot);
        const previous = exists ? map[slot] : undefined;
        const address = name + '[' + show(slot) + ']';
        const before = { ...value(address, previous), representation: exists ? show(previous) : 'Missing' };
        const meta = { label: op, mechanism: entry.mechanism, entryId: entry.id, before: [before] };
        if (access.role === 'Read') return readMemory(r, ctx, token, { op, exists, previous, address, meta });
        const next = nextMemoryValue(r, ctx, token, { entry, exists, previous, address });
        if (next === unknown) return modeled(r, ctx, token, op);
        r.frame = { ...r.frame, [name]: { ...map, [slot]: next } };
        emit(r, ctx, token.source, { ...meta, kind: 'Write', after: [value(address, next)],
            state: address + ' · ' + before.representation + ' → ' + show(next), outcome: 'Updated simulation memory' });
        return next;
    }

    function readMemory(r, ctx, token, { op, exists, previous, address, meta }) {
        const result = op.endsWith('.has') ? exists : exists ? previous : unknown;
        emit(r, ctx, token.source, { ...meta, kind: 'Read', after: [value(address, result)], outcome: 'Fixture state' });
        return result;
    }

    function nextMemoryValue(r, ctx, token, { entry, exists, previous, address }) {
        const op = entry.access.operation;
        if (entry.mechanism === 'Memory' && /\]\s*(?:\+\+|--)$/.test(op)) {
            return steppedCounter(r, { op, address, initial: exists ? previous : 0 });
        }
        if (!op.endsWith('.set')) return unknown;
        const arg = token.expression.match(/\.set\(\s*\w+\s*,\s*([\w.]+)\s*\)/)?.[1];
        return evaluate(arg, ctx.env);
    }

    function steppedCounter(r, { op, address, initial }) {
        const next = Number.isSafeInteger(initial) ? initial + (op.endsWith('++') ? 1 : -1) : unknown;
        if (!Number.isSafeInteger(next)) invalid(r, 'memory', address + ' requires a safe integer counter');
        return next;
    }

    // Tasks and queued work recorded for this site come before the call that the source spells out.
    function actionStep(r, ctx, token) {
        const { index, idx } = r.plan;
        const actions = index.paths.get(ctx.fn.id)?.actions?.filter(a => key(a.source) === key(token.source)) || [];
        const tasks = actions.filter(a => a.kind === 'Task');
        if (tasks.length && tasks.every(task => idx.functionsById.has(task.target))) return fanOut(r, ctx, token, tasks);
        const enqueue = actions.find(a => a.kind === 'Enqueue' && idx.functionsById.has(a.target));
        if (enqueue) return enqueueWork(r, ctx, token, enqueue);
        return callStep(r, ctx, token, actions);
    }

    // Every started task keeps its own lane and outcome. Only the
    // combined wait decides whether the caller continues.
    function fanOut(r, ctx, token, tasks) {
        const source = token.source;
        const fork = emit(r, ctx, source, { kind: 'Fork', label: 'Promise.all' });
        const settled = { done: [], rejected: [], unsettled: [] };
        for (const [i, task] of tasks.entries()) startTask(r, ctx, token, { task, i, fork, settled });
        const { done, rejected, unsettled } = settled;
        // One rejection settles the wait. An unknown output leaves it open.
        const failed = rejected.length ? rejected : unsettled;
        const outcome = waitOutcome(rejected, unsettled);
        const wait = emit(r, ctx, source, { kind: 'Wait', label: 'await Promise.all', outcome });
        if (failed.length) {
            halt(r, ctx, token, { label: 'await Promise.all · ' + outcome, kind: rejected.length ? 'Error' : 'Gap',
                parents: [wait.id, ...failed.map(task => task.id)] });
        }
        emit(r, ctx, source, { kind: 'Join', label: 'All tasks fulfilled' }, [wait.id, ...done]);
        return unknown;
    }

    function startTask(r, ctx, token, { task, i, fork, settled }) {
        const lane = fork.id + ':' + i;
        r.path.lanes.set(lane, task.label);
        const child = { ...ctx, lane, address: [...ctx.address, i] };
        const end = independent(r, () => invoke(r, child, token,
            { target: r.plan.idx.functionsById.get(task.target), expression: task.label + '()', mechanism: 'Deferred work' }));
        if (!end) settled.done.push(...child.parents);
        else (end.kind === 'Error' ? settled.rejected : settled.unsettled).push({ id: end.id, name: task.label });
    }

    function waitOutcome(rejected, unsettled) {
        const names = tasks => tasks.map(task => task.name).join(', ');
        if (rejected.length) return 'Rejected · ' + names(rejected) + ' rejected';
        return unsettled.length ? 'Outcome undetermined · ' + names(unsettled) + ' output unknown' : 'All tasks fulfilled';
    }

    function enqueueWork(r, ctx, token, enqueue) {
        const row = emit(r, ctx, token.source, { kind: 'Enqueue', label: enqueue.label, mechanism: enqueue.basis });
        const pending = { ...ctx, lane: row.id };
        r.path.lanes.set(row.id, enqueue.label);
        r.deferred.push(() => invoke(r, pending, token, { target: r.plan.idx.functionsById.get(enqueue.target),
            expression: enqueue.label + '()', mechanism: enqueue.basis }));
        return unknown;
    }

    function callStep(r, ctx, token, actions) {
        const { source, expression } = token;
        const call = ctx.fn.directCalls?.find(c => key(c.source) === key(source) && c.functionId);
        const target = r.plan.idx.functionsById.get(call?.functionId || token.target);
        if (target) {
            return invoke(r, ctx, token, { target, expression: call?.expression || expression, mechanism: 'Direct call',
                awaitName: O.awaitLabel(token, actions) });
        }
        return pureStep(r, ctx, token);
    }

    function pureStep(r, ctx, token) {
        const expression = token.expression;
        if (expression === 'return') return unknown;
        const result = evaluate(expression, ctx.env);
        if (result === unknown) return modeled(r, ctx, token, 'Unsupported · ' + (expression || 'operation'));
        if (token.kind !== 'Return') {
            emit(r, ctx, token.source, { kind: 'Transform', label: expression,
                after: [value(token.binding || expression, result)] });
        }
        return result;
    }

    K.operation = operation;
})(window["MVOrganism"]);
