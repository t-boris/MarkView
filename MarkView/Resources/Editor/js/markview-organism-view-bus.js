// Code Organism view: the inspector pages of a message bus and of one of its subjects.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderMessageBusInspector = renderMessageBusInspector;
    V.renderMessageSubjectInspector = renderMessageSubjectInspector;

    /**
     * The header card of a bus page or of a subject page.
     * @param {string} kindText
     * @param {string} title
     * @param {string} color
     */
    function busHeroCard(kindText, title, color) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = color;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', kindText);
        pill.style.borderColor = color;
        pill.style.color = color;
        head.append(pill);
        hero.append(head);
        hero.append(V.mkEl('h4', '', title));
        return hero;
    }

    /** @param {any} bus */
    function renderMessageBusInspector(bus) {
        if (!bus || !V.visibleIdx) return;
        const dark = V.isDark();
        const ps = M.protocolStyle('messageBus', dark);
        const hero = busHeroCard('Project bus · logical routes', bus.displayName || bus.id, ps.color);
        hero.append(V.mkEl('p', 'organism-hero-summary',
            'Publishers and subscribers share only a subject name, so no import shows these links. Each spoke joins a module that publishes or subscribes here.'));
        V.inspectorBody.append(hero);

        appendBusBrokers(bus);
        const subjects = bus.subjects || [];
        V.whyHere(subjects.flatMap(topic => [...topic.publishers, ...topic.subscribers]
            .flatMap(site => M.messageFacts(site, topic, V.visibleIdx))));
        const members = M.busMembers(bus).filter(function (/** @type {any} */ m) { return V.visibleIdx.modulesById.has(m.moduleId); });
        V.inspectorBody.append(V.kpiGrid([
            { label: 'Subjects', value: String(subjects.length), color: ps.color },
            { label: 'Modules', value: String(members.length), color: ps.color },
            { label: 'Possible deliveries', value: M.formatCompactNumber((bus.deliveries || []).length), sub: 'publisher → subscriber', color: ps.color }
        ]));

        appendBusFocusAction(bus, members);
        appendBusModules(members, ps.color, dark);
        appendBusSubjects(bus, subjects, ps.color);
    }

    /** @param {any} bus */
    function appendBusBrokers(bus) {
        const brokers = V.participation().exchange.brokers.get(bus.id) || [];
        if (brokers.length) V.systemRows('External broker connections', brokers);
        else V.inspectorBody.append(V.mkEl('p', 'arch-muted', 'External broker address unknown. This hub groups project routes.'));
    }

    /** @param {any} bus @param {any[]} members modules that publish or subscribe on the bus */
    function appendBusFocusAction(bus, members) {
        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('Show only what talks here', function () {
            const focus = M.emptyFocus();
            M.addToFocus(focus, V.visibleIdx, 'messageBus', bus.id);
            members.forEach(function (/** @type {any} */ m) { focus.moduleIds.add(m.moduleId); });
            V.pinFocus((bus.displayName || 'Bus') + ': ' + V.countLabel(members.length, 'module', 'modules'), focus);
        }, 'arch-btn organism-primary-btn', 'Hide every module that neither publishes nor subscribes on this bus'));
        V.inspectorBody.append(actions);
    }

    /** Busiest modules first. @param {any[]} members @param {string} color @param {boolean} dark */
    function appendBusModules(members, color, dark) {
        const section = V.mkSection('Modules on this bus', members.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        members.sort(function (/** @type {any} */ a, /** @type {any} */ b) { return (b.publishes + b.subscribes) - (a.publishes + a.subscribes); })
            .forEach(function (/** @type {any} */ m) {
                list.append(busMemberRow(m, color, dark));
            });
        section.body.append(list);
        V.inspectorBody.append(section.details);
    }

    /** @param {any} member @param {string} color @param {boolean} dark */
    function busMemberRow(member, color, dark) {
        const mod = V.visibleIdx.modulesById.get(member.moduleId);
        const organ = V.visibleModel.anatomy && V.visibleModel.anatomy.organs && V.visibleModel.anatomy.organs[member.moduleId];
        const pal = organ ? M.systemPalette(organ.system, dark) : null;
        return V.hitRow(mod.name, '↑' + member.publishes + ' ↓' + member.subscribes, mod.modulePath || '', pal ? pal.membrane : color, function () {
            V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
        });
    }

    /** The subjects of a bus under a local filter. @param {any} bus @param {any[]} subjects @param {string} color */
    function appendBusSubjects(bus, subjects, color) {
        const section = V.mkSection('Subjects', subjects.length, true);
        const filter = /** @type {HTMLInputElement} */ (document.createElement('input'));
        filter.type = 'search';
        filter.className = 'organism-search-input organism-subject-filter';
        filter.placeholder = 'Filter subjects…';
        filter.setAttribute('aria-label', 'Filter subjects');
        const list = V.mkEl('div', 'organism-card-list');
        function fill() {
            fillSubjectList(list, matchingSubjects(subjects, filter.value), bus, color);
        }
        filter.addEventListener('input', fill);
        fill();
        section.body.append(filter, list);
        V.inspectorBody.append(section.details);
    }

    /** @param {any[]} subjects @param {string} typed */
    function matchingSubjects(subjects, typed) {
        const q = typed.trim().toLowerCase();
        return subjects.filter(function (/** @type {any} */ sub) {
            return !q || String(sub.subject).toLowerCase().indexOf(q) >= 0 || String(sub.symbol || '').toLowerCase().indexOf(q) >= 0;
        });
    }

    /** @param {HTMLElement} list @param {any[]} shown @param {any} bus @param {string} color */
    function fillSubjectList(list, shown, bus, color) {
        list.textContent = '';
        shown.slice(0, 150).forEach(function (/** @type {any} */ sub) {
            list.append(subjectRow(sub, bus, color));
        });
        if (shown.length > 150) list.append(V.mkEl('p', 'arch-muted organism-tip', (shown.length - 150) + ' more: narrow the filter to see them.'));
        if (!shown.length) list.append(V.mkEl('p', 'arch-muted organism-tip', 'No subject matches.'));
    }

    /** @param {any} sub @param {any} bus @param {string} color */
    function subjectRow(sub, bus, color) {
        return V.hitRow(
            sub.subject,
            '↑' + (sub.publishers || []).length + ' ↓' + (sub.subscribers || []).length,
            sub.symbol || '',
            color,
            function () {
                V.selectAndInspect({ kind: 'messageSubject', id: sub.id, item: Object.assign({}, sub, { busId: bus.id, busName: bus.displayName }) }, { focusCamera: false });
            }
        );
    }

    /** @param {any} subject a bus subject with `busId` @param {string|null} snapId */
    function renderMessageSubjectInspector(subject, snapId) {
        if (!subject || !V.visibleIdx) return;
        const dark = V.isDark();
        const ps = M.protocolStyle('messageBus', dark);
        const hero = busHeroCard('Subject' + (subject.busName ? ' · ' + subject.busName : ''), subject.subject, ps.color);
        if (subject.symbol) hero.append(V.mkEl('div', 'arch-path', subject.symbol));
        V.inspectorBody.append(hero);

        const publishers = subject.publishers || [];
        const subscribers = subject.subscribers || [];
        appendSubjectRoutes(hero, subject, [...publishers, ...subscribers], snapId);
        appendSubjectActions(subject, publishers, subscribers);
        V.renderMessageLinks((site, topic) => site.role !== 'subscribe' && topic.id === subject.id);
        V.inspectorBody.append(endpointSection('Publishers', publishers, ps.color, snapId));
        V.inspectorBody.append(endpointSection('Subscribers', subscribers, ps.color, snapId));
    }

    /**
     * What is known about a subject once its bus is in the model: how to explore it, its links and why it is shown.
     * @param {HTMLElement} hero @param {any} subject @param {any[]} endpoints @param {string|null} snapId
     */
    function appendSubjectRoutes(hero, subject, endpoints, snapId) {
        const bus = (V.visibleModel.anatomy?.messageBuses || []).find(b => b.id === subject.busId);
        if (!bus) return;
        hero.append(V.exploreButton({ label: subject.subject, topic: subject.id, busId: bus.id, busName: bus.displayName }));
        V.renderSubjectLinks(bus, subject, snapId);
        V.whyHere(endpoints.flatMap(site => M.messageEvidence(bus, subject, site, V.visibleIdx)));
    }

    /** @param {any} subject @param {any[]} publishers @param {any[]} subscribers */
    function appendSubjectActions(subject, publishers, subscribers) {
        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('Show only its code', function () {
            pinSubjectCode(subject, publishers, subscribers);
        }, 'arch-btn organism-primary-btn', 'Hide everything except the code that publishes or subscribes to this subject, with the files and modules that hold it'));
        const busItem = V.entryItem({ kind: 'messageBus', id: subject.busId });
        if (busItem) {
            actions.append(V.mkButton('← ' + (subject.busName || 'Bus'), function () {
                V.selectAndInspect({ kind: 'messageBus', id: subject.busId, item: busItem }, { focusCamera: true });
            }, 'arch-btn', 'Back to the bus'));
        }
        V.inspectorBody.append(actions);
    }

    /** @param {any} subject @param {any[]} publishers @param {any[]} subscribers */
    function pinSubjectCode(subject, publishers, subscribers) {
        const focus = M.emptyFocus();
        focus.busIds.add(subject.busId);
        publishers.concat(subscribers).forEach(function (/** @type {any} */ ep) {
            if (ep.functionId && V.visibleIdx.functionsById.has(ep.functionId)) M.addToFocus(focus, V.visibleIdx, 'function', ep.functionId);
            else if (V.visibleIdx.filesById.has(ep.fileId)) M.addToFocus(focus, V.visibleIdx, 'file', ep.fileId);
        });
        V.pinFocus('Subject ' + subject.subject + ': ' + V.countLabel(publishers.length, 'publisher', 'publishers') + ', ' + V.countLabel(subscribers.length, 'subscriber', 'subscribers'), focus);
    }

    /** @param {string} title @param {any[]} endpoints @param {string} color @param {string|null} snapId */
    function endpointSection(title, endpoints, color, snapId) {
        const sec = V.mkSection(title, endpoints.length, true);
        if (!endpoints.length) {
            sec.body.append(V.mkEl('p', 'arch-muted organism-tip', 'None found in this repository: the other side may live outside it.'));
        }
        const list = V.mkEl('div', 'organism-card-list');
        endpoints.forEach(function (/** @type {any} */ ep) {
            list.append(endpointRow(ep, color, snapId));
        });
        sec.body.append(list);
        return sec.details;
    }

    /** @param {any} ep @param {string} color @param {string|null} snapId */
    function endpointRow(ep, color, snapId) {
        const mod = V.visibleIdx.modulesById.get(ep.moduleId);
        const fn = ep.functionId ? V.visibleIdx.functionsById.get(ep.functionId) : null;
        const wrap = V.mkEl('div', 'organism-content-hit');
        wrap.append(V.hitRow(
            endpointTitle(ep, fn),
            mod ? mod.name : '',
            (ep.filePath || '') + ':' + (ep.line || 1) + (ep.snippet ? '  ' + ep.snippet : ''),
            color,
            function () { inspectEndpoint(ep, fn); }
        ));
        wrap.append(V.mkButton('↗', function () {
            V.openSource(ep.filePath, ep.line || 1, undefined, snapId);
        }, 'arch-btn organism-btn-xs', 'Open this line in the editor'));
        return wrap;
    }

    /** The function name, or the file name when no function was resolved. @param {any} ep @param {any} fn */
    function endpointTitle(ep, fn) {
        return fn ? (fn.qualifiedName || fn.name) : String(ep.filePath || '').split('/').pop() || '';
    }

    /** The endpoint's function, or its file when no function was resolved. @param {any} ep @param {any} fn */
    function inspectEndpoint(ep, fn) {
        if (fn) {
            V.selectAndInspect({ kind: 'function', id: fn.id, item: fn }, { focusCamera: true });
            return;
        }
        const file = V.visibleIdx.filesById.get(ep.fileId);
        if (file) V.selectAndInspect({ kind: 'file', id: file.id, item: file }, { focusCamera: true });
    }
})(window['MVOrganismView'], window['MVOrganism']);
