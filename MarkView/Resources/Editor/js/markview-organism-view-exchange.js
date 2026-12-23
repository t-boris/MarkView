// Code Organism view: the inspector page of an external exchange.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderExternalExchangeInspector = renderExternalExchangeInspector;

    /**
     * Render rich External I/O Boundary inspector (direction, peer kind, data format,
     * wire representation, connected modules, isolation, signal tracing, and source evidence).
     * @param {any} ex
     * @param {string|null} snapId
     */
    function renderExternalExchangeInspector(ex, snapId) {
        if (!ex || !V.visibleIdx) return;
        const dark = V.isDark();
        const ps = M.protocolStyle(ex.transport, dark);

        appendHero(ex, ps);
        V.whyHere(M.edgeFacts(ex, V.visibleIdx));
        appendFormatCard(ex, ps);

        const connected = ex.connectedModuleIds || [];
        const evidence = ex.evidence || [];
        V.inspectorBody.append(V.kpiGrid([
            { label: 'Modules', value: String(connected.length), sub: 'connected', color: ps.color },
            { label: 'Evidence', value: String(evidence.length), sub: 'code sites', color: dark ? '#38e8d8' : '#0c988b' }
        ]));

        appendActions(ex);
        appendSourcePorts(ex);
        appendSecurityCard(ex, dark);
        appendConnectedModules(connected, dark);
        appendRelatedFlows(ex);
        appendSourceEvidence(evidence, snapId);
    }

    function directionText(direction) {
        if (direction === 'inbound') return '↘ Inbound Input';
        return direction === 'outbound' ? '↗ Outbound Output' : '⇄ Bidirectional I/O';
    }

    function appendHero(ex, ps) {
        const meta = M.peerKindMeta(ex.peerKind);
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = ps.color;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', directionText(ex.direction));
        pill.style.borderColor = ps.color;
        pill.style.color = ps.color;
        head.append(pill, V.mkEl('span', 'organism-mini-badge', meta.label));
        hero.append(head);
        hero.append(V.mkEl('h4', '', meta.icon + ' ' + (ex.peerName || ex.id)));
        if (ex.summary) hero.append(V.mkEl('p', 'organism-hero-summary', ex.summary));
        V.inspectorBody.append(hero);
    }

    /** Wire / Data Format + Transport Highlight Card. */
    function appendFormatCard(ex, ps) {
        const formatCard = V.mkEl('div', 'organism-format-box');
        formatCard.style.borderColor = ps.color;
        formatCard.append(V.mkEl('span', 'organism-format-label', 'Wire / Data Format'));
        formatCard.append(V.mkEl('code', 'organism-format-value', ex.dataFormat || ps.label));
        const protoSub = V.mkEl('div', 'organism-hit-sub', 'Transport: ' + ps.symbol + ' ' + ps.label + ' (' + ps.anatomyName + ')');
        formatCard.append(protoSub);
        V.inspectorBody.append(formatCard);
    }

    /** Quick Action Row: Center + Isolate + Trace Signal. */
    function appendActions(ex) {
        const isStim = V.stimulatedTargetId === ex.id;
        const isIso = Boolean(V.neighborFocus && V.neighborFocus.kind === 'externalExchange' && V.neighborFocus.id === ex.id);
        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('⌖ Center', function () {
            if (V.sceneApi) V.sceneApi.focusExternalExchange(ex.id);
        }, 'arch-btn', 'Fly camera directly to this external interface'));
        actions.append(V.mkButton(isIso ? '◎ Show All' : '◎ Isolate', function () {
            V.setNeighborFocus(isIso ? null : { kind: 'externalExchange', id: ex.id });
        }, 'arch-btn' + (isIso ? ' on' : ''), 'Dim everything except this interface and connected modules'));
        actions.append(V.mkButton(isStim ? '⚡ Stop Trace' : '⚡ Trace Signal', function () {
            if (isStim) V.clearStimulation();
            else V.stimulateTarget(ex.id);
        }, 'arch-btn organism-primary-btn'));
        V.inspectorBody.append(actions);
    }

    function appendSourcePorts(ex) {
        const sources = new Set((ex.evidence || []).map(M.siteKey));
        const operations = V.participation().exchange.entries.filter(item => sources.has(M.siteKey(item.points[0].source)));
        if (operations.length) V.systemRows('Source ports and checks', operations);
        else V.inspectorBody.append(V.mkEl('p', 'arch-muted', 'No operation resolved at these sites. Only module-level hints are available.'));
    }

    /** Security Protection Card for External Boundary Interface (DEC-019, DEC-021). */
    function appendSecurityCard(ex, dark) {
        const secForEx = V.visibleModel && V.visibleModel.anatomy && V.visibleModel.anatomy.security;
        if (!secForEx) return;
        const assess = (secForEx.boundaryAssessments || []).find(function (a) { return a.exchangeId === ex.id; });
        if (!assess) return;
        const stMeta = M.SECURITY_STATUS_META[assess.status] || M.SECURITY_STATUS_META.partial;
        const sCol = dark ? stMeta.colorDark : stMeta.colorLight;
        const secCard = V.mkEl('div', 'organism-diff-card');
        secCard.style.borderLeftColor = sCol;
        const sTop = V.mkEl('div', 'organism-hit-top');
        sTop.append(V.mkEl('span', 'organism-hit-title', 'Security hints · module scope'));
        const sB = V.mkEl('span', 'organism-mini-badge', 'Heuristic');
        sB.style.borderColor = sCol;
        sB.style.color = sCol;
        sTop.append(sB);
        secCard.append(sTop);
        if (assess.gapSummary) {
            secCard.append(V.mkEl('div', 'organism-sec-gap-line', assess.gapSummary));
        } else {
            secCard.append(V.mkEl('div', 'organism-hit-sub', (assess.controlIds || []).length + ' module hints. Inspect a source port for check evidence.'));
        }
        secCard.append(V.mkButton('Inspect Boundary Shield', function () {
            V.selectAndInspect({ kind: 'securityBoundary', id: assess.exchangeId, item: assess }, { focusCamera: true });
        }, 'arch-btn organism-btn-xs'));
        V.inspectorBody.append(secCard);
    }

    /** Connected Internal Modules. */
    function appendConnectedModules(connected, dark) {
        if (!connected.length) return;
        const sec = V.mkSection('Connected Modules', connected.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        const organsMap = (V.visibleModel && V.visibleModel.anatomy && V.visibleModel.anatomy.organs) || {};
        connected.forEach(function (mid) {
            const mod = V.visibleIdx.modulesById.get(mid);
            if (mod) list.append(moduleRow(mod, organsMap[mod.id], dark));
        });
        sec.body.append(list);
        V.inspectorBody.append(sec.details);
    }

    function moduleRow(mod, oa, dark) {
        const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
        const btn = V.mkButton('', function () {
            V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
        }, 'organism-hotspot-row');
        btn.style.borderLeftColor = pal.membrane;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', mod.name));
        top.append(V.mkEl('span', 'organism-mini-badge', pal.label));
        btn.append(top, V.mkEl('div', 'organism-hit-sub', (oa && oa.organRole ? oa.organRole + ' · ' : '') + M.formatCompactNumber(mod.loc) + ' LOC'));
        return btn;
    }

    /** Related Live Flows touching this external interface. */
    function appendRelatedFlows(ex) {
        const relatedFlows = ((V.visibleModel && V.visibleModel.anatomy && V.visibleModel.anatomy.vitalFlows) || []).filter(function (fl) {
            return fl.inboundExchangeId === ex.id || (fl.outboundExchangeIds || []).indexOf(ex.id) >= 0;
        });
        if (!relatedFlows.length) return;
        const sec = V.mkSection('Related Live Flows', relatedFlows.length, true);
        const flList = V.mkEl('div', 'organism-card-list');
        relatedFlows.forEach(function (fl) {
            flList.append(flowButton(fl));
        });
        sec.body.append(flList);
        V.inspectorBody.append(sec.details);
    }

    function flowButton(fl) {
        const isCur = V.activeFlowId === fl.id;
        return V.mkButton((isCur ? '● ' : '▸ ') + (fl.title || fl.entryPointName || fl.id), function () {
            V.activeFlowId = isCur ? 'all' : fl.id;
            V.stimulatedTargetId = null;
            V.clearStimBtn.hidden = true;
            V.flowSelect.value = V.activeFlowId;
            if (V.sceneApi) V.sceneApi.setVitalFlow(V.activeFlowId, null, V.vitalFlowPlaying);
            V.renderInspector();
        }, 'organism-flow-card' + (isCur ? ' is-active' : ''));
    }

    /** Evidence lines. */
    function appendSourceEvidence(evidence, snapId) {
        if (!evidence.length) return;
        const sec = V.mkSection('Source Evidence', evidence.length, true);
        evidence.forEach(function (ev) {
            const card = V.mkEl('div', 'organism-evidence-card');
            const locBtn = V.mkButton((ev.filePath || '') + ':' + (ev.line || 1), function () {
                V.openSource(ev.filePath, ev.line || 1, undefined, snapId);
            }, 'arch-link organism-evidence-link');
            card.append(locBtn);
            if (ev.snippet) card.append(V.mkEl('code', 'organism-snippet', ev.snippet));
            sec.body.append(card);
        });
        V.inspectorBody.append(sec.details);
    }
})(window['MVOrganismView'], window['MVOrganism']);
