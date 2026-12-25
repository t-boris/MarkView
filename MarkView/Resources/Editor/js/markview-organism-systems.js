// The Systems projection: every source site as a row of one layer. The rows belong to one
// snapshot and one set of boundaries.
(function (O) {
    'use strict';

    const { unique, siteKey } = O;

    const systemViews = [
        { id: 'transport', title: 'Transport', layers: ['transport'], question: 'How can a request or message reach its next participant?' },
        { id: 'control', title: 'Control and execution', layers: ['control'], question: 'Which caller, registration or handler can dispatch work?' },
        { id: 'structure', title: 'Foundation and contracts', layers: ['foundation', 'contracts'], question: 'Which components depend on a shared definition?' },
        { id: 'state', title: 'State and data', layers: ['state'], question: 'Where is a resource declared, read or changed?' },
        { id: 'exchange', title: 'External exchange', layers: ['exchange'], question: 'Which operations cross the repository boundary?' },
        { id: 'protection', title: 'Protection', layers: ['protection'], question: 'Where does the code check an input or protect an operation?' }
    ];

    function deliveryRule(bus, site) {
        if (bus.technology === 'nats') {
            if (site.code?.queueGroup) return 'Competing group ' + site.code.queueGroup + ' · one eligible member per message';
            if (site.code?.independentSubscription) return 'Independent subscription · separate branch';
        }
        return 'Routing rule unknown · candidate only';
    }

    function matchReason(sent, listener) {
        if (sent.id === listener.id && !/[* >]/.test(sent.subject)) return 'Exact subject · ' + sent.subject;
        return 'Pattern · ' + sent.subject + ' matches ' + listener.subject +
            (listener.subject.includes('>') ? ' · > covers trailing tokens' : ' · * covers one token');
    }

    function push(map, key, item) {
        if (!map.has(key)) map.set(key, []);
        map.get(key).push(item);
    }

    // Where a source location sits: its module, its cell and its organ.
    function siteLocator(model, idx, files) {
        const homes = O.organOwners(model.anatomy?.organGroups || []);
        const moduleAt = loc => files.get(loc?.filePath)?.moduleId || loc?.moduleId;
        const at = O.memberAt(idx);
        const owner = loc => homes.get(at(loc)) || homes.get(moduleAt(loc)) || idx.modulesById.get(moduleAt(loc));
        function point(role, loc, label = role) {
            const mod = moduleAt(loc);
            const member = at(loc);
            const pin = homes.has(member) && idx.functionsById.has(member) ? member : null;
            return { role, moduleId: mod, pin, home: pin ? homes.get(pin) : homes.get(mod) || idx.modulesById.get(mod), source: loc, label };
        }
        return { homes, moduleAt, owner, point };
    }

    function entryRegistry(files) {
        const rows = [], bySite = new Map(), byModule = new Map(), byId = new Map();
        function add(layer, mechanism, label, points, options = {}) {
            const active = points.filter(p => p?.moduleId && p.source?.filePath && files.has(p.source.filePath));
            if (!active.length) return null;
            const id = JSON.stringify([layer, mechanism, label, options.access?.operation, options.boundary && options.peer, ...active.slice(0, 2).map(p => siteKey(p.source))]);
            if (byId.has(id)) return byId.get(id);
            const entry = { id, layer, mechanism, label, points: active, ...options };
            rows.push(entry);
            byId.set(id, entry);
            for (const p of active) {
                push(bySite, siteKey(p.source), { entry, point: p });
                push(byModule, p.moduleId, { entry, point: p });
            }
            return entry;
        }
        return { rows, bySite, byModule, byId, add };
    }

    function createSurvey(model, idx) {
        const anatomy = model.anatomy || {};
        const files = new Map(model.files.map(file => [file.filePath, file]));
        const enclosing = loc => (idx.functionsByFile.get(files.get(loc.filePath)?.id) || []).find(f =>
            f.sourceLocation?.line <= loc.line && loc.line <= (f.sourceLocation.endLine || f.sourceLocation.line));
        return { model, idx, anatomy, sites: anatomy.sites || {}, files, enclosing, locals: [],
            ...siteLocator(model, idx, files), ...entryRegistry(files) };
    }

    // The projection belongs to one snapshot and one set of boundaries. Build it once per
    // model. The scene, role list and definition cards share the same source addresses.
    const indexes = new WeakMap();
    function systemIndex(model, idx = O.indexModel(model)) {
        if (indexes.has(model)) return indexes.get(model);
        const survey = createSurvey(model, idx);
        const uses = addCodeRows(survey);
        addFoundationFunctions(survey, uses);
        const { execution, wires } = O.addPortRoutes(survey);
        for (const bus of survey.anatomy.messageBuses || []) O.addBusRoutes(survey, bus);
        addDeclarations(survey, wires);
        const { rows, bySite, byModule, byId, locals, homes } = survey;
        const exchange = O.indexExchange(survey, rows, execution.paths);
        const views = systemViews.map(view => systemView(rows, view));
        const signatures = new Map();
        for (const entry of rows) push(signatures, O.entrySignature(entry), entry);
        const result = { rows, bySite, byModule, byId, views, locals, homes, signatures, exchange, ...execution };
        indexes.set(model, result);
        return result;
    }

    function systemView(rows, view) {
        const entries = rows.filter(row => view.layers.includes(row.layer));
        const points = unique(entries.flatMap(row => row.points), p => p.role + '|' + siteKey(p.source));
        const roles = new Map();
        for (const p of points) push(roles, p.role, p);
        return { ...view, entries, roles, groups: unique(points.map(p => p.home).filter(Boolean)),
            external: unique(entries.filter(e => e.peer), e => e.peer), gaps: entries.filter(e => e.gap) };
    }

    // Package map writes and direct calls. Returns the callers from other organs per callee.
    function addCodeRows(survey) {
        const uses = new Map();
        const { sites, add, point } = survey;
        for (const fn of survey.model.functions) {
            for (const mutation of sites.behavior ? [] : fn.mutations || []) {
                add('state', 'Memory', mutation.name, [point('Write', mutation.source, mutation.expression),
                    point('Resource', mutation.declaration, mutation.name)]);
            }
            for (const call of fn.directCalls || []) addCallRows(survey, fn, call, uses);
        }
        return uses;
    }

    function addCallRows(survey, fn, call, uses) {
        const { idx, sites, homes, add, point } = survey;
        const target = idx.functionsById.get(call.functionId);
        if (!target && !call.candidateIds?.length) return;
        const points = [point('Caller', call.source, fn.name + ' · ' + call.expression)];
        if (target) {
            points.push(point('Callee', target.sourceLocation, target.qualifiedName || target.name));
            if (fn.moduleId !== target.moduleId || homes.has(fn.id) || homes.has(target.id)) push(uses, target.id, point('Uses', call.source, call.expression));
        } else {
            points.push(...candidatePoints(survey, call.candidateIds));
        }
        const returns = sites.returns?.[target?.id] || [];
        const extra = { handlerId: target?.id, gap: callGap(target, returns), returns, caller: fn };
        add('control', 'Dispatch', call.expression, points, extra);
        add('transport', 'Direct call', call.expression, points, extra);
    }

    function candidatePoints({ idx, point }, candidateIds) {
        return candidateIds.map(candidate => idx.functionsById.get(candidate)).filter(Boolean)
            .map(possible => point('Candidate', possible.sourceLocation, possible.name));
    }

    function callGap(target, returns) {
        if (!target) return 'Ambiguous callee';
        return !returns.length ? 'Return site unknown' : '';
    }

    function addFoundationFunctions({ idx, anatomy, add, point }, uses) {
        for (const [id, consumers] of uses) {
            const fn = idx.functionsById.get(id);
            const provider = point('Definition', fn.sourceLocation, fn.qualifiedName || fn.name);
            const outside = new Set(consumers.map(p => p.home?.id).filter(id => id && id !== provider.home?.id));
            const infrastructure = anatomy.organs?.[fn.moduleId]?.system === 'skeletal';
            if (outside.size <= 1 && !(infrastructure && outside.size)) continue;
            add('foundation', 'Shared function', provider.label, [provider, ...consumers],
                { reason: infrastructure ? 'Resolved calls into a Foundation module from another organ.' :
                    'Resolved calls from ' + outside.size + ' other organs share this definition.' });
        }
    }

    function addDeclarations(survey, wires) {
        for (const decl of survey.sites.declarations || []) {
            if (survey.files.has(decl.source.filePath)) addDeclaration(survey, decl, wires.get(decl.name) || []);
        }
    }

    function addDeclaration(survey, decl, bindings) {
        const def = survey.point('Definition', decl.source, decl.kind + ' ' + decl.name);
        const refs = declarationRefs(survey, decl, bindings);
        const associated = bindings.filter(binding => bindsDeclaration(decl, refs, binding));
        const participants = declarationParticipants(survey, decl, [def, ...refs], associated);
        const support = survey.anatomy.organs?.[def.moduleId]?.system === 'skeletal' && !decl.isPrivate &&
            refs.some(p => p.home?.id !== def.home?.id);
        if (support) survey.add('foundation', 'Infrastructure', decl.name, [def, ...refs],
            { decl, reason: 'Foundation module with a referenced declaration outside its organ.' });
        if (isShared(decl, def, { refs, associated, participants })) {
            addJoint(survey, decl, participants, associated);
        } else if (!support) {
            survey.locals.push({ decl, points: participants });
        }
    }

    function declarationRefs(survey, decl, bindings) {
        const inputs = new Set(bindings.filter(w => w.send?.inputType === decl.name && w.sourceFn)
            .map(w => siteKey(w.sourceFn.sourceLocation)));
        return decl.uses.filter(u => survey.files.has(u.source.filePath))
            .map(u => survey.point(referenceRole(survey, u, inputs), u.source, u.role + ' · ' + decl.name));
    }

    // A signature consumes the type only where the function is an endpoint.
    function referenceRole({ files, enclosing, bySite }, use, inputs) {
        if (use.role !== 'Signature' || files.get(use.source.filePath).language === 'protobuf') return use.role;
        const fn = enclosing(use.source);
        const endpoint = bySite.get(siteKey(use.source))?.some(p => ['Handler', 'Callee'].includes(p.point.role));
        return fn?.isPublicInterface || endpoint || inputs.has(siteKey(use.source)) ? 'Consumes' : 'References';
    }

    function bindsDeclaration(decl, refs, { send, receive, sourceFn }) {
        if (send?.inputType === decl.name && sourceFn &&
            refs.some(r => siteKey(r.source) === siteKey(sourceFn.sourceLocation))) return true;
        if (receive?.contractSource) return siteKey(receive.contractSource) === siteKey(decl.source);
        return receive?.source.filePath === decl.source.filePath && [receive.request, receive.response].includes(decl.name);
    }

    function declarationParticipants({ point }, decl, direct, associated) {
        const participants = [...direct];
        for (const { entry, receive } of associated) {
            for (const p of entry.points) participants.push(point(contractRole(p, receive, decl), p.source, p.label));
        }
        return participants;
    }

    function contractRole(p, receive, decl) {
        if (p.role === 'Sender') return receive?.response === decl.name ? 'Consumes' : 'Produces';
        return p.role === 'Handler' ? 'Consumes' : 'Contract endpoint';
    }

    function isShared(decl, def, { refs, associated, participants }) {
        const boundary = associated.length || refs.some(p => p.role === 'Implements' || p.role === 'Consumes');
        return !decl.isPrivate && boundary && participants.some(p => {
            if (p.role === 'References') return false;
            if (p.home?.id !== def.home?.id) return true;
            // A matched integration still exposes its contract while component ownership is unresolved.
            return associated.length > 0 && def.home?.id === 'organ:unassigned' &&
                p.source.filePath !== def.source.filePath;
        });
    }

    function addJoint({ add }, decl, participants, associated) {
        const joint = add('contracts', decl.kind, decl.name, unique(participants, p => p.role + '|' + siteKey(p.source)), { decl,
            reason: 'Boundary signature, implementation, construction or explicit wire use.', routes: associated.map(w => w.entry) });
        for (const { entry } of associated) (entry.joints ||= []).push(joint);
    }

    Object.assign(O, { systemIndex, deliveryRule, matchReason });
})(window["MVOrganism"]);
