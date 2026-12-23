// The X-Ray counters. Each row has one counting key and any number of supporting sites. The view uses
// the same rows for the badge and expansion, even for filtered or partially parsed models.
(function (O) {
    'use strict';

    const { fact, symbol, targets, edgeFacts, messageFacts } = O;

    function observation(span, idx) {
        const res = span.resolution || {};
        const label = span.name || span.spanKey;
        const evidence = [fact(label + ' · ' + span.spanKey, null, 'span', 'Recorded observation')];
        const origin = (res.source || '').startsWith('project') ? 'Project rule' : 'Source code';
        if (res.status === 'mapped') evidence.push(fact(res.label || label, observedSite(res, idx), res.precision, origin));
        else evidence.push(fact('No unique source', null, 'unresolved', 'Recorded observation'));
        return evidence;
    }

    function observedSite(res, idx) {
        if (res.precision === 'module') return { moduleId: res.moduleId };
        if (res.precision === 'file') return { filePath: res.filePath || idx.filesById.get(res.fileId)?.filePath };
        return res.line && res.filePath ? res : idx.functionsById.get(res.functionId)?.sourceLocation;
    }

    // The order of this list is the order of the metrics.
    const COUNTERS = {
        mod: 'Modules', file: 'Files', fn: 'Functions', lines: 'Lines',
        entry: 'Entry points', organ: 'Production organs', external: 'External peers',
        mechanism: 'Mechanisms', unresolved: 'Unresolved boundaries',
        incoming: 'Inbound dependencies', outgoing: 'Outbound dependencies',
        contract: 'Boundary contracts', consumer: 'Event consumers',
        partial: 'Files with limited analysis'
    };

    const ALWAYS_UNKNOWN = ['Inbound dependencies', 'Outbound dependencies', 'Boundary contracts', 'Event consumers',
        'Entry points', 'External peers', 'Mechanisms', 'Unresolved boundaries'];

    function atlasCounts(model, groupId, visibility, recording) {
        const tally = countScope(model, groupId, visibility);
        countFiles(tally);
        countModules(tally);
        countEntryPoints(tally);
        countFunctions(tally);
        countOrgans(tally);
        countReviews(tally);
        const direct = countDirectCalls(tally);
        countVessels(tally, direct);
        countExchanges(tally);
        for (const bus of tally.anatomy.messageBuses || []) {
            countDeliveries(tally, bus);
            countMessageSites(tally, bus);
        }
        countJoints(tally);
        const run = countRecordedEvents(tally, recording);
        return metricRows(tally, run);
    }

    /** @returns {any} the tally that every count step reads and adds to */
    function countScope(model, groupId, visibility) {
        const idx = O.indexModel(model);
        const anatomy = model.anatomy || {}, groups = anatomy.organGroups || [];
        const owner = O.organOwners(groups);
        const keyFor = id => owner.has(id) ? id : idx.functionsById.get(id)?.moduleId || id;
        const inScope = id => !groupId || owner.get(keyFor(id))?.id === groupId;
        const buckets = new Map();
        const counters = {};
        for (const [name, label] of Object.entries(COUNTERS)) counters[name] = counter(buckets, label);
        return { model, idx, anatomy, groups, groupId, visibility, owner, keyFor, inScope, buckets,
            at: O.memberAt(idx), ...visibilityTests(idx, visibility), ...counters,
            production: new Set(), unknownLines: false };
    }

    function visibilityTests(idx, visibility) {
        const shown = id => !visibility || !!visibility.moduleActive[id];
        const fileShown = file => shown(file.moduleId) && O.focusAllowsFile(visibility?.focus, file);
        const fnShown = fn => shown(fn.moduleId) && O.focusAllowsFunction(visibility?.focus, fn);
        const pointShown = ep => {
            const fn = idx.functionsById.get(ep.functionId);
            const file = idx.filesById.get(ep.fileId);
            if (fn) return fnShown(fn);
            return file ? fileShown(file) : shown(ep.moduleId);
        };
        return { shown, fileShown, fnShown, pointShown };
    }

    function counter(buckets, label) {
        const rows = new Map();
        buckets.set(label, rows);
        return (id, title, visible, facts, weight = 1) => {
            const row = rows.get(id) || { id, title, visible: false, facts: [], weight };
            row.visible ||= visible;
            row.facts.push(...facts);
            rows.set(id, row);
        };
    }

    function countFiles(tally) {
        const { idx, owner, inScope } = tally;
        for (const f of idx.filesById.values()) {
            const moved = (idx.functionsByFile.get(f.id) || []).filter(fn => owner.has(fn.id));
            if (inScope(f.moduleId) || moved.some(fn => inScope(fn.id))) countFile(tally, f, moved);
        }
    }

    function countFile(tally, f, moved) {
        const visible = tally.fileShown(f), facts = [fact(f.filePath, f, 'file')];
        tally.file(f.id, f.filePath, visible, facts);
        if (f.isProduction !== false) tally.production.add(f.moduleId);
        const loc = scopedLines(tally, f, moved);
        if (loc === null) tally.unknownLines = true;
        tally.lines(f.id, f.filePath + ' · ' + (loc ?? 'unknown'), visible, facts, loc ?? 0);
        if (!f.isParsed || f.precision !== 'filesAndFunctions') tally.partial(f.id, f.filePath + ' · file only', visible, facts);
    }

    // A shared source path appears in both lists. Transfer only covered lines,
    // taking a union for overlapping declarations. Null when the count is unknown.
    function scopedLines({ groupId, inScope }, f, moved) {
        const loc = Number.isFinite(f.loc) ? f.loc : null;
        if (!groupId || !moved.length) return loc;
        const allocated = new Map();
        for (const fn of moved) {
            const source = fn.sourceLocation;
            if (!source?.line || !source.endLine || loc === null) return null;
            for (let i = source.line; i <= Math.min(source.endLine, f.loc); ++i) allocated.set(i, fn.id);
        }
        return (inScope(f.moduleId) ? loc - allocated.size : 0) +
            Array.from(allocated.values()).filter(inScope).length;
    }

    function countModules(tally) {
        const { idx, owner, inScope, shown, mod, unresolved } = tally;
        for (const m of idx.modulesById.values()) {
            if (!inScope(m.id)) continue;
            const facts = [fact(m.modulePath, { moduleId: m.id }, 'module')];
            mod(m.id, m.modulePath, shown(m.id), facts);
            if (!owner.has(m.id)) unresolved(m.id, m.modulePath + ' · missing home', shown(m.id), facts);
        }
    }

    function countEntryPoints({ idx, inScope, at, entry, pointShown }) {
        for (const ep of idx.entryPointsById.values()) {
            if (inScope(at(ep))) entry(ep.id, ep.name + ' · ' + ep.filePath, pointShown(ep), [fact(ep.name, ep)]);
        }
    }

    function countFunctions(tally) {
        const { idx, inScope, fn, fnShown } = tally;
        for (const f of idx.functionsById.values()) {
            if (!inScope(f.id)) continue;
            fn(f.id, (f.qualifiedName || f.name) + ' · ' + f.filePath, fnShown(f), [symbol(f)]);
            for (const call of f.directCalls || []) countUnresolvedCall(tally, f, call);
        }
    }

    function countUnresolvedCall({ idx, unresolved, fnShown }, f, call) {
        if (call.functionId || /\.(?:Publish|Subscribe|Request)\(/.test(call.expression)) return;
        unresolved(JSON.stringify([f.id, call.source.line]), call.expression, fnShown(f),
            [fact(call.expression, call.source), ...targets(idx, call.expression, null, call.candidateIds)]);
    }

    function countOrgans(tally) {
        const { idx, groups, groupId, production, shown, organ, unresolved } = tally;
        for (const g of groups) {
            if (groupId && g.id !== groupId) continue;
            const facts = g.moduleIds.map(id => fact(idx.modulesById.get(id)?.modulePath || id, { moduleId: id }, 'module'));
            const prod = g.moduleIds.filter(id => production.has(id));
            if (prod.length) organ(g.id, g.name, prod.some(shown), facts);
            if (isFolderSuggestion(g)) unresolved(g.id, g.name + ' · folder suggestion', g.moduleIds.some(shown), facts);
        }
    }

    function isFolderSuggestion(g) {
        return !g.projectDefined && !g.evidence?.entryPointIds?.length && !g.evidence?.manifestPaths?.length;
    }

    function countReviews({ model, groupId, unresolved }) {
        for (const review of model.boundaries?.reviews || []) {
            const rule = model.boundaries.document.rules.find(item => item.id === review.ruleId);
            if (groupId && rule?.target !== groupId) continue;
            unresolved(JSON.stringify([review.ruleId, review.reference]), review.reference + ' · needs review', true,
                [fact('Unresolved project reference', null, 'unresolved', 'Project rule')]);
        }
    }

    // Counts a dependency between two organs. False when the ends share one.
    function dependency(tally, [a, b], visible, facts) {
        const { owner, keyFor, inScope, outgoing, incoming } = tally;
        const from = owner.get(keyFor(a)), to = owner.get(keyFor(b));
        if (!from || !to || from.id === to.id) return false;
        if (inScope(a)) outgoing(to.id, to.name, visible, facts);
        if (inScope(b)) incoming(from.id, from.name, visible, facts);
        return true;
    }

    // The channel scanner samples operations by name. A resolved call retains every
    // occurrence, even when the aggregate shows the same method only once.
    function countDirectCalls(tally) {
        const direct = new Set();
        for (const source of tally.idx.functionsById.values()) {
            for (const call of source.directCalls || []) countDirectCall(tally, source, call, direct);
        }
        return direct;
    }

    function countDirectCall(tally, source, call, direct) {
        const { idx, owner, keyFor, inScope, fnShown, contract, mechanism } = tally;
        const target = idx.functionsById.get(call.functionId);
        if (!target || (!inScope(source.id) && !inScope(target.id))) return;
        const visible = fnShown(source) && fnShown(target);
        const facts = [symbol(source), fact(call.expression, call.source), symbol(target)];
        if (!dependency(tally, [source.id, target.id], visible, facts)) return;
        const key = JSON.stringify([owner.get(keyFor(source.id)).id, target.id]);
        direct.add(JSON.stringify([source.moduleId, target.moduleId, call.source.filePath, call.source.line]));
        contract(key, 'Call · ' + target.qualifiedName, visible, facts);
        mechanism('inProcess', O.protocolStyle('inProcess').label, visible, facts);
    }

    function countVessels(tally, direct) {
        const channels = O.anatomyChannelMap(tally.model);
        for (const v of tally.idx.vesselsById.values()) countVessel(tally, v, channels, direct);
    }

    function countVessel(tally, v, channels, direct) {
        const { model, idx, owner, inScope, visibility, mechanism, contract } = tally;
        const a = v.sourceModuleId, b = v.targetModuleId;
        if (!inScope(a) && !inScope(b)) return;
        const visible = !visibility || !!visibility.vesselActive[v.id];
        const info = O.classifyChannelInfo(v, O.resolveVesselChannel(v, model, channels));
        const facts = edgeFacts(v, idx, info.elements);
        const crossing = dependency(tally, [a, b], visible, facts);
        if (info.isStaticImport) return;
        mechanism(info.protocol, info.badgeLabel, visible, facts);
        for (const el of info.elements) {
            if (!crossing || ['import', 'typeRef'].includes(el.kind)) continue;
            if (direct.has(JSON.stringify([a, b, el.sourceFilePath, el.line]))) continue;
            const key = JSON.stringify([owner.get(a).id, owner.get(b).id, info.protocol, el.name]);
            contract(key, info.badgeLabel + ' · ' + el.name, visible, [fact(el.name, el), ...facts]);
        }
    }

    function countExchanges(tally) {
        for (const ex of tally.anatomy.externalExchanges || []) countExternalExchange(tally, ex);
    }

    function countExternalExchange(tally, ex) {
        const { idx, anatomy, inScope, visibility, external, mechanism, contract } = tally;
        if (!ex.connectedModuleIds.some(inScope)) return;
        const visible = !visibility || !!visibility.exchangeActive[ex.id];
        const facts = edgeFacts(ex, idx);
        external(JSON.stringify([ex.peerKind, ex.peerName]), ex.peerName, visible, facts);
        if (ex.transport === 'messageBus' && anatomy.messageBuses?.length) return;
        if (ex.transport) mechanism(ex.transport, O.protocolStyle(ex.transport).label, visible, facts);
        if (ex.dataFormat && !/unknown|unspecified/i.test(ex.dataFormat)) {
            contract(ex.id, ex.peerName + ' · ' + ex.dataFormat, visible, facts);
        }
    }

    const messageSiteKey = (id, fileId, line) => JSON.stringify([id, fileId, line]);

    function deliveryEnds(topics, d) {
        const topic = topics.get(d.subjectId), sub = topics.get(d.subscriptionId || d.subjectId);
        const pub = topic?.publishers.find(p => p.fileId === d.sourceFileId && p.line === d.sourceLine);
        const site = sub?.subscribers.find(s => s.fileId === d.targetFileId && s.line === d.targetLine);
        return pub && site ? { topic, sub, pub, site } : null;
    }

    function countDeliveries(tally, bus) {
        const topics = new Map(bus.subjects.map(t => [t.id, t]));
        for (const d of bus.deliveries || []) {
            const ends = deliveryEnds(topics, d);
            if (ends) countDelivery(tally, bus, ends);
        }
    }

    function countDelivery(tally, bus, { topic, sub, pub, site }) {
        const { idx, owner, keyFor, at, inScope, pointShown, consumer } = tally;
        const a = keyFor(at(pub)), b = keyFor(at(site));
        if (!inScope(a) && !inScope(b)) return;
        const visible = pointShown(pub) && pointShown(site);
        const facts = [...messageFacts(pub, topic, idx), ...messageFacts(site, sub, idx)];
        dependency(tally, [a, b], visible, facts);
        const who = site.code?.handlerId || messageSiteKey(sub.id, site.fileId, site.line);
        consumer(JSON.stringify([bus.id, topic.id, who]), topic.subject + ' → ' +
            (owner.get(b)?.name || b) + ' · ' + (site.code?.callback || site.filePath + ':' + site.line), visible, facts);
    }

    // The publisher and subscriber sites that a delivery in scope joins.
    function matchedSites(tally, bus) {
        const { keyFor, at, inScope } = tally;
        const topics = new Map(bus.subjects.map(t => [t.id, t]));
        const matched = new Set();
        for (const d of bus.deliveries || []) {
            const ends = deliveryEnds(topics, d);
            if (!ends) continue;
            const a = keyFor(at(ends.pub)), b = keyFor(at(ends.site));
            if (!inScope(a) && !inScope(b)) continue;
            matched.add(messageSiteKey(ends.topic.id, ends.pub.fileId, ends.pub.line));
            matched.add(messageSiteKey(ends.sub.id, ends.site.fileId, ends.site.line));
        }
        return matched;
    }

    function countMessageSites(tally, bus) {
        const matched = matchedSites(tally, bus);
        for (const t of bus.subjects) {
            for (const site of [...t.publishers, ...t.subscribers]) {
                if (tally.inScope(tally.at(site))) countMessageSite(tally, bus, { t, site, matched });
            }
        }
    }

    function countMessageSite(tally, bus, { t, site, matched }) {
        const { idx, pointShown, mechanism, contract, unresolved } = tally;
        const facts = messageFacts(site, t, idx);
        const visible = pointShown(site), id = messageSiteKey(t.id, site.fileId, site.line);
        mechanism(bus.id, bus.displayName, visible, facts);
        contract(JSON.stringify([bus.id, t.id]), bus.displayName + ' · ' + t.subject, visible, facts);
        if (!matched.has(id)) unresolved(id, t.subject + (site.role === 'subscribe' ?
            ' · unknown publisher' : ' · unknown subscriber'), visible, facts);
        if (site.role === 'subscribe' && !site.code?.handlerId) {
            unresolved('callback:' + id, t.subject + ' · unresolved handler', visible, facts);
        }
    }

    // Count a named joint once, retaining the definition and every endpoint
    // even when several routes use the same declaration.
    function countJoints({ model, idx, groupId, pointShown, contract }) {
        for (const joint of O.systemIndex(model, idx).rows) {
            if (joint.layer !== 'contracts' || !joint.decl) continue;
            const participants = joint.points.filter(p => p.role !== 'References');
            const local = participants.filter(p => !groupId || p.home?.id === groupId);
            if (!local.length) continue;
            contract(joint.id, joint.mechanism + ' · ' + joint.label, local.some(p => pointShown(p)),
                participants.map(p => fact([p.home?.name, p.role, p.label].filter(Boolean).join(' · '), p.source)));
        }
    }

    function countRecordedEvents(tally, recording) {
        const observed = counter(tally.buckets, 'Recorded message events');
        const run = { bound: recording && recording.snapshotId === tally.model.snapshotId, unmapped: false };
        if (!run.bound) return run;
        for (const span of recording.spans || []) countSpanEvents(tally, span, { run, observed });
        return run;
    }

    function countSpanEvents(tally, span, { run, observed }) {
        const res = span.resolution || {};
        for (const [i, event] of (span.events || []).entries()) {
            if (!['messageSend', 'messageReceive'].includes(event.kind)) continue;
            if (!res.moduleId) run.unmapped = true;
            if (tally.inScope(res.functionId || res.moduleId)) observed(JSON.stringify([span.spanKey, i]),
                event.kind + ' · ' + (event.destination || span.name) + ' · ' + event.offsetMs + ' ms',
                tally.pointShown(res), observation(span, tally.idx));
        }
    }

    function metricRows(tally, run) {
        const metrics = [];
        for (const [name, items] of tally.buckets) {
            const rows = Array.from(items.values());
            const total = rows.reduce((n, r) => n + r.weight, 0);
            const visible = rows.reduce((n, r) => n + (r.visible ? r.weight : 0), 0);
            metrics.push({ name, total, visible, rows, unknown: isUnknown(tally, run, name), filtered: !!tally.visibility });
        }
        return metrics;
    }

    // Whether a total is a lower bound and not the whole answer.
    function isUnknown(tally, run, name) {
        switch (name) {
        case 'Lines': return tally.unknownLines;
        case 'Functions': return tally.buckets.get('Files with limited analysis').size > 0;
        case 'Production organs': return !tally.anatomy.organGroups;
        case 'Recorded message events': return !run.bound || Boolean(tally.groupId && run.unmapped);
        default: return ALWAYS_UNKNOWN.includes(name);
        }
    }

    Object.assign(O, { observation, atlasCounts });
})(window["MVOrganism"]);
