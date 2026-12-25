// Code Organism 3D Living Biological Anatomy View inside MarkView X-Ray
// (REQ-002, REQ-003, REQ-005, REQ-006, DEC-005, DEC-011, DEC-012, DEC-013, DEC-014).
// Connects Swift's window.setOrganismState(rootPath, state) and A.post('organism*', ...) to the
// biological Three.js 3D body scene. This file, loaded after the other organism view files, holds
// the event listeners and the X-Ray lifecycle entry points.
(function (V, A) {
    'use strict';

    if (!V) return;

    V.normRoot = normRoot;

    // ------------------------------------------------------------------ Event listeners

    V.searchInput.addEventListener('input', function () {
        V.searchQuery = V.searchInput.value;
        V.searchClearBtn.hidden = !V.searchQuery;
        V.searchListOpen = true;
        V.searchChanged();
    });
    V.searchInput.addEventListener('keydown', function (ev) {
        if ((ev.key === 'ArrowDown' || ev.key === 'Enter') && V.searchQuery) {
            ev.preventDefault();
            V.focusFirst(V.inspectorBody);
        } else if (ev.key === 'Escape' && V.searchQuery) {
            ev.preventDefault();
            V.clearSearch();
            ev.stopPropagation();
        }
    });
    V.searchInput.addEventListener('focus', function () {
        if (V.searchQuery.trim() && !V.searchListOpen) {
            V.searchListOpen = true;
            V.renderInspector();
        }
    });
    V.arrangeSelect.addEventListener('change', function () {
        V.setArrangeMode(V.arrangeSelect.value || 'organs');
    });
    V.signalDirSelect.addEventListener('change', function () {
        V.signalDirection = V.signalDirSelect.value === 'upstream' ? 'upstream' : 'downstream';
        if (V.signal) V.recomputeSignal(false);
    });

    // Keyboard shortcuts for smooth pan, mode toggle (H), shell peel (P), inside-only (I), fit (F), and Esc.
    window.addEventListener('keydown', function (ev) {
        if (!V.active || !V.sceneApi) return;
        const target = ev.target instanceof HTMLElement ? ev.target : document.body;
        if (target && (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA' || target.tagName === 'SELECT' || target.isContentEditable)) {
            return;
        }
        if (target !== document.body && !V.root.contains(target)) return;
        if (ev.defaultPrevented || ev.metaKey || ev.ctrlKey || ev.altKey || target.closest('dialog')) return;
        if (V.navigateKey(ev, target)) {
            ev.preventDefault();
            return;
        }
        if (V.cutawayId || target.closest('button, summary') && (ev.key === 'Enter' || ev.key === ' ')) return;
        if (ev.key === 'ArrowLeft') {
            ev.preventDefault();
            V.sceneApi.panBy(-1, 0);
        } else if (ev.key === 'ArrowRight') {
            ev.preventDefault();
            V.sceneApi.panBy(1, 0);
        } else if (ev.key === 'ArrowUp') {
            ev.preventDefault();
            V.sceneApi.panBy(0, 1);
        } else if (ev.key === 'ArrowDown') {
            ev.preventDefault();
            V.sceneApi.panBy(0, -1);
        } else if (ev.key === 'h' || ev.key === 'H') {
            V.setInteractionMode(V.interactionMode === 'pan' ? 'orbit' : 'pan');
        } else if (ev.key === 'p' || ev.key === 'P') {
            V.setShellMode(V.shellMode === 'peel' ? 'shell' : 'peel', { fitAfterExit: V.shellMode === 'inside' });
        } else if (ev.key === 'i' || ev.key === 'I') {
            if (V.shellMode === 'inside') {
                if (V.drillLevel === 'module' && V.selection && V.selection.kind === 'file' && V.selection.item) {
                    V.enterDrillLevel('file', { moduleId: V.selection.item.moduleId, fileId: V.selection.id });
                } else if ((V.drillLevel === 'module' || V.drillLevel === 'file') && V.selection && V.selection.kind === 'function' && V.selection.item) {
                    V.enterDrillLevel('function', { moduleId: V.selection.item.moduleId, fileId: V.selection.item.fileId, functionId: V.selection.id });
                } else {
                    V.setShellMode('shell', { fitAfterExit: true });
                }
            } else {
                V.setShellMode('inside', { openInspector: true });
            }
        } else if (ev.key === 'f' || ev.key === 'F') {
            V.sceneApi.fitCamera();
        } else if (ev.key === 'a' || ev.key === 'A') {
            const entry = V.selectionEntry();
            if (entry) V.toggleActive(entry);
        } else if (ev.key === ']' && V.signal) {
            V.setSignalStep(V.signal.step + 1);
        } else if (ev.key === '[' && V.signal) {
            V.setSignalStep(V.signal.step - 1);
        } else if (ev.key === 'Backspace') {
            if (V.shellMode === 'inside') {
                ev.preventDefault();
                V.stepDrillUp();
            }
        } else if (ev.key === 'Enter') {
            if (V.selection && (V.selection.kind === 'module' || V.selection.kind === 'file' || V.selection.kind === 'function')) {
                ev.preventDefault();
                V.drillIntoHit(V.selection);
            }
        } else if (ev.key === 'Escape') {
            if (V.shellMode === 'inside') V.stepDrillUp();
            else if (V.shellMode === 'peel') V.setShellMode('shell');
            else if (V.signal) V.stopSignal();
            else if (V.neighborFocus) V.setNeighborFocus(null);
            else if (V.selection) {
                V.selection = null;
                if (V.sceneApi) V.sceneApi.setSelection(null);
                V.syncInspectorHeader();
                V.renderInspector();
            } else if (!V.isAllLayersEnabled()) V.setAllLayersEnabled(true);
        }
    });

    V.flowSelect.addEventListener('change', function () {
        V.activeFlowId = V.flowSelect.value || 'all';
        V.stimulatedTargetId = null;
        V.clearStimBtn.hidden = true;
        if (V.sceneApi) {
            V.sceneApi.setVitalFlow(V.activeFlowId, null, V.vitalFlowPlaying);
            if (V.activeFlowId !== 'all' && V.visibleModel && V.visibleModel.anatomy) {
                const fl = (V.visibleModel.anatomy.vitalFlows || []).find(function (f) { return f.id === V.activeFlowId; });
                if (fl && fl.entryModuleId) V.sceneApi.focusModule(fl.entryModuleId);
            }
        }
        V.renderInspector();
    });

    V.revisionSelect.addEventListener('change', function () {
        const val = V.revisionSelect.value;
        if (!val) return;
        const st = V.currentState() || {};
        const targetRef = val === 'live' ? 'live' : (val.indexOf('ref:') === 0 ? val.slice(4) : val);
        if (V.ownRevisionDiff(st) && V.selectedCompareBaseRef) {
            A.post('organismCompareRevisions', {
                baseRevision: V.selectedCompareBaseRef,
                targetRevision: targetRef,
                includeTestsAndDocs: V.includeTestsAndDocs
            });
        } else if (targetRef === 'live') {
            A.post('organismBuild', { mode: 'live', includeTestsAndDocs: V.includeTestsAndDocs });
        } else {
            A.post('organismBuild', { mode: 'commit', gitRevision: targetRef, includeTestsAndDocs: V.includeTestsAndDocs });
        }
    });

    V.compareRevSelect.addEventListener('change', function () {
        const baseRef = V.compareRevSelect.value;
        V.selectedCompareBaseRef = baseRef || '';
        if (!baseRef) {
            V.diffChangedOnly = true;
            V.diffChangedOnlyBtn.classList.add('on');
            V.diffChangedOnlyBtn.setAttribute('aria-pressed', 'true');
            A.post('organismCompareRevisions', { includeTestsAndDocs: V.includeTestsAndDocs });
            return;
        }
        V.diffChangedOnly = true;
        V.diffChangedOnlyBtn.classList.add('on');
        V.diffChangedOnlyBtn.setAttribute('aria-pressed', 'true');
        V.diffChangedOnlyBtn.textContent = '◉ Changes Only';
        const st = V.currentState() || {};
        const targetRef = V.isCurrentlyLive(st)
            ? 'live'
            : (st.activeGitRef || (st.model && st.model.gitRevision) || 'live');
        if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
        V.selection = null;
        if (V.sceneApi) V.sceneApi.setSelection(null);
        A.post('organismCompareRevisions', {
            baseRevision: baseRef,
            targetRevision: targetRef,
            includeTestsAndDocs: V.includeTestsAndDocs
        });
    });

    V.snapSelect.addEventListener('change', function () {
        const val = V.snapSelect.value;
        if (!val) return;
        if (val.indexOf('snap:') === 0) {
            A.post('organismSelectSnapshot', { snapshotId: val.slice(5) });
        } else if (val.indexOf('commit:') === 0) {
            A.post('organismBuild', { mode: 'commit', gitRevision: val.slice(7), includeTestsAndDocs: V.includeTestsAndDocs });
        }
    });

    V.recSelect.addEventListener('change', function () {
        const id = V.recSelect.value;
        A.post('organismSelectRecording', id ? { recordingId: id } : {});
    });

    V.cmpSelect.addEventListener('change', function () {
        const st = V.currentState();
        const activeId = st && st.activeRecording && st.activeRecording.recordingId;
        const otherId = V.cmpSelect.value;
        if (!activeId) return;
        if (!otherId) {
            A.post('organismSelectRecording', { recordingId: activeId });
        } else {
            A.post('organismCompare', { recordingIdA: activeId, recordingIdB: otherId });
        }
    });

    V.speedSelect.addEventListener('change', function () {
        V.playbackSpeed = Math.max(0.1, Number(V.speedSelect.value) || 1);
    });

    V.scrubber.addEventListener('input', function () {
        V.pausePlayback();
        V.seekRecording(Number(V.scrubber.value) || 0);
    });

    // ------------------------------------------------------------------ X-Ray lifecycle entrypoints

    function beginSnapshot() {
        // Lightweight hook aligned with A.process.beginSnapshot
    }

    function reset() {
        V.clearNavigation();
        V.overlays.clear();
        V.dismissCutaway();
        V.pausePlayback();
        V.scenarioRequest = null;
        V.resetScenario();
        resetSelectionAndDrill();
        resetSearch();
        resetSignalAndArrangement();
        resetLayersAndRevision();
        resetTimeline();
        clearCameraDebounce();
        resetScene();
        V.syncShellModeUI();
        V.syncFocusBar();
    }

    function resetSelectionAndDrill() {
        V.selection = null;
        V.neighborFocus = null;
        V.atlasFocus = null;
        V.shellMode = 'shell';
        V.drillLevel = 'system';
        V.insideModuleId = null;
        V.insideFileId = null;
        V.insideFunctionId = null;
        V.showSoloShell = true;
    }

    function resetSearch() {
        V.searchQuery = '';
        V.searchInput.value = '';
        V.searchClearBtn.hidden = true;
        V.searchListOpen = false;
        V.searchState = null;
        V.contentSearch = null;
        V.contentSearchPending = '';
        if (V.contentSearchTimer) {
            window.clearTimeout(V.contentSearchTimer);
            V.contentSearchTimer = 0;
        }
    }

    function resetSignalAndArrangement() {
        V.stopSignalTimer();
        V.signal = null;
        V.signalFrameCache = null;
        V.signalGraphModel = null;
        V.signalGraphCache = null;
        V.pinnedFocus = null;
        V.activeOnly = false;
        V.arrangeCache = null;
        V.moduleFileFilter = '';
        V.stimulatedTargetId = null;
    }

    function resetLayersAndRevision() {
        V.activeLayers = new Set(V.ALL_FILTER_LAYER_IDS);
        V.syncAtlasButtonsUI();
        V.activeFlowId = 'all';
        V.lastVitalStep = null;
        V.renderedModelKey = '';
        V.renderedDiffKey = '';
        V.renderedDevelopment = null;
        V.diffChangedOnly = true;
        V.selectedCompareBaseRef = '';
        V.diffBanner.hidden = true;
        V.restoredCameraSnapshotId = '';
    }

    function resetTimeline() {
        V.renderedTimelineKey = '';
        V.evaluatedPlayback = null;
        V.evaluatedComparison = null;
        V.playbackMs = 0;
        V.playbackDurationMs = 0;
        V.clearStimBtn.hidden = true;
    }

    function clearCameraDebounce() {
        if (V.cameraDebounceTimer) {
            window.clearTimeout(V.cameraDebounceTimer);
            V.cameraDebounceTimer = 0;
        }
    }

    function resetScene() {
        if (!V.sceneApi) return;
        V.sceneApi.setSelection(null);
        V.sceneApi.setAtlasLayer('all', { autoZoom: false });
        if (V.sceneApi.setNeighborFocus) V.sceneApi.setNeighborFocus(null);
        if (V.sceneApi.setShellMode) V.sceneApi.setShellMode('shell', null, false);
        if (V.sceneApi.setRevisionDiff) V.sceneApi.setRevisionDiff(null, false);
        V.sceneApi.setPlaybackState(null, null);
        V.sceneApi.setVitalFlow('all', null, V.vitalFlowPlaying);
        V.sceneApi.setLit(null);
        V.sceneApi.setFocus(null);
    }

    /** @param {string|null|undefined} p */
    function normRoot(p) {
        return String(p || '').replace(/\/+$/, '');
    }

    function render(nextPayload) {
        const rootKey = adoptPayload(nextPayload);
        showOrganism();
        requestInitialBuild(rootKey);
        V.syncSceneData();
        V.renderControls();
        V.syncTimelineStructure();
        syncScenarioSelection();
        V.syncInspectorHeader();
        V.syncFocusBar();
        V.renderInspector();
    }

    /** Takes over the X-Ray payload, adding a state pushed before it arrived; returns its root key. */
    function adoptPayload(nextPayload) {
        V.payload = nextPayload || {};
        const rootKey = normRoot(V.payload.root);
        if (!V.payload.organismState && V.pendingStates.has(rootKey)) {
            V.payload.organismState = V.pendingStates.get(rootKey);
        }
        return rootKey;
    }

    function showOrganism() {
        V.loadActiveEntries();
        V.active = true;
        V.root.hidden = false;
        V.main.classList.add('organism-mode');

        if (!V.sceneApi) {
            V.ensureScene();
        } else {
            V.sceneApi.resume();
            V.sceneApi.resize();
        }
    }

    // Automatically trigger an initial live organism build once when opening Organism for a root.
    function requestInitialBuild(rootKey) {
        if (!V.payload.organismState && !V.autoBuildRequestedRoots.has(rootKey)) {
            V.autoBuildRequestedRoots.add(rootKey);
            A.post('organismBuild', { mode: 'live', includeTestsAndDocs: V.includeTestsAndDocs });
        }
    }

    function syncScenarioSelection() {
        const previousScenario = V.scenario;
        V.syncScenario();
        if (V.scenario && V.scenario !== previousScenario && !V.scenarioRecord && V.scenarioStep &&
            (!previousScenario || previousScenario.mode === 'Recorded run' || V.stepSelected)) V.chooseScenarioRow(V.scenarioStep);
    }

    function hide() {
        V.active = false;
        V.pauseScenario();
        V.pausePlayback();
        V.stopSignalTimer();
        if (V.sceneApi) V.sceneApi.pause();
        V.root.hidden = true;
        V.main.classList.remove('organism-mode');
    }

    function fit() {
        if (V.sceneApi) V.sceneApi.fitCamera();
    }

    function setTheme() {
        if (V.sceneApi) V.sceneApi.setTheme();
        V.renderControls();
        V.renderInspector();
    }

    /**
     * Swift → JS state push: `window.setOrganismState(rootPath, state)`.
     * @param {string} rootPath
     * @param {any} state
     */
    function setState(rootPath, state) {
        const key = normRoot(rootPath);
        V.pendingStates.set(key, state);
        if (A.ui && A.ui.payload && normRoot(A.ui.payload.root) === key) {
            A.ui.payload.organismState = state;
            if (A.ui.view === 'organism') {
                render(A.ui.payload);
            } else if (A.ui.view === 'docs' && A.readerVisible && A.readerVisible() && A.ui.payload.snapshot) {
                A.openReader(A.ui.payload.snapshot);
            }
        }
    }

    window['setOrganismState'] = setState;
    window['setOrganismContentSearch'] = V.setContentSearch;

    Object.assign(A, {
        organism: {
            beginSnapshot: beginSnapshot,
            render: render,
            hide: hide,
            reset: reset,
            fit: fit,
            setTheme: setTheme,
            setState: setState,
            getStats: function () { return V.sceneApi ? V.sceneApi.getStats() : null; }
        }
    });
})(window['MVOrganismView'], window['MVArchitecture']);
