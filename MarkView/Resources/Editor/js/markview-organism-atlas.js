// Snapshot projections for X-Ray. Source identity never depends on a displayed name or a role.
(function (O) {
    'use strict';

    function unique(items, key = item => item.id) {
        return Array.from(new Map(items.map(item => [key(item), item])).values());
    }

    function fact(label, location, precision = 'line', origin = 'Source code') {
        const loc = location || {};
        return { label, origin, precision, filePath: loc.filePath || loc.sourceFilePath,
            line: loc.line, endLine: loc.endLine, moduleId: loc.moduleId };
    }

    function symbol(fn) {
        return fact(fn.qualifiedName || fn.name, fn.sourceLocation, 'function');
    }

    function targets(idx, name, id, candidates) {
        const fn = idx.functionsById.get(id);
        if (fn) return [symbol(fn)];
        const choices = (candidates || []).map(key => idx.functionsById.get(key)).filter(Boolean);
        if (candidates?.length) {
            return [fact(name + ' · multiple declarations in the resolved package', null, 'ambiguous'),
                ...choices.map(symbol)];
        }
        return [fact(name + ' · no unique implementation in scope', null, 'unresolved')];
    }

    function edgeFacts(item, idx, elements = []) {
        const result = [];
        for (const ev of item.evidence || []) {
            result.push(fact(ev.snippet || 'Source site', ev, ev.line ? 'line' : 'file',
                ev.confidence === 'inferred' ? 'Heuristic' : 'Source code'));
            if (ev.targetFilePath) result.push(fact('Target file', { filePath: ev.targetFilePath }, 'file'));
        }
        for (const el of elements) {
            if (el.sourceFilePath) result.push(fact(el.name, el, el.line ? 'line' : 'file', 'Heuristic'));
        }
        if (item.peerName) result.push(fact(item.peerName + ' · implementation outside the repository', null, 'external'));
        for (const id of [item.sourceModuleId, item.targetModuleId, ...item.connectedModuleIds || []]) {
            const mod = idx.modulesById.get(id);
            if (mod) result.push(fact(mod.modulePath, { moduleId: id }, 'module'));
        }
        return result;
    }

    function messageFacts(site, topic, idx) {
        const code = site.code || {};
        const facts = [fact(site.role + ' · ' + topic.subject, site)];
        const owner = idx.functionsById.get(site.functionId);
        if (owner) facts.push(symbol(owner));
        if (code.subjectDefinition) facts.push(fact(code.subjectExpression || topic.subject, code.subjectDefinition));
        if (code.connection) facts.push(fact('Broker · ' + (code.broker || 'address unknown'), code.connection));
        if (site.role === 'subscribe') {
            facts.push(...targets(idx, code.callback || 'Handler', code.handlerId, code.handlerCandidateIds));
        }
        if (code.projection) {
            facts.push(fact(code.projection.type, code.projection.declaration));
            for (const field of code.projection.fields) facts.push(fact(field.name + ' · ' + field.type, field.source));
        }
        return facts;
    }

    function messageEvidence(bus, topic, site, idx) {
        const facts = messageFacts(site, topic, idx);
        const incoming = site.role === 'subscribe';
        let found = false;
        for (const d of bus.deliveries || []) {
            if (incoming ? (d.subscriptionId || d.subjectId) !== topic.id ||
                d.targetFileId !== site.fileId || d.targetLine !== site.line
                : d.subjectId !== topic.id || d.sourceFileId !== site.fileId || d.sourceLine !== site.line) continue;
            const peer = bus.subjects.find(t => t.id === (incoming ? d.subjectId : d.subscriptionId || d.subjectId));
            const other = incoming ? peer?.publishers.find(p => p.fileId === d.sourceFileId && p.line === d.sourceLine)
                : peer?.subscribers.find(s => s.fileId === d.targetFileId && s.line === d.targetLine);
            if (!other) continue;
            found = true;
            facts.push(fact('Possible ' + (peer.id === topic.id ? 'exact' : 'pattern') + ' subject match', null, 'inference', 'Heuristic'),
                ...messageFacts(other, peer, idx));
        }
        if (!found) facts.push(fact('No known ' + (incoming ? 'publisher' : 'subscriber') + ' in scope', null, 'unresolved'));
        return facts;
    }

    function routeFacts(route, idx, sample) {
        const facts = messageEvidence(route.bus, route.subject, route.sender, idx);
        for (const receiver of route.receivers) {
            for (const { call, outputs } of receiver.calls) {
                facts.push(fact(call.expression, call.source), ...targets(idx, call.expression, call.functionId, call.candidateIds));
                for (const { topic, publication } of outputs) facts.push(...messageFacts(publication, topic, idx));
            }
        }
        if (sample) {
            facts.push(fact(sample.input, null, 'supplied', 'Simulation input'));
            if (route.receivers.length) facts.push(fact('Delivery assumed', null, 'assumption', 'Simulation input'));
        }
        return facts;
    }

    function combineRoles(roles) {
        const byId = new Map();
        for (const role of roles) {
            const previous = byId.get(role.id);
            if (previous) previous.facts.push(...role.facts);
            else byId.set(role.id, role);
        }
        return Array.from(byId.values());
    }

    // A call can connect functions in different files, never adopt a neighbor. A registration
    // contributes a site to the handler's cell without joining unrelated callbacks in main().
    function atlasAnatomy(model, idx, group) {
        const detail = O.organDetail(model, idx, group);
        const files = unique(detail.files);
        const paths = new Map(files.map(f => [f.filePath, f]));
        const members = detail.functions;
        const physical = new Set(group.moduleIds);
        const overrides = O.organOwners(model.anatomy.organGroups || []);
        const roots = new Map(members.map(fn => [fn.id, fn.id]));
        const knownCalls = new Map();
        for (const bus of model.anatomy.messageBuses || []) {
            for (const topic of bus.subjects) for (const site of topic.subscribers) {
                if (site.code?.handlerId && site.code.calls) knownCalls.set(site.code.handlerId, site.code.calls);
            }
        }
        const callsOf = fn => fn.directCalls || knownCalls.get(fn.id) || [];
        function root(id) {
            let key = id;
            while (roots.has(key) && roots.get(key) !== key) key = roots.get(key);
            return key;
        }
        const callers = new Map();
        for (const fn of members) {
            for (const call of callsOf(fn)) {
                if (!roots.has(call.functionId)) continue;
                const list = callers.get(call.functionId) || [];
                list.push({ fn, call });
                callers.set(call.functionId, list);
            }
        }
        // A shared helper is a reference. It cannot join otherwise unrelated callers.
        for (const [target, sites] of callers) {
            if (new Set(sites.map(site => site.fn.id)).size !== 1) continue;
            const a = root(sites[0].fn.id), b = root(target);
            if (a !== b && overrides.has(a) === overrides.has(b)) roots.set(b, a);
        }
        const cells = new Map(), byFile = new Map(), byFunction = new Map();
        const roles = [], jobs = [], proposals = [];
        function makeCell(item) {
            const id = JSON.stringify([group.id, item.id]);
            if (!cells.has(id)) cells.set(id, { id, home: group.id, name: item.qualifiedName || item.name,
                functions: [], files: new Set(), roles: [], jobs: [], facts: [] });
            return cells.get(id);
        }
        for (const file of files) {
            const functions = (idx.functionsByFile.get(file.id) || []).filter(fn => roots.has(fn.id));
            const fallback = makeCell(file);
            byFile.set(file.id, fallback);
            fallback.files.add(file);
            for (const fn of functions) {
                const cell = makeCell(idx.functionsById.get(root(fn.id)));
                cell.functions.push(fn);
                cell.files.add(file);
                byFunction.set(fn.id, cell);
            }
        }
        function role(cell, name, label, source, facts, direction = '', precision = 'line') {
            if (!cell) return;
            const file = paths.get(source?.filePath);
            if (file) cell.files.add(file);
            const site = fact(label, source, precision);
            const sourceId = JSON.stringify([model.snapshotId, site.filePath, site.line, site.endLine, site.moduleId]);
            // The citation belongs to one snapshot. The role can survive a revision
            // when the same cell and exact site still perform this operation.
            const id = JSON.stringify([cell.id, site.filePath, site.line, site.moduleId, name, label, direction]);
            const entry = { id, name, label, sourceId, site, facts: [site, ...facts], direction, cellId: cell.id };
            roles.push(entry);
            cell.roles.push(entry);
        }
        function at(location, fnId) {
            if (idx.functionsById.has(fnId)) return byFunction.get(fnId);
            const file = paths.get(location?.filePath);
            if (!file) return null;
            const candidates = (idx.functionsByFile.get(file.id) || []).filter(fn =>
                fn.sourceLocation?.line <= location.line && location.line <= (fn.sourceLocation.endLine || fn.sourceLocation.line));
            return candidates.length === 1 ? byFunction.get(candidates[0].id) :
                physical.has(file.moduleId) ? byFile.get(file.id) : null;
        }
        for (const fn of members) {
            const cell = byFunction.get(fn.id);
            const file = idx.filesById.get(fn.fileId);
            role(cell, fn.isPublicInterface ? 'Public method' : 'Operation', fn.qualifiedName || fn.name,
                fn.sourceLocation || file, [], fn.isPublicInterface ? 'inbound' : '', fn.sourceLocation ? 'function' : 'file');
            for (const call of callsOf(fn)) {
                const target = idx.functionsById.get(call.functionId);
                const crossing = target && byFunction.get(target.id) !== cell;
                const facts = [symbol(fn), ...targets(idx, call.expression, call.functionId, call.candidateIds)];
                role(cell, 'Direct call', call.expression, call.source, facts, crossing ? 'outbound' : '');
                if (call.use === 'stringFromData') role(cell, 'Conversion', 'Message bytes → string', call.source, facts);
            }
            for (const change of fn.mutations || []) {
                const state = fact('Package map · ' + change.name, change.declaration);
                const write = fact(change.expression, change.source);
                role(cell, 'Owned state', change.name, change.declaration, [symbol(fn), write]);
                role(cell, 'Mutation', change.expression, change.source, [symbol(fn), state]);
                const steps = callers.get(fn.id) || [];
                for (const site of steps) {
                    if (byFunction.get(site.fn.id) !== cell) role(cell, 'Called by', site.fn.name, fn.sourceLocation,
                        [symbol(site.fn), fact(site.call.expression, site.call.source)], 'inbound', 'function');
                }
                const facts = [state, symbol(fn), write];
                for (const { fn: caller, call } of steps) facts.push(symbol(caller), fact(call.expression, call.source));
                const reason = steps.length ? 'Direct calls lead to the same package map write.' : 'The function writes the declared package map.';
                const job = { id: JSON.stringify([cell.id, fn.id, change.source.line]), name: 'Update ' + change.name,
                    cellId: cell.id, change, fn, steps, reason, facts: [fact(reason, null, 'suggestion', 'Heuristic'), ...facts] };
                cell.jobs.push(job);
                jobs.push(job);
            }
        }
        for (const entry of detail.entries) role(at(entry, entry.functionId), 'Entry point', entry.name, entry, [], 'inbound');
        for (const bus of model.anatomy.messageBuses || []) {
            for (const topic of bus.subjects) {
                for (const site of [...topic.publishers, ...topic.subscribers]) {
                    const code = site.code || {}, handler = idx.functionsById.get(code.handlerId);
                    const definition = at(code.subjectDefinition);
                    const type = at(code.projection?.declaration);
                    if (!byFile.has(site.fileId) && !definition && !type && !byFunction.has(code.handlerId)) continue;
                    const facts = messageEvidence(bus, topic, site, idx);
                    if (definition) role(definition, 'Subject definition', topic.subject, code.subjectDefinition, facts);
                    if (type) {
                        const input = code.projection;
                        role(type, 'Input type', input.type, input.declaration, facts);
                        for (const field of input.fields) role(type, field.name === input.sentField ? 'Sent field' : 'Omitted field',
                            field.name, field.source, facts);
                    }
                    if (handler && byFunction.has(handler.id)) {
                        role(byFunction.get(handler.id), 'Input handler', handler.name, handler.sourceLocation, facts,
                            byFile.has(site.fileId) ? '' : 'inbound', 'function');
                    }
                    if (code.handlerId && !byFunction.has(code.handlerId)) continue;
                    if (!byFile.has(site.fileId) && !byFunction.has(code.handlerId)) continue;
                    const cell = byFunction.get(code.handlerId) || at(site, site.functionId);
                    const incoming = site.role === 'subscribe', request = site.role === 'request';
                    const label = bus.displayName + ' · ' + topic.subject;
                    role(cell, incoming ? 'Registration' : request ? 'Request / reply' : 'Publication',
                        label, site, facts, incoming ? 'inbound' : request ? 'bidirectional' : 'outbound');
                    if (code.payload) role(cell, 'Wire contract', code.payload, site, facts);
                }
            }
        }
        const systems = systemIndex(model, idx);
        for (const entry of systems.exchange.entries) {
            const head = entry.points[0];
            if (head.home?.id !== group.id) continue;
            const { operation, direction } = entry.boundary;
            detail.ports.push({ id: entry.id, title: entry.mechanism + ' · ' + operation, direction,
                site: head.source, target: { kind: 'systemSite', id: entry.id, item: entry } });
        }
        for (const moduleId of new Set([...group.moduleIds, ...members.map(fn => fn.moduleId)])) {
            for (const { entry, point } of systems.byModule.get(moduleId) || []) {
                if (point.home?.id !== group.id || entry.bus || entry.boundary?.hub || entry.caller || entry.fn ||
                    entry.layer === 'state' && (!entry.access || entry.mechanism === 'Memory' && point.role !== 'Read')) continue;
                if (entry.access && point.role === 'Resource') {
                    role(at(point.source), 'Owned state', entry.label, point.source, [fact(entry.mechanism, point.source)]);
                    continue;
                }
                const direction = entry.boundary ? (entry.points[0] === point ? entry.boundary.direction : '') :
                    point.role === 'Sender' ? 'outbound' :
                    ['Registration', 'Handler'].includes(point.role) ? 'inbound' : '';
                role(at(point.source), entry.mechanism + ' · ' + point.role, entry.label, point.source,
                    [fact(entry.points[0].label, entry.points[0].source)], direction);
            }
        }
        for (const { decl, points } of systems.locals) {
            for (const p of points) {
                if (!paths.has(p.source.filePath)) continue;
                role(at(p.source), 'Local type · ' + p.role, decl.name, p.source,
                    [fact(decl.name, decl.source)]);
            }
        }
        // Retain every known interface site, including links internal to an organ but
        // external to a cell. Module-only evidence is given its own scope.
        const channels = O.anatomyChannelMap(model);
        const inHome = new Set(group.moduleIds);
        function interfaceRole(id, title, direction, locations, facts) {
            if (!inHome.has(id)) return;
            const sites = locations.filter(loc => paths.get(loc.filePath)?.moduleId === id);
            for (const site of sites) {
                role(at(site), 'Interface', title, site, facts, direction, site.line ? 'line' : 'file');
            }
            if (!sites.length) {
                const mod = idx.modulesById.get(id);
                if (mod) role(makeCell(mod), 'Interface', title, { moduleId: id }, facts, direction, 'module');
            }
        }
        for (const vessel of model.moduleVessels || []) {
            if (!inHome.has(vessel.sourceModuleId) && !inHome.has(vessel.targetModuleId)) continue;
            const info = O.classifyChannelInfo(vessel, O.resolveVesselChannel(vessel, model, channels));
            if (info.isStaticImport) continue;
            const facts = edgeFacts(vessel, idx, info.elements);
            const operations = info.elements.filter(el => !['import', 'typeRef'].includes(el.kind));
            const sites = operations.length ? operations :
                info.elements.length ? [] : vessel.evidence || [];
            interfaceRole(vessel.sourceModuleId, info.badgeLabel + ' → ' + idx.modulesById.get(vessel.targetModuleId)?.name,
                info.isBidirectional ? 'bidirectional' : 'outbound',
                sites.map(ev => ({ filePath: ev.sourceFilePath, line: ev.line })), facts);
            const destinations = sites.map(ev => ({ filePath: ev.targetFilePath,
                line: ev.sourceFilePath === ev.targetFilePath ? ev.line : undefined }));
            interfaceRole(vessel.targetModuleId, info.badgeLabel + ' ← ' + idx.modulesById.get(vessel.sourceModuleId)?.name,
                info.isBidirectional ? 'bidirectional' : 'inbound', destinations, facts);
        }
        for (const ex of model.anatomy.externalExchanges || []) {
            for (const id of ex.connectedModuleIds) interfaceRole(id, ex.peerName, ex.direction, ex.evidence || [], edgeFacts(ex, idx));
        }
        for (const control of model.anatomy.security?.controls || []) {
            for (const ev of control.evidence || []) role(at(ev), 'Security hint', control.title, ev, edgeFacts(control, idx));
        }
        for (const file of files) {
            const fallback = byFile.get(file.id);
            if (fallback.roles.length) continue;
            if ((idx.functionsByFile.get(file.id) || []).length) cells.delete(fallback.id);
            else role(fallback, 'File', file.name, { filePath: file.filePath }, [], '', 'file');
        }
        const units = Array.from(cells.values());
        for (const cell of units) {
            cell.roles = combineRoles(cell.roles);
            cell.files = Array.from(cell.files);
            const handler = cell.roles.find(r => r.name === 'Input handler');
            if (handler) cell.name = handler.label;
            const output = cell.roles.find(r => r.name === 'Publication' || r.name === 'Request / reply');
            cell.triggers = cell.roles.filter(r => r.direction === 'inbound' || r.direction === 'bidirectional');
            cell.responsibility = [handler && 'Handles ' + handler.label, ...cell.jobs.map(job => job.name),
                output && 'Sends ' + output.label].filter(Boolean).join(' · ') ||
                (cell.triggers.length ? 'Provides ' + cell.triggers[0].label : 'Responsibility unresolved at this scope.');
            cell.facts = cell.roles.flatMap(r => r.facts);
            const modules = unique(cell.files.map(f => idx.modulesById.get(f.moduleId)));
            if (modules.length > 1 && cell.jobs.some(job => job.steps.length)) {
                proposals.push({ title: 'Merge candidate', before: modules.map(m => m.modulePath),
                    after: [cell.jobs[0].name + ' · ' + modules.map(m => m.modulePath).join(' + ')],
                    reason: 'A direct call across packages implements one state update.', facts: cell.jobs.flatMap(j => j.facts) });
            }
        }
        const independent = units.filter(c => c.jobs.length && c.triggers.length && c.roles.some(r => r.direction === 'outbound'));
        const states = independent.map(c => JSON.stringify(c.jobs[0].change.declaration));
        const results = independent.map(c => c.roles.find(r => r.direction === 'outbound').label);
        if (independent.length > 1 && new Set(states).size === independent.length && new Set(results).size === independent.length) {
            const describe = c => c.name + ' · ' + c.files.map(f => f.filePath).join(', ');
            const others = units.filter(c => !independent.includes(c));
            proposals.push({ title: 'Split candidate', before: [group.name + ' · ' + units.map(describe).join(', ')],
                after: [...independent.map(describe), ...others.length ? ['Remaining · ' + others.map(describe).join(', ')] : []],
                reason: 'Separate entry points, state owners and results.', facts: independent.flatMap(c => c.facts) });
        }
        const assigned = new Set(model.boundaries?.assignedMembers || []);
        const evidence = group.projectDefined ? [fact('Project boundary · ' + group.name, null, 'organ', 'Project rule'),
            ...detail.modules.map(m => fact(m.modulePath + ' · inferred in ' + model.boundaries?.inferredHomes[m.id],
                { moduleId: m.id }, 'module', assigned.has(m.id) ?
                    'Project rule' : 'Heuristic'))] : (group.paths || []).flatMap(path => detail.modules.filter(m => O.isPathInFolder(m.modulePath, path))
            .map(m => fact(path + ' → ' + m.modulePath, { moduleId: m.id }, 'module', 'Heuristic')));
        for (const fn of members) if (assigned.has(fn.id)) {
            evidence.push(fact('Cell · ' + fn.name, fn.sourceLocation, 'function', 'Project rule'));
        }
        for (const file of detail.manifests) evidence.push(fact('Manifest', file, 'file'));
        for (const r of roles) if (r.direction || r.name === 'Owned state') evidence.push(...r.facts);
        return { ...detail, files, cells: units, roles: units.flatMap(c => c.roles), jobs, proposals, evidence };
    }

    function observation(span, idx) {
        const res = span.resolution || {};
        const label = span.name || span.spanKey;
        const evidence = [fact(label + ' · ' + span.spanKey, null, 'span', 'Recorded observation')];
        const origin = (res.source || '').startsWith('project') ? 'Project rule' : 'Source code';
        const fn = idx.functionsById.get(res.functionId);
        const file = idx.filesById.get(res.fileId);
        const site = res.precision === 'module' ? { moduleId: res.moduleId }
            : res.precision === 'file' ? { filePath: res.filePath || file?.filePath }
            : res.line && res.filePath ? res : fn?.sourceLocation;
        if (res.status === 'mapped') evidence.push(fact(res.label || label, site, res.precision, origin));
        else evidence.push(fact('No unique source', null, 'unresolved', 'Recorded observation'));
        return evidence;
    }

    // Each row has one counting key and any number of supporting sites. The view uses the
    // same rows for the badge and expansion, even for filtered or partially parsed models.
    function atlasCounts(model, groupId, visibility, recording) {
        const idx = O.indexModel(model);
        const anatomy = model.anatomy || {}, groups = anatomy.organGroups || [];
        const owner = O.organOwners(groups);
        const at = O.memberAt(idx);
        const keyFor = id => owner.has(id) ? id : idx.functionsById.get(id)?.moduleId || id;
        const inScope = id => !groupId || owner.get(keyFor(id))?.id === groupId;
        const shown = id => !visibility || !!visibility.moduleActive[id];
        const fileShown = file => shown(file.moduleId) && O.focusAllowsFile(visibility?.focus, file);
        const fnShown = fn => shown(fn.moduleId) && O.focusAllowsFunction(visibility?.focus, fn);
        const pointShown = ep => {
            const fn = idx.functionsById.get(ep.functionId);
            const file = idx.filesById.get(ep.fileId);
            return fn ? fnShown(fn) : file ? fileShown(file) : shown(ep.moduleId);
        };
        const buckets = new Map();
        function counter(label) {
            const rows = new Map();
            buckets.set(label, rows);
            return (id, title, visible, facts, weight = 1) => {
                const row = rows.get(id) || { id, title, visible: false, facts: [], weight };
                row.visible ||= visible;
                row.facts.push(...facts);
                rows.set(id, row);
            };
        }
        const mod = counter('Modules'), file = counter('Files'), fn = counter('Functions'), lines = counter('Lines');
        const entry = counter('Entry points'), organ = counter('Production organs'), external = counter('External peers');
        const mechanism = counter('Mechanisms'), unresolved = counter('Unresolved boundaries');
        const incoming = counter('Inbound dependencies'), outgoing = counter('Outbound dependencies');
        const contract = counter('Boundary contracts'), consumer = counter('Event consumers');
        const partial = counter('Files with limited analysis');
        const production = new Set();
        let unknownLines = false;
        for (const f of idx.filesById.values()) {
            const moved = (idx.functionsByFile.get(f.id) || []).filter(fn => owner.has(fn.id));
            if (!inScope(f.moduleId) && !moved.some(fn => inScope(fn.id))) continue;
            const visible = fileShown(f), facts = [fact(f.filePath, f, 'file')];
            file(f.id, f.filePath, visible, facts);
            if (f.isProduction !== false) production.add(f.moduleId);
            let loc = Number.isFinite(f.loc) ? f.loc : null;
            if (groupId && moved.length) {
                // A shared source path appears in both lists. Transfer only
                // covered lines, taking a union for overlapping declarations.
                const allocated = new Map();
                for (const fn of moved) {
                    const source = fn.sourceLocation;
                    if (!source?.line || !source.endLine || loc === null) { loc = null; break; }
                    for (let i = source.line; i <= Math.min(source.endLine, f.loc); ++i) allocated.set(i, fn.id);
                }
                if (loc !== null) loc = (inScope(f.moduleId) ? loc - allocated.size : 0) +
                    Array.from(allocated.values()).filter(inScope).length;
            }
            if (loc === null) unknownLines = true;
            lines(f.id, f.filePath + ' · ' + (loc ?? 'unknown'), visible, facts, loc ?? 0);
            if (!f.isParsed || f.precision !== 'filesAndFunctions') partial(f.id, f.filePath + ' · file only', visible, facts);
        }
        for (const m of idx.modulesById.values()) {
            if (!inScope(m.id)) continue;
            const facts = [fact(m.modulePath, { moduleId: m.id }, 'module')];
            mod(m.id, m.modulePath, shown(m.id), facts);
            if (!owner.has(m.id)) unresolved(m.id, m.modulePath + ' · missing home', shown(m.id), facts);
        }
        for (const ep of idx.entryPointsById.values()) {
            if (inScope(at(ep))) entry(ep.id, ep.name + ' · ' + ep.filePath, pointShown(ep), [fact(ep.name, ep)]);
        }
        for (const f of idx.functionsById.values()) {
            if (!inScope(f.id)) continue;
            fn(f.id, (f.qualifiedName || f.name) + ' · ' + f.filePath, fnShown(f), [symbol(f)]);
            for (const call of f.directCalls || []) {
                if (call.functionId || /\.(?:Publish|Subscribe|Request)\(/.test(call.expression)) continue;
                unresolved(JSON.stringify([f.id, call.source.line]), call.expression, fnShown(f),
                    [fact(call.expression, call.source), ...targets(idx, call.expression, null, call.candidateIds)]);
            }
        }
        for (const g of groups) {
            if (groupId && g.id !== groupId) continue;
            const facts = g.moduleIds.map(id => fact(idx.modulesById.get(id)?.modulePath || id, { moduleId: id }, 'module'));
            const prod = g.moduleIds.filter(id => production.has(id));
            if (prod.length) organ(g.id, g.name, prod.some(shown), facts);
            if (!g.projectDefined && !g.evidence?.entryPointIds?.length && !g.evidence?.manifestPaths?.length) {
                unresolved(g.id, g.name + ' · folder suggestion', g.moduleIds.some(shown), facts);
            }
        }
        for (const review of model.boundaries?.reviews || []) {
            const rule = model.boundaries.document.rules.find(item => item.id === review.ruleId);
            if (groupId && rule?.target !== groupId) continue;
            unresolved(JSON.stringify([review.ruleId, review.reference]), review.reference + ' · needs review', true,
                [fact('Unresolved project reference', null, 'unresolved', 'Project rule')]);
        }
        function dependency(a, b, visible, facts) {
            const from = owner.get(keyFor(a)), to = owner.get(keyFor(b));
            if (!from || !to || from.id === to.id) return false;
            if (inScope(a)) outgoing(to.id, to.name, visible, facts);
            if (inScope(b)) incoming(from.id, from.name, visible, facts);
            return true;
        }
        // The channel scanner samples operations by name. A resolved call retains every
        // occurrence, even when the aggregate shows the same method only once.
        const direct = new Set();
        for (const source of idx.functionsById.values()) {
            for (const call of source.directCalls || []) {
                const target = idx.functionsById.get(call.functionId);
                if (!target || (!inScope(source.id) && !inScope(target.id))) continue;
                const visible = fnShown(source) && fnShown(target);
                const facts = [symbol(source), fact(call.expression, call.source), symbol(target)];
                if (!dependency(source.id, target.id, visible, facts)) continue;
                const key = JSON.stringify([owner.get(keyFor(source.id)).id, target.id]);
                direct.add(JSON.stringify([source.moduleId, target.moduleId, call.source.filePath, call.source.line]));
                contract(key, 'Call · ' + target.qualifiedName, visible, facts);
                mechanism('inProcess', O.protocolStyle('inProcess').label, visible, facts);
            }
        }
        const channels = O.anatomyChannelMap(model);
        for (const v of idx.vesselsById.values()) {
            const a = v.sourceModuleId, b = v.targetModuleId;
            if (!inScope(a) && !inScope(b)) continue;
            const visible = !visibility || !!visibility.vesselActive[v.id];
            const ch = O.resolveVesselChannel(v, model, channels);
            const info = O.classifyChannelInfo(v, ch);
            const facts = edgeFacts(v, idx, info.elements);
            const crossing = dependency(a, b, visible, facts);
            if (info.isStaticImport) continue;
            mechanism(info.protocol, info.badgeLabel, visible, facts);
            for (const el of info.elements) {
                if (!crossing || ['import', 'typeRef'].includes(el.kind)) continue;
                if (direct.has(JSON.stringify([a, b, el.sourceFilePath, el.line]))) continue;
                const key = JSON.stringify([owner.get(a).id, owner.get(b).id, info.protocol, el.name]);
                contract(key, info.badgeLabel + ' · ' + el.name, visible, [fact(el.name, el), ...facts]);
            }
        }
        for (const ex of anatomy.externalExchanges || []) {
            if (!ex.connectedModuleIds.some(inScope)) continue;
            const visible = !visibility || !!visibility.exchangeActive[ex.id];
            const facts = edgeFacts(ex, idx);
            external(JSON.stringify([ex.peerKind, ex.peerName]), ex.peerName, visible, facts);
            if (ex.transport === 'messageBus' && anatomy.messageBuses?.length) continue;
            if (ex.transport) mechanism(ex.transport, O.protocolStyle(ex.transport).label, visible, facts);
            if (ex.dataFormat && !/unknown|unspecified/i.test(ex.dataFormat)) {
                contract(ex.id, ex.peerName + ' · ' + ex.dataFormat, visible, facts);
            }
        }
        for (const bus of anatomy.messageBuses || []) {
            const topics = new Map(bus.subjects.map(t => [t.id, t]));
            const matched = new Set();
            const key = (id, fileId, line) => JSON.stringify([id, fileId, line]);
            for (const d of bus.deliveries || []) {
                const topic = topics.get(d.subjectId), sub = topics.get(d.subscriptionId || d.subjectId);
                const pub = topic?.publishers.find(p => p.fileId === d.sourceFileId && p.line === d.sourceLine);
                const site = sub?.subscribers.find(s => s.fileId === d.targetFileId && s.line === d.targetLine);
                if (!pub || !site) continue;
                const a = keyFor(at(pub)), b = keyFor(at(site));
                if (!inScope(a) && !inScope(b)) continue;
                matched.add(key(topic.id, pub.fileId, pub.line));
                matched.add(key(sub.id, site.fileId, site.line));
                const visible = pointShown(pub) && pointShown(site);
                const facts = [...messageFacts(pub, topic, idx), ...messageFacts(site, sub, idx)];
                dependency(a, b, visible, facts);
                const who = site.code?.handlerId || key(sub.id, site.fileId, site.line);
                consumer(JSON.stringify([bus.id, topic.id, who]), topic.subject + ' → ' +
                    (owner.get(b)?.name || b) + ' · ' + (site.code?.callback || site.filePath + ':' + site.line), visible, facts);
            }
            for (const t of bus.subjects) {
                for (const site of [...t.publishers, ...t.subscribers]) {
                    if (!inScope(at(site))) continue;
                    const facts = messageFacts(site, t, idx);
                    const visible = pointShown(site), id = key(t.id, site.fileId, site.line);
                    mechanism(bus.id, bus.displayName, visible, facts);
                    contract(JSON.stringify([bus.id, t.id]), bus.displayName + ' · ' + t.subject, visible, facts);
                    if (!matched.has(id)) unresolved(id, t.subject + (site.role === 'subscribe' ?
                        ' · unknown publisher' : ' · unknown subscriber'), visible, facts);
                    if (site.role === 'subscribe' && !site.code?.handlerId) {
                        unresolved('callback:' + id, t.subject + ' · unresolved handler', visible, facts);
                    }
                }
            }
        }
        // Count a named joint once, retaining the definition and every endpoint
        // even when several routes use the same declaration.
        for (const joint of systemIndex(model, idx).rows) {
            if (joint.layer !== 'contracts' || !joint.decl) continue;
            const participants = joint.points.filter(p => p.role !== 'References');
            const local = participants.filter(p => !groupId || p.home?.id === groupId);
            if (!local.length) continue;
            contract(joint.id, joint.mechanism + ' · ' + joint.label, local.some(p => pointShown(p)),
                participants.map(p => fact([p.home?.name, p.role, p.label].filter(Boolean).join(' · '), p.source)));
        }
        const observed = counter('Recorded message events');
        const bound = recording && recording.snapshotId === model.snapshotId;
        let unmapped = false;
        if (bound) for (const span of recording.spans || []) {
            const res = span.resolution || {};
            for (const [i, event] of (span.events || []).entries()) {
                if (!['messageSend', 'messageReceive'].includes(event.kind)) continue;
                if (!res.moduleId) unmapped = true;
                if (inScope(res.functionId || res.moduleId)) observed(JSON.stringify([span.spanKey, i]),
                    event.kind + ' · ' + (event.destination || span.name) + ' · ' + event.offsetMs + ' ms',
                    pointShown(res), observation(span, idx));
            }
        }
        const metrics = [];
        for (const [name, items] of buckets) {
            const rows = Array.from(items.values());
            const total = rows.reduce((n, r) => n + r.weight, 0);
            const visible = rows.reduce((n, r) => n + (r.visible ? r.weight : 0), 0);
            const unknown = (name === 'Lines' && unknownLines) ||
                (name === 'Functions' && buckets.get('Files with limited analysis').size > 0) ||
                (name === 'Production organs' && !anatomy.organGroups) ||
                (name === 'Recorded message events' && (!bound || (groupId && unmapped))) ||
                ['Inbound dependencies', 'Outbound dependencies', 'Boundary contracts', 'Event consumers',
                    'Entry points', 'External peers', 'Mechanisms', 'Unresolved boundaries'].includes(name);
            metrics.push({ name, total, visible, rows, unknown, filtered: !!visibility });
        }
        return metrics;
    }

    // Read the resolver's groups without replaying rules or matching source names in the page.
    function boundaryOrigin(group) {
        return group.projectDefined ? 'Project-defined' + (group.shared ? ' · Shared' : '') : 'Inferred';
    }

    function boundaryImpact(model, nextGroups) {
        const idx = O.indexModel(model), anatomy = model.anatomy;
        const before = O.organOwners(anatomy.organGroups), after = O.organOwners(nextGroups);
        const members = [], connections = [], affected = new Set();
        const at = O.memberAt(idx);
        const path = id => {
            const fn = idx.functionsById.get(id);
            return fn ? fn.filePath + ' · ' + (fn.qualifiedName || fn.name) : idx.modulesById.get(id)?.modulePath || id;
        };
        const changed = new Set();
        for (const fn of model.functions) {
            if (!before.has(fn.id) && !after.has(fn.id)) continue;
            const a = before.get(fn.id) || before.get(fn.moduleId);
            const b = after.get(fn.id) || after.get(fn.moduleId);
            if (a && b) {
                if (a.id !== b.id || before.has(fn.id) !== after.has(fn.id)) {
                    affected.add(a.id);
                    affected.add(b.id);
                    changed.add(fn.id);
                }
                before.set(fn.id, a);
                after.set(fn.id, b);
            }
        }
        const endpoint = id => before.has(id) ? id : idx.functionsById.get(id)?.moduleId || id;
        const label = group => group.name + (group.shared ? ' (shared)' : '');
        for (const mod of model.modules) {
            const a = before.get(mod.id), b = after.get(mod.id);
            if (a.id === b.id && label(a) === label(b) && a.projectDefined === b.projectDefined) continue;
            affected.add(a.id);
            affected.add(b.id);
        }
        for (const group of [...anatomy.organGroups, ...nextGroups]) {
            if (!affected.has(group.id) || members.some(row => row.id === group.id)) continue;
            const describe = groups => {
                const g = groups.find(item => item.id === group.id);
                if (!g) return '—';
                const owners = groups === nextGroups ? after : before;
                const ids = new Set([...g.moduleIds, ...(g.functionIds || [])]);
                for (const id of changed) if (owners.get(id)?.id === g.id) ids.add(id);
                return label(g) + ' · ' + boundaryOrigin(g) + ' · ' + Array.from(ids, path).join(', ');
            };
            members.push({ id: group.id, before: describe(anatomy.organGroups), after: describe(nextGroups) });
        }
        const seen = new Set();
        function edge(a, b, title, peer = '', direction = '') {
            a = endpoint(a);
            b = endpoint(b);
            if (!before.has(a) || !after.has(a) || (!peer && (!before.has(b) || !after.has(b)))) return;
            const describe = owners => {
                const start = owners.get(a), end = owners.get(b);
                if (peer) {
                    if (direction === 'inbound' || direction === 'subscribe') return peer + ' → ' + label(start);
                    if (direction === 'outbound' || direction === 'publish') return label(start) + ' → ' + peer;
                    return label(start) + ' ↔ ' + peer;
                }
                return start.id === end.id ? 'Internal · ' + label(start) : label(start) + ' → ' + label(end);
            };
            const old = describe(before), next = describe(after);
            if (old === next && before.get(a).id === after.get(a).id && (peer || before.get(b).id === after.get(b).id)) return;
            const name = title + ' · ' + path(a) + (peer ? '' : ' → ' + path(b));
            if (!seen.has(name)) connections.push({ title: name, before: old, after: next });
            seen.add(name);
        }
        const channels = O.anatomyChannelMap(model);
        for (const v of model.moduleVessels) {
            const ch = O.resolveVesselChannel(v, model, channels);
            edge(v.sourceModuleId, v.targetModuleId, O.classifyChannelInfo(v, ch).badgeLabel);
        }
        for (const fn of model.functions) for (const call of fn.directCalls || []) {
            const to = idx.functionsById.get(call.functionId);
            if (to) edge(fn.id, to.id, fn.name + ' → ' + to.name);
        }
        for (const bus of anatomy.messageBuses || []) {
            const subjects = new Map(bus.subjects.map(t => [t.id, t.subject]));
            for (const route of bus.deliveries) edge(route.sourceFunctionId || route.sourceModuleId,
                route.targetFunctionId || route.targetModuleId,
                bus.displayName + ' · ' + subjects.get(route.subjectId));
            for (const t of bus.subjects) for (const site of [...t.publishers, ...t.subscribers]) {
                edge(at(site), null, site.role + ' · ' + t.subject, bus.displayName, site.role);
            }
        }
        for (const ex of anatomy.externalExchanges || []) {
            for (const id of ex.connectedModuleIds) edge(id, null, ex.direction, ex.peerName, ex.direction);
        }
        for (const route of systemIndex(model, idx).rows) {
            if (route.layer !== 'transport' || !(route.send || route.receive)) continue;
            const [start, ...ends] = route.points;
            const title = route.mechanism + ' · ' + route.label;
            if (route.send && route.receive) {
                for (const end of ends) edge(at(start.source), at(end.source), title);
            } else {
                edge(at(start.source), null, title, route.peer || route.gap, route.send ? 'outbound' : 'inbound');
            }
        }
        for (const ep of idx.entryPointsById.values()) edge(at(ep), null, 'Entry point', ep.name, 'inbound');
        return { members, connections };
    }

    function mapOccurrences(rows, hit) {
        const id = hit.kind === 'organPort' && hit.item.target.kind === 'systemSite' ? hit.item.target.item.id : hit.id;
        const loc = hit.item?.site || hit.item?.sourceLocation || hit.item?.points?.[0]?.source;
        const matches = rows.filter(row => row.id === id || row.entryId === id ||
            loc?.filePath && loc?.line && row.source?.filePath === loc.filePath && row.source?.line === loc.line);
        if (!matches.length) {
            for (const row of rows) {
                if (row.fnId === id || hit.kind === 'atlasCell' && row.source && hit.item.roles.some(role =>
                    role.site.filePath === row.source.filePath && role.site.line === row.source.line)) matches.push(row);
            }
        }
        const exact = matches.filter(row => row.id === id);
        const endpoints = matches.filter(row => row.entryId === id);
        return exact.length ? exact : endpoints.length ? endpoints : matches;
    }

    function recordedBoundaries(model, recording) {
        const rows = new Map();
        if (!recording || model?.snapshotId !== recording.snapshotId) return rows;
        const homes = O.organOwners(model.anatomy?.organGroups || []);
        const spans = recording.spans || [];
        const byId = new Map(spans.map(s => [s.traceId + ':' + s.spanId, s]));
        const home = span => {
            const target = span && O.spanTargetInfo(span);
            return target?.mapped && (homes.get(target.functionId) || homes.get(target.moduleId));
        };
        const name = group => group.name + ' (' + boundaryOrigin(group) + ')';
        for (const span of spans) {
            const parent = span.parentSpanId && byId.get(span.traceId + ':' + span.parentSpanId);
            const from = home(parent), to = home(span);
            let text = to ? name(to) : 'Unknown boundary';
            if (span.parentSpanId) {
                if (!from || !to) text = 'Unresolved · ' + (from ? name(from) : '?') + ' → ' + text;
                else text = from.id === to.id ? 'Internal · ' + text : 'Crossing · ' + name(from) + ' → ' + text;
            }
            rows.set(span.spanKey, text);
        }
        return rows;
    }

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

    const siteKey = site => site.filePath + ':' + site.line;
    // The projection belongs to one snapshot and one set of boundaries. Build it once per
    // model. The scene, role list and definition cards share the same source addresses.
    const indexes = new WeakMap();
    function systemIndex(model, idx = O.indexModel(model)) {
        if (indexes.has(model)) return indexes.get(model);
        const anatomy = model.anatomy || {}, sites = anatomy.sites || {};
        const homes = O.organOwners(anatomy.organGroups || []);
        const files = new Map(model.files.map(file => [file.filePath, file]));
        const rows = [], bySite = new Map(), byModule = new Map(), locals = [], byId = new Map();
        const moduleAt = loc => files.get(loc?.filePath)?.moduleId || loc?.moduleId;
        const at = O.memberAt(idx);
        const owner = loc => homes.get(at(loc)) || homes.get(moduleAt(loc)) || idx.modulesById.get(moduleAt(loc));
        function point(role, loc, label = role) {
            const mod = moduleAt(loc);
            const member = at(loc);
            const pin = homes.has(member) && idx.functionsById.has(member) ? member : null;
            return { role, moduleId: mod, pin, home: pin ? homes.get(pin) : homes.get(mod) || idx.modulesById.get(mod), source: loc, label };
        }
        function push(map, key, item) {
            if (!map.has(key)) map.set(key, []);
            map.get(key).push(item);
        }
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
        const uses = new Map();
        for (const fn of model.functions) {
            for (const mutation of sites.behavior ? [] : fn.mutations || []) {
                add('state', 'Memory', mutation.name, [point('Write', mutation.source, mutation.expression),
                    point('Resource', mutation.declaration, mutation.name)]);
            }
            for (const call of fn.directCalls || []) {
                const target = idx.functionsById.get(call.functionId);
                if (!target && !call.candidateIds?.length) continue;
                const points = [point('Caller', call.source, fn.name + ' · ' + call.expression)];
                if (target) {
                    points.push(point('Callee', target.sourceLocation, target.qualifiedName || target.name));
                    if (fn.moduleId !== target.moduleId || homes.has(fn.id) || homes.has(target.id)) push(uses, target.id, point('Uses', call.source, call.expression));
                } else for (const candidate of call.candidateIds) {
                    const possible = idx.functionsById.get(candidate);
                    if (possible) points.push(point('Candidate', possible.sourceLocation, possible.name));
                }
                const returns = sites.returns?.[target?.id] || [];
                const extra = { handlerId: target?.id, gap: !target ? 'Ambiguous callee' : !returns.length ? 'Return site unknown' : '',
                    returns, caller: fn };
                add('control', 'Dispatch', call.expression, points, extra);
                add('transport', 'Direct call', call.expression, points, extra);
            }
        }
        for (const [id, consumers] of uses) {
            const fn = idx.functionsById.get(id);
            const provider = point('Definition', fn.sourceLocation, fn.qualifiedName || fn.name);
            const outside = new Set(consumers.map(p => p.home?.id).filter(id => id && id !== provider.home?.id));
            const infrastructure = anatomy.organs?.[fn.moduleId]?.system === 'skeletal';
            if (outside.size > 1 || infrastructure && outside.size) {
                add('foundation', 'Shared function', provider.label, [provider, ...consumers],
                    { reason: infrastructure ? 'Resolved calls into a Foundation module from another organ.' :
                        'Resolved calls from ' + outside.size + ' other organs share this definition.' });
            }
        }
        // Match only compatible ports. A service signature can establish the RPC shape,
        // never the address of a running server. Keep unmatched ports in both directions.
        const ports = (sites.ports || []).filter(p => files.has(p.source.filePath));
        const inline = new Map();
        const handlers = new Map(), endpoints = new Map(), responses = new Map(), matched = new Set();
        const requests = new Map();
        const ipcChannel = { invoke: 'request', handle: 'request', send: 'event', on: 'event', Dial: 'socket', Listen: 'socket' };
        const portKey = p => JSON.stringify([p.mechanism, p.destination, p.mechanism === 'HTTP' ? p.operation :
            p.mechanism === 'IPC' ? ipcChannel[p.operation] : '']);
        const enclosing = loc => (idx.functionsByFile.get(files.get(loc.filePath)?.id) || []).find(f =>
            f.sourceLocation?.line <= loc.line && loc.line <= (f.sourceLocation.endLine || f.sourceLocation.line));
        for (const p of ports) if (p.inlineHandler && p.handlerEndLine) push(inline, p.source.filePath, p);
        // Inline registrations need a scope of their own, including at top level.
        const scope = loc => {
            const fn = enclosing(loc);
            const body = inline.get(loc.filePath)?.find(p => p.source.line < loc.line && loc.line <= p.handlerEndLine &&
                (!fn || p.source.line >= fn.sourceLocation.line));
            return body ? siteKey(body.source) : fn?.id;
        };
        const execution = O.indexBehavior(model, idx, sites, files, add, point, enclosing);
        for (const fn of model.functions) push(handlers, fn.moduleId + ':' + fn.name, fn);
        for (const port of ports) {
            if (port.direction === 'response') push(responses, scope(port.source), port);
            else if (port.mechanism === 'HTTP' && port.direction === 'outbound') push(requests, scope(port.source), port);
            else if (port.destination && ['inbound', 'interface'].includes(port.direction)) push(endpoints, portKey(port), port);
        }
        const wires = new Map();
        function crossing(send, receive) {
            const port = send || receive, kind = port.mechanism;
            const title = (kind === 'HTTP' ? port.operation + ' ' : '') + (port.destination || 'Destination unknown');
            const points = [];
            if (send) points.push(point('Sender', send.source, send.operation + ' · ' + title));
            if (receive) points.push(point(receive.direction === 'interface' ? 'Service signature' : 'Registration',
                receive.source, receive.operation + ' · ' + title));
            const candidates = receive?.handler && handlers.get(moduleAt(receive.source) + ':' + receive.handler)
                ?.filter(fn => {
                    const lang = files.get(receive.source.filePath)?.language;
                    return files.get(fn.filePath)?.language === lang &&
                        (!['typescript', 'javascript'].includes(lang) || fn.filePath === receive.source.filePath);
                });
            const handler = candidates?.length === 1 && candidates[0];
            if (handler) points.push(point('Handler', handler.sourceLocation, handler.name));
            if (receive?.inlineHandler) points.push(point('Handler', receive.source, 'Inline handler'));
            const sourceFn = send && enclosing(send.source);
            // The server writes and the client reads. Never attach one response read to
            // several requests merely because they share an enclosing function.
            const reply = [];
            if (kind === 'IPC' && receive?.operation === 'handle' && handler) {
                const body = sites.scenario?.bodies?.[handler.id];
                for (const source of sites.returns?.[handler.id] || []) {
                    const value = body?.find(s => s.kind === 'Return' && s.supportedExpression && siteKey(s.source) === siteKey(source));
                    reply.push({ mechanism: kind, operation: 'Handler return', source,
                        response: (value?.expression || 'IPC result') + ' · format unknown' });
                }
            }
            if (kind === 'HTTP') {
                const server = receive?.inlineHandler ? siteKey(receive.source) : handler?.id;
                const client = send && scope(send.source);
                if (server) reply.push(...(responses.get(server) || []).filter(p =>
                    p.operation === 'Encode JSON response' || p.operation === 'Send status'));
                if (client) {
                    const operations = requests.get(client) || [];
                    const unique = operations.filter(op => op.binding === send.binding).length === 1;
                    reply.push(...(responses.get(client) || []).filter(p =>
                        p.operation === 'Read response' && p.source.line > send.source.line &&
                        (p.binding ? unique && p.binding === send.binding : operations.length === 1)));
                }
            }
            const gap = !send ? 'Sender unknown or external' : !receive ? 'Receiver unknown or external' :
                receive.direction === 'interface' ? 'Implementation unknown' : receive.handler && !handler ? 'Handler unresolved' : '';
            const peer = (!receive || !send) && port.destination;
            const entry = add('transport', kind, title, points, { send, receive, reply, gap, peer, receiverId: handler?.id });
            if (receive) matched.add(receive);
            if (receive?.handler || receive?.inlineHandler) add('control', 'Registration', receive.handler || title,
                points.slice(send ? 1 : 0), { handlerId: handler?.id, trigger: title, gap: handler || receive.inlineHandler ? '' : 'Handler unresolved' });
            if (kind === 'Queue' && send) add('control', 'Enqueue', title, points,
                { handlerId: handler?.id, gap, reason: 'Deferred work · queue match only. Execution requires delivery.' });
            for (const type of new Set([send?.inputType, receive?.request, receive?.response].filter(Boolean))) {
                push(wires, type, { entry, send, receive, sourceFn });
            }
        }
        for (const port of ports) {
            if (port.direction === 'provider') {
                add('transport', port.mechanism, port.operation, [point('Provider', port.source, port.operation)]);
            } else if (port.direction === 'outbound') {
                const matches = endpoints.get(portKey(port)) || [];
                if (!matches.length) crossing(port, null);
                for (const receiver of matches) crossing(port, receiver);
            }
        }
        for (const port of ports) {
            if (['inbound', 'interface'].includes(port.direction) && !matched.has(port)) crossing(null, port);
        }
        for (const bus of anatomy.messageBuses || []) {
            const topics = new Map(bus.subjects.map(topic => [topic.id, topic]));
            const deliveries = new Map(), registered = new Set();
            for (const d of bus.deliveries || []) push(deliveries, d.subjectId + '|' + d.sourceFileId + ':' + d.sourceLine, d);
            for (const subject of bus.subjects) {
                for (const sender of subject.publishers) {
                    const matches = deliveries.get(subject.id + '|' + sender.fileId + ':' + sender.line) || [];
                    const start = point(sender.role === 'request' ? 'Request' : 'Publisher', sender, subject.subject);
                    function branch(listener, site) {
                        const points = [start];
                        if (site) {
                            registered.add(site);
                            points.push(point('Registration', site, listener.subject));
                            const handler = idx.functionsById.get(site.code?.handlerId);
                            if (handler) points.push(point('Handler', handler.sourceLocation, handler.name));
                        }
                        const gap = subject.unresolved ? 'Dynamic subject · unresolved' : !site ? 'No known subscriber' : '';
                        const options = { bus, subject, sender, listener, site, gap };
                        const route = add('transport', bus.displayName, subject.subject, points, options);
                        if (sender.code?.payload && site && owner(site)?.id !== owner(sender)?.id) {
                            const wire = add('contracts', 'Wire expression', sender.code.payload, points, { ...options, route });
                            route.contract = wire;
                        }
                    }
                    for (const d of matches) {
                        const listener = topics.get(d.subscriptionId || d.subjectId);
                        const site = listener?.subscribers.find(s => s.fileId === d.targetFileId && s.line === d.targetLine);
                        if (site) branch(listener, site);
                    }
                    if (!matches.length) branch(null, null);
                }
            }
            for (const subject of bus.subjects) for (const site of subject.subscribers) {
                const points = [point('Registration', site, subject.subject)];
                const handler = idx.functionsById.get(site.code?.handlerId);
                if (handler) points.push(point('Handler', handler.sourceLocation, handler.name));
                add('control', 'Callback', site.code?.callback || subject.subject, points,
                    { handlerId: handler?.id, trigger: subject.subject, gap: handler ? '' : 'Handler unknown' });
                if (!registered.has(site)) add('transport', bus.displayName, subject.subject, points,
                    { bus, subject, site, gap: subject.unresolved ? 'Dynamic subject · unresolved' : 'No known publisher' });
            }
        }

        for (const decl of sites.declarations || []) {
            const def = point('Definition', decl.source, decl.kind + ' ' + decl.name);
            if (!files.has(decl.source.filePath)) continue;
            const bindings = wires.get(decl.name) || [];
            const inputs = new Set(bindings.filter(w => w.send?.inputType === decl.name && w.sourceFn)
                .map(w => siteKey(w.sourceFn.sourceLocation)));
            const refs = decl.uses.filter(u => files.has(u.source.filePath)).map(u => {
                let role = u.role;
                if (role === 'Signature' && files.get(u.source.filePath).language !== 'protobuf') {
                    const fn = enclosing(u.source);
                    const endpoint = bySite.get(siteKey(u.source))?.some(p => ['Handler', 'Callee'].includes(p.point.role));
                    role = fn?.isPublicInterface || endpoint || inputs.has(siteKey(u.source)) ? 'Consumes' : 'References';
                }
                return point(role, u.source, u.role + ' · ' + decl.name);
            });
            const associated = bindings.filter(({ send, receive, sourceFn }) =>
                (send?.inputType === decl.name && sourceFn && refs.some(r => siteKey(r.source) === siteKey(sourceFn.sourceLocation))) ||
                (receive?.contractSource ? siteKey(receive.contractSource) === siteKey(decl.source) :
                    receive?.source.filePath === decl.source.filePath && [receive.request, receive.response].includes(decl.name)));
            const participants = [def, ...refs];
            for (const { entry, receive } of associated) {
                for (const p of entry.points) {
                    const role = p.role === 'Sender' ? (receive?.response === decl.name ? 'Consumes' : 'Produces') :
                        p.role === 'Handler' ? 'Consumes' : 'Contract endpoint';
                    participants.push(point(role, p.source, p.label));
                }
            }
            const support = anatomy.organs?.[def.moduleId]?.system === 'skeletal' && !decl.isPrivate &&
                refs.some(p => p.home?.id !== def.home?.id);
            if (support) add('foundation', 'Infrastructure', decl.name, [def, ...refs],
                { decl, reason: 'Foundation module with a referenced declaration outside its organ.' });
            const boundary = associated.length || refs.some(p => p.role === 'Implements' || p.role === 'Consumes');
            const shared = !decl.isPrivate && boundary && participants.some(p =>
                p.home?.id !== def.home?.id && p.role !== 'References');
            if (shared) {
                const joint = add('contracts', decl.kind, decl.name, unique(participants, p => p.role + '|' + siteKey(p.source)), { decl,
                    reason: 'Boundary signature, implementation, construction or explicit wire use.', routes: associated.map(w => w.entry) });
                for (const { entry } of associated) (entry.joints ||= []).push(joint);
            } else if (!support) {
                locals.push({ decl, points: participants });
            }
        }
        const exchange = O.indexExchange(model, idx, files, rows, execution.paths, add, point, enclosing);
        const views = systemViews.map(view => {
            const entries = rows.filter(row => view.layers.includes(row.layer));
            const points = unique(entries.flatMap(row => row.points), p => p.role + '|' + siteKey(p.source));
            const roles = new Map();
            for (const p of points) push(roles, p.role, p);
            return { ...view, entries, roles, groups: unique(points.map(p => p.home).filter(Boolean)),
                external: unique(entries.filter(e => e.peer), e => e.peer), gaps: entries.filter(e => e.gap) };
        });
        const signatures = new Map();
        for (const entry of rows) push(signatures, O.entrySignature(entry), entry);
        const result = { rows, bySite, byModule, byId, views, locals, homes, signatures, exchange, ...execution };
        indexes.set(model, result);
        return result;
    }

    function systemBundles(index, layers, selected, visible, reached = null) {
        const bundles = new Map();
        const route = selected?.route || selected?.routes?.[0] || selected;
        // A navigation breadcrumb may wrap the entry. Map emphasis follows the
        // underlying operation even when the inspector has its own return stack.
        const paired = new Set([route, route?.contract, ...route?.joints || []].map(item => item?.id));
        for (const row of index.rows) {
            if (!layers.has(row.layer)) continue;
            const joint = row.layer === 'contracts' || row.layer === 'foundation';
            // A selected joint and its carrier occupy exactly the same segment.
            const crossing = (row.routes?.includes(route) ? route : row.routes?.[0]) || row.route;
            const points = crossing?.points || row.points;
            const head = points[0];
            const inbound = !crossing && (row.access && points.length === 1 && row.access.role !== 'Write' || row.receive && !row.send || row.site && !row.sender || head.role === 'inbound');
            const ends = row.boundary ? [null] : row.actions ? [head] : joint && !crossing && points.length > 1 ?
                unique(points.slice(1), p => p.home?.id) : [inbound ? null : points[1]];
            for (const end of ends) {
                let a = head, b = end;
                if (inbound) [a, b] = [end, head];
                const shown = p => p && (!visible || visible[p.moduleId]);
                if (!shown(a) && !shown(b)) continue;
                const from = shown(a) ? a.moduleId : null, to = shown(b) ? b.moduleId : null;
                const hidden = !from ? a?.home?.name : !to ? b?.home?.name : '';
                const emphasis = paired.has(row.id);
                // What an organ sends to an outside peer and what it receives from it is one line between the two:
                // the key names the organ and the peer, not the direction.
                const local = row.boundary && (a || b);
                const key = row.boundary && !emphasis ?
                    JSON.stringify([row.layer, local?.home?.id, row.exchangeId || row.peer, row.mechanism]) :
                    JSON.stringify([row.layer, a?.home?.id, b?.home?.id, emphasis ? row.id : row.mechanism, hidden, row.boundary && row.peer,
                    row.access ? [row.access.role, row.label] : row.layer === 'protection' || row.layer === 'state' ? siteKey(head.source) : null]);
                if (!bundles.has(key)) bundles.set(key, { id: key, from, to, layer: row.layer, emphasis, entries: [],
                    fromFunction: from && a.pin, toFunction: to && b.pin,
                    observed: row.check && reached ? reached.has(row.id) : undefined,
                    exchangeId: row.boundary ? row.exchangeId || null : undefined, peer: row.boundary ? row.peer : undefined,
                    start: a?.home?.name || row.peer || 'Unknown', end: b?.home?.name || row.peer || 'Unknown', hidden });
                const bundle = bundles.get(key);
                bundle.entries.push(row);
                // The second direction of a merged pair: the organ end stays where it is, the line reads both ways.
                if (row.boundary && !!from !== !!bundle.from) bundle.both = true;
            }
        }
        return Array.from(bundles.values()).sort((a, b) =>
            Number(b.emphasis) - Number(a.emphasis) || Number(!!b.observed) - Number(!!a.observed) || b.entries.length - a.entries.length);
    }

    // Keep only addresses while the selected item is outside the current scope.
    // Recreate its content from the current index, including every source link.
    function selectionAddress(hit) {
        if (!hit) return null;
        const { kind, id, organId, item, side } = hit;
        const address = { kind, id, organId, side };
        if (kind === 'messageSubject') address.busId = item.busId;
        if (kind === 'messageRoute') Object.assign(address, {
            busId: item.bus.id, topic: item.subject.id, line: item.sender.line, fileId: item.sender.fileId,
            transport: hit.transport, contracts: hit.contracts
        });
        if (kind === 'systemSite') address.routeId = item.route?.id;
        if (kind === 'systemBundle') address.layer = item.layer;
        if (kind === 'shellInterface') Object.assign(address, { moduleId: item.moduleId, fileId: item.fileId });
        return address;
    }

    function resolveSelection(model, idx, address, visibility = null) {
        if (!model || !address) return null;
        const { kind, id } = address;
        const anatomy = model.anatomy || {};
        const byId = list => list?.find(item => item.id === id);
        const indexed = { module: idx.modulesById, file: idx.filesById, function: idx.functionsById,
            vessel: idx.vesselsById, fileDependency: idx.fileDepsById, entryPoint: idx.entryPointsById };
        const home = address.organId && anatomy.organGroups?.find(group => group.id === address.organId);
        let item = indexed[kind]?.get(id);
        if (kind === 'organ') item = byId(anatomy.organGroups);
        if (kind === 'externalExchange') item = byId(anatomy.externalExchanges);
        if (kind === 'securityControl') item = byId(anatomy.security?.controls);
        if (kind === 'securityBoundary') item = anatomy.security?.boundaryAssessments?.find(a => a.exchangeId === id);
        if (kind === 'messageBus') item = byId(anatomy.messageBuses);
        if (kind === 'shellInterface') item = byId(O.collectUnitInterfaces(model, idx,
            address.fileId ? 'file' : 'module', address.fileId || address.moduleId));
        if (kind === 'messageSubject' || kind === 'messageRoute') {
            const bus = anatomy.messageBuses?.find(b => b.id === address.busId);
            if (!bus) return null;
            if (kind === 'messageSubject') {
                const subject = byId(bus.subjects);
                if (subject) item = { ...subject, busId: bus.id, busName: bus.displayName };
            } else {
                const topic = bus.subjects.find(t => t.id === address.topic);
                const sender = topic?.publishers.find(p => p.fileId === address.fileId && p.line === address.line);
                if (sender) item = O.messageRoute(bus, topic, sender, idx);
            }
        }
        if (home && ['organPort', 'atlasCell', 'atlasRole', 'atlasJob'].includes(kind)) {
            const detail = atlasAnatomy(model, idx, home);
            item = byId({ organPort: detail.ports, atlasCell: detail.cells, atlasRole: detail.roles, atlasJob: detail.jobs }[kind]);
        }
        if (kind === 'systemView') item = byId(systemIndex(model, idx).views);
        if (kind === 'systemSite') {
            item = systemIndex(model, idx).byId.get(id);
            const route = item?.routes?.find(r => r.id === address.routeId);
            if (route) item = { ...item, route };
        }
        if (kind === 'systemBundle') item = byId(systemBundles(systemIndex(model, idx), new Set([address.layer]), null, visibility));
        if (['outline', 'systemIndex', 'backbone'].includes(kind)) item = { id };
        if (!item) return null;
        const mod = kind === 'module' ? item.id : item.moduleId;
        const organId = home && (!mod || home.moduleIds.includes(mod)) ? home.id : null;
        return { ...address, organId, item };
    }

    Object.assign(O, { mapOccurrences, selectionAddress, resolveSelection, siteKey, systemIndex, systemBundles, deliveryRule, matchReason, boundaryOrigin, boundaryImpact, recordedBoundaries, atlasCounts, observation, atlasAnatomy, routeFacts, edgeFacts, fact, symbol, messageFacts, messageEvidence });
})(window["MVOrganism"]);
