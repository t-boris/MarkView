// Code Organism view: following a message from a publisher to its possible receivers.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.openMessageRoute = openMessageRoute;
    V.renderMessageLinks = renderMessageLinks;
    V.renderMessageRoute = renderMessageRoute;

    const note = V.appendNote;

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
        for (const bus of buses) links.push(...busLinks(bus, accept));
        if (!links.length) return;
        const section = V.mkSection('Follow a message', links.length, true);
        section.body.append(...links);
        V.inspectorBody.append(section.details);
    }

    // Enter the same route from either side. A registration alone still has a subject
    // inspector when no sender can be identified in this snapshot.
    function busLinks(bus, accept) {
        const listeners = acceptedListeners(bus, accept);
        const incoming = matchDeliveries(bus, listeners);
        return [...publisherRows(bus, accept, incoming), ...unmatchedListenerRows(bus, listeners)];
    }

    function acceptedListeners(bus, accept) {
        const listeners = new Map();
        for (const topic of bus.subjects) {
            for (const site of topic.subscribers) {
                if (accept(site, topic)) listeners.set(site.fileId + ':' + site.line, { topic, site });
            }
        }
        return listeners;
    }

    // Maps each delivered publication to its accepted listener and marks that listener matched.
    function matchDeliveries(bus, listeners) {
        const incoming = new Map();
        if (!listeners.size) return incoming;
        for (const d of bus.deliveries || []) {
            const listener = listeners.get(d.targetFileId + ':' + d.targetLine);
            if (!listener) continue;
            listener.matched = true;
            incoming.set(d.subjectId + '|' + d.sourceFileId + ':' + d.sourceLine, listener.site);
        }
        return incoming;
    }

    function publisherRows(bus, accept, incoming) {
        const rows = [];
        for (const subject of bus.subjects) {
            for (const sender of subject.publishers) {
                const receiver = incoming.get(subject.id + '|' + sender.fileId + ':' + sender.line);
                if (!accept(sender, subject) && !receiver) continue;
                rows.push(publisherRow(bus, subject, sender, receiver));
            }
        }
        return rows;
    }

    function publisherRow(bus, subject, sender, receiver) {
        const origin = V.visibleIdx.functionsById.get(sender.functionId);
        const name = origin ? origin.name : sender.role;
        const row = V.hitRow(receiver ? subject.subject + ' ⇢ ' + (receiver.code?.callback || 'Subscriber')
            : name + ' → ' + subject.subject, bus.displayName,
            receiver ? 'Possible delivery · registration line ' + receiver.line :
                (sender.code?.payload || sender.filePath) + ' · line ' + sender.line, '',
            () => openMessageRoute(bus, subject, sender, receiver));
        row.dataset.routeSubject = subject.subject;
        return row;
    }

    function unmatchedListenerRows(bus, listeners) {
        const rows = [];
        for (const listener of listeners.values()) {
            if (listener.matched) continue;
            const { site, topic } = listener;
            const item = Object.assign({ busId: bus.id, busName: bus.displayName }, topic);
            rows.push(V.hitRow(topic.subject, 'Registration', 'No known publisher · line ' + site.line, '',
                () => V.inspectMember(V.organOfModule(site.moduleId, site.code?.handlerId || site.functionId)?.id, 'messageSubject', item)));
        }
        return rows;
    }

    function renderMessageRoute(hit, snapId) {
        const view = routeView(hit, snapId);
        const { route } = view;
        V.inspectorBody.append(routeHero(view));
        V.whyHere(M.routeFacts(route, V.visibleIdx, view.example));
        const input = renderRouteSender(view);
        if (hit.contracts) renderRouteContract(view);
        if (!hit.transport && !hit.contracts) note(input, 'Overlays hidden. Select Transport or Contracts to inspect the crossing.');
        if (!route.receivers.length) unmatched(input);
        for (const [index, receiver] of route.receivers.entries()) renderRouteReceiver(view, index, receiver);
    }

    // What every part of one route page reads: the selected hit and the values fixed for this rendering.
    function routeView(hit, snapId) {
        const route = hit.item;
        const send = route.sender.code || {};
        return { hit, route, send, projection: send.projection, example: hit.sample, source: routeSourceAppender(snapId) };
    }

    function ownerName(site) {
        return (V.organOfModule(site.moduleId, site.code?.handlerId || site.functionId) ||
            V.visibleIdx.modulesById.get(site.moduleId) || {}).name || site.moduleId;
    }

    function routeSourceAppender(snapId) {
        return function source(parent, label, role, location, layer = '') {
            if (!location) return;
            const address = location.filePath + ':' + location.line;
            const row = V.hitRow(label, role, address + ' ↗', '', () => V.openSource(location.filePath, location.line, undefined, snapId));
            row.dataset.routeSource = address;
            if (layer) row.dataset.routeLayer = layer;
            parent.append(row);
        };
    }

    function routeSection(title) {
        const sec = V.mkSection(title, '', true);
        sec.details.classList.add('organism-route-section');
        V.inspectorBody.append(sec.details);
        return sec.body;
    }

    function unmatched(parent) {
        note(parent, 'No known subscriber' + (V.isFolderFiltered ? ' in this folder' : '') + '. The outgoing publication remains visible.');
    }

    function routeHero(view) {
        const { hit, route, example } = view;
        const { bus, subject, sender } = route;
        const hero = V.mkEl('div', 'organism-hero-card organism-message-route');
        hero.dataset.routeId = route.id;
        hero.append(V.mkEl('span', 'organism-kind-pill', example ? 'Simulation · supplied example' : 'Explore from source'));
        hero.append(V.mkEl('h4', '', ownerName(sender) + ' → ' + bus.displayName + ' · ' + subject.subject));
        hero.append(routeOverlayToggles(hit),
            V.mkButton('Explore from source', () => V.openScenario(scenarioStart(route)), 'arch-btn'));
        if (offersOrderExample(view)) hero.append(simulateButton(view));
        if (example) appendExampleValues(hero, view);
        return hero;
    }

    function refreshRoute(hit, control) {
        if (V.sceneApi) V.sceneApi.setSelection(hit);
        V.renderInspector();
        const next = V.inspectorBody.querySelector('[data-route-control="' + control + '"]');
        if (next instanceof HTMLElement) next.focus({ preventScroll: true });
    }

    function routeOverlayToggles(hit) {
        const actions = V.mkEl('div', 'organism-action-row');
        for (const key of ['transport', 'contracts']) {
            const button = V.mkButton(key === 'transport' ? '→ Transport' : '◇ Contracts', () => {
                hit[key] = !hit[key];
                refreshRoute(hit, key);
            }, 'arch-btn' + (hit[key] ? ' on' : ''));
            button.dataset.routeControl = key;
            button.setAttribute('aria-pressed', String(hit[key]));
            actions.append(button);
        }
        return actions;
    }

    function scenarioStart({ subject, sender, origin }) {
        const entry = V.participation().bySite.get(M.siteKey(sender))?.find(({ entry }) =>
            entry.layer === 'transport' && entry.sender === sender)?.entry;
        return entry ? V.startAt(entry) : { label: subject.subject, source: sender, fnId: origin?.id };
    }

    function offersOrderExample({ projection, route }) {
        const { receivers } = route;
        return M.supportsOrderExample(projection) && receivers.length <= 1 && !receivers.some(r => r.site.code?.queueGroup);
    }

    function simulateButton({ hit, route, projection, example }) {
        const simulate = V.mkButton(example ? 'Return to source exploration' : 'Simulate example · ID "42", Cents 1500', () => {
            hit.sample = example ? null : M.orderExample(projection, '42', 1500);
            V.openScenario(scenarioStart(route), hit.sample);
            refreshRoute(hit, 'example');
        }, 'arch-btn organism-primary-btn');
        simulate.dataset.routeControl = 'example';
        return simulate;
    }

    function appendExampleValues(hero, { send, example }) {
        note(hero, 'Supplied input · ' + example.input);
        hero.append(V.mkEl('p', 'organism-wire-value', send.payload + ' → ' + example.wire));
        note(hero, 'Derived from ID as UTF-8. Cents is omitted from the message.');
    }

    function renderRouteSender({ hit, route, send, source }) {
        const { subject, sender, origin } = route;
        const input = routeSection('Sender · ' + ownerName(sender));
        if (origin) source(input, origin.name, 'Function', origin.sourceLocation);
        if (hit.transport) {
            source(input, sender.snippet || subject.subject, sender.role, sender, 'transport');
            note(input, (send.subjectExpression || subject.symbol || 'Subject') + ' → ' + subject.subject);
            source(input, subject.subject, 'Subject definition', send.subjectDefinition);
        }
        return input;
    }

    function renderRouteContract(view) {
        const { route, send, projection, example, source } = view;
        const { subject, sender } = route;
        const contract = routeSection('◇ Contracts · message boundary');
        if (projection) appendContractFields(contract, view);
        else note(contract, 'Input type and field selection unresolved.');
        source(contract, send.payload || sender.snippet || subject.subject, 'Wire expression', sender, 'contracts');
        if (projection) note(contract, '[]byte · UTF-8' + (example ? ' · ' + example.wire : ' · value unknown'));
    }

    function appendContractFields(contract, { route, projection, source }) {
        source(contract, projection.parameter + ' · ' + projection.type, 'Input type', projection.declaration);
        for (const field of projection.fields) {
            const sent = field.name === projection.sentField;
            source(contract, field.name + ' · ' + field.type, sent ? 'Used for bytes' : 'Omitted', field.source);
        }
        note(contract, 'Only ' + projection.sentField + ' becomes bytes. The struct stays in ' + ownerName(route.sender) + '.');
    }

    function renderRouteReceiver(view, index, receiver) {
        const { site, listener, handler, calls } = receiver;
        const { route, example, source } = view;
        const { bus, subject } = route;
        const detail = site.code || {};
        const destination = routeSection('→ ' + ownerName(site) + ' · ' + (detail.callback || 'Subscription'));
        destination.parentElement.dataset.receiver = String(index);
        const exact = listener.subject === subject.subject && !/[* >]/.test(subject.subject);
        note(destination, 'Possible delivery · ' + (exact ? 'exact subject' : 'pattern') + ' match to ' + listener.subject +
            '. Source alone cannot establish receipt.');
        note(destination, M.deliveryRule(bus, site));
        if (view.hit.transport) appendRegistration(destination, view, receiver);
        if (!handler) {
            note(destination, 'Handler unresolved.');
            return;
        }
        source(destination, handler.name, 'Handler', handler.sourceLocation);
        if (example) note(destination, 'Assumed delivery for this example · received bytes = ' + example.wire);
        for (const step of calls) appendHandlerCall(destination, view, step);
    }

    function appendRegistration(destination, { route, source }, { site, listener }) {
        source(destination, site.snippet || listener.subject, 'Registration', site);
        if (listener.id !== route.subject.id) {
            source(destination, listener.subject, 'Pattern definition', site.code?.subjectDefinition);
        }
    }

    function appendHandlerCall(destination, view, { call, target, outputs }) {
        const { example, source } = view;
        source(destination, call.expression, 'Call site', call.source);
        if (call.use === 'stringFromData') {
            note(destination, example ? 'Derived receiver string · ' + example.decoded : 'Message bytes → string · value unknown');
        }
        if (target) source(destination, target.name, 'Definition', target.sourceLocation);
        else note(destination, 'Target unresolved.');
        for (const output of outputs) appendForwardedPublication(destination, view, output);
    }

    function appendForwardedPublication(destination, { route, example, source }, { topic, publication, forwarded }) {
        const { bus } = route;
        source(destination, publication.snippet || topic.subject, publication.role, publication);
        if (forwarded) note(destination, 'Reuses message data' + (example ? ' · ' + example.wire : ''));
        const next = V.mkButton('Follow → ' + topic.subject, () => openMessageRoute(bus, topic, publication), 'arch-btn');
        next.dataset.routeSubject = topic.subject;
        destination.append(next);
        if (!bus.deliveries.some(d => d.subjectId === topic.id && d.sourceFileId === publication.fileId &&
            d.sourceLine === publication.line)) unmatched(destination);
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
