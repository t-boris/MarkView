// Code Organism view: atlas counts, cells and the organ selection with its cutaway.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderAtlasCounts = renderAtlasCounts;
    V.roleRows = roleRows;
    V.jobRow = jobRow;
    V.renderCell = renderCell;
    V.renderCellPart = renderCellPart;
    V.findOrgan = findOrgan;
    V.selectOrgan = selectOrgan;
    V.inspectMember = inspectMember;
    V.dismissCutaway = dismissCutaway;
    V.closeCutaway = closeCutaway;
    V.directionLabel = directionLabel;
    V.openCutaway = openCutaway;
    V.renderOrganPort = renderOrganPort;

    function renderAtlasCounts(groupId = null) {
        const st = V.currentState(), full = st.model;
        if (!full) return;
        const filtered = V.isFolderFiltered || !V.isAllLayersEnabled() || V.atlasFocus || V.neighborFocus;
        let visibility = null;
        if (filtered) {
            const layers = M.evaluateLayerVisibility(V.visibleModel, V.currentLayerFilterArg());
            const focus = M.evaluateFocusVisibility(V.visibleModel, layers, V.atlasFocus);
            visibility = M.combineVisibility(focus, M.evaluateNeighborIsolation(V.visibleModel, V.neighborFocus));
            visibility.focus = V.atlasFocus;
        }
        const snap = full.snapshotId;
        const selectedRecording = st.comparison ? V.scenarioRecord : st.activeRecording;
        const recording = selectedRecording?.snapshotId === snap ? selectedRecording : null;
        const metrics = M.atlasCounts(full, groupId, visibility, recording);
        const profile = full.anatomy?.profile || {};
        const inclusion = profile.includesTestsAndDocs || profile.excludedSummary?.startsWith('Showing all') ?
            'Tests and docs included' : profile.includesTestsAndDocs === false ? 'Tests and docs excluded' : 'Test and doc coverage unknown';
        const summary = V.mkEl('div', 'organism-count-summary');
        summary.append(V.mkEl('strong', '', 'Size and coupling'),
            V.mkEl('div', 'arch-path', snap + ' · ' + inclusion),
            V.mkEl('div', 'organism-hit-sub', (filtered ? 'Visible / snapshot total · ' : '') +
                'Source structure · + means the full count is unknown.'));
        const grid = V.mkEl('div', 'organism-kpi-grid');
        const disclosure = V.mkEl('div', 'organism-count-disclosure');
        const list = V.mkSection('Boundaries and dependencies', '', false);
        function count(metric) {
            if (metric.name === 'Recorded message events' && !recording) return 'Unknown';
            return (filtered ? metric.visible + ' / ' : '') + metric.total + (metric.unknown ? '+' : '');
        }
        function rows(body, metric) {
            if (metric.name === 'Recorded message events') {
                body.append(V.mkEl('p', 'arch-muted', recording ?
                    'Recorded observation · ' + (recording.id || recording.name || snap) + ' · sends and receives counted separately.'
                    : 'No recording bound to this snapshot.'));
            }
            if (!metric.rows.length) body.append(V.mkEl('p', 'arch-muted', 'None identified in this scope.'));
            for (const row of metric.rows) {
                const details = V.deferredSection(row.title, filtered ? row.visible ? 'Visible' : 'Filtered' : '',
                    el => V.evidenceRows(el, row.facts, snap));
                details.dataset.participant = row.id;
                body.append(details);
            }
        }
        for (const [i, metric] of metrics.entries()) {
            if (i < 4) {
                const tile = V.mkButton('', () => {
                    const wasOpen = tile.getAttribute('aria-expanded') === 'true';
                    grid.querySelectorAll('button').forEach(b => b.setAttribute('aria-expanded', 'false'));
                    disclosure.replaceChildren();
                    if (wasOpen) return;
                    tile.setAttribute('aria-expanded', 'true');
                    rows(disclosure, metric);
                }, 'organism-kpi-tile');
                tile.append(V.mkEl('span', 'organism-kpi-val', count(metric)), V.mkEl('span', 'organism-kpi-lbl', metric.name));
                tile.setAttribute('aria-expanded', 'false');
                tile.dataset.metric = metric.name;
                grid.append(tile);
            } else {
                const details = V.deferredSection(metric.name, count(metric), body => rows(body, metric));
                details.dataset.metric = metric.name;
                list.body.append(details);
            }
        }
        const partial = metrics.find(m => m.name === 'Files with limited analysis');
        if (partial?.total) summary.append(V.mkEl('div', 'organism-hit-sub',
            'Partial analysis · file only for ' + partial.total + '. Unrecognized functions are unknown.'));
        summary.append(grid, disclosure, list.details);
        V.inspectorBody.append(summary);
    }

    function roleRows(parent, roles, groupId) {
        for (const r of roles) {
            const site = r.site;
            const address = site.filePath ? site.filePath + (site.line ? ':' + site.line : '') : site.moduleId;
            const row = V.hitRow(r.label, r.name, address, '', () => inspectMember(groupId, 'atlasRole', r));
            row.dataset.atlasRole = r.name;
            row.dataset.sourceId = r.sourceId;
            parent.append(row);
        }
    }

    function jobRow(job, groupId) {
        const row = V.hitRow(job.name, 'Suggested', job.reason, '', () => inspectMember(groupId, 'atlasJob', job));
        row.dataset.atlasJob = job.name;
        return row;
    }

    function renderCell(cell, group) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.dataset.atlasCell = cell.id;
        const scope = cell.functions.some(fn => fn.sourceLocation) ?
            cell.functions.length === 1 ? 'Function' : 'Cooperating functions' : cell.files.length ? 'File' : 'Module';
        hero.append(V.mkEl('span', 'organism-kind-pill', 'Suggested cell · ' + scope),
            V.mkEl('h4', '', cell.name), V.mkEl('p', 'organism-hero-summary', cell.responsibility),
            V.mkEl('div', 'arch-path', group.name + ' · ' + (cell.files.map(f => f.filePath).join(' + ') || 'Module only')));
        V.inspectorBody.append(hero);
        V.whyHere([M.fact('Grouped by resolved calls, registration or available declaration scope.', null, 'suggestion', 'Heuristic'),
            ...cell.facts]);
        V.systemParticipation(null, cell);
        const trigger = cell.triggers.filter(r => r.name !== 'Public method');
        V.inspectorBody.append(V.factRow('Trigger', (trigger.length ? trigger : cell.triggers).map(r => r.label).join(', ') || 'Unknown'));
        if (cell.jobs.length) {
            const jobs = V.mkSection('Cooperating operations', cell.jobs.length, true);
            for (const job of cell.jobs) jobs.body.append(jobRow(job, group.id));
            V.inspectorBody.append(jobs.details);
        }
        function roles(title, sites, open = true) {
            const section = V.mkSection(title, sites.length, open);
            roleRows(section.body, sites, group.id);
            if (!sites.length) section.body.append(V.mkEl('p', 'arch-muted', 'Unknown · no supported site.'));
            V.inspectorBody.append(section.details);
        }
        for (const [label, direction] of [['Inbound receptors', 'inbound'], ['Outbound ports', 'outbound'],
            ['Bidirectional requests and replies', 'bidirectional']]) {
            roles(label, cell.roles.filter(r => r.direction === direction));
        }
        roles('Operations and roles', cell.roles.filter(r => !r.direction && r.name !== 'Owned state'));
        roles('Owned state', cell.roles.filter(r => r.name === 'Owned state'));
        V.renderMessageLinks(site => cell.roles.some(r => r.site.filePath === site.filePath && r.site.line === site.line));
        for (const file of cell.files) {
            V.inspectorBody.append(V.hitRow(file.name, 'Source file', file.filePath, '', () => inspectMember(group.id, 'file', file)));
        }
    }

    function renderCellPart(hit, group, snapId) {
        const item = hit.item;
        const detail = M.atlasAnatomy(V.visibleModel, V.visibleIdx, group);
        const cell = detail.cells.find(c => c.id === item.cellId);
        if (cell) V.inspectorBody.append(V.mkButton('← Cell · ' + cell.name, () => inspectMember(group.id, 'atlasCell', cell),
            'arch-btn organism-cell-back'));
        const hero = V.mkEl('div', 'organism-hero-card');
        if (hit.kind === 'atlasRole') {
            hero.dataset.selectedRole = item.name;
            hero.append(V.mkEl('span', 'organism-kind-pill', item.name + (item.direction ? ' · ' + item.direction : '')),
                V.mkEl('h4', '', item.label), V.factButton(item.site, snapId));
            V.inspectorBody.append(hero);
            hero.append(V.exploreButton({ label: item.label, source: item.site }));
            V.whyHere(item.facts);
            for (const { entry, point } of V.participation().bySite.get(M.siteKey(item.site)) || []) {
                V.inspectorBody.append(V.siteRow(entry, point));
            }
            const same = detail.roles.filter(r => r.sourceId === item.sourceId && r.id !== item.id);
            if (same.length) {
                V.inspectorBody.append(V.mkEl('h5', '', 'Other roles at this site'));
                roleRows(V.inspectorBody, same, group.id);
            }
            const file = detail.files.find(f => f.filePath === item.site.filePath);
            if (file) V.inspectorBody.append(V.mkButton('All roles in ' + file.name, () => inspectMember(group.id, 'file', file)));
            if (cell) for (const job of cell.jobs) V.inspectorBody.append(jobRow(job, group.id));
            return;
        }
        hero.dataset.selectedJob = item.name;
        hero.append(V.mkEl('span', 'organism-kind-pill', 'Suggested group · Heuristic'), V.mkEl('h4', '', item.name),
            V.mkEl('p', 'organism-hero-summary', item.reason));
        V.inspectorBody.append(hero);
        V.whyHere(item.facts);
        V.inspectorBody.append(V.mkEl('h5', '', 'Possible order · direct calls'));
        for (const { fn, call } of item.steps) {
            V.inspectorBody.append(V.factButton(M.symbol(fn), snapId), V.factButton(M.fact(call.expression, call.source), snapId));
            if (call.use === 'stringFromData') V.inspectorBody.append(V.factRow('Conversion', 'Message bytes → string'));
        }
        if (item.steps.length > 1) V.inspectorBody.append(V.mkEl('p', 'arch-muted', 'Caller order is unknown.'));
        V.inspectorBody.append(V.factButton(M.symbol(item.fn), snapId),
            V.factButton(M.fact('Write · ' + item.change.expression, item.change.source), snapId),
            V.mkEl('h5', '', 'State owner'), V.factButton(M.fact('Package map · ' + item.change.name, item.change.declaration), snapId));
    }

    // ---- Atlas organ selection. The scene and outline pass only snapshot IDs.
    /** @type {string|null} */ V.cutawayId = null;

    function findOrgan(id) {
        const anatomy = V.visibleModel && V.visibleModel.anatomy;
        return id && anatomy && (anatomy.organGroups || []).find(group => group.id === id);
    }

    function selectOrgan(id, parentId = null) {
        const group = findOrgan(id);
        if (!group) return;
        if (V.cutawayId && V.cutawayId !== id) dismissCutaway();
        if (V.shellMode !== 'shell') V.setShellMode('shell', { fitAfterExit: false });
        inspectMember(parentId, 'organ', group);
    }

    function inspectMember(organId, kind, item) {
        const hit = { kind, id: item.id, item, organId };
        V.selectAndInspect(hit, { focusCamera: false });
        V.inspectorBody.scrollTop = 0;
    }

    function dismissCutaway() {
        V.cutawayId = null;
        V.cutaway.hidden = true;
        V.cutaway.replaceChildren();
    }

    function closeCutaway() {
        const id = V.cutawayId;
        dismissCutaway();
        selectOrgan(id);
        const button = V.inspectorBody.querySelector('[data-organism-control="open-cutaway"]');
        if (button instanceof HTMLElement) button.focus();
    }

    function directionLabel(direction) {
        return direction === 'inbound' ? '↘ In' : direction === 'outbound' ? '↗ Out' : '↕ In / out';
    }

    // An orthographic section on the stage leaves the underlying orbit, zoom and layout intact.
    // Its membrane has no picking surface. Each button targets an actual element in the model.
    function openCutaway(group, rebuilding = false) {
        const detail = M.atlasAnatomy(V.visibleModel, V.visibleIdx, group);
        V.cutawayId = group.id;
        const header = V.mkEl('header', 'organism-section-head');
        const close = V.mkButton('Close cutaway', closeCutaway, 'arch-btn', 'Restore the selected organ (Esc)');
        close.dataset.organismControl = 'close-cutaway';
        header.append(V.mkButton(group.name, () => selectOrgan(group.id), 'organism-crumb-btn'), close);
        const membrane = V.mkEl('div', 'organism-membrane');
        function pick(kind, item, label, className, title) {
            const button = V.mkButton(label, () => inspectMember(group.id, kind, item), className, title);
            button.dataset.pickId = item.id;
            button.dataset.pickKind = kind;
            return button;
        }
        function rim(ports, name) {
            if (!ports.length) return;
            const edge = V.mkEl('div', 'organism-rim');
            edge.setAttribute('aria-label', name);
            ports.forEach(port => {
                const label = directionLabel(port.direction) + ' · ' + port.title;
                edge.append(pick('organPort', port, label, 'organism-rim-port', label));
            });
            membrane.append(edge);
        }
        rim(detail.ports.filter(p => p.direction !== 'outbound'), 'Inputs and bidirectional ports');
        const tissue = V.mkEl('div', 'organism-tissue');
        detail.modules.forEach(mod => {
            const cluster = V.mkEl('div', 'organism-cell-cluster');
            cluster.append(pick('module', mod, mod.modulePath, 'organism-module-name', mod.modulePath));
            const cells = V.mkEl('div', 'organism-cell-grid');
            (V.visibleIdx.filesByModule.get(mod.id) || []).forEach(file => {
                cells.append(pick('file', file, file.name, 'organism-cut-cell', file.filePath));
            });
            cluster.append(cells);
            tissue.append(cluster);
        });
        membrane.append(tissue);
        const units = V.mkEl('div', 'organism-internal-links organism-behavior-list');
        units.append(V.mkEl('strong', '', 'Behavioral cells'));
        for (const cell of detail.cells) {
            const button = pick('atlasCell', cell, cell.name, 'organism-cut-link', cell.responsibility);
            button.dataset.cellSystems = V.cellSystems(cell).join(' ');
            units.append(button);
        }
        membrane.append(units);
        if (detail.links.length) {
            const links = V.mkEl('div', 'organism-internal-links');
            links.append(V.mkEl('strong', '', 'Internal connections'));
            detail.links.forEach(link => {
                const kind = link.kind === 'vessel' ? 'Modules' : 'Files';
                links.append(pick(link.kind, link.item, kind + ' · ' + link.title, 'organism-cut-link', link.title));
            });
            membrane.append(links);
        }
        rim(detail.ports.filter(p => p.direction === 'outbound'), 'Outputs');
        V.cutaway.replaceChildren(header, membrane);
        V.cutaway.hidden = false;
        V.cutaway.scrollTop = 0;
        if (rebuilding) return;
        selectOrgan(group.id);
        close.focus();
    }

    function renderOrganPort(port, snapId) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.dataset.portId = port.id;
        hero.append(V.mkEl('span', 'organism-kind-pill', 'Membrane port · ' + port.direction));
        hero.append(V.mkEl('h4', '', port.title));
        const site = port.site;
        if (site && site.filePath) {
            const address = site.filePath + (site.line ? ':' + site.line : '');
            hero.append(V.mkButton(address, () => V.openSource(site.filePath, site.line, undefined, snapId), 'arch-btn arch-path'));
        }
        V.inspectorBody.append(hero);
        const target = port.target;
        if (!['systemSite', 'entryPoint', 'function', 'messageSubject'].includes(target.kind)) {
            hero.append(V.exploreButton({ label: port.title, source: site, moduleId: target.item.moduleId }));
        }
        if (target.kind === 'systemSite') V.renderSite(target.item, snapId);
        else if (target.kind === 'entryPoint') V.renderEntryPointInspector(target.item, snapId);
        else if (target.kind === 'externalExchange') V.renderExternalExchangeInspector(target.item, snapId);
        else if (target.kind === 'function') V.renderFunctionInspector(target.item, snapId);
        else if (target.kind === 'messageSubject') V.renderMessageSubjectInspector(target.item, snapId);
        else V.renderVesselInspector(target.item, target.kind, snapId);
    }
})(window['MVOrganismView'], window['MVOrganism']);
