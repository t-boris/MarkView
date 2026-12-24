// Possible paths read from source. A walk appends occurrences to one graph;
// `s` carries the snapshot lookups and that graph.
(function (O) {
    'use strict';

    const { key, fnName, sourceValue } = O.scenarioKit;
    const bodyKinds = new Set(['Transform', 'Return', 'Operation', 'Limit', 'Error']);

    function sourceScenario(model, idx, index, start) {
        const s = explorer(model, idx, index, start);
        const ctx = { fn: null, stack: [], groups: [], returns: [] };
        if (start.topic) beginTopic(s, start, ctx);
        else beginSite(s, start, ctx);
        s.path.initial = initialRow(s.path, start);
        return s.path;
    }

    function explorer(model, idx, index, start) {
        const sites = model.anatomy?.sites || {}, syntax = sites.scenario || {};
        const files = new Map(model.files.map(file => [file.filePath, file]));
        const exits = new Map();
        for (const port of sites.ports || []) if (port.direction === 'response') exits.set(key(port.source), port);
        return { path: O.scenarioGraph('Explore from source', start.label, model), idx, index, sites, syntax, files, exits };
    }

    // An internal operation starts on its own row. Keep its justified predecessors available.
    function initialRow(path, start) {
        const own = start.source && path.rows.find(row => key(row.source) === key(start.source) &&
            !['Entry', 'Cause'].includes(row.kind))?.id;
        return own || path.rows.find(row => row.kind !== 'Cause')?.id;
    }

    function fnAt(s, loc) {
        return (s.idx.functionsByFile.get(s.files.get(loc?.filePath)?.id) || [])
            .filter(fn => covers(fn.sourceLocation, loc))
            .sort((a, b) => b.sourceLocation.line - a.sourceLocation.line)[0];
    }

    function covers(range, loc) {
        return range.line <= loc.line && (range.endLine || range.line) >= loc.line;
    }

    function related(s, loc, test) {
        return [...new Set((s.index.bySite.get(key(loc)) || []).filter(test).map(p => p.entry))];
    }

    function sendingRoutes(s, loc) {
        return related(s, loc, p => p.entry.layer === 'transport' &&
            (p.point.role === 'Sender' || p.point.role === 'Publisher' || p.point.role === 'Request'));
    }

    function owner(s, loc) {
        const file = s.files.get(loc?.filePath);
        const home = s.index.homes.get(fnAt(s, loc)?.id) || s.index.homes.get(file?.moduleId);
        return (home || s.idx.modulesById.get(file?.moduleId))?.name;
    }

    function append(s, data, parents, ctx) {
        return O.addOccurrence(s.path, { from: owner(s, data.source), fnId: ctx.fn?.id, ...data }, parents, ctx);
    }

    function limit(s, source, reason, parents, ctx) {
        // Past the global budget, other frontiers were already cut.
        if (s.path.rows.length >= 401) return [];
        append(s, { kind: 'Gap', label: reason, source, outcome: reason }, parents, ctx);
        return [];
    }

    function branch(s, row, suffix, name, ctx) {
        const lane = row.id + ':' + suffix;
        s.path.lanes.set(lane, name);
        return { ...ctx, lane };
    }

    function refusedEntry(s, fn, ctx) {
        if (s.path.rows.length >= 360) return 'Exploration limit reached';
        if (ctx.stack.includes(fn.id)) return 'Recursive continuation · further visits unresolved';
        if (ctx.stack.length >= 6) return 'Nested call limit reached';
        return '';
    }

    function enter(s, fn, parents, ctx) {
        const source = fn.sourceLocation;
        const refusal = refusedEntry(s, fn, ctx);
        if (refusal) return limit(s, source, refusal, parents, ctx);
        const inner = { ...ctx, fn, stack: [...ctx.stack, fn.id], returns: [] };
        const entry = append(s, { kind: 'Entry', label: fnName(fn), source, precision: 'function' }, parents, inner);
        const tokens = s.syntax.bodies?.[fn.id];
        if (!tokens) return unresolvedBody(s, entry, inner);
        const tail = walk(s, tokens, { index: 0 }, [entry.id], inner);
        if (tail.length) endOfBody(s, tail, inner, parents.length);
        return inner.returns;
    }

    function unresolvedBody(s, entry, ctx) {
        const line = entry.source.line;
        const first = (s.index.paths.get(ctx.fn.id)?.actions || []).find(a => a.source && a.source.line !== line)?.source;
        return limit(s, first || ctx.fn.sourceLocation, 'Control flow unresolved at available function scope', [entry.id], ctx);
    }

    function endOfBody(s, tail, ctx, hasCaller) {
        const source = ctx.fn.sourceLocation;
        ctx.returns.push(append(s, { kind: 'Return', label: 'End of body',
            source: { ...source, line: source.endLine || source.line },
            outcome: hasCaller ? 'Possible return to caller' : 'End of entry function' }, tail, ctx).id);
    }

    function invoke(s, call, parents, ctx) {
        const { label, token, target, mechanism, awaitName } = call;
        const row = append(s, { kind: 'Call', label, source: token.source, mechanism, targetId: target.id,
            to: owner(s, target.sourceLocation),
            before: [sourceValue({ expression: token.expression, destination: fnName(target) })] }, parents, ctx);
        const wait = awaitName && append(s, { kind: 'Wait', label: awaitName, source: token.source }, [row.id], ctx);
        const returns = enter(s, target, [row.id], { ...ctx, groups: [...ctx.groups, row.id] });
        if (!returns.length) return [];
        const continuation = append(s, { kind: 'Resume', label: 'Return from ' + fnName(target), source: token.source,
            outcome: wait ? 'Continue after successful await' : 'Possible return to call site' },
            wait ? [wait.id, ...returns] : returns, ctx);
        return [continuation.id];
    }

    function deliveries(s, source, routes, send, ctx) {
        if (!routes.length) return;
        for (const [i, entry] of routes.entries()) {
            const receiver = entry.site || entry.receive?.source;
            const next = branch(s, send, i, deliveryLaneName(entry, receiver, i), ctx);
            if (entry.receive?.direction === 'interface') {
                limit(s, receiver, 'Service signature · implementation unknown', [send.id], next);
            } else if (!receiver) {
                limit(s, source, entry.gap || 'External boundary · receiver unresolved', [send.id], next);
            } else {
                receive(s, { entry, receiver, source, send }, next, ctx);
            }
        }
    }

    function deliveryLaneName(entry, receiver, i) {
        const group = entry.site?.code?.queueGroup;
        if (group) return 'Eligible · ' + group;
        return receiver ? 'Possible receiver ' + (i + 1) : 'Unresolved destination';
    }

    function receive(s, delivery, next, ctx) {
        const { entry, receiver, send } = delivery;
        const fn = s.idx.functionsById.get(entry.site?.code?.handlerId || entry.receiverId);
        const receipt = append(s, receiptData(s, delivery), [send.id], next);
        if (fn) {
            enter(s, fn, [receipt.id], { ...next, groups: [...ctx.groups, receipt.id] });
            return;
        }
        const inline = entry.receive?.inlineHandler && s.syntax.inline?.[receiver.filePath]?.[receiver.line];
        if (inline) inlineHandler(s, inline, receipt, receiver, next);
        else limit(s, receiver, entry.gap || 'Receiver body unresolved', [receipt.id], next);
    }

    function receiptData(s, { entry, receiver, source }) {
        return { kind: 'Receive', label: 'Possible receive · ' + entry.label,
            mechanism: entry.mechanism, source: receiver, entryId: entry.id,
            from: owner(s, source) || entry.bus?.displayName, to: owner(s, receiver),
            before: [sourceValue({ expression: entry.sender?.code?.payload || entry.receive?.request })],
            outcome: 'Candidate route · ' +
                (entry.bus ? O.matchReason(entry.subject, entry.listener) : 'matching mechanism and operation') };
    }

    function inlineHandler(s, tokens, opening, source, ctx) {
        const tail = walk(s, tokens, { index: 0 }, [opening.id], ctx);
        if (tail.length) append(s, { kind: 'Return', label: 'End of inline handler', source,
            outcome: 'Possible return to entry boundary' }, tail, ctx);
    }

    function sendAt(s, source, parents, ctx, routes) {
        const entry = routes[0], port = entry.send, sender = entry.sender;
        const projection = sender?.code?.projection;
        const destination = port?.destination || entry.subject?.subject || 'Unknown destination';
        const expression = port?.argument || sender?.code?.payload || port?.request;
        const before = [sourceValue({ expression, type: projection?.type || port?.inputType, destination })];
        const after = projection ? [sourceValue({ expression, type: '[]byte', destination })] : [];
        const send = append(s, { kind: entry.mechanism === 'Queue' ? 'Enqueue' : 'Send', label: entry.label, source,
            entryId: entry.id, mechanism: entry.mechanism, to: destination, before, after,
            outcome: 'Possible send' }, parents, ctx);
        deliveries(s, source, routes, send, ctx);
        return [send.id];
    }

    function operation(s, token, parents, ctx) {
        const source = token.source;
        if (token.kind === 'Error') return throwExit(s, token, parents, ctx);
        if (token.kind === 'Limit') return limit(s, source, 'Source analysis limit reached', parents, ctx);
        const routes = sendingRoutes(s, source);
        if (routes.length) return sendAt(s, source, parents, ctx, routes);
        const reply = s.exits.get(key(source));
        if (reply) return replyStep(s, token, parents, ctx, reply);
        const state = related(s, source, p => p.entry.layer === 'state' && ['Write', 'Read'].includes(p.point.role))[0];
        if (state) return stateAccess(s, state, token, parents, ctx);
        return actionStep(s, token, parents, ctx);
    }

    function throwExit(s, token, parents, ctx) {
        append(s, { kind: 'Error', label: 'Throw', source: token.source, outcome: 'Possible error exit',
            after: [sourceValue({ expression: token.expression })] }, parents, ctx);
        return [];
    }

    function replyStep(s, token, parents, ctx, reply) {
        if (reply.operation !== 'Read response') return finish(s, token, parents, ctx, reply);
        return [append(s, { kind: 'Receive', label: reply.operation, source: token.source, mechanism: reply.mechanism,
            outcome: 'Possible response · content unavailable',
            after: [sourceValue({ expression: reply.argument, type: reply.format || reply.response })] }, parents, ctx).id];
    }

    function stateAccess(s, state, token, parents, ctx) {
        return [append(s, { kind: state.access?.role || 'Write', label: state.access?.operation || token.expression,
            source: token.source, entryId: state.id, mechanism: state.mechanism, state: state.label,
            outcome: 'Possible state access', before: [sourceValue({ expression: state.access?.key })] }, parents, ctx).id];
    }

    // Deferred work recorded for this site comes before the call that the source spells out.
    function actionStep(s, token, parents, ctx) {
        const actions = s.index.paths.get(ctx.fn?.id)?.actions?.filter(a => key(a.source) === key(token.source)) || [];
        const tasks = actions.filter(a => a.kind === 'Task');
        if (tasks.length) return forkTasks(s, tasks, token, parents, ctx);
        const deferred = actions.find(a => a.kind === 'Enqueue');
        if (deferred) return enqueueWork(s, deferred, token, parents, ctx);
        return callStep(s, actions, token, parents, ctx);
    }

    function forkTasks(s, tasks, token, parents, ctx) {
        const source = token.source;
        const fork = append(s, { kind: 'Fork', label: 'Promise.all', source }, parents, ctx);
        const done = [];
        for (const [i, task] of tasks.entries()) {
            const lane = branch(s, fork, i, task.label, ctx);
            const target = s.idx.functionsById.get(task.target);
            if (target) done.push(...invoke(s, { label: task.label, token, target, mechanism: 'Deferred work' }, [fork.id], lane));
            else limit(s, source, 'Task target unresolved · ' + task.label, [fork.id], lane);
        }
        const wait = append(s, { kind: 'Wait', label: 'await Promise.all', source }, [fork.id], ctx);
        if (done.length !== tasks.length) return limit(s, source, 'Successful continuation unresolved', [wait.id], ctx);
        return [append(s, { kind: 'Join', label: 'Successful fulfillment', source,
            outcome: 'All inputs must fulfill. Rejection can end the wait earlier.' }, [wait.id, ...done], ctx).id];
    }

    function enqueueWork(s, deferred, token, parents, ctx) {
        const source = token.source;
        const queued = append(s, { kind: 'Enqueue', label: deferred.label, source, mechanism: deferred.basis }, parents, ctx);
        const target = s.idx.functionsById.get(deferred.target);
        const lane = branch(s, queued, 0, 'Possible worker · ' + deferred.label, ctx);
        if (target) invoke(s, { label: deferred.label, token, target, mechanism: deferred.basis }, [queued.id], lane);
        else limit(s, source, 'Worker unresolved', [queued.id], lane);
        return [queued.id];
    }

    function callStep(s, actions, token, parents, ctx) {
        const direct = ctx.fn?.directCalls?.find(call => key(call.source) === key(token.source) && call.functionId);
        const target = s.idx.functionsById.get(direct?.functionId || token.target);
        if (!target) return uncalledStep(s, token, parents, ctx);
        const tail = invoke(s, { label: direct?.expression || token.expression, token, target, mechanism: 'Direct call',
            awaitName: O.awaitLabel(token, actions) }, parents, ctx);
        return token.kind === 'Return' && tail.length ? finish(s, token, tail, ctx) : tail;
    }

    function uncalledStep(s, token, parents, ctx) {
        const source = token.source;
        if (token.dynamic || token.candidates?.length) return dispatch(s, token, parents, ctx);
        if (token.kind === 'Transform') {
            return [append(s, { kind: 'Transform', label: token.expression, source,
                after: [sourceValue({ expression: token.expression })] }, parents, ctx).id];
        }
        if (token.kind === 'Return' && token.supportedExpression) return finish(s, token, parents, ctx);
        return limit(s, source, 'Unsupported operation · ' + (token.expression || 'expression unknown'), parents, ctx);
    }

    function dispatch(s, token, parents, ctx) {
        const source = token.source;
        const call = append(s, { kind: 'Dispatch', label: token.expression, source, mechanism: 'Runtime-dependent call',
            outcome: 'Known candidates and unresolved target' }, parents, ctx);
        for (const [i, id] of (token.candidates || []).entries()) {
            const candidate = s.idx.functionsById.get(id);
            if (!candidate) continue;
            const lane = branch(s, call, i, 'Candidate · ' + fnName(candidate), ctx);
            invoke(s, { label: fnName(candidate), token, target: candidate, mechanism: 'Candidate implementation' },
                [call.id], lane);
        }
        return limit(s, source, 'Other receivers or dispatch target unresolved', [call.id],
            branch(s, call, 'unknown', 'Unresolved dispatch', ctx));
    }

    function finish(s, token, parents, ctx, reply = null) {
        const expression = reply?.argument || token.expression;
        const row = append(s, { kind: reply ? 'Boundary exit' : 'Return', label: reply?.operation || 'Return',
            source: token.source, mechanism: reply?.mechanism,
            outcome: reply?.format || reply?.response || 'Possible return to caller or entry boundary',
            after: [sourceValue({ expression, type: reply?.response, destination: reply ? 'Request origin' : 'Caller' })] },
            parents, ctx);
        ctx.returns.push(row.id);
        return [];
    }

    function walk(s, tokens, cursor, heads, ctx) {
        while (cursor.index < tokens.length) {
            const token = tokens[cursor.index++];
            if (token.kind === 'Else' || token.kind === 'End') return heads;
            if (token.kind === 'Decision') {
                heads = conditional(s, { tokens, cursor, token }, heads, ctx);
            } else if (heads.length && bodyKinds.has(token.kind)) {
                heads = s.path.rows.length >= 360 ? limit(s, token.source, 'Exploration limit reached', heads, ctx) :
                    operation(s, token, heads, ctx);
            }
        }
        return heads;
    }

    // Both branches are consumed from the token stream even when nothing reaches the decision.
    function conditional(s, at, heads, ctx) {
        const { tokens, cursor, token } = at;
        const decision = heads.length && decisionRow(s, token, heads, ctx);
        const trueHeads = conditionalSide(s, at, decision, { side: true, source: token.source }, ctx);
        const marker = tokens[cursor.index - 1];
        const hasElse = marker.kind === 'Else';
        const falseHeads = conditionalSide(s, at, decision,
            { side: false, source: hasElse ? marker.source : token.source, empty: !hasElse }, ctx);
        const merged = [...trueHeads, ...falseHeads];
        if (merged.length <= 1) return merged;
        return [append(s, { kind: 'Merge', label: 'Continue after conditional',
            source: tokens[cursor.index - 1].source, outcome: 'Either surviving alternative reaches this point' }, merged, ctx).id];
    }

    // An `empty` side has no tokens of its own: the alternative itself is its head.
    /** @param {{ side: boolean, source: any, empty?: boolean }} branchSide */
    function conditionalSide(s, at, decision, branchSide, ctx) {
        const { side, source, empty } = branchSide;
        const row = decision && alternative(s, decision, { side, source, token: at.token }, ctx);
        const heads = row ? [row.id] : [];
        if (empty) return heads;
        return walk(s, at.tokens, at.cursor, heads, row ? { ...ctx, lane: row.lane } : ctx);
    }

    function decisionRow(s, token, heads, ctx) {
        const gate = related(s, token.source, p => p.entry.layer === 'protection' && p.entry.check)[0];
        return append(s, { kind: 'Decision', label: token.expression, source: token.source,
            entryId: gate?.id, mechanism: gate?.mechanism, outcome: 'Either alternative is possible' }, heads, ctx);
    }

    function alternative(s, decision, { side, source, token }, ctx) {
        const lane = branch(s, decision, String(side), side ? 'True branch' : 'False branch', ctx);
        return append(s, { kind: 'Alternative', label: (side ? 'True · ' : 'False · ') + token.expression, source },
            [decision.id], lane);
    }

    function beginTopic(s, start, ctx) {
        const row = append(s, { kind: 'Entry', label: start.label, mechanism: start.busName }, [], ctx);
        const routes = s.index.rows.filter(e => e.layer === 'transport' && e.bus?.id === start.busId &&
            e.subject?.id === start.topic);
        const publishers = publishersBySite(routes);
        if (publishers.size) {
            for (const group of publishers.values()) {
                sendAt(s, group[0].sender, [row.id], branch(s, row, key(group[0].sender), 'Possible publisher', ctx), group);
            }
        } else if (routes.length) deliveries(s, null, routes, row, ctx);
        else limit(s, null, 'No local operations known for this subject', [row.id], ctx);
    }

    function publishersBySite(routes) {
        const publishers = new Map();
        for (const route of routes) if (route.sender) {
            const address = key(route.sender);
            if (!publishers.has(address)) publishers.set(address, []);
            publishers.get(address).push(route);
        }
        return publishers;
    }

    function startEntry(s, start) {
        const bySignature = start.signature && s.index.signatures.get(start.signature)?.length === 1 &&
            s.index.signatures.get(start.signature)[0];
        return start.entryId && s.index.byId.get(start.entryId) || bySignature;
    }

    function outboundSend(entry) {
        const boundary = entry?.boundary;
        return entry?.sender || entry?.send ||
            boundary?.direction === 'outbound' && (boundary.transport?.sender || boundary.transport?.send);
    }

    function startFunction(s, entry, start) {
        return s.idx.functionsById.get(entry?.handlerId || entry?.receiverId || entry?.site?.code?.handlerId ||
            entry?.boundary?.participant?.id || start.fnId);
    }

    function beginSite(s, start, ctx) {
        const entry = startEntry(s, start);
        const sending = outboundSend(entry);
        if (sending) {
            beginSend(s, entry, sending, ctx);
            return;
        }
        const begin = { start, entry, loc: entry?.points?.[0]?.source || start.source, fn: startFunction(s, entry, start) };
        if (!beginInFunction(s, begin, ctx)) beginAtSite(s, begin, ctx);
    }

    function beginSend(s, entry, sending, ctx) {
        const first = entry.sender || sending.source || sending;
        const routes = sendingRoutes(s, first);
        sendAt(s, first, [], ctx, routes.length ? routes : [entry]);
    }

    // Starts that can open a function body directly. False leaves the start to its source site.
    function beginInFunction(s, { start, entry, loc, fn }, ctx) {
        if (entry?.fn) {
            enter(s, entry.fn, [], ctx);
            return true;
        }
        if (entry?.boundary?.direction === 'outbound' && fn) {
            enter(s, fn, [], ctx);
            return true;
        }
        if (beginInCaller(s, entry, loc, ctx)) return true;
        if (!entry && fn) {
            enter(s, fn, causes(s, fn, ctx), ctx);
            return true;
        }
        return beginInEnclosing(s, { start, entry, loc }, ctx);
    }

    function beginInCaller(s, entry, loc, ctx) {
        if (!(entry?.caller || entry?.check || entry?.access)) return false;
        const caller = entry.caller || fnAt(s, loc);
        if (!caller) return false;
        enter(s, caller, [], ctx);
        return true;
    }

    function beginInEnclosing(s, { start, entry, loc }, ctx) {
        if (entry || start.topic || !loc || ['file', 'module'].includes(start.precision)) return false;
        const enclosing = fnAt(s, loc);
        if (!enclosing) return false;
        enter(s, enclosing, [], ctx);
        return true;
    }

    function causes(s, fn, ctx) {
        const exchange = s.index.exchange;
        return [...exchange.inputs.get(fn.id) || [], ...exchange.callers.get(fn.id) || []]
            .slice(0, 30).map(caller => {
                const exact = caller.actions?.find(a => a.target === fn.id)?.source;
                return append(s, { kind: 'Cause', label: caller.label, source: exact || caller.points[0]?.source,
                    mechanism: caller.mechanism, outcome: 'Possible source-linked entry or caller' }, [], ctx).id;
            });
    }

    function beginAtSite(s, { start, entry, loc, fn }, ctx) {
        const row = append(s, { kind: 'Entry', label: start.label, source: loc, entryId: entry?.id,
            mechanism: entry?.mechanism, moduleId: start.moduleId, precision: start.precision }, [], ctx);
        if (fn) enter(s, fn, [row.id], ctx);
        else if (entry?.receive?.inlineHandler || entry?.boundary?.inline) beginInline(s, row, loc, ctx);
        else if (!entry && ['file', 'module'].includes(start.precision)) beginScope(s, row, { start, loc }, ctx);
        else limit(s, loc, unsupportedStart(start, entry), [row.id], ctx);
    }

    function unsupportedStart(start, entry) {
        return entry?.gap || (start.entryId && !entry ? 'Starting operation unavailable in this revision or scope' :
            'No supported continuation at available source precision');
    }

    function beginInline(s, row, loc, ctx) {
        const tokens = s.syntax.inline?.[loc.filePath]?.[loc.line];
        if (tokens) inlineHandler(s, tokens, row, loc, ctx);
        else limit(s, loc, 'Inline handler control flow unresolved', [row.id], ctx);
    }

    function scopeEntries(s, start, loc) {
        const scope = start.precision === 'file' ? s.files.get(loc?.filePath)?.moduleId : start.moduleId;
        const supported = (s.index.byModule?.get(scope) || []).filter(p =>
            (start.precision === 'module' || p.point.source.filePath === loc?.filePath) && isEntryPoint(p));
        return [...new Set(supported.map(p => p.entry))].slice(0, 16);
    }

    function isEntryPoint(p) {
        return p.entry.boundary?.direction === 'inbound' || p.point.role === 'Entry' && p.entry.fn?.isEntryPoint;
    }

    function beginScope(s, row, { start, loc }, ctx) {
        const operations = scopeEntries(s, start, loc);
        for (const [i, entry] of operations.entries()) {
            const lane = branch(s, row, i, 'Known entry point', ctx);
            const point = entry.points[0];
            const candidate = append(s, { kind: 'Entry site', label: entry.label, source: point.source,
                entryId: entry.id, outcome: 'Known source operation within the selected scope' }, [row.id], lane);
            const handler = entry.fn || entry.boundary?.participant;
            if (handler) enter(s, handler, [candidate.id], lane);
            else limit(s, point.source, 'Handler unresolved', [candidate.id], lane);
        }
        if (!operations.length) limit(s, loc, 'No executable operation resolved within the selected scope', [row.id], ctx);
    }

    O.sourceScenario = sourceScenario;
})(window["MVOrganism"]);
