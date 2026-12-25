// The cells of one organ: functions grouped by the direct calls between them, the
// source sites each cell plays a role at, and the boundary changes those suggest.
(function (O) {
    'use strict';

    const { unique, fact, symbol, targets, edgeFacts, messageEvidence } = O;

    // A call can connect functions in different files, never adopt a neighbor. A registration
    // contributes a site to the handler's cell without joining unrelated callbacks in main().
    function atlasAnatomy(model, idx, group) {
        const scope = organScope(model, idx, group);
        const graph = callGraph(model, scope);
        const cells = cellRegistry(scope);
        const book = roleBook(scope);
        const organ = { model, idx, group, ...scope, ...graph, ...cells, ...book, jobs: [] };
        fillCells(organ);
        for (const fn of organ.members) memberRoles(organ, fn);
        for (const entry of organ.detail.entries) {
            organ.role(organ.at(entry, entry.functionId), { name: 'Entry point', label: entry.name, source: entry, direction: 'inbound' });
        }
        busRoles(organ);
        systemRoles(organ);
        interfaceRoles(organ);
        fallbackRoles(organ);
        const proposals = [];
        const units = Array.from(organ.cells.values());
        for (const cell of units) finishCell(organ, cell, proposals);
        splitCandidate(group, units, proposals);
        const evidence = organEvidence(organ);
        return { ...organ.detail, files: organ.files, cells: units, roles: units.flatMap(c => c.roles), jobs: organ.jobs, proposals, evidence };
    }

    function organScope(model, idx, group) {
        const detail = O.organDetail(model, idx, group);
        const files = unique(detail.files);
        return {
            detail, files,
            paths: new Map(files.map(f => [f.filePath, f])),
            members: detail.functions,
            physical: new Set(group.moduleIds || []),
            fileHome: new Set(group.fileIds || []),
            overrides: O.organOwners(model.anatomy.organGroups || [])
        };
    }

    function handlerCalls(model) {
        const known = new Map();
        for (const bus of model.anatomy.messageBuses || []) {
            for (const topic of bus.subjects) for (const site of topic.subscribers) {
                if (site.code?.handlerId && site.code.calls) known.set(site.code.handlerId, site.code.calls);
            }
        }
        return known;
    }

    function callGraph(model, scope) {
        const roots = new Map(scope.members.map(fn => [fn.id, fn.id]));
        const known = handlerCalls(model);
        const callsOf = fn => fn.directCalls || known.get(fn.id) || [];
        function root(id) {
            let key = id;
            while (roots.has(key) && roots.get(key) !== key) key = roots.get(key);
            return key;
        }
        const callers = callersByTarget(scope.members, callsOf, roots);
        // A shared helper is a reference. It cannot join otherwise unrelated callers.
        for (const [target, sites] of callers) {
            if (new Set(sites.map(site => site.fn.id)).size !== 1) continue;
            const a = root(sites[0].fn.id), b = root(target);
            if (a !== b && scope.overrides.has(a) === scope.overrides.has(b)) roots.set(b, a);
        }
        return { callsOf, root, callers, roots };
    }

    function callersByTarget(members, callsOf, roots) {
        const callers = new Map();
        for (const fn of members) {
            for (const call of callsOf(fn)) {
                if (!roots.has(call.functionId)) continue;
                const list = callers.get(call.functionId) || [];
                list.push({ fn, call });
                callers.set(call.functionId, list);
            }
        }
        return callers;
    }

    function cellRegistry(scope) {
        const cells = new Map(), byFile = new Map(), byFunction = new Map();
        return {
            cells, byFile, byFunction,
            makeCell(item) {
                const id = JSON.stringify([this.group.id, item.id]);
                if (!cells.has(id)) cells.set(id, { id, home: this.group.id, name: item.qualifiedName || item.name,
                    functions: [], files: new Set(), roles: [], jobs: [], facts: [] });
                return cells.get(id);
            },
            at(location, fnId) {
                if (this.idx.functionsById.has(fnId)) return byFunction.get(fnId);
                const file = scope.paths.get(location?.filePath);
                if (!file) return null;
                const candidates = (this.idx.functionsByFile.get(file.id) || []).filter(fn => enclosesLine(fn, location.line));
                if (candidates.length === 1) return byFunction.get(candidates[0].id);
                return (scope.physical.has(file.moduleId) || scope.fileHome.has(file.id)) ? byFile.get(file.id) : null;
            }
        };
    }

    // One cell per file for what has no function, then one per root of the call graph.
    function fillCells(organ) {
        for (const file of organ.files) {
            const functions = (organ.idx.functionsByFile.get(file.id) || []).filter(fn => organ.roots.has(fn.id));
            const fallback = organ.makeCell(file);
            organ.byFile.set(file.id, fallback);
            fallback.files.add(file);
            for (const fn of functions) addFunctionToCell(organ, fn, file);
        }
    }

    function addFunctionToCell(organ, fn, file) {
        const cell = organ.makeCell(organ.idx.functionsById.get(organ.root(fn.id)));
        cell.functions.push(fn);
        cell.files.add(file);
        organ.byFunction.set(fn.id, cell);
    }

    function enclosesLine(fn, line) {
        return fn.sourceLocation?.line <= line && line <= (fn.sourceLocation.endLine || fn.sourceLocation.line);
    }

    function roleBook(scope) {
        const roles = [];
        return {
            roles,
            role(cell, { name, label, source, facts = [], direction = '', precision = 'line' }) {
                if (!cell) return;
                const file = scope.paths.get(source?.filePath);
                if (file) cell.files.add(file);
                const site = fact(label, source, precision);
                const sourceId = JSON.stringify([this.model.snapshotId, site.filePath, site.line, site.endLine, site.moduleId]);
                // The citation belongs to one snapshot. The role can survive a revision
                // when the same cell and exact site still perform this operation.
                const id = JSON.stringify([cell.id, site.filePath, site.line, site.moduleId, name, label, direction]);
                const entry = { id, name, label, sourceId, site, facts: [site, ...facts], direction, cellId: cell.id };
                roles.push(entry);
                cell.roles.push(entry);
            }
        };
    }

    function memberRoles(organ, fn) {
        const cell = organ.byFunction.get(fn.id);
        const file = organ.idx.filesById.get(fn.fileId);
        organ.role(cell, { name: fn.isPublicInterface ? 'Public method' : 'Operation', label: fn.qualifiedName || fn.name,
            source: fn.sourceLocation || file, direction: fn.isPublicInterface ? 'inbound' : '',
            precision: fn.sourceLocation ? 'function' : 'file' });
        for (const call of organ.callsOf(fn)) callRoles(organ, fn, call);
        for (const change of fn.mutations || []) mutationRoles(organ, fn, change);
    }

    function callRoles(organ, fn, call) {
        const cell = organ.byFunction.get(fn.id);
        const target = organ.idx.functionsById.get(call.functionId);
        const crossing = target && organ.byFunction.get(target.id) !== cell;
        const facts = [symbol(fn), ...targets(organ.idx, call.expression, call.functionId, call.candidateIds)];
        organ.role(cell, { name: 'Direct call', label: call.expression, source: call.source, facts, direction: crossing ? 'outbound' : '' });
        if (call.use === 'stringFromData') organ.role(cell, { name: 'Conversion', label: 'Message bytes → string', source: call.source, facts });
    }

    function mutationRoles(organ, fn, change) {
        const cell = organ.byFunction.get(fn.id);
        const state = fact('Package map · ' + change.name, change.declaration);
        const write = fact(change.expression, change.source);
        organ.role(cell, { name: 'Owned state', label: change.name, source: change.declaration, facts: [symbol(fn), write] });
        organ.role(cell, { name: 'Mutation', label: change.expression, source: change.source, facts: [symbol(fn), state] });
        const steps = organ.callers.get(fn.id) || [];
        for (const site of steps) {
            if (organ.byFunction.get(site.fn.id) !== cell) organ.role(cell, { name: 'Called by', label: site.fn.name,
                source: fn.sourceLocation, facts: [symbol(site.fn), fact(site.call.expression, site.call.source)],
                direction: 'inbound', precision: 'function' });
        }
        const facts = [state, symbol(fn), write];
        for (const { fn: caller, call } of steps) facts.push(symbol(caller), fact(call.expression, call.source));
        const reason = steps.length ? 'Direct calls lead to the same package map write.' : 'The function writes the declared package map.';
        const job = { id: JSON.stringify([cell.id, fn.id, change.source.line]), name: 'Update ' + change.name,
            cellId: cell.id, change, fn, steps, reason, facts: [fact(reason, null, 'suggestion', 'Heuristic'), ...facts] };
        cell.jobs.push(job);
        organ.jobs.push(job);
    }

    function busRoles(organ) {
        for (const bus of organ.model.anatomy.messageBuses || []) {
            for (const topic of bus.subjects) {
                for (const site of [...topic.publishers, ...topic.subscribers]) messageSiteRoles(organ, bus, topic, site);
            }
        }
    }

    function messageSiteRoles(organ, bus, topic, site) {
        const code = site.code || {};
        const definition = organ.at(code.subjectDefinition);
        const type = organ.at(code.projection?.declaration);
        const ownSite = organ.byFile.has(site.fileId) || organ.byFunction.has(code.handlerId);
        if (!ownSite && !definition && !type) return;
        const facts = messageEvidence(bus, topic, site, organ.idx);
        declarationRoles(organ, { definition, type }, { code, topic, facts });
        inputHandlerRole(organ, site, facts);
        if (code.handlerId && !organ.byFunction.has(code.handlerId)) return;
        if (ownSite) exchangeSiteRoles(organ, bus, topic, site, facts);
    }

    // The cells that declare the subject or the input type of a message site.
    function declarationRoles(organ, { definition, type }, { code, topic, facts }) {
        if (definition) organ.role(definition, { name: 'Subject definition', label: topic.subject, source: code.subjectDefinition, facts });
        if (type) inputTypeRoles(organ, type, code.projection, facts);
    }

    function inputTypeRoles(organ, type, input, facts) {
        organ.role(type, { name: 'Input type', label: input.type, source: input.declaration, facts });
        for (const field of input.fields) {
            organ.role(type, { name: field.name === input.sentField ? 'Sent field' : 'Omitted field',
                label: field.name, source: field.source, facts });
        }
    }

    function inputHandlerRole(organ, site, facts) {
        const handler = organ.idx.functionsById.get(site.code?.handlerId);
        if (!handler || !organ.byFunction.has(handler.id)) return;
        organ.role(organ.byFunction.get(handler.id), { name: 'Input handler', label: handler.name, source: handler.sourceLocation,
            facts, direction: organ.byFile.has(site.fileId) ? '' : 'inbound', precision: 'function' });
    }

    const MESSAGE_ROLES = {
        subscribe: { name: 'Registration', direction: 'inbound' },
        request: { name: 'Request / reply', direction: 'bidirectional' }
    };
    const PUBLICATION_ROLE = { name: 'Publication', direction: 'outbound' };

    function exchangeSiteRoles(organ, bus, topic, site, facts) {
        const code = site.code || {};
        const cell = organ.byFunction.get(code.handlerId) || organ.at(site, site.functionId);
        const { name, direction } = Object.hasOwn(MESSAGE_ROLES, site.role) ? MESSAGE_ROLES[site.role] : PUBLICATION_ROLE;
        organ.role(cell, { name, label: bus.displayName + ' · ' + topic.subject, source: site, facts, direction });
        if (code.payload) organ.role(cell, { name: 'Wire contract', label: code.payload, source: site, facts });
    }

    // Boundary ports, resource ownership and local types come from the system projection.
    function systemRoles(organ) {
        const systems = O.systemIndex(organ.model, organ.idx);
        boundaryPorts(organ, systems);
        moduleSiteRoles(organ, systems);
        localTypeRoles(organ, systems);
    }

    function boundaryPorts(organ, systems) {
        for (const entry of systems.exchange.entries) {
            const head = entry.points[0];
            if (head.home?.id !== organ.group.id) continue;
            const { operation, direction } = entry.boundary;
            organ.detail.ports.push({ id: entry.id, title: entry.mechanism + ' · ' + operation, direction,
                site: head.source, target: { kind: 'systemSite', id: entry.id, item: entry } });
        }
    }

    function moduleSiteRoles(organ, systems) {
        for (const moduleId of new Set([...organ.group.moduleIds, ...organ.members.map(fn => fn.moduleId)])) {
            for (const { entry, point } of systems.byModule.get(moduleId) || []) {
                if (point.home?.id === organ.group.id && !coveredElsewhere(entry, point)) systemSiteRole(organ, entry, point);
            }
        }
    }

    function localTypeRoles(organ, systems) {
        for (const { decl, points } of systems.locals) {
            for (const p of points) {
                if (!organ.paths.has(p.source.filePath)) continue;
                organ.role(organ.at(p.source), { name: 'Local type · ' + p.role, label: decl.name, source: p.source,
                    facts: [fact(decl.name, decl.source)] });
            }
        }
    }

    // Sites that already have a role from the calls, the buses or the ports.
    function coveredElsewhere(entry, point) {
        if (entry.bus || entry.boundary?.hub || entry.caller || entry.fn) return true;
        if (entry.layer !== 'state') return false;
        return !entry.access || entry.mechanism === 'Memory' && point.role !== 'Read';
    }

    function systemSiteRole(organ, entry, point) {
        const cell = organ.at(point.source);
        if (entry.access && point.role === 'Resource') {
            organ.role(cell, { name: 'Owned state', label: entry.label, source: point.source, facts: [fact(entry.mechanism, point.source)] });
            return;
        }
        organ.role(cell, { name: entry.mechanism + ' · ' + point.role, label: entry.label, source: point.source,
            facts: [fact(entry.points[0].label, entry.points[0].source)], direction: siteDirection(entry, point) });
    }

    function siteDirection(entry, point) {
        if (entry.boundary) return entry.points[0] === point ? entry.boundary.direction : '';
        if (point.role === 'Sender') return 'outbound';
        return ['Registration', 'Handler'].includes(point.role) ? 'inbound' : '';
    }

    // Retain every known interface site, including links internal to an organ but
    // external to a cell. Module-only evidence is given its own scope.
    function interfaceRoles(organ) {
        const channels = O.anatomyChannelMap(organ.model);
        for (const vessel of organ.model.moduleVessels || []) vesselRoles(organ, vessel, channels);
        externalRoles(organ);
        securityRoles(organ);
    }

    function externalRoles(organ) {
        const { model, idx } = organ;
        for (const ex of model.anatomy.externalExchanges || []) {
            for (const id of ex.connectedModuleIds) {
                interfaceRole(organ, id, { title: ex.peerName, direction: ex.direction, locations: ex.evidence || [], facts: edgeFacts(ex, idx) });
            }
        }
    }

    function securityRoles(organ) {
        const { model, idx } = organ;
        for (const control of model.anatomy.security?.controls || []) {
            for (const ev of control.evidence || []) {
                organ.role(organ.at(ev), { name: 'Security hint', label: control.title, source: ev, facts: edgeFacts(control, idx) });
            }
        }
    }

    function interfaceRole(organ, moduleId, { title, direction, locations, facts }) {
        if (!organ.physical.has(moduleId)) return;
        const sites = locations.filter(loc => organ.paths.get(loc.filePath)?.moduleId === moduleId);
        for (const site of sites) {
            organ.role(organ.at(site), { name: 'Interface', label: title, source: site, facts, direction, precision: site.line ? 'line' : 'file' });
        }
        if (sites.length) return;
        const mod = organ.idx.modulesById.get(moduleId);
        if (mod) organ.role(organ.makeCell(mod), { name: 'Interface', label: title, source: { moduleId }, facts, direction, precision: 'module' });
    }

    function vesselRoles(organ, vessel, channels) {
        const { model, idx, physical } = organ;
        if (!physical.has(vessel.sourceModuleId) && !physical.has(vessel.targetModuleId)) return;
        const info = O.classifyChannelInfo(vessel, O.resolveVesselChannel(vessel, model, channels));
        if (info.isStaticImport) return;
        const facts = edgeFacts(vessel, idx, info.elements);
        const sites = operationSites(vessel, info);
        interfaceRole(organ, vessel.sourceModuleId, {
            title: info.badgeLabel + ' → ' + idx.modulesById.get(vessel.targetModuleId)?.name,
            direction: info.isBidirectional ? 'bidirectional' : 'outbound',
            locations: sites.map(ev => ({ filePath: ev.sourceFilePath, line: ev.line })), facts });
        const destinations = sites.map(ev => ({ filePath: ev.targetFilePath,
            line: ev.sourceFilePath === ev.targetFilePath ? ev.line : undefined }));
        interfaceRole(organ, vessel.targetModuleId, {
            title: info.badgeLabel + ' ← ' + idx.modulesById.get(vessel.sourceModuleId)?.name,
            direction: info.isBidirectional ? 'bidirectional' : 'inbound', locations: destinations, facts });
    }

    function operationSites(vessel, info) {
        const operations = info.elements.filter(el => !['import', 'typeRef'].includes(el.kind));
        if (operations.length) return operations;
        return info.elements.length ? [] : vessel.evidence || [];
    }

    function fallbackRoles(organ) {
        for (const file of organ.files) {
            const fallback = organ.byFile.get(file.id);
            if (fallback.roles.length) continue;
            if ((organ.idx.functionsByFile.get(file.id) || []).length) organ.cells.delete(fallback.id);
            else organ.role(fallback, { name: 'File', label: file.name, source: { filePath: file.filePath }, precision: 'file' });
        }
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

    function finishCell(organ, cell, proposals) {
        cell.roles = combineRoles(cell.roles);
        cell.files = Array.from(cell.files);
        const handler = cell.roles.find(r => r.name === 'Input handler');
        if (handler) cell.name = handler.label;
        cell.triggers = cell.roles.filter(r => r.direction === 'inbound' || r.direction === 'bidirectional');
        cell.responsibility = responsibility(cell, handler);
        cell.facts = cell.roles.flatMap(r => r.facts);
        mergeCandidate(organ.idx, cell, proposals);
    }

    function responsibility(cell, handler) {
        const output = cell.roles.find(r => r.name === 'Publication' || r.name === 'Request / reply');
        const duties = [handler && 'Handles ' + handler.label, ...cell.jobs.map(job => job.name),
            output && 'Sends ' + output.label].filter(Boolean).join(' · ');
        if (duties) return duties;
        return cell.triggers.length ? 'Provides ' + cell.triggers[0].label : 'Responsibility unresolved at this scope.';
    }

    function mergeCandidate(idx, cell, proposals) {
        const modules = unique(cell.files.map(f => idx.modulesById.get(f.moduleId)));
        if (modules.length <= 1 || !cell.jobs.some(job => job.steps.length)) return;
        proposals.push({ title: 'Merge candidate', before: modules.map(m => m.modulePath),
            after: [cell.jobs[0].name + ' · ' + modules.map(m => m.modulePath).join(' + ')],
            reason: 'A direct call across packages implements one state update.', facts: cell.jobs.flatMap(j => j.facts) });
    }

    function splitCandidate(group, units, proposals) {
        const independent = units.filter(c => c.jobs.length && c.triggers.length && c.roles.some(r => r.direction === 'outbound'));
        const states = independent.map(c => JSON.stringify(c.jobs[0].change.declaration));
        const results = independent.map(c => c.roles.find(r => r.direction === 'outbound').label);
        if (independent.length <= 1) return;
        if (new Set(states).size !== independent.length || new Set(results).size !== independent.length) return;
        const describe = c => c.name + ' · ' + c.files.map(f => f.filePath).join(', ');
        const others = units.filter(c => !independent.includes(c));
        proposals.push({ title: 'Split candidate', before: [group.name + ' · ' + units.map(describe).join(', ')],
            after: [...independent.map(describe), ...others.length ? ['Remaining · ' + others.map(describe).join(', ')] : []],
            reason: 'Separate entry points, state owners and results.', facts: independent.flatMap(c => c.facts) });
    }

    // Why this organ has these members: the project's rule or the inferred folders.
    function organEvidence(organ) {
        const { detail, members, roles } = organ;
        const assigned = new Set(organ.model.boundaries?.assignedMembers || []);
        const evidence = organ.group.projectDefined ? projectEvidence(organ, assigned) : folderEvidence(organ);
        for (const fn of members) if (assigned.has(fn.id)) {
            evidence.push(fact('Cell · ' + fn.name, fn.sourceLocation, 'function', 'Project rule'));
        }
        for (const file of detail.manifests) evidence.push(fact('Manifest', file, 'file'));
        for (const r of roles) if (r.direction || r.name === 'Owned state') evidence.push(...r.facts);
        return evidence;
    }

    function projectEvidence(organ, assigned) {
        const { model, group, detail } = organ;
        return [fact('Project boundary · ' + group.name, null, 'organ', 'Project rule'),
            ...detail.modules.map(m => fact(m.modulePath + ' · inferred in ' + model.boundaries?.inferredHomes[m.id],
                { moduleId: m.id }, 'module', assigned.has(m.id) ?
                    'Project rule' : 'Heuristic'))];
    }

    function folderEvidence({ group, detail }) {
        const filesByPath = new Map((detail.files || []).map(f => [f.filePath, f]));
        return (group.paths || []).flatMap(path => {
            const matchedFile = filesByPath.get(path);
            if (matchedFile) {
                return [fact(path, { filePath: matchedFile.filePath }, 'file', 'Source evidence')];
            }
            return detail.modules.filter(m => O.isPathInFolder(m.modulePath, path))
                .map(m => fact(path + ' → ' + m.modulePath, { moduleId: m.id }, 'module', 'Heuristic'));
        });
    }

    Object.assign(O, { atlasAnatomy });
})(window["MVOrganism"]);
