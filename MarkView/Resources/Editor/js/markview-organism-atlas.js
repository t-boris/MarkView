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
        const members = files.flatMap(file => idx.functionsByFile.get(file.id) || []);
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
            if (a !== b) roots.set(b, a);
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
            const functions = idx.functionsByFile.get(file.id) || [];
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
            const id = JSON.stringify([cell.id, sourceId, name, label, direction]);
            const entry = { id, name, label, sourceId, site, facts: [site, ...facts], direction, cellId: cell.id };
            roles.push(entry);
            cell.roles.push(entry);
        }
        function at(location, fnId) {
            if (byFunction.has(fnId)) return byFunction.get(fnId);
            const file = paths.get(location?.filePath);
            if (!file) return null;
            const candidates = (idx.functionsByFile.get(file.id) || []).filter(fn =>
                fn.sourceLocation?.line <= location.line && location.line <= (fn.sourceLocation.endLine || fn.sourceLocation.line));
            return candidates.length === 1 ? byFunction.get(candidates[0].id) : byFile.get(file.id);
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
                    if (!byFile.has(site.fileId)) continue;
                    const cell = byFunction.get(code.handlerId) || at(site, site.functionId);
                    const incoming = site.role === 'subscribe', request = site.role === 'request';
                    const label = bus.displayName + ' · ' + topic.subject;
                    role(cell, incoming ? 'Registration' : request ? 'Request / reply' : 'Publication',
                        label, site, facts, incoming ? 'inbound' : request ? 'bidirectional' : 'outbound');
                    if (code.payload) role(cell, 'Wire contract', code.payload, site, facts);
                }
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
            for (const ev of control.evidence || []) role(at(ev), 'Protection', control.title, ev, edgeFacts(control, idx));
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
        const inScope = id => !groupId || owner.get(id)?.id === groupId;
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
            if (!inScope(f.moduleId)) continue;
            const visible = fileShown(f), facts = [fact(f.filePath, f, 'file')];
            file(f.id, f.filePath, visible, facts);
            if (f.isProduction !== false) production.add(f.moduleId);
            const loc = Number.isFinite(f.loc) ? f.loc : null;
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
            if (inScope(ep.moduleId)) entry(ep.id, ep.name + ' · ' + ep.filePath, pointShown(ep), [fact(ep.name, ep)]);
        }
        for (const f of idx.functionsById.values()) {
            if (!inScope(f.moduleId)) continue;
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
            const from = owner.get(a), to = owner.get(b);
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
                if (!target || (!inScope(source.moduleId) && !inScope(target.moduleId))) continue;
                const visible = fnShown(source) && fnShown(target);
                const facts = [symbol(source), fact(call.expression, call.source), symbol(target)];
                if (!dependency(source.moduleId, target.moduleId, visible, facts)) continue;
                const key = JSON.stringify([owner.get(source.moduleId).id, target.id]);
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
                const a = d.sourceModuleId, b = d.targetModuleId;
                if (!inScope(a) && !inScope(b)) continue;
                const topic = topics.get(d.subjectId), sub = topics.get(d.subscriptionId || d.subjectId);
                const pub = topic?.publishers.find(p => p.fileId === d.sourceFileId && p.line === d.sourceLine);
                const site = sub?.subscribers.find(s => s.fileId === d.targetFileId && s.line === d.targetLine);
                if (!pub || !site) continue;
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
                    if (!inScope(site.moduleId)) continue;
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
        const observed = counter('Recorded message events');
        const bound = recording && recording.snapshotId === model.snapshotId;
        let unmapped = false;
        if (bound) for (const span of recording.spans || []) {
            const res = span.resolution || {};
            for (const [i, event] of (span.events || []).entries()) {
                if (!['messageSend', 'messageReceive'].includes(event.kind)) continue;
                if (!res.moduleId) unmapped = true;
                if (inScope(res.moduleId)) observed(JSON.stringify([span.spanKey, i]),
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
        const path = id => idx.modulesById.get(id)?.modulePath || id;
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
                return label(g) + ' · ' + boundaryOrigin(g) + ' · ' + g.moduleIds.map(path).join(', ');
            };
            members.push({ id: group.id, before: describe(anatomy.organGroups), after: describe(nextGroups) });
        }
        const seen = new Set();
        function edge(a, b, title, peer = '', direction = '') {
            if (!before.has(a) || (!peer && !before.has(b))) return;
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
            if (to) edge(fn.moduleId, to.moduleId, fn.name + ' → ' + to.name);
        }
        for (const bus of anatomy.messageBuses || []) {
            const subjects = new Map(bus.subjects.map(t => [t.id, t.subject]));
            for (const route of bus.deliveries) edge(route.sourceModuleId, route.targetModuleId,
                bus.displayName + ' · ' + subjects.get(route.subjectId));
            for (const t of bus.subjects) for (const site of [...t.publishers, ...t.subscribers]) {
                edge(site.moduleId, null, site.role + ' · ' + t.subject, bus.displayName, site.role);
            }
        }
        for (const ex of anatomy.externalExchanges || []) {
            for (const id of ex.connectedModuleIds) edge(id, null, ex.direction, ex.peerName, ex.direction);
        }
        for (const ep of idx.entryPointsById.values()) edge(ep.moduleId, null, 'Entry point', ep.name, 'inbound');
        return { members, connections };
    }

    function recordedBoundaries(model, recording) {
        const rows = new Map();
        if (!recording || model?.snapshotId !== recording.snapshotId) return rows;
        const homes = O.organOwners(model.anatomy?.organGroups || []);
        const spans = recording.spans || [];
        const byId = new Map(spans.map(s => [s.traceId + ':' + s.spanId, s]));
        const home = span => {
            const target = span && O.spanTargetInfo(span);
            return target?.mapped && homes.get(target.moduleId);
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

    Object.assign(O, { boundaryOrigin, boundaryImpact, recordedBoundaries, atlasCounts, observation, atlasAnatomy, routeFacts, edgeFacts, fact, symbol, messageFacts, messageEvidence });
})(window["MVOrganism"]);
