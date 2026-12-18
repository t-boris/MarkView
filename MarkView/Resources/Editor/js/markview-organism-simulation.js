// A bounded interpreter over snapshot facts. Source text and fixture values are
// data only. The only effects are new timeline occurrences and local state frames.
(function (O) {
    'use strict';

    const supplied = 'Simulation input · assumption';
    const derived = 'Derived from source and simulation inputs';
    const unknown = Symbol('unknown');
    const key = source => O.siteKey(source);
    const own = (obj, name) => obj != null && Object.prototype.hasOwnProperty.call(obj, name);
    const object = x => x !== null && typeof x === 'object' && !Array.isArray(x);
    const show = raw => raw === unknown || raw === undefined ? undefined : JSON.stringify(raw);
    function value(expression, raw, origin = derived, type = '', destination = '') {
        return { expression, representation: show(raw), origin, type, destination };
    }
    function bytes(expression, data, destination) {
        const preview = Array.from(data.slice(0, 32), b => '0x' + b.toString(16).padStart(2, '0')).join(' ');
        const size = data.length + (data.length === 1 ? ' byte' : ' bytes');
        return { expression, type: '[]byte · UTF-8', origin: derived, destination,
            representation: (preview || '[]') + (data.length > 32 ? ' …' : '') + ' · ' + size };
    }

    const scalar = /^(?:string|bool|boolean|number|u?int(?:8|16|32|64)?|float(?:32|64)|Int|String|Bool|Double)$/;
    function schemaFor(type, source, sites) {
        if (scalar.test(type)) return { type };
        const matches = (sites.declarations || []).filter(d => d.name === type?.split('.').pop() &&
            (d.source.filePath === source.filePath || d.uses?.some(use => key(use.source) === key(source))));
        if (matches.length !== 1 || !matches[0].members.length) return null;
        const fields = [];
        for (const member of matches[0].members) {
            const pair = member.role.match(/^(?:let |var |readonly )?(\w+)(?:\s*:\s*|\s+)(\w+)\s*[,;]?$/);
            if (!pair || !scalar.test(pair[2])) return null;
            fields.push({ name: pair[1], type: pair[2] });
        }
        return { type, fields };
    }
    function seed(schema) {
        if (schema.fields) return Object.fromEntries(schema.fields.map(field => [field.name, seed(field)]));
        return /^string$/i.test(schema.type) ? '' : /^bool/i.test(schema.type) ? false : 0;
    }
    function validate(raw, schema, path) {
        const type = schema.type;
        if (schema.fields) {
            if (!object(raw)) return path + ' expects ' + type;
            for (const field of schema.fields) {
                const error = validate(own(raw, field.name) ? raw[field.name] : undefined, field, path + '.' + field.name);
                if (error) return error;
            }
            const extra = Object.keys(raw).find(k => !schema.fields.some(f => f.name === k));
            if (extra !== undefined) return path + '.' + extra + ' is not a field of ' + type;
            return '';
        }
        const integer = type.match(/^(u?)int(\d+)?$/i);
        const bits = integer ? Number(integer[2] || 64) : 0;
        const ok = integer ? Number.isSafeInteger(raw) && (integer[1] ? raw >= 0 && raw < 2 ** bits :
            raw >= -(2 ** (bits - 1)) && raw < 2 ** (bits - 1)) :
            /^string$/i.test(type) ? typeof raw === 'string' : /^bool/i.test(type) ? typeof raw === 'boolean' : Number.isFinite(raw);
        return ok ? '' : path + ' expects ' + type + (integer ? ' (safe integer)' : '');
    }

    // Only evaluate a small grammar of pure expressions. Opaque parameters
    // never enter the environment, even when their text resembles a value.
    function evaluate(text, env, depth = 0) {
        if (!text || depth > 12) return unknown;
        const expr = text.trim().replace(/;$/, '');
        const inner = part => evaluate(part, env, depth + 1);
        if (/^\([^()]*\)$/.test(expr)) return inner(expr.slice(1, -1));
        const binary = expr.match(/^([\w.]+)\s*(===?|!==?|>=?|<=?|\+|-|\*)\s*(-?[\w.]+)$/);
        if (binary) {
            const a = inner(binary[1]), b = inner(binary[3]), op = binary[2];
            if (a === unknown || b === unknown) return unknown;
            if (op.startsWith('=') || op.startsWith('!')) {
                if (a !== null && b !== null && (typeof a === 'object' || typeof b === 'object')) return unknown;
                if (op.length === 2 && typeof a !== typeof b) return unknown;
                return op.startsWith('!') ? a !== b : a === b;
            }
            if (!Number.isFinite(a) || !Number.isFinite(b)) return unknown;
            if (op === '>') return a > b;
            if (op === '<') return a < b;
            if (op === '>=') return a >= b;
            if (op === '<=') return a <= b;
            const result = op === '+' ? a + b : op === '-' ? a - b : a * b;
            return Number.isFinite(result) && Math.abs(result) <= Number.MAX_SAFE_INTEGER ? result : unknown;
        }
        if (expr.startsWith('!')) {
            const raw = inner(expr.slice(1));
            return typeof raw === 'boolean' ? !raw : unknown;
        }
        if (/^-?\d+(?:\.\d+)?$/.test(expr) && Math.abs(Number(expr)) <= Number.MAX_SAFE_INTEGER) return Number(expr);
        if (expr === 'true' || expr === 'false') return expr === 'true';
        if (expr === 'null' || expr === 'nil') return null;
        const conversion = expr.match(/^string\(([\w.]+)\)$/);
        if (conversion) {
            const data = inner(conversion[1]);
            return data instanceof Uint8Array ? new TextDecoder().decode(data) : unknown;
        }
        if (!/^\w+(?:\.\w+)*$/.test(expr)) return unknown;
        const [name, ...parts] = expr.split('.');
        let raw = env.has(name) ? env.get(name) : unknown;
        for (const field of parts) raw = own(raw, field) ? raw[field] : unknown;
        return raw;
    }

    function simulationPlan(model, idx, index, start) {
        const sites = model.anatomy?.sites || {}, syntax = sites.scenario || {};
        const entry = index.byId.get(start.entryId) || (index.signatures.get(start.signature)?.length === 1 &&
            index.signatures.get(start.signature)[0]);
        const loc = entry?.points?.[0]?.source || start.source;
        const file = model.files.find(f => f.filePath === loc?.filePath);
        const enclosing = (idx.functionsByFile.get(file?.id) || []).filter(fn => fn.sourceLocation.line <= loc?.line &&
            (fn.sourceLocation.endLine || fn.sourceLocation.line) >= loc.line).sort((a, b) => b.sourceLocation.line - a.sourceLocation.line)[0];
        const inline = (entry?.receive?.inlineHandler || entry?.boundary?.inline) && syntax.inline?.[loc.filePath]?.[loc.line];
        const fn = entry?.fn || entry?.caller || entry?.boundary?.participant ||
            idx.functionsById.get(entry?.sender?.functionId || entry?.handlerId || entry?.receiverId || entry?.access?.functionId || start.fnId) ||
            enclosing || (inline && { name: start.label, id: key(loc), sourceLocation: loc });
        if (!fn) return null;
        const ports = new Map((sites.ports || []).map(p => [key(p.source), p]));
        const modules = new Map(model.files.map(f => [f.filePath, f.moduleId]));
        const at = source => (index.bySite.get(key(source)) || []).map(p => p.entry);
        const tokens = inline || syntax.bodies?.[fn.id];
        const args = syntax.arguments?.[fn.id] || [];
        const inputs = [];
        for (const arg of args) {
            const schema = schemaFor(arg.type, fn.sourceLocation, sites);
            if (schema) inputs.push({ ...schema, name: arg.name });
        }
        const input = Object.fromEntries(inputs.map(field => [field.name, seed(field)]));
        for (const token of tokens || []) {
            const projection = at(token.source).find(e => e.sender?.code?.projection)?.sender.code.projection;
            if (!projection || !O.supportsOrderExample(projection)) continue;
            const name = projection.parameter;
            if (!own(input, name)) inputs.push({ name, type: projection.type, fields: projection.fields });
            input[name] = { ...input[name], ID: '42', Cents: 1500 };
        }
        const unresolved = args.filter(arg => !own(input, arg.name));
        const opaqueOnly = !inputs.length && (args.length > 0 || !syntax.arguments?.[fn.id]);
        const defaults = { input: JSON.stringify(input), memory: '{}', opaque: false, choices: new Map() };
        const memory = (sites.behavior?.resources || []).filter(r =>
            (r.kind === 'Memory' || r.kind === 'Cache') && r.declarations.length === 1);
        const counts = new Map();
        for (const r of memory) counts.set(r.name, (counts.get(r.name) || 0) + 1);
        const names = new Map(memory.map(r => [key(r.declarations[0]), counts.get(r.name) > 1 ?
            r.name + ' @ ' + key(r.declarations[0]) : r.name]));
        const memoryNames = new Set(names.values());
        return { fn, defaults, inputs, unresolved, opaqueOnly, memory: [...names.values()], run };

        function run(config) {
            const path = O.scenarioGraph('Simulation', start.label, model);
            path.fixture = config;
            path.controls = [];
            path.errors = new Map();
            const stop = Symbol('stop');
            const branchEnd = Symbol('branch end');
            function invalid(field, reason) {
                path.errors.set(field, reason);
                throw stop;
            }
            function parse(raw, field, label) {
                if (raw.length > 16384) invalid(field, label + ' exceeds 16,384 characters');
                try {
                    const parsed = JSON.parse(raw);
                    // Reject excessively nested or non-finite data before rendering any preview.
                    const pending = [[parsed, 0]];
                    while (pending.length) {
                        const [node, depth] = pending.pop();
                        if (depth > 32 || typeof node === 'number' && !Number.isFinite(node)) throw new RangeError();
                        if (node && typeof node === 'object') for (const child of Object.values(node)) pending.push([child, depth + 1]);
                    }
                    return parsed;
                } catch {
                    invalid(field, label + ' expects JSON (finite numbers, up to 32 levels)');
                }
            }
            let frame = {};
            function emit(ctx, source, data, parents = ctx.parents) {
                if (path.rows.length >= 400) throw stop;
                const moduleId = modules.get(source.filePath);
                const row = O.addOccurrence(path, { source, frame, fnId: ctx.fn.id, moduleId,
                    from: (index.homes.get(ctx.fn.id) || index.homes.get(moduleId) || idx.modulesById.get(moduleId))?.name, origin: derived,
                    ...data }, parents, ctx);
                ctx.parents = [row.id];
                if (path.rows.length === 400) {
                    row.kind = 'Gap';
                    row.outcome = row.label = 'Simulation limit reached · output unknown';
                    throw stop;
                }
                return row;
            }
            let ended = null;
            function halt(ctx, token, label, kind = 'Gap', extra = {}, parents = ctx.parents) {
                ended = emit(ctx, token.source, { kind, label, outcome: label, ...extra }, parents);
                throw branchEnd;
            }
            // Unknown output or a thrown error ends the current call chain.
            // Invalid fixtures and the global step budget still end the run.
            // Returns the occurrence that ended the branch: an Error for a
            // rejection, a Gap for an unknown output, null when the work completed.
            function independent(work) {
                try { work(); return null; }
                catch (error) {
                    if (error !== branchEnd) throw error;
                    return ended;
                }
            }
            // Address choices by call path and source operation. Dropping an earlier
            // branch must never slide a later response onto a different operation.
            function choice(ctx, token, label, options, initial = '', hint = '') {
                const id = JSON.stringify([...ctx.address, key(token.source), token.kind]);
                const current = config.choices.get(id) || { mode: options[0], raw: initial };
                path.controls.push({ id, label, options, hint, source: token.source, ...current });
                if (!options.includes(current.mode)) invalid(id, 'Choose a supported outcome');
                return { ...current, id, read: () => parse(current.raw, id, label) };
            }
            function modeled(ctx, token, label) {
                const answer = choice(ctx, token, label, ['Output unknown', 'Modeled result'], 'null');
                if (answer.mode === 'Output unknown') halt(ctx, token, label + ' · output unknown');
                const result = answer.read();
                emit(ctx, token.source, { kind: 'Model', label, origin: supplied,
                    after: [value(token.binding || token.expression, result, supplied)], outcome: 'Unsupported operation · modeled result' });
                return result;
            }

            function publish(ctx, token, routes) {
                const route = routes[0], sender = route.sender?.code;
                const projection = sender?.projection, destination = route.subject?.subject || route.send?.destination;
                const before = [], after = [];
                /** @type {symbol|Uint8Array} */ let data = unknown;
                if (projection) {
                    const input = ctx.env.get(projection.parameter), field = projection.sentField;
                    if (own(input, field) && typeof input[field] === 'string') {
                        data = new TextEncoder().encode(input[field]);
                        const ignored = projection.fields.filter(f => f.name !== field).map(f => f.name);
                        before.push({ ...value(projection.parameter, input, ctx.inputOrigin, projection.type, destination),
                            note: 'Only ' + field + ' contributes.' + (ignored.length ? ' Omitted · ' + ignored.join(', ') : '') });
                    }
                } else if (sender?.sendsParameterData) {
                    data = evaluate(sender.payload, ctx.env);
                }
                if (!projection && typeof sender?.payload === 'string') {
                    const field = sender.payload.match(/^\[\]byte\((\w+)\)$/)?.[1];
                    const raw = evaluate(field, ctx.env);
                    if (typeof raw === 'string') data = new TextEncoder().encode(raw);
                }
                if (data instanceof Uint8Array) after.push(bytes(sender.payload, data, destination));
                else after.push(value(sender?.payload || token.expression, unknown, derived, '', destination));
                const candidates = routes.filter(r => r.site || r.receive);
                const label = route.label;
                let order = [];
                if (candidates.length) {
                    const hint = candidates.map((r, i) => (i + 1) + ' · ' +
                        (r.site?.code?.callback || r.receive?.handler || key(r.site || r.receive.source)) +
                        (r.site?.code?.queueGroup ? ' · group ' + r.site.code.queueGroup : '')).join('\n');
                    const answer = choice(ctx, token, 'Deliver ' + label, ['Delivery order', 'No delivery'],
                        candidates.length === 1 ? '[1]' : '[]', hint + '\nEnter receiver numbers in order, e.g. [2,1]. At most one per competing group.');
                    order = answer.mode === 'No delivery' ? [] : answer.read();
                    const seen = new Set();
                    if (!Array.isArray(order) || order.length > candidates.length) invalid(answer.id, 'Expected an array of receiver numbers');
                    for (const n of order) {
                        const r = candidates[n - 1];
                        if (!Number.isInteger(n) || !r) invalid(answer.id, 'Unknown receiver number');
                        const group = r.site?.code?.queueGroup || n;
                        if (seen.has(group)) invalid(answer.id, 'Duplicate receiver or competing group');
                        seen.add(group);
                    }
                }
                const send = emit(ctx, token.source, { kind: 'Send', label, entryId: route.id,
                    mechanism: route.mechanism, to: destination, before, after, origin: supplied,
                    outcome: !candidates.length ? 'Modeled publish · no known subscriber' :
                        order.length ? 'Modeled delivery order ' + JSON.stringify(order) : 'Assumed no delivery' });
                for (const [i, n] of order.entries()) {
                    const r = candidates[n - 1], site = r.site || r.receive.source;
                    const target = idx.functionsById.get(r.site?.code?.handlerId || r.receiverId);
                    const lane = send.id + '/' + n;
                    path.lanes.set(lane, 'Delivery ' + (i + 1) + ' · ' + (target?.name || r.label));
                    const branch = { ...ctx, parents: [send.id], lane, address: [...ctx.address, key(token.source), key(site)] };
                    const received = emit(branch, site, { kind: 'Receive', label: 'Modeled receive · ' + r.label,
                        mechanism: route.mechanism, entryId: r.id, origin: supplied, before: after,
                        outcome: 'Assumed delivery ' + (i + 1) + ' of ' + order.length });
                    if (!target) {
                        emit(branch, site, { kind: 'Gap', label: 'Receiver body unresolved', outcome: 'Output unknown' });
                        continue;
                    }
                    independent(() => enter(target, branch, [r.site ? { Data: data } : data], received.id));
                }
                return unknown;
            }

            function request(ctx, token, port, transport) {
                const label = port.operation + ' ' + (port.destination || 'HTTP');
                const reader = transport?.reply?.find(p => p.operation === 'Read response');
                const responseType = reader?.response?.match(/:\s*(\w+)$/)?.[1];
                const schema = responseType && schemaFor(responseType, reader.source, sites);
                const answer = choice(ctx, token, label, ['HTTP 200', 'Timeout', 'Network error', 'HTTP 500'],
                    JSON.stringify(schema ? seed(schema) : {}), responseType || 'Response body · JSON');
                const raw = evaluate(port.argument, ctx.env);
                const send = emit(ctx, token.source, { kind: 'Send', label, entryId: transport?.id,
                    mechanism: 'HTTP', to: port.destination, outcome: 'Modeled request',
                    before: [value(port.argument, raw, ctx.inputOrigin, port.inputType, port.destination)],
                    after: [value(port.request, port.request?.startsWith('JSON.stringify(') ? show(raw) : raw,
                        derived, port.request ? 'JSON' : '', port.destination)] });
                // Go's HTTP functions return (response, error). A non-2xx
                // status is still a response. Only source code can retry it.
                const pair = /^http\.(Get|Post)\(/.test(token.expression) && token.binding?.match(/^(\w+)\s*,\s*(\w+)$/);
                function bindPair(response, error) {
                    if (pair[1] !== '_') ctx.env.set(pair[1], response);
                    if (pair[2] !== '_') ctx.env.set(pair[2], error);
                }
                if (!answer.mode.startsWith('HTTP ')) {
                    const reason = answer.mode + ' · request failed';
                    const failure = { origin: supplied, entryId: send.entryId, mechanism: 'HTTP',
                        after: [{ status: 'error', representation: answer.mode, origin: supplied, destination: pair?.[2] }] };
                    if (!pair) halt(ctx, token, reason, 'Error', failure);
                    bindPair(null, { error: answer.mode });
                    emit(ctx, token.source, { ...failure, kind: 'Error', label: reason, outcome: reason });
                    return null;
                }
                const body = answer.read(), status = Number(answer.mode.slice(5));
                if (schema && status === 200) {
                    const error = validate(body, schema, responseType);
                    if (error) invalid(answer.id, error);
                }
                const reply = { status, ok: status === 200, body };
                if (pair) bindPair({ StatusCode: status, body }, null);
                emit(ctx, token.source, { kind: 'Receive', label: answer.mode, entryId: send.entryId,
                    mechanism: 'HTTP', origin: supplied, outcome: 'Modeled response from ' + port.destination,
                    after: [value('Body', body, supplied, responseType || 'JSON', pair ? pair[1] : token.binding)] });
                return reply;
            }

            function boundary(ctx, token, port, state, transport) {
                const source = token.source, mechanism = state?.mechanism || port.mechanism;
                const access = state?.access;
                const operation = access?.operation || port.operation;
                const peer = state?.label || port.destination;
                const label = [operation, peer, access?.key].filter(Boolean).join(' · ');
                const read = access ? access.role === 'Read' : port.direction === 'inbound';
                const database = mechanism === 'Database';
                const options = database && read ? ['Row', 'Empty result', 'Error'] :
                    read ? ['Read value', 'Error'] : ['Success', 'Error'];
                const answer = choice(ctx, token, label, options, database ? '{}' : read ? '""' : 'null');
                const meta = { mechanism, entryId: state?.id || transport?.id, origin: supplied };
                if (answer.mode === 'Error') halt(ctx, token, label + ' · error', 'Error',
                    { ...meta, after: [{ status: 'error', origin: supplied }] });
                const empty = answer.mode === 'Empty result';
                const raw = empty ? null : answer.read();
                if (database && read && !empty && !object(raw)) invalid(answer.id, 'Row expects a JSON object');
                const item = value(token.binding || operation, raw, supplied, answer.mode);
                emit(ctx, source, { ...meta, kind: read ? 'Read' : mechanism === 'Process' ? 'Launch' : 'Write', label,
                    to: peer, before: [value(token.expression, unknown)], after: [empty ? { ...item, status: 'empty' } : item],
                    outcome: 'Modeled ' + answer.mode.toLowerCase() + ' · isolated fixture' });
                return raw;
            }

            function storage(ctx, token, entry) {
                const { resource, access } = entry;
                const name = resource.declarations.length === 1 ? names.get(key(resource.declarations[0])) : undefined;
                const index = evaluate(access.key, ctx.env);
                const op = access.operation;
                if (name === undefined || !['string', 'number'].includes(typeof index)) return modeled(ctx, token, op);
                const map = own(frame, name) ? frame[name] : {};
                const exists = own(map, index);
                const previous = exists ? map[index] : undefined;
                const address = name + '[' + show(index) + ']';
                const before = { ...value(address, previous), representation: exists ? show(previous) : 'Missing' };
                const meta = { label: op, mechanism: entry.mechanism, entryId: entry.id, before: [before] };
                if (access.role === 'Read') {
                    const result = op.endsWith('.has') ? exists : exists ? previous : unknown;
                    emit(ctx, token.source, { ...meta, kind: 'Read', after: [value(address, result)], outcome: 'Fixture state' });
                    return result;
                }
                let next = unknown;
                if (entry.mechanism === 'Memory' && /\]\s*(?:\+\+|--)$/.test(op)) {
                    const initial = exists ? previous : 0;
                    if (Number.isSafeInteger(initial)) next = initial + (op.endsWith('++') ? 1 : -1);
                    if (!Number.isSafeInteger(next)) invalid('memory', address + ' requires a safe integer counter');
                } else if (op.endsWith('.set')) {
                    const arg = token.expression.match(/\.set\(\s*\w+\s*,\s*([\w.]+)\s*\)/)?.[1];
                    next = evaluate(arg, ctx.env);
                }
                if (next === unknown) return modeled(ctx, token, op);
                frame = { ...frame, [name]: { ...map, [index]: next } };
                emit(ctx, token.source, { ...meta, kind: 'Write', after: [value(address, next)],
                    state: address + ' · ' + before.representation + ' → ' + show(next), outcome: 'Updated simulation memory' });
                return next;
            }

            function invoke(ctx, token, target, expression, mechanism, awaitName = '') {
                const call = expression.match(/^(?:await\s+)?[\w.]+\((.*)\)\s*;?$/);
                const values = call?.[1] ? call[1].split(',').map(arg => evaluate(arg, ctx.env)) : [];
                const data = call?.[1]?.match(/^string\(([\w.]+)\)$/)?.[1];
                const wire = data && evaluate(data, ctx.env);
                if (wire instanceof Uint8Array) {
                    emit(ctx, token.source, { kind: 'Transform', label: 'Message bytes → string',
                        before: [bytes(data, wire, target.name)], after: [value(call[1], values[0], derived, 'string', target.name)] });
                }
                const name = target.qualifiedName || target.name;
                const row = emit(ctx, token.source, { kind: 'Call', label: expression, to: name, mechanism,
                    before: values.map((raw, i) => value(syntax.arguments?.[target.id]?.[i]?.name, raw)) });
                const child = { ...ctx, address: [...ctx.address, key(token.source), target.id] };
                const wait = awaitName && emit(ctx, token.source, { kind: 'Wait', label: awaitName });
                const result = enter(target, child, values, row.id);
                emit(ctx, token.source, { kind: 'Resume', label: 'Return from ' + name, after: [value(token.binding, result.output)] },
                    wait ? [wait.id, ...result.parents] : result.parents);
                return result.output;
            }

            function operation(ctx, token) {
                const { source, expression } = token;
                const entries = at(source);
                const routes = entries.filter(e => e.layer === 'transport' && (e.sender && key(e.sender) === key(source) ||
                    e.mechanism === 'Queue' && e.send && key(e.send.source) === key(source)));
                if (routes.length) return publish(ctx, token, routes);
                const port = ports.get(key(source));
                const transport = entries.find(e => e.layer === 'transport' && e.send === port && port);
                const state = entries.find(e => e.access && key(e.access.source) === key(source) && e.mechanism !== 'Cache') ||
                    entries.find(e => e.access && key(e.access.source) === key(source));
                if (state && ['Memory', 'Cache'].includes(state.mechanism) && !port) return storage(ctx, token, state);
                if (state?.mechanism === 'Database' || ['File', 'CLI', 'Stream', 'Process'].includes(port?.mechanism)) {
                    return boundary(ctx, token, port, state?.mechanism === 'Cache' ? null : state, transport);
                }
                if (port?.mechanism === 'HTTP') {
                    if (port.direction === 'outbound') return request(ctx, token, port, transport);
                    if (port.operation === 'Read response') {
                        const response = ctx.env.get(port.binding);
                        if (!own(response, 'body')) return modeled(ctx, token, 'Read unbound HTTP response');
                        emit(ctx, source, { kind: 'Transform', label: port.operation, mechanism: 'HTTP',
                            before: [value(port.binding, response.body, supplied, port.format)],
                            after: [value(token.binding, response.body, derived, port.response)] });
                        return response.body;
                    }
                    if (port.direction === 'response') {
                        const arg = expression?.match(/(?:json|send|sendStatus)\(([\w.]+)\)/)?.[1];
                        const raw = evaluate(arg, ctx.env);
                        emit(ctx, source, { kind: 'Boundary exit', label: port.operation, mechanism: 'HTTP',
                            outcome: port.response, after: [value(arg, raw, derived, port.response, 'Request origin')] });
                        ctx.finished = true;
                        return raw;
                    }
                }
                const tx = transactions.get(key(source));
                if (tx) return boundary(ctx, token, tx, null, null);
                const actions = index.paths.get(ctx.fn.id)?.actions?.filter(a => key(a.source) === key(source)) || [];
                const tasks = actions.filter(a => a.kind === 'Task');
                if (tasks.length && tasks.every(task => idx.functionsById.has(task.target))) {
                    // Every started task keeps its own lane and outcome. Only the
                    // combined wait decides whether the caller continues.
                    const fork = emit(ctx, source, { kind: 'Fork', label: 'Promise.all' });
                    const done = [], rejected = [], unsettled = [];
                    for (const [i, task] of tasks.entries()) {
                        const lane = fork.id + ':' + i;
                        path.lanes.set(lane, task.label);
                        const child = { ...ctx, lane, address: [...ctx.address, i] };
                        const end = independent(() =>
                            invoke(child, token, idx.functionsById.get(task.target), task.label + '()', 'Deferred work'));
                        if (!end) done.push(...child.parents);
                        else (end.kind === 'Error' ? rejected : unsettled).push({ id: end.id, name: task.label });
                    }
                    // One rejection settles the wait. An unknown output leaves it open.
                    const failed = rejected.length ? rejected : unsettled;
                    const names = failed.map(task => task.name).join(', ');
                    const outcome = rejected.length ? 'Rejected · ' + names + ' rejected' :
                        unsettled.length ? 'Outcome undetermined · ' + names + ' output unknown' : 'All tasks fulfilled';
                    const wait = emit(ctx, source, { kind: 'Wait', label: 'await Promise.all', outcome });
                    if (failed.length) {
                        halt(ctx, token, 'await Promise.all · ' + outcome, rejected.length ? 'Error' : 'Gap', {},
                            [wait.id, ...failed.map(task => task.id)]);
                    }
                    emit(ctx, source, { kind: 'Join', label: 'All tasks fulfilled' }, [wait.id, ...done]);
                    return unknown;
                }
                const enqueue = actions.find(a => a.kind === 'Enqueue' && idx.functionsById.has(a.target));
                if (enqueue) {
                    const row = emit(ctx, source, { kind: 'Enqueue', label: enqueue.label, mechanism: enqueue.basis });
                    const pending = { ...ctx, lane: row.id };
                    path.lanes.set(row.id, enqueue.label);
                    deferred.push(() => invoke(pending, token, idx.functionsById.get(enqueue.target), enqueue.label + '()', enqueue.basis));
                    return unknown;
                }
                const call = ctx.fn.directCalls?.find(c => key(c.source) === key(source) && c.functionId);
                const target = idx.functionsById.get(call?.functionId || token.target);
                if (target) return invoke(ctx, token, target, call?.expression || expression, 'Direct call', O.awaitLabel(token, actions));
                if (expression === 'return') return unknown;
                const result = evaluate(expression, ctx.env);
                if (result === unknown) return modeled(ctx, token, 'Unsupported · ' + (expression || 'operation'));
                if (token.kind !== 'Return') emit(ctx, source, { kind: 'Transform', label: expression,
                    after: [value(token.binding || expression, result)] });
                return result;
            }

            // Structured decisions are consumed once, even in skipped branches.
            // An unresolved condition requires an explicit choice before continuing.
            function walk(ctx, body) {
                const stack = [];
                let active = true;
                for (const token of body) {
                    const { kind, source, expression } = token;
                    if (kind === 'End') { active = stack.pop() ?? false; continue; }
                    if (kind === 'Else') { active = stack.at(-1) && !active; continue; }
                    if (kind === 'Decision') {
                        stack.push(active);
                        if (!active) continue;
                        const raw = evaluate(expression, ctx.env);
                        const known = typeof raw === 'boolean';
                        if (known) active = raw;
                        else {
                            const answer = choice(ctx, token, expression, ['Output unknown', 'False', 'True']);
                            if (answer.mode === 'Output unknown') halt(ctx, token, 'Choose predicate · ' + expression + ' · output unknown');
                            active = answer.mode === 'True';
                        }
                        const origin = known ? derived : supplied;
                        const gate = at(source).find(e => e.check);
                        emit(ctx, source, { kind: 'Decision', label: (active ? 'True' : 'False') + ' · ' + expression,
                            origin, entryId: gate?.id, mechanism: gate?.mechanism,
                            after: [value(expression, active, origin, 'boolean')], outcome: active ? 'True branch' : 'False branch' });
                        continue;
                    }
                    if (!active) continue;
                    if (kind === 'Limit') halt(ctx, token, 'Analysis limit · output unknown');
                    if (kind === 'Error') halt(ctx, token, 'Throw · error exit', 'Error');
                    const result = operation(ctx, token);
                    if (token.binding && !token.binding.includes(',')) ctx.env.set(token.binding, result);
                    if (ctx.finished) return result;
                    if (kind === 'Return') {
                        emit(ctx, source, { kind, label: 'Return', outcome: 'Return to caller',
                            after: [value(expression, result)] });
                        return result;
                    }
                }
                const source = ctx.fn.sourceLocation;
                emit(ctx, { ...source, line: source.endLine || source.line }, { kind: 'Return', label: 'End of body',
                    outcome: ctx.groups.length ? 'Return to caller' : 'End of entry function' });
                return unknown;
            }
            function enter(target, parent, args, group) {
                const source = target.sourceLocation, env = new Map();
                const ctx = { ...parent, fn: target, groups: [...parent.groups, group], env, inputOrigin: derived };
                if (ctx.groups.length > 8) halt(ctx, { source }, 'Call depth limit · output unknown');
                for (const [i, arg] of (syntax.arguments?.[target.id] || []).entries()) env.set(arg.name, i < args.length ? args[i] : unknown);
                emit(ctx, source, { kind: 'Entry', label: target.name, precision: 'function' });
                const body = syntax.bodies?.[target.id];
                const output = body ? walk(ctx, body) : modeled(ctx, { source, kind: 'Entry' }, 'Unsupported body · ' + target.name);
                return { parents: ctx.parents, output };
            }

            const transactions = new Map(), deferred = [];
            for (const resource of sites.behavior?.resources || []) for (const access of resource.accesses) {
                for (const tx of access.transaction || []) transactions.set(key(tx.source), {
                    operation: tx.role, mechanism: 'Database', destination: resource.client, direction: 'outbound'
                });
            }
            try {
                if (opaqueOnly && !config.opaque) invalid('input', 'Unknown parameter types. Choose opaque input to continue.');
                const raw = opaqueOnly ? config.input : parse(config.input, 'input', 'Arguments');
                const env = new Map(), before = [];
                if (opaqueOnly) {
                    before.push(value('Opaque input · no field propagation', raw, supplied));
                } else {
                    if (!object(raw)) invalid('input', 'Arguments expects a JSON object');
                    for (const field of inputs) {
                        const input = own(raw, field.name) ? raw[field.name] : undefined;
                        const error = validate(input, field, 'Arguments.' + field.name);
                        if (error) invalid('input', error);
                        env.set(field.name, input);
                        before.push(value(field.name, input, supplied, field.type));
                    }
                    for (const name of Object.keys(raw)) {
                        if (env.has(name)) continue;
                        const arg = unresolved.find(arg => arg.name === name);
                        if (!arg) invalid('input', 'Unknown argument · ' + name);
                        if (!config.opaque) invalid('input', name + ' has an unknown type. Choose opaque input to include it.');
                        before.push(value(name + ' · opaque, no field propagation', raw[name], supplied, arg.type));
                    }
                }
                frame = parse(config.memory, 'memory', 'Initial memory');
                if (!object(frame)) invalid('memory', 'Initial memory expects an object of named maps');
                for (const [name, contents] of Object.entries(frame)) {
                    if (!memoryNames.has(name) || !object(contents)) invalid('memory', 'Expected a known memory map · ' + name);
                }
                const ctx = { fn, parents: [], address: [fn.id], env, inputOrigin: supplied, groups: [], lane: 'main' };
                before.push(value('Initial memory', frame, supplied));
                emit(ctx, fn.sourceLocation, { kind: 'Entry', label: fn.name, origin: supplied, precision: 'function', before,
                    outcome: opaqueOnly ? 'Opaque · fields unavailable' : 'Supplied arguments and initial memory' });
                independent(() => {
                    if (tokens) walk(ctx, tokens);
                    else modeled(ctx, { source: fn.sourceLocation, kind: 'Entry' }, 'Unsupported body · ' + fn.name);
                });
                while (deferred.length) independent(deferred.shift());
            } catch (error) {
                if (error !== stop) throw error;
            }
            path.initial = path.rows[0]?.id;
            return path;
        }
    }

    O.simulationPlan = simulationPlan;
})(window["MVOrganism"]);
