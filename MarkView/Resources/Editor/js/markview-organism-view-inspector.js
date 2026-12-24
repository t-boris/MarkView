// Code Organism view: the inspector frame, its shared sections and search results.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.syncInspectorHeader = syncInspectorHeader;
    V.factRow = factRow;
    V.meterRow = meterRow;
    V.kpiGrid = kpiGrid;
    V.mkSection = mkSection;
    V.renderInspector = renderInspector;

    // ------------------------------------------------------------------ Inspector & Mapping Editor

    function syncInspectorHeader() {
        V.mappingsBtn.setAttribute('aria-pressed', String(V.inspectorMode === 'mappings'));
        V.mappingsBtn.classList.toggle('on', V.inspectorMode === 'mappings');
        V.outlineBtn.hidden = !V.visibleModel || V.inspectorMode === 'mappings';
        V.inspectorTitle.textContent = V.inspectorMode === 'mappings' ? 'Trace-to-Source Mappings' :
            V.selection?.kind === 'outline' ? 'Anatomy' : 'System Inspector';
        V.inspectorBackBtn.hidden = V.inspectorMode === 'mappings' || !V.selection;
        V.inspectorClearIsoBtn.hidden = !V.neighborFocus;
        V.searchBar.hidden = V.inspectorMode === 'mappings';
    }

    /**
     * Render a key-value fact row.
     * @param {string} label
     * @param {string} value
     */
    function factRow(label, value) {
        const row = V.mkEl('div', 'arch-row');
        row.append(V.mkEl('span', '', label), V.mkEl('span', 'organism-fact-val', value));
        return row;
    }

    /**
     * Render a compact progress/complexity bar.
     * @param {string} label
     * @param {number} pct
     * @param {string} color
     */
    function meterRow(label, pct, color) {
        const wrap = V.mkEl('div', 'organism-meter');
        const head = V.mkEl('div', 'organism-meter-head');
        head.append(V.mkEl('span', '', label), V.mkEl('span', 'organism-fact-val', Math.round(pct) + '%'));
        const track = V.mkEl('div', 'organism-meter-track');
        const fill = V.mkEl('div', 'organism-meter-fill');
        fill.style.width = Math.max(2, Math.min(100, pct)) + '%';
        fill.style.background = color;
        track.append(fill);
        wrap.append(head, track);
        return wrap;
    }

    /**
     * Create a KPI metric tile grid (adapts between 2 and 4 columns via CSS container queries).
     * @param {Array<{ label: string, value: string, sub?: string, color?: string }>} items
     */
    function kpiGrid(items) {
        const grid = V.mkEl('div', 'organism-kpi-grid');
        items.forEach(function (it) {
            const tile = V.mkEl('div', 'organism-kpi-tile');
            if (it.color) tile.style.borderTopColor = it.color;
            tile.append(V.mkEl('div', 'organism-kpi-val', it.value));
            tile.append(V.mkEl('div', 'organism-kpi-lbl', it.label));
            if (it.sub) tile.append(V.mkEl('div', 'organism-kpi-sub', it.sub));
            grid.append(tile);
        });
        return grid;
    }

    /**
     * Create a clean native collapsible section (`<details>` / `<summary>`, no heading inside `<summary>`).
     * @param {string} title
     * @param {string|number=} count
     * @param {boolean=} openByDefault
     */
    function mkSection(title, count, openByDefault) {
        const details = /** @type {HTMLDetailsElement} */ (document.createElement('details'));
        details.className = 'organism-section';
        if (openByDefault !== false) details.open = true;
        const summary = document.createElement('summary');
        summary.className = 'organism-section-sum';
        summary.append(V.mkEl('span', 'organism-section-title', title));
        if (count !== undefined && count !== '') {
            summary.append(V.mkEl('span', 'organism-section-count', String(count)));
        }
        const body = V.mkEl('div', 'organism-section-body');
        details.append(summary, body);
        return { details: details, body: body };
    }

    /**
     * Render live search results inside the Inspector when the user types in the Quick Search bar.
     */
    function renderSearchResults() {
        const dark = V.isDark();
        const q = V.searchQuery.trim();
        const hits = M.searchOrganism(V.visibleModel, V.searchQuery, 32);
        const contentHits = V.contentSearch && V.contentSearch.query.toLowerCase() === q.toLowerCase() ? V.contentSearch.hits : [];
        appendSearchSummary(q, hits.length, contentHits.length);
        const subjectHits = matchingBusSubjects(q);

        if (!hits.length && !contentHits.length && !subjectHits.length) {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip', V.contentSearchPending
                ? 'No name matched. Searching inside files…'
                : 'Nothing matched: no module, file, function, subject or outside peer by name, and no file by its text.'));
            return;
        }

        if (hits.length) appendNameHits(hits, dark);
        if (subjectHits.length) appendSubjectHits(subjectHits, dark);
        appendContentSearchStatus();
        if (contentHits.length) appendContentHits(contentHits);
    }

    /** @param {string} q @param {number} names @param {number} files */
    function appendSearchSummary(q, names, files) {
        const header = V.mkEl('div', 'organism-search-meta');
        header.append(V.mkEl('span', '', names + (names === 1 ? ' name' : ' names') + ' and ' +
            V.countLabel(files, 'file', 'files') + ' by text for "' + q + '"'));
        V.inspectorBody.append(header);
        if (q.length >= 2) {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip',
                'The organism shows only what matches, with the files and modules that hold it. Clear the search to see everything again.'));
        }
    }

    /**
     * Bus subjects whose name or symbol contains the query.
     * @param {string} q
     * @returns {any[]}
     */
    function matchingBusSubjects(q) {
        const anatomy = (V.visibleModel && V.visibleModel.anatomy) || {};
        const lower = q.toLowerCase();
        return (anatomy.messageBuses || []).flatMap(function (/** @type {any} */ bus) {
            return (bus.subjects || []).filter(function (/** @type {any} */ sub) {
                return String(sub.subject).toLowerCase().indexOf(lower) >= 0 || String(sub.symbol || '').toLowerCase().indexOf(lower) >= 0;
            }).map(function (/** @type {any} */ sub) {
                return { bus: bus, subject: sub };
            });
        });
    }

    /** @param {any[]} hits @param {boolean} dark */
    function appendNameHits(hits, dark) {
        const list = V.mkEl('div', 'organism-card-list');
        hits.forEach(function (/** @type {any} */ hit) {
            list.append(V.hitRow(hit.title, hit.badge, hit.subtitle || '', dark ? hit.colorDark : hit.colorLight, function () {
                V.selectAndInspect({ kind: hit.kind, id: hit.id, item: hit.item }, {
                    focusCamera: true,
                    stimulate: hit.kind === 'externalExchange'
                });
            }));
        });
        V.inspectorBody.append(list);
    }

    /** @param {any[]} subjectHits @param {boolean} dark */
    function appendSubjectHits(subjectHits, dark) {
        const ps = M.protocolStyle('messageBus', dark);
        const sec = mkSection('Subjects', subjectHits.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        subjectHits.slice(0, 40).forEach(function (entry) {
            list.append(subjectHitRow(entry, ps.color));
        });
        sec.body.append(list);
        V.inspectorBody.append(sec.details);
    }

    /** @param {{ bus: any, subject: any }} entry @param {string} color */
    function subjectHitRow(entry, color) {
        const sub = entry.subject;
        return V.hitRow(sub.subject, '↑' + (sub.publishers || []).length + ' ↓' + (sub.subscribers || []).length,
            entry.bus.displayName || '', color, function () {
                V.selectAndInspect({
                    kind: 'messageSubject', id: sub.id,
                    item: Object.assign({}, sub, { busId: entry.bus.id, busName: entry.bus.displayName })
                }, { focusCamera: false });
            });
    }

    /** Whether the search inside files is still running or failed. */
    function appendContentSearchStatus() {
        if (V.contentSearchPending) {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip', 'Searching inside files…'));
        } else if (V.contentSearch && V.contentSearch.error) {
            V.inspectorBody.append(V.mkEl('p', 'organism-error-text', V.contentSearch.error));
        }
    }

    /** @param {any[]} contentHits */
    function appendContentHits(contentHits) {
        const snapId = V.currentSnapshotId();
        const truncated = V.contentSearch && V.contentSearch.truncated;
        const sec = mkSection('Inside files', contentHits.length + (truncated ? '+' : ''), true);
        const list = V.mkEl('div', 'organism-card-list');
        /** @type {Map<string, any>} */ const filesByPath = new Map();
        (V.visibleModel.files || []).forEach(function (/** @type {any} */ f) { filesByPath.set(f.filePath, f); });
        contentHits.slice(0, 80).forEach(function (/** @type {any} */ hit) {
            const file = filesByPath.get(hit.filePath);
            if (file) list.append(contentHitRow(file, hit, snapId));
        });
        sec.body.append(list);
        if (contentHits.length > 80 || truncated) {
            sec.body.append(V.mkEl('p', 'arch-muted organism-tip', 'More files match; all of them are shown in the organism. Narrow the query to list them here.'));
        }
        V.inspectorBody.append(sec.details);
    }

    /** @param {any} file @param {any} hit @param {string|null} snapId */
    function contentHitRow(file, hit, snapId) {
        const wrap = V.mkEl('div', 'organism-content-hit');
        wrap.append(V.hitRow(file.name, hit.count + '×', hit.filePath + ':' + hit.line + '  ' + (hit.snippet || ''), '', function () {
            V.selectAndInspect({ kind: 'file', id: file.id, item: file }, { focusCamera: true });
        }));
        wrap.append(V.mkButton('↗', function () {
            V.openSource(hit.filePath, hit.line || 1, undefined, snapId);
        }, 'arch-btn organism-btn-xs', 'Open the first matching line in the editor'));
        return wrap;
    }

    /** Where the focused elements live, and what reaches beyond them. */
    function renderFocusContext() {
        if (!V.atlasFocus || !V.visibleModel || !['active', 'search', 'pinned'].includes(V.currentFocusLayer())) return;
        const homes = V.participation().homes;
        appendFocusHomes(homes);
        if (V.currentFocusLayer() === 'active') appendActiveElements();
        appendBeyondFocus(homes);
    }

    /** @param {Map<string, any>} homes home organ of each module */
    function appendFocusHomes(homes) {
        const groups = new Set(Array.from(V.atlasFocus.moduleIds, id => homes.get(id)).filter(Boolean));
        const label = Array.from(groups, group => group.name).join(', ');
        if (label) V.inspectorBody.append(V.mkEl('div', 'organism-hit-sub organism-focus-homes', 'Within · ' + label));
    }

    function appendActiveElements() {
        const active = mkSection('Active elements', V.activeEntries.size, !V.selection);
        for (const entry of V.activeEntries.values()) active.body.append(activeElementRow(entry));
        V.inspectorBody.append(active.details);
    }

    /** @param {any} entry */
    function activeElementRow(entry) {
        const item = V.entryItem(entry);
        if (!item) return V.mkEl('p', 'arch-muted', entry.id + ' · unavailable in this scope');
        return V.hitRow(V.entryName(entry), entry.kind, item.filePath || item.modulePath || '', '',
            () => V.selectAndInspect({ ...entry, item }, { focusCamera: true }));
    }

    /** @param {Map<string, any>} homes home organ of each module */
    function appendBeyondFocus(homes) {
        const links = (V.visibleModel.moduleVessels || []).filter(v =>
            V.atlasFocus.moduleIds.has(v.sourceModuleId) !== V.atlasFocus.moduleIds.has(v.targetModuleId));
        if (!V.continuations.length && !links.length) return;
        const section = mkSection('Beyond focus', V.continuations.length + links.length, !V.searchListOpen && !V.selection);
        section.details.dataset.continuations = '';
        for (const bundle of V.continuations) section.body.append(V.bundleRow(bundle));
        const name = id => homes.get(id)?.name || V.visibleIdx.modulesById.get(id)?.name || id;
        for (const link of links) section.body.append(V.hitRow(name(link.sourceModuleId) + ' → ' + name(link.targetModuleId),
            'Dependency', 'Static reference', '', () => V.inspectMember(null, 'vessel', link)));
        V.inspectorBody.append(section.details);
    }

    function renderInspector() {
        V.syncNavigationNote();
        V.projectSystems();
        syncCutaway();
        V.inspectorBody.textContent = '';
        V.callBoundary.hidden = true;
        if (showBoundaryEditor()) return;
        if (V.inspectorMode === 'mappings') {
            V.renderMappingsEditor();
        } else if (listsSearchResults()) {
            renderSearchResults();
            renderFocusContext();
        } else {
            renderFocusContext();
            renderInspected();
        }
    }

    function listsSearchResults() {
        return V.searchQuery.trim() && V.visibleModel && (V.searchListOpen || !V.selection);
    }

    /** The outline, or the page of the selection; with nothing selected, the overview. */
    function renderInspected() {
        if (V.selection?.kind === 'outline' && V.visibleModel) {
            V.renderOutline();
            return;
        }
        if (showsSystemLegend()) V.systemLegend();
        if (V.selection) renderSelectionInspector();
        else V.renderOverviewInspector();
    }

    /** Closes the cutaway once nothing is selected, and marks the selected and participating parts of an open one. */
    function syncCutaway() {
        if (!V.selection && V.cutawayId) V.dismissCutaway();
        if (V.cutawayId) V.cutaway.querySelectorAll('[data-pick-id]').forEach(markCutawayPart);
    }

    /** @param {Element} button */
    function markCutawayPart(button) {
        button.setAttribute('aria-pressed', String(button.getAttribute('data-pick-id') === V.selection.id));
        if (button instanceof HTMLElement && button.dataset.cellSystems) {
            button.dataset.participating = button.dataset.cellSystems.split(' ').filter(id => V.overlays.has(id))
                .map(id => V.layerNames[id]).join(' · ');
        }
    }

    /** Shows the open boundary editor while it still fits what is inspected; otherwise it is closed. */
    function showBoundaryEditor() {
        if (!V.boundaryEditor) return false;
        const st = V.currentState();
        if (editsSelectedOrgan() && boundaryEditorIsCurrent(st)) {
            V.inspectorBody.append(V.boundaryEditor.panel);
            V.boundaryEditor.update();
            return true;
        }
        V.boundaryEditor = null;
        return false;
    }

    function editsSelectedOrgan() {
        return V.selection?.kind === 'organ' && V.selection.id === V.boundaryEditor.group && V.inspectorMode === 'inspect';
    }

    /** @param {any} st */
    function boundaryEditorIsCurrent(st) {
        return !st?.activeRecording && !st?.comparison && V.boundaryEditor.token === st?.model?.boundaries?.token;
    }

    function showsSystemLegend() {
        const kind = V.selection?.kind;
        return V.visibleModel?.anatomy && (V.overlays.size || kind?.startsWith('system')) && kind !== 'messageRoute';
    }

    /** The page of the selection, under its navigation, focus actions and scenario step. */
    function renderSelectionInspector() {
        if (V.searchQuery.trim() && V.visibleModel) appendBackToSearch();

        const snapId = V.currentSnapshotId();
        const parent = V.findOrgan(V.cutawayId || V.selection.organId);
        appendOrganBack(parent);
        appendHierarchyCrumbs();
        const focusEntry = V.selectionEntry();
        if (focusEntry) V.inspectorBody.append(V.focusActionRow(focusEntry));
        const activeRow = V.scenario?.byId.get(V.scenarioStep);
        if (activeRow && V.scenario.snapshot === snapId) appendScenarioStep(activeRow);

        const renderPage = selectionPages.get(V.selection.kind);
        if (renderPage) renderPage({ snapId, parent, activeRow });
        else V.renderOverviewInspector();
    }

    function appendBackToSearch() {
        V.inspectorBody.append(V.mkButton('← Search results for "' + V.searchQuery.trim() + '"', function () {
            V.searchListOpen = true;
            renderInspector();
        }, 'arch-btn organism-btn-xs organism-back-to-search', 'Return to the list of search results'));
    }

    /** @param {any} parent the organ that holds the selection, if any */
    function appendOrganBack(parent) {
        if (!parent || (V.selection.kind === 'organ' && V.selection.id === parent.id)) return;
        V.inspectorBody.append(V.mkButton('← ' + parent.name, () => V.selectOrgan(parent.id), 'arch-btn organism-organ-back'));
    }

    /** Persistent hierarchical Breadcrumbs at the top of Inspector when drilled in or inspecting Module/File/Function/Interface. */
    function appendHierarchyCrumbs() {
        const inside = V.shellMode === 'inside';
        if (!inside && !['module', 'file', 'function', 'shellInterface'].includes(V.selection.kind)) return;
        const current = V.currentDrillTarget();
        const drill = (inside ? null : selectionDrillTarget()) || current;
        if (drill.level === 'system') return;
        const crumbBar = V.mkEl('nav', 'organism-inspector-crumbs');
        crumbBar.setAttribute('aria-label', 'Hierarchy breadcrumbs');
        V.populateBreadcrumbs(crumbBar, drill);
        V.inspectorBody.append(crumbBar);
    }

    /** Where a selected module, file or function sits in the hierarchy. */
    function selectionDrillTarget() {
        const { kind, id, item } = V.selection;
        if (kind === 'module') return { level: 'module', moduleId: id, fileId: null, functionId: null };
        if (kind === 'file' && item) return { level: 'file', moduleId: item.moduleId, fileId: id, functionId: null };
        if (kind === 'function' && item) return { level: 'function', moduleId: item.moduleId, fileId: item.fileId, functionId: id };
        return null;
    }

    /** The selected scenario step: in full when the selection is what it touches, otherwise a way back to it. @param {any} row */
    function appendScenarioStep(row) {
        if (selectionShowsStep(row)) V.renderScenarioStep(row);
        else if (row.source || row.span) {
            V.inspectorBody.append(V.mkButton('↩ Selected scenario step', () => V.chooseScenarioRow(row.id), 'arch-btn'));
        }
    }

    /** @param {any} row */
    function selectionShowsStep(row) {
        const frame = V.stepHit(row);
        const selection = V.selection;
        if (selection.id === frame.id) return true;
        if (selection.kind === 'organPort') return selection.item.target.item.id === frame.id;
        if (!row.source) return false;
        if (selection.kind === 'atlasRole') return M.siteKey(selection.item.site) === M.siteKey(row.source);
        return selection.kind === 'messageRoute' && M.siteKey(selection.item.sender) === M.siteKey(row.source);
    }

    /** The revision diff being compared, if any. */
    function currentRevisionDiff() {
        return V.currentState() && V.currentState().revisionDiff;
    }

    /**
     * The inspector page of each kind of selection; a kind that is not listed shows the overview.
     * `parent` is the organ that holds the selection and `activeRow` the selected scenario step.
     * @typedef {{ snapId: string|null, parent: any, activeRow: any }} SelectionContext
     * @type {Map<string, (context: SelectionContext) => void>}
     */
    const selectionPages = new Map([
        ['systemIndex', () => V.systemList()],
        ['systemView', () => V.renderSystem(V.selection.item)],
        ['systemBundle', () => V.systemRows(V.selection.item.start + ' → ' + V.selection.item.end, V.selection.item.entries)],
        ['systemSite', ({ snapId }) => V.renderSite(V.selection.item, snapId)],
        ['organ', () => V.renderOrganInspector(V.selection.item)],
        ['atlasCell', ({ parent }) => parent ? V.renderCell(V.selection.item, parent) : V.renderOverviewInspector()],
        ['atlasRole', renderCellPartPage],
        ['atlasJob', renderCellPartPage],
        ['organPort', ({ snapId }) => V.renderOrganPort(V.selection.item, snapId)],
        ['messageRoute', ({ snapId }) => V.renderMessageRoute(V.selection, snapId)],
        ['module', ({ snapId }) => V.renderModuleInspector(V.selection.item, snapId)],
        ['messageBus', () => V.renderMessageBusInspector(V.selection.item)],
        ['messageSubject', ({ snapId }) => V.renderMessageSubjectInspector(V.selection.item, snapId)],
        ['shellInterface', ({ snapId }) => V.renderShellInterfaceInspector(V.selection.item, snapId)],
        ['removedModule', () => V.renderRemovedModuleInspector(V.selection.item, currentRevisionDiff())],
        ['removedFile', () => V.renderRemovedFileInspector(V.selection.item, currentRevisionDiff())],
        ['removedFunction', () => V.renderRemovedFunctionInspector(V.selection.item, currentRevisionDiff())],
        ['backbone', () => V.renderBackboneInspector()],
        ['securityBoundary', ({ snapId }) => V.renderSecurityBoundaryInspector(V.selection.item, snapId)],
        ['securityControl', ({ snapId }) => V.renderSecurityControlInspector(V.selection.item, snapId)],
        ['externalExchange', ({ snapId }) => V.renderExternalExchangeInspector(V.selection.item, snapId)],
        ['file', ({ snapId }) => V.renderFileInspector(V.selection.item, snapId)],
        ['function', ({ snapId }) => V.renderFunctionInspector(V.selection.item, snapId)],
        ['entryPoint', ({ snapId }) => V.renderEntryPointInspector(V.selection.item, snapId)],
        ['vessel', renderVesselPage],
        ['fileDependency', renderVesselPage],
        ['span', renderSpanPage],
        ['error', renderSpanPage],
        // A scenario step with a gap has nothing more to show than the step itself.
        ['scenarioStep', ({ activeRow }) => { if (!activeRow?.gap) V.renderOverviewInspector(); }],
        ['divergence', ({ snapId }) => V.renderDivergenceInspector(V.selection.item, snapId)],
        ['unpaired', renderUnpairedPage]
    ]);

    /** @param {SelectionContext} context */
    function renderCellPartPage({ parent, snapId }) {
        if (parent) V.renderCellPart(V.selection, parent, snapId);
        else V.renderOverviewInspector();
    }

    /** @param {SelectionContext} context */
    function renderVesselPage({ snapId }) {
        V.renderVesselInspector(V.selection.item, V.selection.kind, snapId);
    }

    /** @param {SelectionContext} context */
    function renderSpanPage({ snapId }) {
        V.renderSpanInspector(V.selection.item, V.selection.side, snapId);
    }

    function renderUnpairedPage() {
        const comparison = V.currentState()?.comparison;
        if (comparison) V.renderUnpairedOccurrences(V.currentState().comparison);
        else V.renderOverviewInspector();
    }
})(window['MVOrganismView'], window['MVOrganism']);
