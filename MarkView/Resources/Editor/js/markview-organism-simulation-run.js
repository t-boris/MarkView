// One run of a simulation plan. `r` holds the plan, the fixture and the path
// being built; `ctx` is the position of one call chain inside it.
(function (O) {
    'use strict';

    const K = O.simulationKit;
    const { supplied, derived, unknown, key, own, object, value, validate, evaluate } = K;

    function run(plan, config) {
        const path = O.scenarioGraph('Simulation', plan.start.label, plan.model);
        path.fixture = config;
        path.controls = [];
        path.errors = new Map();
        const r = { plan, config, path, frame: {}, ended: null, transactions: transactionPorts(plan.sites), deferred: [],
            stop: Symbol('stop'), branchEnd: Symbol('branch end') };
        try {
            execute(r);
        } catch (error) {
            if (error !== r.stop) throw error;
        }
        path.initial = path.rows[0]?.id;
        return path;
    }

    function transactionPorts(sites) {
        const transactions = new Map();
        for (const resource of sites.behavior?.resources || []) for (const access of resource.accesses) {
            for (const tx of access.transaction || []) transactions.set(key(tx.source), {
                operation: tx.role, mechanism: 'Database', destination: resource.client, direction: 'outbound'
            });
        }
        return transactions;
    }

    function execute(r) {
        const { fn, tokens, opaqueOnly } = r.plan;
        const { env, before } = fixtureArguments(r);
        r.frame = initialMemory(r);
        const ctx = { fn, parents: [], address: [fn.id], env, inputOrigin: supplied, groups: [], lane: 'main' };
        before.push(value('Initial memory', r.frame, supplied));
        emit(r, ctx, fn.sourceLocation, { kind: 'Entry', label: fn.name, origin: supplied, precision: 'function', before,
            outcome: opaqueOnly ? 'Opaque · fields unavailable' : 'Supplied arguments and initial memory' });
        independent(r, () => {
            if (tokens) walk(r, ctx, tokens);
            else modeled(r, ctx, { source: fn.sourceLocation, kind: 'Entry' }, 'Unsupported body · ' + fn.name);
        });
        while (r.deferred.length) independent(r, r.deferred.shift());
    }

    function fixtureArguments(r) {
        const { opaqueOnly } = r.plan, config = r.config;
        if (opaqueOnly && !config.opaque) invalid(r, 'input', 'Unknown parameter types. Choose opaque input to continue.');
        const raw = opaqueOnly ? config.input : parse(r, config.input, 'input', 'Arguments');
        const env = new Map(), before = [];
        if (opaqueOnly) {
            before.push(value('Opaque input · no field propagation', raw, supplied));
        } else {
            if (!object(raw)) invalid(r, 'input', 'Arguments expects a JSON object');
            typedArguments(r, raw, env, before);
            opaqueArguments(r, raw, env, before);
        }
        return { env, before };
    }

    function typedArguments(r, raw, env, before) {
        for (const field of r.plan.inputs) {
            const input = own(raw, field.name) ? raw[field.name] : undefined;
            const error = validate(input, field, 'Arguments.' + field.name);
            if (error) invalid(r, 'input', error);
            env.set(field.name, input);
            before.push(value(field.name, input, supplied, field.type));
        }
    }

    function opaqueArguments(r, raw, env, before) {
        for (const name of Object.keys(raw)) {
            if (env.has(name)) continue;
            const arg = r.plan.unresolved.find(arg => arg.name === name);
            if (!arg) invalid(r, 'input', 'Unknown argument · ' + name);
            if (!r.config.opaque) invalid(r, 'input', name + ' has an unknown type. Choose opaque input to include it.');
            before.push(value(name + ' · opaque, no field propagation', raw[name], supplied, arg.type));
        }
    }

    function initialMemory(r) {
        const frame = parse(r, r.config.memory, 'memory', 'Initial memory');
        if (!object(frame)) invalid(r, 'memory', 'Initial memory expects an object of named maps');
        for (const [name, contents] of Object.entries(frame)) {
            if (!r.plan.memoryNames.has(name) || !object(contents)) {
                invalid(r, 'memory', 'Expected a known memory map · ' + name);
            }
        }
        return frame;
    }

    function invalid(r, field, reason) {
        r.path.errors.set(field, reason);
        throw r.stop;
    }

    function parse(r, raw, field, label) {
        if (raw.length > 16384) invalid(r, field, label + ' exceeds 16,384 characters');
        try {
            return boundedJSON(raw);
        } catch {
            // The parser's message would echo fixture text; the field gets a fixed explanation instead.
            invalid(r, field, label + ' expects JSON (finite numbers, up to 32 levels)');
        }
    }

    // Reject excessively nested or non-finite data before rendering any preview.
    function boundedJSON(raw) {
        const parsed = JSON.parse(raw);
        const pending = [[parsed, 0]];
        while (pending.length) {
            const [node, depth] = pending.pop();
            if (depth > 32 || typeof node === 'number' && !Number.isFinite(node)) throw new RangeError();
            if (node && typeof node === 'object') for (const child of Object.values(node)) pending.push([child, depth + 1]);
        }
        return parsed;
    }

    function emit(r, ctx, source, data, parents = ctx.parents) {
        const path = r.path, { idx, index, modules } = r.plan;
        if (path.rows.length >= 400) throw r.stop;
        const moduleId = modules.get(source.filePath);
        const row = O.addOccurrence(path, { source, frame: r.frame, fnId: ctx.fn.id, moduleId,
            from: (index.homes.get(ctx.fn.id) || index.homes.get(moduleId) || idx.modulesById.get(moduleId))?.name, origin: derived,
            ...data }, parents, ctx);
        ctx.parents = [row.id];
        if (path.rows.length === 400) {
            row.kind = 'Gap';
            row.outcome = row.label = 'Simulation limit reached · output unknown';
            throw r.stop;
        }
        return row;
    }

    function halt(r, ctx, token, { label, kind = 'Gap', extra = {}, parents = ctx.parents }) {
        r.ended = emit(r, ctx, token.source, { kind, label, outcome: label, ...extra }, parents);
        throw r.branchEnd;
    }

    // Unknown output or a thrown error ends the current call chain.
    // Invalid fixtures and the global step budget still end the run.
    // Returns the occurrence that ended the branch: an Error for a
    // rejection, a Gap for an unknown output, null when the work completed.
    function independent(r, work) {
        try { work(); return null; }
        catch (error) {
            if (error !== r.branchEnd) throw error;
            return r.ended;
        }
    }

    // Address choices by call path and source operation. Dropping an earlier
    // branch must never slide a later response onto a different operation.
    function choice(r, ctx, token, { label, options, initial = '', hint = '' }) {
        const id = JSON.stringify([...ctx.address, key(token.source), token.kind]);
        const current = r.config.choices.get(id) || { mode: options[0], raw: initial };
        r.path.controls.push({ id, label, options, hint, source: token.source, ...current });
        if (!options.includes(current.mode)) invalid(r, id, 'Choose a supported outcome');
        return { ...current, id, read: () => parse(r, current.raw, id, label) };
    }

    function modeled(r, ctx, token, label) {
        const answer = choice(r, ctx, token, { label, options: ['Output unknown', 'Modeled result'], initial: 'null' });
        if (answer.mode === 'Output unknown') halt(r, ctx, token, { label: label + ' · output unknown' });
        const result = answer.read();
        emit(r, ctx, token.source, { kind: 'Model', label, origin: supplied,
            after: [value(token.binding || token.expression, result, supplied)], outcome: 'Unsupported operation · modeled result' });
        return result;
    }

    function invoke(r, ctx, token, { target, expression, mechanism, awaitName = '' }) {
        const call = expression.match(/^(?:await\s+)?[\w.]+\((.*)\)\s*;?$/);
        const values = call?.[1] ? call[1].split(',').map(arg => evaluate(arg, ctx.env)) : [];
        emitWireText(r, ctx, token, { call, values, target });
        const name = target.qualifiedName || target.name;
        const params = r.plan.syntax.arguments?.[target.id];
        const row = emit(r, ctx, token.source, { kind: 'Call', label: expression, to: name, mechanism,
            before: values.map((raw, i) => value(params?.[i]?.name, raw)) });
        const child = { ...ctx, address: [...ctx.address, key(token.source), target.id] };
        const wait = awaitName && emit(r, ctx, token.source, { kind: 'Wait', label: awaitName });
        const result = enter(r, target, child, { args: values, group: row.id });
        emit(r, ctx, token.source, { kind: 'Resume', label: 'Return from ' + name, after: [value(token.binding, result.output)] },
            wait ? [wait.id, ...result.parents] : result.parents);
        return result.output;
    }

    function emitWireText(r, ctx, token, { call, values, target }) {
        const data = call?.[1]?.match(/^string\(([\w.]+)\)$/)?.[1];
        const wire = data && evaluate(data, ctx.env);
        if (!(wire instanceof Uint8Array)) return;
        emit(r, ctx, token.source, { kind: 'Transform', label: 'Message bytes → string',
            before: [K.bytes(data, wire, target.name)], after: [value(call[1], values[0], derived, 'string', target.name)] });
    }

    function enter(r, target, parent, { args, group }) {
        const source = target.sourceLocation, env = new Map();
        const ctx = { ...parent, fn: target, groups: [...parent.groups, group], env, inputOrigin: derived };
        if (ctx.groups.length > 8) halt(r, ctx, { source }, { label: 'Call depth limit · output unknown' });
        const params = r.plan.syntax.arguments?.[target.id] || [];
        for (const [i, arg] of params.entries()) env.set(arg.name, i < args.length ? args[i] : unknown);
        emit(r, ctx, source, { kind: 'Entry', label: target.name, precision: 'function' });
        const body = r.plan.syntax.bodies?.[target.id];
        const output = body ? walk(r, ctx, body) :
            modeled(r, ctx, { source, kind: 'Entry' }, 'Unsupported body · ' + target.name);
        return { parents: ctx.parents, output };
    }

    // Structured decisions are consumed once, even in skipped branches.
    // An unresolved condition requires an explicit choice before continuing.
    function walk(r, ctx, body) {
        const scope = { stack: [], active: true };
        for (const token of body) {
            if (structure(r, ctx, token, scope) || !scope.active) continue;
            const step = perform(r, ctx, token);
            if (step) return step.result;
        }
        const source = ctx.fn.sourceLocation;
        emit(r, ctx, { ...source, line: source.endLine || source.line }, { kind: 'Return', label: 'End of body',
            outcome: ctx.groups.length ? 'Return to caller' : 'End of entry function' });
        return unknown;
    }

    // True when the token only shapes control flow.
    function structure(r, ctx, token, scope) {
        if (token.kind === 'End') {
            scope.active = scope.stack.pop() ?? false;
        } else if (token.kind === 'Else') {
            scope.active = scope.stack.at(-1) && !scope.active;
        } else if (token.kind === 'Decision') {
            scope.stack.push(scope.active);
            if (scope.active) scope.active = decide(r, ctx, token);
        } else return false;
        return true;
    }

    function decide(r, ctx, token) {
        const { source, expression } = token;
        const raw = evaluate(expression, ctx.env);
        const known = typeof raw === 'boolean';
        const active = known ? raw : chosenPredicate(r, ctx, token);
        const origin = known ? derived : supplied;
        const gate = r.plan.at(source).find(e => e.check);
        emit(r, ctx, source, { kind: 'Decision', label: (active ? 'True' : 'False') + ' · ' + expression,
            origin, entryId: gate?.id, mechanism: gate?.mechanism,
            after: [value(expression, active, origin, 'boolean')], outcome: active ? 'True branch' : 'False branch' });
        return active;
    }

    function chosenPredicate(r, ctx, token) {
        const expression = token.expression;
        const answer = choice(r, ctx, token, { label: expression, options: ['Output unknown', 'False', 'True'] });
        if (answer.mode === 'Output unknown') {
            halt(r, ctx, token, { label: 'Choose predicate · ' + expression + ' · output unknown' });
        }
        return answer.mode === 'True';
    }

    // Returns the call's result when this token ends the function, otherwise null.
    function perform(r, ctx, token) {
        const { kind, source, expression } = token;
        if (kind === 'Limit') halt(r, ctx, token, { label: 'Analysis limit · output unknown' });
        if (kind === 'Error') halt(r, ctx, token, { label: 'Throw · error exit', kind: 'Error' });
        const result = K.operation(r, ctx, token);
        if (token.binding && !token.binding.includes(',')) ctx.env.set(token.binding, result);
        if (ctx.finished) return { result };
        if (kind !== 'Return') return null;
        emit(r, ctx, source, { kind, label: 'Return', outcome: 'Return to caller', after: [value(expression, result)] });
        return { result };
    }

    Object.assign(K, { run, emit, halt, independent, invalid, choice, modeled, invoke, enter });
})(window["MVOrganism"]);
