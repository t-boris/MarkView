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
        const layerId = moduleLayerId(moduleId);
        if (layerId && !V.activeLayers.has(layerId)) {
            V.activeLayers.add(layerId);
            syncAtlasButtonsUI();
            if (V.sceneApi) V.sceneApi.setAtlasLayer(currentLayerFilterArg(), { autoZoom: false });
        }
    }

    /** @param {string} moduleId */
    function moduleLayerId(moduleId) {
        const oa = V.visibleModel.anatomy && V.visibleModel.anatomy.organs && V.visibleModel.anatomy.organs[moduleId];
        return M.systemToLayerId ? M.systemToLayerId(oa && oa.system) : 'core';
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
        return selectedModule() || currentInsideModule() || largestModule();
    }

    /** The selected module, or the module the selection belongs to. */
    function selectedModule() {
        const selection = V.selection;
        if (!selection || !selection.item) return null;
        if (selection.kind === 'module') return V.visibleIdx.modulesById.get(selection.id) || selection.item;
        return selection.item.moduleId ? V.visibleIdx.modulesById.get(selection.item.moduleId) || null : null;
    }

    function currentInsideModule() {
        if (!V.insideModuleId || !V.visibleIdx.modulesById.has(V.insideModuleId)) return null;
        return V.visibleIdx.modulesById.get(V.insideModuleId);
    }

    function largestModule() {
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
                openCrumb(c);
            }, 'organism-crumb-btn' + (isLast ? ' is-current' : ''), 'Jump to ' + (c.sub || 'System') + ': ' + c.label);
            btn.dataset.organismCrumb = c.level;
            container.append(btn);
        });
    }

    /** How a crumb below the system one enters its level, by level. */
    const CRUMB_OPENERS = new Map([
        ['module', id => enterDrillLevel('module', { moduleId: id })],
        ['file', openFileCrumb],
        ['function', openFunctionCrumb]
    ]);

    /** @param {{ level: string, id?: string|null }} crumb */
    function openCrumb(crumb) {
        if (crumb.level === 'system') {
            V.setShellMode('shell', { fitAfterExit: true });
            return;
        }
        const open = CRUMB_OPENERS.get(crumb.level);
        if (open && crumb.id) open(crumb.id);
    }

    function openFileCrumb(id) {
        const f = V.visibleIdx && V.visibleIdx.filesById.get(id);
        if (f) enterDrillLevel('file', { moduleId: f.moduleId, fileId: f.id });
    }

    function openFunctionCrumb(id) {
        const fn = V.visibleIdx && V.visibleIdx.functionsById.get(id);
        if (fn) enterDrillLevel('function', { moduleId: fn.moduleId, fileId: fn.fileId, functionId: fn.id });
    }

    function setPressed(button, on) {
        button.classList.toggle('on', on);
        button.setAttribute('aria-pressed', String(on));
    }

    function syncShellModeUI() {
        setPressed(V.shellModeBtn, V.shellMode === 'shell');
        setPressed(V.peelModeBtn, V.shellMode === 'peel');
        setPressed(V.insideModeBtn, V.shellMode === 'inside');
        V.insideModeBtn.textContent = insideModeLabel();
        syncInsideBanner();
    }

    /** What the Inside button would enter next, given the level and the selection. */
    function insideModeLabel() {
        const kind = V.shellMode === 'inside' && V.selection ? V.selection.kind : null;
        if (V.drillLevel === 'module' && kind === 'file') return '◎ Inside File';
        if ((V.drillLevel === 'module' || V.drillLevel === 'file') && kind === 'function') return '◎ Inside Fn';
        return '◎ Inside';
    }

    /** The module, file or function the view is inside of, if it is inside one. */
    function insideUnit(id, table) {
        return V.shellMode === 'inside' && id && V.visibleIdx ? V.visibleIdx[table].get(id) : null;
    }

    function syncInsideBanner() {
        const insideMod = insideUnit(V.insideModuleId, 'modulesById');
        if (!insideMod) {
            V.insideBanner.hidden = true;
            return;
        }
        describeInside(insideMod, insideUnit(V.insideFileId, 'filesById'), insideUnit(V.insideFunctionId, 'functionsById'));
        populateBreadcrumbs(V.insideBreadcrumbs, currentDrillTarget());
        setPressed(V.soloShellToggleBtn, V.showSoloShell);
        V.soloShellToggleBtn.textContent = V.showSoloShell ? '◉ Shell Outline' : '◯ Shell Outline';
        V.insideBanner.hidden = false;
    }

    function describeInside(mod, file, fn) {
        if (V.drillLevel === 'function' && fn && file) {
            describeInsideFunction(file, fn);
        } else if (V.drillLevel === 'file' && file) {
            describeInsideFile(file);
        } else {
            describeInsideModule(mod);
        }
    }

    function setInsideText(name, meta) {
        V.insideTitle.textContent = '◎ Inside: ' + name;
        V.insideMeta.textContent = meta;
    }

    function interfaceCount(kind, id) {
        return M.collectUnitInterfaces(V.visibleModel, V.visibleIdx, kind, id, V.isDark()).length;
    }

    function describeInsideFunction(file, fn) {
        const ln = fn.sourceLocation && fn.sourceLocation.line;
        setInsideText(fn.qualifiedName || fn.name,
            file.name + (ln ? (':' + ln) : '') + ' · ' + (fn.loc || 0) + ' LOC · dbl-click for code');
    }

    function describeInsideFile(file) {
        const fileFns = V.visibleIdx.functionsByFile.get(file.id) || [];
        const ifCount = interfaceCount('file', file.id);
        setInsideText(file.name, fileFns.length + (fileFns.length === 1 ? ' fn' : ' fns') +
            ' · ' + ifCount + (ifCount === 1 ? ' interface' : ' interfaces') + ' · dbl-click fn');
    }

    function describeInsideModule(mod) {
        const modFiles = V.visibleIdx.filesByModule.get(mod.id) || [];
        const modFns = V.visibleIdx.functionsByModule.get(mod.id) || [];
        const ifCount = interfaceCount('module', mod.id);
        setInsideText(mod.name, modFiles.length + (modFiles.length === 1 ? ' file' : ' files') +
            ' · ' + modFns.length + ' fns · ' + ifCount + ' interfaces · dbl-click file');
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
        const target = V.visibleModel && V.visibleIdx && level !== 'system' ? resolveDrill(level, ids) : null;
        if (!target) {
            V.setShellMode('shell', { fitAfterExit: true });
            return;
        }
        applyDrill(target, opts);
        showDrillInScene();
        syncShellModeUI();
        V.renderControls();
        V.syncInspectorHeader();
        V.renderInspector();
    }

    /**
     * The level that can really be entered: the asked function or file when the model has it, else a module.
     * Null when there is no module at all.
     */
    function resolveDrill(level, ids) {
        const asked = level === 'function' ? resolveFunctionDrill(ids && ids.functionId)
            : level === 'file' ? resolveFileDrill(ids && ids.fileId) : null;
        return asked || resolveModuleDrill((ids && ids.moduleId) || V.insideModuleId);
    }

    function resolveFunctionDrill(functionId) {
        if (!functionId || !V.visibleIdx.functionsById.has(functionId)) return null;
        const fnObj = V.visibleIdx.functionsById.get(functionId);
        return {
            level: 'function', moduleId: fnObj.moduleId, fileId: fnObj.fileId, functionId,
            selection: { kind: 'function', id: fnObj.id, item: fnObj }
        };
    }

    function resolveFileDrill(fileId) {
        if (!fileId || !V.visibleIdx.filesById.has(fileId)) return null;
        const fileObj = V.visibleIdx.filesById.get(fileId);
        return {
            level: 'file', moduleId: fileObj.moduleId, fileId, functionId: null,
            selection: { kind: 'file', id: fileObj.id, item: fileObj }
        };
    }

    function resolveModuleDrill(moduleId) {
        const modObj = (moduleId && V.visibleIdx.modulesById.get(moduleId)) || resolveTargetModuleForInside();
        if (!modObj) return null;
        return {
            level: 'module', moduleId: modObj.id, fileId: null, functionId: null,
            selection: { kind: 'module', id: modObj.id, item: modObj }
        };
    }

    function applyDrill(target, opts) {
        V.selection = target.selection;
        V.shellMode = 'inside';
        V.drillLevel = target.level;
        V.insideModuleId = target.moduleId;
        V.insideFileId = target.fileId;
        V.insideFunctionId = target.functionId;
        V.showSoloShell = opts && typeof opts.showSoloShell === 'boolean' ? opts.showSoloShell : true;
        V.moduleFileFilter = '';
        if (V.inspectorMode === 'mappings') V.inspectorMode = 'inspect';
        if (V.inspectorCollapsed && (!opts || opts.openInspector !== false)) {
            V.setInspectorCollapsed(false);
        }
    }

    function showDrillInScene() {
        if (!V.sceneApi) return;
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
