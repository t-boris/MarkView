// A bounded interpreter over snapshot facts. The plan reads what one start
// point accepts; a run only adds timeline occurrences and local state frames.
(function (O) {
    'use strict';

    const K = O.simulationKit;
    const { key, own, schemaFor, seed } = K;

    function simulationPlan(model, idx, index, start) {
        const sites = model.anatomy?.sites || {}, syntax = sites.scenario || {};
        const target = planTarget({ model, idx, index, syntax }, start);
        const fn = target.fn;
        if (!fn) return null;
        const at = source => (index.bySite.get(key(source)) || []).map(p => p.entry);
        const tokens = target.inline || syntax.bodies?.[fn.id];
        const args = syntax.arguments?.[fn.id] || [];
        const inputs = argumentSchemas(args, fn, sites);
        const input = Object.fromEntries(inputs.map(field => [field.name, seed(field)]));
        addOrderExamples({ tokens, at, inputs, input });
        const unresolved = args.filter(arg => !own(input, arg.name));
        const opaqueOnly = !inputs.length && (args.length > 0 || !syntax.arguments?.[fn.id]);
        const defaults = { input: JSON.stringify(input), memory: '{}', opaque: false, choices: new Map() };
        const { memory, names } = memoryResources(sites);
        const plan = { model, idx, index, start, sites, syntax, fn, tokens, at, inputs, unresolved, opaqueOnly, names,
            memoryNames: new Set(names.values()),
            ports: new Map((sites.ports || []).map(p => [key(p.source), p])),
            modules: new Map(model.files.map(f => [f.filePath, f.moduleId])) };
        return { fn, defaults, inputs, unresolved, opaqueOnly, memory: [...names.values()],
            run: config => K.run(plan, config) };
    }

    function planTarget({ model, idx, index, syntax }, start) {
        const entry = index.byId.get(start.entryId) || uniqueBySignature(index, start.signature);
        const loc = entry?.points?.[0]?.source || start.source;
        const inline = (entry?.receive?.inlineHandler || entry?.boundary?.inline) && syntax.inline?.[loc.filePath]?.[loc.line];
        const fn = entryFunction(entry) || idx.functionsById.get(entryFunctionId(entry, start)) ||
            enclosingFunction(model, idx, loc) || (inline && { name: start.label, id: key(loc), sourceLocation: loc });
        return { inline, fn };
    }

    function uniqueBySignature(index, signature) {
        return index.signatures.get(signature)?.length === 1 && index.signatures.get(signature)[0];
    }

    function entryFunction(entry) {
        return entry?.fn || entry?.caller || entry?.boundary?.participant;
    }

    function entryFunctionId(entry, start) {
        return entry?.sender?.functionId || entry?.handlerId || entry?.receiverId || entry?.access?.functionId || start.fnId;
    }

    function enclosingFunction(model, idx, loc) {
        const file = model.files.find(f => f.filePath === loc?.filePath);
        return (idx.functionsByFile.get(file?.id) || [])
            .filter(fn => fn.sourceLocation.line <= loc?.line && (fn.sourceLocation.endLine || fn.sourceLocation.line) >= loc.line)
            .sort((a, b) => b.sourceLocation.line - a.sourceLocation.line)[0];
    }

    function argumentSchemas(args, fn, sites) {
        const inputs = [];
        for (const arg of args) {
            const schema = schemaFor(arg.type, fn.sourceLocation, sites);
            if (schema) inputs.push({ ...schema, name: arg.name });
        }
        return inputs;
    }

    function addOrderExamples({ tokens, at, inputs, input }) {
        for (const token of tokens || []) {
            const projection = at(token.source).find(e => e.sender?.code?.projection)?.sender.code.projection;
            if (!projection || !O.supportsOrderExample(projection)) continue;
            const name = projection.parameter;
            if (!own(input, name)) inputs.push({ name, type: projection.type, fields: projection.fields });
            input[name] = { ...input[name], ID: '42', Cents: 1500 };
        }
    }

    // Maps that share a name are told apart by their declaration.
    function memoryResources(sites) {
        const memory = (sites.behavior?.resources || []).filter(r =>
            (r.kind === 'Memory' || r.kind === 'Cache') && r.declarations.length === 1);
        const counts = new Map();
        for (const r of memory) counts.set(r.name, (counts.get(r.name) || 0) + 1);
        const names = new Map(memory.map(r => [key(r.declarations[0]), counts.get(r.name) > 1 ?
            r.name + ' @ ' + key(r.declarations[0]) : r.name]));
        return { memory, names };
    }

    O.simulationPlan = simulationPlan;
})(window["MVOrganism"]);
