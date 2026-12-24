// Code Organism view: the atlas systems panel and the pages of one system.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.systemVisibility = systemVisibility;
    V.projectSystems = projectSystems;
    V.showSystem = showSystem;
    V.showSite = showSite;
    V.systemLegend = systemLegend;
    V.systemList = systemList;
    V.siteRow = siteRow;
    V.pagedRows = pagedRows;
    V.systemRows = systemRows;
    V.renderSystem = renderSystem;
    V.renderSubjectLinks = renderSubjectLinks;
    V.followOperation = followOperation;
    V.renderOccurrences = renderOccurrences;
    V.appendNote = note;

    V.overlays = new Set();
    V.layerNames = { transport: '→ Transport', control: '⇢ Control', foundation: '⊥ Foundation',
        contracts: '◇ Contracts', state: '▣ State', exchange: '↗ External', protection: '⬡ Protection' };
    V.participation = () => M.systemIndex(V.visibleModel, V.visibleIdx);
    function systemVisibility() {
        if (V.isAllLayersEnabled() && !V.atlasFocus && !V.neighborFocus) return null;
        const layers = M.evaluateLayerVisibility(V.visibleModel, V.currentLayerFilterArg());
        return M.combineVisibility(M.evaluateFocusVisibility(V.visibleModel, layers, V.atlasFocus),
            M.evaluateNeighborIsolation(V.visibleModel, V.neighborFocus)).moduleActive;
    }

    V.continuations = [];
    function projectSystems() {
        if (!V.sceneApi) return;
        const state = V.currentState();
        V.renderLegend(!!state?.comparison, !!state?.activeRecording);
        const focused = V.atlasFocus && ['active', 'search', 'pinned'].includes(V.currentFocusLayer());
        const bundles = visibleBundles(focused);
        const beyond = b => focused && reachesBeyondFocus(b);
        V.continuations = bundles.filter(beyond);
        V.sceneApi.setSystems(V.selection?.kind === 'messageRoute' ? [] : bundles.filter(b => V.overlays.has(b.layer) || beyond(b)));
    }

    // The bundles of the overlaid layers; a focus also needs the transport and external ones.
    function visibleBundles(focused) {
        const selected = V.selection?.kind === 'systemSite' ? V.selection.item : null;
        const layers = new Set(V.overlays);
        if (focused) { layers.add('transport'); layers.add('exchange'); }
        return V.visibleModel && layers.size ? M.systemBundles(V.participation(), layers, selected,
            systemVisibility(), V.overlays.has('protection') ? V.reachedChecks() : null) : [];
    }

    function reachesBeyondFocus(b) {
        return b.hidden || (!b.from || !b.to) && ['transport', 'exchange'].includes(b.layer);
    }

    function fullAnatomy() {
        V.clearNavigation();
        V.overlays.clear();
        V.dismissCutaway();
        V.selection = null;
        V.inspectorMode = 'inspect';
        if (V.signal) V.stopSignal();
        if (V.searchQuery) V.clearSearch();
        if (V.pinnedFocus) V.clearPinnedFocus();
        if (V.activeOnly) V.setActiveOnly(false);
        if (V.neighborFocus) V.setNeighborFocus(null);
        if (V.shellMode !== 'shell') V.setShellMode('shell');
        V.setArrangeMode('organs');
        V.setShowStaticImports(true);
        V.setShowBackbone(true);
        V.regionsVisible = true;
        V.sceneApi?.setRegionsVisible(true);
        V.sceneApi?.setSelection(null);
        V.setAllLayersEnabled(true);
        V.syncFocusBar();
    }

    function showSystem(view) {
        for (const layer of view.layers) V.overlays.add(layer);
        V.inspectMember(null, 'systemView', view);
    }

    function showSite(entry) {
        V.overlays.add(entry.layer);
        const home = V.selection?.kind === 'organ' ? V.selection.id : V.selection?.organId;
        const parent = V.selection?.kind === 'systemSite' ? V.selection.item : null;
        const item = entry.routes?.includes(parent) ? { ...entry, route: parent } : entry;
        if (V.cutawayId) V.dismissCutaway();
        V.inspectMember(home || null, 'systemSite', item);
    }

    function layerButton(layer) {
        const on = V.overlays.has(layer);
        const btn = V.mkButton(V.layerNames[layer], () => {
            if (on) V.overlays.delete(layer);
            else V.overlays.add(layer);
            const item = V.selection?.kind === 'systemSite' && V.selection.item;
            const crossing = item && (item.route || item.routes?.[0]);
            if (layer === 'contracts' && on && crossing && V.overlays.has('transport')) showSite(crossing);
            else V.renderInspector();
            V.inspectorBody.querySelector('[data-overlay="' + layer + '"]')?.focus({ preventScroll: true });
        }, 'arch-btn' + (on ? ' on' : ''));
        btn.dataset.overlay = layer;
        btn.setAttribute('aria-pressed', String(on));
        return btn;
    }

    function systemLegend() {
        const controls = V.mkEl('div', 'organism-system-legend');
        controls.setAttribute('aria-label', 'System overlays on this layout');
        const index = V.mkButton('System index', () => V.inspectMember(null, 'systemIndex', { id: 'systems' }), 'arch-btn');
        index.dataset.systemIndex = '';
        const all = V.mkButton('Full anatomy', fullAnatomy, 'arch-btn');
        all.dataset.fullAnatomy = '';
        controls.append(index, all);
        for (const layer of Object.keys(V.layerNames)) controls.append(layerButton(layer));
        V.inspectorBody.append(controls);
    }

    function systemList() {
        const index = V.participation();
        const section = V.mkSection('System index', index.views.length, true);
        for (const view of index.views) {
            const organs = view.groups.map(group => group.name).join(', ');
            const row = V.hitRow(view.title, view.entries.length + ' links',
                view.question + ' ' + (organs || 'No supported participants.'), '', () => showSystem(view));
            row.dataset.systemView = view.id;
            section.body.append(row);
        }
        V.inspectorBody.append(section.details);
        const roles = V.mkSection('Module roles', Object.keys(M.SYSTEM_PALETTE).length, false);
        for (const [id, role] of Object.entries(M.SYSTEM_PALETTE)) {
            const modules = V.visibleModel.modules.filter(m => V.visibleModel.anatomy?.organs?.[m.id]?.system === id);
            const item = V.mkSection(role.label, modules.length, false);
            item.details.dataset.moduleRole = id;
            for (const mod of modules) item.body.append(V.hitRow(mod.name, role.label, mod.modulePath, '',
                () => V.inspectMember(null, 'module', mod)));
            if (!modules.length) item.body.append(V.mkEl('p', 'arch-muted', 'No module with this primary role.'));
            roles.body.append(item.details);
        }
        V.inspectorBody.append(roles.details);
    }

    function siteRow(entry, focus = null) {
        const points = entry.points.slice(0, 2);
        const joins = ['contracts', 'foundation'].includes(entry.layer) ? ' — ' : ' → ';
        const description = entry.boundary ? entry.peer + ' · ' + points[0].home?.name + ' · ' + M.siteKey(points[0].source) :
            entry.actions ? points[0].home?.name + ' · ' + points[0].source.filePath :
            points.map(p => p.role + ' · ' + p.home?.name + ' · ' + p.source.line).join(joins);
        const row = V.hitRow(entry.label, entry.mechanism,
            (focus ? V.layerNames[entry.layer] + ' · ' + focus.role + ' · ' : '') +
            (entry.trigger ? entry.trigger + ' · ' : '') + description + (entry.gap ? ' · ' + entry.gap : ''), '', () => showSite(entry));
        row.dataset.systemSite = entry.layer;
        row.dataset.siteId = entry.id;
        row.dataset.mechanism = entry.mechanism;
        return row;
    }

    function pagedRows(body, title, entries, makeRow) {
        let next = 0;
        function page(limit) {
            const end = Math.min(entries.length, limit);
            while (next < end) body.append(makeRow(entries[next++]));
            if (next >= entries.length) return;
            const btn = V.mkButton('Show more · ' + (entries.length - next) + ' remaining', () => {
                const first = next;
                btn.remove();
                page(first + 60);
                V.revealed.set(title, next);
                body.children[first]?.focus();
            });
            btn.dataset.showMore = title;
            body.append(btn);
        }
        page(V.revealed.get(title) || 60);
    }

    function systemRows(title, entries, open = true) {
        const section = V.mkSection(title, entries.length, open);
        pagedRows(section.body, title, entries, entry => siteRow(entry));
        if (!entries.length) section.body.append(V.mkEl('p', 'arch-muted', 'No supported operations in this scope.'));
        V.inspectorBody.append(section.details);
    }

    function renderSystem(view) {
        V.inspectorBody.append(systemSummary(view));
        if (view.id === 'control') {
            controlLegend();
            renderOccurrences(V.currentState()?.activeRecording);
        }
        const section = V.mkSection('Participating organs', view.groups.length, true);
        for (const group of view.groups) section.body.append(V.hitRow(group.name, 'Organ',
            (group.paths || []).join(', '), '', () => V.selectOrgan(group.id)));
        V.inspectorBody.append(section.details);
        for (const layer of view.layers) systemRows(V.layerNames[layer], view.entries.filter(e => e.layer === layer));
        if (view.gaps.length) systemRows('Unresolved ends', view.gaps, false);
    }

    function systemSummary(view) {
        const summary = V.mkEl('div', 'organism-hero-card organism-system-card');
        summary.dataset.systemOverview = view.id;
        summary.append(V.mkEl('h4', '', view.title), V.mkEl('p', 'organism-hero-summary', view.question),
            V.factRow('Organ count', String(view.groups.length)));
        if (view.id === 'transport' && !view.entries.length) {
            summary.append(V.mkEl('p', 'organism-hit-sub', 'No recognized transport in this scope. The code may use unsupported mechanisms.'),
                V.mkButton('Browse organs and source files', V.openOutline));
        }
        if (view.entries.length > 40) summary.append(V.mkEl('p', 'arch-muted',
            'The map prioritizes the selected route and larger bundles. All operations are listed below.'));
        for (const [role, points] of view.roles) summary.append(V.factRow(role, String(points.length)));
        summary.append(V.factRow('External endpoints', view.external.map(e => e.peer).join(', ') || 'None resolved'),
            V.factRow('Gaps', String(view.gaps.length) + ' known · static coverage is partial'));
        if (view.id === 'protection') appendProtectionCoverage(summary, view);
        if (view.id === 'structure') summary.append(backboneButton());
        return summary;
    }

    function appendProtectionCoverage(summary, view) {
        const reached = V.reachedChecks();
        summary.append(V.mkEl('p', 'arch-muted', 'Checks require a recognized predicate and an explicit exit in the local body. Select a port for its coverage.'));
        if (reached) summary.append(V.factRow('Reached in this recording', reached.size + ' of ' + view.entries.length +
            ' sites · other checks are code context'));
    }

    function backboneButton() {
        const spine = V.mkButton('Foundation Backbone', () => V.inspectMember(null, 'backbone', { id: 'backbone:spine' }), 'arch-btn');
        spine.dataset.systemBackbone = '';
        return spine;
    }

    function renderSubjectLinks(bus, topic, snapId) {
        const branches = V.participation().rows.filter(e => e.layer === 'transport' && e.bus?.id === bus.id &&
            (e.subject.id === topic.id || e.listener?.id === topic.id));
        const section = V.mkSection('Routing evidence', branches.length, true);
        section.details.dataset.routing = topic.subject;
        note(section.body, 'Source candidates only. Observed receipt requires linked delivery evidence in a recording.');
        for (const branch of branches) section.body.append(routingBlock(bus, branch, snapId));
        V.inspectorBody.append(section.details);
    }

    function note(body, text) {
        body.append(V.mkEl('p', 'organism-hero-summary', text));
    }

    function routingBlock(bus, branch, snapId) {
        const { sender, subject, site, listener } = branch;
        const block = V.mkEl('div', 'organism-hero-card organism-system-card');
        if (sender) block.append(V.factButton(M.fact('Publisher · ' + (sender.code?.subjectExpression || subject.subject) +
            ' → ' + subject.subject, sender), snapId));
        if (listener) note(block, M.matchReason(subject, listener));
        if (branch.gap) note(block, branch.gap);
        if (site) appendRegistrationEvidence(block, bus, branch, snapId);
        block.append(siteRow(branch));
        return block;
    }

    function appendRegistrationEvidence(block, bus, { site, listener, subject }, snapId) {
        block.append(V.factButton(M.fact('Registration · ' + (site.code?.subjectExpression || (listener || subject).subject), site), snapId));
        note(block, M.deliveryRule(bus, site));
        const fn = V.visibleIdx.functionsById.get(site.code?.handlerId);
        if (fn) block.append(V.factButton(M.fact('Handler · ' + fn.name, fn.sourceLocation, 'function'), snapId));
        else note(block, 'Handler unresolved · ' + (site.code?.callback || 'unknown'));
    }

    function controlLegend() {
        const legend = V.mkEl('div', 'organism-flow-block');
        legend.append(V.factRow('→ Direct call', 'A call site leads to a function. A return leads back to its caller.'),
            V.factRow('⇢ Deferred work', 'Registration or enqueue enables later execution. Separate lanes imply no order.'),
            V.factRow('↳ Causal parent', 'A recorded parent span identifies the parent of this occurrence.'));
        V.inspectorBody.append(legend);
    }

    function followOperation(entry, title) {
        const button = V.mkButton(title, () => {
            const previous = V.selection?.kind === 'systemSite' ? V.selection.item :
                V.selection?.kind === 'organPort' ? V.selection.item.target.item : null;
            const back = [...previous?.back || [], previous?.id].filter(Boolean).slice(-24);
            showSite({ ...entry, back });
        });
        button.dataset.followOperation = entry.label;
        return button;
    }

    function renderOccurrences(recording, fn = null) {
        if (!recording || recording.snapshotId !== V.currentSnapshotId()) return;
        const spans = recording.spans.filter(s => !fn || s.resolution?.functionId === fn.id);
        if (!spans.length) return;
        const section = V.mkSection('Recorded occurrences · ' + recording.name, spans.length, true);
        section.body.append(V.mkEl('p', 'arch-muted', 'Each span is a separate occurrence. Siblings have no implied order.'));
        appendOccurrencePages(section.body, spans);
        V.inspectorBody.append(section.details);
    }

    function appendOccurrencePages(body, spans) {
        let cursor = 0;
        function page() {
            const limit = Math.min(spans.length, cursor + 40);
            while (cursor < limit) body.append(occurrenceRow(spans[cursor++]));
            if (cursor < spans.length) {
                const button = V.mkButton('More occurrences', () => { button.remove(); page(); });
                body.append(button);
            }
        }
        page();
    }

    function occurrenceRow(span) {
        const parent = span.parentSpanId ? span.traceId + ':' + span.parentSpanId : 'unknown';
        const row = V.hitRow(span.name, span.isRetryAttempt ? 'Retry ' + (span.attemptNumber || '') :
            span.isWaitingInterval ? 'Wait' : 'Span', span.spanKey + ' · ↳ Parent ' + parent, '', () => {
                V.pausePlayback();
                V.seekTo(span.startOffsetMs);
                V.inspectMember(null, 'span', { ...span, id: span.spanKey });
            });
        row.dataset.occurrence = span.spanKey;
        row.classList.add('organism-flow-lane');
        return row;
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
