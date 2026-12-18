// Occurrences from one snapshot. The graph records only supported links.
// Lane and display order are for navigation, not evidence of execution order.
(function (O) {
    'use strict';

    const sourceOrigin = 'Source code · possible';
    const observedOrigin = 'Recording · observed';
    const bodyKinds = new Set(['Transform', 'Return', 'Operation', 'Limit', 'Error']);
    const key = loc => loc?.filePath + ':' + loc?.line;
    const fnName = fn => fn.qualifiedName || fn.name;
    const value = (origin, fields) => ({ origin, ...fields });
    const sourceValue = fields => value(sourceOrigin, fields);

    function graph(mode, label, model) {
        return {
            mode, label, snapshot: model.snapshotId,
            revision: model.sourceKind === 'liveWorkspace' ? 'Live local code' + (model.gitRevision ? ' · ' + model.gitRevision.slice(0, 8) : '') :
                model.gitRevision ? model.gitRevision.slice(0, 12) + ' · ' + model.snapshotId : model.snapshotId,
            rows: [], byId: new Map(), children: new Map(), lanes: new Map([['main', 'Main path']])
        };
    }

    function add(path, data, parents = [], context = {}) {
        const id = data.id || 'step-' + (path.rows.length + 1);
        const row = { id, parents, lane: context.lane || 'main', groups: context.groups || [],
            origin: path.mode === 'Recorded run' ? observedOrigin : sourceOrigin, ...data };
        path.rows.push(row);
        path.byId.set(id, row);
        for (const parent of parents) {
            if (!path.children.has(parent)) path.children.set(parent, []);
            path.children.get(parent).push(id);
        }
        return row;
    }

    function entrySignature(entry) {
        if (!entry) return '';
        return JSON.stringify([entry.layer, entry.mechanism, entry.label,
            entry.boundary?.direction, entry.boundary?.operation, entry.boundary?.destination,
            entry.points?.[0]?.source?.filePath, entry.site?.code?.callback, entry.listener?.subject]);
    }

    function awaitLabel(token, actions) {
        // An assigned result can carry the await in the right-hand expression.
        return actions.find(a => a.kind === 'Wait')?.label || (/^await\s/.test(token.expression) ? token.expression : '');
    }

    function sourceScenario(model, idx, index, start) {
        const path = graph('Explore from source', start.label, model);
        const sites = model.anatomy?.sites || {}, syntax = sites.scenario || {};
        const files = new Map(model.files.map(file => [file.filePath, file]));
        const fnAt = loc => (idx.functionsByFile.get(files.get(loc?.filePath)?.id) || [])
            .filter(fn => fn.sourceLocation.line <= loc.line && (fn.sourceLocation.endLine || fn.sourceLocation.line) >= loc.line)
            .sort((a, b) => b.sourceLocation.line - a.sourceLocation.line)[0];
        const exits = new Map();
        for (const port of sites.ports || []) if (port.direction === 'response') exits.set(key(port.source), port);
        const sameSite = loc => index.bySite.get(key(loc)) || [];
        const related = (loc, test) => [...new Set(sameSite(loc).filter(test).map(p => p.entry))];
        const owner = loc => {
            const file = files.get(loc?.filePath);
            return (index.homes.get(fnAt(loc)?.id) || index.homes.get(file?.moduleId) || idx.modulesById.get(file?.moduleId))?.name;
        };
        function append(data, parents, ctx) {
            return add(path, { from: owner(data.source), fnId: ctx.fn?.id, ...data }, parents, ctx);
        }
        function limit(source, reason, parents, ctx) {
            if (path.rows.length >= 401) {
                // Other frontiers were already cut by the global budget.
                return [];
            }
            append({ kind: 'Gap', label: reason, source, outcome: reason }, parents, ctx);
            return [];
        }
        function branch(row, suffix, name, ctx) {
            const lane = row.id + ':' + suffix;
            path.lanes.set(lane, name);
            return { ...ctx, lane };
        }
        function enter(fn, parents, ctx) {
            const source = fn.sourceLocation;
            if (path.rows.length >= 360) return limit(source, 'Exploration limit reached', parents, ctx);
            if (ctx.stack.includes(fn.id)) return limit(source, 'Recursive continuation · further visits unresolved', parents, ctx);
            if (ctx.stack.length >= 6) return limit(source, 'Nested call limit reached', parents, ctx);
            const inner = { ...ctx, fn, stack: [...ctx.stack, fn.id], returns: [] };
            const entry = append({ kind: 'Entry', label: fnName(fn), source, precision: 'function' }, parents, inner);
            const tokens = syntax.bodies?.[fn.id];
            if (!tokens) {
                const line = entry.source.line;
                const first = (index.paths.get(fn.id)?.actions || []).find(a => a.source && a.source.line !== line)?.source;
                return limit(first || source, 'Control flow unresolved at available function scope', [entry.id],
                    inner);
            }
            const tail = walk(tokens, { index: 0 }, [entry.id], inner);
            if (tail.length) {
                inner.returns.push(append({ kind: 'Return', label: 'End of body', source: { ...source, line: source.endLine || source.line },
                    outcome: parents.length ? 'Possible return to caller' : 'End of entry function' }, tail, inner).id);
            }
            return inner.returns;
        }

        function invoke(label, token, parents, ctx, target, mechanism, awaitName = '') {
            const call = append({ kind: 'Call', label, source: token.source, mechanism, targetId: target.id,
                to: owner(target.sourceLocation), before: [sourceValue({ expression: token.expression, destination: fnName(target) })] }, parents, ctx);
            const wait = awaitName && append({ kind: 'Wait', label: awaitName, source: token.source }, [call.id], ctx);
            const returns = enter(target, [call.id], { ...ctx, groups: [...ctx.groups, call.id] });
            if (!returns.length) return [];
            const continuation = append({ kind: 'Resume', label: 'Return from ' + fnName(target), source: token.source,
                outcome: wait ? 'Continue after successful await' : 'Possible return to call site' },
                wait ? [wait.id, ...returns] : returns, ctx);
            return [continuation.id];
        }

        function deliveries(source, routes, send, ctx) {
            if (!routes.length) return;
            for (const [i, entry] of routes.entries()) {
                const receiver = entry.site || entry.receive?.source;
                const next = branch(send, i, entry.site?.code?.queueGroup ? 'Eligible · ' + entry.site.code.queueGroup :
                    receiver ? 'Possible receiver ' + (i + 1) : 'Unresolved destination', ctx);
                if (entry.receive?.direction === 'interface') {
                    limit(receiver, 'Service signature · implementation unknown', [send.id], next);
                    continue;
                }
                if (!receiver) {
                    const reason = entry.gap || 'External boundary · receiver unresolved';
                    limit(source, reason, [send.id], next);
                    continue;
                }
                const fn = idx.functionsById.get(entry.site?.code?.handlerId || entry.receiverId);
                const receipt = append({ kind: 'Receive', label: 'Possible receive · ' + entry.label,
                    mechanism: entry.mechanism, source: receiver, entryId: entry.id, from: owner(source) || entry.bus?.displayName, to: owner(receiver),
                    before: [sourceValue({ expression: entry.sender?.code?.payload || entry.receive?.request })],
                    outcome: 'Candidate route · ' +
                        (entry.bus ? O.matchReason(entry.subject, entry.listener) : 'matching mechanism and operation') }, [send.id], next);
                if (fn) enter(fn, [receipt.id], { ...next, groups: [...ctx.groups, receipt.id] });
                else if (entry.receive?.inlineHandler && syntax.inline?.[receiver.filePath]?.[receiver.line]) {
                    const tail = walk(syntax.inline[receiver.filePath][receiver.line], { index: 0 }, [receipt.id], next);
                    if (tail.length) append({ kind: 'Return', label: 'End of inline handler', source: receiver,
                        outcome: 'Possible return to entry boundary' }, tail, next);
                } else limit(receiver, entry.gap || 'Receiver body unresolved', [receipt.id], next);
            }
        }

        function sendAt(source, parents, ctx, routes) {
            const entry = routes[0], port = entry.send, sender = entry.sender;
            const projection = sender?.code?.projection;
            const destination = port?.destination || entry.subject?.subject || 'Unknown destination';
            const expression = port?.argument || sender?.code?.payload || port?.request;
            const before = [sourceValue({ expression, type: projection?.type || port?.inputType, destination })];
            const after = projection ? [sourceValue({ expression, type: '[]byte', destination })] : [];
            const send = append({ kind: entry.mechanism === 'Queue' ? 'Enqueue' : 'Send', label: entry.label, source,
                entryId: entry.id, mechanism: entry.mechanism, to: destination, before, after,
                outcome: 'Possible send' }, parents, ctx);
            deliveries(source, routes, send, ctx);
            return [send.id];
        }

        function operation(token, parents, ctx) {
            const source = token.source;
            if (token.kind === 'Error') {
                append({ kind: 'Error', label: 'Throw', source, outcome: 'Possible error exit',
                    after: [sourceValue({ expression: token.expression })] }, parents, ctx);
                return [];
            }
            if (token.kind === 'Limit') return limit(source, 'Source analysis limit reached', parents, ctx);
            const routes = related(source, p => p.entry.layer === 'transport' &&
                (p.point.role === 'Sender' || p.point.role === 'Publisher' || p.point.role === 'Request'));
            if (routes.length) return sendAt(source, parents, ctx, routes);

            const reply = exits.get(key(source));
            if (reply) {
                if (reply.operation === 'Read response') {
                    return [append({ kind: 'Receive', label: reply.operation, source, mechanism: reply.mechanism,
                        outcome: 'Possible response · content unavailable',
                        after: [sourceValue({ expression: reply.argument, type: reply.format || reply.response })] }, parents, ctx).id];
                }
                return finish(token, parents, ctx, reply);
            }
            const state = related(source, p => p.entry.layer === 'state' && ['Write', 'Read'].includes(p.point.role))[0];
            if (state) {
                return [append({ kind: state.access?.role || 'Write', label: state.access?.operation || token.expression, source,
                    entryId: state.id, mechanism: state.mechanism, state: state.label,
                    outcome: 'Possible state access', before: [sourceValue({ expression: state.access?.key })] }, parents, ctx).id];
            }
            const actions = index.paths.get(ctx.fn?.id)?.actions?.filter(a => key(a.source) === key(source)) || [];
            const tasks = actions.filter(a => a.kind === 'Task');
            if (tasks.length) {
                const fork = append({ kind: 'Fork', label: 'Promise.all', source }, parents, ctx);
                const done = [];
                for (const [i, task] of tasks.entries()) {
                    const lane = branch(fork, i, task.label, ctx);
                    const target = idx.functionsById.get(task.target);
                    if (target) done.push(...invoke(task.label, token, [fork.id], lane, target, 'Deferred work'));
                    else limit(source, 'Task target unresolved · ' + task.label, [fork.id], lane);
                }
                const wait = append({ kind: 'Wait', label: 'await Promise.all', source }, [fork.id], ctx);
                if (done.length !== tasks.length) return limit(source, 'Successful continuation unresolved', [wait.id], ctx);
                return [append({ kind: 'Join', label: 'Successful fulfillment', source,
                    outcome: 'All inputs must fulfill. Rejection can end the wait earlier.' }, [wait.id, ...done], ctx).id];
            }
            const deferred = actions.find(a => a.kind === 'Enqueue');
            if (deferred) {
                const queued = append({ kind: 'Enqueue', label: deferred.label, source, mechanism: deferred.basis }, parents, ctx);
                const target = idx.functionsById.get(deferred.target);
                const lane = branch(queued, 0, 'Possible worker · ' + deferred.label, ctx);
                if (target) invoke(deferred.label, token, [queued.id], lane, target, deferred.basis);
                else limit(source, 'Worker unresolved', [queued.id], lane);
                return [queued.id];
            }
            const direct = ctx.fn?.directCalls?.find(call => key(call.source) === key(source) && call.functionId);
            const target = idx.functionsById.get(direct?.functionId || token.target);
            if (target) {
                const tail = invoke(direct?.expression || token.expression, token, parents, ctx, target,
                    'Direct call', awaitLabel(token, actions));
                return token.kind === 'Return' && tail.length ? finish(token, tail, ctx) : tail;
            }
            if (token.dynamic || token.candidates?.length) {
                const call = append({ kind: 'Dispatch', label: token.expression, source, mechanism: 'Runtime-dependent call',
                    outcome: 'Known candidates and unresolved target' }, parents, ctx);
                for (const [i, id] of (token.candidates || []).entries()) {
                    const candidate = idx.functionsById.get(id);
                    if (!candidate) continue;
                    const lane = branch(call, i, 'Candidate · ' + fnName(candidate), ctx);
                    invoke(fnName(candidate), token, [call.id], lane, candidate, 'Candidate implementation');
                }
                return limit(source, 'Other receivers or dispatch target unresolved', [call.id], branch(call, 'unknown', 'Unresolved dispatch', ctx));
            }
            if (token.kind === 'Transform') {
                return [append({ kind: 'Transform', label: token.expression, source,
                    after: [sourceValue({ expression: token.expression })] }, parents, ctx).id];
            }
            if (token.kind === 'Return' && token.supportedExpression) return finish(token, parents, ctx);
            return limit(source, 'Unsupported operation · ' + (token.expression || 'expression unknown'), parents, ctx);
        }

        function finish(token, parents, ctx, reply = null) {
            const expression = reply?.argument || token.expression;
            const row = append({ kind: reply ? 'Boundary exit' : 'Return', label: reply?.operation || 'Return',
                source: token.source, mechanism: reply?.mechanism,
                outcome: reply?.format || reply?.response || 'Possible return to caller or entry boundary',
                after: [sourceValue({ expression, type: reply?.response, destination: reply ? 'Request origin' : 'Caller' })] }, parents, ctx);
            ctx.returns.push(row.id);
            return [];
        }

        function walk(tokens, cursor, heads, ctx) {
            while (cursor.index < tokens.length) {
                const token = tokens[cursor.index++];
                if (token.kind === 'Else' || token.kind === 'End') return heads;
                if (token.kind === 'Decision') {
                    const gate = heads.length && related(token.source, p => p.entry.layer === 'protection' && p.entry.check)[0];
                    const decision = heads.length && append({ kind: 'Decision', label: token.expression, source: token.source,
                        entryId: gate?.id, mechanism: gate?.mechanism, outcome: 'Either alternative is possible' }, heads, ctx);
                    const yes = decision && append({ kind: 'Alternative', label: 'True · ' + token.expression, source: token.source },
                        [decision.id], branch(decision, 'true', 'True branch', ctx));
                    const trueHeads = walk(tokens, cursor, yes ? [yes.id] : [], yes ? { ...ctx, lane: yes.lane } : ctx);
                    const marker = tokens[cursor.index - 1];
                    const hasElse = marker.kind === 'Else';
                    const no = decision && append({ kind: 'Alternative', label: 'False · ' + token.expression,
                        source: hasElse ? marker.source : token.source }, [decision.id], branch(decision, 'false', 'False branch', ctx));
                    const falseHeads = hasElse ? walk(tokens, cursor, no ? [no.id] : [], no ? { ...ctx, lane: no.lane } : ctx) : no ? [no.id] : [];
                    heads = [...trueHeads, ...falseHeads];
                    if (heads.length > 1) heads = [append({ kind: 'Merge', label: 'Continue after conditional',
                        source: tokens[cursor.index - 1].source, outcome: 'Either surviving alternative reaches this point' }, heads, ctx).id];
                } else if (heads.length && bodyKinds.has(token.kind)) {
                    heads = path.rows.length >= 360 ? limit(token.source, 'Exploration limit reached', heads, ctx) :
                        operation(token, heads, ctx);
                }
            }
            return heads;
        }

        const ctx = { fn: null, stack: [], groups: [], returns: [] };
        const entry = start.entryId && index.byId.get(start.entryId) || (start.signature &&
            index.signatures.get(start.signature)?.length === 1 && index.signatures.get(start.signature)[0]);
        const loc = entry?.points?.[0]?.source || start.source;
        function beginSite() {
            const sending = entry?.sender || entry?.send || entry?.boundary?.direction === 'outbound' && (entry.boundary.transport?.sender || entry.boundary.transport?.send);
            if (sending) {
                const first = entry.sender || sending.source || sending;
                const routes = related(first, p => p.entry.layer === 'transport' &&
                    (p.point.role === 'Sender' || p.point.role === 'Publisher' || p.point.role === 'Request'));
                sendAt(first, [], ctx, routes.length ? routes : [entry]);
                return;
            }
            const fn = idx.functionsById.get(entry?.handlerId || entry?.receiverId || entry?.site?.code?.handlerId ||
                entry?.boundary?.participant?.id || start.fnId);
            if (entry?.fn) {
                enter(entry.fn, [], ctx);
                return;
            }
            if (entry?.boundary?.direction === 'outbound' && fn) {
                enter(fn, [], ctx);
                return;
            }
            if (entry?.caller || entry?.check || entry?.access) {
                const caller = entry.caller || fnAt(loc);
                if (caller) { enter(caller, [], ctx); return; }
            }
            if (!entry && fn) {
                const parents = [...index.exchange.inputs.get(fn.id) || [], ...index.exchange.callers.get(fn.id) || []]
                    .slice(0, 30).map(caller => {
                        const exact = caller.actions?.find(a => a.target === fn.id)?.source;
                        return append({ kind: 'Cause', label: caller.label, source: exact || caller.points[0]?.source,
                            mechanism: caller.mechanism, outcome: 'Possible source-linked entry or caller' }, [], ctx).id;
                    });
                enter(fn, parents, ctx);
                return;
            }
            if (!entry && !start.topic && loc && !['file', 'module'].includes(start.precision) && fnAt(loc)) {
                enter(fnAt(loc), [], ctx);
                return;
            }
            const row = append({ kind: 'Entry', label: start.label, source: loc, entryId: entry?.id,
                mechanism: entry?.mechanism, moduleId: start.moduleId, precision: start.precision }, [], ctx);
            if (fn) enter(fn, [row.id], ctx);
            else if (entry?.receive?.inlineHandler || entry?.boundary?.inline) {
                const tokens = syntax.inline?.[loc.filePath]?.[loc.line];
                if (tokens) {
                    const tail = walk(tokens, { index: 0 }, [row.id], ctx);
                    if (tail.length) append({ kind: 'Return', label: 'End of inline handler', source: loc,
                        outcome: 'Possible return to entry boundary' }, tail, ctx);
                } else limit(loc, 'Inline handler control flow unresolved', [row.id], ctx);
            } else if (!entry && ['file', 'module'].includes(start.precision)) {
                const scope = start.precision === 'file' ? files.get(loc?.filePath)?.moduleId : start.moduleId;
                const supported = (index.byModule?.get(scope) || []).filter(p =>
                    (start.precision === 'module' || p.point.source.filePath === loc?.filePath) &&
                    (p.entry.boundary?.direction === 'inbound' || p.point.role === 'Entry' && p.entry.fn?.isEntryPoint));
                const operations = [...new Set(supported.map(p => p.entry))].slice(0, 16);
                for (const [i, operation] of operations.entries()) {
                    const lane = branch(row, i, 'Known entry point', ctx);
                    const point = operation.points[0];
                    const candidate = append({ kind: 'Entry site', label: operation.label, source: point.source,
                        entryId: operation.id, outcome: 'Known source operation within the selected scope' }, [row.id], lane);
                    const handler = operation.fn || operation.boundary?.participant;
                    if (handler) enter(handler, [candidate.id], lane);
                    else limit(point.source, 'Handler unresolved', [candidate.id], lane);
                }
                if (!operations.length) limit(loc, 'No executable operation resolved within the selected scope', [row.id], ctx);
            } else limit(loc, entry?.gap || (start.entryId && !entry ? 'Starting operation unavailable in this revision or scope' :
                'No supported continuation at available source precision'), [row.id], ctx);
        }

        if (start.topic) {
            const row = append({ kind: 'Entry', label: start.label, mechanism: start.busName }, [], ctx);
            const routes = index.rows.filter(e => e.layer === 'transport' && e.bus?.id === start.busId && e.subject?.id === start.topic);
            const publishers = new Map();
            for (const route of routes) if (route.sender) {
                const address = key(route.sender);
                if (!publishers.has(address)) publishers.set(address, []);
                publishers.get(address).push(route);
            }
            if (publishers.size) for (const group of publishers.values()) {
                sendAt(group[0].sender, [row.id], branch(row, key(group[0].sender), 'Possible publisher', ctx), group);
            } else if (routes.length) deliveries(null, routes, row, ctx);
            else limit(null, 'No local operations known for this subject', [row.id], ctx);
        } else beginSite();

        // An internal operation starts on its own row. Keep its justified predecessors available.
        path.initial = (start.source && path.rows.find(row => key(row.source) === key(start.source) &&
            !['Entry', 'Cause'].includes(row.kind))?.id) || path.rows.find(row => row.kind !== 'Cause')?.id;
        return path;
    }

    function attributePreview(raw, type) {
        if (O.redacted(raw)) return 'Redacted';
        if (raw == null) return 'Unavailable';
        if (type !== 'bytes') return previewValue({ representation: raw });
        const data = String(raw);
        if (!/^(?:[A-Za-z0-9+/]*)(?:={0,2})$/.test(data) || data.length % 4) return 'Invalid Base64';
        const size = data.length / 4 * 3 - (data.endsWith('==') ? 2 : data.endsWith('=') ? 1 : 0);
        const bytes = Array.from(atob(data.slice(0, 32)), c => '0x' + c.charCodeAt(0).toString(16).padStart(2, '0'));
        return bytes.join(' ') + (size > bytes.length ? '…' : '') + ' · ' + size + ' bytes';
    }

    function capturedMessage(span, event) {
        const fields = [], metadata = [];
        const bound = new Set();
        for (const binding of event.bindings || []) {
            const { scope, field, attribute, status, valueType } = binding;
            const attributes = scope === 'span' ? span.attributes : event.attributes;
            const raw = Object.hasOwn(attributes || {}, attribute) ? attributes[attribute] : null;
            const captured = status === 'captured' && raw != null && !O.redacted(raw);
            if (captured || status === 'redacted') bound.add(scope + '.' + attribute);
            const evidence = [];
            if (binding.annotation) evidence.push('Producer annotation · ' + binding.annotation + ' → ' + field);
            for (const rule of binding.mappings || []) {
                evidence.push('Project mapping · ' + [rule.snapshotId, rule.service, rule.operation, rule.direction,
                    rule.destination].filter(Boolean).join(' · ') + ' · ' + scope + '.' + attribute + ' → ' + field);
            }
            fields.push({ expression: field, type: valueType || 'Unknown type', destination: event.destination,
                origin: (captured ? 'Captured attribute · ' : 'Attribute · ') + scope + '.' + attribute, evidence, status,
                redacted: status === 'redacted' || O.redacted(raw),
                representation: captured ? attributePreview(raw, valueType) : undefined });
        }
        for (const [scope, source] of [['event', event], ['span', span]]) {
            for (const [key, value] of Object.entries(source.attributes || {})) {
                if (bound.has(scope + '.' + key) || scope === 'event' && key.startsWith('markview.payload.field.')) continue;
                const type = source.attributeTypes?.[key];
                metadata.push({ label: scope + '.' + key, value: attributePreview(value, type), type });
            }
        }
        return { fields, metadata };
    }

    function recordedScenario(model, recording, side = 'single') {
        const roots = recording.spans.filter(s => !s.parentSpanId);
        const path = graph('Recorded run', recording.name + (roots.length === 1 ? ' · ' + roots[0].name : ''), model);
        const spans = new Map(recording.spans.map(span => [span.spanKey, span]));
        const boundaries = O.recordedBoundaries(model, recording);
        const links = new Map();
        for (const link of recording.messageLinks || []) {
            if (!link.sendEventId || !link.receiveEventId) continue;
            for (const id of [link.sendEventId, link.receiveEventId]) {
                if (!links.has(id)) links.set(id, []);
                links.get(id).push(link);
            }
        }
        const children = new Map();
        for (const span of spans.values()) {
            const parent = span.traceId + ':' + span.parentSpanId;
            if (!spans.has(parent)) continue;
            if (!children.has(parent)) children.set(parent, []);
            children.get(parent).push(span.spanKey);
        }
        for (const span of spans.values()) {
            const parent = span.traceId + ':' + span.parentSpanId;
            const siblings = children.get(parent) || [];
            const lane = siblings.length > 1 ? 'children:' + parent + ':' + siblings.indexOf(span.spanKey) : 'main';
            if (lane !== 'main') path.lanes.set(lane, 'Child ' + (siblings.indexOf(span.spanKey) + 1) + ' · ' + spans.get(parent).name);
            const target = O.spanTargetInfo(span);
            const source = target.mapped && target.filePath ? { filePath: target.filePath, line: target.line || 1 } : null;
            const parents = [...new Set([parent, span.retryOfSpanKey])].filter(id => spans.has(id));
            const kind = span.statusCode === 'error' ? 'Error' : span.isWaitingInterval ? 'Wait' : span.isRetryAttempt ? 'Retry' : 'Span';
            const context = { source, moduleId: target.moduleId, precision: target.precision, fnId: target.functionId,
                span, side, observed: true, boundary: boundaries.get(span.spanKey) };
            add(path, { ...context, id: span.spanKey, kind, label: span.name, from: span.serviceName,
                offsetMs: span.startOffsetMs, mechanism: span.isRetryAttempt ? 'Linked retry' : kind,
                outcome: kind === 'Error' ? span.statusMessage || 'Recorded error' : kind === 'Wait' ? span.waitKind || 'Recorded wait' :
                    'Span ended · ' + (span.statusCode || 'status unknown') }, parents, { lane });
            for (const [i, event] of (span.events || []).entries()) {
                const send = event.kind === 'messageSend';
                if (!send && event.kind !== 'messageReceive') continue;
                const id = event.occurrenceId || span.spanKey + ':event:' + i;
                const delivery = links.get(id) || [];
                const causes = send ? [span.spanKey] : [span.spanKey, ...delivery.map(link => link.sendEventId)];
                const destination = event.destination || 'Unknown destination';
                const { fields, metadata } = capturedMessage(span, event);
                add(path, { ...context, id, kind: send ? 'Send' : 'Receive', label: destination,
                    from: send ? span.serviceName : destination, to: send ? destination : span.serviceName,
                    mechanism: event.name, offsetMs: event.offsetMs, event, delivery, metadata,
                    before: send ? [] : fields, after: send ? fields : [],
                    outcome: delivery.length ? 'Observed delivery · ' + delivery.map(link => link.causalKind).join(', ') :
                        send ? 'No confirmed receive' : 'Observed receipt · source send unresolved'
                }, causes, { lane, groups: [span.spanKey] });
            }
        }
        for (const [i, gap] of (recording.observationGaps || []).entries()) {
            path.lanes.set('gaps', 'Observation gaps');
            add(path, { id: gap.id || 'gap-' + i, kind: 'Gap', label: 'Observation gap', offsetMs: gap.startOffsetMs,
                origin: 'Recording · coverage gap', outcome: gap.parentSpanKey ? 'No child span observed' : 'No span observed', gap },
                [], { lane: 'gaps' });
        }
        path.rows.sort((a, b) => a.offsetMs - b.offsetMs);
        path.initial = path.rows[0]?.id;
        return path;
    }

    function previewValue(item) {
        const raw = item.representation;
        if (item.status === 'conflict') return 'Conflict · unavailable';
        if (item.redacted) return 'Redacted';
        if (item.status === 'error') return 'Error' + (raw == null ? '' : ' · ' + String(raw).slice(0, 180));
        if (item.status === 'empty') return 'Empty result';
        if (raw == null) return 'Unavailable';
        const text = raw === '' ? '""' : String(raw);
        return text.length > 180 ? text.slice(0, 180) + '… · ' + text.length + ' characters' : text;
    }

    /** Each run's occurrence behind a divergence: its message event when the divergence names one, else its span. */
    function divergenceOccurrences(div) {
        return ['A', 'B'].flatMap(side => {
            const event = div['eventId' + side], id = event || div['spanKey' + side];
            return id ? [{ side, id, event: Boolean(event) }] : [];
        });
    }

    const unpairedEventReasons = { missingFields: 'Unknown destination',
        ambiguousKey: 'Repeated direction and destination',
        noCounterpart: 'No event with this direction and destination in the other run' };

    /** Sends and receives of one run that stay unpaired inside its paired steps, each at its own recorded time. */
    function unpairedMessageEvents(cmp, side) {
        return (cmp.pairs || []).flatMap(pair => (pair.unpairedEvents || []).filter(event => event.run === side).map(event => ({
            id: event.eventId, side, offsetMs: event.offsetMs, reason: unpairedEventReasons[event.reason],
            label: (event.kind === 'messageSend' ? 'Send' : 'Receive') + ' · ' + (event.destination || 'Unknown destination') +
                ' · ' + pair.stepKey + ' · attempt ' + pair.attemptNumber
        }))).sort((a, b) => a.offsetMs - b.offsetMs);
    }

    Object.assign(O, { scenarioGraph: graph, addOccurrence: add, entrySignature, awaitLabel, sourceScenario, recordedScenario,
        capturedMessage, previewValue, divergenceOccurrences, unpairedMessageEvents });
})(window["MVOrganism"]);
