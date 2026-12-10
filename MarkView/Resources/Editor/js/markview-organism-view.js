// Code Organism 3D Living Biological Anatomy View inside MarkView X-Ray
// (REQ-002, REQ-003, REQ-005, REQ-006, DEC-005, DEC-011, DEC-012, DEC-013, DEC-014).
// Connects Swift's window.setOrganismState(rootPath, state) and A.post('organism*', ...) to the
// biological Three.js 3D body scene, Anatomical Identity Card, Atlas Layer filters,
// live physiological flow & receptor stimulation, external boundary exchanges,
// inspector drawer, mapping editor, and optional snapshot/OTLP execution playback/comparison.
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
     * Create a DOM element with optional class and text.
     * @param {string} tag
     * @param {string=} className
     * @param {string=} text
     */
    function mkEl(tag, className, text) {
        return M.el(tag, className, text);
    }

    function isDark() {
        return document.documentElement.getAttribute('data-theme') !== 'light';
    }

    // ------------------------------------------------------------------ DOM scaffold

    // 1. Clean Primary Top Bar (Live Source + Atlas Layers + Vital Flows + Utilities)
    const topBar = mkEl('div', 'organism-toolbar');
    topBar.setAttribute('role', 'toolbar');
    topBar.setAttribute('aria-label', 'Code Organism controls');

    // Live Source group
    const liveGroup = mkEl('div', 'organism-group organism-live-group');
    const sourcePill = mkEl('span', 'organism-source-pill is-live');
    const sourceDot = mkEl('i', 'organism-live-dot');
    const sourceText = mkEl('span', '', 'Live Local Code');
    sourcePill.append(sourceDot, sourceText);

    const refreshBtn = mkButton('↻ Refresh', function () {
        const st = currentState() || {};
        const isLive = isCurrentlyLive(st);
        /** @type {Record<string, any>} */
        const req = { includeTestsAndDocs: includeTestsAndDocs };
        if (isLive) {
            req.mode = 'live';
        } else if (st.model && st.model.gitRevision) {
            req.mode = 'commit';
            req.gitRevision = st.model.gitRevision;
        }
        A.post('organismBuild', req);
    }, 'arch-btn', 'Refresh organism from current source');

    const testsDocsBtn = mkButton('Tests / Docs', function () {
        includeTestsAndDocs = !includeTestsAndDocs;
        testsDocsBtn.setAttribute('aria-pressed', String(includeTestsAndDocs));
        testsDocsBtn.classList.toggle('on', includeTestsAndDocs);
        const st = currentState() || {};
        const isLive = isCurrentlyLive(st);
        /** @type {Record<string, any>} */
        const req = { includeTestsAndDocs: includeTestsAndDocs };
        if (isLive) {
            req.mode = 'live';
        } else if (st.model && st.model.gitRevision) {
            req.mode = 'commit';
            req.gitRevision = st.model.gitRevision;
        }
        A.post('organismBuild', req);
    }, 'arch-btn organism-chip-btn', 'Include or exclude test suites, docs, and fixtures (excluded by default)');
    testsDocsBtn.setAttribute('aria-pressed', 'false');

    liveGroup.append(sourcePill, refreshBtn, testsDocsBtn);

    // Anatomical Atlas Layers segmented pill strip
    const atlasStrip = mkEl('div', 'organism-atlas-strip');
    atlasStrip.setAttribute('role', 'group');
    atlasStrip.setAttribute('aria-label', 'Anatomical atlas layers');
    /** @type {Map<string, HTMLButtonElement>} */
    const atlasButtons = new Map();
    (M.ATLAS_LAYERS || []).forEach(function (layerDef) {
        const btn = mkButton('', function () {
            setAtlasLayer(layerDef.id);
        }, 'organism-atlas-btn' + (layerDef.id === 'all' ? ' on' : ''), 'Isolate ' + layerDef.label + ' physiological layer');
        btn.setAttribute('aria-pressed', layerDef.id === 'all' ? 'true' : 'false');
        const dot = mkEl('i', 'organism-swatch');
        dot.style.background = isDark() ? layerDef.colorDark : layerDef.colorLight;
        btn.append(dot, document.createTextNode(layerDef.label));
        atlasButtons.set(layerDef.id, btn);
        atlasStrip.append(btn);
    });

    // Vital Flows control group
    const flowGroup = mkEl('div', 'organism-group organism-flow-group');
    const flowSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-flow-select'));
    flowSelect.id = 'organism-flow-select';
    flowSelect.setAttribute('aria-label', 'Vital physiological flow');

    const flowPlayBtn = mkButton('Pause', function () {
        vitalFlowPlaying = !vitalFlowPlaying;
        flowPlayBtn.textContent = vitalFlowPlaying ? 'Pause' : 'Play';
        flowPlayBtn.classList.toggle('on', vitalFlowPlaying);
        flowPlayBtn.setAttribute('aria-pressed', String(vitalFlowPlaying));
        if (sceneApi) sceneApi.setVitalFlow(activeFlowId, stimulatedTargetId, vitalFlowPlaying);
    }, 'arch-btn on', 'Play or pause continuous living physiological flow');
    flowPlayBtn.setAttribute('aria-pressed', 'true');

    const clearStimBtn = mkButton('✕ Clear Stimulation', function () {
        clearStimulation();
    }, 'arch-btn organism-stim-clear', 'Stop organ/receptor stimulation and resume normal physiology');
    clearStimBtn.hidden = true;

    flowGroup.append(flowSelect, flowPlayBtn, clearStimBtn);

    // Right utility group
    const viewGroup = mkEl('div', 'organism-group organism-group-right');
    const labelsBtn = mkButton('Labels', function () {
        labelsVisible = !labelsVisible;
        labelsBtn.setAttribute('aria-pressed', String(labelsVisible));
        labelsBtn.classList.toggle('on', labelsVisible);
        if (sceneApi) sceneApi.setLabelsVisible(labelsVisible);
    }, 'arch-btn on', 'Show or hide 3D floating labels (names and source stay available via click selection)');
    labelsBtn.setAttribute('aria-pressed', 'true');
    labelsBtn.dataset.organismControl = 'labels';

    const secondaryToggleBtn = mkButton('Traces / Snapshots ▾', function () {
        secondaryBarUserOpen = !secondaryBarOpen;
        syncSecondaryBarVisibility();
    }, 'arch-btn', 'Show or hide Git snapshots and OpenTelemetry trace comparison controls');
    secondaryToggleBtn.setAttribute('aria-expanded', 'false');

    const inspectorToggleBtn = mkButton('Inspector', function () {
        setInspectorCollapsed(!inspectorCollapsed);
    }, 'arch-btn on', 'Show or hide the organism inspector panel');
    inspectorToggleBtn.setAttribute('aria-pressed', 'true');

    viewGroup.append(labelsBtn, secondaryToggleBtn, inspectorToggleBtn);
    topBar.append(liveGroup, atlasStrip, flowGroup, viewGroup);

    // 2. Collapsible Secondary Bar: "Traces & Snapshots" (hidden by default in Live Local Mode!)
    const secondaryBar = mkEl('div', 'organism-secondary-bar');
    secondaryBar.setAttribute('aria-label', 'Snapshots and OpenTelemetry traces');
    secondaryBar.hidden = true;

    const returnLiveBtn = mkButton('● Return to Live Local Code', function () {
        A.post('organismSelectRecording', {});
        A.post('organismBuild', { mode: 'live', includeTestsAndDocs: includeTestsAndDocs });
    }, 'arch-btn organism-primary-btn', 'Return to direct live local production files');

    const snapGroup = mkEl('div', 'organism-group');
    const snapLabel = /** @type {HTMLLabelElement} */ (mkEl('label', 'organism-field-label', 'Snapshot'));
    snapLabel.htmlFor = 'organism-snapshot-select';
    const snapSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select'));
    snapSelect.id = 'organism-snapshot-select';
    snapSelect.setAttribute('aria-label', 'Source snapshot or Git commit');
    const buildBtn = mkButton('Build', function () {
        const val = snapSelect.value;
        if (val && val.indexOf('commit:') === 0) {
            A.post('organismBuild', { mode: 'commit', gitRevision: val.slice(7), includeTestsAndDocs: includeTestsAndDocs });
        } else {
            A.post('organismBuild', { mode: 'live', includeTestsAndDocs: includeTestsAndDocs });
        }
    }, 'arch-btn', 'Build or refresh the organism for the selected revision');
    const captureLocalBtn = mkButton('Capture Local Snapshot', function () {
        A.post('organismCaptureLocal', {});
    }, 'arch-btn', 'Capture exact local working-tree edits (including untracked files) as a distinct snapshot');
    snapGroup.append(returnLiveBtn, snapLabel, snapSelect, buildBtn, captureLocalBtn);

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

    const mappingsBtn = mkButton('Mappings…', function () {
        inspectorMode = inspectorMode === 'mappings' ? 'inspect' : 'mappings';
        if (inspectorCollapsed && inspectorMode === 'mappings') setInspectorCollapsed(false);
        syncInspectorHeader();
        renderInspector();
    }, 'arch-btn', 'Edit project trace-to-source mapping rules');
    mappingsBtn.setAttribute('aria-pressed', 'false');

    traceGroup.append(importTraceBtn, recLabel, recSelect, cmpLabel, cmpSelect, deleteRecBtn, mappingsBtn);
    secondaryBar.append(snapGroup, traceGroup);

    // 3. Compact Meta / Precision / Folder-scope Strip
    const metaBar = mkEl('div', 'organism-metabar');
    const folderBanner = mkEl('div', 'organism-folder-banner');
    folderBanner.hidden = true;
    const precisionStrip = mkEl('div', 'organism-precision-strip');
    precisionStrip.setAttribute('aria-label', 'Language analysis precision');
    const statusPill = mkEl('div', 'organism-status');
    statusPill.setAttribute('role', 'status');
    statusPill.setAttribute('aria-live', 'polite');
    metaBar.append(folderBanner, precisionStrip, statusPill);

    // 4. Main Split Workspace: 3D Living Biological Stage + Resizable Inspector Drawer
    const workspace = mkEl('div', 'organism-workspace');
    const stageWrap = mkEl('div', 'organism-stage-wrap');
    const canvasHost = mkEl('div', 'organism-canvas-host');

    // Floating Anatomical Identity Card (top-left glass overlay, collapsible)
    const identityCard = mkEl('section', 'organism-identity-card');
    identityCard.setAttribute('aria-label', 'Anatomical organism profile');
    identityCard.hidden = true;

    const idHeader = mkEl('div', 'organism-id-header');
    const idTitleWrap = mkEl('div', 'organism-id-title-wrap');
    const idArchetype = mkEl('div', 'organism-id-archetype', 'Code Organism');
    const idComplexity = mkEl('span', 'organism-complexity-badge', '');
    idTitleWrap.append(idArchetype, idComplexity);
    const idCollapseBtn = mkButton('−', function () {
        identityCollapsed = !identityCollapsed;
        idCollapseBtn.textContent = identityCollapsed ? '+' : '−';
        idCollapseBtn.title = identityCollapsed ? 'Expand anatomical profile' : 'Collapse anatomical profile';
        idBody.hidden = identityCollapsed;
        identityCard.classList.toggle('is-collapsed', identityCollapsed);
    }, 'arch-btn organism-btn-xs organism-id-collapse', 'Collapse anatomical profile');
    idHeader.append(idTitleWrap, idCollapseBtn);

    const idBody = mkEl('div', 'organism-id-body');
    const idSummary = mkEl('p', 'organism-id-summary', '');
    const idCompBar = mkEl('div', 'organism-comp-bar');
    const idCompLabels = mkEl('div', 'organism-comp-labels');
    const idBoundaries = mkEl('div', 'organism-id-boundaries');
    const idProtocols = mkEl('div', 'organism-id-protocols');
    const idExcluded = mkEl('div', 'organism-id-excluded');
    idExcluded.hidden = true;

    // Live 1-line Active Vital Signal Ticker
    const idTicker = mkEl('div', 'organism-vital-ticker');
    const idTickerDot = mkEl('i', 'organism-ticker-dot');
    const idTickerText = mkEl('span', 'organism-ticker-text', 'Living physiology active');
    const idTickerJump = mkButton('Source ↗', function () {
        if (lastVitalStep && lastVitalStep.sourcePath) {
            openSource(lastVitalStep.sourcePath, lastVitalStep.line || 1);
        }
    }, 'arch-btn organism-btn-xs organism-ticker-btn', 'Open source line for active vital signal');
    idTickerJump.hidden = true;
    idTicker.append(idTickerDot, idTickerText, idTickerJump);

    idBody.append(idSummary, idCompBar, idCompLabels, idBoundaries, idProtocols, idExcluded, idTicker);
    identityCard.append(idHeader, idBody);

    const emptyOverlay = mkEl('div', 'organism-empty');
    emptyOverlay.hidden = true;
    const legendBar = mkEl('div', 'organism-legend');
    legendBar.setAttribute('aria-label', 'Biological organism legend');
    stageWrap.append(canvasHost, identityCard, emptyOverlay, legendBar);

    const resizer = mkEl('div', 'mv-resizer organism-resizer');
    const inspector = mkEl('aside', 'organism-inspector');
    inspector.setAttribute('aria-label', 'Organism inspector');
    const inspectorHead = mkEl('div', 'organism-inspector-head');
    const inspectorTitle = mkEl('h4', '', 'Organism Inspector');
    const inspectorBody = mkEl('div', 'organism-inspector-body');
    inspectorHead.append(inspectorTitle);
    inspector.append(inspectorHead, inspectorBody);

    workspace.append(stageWrap, resizer, inspector);

    // 5. Bottom OTLP Playback & Comparison Timeline Bar (preserved 100%)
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

    root.append(topBar, secondaryBar, metaBar, workspace, timelineWrap);

    // ------------------------------------------------------------------ View state

    /** @type {any} */ let payload = {};
    /** @type {Map<string, any>} */ const pendingStates = new Map();
    /** @type {Set<string>} */ const autoBuildRequestedRoots = new Set();
    /** @type {any} */ let sceneApi = null;
    let sceneInitializing = false;
    let active = false;
    let labelsVisible = true;
    let inspectorCollapsed = false;
    let identityCollapsed = false;
    /** @type {'inspect'|'mappings'} */ let inspectorMode = 'inspect';
    /** @type {any} */ let selection = null;

    // Anatomical Living Physiology state
    let includeTestsAndDocs = false;
    let activeLayer = 'all';
    let activeFlowId = 'all';
    /** @type {string|null} */ let stimulatedTargetId = null;
    let vitalFlowPlaying = true;
    /** @type {any} */ let lastVitalStep = null;
    let secondaryBarUserOpen = false;
    let secondaryBarOpen = false;

    // Cached rendered data keys to avoid redundant 3D rebuilds
    let renderedModelKey = '';
    let restoredCameraSnapshotId = '';
    let renderedTimelineKey = '';
    /** @type {any} */ let visibleModel = null;
    /** @type {any} */ let visibleLayout = null;
    /** @type {any} */ let visibleIdx = null;
    let isFolderFiltered = false;
    /** @type {string|null} */ let activeFolderScope = null;

    // OTLP Playback state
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
            width: 320,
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

    /** @param {any} st */
    function isCurrentlyLive(st) {
        if (!st) return true;
        if (typeof st.liveMode === 'boolean') return st.liveMode;
        if (st.model && st.model.sourceKind === 'liveWorkspace') return true;
        return false;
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
     * Open a source file at an exact line inside the active snapshot/live workspace.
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

    /** @param {string} layerId */
    function setAtlasLayer(layerId) {
        activeLayer = String(layerId || 'all');
        atlasButtons.forEach(function (btn, id) {
            const on = id === activeLayer;
            btn.classList.toggle('on', on);
            btn.setAttribute('aria-pressed', String(on));
        });
        if (sceneApi) sceneApi.setAtlasLayer(activeLayer);
    }

    /** @param {string} targetId */
    function stimulateTarget(targetId) {
        if (!targetId) return;
        stimulatedTargetId = targetId;
        vitalFlowPlaying = true;
        flowPlayBtn.textContent = 'Pause';
        flowPlayBtn.classList.add('on');
        flowPlayBtn.setAttribute('aria-pressed', 'true');
        clearStimBtn.hidden = false;
        if (sceneApi) sceneApi.setVitalFlow(activeFlowId, stimulatedTargetId, vitalFlowPlaying);
        renderInspector();
    }

    function clearStimulation() {
        stimulatedTargetId = null;
        clearStimBtn.hidden = true;
        if (sceneApi) sceneApi.setVitalFlow(activeFlowId, null, vitalFlowPlaying);
        renderInspector();
    }

    function syncSecondaryBarVisibility() {
        const st = currentState() || {};
        const autoOpen = Boolean(st.activeRecording || st.comparison || (st.liveMode === false && st.model && st.model.sourceKind !== 'liveWorkspace'));
        secondaryBarOpen = secondaryBarUserOpen || autoOpen;
        secondaryBar.hidden = !secondaryBarOpen;
        secondaryToggleBtn.setAttribute('aria-expanded', String(secondaryBarOpen));
        secondaryToggleBtn.classList.toggle('on', secondaryBarOpen);
        const recCount = (st.recordings || []).length;
        secondaryToggleBtn.textContent = 'Traces / Snapshots' + (recCount ? ' (' + recCount + ')' : '') + (secondaryBarOpen ? ' ▴' : ' ▾');
        if (sceneApi) sceneApi.resize();
    }

    /**
     * Update the live 1-line Active Vital Signal ticker inside the floating Identity Card.
     * @param {any} step
     */
    function updateVitalTicker(step) {
        lastVitalStep = step || null;
        const dark = isDark();
        if (!step) {
            idTickerDot.style.background = dark ? '#38e8d8' : '#0b8f82';
            idTickerText.textContent = stimulatedTargetId ? 'Pulsing stimulated signal…' : 'Baseline physiological circulation active';
            idTickerJump.hidden = true;
            return;
        }
        const ps = M.protocolStyle(step.transport, dark);
        idTickerDot.style.background = ps.color;
        if (step.actionLabel) {
            idTickerText.textContent = step.actionLabel;
        } else {
            const fromName = visibleIdx && step.fromModuleId && visibleIdx.modulesById.has(step.fromModuleId)
                ? visibleIdx.modulesById.get(step.fromModuleId).name
                : (step.fromModuleId || '');
            const toName = visibleIdx && step.toModuleId && visibleIdx.modulesById.has(step.toModuleId)
                ? visibleIdx.modulesById.get(step.toModuleId).name
                : (step.toModuleId || '');
            idTickerText.textContent = ps.label + ': ' + fromName + (toName ? ' → ' + toName : '');
        }
        idTickerJump.hidden = !step.sourcePath;
    }

    // ------------------------------------------------------------------ Scene lifecycle

    function ensureScene() {
        if (sceneApi || sceneInitializing) return;
        sceneInitializing = true;
        S.loadThree().then(function () {
            sceneInitializing = false;
            if (!active && !sceneApi) return;
            mountScene();
        }).catch(function () {
            sceneInitializing = false;
            mountScene(); // Graceful 2D Canvas biological fallback
        });
    }

    function mountScene() {
        if (sceneApi) return;
        sceneApi = S.createScene(canvasHost, {
            onSelect: function (hit) {
                selection = hit;
                if (inspectorMode === 'mappings' && hit) inspectorMode = 'inspect';
                if (hit && inspectorCollapsed) setInspectorCollapsed(false);
                // Clicking an external exchange world node automatically stimulates across the membrane!
                if (hit && hit.kind === 'externalExchange' && hit.id) {
                    stimulatedTargetId = hit.id;
                    clearStimBtn.hidden = false;
                    vitalFlowPlaying = true;
                    flowPlayBtn.textContent = 'Pause';
                    flowPlayBtn.classList.add('on');
                    if (sceneApi) sceneApi.setVitalFlow(activeFlowId, stimulatedTargetId, vitalFlowPlaying);
                } else if (hit && hit.kind === 'entryPoint' && hit.item && hit.item.moduleId) {
                    stimulatedTargetId = hit.item.moduleId;
                    clearStimBtn.hidden = false;
                    if (sceneApi) sceneApi.setVitalFlow(activeFlowId, stimulatedTargetId, vitalFlowPlaying);
                }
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
            },
            onVitalTick: function (step) {
                updateVitalTicker(step);
            }
        });
        sceneApi.setLabelsVisible(labelsVisible);
        sceneApi.setAtlasLayer(activeLayer);
        sceneApi.setVitalFlow(activeFlowId, stimulatedTargetId, vitalFlowPlaying);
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
            identityCard.hidden = true;
            emptyOverlay.hidden = false;
            emptyOverlay.textContent = '';
            const card = mkEl('div', 'organism-empty-card');
            if (st && (st.loading || st.building)) {
                card.append(mkEl('h4', '', 'Growing Living Code Organism…'));
                card.append(mkEl('p', '', st.status || 'Analyzing production anatomy, organs, protocol channels, and vital flows.'));
            } else if (st && st.error) {
                card.append(mkEl('h4', '', 'Unable to build organism'));
                card.append(mkEl('p', 'organism-error-text', st.error));
                card.append(mkButton('Retry Build', function () {
                    A.post('organismBuild', { mode: 'live', includeTestsAndDocs: includeTestsAndDocs });
                }));
            } else if (isFolderFiltered) {
                card.append(mkEl('h4', '', 'No elements in folder scope'));
                card.append(mkEl('p', '', 'No source modules or files matched "' + activeFolderScope + '".'));
            } else {
                card.append(mkEl('h4', '', 'Code Organism'));
                card.append(mkEl('p', '', 'Model your live codebase as a living biological body with physiological organs, protocol vessels, and external exchanges.'));
                card.append(mkButton('Analyze Live Code', function () {
                    A.post('organismBuild', { mode: 'live', includeTestsAndDocs: includeTestsAndDocs });
                }));
            }
            emptyOverlay.append(card);
        } else {
            emptyOverlay.hidden = true;
            renderIdentityCard();
        }

        if (!sceneApi) return;

        const anatomy = visibleModel && visibleModel.anatomy;
        const modelKey = visibleModel
            ? [
                visibleModel.snapshotId || '',
                visibleModel.createdAt || '',
                visibleModel.sourceKind || '',
                activeFolderScope || '',
                (visibleModel.modules || []).length,
                (visibleModel.files || []).length,
                (visibleModel.functions || []).length,
                (visibleModel.moduleVessels || []).length,
                anatomy ? ((anatomy.channels || []).length + ':' + (anatomy.externalExchanges || []).length + ':' + (anatomy.vitalFlows || []).length) : 'legacy',
                visibleLayout ? (visibleLayout.updatedAt || '') : ''
            ].join('|')
            : 'empty';

        if (modelKey !== renderedModelKey) {
            renderedModelKey = modelKey;
            sceneApi.setData(visibleModel, visibleLayout);
            sceneApi.setSelection(selection);
            sceneApi.setAtlasLayer(activeLayer);
            sceneApi.setVitalFlow(activeFlowId, stimulatedTargetId, vitalFlowPlaying);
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

    // ------------------------------------------------------------------ Floating Anatomical Identity Card

    function renderIdentityCard() {
        if (!visibleModel) {
            identityCard.hidden = true;
            return;
        }
        identityCard.hidden = false;
        const dark = isDark();
        const anatomy = visibleModel.anatomy || null;
        const profile = (anatomy && anatomy.profile) || null;
        const exchanges = (anatomy && anatomy.externalExchanges) || [];

        if (profile) {
            idArchetype.textContent = profile.archetypeLabel || profile.archetype || 'Living Application';
            const score = typeof profile.complexityScore === 'number' ? Math.round(profile.complexityScore) : null;
            const band = profile.complexityBand || '';
            idComplexity.textContent = score !== null ? (score + '/100' + (band ? ' · ' + band : '')) : band;
            idComplexity.hidden = !idComplexity.textContent;
            idComplexity.className = 'organism-complexity-badge ' +
                (score !== null && score >= 70 ? 'is-high' : (score !== null && score >= 40 ? 'is-mid' : 'is-low'));
            idSummary.textContent = profile.summary || '';
            idSummary.hidden = !idSummary.textContent;
        } else {
            idArchetype.textContent = 'Code Organism';
            idComplexity.textContent = (visibleModel.modules || []).length + ' organs · ' + (visibleModel.files || []).length + ' files';
            idComplexity.hidden = false;
            idComplexity.className = 'organism-complexity-badge is-mid';
            idSummary.textContent = 'Legacy snapshot loaded — refresh in Live Local Code mode for full anatomical profiling.';
            idSummary.hidden = false;
        }

        // Stacked System Composition Bar
        idCompBar.textContent = '';
        idCompLabels.textContent = '';
        const breakdown = (profile && profile.systemBreakdown) || [];
        if (breakdown.length) {
            idCompBar.hidden = false;
            idCompLabels.hidden = false;
            breakdown.forEach(function (item) {
                const pct = Math.max(0, Number(item.percent) || 0);
                if (pct <= 0) return;
                const pal = M.systemPalette(item.system, dark);
                const seg = /** @type {HTMLButtonElement} */ (document.createElement('button'));
                seg.type = 'button';
                seg.className = 'organism-comp-seg';
                seg.style.width = Math.max(4, pct) + '%';
                seg.style.background = pal.membrane;
                seg.title = pal.label + ' (' + pal.organLabel + '): ' + Math.round(pct) + '% · ' + (item.organCount || 0) + ' organs';
                seg.addEventListener('click', function () {
                    const mapLayer = item.system === 'digestive' ? 'nutrient'
                        : item.system === 'muscular' ? 'lymphatic'
                        : item.system === 'sensory' ? 'nervous'
                        : item.system;
                    setAtlasLayer(activeLayer === mapLayer ? 'all' : mapLayer);
                });
                idCompBar.append(seg);

                const tag = mkEl('span', 'organism-comp-tag');
                const dot = mkEl('i', 'organism-swatch');
                dot.style.background = pal.membrane;
                tag.append(dot, document.createTextNode(pal.label + ' ' + Math.round(pct) + '%'));
                idCompLabels.append(tag);
            });
        } else {
            idCompBar.hidden = true;
            idCompLabels.hidden = true;
        }

        // External Environment Boundaries: ↘ In / ↗ Out chips (with data formats!)
        idBoundaries.textContent = '';
        const inbound = exchanges.filter(function (ex) { return ex.direction === 'inbound' || ex.direction === 'bidirectional'; });
        const outbound = exchanges.filter(function (ex) { return ex.direction === 'outbound' || ex.direction === 'bidirectional'; });
        if (inbound.length || outbound.length) {
            idBoundaries.hidden = false;
            if (inbound.length) {
                const rowIn = mkEl('div', 'organism-boundary-row');
                rowIn.append(mkEl('span', 'organism-boundary-dir is-in', '↘ In'));
                const chipsIn = mkEl('div', 'organism-boundary-chips');
                inbound.slice(0, 4).forEach(function (ex) {
                    const ps = M.protocolStyle(ex.transport, dark);
                    const chip = mkButton(ex.peerName + (ex.dataFormat ? ' (' + ex.dataFormat + ')' : ''), function () {
                        selection = { kind: 'externalExchange', id: ex.id, item: ex };
                        if (inspectorCollapsed) setInspectorCollapsed(false);
                        inspectorMode = 'inspect';
                        if (sceneApi) {
                            sceneApi.setSelection(selection);
                            sceneApi.focusExternalExchange(ex.id);
                        }
                        stimulateTarget(ex.id);
                        syncInspectorHeader();
                        renderInspector();
                    }, 'organism-boundary-chip', 'Inspect & stimulate inbound stimulus: ' + (ex.summary || ex.peerName));
                    chip.style.borderColor = ps.color;
                    chipsIn.append(chip);
                });
                rowIn.append(chipsIn);
                idBoundaries.append(rowIn);
            }
            if (outbound.length) {
                const rowOut = mkEl('div', 'organism-boundary-row');
                rowOut.append(mkEl('span', 'organism-boundary-dir is-out', '↗ Out'));
                const chipsOut = mkEl('div', 'organism-boundary-chips');
                outbound.slice(0, 4).forEach(function (ex) {
                    const ps = M.protocolStyle(ex.transport, dark);
                    const chip = mkButton(ex.peerName + (ex.dataFormat ? ' (' + ex.dataFormat + ')' : ''), function () {
                        selection = { kind: 'externalExchange', id: ex.id, item: ex };
                        if (inspectorCollapsed) setInspectorCollapsed(false);
                        inspectorMode = 'inspect';
                        if (sceneApi) {
                            sceneApi.setSelection(selection);
                            sceneApi.focusExternalExchange(ex.id);
                        }
                        stimulateTarget(ex.id);
                        syncInspectorHeader();
                        renderInspector();
                    }, 'organism-boundary-chip', 'Inspect outbound emission: ' + (ex.summary || ex.peerName));
                    chip.style.borderColor = ps.color;
                    chipsOut.append(chip);
                });
                rowOut.append(chipsOut);
                idBoundaries.append(rowOut);
            }
        } else {
            idBoundaries.hidden = true;
        }

        // Protocol Badges
        idProtocols.textContent = '';
        const protos = (profile && profile.protocolBreakdown) || [];
        if (protos.length) {
            idProtocols.hidden = false;
            protos.forEach(function (pb) {
                const ps = M.protocolStyle(pb.transport, dark);
                const chip = mkEl('span', 'organism-proto-badge');
                const dot = mkEl('i', 'organism-swatch');
                dot.style.background = ps.color;
                chip.append(dot, document.createTextNode(ps.label + (pb.vesselCount ? ' · ' + pb.vesselCount : '')));
                idProtocols.append(chip);
            });
        } else {
            idProtocols.hidden = true;
        }

        // Excluded tests/docs note
        const exCount = profile ? (Number(profile.excludedFilesCount) || 0) : 0;
        if (exCount > 0 && !includeTestsAndDocs) {
            idExcluded.hidden = false;
            idExcluded.textContent = '';
            const noteText = profile.excludedSummary || ('Excluded ' + exCount + ' test / doc files (production code view)');
            idExcluded.append(mkEl('span', '', noteText));
            idExcluded.append(mkButton('Show', function () {
                testsDocsBtn.click();
            }, 'arch-link organism-excl-btn', 'Include test and documentation files'));
        } else {
            idExcluded.hidden = true;
        }

        updateVitalTicker(lastVitalStep);
    }

    // ------------------------------------------------------------------ Controls & Legend

    function renderControls() {
        const st = currentState() || {};
        const snapId = currentSnapshotId() || '';
        const busy = Boolean(st.loading || st.building || st.importing);
        const live = isCurrentlyLive(st);
        const dark = isDark();

        if (typeof st.includeTestsAndDocs === 'boolean') {
            includeTestsAndDocs = st.includeTestsAndDocs;
        }
        testsDocsBtn.setAttribute('aria-pressed', String(includeTestsAndDocs));
        testsDocsBtn.classList.toggle('on', includeTestsAndDocs);

        // Live Source pill status
        if (live) {
            sourcePill.className = 'organism-source-pill is-live';
            sourceText.textContent = 'Live Local Code';
            sourcePill.title = 'Analyzing live local working-tree production files directly without snapshot overhead';
        } else if (st.model && st.model.sourceKind === 'localEdits') {
            sourcePill.className = 'organism-source-pill is-local-snap';
            sourceText.textContent = 'Captured Local Snapshot';
            sourcePill.title = 'Viewing immutable captured working-tree snapshot';
        } else {
            sourcePill.className = 'organism-source-pill is-commit';
            const rev = st.model && st.model.gitRevision ? st.model.gitRevision.slice(0, 7) : 'Snapshot';
            sourceText.textContent = 'Commit ' + rev;
            sourcePill.title = 'Viewing historical Git commit snapshot';
        }

        returnLiveBtn.hidden = live && !st.activeRecording && !st.comparison;
        refreshBtn.disabled = busy;
        testsDocsBtn.disabled = busy;

        // Refresh Atlas Layer dot colors for theme
        (M.ATLAS_LAYERS || []).forEach(function (layerDef) {
            const btn = atlasButtons.get(layerDef.id);
            if (!btn) return;
            const dot = btn.querySelector('.organism-swatch');
            if (dot instanceof HTMLElement) {
                dot.style.background = dark ? layerDef.colorDark : layerDef.colorLight;
            }
        });

        // Vital Flows dropdown
        const vitalFlows = (visibleModel && visibleModel.anatomy && visibleModel.anatomy.vitalFlows) || [];
        flowSelect.textContent = '';
        const allFlowOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        allFlowOpt.value = 'all';
        allFlowOpt.textContent = vitalFlows.length ? ('All Vital Flows (' + vitalFlows.length + ')') : 'Baseline Physiology';
        flowSelect.append(allFlowOpt);
        let foundCurrentFlow = activeFlowId === 'all';
        vitalFlows.forEach(function (fl) {
            const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            opt.value = fl.id;
            opt.textContent = fl.title || fl.entryPointName || fl.id;
            if (fl.id === activeFlowId) {
                opt.selected = true;
                foundCurrentFlow = true;
            }
            flowSelect.append(opt);
        });
        if (!foundCurrentFlow) {
            activeFlowId = 'all';
            allFlowOpt.selected = true;
            if (sceneApi) sceneApi.setVitalFlow('all', stimulatedTargetId, vitalFlowPlaying);
        }
        clearStimBtn.hidden = !stimulatedTargetId;

        // Secondary bar: Snapshot & commit selector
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
        noneOpt.textContent = recordings.length ? 'Live physiology (no trace)' : 'No imported traces';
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

        syncSecondaryBarVisibility();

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

        // Precision badges per language (REQ-001, REQ-002 — selector `.organism-precision-badge` preserved!)
        precisionStrip.textContent = '';
        const reports = (visibleModel && visibleModel.languageReports) || [];
        reports.forEach(function (rep) {
            const badge = mkEl('span', 'organism-precision-badge');
            const precLabel = rep.precision === 'filesAndFunctions' ? 'files + functions' : 'files only';
            const dot = mkEl('i', 'organism-swatch');
            const pal = M.languagePalette(rep.language, dark);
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
            statusPill.textContent = st.status || 'Analyzing living anatomy…';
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

        renderIdentityCard();
        renderLegend(Boolean(st.comparison), Boolean(st.activeRecording));
    }

    /**
     * Render compact biological legend adapting cleanly to Living Anatomy vs Single Trace vs Trace Comparison.
     * @param {boolean} isComparison
     * @param {boolean} hasRecording
     */
    function renderLegend(isComparison, hasRecording) {
        legendBar.textContent = '';
        const dark = isDark();

        /**
         * @param {string} cls
         * @param {string} sym
         * @param {string} text
         * @param {string=} color
         */
        function addItem(cls, sym, text, color) {
            const item = mkEl('span', 'organism-legend-item');
            const icon = mkEl('span', 'organism-legend-sym' + (cls ? ' ' + cls : ''), sym);
            if (color) icon.style.color = color;
            item.append(icon, document.createTextNode(text));
            legendBar.append(item);
        }

        if (isComparison) {
            addItem('is-run-a', '●━', 'Run A (sphere / solid)');
            addItem('is-run-b', '◆╌', 'Run B (diamond / dashed)');
            addItem('is-shared', '◉', 'Shared step');
            addItem('is-divergence', '✦', 'Divergence');
            addItem('is-wait', '◌', 'Wait stasis');
            addItem('is-error', '✸', 'Error spore');
            return;
        }

        if (hasRecording) {
            addItem('is-pulse', '●', 'Active pulse');
            addItem('is-retry', '◎', 'Retry ripple');
            addItem('is-wait', '◌', 'Wait stasis');
            addItem('is-error', '✸', 'Error spore');
            addItem('is-confirmed', '━', 'Confirmed vessel');
            addItem('is-inferred', '╌', 'Inferred capillary');
            return;
        }

        // Living Biological Anatomy Legend: 6 physiological systems + 6 transport protocols + boundary
        ['sensory', 'nervous', 'circulatory', 'digestive', 'skeletal', 'muscular'].forEach(function (sysId) {
            const pal = M.systemPalette(sysId, dark);
            addItem('', pal.icon, pal.label, pal.membrane);
        });
        legendBar.append(mkEl('span', 'organism-legend-sep', '|'));
        ['inProcess', 'bridge', 'httpRpc', 'grpc', 'ipcQueue', 'storage'].forEach(function (protoId) {
            const ps = M.protocolStyle(protoId, dark);
            addItem('', ps.symbol, ps.label, ps.color);
        });
        legendBar.append(mkEl('span', 'organism-legend-sep', '|'));
        addItem('is-port', '↘/↗', 'External I/O');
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

            const unmappedA = (cmp.recordingA.spans || []).filter(function (s) { return !M.spanTargetInfo(s).mapped; });
            const unmappedB = (cmp.recordingB.spans || []).filter(function (s) { return !M.spanTargetInfo(s).mapped; });
            if (unmappedA.length || unmappedB.length) {
                const unTrack = createLane('Observed (unmapped)', 'is-unmapped-lane');
                populateSpanTrack(unTrack, cmp.recordingA, 'A', false);
                populateSpanTrack(unTrack, cmp.recordingB, 'B', false);
            }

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

    /** @param {number} targetMs */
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
        inspectorTitle.textContent = inspectorMode === 'mappings' ? 'Trace-to-Source Mappings' : 'Anatomy Inspector';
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

    /**
     * Render a compact progress/complexity bar.
     * @param {string} label
     * @param {number} pct
     * @param {string} color
     */
    function meterRow(label, pct, color) {
        const wrap = mkEl('div', 'organism-meter');
        const head = mkEl('div', 'organism-meter-head');
        head.append(mkEl('span', '', label), mkEl('span', 'organism-fact-val', Math.round(pct) + '%'));
        const track = mkEl('div', 'organism-meter-track');
        const fill = mkEl('div', 'organism-meter-fill');
        fill.style.width = Math.max(2, Math.min(100, pct)) + '%';
        fill.style.background = color;
        track.append(fill);
        wrap.append(head, track);
        return wrap;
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
        } else if (selection.kind === 'externalExchange') {
            renderExternalExchangeInspector(selection.item, snapId);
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
        const dark = isDark();
        if (!visibleModel) {
            inspectorBody.append(mkEl('p', 'arch-muted', 'Analyze your live repository to inspect its physiological organs, protocol channels, external inputs/outputs, and vital flows.'));
            return;
        }
        const anatomy = visibleModel.anatomy || null;
        const profile = (anatomy && anatomy.profile) || null;
        const organsMap = (anatomy && anatomy.organs) || {};
        const exchanges = (anatomy && anatomy.externalExchanges) || [];
        const vitalFlows = (anatomy && anatomy.vitalFlows) || [];

        inspectorBody.append(mkEl('h5', '', 'Anatomical Body Overview'));
        if (profile) {
            inspectorBody.append(factRow('Archetype', profile.archetypeLabel || profile.archetype || 'Application'));
            if (typeof profile.complexityScore === 'number') {
                inspectorBody.append(meterRow('Complexity (' + (profile.complexityBand || 'score') + ')', profile.complexityScore, dark ? '#38e8d8' : '#0b8f82'));
            }
        }
        const srcLabel = visibleModel.sourceKind === 'liveWorkspace'
            ? 'Live local working tree'
            : (visibleModel.sourceKind === 'localEdits' ? 'Local edits (captured)' : 'Committed Git revision');
        inspectorBody.append(factRow('Source', srcLabel));
        if (visibleModel.gitRevision) inspectorBody.append(factRow('Base commit', visibleModel.gitRevision.slice(0, 10)));
        inspectorBody.append(factRow('Organs (modules)', String((visibleModel.modules || []).length)));
        inspectorBody.append(factRow('Living cells (files)', String((visibleModel.files || []).length)));
        inspectorBody.append(factRow('Function organelles', String((visibleModel.functions || []).length)));
        inspectorBody.append(factRow('Protocol vessels', String((visibleModel.moduleVessels || []).length)));
        if (exchanges.length) inspectorBody.append(factRow('External interfaces', String(exchanges.length)));

        inspectorBody.append(mkEl('p', 'arch-muted organism-tip', 'Click any organ to peer through its translucent membrane into double-membrane cells, or click any outer world node to stimulate signals entering and leaving the organism.'));

        // External Interfaces (Inputs from outside & Outputs sent outward)
        if (exchanges.length) {
            inspectorBody.append(mkEl('h5', '', 'External Boundaries (' + exchanges.length + ')'));
            const exList = mkEl('div', 'organism-list');
            exchanges.forEach(function (ex) {
                const dirGlyph = ex.direction === 'inbound' ? '↘ ' : (ex.direction === 'outbound' ? '↗ ' : '⇄ ');
                const ps = M.protocolStyle(ex.transport, dark);
                const btn = mkButton(dirGlyph + ex.peerName + (ex.dataFormat ? ' · ' + ex.dataFormat : ''), function () {
                    selection = { kind: 'externalExchange', id: ex.id, item: ex };
                    if (sceneApi) {
                        sceneApi.setSelection(selection);
                        sceneApi.focusExternalExchange(ex.id);
                    }
                    stimulateTarget(ex.id);
                    renderInspector();
                }, 'arch-link');
                btn.style.borderLeft = '3px solid ' + ps.color;
                btn.style.paddingLeft = '6px';
                exList.append(btn);
            });
            inspectorBody.append(exList);
        }

        // Discovered Vital Flows (click to isolate & animate!)
        if (vitalFlows.length) {
            inspectorBody.append(mkEl('h5', '', 'Vital Physiological Flows (' + vitalFlows.length + ')'));
            const flList = mkEl('div', 'organism-list');
            vitalFlows.forEach(function (fl) {
                const isCur = activeFlowId === fl.id;
                const btn = mkButton((isCur ? '● ' : '▸ ') + (fl.title || fl.entryPointName || fl.id), function () {
                    activeFlowId = isCur ? 'all' : fl.id;
                    stimulatedTargetId = null;
                    clearStimBtn.hidden = true;
                    flowSelect.value = activeFlowId;
                    if (sceneApi) {
                        sceneApi.setVitalFlow(activeFlowId, null, vitalFlowPlaying);
                        if (activeFlowId !== 'all' && fl.entryModuleId) sceneApi.focusModule(fl.entryModuleId);
                    }
                    renderInspector();
                }, 'arch-link' + (isCur ? ' is-active-flow' : ''));
                flList.append(btn);
            });
            inspectorBody.append(flList);
        }

        // Organs list with physiological system badges
        const mods = (visibleModel.modules || []).slice().sort(function (a, b) { return (b.loc || 0) - (a.loc || 0); });
        if (mods.length) {
            inspectorBody.append(mkEl('h5', '', 'Organs (' + mods.length + ')'));
            const list = mkEl('div', 'organism-list');
            mods.slice(0, 40).forEach(function (mod) {
                const oa = organsMap[mod.id];
                const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const roleNote = oa && oa.organRole ? (' — ' + oa.organRole) : (' (' + (mod.loc || 0) + ' LOC)');
                const btn = mkButton(mod.name + roleNote, function () {
                    selection = { kind: 'module', id: mod.id, item: mod };
                    if (sceneApi) {
                        sceneApi.setSelection(selection);
                        sceneApi.focusModule(mod.id);
                    }
                    renderInspector();
                }, 'arch-link');
                btn.style.borderLeft = '3px solid ' + pal.membrane;
                btn.style.paddingLeft = '6px';
                list.append(btn);
            });
            inspectorBody.append(list);
        }

        // Recorded Errors / Divergences when an OTLP trace is active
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
     * Render rich External Environment Exchange inspector (direction, peer kind, data format,
     * wire representation, connected organs, boundary stimulation, and source evidence).
     * @param {any} ex
     * @param {string|null} snapId
     */
    function renderExternalExchangeInspector(ex, snapId) {
        if (!ex || !visibleIdx) return;
        const dark = isDark();
        const ps = M.protocolStyle(ex.transport, dark);
        const meta = M.peerKindMeta(ex.peerKind);
        const dirLabel = ex.direction === 'inbound'
            ? '↘ Inbound Stimulus'
            : (ex.direction === 'outbound' ? '↗ Outbound Emission' : '⇄ Bidirectional Interface');

        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', dirLabel);
        pill.style.borderColor = ps.color;
        pill.style.color = ps.color;
        head.append(pill);
        head.append(mkButton('Clear', function () {
            selection = null;
            if (sceneApi) sceneApi.setSelection(null);
            renderInspector();
        }, 'arch-btn organism-btn-xs'));
        inspectorBody.append(head);

        inspectorBody.append(mkEl('h4', '', meta.icon + ' ' + (ex.peerName || ex.id)));
        if (ex.summary) inspectorBody.append(mkEl('p', 'organism-tip', ex.summary));

        inspectorBody.append(factRow('External Peer', meta.label));
        inspectorBody.append(factRow('Protocol', ps.label + ' (' + ps.anatomyName + ')'));
        if (ex.dataFormat) {
            const fmtCard = mkEl('div', 'organism-format-box');
            fmtCard.append(mkEl('span', 'organism-format-label', 'Data Form / Wire Format'));
            fmtCard.append(mkEl('code', 'organism-format-value', ex.dataFormat));
            inspectorBody.append(fmtCard);
        }

        const isStim = stimulatedTargetId === ex.id;
        const actions = mkEl('div', 'organism-action-row');
        actions.append(mkButton(isStim ? '⚡ Pulsing Across Membrane (Stop)' : '⚡ Stimulate Across Boundary', function () {
            if (isStim) clearStimulation();
            else stimulateTarget(ex.id);
        }, 'arch-btn organism-primary-btn'));
        inspectorBody.append(actions);

        // Connected organs
        const connected = ex.connectedModuleIds || [];
        if (connected.length) {
            inspectorBody.append(mkEl('h5', '', 'Connected Organs (' + connected.length + ')'));
            connected.forEach(function (mid) {
                const mod = visibleIdx.modulesById.get(mid);
                if (!mod) return;
                const btn = mkButton('→ ' + mod.name + ' (' + (mod.loc || 0) + ' LOC)', function () {
                    selection = { kind: 'module', id: mod.id, item: mod };
                    if (sceneApi) {
                        sceneApi.setSelection(selection);
                        sceneApi.focusModule(mod.id);
                    }
                    renderInspector();
                }, 'arch-link');
                inspectorBody.append(btn);
            });
        }

        // Evidence lines
        const evidence = ex.evidence || [];
        if (evidence.length) {
            inspectorBody.append(mkEl('h5', '', 'Boundary Source Evidence (' + evidence.length + ')'));
            evidence.forEach(function (ev) {
                const card = mkEl('div', 'organism-evidence-card');
                const locBtn = mkButton((ev.filePath || '') + ':' + (ev.line || 1), function () {
                    openSource(ev.filePath, ev.line || 1, undefined, snapId);
                }, 'arch-link organism-evidence-link');
                card.append(locBtn);
                if (ev.snippet) card.append(mkEl('code', 'organism-snippet', ev.snippet));
                inspectorBody.append(card);
            });
        }
    }

    /**
     * Rich Organ inspector with physiological system, role, complexity bar, receptor stimulation,
     * external boundaries (In/Out), grouped membrane protocols, vital flows, and nested cells/organelles.
     * @param {any} mod
     * @param {string|null} snapId
     */
    function renderModuleInspector(mod, snapId) {
        if (!mod || !visibleIdx) return;
        const dark = isDark();
        const anatomy = visibleModel && visibleModel.anatomy;
        const oa = (anatomy && anatomy.organs && anatomy.organs[mod.id]) || null;
        const sysPal = oa ? M.systemPalette(oa.system, dark) : null;

        const head = mkEl('div', 'organism-sel-head');
        const pillText = sysPal
            ? (sysPal.icon + ' ' + sysPal.label + ' · ' + (oa.organRole || sysPal.organLabel))
            : ('Organ · ' + (mod.primaryLanguage || 'module'));
        const pill = mkEl('span', 'organism-kind-pill', pillText);
        if (sysPal) {
            pill.style.borderColor = sysPal.membrane;
            pill.style.color = sysPal.membrane;
        }
        head.append(pill);
        head.append(mkButton('Clear', function () {
            selection = null;
            if (sceneApi) sceneApi.setSelection(null);
            renderInspector();
        }, 'arch-btn organism-btn-xs'));
        inspectorBody.append(head);

        inspectorBody.append(mkEl('h4', '', mod.name));
        inspectorBody.append(mkEl('div', 'arch-path', mod.modulePath || mod.id));
        if (oa && oa.anatomicalZone) inspectorBody.append(factRow('Anatomical zone', oa.anatomicalZone));
        if (oa && typeof oa.complexityWeight === 'number') {
            inspectorBody.append(meterRow('Organ complexity', oa.complexityWeight * 100, sysPal ? sysPal.membrane : '#38e8d8'));
        }
        inspectorBody.append(factRow('Lines of code', String(mod.loc || 0)));

        const files = visibleIdx.filesByModule.get(mod.id) || [];
        const fns = visibleIdx.functionsByModule.get(mod.id) || [];
        inspectorBody.append(factRow('Living cells (files)', String(files.length)));
        inspectorBody.append(factRow('Function organelles', String(fns.length)));
        if (oa && oa.pulseRateHz) inspectorBody.append(factRow('Rhythm', Number(oa.pulseRateHz).toFixed(2) + ' Hz'));

        // Primary action row: Stimulate Signal + Open Source
        const actionRow = mkEl('div', 'organism-action-row');
        const isStim = stimulatedTargetId === mod.id;
        actionRow.append(mkButton(isStim ? '⚡ Stimulating (Stop)' : '⚡ Stimulate Signal From Here', function () {
            if (isStim) clearStimulation();
            else stimulateTarget(mod.id);
        }, 'arch-btn organism-primary-btn', 'Trigger a live cascading physiological signal from this organ across connected protocols'));

        const primaryEp = (mod.entryPoints || [])[0];
        const primaryFile = files.slice().sort(function (a, b) { return (b.loc || 0) - (a.loc || 0); })[0];
        if (primaryEp || primaryFile) {
            actionRow.append(mkButton('Open Source', function () {
                if (primaryEp) openSource(primaryEp.filePath, primaryEp.line || 1, undefined, snapId);
                else if (primaryFile) openSource(primaryFile.filePath, (primaryFile.sourceLocation && primaryFile.sourceLocation.line) || 1, undefined, snapId);
            }, 'arch-btn'));
        }
        inspectorBody.append(actionRow);

        // External Boundaries (Inputs entering & Outputs leaving this organ!)
        const modExchanges = ((anatomy && anatomy.externalExchanges) || []).filter(function (ex) {
            return (ex.connectedModuleIds || []).indexOf(mod.id) >= 0;
        });
        if (modExchanges.length) {
            inspectorBody.append(mkEl('h5', '', 'External Boundaries (' + modExchanges.length + ')'));
            modExchanges.forEach(function (ex) {
                const ps = M.protocolStyle(ex.transport, dark);
                const dirGlyph = ex.direction === 'inbound' ? '↘ In: ' : (ex.direction === 'outbound' ? '↗ Out: ' : '⇄ Bi: ');
                const btn = mkButton(dirGlyph + ex.peerName + (ex.dataFormat ? ' [' + ex.dataFormat + ']' : ''), function () {
                    selection = { kind: 'externalExchange', id: ex.id, item: ex };
                    if (sceneApi) {
                        sceneApi.setSelection(selection);
                        sceneApi.focusExternalExchange(ex.id);
                    }
                    renderInspector();
                }, 'arch-link');
                btn.style.borderLeft = '3px solid ' + ps.color;
                btn.style.paddingLeft = '6px';
                inspectorBody.append(btn);
            });
        }

        // Membrane Protocols (grouped by incoming / outgoing channels)
        const vessels = visibleIdx.vesselsByModule.get(mod.id) || [];
        const chMap = M.anatomyChannelMap(visibleModel);
        if (vessels.length) {
            inspectorBody.append(mkEl('h5', '', 'Membrane Protocols (' + vessels.length + ')'));
            vessels.forEach(function (v) {
                const ch = M.resolveVesselChannel(v, visibleModel, chMap);
                const ps = M.protocolStyle(ch && ch.primaryProtocol, dark);
                const isOut = v.sourceModuleId === mod.id;
                const otherId = isOut ? v.targetModuleId : v.sourceModuleId;
                const other = visibleIdx.modulesById.get(otherId);
                const arrow = (ch && ch.isBidirectional) ? ' ⇄ ' : (isOut ? ' → ' : ' ← ');
                const confTag = v.confidence === 'inferred' ? ' [inferred]' : '';
                const b = mkButton(ps.label + arrow + (other ? other.name : otherId) + ' (' + (v.distinctLineCount || 1) + 'L)' + confTag, function () {
                    selection = { kind: 'vessel', id: v.id, item: v };
                    if (sceneApi) sceneApi.setSelection(selection);
                    renderInspector();
                }, 'arch-link');
                b.style.borderLeft = '3px solid ' + ps.color;
                b.style.paddingLeft = '6px';
                inspectorBody.append(b);
            });
        }

        // Vital Flows passing through this organ
        const modFlows = ((anatomy && anatomy.vitalFlows) || []).filter(function (fl) {
            return (fl.involvedModuleIds || []).indexOf(mod.id) >= 0;
        });
        if (modFlows.length) {
            inspectorBody.append(mkEl('h5', '', 'Vital Flows Through Organ (' + modFlows.length + ')'));
            modFlows.forEach(function (fl) {
                const isCur = activeFlowId === fl.id;
                const btn = mkButton((isCur ? '● ' : '▸ ') + (fl.title || fl.entryPointName || fl.id), function () {
                    activeFlowId = isCur ? 'all' : fl.id;
                    stimulatedTargetId = null;
                    clearStimBtn.hidden = true;
                    flowSelect.value = activeFlowId;
                    if (sceneApi) sceneApi.setVitalFlow(activeFlowId, null, vitalFlowPlaying);
                    renderInspector();
                }, 'arch-link' + (isCur ? ' is-active-flow' : ''));
                inspectorBody.append(btn);
            });
        }

        // Entry ports
        const eps = mod.entryPoints || [];
        if (eps.length) {
            inspectorBody.append(mkEl('h5', '', 'Entry Receptors (' + eps.length + ')'));
            eps.forEach(function (ep) {
                const b = mkButton('◎ ' + ep.name + ' (' + ep.kind + ') — ' + ep.filePath + ':' + ep.line, function () {
                    openSource(ep.filePath, ep.line, undefined, snapId);
                }, 'arch-link');
                inspectorBody.append(b);
            });
        }

        // Nested file cells & grouped function organelles
        if (files.length) {
            inspectorBody.append(mkEl('h5', '', 'Cells (Files · ' + files.length + ')'));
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

        if (fns.length) {
            inspectorBody.append(mkEl('h5', '', 'Function Organelles (' + fns.length + ')'));
            /** @type {Map<string, any[]>} */
            const byType = new Map();
            fns.slice(0, 48).forEach(function (fn) {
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
                        openSource(fn.filePath, line || 1, fn.sourceLocation && fn.sourceLocation.endLine, snapId);
                    }, 'arch-btn organism-btn-xs');
                    row.append(selBtn, openBtn);
                    inspectorBody.append(row);
                });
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
        head.append(mkEl('span', 'organism-kind-pill', 'Living Cell · ' + (file.language || 'source')));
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
        inspectorBody.append(factRow('Precision', file.precision === 'filesAndFunctions' ? 'Files + functions' : 'Files only'));
        inspectorBody.append(factRow('Lines of code', String(file.loc || 0)));
        inspectorBody.append(mkButton('Open Source File', function () {
            openSource(file.filePath, (file.sourceLocation && file.sourceLocation.line) || 1, file.sourceLocation && file.sourceLocation.endLine, snapId);
        }, 'arch-btn organism-primary-btn'));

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

        const deps = (visibleModel && visibleModel.fileDependencies || []).filter(function (d) {
            return d.sourceFileId === file.id || d.targetFileId === file.id;
        });
        if (deps.length) {
            inspectorBody.append(mkEl('h5', '', 'Inter-Cellular Exchange (' + deps.length + ')'));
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
        inspectorBody.append(mkEl('span', 'organism-kind-pill', 'Membrane Receptor · ' + (ep.kind || 'entry')));
        inspectorBody.append(mkEl('h4', '', ep.name || 'Entry receptor'));
        inspectorBody.append(mkEl('div', 'arch-path', (ep.filePath || '') + (ep.line ? ':' + ep.line : '')));
        const row = mkEl('div', 'organism-action-row');
        if (ep.moduleId) {
            row.append(mkButton('⚡ Stimulate Signal', function () {
                stimulateTarget(ep.moduleId);
            }, 'arch-btn organism-primary-btn'));
        }
        row.append(mkButton('Open Source at Line ' + (ep.line || 1), function () {
            openSource(ep.filePath, ep.line || 1, undefined, snapId);
        }, 'arch-btn'));
        inspectorBody.append(row);
    }

    /**
     * Rich Vessel / Protocol Channel inspector.
     * @param {any} vessel
     * @param {'vessel'|'fileDependency'} kind
     * @param {string|null} snapId
     */
    function renderVesselInspector(vessel, kind, snapId) {
        if (!vessel || !visibleIdx) return;
        const dark = isDark();
        const isInf = vessel.confidence === 'inferred';
        const ch = kind === 'vessel' ? M.resolveVesselChannel(vessel, visibleModel) : null;
        const ps = ch ? M.protocolStyle(ch.primaryProtocol, dark) : null;

        const pills = mkEl('div', 'organism-pill-row');
        if (ps) {
            const pBadge = mkEl('span', 'organism-kind-pill', ps.symbol + ' ' + ps.label);
            pBadge.style.borderColor = ps.color;
            pBadge.style.color = ps.color;
            pills.append(pBadge);
        }
        pills.append(mkEl('span', 'organism-kind-pill ' + (isInf ? 'is-inferred' : 'is-confirmed'),
            isInf ? 'Inferred type ref' : 'Confirmed import'));
        if (ch && ch.isBidirectional) {
            pills.append(mkEl('span', 'organism-kind-pill', '⇄ Bidirectional'));
        }
        inspectorBody.append(pills);

        if (kind === 'vessel') {
            const src = visibleIdx.modulesById.get(vessel.sourceModuleId);
            const dst = visibleIdx.modulesById.get(vessel.targetModuleId);
            const arrow = (ch && ch.isBidirectional) ? ' ⇄ ' : ' → ';
            inspectorBody.append(mkEl('h4', '', (src ? src.name : vessel.sourceModuleId) + arrow + (dst ? dst.name : vessel.targetModuleId)));
            if (ps) inspectorBody.append(factRow('Physiological vessel', ps.anatomyName));
            if (ch && ch.physiologicalSystem) {
                inspectorBody.append(factRow('System', M.systemPalette(ch.physiologicalSystem, dark).label));
            }
            if (ch && ch.payloadLabel) inspectorBody.append(factRow('Payload / Signal', ch.payloadLabel));
            if (ch && ch.signalCount) inspectorBody.append(factRow('Signals detected', String(ch.signalCount)));
            if (ch && ch.detectedProtocols && ch.detectedProtocols.length > 1) {
                inspectorBody.append(factRow('All protocols', ch.detectedProtocols.map(function (p) {
                    return M.protocolStyle(p, dark).label;
                }).join(', ')));
            }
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

    flowSelect.addEventListener('change', function () {
        activeFlowId = flowSelect.value || 'all';
        stimulatedTargetId = null;
        clearStimBtn.hidden = true;
        if (sceneApi) {
            sceneApi.setVitalFlow(activeFlowId, null, vitalFlowPlaying);
            if (activeFlowId !== 'all' && visibleModel && visibleModel.anatomy) {
                const fl = (visibleModel.anatomy.vitalFlows || []).find(function (f) { return f.id === activeFlowId; });
                if (fl && fl.entryModuleId) sceneApi.focusModule(fl.entryModuleId);
            }
        }
        renderInspector();
    });

    snapSelect.addEventListener('change', function () {
        const val = snapSelect.value;
        if (!val) return;
        if (val.indexOf('snap:') === 0) {
            A.post('organismSelectSnapshot', { snapshotId: val.slice(5) });
        } else if (val.indexOf('commit:') === 0) {
            A.post('organismBuild', { mode: 'commit', gitRevision: val.slice(7), includeTestsAndDocs: includeTestsAndDocs });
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
        stimulatedTargetId = null;
        activeFlowId = 'all';
        lastVitalStep = null;
        renderedModelKey = '';
        restoredCameraSnapshotId = '';
        renderedTimelineKey = '';
        evaluatedPlayback = null;
        evaluatedComparison = null;
        playbackMs = 0;
        playbackDurationMs = 0;
        clearStimBtn.hidden = true;
        if (cameraDebounceTimer) {
            window.clearTimeout(cameraDebounceTimer);
            cameraDebounceTimer = 0;
        }
        if (sceneApi) {
            sceneApi.setSelection(null);
            sceneApi.setPlaybackState(null, null);
            sceneApi.setVitalFlow('all', null, vitalFlowPlaying);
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

        // Automatically trigger an initial live organism build once when opening Organism for a root.
        if (!payload.organismState && !autoBuildRequestedRoots.has(rootKey)) {
            autoBuildRequestedRoots.add(rootKey);
            A.post('organismBuild', { mode: 'live', includeTestsAndDocs: includeTestsAndDocs });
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
        renderInspector();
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
