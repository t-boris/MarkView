// Code Organism view: the top bar (source version, atlas layers, vital flows, utilities).
// Creates window.MVOrganismView, which the other markview-organism-view files share.
(function (M, S, A) {
    'use strict';

    if (!A || !A.ready || !M || !S) return;
    const root = document.getElementById('arch-organism');
    const main = root && root.parentElement;
    if (!root || !main) return;

    /** @type {any} Functions and state the organism view files share. */
    const V = { root: root, main: main };
    window['MVOrganismView'] = V;

    V.mkButton = mkButton;
    V.mkEl = mkEl;
    V.isDark = isDark;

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
    V.topBar = mkEl('div', 'organism-toolbar');
    V.topBar.setAttribute('role', 'toolbar');
    V.topBar.setAttribute('aria-label', 'Code Organism controls');

    // Live Source & Revision / Branch / Compare group (DEC-014, DEC-020)
    const liveGroup = mkEl('div', 'organism-group organism-live-group');
    V.sourcePill = mkEl('span', 'organism-source-pill is-live');
    const sourceDot = mkEl('i', 'organism-live-dot');
    V.revisionSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-rev-select'));
    V.revisionSelect.id = 'organism-revision-select';
    V.revisionSelect.setAttribute('aria-label', 'Source version: Live Local Code, Git branch, or commit');
    V.revisionSelect.dataset.organismControl = 'revision-select';
    V.sourcePill.append(sourceDot, V.revisionSelect);

    V.compareRevSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-cmp-select'));
    V.compareRevSelect.id = 'organism-compare-rev-select';
    V.compareRevSelect.setAttribute('aria-label', 'Compare current architecture against another branch, PR, or commit');
    V.compareRevSelect.dataset.organismControl = 'compare-revision-select';

    /** @param {boolean} nextIncludeTestsAndDocs */
    function rebuildActiveSource(nextIncludeTestsAndDocs) {
        const st = V.currentState() || {};
        const isLive = V.isCurrentlyLive(st);
        if (V.ownRevisionDiff(st)) {
            compareActiveRevisions(st, isLive, nextIncludeTestsAndDocs);
            return;
        }
        A.post('organismBuild', buildRequest(st, isLive, nextIncludeTestsAndDocs));
    }

    function shownGitRevision(st) {
        return st.activeGitRef || (st.model && st.model.gitRevision);
    }

    function compareActiveRevisions(st, isLive, includeTestsAndDocs) {
        const baseRef = V.selectedCompareBaseRef || st.revisionDiff.baseLabel || st.revisionDiff.baseRevision;
        const targetRef = isLive ? 'live' : (shownGitRevision(st) || 'live');
        A.post('organismCompareRevisions', {
            baseRevision: baseRef,
            targetRevision: targetRef,
            includeTestsAndDocs: includeTestsAndDocs
        });
    }

    function buildRequest(st, isLive, includeTestsAndDocs) {
        /** @type {Record<string, any>} */
        const req = { includeTestsAndDocs: includeTestsAndDocs };
        if (isLive) {
            req.mode = 'live';
        } else {
            req.mode = 'commit';
            const rev = shownGitRevision(st);
            if (rev) req.gitRevision = rev;
        }
        return req;
    }

    V.refreshBtn = mkButton('↻', function () {
        rebuildActiveSource(V.includeTestsAndDocs);
    }, 'arch-btn organism-icon-btn', 'Refresh organism from current source or comparison');

    V.testsDocsBtn = mkButton('Tests / Docs', function () {
        V.includeTestsAndDocs = !V.includeTestsAndDocs;
        V.testsDocsBtn.setAttribute('aria-pressed', String(V.includeTestsAndDocs));
        V.testsDocsBtn.classList.toggle('on', V.includeTestsAndDocs);
        rebuildActiveSource(V.includeTestsAndDocs);
    }, 'arch-btn organism-chip-btn', 'Include or exclude test suites, docs, and fixtures (excluded by default)');
    V.testsDocsBtn.setAttribute('aria-pressed', 'false');

    liveGroup.append(V.sourcePill, V.compareRevSelect, V.refreshBtn, V.testsDocsBtn);

    // Architecture Layer multi-select filter strip (DEC-016, DEC-022)
    // "All" means all 8 layers are enabled; click any layer to toggle it on/off,
    // double-click (or Alt/right-click) any layer to isolate ONLY that layer and zoom to it.
    const atlasStrip = mkEl('div', 'organism-atlas-strip');
    atlasStrip.setAttribute('role', 'group');
    atlasStrip.setAttribute('aria-label', 'Architecture layer filters');
    /** @type {Map<string, HTMLButtonElement>} */
    V.atlasButtons = new Map();
    (M.ATLAS_LAYERS || []).forEach(function (layerDef) {
        const tip = layerDef.id === 'all'
            ? 'Enable all architecture layers and zoom to full system'
            : ('Click to toggle ' + layerDef.label + ' on/off · Double-click (or Alt/right-click) for ONLY ' + layerDef.label);
        const btn = /** @type {HTMLButtonElement} */ (document.createElement('button'));
        btn.type = 'button';
        btn.className = 'organism-atlas-btn on';
        btn.title = tip;
        btn.dataset.organismLayer = layerDef.id;
        btn.setAttribute('aria-pressed', 'true');
        const initCol = isDark() ? layerDef.colorDark : layerDef.colorLight;
        btn.style.setProperty('--layer-color', initCol);
        const dot = mkEl('i', 'organism-swatch');
        dot.style.background = initCol;
        btn.append(dot, document.createTextNode(layerDef.label));
        /** @type {string|null} */ let soloBeforeFirstClick = null;
        btn.addEventListener('click', function (ev) {
            if (layerDef.id === 'all') {
                V.setAllLayersEnabled(true);
            } else if (ev.altKey || ev.metaKey) {
                V.soloAtlasLayer(layerDef.id, { toggleBackToAll: true });
            } else if (ev.detail >= 2) {
                // Second click of a double-click: let dblclick handler apply clean Solo without flicker.
                return;
            } else {
                soloBeforeFirstClick = V.soloLayerId();
                V.toggleAtlasLayer(layerDef.id);
            }
        });
        if (layerDef.id !== 'all') {
            btn.addEventListener('dblclick', function (ev) {
                ev.preventDefault();
                if (soloBeforeFirstClick === layerDef.id) {
                    V.setAllLayersEnabled(true);
                } else {
                    V.soloAtlasLayer(layerDef.id, { toggleBackToAll: false });
                }
                soloBeforeFirstClick = null;
            });
            btn.addEventListener('contextmenu', function (ev) {
                ev.preventDefault();
                V.soloAtlasLayer(layerDef.id, { toggleBackToAll: true });
            });
        }
        V.atlasButtons.set(layerDef.id, btn);
        atlasStrip.append(btn);
    });

    // Live Flows control group
    const flowGroup = mkEl('div', 'organism-group organism-flow-group');
    V.flowSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-flow-select'));
    V.flowSelect.id = 'organism-flow-select';
    V.flowSelect.setAttribute('aria-label', 'Live execution flow');

    V.flowPlayBtn = mkButton('Pause', function () {
        V.vitalFlowPlaying = !V.vitalFlowPlaying;
        V.flowPlayBtn.textContent = V.vitalFlowPlaying ? 'Pause' : 'Play';
        V.flowPlayBtn.classList.toggle('on', V.vitalFlowPlaying);
        V.flowPlayBtn.setAttribute('aria-pressed', String(V.vitalFlowPlaying));
        if (V.sceneApi) V.sceneApi.setVitalFlow(V.activeFlowId, V.stimulatedTargetId, V.vitalFlowPlaying);
    }, 'arch-btn on', 'Play or pause continuous live signal animation');
    V.flowPlayBtn.setAttribute('aria-pressed', 'true');

    V.clearStimBtn = mkButton('✕ Clear Trace', function () {
        V.clearStimulation();
    }, 'arch-btn organism-stim-clear', 'Stop interactive signal trace and resume normal flow');
    V.clearStimBtn.hidden = true;

    flowGroup.append(V.flowSelect, V.flowPlayBtn, V.clearStimBtn);

    // Right utility group
    const viewGroup = mkEl('div', 'organism-group organism-group-right');
    V.staticImportsBtn = mkButton('Imports', function () {
        V.setShowStaticImports(!V.showStaticImports);
    }, 'arch-btn on', 'Show or hide static compile-time import lines (hide to focus exclusively on runtime calls, HTTP, gRPC, Bridge, IPC & SQL channels)');
    V.staticImportsBtn.setAttribute('aria-pressed', 'true');
    V.staticImportsBtn.dataset.organismControl = 'static-imports';

    V.backboneBtn = mkButton('Backbone', function () {
        V.setShowBackbone(!V.showBackbone);
    }, 'arch-btn on', 'Show or hide the structural Foundation Backbone (click it in 3D to inspect anchored Foundation modules)');
    V.backboneBtn.setAttribute('aria-pressed', 'true');
    V.backboneBtn.dataset.organismControl = 'backbone-toggle';

    const labelsBtn = mkButton('Labels', function () {
        V.labelsVisible = !V.labelsVisible;
        labelsBtn.setAttribute('aria-pressed', String(V.labelsVisible));
        labelsBtn.classList.toggle('on', V.labelsVisible);
        if (V.sceneApi) V.sceneApi.setLabelsVisible(V.labelsVisible);
    }, 'arch-btn on', 'Show or hide 3D floating labels (names and source stay available via click selection)');
    labelsBtn.setAttribute('aria-pressed', 'true');
    labelsBtn.dataset.organismControl = 'labels';

    V.secondaryToggleBtn = mkButton('Traces / Snapshots ▾', function () {
        V.secondaryBarUserOpen = !V.secondaryBarOpen;
        V.syncSecondaryBarVisibility();
    }, 'arch-btn', 'Show or hide Git snapshots and OpenTelemetry trace comparison controls');
    V.secondaryToggleBtn.setAttribute('aria-expanded', 'false');

    V.inspectorToggleBtn = mkButton('Inspector', function () {
        V.setInspectorCollapsed(!V.inspectorCollapsed);
    }, 'arch-btn on', 'Show or hide the organism inspector panel');
    V.inspectorToggleBtn.setAttribute('aria-pressed', 'true');

    viewGroup.append(V.staticImportsBtn, V.backboneBtn, labelsBtn, V.secondaryToggleBtn, V.inspectorToggleBtn);
    V.topBar.append(liveGroup, atlasStrip, flowGroup, viewGroup);

    // 2. Collapsible Secondary Bar: "Traces & Snapshots" (hidden by default in Live Local Mode!)
    V.secondaryBar = mkEl('div', 'organism-secondary-bar');
    V.secondaryBar.setAttribute('aria-label', 'Snapshots and OpenTelemetry traces');
    V.secondaryBar.hidden = true;

    V.returnLiveBtn = mkButton('● Return to Live Local Code', function () {
        A.post('organismSelectRecording', {});
        A.post('organismBuild', { mode: 'live', includeTestsAndDocs: V.includeTestsAndDocs });
    }, 'arch-btn organism-primary-btn', 'Return to direct live local production files');

    const snapGroup = mkEl('div', 'organism-group');
    const snapLabel = /** @type {HTMLLabelElement} */ (mkEl('label', 'organism-field-label', 'Snapshot'));
    snapLabel.htmlFor = 'organism-snapshot-select';
    V.snapSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select'));
    V.snapSelect.id = 'organism-snapshot-select';
    V.snapSelect.setAttribute('aria-label', 'Source snapshot or Git commit');
    V.buildBtn = mkButton('Build', function () {
        const val = V.snapSelect.value;
        if (val && val.indexOf('commit:') === 0) {
            A.post('organismBuild', { mode: 'commit', gitRevision: val.slice(7), includeTestsAndDocs: V.includeTestsAndDocs });
        } else {
            A.post('organismBuild', { mode: 'live', includeTestsAndDocs: V.includeTestsAndDocs });
        }
    }, 'arch-btn', 'Build or refresh the organism for the selected revision');
    V.captureLocalBtn = mkButton('Capture Local Snapshot', function () {
        A.post('organismCaptureLocal', {});
    }, 'arch-btn', 'Capture exact local working-tree edits (including untracked files) as a distinct snapshot');
    snapGroup.append(V.returnLiveBtn, snapLabel, V.snapSelect, V.buildBtn, V.captureLocalBtn);

    const traceGroup = mkEl('div', 'organism-group');
    V.importTraceBtn = mkButton('Import Trace…', function () {
        A.post('organismImportTrace', {});
    }, 'arch-btn', 'Import an OpenTelemetry JSON trace recording for this snapshot');
    const recLabel = /** @type {HTMLLabelElement} */ (mkEl('label', 'organism-field-label', 'Trace'));
    recLabel.htmlFor = 'organism-recording-select';
    V.recSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select'));
    V.recSelect.id = 'organism-recording-select';
    V.recSelect.setAttribute('aria-label', 'Recorded execution trace');

    const cmpLabel = /** @type {HTMLLabelElement} */ (mkEl('label', 'organism-field-label', 'Compare'));
    cmpLabel.htmlFor = 'organism-compare-select';
    V.cmpSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select'));
    V.cmpSelect.id = 'organism-compare-select';
    V.cmpSelect.setAttribute('aria-label', 'Compare with second trace on the same snapshot');

    V.deleteRecBtn = mkButton('Delete Trace', function () {
        const st = V.currentState();
        const activeId = st && st.activeRecording && st.activeRecording.recordingId;
        if (activeId) A.post('organismDeleteRecording', { recordingId: activeId });
    }, 'arch-btn organism-btn-danger', 'Delete the currently selected trace recording');
    V.deleteRecBtn.hidden = true;

    V.mappingsBtn = mkButton('Mappings…', function () {
        V.inspectorMode = V.inspectorMode === 'mappings' ? 'inspect' : 'mappings';
        if (V.inspectorCollapsed && V.inspectorMode === 'mappings') V.setInspectorCollapsed(false);
        V.syncInspectorHeader();
        V.renderInspector();
    }, 'arch-btn', 'Edit project trace-to-source mapping rules');
    V.mappingsBtn.setAttribute('aria-pressed', 'false');

    traceGroup.append(V.importTraceBtn, recLabel, V.recSelect, cmpLabel, V.cmpSelect, V.deleteRecBtn, V.mappingsBtn);
    V.secondaryBar.append(snapGroup, traceGroup);

    // 3. Compact Meta / Precision / Folder-scope Strip
    V.metaBar = mkEl('div', 'organism-metabar');
    V.folderBanner = mkEl('div', 'organism-folder-banner');
    V.folderBanner.hidden = true;
    V.precisionStrip = mkEl('div', 'organism-precision-strip');
    V.precisionStrip.setAttribute('aria-label', 'Language analysis precision');
    V.statusPill = mkEl('div', 'organism-status');
    V.statusPill.setAttribute('role', 'status');
    V.statusPill.setAttribute('role', 'status');
    V.statusPill.setAttribute('aria-live', 'polite');
    V.metaBar.append(V.folderBanner, V.precisionStrip, V.statusPill);
})(window['MVOrganism'], window['MVOrganismScene'], window['MVArchitecture']);
