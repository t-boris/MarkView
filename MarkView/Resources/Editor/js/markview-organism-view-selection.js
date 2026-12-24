// Code Organism view: shell mode, selection, stimulation and the vital ticker.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.drillIntoHit = drillIntoHit;
    V.setShellMode = setShellMode;
    V.selectAndInspect = selectAndInspect;
    V.stimulateTarget = stimulateTarget;
    V.clearStimulation = clearStimulation;
    V.syncSecondaryBarVisibility = syncSecondaryBarVisibility;
    V.updateVitalTicker = updateVitalTicker;

    const REMOVED_KINDS = new Set(['removedModule', 'removedFile', 'removedFunction']);

    /** How each enterable kind is drilled into (DEC-021). */
    const DRILL_BY_KIND = new Map([
        ['module', drillIntoModule],
        ['file', drillIntoFile],
        ['function', drillIntoFunction],
        ['shellInterface', openInterfaceSource]
    ]);

    /**
     * Handle double-click or "Dive Inside" on any 3D element to drill recursively down to code (DEC-021).
     * Removed items cannot be entered and open their base-revision Inspector instead.
     * @param {{ kind: string, id: string, item: any }|null} hit
     */
    function drillIntoHit(hit) {
        if (!hit || !V.visibleIdx) return;
        if (hit.kind === 'organ') {
            const group = V.findOrgan(hit.id);
            if (group) V.openCutaway(group);
            return;
        }
        if (REMOVED_KINDS.has(hit.kind)) {
            selectAndInspect(hit, { focusCamera: false });
            return;
        }
        const drill = DRILL_BY_KIND.get(hit.kind);
        if (drill) drill(hit);
    }

    function drillIntoModule(hit) {
        if (hit.id) V.enterDrillLevel('module', { moduleId: hit.id });
    }

    function drillIntoFile(hit) {
        if (hit.id && hit.item) V.enterDrillLevel('file', { moduleId: hit.item.moduleId, fileId: hit.id });
    }

    /** A function already entered has nothing deeper than its source, so that opens instead. */
    function drillIntoFunction(hit) {
        if (!hit.id || !hit.item) return;
        if (V.shellMode === 'inside' && V.drillLevel === 'function' && V.insideFunctionId === hit.id) {
            openFunctionSource(hit.item);
        } else {
            V.enterDrillLevel('function', { moduleId: hit.item.moduleId, fileId: hit.item.fileId, functionId: hit.id });
        }
    }

    function openFunctionSource(fn) {
        const ln = fn.sourceLocation && fn.sourceLocation.line;
        const endLn = fn.sourceLocation && fn.sourceLocation.endLine;
        V.openSource(fn.filePath, ln || 1, endLn, V.currentSnapshotId());
    }

    function openInterfaceSource(hit) {
        if (hit.item && hit.item.sourcePath) {
            V.openSource(hit.item.sourcePath, hit.item.line || 1, undefined, V.currentSnapshotId());
        }
    }

    /**
     * Switch shell visibility / inspection mode (DEC-017, DEC-021):
     * - 'shell': full system with outer shell & translucent membranes
     * - 'peel': strip outer shell & selected module membrane while keeping surroundings visible
     * - 'inside': drill into selected module / file / function with Shell Outline interfaces & breadcrumbs
     * @param {'shell'|'peel'|'inside'} nextMode
     * @param {{ moduleId?: string, fileId?: string, functionId?: string, showSoloShell?: boolean, fitAfterExit?: boolean, openInspector?: boolean }=} opts
     */
    function setShellMode(nextMode, opts) {
        if (nextMode === 'inside' && V.selection && V.selection.kind === 'organ') {
            V.openCutaway(V.selection.item);
            return;
        }
        V.dismissCutaway();
        const prevMode = V.shellMode;
        if (nextMode === 'inside') {
            const entry = insideEntry(opts);
            if (entry) {
                V.enterDrillLevel(entry.level, entry.target, opts);
                return;
            }
            // Nothing to go inside of: peel instead.
            resetDrill('peel');
        } else {
            leaveInside(nextMode === 'peel' ? 'peel' : 'shell', prevMode, opts);
        }
        V.syncShellModeUI();
        V.renderControls();
        V.syncInspectorHeader();
        V.renderInspector();
    }

    /** The drill level going inside leads to: what was asked for, else the selection, else a module. */
    function insideEntry(opts) {
        return requestedEntry(opts) || selectedEntry(opts) || moduleEntry(opts);
    }

    function requestedEntry(opts) {
        if (opts && opts.functionId) {
            return { level: 'function', target: { moduleId: opts.moduleId, fileId: opts.fileId, functionId: opts.functionId } };
        }
        if (opts && opts.fileId) return { level: 'file', target: { moduleId: opts.moduleId, fileId: opts.fileId } };
        return null;
    }

    /** A named module wins over the selection. */
    function selectedEntry(opts) {
        if (opts && opts.moduleId) return null;
        const selection = V.selection;
        if (!selection || !selection.item) return null;
        if (selection.kind === 'function') {
            return { level: 'function', target: { moduleId: selection.item.moduleId, fileId: selection.item.fileId, functionId: selection.id } };
        }
        if (selection.kind === 'file') return { level: 'file', target: { moduleId: selection.item.moduleId, fileId: selection.id } };
        return null;
    }

    function moduleEntry(opts) {
        const targetMod = (opts && opts.moduleId && V.visibleIdx && V.visibleIdx.modulesById.get(opts.moduleId)) ||
            V.resolveTargetModuleForInside();
        return targetMod ? { level: 'module', target: { moduleId: targetMod.id } } : null;
    }

    /** Back to the whole system, outside every module. @param {'shell'|'peel'} mode */
    function resetDrill(mode) {
        V.shellMode = mode;
        V.drillLevel = 'system';
        V.insideModuleId = null;
        V.insideFileId = null;
        V.insideFunctionId = null;
        V.showSoloShell = false;
    }

    function leaveInside(mode, prevMode, opts) {
        resetDrill(mode);
        if (!V.sceneApi) return;
        if (typeof V.sceneApi.setShellMode === 'function') {
            V.sceneApi.setShellMode(V.shellMode, null, false, V.currentDrillTarget());
        }
        if (prevMode === 'inside' && (!opts || opts.fitAfterExit !== false)) {
            V.sceneApi.fitCamera();
        }
    }

    /**
     * Select an item, focus the 3D camera onto it, clear active search, and open the Inspector.
     * @param {{ kind: string, id: string, item: any, side?: string|null }} hit
     * @param {{ focusCamera?: boolean, stimulate?: boolean, fromScenario?: boolean }=} opts
     */
    function selectAndInspect(hit, opts) {
        adoptSelection(hit, opts);
        ensureSelectionLayerVisible(hit);
        // Keep Inside drill-down synchronized when navigating to another module, file, function, or external node
        const switchedInsideTarget = V.shellMode === 'inside' && followInsideTarget(hit);
        if (V.sceneApi) showSelectionInScene(hit, opts, switchedInsideTarget);
        if (opts && opts.stimulate && hit.id) {
            stimulateTarget(hit.id);
        }
        V.syncShellModeUI();
        V.syncInspectorHeader();
        V.syncFocusBar();
        V.renderInspector();
    }

    function adoptSelection(hit, opts) {
        V.missingSelection = null;
        V.stepSelected = Boolean(opts?.fromScenario);
        V.revealed = new Map();
        V.selection = hit;
        if (!opts?.fromScenario) V.syncScenarioFromMap(hit);
        V.moduleFileFilter = '';
        // The search stays: what it isolated remains on screen while one of its results is inspected.
        V.searchListOpen = false;
        if (V.inspectorMode === 'mappings') V.inspectorMode = 'inspect';
        if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
    }

    /** Ensure a jumped-to module or external exchange isn't hidden by an active layer filter (DEC-022). */
    function ensureSelectionLayerVisible(hit) {
        const moduleId = V.cutawayId ? null : owningModuleId(hit);
        if (moduleId) V.ensureModuleLayerVisible(moduleId);
        else if (isHiddenExchange(hit)) showExternalLayer();
    }

    /** The module a module, file or function selection belongs to. */
    function owningModuleId(hit) {
        if (!hit) return null;
        if (hit.kind === 'module') return hit.id;
        if (hit.kind !== 'file' && hit.kind !== 'function') return null;
        return hit.item && hit.item.moduleId;
    }

    function isHiddenExchange(hit) {
        return Boolean(hit) && hit.kind === 'externalExchange' && !V.isAllLayersEnabled() && !V.activeLayers.has('external');
    }

    function showExternalLayer() {
        V.activeLayers.add('external');
        V.syncAtlasButtonsUI();
        if (V.sceneApi) V.sceneApi.setAtlasLayer(V.currentLayerFilterArg(), { autoZoom: false });
    }

    const SYSTEM_LEVEL_KINDS = new Set(['externalExchange', 'vessel', 'securityBoundary', 'securityControl']);

    /**
     * Moves the inside drill-down to where the selection is, or back out for what belongs to the whole system.
     * Returns true when the drill target changed to another part of the inside view.
     */
    function followInsideTarget(hit) {
        const next = insideTargetFor(hit);
        if (next) {
            V.drillLevel = next.level;
            V.insideModuleId = next.moduleId;
            V.insideFileId = next.fileId;
            V.insideFunctionId = null;
            return true;
        }
        if (SYSTEM_LEVEL_KINDS.has(hit.kind)) {
            resetDrill('shell');
            if (V.sceneApi && typeof V.sceneApi.setShellMode === 'function') {
                V.sceneApi.setShellMode('shell', null, false, V.currentDrillTarget());
            }
        }
        return false;
    }

    function insideTargetFor(hit) {
        if (hit.kind === 'module') return movedModuleTarget(hit.id);
        if (hit.kind !== 'file' && hit.kind !== 'function') return null;
        const moduleId = hit.item && hit.item.moduleId;
        if (!moduleId || moduleId === V.insideModuleId) return null;
        return hit.kind === 'file'
            ? { level: 'module', moduleId, fileId: null }
            : { level: 'file', moduleId, fileId: hit.item.fileId };
    }

    function movedModuleTarget(moduleId) {
        const moved = moduleId && (moduleId !== V.insideModuleId || V.drillLevel !== 'module');
        return moved ? { level: 'module', moduleId, fileId: null } : null;
    }

    function showSelectionInScene(hit, opts, switchedInsideTarget) {
        V.sceneApi.setSelection(V.selection);
        if (switchedInsideTarget && typeof V.sceneApi.setShellMode === 'function') {
            V.sceneApi.setShellMode('inside', V.insideModuleId, V.showSoloShell, V.currentDrillTarget());
        }
        if (!V.cutawayId && (!opts || opts.focusCamera !== false)) focusCameraOn(hit, switchedInsideTarget);
    }

    /** How the camera frames each kind of selection; a kind without an entry leaves it where it is. */
    const FOCUS_BY_KIND = new Map([
        ['shellInterface', function (api, hit) { if (api.focusShellInterface) api.focusShellInterface(hit.id); }],
        ['module', focusOnModule],
        ['externalExchange', function (api, hit) { api.focusExternalExchange(hit.id); }],
        ['messageBus', function (api, hit) { api.focusMessageBus(hit.id); }],
        ['messageSubject', function (api, hit) { if (hit.item) api.focusMessageBus(hit.item.busId); }],
        ['securityBoundary', function (api, hit) { if (api.focusSecurityBoundary) api.focusSecurityBoundary(hit.id); }],
        ['file', function (api, hit) { if (api.focusFile) api.focusFile(hit.id); }],
        ['function', function (api, hit) { if (hit.item && hit.item.fileId && api.focusFile) api.focusFile(hit.item.fileId); }],
        ['vessel', function (api, hit) { if (api.focusVessel) api.focusVessel(hit.id); }]
    ]);

    function focusCameraOn(hit, switchedInsideTarget) {
        if (V.shellMode === 'inside' && switchedInsideTarget && typeof V.sceneApi.focusDrillTarget === 'function') {
            V.sceneApi.focusDrillTarget();
            return;
        }
        const focus = FOCUS_BY_KIND.get(hit.kind);
        if (focus) focus(V.sceneApi, hit);
    }

    function focusOnModule(api, hit) {
        if (V.shellMode === 'inside' && typeof api.focusInsideModule === 'function') api.focusInsideModule(hit.id);
        else api.focusModule(hit.id);
    }

    /** @param {string} targetId */
    function stimulateTarget(targetId) {
        if (!targetId) return;
        V.stimulatedTargetId = targetId;
        V.vitalFlowPlaying = true;
        V.flowPlayBtn.textContent = 'Pause';
        V.flowPlayBtn.classList.add('on');
        V.flowPlayBtn.setAttribute('aria-pressed', 'true');
        V.clearStimBtn.hidden = false;
        if (V.sceneApi) V.sceneApi.setVitalFlow(V.activeFlowId, V.stimulatedTargetId, V.vitalFlowPlaying);
        V.renderInspector();
    }

    function clearStimulation() {
        V.stimulatedTargetId = null;
        V.clearStimBtn.hidden = true;
        if (V.sceneApi) V.sceneApi.setVitalFlow(V.activeFlowId, null, V.vitalFlowPlaying);
        V.renderInspector();
    }

    function syncSecondaryBarVisibility() {
        const st = V.currentState() || {};
        V.secondaryBarOpen = V.secondaryBarUserOpen || needsSecondaryBar(st);
        V.secondaryBar.hidden = !V.secondaryBarOpen;
        V.secondaryToggleBtn.setAttribute('aria-expanded', String(V.secondaryBarOpen));
        V.secondaryToggleBtn.classList.toggle('on', V.secondaryBarOpen);
        const recCount = (st.recordings || []).length;
        V.secondaryToggleBtn.textContent = 'Traces / Snapshots' + (recCount ? ' (' + recCount + ')' : '') + (V.secondaryBarOpen ? ' ▴' : ' ▾');
        if (V.sceneApi) V.sceneApi.resize();
    }

    /** A recording, a comparison or a saved snapshot on screen opens the bar by itself. */
    function needsSecondaryBar(st) {
        return Boolean(st.activeRecording || st.comparison || (st.liveMode === false && st.model && st.model.sourceKind !== 'liveWorkspace'));
    }

    /**
     * Update the live 1-line Active Vital Signal ticker inside the floating Identity Card.
     * @param {any} step
     */
    function updateVitalTicker(step) {
        V.lastVitalStep = step || null;
        const dark = V.isDark();
        if (!step) {
            V.idTickerDot.style.background = dark ? '#38e8d8' : '#0b8f82';
            V.idTickerText.textContent = V.stimulatedTargetId ? 'Tracing live signal cascade…' : 'Live signal flow active';
            V.idTickerJump.hidden = true;
            return;
        }
        const ps = M.protocolStyle(step.transport, dark);
        V.idTickerDot.style.background = ps.color;
        V.idTickerText.textContent = step.actionLabel || signalPath(step, ps.label);
        V.idTickerJump.hidden = !step.sourcePath;
    }

    function signalPath(step, protocolLabel) {
        const toName = moduleName(step.toModuleId);
        return protocolLabel + ': ' + moduleName(step.fromModuleId) + (toName ? ' → ' + toName : '');
    }

    /** The module's name, or its id when the visible map does not hold it. */
    function moduleName(moduleId) {
        return V.visibleIdx && moduleId && V.visibleIdx.modulesById.has(moduleId)
            ? V.visibleIdx.modulesById.get(moduleId).name
            : (moduleId || '');
    }
})(window['MVOrganismView'], window['MVOrganism']);
