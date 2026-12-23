// Code Organism view: the scene lifecycle, its data and the floating identity card.
(function (V, M, S, A) {
    'use strict';

    if (!V) return;

    V.ensureScene = ensureScene;
    V.syncSceneData = syncSceneData;
    V.renderIdentityCard = renderIdentityCard;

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
            onSystemMarker: function (bundle) {
                if (bundle.entries.length === 1) V.showSite(bundle.entries[0]);
                else V.inspectMember(null, 'systemBundle', bundle);
            },
            onMessageMarker: function (marker) {
                if (V.selection?.kind !== 'messageRoute') return;
                if (typeof marker === 'string') {
                    const site = V.selection.item.sender;
                    V.openSource(site.filePath, site.line, undefined, V.currentSnapshotId());
                } else {
                    const row = V.inspectorBody.querySelector('[data-receiver="' + marker + '"]');
                    if (row instanceof HTMLDetailsElement) {
                        row.open = true;
                        row.scrollIntoView({ block: 'nearest' });
                        row.querySelector('button')?.focus({ preventScroll: true });
                    }
                }
            },
            onSelect: function (hit) {
                if (hit?.kind === 'span' && hit.item?.kind?.startsWith('message') && hit.item.offsetMs != null) {
                    V.chooseRecordedOccurrence(hit.id, hit.side);
                    return;
                }
                if (hit && hit.kind === 'organ') {
                    V.selectOrgan(hit.id);
                    return;
                }
                V.missingSelection = null;
                V.stepSelected = false;
                V.navigation.length = 0;
                V.selection = hit;
                V.syncScenarioFromMap(hit);
                if (hit) V.searchListOpen = false;
                if (V.inspectorMode === 'mappings' && hit) V.inspectorMode = 'inspect';
                if (hit && V.inspectorCollapsed) V.setInspectorCollapsed(false);
                // Clicking an external exchange world node automatically stimulates across the membrane!
                if (hit && hit.kind === 'externalExchange' && hit.id) {
                    V.stimulatedTargetId = hit.id;
                    V.clearStimBtn.hidden = false;
                    V.vitalFlowPlaying = true;
                    V.flowPlayBtn.textContent = 'Pause';
                    V.flowPlayBtn.classList.add('on');
                    if (V.sceneApi) V.sceneApi.setVitalFlow(V.activeFlowId, V.stimulatedTargetId, V.vitalFlowPlaying);
                } else if (hit && hit.kind === 'entryPoint' && hit.item && hit.item.moduleId) {
                    V.stimulatedTargetId = hit.item.moduleId;
                    V.clearStimBtn.hidden = false;
                    if (V.sceneApi) V.sceneApi.setVitalFlow(V.activeFlowId, V.stimulatedTargetId, V.vitalFlowPlaying);
                }
                if (V.sceneApi) V.sceneApi.setSelection(V.selection);
                V.syncShellModeUI();
                V.syncInspectorHeader();
                V.syncFocusBar();
                V.renderInspector();
            },
            onEnterInside: function (moduleId) {
                V.enterDrillLevel('module', { moduleId: moduleId });
            },
            onDrillDeeper: function (hit) {
                V.drillIntoHit(hit);
            },
            onCameraChange: function (cam) {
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
            },
            onVitalTick: function (step) {
                V.updateVitalTicker(step);
            }
        });
        V.sceneApi.setLabelsVisible(V.labelsVisible);
        V.sceneApi.setAtlasLayer(V.currentLayerFilterArg(), { autoZoom: false });
        if (V.sceneApi.setNeighborFocus) V.sceneApi.setNeighborFocus(V.neighborFocus);
        if (V.sceneApi.setShellMode) V.sceneApi.setShellMode(V.shellMode, V.insideModuleId, V.showSoloShell, V.currentDrillTarget());
        if (V.sceneApi.setShowStaticImports) V.sceneApi.setShowStaticImports(V.showStaticImports);
        if (V.sceneApi.setShowBackbone) V.sceneApi.setShowBackbone(V.showBackbone);
        if (V.sceneApi.setInteractionMode) V.sceneApi.setInteractionMode(V.interactionMode);
        V.sceneApi.setVitalFlow(V.activeFlowId, V.stimulatedTargetId, V.vitalFlowPlaying);
        V.sceneApi.setRegionsVisible(V.regionsVisible);
        V.sceneApi.setActiveMarks(new Set(V.activeEntries.keys()));
        V.renderedModelKey = '';
        V.renderedDiffKey = '';
        syncSceneData();
        V.applyTimelineInstant(V.playbackMs);
        if (!V.active) V.sceneApi.pause();
    }

    function syncSceneData() {
        const st = V.currentState();
        const rawModel = st && st.model;
        const rawLayout = st && st.layout;
        const changedSnapshot = V.visibleModel && rawModel && V.visibleModel.snapshotId !== rawModel.snapshotId;
        if (changedSnapshot) {
            V.contentSearch = null;
            if (V.searchQuery.trim().length >= 2) {
                V.contentSearchPending = V.searchQuery.trim();
                A.post('organismSearchContent', { query: V.contentSearchPending });
            }
        }
        const folderScope = (st && st.folderScope) || null;
        const filtered = M.filterModelByFolder(rawModel, rawLayout, folderScope);
        // Arranging is a layout of its own: do it once per model and mode, not on every state push.
        const arrangeKey = rawModel
            ? [rawModel.snapshotId, rawModel.sourceKind, rawModel.boundaries?.token, rawModel.createdAt,
                rawModel.modules?.length, rawModel.files?.length, rawModel.functions?.length,
                rawModel.moduleVessels?.length, rawModel.anatomy?.sites?.ports?.length,
                rawLayout?.updatedAt, filtered.folderPath, V.arrangeMode].join('|')
            : '';
        if (!V.arrangeCache || V.arrangeCacheKey !== arrangeKey) {
            V.arrangeCache = M.arrangeLayout(filtered.model, filtered.layout, V.arrangeMode);
            V.arrangeCacheKey = arrangeKey;
        }
        V.visibleModel = V.arrangeCache.model;
        V.visibleLayout = V.arrangeCache.layout;
        V.visibleIdx = M.indexModel(V.visibleModel);
        V.isFolderFiltered = filtered.filtered;
        V.activeFolderScope = filtered.folderPath;

        if (!V.visibleModel || !(V.visibleModel.modules || []).length) {
            V.identityCard.hidden = true;
            V.emptyOverlay.hidden = false;
            V.emptyOverlay.textContent = '';
            const card = V.mkEl('div', 'organism-empty-card');
            if (st && (st.loading || st.building)) {
                card.append(V.mkEl('h4', '', 'Analyzing Live Architecture…'));
                card.append(V.mkEl('p', '', st.status || 'Mapping modules, communication channels, external interfaces, and live flows.'));
            } else if (st && st.error) {
                card.append(V.mkEl('h4', '', 'Unable to build architecture map'));
                card.append(V.mkEl('p', 'organism-error-text', st.error));
                card.append(V.mkButton('Retry Build', function () {
                    A.post('organismBuild', { mode: 'live', includeTestsAndDocs: V.includeTestsAndDocs });
                }));
            } else if (V.isFolderFiltered) {
                card.append(V.mkEl('h4', '', 'No elements in folder scope'));
                card.append(V.mkEl('p', '', 'No source modules or files matched "' + V.activeFolderScope + '".'));
            } else {
                card.append(V.mkEl('h4', '', 'Code Organism'));
                card.append(V.mkEl('p', '', 'Explore your live codebase as an interactive 3D living system with layers, communication protocols, and external I/O.'));
                card.append(V.mkButton('Analyze Live Code', function () {
                    A.post('organismBuild', { mode: 'live', includeTestsAndDocs: V.includeTestsAndDocs });
                }));
            }
            V.emptyOverlay.append(card);
        } else {
            V.emptyOverlay.hidden = true;
            renderIdentityCard();
        }

        if (!V.sceneApi) return;

        const anatomy = V.visibleModel && V.visibleModel.anatomy;
        const modelKey = V.visibleModel
            ? [
                arrangeKey,
                (V.visibleModel.modules || []).length,
                (V.visibleModel.files || []).length,
                (V.visibleModel.functions || []).length,
                (V.visibleModel.moduleVessels || []).length,
                anatomy ? ((anatomy.channels || []).length + ':' + (anatomy.externalExchanges || []).length + ':' + (anatomy.vitalFlows || []).length) : 'legacy',
                V.visibleLayout ? (V.visibleLayout.updatedAt || '') : ''
            ].join('|')
            : 'empty';

        if (modelKey !== V.renderedModelKey) {
            V.renderedModelKey = modelKey;
            V.navigation.length = 0;
            V.revealed.clear();
            const previousCut = V.cutawayId || V.missingSelection?.cut;
            V.dismissCutaway();
            if (!['span', 'error', 'scenarioStep'].includes(V.selection?.kind)) {
                const address = V.missingSelection?.address || M.selectionAddress(V.selection);
                if (address) {
                    const name = V.missingSelection?.name || V.selectionName();
                    V.selection = M.resolveSelection(V.visibleModel, V.visibleIdx, address,
                        address.kind === 'systemBundle' && V.visibleModel ? V.systemVisibility() : null);
                    V.missingSelection = V.selection ? null : { address, name, cut: previousCut };
                }
            }
            const group = previousCut && V.findOrgan(previousCut);
            if (V.selection && group) V.openCutaway(group, true);
            if (V.insideFunctionId && !V.visibleIdx.functionsById.has(V.insideFunctionId)) {
                V.insideFunctionId = null;
                V.drillLevel = 'file';
            }
            if (V.insideFileId && !V.visibleIdx.filesById.has(V.insideFileId)) {
                V.insideFileId = V.insideFunctionId = null;
                V.drillLevel = 'module';
            }
            if (V.shellMode === 'inside' && (!V.insideModuleId || !V.visibleIdx || !V.visibleIdx.modulesById.has(V.insideModuleId))) {
                V.shellMode = 'shell';
                V.drillLevel = 'system';
                V.insideModuleId = null;
                V.insideFileId = null;
                V.insideFunctionId = null;
                V.showSoloShell = false;
            }
            V.sceneApi.setData(V.visibleModel, V.visibleLayout);
            V.sceneApi.setSelection(V.selection);
            V.sceneApi.setAtlasLayer(V.currentLayerFilterArg(), { autoZoom: false });
            if (V.sceneApi.setShellMode) V.sceneApi.setShellMode(V.shellMode, V.insideModuleId, V.showSoloShell, V.currentDrillTarget());
            V.sceneApi.setVitalFlow(V.activeFlowId, V.stimulatedTargetId, V.vitalFlowPlaying);
            V.syncShellModeUI();
            V.refreshFocusForModel();
            const snapId = (V.visibleModel && V.visibleModel.snapshotId) || '';
            const cameraKey = snapId + '|' + V.arrangeMode;
            if (snapId && cameraKey !== V.restoredCameraSnapshotId) {
                V.restoredCameraSnapshotId = cameraKey;
                // The saved camera belongs to the app's own arrangement; any other is framed whole.
                if (V.visibleLayout && V.visibleLayout.camera && !V.isFolderFiltered && V.arrangeMode === 'organs' && !V.currentFocusLayer()) {
                    V.sceneApi.setCamera(V.visibleLayout.camera);
                } else if (V.currentFocusLayer()) {
                    V.applyFocus({ autoZoom: true });
                } else {
                    V.sceneApi.fitCamera();
                }
            }
        }

        const revDiff = (st && st.revisionDiff) || null;
        const diffKey = revDiff
            ? [
                revDiff.baseRevision || '',
                revDiff.targetRevision || '',
                revDiff.addedModuleCount || 0,
                revDiff.modifiedModuleCount || 0,
                revDiff.removedModuleCount || 0,
                revDiff.locDelta || 0,
                V.diffChangedOnly ? '1' : '0'
            ].join('|')
            : 'none';
        if (diffKey !== V.renderedDiffKey) {
            V.renderedDiffKey = diffKey;
            if (!revDiff && V.selection && V.selection.kind === 'removedModule') {
                V.selection = null;
                V.sceneApi.setSelection(null);
            }
            if (typeof V.sceneApi.setRevisionDiff === 'function') {
                V.sceneApi.setRevisionDiff(revDiff, V.diffChangedOnly);
            }
        }
    }

    // ------------------------------------------------------------------ Floating Anatomical Identity Card

    function renderIdentityCard() {
        if (!V.visibleModel) {
            V.identityCard.hidden = true;
            return;
        }
        V.identityCard.hidden = false;
        const dark = V.isDark();
        const anatomy = V.visibleModel.anatomy || null;
        const profile = (anatomy && anatomy.profile) || null;
        const exchanges = (anatomy && anatomy.externalExchanges) || [];

        if (profile) {
            V.idArchetype.textContent = profile.archetypeLabel || profile.archetype || 'Living Application';
            const score = typeof profile.complexityScore === 'number' ? Math.round(profile.complexityScore) : null;
            const band = profile.complexityBand || '';
            V.idComplexity.textContent = score !== null ? (score + '/100' + (band ? ' · ' + band : '')) : band;
            V.idComplexity.hidden = !V.idComplexity.textContent;
            V.idComplexity.className = 'organism-complexity-badge ' +
                (score !== null && score >= 70 ? 'is-high' : (score !== null && score >= 40 ? 'is-mid' : 'is-low'));
            V.idSummary.textContent = profile.summary || '';
            V.idSummary.hidden = !V.idSummary.textContent;
        } else {
            V.idArchetype.textContent = 'Code Organism';
            V.idComplexity.textContent = (V.visibleModel.modules || []).length + ' modules · ' + (V.visibleModel.files || []).length + ' files';
            V.idComplexity.hidden = false;
            V.idComplexity.className = 'organism-complexity-badge is-mid';
            V.idSummary.textContent = 'Legacy snapshot loaded — refresh in Live Local Code mode for full anatomical profiling.';
            V.idSummary.hidden = false;
        }

        // Stacked System Composition Bar
        V.idCompBar.textContent = '';
        V.idCompLabels.textContent = '';
        const breakdown = (profile && profile.systemBreakdown) || [];
        if (breakdown.length) {
            V.idCompBar.hidden = false;
            V.idCompLabels.hidden = false;
            breakdown.forEach(function (item) {
                const pct = Math.max(0, Number(item.percent) || 0);
                if (pct <= 0) return;
                const pal = M.systemPalette(item.system, dark);
                const seg = /** @type {HTMLButtonElement} */ (document.createElement('button'));
                seg.type = 'button';
                seg.className = 'organism-comp-seg';
                seg.style.width = Math.max(4, pct) + '%';
                seg.style.background = pal.membrane;
                seg.title = pal.label + ' (' + pal.organLabel + '): ' + Math.round(pct) + '% · ' + (item.organCount || 0) + ' modules';
                seg.addEventListener('click', function () {
                    const mapLayer = pal.layerId || item.system;
                    V.soloAtlasLayer(mapLayer, { toggleBackToAll: true });
                });
                V.idCompBar.append(seg);

                const tag = V.mkEl('span', 'organism-comp-tag');
                const dot = V.mkEl('i', 'organism-swatch');
                dot.style.background = pal.membrane;
                tag.append(dot, document.createTextNode(pal.label + ' ' + Math.round(pct) + '%'));
                V.idCompLabels.append(tag);
            });
        } else {
            V.idCompBar.hidden = true;
            V.idCompLabels.hidden = true;
        }

        // External Environment Boundaries: ↘ In / ↗ Out chips (with data formats!)
        V.idBoundaries.textContent = '';
        const inbound = exchanges.filter(function (ex) { return ex.direction === 'inbound' || ex.direction === 'bidirectional'; });
        const outbound = exchanges.filter(function (ex) { return ex.direction === 'outbound' || ex.direction === 'bidirectional'; });
        if (inbound.length || outbound.length) {
            V.idBoundaries.hidden = false;
            if (inbound.length) {
                const rowIn = V.mkEl('div', 'organism-boundary-row');
                rowIn.append(V.mkEl('span', 'organism-boundary-dir is-in', '↘ In'));
                const chipsIn = V.mkEl('div', 'organism-boundary-chips');
                inbound.slice(0, 4).forEach(function (ex) {
                    const ps = M.protocolStyle(ex.transport, dark);
                    const chip = V.mkButton(ex.peerName + (ex.dataFormat ? ' (' + ex.dataFormat + ')' : ''), function () {
                        V.selection = { kind: 'externalExchange', id: ex.id, item: ex };
                        if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
                        V.inspectorMode = 'inspect';
                        if (V.sceneApi) {
                            V.sceneApi.setSelection(V.selection);
                            V.sceneApi.focusExternalExchange(ex.id);
                        }
                        V.stimulateTarget(ex.id);
                        V.syncInspectorHeader();
                        V.renderInspector();
                    }, 'organism-boundary-chip', 'Inspect & stimulate inbound stimulus: ' + (ex.summary || ex.peerName));
                    chip.style.borderColor = ps.color;
                    chipsIn.append(chip);
                });
                rowIn.append(chipsIn);
                V.idBoundaries.append(rowIn);
            }
            if (outbound.length) {
                const rowOut = V.mkEl('div', 'organism-boundary-row');
                rowOut.append(V.mkEl('span', 'organism-boundary-dir is-out', '↗ Out'));
                const chipsOut = V.mkEl('div', 'organism-boundary-chips');
                outbound.slice(0, 4).forEach(function (ex) {
                    const ps = M.protocolStyle(ex.transport, dark);
                    const chip = V.mkButton(ex.peerName + (ex.dataFormat ? ' (' + ex.dataFormat + ')' : ''), function () {
                        V.selection = { kind: 'externalExchange', id: ex.id, item: ex };
                        if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
                        V.inspectorMode = 'inspect';
                        if (V.sceneApi) {
                            V.sceneApi.setSelection(V.selection);
                            V.sceneApi.focusExternalExchange(ex.id);
                        }
                        V.stimulateTarget(ex.id);
                        V.syncInspectorHeader();
                        V.renderInspector();
                    }, 'organism-boundary-chip', 'Inspect outbound emission: ' + (ex.summary || ex.peerName));
                    chip.style.borderColor = ps.color;
                    chipsOut.append(chip);
                });
                rowOut.append(chipsOut);
                V.idBoundaries.append(rowOut);
            }
        } else {
            V.idBoundaries.hidden = true;
        }

        // Protocol Badges
        V.idProtocols.textContent = '';
        const protos = (profile && profile.protocolBreakdown) || [];
        if (protos.length) {
            V.idProtocols.hidden = false;
            protos.forEach(function (pb) {
                const ps = M.protocolStyle(pb.transport, dark);
                const chip = V.mkEl('span', 'organism-proto-badge');
                const dot = V.mkEl('i', 'organism-swatch');
                dot.style.background = ps.color;
                chip.append(dot, document.createTextNode(ps.label + (pb.vesselCount ? ' · ' + pb.vesselCount : '')));
                V.idProtocols.append(chip);
            });
        } else {
            V.idProtocols.hidden = true;
        }

        // Excluded tests/docs note
        const exCount = profile ? (Number(profile.excludedFilesCount) || 0) : 0;
        if (exCount > 0 && !V.includeTestsAndDocs) {
            V.idExcluded.hidden = false;
            V.idExcluded.textContent = '';
            const noteText = profile.excludedSummary || ('Excluded ' + exCount + ' test / doc files (production code view)');
            V.idExcluded.append(V.mkEl('span', '', noteText));
            V.idExcluded.append(V.mkButton('Show', function () {
                V.testsDocsBtn.click();
            }, 'arch-link organism-excl-btn', 'Include test and documentation files'));
        } else {
            V.idExcluded.hidden = true;
        }

        V.updateVitalTicker(V.lastVitalStep);
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVOrganismScene'], window['MVArchitecture']);
