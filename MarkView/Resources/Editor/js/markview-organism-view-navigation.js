// Code Organism view: navigation history, the outline and keyboard focus.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.mkInput = mkInput;
    V.selectionName = selectionName;
    V.clearNavigation = clearNavigation;
    V.restoreView = restoreView;
    V.enterFocus = enterFocus;
    V.syncNavigationNote = syncNavigationNote;
    V.openOutline = openOutline;
    V.bundleRow = bundleRow;
    V.renderOutline = renderOutline;
    V.controlsIn = controlsIn;
    V.focusFirst = focusFirst;
    V.navigateKey = navigateKey;

    /**
     * Build a labeled text input pair for accessible mapping forms.
     * @param {string} labelText
     * @param {string} placeholder
     */
    function mkInput(labelText, placeholder) {
        const wrap = V.mkEl('label', 'organism-form-field');
        wrap.append(V.mkEl('span', '', labelText));
        const input = /** @type {HTMLInputElement} */ (document.createElement('input'));
        input.type = 'text';
        input.placeholder = placeholder;
        wrap.append(input);
        return { wrap: wrap, input: input };
    }

    // Restore the previous view, never a DOM node or a source object from an old snapshot.
    function selectionName() {
        const item = V.selection?.item;
        return item?.filePath || item?.name || item?.title || item?.label || item?.subject?.subject || V.selection?.kind;
    }

    function clearNavigation() {
        V.missingSelection = V.focusReturn = null;
        V.revealed.clear();
        V.stepSelected = false;
        V.navigation.length = 0;
    }

    function bookmark() {
        return {
            address: M.selectionAddress(V.selection), name: selectionName(), cut: V.cutawayId,
            camera: V.sceneApi?.getCamera(), snapshot: V.visibleModel?.snapshotId, arrangement: V.arrangeMode,
            shellMode: V.shellMode, drillLevel: V.drillLevel, insideModuleId: V.insideModuleId, insideFileId: V.insideFileId, insideFunctionId: V.insideFunctionId, showSoloShell: V.showSoloShell,
            layers: new Set(V.activeLayers), overlays: new Set(V.overlays), scroll: V.inspectorBody.scrollTop,
            revealed: new Map(V.revealed),
            step: V.scenarioStep, stepSelected: V.stepSelected, recording: V.scenarioRecord?.recordingId, list: V.searchListOpen
        };
    }

    function restoreView(saved, keepNewSelection = false) {
        const same = saved.snapshot === V.visibleModel?.snapshotId;
        if (same && (!saved.insideModuleId || V.visibleIdx.modulesById.has(saved.insideModuleId)) &&
            (!saved.insideFileId || V.visibleIdx.filesById.has(saved.insideFileId)) &&
            (!saved.insideFunctionId || V.visibleIdx.functionsById.has(saved.insideFunctionId))) {
            ({ shellMode: V.shellMode, drillLevel: V.drillLevel, insideModuleId: V.insideModuleId, insideFileId: V.insideFileId, insideFunctionId: V.insideFunctionId, showSoloShell: V.showSoloShell } = saved);
            V.sceneApi?.setShellMode(V.shellMode, V.insideModuleId, V.showSoloShell, V.currentDrillTarget());
            V.syncShellModeUI();
        }
        V.activeLayers = saved.layers;
        V.syncAtlasButtonsUI();
        V.sceneApi?.setAtlasLayer(V.currentLayerFilterArg(), { autoZoom: false });
        V.overlays.clear();
        saved.overlays.forEach(layer => V.overlays.add(layer));
        if (!keepNewSelection || saved.address) {
            V.revealed = same ? saved.revealed : new Map();
            V.dismissCutaway();
            V.selection = M.resolveSelection(V.visibleModel, V.visibleIdx, saved.address,
                saved.address?.kind === 'systemBundle' ? V.systemVisibility() : null);
            V.missingSelection = !V.selection && saved.address ? { address: saved.address, name: saved.name, cut: saved.cut } : null;
            if (V.selection && V.findOrgan(saved.cut)) V.openCutaway(V.findOrgan(saved.cut), true);
        }
        if (same && V.scenario?.byId.has(saved.step) && saved.recording === V.scenarioRecord?.recordingId) {
            const row = V.scenario.byId.get(saved.step);
            if (['span', 'error', 'scenarioStep'].includes(saved.address?.kind)) {
                V.selection = V.stepHit(row);
                V.missingSelection = null;
            }
            V.pauseScenario();
            V.scenarioStep = saved.step;
            V.stepSelected = saved.stepSelected;
            if (row.span || row.gap) V.seekTo(row.offsetMs);
            V.updateScenarioControls();
        }
        V.searchListOpen = !!V.searchQuery && saved.list;
        V.sceneApi?.setSelection(V.selection);
        if (same && saved.arrangement === V.arrangeMode && saved.camera) V.sceneApi?.setCamera(saved.camera);
        V.syncInspectorHeader();
    }

    function enterFocus() {
        if (V.focusReturn) return;
        V.focusReturn = bookmark();
        V.navigation.length = 0;
        V.dismissCutaway();
        if (V.shellMode !== 'shell') V.setShellMode('shell', { fitAfterExit: false });
    }

    function syncNavigationNote() {
        let text = '';
        if (V.missingSelection) {
            const scope = V.isFolderFiltered ? 'folder “' + V.activeFolderScope + '”' : 'this snapshot';
            text = 'Selection unavailable in ' + scope + ' · ' + V.missingSelection.name +
                '. No matching ID. Restore the previous scope or choose another item.';
        } else if (V.selection && V.visibleModel && (!V.isAllLayersEnabled() || V.atlasFocus || V.neighborFocus)) {
            const item = V.selection.item;
            const ids = V.selection.kind === 'organ' ? item.moduleIds :
                V.selection.kind === 'module' ? [V.selection.id] : item?.points?.map(p => p.moduleId) ||
                [item?.moduleId || item?.sender?.moduleId || item?.target?.item?.moduleId].filter(Boolean);
            const shown = ids.length && V.systemVisibility();
            if (shown && !ids.some(id => shown[id])) text = 'Selection outside the current filter · ' + selectionName() +
                '. Clear the filter to see it on the map.';
        }
        V.navigationNote.hidden = !text;
        V.navigationNote.textContent = text;
    }

    // The outline is an alternative to picking a projected label. Its counts use
    // the same participants as the cards, even when the map omits crowded labels.
    function openOutline() {
        if (!V.visibleModel) return;
        V.dismissCutaway();
        V.inspectMember(null, 'outline', { id: 'outline' });
        focusFirst(V.inspectorBody);
    }

    function bundleRow(bundle) {
        const count = bundle.entries.length;
        const row = V.hitRow(bundle.start + ' → ' + bundle.end, V.countLabel(count, 'route', 'routes'),
            bundle.entries[0].mechanism + (bundle.hidden ? ' · outside focus · ' + bundle.hidden : ''), '', () => {
                V.overlays.add(bundle.layer);
                if (count === 1) V.showSite(bundle.entries[0]);
                else V.inspectMember(null, 'systemBundle', bundle);
            });
        row.dataset.routeCount = String(count);
        return row;
    }

    function renderOutline() {
        const tree = V.mkEl('nav', 'organism-outline');
        tree.setAttribute('aria-label', 'Anatomy outline');
        tree.append(V.mkEl('p', 'organism-hit-sub', '↑ ↓ Move · Enter Open · Esc Back · / Search · T Timeline'));
        if (V.scenario) tree.append(V.mkButton('Timeline · ' + V.scenarioRows().length + ' steps', focusTimeline));
        const groups = V.visibleModel.anatomy?.organGroups || [];
        const organs = V.mkSection('Organs', groups.length);
        V.pagedRows(organs.body, 'Organs', groups, group => {
            const row = V.hitRow(group.name, V.countLabel(group.moduleIds.length, 'module', 'modules'),
                (group.paths || []).join(' · '), '', () => V.selectOrgan(group.id));
            row.dataset.organId = group.id;
            return row;
        });
        if (groups.length) tree.append(organs.details);
        const index = V.participation();
        const systems = V.mkSection('Systems', index.views.length);
        for (const view of index.views) {
            const row = V.hitRow(view.title, String(view.entries.length), view.question, '', () => V.showSystem(view));
            row.dataset.systemView = view.id;
            systems.body.append(row);
        }
        tree.append(systems.details);
        const routes = M.systemBundles(index, new Set(['transport']), null, V.systemVisibility());
        const section = V.mkSection('Transport routes', routes.reduce((sum, b) => sum + b.entries.length, 0));
        if (routes.length) {
            V.pagedRows(section.body, 'Transport routes', routes, bundleRow);
        } else section.body.append(V.mkEl('p', 'arch-muted', 'No recognized transport in this scope. Browse modules and files below.'));
        tree.append(section.details);
        const modules = V.mkSection('Source modules', V.visibleModel.modules.length, !groups.length);
        V.pagedRows(modules.body, 'Source modules', V.visibleModel.modules, mod => {
            const files = V.visibleIdx.filesByModule.get(mod.id) || [];
            const row = V.hitRow(mod.modulePath || mod.name, V.countLabel(files.length, 'file', 'files'),
                files.length ? mod.name : 'Module only', '', () => V.inspectMember(null, 'module', mod));
            row.dataset.moduleId = mod.id;
            return row;
        });
        tree.append(modules.details);
        V.inspectorBody.append(tree);
    }

    function controlsIn(panel) {
        return Array.from(panel.querySelectorAll('button:enabled, summary')).filter(el =>
            !el.closest('[hidden]') && el.getClientRects().length);
    }

    function focusFirst(panel) {
        const first = controlsIn(panel)[0];
        if (first) first.focus();
        else V.outlineBtn.focus();
    }

    function focusTimeline() {
        if (!V.scenario) return;
        V.pauseScenario();
        V.pausePlayback();
        const row = V.scenarioPane.querySelector('[aria-current="true"]') || V.scenarioPane.querySelector('[data-scenario-row]');
        if (row instanceof HTMLElement) row.focus();
    }

    function goBack() {
        const saved = V.navigation.pop();
        if (!saved) return false;
        restoreView(saved);
        V.syncFocusBar();
        V.renderInspector();
        const panel = saved.panel;
        const sections = panel.querySelectorAll('details');
        saved.expanded.forEach((open, i) => { if (sections[i]) sections[i].open = open; });
        V.inspectorBody.scrollTop = saved.scroll;
        const previous = controlsIn(panel)[saved.index];
        if (previous) previous.focus();
        else if (saved.origin?.isConnected) saved.origin.focus();
        else focusFirst(V.inspectorBody);
        return true;
    }

    // Keep arrow keys inside the current panel. Enter on a button must never
    // fall through to the scene's Enter-to-drill handler.
    function navigateKey(ev, target) {
        const panel = [V.inspectorBody, V.cutaway, V.scenarioPane].find(el => el.contains(target));
        if (ev.key === 'Escape') {
            if (goBack()) return true;
            if (V.searchQuery) { V.clearSearch(); V.searchInput.focus(); return true; }
            if (V.signal || V.neighborFocus) return false;
            if (V.activeOnly) { V.setActiveOnly(false); V.activeOnlyBtn.focus(); return true; }
            if (V.cutawayId) { V.closeCutaway(); return true; }
            if (V.selection && V.shellMode !== 'inside') {
                V.inspectorBackBtn.click();
                V.outlineBtn.focus();
                return true;
            }
            return false;
        }
        if (ev.key === '/') {
            if (V.inspectorMode === 'mappings') {
                V.inspectorMode = 'inspect';
                V.syncInspectorHeader();
                V.renderInspector();
            }
            if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
            V.searchInput.focus();
            return true;
        }
        if (ev.key.toLowerCase() === 't' && V.scenario) { focusTimeline(); return true; }
        const outline = ev.key.toLowerCase() === 'o';
        const activate = ev.key === 'Enter' || ev.key === ' ';
        if (panel && ['Home', 'End', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(ev.key)) {
            const controls = controlsIn(panel);
            const index = controls.indexOf(target);
            const details = target.closest('details');
            if (ev.key === 'ArrowLeft' && details) {
                details.open = false;
                details.querySelector('summary')?.focus();
            } else if (ev.key === 'ArrowRight' && target.tagName === 'SUMMARY' && !details?.open) {
                details.open = true;
            } else {
                const delta = ev.key === 'ArrowDown' || ev.key === 'ArrowRight' ? 1 : -1;
                const next = ev.key === 'Home' ? 0 : ev.key === 'End' ? controls.length - 1 : index + delta;
                controls[next]?.focus();
            }
            return true;
        }
        if (!outline && !(activate && (panel || target === V.outlineBtn) && target?.matches('button, summary'))) return false;
        const source = panel || V.inspectorBody;
        const saved = {
            ...bookmark(), origin: panel ? null : target, panel: source,
            index: controlsIn(source).indexOf(target), expanded: Array.from(source.querySelectorAll('details'), d => d.open)
        };
        const before = V.selection;
        if (outline) openOutline();
        else target.click();
        if (V.selection !== before || V.cutawayId !== saved.cut || V.scenarioStep !== saved.step || saved.list !== V.searchListOpen) {
            V.navigation.push(saved);
            if (V.navigation.length > 48) V.navigation.shift();
            if (!V.cutawayId || V.cutawayId === saved.cut) focusFirst(V.inspectorBody);
        } else if (!target.isConnected && !V.root.contains(document.activeElement)) {
            const replacement = controlsIn(source)[saved.index];
            replacement?.focus();
        }
        return true;
    }
})(window['MVOrganismView'], window['MVOrganism']);
