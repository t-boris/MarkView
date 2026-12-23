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
        const header = V.mkEl('div', 'organism-search-meta');
        header.append(V.mkEl('span', '', hits.length + (hits.length === 1 ? ' name' : ' names') + ' and ' +
            V.countLabel(contentHits.length, 'file', 'files') + ' by text for "' + q + '"'));
        V.inspectorBody.append(header);
        if (q.length >= 2) {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip',
                'The organism shows only what matches, with the files and modules that hold it. Clear the search to see everything again.'));
        }

        const anatomy = (V.visibleModel && V.visibleModel.anatomy) || {};
        /** @type {any[]} */ const subjectHits = [];
        (anatomy.messageBuses || []).forEach(function (/** @type {any} */ bus) {
            (bus.subjects || []).forEach(function (/** @type {any} */ sub) {
                const lower = q.toLowerCase();
                if (String(sub.subject).toLowerCase().indexOf(lower) >= 0 || String(sub.symbol || '').toLowerCase().indexOf(lower) >= 0) {
                    subjectHits.push({ bus: bus, subject: sub });
                }
            });
        });

        if (!hits.length && !contentHits.length && !subjectHits.length) {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip', V.contentSearchPending
                ? 'No name matched. Searching inside files…'
                : 'Nothing matched: no module, file, function, subject or outside peer by name, and no file by its text.'));
            return;
        }

        if (hits.length) {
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

        if (subjectHits.length) {
            const ps = M.protocolStyle('messageBus', dark);
            const sec = mkSection('Subjects', subjectHits.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            subjectHits.slice(0, 40).forEach(function (entry) {
                const sub = entry.subject;
                list.append(V.hitRow(sub.subject, '↑' + (sub.publishers || []).length + ' ↓' + (sub.subscribers || []).length,
                    entry.bus.displayName || '', ps.color, function () {
                        V.selectAndInspect({
                            kind: 'messageSubject', id: sub.id,
                            item: Object.assign({}, sub, { busId: entry.bus.id, busName: entry.bus.displayName })
                        }, { focusCamera: false });
                    }));
            });
            sec.body.append(list);
            V.inspectorBody.append(sec.details);
        }

        if (V.contentSearchPending) {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip', 'Searching inside files…'));
        } else if (V.contentSearch && V.contentSearch.error) {
            V.inspectorBody.append(V.mkEl('p', 'organism-error-text', V.contentSearch.error));
        }
        if (contentHits.length) {
            const snapId = V.currentSnapshotId();
            const sec = mkSection('Inside files', contentHits.length + (V.contentSearch && V.contentSearch.truncated ? '+' : ''), true);
            const list = V.mkEl('div', 'organism-card-list');
            /** @type {Map<string, any>} */ const filesByPath = new Map();
            (V.visibleModel.files || []).forEach(function (/** @type {any} */ f) { filesByPath.set(f.filePath, f); });
            contentHits.slice(0, 80).forEach(function (/** @type {any} */ hit) {
                const file = filesByPath.get(hit.filePath);
                if (!file) return;
                const wrap = V.mkEl('div', 'organism-content-hit');
                wrap.append(V.hitRow(file.name, hit.count + '×', hit.filePath + ':' + hit.line + '  ' + (hit.snippet || ''), '', function () {
                    V.selectAndInspect({ kind: 'file', id: file.id, item: file }, { focusCamera: true });
                }));
                wrap.append(V.mkButton('↗', function () {
                    V.openSource(hit.filePath, hit.line || 1, undefined, snapId);
                }, 'arch-btn organism-btn-xs', 'Open the first matching line in the editor'));
                list.append(wrap);
            });
            sec.body.append(list);
            if (contentHits.length > 80 || (V.contentSearch && V.contentSearch.truncated)) {
                sec.body.append(V.mkEl('p', 'arch-muted organism-tip', 'More files match; all of them are shown in the organism. Narrow the query to list them here.'));
            }
            V.inspectorBody.append(sec.details);
        }
    }

    function renderFocusContext() {
        if (!V.atlasFocus || !V.visibleModel || !['active', 'search', 'pinned'].includes(V.currentFocusLayer())) return;
        const homes = V.participation().homes;
        const groups = new Set(Array.from(V.atlasFocus.moduleIds, id => homes.get(id)).filter(Boolean));
        const label = Array.from(groups, group => group.name).join(', ');
        if (label) V.inspectorBody.append(V.mkEl('div', 'organism-hit-sub organism-focus-homes', 'Within · ' + label));
        if (V.currentFocusLayer() === 'active') {
            const active = mkSection('Active elements', V.activeEntries.size, !V.selection);
            for (const entry of V.activeEntries.values()) {
                const item = V.entryItem(entry);
                if (item) active.body.append(V.hitRow(V.entryName(entry), entry.kind, item.filePath || item.modulePath || '', '',
                    () => V.selectAndInspect({ ...entry, item }, { focusCamera: true })));
                else active.body.append(V.mkEl('p', 'arch-muted', entry.id + ' · unavailable in this scope'));
            }
            V.inspectorBody.append(active.details);
        }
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
        if (!V.selection && V.cutawayId) V.dismissCutaway();
        if (V.cutawayId) {
            V.cutaway.querySelectorAll('[data-pick-id]').forEach(button => {
                button.setAttribute('aria-pressed', String(button.getAttribute('data-pick-id') === V.selection.id));
                if (button instanceof HTMLElement && button.dataset.cellSystems) {
                    button.dataset.participating = button.dataset.cellSystems.split(' ').filter(id => V.overlays.has(id))
                        .map(id => V.layerNames[id]).join(' · ');
                }
            });
        }
        V.inspectorBody.textContent = '';
        V.callBoundary.hidden = true;
        if (V.boundaryEditor) {
            const st = V.currentState();
            if (V.selection?.kind === 'organ' && V.selection.id === V.boundaryEditor.group && V.inspectorMode === 'inspect' &&
                !st?.activeRecording && !st?.comparison && V.boundaryEditor.token === st?.model?.boundaries?.token) {
                V.inspectorBody.append(V.boundaryEditor.panel);
                V.boundaryEditor.update();
                return;
            }
            V.boundaryEditor = null;
        }
        if (V.inspectorMode === 'mappings') {
            V.renderMappingsEditor();
            return;
        }
        if (V.searchQuery.trim() && V.visibleModel && (V.searchListOpen || !V.selection)) {
            renderSearchResults();
            renderFocusContext();
            return;
        }
        renderFocusContext();
        if (V.selection?.kind === 'outline' && V.visibleModel) {
            V.renderOutline();
            return;
        }
        if (V.visibleModel?.anatomy && (V.overlays.size || V.selection?.kind?.startsWith('system')) && V.selection?.kind !== 'messageRoute') {
            V.systemLegend();
        }
        if (!V.selection) {
            V.renderOverviewInspector();
            return;
        }
        if (V.searchQuery.trim() && V.visibleModel) {
            V.inspectorBody.append(V.mkButton('← Search results for "' + V.searchQuery.trim() + '"', function () {
                V.searchListOpen = true;
                renderInspector();
            }, 'arch-btn organism-btn-xs organism-back-to-search', 'Return to the list of search results'));
        }

        const snapId = V.currentSnapshotId();
        const parent = V.findOrgan(V.cutawayId || V.selection.organId);
        if (parent && (V.selection.kind !== 'organ' || V.selection.id !== parent.id)) {
            V.inspectorBody.append(V.mkButton('← ' + parent.name, () => V.selectOrgan(parent.id), 'arch-btn organism-organ-back'));
        }
        // Persistent hierarchical Breadcrumbs at the top of Inspector when drilled in or inspecting Module/File/Function/Interface
        if (V.shellMode === 'inside' || V.selection.kind === 'module' || V.selection.kind === 'file' || V.selection.kind === 'function' || V.selection.kind === 'shellInterface') {
            let inspDrill = V.currentDrillTarget();
            if (V.shellMode !== 'inside') {
                if (V.selection.kind === 'module') inspDrill = { level: 'module', moduleId: V.selection.id, fileId: null, functionId: null };
                else if (V.selection.kind === 'file' && V.selection.item) inspDrill = { level: 'file', moduleId: V.selection.item.moduleId, fileId: V.selection.id, functionId: null };
                else if (V.selection.kind === 'function' && V.selection.item) inspDrill = { level: 'function', moduleId: V.selection.item.moduleId, fileId: V.selection.item.fileId, functionId: V.selection.id };
            }
            if (inspDrill.level !== 'system') {
                const crumbBar = V.mkEl('nav', 'organism-inspector-crumbs');
                crumbBar.setAttribute('aria-label', 'Hierarchy breadcrumbs');
                V.populateBreadcrumbs(crumbBar, inspDrill);
                V.inspectorBody.append(crumbBar);
            }
        }
        const focusEntry = V.selectionEntry();
        if (focusEntry) V.inspectorBody.append(V.focusActionRow(focusEntry));
        const activeRow = V.scenario?.byId.get(V.scenarioStep);
        if (activeRow && V.scenario.snapshot === snapId) {
            const frame = V.stepHit(activeRow);
            if (V.selection.id === frame.id || V.selection.kind === 'organPort' &&
                V.selection.item.target.item.id === frame.id || V.selection.kind === 'atlasRole' &&
                activeRow.source && M.siteKey(V.selection.item.site) === M.siteKey(activeRow.source) ||
                V.selection.kind === 'messageRoute' && activeRow.source &&
                M.siteKey(V.selection.item.sender) === M.siteKey(activeRow.source)) V.renderScenarioStep(activeRow);
            else if (activeRow.source || activeRow.span) V.inspectorBody.append(V.mkButton('↩ Selected scenario step',
                () => V.chooseScenarioRow(activeRow.id), 'arch-btn'));
        }
        if (V.selection.kind === 'systemIndex') {
            V.systemList();
        } else if (V.selection.kind === 'systemView') {
            V.renderSystem(V.selection.item);
        } else if (V.selection.kind === 'systemBundle') {
            const bundle = V.selection.item;
            V.systemRows(bundle.start + ' → ' + bundle.end, bundle.entries);
        } else if (V.selection.kind === 'systemSite') {
            V.renderSite(V.selection.item, snapId);
        } else if (V.selection.kind === 'organ') {
            V.renderOrganInspector(V.selection.item);
        } else if (V.selection.kind === 'atlasCell' && parent) {
            V.renderCell(V.selection.item, parent);
        } else if ((V.selection.kind === 'atlasRole' || V.selection.kind === 'atlasJob') && parent) {
            V.renderCellPart(V.selection, parent, snapId);
        } else if (V.selection.kind === 'organPort') {
            V.renderOrganPort(V.selection.item, snapId);
        } else if (V.selection.kind === 'messageRoute') {
            V.renderMessageRoute(V.selection, snapId);
        } else if (V.selection.kind === 'module') {
            V.renderModuleInspector(V.selection.item, snapId);
        } else if (V.selection.kind === 'messageBus') {
            V.renderMessageBusInspector(V.selection.item);
        } else if (V.selection.kind === 'messageSubject') {
            V.renderMessageSubjectInspector(V.selection.item, snapId);
        } else if (V.selection.kind === 'shellInterface') {
            V.renderShellInterfaceInspector(V.selection.item, snapId);
        } else if (V.selection.kind === 'removedModule') {
            V.renderRemovedModuleInspector(V.selection.item, V.currentState() && V.currentState().revisionDiff);
        } else if (V.selection.kind === 'removedFile') {
            V.renderRemovedFileInspector(V.selection.item, V.currentState() && V.currentState().revisionDiff);
        } else if (V.selection.kind === 'removedFunction') {
            V.renderRemovedFunctionInspector(V.selection.item, V.currentState() && V.currentState().revisionDiff);
        } else if (V.selection.kind === 'backbone') {
            V.renderBackboneInspector();
        } else if (V.selection.kind === 'securityBoundary') {
            V.renderSecurityBoundaryInspector(V.selection.item, snapId);
        } else if (V.selection.kind === 'securityControl') {
            V.renderSecurityControlInspector(V.selection.item, snapId);
        } else if (V.selection.kind === 'externalExchange') {
            V.renderExternalExchangeInspector(V.selection.item, snapId);
        } else if (V.selection.kind === 'file') {
            V.renderFileInspector(V.selection.item, snapId);
        } else if (V.selection.kind === 'function') {
            V.renderFunctionInspector(V.selection.item, snapId);
        } else if (V.selection.kind === 'entryPoint') {
            V.renderEntryPointInspector(V.selection.item, snapId);
        } else if (V.selection.kind === 'vessel' || V.selection.kind === 'fileDependency') {
            V.renderVesselInspector(V.selection.item, V.selection.kind, snapId);
        } else if (V.selection.kind === 'span' || V.selection.kind === 'error') {
            V.renderSpanInspector(V.selection.item, V.selection.side, snapId);
        } else if (V.selection.kind === 'scenarioStep' && activeRow?.gap) {
            return;
        } else if (V.selection.kind === 'divergence') {
            V.renderDivergenceInspector(V.selection.item, snapId);
        } else if (V.selection.kind === 'unpaired' && V.currentState()?.comparison) {
            V.renderUnpairedOccurrences(V.currentState().comparison);
        } else {
            V.renderOverviewInspector();
        }
    }
})(window['MVOrganismView'], window['MVOrganism']);
