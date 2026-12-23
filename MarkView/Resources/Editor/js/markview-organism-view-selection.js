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
        if (hit.kind === 'removedModule' || hit.kind === 'removedFile' || hit.kind === 'removedFunction') {
            selectAndInspect(hit, { focusCamera: false });
            return;
        }
        if (hit.kind === 'module' && hit.id) {
            V.enterDrillLevel('module', { moduleId: hit.id });
        } else if (hit.kind === 'file' && hit.id && hit.item) {
            V.enterDrillLevel('file', { moduleId: hit.item.moduleId, fileId: hit.id });
        } else if (hit.kind === 'function' && hit.id && hit.item) {
            if (V.shellMode === 'inside' && V.drillLevel === 'function' && V.insideFunctionId === hit.id) {
                const ln = hit.item.sourceLocation && hit.item.sourceLocation.line;
                const endLn = hit.item.sourceLocation && hit.item.sourceLocation.endLine;
                V.openSource(hit.item.filePath, ln || 1, endLn, V.currentSnapshotId());
            } else {
                V.enterDrillLevel('function', { moduleId: hit.item.moduleId, fileId: hit.item.fileId, functionId: hit.id });
            }
        } else if (hit.kind === 'shellInterface' && hit.item && hit.item.sourcePath) {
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
            if (opts && opts.functionId) {
                V.enterDrillLevel('function', { moduleId: opts.moduleId, fileId: opts.fileId, functionId: opts.functionId }, opts);
                return;
            }
            if (opts && opts.fileId) {
                V.enterDrillLevel('file', { moduleId: opts.moduleId, fileId: opts.fileId }, opts);
                return;
            }
            if (!opts || !opts.moduleId) {
                if (V.selection && V.selection.kind === 'function' && V.selection.item) {
                    V.enterDrillLevel('function', { moduleId: V.selection.item.moduleId, fileId: V.selection.item.fileId, functionId: V.selection.id }, opts);
                    return;
                }
                if (V.selection && V.selection.kind === 'file' && V.selection.item) {
                    V.enterDrillLevel('file', { moduleId: V.selection.item.moduleId, fileId: V.selection.id }, opts);
                    return;
                }
            }
            const targetMod = (opts && opts.moduleId && V.visibleIdx && V.visibleIdx.modulesById.get(opts.moduleId)) ||
                V.resolveTargetModuleForInside();
            if (!targetMod) {
                V.shellMode = 'peel';
                V.drillLevel = 'system';
                V.insideModuleId = null;
                V.insideFileId = null;
                V.insideFunctionId = null;
                V.showSoloShell = false;
            } else {
                V.enterDrillLevel('module', { moduleId: targetMod.id }, opts);
                return;
            }
        } else {
            V.shellMode = nextMode === 'peel' ? 'peel' : 'shell';
            V.drillLevel = 'system';
            V.insideModuleId = null;
            V.insideFileId = null;
            V.insideFunctionId = null;
            V.showSoloShell = false;
            if (V.sceneApi) {
                if (typeof V.sceneApi.setShellMode === 'function') {
                    V.sceneApi.setShellMode(V.shellMode, null, false, V.currentDrillTarget());
                }
                if (prevMode === 'inside' && (!opts || opts.fitAfterExit !== false)) {
                    V.sceneApi.fitCamera();
                }
            }
        }
        V.syncShellModeUI();
        V.renderControls();
        V.syncInspectorHeader();
        V.renderInspector();
    }

    /**
     * Select an item, focus the 3D camera onto it, clear active search, and open the Inspector.
     * @param {{ kind: string, id: string, item: any, side?: string|null }} hit
     * @param {{ focusCamera?: boolean, stimulate?: boolean, fromScenario?: boolean }=} opts
     */
    function selectAndInspect(hit, opts) {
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

        // Ensure a jumped-to module or external exchange isn't hidden by an active layer filter (DEC-022)
        if (!V.cutawayId && hit && hit.kind === 'module' && hit.id) {
            V.ensureModuleLayerVisible(hit.id);
        } else if (!V.cutawayId && hit && (hit.kind === 'file' || hit.kind === 'function') && hit.item && hit.item.moduleId) {
            V.ensureModuleLayerVisible(hit.item.moduleId);
        } else if (hit && hit.kind === 'externalExchange' && !V.isAllLayersEnabled() && !V.activeLayers.has('external')) {
            V.activeLayers.add('external');
            V.syncAtlasButtonsUI();
            if (V.sceneApi) V.sceneApi.setAtlasLayer(V.currentLayerFilterArg(), { autoZoom: false });
        }

        // Keep Inside drill-down synchronized when navigating to another module, file, function, or external node
        let switchedInsideTarget = false;
        if (V.shellMode === 'inside') {
            if (hit.kind === 'module' && hit.id && (hit.id !== V.insideModuleId || V.drillLevel !== 'module')) {
                V.drillLevel = 'module';
                V.insideModuleId = hit.id;
                V.insideFileId = null;
                V.insideFunctionId = null;
                switchedInsideTarget = true;
            } else if (hit.kind === 'file' && hit.item && hit.item.moduleId && hit.item.moduleId !== V.insideModuleId) {
                V.drillLevel = 'module';
                V.insideModuleId = hit.item.moduleId;
                V.insideFileId = null;
                V.insideFunctionId = null;
                switchedInsideTarget = true;
            } else if (hit.kind === 'function' && hit.item && hit.item.moduleId && hit.item.moduleId !== V.insideModuleId) {
                V.drillLevel = 'file';
                V.insideModuleId = hit.item.moduleId;
                V.insideFileId = hit.item.fileId;
                V.insideFunctionId = null;
                switchedInsideTarget = true;
            } else if (hit.kind === 'externalExchange' || hit.kind === 'vessel' || hit.kind === 'securityBoundary' || hit.kind === 'securityControl') {
                V.shellMode = 'shell';
                V.drillLevel = 'system';
                V.insideModuleId = null;
                V.insideFileId = null;
                V.insideFunctionId = null;
                V.showSoloShell = false;
                if (V.sceneApi && typeof V.sceneApi.setShellMode === 'function') {
                    V.sceneApi.setShellMode('shell', null, false, V.currentDrillTarget());
                }
            }
        }

        if (V.sceneApi) {
            V.sceneApi.setSelection(V.selection);
            if (switchedInsideTarget && typeof V.sceneApi.setShellMode === 'function') {
                V.sceneApi.setShellMode('inside', V.insideModuleId, V.showSoloShell, V.currentDrillTarget());
            }
            if (!V.cutawayId && (!opts || opts.focusCamera !== false)) {
                if (V.shellMode === 'inside' && switchedInsideTarget && typeof V.sceneApi.focusDrillTarget === 'function') {
                    V.sceneApi.focusDrillTarget();
                } else if (hit.kind === 'shellInterface' && V.sceneApi.focusShellInterface) V.sceneApi.focusShellInterface(hit.id);
                else if (V.shellMode === 'inside' && hit.kind === 'module' && typeof V.sceneApi.focusInsideModule === 'function') {
                    V.sceneApi.focusInsideModule(hit.id);
                } else if (hit.kind === 'module') V.sceneApi.focusModule(hit.id);
                else if (hit.kind === 'externalExchange') V.sceneApi.focusExternalExchange(hit.id);
                else if (hit.kind === 'messageBus') V.sceneApi.focusMessageBus(hit.id);
                else if (hit.kind === 'messageSubject' && hit.item) V.sceneApi.focusMessageBus(hit.item.busId);
                else if (hit.kind === 'securityBoundary' && V.sceneApi.focusSecurityBoundary) V.sceneApi.focusSecurityBoundary(hit.id);
                else if (hit.kind === 'file' && V.sceneApi.focusFile) V.sceneApi.focusFile(hit.id);
                else if (hit.kind === 'function' && hit.item && hit.item.fileId && V.sceneApi.focusFile) V.sceneApi.focusFile(hit.item.fileId);
                else if (hit.kind === 'vessel' && V.sceneApi.focusVessel) V.sceneApi.focusVessel(hit.id);
            }
        }
        if (opts && opts.stimulate && hit.id) {
            stimulateTarget(hit.id);
        }
        V.syncShellModeUI();
        V.syncInspectorHeader();
        V.syncFocusBar();
        V.renderInspector();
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
        const autoOpen = Boolean(st.activeRecording || st.comparison || (st.liveMode === false && st.model && st.model.sourceKind !== 'liveWorkspace'));
        V.secondaryBarOpen = V.secondaryBarUserOpen || autoOpen;
        V.secondaryBar.hidden = !V.secondaryBarOpen;
        V.secondaryToggleBtn.setAttribute('aria-expanded', String(V.secondaryBarOpen));
        V.secondaryToggleBtn.classList.toggle('on', V.secondaryBarOpen);
        const recCount = (st.recordings || []).length;
        V.secondaryToggleBtn.textContent = 'Traces / Snapshots' + (recCount ? ' (' + recCount + ')' : '') + (V.secondaryBarOpen ? ' ▴' : ' ▾');
        if (V.sceneApi) V.sceneApi.resize();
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
        if (step.actionLabel) {
            V.idTickerText.textContent = step.actionLabel;
        } else {
            const fromName = V.visibleIdx && step.fromModuleId && V.visibleIdx.modulesById.has(step.fromModuleId)
                ? V.visibleIdx.modulesById.get(step.fromModuleId).name
                : (step.fromModuleId || '');
            const toName = V.visibleIdx && step.toModuleId && V.visibleIdx.modulesById.has(step.toModuleId)
                ? V.visibleIdx.modulesById.get(step.toModuleId).name
                : (step.toModuleId || '');
            V.idTickerText.textContent = ps.label + ': ' + fromName + (toName ? ' → ' + toName : '');
        }
        V.idTickerJump.hidden = !step.sourcePath;
    }
})(window['MVOrganismView'], window['MVOrganism']);
