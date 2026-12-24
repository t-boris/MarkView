// Code Organism view: the scene lifecycle and its data.
(function (V, M, S, A) {
    'use strict';

    if (!V) return;

    V.ensureScene = ensureScene;
    V.syncSceneData = syncSceneData;

    // ------------------------------------------------------------------ Scene lifecycle

    function ensureScene() {
        if (V.sceneApi || V.sceneInitializing) return;
        V.sceneInitializing = true;
        S.loadThree().then(function () {
            V.sceneInitializing = false;
            if (!V.active && !V.sceneApi) return;
            mountScene();
        }).catch(function () {
            V.sceneInitializing = false;
            mountScene(); // Graceful 2D Canvas biological fallback
        });
    }

    function mountScene() {
        if (V.sceneApi) return;
        V.sceneApi = S.createScene(V.canvasHost, {
            onSystemMarker: openSystemMarker,
            onMessageMarker: openMessageMarker,
            onSelect: selectFromScene,
            onEnterInside: function (moduleId) {
                V.enterDrillLevel('module', { moduleId: moduleId });
            },
            onDrillDeeper: function (hit) {
                V.drillIntoHit(hit);
            },
            onCameraChange: rememberCamera,
            onVitalTick: function (step) {
                V.updateVitalTicker(step);
            }
        });
        applyViewStateToScene();
        V.renderedModelKey = '';
        V.renderedDiffKey = '';
        V.renderedDevelopment = null;
        syncSceneData();
        V.applyTimelineInstant(V.playbackMs);
        if (!V.active) V.sceneApi.pause();
    }

    /** Gives a newly created scene what the view already shows. */
    function applyViewStateToScene() {
        V.sceneApi.setLabelsVisible(V.labelsVisible);
        V.sceneApi.setAtlasLayer(V.currentLayerFilterArg(), { autoZoom: false });
        if (V.sceneApi.setNeighborFocus) V.sceneApi.setNeighborFocus(V.neighborFocus);
        applyShellModeToScene();
        if (V.sceneApi.setShowStaticImports) V.sceneApi.setShowStaticImports(V.showStaticImports);
        if (V.sceneApi.setShowBackbone) V.sceneApi.setShowBackbone(V.showBackbone);
        if (V.sceneApi.setInteractionMode) V.sceneApi.setInteractionMode(V.interactionMode);
        applyVitalFlowToScene();
        V.sceneApi.setRegionsVisible(V.regionsVisible);
        V.sceneApi.setActiveMarks(new Set(V.activeEntries.keys()));
    }

    function applyShellModeToScene() {
        if (V.sceneApi.setShellMode) V.sceneApi.setShellMode(V.shellMode, V.insideModuleId, V.showSoloShell, V.currentDrillTarget());
    }

    function applyVitalFlowToScene() {
        V.sceneApi.setVitalFlow(V.activeFlowId, V.stimulatedTargetId, V.vitalFlowPlaying);
    }

    function openSystemMarker(bundle) {
        if (bundle.entries.length === 1) V.showSite(bundle.entries[0]);
        else V.inspectMember(null, 'systemBundle', bundle);
    }

    /** A string marker is the sender of the selected message route, anything else one of its receivers. */
    function openMessageMarker(marker) {
        if (V.selection?.kind !== 'messageRoute') return;
        if (typeof marker === 'string') {
            const site = V.selection.item.sender;
            V.openSource(site.filePath, site.line, undefined, V.currentSnapshotId());
        } else {
            revealReceiverRow(marker);
        }
    }

    function revealReceiverRow(marker) {
        const row = V.inspectorBody.querySelector('[data-receiver="' + marker + '"]');
        if (!(row instanceof HTMLDetailsElement)) return;
        row.open = true;
        row.scrollIntoView({ block: 'nearest' });
        row.querySelector('button')?.focus({ preventScroll: true });
    }

    function selectFromScene(hit) {
        if (isRecordedMessage(hit)) {
            V.chooseRecordedOccurrence(hit.id, hit.side);
            return;
        }
        if (hit && hit.kind === 'organ') {
            V.selectOrgan(hit.id);
            return;
        }
        adoptSceneSelection(hit);
        stimulateFromSelection(hit);
        if (V.sceneApi) V.sceneApi.setSelection(V.selection);
        V.syncShellModeUI();
        V.syncInspectorHeader();
        V.syncFocusBar();
        V.renderInspector();
    }

    function isRecordedMessage(hit) {
        return hit?.kind === 'span' && hit.item?.kind?.startsWith('message') && hit.item.offsetMs != null;
    }

    function adoptSceneSelection(hit) {
        V.missingSelection = null;
        V.stepSelected = false;
        V.navigation.length = 0;
        V.selection = hit;
        V.syncScenarioFromMap(hit);
        if (hit) revealInspector();
    }

    function revealInspector() {
        V.searchListOpen = false;
        if (V.inspectorMode === 'mappings') V.inspectorMode = 'inspect';
        if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
    }

    function stimulateFromSelection(hit) {
        // Clicking an external exchange world node automatically stimulates across the membrane!
        if (hit && hit.kind === 'externalExchange' && hit.id) {
            V.stimulatedTargetId = hit.id;
            V.clearStimBtn.hidden = false;
            V.vitalFlowPlaying = true;
            V.flowPlayBtn.textContent = 'Pause';
            V.flowPlayBtn.classList.add('on');
            if (V.sceneApi) applyVitalFlowToScene();
        } else if (hit && hit.kind === 'entryPoint' && hit.item && hit.item.moduleId) {
            V.stimulatedTargetId = hit.item.moduleId;
            V.clearStimBtn.hidden = false;
            if (V.sceneApi) applyVitalFlowToScene();
        }
    }

    /** Reports the camera once it has settled, so it can be restored with the snapshot. */
    function rememberCamera(cam) {
        const snapId = V.currentSnapshotId();
        if (!snapId || !cam || V.focusReturn) return;
        if (V.cameraDebounceTimer) window.clearTimeout(V.cameraDebounceTimer);
        V.cameraDebounceTimer = window.setTimeout(function () {
            V.cameraDebounceTimer = 0;
            A.post('organismCamera', {
                snapshotId: snapId,
                position: cam.position,
                target: cam.target,
                fov: cam.fov
            });
        }, 400);
    }

    // ------------------------------------------------------------------ Scene data

    function syncSceneData() {
        const st = V.currentState();
        const rawModel = st && st.model;
        const rawLayout = st && st.layout;
        refreshContentSearch(rawModel);
        const arrangeKey = arrangeVisibleModel(rawModel, rawLayout, (st && st.folderScope) || null);
        renderStageOverlay(st);

        if (!V.sceneApi) return;

        const modelKey = renderedModelKeyFor(arrangeKey);
        if (modelKey !== V.renderedModelKey) {
            V.renderedModelKey = modelKey;
            pushModelToScene();
        }
        pushRevisionDiff((st && st.revisionDiff) || null);
        pushDevelopment();
    }

    /** The Development view's marks on the model the person sees; they change only with the session's state. */
    function pushDevelopment() {
        const marks = A.development.organismMarks(V.payload && V.payload.organismState);
        if (marks === V.renderedDevelopment) return;
        V.renderedDevelopment = marks;
        V.sceneApi.setDevelopment(marks);
    }

    /** A content search belongs to one snapshot, so another snapshot asks again. */
    function refreshContentSearch(rawModel) {
        const changedSnapshot = V.visibleModel && rawModel && V.visibleModel.snapshotId !== rawModel.snapshotId;
        if (!changedSnapshot) return;
        V.contentSearch = null;
        if (V.searchQuery.trim().length >= 2) {
            V.contentSearchPending = V.searchQuery.trim();
            A.post('organismSearchContent', { query: V.contentSearchPending });
        }
    }

    /** Filters by folder and arranges the model into the visible one; returns the key of that arrangement. */
    function arrangeVisibleModel(rawModel, rawLayout, folderScope) {
        const filtered = M.filterModelByFolder(rawModel, rawLayout, folderScope);
        // Arranging is a layout of its own: do it once per model and mode, not on every state push.
        const arrangeKey = rawModel ? arrangeKeyFor(rawModel, rawLayout, filtered.folderPath) : '';
        if (!V.arrangeCache || V.arrangeCacheKey !== arrangeKey) {
            V.arrangeCache = M.arrangeLayout(filtered.model, filtered.layout, V.arrangeMode);
            V.arrangeCacheKey = arrangeKey;
        }
        V.visibleModel = V.arrangeCache.model;
        V.visibleLayout = V.arrangeCache.layout;
        V.visibleIdx = M.indexModel(V.visibleModel);
        V.isFolderFiltered = filtered.filtered;
        V.activeFolderScope = filtered.folderPath;
        return arrangeKey;
    }

    function arrangeKeyFor(rawModel, rawLayout, folderPath) {
        return [rawModel.snapshotId, rawModel.sourceKind, rawModel.boundaries?.token, rawModel.createdAt,
            rawModel.modules?.length, rawModel.files?.length, rawModel.functions?.length,
            rawModel.moduleVessels?.length, rawModel.anatomy?.sites?.ports?.length,
            rawLayout?.updatedAt, folderPath, V.arrangeMode].join('|');
    }

    /** The identity card over a model with modules, otherwise the card saying why there is none. */
    function renderStageOverlay(st) {
        if (V.visibleModel && (V.visibleModel.modules || []).length) {
            V.emptyOverlay.hidden = true;
            V.renderIdentityCard();
            return;
        }
        V.identityCard.hidden = true;
        V.emptyOverlay.hidden = false;
        V.emptyOverlay.textContent = '';
        const card = V.mkEl('div', 'organism-empty-card');
        fillEmptyCard(card, st);
        V.emptyOverlay.append(card);
    }

    function fillEmptyCard(card, st) {
        if (st && (st.loading || st.building)) {
            appendEmptyText(card, 'Analyzing Live Architecture…', '', st.status || 'Mapping modules, communication channels, external interfaces, and live flows.');
        } else if (st && st.error) {
            appendEmptyText(card, 'Unable to build architecture map', 'organism-error-text', st.error);
            card.append(buildButton('Retry Build'));
        } else if (V.isFolderFiltered) {
            appendEmptyText(card, 'No elements in folder scope', '', 'No source modules or files matched "' + V.activeFolderScope + '".');
        } else {
            appendEmptyText(card, 'Code Organism', '', 'Explore your live codebase as an interactive 3D living system with layers, communication protocols, and external I/O.');
            card.append(buildButton('Analyze Live Code'));
        }
    }

    function appendEmptyText(card, title, textClass, text) {
        card.append(V.mkEl('h4', '', title));
        card.append(V.mkEl('p', textClass, text));
    }

    function buildButton(label) {
        return V.mkButton(label, function () {
            A.post('organismBuild', { mode: 'live', includeTestsAndDocs: V.includeTestsAndDocs });
        });
    }

    /** What the scene was last given: it changes when the arrangement or the model's counts do. */
    function renderedModelKeyFor(arrangeKey) {
        const model = V.visibleModel;
        if (!model) return 'empty';
        return [
            arrangeKey,
            (model.modules || []).length,
            (model.files || []).length,
            (model.functions || []).length,
            (model.moduleVessels || []).length,
            anatomyKey(model.anatomy),
            V.visibleLayout ? (V.visibleLayout.updatedAt || '') : ''
        ].join('|');
    }

    function anatomyKey(anatomy) {
        if (!anatomy) return 'legacy';
        return (anatomy.channels || []).length + ':' + (anatomy.externalExchanges || []).length + ':' + (anatomy.vitalFlows || []).length;
    }

    function pushModelToScene() {
        V.navigation.length = 0;
        V.revealed.clear();
        const previousCut = V.cutawayId || V.missingSelection?.cut;
        V.dismissCutaway();
        carrySelectionOver(previousCut);
        const group = previousCut && V.findOrgan(previousCut);
        if (V.selection && group) V.openCutaway(group, true);
        dropMissingDrillTargets();
        V.sceneApi.setData(V.visibleModel, V.visibleLayout);
        V.sceneApi.setSelection(V.selection);
        V.sceneApi.setAtlasLayer(V.currentLayerFilterArg(), { autoZoom: false });
        applyShellModeToScene();
        applyVitalFlowToScene();
        V.syncShellModeUI();
        V.refreshFocusForModel();
        restoreCamera();
    }

    /**
     * Finds the selection again in the new model. One that is gone is remembered by address,
     * so it comes back with a later model that holds it.
     */
    function carrySelectionOver(previousCut) {
        if (['span', 'error', 'scenarioStep'].includes(V.selection?.kind)) return;
        const address = V.missingSelection?.address || M.selectionAddress(V.selection);
        if (!address) return;
        const name = V.missingSelection?.name || V.selectionName();
        V.selection = M.resolveSelection(V.visibleModel, V.visibleIdx, address,
            address.kind === 'systemBundle' && V.visibleModel ? V.systemVisibility() : null);
        V.missingSelection = V.selection ? null : { address, name, cut: previousCut };
    }

    /** Steps the drill-down out of whatever the new model no longer has. */
    function dropMissingDrillTargets() {
        if (V.insideFunctionId && !V.visibleIdx.functionsById.has(V.insideFunctionId)) {
            V.insideFunctionId = null;
            V.drillLevel = 'file';
        }
        if (V.insideFileId && !V.visibleIdx.filesById.has(V.insideFileId)) {
            V.insideFileId = V.insideFunctionId = null;
            V.drillLevel = 'module';
        }
        if (isInsideMissingModule()) {
            V.shellMode = 'shell';
            V.drillLevel = 'system';
            V.insideModuleId = null;
            V.insideFileId = null;
            V.insideFunctionId = null;
            V.showSoloShell = false;
        }
    }

    function isInsideMissingModule() {
        return V.shellMode === 'inside' && (!V.insideModuleId || !V.visibleIdx || !V.visibleIdx.modulesById.has(V.insideModuleId));
    }

    /** Once per snapshot and arrangement: the saved camera, the focused layer, or the whole map. */
    function restoreCamera() {
        const snapId = (V.visibleModel && V.visibleModel.snapshotId) || '';
        const cameraKey = snapId + '|' + V.arrangeMode;
        if (!snapId || cameraKey === V.restoredCameraSnapshotId) return;
        V.restoredCameraSnapshotId = cameraKey;
        if (hasUsableSavedCamera()) {
            V.sceneApi.setCamera(V.visibleLayout.camera);
        } else if (V.currentFocusLayer()) {
            V.applyFocus({ autoZoom: true });
        } else {
            V.sceneApi.fitCamera();
        }
    }

    /** The saved camera belongs to the app's own arrangement; any other is framed whole. */
    function hasUsableSavedCamera() {
        return V.visibleLayout && V.visibleLayout.camera && !V.isFolderFiltered && V.arrangeMode === 'organs' && !V.currentFocusLayer();
    }

    function pushRevisionDiff(revDiff) {
        const diffKey = revDiff ? revisionDiffKey(revDiff) : 'none';
        if (diffKey === V.renderedDiffKey) return;
        V.renderedDiffKey = diffKey;
        if (!revDiff && V.selection && V.selection.kind === 'removedModule') {
            V.selection = null;
            V.sceneApi.setSelection(null);
        }
        if (typeof V.sceneApi.setRevisionDiff === 'function') {
            V.sceneApi.setRevisionDiff(revDiff, changesOnly(revDiff));
        }
    }

    /** "Changes only" hides what is unchanged; the Development view dims it instead. */
    function changesOnly(revDiff) {
        return V.diffChangedOnly && !(revDiff && revDiff.development);
    }

    function revisionDiffKey(revDiff) {
        return [
            revDiff.baseRevision || '',
            revDiff.targetRevision || '',
            revDiff.addedModuleCount || 0,
            revDiff.modifiedModuleCount || 0,
            revDiff.removedModuleCount || 0,
            revDiff.locDelta || 0,
            V.diffChangedOnly ? '1' : '0',
            revDiff.development ? 'development:' + revDiff.development.revision : ''
        ].join('|');
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVOrganismScene'], window['MVArchitecture']);
