// Code Organism 3D View UI inside MarkView X-Ray (REQ-002, REQ-003, REQ-005, REQ-006, DEC-005, DEC-011, DEC-012).
// Connects Swift's window.setOrganismState(rootPath, state) and A.post('organism*', ...) to the
// biological Three.js 3D scene, inspector drawer, mapping editor, and execution playback/comparison timeline.
(function (M, S, A) {
    'use strict';

    if (!A || !A.ready || !M || !S) return;
    const root = document.getElementById('arch-organism');
    const main = root && root.parentElement;
    if (!root || !main) return;

    /**
     * Create a typed button element.
     * @param {string} text
     * @param {() => void} onClick
     * @param {string=} className
     * @param {string=} title
     * @returns {HTMLButtonElement}
     */
    function mkButton(text, onClick, className, title) {
        const b = /** @type {HTMLButtonElement} */ (document.createElement('button'));
        b.type = 'button';
        b.className = className || 'arch-btn';
        b.textContent = text;
        if (title) b.title = title;
        b.addEventListener('click', onClick);
        return b;
    }

    /**
     * Create a span/div/etc. with optional class and text.
     * @param {string} tag
     * @param {string=} className
     * @param {string=} text
     */
    function mkEl(tag, className, text) {
        return M.el(tag, className, text);
    }

    // ------------------------------------------------------------------ DOM scaffold

    // Top control bar
    const topBar = mkEl('div', 'organism-toolbar');
    topBar.setAttribute('role', 'toolbar');
    topBar.setAttribute('aria-label', 'Code Organism controls');

    const snapGroup = mkEl('div', 'organism-group');
    const snapLabel = /** @type {HTMLLabelElement} */ (mkEl('label', 'organism-field-label', 'Snapshot'));
    snapLabel.htmlFor = 'organism-snapshot-select';
    const snapSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select'));
    snapSelect.id = 'organism-snapshot-select';
    snapSelect.setAttribute('aria-label', 'Source snapshot or Git commit');
    const buildBtn = mkButton('Build', function () {
        const val = snapSelect.value;
        if (val && val.indexOf('commit:') === 0) {
            A.post('organismBuild', { gitRevision: val.slice(7) });
        } else {
            A.post('organismBuild', {});
        }
    }, 'arch-btn', 'Build or refresh the organism for the selected revision');
    const captureLocalBtn = mkButton('Capture Local', function () {
        A.post('organismCaptureLocal', {});
    }, 'arch-btn', 'Capture exact local working-tree edits (including untracked files) as a distinct snapshot');
    snapGroup.append(snapLabel, snapSelect, buildBtn, captureLocalBtn);

    const traceGroup = mkEl('div', 'organism-group');
    const importTraceBtn = mkButton('Import Trace…', function () {
        A.post('organismImportTrace', {});
    }, 'arch-btn', 'Import an OpenTelemetry JSON trace recording for this snapshot');
    const recLabel = /** @type {HTMLLabelElement} */ (mkEl('label', 'organism-field-label', 'Trace'));
    recLabel.htmlFor = 'organism-recording-select';
    const recSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select'));
    recSelect.id = 'organism-recording-select';
    recSelect.setAttribute('aria-label', 'Recorded execution trace');

    const cmpLabel = /** @type {HTMLLabelElement} */ (mkEl('label', 'organism-field-label', 'Compare'));
    cmpLabel.htmlFor = 'organism-compare-select';
    const cmpSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select'));
    cmpSelect.id = 'organism-compare-select';
    cmpSelect.setAttribute('aria-label', 'Compare with second trace on the same snapshot');

    const deleteRecBtn = mkButton('Delete Trace', function () {
        const st = currentState();
        const activeId = st && st.activeRecording && st.activeRecording.recordingId;
        if (activeId) A.post('organismDeleteRecording', { recordingId: activeId });
    }, 'arch-btn organism-btn-danger', 'Delete the currently selected trace recording');
    deleteRecBtn.hidden = true;

    traceGroup.append(importTraceBtn, recLabel, recSelect, cmpLabel, cmpSelect, deleteRecBtn);

    const viewGroup = mkEl('div', 'organism-group organism-group-right');
    const labelsBtn = mkButton('Labels', function () {
        labelsVisible = !labelsVisible;
        labelsBtn.setAttribute('aria-pressed', String(labelsVisible));
        labelsBtn.classList.toggle('on', labelsVisible);
        if (sceneApi) sceneApi.setLabelsVisible(labelsVisible);
    }, 'arch-btn on', 'Show or hide 3D floating labels (names and source stay available via click selection)');
    labelsBtn.setAttribute('aria-pressed', 'true');

    const mappingsBtn = mkButton('Mappings…', function () {
        inspectorMode = inspectorMode === 'mappings' ? 'inspect' : 'mappings';
        if (inspectorCollapsed && inspectorMode === 'mappings') setInspectorCollapsed(false);
        syncInspectorHeader();
        renderInspector();
    }, 'arch-btn', 'Edit project trace-to-source mapping rules');
    mappingsBtn.setAttribute('aria-pressed', 'false');

    const inspectorToggleBtn = mkButton('Inspector', function () {
        setInspectorCollapsed(!inspectorCollapsed);
    }, 'arch-btn on', 'Show or hide the organism inspector panel');
    inspectorToggleBtn.setAttribute('aria-pressed', 'true');

    viewGroup.append(labelsBtn, mappingsBtn, inspectorToggleBtn);
    topBar.append(snapGroup, traceGroup, viewGroup);

    // Secondary status / precision / folder-scope strip
    const metaBar = mkEl('div', 'organism-metabar');
    const folderBanner = mkEl('div', 'organism-folder-banner');
    folderBanner.hidden = true;
    const precisionStrip = mkEl('div', 'organism-precision-strip');
    precisionStrip.setAttribute('aria-label', 'Language analysis precision');
    const statusPill = mkEl('div', 'organism-status');
    statusPill.setAttribute('role', 'status');
    statusPill.setAttribute('aria-live', 'polite');
    metaBar.append(folderBanner, precisionStrip, statusPill);

    // Main split workspace: 3D biological stage + resizable inspector drawer
    const workspace = mkEl('div', 'organism-workspace');
    const stageWrap = mkEl('div', 'organism-stage-wrap');
    const canvasHost = mkEl('div', 'organism-canvas-host');
    const emptyOverlay = mkEl('div', 'organism-empty');
    emptyOverlay.hidden = true;
    const legendBar = mkEl('div', 'organism-legend');
    legendBar.setAttribute('aria-label', 'Biological organism legend');
    stageWrap.append(canvasHost, emptyOverlay, legendBar);

    const resizer = mkEl('div', 'mv-resizer organism-resizer');
    const inspector = mkEl('aside', 'organism-inspector');
    inspector.setAttribute('aria-label', 'Organism inspector');
    const inspectorHead = mkEl('div', 'organism-inspector-head');
    const inspectorTitle = mkEl('h4', '', 'Organism Inspector');
    const inspectorBody = mkEl('div', 'organism-inspector-body');
    inspectorHead.append(inspectorTitle);
    inspector.append(inspectorHead, inspectorBody);

    workspace.append(stageWrap, resizer, inspector);

    // Bottom playback & comparison timeline bar
    const timelineWrap = mkEl('section', 'organism-timeline');
    timelineWrap.setAttribute('aria-label', 'Execution playback and comparison timeline');
    timelineWrap.hidden = true;

    const tlControls = mkEl('div', 'organism-tl-controls');
    const resetPlayBtn = mkButton('⏮', function () {
        pausePlayback();
        seekTo(0);
    }, 'arch-btn organism-icon-btn', 'Reset playback to t = 0 ms');
    resetPlayBtn.setAttribute('aria-label', 'Reset playback to start');

    const prevEventBtn = mkButton('⏪', function () {
        pausePlayback();
        seekTo(M.prevEventTime(currentEventTimestamps(), playbackMs));
    }, 'arch-btn organism-icon-btn', 'Step to previous recorded event');
    prevEventBtn.setAttribute('aria-label', 'Step to previous event');

    const playPauseBtn = mkButton('Play', function () {
        if (isPlaying) pausePlayback();
        else startPlayback();
    }, 'arch-btn organism-play-btn', 'Play or pause execution replay');

    const nextEventBtn = mkButton('⏭', function () {
        pausePlayback();
        seekTo(M.nextEventTime(currentEventTimestamps(), playbackMs));
    }, 'arch-btn organism-icon-btn', 'Step to next recorded event');
    nextEventBtn.setAttribute('aria-label', 'Step to next event');

    const speedSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-speed'));
    speedSelect.setAttribute('aria-label', 'Playback speed');
    [
        ['0.25', '0.25×'],
        ['0.5', '0.5×'],
        ['1', '1×'],
        ['2', '2×'],
        ['4', '4×']
    ].forEach(function (pair) {
        const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        opt.value = pair[0];
        opt.textContent = pair[1];
        if (pair[0] === '1') opt.selected = true;
        speedSelect.append(opt);
    });

    const scrubberWrap = mkEl('div', 'organism-scrubber-wrap');
    const scrubberLabel = /** @type {HTMLLabelElement} */ (mkEl('label', 'organism-sr-only', 'Playback position in milliseconds'));
    scrubberLabel.htmlFor = 'organism-scrubber';
    const scrubber = /** @type {HTMLInputElement} */ (document.createElement('input'));
    scrubber.type = 'range';
    scrubber.id = 'organism-scrubber';
    scrubber.className = 'organism-scrubber';
    scrubber.min = '0';
    scrubber.max = '1000';
    scrubber.step = '1';
    scrubber.value = '0';
    scrubberWrap.append(scrubberLabel, scrubber);

    const timeReadout = mkEl('span', 'organism-time-readout', 't = 0 ms / 0 ms');
    const tlSummaryBadges = mkEl('div', 'organism-tl-badges');

    tlControls.append(resetPlayBtn, prevEventBtn, playPauseBtn, nextEventBtn, speedSelect, scrubberWrap, timeReadout, tlSummaryBadges);

    const tlTracksWrap = mkEl('div', 'organism-tl-tracks-wrap');
    const tlPlayhead = mkEl('div', 'organism-playhead');
    const tlTracks = mkEl('div', 'organism-tl-tracks');
    tlTracksWrap.append(tlTracks, tlPlayhead);

    timelineWrap.append(tlControls, tlTracksWrap);

    root.append(topBar, metaBar, workspace, timelineWrap);

    // ------------------------------------------------------------------ view state

    /** @type {any} */ let payload = {};
    /** @type {Map<string, any>} */ const pendingStates = new Map();
    /** @type {Set<string>} */ const autoBuildRequestedRoots = new Set();
    /** @type {any} */ let sceneApi = null;
    let sceneInitializing = false;
    let active = false;
    let labelsVisible = true;
    let inspectorCollapsed = false;
    /** @type {'inspect'|'mappings'} */ let inspectorMode = 'inspect';
    /** @type {any} */ let selection = null;

    // Cached rendered data keys to avoid redundant 3D rebuilds when only playback ticks or trace changes
    let renderedModelKey = '';
    let restoredCameraSnapshotId = '';
    let renderedTimelineKey = '';
    /** @type {any} */ let visibleModel = null;
    /** @type {any} */ let visibleLayout = null;
    /** @type {any} */ let visibleIdx = null;
    let isFolderFiltered = false;
    /** @type {string|null} */ let activeFolderScope = null;

    // Playback state
    let playbackMs = 0;
    let playbackDurationMs = 0;
    let playbackSpeed = 1;
    let isPlaying = false;
    let playRafId = 0;
    let playLastTickMs = 0;
    /** @type {any} */ let evaluatedPlayback = null;
    /** @type {any} */ let evaluatedComparison = null;
    /** @type {number} */ let cameraDebounceTimer = 0;

    try {
        inspectorCollapsed = localStorage.getItem('markview-organism-inspector-collapsed') === '1';
    } catch (e) {}

    if (window['MVPanels'] && typeof window['MVPanels'].resizable === 'function') {
        window['MVPanels'].resizable({
            handle: resizer,
            panel: inspector,
            host: workspace,
            key: 'markview-organism-inspector-width',
            width: 310,
            reserve: 280,
            onResize: function () {
                if (sceneApi) sceneApi.resize();
            }
        });
    }

    function setInspectorCollapsed(collapsed) {
        inspectorCollapsed = Boolean(collapsed);
        inspector.hidden = inspectorCollapsed;
        resizer.hidden = inspectorCollapsed;
        inspectorToggleBtn.classList.toggle('on', !inspectorCollapsed);
        inspectorToggleBtn.setAttribute('aria-pressed', String(!inspectorCollapsed));
        try {
            localStorage.setItem('markview-organism-inspector-collapsed', inspectorCollapsed ? '1' : '0');
        } catch (e) {}
        if (sceneApi) sceneApi.resize();
    }
    setInspectorCollapsed(inspectorCollapsed);

    function currentState() {
        return (payload && payload.organismState) || null;
    }

    function currentSnapshotId() {
        const st = currentState();
        if (!st) return null;
        return st.currentSnapshotId || (st.model && st.model.snapshotId) || (st.comparison && st.comparison.snapshotId) || null;
    }

    function currentEventTimestamps() {
        if (evaluatedComparison) return evaluatedComparison.eventTimestamps || [];
        if (evaluatedPlayback) return evaluatedPlayback.eventTimestamps || [];
        return [];
    }

    /**
     * Open a source file at an exact line inside the active snapshot (REQ-002, REQ-006).
     * @param {string|null|undefined} path
     * @param {number|null|undefined=} line
     * @param {number|null|undefined=} endLine
     * @param {string|null|undefined=} snapshotOverride
     */
    function openSource(path, line, endLine, snapshotOverride) {
        if (!path) return;
        const snapId = snapshotOverride || currentSnapshotId() || '';
        /** @type {Record<string, any>} */
        const fields = { snapshotId: snapId, path: path };
        if (typeof line === 'number' && line > 0) fields.line = line;
        if (typeof endLine === 'number' && endLine > 0) fields.endLine = endLine;
        A.post('organismOpenSource', fields);
    }

    // ------------------------------------------------------------------ Scene lifecycle

    function ensureScene() {
        if (sceneApi || sceneInitializing) return;
        sceneInitializing = true;
        S.loadThree().then(function () {
            sceneInitializing = false;
            if (!active && !sceneApi) {
                // Still create lazily on next active render so hidden tabs consume zero WebGL contexts.
                return;
            }
            mountScene();
        }).catch(function () {
            sceneInitializing = false;
            mountScene(); // Falls back gracefully to 2D Canvas biological projection.
        });
    }

    function mountScene() {
        if (sceneApi) return;
        sceneApi = S.createScene(canvasHost, {
            onSelect: function (hit) {
                selection = hit;
                if (inspectorMode === 'mappings' && hit) inspectorMode = 'inspect';
                if (hit && inspectorCollapsed) setInspectorCollapsed(false);
                if (sceneApi) sceneApi.setSelection(selection);
                syncInspectorHeader();
                renderInspector();
            },
            onCameraChange: function (cam) {
                const snapId = currentSnapshotId();
                if (!snapId || !cam) return;
                if (cameraDebounceTimer) window.clearTimeout(cameraDebounceTimer);
                cameraDebounceTimer = window.setTimeout(function () {
                    cameraDebounceTimer = 0;
                    A.post('organismCamera', {
                        snapshotId: snapId,
                        position: cam.position,
                        target: cam.target,
                        fov: cam.fov
                    });
                }, 400);
            }
        });
        sceneApi.setLabelsVisible(labelsVisible);
        renderedModelKey = '';
        syncSceneData();
        applyTimelineInstant(playbackMs);
        if (!active) sceneApi.pause();
    }

    function syncSceneData() {
        const st = currentState();
        const rawModel = st && st.model;
        const rawLayout = st && st.layout;
        const folderScope = (st && st.folderScope) || null;
        const filtered = M.filterModelByFolder(rawModel, rawLayout, folderScope);
        visibleModel = filtered.model;
        visibleLayout = filtered.layout;
        visibleIdx = M.indexModel(visibleModel);
        isFolderFiltered = filtered.filtered;
        activeFolderScope = filtered.folderPath;

        if (!visibleModel || !(visibleModel.modules || []).length) {
            emptyOverlay.hidden = false;
            emptyOverlay.textContent = '';
            const card = mkEl('div', 'organism-empty-card');
            if (st && (st.loading || st.building)) {
                card.append(mkEl('h4', '', 'Growing Code Organism…'));
                card.append(mkEl('p', '', st.status || 'Analyzing modules, files, functions and dependencies for this snapshot.'));
            } else if (st && st.error) {
                card.append(mkEl('h4', '', 'Unable to build organism'));
                card.append(mkEl('p', 'organism-error-text', st.error));
                card.append(mkButton('Retry Build', function () { A.post('organismBuild', {}); }));
            } else if (isFolderFiltered) {
                card.append(mkEl('h4', '', 'No elements in folder scope'));
                card.append(mkEl('p', '', 'No source modules or files matched "' + activeFolderScope + '".'));
            } else {
                card.append(mkEl('h4', '', 'Code Organism'));
                card.append(mkEl('p', '', 'Build a living 3D map of this repository\'s organs, cells, and vascular dependencies.'));
                card.append(mkButton('Build Organism', function () { A.post('organismBuild', {}); }));
            }
            emptyOverlay.append(card);
        } else {
            emptyOverlay.hidden = true;
        }

        if (!sceneApi) return;

        // Only rebuild 3D organism geometry when the snapshot/model/folder actually changes!
        // Switching traces on the same snapshot keeps geometry and camera intact (REQ-003, REQ-006).
        const modelKey = visibleModel
            ? [
                visibleModel.snapshotId || '',
                visibleModel.createdAt || '',
                activeFolderScope || '',
                (visibleModel.modules || []).length,
                (visibleModel.files || []).length,
                (visibleModel.functions || []).length,
                (visibleModel.moduleVessels || []).length,
                visibleLayout ? (visibleLayout.updatedAt || '') : ''
            ].join('|')
            : 'empty';

        if (modelKey !== renderedModelKey) {
            renderedModelKey = modelKey;
            sceneApi.setData(visibleModel, visibleLayout);
            sceneApi.setSelection(selection);
            const snapId = (visibleModel && visibleModel.snapshotId) || '';
            if (snapId && snapId !== restoredCameraSnapshotId) {
                restoredCameraSnapshotId = snapId;
                if (visibleLayout && visibleLayout.camera && !isFolderFiltered) {
                    sceneApi.setCamera(visibleLayout.camera);
                } else {
                    sceneApi.fitCamera();
                }
            }
        }
    }

    // ------------------------------------------------------------------ Controls & Legend

    function renderControls() {
        const st = currentState() || {};
        const snapId = currentSnapshotId() || '';
        const busy = Boolean(st.loading || st.building || st.importing);

        // Snapshot & commit selector
        snapSelect.textContent = '';
        const snapshots = st.snapshots || [];
        const commits = st.recentCommits || [];
        if (snapshots.length) {
            const ogSnap = document.createElement('optgroup');
            ogSnap.label = 'Saved Snapshots';
            snapshots.forEach(function (s) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = 'snap:' + s.snapshotId;
                const kindBadge = s.sourceKind === 'localEdits' ? '[Local edits] ' : '';
                const rev = s.gitRevision ? s.gitRevision.slice(0, 7) : 'snapshot';
                opt.textContent = kindBadge + rev + ' · ' + (s.moduleCount || 0) + ' organs, ' + (s.fileCount || 0) + ' files';
                if (s.snapshotId === snapId) opt.selected = true;
                ogSnap.append(opt);
            });
            snapSelect.append(ogSnap);
        }
        if (commits.length) {
            const ogCommit = document.createElement('optgroup');
            ogCommit.label = 'Git Commits';
            commits.forEach(function (c) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = 'commit:' + c.sha;
                const subj = (c.subject || '').slice(0, 42);
                opt.textContent = (c.shortSha || c.sha.slice(0, 7)) + ' — ' + subj;
                ogCommit.append(opt);
            });
            snapSelect.append(ogCommit);
        }
        if (!snapSelect.options.length) {
            const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            opt.value = '';
            opt.textContent = 'Current repository';
            snapSelect.append(opt);
        }

        buildBtn.disabled = busy;
        captureLocalBtn.disabled = busy;
        importTraceBtn.disabled = busy || !visibleModel;

        // Recording selector
        const recordings = st.recordings || [];
        const activeRecId = st.activeRecording ? st.activeRecording.recordingId : '';
        recSelect.textContent = '';
        const noneOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        noneOpt.value = '';
        noneOpt.textContent = recordings.length ? 'Structure only (no trace)' : 'No imported traces';
        recSelect.append(noneOpt);
        recordings.forEach(function (r) {
            const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            opt.value = r.recordingId;
            const errNote = r.errorCount ? ' · ' + r.errorCount + ' err' : '';
            const retryNote = r.retryCount ? ' · ' + r.retryCount + ' retry' : '';
            const sameSnap = r.snapshotId === snapId ? '' : ' [other snapshot]';
            opt.textContent = r.name + ' (' + M.formatMs(r.durationMs) + errNote + retryNote + ')' + sameSnap;
            if (r.recordingId === activeRecId) opt.selected = true;
            recSelect.append(opt);
        });
        recSelect.disabled = busy || !recordings.length;
        deleteRecBtn.hidden = !activeRecId;
        deleteRecBtn.disabled = busy;

        // Compare With selector: strictly ONLY eligible recordings sharing identical snapshotId (REQ-006)!
        const eligible = M.eligibleComparisonPairs(recordings, snapId, activeRecId);
        const cmpBId = st.comparison && st.comparison.recordingB ? st.comparison.recordingB.recordingId : '';
        cmpSelect.textContent = '';
        const cmpNone = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        cmpNone.value = '';
        if (!activeRecId) {
            cmpNone.textContent = 'Select a trace first';
            cmpSelect.title = 'Choose an active recording first to compare two traces on this snapshot';
        } else if (!eligible.length) {
            cmpNone.textContent = 'No matching trace on snapshot';
            cmpSelect.title = 'Two-trace comparison requires both recordings to reference the exact same source snapshot identity';
        } else {
            cmpNone.textContent = 'Single trace (no compare)';
            cmpSelect.title = 'Compare with another recording on this exact source snapshot';
        }
        cmpSelect.append(cmpNone);
        eligible.forEach(function (r) {
            const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            opt.value = r.recordingId;
            opt.textContent = r.name + ' (' + M.formatMs(r.durationMs) + ')';
            if (r.recordingId === cmpBId) opt.selected = true;
            cmpSelect.append(opt);
        });
        cmpSelect.disabled = busy || !activeRecId || !eligible.length;

        // Folder scope banner (DEC-011)
        if (isFolderFiltered && activeFolderScope) {
            folderBanner.hidden = false;
            const modCount = visibleModel ? (visibleModel.modules || []).length : 0;
            const fileCount = visibleModel ? (visibleModel.files || []).length : 0;
            const vesCount = visibleModel ? (visibleModel.moduleVessels || []).length : 0;
            folderBanner.textContent = 'Filtered to folder "' + activeFolderScope + '" — repository coordinates preserved (' +
                modCount + ' organs, ' + fileCount + ' files, ' + vesCount + ' internal vessels)';
        } else {
            folderBanner.hidden = true;
        }

        // Precision badges per language (REQ-001, REQ-002)
        precisionStrip.textContent = '';
        const reports = (visibleModel && visibleModel.languageReports) || [];
        reports.forEach(function (rep) {
            const badge = mkEl('span', 'organism-precision-badge');
            const precLabel = rep.precision === 'filesAndFunctions' ? 'files + functions' : 'files only';
            const dot = mkEl('i', 'organism-swatch');
            const pal = M.languagePalette(rep.language, document.documentElement.getAttribute('data-theme') !== 'light');
            dot.style.background = pal.membrane;
            badge.append(dot, document.createTextNode(rep.language + ': ' + precLabel + ' (' + rep.fileCount + 'f' +
                (rep.functionCount ? '/' + rep.functionCount + 'fn' : '') + ')'));
            precisionStrip.append(badge);
        });

        // Status / error readout
        if (st.error) {
            statusPill.textContent = st.error;
            statusPill.className = 'organism-status is-error';
        } else if (st.building) {
            statusPill.textContent = st.status || 'Building organism…';
            statusPill.className = 'organism-status is-working';
        } else if (st.importing) {
            statusPill.textContent = st.status || 'Importing OpenTelemetry trace…';
            statusPill.className = 'organism-status is-working';
        } else if (st.loading) {
            statusPill.textContent = st.status || 'Loading organism…';
            statusPill.className = 'organism-status is-working';
        } else {
            statusPill.textContent = st.status || '';
            statusPill.className = 'organism-status';
        }

        renderLegend(Boolean(st.comparison));
    }

    /**
     * Render concise biological legend adapting to single-trace vs two-trace comparison mode.
     * Distinguishes Run A vs Run B by BOTH shape/pattern and color (REQ-006).
     * @param {boolean} isComparison
     */
    function renderLegend(isComparison) {
        legendBar.textContent = '';
        /** @param {string} cls @param {string} sym @param {string} text */
        function addItem(cls, sym, text) {
            const item = mkEl('span', 'organism-legend-item');
            const icon = mkEl('span', 'organism-legend-sym ' + cls, sym);
            item.append(icon, document.createTextNode(text));
            legendBar.append(item);
        }
        addItem('is-organ', '◯', 'Organ membrane');
        addItem('is-port', '◎', 'Entry port');
        addItem('is-confirmed', '━', 'Confirmed vessel');
        addItem('is-inferred', '╌', 'Inferred capillary');
        if (isComparison) {
            addItem('is-run-a', '●━', 'Run A (sphere / solid)');
            addItem('is-run-b', '◆╌', 'Run B (diamond / dashed)');
            addItem('is-shared', '◉', 'Shared step');
            addItem('is-divergence', '✦', 'Divergence');
        } else {
            addItem('is-pulse', '●', 'Active pulse');
            addItem('is-retry', '◎', 'Retry ripple');
        }
        addItem('is-wait', '◌', 'Wait stasis');
        addItem('is-error', '✸', 'Error spore');
    }

    // ------------------------------------------------------------------ Playback & Comparison Timeline

    function syncTimelineStructure() {
        const st = currentState();
        const cmp = st && st.comparison;
        const rec = st && st.activeRecording;

        if (!cmp && !rec) {
            pausePlayback();
            timelineWrap.hidden = true;
            evaluatedPlayback = null;
            evaluatedComparison = null;
            renderedTimelineKey = '';
            if (sceneApi) sceneApi.setPlaybackState(null, null);
            return;
        }

        timelineWrap.hidden = false;
        const nextDur = cmp
            ? Math.max(Number(cmp.totalDurationMs) || 0, Number(cmp.recordingA && cmp.recordingA.durationMs) || 0, Number(cmp.recordingB && cmp.recordingB.durationMs) || 0)
            : Math.max(0, Number(rec.durationMs) || 0);
        const tlKey = cmp
            ? ('cmp|' + (cmp.snapshotId || '') + '|' + cmp.recordingA.recordingId + '|' + cmp.recordingB.recordingId + '|' + nextDur)
            : ('rec|' + rec.recordingId + '|' + rec.importedAt + '|' + nextDur);

        if (tlKey !== renderedTimelineKey) {
            pausePlayback();
            renderedTimelineKey = tlKey;
            playbackDurationMs = Math.max(1, nextDur);
            playbackMs = 0;
            scrubber.min = '0';
            scrubber.max = String(Math.ceil(playbackDurationMs));
            buildTimelineLanes(rec, cmp, playbackDurationMs);
        }
        applyTimelineInstant(playbackMs);
    }

    /**
     * Build the interactive timeline lanes for single recording or aligned two-trace comparison.
     * @param {any} rec
     * @param {any} cmp
     * @param {number} totalMs
     */
    function buildTimelineLanes(rec, cmp, totalMs) {
        tlTracks.textContent = '';
        tlSummaryBadges.textContent = '';
        const spanDenom = Math.max(1, totalMs);

        /**
         * Create a single horizontal timeline lane.
         * @param {string} labelText
         * @param {string=} extraClass
         */
        function createLane(labelText, extraClass) {
            const row = mkEl('div', 'organism-lane' + (extraClass ? ' ' + extraClass : ''));
            const lbl = mkEl('div', 'organism-lane-label', labelText);
            const track = mkEl('div', 'organism-lane-track');
            row.append(lbl, track);
            tlTracks.append(row);
            return track;
        }

        /**
         * Position a bar on a 0..totalMs timeline track.
         * @param {HTMLElement} bar
         * @param {number} startMs
         * @param {number} endMs
         */
        function placeBar(bar, startMs, endMs) {
            const leftPct = Math.max(0, Math.min(99.5, (startMs / spanDenom) * 100));
            const widthPct = Math.max(0.8, Math.min(100 - leftPct, ((Math.max(endMs, startMs) - startMs) / spanDenom) * 100));
            bar.style.left = leftPct + '%';
            bar.style.width = widthPct + '%';
        }

        /**
         * Populate spans, wait intervals, retries, send/receive events, and error markers onto a track.
         * @param {HTMLElement} track
         * @param {any} recording
         * @param {'single'|'A'|'B'} laneKind
         * @param {boolean} mappedOnly
         * @param {Set<string>=} unpairedKeys
         */
        function populateSpanTrack(track, recording, laneKind, mappedOnly, unpairedKeys) {
            const spans = (recording && recording.spans) || [];
            spans.forEach(function (span) {
                const target = M.spanTargetInfo(span);
                if (mappedOnly && !target.mapped) return;
                if (!mappedOnly && target.mapped) return;

                const isUnpaired = Boolean(unpairedKeys && unpairedKeys.has(span.spanKey));
                const classes = ['organism-span-bar', 'lane-' + laneKind];
                if (!target.mapped) classes.push('is-unmapped');
                if (span.isWaitingInterval) classes.push('is-wait');
                if (span.isRetryAttempt) classes.push('is-retry');
                if (span.statusCode === 'error') classes.push('is-error');
                if (isUnpaired) classes.push('is-unpaired');

                const bar = /** @type {HTMLButtonElement} */ (document.createElement('button'));
                bar.type = 'button';
                bar.className = classes.join(' ');
                bar.dataset.spanKey = span.spanKey;
                bar.dataset.startMs = String(span.startOffsetMs || 0);
                bar.dataset.endMs = String(span.endOffsetMs || 0);
                placeBar(bar, span.startOffsetMs || 0, span.endOffsetMs || 0);
                const prefix = span.isWaitingInterval ? '⏳ ' : (span.isRetryAttempt ? '↻#' + (span.attemptNumber || 2) + ' ' : '');
                bar.textContent = prefix + (span.name || span.spanKey);
                bar.title = (span.serviceName ? span.serviceName + ' · ' : '') + (span.name || '') +
                    ' [' + M.formatMs(span.startOffsetMs) + ' → ' + M.formatMs(span.endOffsetMs) + ', ' + M.formatMs(span.durationMs) + ']' +
                    (span.isWaitingInterval ? ' (wait: ' + (span.waitKind || 'recorded') + ')' : '') +
                    (span.isRetryAttempt ? ' (retry attempt #' + (span.attemptNumber || 2) + ')' : '') +
                    (span.statusCode === 'error' ? ' — ERROR: ' + (span.statusMessage || '') : '') +
                    (!target.mapped ? ' — Observed (unmapped)' : '');
                bar.addEventListener('click', function () {
                    pausePlayback();
                    seekTo(span.startOffsetMs || 0);
                    selection = { kind: 'span', id: span.spanKey, side: laneKind, item: span };
                    if (sceneApi) sceneApi.setSelection(selection);
                    if (inspectorCollapsed) setInspectorCollapsed(false);
                    inspectorMode = 'inspect';
                    syncInspectorHeader();
                    renderInspector();
                });
                track.append(bar);

                // Separate message send / receive ticks on the timeline (REQ-005, REQ-006)
                (span.events || []).forEach(function (ev) {
                    if (ev.kind !== 'messageSend' && ev.kind !== 'messageReceive') return;
                    const tick = mkEl('span', 'organism-msg-tick ' + (ev.kind === 'messageSend' ? 'is-send' : 'is-recv'),
                        ev.kind === 'messageSend' ? '↗' : '↘');
                    tick.style.left = Math.max(0, Math.min(99.5, ((ev.offsetMs || 0) / spanDenom) * 100)) + '%';
                    tick.title = (ev.kind === 'messageSend' ? 'Message Send' : 'Message Receive') +
                        (ev.destination ? ' (' + ev.destination + ')' : '') + ' @ ' + M.formatMs(ev.offsetMs);
                    track.append(tick);
                });
            });

            // Causal send->receive connectors ONLY from recorded recording.messageLinks (REQ-005)
            if (mappedOnly) {
                ((recording && recording.messageLinks) || []).forEach(function (link) {
                    const conn = mkEl('div', 'organism-msg-link');
                    placeBar(conn, link.sendOffsetMs || 0, link.receiveOffsetMs || link.sendOffsetMs || 0);
                    conn.title = 'Causal message link (' + (link.causalKind || 'recorded') + '): ' +
                        M.formatMs(link.sendOffsetMs) + ' → ' + M.formatMs(link.receiveOffsetMs);
                    track.append(conn);
                });
            }
        }

        if (cmp) {
            const onlyAKeys = new Set((cmp.onlyInA || []).map(function (x) { return x.spanKey; }));
            const onlyBKeys = new Set((cmp.onlyInB || []).map(function (x) { return x.spanKey; }));

            const trackA = createLane('● Run A: ' + (cmp.recordingA.name || 'A'), 'is-run-a');
            populateSpanTrack(trackA, cmp.recordingA, 'A', true, onlyAKeys);

            const trackB = createLane('◆ Run B: ' + (cmp.recordingB.name || 'B'), 'is-run-b');
            populateSpanTrack(trackB, cmp.recordingB, 'B', true, onlyBKeys);

            // Divergence markers lane (REQ-006)
            const divergences = cmp.divergences || [];
            const divTrack = createLane('✦ Divergences (' + divergences.length + ')', 'is-divergence-lane');
            divergences.forEach(function (div) {
                const pin = /** @type {HTMLButtonElement} */ (document.createElement('button'));
                pin.type = 'button';
                pin.className = 'organism-div-pin';
                pin.style.left = Math.max(0, Math.min(98.5, ((div.offsetMs || 0) / spanDenom) * 100)) + '%';
                pin.textContent = '✦';
                pin.title = (div.summary || div.kind) + ' @ ' + M.formatMs(div.offsetMs);
                pin.addEventListener('click', function () {
                    pausePlayback();
                    seekTo(div.offsetMs || 0);
                    selection = { kind: 'divergence', id: div.id, item: div };
                    if (sceneApi) sceneApi.setSelection(selection);
                    if (inspectorCollapsed) setInspectorCollapsed(false);
                    inspectorMode = 'inspect';
                    syncInspectorHeader();
                    renderInspector();
                });
                divTrack.append(pin);
            });

            // Unmapped observed spans across both runs
            const unmappedA = (cmp.recordingA.spans || []).filter(function (s) { return !M.spanTargetInfo(s).mapped; });
            const unmappedB = (cmp.recordingB.spans || []).filter(function (s) { return !M.spanTargetInfo(s).mapped; });
            if (unmappedA.length || unmappedB.length) {
                const unTrack = createLane('Observed (unmapped)', 'is-unmapped-lane');
                populateSpanTrack(unTrack, cmp.recordingA, 'A', false);
                populateSpanTrack(unTrack, cmp.recordingB, 'B', false);
            }

            // Summary badges
            tlSummaryBadges.append(mkEl('span', 'organism-tl-pill is-shared', (cmp.pairs || []).length + ' paired'));
            if ((cmp.onlyInA || []).length) {
                tlSummaryBadges.append(mkEl('span', 'organism-tl-pill is-run-a', cmp.onlyInA.length + ' only A'));
            }
            if ((cmp.onlyInB || []).length) {
                tlSummaryBadges.append(mkEl('span', 'organism-tl-pill is-run-b', cmp.onlyInB.length + ' only B'));
            }
            if (divergences.length) {
                const jumpDivBtn = mkButton('✦ ' + divergences.length + ' divergences', function () {
                    const first = divergences[0];
                    if (!first) return;
                    pausePlayback();
                    seekTo(first.offsetMs || 0);
                    selection = { kind: 'divergence', id: first.id, item: first };
                    if (sceneApi) sceneApi.setSelection(selection);
                    if (inspectorCollapsed) setInspectorCollapsed(false);
                    inspectorMode = 'inspect';
                    syncInspectorHeader();
                    renderInspector();
                }, 'organism-tl-pill is-divergence', 'Jump to first divergence point');
                tlSummaryBadges.append(jumpDivBtn);
            }
        } else if (rec) {
            const mappedTrack = createLane('Mapped Execution', 'is-mapped-lane');
            populateSpanTrack(mappedTrack, rec, 'single', true);

            const hasUnmapped = (rec.spans || []).some(function (s) { return !M.spanTargetInfo(s).mapped; });
            if (hasUnmapped) {
                const unmappedTrack = createLane('Observed (unmapped)', 'is-unmapped-lane');
                populateSpanTrack(unmappedTrack, rec, 'single', false);
            }

            const gaps = rec.observationGaps || [];
            if (gaps.length) {
                const gapTrack = createLane('Unobserved Gaps', 'is-gap-lane');
                gaps.forEach(function (gap) {
                    const gEl = mkEl('div', 'organism-gap-bar', gap.reason || 'Unobserved gap');
                    placeBar(gEl, gap.startOffsetMs || 0, gap.endOffsetMs || 0);
                    gEl.title = 'Unobserved gap: ' + M.formatMs(gap.startOffsetMs) + ' → ' + M.formatMs(gap.endOffsetMs) +
                        (gap.reason ? ' (' + gap.reason + ')' : '');
                    gapTrack.append(gEl);
                });
            }

            const errors = (rec.spans || []).filter(function (s) { return s.statusCode === 'error'; });
            if (errors.length) {
                const errJump = mkButton('✸ ' + errors.length + (errors.length === 1 ? ' error' : ' errors'), function () {
                    const firstErr = errors[0];
                    pausePlayback();
                    seekTo(firstErr.startOffsetMs || 0);
                    selection = { kind: 'span', id: firstErr.spanKey, side: 'single', item: firstErr };
                    if (sceneApi) sceneApi.setSelection(selection);
                    if (inspectorCollapsed) setInspectorCollapsed(false);
                    inspectorMode = 'inspect';
                    syncInspectorHeader();
                    renderInspector();
                }, 'organism-tl-pill is-error', 'Jump to recorded error');
                tlSummaryBadges.append(errJump);
            }
        }
    }

    /**
     * Evaluate deterministic playback/comparison at `targetMs` and update both 3D scene and scrubber.
     * @param {number} targetMs
     */
    function applyTimelineInstant(targetMs) {
        const st = currentState();
        const cmp = st && st.comparison;
        const rec = st && st.activeRecording;
        playbackMs = Math.max(0, Math.min(Number(targetMs) || 0, playbackDurationMs));

        if (cmp) {
            evaluatedComparison = M.evaluateComparison(cmp, playbackMs);
            evaluatedPlayback = null;
        } else if (rec) {
            evaluatedPlayback = M.evaluatePlayback(rec, playbackMs);
            evaluatedComparison = null;
        } else {
            evaluatedPlayback = null;
            evaluatedComparison = null;
        }

        // Sync accessible native range slider & CSS custom properties
        const ratio = playbackDurationMs > 0 ? Math.max(0, Math.min(1, playbackMs / playbackDurationMs)) : 0;
        const pct = ratio * 100;
        scrubber.value = String(Math.round(playbackMs));
        scrubber.style.setProperty('--attr-min', '0');
        scrubber.style.setProperty('--attr-max', String(Math.max(1, Math.ceil(playbackDurationMs))));
        scrubber.style.setProperty('--control-value', String(playbackMs));
        scrubber.style.setProperty('--slider-pct', pct.toFixed(2) + '%');
        scrubber.setAttribute('aria-valuetext', M.formatMs(playbackMs) + ' of ' + M.formatMs(playbackDurationMs));

        timeReadout.textContent = 't = ' + M.formatMs(playbackMs) + ' / ' + M.formatMs(playbackDurationMs);
        tlPlayhead.style.setProperty('--playhead-ratio', String(ratio));

        // Highlight currently active span bars on the timeline
        const activeKeys = new Set();
        if (evaluatedComparison) {
            evaluatedComparison.runA.activeSpans.forEach(function (s) { activeKeys.add(s.spanKey); });
            evaluatedComparison.runB.activeSpans.forEach(function (s) { activeKeys.add(s.spanKey); });
        } else if (evaluatedPlayback) {
            evaluatedPlayback.activeSpans.forEach(function (s) { activeKeys.add(s.spanKey); });
        }
        const bars = tlTracks.querySelectorAll('.organism-span-bar');
        for (let i = 0; i < bars.length; i++) {
            const bar = /** @type {HTMLElement} */ (bars[i]);
            bar.classList.toggle('is-active', activeKeys.has(bar.dataset.spanKey || ''));
        }

        if (sceneApi) {
            sceneApi.setPlaybackState(evaluatedPlayback, evaluatedComparison);
        }
    }

    /** @param {number} ms */
    function seekTo(ms) {
        applyTimelineInstant(ms);
    }

    function startPlayback() {
        if (isPlaying || (!evaluatedPlayback && !evaluatedComparison)) return;
        if (playbackMs >= playbackDurationMs - 0.5) playbackMs = 0;
        isPlaying = true;
        playPauseBtn.textContent = 'Pause';
        playLastTickMs = performance.now();
        const step = function (now) {
            if (!isPlaying || !active) return;
            const dt = Math.min(100, Math.max(0, now - playLastTickMs));
            playLastTickMs = now;
            const next = playbackMs + dt * playbackSpeed;
            if (next >= playbackDurationMs) {
                applyTimelineInstant(playbackDurationMs);
                pausePlayback();
                return;
            }
            applyTimelineInstant(next);
            playRafId = requestAnimationFrame(step);
        };
        playRafId = requestAnimationFrame(step);
    }

    function pausePlayback() {
        isPlaying = false;
        playPauseBtn.textContent = 'Play';
        if (playRafId) {
            cancelAnimationFrame(playRafId);
            playRafId = 0;
        }
    }

    // ------------------------------------------------------------------ Inspector & Mapping Editor

    function syncInspectorHeader() {
        mappingsBtn.setAttribute('aria-pressed', String(inspectorMode === 'mappings'));
        mappingsBtn.classList.toggle('on', inspectorMode === 'mappings');
        inspectorTitle.textContent = inspectorMode === 'mappings' ? 'Trace-to-Source Mappings' : 'Organism Inspector';
    }

    /**
     * Render a key-value fact row.
     * @param {string} label
     * @param {string} value
     */
    function factRow(label, value) {
        const row = mkEl('div', 'arch-row');
        row.append(mkEl('span', '', label), mkEl('span', 'organism-fact-val', value));
        return row;
    }

    function renderInspector() {
        inspectorBody.textContent = '';
        if (inspectorMode === 'mappings') {
            renderMappingsEditor();
            return;
        }
        if (!selection) {
            renderOverviewInspector();
            return;
        }

        const snapId = currentSnapshotId();
        if (selection.kind === 'module') {
            renderModuleInspector(selection.item, snapId);
        } else if (selection.kind === 'file') {
            renderFileInspector(selection.item, snapId);
        } else if (selection.kind === 'function') {
            renderFunctionInspector(selection.item, snapId);
        } else if (selection.kind === 'entryPoint') {
            renderEntryPointInspector(selection.item, snapId);
        } else if (selection.kind === 'vessel' || selection.kind === 'fileDependency') {
            renderVesselInspector(selection.item, selection.kind, snapId);
        } else if (selection.kind === 'span' || selection.kind === 'error') {
            renderSpanInspector(selection.item, selection.side, snapId);
        } else if (selection.kind === 'divergence') {
            renderDivergenceInspector(selection.item, snapId);
        } else {
            renderOverviewInspector();
        }
    }

    function renderOverviewInspector() {
        const st = currentState();
        if (!visibleModel) {
            inspectorBody.append(mkEl('p', 'arch-muted', 'Build or select a repository snapshot to explore its organs, cells, vessels, and recorded executions.'));
            return;
        }
        const h = mkEl('h5', '', 'Snapshot Summary');
        inspectorBody.append(h);
        inspectorBody.append(factRow('Snapshot', (visibleModel.snapshotId || '').slice(0, 14) || 'active'));
        inspectorBody.append(factRow('Source kind', visibleModel.sourceKind === 'localEdits' ? 'Local edits (captured)' : 'Committed Git revision'));
        if (visibleModel.gitRevision) inspectorBody.append(factRow('Base commit', visibleModel.gitRevision.slice(0, 10)));
        inspectorBody.append(factRow('Organs (modules)', String((visibleModel.modules || []).length)));
        inspectorBody.append(factRow('File cells', String((visibleModel.files || []).length)));
        inspectorBody.append(factRow('Function organelles', String((visibleModel.functions || []).length)));
        inspectorBody.append(factRow('Vessels', String((visibleModel.moduleVessels || []).length)));

        inspectorBody.append(mkEl('p', 'arch-muted organism-tip', 'Click any translucent organ membrane to open it and reveal its file cells, function organelles, and file-level vessels. Turn Labels off at any time — click selection still shows names and opens source.'));

        // List organs for keyboard / quick navigation
        const mods = (visibleModel.modules || []).slice().sort(function (a, b) { return (b.loc || 0) - (a.loc || 0); });
        if (mods.length) {
            inspectorBody.append(mkEl('h5', '', 'Organs'));
            const list = mkEl('div', 'organism-list');
            mods.slice(0, 40).forEach(function (mod) {
                const btn = mkButton(mod.name + ' (' + (mod.loc || 0) + ' LOC)', function () {
                    selection = { kind: 'module', id: mod.id, item: mod };
                    if (sceneApi) sceneApi.setSelection(selection);
                    renderInspector();
                }, 'arch-link');
                list.append(btn);
            });
            inspectorBody.append(list);
        }

        // If errors exist in active playback, surface them directly for post-playback inspection!
        const errors = evaluatedPlayback ? evaluatedPlayback.errorMarkers
            : (evaluatedComparison ? evaluatedComparison.runA.errorMarkers.concat(evaluatedComparison.runB.errorMarkers) : []);
        if (errors.length) {
            inspectorBody.append(mkEl('h5', '', 'Recorded Error Markers (' + errors.length + ')'));
            errors.forEach(function (err) {
                const btn = mkButton('✸ ' + err.name + ' @ ' + M.formatMs(err.startOffsetMs), function () {
                    selection = { kind: 'error', id: err.spanKey, item: err };
                    renderInspector();
                }, 'arch-link organism-err-link');
                inspectorBody.append(btn);
            });
        }

        if (st && st.comparison && (st.comparison.divergences || []).length) {
            inspectorBody.append(mkEl('h5', '', 'Divergence Points (' + st.comparison.divergences.length + ')'));
            st.comparison.divergences.forEach(function (div) {
                const btn = mkButton('✦ ' + (div.summary || div.kind) + ' @ ' + M.formatMs(div.offsetMs), function () {
                    seekTo(div.offsetMs || 0);
                    selection = { kind: 'divergence', id: div.id, item: div };
                    renderInspector();
                }, 'arch-link organism-div-link');
                inspectorBody.append(btn);
            });
        }
    }

    /**
     * @param {any} mod
     * @param {string|null} snapId
     */
    function renderModuleInspector(mod, snapId) {
        if (!mod || !visibleIdx) return;
        const head = mkEl('div', 'organism-sel-head');
        head.append(mkEl('span', 'organism-kind-pill', 'Organ · ' + (mod.primaryLanguage || 'module')));
        head.append(mkButton('Clear', function () {
            selection = null;
            if (sceneApi) sceneApi.setSelection(null);
            renderInspector();
        }, 'arch-btn organism-btn-xs'));
        inspectorBody.append(head);
        inspectorBody.append(mkEl('h4', '', mod.name));
        inspectorBody.append(mkEl('div', 'arch-path', mod.modulePath || mod.id));
        inspectorBody.append(factRow('Lines of code', String(mod.loc || 0)));

        const files = visibleIdx.filesByModule.get(mod.id) || [];
        const fns = visibleIdx.functionsByModule.get(mod.id) || [];
        inspectorBody.append(factRow('File cells', String(files.length)));
        inspectorBody.append(factRow('Function organelles', String(fns.length)));

        // Entry ports
        const eps = mod.entryPoints || [];
        if (eps.length) {
            inspectorBody.append(mkEl('h5', '', 'Entry Ports (' + eps.length + ')'));
            eps.forEach(function (ep) {
                const b = mkButton('◎ ' + ep.name + ' (' + ep.kind + ') — ' + ep.filePath + ':' + ep.line, function () {
                    openSource(ep.filePath, ep.line, undefined, snapId);
                }, 'arch-link');
                inspectorBody.append(b);
            });
        }

        // Connected vessels (expandable to evidence lines!)
        const vessels = visibleIdx.vesselsByModule.get(mod.id) || [];
        if (vessels.length) {
            inspectorBody.append(mkEl('h5', '', 'Connected Vessels (' + vessels.length + ')'));
            vessels.forEach(function (v) {
                const otherId = v.sourceModuleId === mod.id ? v.targetModuleId : v.sourceModuleId;
                const other = visibleIdx.modulesById.get(otherId);
                const dir = v.sourceModuleId === mod.id ? '→ ' : '← ';
                const confTag = v.confidence === 'inferred' ? ' [inferred]' : '';
                const b = mkButton(dir + (other ? other.name : otherId) + ' (' + (v.distinctLineCount || 1) + ' lines)' + confTag, function () {
                    selection = { kind: 'vessel', id: v.id, item: v };
                    if (sceneApi) sceneApi.setSelection(selection);
                    renderInspector();
                }, 'arch-link');
                inspectorBody.append(b);
            });
        }

        // Nested file cells
        if (files.length) {
            inspectorBody.append(mkEl('h5', '', 'File Cells (' + files.length + ')'));
            files.forEach(function (file) {
                const row = mkEl('div', 'organism-item-row');
                const selBtn = mkButton(file.name + ' (' + (file.loc || 0) + ' LOC)', function () {
                    selection = { kind: 'file', id: file.id, item: file };
                    if (sceneApi) sceneApi.setSelection(selection);
                    renderInspector();
                }, 'arch-link');
                const openBtn = mkButton('Open', function () {
                    openSource(file.filePath, file.sourceLocation && file.sourceLocation.line, file.sourceLocation && file.sourceLocation.endLine, snapId);
                }, 'arch-btn organism-btn-xs');
                row.append(selBtn, openBtn);
                inspectorBody.append(row);
            });
        }
    }

    /**
     * @param {any} file
     * @param {string|null} snapId
     */
    function renderFileInspector(file, snapId) {
        if (!file || !visibleIdx) return;
        const head = mkEl('div', 'organism-sel-head');
        head.append(mkEl('span', 'organism-kind-pill', 'File Cell · ' + (file.language || 'source')));
        const parentMod = visibleIdx.modulesById.get(file.moduleId);
        if (parentMod) {
            head.append(mkButton('↑ ' + parentMod.name, function () {
                selection = { kind: 'module', id: parentMod.id, item: parentMod };
                if (sceneApi) sceneApi.setSelection(selection);
                renderInspector();
            }, 'arch-btn organism-btn-xs'));
        }
        inspectorBody.append(head);
        inspectorBody.append(mkEl('h4', '', file.name));
        inspectorBody.append(mkEl('div', 'arch-path', file.filePath));
        inspectorBody.append(factRow('Precision', file.precision === 'filesAndFunctions' ? 'Files & functions' : 'Files only'));
        inspectorBody.append(factRow('Lines of code', String(file.loc || 0)));
        inspectorBody.append(mkButton('Open Source File', function () {
            openSource(file.filePath, (file.sourceLocation && file.sourceLocation.line) || 1, file.sourceLocation && file.sourceLocation.endLine, snapId);
        }, 'arch-btn organism-primary-btn'));

        // Functions grouped by enclosingType
        const fns = visibleIdx.functionsByFile.get(file.id) || [];
        if (fns.length) {
            inspectorBody.append(mkEl('h5', '', 'Function Organelles (' + fns.length + ')'));
            /** @type {Map<string, any[]>} */
            const byType = new Map();
            fns.forEach(function (fn) {
                const key = fn.enclosingType || 'Top-level';
                let arr = byType.get(key);
                if (!arr) { arr = []; byType.set(key, arr); }
                arr.push(fn);
            });
            byType.forEach(function (group, typeName) {
                inspectorBody.append(mkEl('div', 'organism-type-head', typeName));
                group.forEach(function (fn) {
                    const line = fn.sourceLocation && fn.sourceLocation.line;
                    const row = mkEl('div', 'organism-item-row');
                    const selBtn = mkButton((fn.isEntryPoint ? '◎ ' : '') + fn.name + (line ? ' :' + line : ''), function () {
                        selection = { kind: 'function', id: fn.id, item: fn };
                        if (sceneApi) sceneApi.setSelection(selection);
                        renderInspector();
                    }, 'arch-link');
                    const openBtn = mkButton('Open', function () {
                        openSource(fn.filePath, line, fn.sourceLocation && fn.sourceLocation.endLine, snapId);
                    }, 'arch-btn organism-btn-xs');
                    row.append(selBtn, openBtn);
                    inspectorBody.append(row);
                });
            });
        } else if (file.precision === 'filesOnly') {
            inspectorBody.append(mkEl('p', 'arch-muted', 'This language is analyzed at file-level precision.'));
        }

        // File-level dependencies
        const deps = (visibleModel && visibleModel.fileDependencies || []).filter(function (d) {
            return d.sourceFileId === file.id || d.targetFileId === file.id;
        });
        if (deps.length) {
            inspectorBody.append(mkEl('h5', '', 'File Dependencies (' + deps.length + ')'));
            deps.forEach(function (d) {
                const otherId = d.sourceFileId === file.id ? d.targetFileId : d.sourceFileId;
                const other = visibleIdx.filesById.get(otherId);
                const dir = d.sourceFileId === file.id ? '→ ' : '← ';
                const b = mkButton(dir + (other ? other.name : otherId) + (d.confidence === 'inferred' ? ' [inferred]' : ''), function () {
                    selection = { kind: 'fileDependency', id: d.id, item: d };
                    renderInspector();
                }, 'arch-link');
                inspectorBody.append(b);
            });
        }
    }

    /**
     * @param {any} fn
     * @param {string|null} snapId
     */
    function renderFunctionInspector(fn, snapId) {
        if (!fn || !visibleIdx) return;
        const head = mkEl('div', 'organism-sel-head');
        head.append(mkEl('span', 'organism-kind-pill', 'Function Organelle'));
        const parentFile = visibleIdx.filesById.get(fn.fileId);
        if (parentFile) {
            head.append(mkButton('↑ ' + parentFile.name, function () {
                selection = { kind: 'file', id: parentFile.id, item: parentFile };
                if (sceneApi) sceneApi.setSelection(selection);
                renderInspector();
            }, 'arch-btn organism-btn-xs'));
        }
        inspectorBody.append(head);
        inspectorBody.append(mkEl('h4', '', fn.qualifiedName || fn.name));
        const line = fn.sourceLocation && fn.sourceLocation.line;
        const endLine = fn.sourceLocation && fn.sourceLocation.endLine;
        inspectorBody.append(mkEl('div', 'arch-path', fn.filePath + (line ? ':' + line + (endLine ? '-' + endLine : '') : '')));
        if (fn.enclosingType) inspectorBody.append(factRow('Enclosing type', fn.enclosingType));
        inspectorBody.append(factRow('Language', fn.language || 'unknown'));
        inspectorBody.append(factRow('Lines', String(fn.loc || 0)));
        if (fn.isEntryPoint) inspectorBody.append(factRow('Entry point', 'Yes'));
        inspectorBody.append(mkButton('Open Source at Line ' + (line || 1), function () {
            openSource(fn.filePath, line || 1, endLine, snapId);
        }, 'arch-btn organism-primary-btn'));
    }

    /**
     * @param {any} ep
     * @param {string|null} snapId
     */
    function renderEntryPointInspector(ep, snapId) {
        if (!ep) return;
        inspectorBody.append(mkEl('span', 'organism-kind-pill', 'Membrane Entry Port · ' + (ep.kind || 'entry')));
        inspectorBody.append(mkEl('h4', '', ep.name || 'Entry point'));
        inspectorBody.append(mkEl('div', 'arch-path', (ep.filePath || '') + (ep.line ? ':' + ep.line : '')));
        inspectorBody.append(mkButton('Open Source at Line ' + (ep.line || 1), function () {
            openSource(ep.filePath, ep.line || 1, undefined, snapId);
        }, 'arch-btn organism-primary-btn'));
    }

    /**
     * @param {any} vessel
     * @param {'vessel'|'fileDependency'} kind
     * @param {string|null} snapId
     */
    function renderVesselInspector(vessel, kind, snapId) {
        if (!vessel || !visibleIdx) return;
        const isInf = vessel.confidence === 'inferred';
        inspectorBody.append(mkEl('span', 'organism-kind-pill ' + (isInf ? 'is-inferred' : 'is-confirmed'),
            (kind === 'fileDependency' ? 'File Vessel' : 'Organ Vessel') + ' · ' + (isInf ? 'Inferred type reference' : 'Confirmed import')));

        if (kind === 'vessel') {
            const src = visibleIdx.modulesById.get(vessel.sourceModuleId);
            const dst = visibleIdx.modulesById.get(vessel.targetModuleId);
            inspectorBody.append(mkEl('h4', '', (src ? src.name : vessel.sourceModuleId) + ' → ' + (dst ? dst.name : vessel.targetModuleId)));
            inspectorBody.append(factRow('Distinct dependency lines', String(vessel.distinctLineCount || (vessel.evidence || []).length)));
        } else {
            const srcF = visibleIdx.filesById.get(vessel.sourceFileId);
            const dstF = visibleIdx.filesById.get(vessel.targetFileId);
            inspectorBody.append(mkEl('h4', '', (srcF ? srcF.name : vessel.sourceFileId) + ' → ' + (dstF ? dstF.name : vessel.targetFileId)));
        }

        const evidence = vessel.evidence || [];
        inspectorBody.append(mkEl('h5', '', 'Evidence Lines (' + evidence.length + ')'));
        if (!evidence.length) {
            inspectorBody.append(mkEl('p', 'arch-muted', 'No source lines attached.'));
            return;
        }
        evidence.forEach(function (ev) {
            const card = mkEl('div', 'organism-evidence-card');
            const locBtn = mkButton((ev.sourceFilePath || '') + ':' + (ev.line || 1) + ' → ' + (ev.targetFilePath || ''), function () {
                openSource(ev.sourceFilePath, ev.line || 1, undefined, snapId);
            }, 'arch-link organism-evidence-link');
            card.append(locBtn);
            if (ev.snippet) {
                card.append(mkEl('code', 'organism-snippet', ev.snippet));
            }
            inspectorBody.append(card);
        });
    }

    /**
     * @param {any} rawItem
     * @param {string|null|undefined} side
     * @param {string|null} snapId
     */
    function renderSpanInspector(rawItem, side, snapId) {
        if (!rawItem) return;
        const st = currentState();
        // Resolve full span object if user clicked an error marker or pulse proxy
        let span = rawItem;
        if (!span.events && rawItem.spanKey) {
            const searchRecs = [];
            if (st && st.comparison) {
                if (side === 'B') searchRecs.push(st.comparison.recordingB, st.comparison.recordingA);
                else searchRecs.push(st.comparison.recordingA, st.comparison.recordingB);
            } else if (st && st.activeRecording) {
                searchRecs.push(st.activeRecording);
            }
            for (let i = 0; i < searchRecs.length; i++) {
                const found = ((searchRecs[i] && searchRecs[i].spans) || []).find(function (s) { return s.spanKey === rawItem.spanKey; });
                if (found) { span = found; break; }
            }
        }

        const target = M.spanTargetInfo(span);
        const sideLabel = side === 'A' ? 'Run A · ' : (side === 'B' ? 'Run B · ' : '');
        inspectorBody.append(mkEl('span', 'organism-kind-pill' + (span.statusCode === 'error' ? ' is-error' : ''),
            sideLabel + (span.statusCode === 'error' ? 'Recorded Error Span' : span.isWaitingInterval ? 'Waiting Interval' : 'Recorded Span')));
        inspectorBody.append(mkEl('h4', '', span.name || span.spanKey || 'Span'));
        if (span.serviceName) inspectorBody.append(factRow('Service', span.serviceName));
        if (span.stepKey) inspectorBody.append(factRow('Step key', span.stepKey));
        if (span.attemptNumber) inspectorBody.append(factRow('Attempt #', String(span.attemptNumber)));
        inspectorBody.append(factRow('Timing', M.formatMs(span.startOffsetMs) + ' → ' + M.formatMs(span.endOffsetMs) + ' (' + M.formatMs(span.durationMs) + ')'));
        if (span.isWaitingInterval) inspectorBody.append(factRow('Wait kind', span.waitKind || 'recorded wait'));
        if (span.isRetryAttempt) inspectorBody.append(factRow('Retry of', span.retryOfSpanKey || 'explicitly linked'));
        if (span.statusCode === 'error') inspectorBody.append(factRow('Error', span.statusMessage || 'error'));
        inspectorBody.append(factRow('Mapping status', target.mapped ? ('Mapped (' + target.precision + ' via ' + target.source + ')') : 'Observed (unmapped — no unique target)'));

        if (target.filePath) {
            inspectorBody.append(mkEl('div', 'arch-path', target.filePath + (target.line ? ':' + target.line : '')));
            inspectorBody.append(mkButton('Open Snapshot Source', function () {
                openSource(target.filePath, target.line || 1, undefined, snapId);
            }, 'arch-btn organism-primary-btn'));
        } else if (target.moduleId && visibleIdx && visibleIdx.modulesById.has(target.moduleId)) {
            const mod = visibleIdx.modulesById.get(target.moduleId);
            inspectorBody.append(mkButton('Inspect Organ: ' + mod.name, function () {
                selection = { kind: 'module', id: mod.id, item: mod };
                if (sceneApi) sceneApi.setSelection(selection);
                renderInspector();
            }, 'arch-btn'));
        }

        const evs = span.events || [];
        if (evs.length) {
            inspectorBody.append(mkEl('h5', '', 'Recorded Events (' + evs.length + ')'));
            evs.forEach(function (ev) {
                const line = mkEl('div', 'organism-event-row');
                const icon = ev.kind === 'messageSend' ? '↗ Send' : ev.kind === 'messageReceive' ? '↘ Receive' : ev.kind;
                line.textContent = icon + ' · ' + (ev.name || '') + (ev.destination ? ' [' + ev.destination + ']' : '') + ' @ ' + M.formatMs(ev.offsetMs);
                inspectorBody.append(line);
            });
        }
    }

    /**
     * @param {any} div
     * @param {string|null} snapId
     */
    function renderDivergenceInspector(div, snapId) {
        if (!div) return;
        const st = currentState();
        const cmpSnap = (st && st.comparison && st.comparison.snapshotId) || snapId;
        inspectorBody.append(mkEl('span', 'organism-kind-pill is-divergence', '✦ Divergence Point · ' + (div.kind || 'diff')));
        inspectorBody.append(mkEl('h4', '', div.summary || div.stepKey || 'Divergence'));
        inspectorBody.append(factRow('Elapsed offset', M.formatMs(div.offsetMs)));
        if (div.side) inspectorBody.append(factRow('Side', div.side));
        if (div.stepKey) inspectorBody.append(factRow('Step key', div.stepKey));
        if (div.attemptNumber) inspectorBody.append(factRow('Attempt #', String(div.attemptNumber)));

        const res = div.resolution;
        if (res && res.filePath) {
            inspectorBody.append(mkEl('div', 'arch-path', res.filePath + (res.line ? ':' + res.line : '')));
            inspectorBody.append(mkButton('Open Snapshot Source at Line ' + (res.line || 1), function () {
                openSource(res.filePath, res.line || 1, undefined, cmpSnap);
            }, 'arch-btn organism-primary-btn'));
        }

        if (div.spanKeyA) {
            inspectorBody.append(mkButton('Inspect Run A Span', function () {
                selection = { kind: 'span', id: div.spanKeyA, side: 'A', item: { spanKey: div.spanKeyA } };
                renderInspector();
            }, 'arch-link'));
        }
        if (div.spanKeyB) {
            inspectorBody.append(mkButton('Inspect Run B Span', function () {
                selection = { kind: 'span', id: div.spanKeyB, side: 'B', item: { spanKey: div.spanKeyB } };
                renderInspector();
            }, 'arch-link'));
        }
    }

    /**
     * Project Trace-to-Source Mapping Table Editor (REQ-004, REQ-005).
     */
    function renderMappingsEditor() {
        const st = currentState();
        const mappings = (st && st.mappings) || { schemaVersion: 1, serviceOperations: [], serviceModules: [] };

        inspectorBody.append(mkEl('p', 'arch-muted organism-mapping-note',
            'Resolution order on import: (1) service + operation rule, (2) OTLP code attributes, (3) service-only rule to one module. Imported recordings keep their import-time mappings unchanged.'));

        // Existing service + operation mappings
        inspectorBody.append(mkEl('h5', '', 'Service + Operation Rules (' + (mappings.serviceOperations || []).length + ')'));
        (mappings.serviceOperations || []).forEach(function (rule) {
            const card = mkEl('div', 'organism-mapping-card');
            const summary = (rule.service || '*') + ' :: ' + (rule.operation || '*') + ' → ' +
                (rule.targetKind || 'module') + ' ' + (rule.filePath || rule.modulePath || '') +
                (rule.functionName ? ' #' + (rule.enclosingType ? rule.enclosingType + '.' : '') + rule.functionName : '');
            card.append(mkEl('div', 'organism-mapping-text', summary));
            card.append(mkButton('Remove', function () {
                A.post('organismDeleteMapping', { kind: 'serviceOperation', id: rule.id });
            }, 'arch-btn organism-btn-xs'));
            inspectorBody.append(card);
        });

        // Add service + operation rule form
        const opForm = document.createElement('form');
        opForm.className = 'organism-mapping-form';
        const opSvc = mkInput('Service name', 'e.g. payments');
        const opName = mkInput('Operation / span name', 'e.g. POST /charge');
        const opKind = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select'));
        opKind.setAttribute('aria-label', 'Target kind');
        [['module', 'Module'], ['file', 'File'], ['function', 'Function']].forEach(function (pair) {
            const o = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            o.value = pair[0]; o.textContent = pair[1]; opKind.append(o);
        });
        const opMod = mkInput('Module path', 'e.g. services/payments');
        const opFile = mkInput('File path (for file/function)', 'e.g. services/payments/charge.go');
        const opType = mkInput('Enclosing type (optional)', 'e.g. ChargeHandler');
        const opFn = mkInput('Function name (for function)', 'e.g. Execute');
        const opSubmit = /** @type {HTMLButtonElement} */ (mkEl('button', 'arch-btn organism-primary-btn', 'Save Operation Rule'));
        opSubmit.type = 'submit';
        opForm.append(opSvc.wrap, opName.wrap, opKind, opMod.wrap, opFile.wrap, opType.wrap, opFn.wrap, opSubmit);
        opForm.addEventListener('submit', function (ev) {
            ev.preventDefault();
            if (!opSvc.input.value.trim() || !opName.input.value.trim()) return;
            /** @type {Record<string, any>} */
            const fields = {
                kind: 'serviceOperation',
                service: opSvc.input.value.trim(),
                operation: opName.input.value.trim(),
                targetKind: opKind.value
            };
            if (opMod.input.value.trim()) fields.modulePath = opMod.input.value.trim();
            if (opFile.input.value.trim()) fields.filePath = opFile.input.value.trim();
            if (opType.input.value.trim()) fields.enclosingType = opType.input.value.trim();
            if (opFn.input.value.trim()) fields.functionName = opFn.input.value.trim();
            A.post('organismSaveMapping', fields);
            opForm.reset();
        });
        inspectorBody.append(opForm);

        // Existing service-only mappings
        inspectorBody.append(mkEl('h5', '', 'Service-Only Module Rules (' + (mappings.serviceModules || []).length + ')'));
        (mappings.serviceModules || []).forEach(function (rule) {
            const card = mkEl('div', 'organism-mapping-card');
            card.append(mkEl('div', 'organism-mapping-text', (rule.service || '') + ' → module ' + (rule.modulePath || '')));
            card.append(mkButton('Remove', function () {
                A.post('organismDeleteMapping', { kind: 'serviceOnly', id: rule.id });
            }, 'arch-btn organism-btn-xs'));
            inspectorBody.append(card);
        });

        const svcForm = document.createElement('form');
        svcForm.className = 'organism-mapping-form';
        const sSvc = mkInput('Service name', 'e.g. ledger-worker');
        const sMod = mkInput('Target module path', 'e.g. services/ledger');
        const sSubmit = /** @type {HTMLButtonElement} */ (mkEl('button', 'arch-btn', 'Save Service Rule'));
        sSubmit.type = 'submit';
        svcForm.append(sSvc.wrap, sMod.wrap, sSubmit);
        svcForm.addEventListener('submit', function (ev) {
            ev.preventDefault();
            if (!sSvc.input.value.trim() || !sMod.input.value.trim()) return;
            A.post('organismSaveMapping', {
                kind: 'serviceOnly',
                service: sSvc.input.value.trim(),
                modulePath: sMod.input.value.trim()
            });
            svcForm.reset();
        });
        inspectorBody.append(svcForm);
    }

    /**
     * Build a labeled text input pair for accessible mapping forms.
     * @param {string} labelText
     * @param {string} placeholder
     */
    function mkInput(labelText, placeholder) {
        const wrap = mkEl('label', 'organism-form-field');
        wrap.append(mkEl('span', '', labelText));
        const input = /** @type {HTMLInputElement} */ (document.createElement('input'));
        input.type = 'text';
        input.placeholder = placeholder;
        wrap.append(input);
        return { wrap: wrap, input: input };
    }

    // ------------------------------------------------------------------ Event listeners

    snapSelect.addEventListener('change', function () {
        const val = snapSelect.value;
        if (!val) return;
        if (val.indexOf('snap:') === 0) {
            A.post('organismSelectSnapshot', { snapshotId: val.slice(5) });
        } else if (val.indexOf('commit:') === 0) {
            A.post('organismBuild', { gitRevision: val.slice(7) });
        }
    });

    recSelect.addEventListener('change', function () {
        const id = recSelect.value;
        A.post('organismSelectRecording', id ? { recordingId: id } : {});
    });

    cmpSelect.addEventListener('change', function () {
        const st = currentState();
        const activeId = st && st.activeRecording && st.activeRecording.recordingId;
        const otherId = cmpSelect.value;
        if (!activeId) return;
        if (!otherId) {
            A.post('organismSelectRecording', { recordingId: activeId });
        } else {
            A.post('organismCompare', { recordingIdA: activeId, recordingIdB: otherId });
        }
    });

    speedSelect.addEventListener('change', function () {
        playbackSpeed = Math.max(0.1, Number(speedSelect.value) || 1);
    });

    scrubber.addEventListener('input', function () {
        pausePlayback();
        seekTo(Number(scrubber.value) || 0);
    });

    // ------------------------------------------------------------------ X-Ray lifecycle entrypoints

    function beginSnapshot() {
        // Lightweight hook aligned with A.process.beginSnapshot
    }

    function reset() {
        pausePlayback();
        selection = null;
        renderedModelKey = '';
        restoredCameraSnapshotId = '';
        renderedTimelineKey = '';
        evaluatedPlayback = null;
        evaluatedComparison = null;
        playbackMs = 0;
        playbackDurationMs = 0;
        if (cameraDebounceTimer) {
            window.clearTimeout(cameraDebounceTimer);
            cameraDebounceTimer = 0;
        }
        if (sceneApi) {
            sceneApi.setSelection(null);
            sceneApi.setPlaybackState(null, null);
        }
    }

    /** @param {string|null|undefined} p */
    function normRoot(p) {
        return String(p || '').replace(/\/+$/, '');
    }

    function render(nextPayload) {
        payload = nextPayload || {};
        const rootKey = normRoot(payload.root);
        if (!payload.organismState && pendingStates.has(rootKey)) {
            payload.organismState = pendingStates.get(rootKey);
        }

        active = true;
        root.hidden = false;
        main.classList.add('organism-mode');

        if (!sceneApi) {
            ensureScene();
        } else {
            sceneApi.resume();
            sceneApi.resize();
        }

        // Automatically trigger an initial organism build once when opening Organism for a root.
        if (!payload.organismState && !autoBuildRequestedRoots.has(rootKey)) {
            autoBuildRequestedRoots.add(rootKey);
            A.post('organismBuild', {});
        }

        syncSceneData();
        renderControls();
        syncTimelineStructure();
        syncInspectorHeader();
        renderInspector();
    }

    function hide() {
        active = false;
        pausePlayback();
        if (sceneApi) sceneApi.pause();
        root.hidden = true;
        main.classList.remove('organism-mode');
    }

    function fit() {
        if (sceneApi) sceneApi.fitCamera();
    }

    function setTheme() {
        if (sceneApi) sceneApi.setTheme();
        renderControls();
    }

    /**
     * Swift → JS state push: `window.setOrganismState(rootPath, state)`.
     * @param {string} rootPath
     * @param {any} state
     */
    function setState(rootPath, state) {
        const key = normRoot(rootPath);
        pendingStates.set(key, state);
        if (A.ui && A.ui.payload && normRoot(A.ui.payload.root) === key) {
            A.ui.payload.organismState = state;
            if (A.ui.view === 'organism') {
                render(A.ui.payload);
            }
        }
    }

    window['setOrganismState'] = setState;

    Object.assign(A, {
        organism: {
            beginSnapshot: beginSnapshot,
            render: render,
            hide: hide,
            reset: reset,
            fit: fit,
            setTheme: setTheme,
            setState: setState,
            getStats: function () { return sceneApi ? sceneApi.getStats() : null; }
        }
    });
})(window['MVOrganism'], window['MVOrganismScene'], window['MVArchitecture']);
