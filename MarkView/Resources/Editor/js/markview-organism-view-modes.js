// Code Organism view: atlas layers, interaction modes and the drill levels.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.soloLayerId = soloLayerId;
    V.currentLayerFilterArg = currentLayerFilterArg;
    V.syncAtlasButtonsUI = syncAtlasButtonsUI;
    V.setAllLayersEnabled = setAllLayersEnabled;
    V.toggleAtlasLayer = toggleAtlasLayer;
    V.soloAtlasLayer = soloAtlasLayer;
    V.ensureModuleLayerVisible = ensureModuleLayerVisible;
    V.setAtlasLayer = setAtlasLayer;
    V.setInteractionMode = setInteractionMode;
    V.setShowStaticImports = setShowStaticImports;
    V.setShowBackbone = setShowBackbone;
    V.setNeighborFocus = setNeighborFocus;
    V.resolveTargetModuleForInside = resolveTargetModuleForInside;
    V.currentDrillTarget = currentDrillTarget;
    V.populateBreadcrumbs = populateBreadcrumbs;
    V.syncShellModeUI = syncShellModeUI;
    V.enterDrillLevel = enterDrillLevel;
    V.stepDrillUp = stepDrillUp;

    /** @returns {string|null} */
    function soloLayerId() {
        if (V.activeLayers.size !== 1) return null;
        return Array.from(V.activeLayers)[0] || null;
    }

    /** @returns {string|string[]} */
    function currentLayerFilterArg() {
        return V.isAllLayersEnabled() ? 'all' : Array.from(V.activeLayers);
    }

    function syncAtlasButtonsUI() {
        const dark = V.isDark();
        const allOn = V.isAllLayersEnabled();
        (M.ATLAS_LAYERS || []).forEach(function (layerDef) {
            const btn = V.atlasButtons.get(layerDef.id);
            if (!btn) return;
            const col = dark ? layerDef.colorDark : layerDef.colorLight;
            btn.style.setProperty('--layer-color', col);
            const dot = btn.querySelector('.organism-swatch');
            if (dot instanceof HTMLElement) {
                dot.style.background = col;
            }
            const on = layerDef.id === 'all' ? allOn : V.activeLayers.has(layerDef.id);
            btn.classList.toggle('on', on);
            btn.classList.toggle('is-off', !on);
            btn.setAttribute('aria-pressed', String(on));
        });
    }

    /**
     * Apply the current multi-select layer filter set to the 3D scene (with optional smooth auto-zoom) & Inspector (DEC-022).
     * @param {{ autoZoom?: boolean }=} opts
     */
    function applyActiveLayers(opts) {
        syncAtlasButtonsUI();
        // Exit Inside mode if the user adjusts top-bar system layer filters so they immediately see the filtered system
        if (V.shellMode === 'inside') {
            V.shellMode = 'shell';
            V.drillLevel = 'system';
            V.insideModuleId = null;
            V.insideFileId = null;
            V.insideFunctionId = null;
            V.showSoloShell = false;
            if (V.sceneApi && typeof V.sceneApi.setShellMode === 'function') {
                V.sceneApi.setShellMode('shell', null, false, currentDrillTarget());
            }
            syncShellModeUI();
        }
        if (soloLayerId() === 'security' && V.inspectorCollapsed) V.setInspectorCollapsed(false);
        if (V.sceneApi) {
            V.sceneApi.setAtlasLayer(currentLayerFilterArg(), { autoZoom: !opts || opts.autoZoom !== false });
        }
        V.syncInspectorHeader();
        V.renderInspector();
        V.projectSystems();
    }

    /** @param {boolean=} autoZoom */
    function setAllLayersEnabled(autoZoom) {
        V.activeLayers = new Set(V.ALL_FILTER_LAYER_IDS);
        applyActiveLayers({ autoZoom: autoZoom !== false });
    }

    /** @param {string} layerId */
    function toggleAtlasLayer(layerId) {
        const id = M.normalizeLayerId ? M.normalizeLayerId(layerId) : String(layerId || '').toLowerCase();
        if (!id || id === 'all') {
            setAllLayersEnabled(true);
            return;
        }
        if (V.activeLayers.has(id)) {
            V.activeLayers.delete(id);
            // Turning off the last enabled layer resets cleanly back to All so the stage is never empty
            if (V.activeLayers.size === 0) {
                V.activeLayers = new Set(V.ALL_FILTER_LAYER_IDS);
            }
        } else {
            V.activeLayers.add(id);
        }
        applyActiveLayers({ autoZoom: true });
    }

    /**
     * Isolate ONLY one layer (e.g., Transport or Interface) and zoom cleanly onto it (DEC-022).
     * @param {string} layerId
     * @param {{ toggleBackToAll?: boolean }=} opts
     */
    function soloAtlasLayer(layerId, opts) {
        const id = M.normalizeLayerId ? M.normalizeLayerId(layerId) : String(layerId || '').toLowerCase();
        if (!id || id === 'all') {
            setAllLayersEnabled(true);
            return;
        }
        if (opts && opts.toggleBackToAll && soloLayerId() === id) {
            setAllLayersEnabled(true);
            return;
        }
        V.activeLayers = new Set([id]);
        applyActiveLayers({ autoZoom: true });
    }

    /**
     * Ensure a target module's layer is visible when explicitly jumping to it from Search / Inspector / Channel links.
     * @param {string|null|undefined} moduleId
     */
    function ensureModuleLayerVisible(moduleId) {
        if (!moduleId || !V.visibleModel || V.isAllLayersEnabled()) return;
        const oa = V.visibleModel.anatomy && V.visibleModel.anatomy.organs && V.visibleModel.anatomy.organs[moduleId];
        const layerId = M.systemToLayerId ? M.systemToLayerId(oa && oa.system) : 'core';
        if (layerId && !V.activeLayers.has(layerId)) {
            V.activeLayers.add(layerId);
            syncAtlasButtonsUI();
            if (V.sceneApi) V.sceneApi.setAtlasLayer(currentLayerFilterArg(), { autoZoom: false });
        }
    }

    /**
     * Backwards-compatible layer setter used by Inspector shortcuts (`all` or solo one layer).
     * @param {string} layerId
     */
    function setAtlasLayer(layerId) {
        const id = M.normalizeLayerId ? M.normalizeLayerId(layerId) : String(layerId || 'all').toLowerCase();
        if (!id || id === 'all') {
            setAllLayersEnabled(true);
        } else {
            soloAtlasLayer(id, { toggleBackToAll: false });
        }
    }

    /** @param {'orbit'|'pan'} mode */
    function setInteractionMode(mode) {
        V.interactionMode = mode === 'pan' ? 'pan' : 'orbit';
        V.orbitModeBtn.classList.toggle('on', V.interactionMode === 'orbit');
        V.orbitModeBtn.setAttribute('aria-pressed', String(V.interactionMode === 'orbit'));
        V.panModeBtn.classList.toggle('on', V.interactionMode === 'pan');
        V.panModeBtn.setAttribute('aria-pressed', String(V.interactionMode === 'pan'));
        if (V.sceneApi && typeof V.sceneApi.setInteractionMode === 'function') {
            V.sceneApi.setInteractionMode(V.interactionMode);
        }
    }

    /** @param {boolean} vis */
    function setShowStaticImports(vis) {
        V.showStaticImports = Boolean(vis);
        V.staticImportsBtn.classList.toggle('on', V.showStaticImports);
        V.staticImportsBtn.setAttribute('aria-pressed', String(V.showStaticImports));
        if (V.sceneApi && typeof V.sceneApi.setShowStaticImports === 'function') {
            V.sceneApi.setShowStaticImports(V.showStaticImports);
        }
        V.renderInspector();
    }

    /** @param {boolean} vis */
    function setShowBackbone(vis) {
        V.showBackbone = Boolean(vis);
        V.backboneBtn.classList.toggle('on', V.showBackbone);
        V.backboneBtn.setAttribute('aria-pressed', String(V.showBackbone));
        if (V.sceneApi && typeof V.sceneApi.setShowBackbone === 'function') {
            V.sceneApi.setShowBackbone(V.showBackbone);
        }
        V.renderInspector();
    }

    /** @param {{ kind: string, id: string }|null} focusSpec */
    function setNeighborFocus(focusSpec) {
        V.neighborFocus = focusSpec && focusSpec.id ? focusSpec : null;
        if (V.sceneApi && typeof V.sceneApi.setNeighborFocus === 'function') {
            V.sceneApi.setNeighborFocus(V.neighborFocus);
        }
        V.syncInspectorHeader();
        V.renderInspector();
    }

    /**
     * Resolve the best target module when entering Inside Only mode:
     * selected module -> parent module of selected file/function/entry -> current inside target -> largest module.
     */
    function resolveTargetModuleForInside() {
        if (!V.visibleModel || !V.visibleIdx) return null;
        if (V.selection && V.selection.kind === 'module' && V.selection.item) {
            return V.visibleIdx.modulesById.get(V.selection.id) || V.selection.item;
        }
        if (V.selection && V.selection.item && V.selection.item.moduleId) {
            const parent = V.visibleIdx.modulesById.get(V.selection.item.moduleId);
            if (parent) return parent;
        }
        if (V.insideModuleId && V.visibleIdx.modulesById.has(V.insideModuleId)) {
            return V.visibleIdx.modulesById.get(V.insideModuleId);
        }
        const mods = (V.visibleModel.modules || []).slice();
        if (!mods.length) return null;
        mods.sort(function (a, b) { return (b.loc || 0) - (a.loc || 0); });
        return mods[0];
    }

    function currentDrillTarget() {
        return {
            level: V.drillLevel,
            moduleId: V.insideModuleId,
            fileId: V.insideFileId,
            functionId: V.insideFunctionId
        };
    }

    /**
     * Render interactive Breadcrumbs (`System › Module › File › Function`) inside a container element (DEC-021).
     * @param {HTMLElement} container
     * @param {{ level: string, moduleId?: string|null, fileId?: string|null, functionId?: string|null }} drillState
     */
    function populateBreadcrumbs(container, drillState) {
        container.textContent = '';
        const crumbs = M.buildDrillBreadcrumbs(drillState, V.visibleModel, V.visibleIdx);
        crumbs.forEach(function (c, i) {
            if (i > 0) container.append(V.mkEl('span', 'organism-crumb-sep', '›'));
            const isLast = i === crumbs.length - 1;
            const btn = V.mkButton(c.icon + ' ' + c.label, function () {
                if (c.level === 'system') {
                    V.setShellMode('shell', { fitAfterExit: true });
                } else if (c.level === 'module' && c.id) {
                    enterDrillLevel('module', { moduleId: c.id });
                } else if (c.level === 'file' && c.id) {
                    const f = V.visibleIdx && V.visibleIdx.filesById.get(c.id);
                    if (f) enterDrillLevel('file', { moduleId: f.moduleId, fileId: f.id });
                } else if (c.level === 'function' && c.id) {
                    const fn = V.visibleIdx && V.visibleIdx.functionsById.get(c.id);
                    if (fn) enterDrillLevel('function', { moduleId: fn.moduleId, fileId: fn.fileId, functionId: fn.id });
                }
            }, 'organism-crumb-btn' + (isLast ? ' is-current' : ''), 'Jump to ' + (c.sub || 'System') + ': ' + c.label);
            btn.dataset.organismCrumb = c.level;
            container.append(btn);
        });
    }

    function syncShellModeUI() {
        V.shellModeBtn.classList.toggle('on', V.shellMode === 'shell');
        V.shellModeBtn.setAttribute('aria-pressed', String(V.shellMode === 'shell'));
        V.peelModeBtn.classList.toggle('on', V.shellMode === 'peel');
        V.peelModeBtn.setAttribute('aria-pressed', String(V.shellMode === 'peel'));
        V.insideModeBtn.classList.toggle('on', V.shellMode === 'inside');
        V.insideModeBtn.setAttribute('aria-pressed', String(V.shellMode === 'inside'));
        if (V.shellMode === 'inside' && V.drillLevel === 'module' && V.selection && V.selection.kind === 'file') {
            V.insideModeBtn.textContent = '◎ Inside File';
        } else if (V.shellMode === 'inside' && (V.drillLevel === 'module' || V.drillLevel === 'file') && V.selection && V.selection.kind === 'function') {
            V.insideModeBtn.textContent = '◎ Inside Fn';
        } else {
            V.insideModeBtn.textContent = '◎ Inside';
        }

        const insideMod = (V.shellMode === 'inside' && V.insideModuleId && V.visibleIdx)
            ? V.visibleIdx.modulesById.get(V.insideModuleId)
            : null;
        const insideFile = (V.shellMode === 'inside' && V.insideFileId && V.visibleIdx)
            ? V.visibleIdx.filesById.get(V.insideFileId)
            : null;
        const insideFn = (V.shellMode === 'inside' && V.insideFunctionId && V.visibleIdx)
            ? V.visibleIdx.functionsById.get(V.insideFunctionId)
            : null;

        if (insideMod) {
            if (V.drillLevel === 'function' && insideFn && insideFile) {
                V.insideTitle.textContent = '◎ Inside: ' + (insideFn.qualifiedName || insideFn.name);
                const ln = insideFn.sourceLocation && insideFn.sourceLocation.line;
                V.insideMeta.textContent = insideFile.name + (ln ? (':' + ln) : '') + ' · ' + (insideFn.loc || 0) + ' LOC · dbl-click for code';
            } else if (V.drillLevel === 'file' && insideFile) {
                const fileFns = V.visibleIdx.functionsByFile.get(insideFile.id) || [];
                const ifCount = M.collectUnitInterfaces(V.visibleModel, V.visibleIdx, 'file', insideFile.id, V.isDark()).length;
                V.insideTitle.textContent = '◎ Inside: ' + insideFile.name;
                V.insideMeta.textContent = fileFns.length + (fileFns.length === 1 ? ' fn' : ' fns') +
                    ' · ' + ifCount + (ifCount === 1 ? ' interface' : ' interfaces') + ' · dbl-click fn';
            } else {
                const modFiles = V.visibleIdx.filesByModule.get(insideMod.id) || [];
                const modFns = V.visibleIdx.functionsByModule.get(insideMod.id) || [];
                const ifCount = M.collectUnitInterfaces(V.visibleModel, V.visibleIdx, 'module', insideMod.id, V.isDark()).length;
                V.insideTitle.textContent = '◎ Inside: ' + insideMod.name;
                V.insideMeta.textContent = modFiles.length + (modFiles.length === 1 ? ' file' : ' files') +
                    ' · ' + modFns.length + ' fns · ' + ifCount + ' interfaces · dbl-click file';
            }
            populateBreadcrumbs(V.insideBreadcrumbs, currentDrillTarget());
            V.soloShellToggleBtn.classList.toggle('on', V.showSoloShell);
            V.soloShellToggleBtn.setAttribute('aria-pressed', String(V.showSoloShell));
            V.soloShellToggleBtn.textContent = V.showSoloShell ? '◉ Shell Outline' : '◯ Shell Outline';
            V.insideBanner.hidden = false;
        } else {
            V.insideBanner.hidden = true;
        }
    }

    /**
     * Navigate cleanly to any level of the recursive cell hierarchy:
     * `system` -> `module` -> `file` -> `function` (DEC-021).
     * @param {'system'|'module'|'file'|'function'} level
     * @param {{ moduleId?: string|null, fileId?: string|null, functionId?: string|null }=} ids
     * @param {{ showSoloShell?: boolean, openInspector?: boolean }=} opts
     */
    function enterDrillLevel(level, ids, opts) {
        V.dismissCutaway();
        if (!V.visibleModel || !V.visibleIdx || level === 'system') {
            V.setShellMode('shell', { fitAfterExit: true });
            return;
        }
        let modId = (ids && ids.moduleId) || V.insideModuleId;
        let fileId = (ids && ids.fileId) || null;
        let fnId = (ids && ids.functionId) || null;

        if (level === 'function' && fnId && V.visibleIdx.functionsById.has(fnId)) {
            const fnObj = V.visibleIdx.functionsById.get(fnId);
            fileId = fnObj.fileId;
            modId = fnObj.moduleId;
            V.selection = { kind: 'function', id: fnObj.id, item: fnObj };
        } else if (level === 'file' && fileId && V.visibleIdx.filesById.has(fileId)) {
            const fileObj = V.visibleIdx.filesById.get(fileId);
            modId = fileObj.moduleId;
            fnId = null;
            V.selection = { kind: 'file', id: fileObj.id, item: fileObj };
        } else {
            level = 'module';
            fileId = null;
            fnId = null;
            const modObj = (modId && V.visibleIdx.modulesById.get(modId)) || resolveTargetModuleForInside();
            if (!modObj) {
                V.setShellMode('shell', { fitAfterExit: true });
                return;
            }
            modId = modObj.id;
            V.selection = { kind: 'module', id: modObj.id, item: modObj };
        }

        V.shellMode = 'inside';
        V.drillLevel = level;
        V.insideModuleId = modId;
        V.insideFileId = fileId;
        V.insideFunctionId = fnId;
        if (opts && typeof opts.showSoloShell === 'boolean') {
            V.showSoloShell = opts.showSoloShell;
        } else {
            V.showSoloShell = true;
        }
        V.moduleFileFilter = '';
        if (V.inspectorMode === 'mappings') V.inspectorMode = 'inspect';
        if (V.inspectorCollapsed && (!opts || opts.openInspector !== false)) {
            V.setInspectorCollapsed(false);
        }

        if (V.sceneApi) {
            V.sceneApi.setSelection(V.selection);
            if (typeof V.sceneApi.setShellMode === 'function') {
                V.sceneApi.setShellMode('inside', V.insideModuleId, V.showSoloShell, currentDrillTarget());
            }
            if (typeof V.sceneApi.focusDrillTarget === 'function') {
                V.sceneApi.focusDrillTarget();
            } else if (V.insideModuleId && typeof V.sceneApi.focusInsideModule === 'function') {
                V.sceneApi.focusInsideModule(V.insideModuleId);
            }
        }
        syncShellModeUI();
        V.renderControls();
        V.syncInspectorHeader();
        V.renderInspector();
    }

    /**
     * Step one level outward along the breadcrumb trail (`function -> file -> module -> system`).
     */
    function stepDrillUp() {
        if (V.shellMode !== 'inside') return;
        if (V.drillLevel === 'function' && V.insideFileId) {
            enterDrillLevel('file', { moduleId: V.insideModuleId, fileId: V.insideFileId });
        } else if (V.drillLevel === 'file' && V.insideModuleId) {
            enterDrillLevel('module', { moduleId: V.insideModuleId });
        } else {
            V.setShellMode('shell', { fitAfterExit: true });
        }
    }
})(window['MVOrganismView'], window['MVOrganism']);
