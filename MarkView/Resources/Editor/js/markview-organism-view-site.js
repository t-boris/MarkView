// Code Organism view: sites, message routes and atlas facts.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.renderSite = renderSite;
    V.cellSystems = cellSystems;
    V.systemParticipation = systemParticipation;
    V.renderMessageLinks = renderMessageLinks;
    V.renderMessageRoute = renderMessageRoute;
    V.factButton = factButton;
    V.deferredSection = deferredSection;
    V.evidenceRows = evidenceRows;
    V.whyHere = whyHere;

    function renderSite(entry, snapId) {
        const { layer, label, points, mechanism, send, receive, bus, subject, sender, site } = entry;
        const structural = layer === 'foundation' || layer === 'contracts';
        const card = V.mkEl('div', 'organism-hero-card organism-system-card');
        const previous = V.participation().byId.get(entry.back?.at(-1));
        if (previous) V.inspectorBody.append(V.mkButton('← Back to ' + previous.label, () =>
            V.showSite({ ...previous, back: entry.back.slice(0, -1) }), 'arch-btn organism-path-back'));
        card.dataset.selectedSite = layer;
        card.dataset.mechanism = mechanism;
        card.append(V.mkEl('span', 'organism-kind-pill', V.layerNames[layer] + ' · ' + mechanism),
            V.mkEl('h4', '', label));
        const note = text => card.append(V.mkEl('p', 'organism-hero-summary', text));
        note(structural ? 'Static dependency · potential impact of an edit' : 'Explore from source · possible operation');
        if (!structural) card.append(V.exploreButton(V.startAt(entry)));
        if (entry.reason) note(entry.reason);
        if (!V.overlays.has(layer)) note('Overlay hidden · select ' + V.layerNames[layer] + ' to restore this site.');
        if (entry.gap) note(entry.gap);
        if (entry.decl && !points.some(p => p.role === 'Produces')) note('Producer unknown.');
        if (entry.decl && !points.some(p => p.role === 'Consumes')) note('Consumer unknown.');
        if (send?.inputType) note('Declared input · ' + send.inputType);
        if (layer === 'transport' && !send && !receive && !bus && !entry.caller) note('No remote peer resolved at this site.');
        if (entry.peer && !entry.boundary) note('External or unresolved peer · ' + entry.peer);
        if (send || receive) {
            if (mechanism === 'IPC') note('Process boundary · pipe, socket or process channel. Peer process identity unknown.');
            if (mechanism === 'Queue') note('Queue boundary · producer → destination → eligible consumer. Routing rule unknown.');
            if (mechanism === 'Bridge') note('Runtime boundary · sender → named handler');
            if (mechanism === 'gRPC') note(receive?.pattern || send?.pattern || 'RPC pattern unknown');
            card.append(V.factRow('Request', send?.request || receive?.request || 'Wire format unknown'),
                V.factRow('Response', receive?.response || (entry.reply?.length ? 'Response operations below' : 'Return path and format unknown')));
            if (send && receive) note('Candidate match by ' + mechanism + ' operation and destination.');
            if (receive?.handler && !points.some(p => p.role === 'Handler')) note('Unresolved handler · ' + receive.handler);
            if (receive && !receive.handler && !receive.inlineHandler && receive.direction !== 'interface') {
                note('Receiving operation found. Handler implementation unknown.');
            }
        }
        if (bus) {
            if (sender) note((sender.code?.subjectExpression || 'Topic') + ' → ' + subject.subject);
            if (entry.listener) note(M.matchReason(subject, entry.listener));
            if (sender) note('Wire expression · ' + (sender.code?.payload || 'unknown') +
                (sender.role === 'request' ? ' · reply path unknown' : ' · one-way publication'));
            if (site) {
                note(M.deliveryRule(bus, site));
                if (!points.some(p => p.role === 'Handler')) note('Handler unresolved · ' + (site.code?.callback || 'unknown'));
            }
            note('Receipt unknown. A topic match cannot identify a delivered message.');
            const topic = V.mkButton('Topic · ' + subject.subject, () => V.inspectMember(null, 'messageSubject',
                { ...subject, busId: bus.id, busName: bus.displayName }), 'arch-btn');
            topic.dataset.systemTopic = subject.subject;
            card.append(topic);
            if (sender) card.append(V.mkButton('Follow a message', () => openMessageRoute(bus, subject, sender), 'arch-btn'));
            if (sender?.code?.projection) {
                const input = sender.code.projection;
                note('Input · ' + input.type + ' → ' + sender.code.payload + ' · UTF-8 bytes of ' + input.sentField);
                card.append(factButton(M.fact(input.type, input.declaration), snapId));
                for (const field of input.fields) card.append(factButton(M.fact(field.name +
                    (field.name === input.sentField ? ' · used' : ' · omitted'), field.source), snapId));
            }
        }
        V.inspectorBody.append(card);
        if (entry.boundary) V.renderExchange(entry, snapId);
        if (entry.check) {
            V.checkEvidence(V.inspectorBody, entry, snapId, V.reachedChecks());
            if (entry.protects.length) V.systemRows('Protected operations', entry.protects);
            else V.inspectorBody.append(factButton(M.fact('Local body · ' + entry.label, entry.check.entry), snapId));
        }
        if (layer === 'transport' && entry.exchanges?.length) {
            V.systemRows('External ports', entry.exchanges);
            for (const port of entry.exchanges) if (port.boundary.direction === 'inbound') V.portChecks(port, snapId);
        }
        if (layer === 'control') V.renderControl(entry, snapId);
        if (entry.resource) V.renderStateResource(entry, snapId);
        if (entry.actions || entry.resource) {
            whyHere(points.map(p => M.fact(p.role + ' · ' + p.label, p.source)));
            return;
        }
        for (const linked of new Set([entry.contract, entry.route, ...entry.routes || [], ...entry.joints || []].filter(Boolean))) {
            V.inspectorBody.append(V.siteRow(linked));
        }
        if (entry.caller) V.inspectorBody.append(factButton(M.symbol(entry.caller), snapId));
        const endpoints = V.mkSection(structural ? 'Definition and uses' : 'Operations and ports', points.length, true);
        const facts = [];
        const seenPeers = new Set([entry.contract, entry.route, ...entry.routes || [], ...entry.joints || []]);
        for (const p of points) {
            const citation = M.fact(p.role + ' · ' + p.home?.name + ' · ' + p.label, p.source);
            facts.push(citation);
            const action = factButton(citation, snapId);
            action.dataset.systemPoint = p.role;
            endpoints.body.append(action);
            const peers = V.participation().bySite.get(M.siteKey(p.source)) || [];
            for (const peer of peers) if (peer.entry.layer !== layer && !seenPeers.has(peer.entry)) {
                seenPeers.add(peer.entry);
                endpoints.body.append(V.siteRow(peer.entry, peer.point));
            }
        }
        V.inspectorBody.append(endpoints.details);
        for (const m of entry.decl?.members || []) {
            const field = M.fact(m.role, m.source);
            facts.push(field);
            V.inspectorBody.append(factButton(field, snapId));
        }
        for (const loc of entry.returns || []) V.inspectorBody.append(factButton(M.fact('Return', loc), snapId));
        for (const reply of entry.reply || []) {
            const response = M.fact('Response · ' + reply.operation, reply.source);
            const action = factButton(response, snapId);
            action.dataset.systemPoint = 'Response';
            facts.push(response);
            V.inspectorBody.append(action);
        }
        whyHere(facts);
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
        const keys = new Set();
        const members = cell ? [cell] : detail.cells;
        for (const unit of members) {
            for (const role of unit.roles) keys.add(M.siteKey(role.site));
        }
        const entries = new Map();
        for (const key of keys) for (const { entry } of index.bySite.get(key) || []) {
            entries.set(entry.id, entry);
        }
        if (entries.size) V.systemRows('Participating operations', Array.from(entries.values()), !!V.overlays.size);
        if (!cell) return;
        for (const local of index.locals) {
            if (!local.points.some(p => keys.has(M.siteKey(p.source)))) continue;
            const section = V.mkSection('Local type · ' + local.decl.name, local.decl.kind, true);
            for (const p of local.points) section.body.append(factButton(M.fact(p.role, p.source), V.currentSnapshotId()));
            for (const field of local.decl.members) section.body.append(factButton(M.fact(field.role, field.source), V.currentSnapshotId()));
            V.inspectorBody.append(section.details);
        }
    }

    // A route owns one publisher selection. Both overlays refer back to that exact endpoint.
    function openMessageRoute(bus, subject, sender, endpoint = sender) {
        const item = M.messageRoute(bus, subject, sender, V.visibleIdx);
        const home = V.organOfModule(endpoint.moduleId, endpoint.code?.handlerId || endpoint.functionId);
        V.dismissCutaway();
        if (V.shellMode !== 'shell') V.setShellMode('shell', { fitAfterExit: false });
        const hit = {
            kind: 'messageRoute', id: item.id, item, organId: home && home.id,
            transport: true, contracts: !!(sender.code && sender.code.projection), sample: null
        };
        V.selectAndInspect(hit, { focusCamera: false });
        V.inspectorBody.scrollTop = 0;
    }

    function renderMessageLinks(accept) {
        const buses = V.visibleModel && V.visibleModel.anatomy && V.visibleModel.anatomy.messageBuses || [];
        const links = [];
        for (const bus of buses) {
            // Enter the same route from either side. A registration alone still has a subject
            // inspector when no sender can be identified in this snapshot.
            const listeners = new Map(), incoming = new Map();
            for (const topic of bus.subjects) {
                for (const site of topic.subscribers) {
                    if (accept(site, topic)) listeners.set(site.fileId + ':' + site.line, { topic, site });
                }
            }
            if (listeners.size) {
                for (const d of bus.deliveries || []) {
                    const listener = listeners.get(d.targetFileId + ':' + d.targetLine);
                    if (!listener) continue;
                    listener.matched = true;
                    incoming.set(d.subjectId + '|' + d.sourceFileId + ':' + d.sourceLine, listener.site);
                }
            }
            for (const subject of bus.subjects) {
                for (const sender of subject.publishers) {
                    const receiver = incoming.get(subject.id + '|' + sender.fileId + ':' + sender.line);
                    if (!accept(sender, subject) && !receiver) continue;
                    const origin = V.visibleIdx.functionsById.get(sender.functionId);
                    const name = origin ? origin.name : sender.role;
                    const row = V.hitRow(receiver ? subject.subject + ' ⇢ ' + (receiver.code?.callback || 'Subscriber')
                        : name + ' → ' + subject.subject, bus.displayName,
                        receiver ? 'Possible delivery · registration line ' + receiver.line :
                            (sender.code?.payload || sender.filePath) + ' · line ' + sender.line, '',
                        () => openMessageRoute(bus, subject, sender, receiver));
                    row.dataset.routeSubject = subject.subject;
                    links.push(row);
                }
            }
            for (const listener of listeners.values()) {
                if (listener.matched) continue;
                const { site, topic } = listener;
                const item = Object.assign({ busId: bus.id, busName: bus.displayName }, topic);
                links.push(V.hitRow(topic.subject, 'Registration', 'No known publisher · line ' + site.line, '',
                    () => V.inspectMember(V.organOfModule(site.moduleId, site.code?.handlerId || site.functionId)?.id, 'messageSubject', item)));
            }
        }
        if (!links.length) return;
        const section = V.mkSection('Follow a message', links.length, true);
        section.body.append(...links);
        V.inspectorBody.append(section.details);
    }

    function renderMessageRoute(hit, snapId) {
        const route = hit.item;
        const { bus, subject, sender, origin, receivers } = route;
        const send = sender.code || {};
        const projection = send.projection;
        const example = hit.sample;
        const ownerName = site => (V.organOfModule(site.moduleId, site.code?.handlerId || site.functionId) ||
            V.visibleIdx.modulesById.get(site.moduleId) || {}).name || site.moduleId;
        const hero = V.mkEl('div', 'organism-hero-card organism-message-route');
        hero.dataset.routeId = route.id;
        hero.append(V.mkEl('span', 'organism-kind-pill', example ? 'Simulation · supplied example' : 'Explore from source'));
        hero.append(V.mkEl('h4', '', ownerName(sender) + ' → ' + bus.displayName + ' · ' + subject.subject));
        const actions = V.mkEl('div', 'organism-action-row');
        function refresh(control) {
            if (V.sceneApi) V.sceneApi.setSelection(hit);
            V.renderInspector();
            const next = V.inspectorBody.querySelector('[data-route-control="' + control + '"]');
            if (next instanceof HTMLElement) next.focus({ preventScroll: true });
        }
        for (const key of ['transport', 'contracts']) {
            const button = V.mkButton(key === 'transport' ? '→ Transport' : '◇ Contracts', () => {
                hit[key] = !hit[key];
                refresh(key);
            }, 'arch-btn' + (hit[key] ? ' on' : ''));
            button.dataset.routeControl = key;
            button.setAttribute('aria-pressed', String(hit[key]));
            actions.append(button);
        }
        const start = () => {
            const entry = V.participation().bySite.get(M.siteKey(sender))?.find(({ entry }) =>
                entry.layer === 'transport' && entry.sender === sender)?.entry;
            return entry ? V.startAt(entry) : { label: subject.subject, source: sender, fnId: origin?.id };
        };
        hero.append(actions, V.mkButton('Explore from source', () => V.openScenario(start()), 'arch-btn'));
        if (M.supportsOrderExample(projection) && receivers.length <= 1 && !receivers.some(r => r.site.code?.queueGroup)) {
            const simulate = V.mkButton(example ? 'Return to source exploration' : 'Simulate example · ID "42", Cents 1500', () => {
                hit.sample = example ? null : M.orderExample(projection, '42', 1500);
                V.openScenario(start(), hit.sample);
                refresh('example');
            }, 'arch-btn organism-primary-btn');
            simulate.dataset.routeControl = 'example';
            hero.append(simulate);
        }
        if (example) {
            hero.append(V.mkEl('p', 'organism-hero-summary', 'Supplied input · ' + example.input));
            hero.append(V.mkEl('p', 'organism-wire-value', send.payload + ' → ' + example.wire));
            hero.append(V.mkEl('p', 'organism-hero-summary', 'Derived from ID as UTF-8. Cents is omitted from the message.'));
        }
        V.inspectorBody.append(hero);
        whyHere(M.routeFacts(route, V.visibleIdx, example));

        function source(parent, label, role, location, layer = '') {
            if (!location) return;
            const address = location.filePath + ':' + location.line;
            const row = V.hitRow(label, role, address + ' ↗', '', () => V.openSource(location.filePath, location.line, undefined, snapId));
            row.dataset.routeSource = address;
            if (layer) row.dataset.routeLayer = layer;
            parent.append(row);
        }
        function note(parent, text) {
            parent.append(V.mkEl('p', 'organism-hero-summary', text));
        }
        function section(title) {
            const sec = V.mkSection(title, '', true);
            sec.details.classList.add('organism-route-section');
            V.inspectorBody.append(sec.details);
            return sec.body;
        }
        function unmatched(parent) {
            note(parent, 'No known subscriber' + (V.isFolderFiltered ? ' in this folder' : '') + '. The outgoing publication remains visible.');
        }
        const input = section('Sender · ' + ownerName(sender));
        if (origin) source(input, origin.name, 'Function', origin.sourceLocation);
        if (hit.transport) {
            source(input, sender.snippet || subject.subject, sender.role, sender, 'transport');
            note(input, (send.subjectExpression || subject.symbol || 'Subject') + ' → ' + subject.subject);
            source(input, subject.subject, 'Subject definition', send.subjectDefinition);
        }
        if (hit.contracts) {
            const contract = section('◇ Contracts · message boundary');
            if (projection) {
                source(contract, projection.parameter + ' · ' + projection.type, 'Input type', projection.declaration);
                for (const field of projection.fields) {
                    const sent = field.name === projection.sentField;
                    source(contract, field.name + ' · ' + field.type, sent ? 'Used for bytes' : 'Omitted', field.source);
                }
                note(contract, 'Only ' + projection.sentField + ' becomes bytes. The struct stays in ' + ownerName(sender) + '.');
            } else {
                note(contract, 'Input type and field selection unresolved.');
            }
            source(contract, send.payload || sender.snippet || subject.subject, 'Wire expression', sender, 'contracts');
            if (projection) note(contract, '[]byte · UTF-8' + (example ? ' · ' + example.wire : ' · value unknown'));
        }
        if (!hit.transport && !hit.contracts) note(input, 'Overlays hidden. Select Transport or Contracts to inspect the crossing.');
        if (!receivers.length) unmatched(input);
        for (const [index, receiver] of receivers.entries()) {
            const { site, listener, handler, calls } = receiver;
            const detail = site.code || {};
            const destination = section('→ ' + ownerName(site) + ' · ' + (detail.callback || 'Subscription'));
            destination.parentElement.dataset.receiver = String(index);
            const exact = listener.subject === subject.subject && !/[* >]/.test(subject.subject);
            note(destination, 'Possible delivery · ' + (exact ? 'exact subject' : 'pattern') + ' match to ' + listener.subject +
                '. Source alone cannot establish receipt.');
            note(destination, M.deliveryRule(bus, site));
            if (hit.transport) {
                source(destination, site.snippet || listener.subject, 'Registration', site);
                if (listener.id !== subject.id) source(destination, listener.subject, 'Pattern definition', detail.subjectDefinition);
            }
            if (!handler) {
                note(destination, 'Handler unresolved.');
                continue;
            }
            source(destination, handler.name, 'Handler', handler.sourceLocation);
            if (example) note(destination, 'Assumed delivery for this example · received bytes = ' + example.wire);
            for (const step of calls) {
                const { call, target, outputs } = step;
                source(destination, call.expression, 'Call site', call.source);
                if (call.use === 'stringFromData') {
                    note(destination, example ? 'Derived receiver string · ' + example.decoded : 'Message bytes → string · value unknown');
                }
                if (target) source(destination, target.name, 'Definition', target.sourceLocation);
                else note(destination, 'Target unresolved.');
                for (const output of outputs) {
                    const { topic, publication } = output;
                    source(destination, publication.snippet || topic.subject, publication.role, publication);
                    if (output.forwarded) note(destination, 'Reuses message data' + (example ? ' · ' + example.wire : ''));
                    const next = V.mkButton('Follow → ' + topic.subject, () => openMessageRoute(bus, topic, publication), 'arch-btn');
                    next.dataset.routeSubject = topic.subject;
                    destination.append(next);
                    if (!bus.deliveries.some(d => d.subjectId === topic.id && d.sourceFileId === publication.fileId &&
                        d.sourceLine === publication.line)) unmatched(destination);
                }
            }
        }
    }

    // Keep the scene selection while the reader follows a source citation. The source
    // bridge will resolve the path against the same snapshot, including captured edits.
    function factButton(site, snapId) {
        const where = site.filePath ? site.filePath + (site.line ? ':' + site.line +
            (site.endLine > site.line ? '–' + site.endLine : '') : '') : '';
        const module = site.moduleId && V.visibleIdx.modulesById.get(site.moduleId);
        const open = site.filePath ? () => V.openSource(site.filePath, site.line, site.endLine, snapId)
            : module ? () => V.inspectMember(V.selection?.organId || V.cutawayId, 'module', module) : null;
        const row = open ? V.mkButton('', open, 'organism-evidence-action') : V.mkEl('div', 'organism-evidence-action');
        row.dataset.precision = site.precision;
        if (where) row.dataset.atlasSource = where;
        row.append(V.mkEl('span', 'organism-hit-sub', site.origin + ' · ' + site.precision),
            V.mkEl('strong', '', site.label || site.precision));
        if (where) row.append(V.mkEl('span', 'arch-path', where + ' ↗'));
        return row;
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
