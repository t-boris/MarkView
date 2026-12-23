// Source-backed facts for X-Ray. Source identity never depends on a displayed name or a role.
(function (O) {
    'use strict';

    function unique(items, key = item => item.id) {
        return Array.from(new Map(items.map(item => [key(item), item])).values());
    }

    const siteKey = site => site.filePath + ':' + site.line;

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
        const result = evidenceFacts(item.evidence || []);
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

    function evidenceFacts(evidence) {
        const result = [];
        for (const ev of evidence) {
            result.push(fact(ev.snippet || 'Source site', ev, ev.line ? 'line' : 'file',
                ev.confidence === 'inferred' ? 'Heuristic' : 'Source code'));
            if (ev.targetFilePath) result.push(fact('Target file', { filePath: ev.targetFilePath }, 'file'));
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
        if (code.projection) facts.push(...projectionFacts(code.projection));
        return facts;
    }

    function projectionFacts(projection) {
        return [fact(projection.type, projection.declaration),
            ...projection.fields.map(field => fact(field.name + ' · ' + field.type, field.source))];
    }

    // The other end of one recorded delivery as seen from `site`, or nothing when
    // the delivery belongs to another site.
    function deliveryPeer(bus, topic, site, delivery) {
        return site.role === 'subscribe' ? publisherOf(bus, topic, site, delivery)
            : subscriberOf(bus, topic, site, delivery);
    }

    function publisherOf(bus, topic, site, d) {
        if ((d.subscriptionId || d.subjectId) !== topic.id ||
            d.targetFileId !== site.fileId || d.targetLine !== site.line) return null;
        const peer = bus.subjects.find(t => t.id === d.subjectId);
        const other = peer?.publishers.find(p => p.fileId === d.sourceFileId && p.line === d.sourceLine);
        return other ? { peer, other } : null;
    }

    function subscriberOf(bus, topic, site, d) {
        if (d.subjectId !== topic.id || d.sourceFileId !== site.fileId || d.sourceLine !== site.line) return null;
        const peer = bus.subjects.find(t => t.id === (d.subscriptionId || d.subjectId));
        const other = peer?.subscribers.find(s => s.fileId === d.targetFileId && s.line === d.targetLine);
        return other ? { peer, other } : null;
    }

    function messageEvidence(bus, topic, site, idx) {
        const facts = messageFacts(site, topic, idx);
        let found = false;
        for (const d of bus.deliveries || []) {
            const match = deliveryPeer(bus, topic, site, d);
            if (!match) continue;
            found = true;
            facts.push(fact('Possible ' + (match.peer.id === topic.id ? 'exact' : 'pattern') + ' subject match', null, 'inference', 'Heuristic'),
                ...messageFacts(match.other, match.peer, idx));
        }
        if (!found) facts.push(fact('No known ' + (site.role === 'subscribe' ? 'publisher' : 'subscriber') + ' in scope', null, 'unresolved'));
        return facts;
    }

    function routeFacts(route, idx, sample) {
        const facts = messageEvidence(route.bus, route.subject, route.sender, idx);
        for (const receiver of route.receivers) {
            for (const call of receiver.calls) facts.push(...receiverCallFacts(call, idx));
        }
        if (sample) {
            facts.push(fact(sample.input, null, 'supplied', 'Simulation input'));
            if (route.receivers.length) facts.push(fact('Delivery assumed', null, 'assumption', 'Simulation input'));
        }
        return facts;
    }

    function receiverCallFacts({ call, outputs }, idx) {
        const facts = [fact(call.expression, call.source), ...targets(idx, call.expression, call.functionId, call.candidateIds)];
        for (const { topic, publication } of outputs) facts.push(...messageFacts(publication, topic, idx));
        return facts;
    }

    Object.assign(O, { unique, siteKey, fact, symbol, targets, edgeFacts, messageFacts, messageEvidence, routeFacts });
})(window["MVOrganism"]);
