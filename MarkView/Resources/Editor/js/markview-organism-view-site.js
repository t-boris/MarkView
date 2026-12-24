// Code Organism view: sites and atlas facts.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.renderSite = renderSite;
    V.cellSystems = cellSystems;
    V.systemParticipation = systemParticipation;
    V.factButton = factButton;
    V.deferredSection = deferredSection;
    V.evidenceRows = evidenceRows;
    V.whyHere = whyHere;

    const note = V.appendNote;

    function renderSite(entry, snapId) {
        V.inspectorBody.append(siteCard(entry, snapId));
        appendSiteEvidence(entry, snapId);
        if (entry.actions || entry.resource) {
            whyHere(entry.points.map(p => M.fact(p.role + ' · ' + p.label, p.source)));
            return;
        }
        appendSiteSources(entry, snapId);
    }

    // The hero card of one site. The way back to the previous site goes to the inspector above it.
    function siteCard(entry, snapId) {
        const { layer, label, mechanism } = entry;
        const card = V.mkEl('div', 'organism-hero-card organism-system-card');
        appendBackButton(entry);
        card.dataset.selectedSite = layer;
        card.dataset.mechanism = mechanism;
        card.append(V.mkEl('span', 'organism-kind-pill', V.layerNames[layer] + ' · ' + mechanism),
            V.mkEl('h4', '', label));
        appendScopeNotes(card, entry);
        appendDeclarationNotes(card, entry);
        appendPeerNotes(card, entry);
        if (entry.send || entry.receive) appendCrossingNotes(card, entry);
        if (entry.bus) appendBusEvidence(card, entry, snapId);
        return card;
    }

    function appendBackButton(entry) {
        const previous = V.participation().byId.get(entry.back?.at(-1));
        if (previous) V.inspectorBody.append(V.mkButton('← Back to ' + previous.label, () =>
            V.showSite({ ...previous, back: entry.back.slice(0, -1) }), 'arch-btn organism-path-back'));
    }

    function appendScopeNotes(card, entry) {
        const { layer } = entry;
        const structural = layer === 'foundation' || layer === 'contracts';
        note(card, structural ? 'Static dependency · potential impact of an edit' : 'Explore from source · possible operation');
        if (!structural) card.append(V.exploreButton(V.startAt(entry)));
        if (entry.reason) note(card, entry.reason);
        if (!V.overlays.has(layer)) note(card, 'Overlay hidden · select ' + V.layerNames[layer] + ' to restore this site.');
        if (entry.gap) note(card, entry.gap);
    }

    function appendDeclarationNotes(card, { decl, points, send }) {
        if (decl && !points.some(p => p.role === 'Produces')) note(card, 'Producer unknown.');
        if (decl && !points.some(p => p.role === 'Consumes')) note(card, 'Consumer unknown.');
        if (send?.inputType) note(card, 'Declared input · ' + send.inputType);
    }

    function appendPeerNotes(card, entry) {
        const { layer, send, receive, bus } = entry;
        if (layer === 'transport' && !send && !receive && !bus && !entry.caller) note(card, 'No remote peer resolved at this site.');
        if (entry.peer && !entry.boundary) note(card, 'External or unresolved peer · ' + entry.peer);
    }

    function appendCrossingNotes(card, entry) {
        const { mechanism, send, receive, points } = entry;
        appendBoundaryNote(card, entry);
        card.append(V.factRow('Request', send?.request || receive?.request || 'Wire format unknown'),
            V.factRow('Response', responseSummary(entry)));
        if (send && receive) note(card, 'Candidate match by ' + mechanism + ' operation and destination.');
        appendHandlerNotes(card, receive, points);
    }

    function appendBoundaryNote(card, { mechanism, send, receive }) {
        if (mechanism === 'IPC') note(card, 'Process boundary · pipe, socket or process channel. Peer process identity unknown.');
        if (mechanism === 'Queue') note(card, 'Queue boundary · producer → destination → eligible consumer. Routing rule unknown.');
        if (mechanism === 'Bridge') note(card, 'Runtime boundary · sender → named handler');
        if (mechanism === 'gRPC') note(card, receive?.pattern || send?.pattern || 'RPC pattern unknown');
    }

    function responseSummary({ receive, reply }) {
        return receive?.response || (reply?.length ? 'Response operations below' : 'Return path and format unknown');
    }

    function appendHandlerNotes(card, receive, points) {
        if (receive?.handler && !points.some(p => p.role === 'Handler')) note(card, 'Unresolved handler · ' + receive.handler);
        if (receive && !receive.handler && !receive.inlineHandler && receive.direction !== 'interface') {
            note(card, 'Receiving operation found. Handler implementation unknown.');
        }
    }

    function appendBusEvidence(card, entry, snapId) {
        const { bus, subject, sender, site } = entry;
        appendPublicationNotes(card, entry);
        if (site) appendDeliveryNotes(card, entry);
        note(card, 'Receipt unknown. A topic match cannot identify a delivered message.');
        const topic = V.mkButton('Topic · ' + subject.subject, () => V.inspectMember(null, 'messageSubject',
            { ...subject, busId: bus.id, busName: bus.displayName }), 'arch-btn');
        topic.dataset.systemTopic = subject.subject;
        card.append(topic);
        if (sender) card.append(V.mkButton('Follow a message', () => V.openMessageRoute(bus, subject, sender), 'arch-btn'));
        if (sender?.code?.projection) appendProjectedInput(card, sender.code, snapId);
    }

    function appendPublicationNotes(card, { subject, sender, listener }) {
        if (sender) note(card, (sender.code?.subjectExpression || 'Topic') + ' → ' + subject.subject);
        if (listener) note(card, M.matchReason(subject, listener));
        if (sender) note(card, 'Wire expression · ' + (sender.code?.payload || 'unknown') +
            (sender.role === 'request' ? ' · reply path unknown' : ' · one-way publication'));
    }

    function appendDeliveryNotes(card, { bus, site, points }) {
        note(card, M.deliveryRule(bus, site));
        if (!points.some(p => p.role === 'Handler')) note(card, 'Handler unresolved · ' + (site.code?.callback || 'unknown'));
    }

    function appendProjectedInput(card, code, snapId) {
        const input = code.projection;
        note(card, 'Input · ' + input.type + ' → ' + code.payload + ' · UTF-8 bytes of ' + input.sentField);
        card.append(factButton(M.fact(input.type, input.declaration), snapId));
        for (const field of input.fields) card.append(factButton(M.fact(field.name +
            (field.name === input.sentField ? ' · used' : ' · omitted'), field.source), snapId));
    }

    function appendSiteEvidence(entry, snapId) {
        const { layer } = entry;
        if (entry.boundary) V.renderExchange(entry, snapId);
        if (entry.check) appendCheckEvidence(entry, snapId);
        if (layer === 'transport' && entry.exchanges?.length) appendExternalPorts(entry.exchanges, snapId);
        if (layer === 'control') V.renderControl(entry, snapId);
        if (entry.resource) V.renderStateResource(entry, snapId);
    }

    function appendCheckEvidence(entry, snapId) {
        V.checkEvidence(V.inspectorBody, entry, snapId, V.reachedChecks());
        if (entry.protects.length) V.systemRows('Protected operations', entry.protects);
        else V.inspectorBody.append(factButton(M.fact('Local body · ' + entry.label, entry.check.entry), snapId));
    }

    function appendExternalPorts(ports, snapId) {
        V.systemRows('External ports', ports);
        for (const port of ports) if (port.boundary.direction === 'inbound') V.portChecks(port, snapId);
    }

    // Linked sites, source operations, declared members, returns and replies, then why they are here.
    function appendSiteSources(entry, snapId) {
        for (const linked of new Set(linkedSites(entry).filter(Boolean))) {
            V.inspectorBody.append(V.siteRow(linked));
        }
        if (entry.caller) V.inspectorBody.append(factButton(M.symbol(entry.caller), snapId));
        const facts = appendEndpoints(entry, snapId);
        appendMemberFacts(entry, snapId, facts);
        for (const loc of entry.returns || []) V.inspectorBody.append(factButton(M.fact('Return', loc), snapId));
        appendReplyFacts(entry, snapId, facts);
        whyHere(facts);
    }

    function linkedSites(entry) {
        return [entry.contract, entry.route, ...entry.routes || [], ...entry.joints || []];
    }

    function appendEndpoints(entry, snapId) {
        const { layer, points } = entry;
        const structural = layer === 'foundation' || layer === 'contracts';
        const endpoints = V.mkSection(structural ? 'Definition and uses' : 'Operations and ports', points.length, true);
        const facts = [];
        const seenPeers = new Set(linkedSites(entry));
        for (const p of points) {
            const citation = M.fact(p.role + ' · ' + p.home?.name + ' · ' + p.label, p.source);
            facts.push(citation);
            const action = factButton(citation, snapId);
            action.dataset.systemPoint = p.role;
            endpoints.body.append(action);
            appendPeerRows(endpoints.body, p, layer, seenPeers);
        }
        V.inspectorBody.append(endpoints.details);
        return facts;
    }

    // Sites of other layers at the same source position, each listed once.
    function appendPeerRows(body, point, layer, seenPeers) {
        const peers = V.participation().bySite.get(M.siteKey(point.source)) || [];
        for (const peer of peers) if (peer.entry.layer !== layer && !seenPeers.has(peer.entry)) {
            seenPeers.add(peer.entry);
            body.append(V.siteRow(peer.entry, peer.point));
        }
    }

    function appendMemberFacts(entry, snapId, facts) {
        for (const m of entry.decl?.members || []) {
            const field = M.fact(m.role, m.source);
            facts.push(field);
            V.inspectorBody.append(factButton(field, snapId));
        }
    }

    function appendReplyFacts(entry, snapId, facts) {
        for (const reply of entry.reply || []) {
            const response = M.fact('Response · ' + reply.operation, reply.source);
            const action = factButton(response, snapId);
            action.dataset.systemPoint = 'Response';
            facts.push(response);
            V.inspectorBody.append(action);
        }
    }

    function cellSystems(cell) {
        const index = V.participation();
        const layers = new Set();
        for (const role of cell.roles) {
            for (const { entry } of index.bySite.get(M.siteKey(role.site)) || []) layers.add(entry.layer);
        }
        return Array.from(layers);
    }

    function systemParticipation(detail, cell = null) {
        const index = V.participation();
        const keys = roleSiteKeys(cell ? [cell] : detail.cells);
        const entries = new Map();
        for (const key of keys) for (const { entry } of index.bySite.get(key) || []) {
            entries.set(entry.id, entry);
        }
        if (entries.size) V.systemRows('Participating operations', Array.from(entries.values()), !!V.overlays.size);
        if (cell) appendLocalTypes(index.locals, keys);
    }

    function roleSiteKeys(units) {
        const keys = new Set();
        for (const unit of units) {
            for (const role of unit.roles) keys.add(M.siteKey(role.site));
        }
        return keys;
    }

    function appendLocalTypes(locals, keys) {
        for (const local of locals) {
            if (!local.points.some(p => keys.has(M.siteKey(p.source)))) continue;
            const section = V.mkSection('Local type · ' + local.decl.name, local.decl.kind, true);
            for (const p of local.points) section.body.append(factButton(M.fact(p.role, p.source), V.currentSnapshotId()));
            for (const field of local.decl.members) section.body.append(factButton(M.fact(field.role, field.source), V.currentSnapshotId()));
            V.inspectorBody.append(section.details);
        }
    }

    // Keep the scene selection while the reader follows a source citation. The source
    // bridge will resolve the path against the same snapshot, including captured edits.
    function factButton(site, snapId) {
        const where = factAddress(site);
        const open = factOpener(site, snapId);
        const row = open ? V.mkButton('', open, 'organism-evidence-action') : V.mkEl('div', 'organism-evidence-action');
        row.dataset.precision = site.precision;
        if (where) row.dataset.atlasSource = where;
        row.append(V.mkEl('span', 'organism-hit-sub', site.origin + ' · ' + site.precision),
            V.mkEl('strong', '', site.label || site.precision));
        if (where) row.append(V.mkEl('span', 'arch-path', where + ' ↗'));
        return row;
    }

    function factAddress(site) {
        if (!site.filePath) return '';
        if (!site.line) return site.filePath;
        return site.filePath + ':' + site.line + (site.endLine > site.line ? '–' + site.endLine : '');
    }

    function factOpener(site, snapId) {
        if (site.filePath) return () => V.openSource(site.filePath, site.line, site.endLine, snapId);
        const module = site.moduleId && V.visibleIdx.modulesById.get(site.moduleId);
        return module ? () => V.inspectMember(V.selection?.organId || V.cutawayId, 'module', module) : null;
    }

    function deferredSection(title, badge, fill) {
        const section = V.mkSection(title, badge, false);
        section.details.addEventListener('toggle', function load() {
            if (!section.details.open) return;
            section.details.removeEventListener('toggle', load);
            fill(section.body);
        });
        return section.details;
    }

    function evidenceRows(parent, facts, snapId) {
        const seen = new Set();
        for (const site of facts) {
            const key = JSON.stringify(site);
            if (seen.has(key)) continue;
            seen.add(key);
            parent.append(factButton(site, snapId));
        }
        if (!seen.size) parent.append(V.mkEl('p', 'arch-muted', 'Unknown · no source sites in this snapshot.'));
    }

    function whyHere(facts, parent = V.inspectorBody) {
        const snapId = V.currentSnapshotId();
        const section = deferredSection('Why here?', '', body => evidenceRows(body, facts, snapId));
        section.dataset.atlasWhy = '';
        parent.append(section);
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
