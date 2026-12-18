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

    // Live Source & Revision / Branch / Compare group (DEC-014, DEC-020)
    const liveGroup = mkEl('div', 'organism-group organism-live-group');
    const sourcePill = mkEl('span', 'organism-source-pill is-live');
    const sourceDot = mkEl('i', 'organism-live-dot');
    const revisionSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-rev-select'));
    revisionSelect.id = 'organism-revision-select';
    revisionSelect.setAttribute('aria-label', 'Source version: Live Local Code, Git branch, or commit');
    revisionSelect.dataset.organismControl = 'revision-select';
    sourcePill.append(sourceDot, revisionSelect);

    const compareRevSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-cmp-select'));
    compareRevSelect.id = 'organism-compare-rev-select';
    compareRevSelect.setAttribute('aria-label', 'Compare current architecture against another branch, PR, or commit');
    compareRevSelect.dataset.organismControl = 'compare-revision-select';

    /** @param {boolean} nextIncludeTestsAndDocs */
    function rebuildActiveSource(nextIncludeTestsAndDocs) {
        const st = currentState() || {};
        const isLive = isCurrentlyLive(st);
        if (st.revisionDiff) {
            const baseRef = selectedCompareBaseRef || st.revisionDiff.baseLabel || st.revisionDiff.baseRevision;
            const targetRef = isLive ? 'live' : (st.activeGitRef || (st.model && st.model.gitRevision) || 'live');
            A.post('organismCompareRevisions', {
                baseRevision: baseRef,
                targetRevision: targetRef,
                includeTestsAndDocs: nextIncludeTestsAndDocs
            });
            return;
        }
        /** @type {Record<string, any>} */
        const req = { includeTestsAndDocs: nextIncludeTestsAndDocs };
        if (isLive) {
            req.mode = 'live';
        } else {
            req.mode = 'commit';
            const rev = st.activeGitRef || (st.model && st.model.gitRevision);
            if (rev) req.gitRevision = rev;
        }
        A.post('organismBuild', req);
    }

    const refreshBtn = mkButton('↻', function () {
        rebuildActiveSource(includeTestsAndDocs);
    }, 'arch-btn organism-icon-btn', 'Refresh organism from current source or comparison');

    const testsDocsBtn = mkButton('Tests / Docs', function () {
        includeTestsAndDocs = !includeTestsAndDocs;
        testsDocsBtn.setAttribute('aria-pressed', String(includeTestsAndDocs));
        testsDocsBtn.classList.toggle('on', includeTestsAndDocs);
        rebuildActiveSource(includeTestsAndDocs);
    }, 'arch-btn organism-chip-btn', 'Include or exclude test suites, docs, and fixtures (excluded by default)');
    testsDocsBtn.setAttribute('aria-pressed', 'false');

    liveGroup.append(sourcePill, compareRevSelect, refreshBtn, testsDocsBtn);

    // Architecture Layer multi-select filter strip (DEC-016, DEC-022)
    // "All" means all 8 layers are enabled; click any layer to toggle it on/off,
    // double-click (or Alt/right-click) any layer to isolate ONLY that layer and zoom to it.
    const atlasStrip = mkEl('div', 'organism-atlas-strip');
    atlasStrip.setAttribute('role', 'group');
    atlasStrip.setAttribute('aria-label', 'Architecture layer filters');
    /** @type {Map<string, HTMLButtonElement>} */
    const atlasButtons = new Map();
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
                setAllLayersEnabled(true);
            } else if (ev.altKey || ev.metaKey) {
                soloAtlasLayer(layerDef.id, { toggleBackToAll: true });
            } else if (ev.detail >= 2) {
                // Second click of a double-click: let dblclick handler apply clean Solo without flicker.
                return;
            } else {
                soloBeforeFirstClick = soloLayerId();
                toggleAtlasLayer(layerDef.id);
            }
        });
        if (layerDef.id !== 'all') {
            btn.addEventListener('dblclick', function (ev) {
                ev.preventDefault();
                if (soloBeforeFirstClick === layerDef.id) {
                    setAllLayersEnabled(true);
                } else {
                    soloAtlasLayer(layerDef.id, { toggleBackToAll: false });
                }
                soloBeforeFirstClick = null;
            });
            btn.addEventListener('contextmenu', function (ev) {
                ev.preventDefault();
                soloAtlasLayer(layerDef.id, { toggleBackToAll: true });
            });
        }
        atlasButtons.set(layerDef.id, btn);
        atlasStrip.append(btn);
    });

    // Live Flows control group
    const flowGroup = mkEl('div', 'organism-group organism-flow-group');
    const flowSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-flow-select'));
    flowSelect.id = 'organism-flow-select';
    flowSelect.setAttribute('aria-label', 'Live execution flow');

    const flowPlayBtn = mkButton('Pause', function () {
        vitalFlowPlaying = !vitalFlowPlaying;
        flowPlayBtn.textContent = vitalFlowPlaying ? 'Pause' : 'Play';
        flowPlayBtn.classList.toggle('on', vitalFlowPlaying);
        flowPlayBtn.setAttribute('aria-pressed', String(vitalFlowPlaying));
        if (sceneApi) sceneApi.setVitalFlow(activeFlowId, stimulatedTargetId, vitalFlowPlaying);
    }, 'arch-btn on', 'Play or pause continuous live signal animation');
    flowPlayBtn.setAttribute('aria-pressed', 'true');

    const clearStimBtn = mkButton('✕ Clear Trace', function () {
        clearStimulation();
    }, 'arch-btn organism-stim-clear', 'Stop interactive signal trace and resume normal flow');
    clearStimBtn.hidden = true;

    flowGroup.append(flowSelect, flowPlayBtn, clearStimBtn);

    // Right utility group
    const viewGroup = mkEl('div', 'organism-group organism-group-right');
    const staticImportsBtn = mkButton('Imports', function () {
        setShowStaticImports(!showStaticImports);
    }, 'arch-btn on', 'Show or hide static compile-time import lines (hide to focus exclusively on runtime calls, HTTP, gRPC, Bridge, IPC & SQL channels)');
    staticImportsBtn.setAttribute('aria-pressed', 'true');
    staticImportsBtn.dataset.organismControl = 'static-imports';

    const backboneBtn = mkButton('Backbone', function () {
        setShowBackbone(!showBackbone);
    }, 'arch-btn on', 'Show or hide the structural Foundation Backbone (click it in 3D to inspect anchored Foundation modules)');
    backboneBtn.setAttribute('aria-pressed', 'true');
    backboneBtn.dataset.organismControl = 'backbone-toggle';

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

    viewGroup.append(staticImportsBtn, backboneBtn, labelsBtn, secondaryToggleBtn, inspectorToggleBtn);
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
    statusPill.setAttribute('role', 'status');
    statusPill.setAttribute('aria-live', 'polite');
    metaBar.append(folderBanner, precisionStrip, statusPill);

    // 3b. Focus bar: how the organism is arranged, the Active set, and signal tracing.
    const focusBar = mkEl('div', 'organism-focusbar');
    focusBar.setAttribute('role', 'toolbar');
    focusBar.setAttribute('aria-label', 'Arrangement, Active elements and signal tracing');

    const arrangeGroup = mkEl('div', 'organism-focus-group');
    arrangeGroup.append(mkEl('span', 'organism-focus-label', 'Arrange by'));
    const arrangeSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-arrange-select'));
    arrangeSelect.setAttribute('aria-label', 'Arrange modules by');
    arrangeSelect.dataset.organismControl = 'arrange-mode';
    (M.ARRANGE_MODES || []).forEach(function (/** @type {any} */ mode) {
        const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        opt.value = mode.id;
        opt.textContent = mode.label;
        opt.title = mode.title;
        arrangeSelect.append(opt);
    });
    const regionsBtn = mkButton('Groups', function () {
        regionsVisible = !regionsVisible;
        if (sceneApi) sceneApi.setRegionsVisible(regionsVisible);
        syncFocusBar();
    }, 'arch-btn on', 'Toggle organ shells and group names. Turn off to pick the modules underneath.');
    regionsBtn.dataset.organismControl = 'region-outlines';
    const systemsBtn = mkButton('Systems', () => {
        if (visibleModel?.anatomy) inspectMember(null, 'systemIndex', { id: 'systems' });
    }, 'arch-btn', 'Show the system index and overlays without rearranging the map');
    systemsBtn.dataset.organismControl = 'system-index';
    arrangeGroup.append(arrangeSelect, regionsBtn, systemsBtn);

    const activeGroup = mkEl('div', 'organism-focus-group');
    activeGroup.append(mkEl('span', 'organism-focus-label', 'Active'));
    const markActiveBtn = mkButton('☆ Mark', function () {
        const entry = selectionEntry();
        if (entry) toggleActive(entry);
    }, 'arch-btn', 'Mark the selected element Active, or unmark it (Shortcut: A)');
    markActiveBtn.dataset.organismControl = 'active-mark';
    const addLinkedBtn = mkButton('+ Linked', function () {
        const entry = selectionEntry();
        if (entry) addLinkedToActive(entry);
    }, 'arch-btn', 'Mark the selected element and everything directly linked to it Active');
    addLinkedBtn.dataset.organismControl = 'active-add-linked';
    const activeOnlyBtn = mkButton('Show Active only', function () {
        setActiveOnly(!activeOnly);
    }, 'arch-btn', 'Hide everything that is not marked Active');
    activeOnlyBtn.dataset.organismControl = 'active-only';
    const clearActiveBtn = mkButton('Clear', function () {
        clearActive();
    }, 'arch-btn', 'Unmark every Active element');
    clearActiveBtn.dataset.organismControl = 'active-clear';
    activeGroup.append(markActiveBtn, addLinkedBtn, activeOnlyBtn, clearActiveBtn);

    const signalGroup = mkEl('div', 'organism-focus-group organism-signal-group');
    signalGroup.append(mkEl('span', 'organism-focus-label', 'Signal'));
    const signalStartBtn = mkButton('⚡ Trace from selection', function () {
        if (signal) {
            stopSignal();
            return;
        }
        const entry = selectionEntry();
        if (entry) startSignal(entry);
    }, 'arch-btn', 'Hide everything and light up, step by step, what the selected element reaches');
    signalStartBtn.dataset.organismControl = 'signal-start';
    const signalDirSelect = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-signal-dir'));
    signalDirSelect.setAttribute('aria-label', 'Signal direction');
    signalDirSelect.dataset.organismControl = 'signal-direction';
    [['downstream', 'What it reaches'], ['upstream', 'What reaches it']].forEach(function (pair) {
        const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        opt.value = pair[0];
        opt.textContent = pair[1];
        signalDirSelect.append(opt);
    });
    const signalKindsWrap = mkEl('div', 'organism-signal-kinds');
    signalKindsWrap.setAttribute('role', 'group');
    signalKindsWrap.setAttribute('aria-label', 'Kinds of links the signal travels');
    const signalPrevBtn = mkButton('◀', function () {
        if (signal) setSignalStep(signal.step - 1);
    }, 'arch-btn organism-icon-btn', 'Previous step (Shortcut: [)');
    signalPrevBtn.setAttribute('aria-label', 'Previous signal step');
    signalPrevBtn.dataset.organismControl = 'signal-prev';
    const signalStepLabel = mkEl('span', 'organism-signal-step', '');
    signalStepLabel.setAttribute('aria-live', 'polite');
    const signalNextBtn = mkButton('▶', function () {
        if (signal) setSignalStep(signal.step + 1);
    }, 'arch-btn organism-icon-btn', 'Next step (Shortcut: ])');
    signalNextBtn.setAttribute('aria-label', 'Next signal step');
    signalNextBtn.dataset.organismControl = 'signal-next';
    const signalPlayBtn = mkButton('Play', function () {
        toggleSignalPlay();
    }, 'arch-btn', 'Advance one step at a time by itself');
    signalPlayBtn.dataset.organismControl = 'signal-play';
    signalGroup.append(signalStartBtn, signalDirSelect, signalKindsWrap, signalPrevBtn, signalStepLabel, signalNextBtn, signalPlayBtn);

    focusBar.append(arrangeGroup, activeGroup, signalGroup);

    // 4. Main Split Workspace: 3D Living Biological Stage + Resizable Inspector Drawer
    const workspace = mkEl('div', 'organism-workspace');
    const stageWrap = mkEl('div', 'organism-stage-wrap');
    const callBoundary = mkEl('div', 'organism-call-boundary');
    callBoundary.hidden = true;
    const canvasHost = mkEl('div', 'organism-canvas-host');

    // Floating System Profile Card (top-left glass overlay, collapsible)
    const identityCard = mkEl('section', 'organism-identity-card');
    identityCard.setAttribute('aria-label', 'System profile');
    identityCard.hidden = true;

    const idHeader = mkEl('div', 'organism-id-header');
    const idTitleWrap = mkEl('div', 'organism-id-title-wrap');
    const idArchetype = mkEl('div', 'organism-id-archetype', 'Code Organism');
    const idComplexity = mkEl('span', 'organism-complexity-badge', '');
    idTitleWrap.append(idArchetype, idComplexity);
    const idCollapseBtn = mkButton('−', function () {
        identityCollapsed = !identityCollapsed;
        idCollapseBtn.textContent = identityCollapsed ? '+' : '−';
        idCollapseBtn.title = identityCollapsed ? 'Expand system profile' : 'Collapse system profile';
        idBody.hidden = identityCollapsed;
        identityCard.classList.toggle('is-collapsed', identityCollapsed);
    }, 'arch-btn organism-btn-xs organism-id-collapse', 'Collapse system profile');
    idHeader.append(idTitleWrap, idCollapseBtn);

    const idBody = mkEl('div', 'organism-id-body');
    const idSummary = mkEl('p', 'organism-id-summary', '');
    const idCompBar = mkEl('div', 'organism-comp-bar');
    const idCompLabels = mkEl('div', 'organism-comp-labels');
    const idBoundaries = mkEl('div', 'organism-id-boundaries');
    const idProtocols = mkEl('div', 'organism-id-protocols');
    const idExcluded = mkEl('div', 'organism-id-excluded');
    idExcluded.hidden = true;

    // Live 1-line Active Signal Ticker
    const idTicker = mkEl('div', 'organism-vital-ticker');
    const idTickerDot = mkEl('i', 'organism-ticker-dot');
    const idTickerText = mkEl('span', 'organism-ticker-text', 'Live signal flow active');
    const idTickerJump = mkButton('Source ↗', function () {
        if (lastVitalStep && lastVitalStep.sourcePath) {
            openSource(lastVitalStep.sourcePath, lastVitalStep.line || 1);
        }
    }, 'arch-btn organism-btn-xs organism-ticker-btn', 'Open source line for active signal');
    idTickerJump.hidden = true;
    idTicker.append(idTickerDot, idTickerText, idTickerJump);

    idBody.append(idSummary, idCompBar, idCompLabels, idBoundaries, idProtocols, idExcluded, idTicker);
    identityCard.append(idHeader, idBody);

    // Floating Inside Drill-Down & Breadcrumbs Banner (top-right of stage, DEC-017, DEC-021)
    const insideBanner = mkEl('div', 'organism-inside-banner');
    insideBanner.setAttribute('role', 'region');
    insideBanner.setAttribute('aria-label', 'Inside cell hierarchy navigation');
    insideBanner.hidden = true;
    const insideInfo = mkEl('div', 'organism-inside-info');
    const insideHeadLine = mkEl('div', 'organism-inside-headline');
    const insideTitle = mkEl('span', 'organism-inside-title', '◎ Inside');
    const insideMeta = mkEl('span', 'organism-inside-meta', '');
    insideHeadLine.append(insideTitle, insideMeta);
    const insideBreadcrumbs = mkEl('nav', 'organism-breadcrumbs');
    insideBreadcrumbs.setAttribute('aria-label', 'Drill-down breadcrumbs');
    insideInfo.append(insideHeadLine, insideBreadcrumbs);
    const insideActions = mkEl('div', 'organism-inside-actions');
    const insideStepUpBtn = mkButton('↑ Up', function () {
        stepDrillUp();
    }, 'organism-nav-btn', 'Step one level outward in cell hierarchy (Shortcut: Backspace or Esc)');
    insideStepUpBtn.dataset.organismControl = 'drill-up';
    const soloShellToggleBtn = mkButton('◉ Shell Outline', function () {
        if (shellMode !== 'inside' || !insideModuleId) return;
        showSoloShell = !showSoloShell;
        syncShellModeUI();
        if (sceneApi && typeof sceneApi.setShellMode === 'function') {
            sceneApi.setShellMode('inside', insideModuleId, showSoloShell, currentDrillTarget());
        }
        renderInspector();
    }, 'organism-nav-btn on', 'Show or hide the outer Shell Outline with clickable Interface Ports (clicks on the translucent shell pass through to inner elements)');
    soloShellToggleBtn.setAttribute('aria-pressed', 'true');
    soloShellToggleBtn.dataset.organismControl = 'solo-shell-toggle';
    const insideRefocusBtn = mkButton('⌖ Refocus', function () {
        if (sceneApi && typeof sceneApi.focusDrillTarget === 'function') {
            sceneApi.focusDrillTarget();
        } else if (sceneApi && insideModuleId && typeof sceneApi.focusInsideModule === 'function') {
            sceneApi.focusInsideModule(insideModuleId);
        }
    }, 'organism-nav-btn', 'Re-center camera onto the current cell interior');
    const exitInsideBtn = mkButton('✕ Exit Inside', function () {
        setShellMode('shell', { fitAfterExit: true });
    }, 'organism-nav-btn organism-inside-exit', 'Return to full system view (Shortcut: I)');
    exitInsideBtn.dataset.organismControl = 'exit-inside';
    insideActions.append(insideStepUpBtn, soloShellToggleBtn, insideRefocusBtn, exitInsideBtn);
    insideBanner.append(insideInfo, insideActions);

    // Floating Revision Diff Banner (top-right of stage, shown when comparing two branches/commits, DEC-020, DEC-021)
    const diffBanner = mkEl('div', 'organism-diff-banner');
    diffBanner.setAttribute('role', 'region');
    diffBanner.setAttribute('aria-label', 'Revision comparison summary');
    diffBanner.hidden = true;
    const diffInfo = mkEl('div', 'organism-inside-info');
    const diffTitle = mkEl('span', 'organism-diff-title', '⇄ Diff');
    const diffStats = mkEl('div', 'organism-diff-pills');
    diffInfo.append(diffTitle, diffStats);
    const diffActions = mkEl('div', 'organism-inside-actions');
    const diffChangedOnlyBtn = mkButton('◉ Changes Only', function () {
        diffChangedOnly = !diffChangedOnly;
        diffChangedOnlyBtn.classList.toggle('on', diffChangedOnly);
        diffChangedOnlyBtn.setAttribute('aria-pressed', String(diffChangedOnly));
        diffChangedOnlyBtn.textContent = diffChangedOnly ? '◉ Changes Only' : '◯ Changes Only';
        const st = currentState();
        if (sceneApi && typeof sceneApi.setRevisionDiff === 'function') {
            sceneApi.setRevisionDiff((st && st.revisionDiff) || null, diffChangedOnly);
        }
        renderInspector();
    }, 'organism-nav-btn on', 'Show ONLY added (green), modified (yellow), and removed (red) modules, files, and functions');
    diffChangedOnlyBtn.setAttribute('aria-pressed', 'true');
    diffChangedOnlyBtn.dataset.organismControl = 'diff-changed-only';
    const exitDiffBtn = mkButton('✕ Exit Compare', function () {
        selectedCompareBaseRef = '';
        diffChangedOnly = true;
        diffChangedOnlyBtn.classList.add('on');
        diffChangedOnlyBtn.setAttribute('aria-pressed', 'true');
        if (selection && (selection.kind === 'removedModule' || selection.kind === 'removedFile' || selection.kind === 'removedFunction')) {
            selection = null;
            if (sceneApi) sceneApi.setSelection(null);
        }
        A.post('organismCompareRevisions', { includeTestsAndDocs: includeTestsAndDocs });
    }, 'organism-nav-btn organism-inside-exit', 'Exit revision comparison and return to normal single-version view');
    exitDiffBtn.dataset.organismControl = 'exit-diff';
    diffActions.append(diffChangedOnlyBtn, exitDiffBtn);
    diffBanner.append(diffInfo, diffActions);

    // Floating Stage Camera & Shell Navigation HUD (bottom-right: Shell/Peel/Inside + Orbit/Move + Pan + Zoom + Fit)
    const navHud = mkEl('div', 'organism-nav-hud');
    navHud.setAttribute('role', 'toolbar');
    navHud.setAttribute('aria-label', 'Shell visibility, camera pan, orbit, and zoom controls');

    const shellGroup = mkEl('div', 'organism-nav-seg');
    shellGroup.setAttribute('role', 'group');
    shellGroup.setAttribute('aria-label', 'Shell inspection mode');
    const shellModeBtn = mkButton('◯ Shell', function () {
        setShellMode('shell', { fitAfterExit: shellMode === 'inside' });
    }, 'organism-nav-btn on', 'Show full system with outer shell and translucent membranes');
    shellModeBtn.setAttribute('aria-pressed', 'true');
    shellModeBtn.dataset.organismControl = 'shell-mode';

    const peelModeBtn = mkButton('⊘ Peel', function () {
        setShellMode(shellMode === 'peel' ? 'shell' : 'peel', { fitAfterExit: shellMode === 'inside' });
    }, 'organism-nav-btn', 'Peel off outer shell and selected module membrane while keeping surrounding modules visible (Shortcut: P)');
    peelModeBtn.setAttribute('aria-pressed', 'false');
    peelModeBtn.dataset.organismControl = 'peel-mode';

    const insideModeBtn = mkButton('◎ Inside', function () {
        if (shellMode === 'inside') {
            // If a deeper child file or function is selected while inside its parent, drill into it! (DEC-022)
            if (drillLevel === 'module' && selection && selection.kind === 'file' && selection.item) {
                enterDrillLevel('file', { moduleId: selection.item.moduleId, fileId: selection.id });
            } else if ((drillLevel === 'module' || drillLevel === 'file') && selection && selection.kind === 'function' && selection.item) {
                enterDrillLevel('function', { moduleId: selection.item.moduleId, fileId: selection.item.fileId, functionId: selection.id });
            } else {
                setShellMode('shell', { fitAfterExit: true });
            }
        } else {
            setShellMode('inside', { openInspector: true });
        }
    }, 'organism-nav-btn', 'Dive deeper into selected module, file, or function — or exit Inside view (Shortcut: I or double-click)');
    insideModeBtn.setAttribute('aria-pressed', 'false');
    insideModeBtn.dataset.organismControl = 'inside-mode';
    shellGroup.append(shellModeBtn, peelModeBtn, insideModeBtn);

    const modeGroup = mkEl('div', 'organism-nav-seg');
    const orbitModeBtn = mkButton('↻ Orbit', function () {
        setInteractionMode('orbit');
    }, 'organism-nav-btn on', 'Left-drag to rotate (Right-drag or Shift/Space+drag to move)');
    orbitModeBtn.setAttribute('aria-pressed', 'true');
    orbitModeBtn.dataset.organismControl = 'orbit-mode';

    const panModeBtn = mkButton('✋ Move', function () {
        setInteractionMode('pan');
    }, 'organism-nav-btn', 'Left-drag to move/pan the diagram left, right, up, or down (Shortcut: H or hold Space)');
    panModeBtn.setAttribute('aria-pressed', 'false');
    panModeBtn.dataset.organismControl = 'pan-mode';
    modeGroup.append(orbitModeBtn, panModeBtn);

    const panPad = mkEl('div', 'organism-nav-seg');
    const panLeftBtn = mkButton('←', function () { if (sceneApi) sceneApi.panBy(-1, 0); }, 'organism-nav-btn organism-nav-icon', 'Move view left (Left Arrow)');
    const panUpBtn = mkButton('↑', function () { if (sceneApi) sceneApi.panBy(0, 1); }, 'organism-nav-btn organism-nav-icon', 'Move view up (Up Arrow)');
    const panDownBtn = mkButton('↓', function () { if (sceneApi) sceneApi.panBy(0, -1); }, 'organism-nav-btn organism-nav-icon', 'Move view down (Down Arrow)');
    const panRightBtn = mkButton('→', function () { if (sceneApi) sceneApi.panBy(1, 0); }, 'organism-nav-btn organism-nav-icon', 'Move view right (Right Arrow)');
    panPad.append(panLeftBtn, panUpBtn, panDownBtn, panRightBtn);

    const zoomGroup = mkEl('div', 'organism-nav-seg');
    const zoomOutBtn = mkButton('−', function () { if (sceneApi) sceneApi.zoomBy(1.24); }, 'organism-nav-btn organism-nav-icon', 'Zoom out');
    const zoomInBtn = mkButton('+', function () { if (sceneApi) sceneApi.zoomBy(0.8); }, 'organism-nav-btn organism-nav-icon', 'Zoom in');
    const fitAllBtn = mkButton('⌖ Fit', function () { if (sceneApi) sceneApi.fitCamera(); }, 'organism-nav-btn', 'Frame entire system or focused interior (Shortcut: F)');
    fitAllBtn.dataset.organismControl = 'fit-all';
    zoomGroup.append(zoomOutBtn, zoomInBtn, fitAllBtn);

    navHud.append(shellGroup, modeGroup, panPad, zoomGroup);

    const emptyOverlay = mkEl('div', 'organism-empty');
    emptyOverlay.hidden = true;
    const legendBar = mkEl('div', 'organism-legend');
    legendBar.setAttribute('aria-label', 'Architecture layers and protocols legend');
    // Says what limits the view (signal, search, a pinned group or Active only) and clears it.
    const focusBanner = mkEl('div', 'organism-focus-banner');
    focusBanner.setAttribute('role', 'status');
    focusBanner.setAttribute('aria-live', 'polite');
    focusBanner.hidden = true;
    const focusBannerText = mkEl('span', 'organism-focus-banner-text', '');
    const focusBannerClearBtn = mkButton('✕ Show everything', function () {
        clearCurrentFocusLayer();
    }, 'organism-nav-btn', 'Stop hiding the rest of the organism');
    focusBannerClearBtn.dataset.organismControl = 'focus-clear';
    focusBanner.append(focusBannerText, focusBannerClearBtn);
    const cutaway = mkEl('section', 'organism-cutaway');
    cutaway.hidden = true;
    cutaway.setAttribute('aria-label', 'Organ cutaway');
    stageWrap.append(canvasHost, identityCard, insideBanner, diffBanner, focusBanner, navHud, emptyOverlay, legendBar, cutaway, callBoundary);

    const resizer = mkEl('div', 'mv-resizer organism-resizer');
    const inspector = mkEl('aside', 'organism-inspector');
    inspector.setAttribute('aria-label', 'System inspector');
    const inspectorHead = mkEl('div', 'organism-inspector-head');
    const inspectorTitleRow = mkEl('div', 'organism-inspector-title-row');
    const inspectorTitle = mkEl('h4', '', 'System Inspector');
    const inspectorHeadActions = mkEl('div', 'organism-inspector-head-actions');
    const outlineBtn = mkButton('Outline', openOutline, 'arch-btn organism-btn-xs', 'Browse organs, systems and routes (O)');
    outlineBtn.dataset.organismControl = 'outline';
    outlineBtn.setAttribute('aria-keyshortcuts', 'O');
    const inspectorBackBtn = mkButton('← Overview', function () {
        missingSelection = null;
        stepSelected = false;
        navigation.length = 0;
        dismissCutaway();
        selection = null;
        if (sceneApi) sceneApi.setSelection(null);
        syncInspectorHeader();
        renderInspector();
    }, 'arch-btn organism-btn-xs', 'Return to full system overview');
    inspectorBackBtn.hidden = true;
    const inspectorClearIsoBtn = mkButton('◎ Isolated ✕', function () {
        setNeighborFocus(null);
    }, 'arch-btn organism-btn-xs organism-iso-badge', 'Show all nodes again');
    inspectorClearIsoBtn.hidden = true;
    inspectorHeadActions.append(inspectorClearIsoBtn, outlineBtn, inspectorBackBtn);
    inspectorTitleRow.append(inspectorTitle, inspectorHeadActions);

    const searchBar = mkEl('div', 'organism-search-bar');
    const searchInput = /** @type {HTMLInputElement} */ (document.createElement('input'));
    searchInput.type = 'search';
    searchInput.className = 'organism-search-input';
    searchInput.placeholder = 'Search names and inside files…';
    searchInput.setAttribute('aria-label', 'Search modules, files, functions, subjects, external interfaces and the text of files');
    const searchClearBtn = mkButton('✕', function () {
        clearSearch();
    }, 'arch-btn organism-btn-xs organism-search-clear', 'Clear search');
    searchClearBtn.hidden = true;
    searchBar.append(searchInput, searchClearBtn);

    const inspectorBody = mkEl('div', 'organism-inspector-body');
    const navigationNote = mkEl('div', 'organism-navigation-note');
    navigationNote.setAttribute('role', 'status');
    navigationNote.hidden = true;
    inspectorHead.append(inspectorTitleRow, searchBar, navigationNote);
    inspector.append(inspectorHead, inspectorBody);

    workspace.append(stageWrap, resizer, inspector);

    const scenarioPane = mkEl('section', 'organism-scenario');
    scenarioPane.hidden = true;
    scenarioPane.setAttribute('aria-label', 'Causal scenario timeline');

    // 5. Elapsed time is available for recordings and comparison.
    const timelineWrap = mkEl('section', 'organism-timeline');
    timelineWrap.setAttribute('aria-label', 'Execution playback and comparison timeline');
    timelineWrap.hidden = true;

    const tlControls = mkEl('div', 'organism-tl-controls');
    const resetPlayBtn = mkButton('⏮', function () {
        pausePlayback();
        seekRecording(0);
    }, 'arch-btn organism-icon-btn', 'Reset playback to t = 0 ms');
    resetPlayBtn.setAttribute('aria-label', 'Reset playback to start');

    const prevEventBtn = mkButton('⏪', function () {
        pausePlayback();
        seekRecording(M.prevEventTime(currentEventTimestamps(), playbackMs));
    }, 'arch-btn organism-icon-btn', 'Step to previous recorded event');
    prevEventBtn.setAttribute('aria-label', 'Step to previous event');

    const playPauseBtn = mkButton('Play', function () {
        if (isPlaying) pausePlayback();
        else startPlayback();
    }, 'arch-btn organism-play-btn', 'Play or pause execution replay');

    const nextEventBtn = mkButton('⏭', function () {
        pausePlayback();
        seekRecording(M.nextEventTime(currentEventTimestamps(), playbackMs));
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

    root.append(topBar, secondaryBar, metaBar, focusBar, workspace, scenarioPane, timelineWrap);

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
    /** @type {any} */ let missingSelection = null;
    /** @type {any} */ let focusReturn = null;
    /** @type {any[]} */ const navigation = [];
    // The page depth belongs to the current card and its keyboard return point.
    let revealed = new Map();

    // Architecture & Interactive Workbench state
    let includeTestsAndDocs = false;
    /** @type {string[]} */
    const ALL_FILTER_LAYER_IDS = (M.FILTERABLE_LAYER_IDS && M.FILTERABLE_LAYER_IDS.slice()) ||
        ['interface', 'core', 'transport', 'data', 'runtime', 'foundation', 'types', 'external', 'security'];
    /** @type {Set<string>} */
    let activeLayers = new Set(ALL_FILTER_LAYER_IDS);
    let activeFlowId = 'all';
    /** @type {'orbit'|'pan'} */ let interactionMode = 'orbit';
    /** @type {'shell'|'peel'|'inside'} */ let shellMode = 'shell';
    /** @type {'system'|'module'|'file'|'function'} */ let drillLevel = 'system';
    /** @type {string|null} */ let insideModuleId = null;
    /** @type {string|null} */ let insideFileId = null;
    /** @type {string|null} */ let insideFunctionId = null;
    let showSoloShell = true;
    let showStaticImports = true;
    let showBackbone = true;
    let diffChangedOnly = true;
    let selectedCompareBaseRef = '';
    let renderedDiffKey = '';
    /** @type {{ kind: string, id: string }|null} */ let neighborFocus = null;
    let searchQuery = '';
    /** True while the inspector lists the search results; a selection made from them keeps the search. */
    let searchListOpen = false;
    /** @type {any} */ let searchState = null;
    /** @type {{ query: string, hits: any[], truncated: boolean, error: string|null }|null} */ let contentSearch = null;
    let contentSearchPending = '';
    let contentSearchTimer = 0;
    /** @type {string} */ let arrangeMode = 'organs';
    let arrangeCacheKey = '';
    /** @type {any} */ let arrangeCache = null;
    let regionsVisible = true;
    /** @type {Map<string, { kind: string, id: string }>} */ const activeEntries = new Map();
    let activeOnly = false;
    let loadedActiveKey = '';
    /** @type {{ label: string, focus: any }|null} */ let pinnedFocus = null;
    /** @type {{ origin: { kind: string, id: string }, propagation: any, step: number, timer: number }|null} */ let signal = null;
    /** @type {'downstream'|'upstream'} */ let signalDirection = 'downstream';
    /** @type {Set<string>} */ let signalKinds = new Set(['calls', 'events', 'grpc', 'http', 'bridge', 'ipc', 'storage']);
    /** @type {any} */ let signalGraphModel = null;
    /** @type {any} */ let signalGraphCache = null;
    /** @type {any} */ let signalFrameCache = null;
    let moduleFileFilter = '';
    /** @type {'loc'|'functions'|'name'} */ let moduleFileSort = 'loc';
    /** @type {'loc'|'connections'|'name'} */ let overviewModSort = 'loc';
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

    /** @type {any} */ let scenario = null;
    /** @type {any} */ let scenarioRequest = null;
    /** @type {any} */ let scenarioModel = null;
    /** @type {any} */ let scenarioRecord = null;
    let scenarioStep = null, scenarioPlay = null, scenarioTimer = 0;
    let stepSelected = false;
    /** @type {any} */ let pendingStep = null;
    const collapsedCalls = new Set();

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
            width: 368,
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

    const alternatePlacements = new WeakMap();
    function stateForSide(side) {
        const st = payload?.organismState;
        const placement = side === 'B' && st?.comparison?.placementB;
        if (!placement) return st || null;
        if (!alternatePlacements.has(st)) {
            const anatomy = st.model.anatomy;
            const organs = { ...anatomy.organs };
            for (const group of placement.groups) for (const id of group.moduleIds) {
                organs[id] = { ...organs[id], groupId: group.id };
            }
            const model = { ...st.model, boundaries: placement.boundaries,
                anatomy: { ...anatomy, organs, organGroups: placement.groups } };
            alternatePlacements.set(st, { ...st, model, layout: placement.layout });
        }
        return alternatePlacements.get(st);
    }

    function comparisonSide() {
        const cmp = payload?.organismState?.comparison;
        if (!cmp) return 'single';
        return selection?.side || (scenarioRecord?.recordingId === cmp.recordingB.recordingId ? 'B' : 'A');
    }

    function currentState() {
        return stateForSide(comparisonSide());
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

    function isAllLayersEnabled() {
        return ALL_FILTER_LAYER_IDS.every(function (id) { return activeLayers.has(id); });
    }

    /** @returns {string|null} */
    function soloLayerId() {
        if (activeLayers.size !== 1) return null;
        return Array.from(activeLayers)[0] || null;
    }

    /** @returns {string|string[]} */
    function currentLayerFilterArg() {
        return isAllLayersEnabled() ? 'all' : Array.from(activeLayers);
    }

    function syncAtlasButtonsUI() {
        const dark = isDark();
        const allOn = isAllLayersEnabled();
        (M.ATLAS_LAYERS || []).forEach(function (layerDef) {
            const btn = atlasButtons.get(layerDef.id);
            if (!btn) return;
            const col = dark ? layerDef.colorDark : layerDef.colorLight;
            btn.style.setProperty('--layer-color', col);
            const dot = btn.querySelector('.organism-swatch');
            if (dot instanceof HTMLElement) {
                dot.style.background = col;
            }
            const on = layerDef.id === 'all' ? allOn : activeLayers.has(layerDef.id);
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
        if (shellMode === 'inside') {
            shellMode = 'shell';
            drillLevel = 'system';
            insideModuleId = null;
            insideFileId = null;
            insideFunctionId = null;
            showSoloShell = false;
            if (sceneApi && typeof sceneApi.setShellMode === 'function') {
                sceneApi.setShellMode('shell', null, false, currentDrillTarget());
            }
            syncShellModeUI();
        }
        if (soloLayerId() === 'security' && inspectorCollapsed) setInspectorCollapsed(false);
        if (sceneApi) {
            sceneApi.setAtlasLayer(currentLayerFilterArg(), { autoZoom: !opts || opts.autoZoom !== false });
        }
        syncInspectorHeader();
        renderInspector();
        projectSystems();
    }

    /** @param {boolean=} autoZoom */
    function setAllLayersEnabled(autoZoom) {
        activeLayers = new Set(ALL_FILTER_LAYER_IDS);
        applyActiveLayers({ autoZoom: autoZoom !== false });
    }

    /** @param {string} layerId */
    function toggleAtlasLayer(layerId) {
        const id = M.normalizeLayerId ? M.normalizeLayerId(layerId) : String(layerId || '').toLowerCase();
        if (!id || id === 'all') {
            setAllLayersEnabled(true);
            return;
        }
        if (activeLayers.has(id)) {
            activeLayers.delete(id);
            // Turning off the last enabled layer resets cleanly back to All so the stage is never empty
            if (activeLayers.size === 0) {
                activeLayers = new Set(ALL_FILTER_LAYER_IDS);
            }
        } else {
            activeLayers.add(id);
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
        activeLayers = new Set([id]);
        applyActiveLayers({ autoZoom: true });
    }

    /**
     * Ensure a target module's layer is visible when explicitly jumping to it from Search / Inspector / Channel links.
     * @param {string|null|undefined} moduleId
     */
    function ensureModuleLayerVisible(moduleId) {
        if (!moduleId || !visibleModel || isAllLayersEnabled()) return;
        const oa = visibleModel.anatomy && visibleModel.anatomy.organs && visibleModel.anatomy.organs[moduleId];
        const layerId = M.systemToLayerId ? M.systemToLayerId(oa && oa.system) : 'core';
        if (layerId && !activeLayers.has(layerId)) {
            activeLayers.add(layerId);
            syncAtlasButtonsUI();
            if (sceneApi) sceneApi.setAtlasLayer(currentLayerFilterArg(), { autoZoom: false });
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
        interactionMode = mode === 'pan' ? 'pan' : 'orbit';
        orbitModeBtn.classList.toggle('on', interactionMode === 'orbit');
        orbitModeBtn.setAttribute('aria-pressed', String(interactionMode === 'orbit'));
        panModeBtn.classList.toggle('on', interactionMode === 'pan');
        panModeBtn.setAttribute('aria-pressed', String(interactionMode === 'pan'));
        if (sceneApi && typeof sceneApi.setInteractionMode === 'function') {
            sceneApi.setInteractionMode(interactionMode);
        }
    }

    /** @param {boolean} vis */
    function setShowStaticImports(vis) {
        showStaticImports = Boolean(vis);
        staticImportsBtn.classList.toggle('on', showStaticImports);
        staticImportsBtn.setAttribute('aria-pressed', String(showStaticImports));
        if (sceneApi && typeof sceneApi.setShowStaticImports === 'function') {
            sceneApi.setShowStaticImports(showStaticImports);
        }
        renderInspector();
    }

    /** @param {boolean} vis */
    function setShowBackbone(vis) {
        showBackbone = Boolean(vis);
        backboneBtn.classList.toggle('on', showBackbone);
        backboneBtn.setAttribute('aria-pressed', String(showBackbone));
        if (sceneApi && typeof sceneApi.setShowBackbone === 'function') {
            sceneApi.setShowBackbone(showBackbone);
        }
        renderInspector();
    }

    /** @param {{ kind: string, id: string }|null} focusSpec */
    function setNeighborFocus(focusSpec) {
        neighborFocus = focusSpec && focusSpec.id ? focusSpec : null;
        if (sceneApi && typeof sceneApi.setNeighborFocus === 'function') {
            sceneApi.setNeighborFocus(neighborFocus);
        }
        syncInspectorHeader();
        renderInspector();
    }

    /**
     * Resolve the best target module when entering Inside Only mode:
     * selected module -> parent module of selected file/function/entry -> current inside target -> largest module.
     */
    function resolveTargetModuleForInside() {
        if (!visibleModel || !visibleIdx) return null;
        if (selection && selection.kind === 'module' && selection.item) {
            return visibleIdx.modulesById.get(selection.id) || selection.item;
        }
        if (selection && selection.item && selection.item.moduleId) {
            const parent = visibleIdx.modulesById.get(selection.item.moduleId);
            if (parent) return parent;
        }
        if (insideModuleId && visibleIdx.modulesById.has(insideModuleId)) {
            return visibleIdx.modulesById.get(insideModuleId);
        }
        const mods = (visibleModel.modules || []).slice();
        if (!mods.length) return null;
        mods.sort(function (a, b) { return (b.loc || 0) - (a.loc || 0); });
        return mods[0];
    }

    function currentDrillTarget() {
        return {
            level: drillLevel,
            moduleId: insideModuleId,
            fileId: insideFileId,
            functionId: insideFunctionId
        };
    }

    /**
     * Render interactive Breadcrumbs (`System › Module › File › Function`) inside a container element (DEC-021).
     * @param {HTMLElement} container
     * @param {{ level: string, moduleId?: string|null, fileId?: string|null, functionId?: string|null }} drillState
     */
    function populateBreadcrumbs(container, drillState) {
        container.textContent = '';
        const crumbs = M.buildDrillBreadcrumbs(drillState, visibleModel, visibleIdx);
        crumbs.forEach(function (c, i) {
            if (i > 0) container.append(mkEl('span', 'organism-crumb-sep', '›'));
            const isLast = i === crumbs.length - 1;
            const btn = mkButton(c.icon + ' ' + c.label, function () {
                if (c.level === 'system') {
                    setShellMode('shell', { fitAfterExit: true });
                } else if (c.level === 'module' && c.id) {
                    enterDrillLevel('module', { moduleId: c.id });
                } else if (c.level === 'file' && c.id) {
                    const f = visibleIdx && visibleIdx.filesById.get(c.id);
                    if (f) enterDrillLevel('file', { moduleId: f.moduleId, fileId: f.id });
                } else if (c.level === 'function' && c.id) {
                    const fn = visibleIdx && visibleIdx.functionsById.get(c.id);
                    if (fn) enterDrillLevel('function', { moduleId: fn.moduleId, fileId: fn.fileId, functionId: fn.id });
                }
            }, 'organism-crumb-btn' + (isLast ? ' is-current' : ''), 'Jump to ' + (c.sub || 'System') + ': ' + c.label);
            btn.dataset.organismCrumb = c.level;
            container.append(btn);
        });
    }

    function syncShellModeUI() {
        shellModeBtn.classList.toggle('on', shellMode === 'shell');
        shellModeBtn.setAttribute('aria-pressed', String(shellMode === 'shell'));
        peelModeBtn.classList.toggle('on', shellMode === 'peel');
        peelModeBtn.setAttribute('aria-pressed', String(shellMode === 'peel'));
        insideModeBtn.classList.toggle('on', shellMode === 'inside');
        insideModeBtn.setAttribute('aria-pressed', String(shellMode === 'inside'));
        if (shellMode === 'inside' && drillLevel === 'module' && selection && selection.kind === 'file') {
            insideModeBtn.textContent = '◎ Inside File';
        } else if (shellMode === 'inside' && (drillLevel === 'module' || drillLevel === 'file') && selection && selection.kind === 'function') {
            insideModeBtn.textContent = '◎ Inside Fn';
        } else {
            insideModeBtn.textContent = '◎ Inside';
        }

        const insideMod = (shellMode === 'inside' && insideModuleId && visibleIdx)
            ? visibleIdx.modulesById.get(insideModuleId)
            : null;
        const insideFile = (shellMode === 'inside' && insideFileId && visibleIdx)
            ? visibleIdx.filesById.get(insideFileId)
            : null;
        const insideFn = (shellMode === 'inside' && insideFunctionId && visibleIdx)
            ? visibleIdx.functionsById.get(insideFunctionId)
            : null;

        if (insideMod) {
            if (drillLevel === 'function' && insideFn && insideFile) {
                insideTitle.textContent = '◎ Inside: ' + (insideFn.qualifiedName || insideFn.name);
                const ln = insideFn.sourceLocation && insideFn.sourceLocation.line;
                insideMeta.textContent = insideFile.name + (ln ? (':' + ln) : '') + ' · ' + (insideFn.loc || 0) + ' LOC · dbl-click for code';
            } else if (drillLevel === 'file' && insideFile) {
                const fileFns = visibleIdx.functionsByFile.get(insideFile.id) || [];
                const ifCount = M.collectUnitInterfaces(visibleModel, visibleIdx, 'file', insideFile.id, isDark()).length;
                insideTitle.textContent = '◎ Inside: ' + insideFile.name;
                insideMeta.textContent = fileFns.length + (fileFns.length === 1 ? ' fn' : ' fns') +
                    ' · ' + ifCount + (ifCount === 1 ? ' interface' : ' interfaces') + ' · dbl-click fn';
            } else {
                const modFiles = visibleIdx.filesByModule.get(insideMod.id) || [];
                const modFns = visibleIdx.functionsByModule.get(insideMod.id) || [];
                const ifCount = M.collectUnitInterfaces(visibleModel, visibleIdx, 'module', insideMod.id, isDark()).length;
                insideTitle.textContent = '◎ Inside: ' + insideMod.name;
                insideMeta.textContent = modFiles.length + (modFiles.length === 1 ? ' file' : ' files') +
                    ' · ' + modFns.length + ' fns · ' + ifCount + ' interfaces · dbl-click file';
            }
            populateBreadcrumbs(insideBreadcrumbs, currentDrillTarget());
            soloShellToggleBtn.classList.toggle('on', showSoloShell);
            soloShellToggleBtn.setAttribute('aria-pressed', String(showSoloShell));
            soloShellToggleBtn.textContent = showSoloShell ? '◉ Shell Outline' : '◯ Shell Outline';
            insideBanner.hidden = false;
        } else {
            insideBanner.hidden = true;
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
        dismissCutaway();
        if (!visibleModel || !visibleIdx || level === 'system') {
            setShellMode('shell', { fitAfterExit: true });
            return;
        }
        let modId = (ids && ids.moduleId) || insideModuleId;
        let fileId = (ids && ids.fileId) || null;
        let fnId = (ids && ids.functionId) || null;

        if (level === 'function' && fnId && visibleIdx.functionsById.has(fnId)) {
            const fnObj = visibleIdx.functionsById.get(fnId);
            fileId = fnObj.fileId;
            modId = fnObj.moduleId;
            selection = { kind: 'function', id: fnObj.id, item: fnObj };
        } else if (level === 'file' && fileId && visibleIdx.filesById.has(fileId)) {
            const fileObj = visibleIdx.filesById.get(fileId);
            modId = fileObj.moduleId;
            fnId = null;
            selection = { kind: 'file', id: fileObj.id, item: fileObj };
        } else {
            level = 'module';
            fileId = null;
            fnId = null;
            const modObj = (modId && visibleIdx.modulesById.get(modId)) || resolveTargetModuleForInside();
            if (!modObj) {
                setShellMode('shell', { fitAfterExit: true });
                return;
            }
            modId = modObj.id;
            selection = { kind: 'module', id: modObj.id, item: modObj };
        }

        shellMode = 'inside';
        drillLevel = level;
        insideModuleId = modId;
        insideFileId = fileId;
        insideFunctionId = fnId;
        if (opts && typeof opts.showSoloShell === 'boolean') {
            showSoloShell = opts.showSoloShell;
        } else {
            showSoloShell = true;
        }
        moduleFileFilter = '';
        if (inspectorMode === 'mappings') inspectorMode = 'inspect';
        if (inspectorCollapsed && (!opts || opts.openInspector !== false)) {
            setInspectorCollapsed(false);
        }

        if (sceneApi) {
            sceneApi.setSelection(selection);
            if (typeof sceneApi.setShellMode === 'function') {
                sceneApi.setShellMode('inside', insideModuleId, showSoloShell, currentDrillTarget());
            }
            if (typeof sceneApi.focusDrillTarget === 'function') {
                sceneApi.focusDrillTarget();
            } else if (insideModuleId && typeof sceneApi.focusInsideModule === 'function') {
                sceneApi.focusInsideModule(insideModuleId);
            }
        }
        syncShellModeUI();
        renderControls();
        syncInspectorHeader();
        renderInspector();
    }

    /**
     * Step one level outward along the breadcrumb trail (`function -> file -> module -> system`).
     */
    function stepDrillUp() {
        if (shellMode !== 'inside') return;
        if (drillLevel === 'function' && insideFileId) {
            enterDrillLevel('file', { moduleId: insideModuleId, fileId: insideFileId });
        } else if (drillLevel === 'file' && insideModuleId) {
            enterDrillLevel('module', { moduleId: insideModuleId });
        } else {
            setShellMode('shell', { fitAfterExit: true });
        }
    }

    /**
     * Handle double-click or "Dive Inside" on any 3D element to drill recursively down to code (DEC-021).
     * Removed items cannot be entered and open their base-revision Inspector instead.
     * @param {{ kind: string, id: string, item: any }|null} hit
     */
    function drillIntoHit(hit) {
        if (!hit || !visibleIdx) return;
        if (hit.kind === 'organ') {
            const group = findOrgan(hit.id);
            if (group) openCutaway(group);
            return;
        }
        if (hit.kind === 'removedModule' || hit.kind === 'removedFile' || hit.kind === 'removedFunction') {
            selectAndInspect(hit, { focusCamera: false });
            return;
        }
        if (hit.kind === 'module' && hit.id) {
            enterDrillLevel('module', { moduleId: hit.id });
        } else if (hit.kind === 'file' && hit.id && hit.item) {
            enterDrillLevel('file', { moduleId: hit.item.moduleId, fileId: hit.id });
        } else if (hit.kind === 'function' && hit.id && hit.item) {
            if (shellMode === 'inside' && drillLevel === 'function' && insideFunctionId === hit.id) {
                const ln = hit.item.sourceLocation && hit.item.sourceLocation.line;
                const endLn = hit.item.sourceLocation && hit.item.sourceLocation.endLine;
                openSource(hit.item.filePath, ln || 1, endLn, currentSnapshotId());
            } else {
                enterDrillLevel('function', { moduleId: hit.item.moduleId, fileId: hit.item.fileId, functionId: hit.id });
            }
        } else if (hit.kind === 'shellInterface' && hit.item && hit.item.sourcePath) {
            openSource(hit.item.sourcePath, hit.item.line || 1, undefined, currentSnapshotId());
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
        if (nextMode === 'inside' && selection && selection.kind === 'organ') {
            openCutaway(selection.item);
            return;
        }
        dismissCutaway();
        const prevMode = shellMode;
        if (nextMode === 'inside') {
            if (opts && opts.functionId) {
                enterDrillLevel('function', { moduleId: opts.moduleId, fileId: opts.fileId, functionId: opts.functionId }, opts);
                return;
            }
            if (opts && opts.fileId) {
                enterDrillLevel('file', { moduleId: opts.moduleId, fileId: opts.fileId }, opts);
                return;
            }
            if (!opts || !opts.moduleId) {
                if (selection && selection.kind === 'function' && selection.item) {
                    enterDrillLevel('function', { moduleId: selection.item.moduleId, fileId: selection.item.fileId, functionId: selection.id }, opts);
                    return;
                }
                if (selection && selection.kind === 'file' && selection.item) {
                    enterDrillLevel('file', { moduleId: selection.item.moduleId, fileId: selection.id }, opts);
                    return;
                }
            }
            const targetMod = (opts && opts.moduleId && visibleIdx && visibleIdx.modulesById.get(opts.moduleId)) ||
                resolveTargetModuleForInside();
            if (!targetMod) {
                shellMode = 'peel';
                drillLevel = 'system';
                insideModuleId = null;
                insideFileId = null;
                insideFunctionId = null;
                showSoloShell = false;
            } else {
                enterDrillLevel('module', { moduleId: targetMod.id }, opts);
                return;
            }
        } else {
            shellMode = nextMode === 'peel' ? 'peel' : 'shell';
            drillLevel = 'system';
            insideModuleId = null;
            insideFileId = null;
            insideFunctionId = null;
            showSoloShell = false;
            if (sceneApi) {
                if (typeof sceneApi.setShellMode === 'function') {
                    sceneApi.setShellMode(shellMode, null, false, currentDrillTarget());
                }
                if (prevMode === 'inside' && (!opts || opts.fitAfterExit !== false)) {
                    sceneApi.fitCamera();
                }
            }
        }
        syncShellModeUI();
        renderControls();
        syncInspectorHeader();
        renderInspector();
    }

    /**
     * Select an item, focus the 3D camera onto it, clear active search, and open the Inspector.
     * @param {{ kind: string, id: string, item: any, side?: string|null }} hit
     * @param {{ focusCamera?: boolean, stimulate?: boolean, fromScenario?: boolean }=} opts
     */
    function selectAndInspect(hit, opts) {
        missingSelection = null;
        stepSelected = Boolean(opts?.fromScenario);
        revealed = new Map();
        selection = hit;
        if (!opts?.fromScenario) syncScenarioFromMap(hit);
        moduleFileFilter = '';
        // The search stays: what it isolated remains on screen while one of its results is inspected.
        searchListOpen = false;
        if (inspectorMode === 'mappings') inspectorMode = 'inspect';
        if (inspectorCollapsed) setInspectorCollapsed(false);

        // Ensure a jumped-to module or external exchange isn't hidden by an active layer filter (DEC-022)
        if (!cutawayId && hit && hit.kind === 'module' && hit.id) {
            ensureModuleLayerVisible(hit.id);
        } else if (!cutawayId && hit && (hit.kind === 'file' || hit.kind === 'function') && hit.item && hit.item.moduleId) {
            ensureModuleLayerVisible(hit.item.moduleId);
        } else if (hit && hit.kind === 'externalExchange' && !isAllLayersEnabled() && !activeLayers.has('external')) {
            activeLayers.add('external');
            syncAtlasButtonsUI();
            if (sceneApi) sceneApi.setAtlasLayer(currentLayerFilterArg(), { autoZoom: false });
        }

        // Keep Inside drill-down synchronized when navigating to another module, file, function, or external node
        let switchedInsideTarget = false;
        if (shellMode === 'inside') {
            if (hit.kind === 'module' && hit.id && (hit.id !== insideModuleId || drillLevel !== 'module')) {
                drillLevel = 'module';
                insideModuleId = hit.id;
                insideFileId = null;
                insideFunctionId = null;
                switchedInsideTarget = true;
            } else if (hit.kind === 'file' && hit.item && hit.item.moduleId && hit.item.moduleId !== insideModuleId) {
                drillLevel = 'module';
                insideModuleId = hit.item.moduleId;
                insideFileId = null;
                insideFunctionId = null;
                switchedInsideTarget = true;
            } else if (hit.kind === 'function' && hit.item && hit.item.moduleId && hit.item.moduleId !== insideModuleId) {
                drillLevel = 'file';
                insideModuleId = hit.item.moduleId;
                insideFileId = hit.item.fileId;
                insideFunctionId = null;
                switchedInsideTarget = true;
            } else if (hit.kind === 'externalExchange' || hit.kind === 'vessel' || hit.kind === 'securityBoundary' || hit.kind === 'securityControl') {
                shellMode = 'shell';
                drillLevel = 'system';
                insideModuleId = null;
                insideFileId = null;
                insideFunctionId = null;
                showSoloShell = false;
                if (sceneApi && typeof sceneApi.setShellMode === 'function') {
                    sceneApi.setShellMode('shell', null, false, currentDrillTarget());
                }
            }
        }

        if (sceneApi) {
            sceneApi.setSelection(selection);
            if (switchedInsideTarget && typeof sceneApi.setShellMode === 'function') {
                sceneApi.setShellMode('inside', insideModuleId, showSoloShell, currentDrillTarget());
            }
            if (!cutawayId && (!opts || opts.focusCamera !== false)) {
                if (shellMode === 'inside' && switchedInsideTarget && typeof sceneApi.focusDrillTarget === 'function') {
                    sceneApi.focusDrillTarget();
                } else if (hit.kind === 'shellInterface' && sceneApi.focusShellInterface) sceneApi.focusShellInterface(hit.id);
                else if (shellMode === 'inside' && hit.kind === 'module' && typeof sceneApi.focusInsideModule === 'function') {
                    sceneApi.focusInsideModule(hit.id);
                } else if (hit.kind === 'module') sceneApi.focusModule(hit.id);
                else if (hit.kind === 'externalExchange') sceneApi.focusExternalExchange(hit.id);
                else if (hit.kind === 'messageBus') sceneApi.focusMessageBus(hit.id);
                else if (hit.kind === 'messageSubject' && hit.item) sceneApi.focusMessageBus(hit.item.busId);
                else if (hit.kind === 'securityBoundary' && sceneApi.focusSecurityBoundary) sceneApi.focusSecurityBoundary(hit.id);
                else if (hit.kind === 'file' && sceneApi.focusFile) sceneApi.focusFile(hit.id);
                else if (hit.kind === 'function' && hit.item && hit.item.fileId && sceneApi.focusFile) sceneApi.focusFile(hit.item.fileId);
                else if (hit.kind === 'vessel' && sceneApi.focusVessel) sceneApi.focusVessel(hit.id);
            }
        }
        if (opts && opts.stimulate && hit.id) {
            stimulateTarget(hit.id);
        }
        syncShellModeUI();
        syncInspectorHeader();
        syncFocusBar();
        renderInspector();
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
            idTickerText.textContent = stimulatedTargetId ? 'Tracing live signal cascade…' : 'Live signal flow active';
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
            onSystemMarker: function (bundle) {
                if (bundle.entries.length === 1) showSite(bundle.entries[0]);
                else inspectMember(null, 'systemBundle', bundle);
            },
            onMessageMarker: function (marker) {
                if (selection?.kind !== 'messageRoute') return;
                if (typeof marker === 'string') {
                    const site = selection.item.sender;
                    openSource(site.filePath, site.line, undefined, currentSnapshotId());
                } else {
                    const row = inspectorBody.querySelector('[data-receiver="' + marker + '"]');
                    if (row instanceof HTMLDetailsElement) {
                        row.open = true;
                        row.scrollIntoView({ block: 'nearest' });
                        row.querySelector('button')?.focus({ preventScroll: true });
                    }
                }
            },
            onSelect: function (hit) {
                if (hit?.kind === 'span' && hit.item?.kind?.startsWith('message') && hit.item.offsetMs != null) {
                    chooseRecordedOccurrence(hit.id, hit.side);
                    return;
                }
                if (hit && hit.kind === 'organ') {
                    selectOrgan(hit.id);
                    return;
                }
                missingSelection = null;
                stepSelected = false;
                navigation.length = 0;
                selection = hit;
                syncScenarioFromMap(hit);
                if (hit) searchListOpen = false;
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
                syncShellModeUI();
                syncInspectorHeader();
                syncFocusBar();
                renderInspector();
            },
            onEnterInside: function (moduleId) {
                enterDrillLevel('module', { moduleId: moduleId });
            },
            onDrillDeeper: function (hit) {
                drillIntoHit(hit);
            },
            onCameraChange: function (cam) {
                const snapId = currentSnapshotId();
                if (!snapId || !cam || focusReturn) return;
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
        sceneApi.setAtlasLayer(currentLayerFilterArg(), { autoZoom: false });
        if (sceneApi.setNeighborFocus) sceneApi.setNeighborFocus(neighborFocus);
        if (sceneApi.setShellMode) sceneApi.setShellMode(shellMode, insideModuleId, showSoloShell, currentDrillTarget());
        if (sceneApi.setShowStaticImports) sceneApi.setShowStaticImports(showStaticImports);
        if (sceneApi.setShowBackbone) sceneApi.setShowBackbone(showBackbone);
        if (sceneApi.setInteractionMode) sceneApi.setInteractionMode(interactionMode);
        sceneApi.setVitalFlow(activeFlowId, stimulatedTargetId, vitalFlowPlaying);
        sceneApi.setRegionsVisible(regionsVisible);
        sceneApi.setActiveMarks(new Set(activeEntries.keys()));
        renderedModelKey = '';
        renderedDiffKey = '';
        syncSceneData();
        applyTimelineInstant(playbackMs);
        if (!active) sceneApi.pause();
    }

    function syncSceneData() {
        const st = currentState();
        const rawModel = st && st.model;
        const rawLayout = st && st.layout;
        const changedSnapshot = visibleModel && rawModel && visibleModel.snapshotId !== rawModel.snapshotId;
        if (changedSnapshot) {
            contentSearch = null;
            if (searchQuery.trim().length >= 2) {
                contentSearchPending = searchQuery.trim();
                A.post('organismSearchContent', { query: contentSearchPending });
            }
        }
        const folderScope = (st && st.folderScope) || null;
        const filtered = M.filterModelByFolder(rawModel, rawLayout, folderScope);
        // Arranging is a layout of its own: do it once per model and mode, not on every state push.
        const arrangeKey = rawModel
            ? [rawModel.snapshotId, rawModel.sourceKind, rawModel.boundaries?.token, rawModel.createdAt,
                rawModel.modules?.length, rawModel.files?.length, rawModel.functions?.length,
                rawModel.moduleVessels?.length, rawModel.anatomy?.sites?.ports?.length,
                rawLayout?.updatedAt, filtered.folderPath, arrangeMode].join('|')
            : '';
        if (!arrangeCache || arrangeCacheKey !== arrangeKey) {
            arrangeCache = M.arrangeLayout(filtered.model, filtered.layout, arrangeMode);
            arrangeCacheKey = arrangeKey;
        }
        visibleModel = arrangeCache.model;
        visibleLayout = arrangeCache.layout;
        visibleIdx = M.indexModel(visibleModel);
        isFolderFiltered = filtered.filtered;
        activeFolderScope = filtered.folderPath;

        if (!visibleModel || !(visibleModel.modules || []).length) {
            identityCard.hidden = true;
            emptyOverlay.hidden = false;
            emptyOverlay.textContent = '';
            const card = mkEl('div', 'organism-empty-card');
            if (st && (st.loading || st.building)) {
                card.append(mkEl('h4', '', 'Analyzing Live Architecture…'));
                card.append(mkEl('p', '', st.status || 'Mapping modules, communication channels, external interfaces, and live flows.'));
            } else if (st && st.error) {
                card.append(mkEl('h4', '', 'Unable to build architecture map'));
                card.append(mkEl('p', 'organism-error-text', st.error));
                card.append(mkButton('Retry Build', function () {
                    A.post('organismBuild', { mode: 'live', includeTestsAndDocs: includeTestsAndDocs });
                }));
            } else if (isFolderFiltered) {
                card.append(mkEl('h4', '', 'No elements in folder scope'));
                card.append(mkEl('p', '', 'No source modules or files matched "' + activeFolderScope + '".'));
            } else {
                card.append(mkEl('h4', '', 'Code Organism'));
                card.append(mkEl('p', '', 'Explore your live codebase as an interactive 3D living system with layers, communication protocols, and external I/O.'));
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
                arrangeKey,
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
            navigation.length = 0;
            revealed.clear();
            const previousCut = cutawayId || missingSelection?.cut;
            dismissCutaway();
            if (!['span', 'error', 'scenarioStep'].includes(selection?.kind)) {
                const address = missingSelection?.address || M.selectionAddress(selection);
                if (address) {
                    const name = missingSelection?.name || selectionName();
                    selection = M.resolveSelection(visibleModel, visibleIdx, address,
                        address.kind === 'systemBundle' && visibleModel ? systemVisibility() : null);
                    missingSelection = selection ? null : { address, name, cut: previousCut };
                }
            }
            const group = previousCut && findOrgan(previousCut);
            if (selection && group) openCutaway(group, true);
            if (insideFunctionId && !visibleIdx.functionsById.has(insideFunctionId)) {
                insideFunctionId = null;
                drillLevel = 'file';
            }
            if (insideFileId && !visibleIdx.filesById.has(insideFileId)) {
                insideFileId = insideFunctionId = null;
                drillLevel = 'module';
            }
            if (shellMode === 'inside' && (!insideModuleId || !visibleIdx || !visibleIdx.modulesById.has(insideModuleId))) {
                shellMode = 'shell';
                drillLevel = 'system';
                insideModuleId = null;
                insideFileId = null;
                insideFunctionId = null;
                showSoloShell = false;
            }
            sceneApi.setData(visibleModel, visibleLayout);
            sceneApi.setSelection(selection);
            sceneApi.setAtlasLayer(currentLayerFilterArg(), { autoZoom: false });
            if (sceneApi.setShellMode) sceneApi.setShellMode(shellMode, insideModuleId, showSoloShell, currentDrillTarget());
            sceneApi.setVitalFlow(activeFlowId, stimulatedTargetId, vitalFlowPlaying);
            syncShellModeUI();
            refreshFocusForModel();
            const snapId = (visibleModel && visibleModel.snapshotId) || '';
            const cameraKey = snapId + '|' + arrangeMode;
            if (snapId && cameraKey !== restoredCameraSnapshotId) {
                restoredCameraSnapshotId = cameraKey;
                // The saved camera belongs to the app's own arrangement; any other is framed whole.
                if (visibleLayout && visibleLayout.camera && !isFolderFiltered && arrangeMode === 'organs' && !currentFocusLayer()) {
                    sceneApi.setCamera(visibleLayout.camera);
                } else if (currentFocusLayer()) {
                    applyFocus({ autoZoom: true });
                } else {
                    sceneApi.fitCamera();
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
                diffChangedOnly ? '1' : '0'
            ].join('|')
            : 'none';
        if (diffKey !== renderedDiffKey) {
            renderedDiffKey = diffKey;
            if (!revDiff && selection && selection.kind === 'removedModule') {
                selection = null;
                sceneApi.setSelection(null);
            }
            if (typeof sceneApi.setRevisionDiff === 'function') {
                sceneApi.setRevisionDiff(revDiff, diffChangedOnly);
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
            idComplexity.textContent = (visibleModel.modules || []).length + ' modules · ' + (visibleModel.files || []).length + ' files';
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
                seg.title = pal.label + ' (' + pal.organLabel + '): ' + Math.round(pct) + '% · ' + (item.organCount || 0) + ' modules';
                seg.addEventListener('click', function () {
                    const mapLayer = pal.layerId || item.system;
                    soloAtlasLayer(mapLayer, { toggleBackToAll: true });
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

        // Live Source & Revision / Branch / Compare Selectors (DEC-020)
        const branches = st.branches || [];
        const commits = st.recentCommits || [];
        const revDiff = st.revisionDiff || null;
        if (revDiff && !selectedCompareBaseRef) {
            selectedCompareBaseRef = revDiff.baseLabel || revDiff.baseRevision || '';
        } else if (!revDiff) {
            selectedCompareBaseRef = '';
        }

        if (revDiff) {
            sourcePill.className = 'organism-source-pill is-diff';
            sourcePill.title = 'Comparing ' + revDiff.baseLabel + ' → ' + revDiff.targetLabel;
        } else if (live) {
            sourcePill.className = 'organism-source-pill is-live';
            sourcePill.title = 'Analyzing live local working-tree production files directly without snapshot overhead';
        } else if (st.model && st.model.sourceKind === 'localEdits') {
            sourcePill.className = 'organism-source-pill is-local-snap';
            sourcePill.title = 'Viewing immutable captured working-tree snapshot';
        } else {
            sourcePill.className = 'organism-source-pill is-commit';
            sourcePill.title = 'Viewing Git branch or commit architecture with full anatomy & production filtering';
        }

        const activeRefValue = live
            ? 'live'
            : ('ref:' + (st.activeGitRef || (st.model && st.model.gitRevision) || ''));

        revisionSelect.textContent = '';
        const liveOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        liveOpt.value = 'live';
        liveOpt.textContent = 'Live Local Code';
        if (live) liveOpt.selected = true;
        revisionSelect.append(liveOpt);

        let matchedActiveRef = live;
        if (branches.length) {
            const ogBr = document.createElement('optgroup');
            ogBr.label = 'Git Branches';
            branches.forEach(function (b) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = 'ref:' + b.name;
                opt.textContent = '⎇ ' + b.name + (b.isCurrent ? ' ★' : '') + ' (' + b.shortSha + ')';
                if (!matchedActiveRef && (activeRefValue === opt.value || (st.model && st.model.gitRevision === b.sha && st.activeGitRef === b.name))) {
                    opt.selected = true;
                    matchedActiveRef = true;
                }
                ogBr.append(opt);
            });
            revisionSelect.append(ogBr);
        }
        if (commits.length) {
            const ogCm = document.createElement('optgroup');
            ogCm.label = 'Recent Commits';
            commits.forEach(function (c) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = 'ref:' + c.sha;
                const subj = (c.subject || '').slice(0, 34);
                opt.textContent = (c.shortSha || c.sha.slice(0, 7)) + ' — ' + subj;
                if (!matchedActiveRef && (activeRefValue === opt.value || (st.model && st.model.gitRevision === c.sha))) {
                    opt.selected = true;
                    matchedActiveRef = true;
                }
                ogCm.append(opt);
            });
            revisionSelect.append(ogCm);
        }
        if (!matchedActiveRef && !live) {
            const curOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            curOpt.value = activeRefValue;
            const lbl = st.activeGitRef || (st.model && st.model.gitRevision ? st.model.gitRevision.slice(0, 8) : 'Snapshot');
            curOpt.textContent = st.model && st.model.sourceKind === 'localEdits' ? ('Snapshot · ' + lbl) : ('Commit ' + lbl);
            curOpt.selected = true;
            revisionSelect.append(curOpt);
        }

        // Compare vs Branch / PR / Commit selector
        compareRevSelect.textContent = '';
        const noCmpOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        noCmpOpt.value = '';
        noCmpOpt.textContent = revDiff ? '✕ Clear Compare' : '⇄ Compare vs…';
        if (!revDiff) noCmpOpt.selected = true;
        compareRevSelect.append(noCmpOpt);

        let matchedCmpRef = !revDiff;
        if (branches.length) {
            const ogCmpBr = document.createElement('optgroup');
            ogCmpBr.label = 'Compare vs Branch / PR';
            branches.forEach(function (b) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = b.name;
                opt.textContent = 'vs ⎇ ' + b.name + ' (' + b.shortSha + ')';
                if (!matchedCmpRef && (selectedCompareBaseRef === b.name || (revDiff && revDiff.baseLabel === b.name))) {
                    opt.selected = true;
                    matchedCmpRef = true;
                }
                ogCmpBr.append(opt);
            });
            compareRevSelect.append(ogCmpBr);
        }
        if (commits.length) {
            const ogCmpCm = document.createElement('optgroup');
            ogCmpCm.label = 'Compare vs Commit';
            commits.forEach(function (c) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = c.sha;
                const subj = (c.subject || '').slice(0, 32);
                opt.textContent = 'vs ' + (c.shortSha || c.sha.slice(0, 7)) + ' — ' + subj;
                if (!matchedCmpRef && (selectedCompareBaseRef === c.sha || (revDiff && revDiff.baseRevision === c.sha))) {
                    opt.selected = true;
                    matchedCmpRef = true;
                }
                ogCmpCm.append(opt);
            });
            compareRevSelect.append(ogCmpCm);
        }
        if (!matchedCmpRef && revDiff) {
            const customCmp = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            customCmp.value = revDiff.baseRevision || revDiff.baseLabel;
            customCmp.textContent = 'vs ' + revDiff.baseLabel;
            customCmp.selected = true;
            compareRevSelect.append(customCmp);
        }
        compareRevSelect.classList.toggle('is-active', Boolean(revDiff));
        compareRevSelect.disabled = busy || (!branches.length && !commits.length);
        revisionSelect.disabled = busy;

        // Floating Diff Banner (top-right of stage)
        if (revDiff && shellMode !== 'inside') {
            diffBanner.hidden = false;
            diffTitle.textContent = '⇄ ' + revDiff.baseLabel + ' → ' + revDiff.targetLabel;
            diffStats.textContent = '';
            if (revDiff.addedModuleCount) diffStats.append(mkEl('span', 'organism-diff-pill is-added', '+' + revDiff.addedModuleCount + ' new'));
            if (revDiff.modifiedModuleCount) diffStats.append(mkEl('span', 'organism-diff-pill is-modified', '~' + revDiff.modifiedModuleCount + ' mod'));
            if (revDiff.removedModuleCount) diffStats.append(mkEl('span', 'organism-diff-pill is-removed', '−' + revDiff.removedModuleCount + ' rem'));
            if (!revDiff.addedModuleCount && !revDiff.modifiedModuleCount && !revDiff.removedModuleCount) {
                diffStats.append(mkEl('span', 'organism-diff-pill is-neutral', 'No differences'));
            }
            if (revDiff.locDelta) {
                const sign = revDiff.locDelta > 0 ? '+' : '';
                diffStats.append(mkEl('span', 'organism-diff-pill ' + (revDiff.locDelta > 0 ? 'is-added' : 'is-removed'), sign + revDiff.locDelta + ' LOC'));
            }
            diffChangedOnlyBtn.classList.toggle('on', diffChangedOnly);
            diffChangedOnlyBtn.setAttribute('aria-pressed', String(diffChangedOnly));
            diffChangedOnlyBtn.textContent = diffChangedOnly ? '◉ Changes Only' : '◯ Changes Only';
        } else {
            diffBanner.hidden = true;
        }

        returnLiveBtn.hidden = live && !st.activeRecording && !st.comparison && !revDiff;
        refreshBtn.disabled = busy;
        testsDocsBtn.disabled = busy;

        // Refresh Atlas Layer filter dot & active pill colors for theme
        syncAtlasButtonsUI();

        // Live Flows dropdown
        const vitalFlows = (visibleModel && visibleModel.anatomy && visibleModel.anatomy.vitalFlows) || [];
        flowSelect.textContent = '';
        const allFlowOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        allFlowOpt.value = 'all';
        allFlowOpt.textContent = vitalFlows.length ? ('All Live Flows (' + vitalFlows.length + ')') : 'All Live Signals';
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
        let matchedSnapOpt = false;
        if (snapshots.length) {
            const ogSnap = document.createElement('optgroup');
            ogSnap.label = 'Saved Snapshots';
            snapshots.forEach(function (s) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = 'snap:' + s.snapshotId;
                const kindBadge = s.sourceKind === 'localEdits' ? '[Local edits] ' : '';
                const rev = s.gitRevision ? s.gitRevision.slice(0, 7) : 'snapshot';
                opt.textContent = kindBadge + rev + ' · ' + (s.moduleCount || 0) + ' modules, ' + (s.fileCount || 0) + ' files';
                if (!live && s.snapshotId === snapId) {
                    opt.selected = true;
                    matchedSnapOpt = true;
                }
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
                if (!live && !matchedSnapOpt && st.model && st.model.gitRevision === c.sha) {
                    opt.selected = true;
                    matchedSnapOpt = true;
                }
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
        noneOpt.textContent = recordings.length ? 'Live flow (no trace)' : 'No imported traces';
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

        const otherRecordings = recordings.filter(r => r.recordingId !== activeRecId);
        const cmpBId = st.comparison && st.comparison.recordingB ? st.comparison.recordingB.recordingId : '';
        cmpSelect.textContent = '';
        const cmpNone = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        cmpNone.value = '';
        if (!activeRecId) {
            cmpNone.textContent = 'Select a trace first';
            cmpSelect.title = 'Choose an active recording first to compare two traces on this snapshot';
        } else if (!otherRecordings.length) {
            cmpNone.textContent = 'No second recording';
            cmpSelect.title = 'Import another recording to compare';
        } else {
            cmpNone.textContent = 'Single trace (no compare)';
            cmpSelect.title = 'Compare with another recording on this exact source snapshot';
        }
        cmpSelect.append(cmpNone);
        otherRecordings.forEach(function (r) {
            const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            opt.value = r.recordingId;
            opt.textContent = r.name + ' (' + M.formatMs(r.durationMs) + ')' +
                (r.snapshotId !== st.activeRecording?.snapshotId ? ' [different source snapshot]' : '');
            if (r.recordingId === cmpBId) opt.selected = true;
            cmpSelect.append(opt);
        });
        cmpSelect.disabled = busy || !activeRecId || !otherRecordings.length;

        syncSecondaryBarVisibility();

        // Folder scope banner (DEC-011)
        if (isFolderFiltered && activeFolderScope) {
            folderBanner.hidden = false;
            const modCount = visibleModel ? (visibleModel.modules || []).length : 0;
            const fileCount = visibleModel ? (visibleModel.files || []).length : 0;
            const vesCount = visibleModel ? (visibleModel.moduleVessels || []).length : 0;
            folderBanner.textContent = 'Filtered to folder "' + activeFolderScope + '" — repository coordinates preserved (' +
                modCount + ' modules, ' + fileCount + ' files, ' + vesCount + ' internal channels)';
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
        statusPill.title = st.error || '';
        if (st.error) {
            statusPill.textContent = st.error;
            statusPill.className = 'organism-status is-error';
        } else if (st.building) {
            statusPill.textContent = st.status || 'Analyzing live architecture…';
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

        if (overlays.size && selection?.kind !== 'messageRoute' && visibleModel) {
            for (const view of participation().views) {
                const active = view.layers.filter(layer => overlays.has(layer));
                if (!active.length) continue;
                const btn = mkButton(active.map(layer => layerNames[layer]).join(' · '),
                    () => inspectMember(null, 'systemView', view), 'arch-btn organism-btn-xs');
                btn.dataset.mapSystem = view.id;
                legendBar.append(btn);
            }
            addItem('', '···', 'Static support');
            addItem('', '→', 'Possible route');
            return;
        }
        const stLegend = currentState();
        if (stLegend && stLegend.revisionDiff) {
            addItem('', '+', 'Added', dark ? M.DIFF_STATUS_META.added.colorDark : M.DIFF_STATUS_META.added.colorLight);
            addItem('', '~', 'Modified', dark ? M.DIFF_STATUS_META.modified.colorDark : M.DIFF_STATUS_META.modified.colorLight);
            addItem('', '−', 'Removed', dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight);
            addItem('', '○', 'Unchanged (dimmed)', dark ? M.DIFF_STATUS_META.unchanged.colorDark : M.DIFF_STATUS_META.unchanged.colorLight);
            return;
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
        // A system of the legend is a button: it picks that system alone (the toolbar filter set to it), so its
        // modules show through the organ shells; pressing it again, or Escape, shows every system.
        const picked = soloLayerId();
        const shares = M.organComposition({ moduleIds: (visibleModel?.modules || []).map(m => m.id) }, visibleModel?.anatomy).systems;
        Object.keys(M.SYSTEM_PALETTE).forEach(function (sysId) {
            const pal = M.systemPalette(sysId, dark);
            const share = shares.find(part => part.system === sysId);
            const layer = M.normalizeLayerId(sysId);
            const item = mkButton('', function () { soloAtlasLayer(layer, { toggleBackToAll: true }); },
                'organism-legend-item organism-legend-system');
            const icon = mkEl('span', 'organism-legend-sym', pal.icon);
            icon.style.color = pal.membrane;
            item.append(icon, document.createTextNode(pal.label), mkEl('span', 'organism-legend-count', String(share ? share.count : 0)));
            item.dataset.legendSystem = sysId;
            // A system with no module in this project stays in the legend, quiet, and is not a filter.
            item.disabled = !share;
            item.setAttribute('aria-pressed', String(picked === layer));
            item.title = picked === layer ? 'Show every system' : 'Show only ' + pal.label;
            legendBar.append(item);
        });
        legendBar.append(mkEl('span', 'organism-legend-sep', '|'));
        ['inProcess', 'messageBus', 'bridge', 'httpRpc', 'grpc', 'ipcQueue', 'storage', 'staticImport'].forEach(function (protoId) {
            const ps = M.protocolStyle(protoId, dark);
            addItem('', ps.symbol, ps.label, ps.color);
        });
        legendBar.append(mkEl('span', 'organism-legend-sep', '|'));
        addItem('is-port', '↘/↗', 'External I/O');
    }

    // Both source and recorded scenarios use occurrence IDs; elapsed tracks are
    // an additional view of a recording.
    function exploreButton(start) {
        const button = mkButton('Explore from source', () => {
            const loc = start.source;
            const fn = start.fnId ? visibleIdx.functionsById.get(start.fnId) : loc && start.precision !== 'file' &&
                visibleModel.functions.find(f => f.filePath === loc.filePath && f.sourceLocation.line <= loc.line &&
                    (f.sourceLocation.endLine || f.sourceLocation.line) >= loc.line);
            const tokens = fn && visibleModel.anatomy?.sites?.scenario?.bodies?.[fn.id];
            const site = loc && tokens?.find(token => token.source.line === loc.line);
            openScenario(fn ? { ...start, fnId: fn.id, anchor: site && { expression: site.expression, kind: site.kind } } : start);
        }, 'arch-btn');
        button.dataset.exploreSource = '';
        return button;
    }

    function startAt(entry) {
        return { label: entry.label, entryId: entry.id, signature: M.entrySignature(entry),
            source: entry.points[0]?.source };
    }

    function openScenario(start, example = null) {
        const st = currentState();
        scenarioRequest = { start, example, snapshot: visibleModel?.snapshotId };
        if (st?.activeRecording || st?.comparison) A.post('organismSelectRecording', {});
        else {
            syncScenario(true);
            if (selection?.kind === 'messageRoute') renderInspector();
            else chooseScenarioRow(scenarioStep);
        }
    }

    function resetScenario() {
        pauseScenario();
        scenario = null;
        scenarioStep = pendingStep = null;
        stepSelected = false;
        scenarioModel = null;
        scenarioRecord = null;
        collapsedCalls.clear();
        scenarioPane.replaceChildren();
        scenarioPane.hidden = true;
    }

    function syncScenario(force = false) {
        if (!visibleModel || !visibleIdx || currentState()?.loading || currentState()?.building) return;
        const st = currentState();
        const rec = st?.comparison ? (comparisonSide() === 'B' ? st.comparison.recordingB : st.comparison.recordingA) :
            st?.activeRecording;
        if (st?.comparison?.placementB && st.model.boundaries?.token !== visibleModel.boundaries?.token) {
            syncSceneData();
        }
        if (!rec && !scenarioRequest) {
            if (scenarioRecord && ['span', 'error', 'scenarioStep'].includes(selection?.kind)) {
                selection = null;
                sceneApi?.setSelection(null);
            }
            if (scenario) resetScenario();
            return;
        }
        if (!force && scenarioModel === visibleModel && scenarioRecord === rec) return;
        pauseScenario();
        const before = scenario?.byId.get(scenarioStep) || pendingStep;
        pendingStep = null;
        const previousModel = scenarioModel;
        const previousRecording = scenarioRecord?.recordingId;
        scenarioModel = visibleModel;
        scenarioRecord = rec;
        collapsedCalls.clear();
        if (rec) {
            const side = st?.comparison ? (rec === st.comparison.recordingA ? 'A' : 'B') : 'single';
            scenario = M.recordedScenario(st.model, rec, side);
            const picked = ['span', 'error', 'scenarioStep'].includes(selection?.kind);
            const sameRun = previousRecording === rec.recordingId;
            const wanted = picked ? selection.id : sameRun && before?.id;
            const available = (force || !previousRecording || sameRun) && scenario.byId.has(wanted);
            scenarioStep = available ? wanted : scenario.initial;
            if (picked) {
                const row = available && scenario.byId.get(wanted);
                missingSelection = row ? null : { name: 'recorded step · ' + wanted };
                selection = row ? stepHit(row) : null;
                sceneApi?.setSelection(selection);
            }
        } else {
            const { start, example, snapshot } = scenarioRequest;
            const isNewSnapshot = visibleModel.snapshotId !== snapshot || previousModel && previousModel !== visibleModel;
            const seed = { ...start };
            const index = participation();
            if (start.entryId && !index.byId.has(start.entryId) && index.signatures.get(start.signature)?.length !== 1) {
                seed.source = null;
                seed.precision = 'none';
            } else if (start.fnId && isNewSnapshot && !start.entryId) {
                const fn = visibleIdx.functionsById.get(start.fnId);
                const tokens = visibleModel.anatomy?.sites?.scenario?.bodies?.[start.fnId];
                const matches = start.anchor && tokens?.filter(token =>
                    token.expression === start.anchor.expression && token.kind === start.anchor.kind);
                seed.source = matches?.length === 1 ? matches[0].source : fn?.sourceLocation;
            } else if (isNewSnapshot && !start.entryId && !start.topic && !start.fnId) {
                const file = visibleModel.files.find(f => f.filePath === start.source?.filePath);
                seed.source = file?.sourceLocation;
                seed.precision = file ? 'file' : seed.moduleId ? 'module' : 'none';
            }
            const plan = M.simulationPlan(visibleModel, visibleIdx, index, seed);
            const fixture = visibleModel.snapshotId === snapshot && (scenarioRequest.fixture || example && plan?.defaults);
            const simulation = plan && fixture && plan.run(fixture);
            scenario = simulation && !simulation.errors.size ? simulation : M.sourceScenario(visibleModel, visibleIdx, index, seed);
            scenario.plan = plan;
            // Display ordinals can be reused for unrelated steps. Across revisions
            // require the same source owner and a unique operation in that file.
            const candidates = !force && !previousRecording && before && scenario.rows.filter(row =>
                row.kind === before.kind && row.label === before.label && row.fnId === before.fnId &&
                row.moduleId === before.moduleId && row.source?.filePath === before.source?.filePath);
            const exact = candidates && candidates.find(row => row.id === before.id &&
                row.source?.line === before.source?.line && row.entryId === before.entryId);
            const matched = exact || (candidates?.length === 1 && (before.fnId || before.source?.filePath || before.moduleId) && candidates[0]);
            scenarioStep = matched ? matched.id : scenario.initial;
            if (candidates && !matched) {
                const { id, kind, label, source, moduleId, fnId, entryId } = before;
                pendingStep = { id, kind, label, moduleId, fnId, entryId,
                    source: source && { filePath: source.filePath, line: source.line } };
                if (stepSelected) missingSelection = { name: 'scenario step · ' + label };
                scenarioStep = null;
            }
        }
        renderScenario();
    }

    function pauseScenario() {
        if (scenarioTimer) window.clearInterval(scenarioTimer);
        scenarioTimer = 0;
        if (scenarioPlay) scenarioPlay.textContent = 'Play';
    }

    function scenarioRows() {
        return scenario?.rows.filter(row => !row.groups.some(id => collapsedCalls.has(id))) || [];
    }

    function scenarioNeighbor(delta) {
        const rows = scenarioRows(), index = rows.findIndex(row => row.id === scenarioStep);
        return rows[index + delta];
    }

    function editSimulation(plan) {
        pauseScenario();
        const active = scenario;
        const saved = scenario.fixture || plan.defaults;
        const choices = new Map(saved.choices);
        const dialog = document.createElement('dialog');
        dialog.className = 'organism-simulation';
        dialog.setAttribute('aria-label', 'Simulate ' + plan.fn.name);
        const panel = mkEl('div', 'organism-simulation-panel');
        const outcomes = mkEl('div', 'organism-simulation-choices');
        const summary = mkEl('span', 'arch-muted');
        summary.setAttribute('role', 'status');
        function field(title, name, text, rows) {
            const label = document.createElement('label');
            const area = document.createElement('textarea');
            area.dataset.simulationField = name;
            area.spellcheck = false;
            area.rows = rows;
            area.maxLength = 16384;
            area.value = text;
            label.append(mkEl('strong', '', title), area);
            return { label, area };
        }
        const types = plan.inputs.map(arg => arg.name + ' · ' + arg.type).join(', ');
        const input = field('Arguments' + (types ? ' · ' + types : ''), 'input', saved.input, 2);
        const memory = field('Initial memory · named maps', 'memory', saved.memory, 1);
        const opaque = document.createElement('input');
        opaque.type = 'checkbox';
        opaque.checked = saved.opaque;
        opaque.dataset.simulationField = 'opaque';
        const toggle = document.createElement('label');
        toggle.className = 'organism-simulation-toggle';
        const untyped = plan.unresolved.map(arg => arg.name).join(', ');
        toggle.append(opaque, 'Opaque input' + (untyped ? ' for ' + untyped : '') + ' · do not propagate these fields');
        const run = mkButton('Run simulation', () => {
            const preview = refresh();
            if (preview.errors.size || scenario !== active) return;
            dialog.close();
            scenarioRequest.fixture = preview.fixture;
            scenarioRequest.snapshot = visibleModel.snapshotId;
            scenarioRequest.example = null;
            scenario = preview;
            scenario.plan = plan;
            collapsedCalls.clear();
            scenarioStep = preview.initial;
            renderScenario();
            chooseScenarioRow(scenarioStep);
        }, 'arch-btn organism-primary-btn');
        run.dataset.simulationRun = '';
        function refresh(editing = null) {
            const fixture = { input: input.area.value, memory: memory.area.value, opaque: opaque.checked, choices };
            const preview = plan.run(fixture);
            input.area.setAttribute('aria-invalid', String(preview.errors.has('input')));
            memory.area.setAttribute('aria-invalid', String(preview.errors.has('memory')));
            // Keep the active text area and selection while updating dependent choices.
            const keep = editing ? preview.controls.findIndex(item => item.id === editing.id) + 1 : 0;
            while (outcomes.childElementCount > keep) outcomes.lastElementChild.remove();
            if (keep) editing.area.setAttribute('aria-invalid', String(preview.errors.has(editing.id)));
            for (const item of preview.controls.slice(keep)) {
                const group = mkEl('div', 'organism-simulation-choice');
                const title = document.createElement('label');
                const select = document.createElement('select');
                select.dataset.simulationChoice = item.label;
                for (const mode of item.options) select.add(new Option(mode, mode, false, item.mode === mode));
                title.append(mkEl('strong', '', item.label), select);
                group.append(title, mkEl('span', 'arch-muted', M.siteKey(item.source)));
                const response = field(item.hint || 'Result · JSON', 'response', item.raw, 1);
                if (['Row', 'HTTP 200', 'HTTP 500', 'Success', 'Read value', 'Delivery order', 'Modeled result'].includes(item.mode)) {
                    group.append(response.label);
                    response.area.setAttribute('aria-invalid', String(preview.errors.has(item.id)));
                }
                const change = () => choices.set(item.id, { mode: select.value, raw: response.area.value });
                select.addEventListener('change', () => {
                    change();
                    refresh();
                    const next = outcomes.querySelectorAll('select')[preview.controls.indexOf(item)];
                    next?.focus({ preventScroll: true });
                });
                response.area.addEventListener('input', () => {
                    change();
                    refresh({ id: item.id, area: response.area });
                });
                outcomes.append(group);
            }
            const last = preview.rows.at(-1);
            summary.textContent = preview.errors.values().next().value ||
                (preview.rows.length + ' steps · ' + (last?.outcome || last?.label));
            summary.classList.toggle('organism-simulation-warning', !!preview.errors.size);
            run.disabled = !!preview.errors.size;
            return preview;
        }
        for (const element of [input.area, memory.area, opaque]) element.addEventListener('input', () => refresh());
        const actions = mkEl('div', 'organism-action-row');
        actions.append(mkButton('Cancel', () => dialog.close()), run);
        panel.append(mkEl('h3', '', 'Simulate · ' + plan.fn.name),
            mkEl('p', 'arch-muted', 'All entries are assumptions. JSON values stay in this view. No external operations run.'),
            input.label);
        if (plan.opaqueOnly || untyped) panel.append(toggle);
        if (plan.memory.length) panel.append(memory.label, mkEl('span', 'arch-muted', plan.memory.join(', ')));
        panel.append(mkEl('h4', '', 'Boundary and branch assumptions'), outcomes);
        const footer = mkEl('div', 'organism-simulation-footer');
        footer.append(summary, actions);
        dialog.append(panel, footer);
        dialog.addEventListener('close', () => dialog.remove(), { once: true });
        scenarioPane.append(dialog);
        refresh();
        dialog.showModal();
    }

    function renderScenario() {
        scenarioPane.replaceChildren();
        scenarioPane.hidden = !scenario;
        if (!scenario) return;
        const header = mkEl('div', 'organism-scenario-header');
        const title = mkEl('div', 'organism-scenario-title');
        title.append(mkEl('strong', '', scenario.mode + ' · ' + scenario.label),
            mkEl('span', 'arch-muted', scenario.revision));
        const control = (name, id, action) => {
            const button = mkButton(name, action, 'arch-btn');
            button.dataset.scenarioControl = id;
            return button;
        };
        const prev = control('Previous', 'previous', () => chooseScenarioRow(scenarioNeighbor(-1)?.id));
        const next = control('Next', 'next', () => chooseScenarioRow(scenarioNeighbor(1)?.id));
        scenarioPlay = control(scenarioTimer ? 'Pause' : 'Play', 'play', () => {
            if (scenarioTimer) { pauseScenario(); return; }
            pausePlayback();
            if (!scenarioNeighbor(1)) chooseScenarioRow(scenarioRows()[0]?.id);
            scenarioTimer = window.setInterval(() => {
                const step = scenarioNeighbor(1);
                if (!step) { pauseScenario(); return; }
                chooseScenarioRow(step.id, true);
            }, 700);
            scenarioPlay.textContent = 'Pause';
        });
        header.append(title, prev, scenarioPlay, next);
        if (scenario.plan) header.append(control(scenario.fixture ? 'Edit simulation' : 'Simulate', 'simulate',
            () => editSimulation(scenario.plan)));
        if (scenario.fixture) header.append(control('Explore from source', 'explore', () => openScenario(scenarioRequest.start)));
        if (!scenarioRecord) header.append(control('Close', 'close', () => {
            scenarioRequest = null;
            resetScenario();
            renderInspector();
        }));
        const hint = mkEl('div', 'organism-scenario-hint',
            scenario.fixture ? 'Simulation only · supplied assumptions and derived values. No external effects.' :
                'Rows follow display order. Branches show possible or observed causal links.');
        const sheet = mkEl('div', 'organism-scenario-lanes');
        const columns = new Map();
        for (const row of scenarioRows()) {
            if (!columns.has(row.lane)) {
                const column = mkEl('div', 'organism-scenario-lane');
                column.dataset.scenarioLane = row.lane;
                column.append(mkEl('strong', '', scenario.lanes.get(row.lane)));
                columns.set(row.lane, column);
                sheet.append(column);
            }
            const title = scenarioRecord ? [recordedTime(row.offsetMs), row.kind, row.label,
                row.span?.attemptNumber && 'Attempt ' + row.span.attemptNumber,
                row.boundary, row.event && row.outcome].filter(Boolean).join(' · ') : row.kind + ' · ' + row.label;
            const button = mkButton(title, () => chooseScenarioRow(row.id), 'arch-btn organism-scenario-row');
            button.dataset.scenarioRow = row.id;
            button.dataset.operation = row.kind;
            button.setAttribute('aria-current', String(row.id === scenarioStep));
            columns.get(row.lane).append(button);
        }
        const direction = mkEl('div', 'organism-step-direction');
        direction.setAttribute('aria-live', 'polite');
        scenarioPane.append(header, hint, direction, sheet);
        updateScenarioControls();
    }

    function updateScenarioControls() {
        const picker = scenarioPane.querySelector('[data-occurrences]');
        if (picker instanceof HTMLSelectElement) {
            picker.value = scenarioStep;
            if (!picker.value) picker.remove();
        }
        const direction = scenarioPane.querySelector('.organism-step-direction');
        const row = scenario?.byId.get(scenarioStep);
        if (direction) {
            const parents = row?.parents.map(id => scenario.byId.get(id)?.label).filter(Boolean) || [];
            const origin = row?.from && row?.to ? row.from + ' → ' + row.to + ' · ' :
                parents.length ? parents.join(' + ') + ' → ' : '';
            direction.textContent = row ? 'Current · ' + origin + row.kind + ' · ' + row.label :
                'No selected step · choose a row in this snapshot.';
        }
        for (const button of scenarioPane.querySelectorAll('[data-scenario-row]')) {
            button.setAttribute('aria-current', String(button.getAttribute('data-scenario-row') === scenarioStep));
        }
        for (const [id, delta] of [['previous', -1], ['next', 1]]) {
            const button = scenarioPane.querySelector('[data-scenario-control="' + id + '"]');
            if (button instanceof HTMLButtonElement) button.disabled = !scenarioNeighbor(Number(delta));
        }
    }

    function stepHit(row) {
        if (row.span) return { kind: 'span', id: row.id, item: row.span, side: row.side };
        if (row.gap) return { kind: 'scenarioStep', id: row.id, item: row };
        const entry = row.entryId && participation().byId.get(row.entryId);
        if (entry) return { kind: 'systemSite', id: entry.id, item: entry, organId: entry.points[0]?.home?.id };
        const cut = cutawayId && findOrgan(cutawayId);
        if (cut && row.source) {
            const detail = M.atlasAnatomy(visibleModel, visibleIdx, cut);
            const cell = detail.cells.find(c => c.fn?.id === row.fnId || c.roles.some(r =>
                r.site.filePath === row.source.filePath && r.site.line === row.source.line));
            if (cell) return { kind: 'atlasCell', id: cell.id, item: cell, organId: cut.id };
        }
        const item = visibleIdx.functionsById.get(row.fnId) ||
            visibleModel.files.find(f => f.filePath === row.source?.filePath) || visibleIdx.modulesById.get(row.moduleId);
        const kind = item === visibleIdx.functionsById.get(row.fnId) ? 'function' :
            item === visibleIdx.modulesById.get(row.moduleId) ? 'module' : 'file';
        return item ? { kind, id: item.id, item } : { kind: 'scenarioStep', id: row.id, item: row };
    }

    function chooseScenarioRow(id, playing = false) {
        const row = scenario?.byId.get(id);
        if (!row) return;
        if (!playing) pauseScenario();
        pendingStep = null;
        scenarioStep = id;
        updateScenarioControls();
        if (row.span || row.gap) {
            pausePlayback();
            seekTo(row.offsetMs);
        }
        const hit = stepHit(row);
        if (hit.kind === 'systemSite') overlays.add(hit.item.layer);
        const moduleId = hit.item?.moduleId || hit.item?.points?.[0]?.moduleId ||
            (row.span && M.spanTargetInfo(row.span).moduleId);
        if (cutawayId && moduleId && organOfModule(moduleId, row.fnId)?.id !== cutawayId) dismissCutaway();
        selectAndInspect(hit, { focusCamera: true, fromScenario: true });
        const pinned = row.fnId && participation().homes.get(row.fnId);
        if (pinned && !cutawayId) {
            sceneApi?.focusModule(pinned.moduleIds[0]);
        } else if (row.span && !cutawayId && row.span.resolution?.fileId && visibleIdx.filesById.has(row.span.resolution.fileId)) {
            sceneApi?.focusFile(row.span.resolution.fileId);
        } else if (moduleId && !cutawayId && (hit.kind === 'systemSite' || hit.kind === 'span')) sceneApi?.focusModule(moduleId);
        inspectorBody.scrollTop = 0;
        for (const button of scenarioPane.querySelectorAll('[data-scenario-row][aria-current="true"]')) {
            button.scrollIntoView({ block: 'nearest', inline: 'nearest' });
        }
    }

    function syncScenarioFromMap(hit) {
        if (!scenario || !hit) return;
        if (hit.kind === 'span' && currentState()?.comparison && scenarioRecord &&
            scenarioRecord.recordingId !== currentState().comparison['recording' + hit.side]?.recordingId) {
            syncScenario(true);
        }
        const choices = M.mapOccurrences(scenario.rows, hit);
        scenarioPane.querySelector('[data-occurrences]')?.remove();
        if (!choices.length) return;
        const selected = choices.find(row => row.id === scenarioStep) || choices[0];
        pauseScenario();
        if (scenarioRecord) {
            pausePlayback();
            seekTo(selected.offsetMs);
        }
        for (const group of selected.groups) collapsedCalls.delete(group);
        scenarioStep = selected.id;
        renderScenario();
        if (choices.length > 1) {
            const picker = document.createElement('select');
            picker.className = 'organism-select';
            picker.dataset.occurrences = '';
            picker.setAttribute('aria-label', 'Occurrences at this site');
            for (const [i, row] of choices.entries()) {
                const label = [String(i + 1) + ' of ' + choices.length, row.kind, row.label,
                    scenario.lanes.get(row.lane), scenarioRecord && recordedTime(row.offsetMs)].filter(Boolean).join(' · ');
                picker.add(new Option(label, row.id, false, row.id === scenarioStep));
            }
            picker.addEventListener('change', () => {
                const row = scenario.byId.get(picker.value);
                if (row.groups.some(group => collapsedCalls.has(group))) {
                    for (const group of row.groups) collapsedCalls.delete(group);
                    renderScenario();
                }
                chooseScenarioRow(row.id);
            });
            scenarioPane.querySelector('.organism-scenario-header').append(picker);
        }
        scenarioPane.querySelector('[aria-current="true"]')?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
    }

    function recordedTime(ms) {
        return Number.isFinite(ms) ? Number(ms.toFixed(6)) + ' ms' : 'Unknown time';
    }

    function chooseRecordedOccurrence(id, side) {
        if (currentState()?.comparison && side && side !== selection?.side) {
            selection = { kind: 'span', id, side };
            syncScenario(true);
        }
        const row = scenario?.byId.get(id);
        if (!row) return;
        if (row.groups.some(group => collapsedCalls.delete(group))) renderScenario();
        chooseScenarioRow(id);
    }

    function appendRecordedMetadata(card, entries) {
        const meta = mkSection('Metadata', entries.length, false);
        meta.details.dataset.recordedMetadata = '';
        for (const item of entries) meta.body.append(factRow(item.label, item.value + (item.type ? ' · ' + item.type : '')));
        card.append(meta.details);
    }

    function recordedFacts(card, row, pairedCrossing) {
        if (row.gap) {
            card.append(factRow('Unobserved interval', recordedTime(row.offsetMs) + ' → ' + recordedTime(row.gap.endOffsetMs)));
            if (row.gap.parentSpanKey) card.append(factRow('Within span', row.gap.parentSpanKey));
            return;
        }
        const span = row.span;
        card.append(factRow('Elapsed', row.event ? recordedTime(row.offsetMs) :
            recordedTime(row.offsetMs) + ' → ' + recordedTime(span.endOffsetMs)),
            factRow('Span', span.spanKey), factRow('Span status', span.statusCode || 'Unknown'),
            factRow('Source precision', row.precision === 'none' ? 'Observed · no unique source' : row.precision));
        if (span.attemptNumber) card.append(factRow('Attempt', String(span.attemptNumber)));
        if (span.retryOfSpanKey) card.append(factRow('Retry of', span.retryOfSpanKey));
        if (span.parentSpanId) card.append(factRow('Parent', span.traceId + ':' + span.parentSpanId));
        if (!row.event || pairedCrossing) return;
        card.append(factRow('Operation', span.name), factRow('Message ID', row.event.messageId || 'Unavailable'));
        for (const link of row.delivery) {
            card.append(factRow('Delivery · ' + link.causalKind,
                recordedTime(link.sendOffsetMs) + ' → ' + recordedTime(link.receiveOffsetMs)));
        }
        if (!row.before.length && !row.after.length) card.append(factRow('Payload', 'Unavailable · metadata only'));
        appendRecordedMetadata(card, row.metadata);
    }

    function matchingSpanPair(cmp, spanKey, side) {
        return cmp?.pairs.find(pair => pair['spanKey' + side] === spanKey);
    }

    function pairedCrossing(row, cmp) {
        const pair = matchingSpanPair(cmp, row.span.spanKey, row.side);
        const crossing = pair?.crossings?.find(match => match['eventId' + row.side] === row.id);
        if (!crossing) return null;
        const card = mkEl('section', 'organism-recording-pair');
        card.dataset.pairedCrossing = '';
        card.append(mkEl('h5', '', 'Paired crossing'));
        for (const side of ['A', 'B']) {
            const recording = cmp['recording' + side];
            const span = recording.spans.find(item => item.spanKey === pair['spanKey' + side]);
            const eventId = crossing['eventId' + side];
            const event = span?.events.find((item, index) =>
                (item.occurrenceId || span.spanKey + ':event:' + index) === eventId);
            if (!event) continue;
            const { fields, metadata } = M.capturedMessage(span, event);
            const run = mkEl('div', 'organism-recording-side');
            run.dataset.comparisonSide = side;
            run.append(mkButton('Run ' + side + ' · ' + recording.name, () => chooseRecordedOccurrence(eventId, side), 'arch-btn'),
                factRow('Elapsed', recordedTime(event.offsetMs)), factRow('Span status', span.statusCode),
                factRow('Occurrence', eventId), factRow('Message ID', event.messageId || 'Unavailable'));
            const sent = event.kind === 'messageSend';
            const links = (recording.messageLinks || []).filter(link => (sent ? link.sendEventId : link.receiveEventId) === eventId);
            run.append(factRow('Crossing', links.length ? 'Observed delivery · ' + links.map(link => link.causalKind).join(', ') :
                sent ? 'Observed send · no confirmed receive' : 'Observed receipt · source send unresolved'));
            if (!fields.length) run.append(factRow('Payload', 'Unavailable · metadata only'));
            for (const { name, result } of crossing.fields) {
                const claims = fields.filter(field => field.expression === name);
                const field = mkSection(name, claims.length ? M.previewValue(claims[0]) : 'Unavailable', true);
                field.details.dataset.payloadField = name;
                field.details.dataset.capture = claims[0]?.status || 'unavailable';
                for (const claim of claims) {
                    field.body.append(factRow('Capture', claim.status), factRow('Type', claim.type));
                    for (const reason of claim.evidence) field.body.append(factRow('Binding', reason));
                }
                if (!claims.length) field.body.append(factRow('Capture', 'Unavailable'), factRow('Binding', 'No binding evidence'));
                field.body.append(factRow('Comparison', result === 'changed' ? 'Value changed' :
                    result === 'unchanged' ? 'Same recorded value' : 'Insufficient evidence'));
                field.details.dataset.payloadComparison = result;
                run.append(field.details);
            }
            appendRecordedMetadata(run, metadata);
            card.append(run);
        }
        return card;
    }

    function renderScenarioStep(row) {
        const card = mkEl('section', 'organism-scenario-detail');
        card.dataset.scenarioSelected = row.id;
        card.append(mkEl('h4', '', row.kind + ' · ' + row.label), factRow('Evidence', row.origin));
        const comparison = currentState()?.comparison;
        const paired = comparison && row.event ? pairedCrossing(row, comparison) : null;
        if (row.span || row.gap) recordedFacts(card, row, paired);
        if (!row.gap) card.append(factRow('Participants', (row.from || 'Unknown origin') + (row.to ? ' → ' + row.to : '')),
            factRow('Mechanism', row.mechanism || row.kind));
        if (row.outcome) card.append(factRow('Outcome', row.outcome));
        if (row.state) card.append(factRow('State', row.state));
        if (row.frame) {
            const memory = mkEl('div', 'organism-simulation-memory');
            memory.dataset.simulationMemory = '';
            memory.append(factRow('Memory after step', M.previewValue({ representation: JSON.stringify(row.frame) })));
            const next = scenario.rows[scenario.rows.indexOf(row) + 1];
            if (next?.state && next.before?.length) memory.append(factRow('Before next write',
                next.before[0].expression + ' · ' + M.previewValue(next.before[0])));
            card.append(memory);
        }
        if (row.source) card.append(factButton(M.fact('Open source', row.source, row.precision || 'line',
            row.observed ? 'Observation' : 'Source code'), scenario.snapshot));
        else if (!row.span && !row.gap) card.append(factRow('Source precision', row.precision || 'No unique source address'));
        if (paired) card.append(paired);
        else if (comparison && row.event) card.append(factRow('Crossing comparison', 'No unique event with the same direction and destination in the paired step'));
        const stages = paired || row.gap || row.span && !row.event ? [] : [['Before', row.before], ['After', row.after]];
        for (const [label, values] of stages) {
            const detail = mkSection(label, values?.length || 'Unavailable', true);
            for (const item of values || []) {
                const field = mkSection(item.expression || item.type || 'Value', M.previewValue(item), !!row.event);
                if (row.event) {
                    field.details.dataset.payloadField = item.expression;
                    field.details.dataset.capture = item.status;
                    field.body.append(factRow('Capture', item.status));
                    for (const reason of item.evidence) field.body.append(factRow('Binding', reason));
                }
                if (item.type) field.body.append(factRow('Type', item.type));
                if (item.destination) field.body.append(factRow('Destination', item.destination));
                field.body.append(factRow('Origin', item.origin));
                if (item.note) field.body.append(factRow('Fields', item.note));
                detail.body.append(field.details);
            }
            card.append(detail.details);
        }
        for (const [label, ids] of [['Causes', row.parents], ['Consequences', scenario.children.get(row.id) || []]]) {
            const list = mkSection(label, ids.length || 'None linked', false);
            list.details.dataset.scenarioDirection = label.toLowerCase();
            for (const id of ids) {
                const target = scenario.byId.get(id);
                if (target) list.body.append(mkButton(target.kind + ' · ' + target.label, () => {
                    for (const group of target.groups) collapsedCalls.delete(group);
                    renderScenario();
                    chooseScenarioRow(id);
                }, 'arch-btn'));
            }
            card.append(list.details);
        }
        if (scenario.rows.some(step => step.groups.includes(row.id))) {
            const collapsed = collapsedCalls.has(row.id);
            const button = mkButton(collapsed ? 'Expand call' : 'Collapse call', () => {
                if (collapsed) collapsedCalls.delete(row.id);
                else collapsedCalls.add(row.id);
                renderScenario();
                renderInspector();
                inspectorBody.querySelector('[data-collapse-call]')?.focus({ preventScroll: true });
            }, 'arch-btn');
            button.dataset.collapseCall = '';
            card.append(button);
        }
        inspectorBody.append(card);
    }

    // ------------------------------------------------------------------ Playback & Comparison Timeline

    function syncTimelineStructure() {
        const st = currentState();
        const cmp = st && st.comparison;
        const rec = st && st.activeRecording;

        if (!cmp && !rec) {
            pausePlayback();
            timelineWrap.hidden = true;
            tlTracks.replaceChildren();
            tlSummaryBadges.replaceChildren();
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
        const tlKey = (st.model?.boundaries?.token || '') + (cmp
            ? ('cmp|' + (cmp.snapshotId || '') + '|' + cmp.recordingA.recordingId + '|' + cmp.recordingB.recordingId + '|' + nextDur)
            : ('rec|' + rec.recordingId + '|' + rec.importedAt + '|' + nextDur));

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
            const boundaries = M.recordedBoundaries(stateForSide(laneKind).model, recording);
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
                bar.dataset.recordingSide = laneKind;
                bar.dataset.startMs = String(span.startOffsetMs || 0);
                bar.dataset.endMs = String(span.endOffsetMs || 0);
                placeBar(bar, span.startOffsetMs || 0, span.endOffsetMs || 0);
                const prefix = span.isWaitingInterval ? '⏳ ' : (span.isRetryAttempt ? '↻#' + (span.attemptNumber || 2) + ' ' : '');
                const boundary = boundaries.get(span.spanKey) || '';
                bar.dataset.boundaryLabel = boundary;
                if (span.parentSpanId) bar.dataset.parentSpan = span.parentSpanId;
                bar.textContent = prefix + (span.name || span.spanKey) + ' · ' + boundary;
                bar.title = (span.serviceName ? span.serviceName + ' · ' : '') + (span.name || '') +
                    ' [' + M.formatMs(span.startOffsetMs) + ' → ' + M.formatMs(span.endOffsetMs) + ', ' + M.formatMs(span.durationMs) + ']' +
                    (span.isWaitingInterval ? ' (wait: ' + (span.waitKind || 'recorded') + ')' : '') +
                    (span.isRetryAttempt ? ' (retry attempt #' + (span.attemptNumber || 2) + ')' : '') +
                    (span.statusCode === 'error' ? ' — ERROR: ' + (span.statusMessage || '') : '') +
                    (!target.mapped ? ' — Observed (unmapped)' : '') + ' · ' + boundary;
                bar.setAttribute('aria-label', bar.title);
                bar.addEventListener('click', () => chooseRecordedOccurrence(span.spanKey, laneKind));
                track.append(bar);

                (span.events || []).forEach(function (ev, i) {
                    if (ev.kind !== 'messageSend' && ev.kind !== 'messageReceive') return;
                    const id = ev.occurrenceId || span.spanKey + ':event:' + i;
                    const tick = mkButton(ev.kind === 'messageSend' ? '↗' : '↘', () => chooseRecordedOccurrence(id, laneKind),
                        'organism-msg-tick ' + (ev.kind === 'messageSend' ? 'is-send' : 'is-recv'));
                    tick.dataset.messageEvent = id;
                    tick.style.left = Math.max(0, Math.min(99.5, ((ev.offsetMs || 0) / spanDenom) * 100)) + '%';
                    tick.title = (ev.kind === 'messageSend' ? 'Message Send' : 'Message Receive') +
                        (ev.destination ? ' (' + ev.destination + ')' : '') + ' @ ' + M.formatMs(ev.offsetMs);
                    tick.setAttribute('aria-label', tick.title);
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
            if (unmappedA.length) {
                populateSpanTrack(createLane('● Run A · unmapped', 'is-run-a'), cmp.recordingA, 'A', false, onlyAKeys);
            }
            if (unmappedB.length) {
                populateSpanTrack(createLane('◆ Run B · unmapped', 'is-run-b'), cmp.recordingB, 'B', false, onlyBKeys);
            }

            tlSummaryBadges.append(mkEl('span', 'organism-tl-pill is-shared', (cmp.pairs || []).length + ' paired'));
            if ((cmp.onlyInA || []).length) {
                tlSummaryBadges.append(mkEl('span', 'organism-tl-pill is-run-a', cmp.onlyInA.length + ' unpaired A'));
            }
            if ((cmp.onlyInB || []).length) {
                tlSummaryBadges.append(mkEl('span', 'organism-tl-pill is-run-b', cmp.onlyInB.length + ' unpaired B'));
            }
            const unpairedCount = onlyAKeys.size + onlyBKeys.size +
                M.unpairedMessageEvents(cmp, 'A').length + M.unpairedMessageEvents(cmp, 'B').length;
            if (unpairedCount) {
                const button = mkButton(unpairedCount + ' unpaired', () => {
                    pausePlayback();
                    selectAndInspect({ kind: 'unpaired', id: 'unpaired', item: cmp }, { focusCamera: false });
                }, 'organism-tl-pill', 'Inspect unpaired occurrences and their recorded outcomes');
                button.dataset.unpairedOccurrences = '';
                tlSummaryBadges.append(button);
            }
            if (divergences.length) {
                const jumpDivBtn = mkButton('✦ First divergence', function () {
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
                }, 'organism-tl-pill is-divergence', 'Jump to first supported divergence');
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
                gaps.forEach(function (gap, i) {
                    const gEl = mkButton('Observation gap', () => chooseScenarioRow(gap.id || 'gap-' + i), 'organism-gap-bar');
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
                    syncScenarioFromMap(selection);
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
            evaluatedComparison.runA.activeSpans.forEach(function (s) { activeKeys.add('A:' + s.spanKey); });
            evaluatedComparison.runB.activeSpans.forEach(function (s) { activeKeys.add('B:' + s.spanKey); });
        } else if (evaluatedPlayback) {
            evaluatedPlayback.activeSpans.forEach(function (s) { activeKeys.add('single:' + s.spanKey); });
        }
        const activeBoundaries = new Set();
        const bars = tlTracks.querySelectorAll('.organism-span-bar');
        for (let i = 0; i < bars.length; i++) {
            const bar = /** @type {HTMLElement} */ (bars[i]);
            const active = activeKeys.has(bar.dataset.recordingSide + ':' + bar.dataset.spanKey);
            bar.classList.toggle('is-active', active);
            if (active && bar.dataset.parentSpan && bar.dataset.boundaryLabel) activeBoundaries.add(bar.dataset.boundaryLabel);
        }

        if (!['span', 'error'].includes(selection?.kind) || isPlaying && cmp) {
            const calls = Array.from(activeBoundaries);
            const title = calls.slice(0, 2).join('  /  ') + (calls.length > 2 ? ' +' + (calls.length - 2) : '');
            callBoundary.hidden = !title;
            if (callBoundary.textContent !== title) callBoundary.textContent = title;
        }
        if (sceneApi) {
            sceneApi.setPlaybackState(evaluatedPlayback, evaluatedComparison);
        }
    }

    /** @param {number} ms */
    function seekTo(ms) {
        applyTimelineInstant(ms);
    }

    // The elapsed controls and the occurrence sheet share the same inspector.
    // Explicit row picks can distinguish simultaneous events at identical times.
    function seekRecording(ms) {
        seekTo(ms);
        if (!scenarioRecord || currentState()?.comparison) return;
        if (!isPlaying) pauseScenario();
        const row = scenario.rows.findLast(r => r.offsetMs <= playbackMs &&
            (r.event || (r.span || r.gap).endOffsetMs >= playbackMs));
        if (!row || row.id === scenarioStep && selection?.id === row.id) return;
        for (const group of row.groups) {
            if (collapsedCalls.delete(group)) renderScenario();
        }
        scenarioStep = row.id;
        updateScenarioControls();
        selectAndInspect(stepHit(row), { focusCamera: false, fromScenario: true });
    }

    function startPlayback() {
        if (isPlaying || (!evaluatedPlayback && !evaluatedComparison)) return;
        pauseScenario();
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
                seekRecording(playbackDurationMs);
                pausePlayback();
                return;
            }
            seekRecording(next);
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

    // ------------------------------------------------------------------ Focus: arrangement, Active set, search, signal

    /** The kinds of elements that can be marked Active. */
    const ACTIVE_KINDS = ['module', 'file', 'function', 'externalExchange', 'messageBus'];
    /** The kinds a signal can start from. */
    const SIGNAL_ORIGIN_KINDS = ['module', 'file', 'function'];

    /** The selected element as an Active entry, when its kind can be one. */
    function selectionEntry() {
        if (!selection || !selection.id || ACTIVE_KINDS.indexOf(selection.kind) < 0) return null;
        return { kind: String(selection.kind), id: String(selection.id) };
    }

    /** @param {{ kind: string, id: string }} entry */
    function entryName(entry) {
        if (!entry || !visibleModel || !visibleIdx) return entry ? entry.id : '';
        if (entry.kind === 'module') {
            const mod = visibleIdx.modulesById.get(entry.id);
            return mod ? mod.name : entry.id;
        }
        if (entry.kind === 'file') {
            const file = visibleIdx.filesById.get(entry.id);
            return file ? file.name : entry.id;
        }
        if (entry.kind === 'function') {
            const fn = visibleIdx.functionsById.get(entry.id);
            return fn ? (fn.qualifiedName || fn.name) : entry.id;
        }
        const anatomy = visibleModel.anatomy || {};
        if (entry.kind === 'externalExchange') {
            const ex = (anatomy.externalExchanges || []).find(function (/** @type {any} */ e) { return e.id === entry.id; });
            return ex ? (ex.peerName || ex.id) : entry.id;
        }
        if (entry.kind === 'messageBus') {
            const bus = (anatomy.messageBuses || []).find(function (/** @type {any} */ b) { return b.id === entry.id; });
            return bus ? bus.displayName : entry.id;
        }
        return entry.id;
    }

    /** @param {{ kind: string, id: string }} entry */
    function entryItem(entry) {
        if (!entry || !visibleModel || !visibleIdx) return null;
        if (entry.kind === 'module') return visibleIdx.modulesById.get(entry.id) || null;
        if (entry.kind === 'file') return visibleIdx.filesById.get(entry.id) || null;
        if (entry.kind === 'function') return visibleIdx.functionsById.get(entry.id) || null;
        const anatomy = visibleModel.anatomy || {};
        const list = entry.kind === 'externalExchange' ? (anatomy.externalExchanges || []) : (anatomy.messageBuses || []);
        return list.find(function (/** @type {any} */ e) { return e.id === entry.id; }) || null;
    }

    // ---- Active set (kept per project)

    function activeStorageKey() {
        return 'markview-organism-active:' + normRoot(payload && payload.root);
    }

    function loadActiveEntries() {
        const key = activeStorageKey();
        if (key === loadedActiveKey) return;
        loadedActiveKey = key;
        activeEntries.clear();
        activeOnly = false;
        try {
            const raw = JSON.parse(localStorage.getItem(key) || '[]');
            if (Array.isArray(raw)) {
                raw.forEach(function (/** @type {any} */ e) {
                    if (e && typeof e.kind === 'string' && typeof e.id === 'string' && ACTIVE_KINDS.indexOf(e.kind) >= 0) {
                        activeEntries.set(M.activeKey(e.kind, e.id), { kind: e.kind, id: e.id });
                    }
                });
            }
        } catch (_e) { /* a damaged list starts empty */ }
        if (sceneApi) sceneApi.setActiveMarks(new Set(activeEntries.keys()));
    }

    function saveActiveEntries() {
        try {
            localStorage.setItem(activeStorageKey(), JSON.stringify(Array.from(activeEntries.values())));
        } catch (_e) { /* storage may be unavailable */ }
    }

    /** @param {{ kind: string, id: string }|null} entry */
    function isEntryActive(entry) {
        return Boolean(entry && activeEntries.has(M.activeKey(entry.kind, entry.id)));
    }

    function activeChanged() {
        saveActiveEntries();
        if (!activeEntries.size) activeOnly = false;
        if (sceneApi) sceneApi.setActiveMarks(new Set(activeEntries.keys()));
        applyFocus({ autoZoom: activeOnly });
        syncFocusBar();
        renderInspector();
    }

    /** @param {{ kind: string, id: string }} entry */
    function toggleActive(entry) {
        const key = M.activeKey(entry.kind, entry.id);
        if (activeEntries.has(key)) activeEntries.delete(key);
        else activeEntries.set(key, { kind: entry.kind, id: entry.id });
        activeChanged();
    }

    /** Mark an element and everything directly linked to it. @param {{ kind: string, id: string }} entry */
    function addLinkedToActive(entry) {
        if (!visibleModel) return;
        activeEntries.set(M.activeKey(entry.kind, entry.id), { kind: entry.kind, id: entry.id });
        M.linkedEntries(visibleModel, visibleIdx, entry).forEach(function (/** @type {{ kind: string, id: string }} */ linked) {
            activeEntries.set(M.activeKey(linked.kind, linked.id), linked);
        });
        activeChanged();
    }

    function clearActive() {
        activeEntries.clear();
        activeChanged();
    }

    /** @param {boolean} on */
    function setActiveOnly(on) {
        activeOnly = Boolean(on) && activeEntries.size > 0;
        applyFocus({ autoZoom: true });
        syncFocusBar();
        renderInspector();
    }

    // ---- Arrangement

    /** @param {string} mode */
    function setArrangeMode(mode) {
        if (mode === arrangeMode) return;
        arrangeMode = mode;
        arrangeCache = null;
        syncSceneData();
        syncFocusBar();
        renderInspector();
    }

    // ---- Pinned focus: one organ, one bus or one subject

    /** @param {string} label @param {any} focus */
    function pinFocus(label, focus) {
        pinnedFocus = { label: label, focus: focus };
        applyFocus({ autoZoom: true });
        syncFocusBar();
        renderInspector();
    }

    function clearPinnedFocus() {
        pinnedFocus = null;
        applyFocus({ autoZoom: true });
        syncFocusBar();
        renderInspector();
    }

    // ---- Search: names in the page, file contents in the app

    function searchChanged() {
        const q = searchQuery.trim();
        if (contentSearchTimer) {
            window.clearTimeout(contentSearchTimer);
            contentSearchTimer = 0;
        }
        if (q.length < 2) {
            contentSearchPending = '';
            if (contentSearch) {
                contentSearch = null;
                A.post('organismSearchContent', { query: '' });
            }
        } else if (!contentSearch || contentSearch.query.toLowerCase() !== q.toLowerCase()) {
            contentSearchPending = q;
            contentSearchTimer = window.setTimeout(function () {
                contentSearchTimer = 0;
                A.post('organismSearchContent', { query: q });
            }, 280);
        }
        recomputeSearch(true);
    }

    /** @param {boolean} zoom */
    function recomputeSearch(zoom) {
        const q = searchQuery.trim();
        if (!q || !visibleModel) {
            searchState = null;
        } else {
            const hits = contentSearch && contentSearch.query.toLowerCase() === q.toLowerCase() ? contentSearch.hits : [];
            searchState = M.searchFocus(visibleModel, visibleIdx, q, hits);
        }
        applyFocus({ autoZoom: zoom && Boolean(!searchState || searchState.total) });
        syncFocusBar();
        renderInspector();
    }

    function clearSearch() {
        searchQuery = '';
        searchInput.value = '';
        searchClearBtn.hidden = true;
        searchListOpen = false;
        searchChanged();
    }

    /**
     * Swift → JS: the files whose text holds the query (`window.setOrganismContentSearch(rootPath, result)`).
     * @param {string} rootPath
     * @param {any} result
     */
    function setContentSearch(rootPath, result) {
        if (normRoot(rootPath) !== normRoot(payload && payload.root)) return;
        if (result?.snapshotId && result.snapshotId !== currentSnapshotId()) return;
        if (result?.query && result.query.toLowerCase() !== searchQuery.trim().toLowerCase()) return;
        contentSearch = result
            ? {
                query: String(result.query || ''),
                hits: Array.isArray(result.hits) ? result.hits : [],
                truncated: Boolean(result.truncated),
                error: result.error ? String(result.error) : null
            }
            : null;
        if (contentSearch && contentSearchPending.toLowerCase() === contentSearch.query.toLowerCase()) contentSearchPending = '';
        if (searchQuery.trim()) {
            const focused = document.activeElement;
            const inResults = inspectorBody.contains(focused);
            const index = inResults && controlsIn(inspectorBody).indexOf(focused);
            recomputeSearch(searchListOpen);
            if (inResults) controlsIn(inspectorBody)[index]?.focus();
        }
    }

    // ---- Signal: what an element reaches, one step after another

    function signalGraph() {
        if (signalGraphModel !== visibleModel) {
            signalGraphModel = visibleModel;
            signalGraphCache = M.buildSignalGraph(visibleModel);
        }
        return signalGraphCache;
    }

    function stopSignalTimer() {
        if (signal && signal.timer) {
            window.clearInterval(signal.timer);
            signal.timer = 0;
        }
    }

    /** @param {{ kind: string, id: string }} entry */
    function startSignal(entry) {
        if (!entry || !visibleModel || SIGNAL_ORIGIN_KINDS.indexOf(entry.kind) < 0) return;
        stopSignalTimer();
        signal = { origin: { kind: entry.kind, id: entry.id }, propagation: null, step: 0, timer: 0 };
        recomputeSignal(false);
    }

    /** @param {boolean} keepStep */
    function recomputeSignal(keepStep) {
        if (!signal) return;
        signal.propagation = M.propagateSignal(signalGraph(), visibleIdx, signal.origin, {
            kinds: signalKinds, direction: signalDirection, maxSteps: 24
        });
        const count = signal.propagation.steps.length;
        // A new trace opens on its first hop: the origin alone shows nothing of where the signal goes.
        signal.step = keepStep ? Math.max(0, Math.min(signal.step, count - 1)) : Math.min(1, Math.max(0, count - 1));
        applyFocus({ autoZoom: true });
        syncFocusBar();
        renderInspector();
    }

    /** @param {number} step */
    function setSignalStep(step) {
        if (!signal || !signal.propagation) return;
        const count = signal.propagation.steps.length;
        const next = Math.max(0, Math.min(count - 1, step));
        if (next === signal.step) return;
        signal.step = next;
        applyFocus({ autoZoom: true });
        syncFocusBar();
        renderInspector();
    }

    function toggleSignalPlay() {
        if (!signal || !signal.propagation) return;
        if (signal.timer) {
            stopSignalTimer();
            syncFocusBar();
            return;
        }
        const count = signal.propagation.steps.length;
        if (signal.step >= count - 1) setSignalStep(0);
        signal.timer = window.setInterval(function () {
            if (!signal || !signal.propagation) return;
            if (signal.step >= signal.propagation.steps.length - 1) {
                stopSignalTimer();
                syncFocusBar();
                return;
            }
            setSignalStep(signal.step + 1);
        }, 1500);
        syncFocusBar();
    }

    function stopSignal() {
        stopSignalTimer();
        signal = null;
        signalFrameCache = null;
        applyFocus({ autoZoom: true });
        syncFocusBar();
        renderInspector();
    }

    // ---- One focus at a time

    /** What limits the view now: a signal, then a search, then a pinned group, then Active only. */
    function currentFocusLayer() {
        if (signal && signal.propagation) return 'signal';
        if (searchState && searchQuery.trim().length >= 2) return 'search';
        if (pinnedFocus) return 'pinned';
        if (activeOnly && activeEntries.size) return 'active';
        return null;
    }

    /** @param {{ autoZoom?: boolean }=} opts */
    /** @type {any} */ let atlasFocus = null;

    function applyFocus(opts) {
        const layer = currentFocusLayer();
        /** @type {any} */ let focus = null;
        /** @type {any} */ let lit = null;
        signalFrameCache = null;
        if (layer === 'signal' && signal) {
            const frame = M.signalFrame(signal.propagation, signal.step, visibleIdx);
            signalFrameCache = frame;
            focus = frame.focus;
            lit = {
                moduleIds: frame.litModuleIds, fileIds: frame.litFileIds, functionIds: frame.litFunctionIds,
                vesselIds: frame.litVesselIds, busSpokes: frame.litBusSpokes
            };
        } else if (layer === 'search') {
            // A search with no result hides nothing: an empty organism would say nothing about why.
            focus = searchState.total ? searchState.focus : null;
        } else if (layer === 'pinned' && pinnedFocus) {
            focus = pinnedFocus.focus;
        } else if (layer === 'active') {
            focus = M.focusFromEntries(visibleModel, visibleIdx, Array.from(activeEntries.values()).filter(entryItem));
            if (M.focusIsEmpty(focus)) focus = null;
        }
        atlasFocus = focus;
        if (layer === 'search' || layer === 'active') enterFocus();
        if (sceneApi) {
            sceneApi.setLit(lit);
            sceneApi.setFocus(focus, { autoZoom: Boolean(opts && opts.autoZoom) });
        }
        if (focusReturn && !searchQuery.trim() && !activeOnly) {
            const saved = focusReturn;
            focusReturn = null;
            navigation.length = 0;
            restoreView(saved, true);
        }
        syncFocusBanner();
    }

    function clearCurrentFocusLayer() {
        const layer = currentFocusLayer();
        if (layer === 'signal') stopSignal();
        else if (layer === 'search') clearSearch();
        else if (layer === 'pinned') clearPinnedFocus();
        else if (layer === 'active') setActiveOnly(false);
    }

    /** After the scene got a new model: what was marked, traced or searched is applied to it again. */
    function refreshFocusForModel() {
        if (!sceneApi) return;
        sceneApi.setRegionsVisible(regionsVisible);
        sceneApi.setActiveMarks(new Set(activeEntries.keys()));
        if (signal) {
            if (entryItem(signal.origin)) {
                signal.propagation = M.propagateSignal(signalGraph(), visibleIdx, signal.origin, {
                    kinds: signalKinds, direction: signalDirection, maxSteps: 24
                });
                signal.step = Math.max(0, Math.min(signal.step, signal.propagation.steps.length - 1));
            } else {
                stopSignalTimer();
                signal = null;
            }
        }
        if (pinnedFocus && pinnedFocus.focus && pinnedFocus.focus.moduleIds) {
            const alive = Array.from(pinnedFocus.focus.moduleIds).some(function (id) { return visibleIdx && visibleIdx.modulesById.has(id); });
            if (!alive) pinnedFocus = null;
        }
        if (searchQuery.trim() && visibleModel) {
            const q = searchQuery.trim();
            const hits = contentSearch && contentSearch.query.toLowerCase() === q.toLowerCase() ? contentSearch.hits : [];
            searchState = M.searchFocus(visibleModel, visibleIdx, q, hits);
        } else {
            searchState = null;
        }
        applyFocus({ autoZoom: false });
        syncFocusBar();
    }

    /** @param {number} n @param {string} one @param {string} many */
    function countLabel(n, one, many) {
        return n + ' ' + (n === 1 ? one : many);
    }

    function syncFocusBanner() {
        const layer = currentFocusLayer();
        focusBanner.hidden = !layer;
        focusBanner.dataset.layer = layer || '';
        if (!layer) return;
        let text = '';
        if (layer === 'signal' && signal && signalFrameCache) {
            const frame = signalFrameCache;
            const name = entryName(signal.origin);
            const lead = signalDirection === 'upstream' ? '⚡ What reaches ' : '⚡ Signal from ';
            if (frame.stepCount <= 1) {
                text = lead + name + ': nothing over the chosen kinds of links';
            } else if (frame.stepIndex === 0) {
                text = lead + name + ' · start';
            } else {
                const parts = [];
                if (frame.litModuleIds.size) parts.push(countLabel(frame.litModuleIds.size, 'module', 'modules'));
                if (frame.litFileIds.size) parts.push(countLabel(frame.litFileIds.size, 'file', 'files'));
                if (frame.litFunctionIds.size) parts.push(countLabel(frame.litFunctionIds.size, 'function', 'functions'));
                text = lead + name + ' · step ' + frame.stepIndex + ' of ' + (frame.stepCount - 1) + ' · lit: ' + (parts.join(', ') || 'nothing new');
            }
        } else if (layer === 'search' && searchState) {
            const c = searchState.counts;
            const parts = [];
            if (c.modules) parts.push(countLabel(c.modules, 'module', 'modules'));
            if (c.files) parts.push(countLabel(c.files, 'file name', 'file names'));
            if (c.functions) parts.push(countLabel(c.functions, 'function', 'functions'));
            if (c.subjects) parts.push(countLabel(c.subjects, 'subject', 'subjects'));
            if (c.peers) parts.push(countLabel(c.peers, 'outside peer', 'outside peers'));
            if (c.contentFiles) parts.push(countLabel(c.contentFiles, 'file by its text', 'files by their text'));
            text = 'Search "' + searchQuery.trim() + '": ' + (parts.length ? parts.join(' · ') : 'no matches, nothing is hidden');
            if (contentSearchPending) text += ' · searching inside files…';
        } else if (layer === 'pinned' && pinnedFocus) {
            text = pinnedFocus.label;
        } else if (layer === 'active') {
            const missing = Array.from(activeEntries.values()).filter(entry => !entryItem(entry)).length;
            text = 'Active only: ' + countLabel(activeEntries.size, 'element', 'elements') +
                (missing ? ' · ' + missing + ' unavailable in this scope' : '') +
                (missing === activeEntries.size ? ' · showing full anatomy' : '');
        }
        focusBannerText.textContent = text;
    }

    function syncFocusBar() {
        arrangeSelect.value = arrangeMode;
        regionsBtn.classList.toggle('on', regionsVisible);
        regionsBtn.setAttribute('aria-pressed', String(regionsVisible));

        const entry = selectionEntry();
        const marked = isEntryActive(entry);
        markActiveBtn.disabled = !entry;
        markActiveBtn.textContent = marked ? '★ Active' : '☆ Mark';
        markActiveBtn.classList.toggle('on', marked);
        markActiveBtn.setAttribute('aria-pressed', String(marked));
        addLinkedBtn.disabled = !entry;
        activeOnlyBtn.disabled = !activeEntries.size;
        activeOnlyBtn.textContent = activeEntries.size ? 'Show Active only (' + activeEntries.size + ')' : 'Show Active only';
        activeOnlyBtn.classList.toggle('on', activeOnly);
        activeOnlyBtn.setAttribute('aria-pressed', String(activeOnly));
        clearActiveBtn.disabled = !activeEntries.size;

        const canTrace = Boolean(entry && SIGNAL_ORIGIN_KINDS.indexOf(entry.kind) >= 0);
        signalStartBtn.disabled = !signal && !canTrace;
        signalStartBtn.textContent = signal ? '✕ Stop trace' : '⚡ Trace from selection';
        signalStartBtn.classList.toggle('on', Boolean(signal));
        signalGroup.classList.toggle('is-tracing', Boolean(signal));
        signalDirSelect.value = signalDirection;
        const count = signal && signal.propagation ? signal.propagation.steps.length : 0;
        signalPrevBtn.disabled = !signal || signal.step <= 0;
        signalNextBtn.disabled = !signal || signal.step >= count - 1;
        signalPlayBtn.disabled = !signal || count <= 1;
        signalPlayBtn.textContent = signal && signal.timer ? 'Pause' : 'Play';
        signalStepLabel.textContent = signal ? (count > 1 ? 'Step ' + signal.step + ' / ' + (count - 1) : 'No links') : '';

        const kindCounts = (visibleModel && signalGraph().kindCounts) || {};
        signalKindsWrap.textContent = '';
        (M.SIGNAL_KINDS || []).forEach(function (/** @type {any} */ kind) {
            const n = Number(kindCounts[kind.id]) || 0;
            const on = signalKinds.has(kind.id);
            const chip = mkButton(kind.label, function () {
                if (signalKinds.has(kind.id)) signalKinds.delete(kind.id);
                else signalKinds.add(kind.id);
                if (signal) recomputeSignal(false);
                else syncFocusBar();
            }, 'organism-signal-chip' + (on ? ' on' : ''), kind.title + ' (' + n + ' in this model)');
            chip.setAttribute('aria-pressed', String(on));
            chip.dataset.signalKind = kind.id;
            chip.disabled = n === 0;
            signalKindsWrap.append(chip);
        });
        syncFocusBanner();
    }

    /**
     * A row of an inspector list: a title, a small badge and a line under them.
     * @param {string} title @param {string} badge @param {string} sub @param {string} color @param {() => void} onClick
     */
    function hitRow(title, badge, sub, color, onClick) {
        const btn = mkButton('', onClick, 'organism-search-hit');
        if (color) btn.style.borderLeftColor = color;
        const top = mkEl('div', 'organism-hit-top');
        top.append(mkEl('span', 'organism-hit-title', title));
        if (badge) {
            const b = mkEl('span', 'organism-mini-badge', badge);
            if (color) {
                b.style.borderColor = color;
                b.style.color = color;
            }
            top.append(b);
        }
        btn.append(top);
        if (sub) btn.append(mkEl('div', 'organism-hit-sub', sub));
        return btn;
    }

    /** @param {string} moduleId @param {string=} functionId */
    function organOfModule(moduleId, functionId) {
        const anatomy = visibleModel && visibleModel.anatomy;
        const pinned = functionId && anatomy?.organGroups?.find(g => g.functionIds?.includes(functionId));
        if (pinned) return pinned;
        const organ = anatomy && anatomy.organs && anatomy.organs[moduleId];
        if (!organ || !organ.groupId) return null;
        return findOrgan(organ.groupId);
    }

    /** @param {any} group */
    function pinOrgan(group) {
        const focus = M.emptyFocus();
        (group.moduleIds || []).forEach(function (/** @type {string} */ id) { M.addToFocus(focus, visibleIdx, 'module', id); });
        for (const id of group.functionIds || []) M.addToFocus(focus, visibleIdx, 'function', id);
        pinFocus('Organ ' + group.name + ': ' + countLabel((group.moduleIds || []).length, 'module', 'modules'), focus);
    }

    /**
     * The actions every element that can be Active shares: mark it, add what it links to, trace a signal from it.
     * @param {{ kind: string, id: string }} entry
     */
    function focusActionRow(entry) {
        const row = mkEl('div', 'organism-action-row organism-focus-actions');
        const marked = isEntryActive(entry);
        const markBtn = mkButton(marked ? '★ Active' : '☆ Mark Active', function () {
            toggleActive(entry);
        }, 'arch-btn' + (marked ? ' on' : ''), 'Mark this element Active, or unmark it (Shortcut: A)');
        markBtn.dataset.organismControl = 'inspector-active-mark';
        row.append(markBtn);
        const linked = visibleModel ? M.linkedEntries(visibleModel, visibleIdx, entry) : [];
        const linkedBtn = mkButton('+ Linked (' + linked.length + ')', function () {
            addLinkedToActive(entry);
        }, 'arch-btn', 'Mark this element and the ' + linked.length + ' elements directly linked to it Active');
        linkedBtn.disabled = !linked.length;
        linkedBtn.dataset.organismControl = 'inspector-active-linked';
        row.append(linkedBtn);
        if (SIGNAL_ORIGIN_KINDS.indexOf(entry.kind) >= 0) {
            const tracing = Boolean(signal && signal.origin.kind === entry.kind && signal.origin.id === entry.id);
            const traceBtn = mkButton(tracing ? '✕ Stop trace' : '⚡ Trace signal', function () {
                if (tracing) stopSignal();
                else startSignal(entry);
            }, 'arch-btn' + (tracing ? ' on' : ''), 'Hide everything and light up, step by step, what this element reaches');
            traceBtn.dataset.organismControl = 'inspector-signal';
            row.append(traceBtn);
        }
        if (entry.kind === 'module') {
            const group = organOfModule(entry.id);
            if (group) {
                row.append(mkButton('Organ: ' + group.name, function () {
                    selectOrgan(group.id);
                }, 'arch-btn', 'Inspect the home organ'));
            }
        }
        return row;
    }

    /** The steps of the running signal, in the inspector. */
    function signalStepsSection() {
        if (!signal || !signal.propagation || !signalFrameCache) return null;
        const steps = signal.propagation.steps || [];
        const sec = mkSection('Signal steps', Math.max(0, steps.length - 1), true);
        if (steps.length <= 1) {
            sec.body.append(mkEl('p', 'arch-muted organism-tip', 'Nothing is reached over the chosen kinds of links. Turn on more kinds in the Signal bar, or trace what reaches this element instead.'));
            return sec.details;
        }
        const list = mkEl('div', 'organism-card-list');
        steps.forEach(function (/** @type {any} */ step, /** @type {number} */ i) {
            const names = [];
            (step.moduleIds || []).slice(0, 4).forEach(function (/** @type {string} */ id) { names.push(entryName({ kind: 'module', id: id })); });
            if (!names.length) (step.fileIds || []).slice(0, 4).forEach(function (/** @type {string} */ id) { names.push(entryName({ kind: 'file', id: id })); });
            const total = (step.moduleIds || []).length || (step.fileIds || []).length;
            const more = total > names.length ? ' +' + (total - names.length) : '';
            const kinds = Array.from(new Set((step.edges || []).map(function (/** @type {any} */ e) { return e.kind; }))).join(', ');
            const btn = hitRow(
                i === 0 ? 'Start' : 'Step ' + i,
                i === 0 ? '' : countLabel((step.moduleIds || []).length, 'module', 'modules'),
                names.join(', ') + more + (kinds ? ' · over ' + kinds : ''),
                i === signal.step ? '#f59e0b' : '',
                function () { setSignalStep(i); }
            );
            if (i === signal.step) btn.classList.add('is-current');
            list.append(btn);
        });
        sec.body.append(list);
        return sec.details;
    }

    /** @param {any} bus */
    function renderMessageBusInspector(bus) {
        if (!bus || !visibleIdx) return;
        const dark = isDark();
        const ps = M.protocolStyle('messageBus', dark);
        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = ps.color;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', 'Project bus · logical routes');
        pill.style.borderColor = ps.color;
        pill.style.color = ps.color;
        head.append(pill);
        hero.append(head);
        hero.append(mkEl('h4', '', bus.displayName || bus.id));
        hero.append(mkEl('p', 'organism-hero-summary',
            'Publishers and subscribers share only a subject name, so no import shows these links. Each spoke joins a module that publishes or subscribes here.'));
        inspectorBody.append(hero);

        const brokers = participation().exchange.brokers.get(bus.id) || [];
        if (brokers.length) systemRows('External broker connections', brokers);
        else inspectorBody.append(mkEl('p', 'arch-muted', 'External broker address unknown. This hub groups project routes.'));
        const subjects = bus.subjects || [];
        whyHere(subjects.flatMap(topic => [...topic.publishers, ...topic.subscribers]
            .flatMap(site => M.messageFacts(site, topic, visibleIdx))));
        const members = M.busMembers(bus).filter(function (/** @type {any} */ m) { return visibleIdx.modulesById.has(m.moduleId); });
        inspectorBody.append(kpiGrid([
            { label: 'Subjects', value: String(subjects.length), color: ps.color },
            { label: 'Modules', value: String(members.length), color: ps.color },
            { label: 'Possible deliveries', value: M.formatCompactNumber((bus.deliveries || []).length), sub: 'publisher → subscriber', color: ps.color }
        ]));

        const actions = mkEl('div', 'organism-action-row');
        actions.append(mkButton('Show only what talks here', function () {
            const focus = M.emptyFocus();
            M.addToFocus(focus, visibleIdx, 'messageBus', bus.id);
            members.forEach(function (/** @type {any} */ m) { focus.moduleIds.add(m.moduleId); });
            pinFocus((bus.displayName || 'Bus') + ': ' + countLabel(members.length, 'module', 'modules'), focus);
        }, 'arch-btn organism-primary-btn', 'Hide every module that neither publishes nor subscribes on this bus'));
        inspectorBody.append(actions);

        const modSec = mkSection('Modules on this bus', members.length, true);
        const modList = mkEl('div', 'organism-card-list');
        members.sort(function (/** @type {any} */ a, /** @type {any} */ b) { return (b.publishes + b.subscribes) - (a.publishes + a.subscribes); })
            .forEach(function (/** @type {any} */ m) {
                const mod = visibleIdx.modulesById.get(m.moduleId);
                const organ = visibleModel.anatomy && visibleModel.anatomy.organs && visibleModel.anatomy.organs[m.moduleId];
                const pal = organ ? M.systemPalette(organ.system, dark) : null;
                modList.append(hitRow(mod.name, '↑' + m.publishes + ' ↓' + m.subscribes, mod.modulePath || '', pal ? pal.membrane : ps.color, function () {
                    selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }));
            });
        modSec.body.append(modList);
        inspectorBody.append(modSec.details);

        const subSec = mkSection('Subjects', subjects.length, true);
        const filter = /** @type {HTMLInputElement} */ (document.createElement('input'));
        filter.type = 'search';
        filter.className = 'organism-search-input organism-subject-filter';
        filter.placeholder = 'Filter subjects…';
        filter.setAttribute('aria-label', 'Filter subjects');
        const subList = mkEl('div', 'organism-card-list');
        function fill() {
            const q = filter.value.trim().toLowerCase();
            subList.textContent = '';
            const shown = subjects.filter(function (/** @type {any} */ sub) {
                return !q || String(sub.subject).toLowerCase().indexOf(q) >= 0 || String(sub.symbol || '').toLowerCase().indexOf(q) >= 0;
            });
            shown.slice(0, 150).forEach(function (/** @type {any} */ sub) {
                subList.append(hitRow(
                    sub.subject,
                    '↑' + (sub.publishers || []).length + ' ↓' + (sub.subscribers || []).length,
                    sub.symbol || '',
                    ps.color,
                    function () {
                        selectAndInspect({ kind: 'messageSubject', id: sub.id, item: Object.assign({}, sub, { busId: bus.id, busName: bus.displayName }) }, { focusCamera: false });
                    }
                ));
            });
            if (shown.length > 150) subList.append(mkEl('p', 'arch-muted organism-tip', (shown.length - 150) + ' more: narrow the filter to see them.'));
            if (!shown.length) subList.append(mkEl('p', 'arch-muted organism-tip', 'No subject matches.'));
        }
        filter.addEventListener('input', fill);
        fill();
        subSec.body.append(filter, subList);
        inspectorBody.append(subSec.details);
    }

    /** @param {any} subject a bus subject with `busId` @param {string|null} snapId */
    function renderMessageSubjectInspector(subject, snapId) {
        if (!subject || !visibleIdx) return;
        const dark = isDark();
        const ps = M.protocolStyle('messageBus', dark);
        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = ps.color;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', 'Subject' + (subject.busName ? ' · ' + subject.busName : ''));
        pill.style.borderColor = ps.color;
        pill.style.color = ps.color;
        head.append(pill);
        hero.append(head);
        hero.append(mkEl('h4', '', subject.subject));
        if (subject.symbol) hero.append(mkEl('div', 'arch-path', subject.symbol));
        inspectorBody.append(hero);

        const publishers = subject.publishers || [];
        const subscribers = subject.subscribers || [];
        const bus = (visibleModel.anatomy?.messageBuses || []).find(b => b.id === subject.busId);
        if (bus) {
            hero.append(exploreButton({ label: subject.subject, topic: subject.id, busId: bus.id, busName: bus.displayName }));
            renderSubjectLinks(bus, subject, snapId);
        }
        if (bus) whyHere([...publishers, ...subscribers].flatMap(site => M.messageEvidence(bus, subject, site, visibleIdx)));
        const actions = mkEl('div', 'organism-action-row');
        actions.append(mkButton('Show only its code', function () {
            const focus = M.emptyFocus();
            focus.busIds.add(subject.busId);
            publishers.concat(subscribers).forEach(function (/** @type {any} */ ep) {
                if (ep.functionId && visibleIdx.functionsById.has(ep.functionId)) M.addToFocus(focus, visibleIdx, 'function', ep.functionId);
                else if (visibleIdx.filesById.has(ep.fileId)) M.addToFocus(focus, visibleIdx, 'file', ep.fileId);
            });
            pinFocus('Subject ' + subject.subject + ': ' + countLabel(publishers.length, 'publisher', 'publishers') + ', ' + countLabel(subscribers.length, 'subscriber', 'subscribers'), focus);
        }, 'arch-btn organism-primary-btn', 'Hide everything except the code that publishes or subscribes to this subject, with the files and modules that hold it'));
        const busItem = entryItem({ kind: 'messageBus', id: subject.busId });
        if (busItem) {
            actions.append(mkButton('← ' + (subject.busName || 'Bus'), function () {
                selectAndInspect({ kind: 'messageBus', id: subject.busId, item: busItem }, { focusCamera: true });
            }, 'arch-btn', 'Back to the bus'));
        }
        inspectorBody.append(actions);

        /** @param {string} title @param {any[]} endpoints */
        function endpointSection(title, endpoints) {
            const sec = mkSection(title, endpoints.length, true);
            if (!endpoints.length) {
                sec.body.append(mkEl('p', 'arch-muted organism-tip', 'None found in this repository: the other side may live outside it.'));
            }
            const list = mkEl('div', 'organism-card-list');
            endpoints.forEach(function (/** @type {any} */ ep) {
                const mod = visibleIdx.modulesById.get(ep.moduleId);
                const fn = ep.functionId ? visibleIdx.functionsById.get(ep.functionId) : null;
                const wrap = mkEl('div', 'organism-content-hit');
                wrap.append(hitRow(
                    fn ? (fn.qualifiedName || fn.name) : String(ep.filePath || '').split('/').pop() || '',
                    mod ? mod.name : '',
                    (ep.filePath || '') + ':' + (ep.line || 1) + (ep.snippet ? '  ' + ep.snippet : ''),
                    ps.color,
                    function () {
                        if (fn) selectAndInspect({ kind: 'function', id: fn.id, item: fn }, { focusCamera: true });
                        else {
                            const file = visibleIdx.filesById.get(ep.fileId);
                            if (file) selectAndInspect({ kind: 'file', id: file.id, item: file }, { focusCamera: true });
                        }
                    }
                ));
                wrap.append(mkButton('↗', function () {
                    openSource(ep.filePath, ep.line || 1, undefined, snapId);
                }, 'arch-btn organism-btn-xs', 'Open this line in the editor'));
                list.append(wrap);
            });
            sec.body.append(list);
            return sec.details;
        }
        renderMessageLinks((site, topic) => site.role !== 'subscribe' && topic.id === subject.id);
        inspectorBody.append(endpointSection('Publishers', publishers));
        inspectorBody.append(endpointSection('Subscribers', subscribers));
    }

    const overlays = new Set();
    const layerNames = { transport: '→ Transport', control: '⇢ Control', foundation: '⊥ Foundation',
        contracts: '◇ Contracts', state: '▣ State', exchange: '↗ External', protection: '⬡ Protection' };
    const participation = () => M.systemIndex(visibleModel, visibleIdx);
    function systemVisibility() {
        if (isAllLayersEnabled() && !atlasFocus && !neighborFocus) return null;
        const layers = M.evaluateLayerVisibility(visibleModel, currentLayerFilterArg());
        return M.combineVisibility(M.evaluateFocusVisibility(visibleModel, layers, atlasFocus),
            M.evaluateNeighborIsolation(visibleModel, neighborFocus)).moduleActive;
    }

    let continuations = [];
    function projectSystems() {
        if (!sceneApi) return;
        const state = currentState();
        renderLegend(!!state?.comparison, !!state?.activeRecording);
        const focused = atlasFocus && ['active', 'search', 'pinned'].includes(currentFocusLayer());
        const selected = selection?.kind === 'systemSite' ? selection.item : null;
        const layers = new Set(overlays);
        if (focused) { layers.add('transport'); layers.add('exchange'); }
        const bundles = visibleModel && layers.size ? M.systemBundles(participation(), layers, selected,
            systemVisibility(), overlays.has('protection') ? reachedChecks() : null) : [];
        const beyond = b => focused && (b.hidden || (!b.from || !b.to) && ['transport', 'exchange'].includes(b.layer));
        continuations = bundles.filter(beyond);
        sceneApi.setSystems(selection?.kind === 'messageRoute' ? [] : bundles.filter(b => overlays.has(b.layer) || beyond(b)));
    }

    function fullAnatomy() {
        clearNavigation();
        overlays.clear();
        dismissCutaway();
        selection = null;
        inspectorMode = 'inspect';
        if (signal) stopSignal();
        if (searchQuery) clearSearch();
        if (pinnedFocus) clearPinnedFocus();
        if (activeOnly) setActiveOnly(false);
        if (neighborFocus) setNeighborFocus(null);
        if (shellMode !== 'shell') setShellMode('shell');
        setArrangeMode('organs');
        setShowStaticImports(true);
        setShowBackbone(true);
        regionsVisible = true;
        sceneApi?.setRegionsVisible(true);
        sceneApi?.setSelection(null);
        setAllLayersEnabled(true);
        syncFocusBar();
    }

    function showSystem(view) {
        for (const layer of view.layers) overlays.add(layer);
        inspectMember(null, 'systemView', view);
    }

    function showSite(entry) {
        overlays.add(entry.layer);
        const home = selection?.kind === 'organ' ? selection.id : selection?.organId;
        const parent = selection?.kind === 'systemSite' ? selection.item : null;
        const item = entry.routes?.includes(parent) ? { ...entry, route: parent } : entry;
        if (cutawayId) dismissCutaway();
        inspectMember(home || null, 'systemSite', item);
    }

    function layerButton(layer) {
        const on = overlays.has(layer);
        const btn = mkButton(layerNames[layer], () => {
            if (on) overlays.delete(layer);
            else overlays.add(layer);
            const item = selection?.kind === 'systemSite' && selection.item;
            const crossing = item && (item.route || item.routes?.[0]);
            if (layer === 'contracts' && on && crossing && overlays.has('transport')) showSite(crossing);
            else renderInspector();
            inspectorBody.querySelector('[data-overlay="' + layer + '"]')?.focus({ preventScroll: true });
        }, 'arch-btn' + (on ? ' on' : ''));
        btn.dataset.overlay = layer;
        btn.setAttribute('aria-pressed', String(on));
        return btn;
    }

    function systemLegend() {
        const controls = mkEl('div', 'organism-system-legend');
        controls.setAttribute('aria-label', 'System overlays on this layout');
        const index = mkButton('System index', () => inspectMember(null, 'systemIndex', { id: 'systems' }), 'arch-btn');
        index.dataset.systemIndex = '';
        const all = mkButton('Full anatomy', fullAnatomy, 'arch-btn');
        all.dataset.fullAnatomy = '';
        controls.append(index, all);
        for (const layer of Object.keys(layerNames)) controls.append(layerButton(layer));
        inspectorBody.append(controls);
    }

    function systemList() {
        const index = participation();
        const section = mkSection('System index', index.views.length, true);
        for (const view of index.views) {
            const organs = view.groups.map(group => group.name).join(', ');
            const row = hitRow(view.title, view.entries.length + ' links',
                view.question + ' ' + (organs || 'No supported participants.'), '', () => showSystem(view));
            row.dataset.systemView = view.id;
            section.body.append(row);
        }
        inspectorBody.append(section.details);
        const roles = mkSection('Module roles', Object.keys(M.SYSTEM_PALETTE).length, false);
        for (const [id, role] of Object.entries(M.SYSTEM_PALETTE)) {
            const modules = visibleModel.modules.filter(m => visibleModel.anatomy?.organs?.[m.id]?.system === id);
            const item = mkSection(role.label, modules.length, false);
            item.details.dataset.moduleRole = id;
            for (const mod of modules) item.body.append(hitRow(mod.name, role.label, mod.modulePath, '',
                () => inspectMember(null, 'module', mod)));
            if (!modules.length) item.body.append(mkEl('p', 'arch-muted', 'No module with this primary role.'));
            roles.body.append(item.details);
        }
        inspectorBody.append(roles.details);
    }

    function siteRow(entry, focus = null) {
        const points = entry.points.slice(0, 2);
        const joins = ['contracts', 'foundation'].includes(entry.layer) ? ' — ' : ' → ';
        const description = entry.boundary ? entry.peer + ' · ' + points[0].home?.name + ' · ' + M.siteKey(points[0].source) :
            entry.actions ? points[0].home?.name + ' · ' + points[0].source.filePath :
            points.map(p => p.role + ' · ' + p.home?.name + ' · ' + p.source.line).join(joins);
        const row = hitRow(entry.label, entry.mechanism,
            (focus ? layerNames[entry.layer] + ' · ' + focus.role + ' · ' : '') +
            (entry.trigger ? entry.trigger + ' · ' : '') + description + (entry.gap ? ' · ' + entry.gap : ''), '', () => showSite(entry));
        row.dataset.systemSite = entry.layer;
        row.dataset.siteId = entry.id;
        row.dataset.mechanism = entry.mechanism;
        return row;
    }

    function pagedRows(body, title, entries, makeRow) {
        let next = 0;
        function page(limit) {
            const end = Math.min(entries.length, limit);
            while (next < end) body.append(makeRow(entries[next++]));
            if (next >= entries.length) return;
            const btn = mkButton('Show more · ' + (entries.length - next) + ' remaining', () => {
                const first = next;
                btn.remove();
                page(first + 60);
                revealed.set(title, next);
                body.children[first]?.focus();
            });
            btn.dataset.showMore = title;
            body.append(btn);
        }
        page(revealed.get(title) || 60);
    }

    function systemRows(title, entries, open = true) {
        const section = mkSection(title, entries.length, open);
        pagedRows(section.body, title, entries, entry => siteRow(entry));
        if (!entries.length) section.body.append(mkEl('p', 'arch-muted', 'No supported operations in this scope.'));
        inspectorBody.append(section.details);
    }

    function renderSystem(view) {
        const summary = mkEl('div', 'organism-hero-card organism-system-card');
        summary.dataset.systemOverview = view.id;
        summary.append(mkEl('h4', '', view.title), mkEl('p', 'organism-hero-summary', view.question),
            factRow('Organ count', String(view.groups.length)));
        if (view.id === 'transport' && !view.entries.length) {
            summary.append(mkEl('p', 'organism-hit-sub', 'No recognized transport in this scope. The code may use unsupported mechanisms.'),
                mkButton('Browse organs and source files', openOutline));
        }
        if (view.entries.length > 40) summary.append(mkEl('p', 'arch-muted',
            'The map prioritizes the selected route and larger bundles. All operations are listed below.'));
        for (const [role, points] of view.roles) summary.append(factRow(role, String(points.length)));
        summary.append(factRow('External endpoints', view.external.map(e => e.peer).join(', ') || 'None resolved'),
            factRow('Gaps', String(view.gaps.length) + ' known · static coverage is partial'));
        if (view.id === 'protection') {
            const reached = reachedChecks();
            summary.append(mkEl('p', 'arch-muted', 'Checks require a recognized predicate and an explicit exit in the local body. Select a port for its coverage.'));
            if (reached) summary.append(factRow('Reached in this recording', reached.size + ' of ' + view.entries.length +
                ' sites · other checks are code context'));
        }
        if (view.id === 'structure') {
            const spine = mkButton('Foundation Backbone', () => inspectMember(null, 'backbone', { id: 'backbone:spine' }), 'arch-btn');
            spine.dataset.systemBackbone = '';
            summary.append(spine);
        }
        inspectorBody.append(summary);
        if (view.id === 'control') {
            controlLegend();
            renderOccurrences(currentState()?.activeRecording);
        }
        const section = mkSection('Participating organs', view.groups.length, true);
        for (const group of view.groups) section.body.append(hitRow(group.name, 'Organ',
            (group.paths || []).join(', '), '', () => selectOrgan(group.id)));
        inspectorBody.append(section.details);
        for (const layer of view.layers) systemRows(layerNames[layer], view.entries.filter(e => e.layer === layer));
        if (view.gaps.length) systemRows('Unresolved ends', view.gaps, false);
    }

    function renderSubjectLinks(bus, topic, snapId) {
        const branches = participation().rows.filter(e => e.layer === 'transport' && e.bus?.id === bus.id &&
            (e.subject.id === topic.id || e.listener?.id === topic.id));
        const note = (body, text) => body.append(mkEl('p', 'organism-hero-summary', text));
        const section = mkSection('Routing evidence', branches.length, true);
        section.details.dataset.routing = topic.subject;
        note(section.body, 'Source candidates only. Observed receipt requires linked delivery evidence in a recording.');
        for (const branch of branches) {
            const { sender, subject, site, listener } = branch;
            const block = mkEl('div', 'organism-hero-card organism-system-card');
            if (sender) block.append(factButton(M.fact('Publisher · ' + (sender.code?.subjectExpression || subject.subject) +
                ' → ' + subject.subject, sender), snapId));
            if (listener) note(block, M.matchReason(subject, listener));
            if (branch.gap) note(block, branch.gap);
            if (site) {
                block.append(factButton(M.fact('Registration · ' + (site.code?.subjectExpression || (listener || subject).subject), site), snapId));
                note(block, M.deliveryRule(bus, site));
                const fn = visibleIdx.functionsById.get(site.code?.handlerId);
                if (fn) block.append(factButton(M.fact('Handler · ' + fn.name, fn.sourceLocation, 'function'), snapId));
                else note(block, 'Handler unresolved · ' + (site.code?.callback || 'unknown'));
            }
            block.append(siteRow(branch));
            section.body.append(block);
        }
        inspectorBody.append(section.details);
    }

    function controlLegend() {
        const legend = mkEl('div', 'organism-flow-block');
        legend.append(factRow('→ Direct call', 'A call site leads to a function. A return leads back to its caller.'),
            factRow('⇢ Deferred work', 'Registration or enqueue enables later execution. Separate lanes imply no order.'),
            factRow('↳ Causal parent', 'A recorded parent span identifies the parent of this occurrence.'));
        inspectorBody.append(legend);
    }

    function followOperation(entry, title) {
        const button = mkButton(title, () => {
            const previous = selection?.kind === 'systemSite' ? selection.item :
                selection?.kind === 'organPort' ? selection.item.target.item : null;
            const back = [...previous?.back || [], previous?.id].filter(Boolean).slice(-24);
            showSite({ ...entry, back });
        });
        button.dataset.followOperation = entry.label;
        return button;
    }

    function renderOccurrences(recording, fn = null) {
        if (!recording || recording.snapshotId !== currentSnapshotId()) return;
        const spans = recording.spans.filter(s => !fn || s.resolution?.functionId === fn.id);
        if (!spans.length) return;
        const section = mkSection('Recorded occurrences · ' + recording.name, spans.length, true);
        section.body.append(mkEl('p', 'arch-muted', 'Each span is a separate occurrence. Siblings have no implied order.'));
        let cursor = 0;
        function page() {
            const limit = Math.min(spans.length, cursor + 40);
            while (cursor < limit) {
                const span = spans[cursor++];
                const parent = span.parentSpanId ? span.traceId + ':' + span.parentSpanId : 'unknown';
                const row = hitRow(span.name, span.isRetryAttempt ? 'Retry ' + (span.attemptNumber || '') :
                    span.isWaitingInterval ? 'Wait' : 'Span', span.spanKey + ' · ↳ Parent ' + parent, '', () => {
                        pausePlayback();
                        seekTo(span.startOffsetMs);
                        inspectMember(null, 'span', { ...span, id: span.spanKey });
                    });
                row.dataset.occurrence = span.spanKey;
                row.classList.add('organism-flow-lane');
                section.body.append(row);
            }
            if (cursor < spans.length) {
                const button = mkButton('More occurrences', () => { button.remove(); page(); });
                section.body.append(button);
            }
        }
        page();
        inspectorBody.append(section.details);
    }

    function renderControl(entry, snapId) {
        const index = participation();
        const section = mkSection('Control path', 'Source', true);
        const body = section.body;
        body.classList.add('organism-flow-block');
        const handler = visibleIdx.functionsById.get(entry.handlerId);
        const isCall = entry.mechanism === 'Dispatch';
        if (entry.trigger) body.append(factRow('Trigger', entry.trigger));
        if (handler) {
            const kind = isCall ? 'Call' : entry.mechanism === 'Enqueue' ? 'Possible worker' : 'Possible invocation';
            const link = index.paths.get(handler.id);
            if (link) body.append(followOperation(link, kind + ' → ' + handler.name));
            else body.append(factButton(M.fact(kind + ' · ' + handler.name, handler.sourceLocation), snapId));
            if (isCall && entry.returns?.length) body.append(factRow('Returns to', entry.caller.name));
        }
        if (entry.fn) {
            body.append(factButton(M.symbol(entry.fn), snapId));
            upstream(body, entry.fn);
            for (const item of entry.exchanges || []) if (item.boundary.direction === 'outbound') {
                body.append(followOperation(item, 'Output → ' + item.label));
            }
            const group = organOfModule(entry.fn.moduleId, entry.fn.id);
            const cell = group && M.atlasAnatomy(visibleModel, visibleIdx, group).cells
                .find(c => c.functions.some(f => f.id === entry.fn.id));
            if (cell) body.append(mkButton('Inside cell · ' + cell.name, () => inspectMember(group.id, 'atlasCell', cell)),
                mkButton('Organ · ' + group.name, () => selectOrgan(group.id)));
            for (const trigger of index.triggers.get(entry.fn.id) || []) body.append(siteRow(trigger));
        }
        const lanes = new Map();
        let grid;
        for (const action of entry.actions || []) {
            const { source, kind, target, condition, basis, lane } = action;
            const block = mkEl('div', 'organism-flow-block');
            block.dataset.controlAction = kind;
            if (lane && !lanes.has(lane)) {
                if (!grid) {
                    grid = mkEl('div', 'organism-flow-lanes');
                    body.append(grid);
                }
                const column = mkEl('div', 'organism-flow-lane');
                column.dataset.controlLane = lane;
                column.append(mkEl('strong', '', 'Lane ' + lane));
                grid.append(column);
                lanes.set(lane, column);
            }
            if (!lane) grid = null;
            (lanes.get(lane) || body).append(block);
            if (condition) block.append(mkEl('span', 'arch-muted', condition));
            const label = kind + ' · ' + action.label;
            if (source) block.append(factButton(M.fact(label, source, 'line',
                entry.mechanism === 'ProcessGraph' ? 'ProcessGraph' : 'Source code'), snapId));
            else block.append(mkEl('strong', '', label + ' · external'));
            for (const cite of action.evidence || []) block.append(factButton(M.fact('ProcessGraph · ' + kind, cite), snapId));
            if (basis) block.append(mkEl('span', 'arch-muted', basis));
            if (action.entry) {
                const icon = action.entry.check ? '⬡ ' : '▣ ';
                block.append(followOperation(action.entry, icon + action.entry.label + ' · ' + kind));
            }
            const fn = visibleIdx.functionsById.get(target);
            if (fn) {
                const verb = fn.id === entry.fn?.id ? '↻ Repeat' : kind === 'Call' ? '→ Enter' : '⇢ Execute';
                const path = index.paths.get(fn.id);
                if (path) block.append(followOperation(path, verb + ' · ' + fn.name));
                else block.append(factButton(M.fact(verb + ' · ' + fn.name, fn.sourceLocation, 'function'), snapId));
                if (kind === 'Call') {
                    for (const loc of visibleModel.anatomy.sites.returns[fn.id] || []) {
                        block.append(factButton(M.fact('↩ Return to ' + entry.fn.name, loc), snapId));
                    }
                }
            } else if (kind === 'Enqueue' || kind === 'Send') {
                const peers = index.bySite.get(M.siteKey(source)) || [];
                const routes = peers.filter(p => p.entry.layer === 'transport');
                for (const p of routes) block.append(siteRow(p.entry));
                if (!routes.length) block.append(mkEl('span', 'arch-muted', 'Execution target unknown'));
            } else if (kind === 'Task' || kind === 'Call') block.append(mkEl('span', 'arch-muted', 'Implementation unknown'));
        }
        if (body.childElementCount) inspectorBody.append(section.details);
        if (entry.fn) renderOccurrences(currentState()?.activeRecording, entry.fn);
    }

    function renderStateResource(entry, snapId) {
        const { resource } = entry;
        const section = mkSection(resource.name, resource.kind === 'Memory' ? 'Process memory' : resource.kind, true);
        const body = section.body;
        body.classList.add('organism-flow-block');
        if (resource.client) body.append(factRow('SQL client', resource.client));
        const owner = resource.declaration;
        if (owner) body.append(factButton(M.fact('Owner · ' + owner.home?.name + ' · ' + resource.name, owner.source), snapId));
        else body.append(mkEl('p', 'arch-muted', entry.gap));
        const index = participation();
        for (const member of resource.entries) {
            const { access } = member;
            const op = member.points.find(p => p.role === access.role);
            const fn = visibleIdx.functionsById.get(access.functionId);
            const actor = op.home?.name + (fn ? ' · ' + fn.name : '');
            const line = mkEl('div', 'organism-flow-block organism-flow-lane');
            line.dataset.access = access.role;
            const direction = access.role === 'Write' ? actor + ' → ' + resource.name : resource.name + ' → ' + actor;
            line.append(mkEl('strong', '', direction));
            for (const timer of index.triggers.get(access.functionId) || []) {
                line.append(followOperation(timer, timer.mechanism + ' trigger · ' + timer.label));
            }
            const button = factButton(M.fact(access.role + ' · ' + op.label, access.source), snapId);
            button.dataset.stateOperation = access.operation;
            line.append(button);
            for (const site of access.transaction || []) line.append(factButton(M.fact('Transaction · ' + site.role, site.source), snapId));
            if (resource.kind === 'Database' && !access.transaction) line.append(mkEl('span', 'arch-muted', 'Transaction unknown'));
            const path = index.paths.get(access.handler || access.functionId);
            if (path) line.append(followOperation(path, 'Control → ' + path.label));
            body.append(line);
        }
        inspectorBody.append(section.details);
        if (resource.kind === 'Database') renderRowEvidence(resource, snapId);
    }

    function renderRowEvidence(resource, snapId) {
        const section = mkSection('Row versions', 'Evidence', true);
        const body = section.body;
        body.classList.add('organism-flow-block');
        body.append(mkEl('p', 'arch-muted',
            'Shared table only. A read needs the same row and a unique committed version. SQL alone cannot confirm a commit.'));
        inspectorBody.append(section.details);
        function results(destination, operations) {
            destination.replaceChildren();
            for (const result of M.versionLinks(operations)) {
                const { read, writer } = result;
                const row = mkEl('div', 'organism-flow-block organism-flow-lane');
                row.dataset.rowKey = read.key || 'unknown';
                if (writer) row.dataset.causalWriter = writer.id;
                row.append(mkEl('strong', '', (read.key || 'Unknown key') + ' · ' + result.candidates + ' writes'),
                    mkEl('span', '', (writer ? 'Continuation · ' : 'No continuation · ') + result.reason));
                for (const op of [writer, read].filter(Boolean)) {
                    row.append(factButton(M.fact(op.role + ' · ' + op.id, op.access.source, 'line', op.origin), snapId));
                }
                destination.append(row);
            }
        }
        const recording = currentState()?.activeRecording;
        if (recording) {
            const captured = M.observedAccesses(resource, recording, snapId);
            body.append(factRow('Recorded run', recording.name));
            for (const op of captured) body.append(factRow(op.id, op.role + ' · ' + (op.key || 'Key unknown') +
                ' · ' + (op.version || 'Version unknown') + (op.failed ? ' · unconfirmed' : op.committed ? ' · committed' : '')));
            if (!captured.length) body.append(mkEl('span', 'arch-muted', 'No operation with matching source and row evidence.'));
            const output = mkEl('div', 'organism-flow-block');
            results(output, captured);
            body.append(output);
            return;
        }
        const form = mkEl('div', 'organism-flow-block');
        const output = mkEl('div', 'organism-flow-block');
        output.setAttribute('aria-live', 'polite');
        const fields = [];
        const simulate = mkButton('Model row versions', () => {
            simulate.remove();
            form.append(mkEl('span', 'arch-muted', 'Simulation inputs · assume one database and a later read. Supply each committed or read version. Blank means unknown.'));
            for (const [i, access] of resource.accesses.entries()) {
                const id = access.operation + ' #' + (i + 1);
                const label = document.createElement('label');
                label.textContent = id + ' · ' + (access.key || 'Key unknown');
                const input = document.createElement('input');
                input.dataset.versionInput = access.operation;
                input.placeholder = access.role === 'Read' ? 'Read version' : 'Committed version';
                input.maxLength = 80;
                input.autocomplete = 'off';
                label.append(input);
                form.append(label);
                fields.push({ id, access, input });
            }
            function update() {
                results(output, fields.map(({ id, access, input }) => ({
                    id, access, role: access.role, key: access.key, namespace: 'Modeled database', table: resource.name,
                    committed: !access.transaction?.some(s => s.role === 'ROLLBACK') && !!input.value.trim(),
                    version: input.value.trim(), origin: 'Simulated · supplied versions'
                })));
            }
            form.addEventListener('input', update);
            form.append(output);
            update();
        });
        body.append(simulate, form);
    }

    function reachedChecks() {
        const recording = currentState()?.activeRecording;
        return recording ? M.guardHits(participation(), recording, currentSnapshotId()) : null;
    }

    function checkEvidence(body, gate, snapId, observed) {
        const { check } = gate;
        const block = mkEl('div', 'organism-flow-block organism-flow-lane');
        block.dataset.guardRule = check.rule;
        const spans = observed?.get(gate.id) || [];
        const origin = spans.length ? 'Reached · recorded' : observed ? 'Code context · no matching span' : 'Source code';
        block.dataset.guardOrigin = spans.length ? 'recorded' : 'code';
        block.append(mkEl('strong', '', origin + ' · ' + check.kind),
            factButton(M.fact('Predicate · ' + check.condition, check.source), snapId),
            mkEl('span', 'arch-muted', 'Category inferred from the predicate name. The rejection exits this body.'));
        for (const span of spans) {
            const row = mkButton('Recorded check · ' + span.spanKey, () => {
                pausePlayback();
                seekTo(span.startOffsetMs);
                inspectMember(null, 'span', { ...span, id: span.spanKey });
            });
            row.dataset.guardSpan = span.spanKey;
            block.append(row);
        }
        const refusal = factButton(M.fact('Reject → ' + check.rejection.role, check.rejection.source), snapId);
        refusal.dataset.rejection = check.rule;
        block.append(refusal);
        if (gate.next) block.append(followOperation(gate.next, 'Accept → ' + gate.next.label));
        else if (check.continuation) block.append(factButton(M.fact('Accept → ' +
            check.continuation.role, check.continuation.source), snapId));
        else block.append(mkEl('span', 'arch-muted', 'Further operations unknown.'));
        body.append(block);
    }

    function portChecks(entry, snapId) {
        const gates = entry.gates || [];
        const section = mkSection('Protection at this port', gates.length, true);
        const observed = reachedChecks();
        section.body.dataset.portChecks = String(gates.length);
        const scope = !visibleModel.anatomy.sites?.checks ? 'Check analysis unavailable in this snapshot.' :
            entry.boundary.registration && !entry.boundary.participant && !entry.boundary.inline ?
                'The local handler could not be resolved.' :
                'Scope limited to recognized early exits in the straight-line prefix of the local body. Middleware and indirect checks are unknown.';
        section.body.append(mkEl('p', 'arch-muted', (gates.length ? 'Source order. ' :
            'No check located for this operation. ') + scope));
        for (const [i, gate] of gates.entries()) {
            section.body.append(followOperation(gate, (i + 1) + ' · ' + gate.mechanism + ' · ' + gate.check.rule));
            checkEvidence(section.body, gate, snapId, observed);
        }
        inspectorBody.append(section.details);
    }

    function upstream(body, fn) {
        const { callers, inputs } = participation().exchange;
        for (const port of inputs.get(fn.id) || []) body.append(followOperation(port, 'Entry → ' + port.label));
        for (const caller of callers.get(fn.id) || []) body.append(followOperation(caller, 'Possible caller · ' + caller.label));
    }

    function renderExchange(entry, snapId) {
        const { peer, boundary, points } = entry;
        const { direction, format, request, replies, participant, initiator, hub, signature } = boundary;
        const head = points[0], inbound = direction === 'inbound';
        const local = head.home?.name || 'Local endpoint';
        const card = mkEl('div', 'organism-hero-card organism-flow-block organism-system-card');
        card.dataset.exchangeDirection = direction;
        card.append(mkEl('strong', '', inbound ? peer + ' → ' + local : local + ' → ' + peer),
            factRow(request ? 'Returned data' : 'Format', format));
        if (boundary.requestKind || request) card.append(factRow('Initiated by', initiator || 'Unknown'));
        if (boundary.input) card.append(factRow('Declared input', boundary.input));
        if (boundary.declaration) {
            const type = boundary.declaration;
            const link = factButton(M.fact('Local declaration · ' + type.name, type.source), snapId);
            link.dataset.exchangeType = type.name;
            card.append(link);
            for (const member of type.members) card.append(factButton(M.fact(member.role, member.source), snapId));
        }
        if (signature) card.append(factButton(M.fact(signature.pattern + ' · ' + signature.request + ' → ' +
            signature.response, signature.source), snapId));
        if (boundary.contract) card.append(factButton(M.fact('Contract · ' + format, boundary.contract), snapId));
        if (boundary.responseOperation) card.append(factRow('Response operation', boundary.responseOperation));
        if (boundary.opaque) card.append(mkEl('p', 'arch-muted',
            'Route ends at ' + peer + '. The implementation is opaque. A response here describes the local contract.'));
        if (request) card.append(followOperation(request, 'Request → ' + request.label));
        for (const reply of replies) card.append(followOperation(reply, 'Response → ' + reply.boundary.format));
        if (boundary.requestKind && !replies.length) card.append(factRow('Response', 'Return operation unknown'));
        if (hub) {
            card.append(mkEl('p', 'arch-muted', 'The project bus groups possible routes by subject. The external broker carries messages. A connection identifies a client endpoint. Delivery is unknown.'));
            const button = mkButton('Project bus · ' + hub.displayName, () => inspectMember(null, 'messageBus', hub));
            button.dataset.projectBus = hub.id;
            card.append(button);
            for (const connection of boundary.connections || []) {
                card.append(followOperation(connection, 'Connection in project · ' + connection.peer));
            }
        }
        if (inbound && !request) {
            const handler = points.find(p => p.role === 'Handler');
            card.append(factRow('First local receiver', handler ? handler.home?.name + ' · ' + handler.label :
                local + ' · handler unknown'));
        }
        if (participant) {
            const path = participation().paths.get(participant.id);
            if (path) card.append(followOperation(path, (inbound && !request ? 'Explore from source → ' : 'Upstream · ') + participant.name));
            else card.append(factButton(M.symbol(participant), snapId));
            if (!inbound || request) upstream(card, participant);
        } else if (inbound && !request) {
            if (boundary.path) card.append(followOperation(boundary.path, 'Explore from source → ' + boundary.operation));
            card.append(factButton(M.fact('First known site', head.source), snapId));
        }
        inspectorBody.append(card);
        portChecks(entry, snapId);
    }

    function renderSite(entry, snapId) {
        const { layer, label, points, mechanism, send, receive, bus, subject, sender, site } = entry;
        const structural = layer === 'foundation' || layer === 'contracts';
        const card = mkEl('div', 'organism-hero-card organism-system-card');
        const previous = participation().byId.get(entry.back?.at(-1));
        if (previous) inspectorBody.append(mkButton('← Back to ' + previous.label, () =>
            showSite({ ...previous, back: entry.back.slice(0, -1) }), 'arch-btn organism-path-back'));
        card.dataset.selectedSite = layer;
        card.dataset.mechanism = mechanism;
        card.append(mkEl('span', 'organism-kind-pill', layerNames[layer] + ' · ' + mechanism),
            mkEl('h4', '', label));
        const note = text => card.append(mkEl('p', 'organism-hero-summary', text));
        note(structural ? 'Static dependency · potential impact of an edit' : 'Explore from source · possible operation');
        if (!structural) card.append(exploreButton(startAt(entry)));
        if (entry.reason) note(entry.reason);
        if (!overlays.has(layer)) note('Overlay hidden · select ' + layerNames[layer] + ' to restore this site.');
        if (entry.gap) note(entry.gap);
        if (entry.decl && !points.some(p => p.role === 'Produces')) note('Producer unknown.');
        if (entry.decl && !points.some(p => p.role === 'Consumes')) note('Consumer unknown.');
        if (send?.inputType) note('Declared input · ' + send.inputType);
        if (layer === 'transport' && !send && !receive && !bus && !entry.caller) note('No remote peer resolved at this site.');
        if (entry.peer && !entry.boundary) note('External or unresolved peer · ' + entry.peer);
        if (send || receive) {
            if (mechanism === 'IPC') note('Process boundary · pipe, socket or process channel. Peer process identity unknown.');
            if (mechanism === 'Queue') note('Queue boundary · producer → destination → eligible consumer. Routing rule unknown.');
            if (mechanism === 'Bridge') note('Runtime boundary · sender → named handler');
            if (mechanism === 'gRPC') note(receive?.pattern || send?.pattern || 'RPC pattern unknown');
            card.append(factRow('Request', send?.request || receive?.request || 'Wire format unknown'),
                factRow('Response', receive?.response || (entry.reply?.length ? 'Response operations below' : 'Return path and format unknown')));
            if (send && receive) note('Candidate match by ' + mechanism + ' operation and destination.');
            if (receive?.handler && !points.some(p => p.role === 'Handler')) note('Unresolved handler · ' + receive.handler);
            if (receive && !receive.handler && !receive.inlineHandler && receive.direction !== 'interface') {
                note('Receiving operation found. Handler implementation unknown.');
            }
        }
        if (bus) {
            if (sender) note((sender.code?.subjectExpression || 'Topic') + ' → ' + subject.subject);
            if (entry.listener) note(M.matchReason(subject, entry.listener));
            if (sender) note('Wire expression · ' + (sender.code?.payload || 'unknown') +
                (sender.role === 'request' ? ' · reply path unknown' : ' · one-way publication'));
            if (site) {
                note(M.deliveryRule(bus, site));
                if (!points.some(p => p.role === 'Handler')) note('Handler unresolved · ' + (site.code?.callback || 'unknown'));
            }
            note('Receipt unknown. A topic match cannot identify a delivered message.');
            const topic = mkButton('Topic · ' + subject.subject, () => inspectMember(null, 'messageSubject',
                { ...subject, busId: bus.id, busName: bus.displayName }), 'arch-btn');
            topic.dataset.systemTopic = subject.subject;
            card.append(topic);
            if (sender) card.append(mkButton('Follow a message', () => openMessageRoute(bus, subject, sender), 'arch-btn'));
            if (sender?.code?.projection) {
                const input = sender.code.projection;
                note('Input · ' + input.type + ' → ' + sender.code.payload + ' · UTF-8 bytes of ' + input.sentField);
                card.append(factButton(M.fact(input.type, input.declaration), snapId));
                for (const field of input.fields) card.append(factButton(M.fact(field.name +
                    (field.name === input.sentField ? ' · used' : ' · omitted'), field.source), snapId));
            }
        }
        inspectorBody.append(card);
        if (entry.boundary) renderExchange(entry, snapId);
        if (entry.check) {
            checkEvidence(inspectorBody, entry, snapId, reachedChecks());
            if (entry.protects.length) systemRows('Protected operations', entry.protects);
            else inspectorBody.append(factButton(M.fact('Local body · ' + entry.label, entry.check.entry), snapId));
        }
        if (layer === 'transport' && entry.exchanges?.length) {
            systemRows('External ports', entry.exchanges);
            for (const port of entry.exchanges) if (port.boundary.direction === 'inbound') portChecks(port, snapId);
        }
        if (layer === 'control') renderControl(entry, snapId);
        if (entry.resource) renderStateResource(entry, snapId);
        if (entry.actions || entry.resource) {
            whyHere(points.map(p => M.fact(p.role + ' · ' + p.label, p.source)));
            return;
        }
        for (const linked of new Set([entry.contract, entry.route, ...entry.routes || [], ...entry.joints || []].filter(Boolean))) {
            inspectorBody.append(siteRow(linked));
        }
        if (entry.caller) inspectorBody.append(factButton(M.symbol(entry.caller), snapId));
        const endpoints = mkSection(structural ? 'Definition and uses' : 'Operations and ports', points.length, true);
        const facts = [];
        const seenPeers = new Set([entry.contract, entry.route, ...entry.routes || [], ...entry.joints || []]);
        for (const p of points) {
            const citation = M.fact(p.role + ' · ' + p.home?.name + ' · ' + p.label, p.source);
            facts.push(citation);
            const action = factButton(citation, snapId);
            action.dataset.systemPoint = p.role;
            endpoints.body.append(action);
            const peers = participation().bySite.get(M.siteKey(p.source)) || [];
            for (const peer of peers) if (peer.entry.layer !== layer && !seenPeers.has(peer.entry)) {
                seenPeers.add(peer.entry);
                endpoints.body.append(siteRow(peer.entry, peer.point));
            }
        }
        inspectorBody.append(endpoints.details);
        for (const m of entry.decl?.members || []) {
            const field = M.fact(m.role, m.source);
            facts.push(field);
            inspectorBody.append(factButton(field, snapId));
        }
        for (const loc of entry.returns || []) inspectorBody.append(factButton(M.fact('Return', loc), snapId));
        for (const reply of entry.reply || []) {
            const response = M.fact('Response · ' + reply.operation, reply.source);
            const action = factButton(response, snapId);
            action.dataset.systemPoint = 'Response';
            facts.push(response);
            inspectorBody.append(action);
        }
        whyHere(facts);
    }

    function cellSystems(cell) {
        const index = participation();
        const layers = new Set();
        for (const role of cell.roles) {
            for (const { entry } of index.bySite.get(M.siteKey(role.site)) || []) layers.add(entry.layer);
        }
        return Array.from(layers);
    }

    function systemParticipation(detail, cell = null) {
        const index = participation();
        const keys = new Set();
        const members = cell ? [cell] : detail.cells;
        for (const unit of members) {
            for (const role of unit.roles) keys.add(M.siteKey(role.site));
        }
        const entries = new Map();
        for (const key of keys) for (const { entry } of index.bySite.get(key) || []) {
            entries.set(entry.id, entry);
        }
        if (entries.size) systemRows('Participating operations', Array.from(entries.values()), !!overlays.size);
        if (!cell) return;
        for (const local of index.locals) {
            if (!local.points.some(p => keys.has(M.siteKey(p.source)))) continue;
            const section = mkSection('Local type · ' + local.decl.name, local.decl.kind, true);
            for (const p of local.points) section.body.append(factButton(M.fact(p.role, p.source), currentSnapshotId()));
            for (const field of local.decl.members) section.body.append(factButton(M.fact(field.role, field.source), currentSnapshotId()));
            inspectorBody.append(section.details);
        }
    }

    // A route owns one publisher selection. Both overlays refer back to that exact endpoint.
    function openMessageRoute(bus, subject, sender, endpoint = sender) {
        const item = M.messageRoute(bus, subject, sender, visibleIdx);
        const home = organOfModule(endpoint.moduleId, endpoint.code?.handlerId || endpoint.functionId);
        dismissCutaway();
        if (shellMode !== 'shell') setShellMode('shell', { fitAfterExit: false });
        const hit = {
            kind: 'messageRoute', id: item.id, item, organId: home && home.id,
            transport: true, contracts: !!(sender.code && sender.code.projection), sample: null
        };
        selectAndInspect(hit, { focusCamera: false });
        inspectorBody.scrollTop = 0;
    }

    function renderMessageLinks(accept) {
        const buses = visibleModel && visibleModel.anatomy && visibleModel.anatomy.messageBuses || [];
        const links = [];
        for (const bus of buses) {
            // Enter the same route from either side. A registration alone still has a subject
            // inspector when no sender can be identified in this snapshot.
            const listeners = new Map(), incoming = new Map();
            for (const topic of bus.subjects) {
                for (const site of topic.subscribers) {
                    if (accept(site, topic)) listeners.set(site.fileId + ':' + site.line, { topic, site });
                }
            }
            if (listeners.size) {
                for (const d of bus.deliveries || []) {
                    const listener = listeners.get(d.targetFileId + ':' + d.targetLine);
                    if (!listener) continue;
                    listener.matched = true;
                    incoming.set(d.subjectId + '|' + d.sourceFileId + ':' + d.sourceLine, listener.site);
                }
            }
            for (const subject of bus.subjects) {
                for (const sender of subject.publishers) {
                    const receiver = incoming.get(subject.id + '|' + sender.fileId + ':' + sender.line);
                    if (!accept(sender, subject) && !receiver) continue;
                    const origin = visibleIdx.functionsById.get(sender.functionId);
                    const name = origin ? origin.name : sender.role;
                    const row = hitRow(receiver ? subject.subject + ' ⇢ ' + (receiver.code?.callback || 'Subscriber')
                        : name + ' → ' + subject.subject, bus.displayName,
                        receiver ? 'Possible delivery · registration line ' + receiver.line :
                            (sender.code?.payload || sender.filePath) + ' · line ' + sender.line, '',
                        () => openMessageRoute(bus, subject, sender, receiver));
                    row.dataset.routeSubject = subject.subject;
                    links.push(row);
                }
            }
            for (const listener of listeners.values()) {
                if (listener.matched) continue;
                const { site, topic } = listener;
                const item = Object.assign({ busId: bus.id, busName: bus.displayName }, topic);
                links.push(hitRow(topic.subject, 'Registration', 'No known publisher · line ' + site.line, '',
                    () => inspectMember(organOfModule(site.moduleId, site.code?.handlerId || site.functionId)?.id, 'messageSubject', item)));
            }
        }
        if (!links.length) return;
        const section = mkSection('Follow a message', links.length, true);
        section.body.append(...links);
        inspectorBody.append(section.details);
    }

    function renderMessageRoute(hit, snapId) {
        const route = hit.item;
        const { bus, subject, sender, origin, receivers } = route;
        const send = sender.code || {};
        const projection = send.projection;
        const example = hit.sample;
        const ownerName = site => (organOfModule(site.moduleId, site.code?.handlerId || site.functionId) ||
            visibleIdx.modulesById.get(site.moduleId) || {}).name || site.moduleId;
        const hero = mkEl('div', 'organism-hero-card organism-message-route');
        hero.dataset.routeId = route.id;
        hero.append(mkEl('span', 'organism-kind-pill', example ? 'Simulation · supplied example' : 'Explore from source'));
        hero.append(mkEl('h4', '', ownerName(sender) + ' → ' + bus.displayName + ' · ' + subject.subject));
        const actions = mkEl('div', 'organism-action-row');
        function refresh(control) {
            if (sceneApi) sceneApi.setSelection(hit);
            renderInspector();
            const next = inspectorBody.querySelector('[data-route-control="' + control + '"]');
            if (next instanceof HTMLElement) next.focus({ preventScroll: true });
        }
        for (const key of ['transport', 'contracts']) {
            const button = mkButton(key === 'transport' ? '→ Transport' : '◇ Contracts', () => {
                hit[key] = !hit[key];
                refresh(key);
            }, 'arch-btn' + (hit[key] ? ' on' : ''));
            button.dataset.routeControl = key;
            button.setAttribute('aria-pressed', String(hit[key]));
            actions.append(button);
        }
        const start = () => {
            const entry = participation().bySite.get(M.siteKey(sender))?.find(({ entry }) =>
                entry.layer === 'transport' && entry.sender === sender)?.entry;
            return entry ? startAt(entry) : { label: subject.subject, source: sender, fnId: origin?.id };
        };
        hero.append(actions, mkButton('Explore from source', () => openScenario(start()), 'arch-btn'));
        if (M.supportsOrderExample(projection) && receivers.length <= 1 && !receivers.some(r => r.site.code?.queueGroup)) {
            const simulate = mkButton(example ? 'Return to source exploration' : 'Simulate example · ID "42", Cents 1500', () => {
                hit.sample = example ? null : M.orderExample(projection, '42', 1500);
                openScenario(start(), hit.sample);
                refresh('example');
            }, 'arch-btn organism-primary-btn');
            simulate.dataset.routeControl = 'example';
            hero.append(simulate);
        }
        if (example) {
            hero.append(mkEl('p', 'organism-hero-summary', 'Supplied input · ' + example.input));
            hero.append(mkEl('p', 'organism-wire-value', send.payload + ' → ' + example.wire));
            hero.append(mkEl('p', 'organism-hero-summary', 'Derived from ID as UTF-8. Cents is omitted from the message.'));
        }
        inspectorBody.append(hero);
        whyHere(M.routeFacts(route, visibleIdx, example));

        function source(parent, label, role, location, layer = '') {
            if (!location) return;
            const address = location.filePath + ':' + location.line;
            const row = hitRow(label, role, address + ' ↗', '', () => openSource(location.filePath, location.line, undefined, snapId));
            row.dataset.routeSource = address;
            if (layer) row.dataset.routeLayer = layer;
            parent.append(row);
        }
        function note(parent, text) {
            parent.append(mkEl('p', 'organism-hero-summary', text));
        }
        function section(title) {
            const sec = mkSection(title, '', true);
            sec.details.classList.add('organism-route-section');
            inspectorBody.append(sec.details);
            return sec.body;
        }
        function unmatched(parent) {
            note(parent, 'No known subscriber' + (isFolderFiltered ? ' in this folder' : '') + '. The outgoing publication remains visible.');
        }
        const input = section('Sender · ' + ownerName(sender));
        if (origin) source(input, origin.name, 'Function', origin.sourceLocation);
        if (hit.transport) {
            source(input, sender.snippet || subject.subject, sender.role, sender, 'transport');
            note(input, (send.subjectExpression || subject.symbol || 'Subject') + ' → ' + subject.subject);
            source(input, subject.subject, 'Subject definition', send.subjectDefinition);
        }
        if (hit.contracts) {
            const contract = section('◇ Contracts · message boundary');
            if (projection) {
                source(contract, projection.parameter + ' · ' + projection.type, 'Input type', projection.declaration);
                for (const field of projection.fields) {
                    const sent = field.name === projection.sentField;
                    source(contract, field.name + ' · ' + field.type, sent ? 'Used for bytes' : 'Omitted', field.source);
                }
                note(contract, 'Only ' + projection.sentField + ' becomes bytes. The struct stays in ' + ownerName(sender) + '.');
            } else {
                note(contract, 'Input type and field selection unresolved.');
            }
            source(contract, send.payload || sender.snippet || subject.subject, 'Wire expression', sender, 'contracts');
            if (projection) note(contract, '[]byte · UTF-8' + (example ? ' · ' + example.wire : ' · value unknown'));
        }
        if (!hit.transport && !hit.contracts) note(input, 'Overlays hidden. Select Transport or Contracts to inspect the crossing.');
        if (!receivers.length) unmatched(input);
        for (const [index, receiver] of receivers.entries()) {
            const { site, listener, handler, calls } = receiver;
            const detail = site.code || {};
            const destination = section('→ ' + ownerName(site) + ' · ' + (detail.callback || 'Subscription'));
            destination.parentElement.dataset.receiver = String(index);
            const exact = listener.subject === subject.subject && !/[* >]/.test(subject.subject);
            note(destination, 'Possible delivery · ' + (exact ? 'exact subject' : 'pattern') + ' match to ' + listener.subject +
                '. Source alone cannot establish receipt.');
            note(destination, M.deliveryRule(bus, site));
            if (hit.transport) {
                source(destination, site.snippet || listener.subject, 'Registration', site);
                if (listener.id !== subject.id) source(destination, listener.subject, 'Pattern definition', detail.subjectDefinition);
            }
            if (!handler) {
                note(destination, 'Handler unresolved.');
                continue;
            }
            source(destination, handler.name, 'Handler', handler.sourceLocation);
            if (example) note(destination, 'Assumed delivery for this example · received bytes = ' + example.wire);
            for (const step of calls) {
                const { call, target, outputs } = step;
                source(destination, call.expression, 'Call site', call.source);
                if (call.use === 'stringFromData') {
                    note(destination, example ? 'Derived receiver string · ' + example.decoded : 'Message bytes → string · value unknown');
                }
                if (target) source(destination, target.name, 'Definition', target.sourceLocation);
                else note(destination, 'Target unresolved.');
                for (const output of outputs) {
                    const { topic, publication } = output;
                    source(destination, publication.snippet || topic.subject, publication.role, publication);
                    if (output.forwarded) note(destination, 'Reuses message data' + (example ? ' · ' + example.wire : ''));
                    const next = mkButton('Follow → ' + topic.subject, () => openMessageRoute(bus, topic, publication), 'arch-btn');
                    next.dataset.routeSubject = topic.subject;
                    destination.append(next);
                    if (!bus.deliveries.some(d => d.subjectId === topic.id && d.sourceFileId === publication.fileId &&
                        d.sourceLine === publication.line)) unmatched(destination);
                }
            }
        }
    }

    // Keep the scene selection while the reader follows a source citation. The source
    // bridge will resolve the path against the same snapshot, including captured edits.
    function factButton(site, snapId) {
        const where = site.filePath ? site.filePath + (site.line ? ':' + site.line +
            (site.endLine > site.line ? '–' + site.endLine : '') : '') : '';
        const module = site.moduleId && visibleIdx.modulesById.get(site.moduleId);
        const open = site.filePath ? () => openSource(site.filePath, site.line, site.endLine, snapId)
            : module ? () => inspectMember(selection?.organId || cutawayId, 'module', module) : null;
        const row = open ? mkButton('', open, 'organism-evidence-action') : mkEl('div', 'organism-evidence-action');
        row.dataset.precision = site.precision;
        if (where) row.dataset.atlasSource = where;
        row.append(mkEl('span', 'organism-hit-sub', site.origin + ' · ' + site.precision),
            mkEl('strong', '', site.label || site.precision));
        if (where) row.append(mkEl('span', 'arch-path', where + ' ↗'));
        return row;
    }

    function deferredSection(title, badge, fill) {
        const section = mkSection(title, badge, false);
        section.details.addEventListener('toggle', function load() {
            if (!section.details.open) return;
            section.details.removeEventListener('toggle', load);
            fill(section.body);
        });
        return section.details;
    }

    function evidenceRows(parent, facts, snapId) {
        const seen = new Set();
        for (const site of facts) {
            const key = JSON.stringify(site);
            if (seen.has(key)) continue;
            seen.add(key);
            parent.append(factButton(site, snapId));
        }
        if (!seen.size) parent.append(mkEl('p', 'arch-muted', 'Unknown · no source sites in this snapshot.'));
    }

    function whyHere(facts, parent = inspectorBody) {
        const snapId = currentSnapshotId();
        const section = deferredSection('Why here?', '', body => evidenceRows(body, facts, snapId));
        section.dataset.atlasWhy = '';
        parent.append(section);
    }

    function renderAtlasCounts(groupId = null) {
        const st = currentState(), full = st.model;
        if (!full) return;
        const filtered = isFolderFiltered || !isAllLayersEnabled() || atlasFocus || neighborFocus;
        let visibility = null;
        if (filtered) {
            const layers = M.evaluateLayerVisibility(visibleModel, currentLayerFilterArg());
            const focus = M.evaluateFocusVisibility(visibleModel, layers, atlasFocus);
            visibility = M.combineVisibility(focus, M.evaluateNeighborIsolation(visibleModel, neighborFocus));
            visibility.focus = atlasFocus;
        }
        const snap = full.snapshotId;
        const selectedRecording = st.comparison ? scenarioRecord : st.activeRecording;
        const recording = selectedRecording?.snapshotId === snap ? selectedRecording : null;
        const metrics = M.atlasCounts(full, groupId, visibility, recording);
        const profile = full.anatomy?.profile || {};
        const inclusion = profile.includesTestsAndDocs || profile.excludedSummary?.startsWith('Showing all') ?
            'Tests and docs included' : profile.includesTestsAndDocs === false ? 'Tests and docs excluded' : 'Test and doc coverage unknown';
        const summary = mkEl('div', 'organism-count-summary');
        summary.append(mkEl('strong', '', 'Size and coupling'),
            mkEl('div', 'arch-path', snap + ' · ' + inclusion),
            mkEl('div', 'organism-hit-sub', (filtered ? 'Visible / snapshot total · ' : '') +
                'Source structure · + means the full count is unknown.'));
        const grid = mkEl('div', 'organism-kpi-grid');
        const disclosure = mkEl('div', 'organism-count-disclosure');
        const list = mkSection('Boundaries and dependencies', '', false);
        function count(metric) {
            if (metric.name === 'Recorded message events' && !recording) return 'Unknown';
            return (filtered ? metric.visible + ' / ' : '') + metric.total + (metric.unknown ? '+' : '');
        }
        function rows(body, metric) {
            if (metric.name === 'Recorded message events') {
                body.append(mkEl('p', 'arch-muted', recording ?
                    'Recorded observation · ' + (recording.id || recording.name || snap) + ' · sends and receives counted separately.'
                    : 'No recording bound to this snapshot.'));
            }
            if (!metric.rows.length) body.append(mkEl('p', 'arch-muted', 'None identified in this scope.'));
            for (const row of metric.rows) {
                const details = deferredSection(row.title, filtered ? row.visible ? 'Visible' : 'Filtered' : '',
                    el => evidenceRows(el, row.facts, snap));
                details.dataset.participant = row.id;
                body.append(details);
            }
        }
        for (const [i, metric] of metrics.entries()) {
            if (i < 4) {
                const tile = mkButton('', () => {
                    const wasOpen = tile.getAttribute('aria-expanded') === 'true';
                    grid.querySelectorAll('button').forEach(b => b.setAttribute('aria-expanded', 'false'));
                    disclosure.replaceChildren();
                    if (wasOpen) return;
                    tile.setAttribute('aria-expanded', 'true');
                    rows(disclosure, metric);
                }, 'organism-kpi-tile');
                tile.append(mkEl('span', 'organism-kpi-val', count(metric)), mkEl('span', 'organism-kpi-lbl', metric.name));
                tile.setAttribute('aria-expanded', 'false');
                tile.dataset.metric = metric.name;
                grid.append(tile);
            } else {
                const details = deferredSection(metric.name, count(metric), body => rows(body, metric));
                details.dataset.metric = metric.name;
                list.body.append(details);
            }
        }
        const partial = metrics.find(m => m.name === 'Files with limited analysis');
        if (partial?.total) summary.append(mkEl('div', 'organism-hit-sub',
            'Partial analysis · file only for ' + partial.total + '. Unrecognized functions are unknown.'));
        summary.append(grid, disclosure, list.details);
        inspectorBody.append(summary);
    }

    function roleRows(parent, roles, groupId) {
        for (const r of roles) {
            const site = r.site;
            const address = site.filePath ? site.filePath + (site.line ? ':' + site.line : '') : site.moduleId;
            const row = hitRow(r.label, r.name, address, '', () => inspectMember(groupId, 'atlasRole', r));
            row.dataset.atlasRole = r.name;
            row.dataset.sourceId = r.sourceId;
            parent.append(row);
        }
    }

    function jobRow(job, groupId) {
        const row = hitRow(job.name, 'Suggested', job.reason, '', () => inspectMember(groupId, 'atlasJob', job));
        row.dataset.atlasJob = job.name;
        return row;
    }

    function renderCell(cell, group) {
        const hero = mkEl('div', 'organism-hero-card');
        hero.dataset.atlasCell = cell.id;
        const scope = cell.functions.some(fn => fn.sourceLocation) ?
            cell.functions.length === 1 ? 'Function' : 'Cooperating functions' : cell.files.length ? 'File' : 'Module';
        hero.append(mkEl('span', 'organism-kind-pill', 'Suggested cell · ' + scope),
            mkEl('h4', '', cell.name), mkEl('p', 'organism-hero-summary', cell.responsibility),
            mkEl('div', 'arch-path', group.name + ' · ' + (cell.files.map(f => f.filePath).join(' + ') || 'Module only')));
        inspectorBody.append(hero);
        whyHere([M.fact('Grouped by resolved calls, registration or available declaration scope.', null, 'suggestion', 'Heuristic'),
            ...cell.facts]);
        systemParticipation(null, cell);
        const trigger = cell.triggers.filter(r => r.name !== 'Public method');
        inspectorBody.append(factRow('Trigger', (trigger.length ? trigger : cell.triggers).map(r => r.label).join(', ') || 'Unknown'));
        if (cell.jobs.length) {
            const jobs = mkSection('Cooperating operations', cell.jobs.length, true);
            for (const job of cell.jobs) jobs.body.append(jobRow(job, group.id));
            inspectorBody.append(jobs.details);
        }
        function roles(title, sites, open = true) {
            const section = mkSection(title, sites.length, open);
            roleRows(section.body, sites, group.id);
            if (!sites.length) section.body.append(mkEl('p', 'arch-muted', 'Unknown · no supported site.'));
            inspectorBody.append(section.details);
        }
        for (const [label, direction] of [['Inbound receptors', 'inbound'], ['Outbound ports', 'outbound'],
            ['Bidirectional requests and replies', 'bidirectional']]) {
            roles(label, cell.roles.filter(r => r.direction === direction));
        }
        roles('Operations and roles', cell.roles.filter(r => !r.direction && r.name !== 'Owned state'));
        roles('Owned state', cell.roles.filter(r => r.name === 'Owned state'));
        renderMessageLinks(site => cell.roles.some(r => r.site.filePath === site.filePath && r.site.line === site.line));
        for (const file of cell.files) {
            inspectorBody.append(hitRow(file.name, 'Source file', file.filePath, '', () => inspectMember(group.id, 'file', file)));
        }
    }

    function renderCellPart(hit, group, snapId) {
        const item = hit.item;
        const detail = M.atlasAnatomy(visibleModel, visibleIdx, group);
        const cell = detail.cells.find(c => c.id === item.cellId);
        if (cell) inspectorBody.append(mkButton('← Cell · ' + cell.name, () => inspectMember(group.id, 'atlasCell', cell),
            'arch-btn organism-cell-back'));
        const hero = mkEl('div', 'organism-hero-card');
        if (hit.kind === 'atlasRole') {
            hero.dataset.selectedRole = item.name;
            hero.append(mkEl('span', 'organism-kind-pill', item.name + (item.direction ? ' · ' + item.direction : '')),
                mkEl('h4', '', item.label), factButton(item.site, snapId));
            inspectorBody.append(hero);
            hero.append(exploreButton({ label: item.label, source: item.site }));
            whyHere(item.facts);
            for (const { entry, point } of participation().bySite.get(M.siteKey(item.site)) || []) {
                inspectorBody.append(siteRow(entry, point));
            }
            const same = detail.roles.filter(r => r.sourceId === item.sourceId && r.id !== item.id);
            if (same.length) {
                inspectorBody.append(mkEl('h5', '', 'Other roles at this site'));
                roleRows(inspectorBody, same, group.id);
            }
            const file = detail.files.find(f => f.filePath === item.site.filePath);
            if (file) inspectorBody.append(mkButton('All roles in ' + file.name, () => inspectMember(group.id, 'file', file)));
            if (cell) for (const job of cell.jobs) inspectorBody.append(jobRow(job, group.id));
            return;
        }
        hero.dataset.selectedJob = item.name;
        hero.append(mkEl('span', 'organism-kind-pill', 'Suggested group · Heuristic'), mkEl('h4', '', item.name),
            mkEl('p', 'organism-hero-summary', item.reason));
        inspectorBody.append(hero);
        whyHere(item.facts);
        inspectorBody.append(mkEl('h5', '', 'Possible order · direct calls'));
        for (const { fn, call } of item.steps) {
            inspectorBody.append(factButton(M.symbol(fn), snapId), factButton(M.fact(call.expression, call.source), snapId));
            if (call.use === 'stringFromData') inspectorBody.append(factRow('Conversion', 'Message bytes → string'));
        }
        if (item.steps.length > 1) inspectorBody.append(mkEl('p', 'arch-muted', 'Caller order is unknown.'));
        inspectorBody.append(factButton(M.symbol(item.fn), snapId),
            factButton(M.fact('Write · ' + item.change.expression, item.change.source), snapId),
            mkEl('h5', '', 'State owner'), factButton(M.fact('Package map · ' + item.change.name, item.change.declaration), snapId));
    }

    // ---- Atlas organ selection. The scene and outline pass only snapshot IDs.
    /** @type {string|null} */ let cutawayId = null;

    function findOrgan(id) {
        const anatomy = visibleModel && visibleModel.anatomy;
        return id && anatomy && (anatomy.organGroups || []).find(group => group.id === id);
    }

    function selectOrgan(id, parentId = null) {
        const group = findOrgan(id);
        if (!group) return;
        if (cutawayId && cutawayId !== id) dismissCutaway();
        if (shellMode !== 'shell') setShellMode('shell', { fitAfterExit: false });
        inspectMember(parentId, 'organ', group);
    }

    function inspectMember(organId, kind, item) {
        const hit = { kind, id: item.id, item, organId };
        selectAndInspect(hit, { focusCamera: false });
        inspectorBody.scrollTop = 0;
    }

    function dismissCutaway() {
        cutawayId = null;
        cutaway.hidden = true;
        cutaway.replaceChildren();
    }

    function closeCutaway() {
        const id = cutawayId;
        dismissCutaway();
        selectOrgan(id);
        const button = inspectorBody.querySelector('[data-organism-control="open-cutaway"]');
        if (button instanceof HTMLElement) button.focus();
    }

    function directionLabel(direction) {
        return direction === 'inbound' ? '↘ In' : direction === 'outbound' ? '↗ Out' : '↕ In / out';
    }

    // An orthographic section on the stage leaves the underlying orbit, zoom and layout intact.
    // Its membrane has no picking surface. Each button targets an actual element in the model.
    function openCutaway(group, rebuilding = false) {
        const detail = M.atlasAnatomy(visibleModel, visibleIdx, group);
        cutawayId = group.id;
        const header = mkEl('header', 'organism-section-head');
        const close = mkButton('Close cutaway', closeCutaway, 'arch-btn', 'Restore the selected organ (Esc)');
        close.dataset.organismControl = 'close-cutaway';
        header.append(mkButton(group.name, () => selectOrgan(group.id), 'organism-crumb-btn'), close);
        const membrane = mkEl('div', 'organism-membrane');
        function pick(kind, item, label, className, title) {
            const button = mkButton(label, () => inspectMember(group.id, kind, item), className, title);
            button.dataset.pickId = item.id;
            button.dataset.pickKind = kind;
            return button;
        }
        function rim(ports, name) {
            if (!ports.length) return;
            const edge = mkEl('div', 'organism-rim');
            edge.setAttribute('aria-label', name);
            ports.forEach(port => {
                const label = directionLabel(port.direction) + ' · ' + port.title;
                edge.append(pick('organPort', port, label, 'organism-rim-port', label));
            });
            membrane.append(edge);
        }
        rim(detail.ports.filter(p => p.direction !== 'outbound'), 'Inputs and bidirectional ports');
        const tissue = mkEl('div', 'organism-tissue');
        detail.modules.forEach(mod => {
            const cluster = mkEl('div', 'organism-cell-cluster');
            cluster.append(pick('module', mod, mod.modulePath, 'organism-module-name', mod.modulePath));
            const cells = mkEl('div', 'organism-cell-grid');
            (visibleIdx.filesByModule.get(mod.id) || []).forEach(file => {
                cells.append(pick('file', file, file.name, 'organism-cut-cell', file.filePath));
            });
            cluster.append(cells);
            tissue.append(cluster);
        });
        membrane.append(tissue);
        const units = mkEl('div', 'organism-internal-links organism-behavior-list');
        units.append(mkEl('strong', '', 'Behavioral cells'));
        for (const cell of detail.cells) {
            const button = pick('atlasCell', cell, cell.name, 'organism-cut-link', cell.responsibility);
            button.dataset.cellSystems = cellSystems(cell).join(' ');
            units.append(button);
        }
        membrane.append(units);
        if (detail.links.length) {
            const links = mkEl('div', 'organism-internal-links');
            links.append(mkEl('strong', '', 'Internal connections'));
            detail.links.forEach(link => {
                const kind = link.kind === 'vessel' ? 'Modules' : 'Files';
                links.append(pick(link.kind, link.item, kind + ' · ' + link.title, 'organism-cut-link', link.title));
            });
            membrane.append(links);
        }
        rim(detail.ports.filter(p => p.direction === 'outbound'), 'Outputs');
        cutaway.replaceChildren(header, membrane);
        cutaway.hidden = false;
        cutaway.scrollTop = 0;
        if (rebuilding) return;
        selectOrgan(group.id);
        close.focus();
    }

    function renderOrganPort(port, snapId) {
        const hero = mkEl('div', 'organism-hero-card');
        hero.dataset.portId = port.id;
        hero.append(mkEl('span', 'organism-kind-pill', 'Membrane port · ' + port.direction));
        hero.append(mkEl('h4', '', port.title));
        const site = port.site;
        if (site && site.filePath) {
            const address = site.filePath + (site.line ? ':' + site.line : '');
            hero.append(mkButton(address, () => openSource(site.filePath, site.line, undefined, snapId), 'arch-btn arch-path'));
        }
        inspectorBody.append(hero);
        const target = port.target;
        if (!['systemSite', 'entryPoint', 'function', 'messageSubject'].includes(target.kind)) {
            hero.append(exploreButton({ label: port.title, source: site, moduleId: target.item.moduleId }));
        }
        if (target.kind === 'systemSite') renderSite(target.item, snapId);
        else if (target.kind === 'entryPoint') renderEntryPointInspector(target.item, snapId);
        else if (target.kind === 'externalExchange') renderExternalExchangeInspector(target.item, snapId);
        else if (target.kind === 'function') renderFunctionInspector(target.item, snapId);
        else if (target.kind === 'messageSubject') renderMessageSubjectInspector(target.item, snapId);
        else renderVesselInspector(target.item, target.kind, snapId);
    }

    // The native preview already contains the resolved groups. Keep the form local,
    // and apply only the token of the exact result currently on screen.
    /** @type {any} */ let boundaryEditor = null;

    function editBoundaries(group) {
        const st = currentState(), model = st.model, data = model.boundaries;
        const groups = model.anatomy.organGroups, idx = M.indexModel(model);
        const source = groups.find(g => g.id === group.id);
        const panel = mkEl('section', 'organism-boundaries');
        const editor = { panel, group: group.id, token: data.token, update };
        boundaryEditor = editor;
        const button = (label, key, action) => {
            const b = mkButton(label, action);
            b.dataset.boundary = key;
            return b;
        };
        const line = text => mkEl('div', 'organism-hit-sub', text);
        const close = () => {
            boundaryEditor = null;
            renderInspector();
            inspectorBody.scrollTop = 0;
        };
        const back = button('← ' + group.name, 'cancel', close);
        panel.append(back, mkEl('h4', '', 'Project boundaries'), line(data.document.snapshotId),
            line('Move a whole module or a behavioral cell. Pinned cells keep their own home and source addresses.'));
        if (isFolderFiltered) panel.append(line('This preview includes the entire repository.'));
        const form = mkEl('div', 'organism-boundary-form');
        const result = mkEl('div', 'organism-boundary-result');
        result.setAttribute('aria-live', 'polite');
        const notice = mkEl('div', 'organism-error-text');
        notice.setAttribute('role', 'alert');
        const choices = (label, key, items) => {
            const select = document.createElement('select');
            select.className = 'organism-select';
            select.dataset.boundary = key;
            select.setAttribute('aria-label', label);
            for (const [id, title] of items) select.add(new Option(title, id));
            return select;
        };
        const options = [['rename', 'Rename'], ['split', 'Split into a new organ'],
            ['merge', 'Merge into another organ'], ['move', 'Move modules'], ['cell', 'Move cells'],
            ['share', 'Extract shared component']];
        const kind = choices('Change', 'kind', options);
        const fields = mkEl('div', 'organism-boundary-form');
        const others = groups.filter(g => g.id !== group.id);
        const describe = g => [g.id, g.name + ' · ' + g.paths.join(', ')];
        const target = choices('Destination organ', 'target', others.map(describe));
        const name = document.createElement('input');
        name.className = 'organism-select';
        name.maxLength = 100;
        name.dataset.boundary = 'name';
        name.setAttribute('aria-label', 'Organ name');
        const selected = new Set();
        const assigned = new Set(data.assignedMembers);
        const memberList = mkEl('div', 'organism-boundary-form');
        const cellList = mkEl('div', 'organism-boundary-form');
        const chosenFunctions = new Set();
        const functionLabel = fn => (fn.qualifiedName || fn.name) + ' · ' + fn.filePath;
        const memberLabel = id => idx.functionsById.has(id) ? functionLabel(idx.functionsById.get(id)) :
            idx.modulesById.get(id)?.modulePath || id;
        for (const cell of M.atlasAnatomy(model, idx, source).cells) {
            if (!cell.functions.length) continue;
            const row = mkEl('label', 'organism-boundary-member');
            const check = document.createElement('input');
            check.type = 'checkbox';
            check.value = cell.id;
            check.dataset.cell = cell.name;
            check.addEventListener('change', () => {
                for (const fn of cell.functions) {
                    if (check.checked) chosenFunctions.add(fn.id);
                    else chosenFunctions.delete(fn.id);
                }
            });
            const content = mkEl('div');
            content.append(mkEl('strong', '', cell.name));
            for (const fn of cell.functions) content.append(line(functionLabel(fn) +
                (assigned.has(fn.id) ? ' · Project-defined' : ' · Follows module')));
            row.append(check, content);
            cellList.append(row);
        }
        if (!cellList.childElementCount) cellList.append(line('No function-backed cells in this organ.'));
        for (const id of source.moduleIds) {
            const row = mkEl('label', 'organism-boundary-member');
            const check = document.createElement('input');
            check.type = 'checkbox';
            check.value = id;
            check.addEventListener('change', () => check.checked ? selected.add(id) : selected.delete(id));
            const content = mkEl('div');
            const origin = assigned.has(id) ? 'Project-defined · inferred in ' : 'Inferred · ';
            content.append(mkEl('strong', '', idx.modulesById.get(id).modulePath),
                line(origin + data.inferredHomes[id]), line((idx.filesByModule.get(id) || []).map(f => f.name).join(', ')));
            row.append(check, content);
            memberList.append(row);
        }
        const refresh = () => {
            fields.replaceChildren();
            notice.textContent = '';
            if (['rename', 'split', 'share'].includes(kind.value)) {
                name.value = kind.value === 'rename' ? group.name : '';
                name.placeholder = kind.value === 'share' ? 'Shared component name' : 'Organ name';
                fields.append(name);
            } else fields.append(line('Destination'), target);
            if (kind.value === 'cell') fields.append(line('Choose cells'), cellList);
            else if (['split', 'share', 'move'].includes(kind.value)) fields.append(line('Choose modules'), memberList);
            else fields.append(line('Members · ' + [...source.moduleIds, ...(source.functionIds || [])].map(memberLabel).join(', ')));
        };
        kind.addEventListener('change', refresh);
        refresh();
        let requested = '', previous = '', waiting = false;
        function preview(label, edit) {
            if (waiting) return;
            requested = label;
            previous = currentState().boundaryPreview?.token;
            waiting = true;
            notice.textContent = '';
            form.hidden = true;
            result.replaceChildren(line('Calculating changes…'));
            inspectorBody.scrollTop = 0;
            A.post('organismBoundaryPreview', { snapshotId: model.snapshotId, token: data.token, ...edit });
        }
        const submit = button('Preview changes', 'preview', () => {
            const action = kind.value;
            if (['rename', 'split', 'share'].includes(action) && (!name.value.trim() ||
                (action === 'rename' && name.value.trim() === source.name))) {
                notice.textContent = 'Enter a new name.';
            } else if (['merge', 'move', 'cell'].includes(action) && !target.value) {
                notice.textContent = 'Choose another organ as the destination.';
            } else if (action === 'cell' && !chosenFunctions.size) {
                notice.textContent = 'Choose at least one cell.';
            } else if (['split', 'share', 'move'].includes(action) && !selected.size) {
                notice.textContent = 'Choose at least one module.';
            } else if (action === 'split' && selected.size === source.moduleIds.length) {
                notice.textContent = 'A split needs at least one module on each side.';
            } else preview(kind.selectedOptions[0].text, { kind: action === 'cell' ? 'move' : action,
                source: source.id, name: name.value.trim(), target: target.value,
                members: Array.from(action === 'cell' ? chosenFunctions : selected) });
        });
        submit.classList.add('organism-primary-btn');
        form.append(kind, fields, submit);
        const rules = data.document.rules;
        if (rules.length) form.append(mkEl('h4', '', 'Saved rules · ' + rules.length));
        const reviews = id => data.reviews.filter(item => item.ruleId === id);
        for (const rule of rules.slice().sort((a, b) => reviews(b.id).length - reviews(a.id).length)) {
            const card = mkEl('div', 'organism-boundary-rule');
            const destination = groups.find(g => g.id === rule.target)?.name || rule.name;
            const kindLabel = rule.kind === 'move' && rule.members.some(id => id.startsWith('fn:')) ? 'cell' : rule.kind;
            const title = options.find(o => o[0] === kindLabel)?.[1] + ' · ' + destination;
            card.append(mkEl('strong', '', title), line(rule.kind === 'rename' ? rule.target :
                rule.members.map(memberLabel).join(', ')));
            for (const issue of reviews(rule.id)) {
                const items = issue.isTarget ? groups.map(describe) : issue.reference.startsWith('fn:') ?
                    model.functions.filter(fn => !assigned.has(fn.id)).map(fn => [fn.id, functionLabel(fn)]) :
                    model.modules.filter(m => !assigned.has(m.id)).map(m => [m.id, m.modulePath]);
                const score = item => Number(issue.candidates.includes(item[0]));
                items.sort((a, b) => score(b) - score(a));
                const select = choices('Replacement for ' + issue.reference, 'replacement',
                    [['', 'Choose a replacement…'], ...items.map(item => [item[0], (score(item) ? 'Candidate · ' : '') + item[1]])]);
                const fix = button('Preview replacement', 'repair', () => preview('Repair · ' + issue.reference, {
                    kind: 'repair', ruleId: rule.id, source: issue.reference, target: select.value
                }));
                fix.disabled = true;
                select.addEventListener('change', () => { fix.disabled = !select.value; });
                card.append(line((issue.candidates.length > 1 ? 'Ambiguous' : 'Missing') + ' · ' + issue.reference), select, fix);
            }
            card.append(button('Remove rule…', 'remove', () => preview('Remove · ' + title, { kind: 'remove', ruleId: rule.id })));
            form.append(card);
        }
        function update() {
            const state = currentState(), change = state.boundaryPreview;
            if (state.error) {
                waiting = false;
                form.hidden = false;
                notice.textContent = state.error;
                result.replaceChildren();
                return;
            }
            if (!waiting || !change || change.token === previous) return;
            waiting = false;
            result.replaceChildren(mkEl('h4', '', requested));
            const diff = M.boundaryImpact(model, change.groups);
            const section = (title, rows) => {
                const box = mkSection(title, rows.length, true);
                if (!rows.length) box.body.append(line('No changes'));
                for (const row of rows) {
                    const card = mkEl('div', 'organism-boundary-rule');
                    if (row.title) card.append(mkEl('strong', '', row.title));
                    card.append(line('Before · ' + row.before), mkEl('div', '', 'After · ' + row.after));
                    box.body.append(card);
                }
                result.append(box.details);
            };
            section('Membership', diff.members);
            section('Connections', diff.connections);
            result.append(line('References needing review · ' + data.reviews.length + ' → ' + change.reviews.length));
            const apply = button('Apply', 'apply', () => {
                apply.disabled = true;
                A.post('organismBoundaryApply', { snapshotId: model.snapshotId, token: change.token });
            });
            apply.classList.add('organism-primary-btn');
            result.append(button('Edit again', 'again', () => {
                form.hidden = false;
                result.replaceChildren();
            }), apply);
        }
        panel.append(notice, form, result);
        renderInspector();
        inspectorBody.scrollTop = 0;
        kind.focus();
    }

    function renderOrganInspector(group) {
        const detail = M.atlasAnatomy(visibleModel, visibleIdx, group);
        const hero = mkEl('div', 'organism-hero-card');
        hero.dataset.organId = group.id;
        const paths = group.paths || [];
        const folderOnly = !detail.entries.length && !detail.manifests.length;
        const basis = group.projectDefined ? 'Member paths' : paths.length > 1 ? 'Matching feature folders' : 'Common folder';
        hero.append(mkEl('span', 'organism-kind-pill', 'Organ · ' + M.boundaryOrigin(group) +
            (folderOnly && !group.projectDefined ? ' · Folder-based suggestion' : '')));
        hero.append(mkEl('h4', '', group.name));
        const fallback = detail.entries.length ? 'Provides entry points ' + detail.entries.map(ep => ep.name).join(', ') + '.'
            : 'Responsibility unresolved. No entry point identified.';
        hero.append(mkEl('p', 'organism-hero-summary', (group.evidence && group.evidence.responsibility) || fallback));
        const messaging = detail.ports.filter(port => port.target.kind === 'messageSubject');
        const api = detail.roles.filter(r => r.name === 'Public method');
        if (api.length) hero.append(mkEl('p', 'organism-hero-summary', 'Public interfaces · ' +
            api.slice(0, 3).map(r => r.label).join(', ') + (api.length > 3 ? '…' : '')));
        if (detail.jobs.length) hero.append(mkEl('p', 'organism-hero-summary',
            'State effects · ' + detail.jobs.map(j => j.name).join(', ')));
        if (paths.length > 1) {
            for (const path of paths) hero.append(factRow(path, detail.modules.filter(m =>
                M.isPathInFolder(m.modulePath, path)).map(m => m.modulePath).join(', ') || 'Filtered'));
        }
        if (messaging.length) {
            hero.append(mkEl('p', 'organism-hero-summary', 'Message interfaces · ' +
                messaging.slice(0, 3).map(port => port.title).join(', ') + (messaging.length > 3 ? '…' : '')));
        }
        hero.append(mkEl('div', 'arch-path', basis + ' · ' + paths.join(' + ')));
        hero.append(mkEl('div', 'organism-hit-sub', countLabel(detail.modules.length, 'module', 'modules') +
            ' · ' + countLabel(detail.cells.length, 'cell', 'cells') + ' · ' + countLabel(detail.ports.length, 'port', 'ports')));
        inspectorBody.append(hero);

        const actions = mkEl('div', 'organism-action-row');
        const toggle = mkButton(cutawayId ? 'Close cutaway' : 'Open cutaway', () => {
            if (cutawayId) closeCutaway(); else openCutaway(group);
        }, 'arch-btn organism-primary-btn');
        toggle.dataset.organismControl = cutawayId ? 'close-cutaway' : 'open-cutaway';
        actions.append(toggle, mkButton('Show only this organ', () => {
            dismissCutaway();
            pinOrgan(group);
        }));
        const st = currentState();
        if (st.model.boundaries && !st.activeRecording && !st.comparison) {
            const count = st.model.boundaries.reviews.length;
            const edit = mkButton('Edit boundaries' + (count ? ' · ' + count + ' to review' : ''), () => editBoundaries(group));
            edit.dataset.boundary = 'edit';
            actions.append(edit);
        }
        inspectorBody.append(actions);
        whyHere(detail.evidence);
        renderAtlasCounts(group.id);
        systemParticipation(detail);

        function section(title, items, row, empty = '', open = true) {
            if (!items.length && !empty) return;
            const sec = mkSection(title, items.length || '', open);
            if (!items.length) sec.body.append(mkEl('p', 'arch-muted organism-tip', empty));
            items.forEach(item => sec.body.append(row(item)));
            inspectorBody.append(sec.details);
        }
        function member(kind, item, name, badge, sub) {
            const row = hitRow(name, badge, sub, '', () => inspectMember(group.id, kind, item));
            row.dataset.memberKind = kind;
            row.dataset.memberId = item.id;
            return row;
        }
        const at = M.memberAt(visibleIdx);
        const homes = M.organOwners(visibleModel.anatomy.organGroups);
        renderMessageLinks(site => (homes.get(at(site)) || homes.get(site.moduleId))?.id === group.id);
        section('Manifests', detail.manifests, file => member('file', file, file.name, 'File', file.filePath));
        const assigned = new Set(st.model.boundaries?.assignedMembers || []);
        section('Modules', detail.modules, mod => member('module', mod, mod.name, mod.primaryLanguage,
            mod.modulePath + (assigned.has(mod.id) ? ' · Project-defined' : ' · Inferred')));
        section('Cells', detail.cells, cell => member('atlasCell', cell, cell.name,
            countLabel(cell.files.length, 'file', 'files'),
            [...cellSystems(cell).filter(id => overlays.has(id)).map(id => layerNames[id]), cell.responsibility].join(' · ')),
            'No cells identified.');
        section('Source files', detail.files, file => member('file', file, file.name, 'File', file.filePath), '', false);
        section('Cooperating operations', detail.jobs, job => jobRow(job, group.id));
        for (const proposal of detail.proposals) {
            const sec = mkSection(proposal.title, 'Heuristic', false);
            sec.body.append(factRow('Before', proposal.before.join(' | ')), factRow('After', proposal.after.join(' | ')),
                mkEl('p', 'organism-hero-summary', proposal.reason));
            whyHere(proposal.facts, sec.body);
            inspectorBody.append(sec.details);
        }
        function ports(title, direction) {
            section(title, detail.ports.filter(p => p.direction === direction),
                p => member('organPort', p, p.title, directionLabel(direction), p.site ? p.site.filePath : ''),
                direction === 'bidirectional' ? '' : 'None identified.');
        }
        ports('Inputs and entry points', 'inbound');
        ports('Outputs', 'outbound');
        ports('Bidirectional ports', 'bidirectional');
        const state = detail.roles.filter(r => r.name === 'Owned state');
        section('State', [...state, ...detail.state], item => item.peerName ?
            member('externalExchange', item, item.peerName, 'Storage', item.summary) :
            member('atlasRole', item, item.label, 'Package map', item.site.filePath),
            'No storage identified. In-process state is unknown.');
        section('Neighbors', detail.neighbors, peer => hitRow(peer.name, 'Organ', peer.paths.join(', '), '',
            () => selectOrgan(peer.id, group.id)), 'No neighboring organ identified.');
        section('Static dependencies', detail.dependencies, dep => member(dep.kind, dep.item, dep.title, 'Import', ''), '', false);
        section('Internal connections', detail.links, link => member(link.kind, link.item, link.title,
            link.kind === 'vessel' ? 'Modules' : 'Files', ''), '', false);
    }

    /** Buses and organs of the model, at the top of the overview. */
    function renderGroupsOverview() {
        const anatomy = visibleModel && visibleModel.anatomy;
        if (!anatomy || !visibleIdx) return;
        const dark = isDark();
        const buses = anatomy.messageBuses || [];
        if (buses.length) {
            const ps = M.protocolStyle('messageBus', dark);
            const sec = mkSection('Message buses', buses.length, true);
            const list = mkEl('div', 'organism-card-list');
            buses.forEach(function (/** @type {any} */ bus) {
                list.append(hitRow(
                    bus.displayName || bus.id,
                    countLabel((bus.subjects || []).length, 'subject', 'subjects'),
                    countLabel((bus.moduleIds || []).length, 'module', 'modules') + ' · ' + countLabel((bus.deliveries || []).length, 'possible delivery', 'possible deliveries'),
                    ps.color,
                    function () { selectAndInspect({ kind: 'messageBus', id: bus.id, item: bus }, { focusCamera: true }); }
                ));
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }
        const groups = (anatomy.organGroups || []).filter(g => g.moduleIds.length);
        if (groups.length) {
            const sec = mkSection('Organs', groups.length, true);
            sec.body.append(mkEl('p', 'arch-muted organism-tip', 'An organ is the modules of one component. They stay together, whatever system each belongs to.'));
            const list = mkEl('div', 'organism-card-list');
            groups.slice().sort(function (/** @type {any} */ a, /** @type {any} */ b) { return (b.moduleIds || []).length - (a.moduleIds || []).length; })
                .forEach(function (/** @type {any} */ g) {
                    const systems = new Set();
                    (g.moduleIds || []).forEach(function (/** @type {string} */ id) {
                        const organ = anatomy.organs && anatomy.organs[id];
                        if (organ) systems.add(M.systemPalette(organ.system, dark).label);
                    });
                    const row = hitRow(
                        g.name,
                        countLabel((g.moduleIds || []).length, 'module', 'modules'),
                        M.boundaryOrigin(g) + ' · ' + (g.paths || []).join(', ') + ' · ' + Array.from(systems).join(', '),
                        '',
                        function () { selectOrgan(g.id); }
                    );
                    row.dataset.organId = g.id;
                    list.append(row);
                });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }
    }

    // ------------------------------------------------------------------ Inspector & Mapping Editor

    function syncInspectorHeader() {
        mappingsBtn.setAttribute('aria-pressed', String(inspectorMode === 'mappings'));
        mappingsBtn.classList.toggle('on', inspectorMode === 'mappings');
        outlineBtn.hidden = !visibleModel || inspectorMode === 'mappings';
        inspectorTitle.textContent = inspectorMode === 'mappings' ? 'Trace-to-Source Mappings' :
            selection?.kind === 'outline' ? 'Anatomy' : 'System Inspector';
        inspectorBackBtn.hidden = inspectorMode === 'mappings' || !selection;
        inspectorClearIsoBtn.hidden = !neighborFocus;
        searchBar.hidden = inspectorMode === 'mappings';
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

    /**
     * Create a KPI metric tile grid (adapts between 2 and 4 columns via CSS container queries).
     * @param {Array<{ label: string, value: string, sub?: string, color?: string }>} items
     */
    function kpiGrid(items) {
        const grid = mkEl('div', 'organism-kpi-grid');
        items.forEach(function (it) {
            const tile = mkEl('div', 'organism-kpi-tile');
            if (it.color) tile.style.borderTopColor = it.color;
            tile.append(mkEl('div', 'organism-kpi-val', it.value));
            tile.append(mkEl('div', 'organism-kpi-lbl', it.label));
            if (it.sub) tile.append(mkEl('div', 'organism-kpi-sub', it.sub));
            grid.append(tile);
        });
        return grid;
    }

    /**
     * Create a clean native collapsible section (`<details>` / `<summary>`, no heading inside `<summary>`).
     * @param {string} title
     * @param {string|number=} count
     * @param {boolean=} openByDefault
     */
    function mkSection(title, count, openByDefault) {
        const details = /** @type {HTMLDetailsElement} */ (document.createElement('details'));
        details.className = 'organism-section';
        if (openByDefault !== false) details.open = true;
        const summary = document.createElement('summary');
        summary.className = 'organism-section-sum';
        summary.append(mkEl('span', 'organism-section-title', title));
        if (count !== undefined && count !== '') {
            summary.append(mkEl('span', 'organism-section-count', String(count)));
        }
        const body = mkEl('div', 'organism-section-body');
        details.append(summary, body);
        return { details: details, body: body };
    }

    /**
     * Render live search results inside the Inspector when the user types in the Quick Search bar.
     */
    function renderSearchResults() {
        const dark = isDark();
        const q = searchQuery.trim();
        const hits = M.searchOrganism(visibleModel, searchQuery, 32);
        const contentHits = contentSearch && contentSearch.query.toLowerCase() === q.toLowerCase() ? contentSearch.hits : [];
        const header = mkEl('div', 'organism-search-meta');
        header.append(mkEl('span', '', hits.length + (hits.length === 1 ? ' name' : ' names') + ' and ' +
            countLabel(contentHits.length, 'file', 'files') + ' by text for "' + q + '"'));
        inspectorBody.append(header);
        if (q.length >= 2) {
            inspectorBody.append(mkEl('p', 'arch-muted organism-tip',
                'The organism shows only what matches, with the files and modules that hold it. Clear the search to see everything again.'));
        }

        const anatomy = (visibleModel && visibleModel.anatomy) || {};
        /** @type {any[]} */ const subjectHits = [];
        (anatomy.messageBuses || []).forEach(function (/** @type {any} */ bus) {
            (bus.subjects || []).forEach(function (/** @type {any} */ sub) {
                const lower = q.toLowerCase();
                if (String(sub.subject).toLowerCase().indexOf(lower) >= 0 || String(sub.symbol || '').toLowerCase().indexOf(lower) >= 0) {
                    subjectHits.push({ bus: bus, subject: sub });
                }
            });
        });

        if (!hits.length && !contentHits.length && !subjectHits.length) {
            inspectorBody.append(mkEl('p', 'arch-muted organism-tip', contentSearchPending
                ? 'No name matched. Searching inside files…'
                : 'Nothing matched: no module, file, function, subject or outside peer by name, and no file by its text.'));
            return;
        }

        if (hits.length) {
            const list = mkEl('div', 'organism-card-list');
            hits.forEach(function (/** @type {any} */ hit) {
                list.append(hitRow(hit.title, hit.badge, hit.subtitle || '', dark ? hit.colorDark : hit.colorLight, function () {
                    selectAndInspect({ kind: hit.kind, id: hit.id, item: hit.item }, {
                        focusCamera: true,
                        stimulate: hit.kind === 'externalExchange'
                    });
                }));
            });
            inspectorBody.append(list);
        }

        if (subjectHits.length) {
            const ps = M.protocolStyle('messageBus', dark);
            const sec = mkSection('Subjects', subjectHits.length, true);
            const list = mkEl('div', 'organism-card-list');
            subjectHits.slice(0, 40).forEach(function (entry) {
                const sub = entry.subject;
                list.append(hitRow(sub.subject, '↑' + (sub.publishers || []).length + ' ↓' + (sub.subscribers || []).length,
                    entry.bus.displayName || '', ps.color, function () {
                        selectAndInspect({
                            kind: 'messageSubject', id: sub.id,
                            item: Object.assign({}, sub, { busId: entry.bus.id, busName: entry.bus.displayName })
                        }, { focusCamera: false });
                    }));
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }

        if (contentSearchPending) {
            inspectorBody.append(mkEl('p', 'arch-muted organism-tip', 'Searching inside files…'));
        } else if (contentSearch && contentSearch.error) {
            inspectorBody.append(mkEl('p', 'organism-error-text', contentSearch.error));
        }
        if (contentHits.length) {
            const snapId = currentSnapshotId();
            const sec = mkSection('Inside files', contentHits.length + (contentSearch && contentSearch.truncated ? '+' : ''), true);
            const list = mkEl('div', 'organism-card-list');
            /** @type {Map<string, any>} */ const filesByPath = new Map();
            (visibleModel.files || []).forEach(function (/** @type {any} */ f) { filesByPath.set(f.filePath, f); });
            contentHits.slice(0, 80).forEach(function (/** @type {any} */ hit) {
                const file = filesByPath.get(hit.filePath);
                if (!file) return;
                const wrap = mkEl('div', 'organism-content-hit');
                wrap.append(hitRow(file.name, hit.count + '×', hit.filePath + ':' + hit.line + '  ' + (hit.snippet || ''), '', function () {
                    selectAndInspect({ kind: 'file', id: file.id, item: file }, { focusCamera: true });
                }));
                wrap.append(mkButton('↗', function () {
                    openSource(hit.filePath, hit.line || 1, undefined, snapId);
                }, 'arch-btn organism-btn-xs', 'Open the first matching line in the editor'));
                list.append(wrap);
            });
            sec.body.append(list);
            if (contentHits.length > 80 || (contentSearch && contentSearch.truncated)) {
                sec.body.append(mkEl('p', 'arch-muted organism-tip', 'More files match; all of them are shown in the organism. Narrow the query to list them here.'));
            }
            inspectorBody.append(sec.details);
        }
    }

    function renderFocusContext() {
        if (!atlasFocus || !visibleModel || !['active', 'search', 'pinned'].includes(currentFocusLayer())) return;
        const homes = participation().homes;
        const groups = new Set(Array.from(atlasFocus.moduleIds, id => homes.get(id)).filter(Boolean));
        const label = Array.from(groups, group => group.name).join(', ');
        if (label) inspectorBody.append(mkEl('div', 'organism-hit-sub organism-focus-homes', 'Within · ' + label));
        if (currentFocusLayer() === 'active') {
            const active = mkSection('Active elements', activeEntries.size, !selection);
            for (const entry of activeEntries.values()) {
                const item = entryItem(entry);
                if (item) active.body.append(hitRow(entryName(entry), entry.kind, item.filePath || item.modulePath || '', '',
                    () => selectAndInspect({ ...entry, item }, { focusCamera: true })));
                else active.body.append(mkEl('p', 'arch-muted', entry.id + ' · unavailable in this scope'));
            }
            inspectorBody.append(active.details);
        }
        const links = (visibleModel.moduleVessels || []).filter(v =>
            atlasFocus.moduleIds.has(v.sourceModuleId) !== atlasFocus.moduleIds.has(v.targetModuleId));
        if (!continuations.length && !links.length) return;
        const section = mkSection('Beyond focus', continuations.length + links.length, !searchListOpen && !selection);
        section.details.dataset.continuations = '';
        for (const bundle of continuations) section.body.append(bundleRow(bundle));
        const name = id => homes.get(id)?.name || visibleIdx.modulesById.get(id)?.name || id;
        for (const link of links) section.body.append(hitRow(name(link.sourceModuleId) + ' → ' + name(link.targetModuleId),
            'Dependency', 'Static reference', '', () => inspectMember(null, 'vessel', link)));
        inspectorBody.append(section.details);
    }

    function renderInspector() {
        syncNavigationNote();
        projectSystems();
        if (!selection && cutawayId) dismissCutaway();
        if (cutawayId) {
            cutaway.querySelectorAll('[data-pick-id]').forEach(button => {
                button.setAttribute('aria-pressed', String(button.getAttribute('data-pick-id') === selection.id));
                if (button instanceof HTMLElement && button.dataset.cellSystems) {
                    button.dataset.participating = button.dataset.cellSystems.split(' ').filter(id => overlays.has(id))
                        .map(id => layerNames[id]).join(' · ');
                }
            });
        }
        inspectorBody.textContent = '';
        callBoundary.hidden = true;
        if (boundaryEditor) {
            const st = currentState();
            if (selection?.kind === 'organ' && selection.id === boundaryEditor.group && inspectorMode === 'inspect' &&
                !st?.activeRecording && !st?.comparison && boundaryEditor.token === st?.model?.boundaries?.token) {
                inspectorBody.append(boundaryEditor.panel);
                boundaryEditor.update();
                return;
            }
            boundaryEditor = null;
        }
        if (inspectorMode === 'mappings') {
            renderMappingsEditor();
            return;
        }
        if (searchQuery.trim() && visibleModel && (searchListOpen || !selection)) {
            renderSearchResults();
            renderFocusContext();
            return;
        }
        renderFocusContext();
        if (selection?.kind === 'outline' && visibleModel) {
            renderOutline();
            return;
        }
        if (visibleModel?.anatomy && (overlays.size || selection?.kind?.startsWith('system')) && selection?.kind !== 'messageRoute') {
            systemLegend();
        }
        if (!selection) {
            renderOverviewInspector();
            return;
        }
        if (searchQuery.trim() && visibleModel) {
            inspectorBody.append(mkButton('← Search results for "' + searchQuery.trim() + '"', function () {
                searchListOpen = true;
                renderInspector();
            }, 'arch-btn organism-btn-xs organism-back-to-search', 'Return to the list of search results'));
        }

        const snapId = currentSnapshotId();
        const parent = findOrgan(cutawayId || selection.organId);
        if (parent && (selection.kind !== 'organ' || selection.id !== parent.id)) {
            inspectorBody.append(mkButton('← ' + parent.name, () => selectOrgan(parent.id), 'arch-btn organism-organ-back'));
        }
        // Persistent hierarchical Breadcrumbs at the top of Inspector when drilled in or inspecting Module/File/Function/Interface
        if (shellMode === 'inside' || selection.kind === 'module' || selection.kind === 'file' || selection.kind === 'function' || selection.kind === 'shellInterface') {
            let inspDrill = currentDrillTarget();
            if (shellMode !== 'inside') {
                if (selection.kind === 'module') inspDrill = { level: 'module', moduleId: selection.id, fileId: null, functionId: null };
                else if (selection.kind === 'file' && selection.item) inspDrill = { level: 'file', moduleId: selection.item.moduleId, fileId: selection.id, functionId: null };
                else if (selection.kind === 'function' && selection.item) inspDrill = { level: 'function', moduleId: selection.item.moduleId, fileId: selection.item.fileId, functionId: selection.id };
            }
            if (inspDrill.level !== 'system') {
                const crumbBar = mkEl('nav', 'organism-inspector-crumbs');
                crumbBar.setAttribute('aria-label', 'Hierarchy breadcrumbs');
                populateBreadcrumbs(crumbBar, inspDrill);
                inspectorBody.append(crumbBar);
            }
        }
        const focusEntry = selectionEntry();
        if (focusEntry) inspectorBody.append(focusActionRow(focusEntry));
        const activeRow = scenario?.byId.get(scenarioStep);
        if (activeRow && scenario.snapshot === snapId) {
            const frame = stepHit(activeRow);
            if (selection.id === frame.id || selection.kind === 'organPort' &&
                selection.item.target.item.id === frame.id || selection.kind === 'atlasRole' &&
                activeRow.source && M.siteKey(selection.item.site) === M.siteKey(activeRow.source) ||
                selection.kind === 'messageRoute' && activeRow.source &&
                M.siteKey(selection.item.sender) === M.siteKey(activeRow.source)) renderScenarioStep(activeRow);
            else if (activeRow.source || activeRow.span) inspectorBody.append(mkButton('↩ Selected scenario step',
                () => chooseScenarioRow(activeRow.id), 'arch-btn'));
        }
        if (selection.kind === 'systemIndex') {
            systemList();
        } else if (selection.kind === 'systemView') {
            renderSystem(selection.item);
        } else if (selection.kind === 'systemBundle') {
            const bundle = selection.item;
            systemRows(bundle.start + ' → ' + bundle.end, bundle.entries);
        } else if (selection.kind === 'systemSite') {
            renderSite(selection.item, snapId);
        } else if (selection.kind === 'organ') {
            renderOrganInspector(selection.item);
        } else if (selection.kind === 'atlasCell' && parent) {
            renderCell(selection.item, parent);
        } else if ((selection.kind === 'atlasRole' || selection.kind === 'atlasJob') && parent) {
            renderCellPart(selection, parent, snapId);
        } else if (selection.kind === 'organPort') {
            renderOrganPort(selection.item, snapId);
        } else if (selection.kind === 'messageRoute') {
            renderMessageRoute(selection, snapId);
        } else if (selection.kind === 'module') {
            renderModuleInspector(selection.item, snapId);
        } else if (selection.kind === 'messageBus') {
            renderMessageBusInspector(selection.item);
        } else if (selection.kind === 'messageSubject') {
            renderMessageSubjectInspector(selection.item, snapId);
        } else if (selection.kind === 'shellInterface') {
            renderShellInterfaceInspector(selection.item, snapId);
        } else if (selection.kind === 'removedModule') {
            renderRemovedModuleInspector(selection.item, currentState() && currentState().revisionDiff);
        } else if (selection.kind === 'removedFile') {
            renderRemovedFileInspector(selection.item, currentState() && currentState().revisionDiff);
        } else if (selection.kind === 'removedFunction') {
            renderRemovedFunctionInspector(selection.item, currentState() && currentState().revisionDiff);
        } else if (selection.kind === 'backbone') {
            renderBackboneInspector();
        } else if (selection.kind === 'securityBoundary') {
            renderSecurityBoundaryInspector(selection.item, snapId);
        } else if (selection.kind === 'securityControl') {
            renderSecurityControlInspector(selection.item, snapId);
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
        } else if (selection.kind === 'scenarioStep' && activeRow?.gap) {
            return;
        } else if (selection.kind === 'divergence') {
            renderDivergenceInspector(selection.item, snapId);
        } else if (selection.kind === 'unpaired' && currentState()?.comparison) {
            renderUnpairedOccurrences(currentState().comparison);
        } else {
            renderOverviewInspector();
        }
    }

    function renderOverviewInspector() {
        const st = currentState();
        const dark = isDark();
        if (!visibleModel) {
            inspectorBody.append(mkEl('p', 'arch-muted', 'Analyze your live repository to inspect its architecture layers, communication protocols, external I/O formats, and live execution flows.'));
            return;
        }
        const anatomy = visibleModel.anatomy || null;
        if (soloLayerId() === 'security' && anatomy && anatomy.security) {
            renderAtlasCounts();
            renderSecurityOverviewInspector(anatomy.security, currentSnapshotId());
            return;
        }
        if (st && st.revisionDiff) {
            renderAtlasCounts();
            renderRevisionDiffInspector(st.revisionDiff, currentSnapshotId());
            return;
        }
        const profile = (anatomy && anatomy.profile) || null;
        const organsMap = (anatomy && anatomy.organs) || {};
        const exchanges = (anatomy && anatomy.externalExchanges) || [];
        const vitalFlows = (anatomy && anatomy.vitalFlows) || [];
        const mods = visibleModel.modules || [];
        // Executive Hero Card
        const hero = mkEl('div', 'organism-hero-card');
        const heroTop = mkEl('div', 'organism-sel-head');
        heroTop.append(mkEl('span', 'organism-kind-pill', (profile && profile.archetypeLabel) || 'Application Overview'));
        const srcTag = visibleModel.sourceKind === 'liveWorkspace'
            ? 'Live Local'
            : (visibleModel.sourceKind === 'localEdits' ? 'Local Snapshot' : 'Git Commit');
        heroTop.append(mkEl('span', 'organism-mini-badge', srcTag));
        hero.append(heroTop);
        if (profile && profile.summary) {
            hero.append(mkEl('p', 'organism-hero-summary', profile.summary));
        }
        if (profile && typeof profile.complexityScore === 'number') {
            hero.append(meterRow('System Complexity (' + (profile.complexityBand || 'score') + ')', profile.complexityScore, dark ? '#38e8d8' : '#0b8f82'));
        }
        inspectorBody.append(hero);
        const reviews = st.model?.boundaries?.reviews || [];
        if (reviews.length && !st.activeRecording && !st.comparison && anatomy?.organGroups?.length) {
            const review = mkButton('Review boundary references · ' + reviews.length, () => {
                const group = anatomy.organGroups[0];
                selectOrgan(group.id);
                editBoundaries(group);
            });
            review.dataset.boundary = 'review';
            inspectorBody.append(review);
        }

        if (!st.activeRecording && !st.comparison) hero.append(mkEl('p', 'organism-hit-sub',
            'No recording selected · timing and delivery are unknown. Explore from source or import a trace.'));
        renderAtlasCounts();

        const signalSteps = signalStepsSection();
        if (signalSteps) inspectorBody.append(signalSteps);
        if (anatomy) systemList();
        renderGroupsOverview();

        // Interactive Architecture Layers Breakdown (toggle or solo directly!)
        const breakdown = (profile && profile.systemBreakdown) || [];
        if (breakdown.length) {
            const sec = mkSection('Architecture Layers', breakdown.length, true);
            breakdown.forEach(function (item) {
                const pal = M.systemPalette(item.system, dark);
                const layerKey = pal.layerId || item.system;
                const isSolo = soloLayerId() === layerKey;
                const isOn = activeLayers.has(layerKey);
                const rowBtn = mkButton('', function () {
                    soloAtlasLayer(layerKey, { toggleBackToAll: true });
                }, 'organism-layer-row' + (isSolo ? ' is-active' : '') + (!isOn ? ' is-off' : ''), 'Click to isolate ONLY ' + pal.label + ' and zoom to it');
                const top = mkEl('div', 'organism-layer-row-top');
                const left = mkEl('span', 'organism-layer-row-name');
                const dot = mkEl('i', 'organism-swatch');
                dot.style.background = pal.membrane;
                left.append(dot, document.createTextNode(pal.label));
                const right = mkEl('span', 'organism-fact-val', (item.organCount || 0) + ' mod · ' + Math.round(item.percent || 0) + '%');
                top.append(left, right);
                const barTrack = mkEl('div', 'organism-meter-track');
                const barFill = mkEl('div', 'organism-meter-fill');
                barFill.style.width = Math.max(3, Math.min(100, Number(item.percent) || 0)) + '%';
                barFill.style.background = pal.membrane;
                barTrack.append(barFill);
                const sub = mkEl('div', 'organism-layer-row-sub', pal.organLabel + ' · ' + M.formatCompactNumber(item.loc || 0) + ' LOC');
                rowBtn.append(top, barTrack, sub);
                sec.body.append(rowBtn);
            });
            inspectorBody.append(sec.details);
        }

        // Communication Protocols Matrix
        const protos = (profile && profile.protocolBreakdown) || [];
        if (protos.length) {
            const sec = mkSection('Communication Protocols', protos.length, true);
            const grid = mkEl('div', 'organism-proto-grid');
            protos.forEach(function (pb) {
                const ps = M.protocolStyle(pb.transport, dark);
                const card = mkEl('div', 'organism-proto-card');
                card.style.borderLeftColor = ps.color;
                const head = mkEl('div', 'organism-proto-card-head');
                head.append(mkEl('span', 'organism-proto-name', ps.symbol + ' ' + ps.label));
                head.append(mkEl('span', 'organism-fact-val', String(pb.vesselCount || 0)));
                card.append(head, mkEl('div', 'organism-proto-desc', ps.anatomyName));
                grid.append(card);
            });
            sec.body.append(grid);
            inspectorBody.append(sec.details);
        }

        // External Interfaces (Inputs from outside & Outputs sent outward)
        if (exchanges.length) {
            const sec = mkSection('External I/O & Data Formats', exchanges.length, true);
            const exList = mkEl('div', 'organism-card-list');
            exchanges.forEach(function (ex) {
                const ps = M.protocolStyle(ex.transport, dark);
                const meta = M.peerKindMeta(ex.peerKind);
                const dirLabel = ex.direction === 'inbound' ? '↘ IN' : (ex.direction === 'outbound' ? '↗ OUT' : '⇄ I/O');
                const card = mkButton('', function () {
                    selectAndInspect({ kind: 'externalExchange', id: ex.id, item: ex }, { focusCamera: true, stimulate: true });
                }, 'organism-io-card');
                card.style.borderLeftColor = ps.color;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', meta.icon + ' ' + ex.peerName));
                const dirBadge = mkEl('span', 'organism-mini-badge is-' + (ex.direction || 'inbound'), dirLabel);
                top.append(dirBadge);
                card.append(top);
                if (ex.dataFormat) {
                    card.append(mkEl('code', 'organism-io-format', ex.dataFormat));
                }
                const foot = mkEl('div', 'organism-hit-sub', ps.label + ' · ' + ((ex.connectedModuleIds || []).length) + ' connected · ' + ((ex.evidence || []).length) + ' evidence');
                card.append(foot);
                exList.append(card);
            });
            sec.body.append(exList);
            inspectorBody.append(sec.details);
        }

        // Architecture Hotspots (Largest Modules & Highest-Coupling Hubs)
        if (mods.length) {
            const sec = mkSection('Architecture Hotspots', Math.min(5, mods.length), true);
            const maxModLoc = Math.max(1, mods.reduce(function (a, m) { return Math.max(a, m.loc || 0); }, 1));
            const byCoupling = mods.map(function (m) {
                const vs = visibleIdx ? (visibleIdx.vesselsByModule.get(m.id) || []) : [];
                return { mod: m, deg: vs.length };
            }).sort(function (a, b) { return b.deg - a.deg || (b.mod.loc || 0) - (a.mod.loc || 0); });

            sec.body.append(mkEl('div', 'organism-subhead', 'Most Connected Hubs'));
            const hubList = mkEl('div', 'organism-card-list');
            byCoupling.slice(0, 4).forEach(function (entry) {
                const mod = entry.mod;
                const oa = organsMap[mod.id];
                const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = pal.membrane;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', mod.name));
                top.append(mkEl('span', 'organism-mini-badge', entry.deg + ' links'));
                const sub = mkEl('div', 'organism-hit-sub', pal.label + (oa && oa.organRole ? ' · ' + oa.organRole : '') + ' · ' + M.formatCompactNumber(mod.loc) + ' LOC');
                btn.append(top, sub);
                hubList.append(btn);
            });
            sec.body.append(hubList);

            sec.body.append(mkEl('div', 'organism-subhead', 'Largest by Lines of Code'));
            const bigList = mkEl('div', 'organism-card-list');
            mods.slice().sort(function (a, b) { return (b.loc || 0) - (a.loc || 0); }).slice(0, 4).forEach(function (mod) {
                const oa = organsMap[mod.id];
                const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = pal.membrane;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', mod.name));
                top.append(mkEl('span', 'organism-fact-val', M.formatCompactNumber(mod.loc) + ' LOC'));
                const track = mkEl('div', 'organism-meter-track');
                const fill = mkEl('div', 'organism-meter-fill');
                fill.style.width = Math.max(4, Math.round(((mod.loc || 0) / maxModLoc) * 100)) + '%';
                fill.style.background = pal.membrane;
                track.append(fill);
                btn.append(top, track);
                bigList.append(btn);
            });
            sec.body.append(bigList);
            inspectorBody.append(sec.details);
        }

        // Discovered Live Execution Flows
        if (vitalFlows.length) {
            const sec = mkSection('Live Execution Flows', vitalFlows.length, true);
            const flList = mkEl('div', 'organism-card-list');
            vitalFlows.forEach(function (fl) {
                const isCur = activeFlowId === fl.id;
                const btn = mkButton('', function () {
                    activeFlowId = isCur ? 'all' : fl.id;
                    stimulatedTargetId = null;
                    clearStimBtn.hidden = true;
                    flowSelect.value = activeFlowId;
                    if (sceneApi) {
                        sceneApi.setVitalFlow(activeFlowId, null, vitalFlowPlaying);
                        if (activeFlowId !== 'all' && fl.entryModuleId) sceneApi.focusModule(fl.entryModuleId);
                    }
                    renderInspector();
                }, 'organism-flow-card' + (isCur ? ' is-active' : ''));
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', (isCur ? '● ' : '▸ ') + (fl.title || fl.entryPointName || fl.id)));
                top.append(mkEl('span', 'organism-mini-badge', ((fl.steps || []).length) + ' steps'));
                btn.append(top);
                const protoRow = mkEl('div', 'organism-pill-row');
                (fl.protocols || []).forEach(function (p) {
                    const ps = M.protocolStyle(p, dark);
                    const chip = mkEl('span', 'organism-mini-badge', ps.label);
                    chip.style.borderColor = ps.color;
                    chip.style.color = ps.color;
                    protoRow.append(chip);
                });
                if (protoRow.childNodes.length) btn.append(protoRow);
                flList.append(btn);
            });
            sec.body.append(flList);
            inspectorBody.append(sec.details);
        }

        // All Modules Directory (sortable!)
        if (mods.length) {
            const sec = mkSection('All Modules', mods.length, false);
            const sortBar = mkEl('div', 'organism-inline-tools');
            [['loc', 'LOC'], ['connections', 'Links'], ['name', 'A–Z']].forEach(function (pair) {
                const sb = mkButton(pair[1], function () {
                    overviewModSort = /** @type {'loc'|'connections'|'name'} */ (pair[0]);
                    renderInspector();
                }, 'arch-btn organism-btn-xs' + (overviewModSort === pair[0] ? ' on' : ''));
                sortBar.append(sb);
            });
            sec.body.append(sortBar);

            const sortedMods = mods.slice().sort(function (a, b) {
                if (overviewModSort === 'name') return a.name.localeCompare(b.name);
                if (overviewModSort === 'connections') {
                    const da = visibleIdx ? (visibleIdx.vesselsByModule.get(a.id) || []).length : 0;
                    const db = visibleIdx ? (visibleIdx.vesselsByModule.get(b.id) || []).length : 0;
                    return db - da || (b.loc || 0) - (a.loc || 0);
                }
                return (b.loc || 0) - (a.loc || 0);
            });

            const list = mkEl('div', 'organism-card-list');
            sortedMods.slice(0, 60).forEach(function (mod) {
                const oa = organsMap[mod.id];
                const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const deg = visibleIdx ? (visibleIdx.vesselsByModule.get(mod.id) || []).length : 0;
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = pal.membrane;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', mod.name));
                top.append(mkEl('span', 'organism-fact-val', M.formatCompactNumber(mod.loc) + ' · ' + deg + 'L'));
                const sub = mkEl('div', 'organism-hit-sub', pal.label + (oa && oa.organRole ? ' · ' + oa.organRole : ''));
                btn.append(top, sub);
                list.append(btn);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }

        // Recorded Errors / Divergences when an OTLP trace is active
        const errors = evaluatedPlayback ? evaluatedPlayback.errorMarkers
            : (evaluatedComparison ? evaluatedComparison.runA.errorMarkers.concat(evaluatedComparison.runB.errorMarkers) : []);
        if (errors.length) {
            const sec = mkSection('Recorded Errors', errors.length, true);
            errors.forEach(function (err) {
                const btn = mkButton('✸ ' + err.name + ' @ ' + M.formatMs(err.startOffsetMs), function () {
                    selectAndInspect({ kind: 'error', id: err.spanKey, item: err }, { focusCamera: false });
                }, 'arch-link organism-err-link');
                sec.body.append(btn);
            });
            inspectorBody.append(sec.details);
        }

        if (st && st.comparison && (st.comparison.divergences || []).length) {
            const sec = mkSection('Divergence Points', st.comparison.divergences.length, true);
            st.comparison.divergences.forEach(function (div) {
                const btn = mkButton('✦ ' + (div.summary || div.kind) + ' @ ' + M.formatMs(div.offsetMs), function () {
                    seekTo(div.offsetMs || 0);
                    selectAndInspect({ kind: 'divergence', id: div.id, item: div }, { focusCamera: false });
                }, 'arch-link organism-div-link');
                sec.body.append(btn);
            });
            inspectorBody.append(sec.details);
        }
    }

    /**
     * Render rich External I/O Boundary inspector (direction, peer kind, data format,
     * wire representation, connected modules, isolation, signal tracing, and source evidence).
     * @param {any} ex
     * @param {string|null} snapId
     */
    function renderExternalExchangeInspector(ex, snapId) {
        if (!ex || !visibleIdx) return;
        const dark = isDark();
        const ps = M.protocolStyle(ex.transport, dark);
        const meta = M.peerKindMeta(ex.peerKind);
        const dirLabel = ex.direction === 'inbound'
            ? '↘ Inbound Input'
            : (ex.direction === 'outbound' ? '↗ Outbound Output' : '⇄ Bidirectional I/O');

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = ps.color;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', dirLabel);
        pill.style.borderColor = ps.color;
        pill.style.color = ps.color;
        head.append(pill, mkEl('span', 'organism-mini-badge', meta.label));
        hero.append(head);
        hero.append(mkEl('h4', '', meta.icon + ' ' + (ex.peerName || ex.id)));
        if (ex.summary) hero.append(mkEl('p', 'organism-hero-summary', ex.summary));
        inspectorBody.append(hero);
        whyHere(M.edgeFacts(ex, visibleIdx));

        // Wire / Data Format + Transport Highlight Card
        const formatCard = mkEl('div', 'organism-format-box');
        formatCard.style.borderColor = ps.color;
        formatCard.append(mkEl('span', 'organism-format-label', 'Wire / Data Format'));
        formatCard.append(mkEl('code', 'organism-format-value', ex.dataFormat || ps.label));
        const protoSub = mkEl('div', 'organism-hit-sub', 'Transport: ' + ps.symbol + ' ' + ps.label + ' (' + ps.anatomyName + ')');
        formatCard.append(protoSub);
        inspectorBody.append(formatCard);

        const connected = ex.connectedModuleIds || [];
        const evidence = ex.evidence || [];
        inspectorBody.append(kpiGrid([
            { label: 'Modules', value: String(connected.length), sub: 'connected', color: ps.color },
            { label: 'Evidence', value: String(evidence.length), sub: 'code sites', color: dark ? '#38e8d8' : '#0c988b' }
        ]));

        // Quick Action Row: Center + Isolate + Trace Signal
        const isStim = stimulatedTargetId === ex.id;
        const isIso = Boolean(neighborFocus && neighborFocus.kind === 'externalExchange' && neighborFocus.id === ex.id);
        const actions = mkEl('div', 'organism-action-row');
        actions.append(mkButton('⌖ Center', function () {
            if (sceneApi) sceneApi.focusExternalExchange(ex.id);
        }, 'arch-btn', 'Fly camera directly to this external interface'));
        actions.append(mkButton(isIso ? '◎ Show All' : '◎ Isolate', function () {
            setNeighborFocus(isIso ? null : { kind: 'externalExchange', id: ex.id });
        }, 'arch-btn' + (isIso ? ' on' : ''), 'Dim everything except this interface and connected modules'));
        actions.append(mkButton(isStim ? '⚡ Stop Trace' : '⚡ Trace Signal', function () {
            if (isStim) clearStimulation();
            else stimulateTarget(ex.id);
        }, 'arch-btn organism-primary-btn'));
        inspectorBody.append(actions);

        const sources = new Set((ex.evidence || []).map(M.siteKey));
        const operations = participation().exchange.entries.filter(item => sources.has(M.siteKey(item.points[0].source)));
        if (operations.length) systemRows('Source ports and checks', operations);
        else inspectorBody.append(mkEl('p', 'arch-muted', 'No operation resolved at these sites. Only module-level hints are available.'));

        // Security Protection Card for External Boundary Interface (DEC-019, DEC-021)
        const secForEx = visibleModel && visibleModel.anatomy && visibleModel.anatomy.security;
        if (secForEx) {
            const assess = (secForEx.boundaryAssessments || []).find(function (a) { return a.exchangeId === ex.id; });
            if (assess) {
                const stMeta = M.SECURITY_STATUS_META[assess.status] || M.SECURITY_STATUS_META.partial;
                const sCol = dark ? stMeta.colorDark : stMeta.colorLight;
                const secCard = mkEl('div', 'organism-diff-card');
                secCard.style.borderLeftColor = sCol;
                const sTop = mkEl('div', 'organism-hit-top');
                sTop.append(mkEl('span', 'organism-hit-title', 'Security hints · module scope'));
                const sB = mkEl('span', 'organism-mini-badge', 'Heuristic');
                sB.style.borderColor = sCol;
                sB.style.color = sCol;
                sTop.append(sB);
                secCard.append(sTop);
                if (assess.gapSummary) {
                    secCard.append(mkEl('div', 'organism-sec-gap-line', assess.gapSummary));
                } else {
                    secCard.append(mkEl('div', 'organism-hit-sub', (assess.controlIds || []).length + ' module hints. Inspect a source port for check evidence.'));
                }
                secCard.append(mkButton('Inspect Boundary Shield', function () {
                    selectAndInspect({ kind: 'securityBoundary', id: assess.exchangeId, item: assess }, { focusCamera: true });
                }, 'arch-btn organism-btn-xs'));
                inspectorBody.append(secCard);
            }
        }

        // Connected Internal Modules
        if (connected.length) {
            const sec = mkSection('Connected Modules', connected.length, true);
            const list = mkEl('div', 'organism-card-list');
            const organsMap = (visibleModel && visibleModel.anatomy && visibleModel.anatomy.organs) || {};
            connected.forEach(function (mid) {
                const mod = visibleIdx.modulesById.get(mid);
                if (!mod) return;
                const oa = organsMap[mod.id];
                const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = pal.membrane;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', mod.name));
                top.append(mkEl('span', 'organism-mini-badge', pal.label));
                btn.append(top, mkEl('div', 'organism-hit-sub', (oa && oa.organRole ? oa.organRole + ' · ' : '') + M.formatCompactNumber(mod.loc) + ' LOC'));
                list.append(btn);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }

        // Related Live Flows touching this external interface
        const relatedFlows = ((visibleModel && visibleModel.anatomy && visibleModel.anatomy.vitalFlows) || []).filter(function (fl) {
            return fl.inboundExchangeId === ex.id || (fl.outboundExchangeIds || []).indexOf(ex.id) >= 0;
        });
        if (relatedFlows.length) {
            const sec = mkSection('Related Live Flows', relatedFlows.length, true);
            const flList = mkEl('div', 'organism-card-list');
            relatedFlows.forEach(function (fl) {
                const isCur = activeFlowId === fl.id;
                const btn = mkButton((isCur ? '● ' : '▸ ') + (fl.title || fl.entryPointName || fl.id), function () {
                    activeFlowId = isCur ? 'all' : fl.id;
                    stimulatedTargetId = null;
                    clearStimBtn.hidden = true;
                    flowSelect.value = activeFlowId;
                    if (sceneApi) sceneApi.setVitalFlow(activeFlowId, null, vitalFlowPlaying);
                    renderInspector();
                }, 'organism-flow-card' + (isCur ? ' is-active' : ''));
                flList.append(btn);
            });
            sec.body.append(flList);
            inspectorBody.append(sec.details);
        }

        // Evidence lines
        if (evidence.length) {
            const sec = mkSection('Source Evidence', evidence.length, true);
            evidence.forEach(function (ev) {
                const card = mkEl('div', 'organism-evidence-card');
                const locBtn = mkButton((ev.filePath || '') + ':' + (ev.line || 1), function () {
                    openSource(ev.filePath, ev.line || 1, undefined, snapId);
                }, 'arch-link organism-evidence-link');
                card.append(locBtn);
                if (ev.snippet) card.append(mkEl('code', 'organism-snippet', ev.snippet));
                sec.body.append(card);
            });
            inspectorBody.append(sec.details);
        }
    }

    /**
     * Rich Module Inspector: KPI strip, traffic balance, language mix, isolation,
     * external I/O cards, grouped incoming/outgoing channels, live flows, and interactive file/function explorer.
     * @param {any} mod
     * @param {string|null} snapId
     */
    function renderModuleInspector(mod, snapId) {
        if (!mod || !visibleIdx) return;
        const dark = isDark();
        const anatomy = visibleModel && visibleModel.anatomy;
        const oa = (anatomy && anatomy.organs && anatomy.organs[mod.id]) || null;
        const sysPal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
        const metrics = M.computeModuleMetrics(mod, visibleModel, visibleIdx);
        const files = visibleIdx.filesByModule.get(mod.id) || [];
        const fns = visibleIdx.functionsByModule.get(mod.id) || [];

        // Hero Header Card
        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = sysPal.membrane;
        const head = mkEl('div', 'organism-sel-head');
        const pillText = oa
            ? ((sysPal.icon ? sysPal.icon + ' ' : '') + sysPal.label + (oa.organRole ? ' · ' + oa.organRole : ''))
            : ('Module · ' + (mod.primaryLanguage || 'source'));
        const pill = mkEl('span', 'organism-kind-pill', pillText);
        pill.style.borderColor = sysPal.membrane;
        pill.style.color = sysPal.membrane;
        head.append(pill);
        hero.append(head);
        hero.append(mkEl('h4', '', mod.name));
        hero.append(mkEl('div', 'arch-path', mod.modulePath || mod.id));
        if (!fns.length) hero.append(mkEl('p', 'organism-hit-sub', files.length ?
            'File precision · no functions resolved in this module.' : 'Module precision · no indexed files.'));
        if (oa && oa.anatomicalZone) {
            hero.append(mkEl('div', 'organism-hit-sub', M.zoneDisplayLabel(oa.anatomicalZone)));
        }
        inspectorBody.append(hero);
        whyHere([M.fact(mod.modulePath, { moduleId: mod.id }, 'module'), ...files.map(f => M.fact(f.filePath, f, 'file'))]);

        // Quick Action Bar: Enter Inside + Peel Shell + Center + Isolate Neighbors + Trace Signal + Open Source
        const actionRow = mkEl('div', 'organism-action-row');
        actionRow.append(exploreButton({ label: mod.name, moduleId: mod.id, precision: 'module' }));
        const isIso = Boolean(neighborFocus && neighborFocus.kind === 'module' && neighborFocus.id === mod.id);
        const isInsideHere = shellMode === 'inside' && drillLevel === 'module' && insideModuleId === mod.id;
        const isPeelHere = shellMode === 'peel';

        const insideBtn = mkButton(isInsideHere ? '✕ Exit Inside' : '◎ Enter Inside', function () {
            if (isInsideHere) setShellMode('shell', { fitAfterExit: true });
            else setShellMode('inside', { moduleId: mod.id, openInspector: true });
        }, 'arch-btn ' + (isInsideHere ? 'on' : 'organism-primary-btn'),
        isInsideHere ? 'Return to full system view (Shortcut: Esc or I)' : 'Center this module as primary subject and inspect only its expanded inner files & functions (Shortcut: I)');
        insideBtn.dataset.organismControl = 'inspector-enter-inside';
        actionRow.append(insideBtn);

        if (isInsideHere) {
            const outlineBtn = mkButton(showSoloShell ? '◉ Shell Outline' : '◯ Shell Outline', function () {
                showSoloShell = !showSoloShell;
                syncShellModeUI();
                if (sceneApi && typeof sceneApi.setShellMode === 'function') {
                    sceneApi.setShellMode('inside', insideModuleId, showSoloShell, currentDrillTarget());
                }
                renderInspector();
            }, 'arch-btn' + (showSoloShell ? ' on' : ''), 'Toggle translucent outer shell contour around this module while keeping interior clickable');
            actionRow.append(outlineBtn);
        } else {
            const peelBtn = mkButton(isPeelHere ? '◯ Show Shell' : '⊘ Peel Shell', function () {
                setShellMode(isPeelHere ? 'shell' : 'peel');
            }, 'arch-btn' + (isPeelHere ? ' on' : ''), 'Remove outer shell & this module’s membrane while keeping surrounding context visible (Shortcut: P)');
            peelBtn.dataset.organismControl = 'inspector-peel-shell';
            actionRow.append(peelBtn);
        }

        actionRow.append(mkButton('⌖ Center', function () {
            if (isInsideHere && sceneApi && sceneApi.focusInsideModule) sceneApi.focusInsideModule(mod.id);
            else if (sceneApi) sceneApi.focusModule(mod.id);
        }, 'arch-btn', 'Center 3D camera on this module'));
        actionRow.append(mkButton(isIso ? '◎ Show All' : '◎ Isolate', function () {
            setNeighborFocus(isIso ? null : { kind: 'module', id: mod.id });
        }, 'arch-btn' + (isIso ? ' on' : ''), 'Isolate this module and its direct incoming/outgoing neighbors'));
        const primaryEp = (mod.entryPoints || [])[0];
        const primaryFile = metrics.largestFiles[0];
        if (primaryEp || primaryFile) {
            actionRow.append(mkButton('Source ↗', function () {
                if (primaryEp) openSource(primaryEp.filePath, primaryEp.line || 1, undefined, snapId);
                else if (primaryFile) openSource(primaryFile.filePath, (primaryFile.sourceLocation && primaryFile.sourceLocation.line) || 1, undefined, snapId);
            }, 'arch-btn', 'Open main entry or largest file in editor'));
        }
        inspectorBody.append(actionRow);

        // Per-module Revision Diff summary card when comparing two revisions (DEC-020)
        const stForDiff = currentState();
        const activeDiff = stForDiff && stForDiff.revisionDiff;
        if (activeDiff) {
            const diffIdx = M.indexRevisionDiff(activeDiff);
            const mDiff = diffIdx.byModuleId.get(mod.id);
            if (mDiff) {
                const dm = M.DIFF_STATUS_META[mDiff.status] || M.DIFF_STATUS_META.unchanged;
                const dCol = dark ? dm.colorDark : dm.colorLight;
                const dCard = mkEl('div', 'organism-diff-card');
                dCard.style.borderLeftColor = dCol;
                const dHead = mkEl('div', 'organism-hit-top');
                dHead.append(mkEl('span', 'organism-hit-title', '⇄ vs ' + activeDiff.baseLabel));
                const dBadge = mkEl('span', 'organism-mini-badge', dm.icon + ' ' + dm.label + (mDiff.locDelta ? (' · ' + (mDiff.locDelta > 0 ? '+' : '') + mDiff.locDelta + ' LOC') : ''));
                dBadge.style.borderColor = dCol;
                dBadge.style.color = dCol;
                dHead.append(dBadge);
                dCard.append(dHead);

                const addF = mDiff.addedFiles || [];
                const modF = mDiff.modifiedFiles || [];
                const remF = mDiff.removedFiles || [];
                if (addF.length || modF.length || remF.length) {
                    const fList = mkEl('div', 'organism-diff-file-list');
                    addF.forEach(function (fp) {
                        const row = mkButton('+ ' + (fp.split('/').pop() || fp), function () {
                            openSource(fp, 1, undefined, snapId);
                        }, 'arch-link organism-diff-file-btn is-added', 'Open added file ' + fp);
                        fList.append(row);
                    });
                    modF.forEach(function (fp) {
                        const row = mkButton('~ ' + (fp.split('/').pop() || fp), function () {
                            openSource(fp, 1, undefined, snapId);
                        }, 'arch-link organism-diff-file-btn is-modified', 'Open modified file ' + fp);
                        fList.append(row);
                    });
                    remF.forEach(function (fp) {
                        const row = mkButton('− ' + (fp.split('/').pop() || fp) + ' (base)', function () {
                            openSource(fp, 1, undefined, 'commit:' + activeDiff.baseRevision);
                        }, 'arch-link organism-diff-file-btn is-removed', 'Open removed file from ' + activeDiff.baseLabel);
                        fList.append(row);
                    });
                    dCard.append(fList);
                } else {
                    dCard.append(mkEl('div', 'organism-hit-sub', 'No file changes in this module compared to ' + activeDiff.baseLabel + '.'));
                }
                inspectorBody.append(dCard);
            }
        }

        // 4-Tile KPI Metrics Grid
        inspectorBody.append(kpiGrid([
            { label: 'Files', value: String(metrics.fileCount), sub: metrics.languageMix.length + ' lang', color: sysPal.membrane },
            { label: 'Functions', value: M.formatCompactNumber(metrics.functionCount), sub: metrics.entryPoints.length + ' entries', color: dark ? '#38d9ff' : '#0c8ab8' },
            { label: 'Lines', value: M.formatCompactNumber(mod.loc || 0), sub: metrics.locSharePct + '% app', color: dark ? '#f5a623' : '#c27a08' },
            { label: 'Coupling', value: metrics.inDegree + ' / ' + metrics.outDegree, sub: 'in · out', color: dark ? '#ff4d7d' : '#d12655' }
        ]));

        // Visual Profile Card: Complexity + Traffic Split + Language Mix + Protocols
        const profileCard = mkEl('div', 'organism-metrics-card');
        if (oa && typeof oa.complexityWeight === 'number') {
            profileCard.append(meterRow('Module Complexity', oa.complexityWeight * 100, sysPal.membrane));
        }

        // Traffic Direction Balance Bar (Incoming vs Outgoing)
        if (metrics.inLines > 0 || metrics.outLines > 0) {
            const balWrap = mkEl('div', 'organism-balance');
            const balHead = mkEl('div', 'organism-meter-head');
            balHead.append(
                mkEl('span', '', '← ' + metrics.inDegree + ' incoming (' + metrics.inLines + 'L)'),
                mkEl('span', '', metrics.outDegree + ' outgoing (' + metrics.outLines + 'L) →')
            );
            const balTrack = mkEl('div', 'organism-split-bar');
            const segIn = mkEl('div', 'organism-split-in');
            segIn.style.width = metrics.inSharePct + '%';
            const segOut = mkEl('div', 'organism-split-out');
            segOut.style.width = (100 - metrics.inSharePct) + '%';
            balTrack.append(segIn, segOut);
            balWrap.append(balHead, balTrack);
            profileCard.append(balWrap);
        }

        // Language Mix Bar
        if (metrics.languageMix.length) {
            const langWrap = mkEl('div', 'organism-balance');
            const langBar = mkEl('div', 'organism-comp-bar');
            const langTags = mkEl('div', 'organism-comp-labels');
            metrics.languageMix.forEach(function (lm) {
                const lp = M.languagePalette(lm.language, dark);
                const seg = mkEl('div', 'organism-comp-seg');
                seg.style.width = Math.max(4, lm.percent) + '%';
                seg.style.background = lp.membrane;
                langBar.append(seg);
                const tag = mkEl('span', 'organism-comp-tag');
                const dot = mkEl('i', 'organism-swatch');
                dot.style.background = lp.membrane;
                tag.append(dot, document.createTextNode(lp.label + ' ' + lm.percent + '%'));
                langTags.append(tag);
            });
            langWrap.append(langBar, langTags);
            profileCard.append(langWrap);
        }

        // Dominant Protocols
        if (oa && oa.dominantProtocols && oa.dominantProtocols.length) {
            const pRow = mkEl('div', 'organism-pill-row');
            oa.dominantProtocols.forEach(function (proto) {
                const ps = M.protocolStyle(proto, dark);
                const badge = mkEl('span', 'organism-mini-badge', ps.symbol + ' ' + ps.label);
                badge.style.borderColor = ps.color;
                badge.style.color = ps.color;
                pRow.append(badge);
            });
            profileCard.append(pRow);
        }
        inspectorBody.append(profileCard);

        // Active Shell Interfaces on this Module (DEC-021)
        const modPorts = M.collectUnitInterfaces(visibleModel, visibleIdx, 'module', mod.id, dark);
        if (modPorts.length) {
            const mpSec = mkSection('◎ Active Shell Interfaces', modPorts.length, true);
            const mpList = mkEl('div', 'organism-card-list');
            modPorts.forEach(function (port) {
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'shellInterface', id: port.id, item: port }, { focusCamera: shellMode === 'inside' });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = port.color;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', port.title));
                const sm = M.SECURITY_STATUS_META[port.securityStatus];
                top.append(mkEl('span', 'organism-mini-badge', sm ? (sm.icon + ' ' + port.protocolLabel) : port.protocolLabel));
                btn.append(top, mkEl('div', 'organism-hit-sub', port.subtitle));
                mpList.append(btn);
            });
            mpSec.body.append(mpList);
            inspectorBody.append(mpSec.details);
        }

        // Security Controls & Boundary Protection Summary on this module (DEC-019)
        const modSec = M.securityControlsForModule(visibleModel, mod.id);
        if (modSec.controls.length || modSec.assessments.some(function (a) { return a.status !== 'protected'; })) {
            const secBox = mkSection('🛡 Security Controls', modSec.controls.length, true);
            const list = mkEl('div', 'organism-card-list');
            modSec.assessments.filter(function (a) { return a.status !== 'protected'; }).forEach(function (a) {
                const stMeta = M.SECURITY_STATUS_META[a.status] || M.SECURITY_STATUS_META.partial;
                const col = dark ? stMeta.colorDark : stMeta.colorLight;
                const warn = mkButton('', function () {
                    selectAndInspect({ kind: 'securityBoundary', id: a.exchangeId, item: a }, { focusCamera: true });
                }, 'organism-hotspot-row');
                warn.style.borderLeftColor = col;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', stMeta.icon + ' ' + a.peerName));
                const b = mkEl('span', 'organism-mini-badge', stMeta.label);
                b.style.borderColor = col;
                b.style.color = col;
                top.append(b);
                warn.append(top);
                if (a.gapSummary) warn.append(mkEl('div', 'organism-hit-sub', a.gapSummary));
                list.append(warn);
            });
            modSec.controls.forEach(function (ctrl) {
                const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
                const col = dark ? cMeta.colorDark : cMeta.colorLight;
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = col;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', cMeta.icon + ' ' + ctrl.title));
                top.append(mkEl('span', 'organism-mini-badge', (ctrl.evidence || []).length + ' sites'));
                btn.append(top, mkEl('div', 'organism-hit-sub', 'Mitigates: ' + ctrl.threatMitigated));
                list.append(btn);
            });
            secBox.body.append(list);
            inspectorBody.append(secBox.details);
        }

        // External I/O Boundaries touching this module
        if (metrics.exchanges.length) {
            const sec = mkSection('External I/O Interfaces', metrics.exchanges.length, true);
            const list = mkEl('div', 'organism-card-list');
            metrics.exchanges.forEach(function (ex) {
                const ps = M.protocolStyle(ex.transport, dark);
                const meta = M.peerKindMeta(ex.peerKind);
                const dirLabel = ex.direction === 'inbound' ? '↘ IN' : (ex.direction === 'outbound' ? '↗ OUT' : '⇄ I/O');
                const card = mkButton('', function () {
                    selectAndInspect({ kind: 'externalExchange', id: ex.id, item: ex }, { focusCamera: true, stimulate: true });
                }, 'organism-io-card');
                card.style.borderLeftColor = ps.color;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', meta.icon + ' ' + ex.peerName));
                top.append(mkEl('span', 'organism-mini-badge is-' + (ex.direction || 'inbound'), dirLabel));
                card.append(top);
                if (ex.dataFormat) card.append(mkEl('code', 'organism-io-format', ex.dataFormat));
                list.append(card);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }

        /**
         * Helper to render grouped Incoming / Outgoing connection cards with Jump + Evidence buttons.
         * @param {string} title
         * @param {any[]} entries
         * @param {'in'|'out'} dir
         */
        function renderConnectionSection(title, entries, dir) {
            if (!entries.length) return;
            // Sort real runtime channels before compile-time static imports!
            const ordered = entries.slice().sort(function (a, b) {
                const ia = M.classifyChannelInfo(a.vessel, a.channel, dark);
                const ib = M.classifyChannelInfo(b.vessel, b.channel, dark);
                if (ia.isRuntime !== ib.isRuntime) return ia.isRuntime ? -1 : 1;
                return (b.lines || 0) - (a.lines || 0);
            });
            const sec = mkSection(title, ordered.length, true);
            const maxL = Math.max(1, ordered.reduce(function (a, e) { return Math.max(a, e.lines || 1); }, 1));
            const organsMap = (anatomy && anatomy.organs) || {};
            const list = mkEl('div', 'organism-card-list');
            ordered.forEach(function (entry) {
                const v = entry.vessel;
                const ch = entry.channel;
                const chInfo = M.classifyChannelInfo(v, ch, dark);
                const ps = chInfo.style;
                const otherId = v.sourceModuleId === mod.id ? v.targetModuleId : v.sourceModuleId;
                const other = visibleIdx.modulesById.get(otherId);
                const otherOa = organsMap[otherId];
                const otherPal = otherOa ? M.systemPalette(otherOa.system, dark) : null;

                const card = mkEl('div', 'organism-conn-card' + (chInfo.isStaticImport ? ' is-static-import' : ''));
                card.style.borderLeftColor = ps.color;
                const top = mkEl('div', 'organism-hit-top');
                const peerBtn = mkButton('', function () {
                    if (other) selectAndInspect({ kind: 'module', id: other.id, item: other }, { focusCamera: true });
                }, 'organism-conn-peer', 'Inspect and focus ' + (other ? other.name : otherId));
                if (otherPal) {
                    const dot = mkEl('i', 'organism-swatch');
                    dot.style.background = otherPal.membrane;
                    peerBtn.append(dot);
                }
                const arrow = (ch && ch.isBidirectional) ? '⇄ ' : (dir === 'out' ? '→ ' : '← ');
                peerBtn.append(document.createTextNode(arrow + (other ? other.name : otherId)));

                const evBtn = mkButton(chInfo.isStaticImport ? (entry.lines + ' refs ↗') : ('⚡ ' + entry.lines + 'L ↗'), function () {
                    selectAndInspect({ kind: 'vessel', id: v.id, item: v }, { focusCamera: true });
                }, 'arch-btn organism-btn-xs', chInfo.isStaticImport ? 'Inspect static import details' : 'Inspect channel and stream flowing elements in 3D');
                top.append(peerBtn, evBtn);

                const metaRow = mkEl('div', 'organism-conn-meta');
                const pTag = mkEl('span', 'organism-mini-badge' + (chInfo.isStaticImport ? ' is-static-tag' : ''), ps.symbol + ' ' + chInfo.badgeLabel);
                pTag.style.borderColor = ps.color;
                pTag.style.color = ps.color;
                metaRow.append(pTag);
                const firstEl = chInfo.elements[0];
                if (firstEl && firstEl.name) {
                    metaRow.append(mkEl('span', 'organism-hit-sub', firstEl.name + (chInfo.elements.length > 1 ? ' (+' + (chInfo.elements.length - 1) + ')' : '')));
                } else if (ch && ch.payloadLabel) {
                    metaRow.append(mkEl('span', 'organism-hit-sub', ch.payloadLabel));
                }

                const bar = mkEl('div', 'organism-meter-track organism-meter-thin');
                const fill = mkEl('div', 'organism-meter-fill');
                fill.style.width = Math.max(8, Math.round(((entry.lines || 1) / maxL) * 100)) + '%';
                fill.style.background = ps.color;
                bar.append(fill);

                card.append(top, metaRow, bar);
                list.append(card);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }

        renderConnectionSection('Incoming Connections', metrics.inVessels, 'in');
        renderConnectionSection('Outgoing Connections', metrics.outVessels, 'out');

        // Live Flows passing through this module
        if (metrics.flows.length) {
            const sec = mkSection('Live Flows Through Module', metrics.flows.length, true);
            const list = mkEl('div', 'organism-card-list');
            metrics.flows.forEach(function (fl) {
                const isCur = activeFlowId === fl.id;
                const btn = mkButton('', function () {
                    activeFlowId = isCur ? 'all' : fl.id;
                    stimulatedTargetId = null;
                    clearStimBtn.hidden = true;
                    flowSelect.value = activeFlowId;
                    if (sceneApi) sceneApi.setVitalFlow(activeFlowId, null, vitalFlowPlaying);
                    renderInspector();
                }, 'organism-flow-card' + (isCur ? ' is-active' : ''));
                btn.append(mkEl('div', 'organism-hit-title', (isCur ? '● ' : '▸ ') + (fl.title || fl.entryPointName || fl.id)));
                const hopNames = (fl.involvedModuleIds || []).map(function (id) {
                    const m = visibleIdx.modulesById.get(id);
                    return m ? m.name : id;
                });
                if (hopNames.length) {
                    btn.append(mkEl('div', 'organism-hit-sub', hopNames.join(' → ')));
                }
                list.append(btn);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }

        // Entry Points
        if (metrics.entryPoints.length) {
            const sec = mkSection('Entry Points', metrics.entryPoints.length, true);
            metrics.entryPoints.forEach(function (ep) {
                const b = mkButton('◎ ' + ep.name + ' (' + ep.kind + ') — ' + ep.filePath + ':' + ep.line, function () {
                    openSource(ep.filePath, ep.line, undefined, snapId);
                }, 'arch-link');
                sec.body.append(b);
            });
            inspectorBody.append(sec.details);
        }

        // Interactive Files Explorer (with local filter + sort!)
        if (files.length) {
            const sec = mkSection('Files & Source Explorer', files.length, true);
            if (files.length > 4) {
                const tools = mkEl('div', 'organism-inline-tools');
                const fInput = /** @type {HTMLInputElement} */ (document.createElement('input'));
                fInput.type = 'search';
                fInput.className = 'organism-mini-input';
                fInput.placeholder = 'Filter files…';
                fInput.value = moduleFileFilter;
                fInput.addEventListener('input', function () {
                    moduleFileFilter = fInput.value;
                    renderFileRows();
                });
                const sortSel = /** @type {HTMLSelectElement} */ (mkEl('select', 'organism-select organism-mini-select'));
                sortSel.setAttribute('aria-label', 'Sort files');
                [['loc', 'By LOC'], ['functions', 'By Fn'], ['name', 'A–Z']].forEach(function (pair) {
                    const o = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                    o.value = pair[0]; o.textContent = pair[1];
                    if (moduleFileSort === pair[0]) o.selected = true;
                    sortSel.append(o);
                });
                sortSel.addEventListener('change', function () {
                    moduleFileSort = /** @type {'loc'|'functions'|'name'} */ (sortSel.value);
                    renderFileRows();
                });
                tools.append(fInput, sortSel);
                sec.body.append(tools);
            }

            const fileList = mkEl('div', 'organism-card-list');
            sec.body.append(fileList);

            const maxFileLoc = Math.max(1, files.reduce(function (a, f) { return Math.max(a, f.loc || 0); }, 1));
            function renderFileRows() {
                fileList.textContent = '';
                const q = moduleFileFilter.trim().toLowerCase();
                const filtered = files.filter(function (f) {
                    return !q || f.name.toLowerCase().indexOf(q) >= 0 || (f.filePath || '').toLowerCase().indexOf(q) >= 0;
                }).sort(function (a, b) {
                    if (moduleFileSort === 'name') return a.name.localeCompare(b.name);
                    if (moduleFileSort === 'functions') {
                        const fa = (visibleIdx.functionsByFile.get(a.id) || []).length;
                        const fb = (visibleIdx.functionsByFile.get(b.id) || []).length;
                        return fb - fa || (b.loc || 0) - (a.loc || 0);
                    }
                    return (b.loc || 0) - (a.loc || 0);
                });

                if (!filtered.length) {
                    fileList.append(mkEl('p', 'arch-muted organism-tip', 'No files match "' + moduleFileFilter + '".'));
                    return;
                }
                const diffStateForFiles = currentState() && currentState().revisionDiff;
                const diffIdxForFiles = diffStateForFiles ? M.indexRevisionDiff(diffStateForFiles) : null;
                filtered.slice(0, 60).forEach(function (file) {
                    const fDiff = diffIdxForFiles ? (diffIdxForFiles.byFileId.get(file.id) || diffIdxForFiles.byFilePath.get(file.filePath)) : null;
                    if (diffStateForFiles && diffChangedOnly && (!fDiff || fDiff.status === 'unchanged')) return;
                    const fileFns = visibleIdx.functionsByFile.get(file.id) || [];
                    const lp = M.languagePalette(file.language, dark);
                    const row = mkEl('div', 'organism-file-card');
                    const diffMetaF = fDiff && fDiff.status !== 'unchanged' ? M.DIFF_STATUS_META[fDiff.status] : null;
                    row.style.borderLeftColor = diffMetaF ? (dark ? diffMetaF.colorDark : diffMetaF.colorLight) : lp.membrane;
                    const top = mkEl('div', 'organism-item-row');
                    const selBtn = mkButton((diffMetaF ? (diffMetaF.icon + ' ') : '') + file.name, function () {
                        selectAndInspect({ kind: 'file', id: file.id, item: file }, { focusCamera: true });
                    }, 'arch-link organism-file-name');
                    const btnTools = mkEl('div', 'organism-inline-tools');
                    const diveBtn = mkButton('◎ Inside', function () {
                        enterDrillLevel('file', { moduleId: mod.id, fileId: file.id });
                    }, 'arch-btn organism-btn-xs', 'Drill inside this file to inspect its functions & interfaces');
                    const openBtn = mkButton('Open', function () {
                        openSource(file.filePath, file.sourceLocation && file.sourceLocation.line, file.sourceLocation && file.sourceLocation.endLine, snapId);
                    }, 'arch-btn organism-btn-xs');
                    btnTools.append(diveBtn, openBtn);
                    top.append(selBtn, btnTools);

                    const meta = mkEl('div', 'organism-hit-sub',
                        lp.label + ' · ' + (file.loc || 0) + ' LOC' +
                        (fileFns.length ? (' · ' + fileFns.length + ' fn') : ''));
                    const bar = mkEl('div', 'organism-meter-track organism-meter-thin');
                    const fill = mkEl('div', 'organism-meter-fill');
                    fill.style.width = Math.max(4, Math.round(((file.loc || 0) / maxFileLoc) * 100)) + '%';
                    fill.style.background = lp.membrane;
                    bar.append(fill);

                    row.append(top, meta, bar);
                    fileList.append(row);
                });
            }
            renderFileRows();
            inspectorBody.append(sec.details);
        }

        // Top Key Functions grouped by type
        if (fns.length) {
            const sec = mkSection('Key Functions', fns.length, false);
            /** @type {Map<string, any[]>} */
            const byType = new Map();
            fns.slice(0, 60).forEach(function (fn) {
                const key = fn.enclosingType || 'Top-level';
                let arr = byType.get(key);
                if (!arr) { arr = []; byType.set(key, arr); }
                arr.push(fn);
            });
            byType.forEach(function (group, typeName) {
                sec.body.append(mkEl('div', 'organism-type-head', typeName));
                group.forEach(function (fn) {
                    const line = fn.sourceLocation && fn.sourceLocation.line;
                    const row = mkEl('div', 'organism-item-row');
                    const selBtn = mkButton((fn.isEntryPoint ? '◎ ' : '') + fn.name + (line ? ' :' + line : ''), function () {
                        selectAndInspect({ kind: 'function', id: fn.id, item: fn }, { focusCamera: true });
                    }, 'arch-link');
                    const openBtn = mkButton('Open', function () {
                        openSource(fn.filePath, line || 1, fn.sourceLocation && fn.sourceLocation.endLine, snapId);
                    }, 'arch-btn organism-btn-xs');
                    row.append(selBtn, openBtn);
                    sec.body.append(row);
                });
            });
            inspectorBody.append(sec.details);
        }
    }

    /**
     * Rich File Inspector with breadcrumb, KPIs, imports/usages, and functions.
     * @param {any} file
     * @param {string|null} snapId
     */
    function renderFileInspector(file, snapId) {
        if (!file || !visibleIdx) return;
        const dark = isDark();
        const lp = M.languagePalette(file.language, dark);
        const parentMod = visibleIdx.modulesById.get(file.moduleId);
        const fns = visibleIdx.functionsByFile.get(file.id) || [];
        const deps = (visibleModel && visibleModel.fileDependencies || []).filter(function (d) {
            return d.sourceFileId === file.id || d.targetFileId === file.id;
        });
        const modShare = parentMod && parentMod.loc ? Math.max(1, Math.round(((file.loc || 0) / parentMod.loc) * 100)) : 100;

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = lp.membrane;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', 'File · ' + lp.label);
        pill.style.borderColor = lp.membrane;
        pill.style.color = lp.membrane;
        head.append(pill);
        if (parentMod) {
            head.append(mkButton('↑ ' + parentMod.name, function () {
                selectAndInspect({ kind: 'module', id: parentMod.id, item: parentMod }, { focusCamera: true });
            }, 'arch-btn organism-btn-xs'));
        }
        hero.append(head);
        hero.append(mkEl('h4', '', file.name));
        hero.append(mkEl('div', 'arch-path', file.filePath));
        if (file.precision !== 'filesAndFunctions') hero.append(mkEl('p', 'organism-hit-sub',
            'File precision · function roles and execution are unknown.'));
        hero.append(exploreButton({ label: file.name, source: file.sourceLocation, moduleId: file.moduleId, precision: 'file' }));
        inspectorBody.append(hero);

        inspectorBody.append(kpiGrid([
            { label: 'Lines', value: M.formatCompactNumber(file.loc || 0), sub: modShare + '% mod', color: lp.membrane },
            { label: 'Functions', value: String(fns.length), sub: file.precision === 'filesAndFunctions' ? 'parsed' : 'file-only', color: dark ? '#38d9ff' : '#0c8ab8' },
            { label: 'File Links', value: String(deps.length), sub: 'in + out', color: dark ? '#ff4d7d' : '#d12655' }
        ]));

        const actions = mkEl('div', 'organism-action-row');
        const isInsideThisFile = shellMode === 'inside' && drillLevel === 'file' && insideFileId === file.id;
        actions.append(mkButton(isInsideThisFile ? '↑ Up to Module' : '◎ Enter File', function () {
            if (isInsideThisFile && parentMod) enterDrillLevel('module', { moduleId: parentMod.id });
            else enterDrillLevel('file', { moduleId: file.moduleId, fileId: file.id });
        }, 'arch-btn ' + (isInsideThisFile ? 'on' : 'organism-primary-btn'), 'Dive inside this file to inspect all functions and file interfaces in 3D'));
        actions.append(mkButton('Open Source ↗', function () {
            openSource(file.filePath, (file.sourceLocation && file.sourceLocation.line) || 1, file.sourceLocation && file.sourceLocation.endLine, snapId);
        }, 'arch-btn'));
        actions.append(mkButton('⌖ Center', function () {
            if (isInsideThisFile && sceneApi && sceneApi.focusDrillTarget) sceneApi.focusDrillTarget();
            else if (sceneApi && sceneApi.focusFile) sceneApi.focusFile(file.id);
        }, 'arch-btn'));
        inspectorBody.append(actions);

        renderMessageLinks(site => site.fileId === file.id);
        const homes = new Set([organOfModule(file.moduleId)]);
        for (const fn of visibleIdx.functionsByFile.get(file.id) || []) homes.add(organOfModule(file.moduleId, fn.id));
        const contributions = Array.from(homes).filter(Boolean).map(group => ({
            group, roles: M.atlasAnatomy(visibleModel, visibleIdx, group).roles.filter(r => r.site.filePath === file.filePath)
        }));
        const roles = contributions.flatMap(c => c.roles);
        whyHere([M.fact(file.filePath, file, 'file'), ...roles.flatMap(r => r.facts)]);
        if (roles.length) {
            const sites = mkSection('Roles in this file', roles.length, true);
            for (const item of contributions) {
                if (!item.roles.length) continue;
                if (contributions.length > 1) sites.body.append(mkEl('strong', '', item.group.name));
                roleRows(sites.body, item.roles, item.group.id);
            }
            inspectorBody.append(sites.details);
        }

        // File Revision Diff summary (Green added / Yellow modified / Red removed functions, DEC-021)
        const stFileDiff = currentState();
        const activeFileDiffObj = stFileDiff && stFileDiff.revisionDiff;
        if (activeFileDiffObj) {
            const dIdx = M.indexRevisionDiff(activeFileDiffObj);
            const fDiff = dIdx.byFileId.get(file.id) || dIdx.byFilePath.get(file.filePath);
            if (fDiff) {
                const dm = M.DIFF_STATUS_META[fDiff.status] || M.DIFF_STATUS_META.unchanged;
                const dCol = dark ? dm.colorDark : dm.colorLight;
                const fCard = mkEl('div', 'organism-diff-card');
                fCard.style.borderLeftColor = dCol;
                const fHead = mkEl('div', 'organism-hit-top');
                fHead.append(mkEl('span', 'organism-hit-title', '⇄ File vs ' + activeFileDiffObj.baseLabel));
                const fBadge = mkEl('span', 'organism-mini-badge', dm.icon + ' ' + dm.label + (fDiff.locDelta ? (' · ' + (fDiff.locDelta > 0 ? '+' : '') + fDiff.locDelta + ' LOC') : ''));
                fBadge.style.borderColor = dCol;
                fBadge.style.color = dCol;
                fHead.append(fBadge);
                fCard.append(fHead);
                const changedFns = (fDiff.functions || []).filter(function (x) { return x.status !== 'unchanged'; });
                if (changedFns.length) {
                    const fnL = mkEl('div', 'organism-diff-file-list');
                    changedFns.forEach(function (fd) {
                        const fdm = M.DIFF_STATUS_META[fd.status] || M.DIFF_STATUS_META.modified;
                        const row = mkButton(fdm.icon + ' ƒ ' + (fd.qualifiedName || fd.name) + (fd.lineAfter ? (' :' + fd.lineAfter) : ''), function () {
                            if (fd.status === 'removed') {
                                openSource(file.filePath, fd.lineBefore || 1, undefined, 'commit:' + activeFileDiffObj.baseRevision);
                            } else {
                                openSource(file.filePath, fd.lineAfter || 1, undefined, snapId);
                            }
                        }, 'arch-link organism-diff-file-btn is-' + fd.status);
                        fnL.append(row);
                    });
                    fCard.append(fnL);
                }
                inspectorBody.append(fCard);
            }
        }

        // Active File Shell Interfaces (DEC-021)
        const filePorts = M.collectUnitInterfaces(visibleModel, visibleIdx, 'file', file.id, dark);
        if (filePorts.length) {
            const pSec = mkSection('◎ File Shell Interfaces', filePorts.length, true);
            const pList = mkEl('div', 'organism-card-list');
            filePorts.forEach(function (port) {
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'shellInterface', id: port.id, item: port }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = port.color;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', port.title));
                top.append(mkEl('span', 'organism-mini-badge', port.protocolLabel));
                btn.append(top, mkEl('div', 'organism-hit-sub', port.subtitle));
                pList.append(btn);
            });
            pSec.body.append(pList);
            inspectorBody.append(pSec.details);
        }

        if (fns.length) {
            const sec = mkSection('Functions in File', fns.length, true);
            /** @type {Map<string, any[]>} */
            const byType = new Map();
            fns.forEach(function (fn) {
                const key = fn.enclosingType || 'Top-level';
                let arr = byType.get(key);
                if (!arr) { arr = []; byType.set(key, arr); }
                arr.push(fn);
            });
            byType.forEach(function (group, typeName) {
                sec.body.append(mkEl('div', 'organism-type-head', typeName));
                group.forEach(function (fn) {
                    const line = fn.sourceLocation && fn.sourceLocation.line;
                    const row = mkEl('div', 'organism-item-row');
                    const selBtn = mkButton((fn.isEntryPoint ? '◎ ' : '') + fn.name + (line ? ' :' + line : ''), function () {
                        selectAndInspect({ kind: 'function', id: fn.id, item: fn }, { focusCamera: false });
                    }, 'arch-link');
                    const btnTools = mkEl('div', 'organism-inline-tools');
                    const diveFnBtn = mkButton('◎ Focus', function () {
                        enterDrillLevel('function', { moduleId: file.moduleId, fileId: file.id, functionId: fn.id });
                    }, 'arch-btn organism-btn-xs', 'Drill down to focus this function inside the file');
                    const openBtn = mkButton('Open', function () {
                        openSource(fn.filePath, line, fn.sourceLocation && fn.sourceLocation.endLine, snapId);
                    }, 'arch-btn organism-btn-xs');
                    btnTools.append(diveFnBtn, openBtn);
                    row.append(selBtn, btnTools);
                    sec.body.append(row);
                });
            });
            inspectorBody.append(sec.details);
        } else if (file.precision === 'filesOnly') {
            inspectorBody.append(mkEl('p', 'arch-muted', 'This language is analyzed at file-level precision.'));
        }

        if (deps.length) {
            const sec = mkSection('File Dependencies', deps.length, true);
            const list = mkEl('div', 'organism-card-list');
            deps.forEach(function (d) {
                const isOut = d.sourceFileId === file.id;
                const otherId = isOut ? d.targetFileId : d.sourceFileId;
                const other = visibleIdx.filesById.get(otherId);
                const row = mkEl('div', 'organism-item-row');
                const peerBtn = mkButton((isOut ? '→ ' : '← ') + (other ? other.name : otherId) + (d.confidence === 'inferred' ? ' [inferred]' : ''), function () {
                    if (other) selectAndInspect({ kind: 'file', id: other.id, item: other }, { focusCamera: true });
                }, 'arch-link');
                const evBtn = mkButton('Lines', function () {
                    selectAndInspect({ kind: 'fileDependency', id: d.id, item: d }, { focusCamera: false });
                }, 'arch-btn organism-btn-xs');
                row.append(peerBtn, evBtn);
                list.append(row);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }
    }

    /**
     * Rich Function Inspector.
     * @param {any} fn
     * @param {string|null} snapId
     */
    function renderFunctionInspector(fn, snapId) {
        if (!fn || !visibleIdx) return;
        const dark = isDark();
        const lp = M.languagePalette(fn.language, dark);
        const parentFile = visibleIdx.filesById.get(fn.fileId);
        const parentMod = parentFile ? visibleIdx.modulesById.get(parentFile.moduleId) : null;
        const line = fn.sourceLocation && fn.sourceLocation.line;
        const endLine = fn.sourceLocation && fn.sourceLocation.endLine;

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = lp.rim;
        const head = mkEl('div', 'organism-sel-head');
        head.append(mkEl('span', 'organism-kind-pill', fn.isEntryPoint ? '◎ Entry Function' : 'Function'));
        if (parentFile) {
            head.append(mkButton('↑ ' + parentFile.name, function () {
                selectAndInspect({ kind: 'file', id: parentFile.id, item: parentFile }, { focusCamera: true });
            }, 'arch-btn organism-btn-xs'));
        }
        hero.append(head);
        hero.append(mkEl('h4', '', fn.qualifiedName || fn.name));
        hero.append(mkEl('div', 'arch-path', fn.filePath + (line ? ':' + line + (endLine ? '-' + endLine : '') : '')));
        inspectorBody.append(hero);
        whyHere([M.symbol(fn)]);
        hero.append(exploreButton({ label: fn.qualifiedName || fn.name, fnId: fn.id, source: fn.sourceLocation }));

        inspectorBody.append(kpiGrid([
            { label: 'Lines', value: String(fn.loc || 0), color: lp.membrane },
            { label: 'Language', value: lp.label, color: lp.rim },
            { label: 'Line #', value: String(line || 1), sub: endLine ? ('to ' + endLine) : '' }
        ]));

        if (fn.enclosingType) inspectorBody.append(factRow('Enclosing type', fn.enclosingType));
        if (parentMod) inspectorBody.append(factRow('Module', parentMod.name));
        if (fn.isEntryPoint) inspectorBody.append(factRow('Entry point', 'Yes'));

        const actions = mkEl('div', 'organism-action-row');
        actions.append(mkButton('Open Code at Line ' + (line || 1) + ' ↗', function () {
            openSource(fn.filePath, line || 1, endLine, snapId);
        }, 'arch-btn organism-primary-btn'));
        const isFocusedHere = shellMode === 'inside' && drillLevel === 'function' && insideFunctionId === fn.id;
        actions.append(mkButton(isFocusedHere ? '↑ Up to File' : '◎ Focus Function', function () {
            if (isFocusedHere && parentFile) enterDrillLevel('file', { moduleId: parentFile.moduleId, fileId: parentFile.id });
            else if (parentFile) enterDrillLevel('function', { moduleId: parentFile.moduleId, fileId: parentFile.id, functionId: fn.id });
        }, 'arch-btn' + (isFocusedHere ? ' on' : '')));
        if (parentMod) {
            actions.append(mkButton('Inspect Module', function () {
                selectAndInspect({ kind: 'module', id: parentMod.id, item: parentMod }, { focusCamera: true });
            }, 'arch-btn'));
        }
        inspectorBody.append(actions);

        renderMessageLinks(site => site.functionId === fn.id || site.code?.handlerId === fn.id);

        // Function Revision Diff card when comparing revisions (DEC-021)
        const stFnDiff = currentState();
        const activeFnDiff = stFnDiff && stFnDiff.revisionDiff;
        if (activeFnDiff) {
            const dIdx = M.indexRevisionDiff(activeFnDiff);
            const fnDiff = dIdx.byFunctionId.get(fn.id);
            if (fnDiff && fnDiff.status !== 'unchanged') {
                const dm = M.DIFF_STATUS_META[fnDiff.status];
                const col = dark ? dm.colorDark : dm.colorLight;
                const card = mkEl('div', 'organism-diff-card');
                card.style.borderLeftColor = col;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', '⇄ vs ' + activeFnDiff.baseLabel));
                const b = mkEl('span', 'organism-mini-badge', dm.icon + ' ' + dm.label + (fnDiff.locDelta ? (' · ' + (fnDiff.locDelta > 0 ? '+' : '') + fnDiff.locDelta + 'L') : ''));
                b.style.borderColor = col;
                b.style.color = col;
                top.append(b);
                card.append(top);
                if (fnDiff.lineBefore) {
                    card.append(mkButton('Compare with Base Version (Line ' + fnDiff.lineBefore + ') ↗', function () {
                        openSource(fn.filePath, fnDiff.lineBefore, undefined, 'commit:' + activeFnDiff.baseRevision);
                    }, 'arch-link organism-diff-file-btn'));
                }
                inspectorBody.append(card);
            }
        }
    }

    /**
     * @param {any} ep
     * @param {string|null} snapId
     */
    function renderEntryPointInspector(ep, snapId) {
        if (!ep) return;
        const hero = mkEl('div', 'organism-hero-card');
        hero.append(mkEl('span', 'organism-kind-pill', '◎ Entry Point · ' + (ep.kind || 'entry')));
        hero.append(mkEl('h4', '', ep.name || 'Entry point'));
        hero.append(mkEl('div', 'arch-path', (ep.filePath || '') + (ep.line ? ':' + ep.line : '')));
        inspectorBody.append(hero);
        whyHere([M.fact(ep.name, ep)]);
        const row = mkEl('div', 'organism-action-row');
        row.append(exploreButton({ label: ep.name, fnId: ep.functionId, source: ep, moduleId: ep.moduleId }));
        if (ep.moduleId) {
            row.append(mkButton('⚡ Trace Signal', function () {
                stimulateTarget(ep.moduleId);
            }, 'arch-btn organism-primary-btn'));
        }
        row.append(mkButton('Open at Line ' + (ep.line || 1), function () {
            openSource(ep.filePath, ep.line || 1, undefined, snapId);
        }, 'arch-btn'));
        inspectorBody.append(row);
    }

    /**
     * Security Layer Overview Inspector (DEC-019):
     * Shows security posture, protected/partial/exposed external boundaries, and active controls grouped by category.
     * @param {any} sec
     * @param {string|null} snapId
     */
    function renderSecurityOverviewInspector(sec, snapId) {
        const dark = isDark();
        const controls = sec.controls || [];
        const assessments = sec.boundaryAssessments || [];
        const totalB = Math.max(1, assessments.length);
        const protPct = Math.round(((sec.protectedBoundaryCount || 0) / totalB) * 100);
        const partPct = Math.round(((sec.partialBoundaryCount || 0) / totalB) * 100);
        const expPct = Math.max(0, 100 - protPct - partPct);

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = (sec.exposedBoundaryCount || 0) > 0
            ? (dark ? '#ff4d6d' : '#c81d46')
            : (dark ? '#2ee89a' : '#0b8a57');
        const head = mkEl('div', 'organism-sel-head');
        head.append(mkEl('span', 'organism-kind-pill is-runtime-pill', '🛡 Security Architecture'));
        head.append(mkEl('span', 'organism-mini-badge', controls.length + ' controls'));
        hero.append(head);
        hero.append(mkEl('h4', '', 'Security & Trust Boundaries'));
        hero.append(mkEl('p', 'organism-hero-summary', sec.summary || 'Static inventory of security barriers protecting external access boundaries.'));

        if (assessments.length) {
            const bar = mkEl('div', 'organism-comp-bar');
            if ((sec.protectedBoundaryCount || 0) > 0) {
                const s1 = mkEl('div', 'organism-comp-seg');
                s1.style.width = Math.max(4, protPct) + '%';
                s1.style.background = dark ? '#2ee89a' : '#0b8a57';
                bar.append(s1);
            }
            if ((sec.partialBoundaryCount || 0) > 0) {
                const s2 = mkEl('div', 'organism-comp-seg');
                s2.style.width = Math.max(4, partPct) + '%';
                s2.style.background = dark ? '#f5b856' : '#b56d0b';
                bar.append(s2);
            }
            if ((sec.exposedBoundaryCount || 0) > 0) {
                const s3 = mkEl('div', 'organism-comp-seg');
                s3.style.width = Math.max(4, expPct) + '%';
                s3.style.background = dark ? '#ff4d6d' : '#c81d46';
                bar.append(s3);
            }
            hero.append(bar);
        }
        inspectorBody.append(hero);

        inspectorBody.append(kpiGrid([
            { label: 'Controls', value: String(controls.length), sub: (sec.guardedModuleIds || []).length + ' modules', color: dark ? '#38e8d8' : '#0b8f82' },
            { label: 'Protected', value: String(sec.protectedBoundaryCount || 0), sub: 'boundaries', color: dark ? '#2ee89a' : '#0b8a57' },
            { label: 'Partial', value: String(sec.partialBoundaryCount || 0), sub: 'needs layer', color: dark ? '#f5b856' : '#b56d0b' },
            { label: 'Exposed', value: String(sec.exposedBoundaryCount || 0), sub: 'no guard', color: dark ? '#ff4d6d' : '#c81d46' }
        ]));

        // 1. External Boundary Shields & Gaps (Exposed -> Partial -> Protected)
        if (assessments.length) {
            const secB = mkSection('Boundary Shields & Exposure Gaps', assessments.length, true);
            const list = mkEl('div', 'organism-card-list');
            const ctrlById = new Map();
            controls.forEach(function (c) { ctrlById.set(c.id, c); });
            assessments.forEach(function (a) {
                const stMeta = M.SECURITY_STATUS_META[a.status] || M.SECURITY_STATUS_META.partial;
                const col = dark ? stMeta.colorDark : stMeta.colorLight;
                const dirGlyph = a.direction === 'inbound' ? '↘ IN' : (a.direction === 'outbound' ? '↗ OUT' : '⇄ I/O');
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'securityBoundary', id: a.exchangeId, item: a }, { focusCamera: true });
                }, 'organism-io-card');
                btn.style.borderLeftColor = col;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', stMeta.icon + ' ' + a.peerName));
                const badge = mkEl('span', 'organism-mini-badge', stMeta.label + ' · ' + dirGlyph);
                badge.style.borderColor = col;
                badge.style.color = col;
                top.append(badge);
                btn.append(top);
                const guardNames = (a.controlIds || []).map(function (cid) {
                    const c = ctrlById.get(cid);
                    return c ? c.title : cid;
                });
                if (guardNames.length) {
                    btn.append(mkEl('div', 'organism-hit-sub', 'Guards: ' + guardNames.join(', ')));
                }
                if (a.gapSummary) {
                    btn.append(mkEl('div', 'organism-sec-gap-line', a.gapSummary));
                }
                list.append(btn);
            });
            secB.body.append(list);
            inspectorBody.append(secB.details);
        }

        // 2. Detected Security Controls grouped by engineering category
        if (controls.length) {
            const secC = mkSection('Detected Security Controls', controls.length, true);
            const list = mkEl('div', 'organism-card-list');
            controls.forEach(function (ctrl) {
                const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
                const col = dark ? cMeta.colorDark : cMeta.colorLight;
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = col;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', cMeta.icon + ' ' + ctrl.title));
                const b = mkEl('span', 'organism-mini-badge', cMeta.label);
                b.style.borderColor = col;
                b.style.color = col;
                top.append(b);
                btn.append(top);
                btn.append(mkEl('div', 'organism-hit-sub', 'Mitigates: ' + ctrl.threatMitigated));
                const foot = mkEl('div', 'organism-hit-sub',
                    (ctrl.moduleIds || []).length + ' modules · ' + (ctrl.evidence || []).length + ' code sites');
                btn.append(foot);
                list.append(btn);
            });
            secC.body.append(list);
            inspectorBody.append(secC.details);
        } else {
            inspectorBody.append(mkEl('p', 'arch-muted organism-tip',
                'No standard security guards (CSP, auth middleware, sanitization, path containment, or secret storage) were detected statically in production files.'));
        }
        void snapId;
    }

    /**
     * Boundary Security Shield Inspector (when clicking a 3D boundary shield gate or boundary card, DEC-019).
     * @param {any} assessment
     * @param {string|null} snapId
     */
    function renderSecurityBoundaryInspector(assessment, snapId) {
        if (!assessment || !visibleModel || !visibleIdx) return;
        const dark = isDark();
        const sec = visibleModel.anatomy && visibleModel.anatomy.security;
        const stMeta = M.SECURITY_STATUS_META[assessment.status] || M.SECURITY_STATUS_META.partial;
        const col = dark ? stMeta.colorDark : stMeta.colorLight;

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = col;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', stMeta.icon + ' Boundary Shield · ' + stMeta.label);
        pill.style.borderColor = col;
        pill.style.color = col;
        head.append(pill);
        hero.append(head);
        hero.append(mkEl('h4', '', assessment.peerName));
        if (assessment.gapSummary) {
            hero.append(mkEl('p', 'organism-sec-gap-line', assessment.gapSummary));
        } else {
            hero.append(mkEl('p', 'organism-hero-summary', 'Module-level hints only. Check the specific port for evidence in its handler.'));
        }
        inspectorBody.append(hero);

        const actions = mkEl('div', 'organism-action-row');
        actions.append(mkButton('⌖ Center Shield', function () {
            if (sceneApi && sceneApi.focusSecurityBoundary) sceneApi.focusSecurityBoundary(assessment.exchangeId);
        }, 'arch-btn organism-primary-btn'));
        const matchingEx = ((visibleModel.anatomy && visibleModel.anatomy.externalExchanges) || []).find(function (e) {
            return e.id === assessment.exchangeId;
        });
        if (matchingEx) {
            actions.append(mkButton('Inspect External I/O', function () {
                selectAndInspect({ kind: 'externalExchange', id: matchingEx.id, item: matchingEx }, { focusCamera: true });
            }, 'arch-btn'));
        }
        actions.append(mkButton('← All Security', function () {
            selection = null;
            setAtlasLayer('security');
        }, 'arch-btn'));
        inspectorBody.append(actions);

        const ctrlMap = new Map();
        ((sec && sec.controls) || []).forEach(function (c) { ctrlMap.set(c.id, c); });
        const activeControls = (assessment.controlIds || []).map(function (id) { return ctrlMap.get(id); }).filter(Boolean);

        if (activeControls.length) {
            const secCtrl = mkSection('Active Guards on This Boundary', activeControls.length, true);
            activeControls.forEach(function (ctrl) {
                const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
                const cCol = dark ? cMeta.colorDark : cMeta.colorLight;
                const card = mkEl('div', 'organism-evidence-card');
                card.style.borderLeft = '3px solid ' + cCol;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkButton(cMeta.icon + ' ' + ctrl.title, function () {
                    selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
                }, 'arch-link organism-file-name'));
                top.append(mkEl('span', 'organism-mini-badge', cMeta.label));
                card.append(top, mkEl('div', 'organism-hit-sub', 'Blocks: ' + ctrl.threatMitigated));
                const firstEv = ctrl.evidence && ctrl.evidence[0];
                if (firstEv) {
                    card.append(mkButton(firstEv.filePath + ':' + (firstEv.line || 1), function () {
                        openSource(firstEv.filePath, firstEv.line || 1, undefined, snapId);
                    }, 'arch-link organism-evidence-link'));
                }
                secCtrl.body.append(card);
            });
            inspectorBody.append(secCtrl.details);
        }

        const connectedIds = assessment.connectedModuleIds || [];
        if (connectedIds.length) {
            const secM = mkSection('Connected Modules at Boundary', connectedIds.length, true);
            const list = mkEl('div', 'organism-card-list');
            connectedIds.forEach(function (mid) {
                const mod = visibleIdx.modulesById.get(mid);
                if (!mod) return;
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.append(mkEl('span', 'organism-hit-title', mod.name), mkEl('div', 'organism-hit-sub', mod.modulePath || mod.id));
                list.append(btn);
            });
            secM.body.append(list);
            inspectorBody.append(secM.details);
        }
    }

    /**
     * Individual Security Control Inspector with threat mitigated, owning modules, covered boundaries,
     * and clickable source code evidence lines (DEC-019).
     * @param {any} ctrl
     * @param {string|null} snapId
     */
    function renderSecurityControlInspector(ctrl, snapId) {
        if (!ctrl || !visibleModel || !visibleIdx) return;
        const dark = isDark();
        const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
        const col = dark ? cMeta.colorDark : cMeta.colorLight;

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = col;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', cMeta.icon + ' ' + cMeta.label);
        pill.style.borderColor = col;
        pill.style.color = col;
        head.append(pill);
        hero.append(head);
        hero.append(mkEl('h4', '', ctrl.title));
        hero.append(mkEl('p', 'organism-hero-summary', ctrl.summary || ''));
        inspectorBody.append(hero);
        whyHere(M.edgeFacts(ctrl, visibleIdx));

        const threatBox = mkEl('div', 'organism-format-box');
        threatBox.style.borderColor = col;
        threatBox.append(mkEl('span', 'organism-format-label', 'Threat Mitigated'));
        threatBox.append(mkEl('div', 'organism-format-value', ctrl.threatMitigated || 'External access protection'));
        inspectorBody.append(threatBox);

        const actions = mkEl('div', 'organism-action-row');
        actions.append(mkButton('← Security Overview', function () {
            selection = null;
            setAtlasLayer('security');
        }, 'arch-btn'));
        inspectorBody.append(actions);

        const modIds = ctrl.moduleIds || [];
        if (modIds.length) {
            const secM = mkSection('Enforcing Modules', modIds.length, true);
            const list = mkEl('div', 'organism-card-list');
            modIds.forEach(function (mid) {
                const mod = visibleIdx.modulesById.get(mid);
                if (!mod) return;
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = col;
                btn.append(mkEl('span', 'organism-hit-title', mod.name), mkEl('div', 'organism-hit-sub', mod.modulePath || mod.id));
                list.append(btn);
            });
            secM.body.append(list);
            inspectorBody.append(secM.details);
        }

        const evidence = ctrl.evidence || [];
        if (evidence.length) {
            const secE = mkSection('Source Code Evidence', evidence.length, true);
            evidence.forEach(function (ev) {
                const card = mkEl('div', 'organism-evidence-card');
                card.append(mkButton((ev.filePath || '') + ':' + (ev.line || 1), function () {
                    openSource(ev.filePath, ev.line || 1, undefined, snapId);
                }, 'arch-link organism-evidence-link'));
                if (ev.snippet) card.append(mkEl('code', 'organism-snippet', ev.snippet));
                secE.body.append(card);
            });
            inspectorBody.append(secE.details);
        }
    }

    /**
     * Interactive Foundation Backbone (Spine) Inspector (DEC-018).
     * Explains what the structural backbone represents and lists every anchored Foundation module & dependent consumer.
     */
    function renderBackboneInspector() {
        if (!visibleModel || !visibleIdx) return;
        const dark = isDark();
        systemRows('Foundation · definitions and uses', participation().rows.filter(row => row.layer === 'foundation'));
        const pal = M.systemPalette('skeletal', dark);
        const organsMap = (visibleModel.anatomy && visibleModel.anatomy.organs) || {};
        const mods = visibleModel.modules || [];
        const vessels = visibleModel.moduleVessels || [];

        const foundationMods = mods.filter(function (m) {
            return organsMap[m.id] && organsMap[m.id].system === 'skeletal';
        }).sort(function (a, b) {
            return (b.loc || 0) - (a.loc || 0);
        });
        const foundationIds = new Set(foundationMods.map(function (m) { return m.id; }));

        /** @type {Map<string, number>} */
        const consumerHits = new Map();
        /** @type {Map<string, number>} */
        const foundationInCount = new Map();
        vessels.forEach(function (v) {
            if (foundationIds.has(v.targetModuleId) && !foundationIds.has(v.sourceModuleId)) {
                consumerHits.set(v.sourceModuleId, (consumerHits.get(v.sourceModuleId) || 0) + (v.distinctLineCount || 1));
                foundationInCount.set(v.targetModuleId, (foundationInCount.get(v.targetModuleId) || 0) + 1);
            }
        });

        const sharedFiles = foundationMods.reduce(function (a, m) { return a + (m.fileCount || 0); }, 0);
        const sharedLoc = foundationMods.reduce(function (a, m) { return a + (m.loc || 0); }, 0);

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = pal.membrane;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', '❖ Structural Axis · Foundation Layer');
        pill.style.borderColor = pal.membrane;
        pill.style.color = pal.membrane;
        head.append(pill);
        hero.append(head);
        hero.append(mkEl('h4', '', 'Foundation Backbone'));
        hero.append(mkEl('p', 'organism-hero-summary',
            'The central structural axis anchoring your shared Foundation layer (core types, contracts, primitives, and shared utilities) that the rest of the application depends on. Connective ribs tether each Foundation module directly to this backbone.'));
        inspectorBody.append(hero);

        const isFoundLayer = soloLayerId() === 'foundation';
        const isIsoBackbone = Boolean(neighborFocus && neighborFocus.kind === 'backbone');
        const actions = mkEl('div', 'organism-action-row');
        actions.append(mkButton(isFoundLayer ? '❖ Show All Layers' : '❖ Filter Foundation', function () {
            setAtlasLayer(isFoundLayer ? 'all' : 'foundation');
        }, 'arch-btn organism-primary-btn' + (isFoundLayer ? ' on' : '')));
        actions.append(mkButton(isIsoBackbone ? '◎ Show All' : '◎ Isolate Dependents', function () {
            setNeighborFocus(isIsoBackbone ? null : { kind: 'backbone', id: 'backbone:spine' });
        }, 'arch-btn' + (isIsoBackbone ? ' on' : '')));
        actions.append(mkButton(showBackbone ? 'Hide Backbone' : 'Show Backbone', function () {
            setShowBackbone(!showBackbone);
        }, 'arch-btn'));
        inspectorBody.append(actions);

        inspectorBody.append(kpiGrid([
            { label: 'Foundation', value: String(foundationMods.length), sub: 'anchored mods', color: pal.membrane },
            { label: 'Consumers', value: String(consumerHits.size), sub: 'relying mods', color: dark ? '#38e8d8' : '#0c988b' },
            { label: 'Files', value: M.formatCompactNumber(sharedFiles), sub: 'shared core', color: dark ? '#8b7cff' : '#5a48d6' },
            { label: 'Lines', value: M.formatCompactNumber(sharedLoc), sub: 'LOC', color: dark ? '#f5a623' : '#c27a08' }
        ]));

        if (foundationMods.length) {
            const sec = mkSection('Anchored Foundation Modules', foundationMods.length, true);
            const list = mkEl('div', 'organism-card-list');
            foundationMods.forEach(function (mod) {
                const oa = organsMap[mod.id];
                const depsCount = foundationInCount.get(mod.id) || 0;
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = pal.membrane;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', mod.name));
                top.append(mkEl('span', 'organism-mini-badge', depsCount + (depsCount === 1 ? ' dependent' : ' dependents')));
                btn.append(top, mkEl('div', 'organism-hit-sub',
                    (oa && oa.organRole ? oa.organRole + ' · ' : '') + M.formatCompactNumber(mod.loc) + ' LOC · ' + (mod.fileCount || 0) + ' files'));
                list.append(btn);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        } else {
            inspectorBody.append(mkEl('p', 'arch-muted organism-tip',
                'No dedicated Foundation modules were detected yet — this axis acts as the central spatial frame of the 3D layout. You can hide it anytime with "Hide Backbone".'));
        }

        if (consumerHits.size) {
            const topConsumers = Array.from(consumerHits.entries()).sort(function (a, b) { return b[1] - a[1]; }).slice(0, 12);
            const sec = mkSection('Modules Depending on Backbone', consumerHits.size, true);
            const list = mkEl('div', 'organism-card-list');
            topConsumers.forEach(function (pair) {
                const mod = visibleIdx.modulesById.get(pair[0]);
                if (!mod) return;
                const oa = organsMap[mod.id];
                const mPal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const btn = mkButton('', function () {
                    selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = mPal.membrane;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', mod.name));
                top.append(mkEl('span', 'organism-mini-badge', pair[1] + ' refs'));
                btn.append(top, mkEl('div', 'organism-hit-sub', mPal.label + (oa && oa.organRole ? ' · ' + oa.organRole : '')));
                list.append(btn);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }
    }

    /**
     * Rich Communication Channel / Static Import Inspector with live flowing elements list & 3D streaming status (DEC-018).
     * @param {any} vessel
     * @param {'vessel'|'fileDependency'} kind
     * @param {string|null} snapId
     */
    function renderVesselInspector(vessel, kind, snapId) {
        if (!vessel || !visibleIdx) return;
        const dark = isDark();
        const isInf = vessel.confidence === 'inferred';
        const ch = kind === 'vessel' ? M.resolveVesselChannel(vessel, visibleModel) : null;
        const chInfo = kind === 'vessel' ? M.classifyChannelInfo(vessel, ch, dark) : null;
        const ps = chInfo ? chInfo.style : null;

        const pills = mkEl('div', 'organism-pill-row');
        if (chInfo && ps) {
            const pBadge = mkEl('span', 'organism-kind-pill' + (chInfo.isStaticImport ? ' is-inferred' : ''),
                ps.symbol + ' ' + chInfo.badgeLabel);
            pBadge.style.borderColor = ps.color;
            pBadge.style.color = ps.color;
            pills.append(pBadge);

            const typePill = mkEl('span', 'organism-kind-pill' + (chInfo.isStaticImport ? ' is-static-pill' : ' is-runtime-pill'),
                chInfo.isStaticImport ? 'Compile-Time Only' : (chInfo.channelKind === 'runtimeCall' ? '⚡ Runtime Call' : '⚡ Runtime Channel'));
            pills.append(typePill);
        } else {
            pills.append(mkEl('span', 'organism-kind-pill ' + (isInf ? 'is-inferred' : 'is-confirmed'),
                isInf ? 'Inferred ref' : 'Confirmed import'));
        }
        if (ch && ch.isBidirectional) {
            pills.append(mkEl('span', 'organism-kind-pill', '⇄ Bidirectional'));
        }
        inspectorBody.append(pills);
        whyHere(M.edgeFacts(vessel, visibleIdx, chInfo?.elements));

        if (kind === 'vessel' && chInfo) {
            const src = visibleIdx.modulesById.get(vessel.sourceModuleId);
            const dst = visibleIdx.modulesById.get(vessel.targetModuleId);

            // Live Channel Status Banner: Runtime Streaming vs Static Compile-Time Import
            const banner = mkEl('div', 'organism-channel-banner ' + (chInfo.isStaticImport ? 'is-static' : 'is-runtime'));
            if (ps) banner.style.borderLeftColor = ps.color;
            if (chInfo.isStaticImport) {
                banner.append(mkEl('div', 'organism-channel-banner-title', '╌ Static Import (Compile-Time Dependency)'));
                banner.append(mkEl('div', 'organism-hit-sub', 'Compile-time module or type import — no live runtime calls or network traffic detected on this edge.'));
            } else {
                const rtCount = chInfo.elements.filter(function (e) { return e.kind !== 'import' && e.kind !== 'typeRef'; }).length || chInfo.elements.length || 1;
                banner.append(mkEl('div', 'organism-channel-banner-title', '● Live Traffic Active · ' + rtCount + (rtCount === 1 ? ' element flying in 3D' : ' elements flying in 3D')));
                banner.append(mkEl('div', 'organism-hit-sub', chInfo.kindLabel + ' — animated packets with element labels are streaming along this conduit in the 3D scene.'));
            }
            inspectorBody.append(banner);

            // Visual clickable endpoint bridge card
            const flowBox = mkEl('div', 'organism-endpoint-flow');
            if (ps) flowBox.style.borderColor = ps.color;
            const srcBtn = mkButton(src ? src.name : vessel.sourceModuleId, function () {
                if (src) selectAndInspect({ kind: 'module', id: src.id, item: src }, { focusCamera: true });
            }, 'organism-endpoint-btn', 'Inspect source module');
            const midArrow = mkEl('span', 'organism-endpoint-arrow', (ch && ch.isBidirectional) ? '⇄' : '→');
            if (ps) midArrow.style.color = ps.color;
            const dstBtn = mkButton(dst ? dst.name : vessel.targetModuleId, function () {
                if (dst) selectAndInspect({ kind: 'module', id: dst.id, item: dst }, { focusCamera: true });
            }, 'organism-endpoint-btn', 'Inspect target module');
            flowBox.append(srcBtn, midArrow, dstBtn);
            inspectorBody.append(flowBox);

            const lineCount = vessel.distinctLineCount || (vessel.evidence || []).length;
            inspectorBody.append(kpiGrid([
                { label: 'Channel', value: chInfo.badgeLabel, sub: ps ? ps.anatomyName : '', color: ps ? ps.color : undefined },
                { label: chInfo.isStaticImport ? 'Imports' : 'Elements', value: String(chInfo.elements.length || lineCount), sub: lineCount + ' lines', color: dark ? '#38e8d8' : '#0c988b' }
            ]));

            const isIsoVessel = Boolean(neighborFocus && neighborFocus.kind === 'vessel' && neighborFocus.id === vessel.id);
            const actions = mkEl('div', 'organism-action-row');
            actions.append(mkButton('⌖ Center Channel', function () {
                if (sceneApi && sceneApi.focusVessel) sceneApi.focusVessel(vessel.id);
            }, 'arch-btn'));
            actions.append(mkButton(isIsoVessel ? '◎ Show All' : '◎ Isolate Channel', function () {
                setNeighborFocus(isIsoVessel ? null : { kind: 'vessel', id: vessel.id });
            }, 'arch-btn' + (isIsoVessel ? ' on' : '')));
            if (!chInfo.isStaticImport && src) {
                actions.append(mkButton('⚡ Trace Downstream', function () {
                    stimulateTarget(src.id);
                }, 'arch-btn organism-primary-btn'));
            }
            inspectorBody.append(actions);

            // Dedicated Section: Concrete Elements Flowing Across This Channel (DEC-018)
            if (chInfo.elements.length) {
                const elemTitle = chInfo.isStaticImport ? 'Imported Symbols & Modules' : 'Elements Flowing Across Channel';
                const elemSec = mkSection(elemTitle, chInfo.elements.length, true);
                const elemList = mkEl('div', 'organism-card-list');
                /** @type {Record<string, string>} */
                const kindBadges = {
                    call: 'CALL', http: 'HTTP', grpc: 'gRPC', bridge: 'BRIDGE',
                    ipc: 'IPC', sql: 'SQL', event: 'EVENT', typeRef: 'TYPE', import: 'IMPORT'
                };
                chInfo.elements.forEach(function (el) {
                    const card = mkEl('div', 'organism-flow-elem-card');
                    if (ps) card.style.borderLeftColor = ps.color;
                    const top = mkEl('div', 'organism-hit-top');
                    const nameBtn = mkButton(el.name, function () {
                        openSource(el.sourceFilePath, el.line || 1, undefined, snapId);
                    }, 'arch-link organism-flow-elem-name', 'Open exact call/reference line in editor');
                    const kTag = mkEl('span', 'organism-mini-badge is-elem-' + (el.kind || 'call'), kindBadges[el.kind] || String(el.kind || 'REF').toUpperCase());
                    top.append(nameBtn, kTag);
                    const srcBase = (el.sourceFilePath || '').split('/').pop() || el.sourceFilePath;
                    const dstBase = (el.targetFilePath || '').split('/').pop() || el.targetFilePath;
                    const routeSub = mkEl('div', 'organism-hit-sub', srcBase + ':' + (el.line || 1) + (dstBase ? (' → ' + dstBase) : ''));
                    card.append(top, routeSub);
                    if (el.snippet && el.snippet !== el.name) {
                        card.append(mkEl('code', 'organism-snippet', el.snippet));
                    }
                    elemList.append(card);
                });
                elemSec.body.append(elemList);
                inspectorBody.append(elemSec.details);
            }

            if (ch && ch.physiologicalSystem) {
                inspectorBody.append(factRow('Layer', M.systemPalette(ch.physiologicalSystem, dark).label));
            }
            if (ch && ch.payloadLabel) inspectorBody.append(factRow('Summary', ch.payloadLabel));
            if (ch && ch.detectedProtocols && ch.detectedProtocols.length > 1) {
                inspectorBody.append(factRow('All protocols', ch.detectedProtocols.map(function (p) {
                    return M.protocolStyle(p, dark).label;
                }).join(', ')));
            }
        } else {
            const srcF = visibleIdx.filesById.get(vessel.sourceFileId);
            const dstF = visibleIdx.filesById.get(vessel.targetFileId);
            const flowBox = mkEl('div', 'organism-endpoint-flow');
            flowBox.append(
                mkButton(srcF ? srcF.name : vessel.sourceFileId, function () {
                    if (srcF) selectAndInspect({ kind: 'file', id: srcF.id, item: srcF }, { focusCamera: true });
                }, 'organism-endpoint-btn'),
                mkEl('span', 'organism-endpoint-arrow', '→'),
                mkButton(dstF ? dstF.name : vessel.targetFileId, function () {
                    if (dstF) selectAndInspect({ kind: 'file', id: dstF.id, item: dstF }, { focusCamera: true });
                }, 'organism-endpoint-btn')
            );
            inspectorBody.append(flowBox);
        }

        appendChannelSecurityAndInterfaces(vessel, kind, snapId);
        const evidence = vessel.evidence || [];
        const sec = mkSection('Raw Evidence Lines', evidence.length, kind !== 'vessel');
        if (!evidence.length) {
            sec.body.append(mkEl('p', 'arch-muted', 'No source lines attached.'));
        } else {
            evidence.forEach(function (ev) {
                const card = mkEl('div', 'organism-evidence-card');
                const locBtn = mkButton((ev.sourceFilePath || '') + ':' + (ev.line || 1) + ' → ' + (ev.targetFilePath || ''), function () {
                    openSource(ev.sourceFilePath, ev.line || 1, undefined, snapId);
                }, 'arch-link organism-evidence-link');
                card.append(locBtn);
                if (ev.snippet) {
                    card.append(mkEl('code', 'organism-snippet', ev.snippet));
                }
                sec.body.append(card);
            });
        }
        inspectorBody.append(sec.details);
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
        const recording = st.comparison ? (side === 'B' ? st.comparison.recordingB : st.comparison.recordingA) : st.activeRecording;
        if (visibleModel?.anatomy && span.attributes?.['markview.guard.rule']) {
            const index = participation();
            for (const [id, spans] of M.guardHits(index, recording, snapId)) {
                if (spans.some(hit => hit.spanKey === span.spanKey)) inspectorBody.append(siteRow(index.byId.get(id)));
            }
        }
        const boundary = M.recordedBoundaries(stateForSide(side).model, recording).get(span.spanKey);
        if (boundary) {
            callBoundary.hidden = false;
            callBoundary.textContent = boundary;
            inspectorBody.append(factRow('Boundary', boundary));
        }
        const sideLabel = side === 'A' ? 'Run A · ' : (side === 'B' ? 'Run B · ' : '');
        inspectorBody.append(mkEl('span', 'organism-kind-pill' + (span.statusCode === 'error' ? ' is-error' : ''),
            sideLabel + (span.statusCode === 'error' ? 'Recorded Error Span' : span.isWaitingInterval ? 'Waiting Interval' : 'Recorded Span')));
        inspectorBody.append(mkEl('h4', '', span.name || span.spanKey || 'Span'));
        inspectorBody.append(factRow('Occurrence', span.spanKey));
        if (span.parentSpanId) inspectorBody.append(factRow('↳ Parent', span.traceId + ':' + span.parentSpanId));
        whyHere(M.observation(span, visibleIdx));
        if (span.serviceName) inspectorBody.append(factRow('Service', span.serviceName));
        if (span.stepKey) inspectorBody.append(factRow('Step key', span.stepKey));
        if (span.attemptNumber) inspectorBody.append(factRow('Attempt #', String(span.attemptNumber)));
        inspectorBody.append(factRow('Timing', M.formatMs(span.startOffsetMs) + ' → ' + M.formatMs(span.endOffsetMs) + ' (' + M.formatMs(span.durationMs) + ')'));
        inspectorBody.append(factRow('Span status', span.statusCode || 'Unknown'));
        if (span.isWaitingInterval) inspectorBody.append(factRow('Wait kind', span.waitKind || 'recorded wait'));
        if (span.isRetryAttempt) inspectorBody.append(factRow('Retry of', span.retryOfSpanKey || 'explicitly linked'));
        if (span.statusCode === 'error') inspectorBody.append(factRow('Error', span.statusMessage || 'error'));
        inspectorBody.append(factRow('Mapping status', target.mapped ? ('Mapped (' + target.precision + ' via ' + target.source + ')') : 'Observed (unmapped — no unique target)'));
        const pair = matchingSpanPair(st.comparison, span.spanKey, side);
        if (pair) {
            const other = side === 'B' ? 'A' : 'B';
            inspectorBody.append(mkButton('Inspect paired step in Run ' + other,
                () => chooseRecordedOccurrence(pair['spanKey' + other], other), 'arch-btn'),
            factRow('Elapsed difference (B − A)', 'start ' + recordedTime(pair.startDeltaMs) +
                ' · duration ' + recordedTime(pair.durationDeltaMs)));
        }

        if (target.mapped) inspectorBody.append(exploreButton({ label: target.label, fnId: target.functionId,
            source: target.filePath ? { filePath: target.filePath, line: target.line || 1 } : null,
            moduleId: target.moduleId, precision: target.precision }));
        if (target.filePath) {
            inspectorBody.append(mkEl('div', 'arch-path', target.filePath + (target.line ? ':' + target.line : '')));
            inspectorBody.append(mkButton('Open Snapshot Source', function () {
                openSource(target.filePath, target.line || 1, undefined, snapId);
            }, 'arch-btn organism-primary-btn'));
        } else if (target.moduleId && visibleIdx && visibleIdx.modulesById.has(target.moduleId)) {
            const mod = visibleIdx.modulesById.get(target.moduleId);
            inspectorBody.append(mkButton('Inspect Module: ' + mod.name, function () {
                selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
            }, 'arch-btn'));
        }

        const evs = span.events || [];
        if (evs.length) {
            inspectorBody.append(mkEl('h5', '', 'Recorded Events (' + evs.length + ')'));
            evs.forEach(function (ev, i) {
                const line = ev.kind === 'messageSend' || ev.kind === 'messageReceive' ?
                    mkButton('', () => chooseRecordedOccurrence(ev.occurrenceId || span.spanKey + ':event:' + i, side),
                        'arch-btn organism-event-row') : mkEl('div', 'organism-event-row');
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
        if (div.run) inspectorBody.append(factRow('Run', div.run === 'both' ? 'A and B' : div.run));
        if (div.stepKey) inspectorBody.append(factRow('Step key', div.stepKey));
        if (div.attemptNumber) inspectorBody.append(factRow('Attempt #', String(div.attemptNumber)));

        const res = div.resolution;
        if (res && res.filePath) {
            inspectorBody.append(mkEl('div', 'arch-path', res.filePath + (res.line ? ':' + res.line : '')));
            inspectorBody.append(mkButton('Open Snapshot Source at Line ' + (res.line || 1), function () {
                openSource(res.filePath, res.line || 1, undefined, cmpSnap);
            }, 'arch-btn organism-primary-btn'));
        }

        for (const { side, id, event } of M.divergenceOccurrences(div)) {
            inspectorBody.append(mkButton('Inspect Run ' + side + (event ? ' Crossing' : ' Span'),
                () => chooseRecordedOccurrence(id, side), 'arch-link'));
        }
    }

    function renderUnpairedOccurrences(cmp) {
        inspectorBody.append(mkEl('h4', '', 'Unpaired occurrences'));
        const reasons = { missingFields: 'Missing step key or attempt', ambiguousKey: 'Ambiguous step key and attempt',
            noCounterpart: 'No counterpart with this key and attempt' };
        for (const side of ['A', 'B']) {
            const items = cmp['onlyIn' + side] || [];
            const events = M.unpairedMessageEvents(cmp, side);
            const section = mkSection('Run ' + side + ' · ' + cmp['recording' + side].name, items.length + events.length, true);
            for (const item of items) {
                const label = item.name + (item.attemptNumber ? ' · attempt ' + item.attemptNumber : '');
                const button = mkButton(label, () => chooseRecordedOccurrence(item.spanKey, side), 'arch-btn');
                button.dataset.unpairedSpan = item.spanKey;
                section.body.append(button, factRow(reasons[item.reason], recordedTime(item.startOffsetMs) +
                    ' · ' + recordedTime(item.durationMs) + ' duration · ' + item.statusCode));
            }
            for (const event of events) {
                const button = mkButton(event.label, () => chooseRecordedOccurrence(event.id, side), 'arch-btn');
                button.dataset.unpairedEvent = event.id;
                section.body.append(button, factRow(event.reason, recordedTime(event.offsetMs)));
            }
            inspectorBody.append(section.details);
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

        const payloadRules = mappings.payloadMappings || [];
        inspectorBody.append(mkEl('h5', '', 'Message fields (' + payloadRules.length + ')'),
            mkEl('p', 'arch-muted organism-mapping-note', 'Edit payloadMappings in .dde/organism/trace-mappings.json and reopen the recording. Source mappings stay fixed.'));
        for (const rule of payloadRules) inspectorBody.append(factRow(rule.field,
            [rule.snapshotId, rule.service, rule.operation, rule.direction, rule.destination,
                (rule.scope || 'event') + '.' + rule.attribute].filter(Boolean).join(' · ')));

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
     * Full Revision / Branch / PR Diff Overview Inspector (DEC-020).
     * @param {any} diff
     * @param {string|null} snapId
     */
    function renderRevisionDiffInspector(diff, snapId) {
        if (!diff) return;
        const dark = isDark();
        const diffIdx = M.indexRevisionDiff(diff);
        const colAdd = dark ? M.DIFF_STATUS_META.added.colorDark : M.DIFF_STATUS_META.added.colorLight;
        const colMod = dark ? M.DIFF_STATUS_META.modified.colorDark : M.DIFF_STATUS_META.modified.colorLight;
        const colRem = dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight;

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = colMod;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', '⇄ Revision Comparison');
        pill.style.borderColor = colMod;
        pill.style.color = colMod;
        head.append(pill, mkEl('span', 'organism-mini-badge', diff.includeTestsAndDocs ? 'All files' : 'Production'));
        hero.append(head);
        hero.append(mkEl('h4', '', diff.baseLabel + ' → ' + diff.targetLabel));
        hero.append(mkEl('p', 'organism-hero-summary', diff.summary || 'Comparing architectural changes between revisions.'));

        const actRow = mkEl('div', 'organism-action-row');
        actRow.append(mkButton(diffChangedOnly ? '◉ Changes Only' : '◯ Changes Only', function () {
            diffChangedOnlyBtn.click();
        }, 'arch-btn' + (diffChangedOnly ? ' on' : ''), 'Show ONLY added (green), modified (yellow), and removed (red) changes'));
        actRow.append(mkButton('✕ Exit Compare', function () {
            exitDiffBtn.click();
        }, 'arch-btn', 'Return to single-version view'));
        hero.append(actRow);
        inspectorBody.append(hero);

        const locTxt = diff.locDelta > 0 ? ('+' + M.formatCompactNumber(diff.locDelta)) : M.formatCompactNumber(diff.locDelta || 0);
        inspectorBody.append(kpiGrid([
            { label: 'Added', value: '+' + (diff.addedModuleCount || 0), sub: (diff.addedFileCount || 0) + ' files', color: colAdd },
            { label: 'Modified', value: '~' + (diff.modifiedModuleCount || 0), sub: (diff.modifiedFileCount || 0) + ' files', color: colMod },
            { label: 'Removed', value: '−' + (diff.removedModuleCount || 0), sub: (diff.removedFileCount || 0) + ' files', color: colRem },
            { label: 'Net LOC', value: locTxt, sub: (diff.unchangedModuleCount || 0) + ' unchanged', color: diff.locDelta >= 0 ? colAdd : colRem }
        ]));

        // Security Posture Changes
        const secDiff = diff.security;
        if (secDiff && ((secDiff.addedControlTitles || []).length || (secDiff.removedControlTitles || []).length ||
            (secDiff.newlyExposedBoundaries || []).length || (secDiff.newlyProtectedBoundaries || []).length)) {
            const sSec = mkSection('🛡 Security Changes', secDiff.summary, true);
            const sList = mkEl('div', 'organism-card-list');
            (secDiff.newlyExposedBoundaries || []).forEach(function (name) {
                const row = mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = colRem;
                row.append(mkEl('div', 'organism-hit-title', '⚠ Newly Exposed Boundary: ' + name));
                sList.append(row);
            });
            (secDiff.newlyProtectedBoundaries || []).forEach(function (name) {
                const row = mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = colAdd;
                row.append(mkEl('div', 'organism-hit-title', '🛡 Newly Protected: ' + name));
                sList.append(row);
            });
            (secDiff.addedControlTitles || []).forEach(function (t) {
                const row = mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = colAdd;
                row.append(mkEl('div', 'organism-hit-title', '+ Guard Added: ' + t));
                sList.append(row);
            });
            (secDiff.removedControlTitles || []).forEach(function (t) {
                const row = mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = colRem;
                row.append(mkEl('div', 'organism-hit-title', '− Guard Removed: ' + t));
                sList.append(row);
            });
            sSec.body.append(sList);
            inspectorBody.append(sSec.details);
        }

        /**
         * @param {string} title
         * @param {any[]} items
         * @param {'added'|'modified'|'removed'} kind
         */
        function appendModuleDiffSection(title, items, kind) {
            if (!items.length) return;
            const dm = M.DIFF_STATUS_META[kind];
            const col = dark ? dm.colorDark : dm.colorLight;
            const sec = mkSection(title, items.length, true);
            const list = mkEl('div', 'organism-card-list');
            items.forEach(function (m) {
                const card = mkEl('div', 'organism-conn-card');
                card.style.borderLeftColor = col;
                const top = mkEl('div', 'organism-hit-top');
                const titleBtn = mkButton(dm.icon + ' ' + m.name, function () {
                    if (kind === 'removed') {
                        selectAndInspect({ kind: 'removedModule', id: m.moduleId, item: m }, { focusCamera: false });
                        if (sceneApi && typeof sceneApi.focusRemovedModule === 'function') {
                            sceneApi.focusRemovedModule(m.moduleId);
                        }
                    } else if (visibleIdx && visibleIdx.modulesById.has(m.moduleId)) {
                        const modObj = visibleIdx.modulesById.get(m.moduleId);
                        selectAndInspect({ kind: 'module', id: modObj.id, item: modObj }, { focusCamera: true });
                    }
                }, 'organism-conn-peer');
                const rightBox = mkEl('div', 'organism-inline-tools');
                const dTxt = m.locDelta > 0 ? ('+' + m.locDelta + 'L') : (m.locDelta + 'L');
                const badge = mkEl('span', 'organism-mini-badge', dTxt);
                badge.style.borderColor = col;
                badge.style.color = col;
                rightBox.append(badge);
                if (kind !== 'removed' && visibleIdx && visibleIdx.modulesById.has(m.moduleId)) {
                    rightBox.append(mkButton('◎ Inside', function () {
                        enterDrillLevel('module', { moduleId: m.moduleId });
                    }, 'arch-btn organism-btn-xs', 'Dive inside this changed module to see added/modified/removed files'));
                }
                top.append(titleBtn, rightBox);
                const subParts = [m.modulePath];
                if ((m.addedFiles || []).length) subParts.push('+' + m.addedFiles.length + 'f');
                if ((m.modifiedFiles || []).length) subParts.push('~' + m.modifiedFiles.length + 'f');
                if ((m.removedFiles || []).length) subParts.push('−' + m.removedFiles.length + 'f');
                card.append(top, mkEl('div', 'organism-hit-sub', subParts.join(' · ')));
                list.append(card);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }

        appendModuleDiffSection('Added Modules', diffIdx.addedModules, 'added');
        appendModuleDiffSection('Modified Modules', diffIdx.modifiedModules, 'modified');
        appendModuleDiffSection('Removed Modules', diffIdx.removedModules, 'removed');

        // Channel Changes
        const chDiffs = diffIdx.changedChannels || [];
        if (chDiffs.length) {
            const cSec = mkSection('Channel Changes', chDiffs.length, chDiffs.length <= 12);
            const cList = mkEl('div', 'organism-card-list');
            chDiffs.slice(0, 30).forEach(function (ch) {
                const dm = M.DIFF_STATUS_META[ch.status] || M.DIFF_STATUS_META.modified;
                const col = dark ? dm.colorDark : dm.colorLight;
                const row = mkButton('', function () {
                    const vessel = (visibleModel && visibleModel.moduleVessels || []).find(function (v) { return v.id === ch.vesselId; });
                    if (vessel) selectAndInspect({ kind: 'vessel', id: vessel.id, item: vessel }, { focusCamera: true });
                }, 'organism-hotspot-row');
                row.style.borderLeftColor = col;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', dm.icon + ' ' + ch.sourceName + ' → ' + ch.targetName));
                const b = mkEl('span', 'organism-mini-badge', dm.label);
                b.style.borderColor = col;
                b.style.color = col;
                top.append(b);
                const protoAfter = ch.protocolAfter ? M.protocolStyle(ch.protocolAfter, dark).label : '';
                const protoBefore = ch.protocolBefore ? M.protocolStyle(ch.protocolBefore, dark).label : '';
                const protoTxt = ch.status === 'modified' && protoBefore && protoAfter && protoBefore !== protoAfter
                    ? (protoBefore + ' → ' + protoAfter)
                    : (protoAfter || protoBefore || 'channel');
                row.append(top, mkEl('div', 'organism-hit-sub', protoTxt));
                cList.append(row);
            });
            cSec.body.append(cList);
            inspectorBody.append(cSec.details);
        }

        // External I/O Changes
        const exDiffs = diffIdx.changedExchanges || [];
        if (exDiffs.length) {
            const eSec = mkSection('External I/O Changes', exDiffs.length, true);
            const eList = mkEl('div', 'organism-card-list');
            exDiffs.forEach(function (ex) {
                const dm = M.DIFF_STATUS_META[ex.status] || M.DIFF_STATUS_META.modified;
                const col = dark ? dm.colorDark : dm.colorLight;
                const row = mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = col;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkEl('span', 'organism-hit-title', dm.icon + ' ' + ex.peerName));
                top.append(mkEl('span', 'organism-mini-badge', dm.label));
                row.append(top, mkEl('div', 'organism-hit-sub', (ex.direction || '') + (ex.dataFormat ? (' · ' + ex.dataFormat) : '')));
                eList.append(row);
            });
            eSec.body.append(eList);
            inspectorBody.append(eSec.details);
        }

        if (!diffIdx.addedModules.length && !diffIdx.modifiedModules.length && !diffIdx.removedModules.length && !chDiffs.length) {
            inspectorBody.append(mkEl('p', 'arch-muted organism-tip',
                'No production architectural differences between ' + diff.baseLabel + ' and ' + diff.targetLabel +
                (diff.includeTestsAndDocs ? '.' : '. Toggle Tests / Docs in the toolbar if you also want to compare test or documentation changes.')));
        }
        void snapId;
    }

    /**
     * Inspector for a removed crimson-ghost module during Revision Diff (DEC-020).
     * @param {any} modDiff
     * @param {any} diff
     */
    function renderRemovedModuleInspector(modDiff, diff) {
        if (!modDiff) return;
        const dark = isDark();
        const colRem = dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight;
        const baseSnapId = diff && diff.baseRevision ? ('commit:' + diff.baseRevision) : '';

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = colRem;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', '− Removed Module');
        pill.style.borderColor = colRem;
        pill.style.color = colRem;
        head.append(pill);
        if (diff && diff.baseLabel) head.append(mkEl('span', 'organism-mini-badge', 'Only in ' + diff.baseLabel));
        hero.append(head);
        hero.append(mkEl('h4', '', modDiff.name || modDiff.moduleId));
        hero.append(mkEl('div', 'arch-path', modDiff.modulePath || ''));
        inspectorBody.append(hero);

        inspectorBody.append(kpiGrid([
            { label: 'Removed Files', value: String(modDiff.filesBefore || (modDiff.removedFiles || []).length), color: colRem },
            { label: 'Removed LOC', value: '−' + M.formatCompactNumber(modDiff.locBefore || 0), color: colRem }
        ]));

        const remFiles = modDiff.removedFiles || [];
        if (remFiles.length) {
            const sec = mkSection('Files Removed Since ' + ((diff && diff.baseLabel) || 'Base'), remFiles.length, true);
            const list = mkEl('div', 'organism-card-list');
            remFiles.forEach(function (fp) {
                const row = mkButton('− ' + fp, function () {
                    openSource(fp, 1, undefined, baseSnapId);
                }, 'organism-hotspot-row', 'Open historical source from ' + ((diff && diff.baseLabel) || 'base commit'));
                row.style.borderLeftColor = colRem;
                list.append(row);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }
    }

    /**
     * Append Security Protection Posture + Clickable Related Interfaces cards to EVERY selected channel (DEC-021).
     * @param {any} vessel
     * @param {'vessel'|'fileDependency'} kind
     * @param {string|null} snapId
     */
    function appendChannelSecurityAndInterfaces(vessel, kind, snapId) {
        const dark = isDark();
        const analysis = M.analyzeChannelSecurityAndInterfaces(vessel, kind, visibleModel, visibleIdx, dark);
        const stColor = analysis.securityStatus === 'protected'
            ? (dark ? '#22e58b' : '#0a8754')
            : (analysis.securityStatus === 'exposed'
                ? (dark ? '#ff4769' : '#c4183c')
                : (analysis.securityStatus === 'partial' ? (dark ? '#ffd23f' : '#b87a00') : (dark ? '#7a95b3' : '#577394')));

        // 1. Security Protection Card
        const secCard = mkEl('div', 'organism-diff-card');
        secCard.style.borderLeftColor = stColor;
        const sHead = mkEl('div', 'organism-hit-top');
        sHead.append(mkEl('span', 'organism-hit-title', '🛡 Channel Security'));
        const sBadge = mkEl('span', 'organism-mini-badge', analysis.securityLabel);
        sBadge.style.borderColor = stColor;
        sBadge.style.color = stColor;
        sHead.append(sBadge);
        secCard.append(sHead, mkEl('div', 'organism-hit-sub', analysis.securitySummary));
        if (analysis.gapSummary) {
            secCard.append(mkEl('div', 'organism-sec-gap-line', analysis.gapSummary));
        }
        if (analysis.controls.length) {
            const ctrlRow = mkEl('div', 'organism-diff-file-list');
            analysis.controls.slice(0, 6).forEach(function (ctrl) {
                const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
                const row = mkEl('div', 'organism-item-row');
                row.append(mkButton(cMeta.icon + ' ' + ctrl.title, function () {
                    selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
                }, 'arch-link'));
                const ev0 = ctrl.evidence && ctrl.evidence[0];
                if (ev0) {
                    row.append(mkButton('Code ↗', function () {
                        openSource(ev0.filePath, ev0.line || 1, undefined, snapId);
                    }, 'arch-btn organism-btn-xs'));
                }
                ctrlRow.append(row);
            });
            secCard.append(ctrlRow);
        }
        inspectorBody.append(secCard);

        // 2. Related Interfaces (External I/O & Entry Points) with direct Jump + Open Source buttons!
        if (analysis.interfaces.length) {
            const ifSec = mkSection('◎ Related Interfaces', analysis.interfaces.length, true);
            const ifList = mkEl('div', 'organism-card-list');
            analysis.interfaces.forEach(function (iface) {
                const card = mkEl('div', 'organism-conn-card');
                card.style.borderLeftColor = iface.color;
                const top = mkEl('div', 'organism-hit-top');
                top.append(mkButton(iface.title, function () {
                    selectAndInspect({ kind: iface.kind, id: iface.id, item: iface.item }, {
                        focusCamera: true,
                        stimulate: iface.kind === 'externalExchange'
                    });
                }, 'organism-conn-peer', 'Jump to this interface in 3D and open its Inspector'));
                const btnBox = mkEl('div', 'organism-inline-tools');
                btnBox.append(mkButton('Inspect', function () {
                    selectAndInspect({ kind: iface.kind, id: iface.id, item: iface.item }, { focusCamera: true });
                }, 'arch-btn organism-btn-xs'));
                if (iface.sourcePath) {
                    btnBox.append(mkButton('Open ↗', function () {
                        openSource(iface.sourcePath, iface.line || 1, undefined, snapId);
                    }, 'arch-btn organism-btn-xs'));
                }
                top.append(btnBox);
                card.append(top, mkEl('div', 'organism-hit-sub', iface.subtitle + ' · via ' + iface.viaModule));
                if (iface.securityStatus) {
                    const sm = M.SECURITY_STATUS_META[iface.securityStatus];
                    if (sm) {
                        const sb = mkEl('span', 'organism-mini-badge', sm.icon + ' ' + sm.label);
                        const sc = dark ? sm.colorDark : sm.colorLight;
                        sb.style.borderColor = sc;
                        sb.style.color = sc;
                        card.append(sb);
                    }
                }
                ifList.append(card);
            });
            ifSec.body.append(ifList);
            inspectorBody.append(ifSec.details);
        }
    }

    /**
     * Dedicated Interface Inspector shown when selecting any Interface Port on the Shell Outline (DEC-021):
     * explains what the interface is, why it exists, how it is protected (Security), and links directly to its code & channel.
     * @param {any} port
     * @param {string|null} snapId
     */
    function renderShellInterfaceInspector(port, snapId) {
        if (!port || !visibleIdx) return;
        const dark = isDark();
        const kindLabels = {
            externalBoundary: 'External Boundary Interface',
            entryPoint: 'Public Entry Interface',
            moduleChannel: 'Inter-Module Protocol Interface',
            fileChannel: 'File Contract Interface'
        };

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = port.color;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', '◎ ' + (kindLabels[port.portKind] || 'Shell Interface'));
        pill.style.borderColor = port.color;
        pill.style.color = port.color;
        head.append(pill, mkEl('span', 'organism-mini-badge', port.protocolLabel || 'Interface'));
        hero.append(head);
        hero.append(mkEl('h4', '', port.title));
        hero.append(mkEl('p', 'organism-hero-summary', port.reason || port.subtitle));
        inspectorBody.append(hero);

        const formatCard = mkEl('div', 'organism-format-box');
        formatCard.style.borderColor = port.color;
        formatCard.append(mkEl('span', 'organism-format-label', 'Interface Contract / Data Format'));
        formatCard.append(mkEl('code', 'organism-format-value', port.dataFormat || port.protocolLabel || 'Direct Call'));
        formatCard.append(mkEl('div', 'organism-hit-sub', port.subtitle || ''));
        inspectorBody.append(formatCard);

        const actions = mkEl('div', 'organism-action-row');
        if (port.sourcePath) {
            actions.append(mkButton('Open Interface Code ↗', function () {
                openSource(port.sourcePath, port.line || 1, undefined, snapId);
            }, 'arch-btn organism-primary-btn'));
        }
        if (port.relatedExchangeId && visibleModel && visibleModel.anatomy) {
            const ex = (visibleModel.anatomy.externalExchanges || []).find(function (e) { return e.id === port.relatedExchangeId; });
            if (ex) {
                actions.append(mkButton('Go to External I/O', function () {
                    selectAndInspect({ kind: 'externalExchange', id: ex.id, item: ex }, { focusCamera: true, stimulate: true });
                }, 'arch-btn'));
            }
        }
        if (port.relatedVesselId) {
            const vKind = port.relatedVesselKind || 'vessel';
            const vObj = vKind === 'fileDependency'
                ? visibleIdx.fileDepsById.get(port.relatedVesselId)
                : visibleIdx.vesselsById.get(port.relatedVesselId);
            if (vObj) {
                actions.append(mkButton('Inspect Channel', function () {
                    selectAndInspect({ kind: vKind, id: vObj.id, item: vObj }, { focusCamera: true });
                }, 'arch-btn'));
            }
        }
        if (port.peerModuleId && visibleIdx.modulesById.has(port.peerModuleId)) {
            const peerMod = visibleIdx.modulesById.get(port.peerModuleId);
            actions.append(mkButton('◎ Enter ' + peerMod.name, function () {
                enterDrillLevel('module', { moduleId: peerMod.id });
            }, 'arch-btn'));
        } else if (port.portKind === 'fileChannel' && port.fileId && visibleIdx.filesById.has(port.fileId)) {
            const peerFile = visibleIdx.filesById.get(port.fileId);
            actions.append(mkButton('◎ Enter ' + peerFile.name, function () {
                enterDrillLevel('file', { moduleId: peerFile.moduleId, fileId: peerFile.id });
            }, 'arch-btn'));
        }
        inspectorBody.append(actions);

        // Security Protection Card on this Shell Interface
        const secMeta = M.SECURITY_STATUS_META[port.securityStatus] || null;
        const secCol = secMeta ? (dark ? secMeta.colorDark : secMeta.colorLight) : (dark ? '#7a95b3' : '#577394');
        const secCard = mkEl('div', 'organism-diff-card');
        secCard.style.borderLeftColor = secCol;
        const sHead = mkEl('div', 'organism-hit-top');
        sHead.append(mkEl('span', 'organism-hit-title', 'Security hints · module scope'));
        const sBadge = mkEl('span', 'organism-mini-badge', secMeta ? (secMeta.icon + ' ' + secMeta.label) : 'Internal');
        sBadge.style.borderColor = secCol;
        sBadge.style.color = secCol;
        sHead.append(sBadge);
        secCard.append(sHead);
        if (port.gapSummary) {
            secCard.append(mkEl('div', 'organism-sec-gap-line', port.gapSummary));
        } else if ((port.securityControls || []).length) {
            secCard.append(mkEl('div', 'organism-hit-sub', port.securityControls.length + ' module hints. Inspect the operation for check evidence.'));
        } else {
            secCard.append(mkEl('div', 'organism-hit-sub', 'Operates inside the local application trust boundary.'));
        }
        if ((port.securityControls || []).length) {
            const cList = mkEl('div', 'organism-diff-file-list');
            port.securityControls.forEach(function (ctrl) {
                const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
                cList.append(mkButton(cMeta.icon + ' ' + ctrl.title + ' (' + ctrl.threatMitigated + ')', function () {
                    selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
                }, 'arch-link organism-diff-file-btn'));
            });
            secCard.append(cList);
        }
        inspectorBody.append(secCard);

        const evs = port.evidence || [];
        if (evs.length) {
            const evSec = mkSection('Source Evidence', evs.length, true);
            evs.slice(0, 12).forEach(function (ev) {
                const fp = ev.filePath || ev.sourceFilePath || '';
                const ln = ev.line || 1;
                const card = mkEl('div', 'organism-evidence-card');
                card.append(mkButton(fp + ':' + ln, function () {
                    openSource(fp, ln, undefined, snapId);
                }, 'arch-link organism-evidence-link'));
                if (ev.snippet) card.append(mkEl('code', 'organism-snippet', ev.snippet));
                evSec.body.append(card);
            });
            inspectorBody.append(evSec.details);
        }
    }

    /**
     * Inspector for a removed red-ghost file inside a modified module during Revision Diff (DEC-021).
     * @param {any} fDiff
     * @param {any} diff
     */
    function renderRemovedFileInspector(fDiff, diff) {
        if (!fDiff) return;
        const dark = isDark();
        const colRem = dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight;
        const baseSnapId = diff && diff.baseRevision ? ('commit:' + diff.baseRevision) : '';

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = colRem;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', '− Removed File');
        pill.style.borderColor = colRem;
        pill.style.color = colRem;
        head.append(pill);
        if (diff && diff.baseLabel) head.append(mkEl('span', 'organism-mini-badge', 'Only in ' + diff.baseLabel));
        hero.append(head);
        hero.append(mkEl('h4', '', fDiff.name || fDiff.filePath));
        hero.append(mkEl('div', 'arch-path', fDiff.filePath || ''));
        hero.append(mkEl('p', 'organism-hero-summary', 'Deleted in ' + ((diff && diff.targetLabel) || 'target') + '. You cannot drill into removed code, but you can inspect its deleted functions or open the historical file from ' + ((diff && diff.baseLabel) || 'base') + '.'));
        inspectorBody.append(hero);

        inspectorBody.append(mkButton('Open Historical File from ' + ((diff && diff.baseLabel) || 'Base') + ' ↗', function () {
            openSource(fDiff.filePath, 1, undefined, baseSnapId);
        }, 'arch-btn organism-primary-btn'));

        const fns = fDiff.functions || [];
        if (fns.length) {
            const sec = mkSection('Removed Functions', fns.length, true);
            const list = mkEl('div', 'organism-card-list');
            fns.forEach(function (fn) {
                const row = mkButton('− ƒ ' + (fn.qualifiedName || fn.name) + (fn.lineBefore ? (' :' + fn.lineBefore) : ''), function () {
                    openSource(fDiff.filePath, fn.lineBefore || 1, undefined, baseSnapId);
                }, 'organism-hotspot-row');
                row.style.borderLeftColor = colRem;
                list.append(row);
            });
            sec.body.append(list);
            inspectorBody.append(sec.details);
        }
    }

    /**
     * Inspector for a removed red-ghost function inside a modified file during Revision Diff (DEC-021).
     * @param {any} fnDiff
     * @param {any} diff
     */
    function renderRemovedFunctionInspector(fnDiff, diff) {
        if (!fnDiff) return;
        const dark = isDark();
        const colRem = dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight;
        const baseSnapId = diff && diff.baseRevision ? ('commit:' + diff.baseRevision) : '';

        const hero = mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = colRem;
        const head = mkEl('div', 'organism-sel-head');
        const pill = mkEl('span', 'organism-kind-pill', '− Removed Function');
        pill.style.borderColor = colRem;
        pill.style.color = colRem;
        head.append(pill);
        hero.append(head);
        hero.append(mkEl('h4', '', fnDiff.qualifiedName || fnDiff.name));
        hero.append(mkEl('div', 'arch-path', (fnDiff.filePath || '') + (fnDiff.lineBefore ? (':' + fnDiff.lineBefore) : '')));
        hero.append(mkEl('p', 'organism-hero-summary', 'Removed since ' + ((diff && diff.baseLabel) || 'base revision') + ' (−' + (fnDiff.locBefore || 0) + ' LOC).'));
        inspectorBody.append(hero);

        inspectorBody.append(mkButton('Open Historical Source from ' + ((diff && diff.baseLabel) || 'Base') + ' ↗', function () {
            openSource(fnDiff.filePath, fnDiff.lineBefore || 1, undefined, baseSnapId);
        }, 'arch-btn organism-primary-btn'));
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

    // Restore the previous view, never a DOM node or a source object from an old snapshot.
    function selectionName() {
        const item = selection?.item;
        return item?.filePath || item?.name || item?.title || item?.label || item?.subject?.subject || selection?.kind;
    }

    function clearNavigation() {
        missingSelection = focusReturn = null;
        revealed.clear();
        stepSelected = false;
        navigation.length = 0;
    }

    function bookmark() {
        return {
            address: M.selectionAddress(selection), name: selectionName(), cut: cutawayId,
            camera: sceneApi?.getCamera(), snapshot: visibleModel?.snapshotId, arrangement: arrangeMode,
            shellMode, drillLevel, insideModuleId, insideFileId, insideFunctionId, showSoloShell,
            layers: new Set(activeLayers), overlays: new Set(overlays), scroll: inspectorBody.scrollTop,
            revealed: new Map(revealed),
            step: scenarioStep, stepSelected, recording: scenarioRecord?.recordingId, list: searchListOpen
        };
    }

    function restoreView(saved, keepNewSelection = false) {
        const same = saved.snapshot === visibleModel?.snapshotId;
        if (same && (!saved.insideModuleId || visibleIdx.modulesById.has(saved.insideModuleId)) &&
            (!saved.insideFileId || visibleIdx.filesById.has(saved.insideFileId)) &&
            (!saved.insideFunctionId || visibleIdx.functionsById.has(saved.insideFunctionId))) {
            ({ shellMode, drillLevel, insideModuleId, insideFileId, insideFunctionId, showSoloShell } = saved);
            sceneApi?.setShellMode(shellMode, insideModuleId, showSoloShell, currentDrillTarget());
            syncShellModeUI();
        }
        activeLayers = saved.layers;
        syncAtlasButtonsUI();
        sceneApi?.setAtlasLayer(currentLayerFilterArg(), { autoZoom: false });
        overlays.clear();
        saved.overlays.forEach(layer => overlays.add(layer));
        if (!keepNewSelection || saved.address) {
            revealed = same ? saved.revealed : new Map();
            dismissCutaway();
            selection = M.resolveSelection(visibleModel, visibleIdx, saved.address,
                saved.address?.kind === 'systemBundle' ? systemVisibility() : null);
            missingSelection = !selection && saved.address ? { address: saved.address, name: saved.name, cut: saved.cut } : null;
            if (selection && findOrgan(saved.cut)) openCutaway(findOrgan(saved.cut), true);
        }
        if (same && scenario?.byId.has(saved.step) && saved.recording === scenarioRecord?.recordingId) {
            const row = scenario.byId.get(saved.step);
            if (['span', 'error', 'scenarioStep'].includes(saved.address?.kind)) {
                selection = stepHit(row);
                missingSelection = null;
            }
            pauseScenario();
            scenarioStep = saved.step;
            stepSelected = saved.stepSelected;
            if (row.span || row.gap) seekTo(row.offsetMs);
            updateScenarioControls();
        }
        searchListOpen = !!searchQuery && saved.list;
        sceneApi?.setSelection(selection);
        if (same && saved.arrangement === arrangeMode && saved.camera) sceneApi?.setCamera(saved.camera);
        syncInspectorHeader();
    }

    function enterFocus() {
        if (focusReturn) return;
        focusReturn = bookmark();
        navigation.length = 0;
        dismissCutaway();
        if (shellMode !== 'shell') setShellMode('shell', { fitAfterExit: false });
    }

    function syncNavigationNote() {
        let text = '';
        if (missingSelection) {
            const scope = isFolderFiltered ? 'folder “' + activeFolderScope + '”' : 'this snapshot';
            text = 'Selection unavailable in ' + scope + ' · ' + missingSelection.name +
                '. No matching ID. Restore the previous scope or choose another item.';
        } else if (selection && visibleModel && (!isAllLayersEnabled() || atlasFocus || neighborFocus)) {
            const item = selection.item;
            const ids = selection.kind === 'organ' ? item.moduleIds :
                selection.kind === 'module' ? [selection.id] : item?.points?.map(p => p.moduleId) ||
                [item?.moduleId || item?.sender?.moduleId || item?.target?.item?.moduleId].filter(Boolean);
            const shown = ids.length && systemVisibility();
            if (shown && !ids.some(id => shown[id])) text = 'Selection outside the current filter · ' + selectionName() +
                '. Clear the filter to see it on the map.';
        }
        navigationNote.hidden = !text;
        navigationNote.textContent = text;
    }

    // The outline is an alternative to picking a projected label. Its counts use
    // the same participants as the cards, even when the map omits crowded labels.
    function openOutline() {
        if (!visibleModel) return;
        dismissCutaway();
        inspectMember(null, 'outline', { id: 'outline' });
        focusFirst(inspectorBody);
    }

    function bundleRow(bundle) {
        const count = bundle.entries.length;
        const row = hitRow(bundle.start + ' → ' + bundle.end, countLabel(count, 'route', 'routes'),
            bundle.entries[0].mechanism + (bundle.hidden ? ' · outside focus · ' + bundle.hidden : ''), '', () => {
                overlays.add(bundle.layer);
                if (count === 1) showSite(bundle.entries[0]);
                else inspectMember(null, 'systemBundle', bundle);
            });
        row.dataset.routeCount = String(count);
        return row;
    }

    function renderOutline() {
        const tree = mkEl('nav', 'organism-outline');
        tree.setAttribute('aria-label', 'Anatomy outline');
        tree.append(mkEl('p', 'organism-hit-sub', '↑ ↓ Move · Enter Open · Esc Back · / Search · T Timeline'));
        if (scenario) tree.append(mkButton('Timeline · ' + scenarioRows().length + ' steps', focusTimeline));
        const groups = visibleModel.anatomy?.organGroups || [];
        const organs = mkSection('Organs', groups.length);
        pagedRows(organs.body, 'Organs', groups, group => {
            const row = hitRow(group.name, countLabel(group.moduleIds.length, 'module', 'modules'),
                (group.paths || []).join(' · '), '', () => selectOrgan(group.id));
            row.dataset.organId = group.id;
            return row;
        });
        if (groups.length) tree.append(organs.details);
        const index = participation();
        const systems = mkSection('Systems', index.views.length);
        for (const view of index.views) {
            const row = hitRow(view.title, String(view.entries.length), view.question, '', () => showSystem(view));
            row.dataset.systemView = view.id;
            systems.body.append(row);
        }
        tree.append(systems.details);
        const routes = M.systemBundles(index, new Set(['transport']), null, systemVisibility());
        const section = mkSection('Transport routes', routes.reduce((sum, b) => sum + b.entries.length, 0));
        if (routes.length) {
            pagedRows(section.body, 'Transport routes', routes, bundleRow);
        } else section.body.append(mkEl('p', 'arch-muted', 'No recognized transport in this scope. Browse modules and files below.'));
        tree.append(section.details);
        const modules = mkSection('Source modules', visibleModel.modules.length, !groups.length);
        pagedRows(modules.body, 'Source modules', visibleModel.modules, mod => {
            const files = visibleIdx.filesByModule.get(mod.id) || [];
            const row = hitRow(mod.modulePath || mod.name, countLabel(files.length, 'file', 'files'),
                files.length ? mod.name : 'Module only', '', () => inspectMember(null, 'module', mod));
            row.dataset.moduleId = mod.id;
            return row;
        });
        tree.append(modules.details);
        inspectorBody.append(tree);
    }

    function controlsIn(panel) {
        return Array.from(panel.querySelectorAll('button:enabled, summary')).filter(el =>
            !el.closest('[hidden]') && el.getClientRects().length);
    }

    function focusFirst(panel) {
        const first = controlsIn(panel)[0];
        if (first) first.focus();
        else outlineBtn.focus();
    }

    function focusTimeline() {
        if (!scenario) return;
        pauseScenario();
        pausePlayback();
        const row = scenarioPane.querySelector('[aria-current="true"]') || scenarioPane.querySelector('[data-scenario-row]');
        if (row instanceof HTMLElement) row.focus();
    }

    function goBack() {
        const saved = navigation.pop();
        if (!saved) return false;
        restoreView(saved);
        syncFocusBar();
        renderInspector();
        const panel = saved.panel;
        const sections = panel.querySelectorAll('details');
        saved.expanded.forEach((open, i) => { if (sections[i]) sections[i].open = open; });
        inspectorBody.scrollTop = saved.scroll;
        const previous = controlsIn(panel)[saved.index];
        if (previous) previous.focus();
        else if (saved.origin?.isConnected) saved.origin.focus();
        else focusFirst(inspectorBody);
        return true;
    }

    // Keep arrow keys inside the current panel. Enter on a button must never
    // fall through to the scene's Enter-to-drill handler.
    function navigateKey(ev, target) {
        const panel = [inspectorBody, cutaway, scenarioPane].find(el => el.contains(target));
        if (ev.key === 'Escape') {
            if (goBack()) return true;
            if (searchQuery) { clearSearch(); searchInput.focus(); return true; }
            if (signal || neighborFocus) return false;
            if (activeOnly) { setActiveOnly(false); activeOnlyBtn.focus(); return true; }
            if (cutawayId) { closeCutaway(); return true; }
            if (selection && shellMode !== 'inside') {
                inspectorBackBtn.click();
                outlineBtn.focus();
                return true;
            }
            return false;
        }
        if (ev.key === '/') {
            if (inspectorMode === 'mappings') {
                inspectorMode = 'inspect';
                syncInspectorHeader();
                renderInspector();
            }
            if (inspectorCollapsed) setInspectorCollapsed(false);
            searchInput.focus();
            return true;
        }
        if (ev.key.toLowerCase() === 't' && scenario) { focusTimeline(); return true; }
        const outline = ev.key.toLowerCase() === 'o';
        const activate = ev.key === 'Enter' || ev.key === ' ';
        if (panel && ['Home', 'End', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(ev.key)) {
            const controls = controlsIn(panel);
            const index = controls.indexOf(target);
            const details = target.closest('details');
            if (ev.key === 'ArrowLeft' && details) {
                details.open = false;
                details.querySelector('summary')?.focus();
            } else if (ev.key === 'ArrowRight' && target.tagName === 'SUMMARY' && !details?.open) {
                details.open = true;
            } else {
                const delta = ev.key === 'ArrowDown' || ev.key === 'ArrowRight' ? 1 : -1;
                const next = ev.key === 'Home' ? 0 : ev.key === 'End' ? controls.length - 1 : index + delta;
                controls[next]?.focus();
            }
            return true;
        }
        if (!outline && !(activate && (panel || target === outlineBtn) && target?.matches('button, summary'))) return false;
        const source = panel || inspectorBody;
        const saved = {
            ...bookmark(), origin: panel ? null : target, panel: source,
            index: controlsIn(source).indexOf(target), expanded: Array.from(source.querySelectorAll('details'), d => d.open)
        };
        const before = selection;
        if (outline) openOutline();
        else target.click();
        if (selection !== before || cutawayId !== saved.cut || scenarioStep !== saved.step || saved.list !== searchListOpen) {
            navigation.push(saved);
            if (navigation.length > 48) navigation.shift();
            if (!cutawayId || cutawayId === saved.cut) focusFirst(inspectorBody);
        } else if (!target.isConnected && !root.contains(document.activeElement)) {
            const replacement = controlsIn(source)[saved.index];
            replacement?.focus();
        }
        return true;
    }

    // ------------------------------------------------------------------ Event listeners

    searchInput.addEventListener('input', function () {
        searchQuery = searchInput.value;
        searchClearBtn.hidden = !searchQuery;
        searchListOpen = true;
        searchChanged();
    });
    searchInput.addEventListener('keydown', function (ev) {
        if ((ev.key === 'ArrowDown' || ev.key === 'Enter') && searchQuery) {
            ev.preventDefault();
            focusFirst(inspectorBody);
        } else if (ev.key === 'Escape' && searchQuery) {
            ev.preventDefault();
            clearSearch();
            ev.stopPropagation();
        }
    });
    searchInput.addEventListener('focus', function () {
        if (searchQuery.trim() && !searchListOpen) {
            searchListOpen = true;
            renderInspector();
        }
    });
    arrangeSelect.addEventListener('change', function () {
        setArrangeMode(arrangeSelect.value || 'organs');
    });
    signalDirSelect.addEventListener('change', function () {
        signalDirection = signalDirSelect.value === 'upstream' ? 'upstream' : 'downstream';
        if (signal) recomputeSignal(false);
    });

    // Keyboard shortcuts for smooth pan, mode toggle (H), shell peel (P), inside-only (I), fit (F), and Esc.
    window.addEventListener('keydown', function (ev) {
        if (!active || !sceneApi) return;
        const target = ev.target instanceof HTMLElement ? ev.target : document.body;
        if (target && (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA' || target.tagName === 'SELECT' || target.isContentEditable)) {
            return;
        }
        if (target !== document.body && !root.contains(target)) return;
        if (ev.defaultPrevented || ev.metaKey || ev.ctrlKey || ev.altKey || target.closest('dialog')) return;
        if (navigateKey(ev, target)) {
            ev.preventDefault();
            return;
        }
        if (cutawayId || target.closest('button, summary') && (ev.key === 'Enter' || ev.key === ' ')) return;
        if (ev.key === 'ArrowLeft') {
            ev.preventDefault();
            sceneApi.panBy(-1, 0);
        } else if (ev.key === 'ArrowRight') {
            ev.preventDefault();
            sceneApi.panBy(1, 0);
        } else if (ev.key === 'ArrowUp') {
            ev.preventDefault();
            sceneApi.panBy(0, 1);
        } else if (ev.key === 'ArrowDown') {
            ev.preventDefault();
            sceneApi.panBy(0, -1);
        } else if (ev.key === 'h' || ev.key === 'H') {
            setInteractionMode(interactionMode === 'pan' ? 'orbit' : 'pan');
        } else if (ev.key === 'p' || ev.key === 'P') {
            setShellMode(shellMode === 'peel' ? 'shell' : 'peel', { fitAfterExit: shellMode === 'inside' });
        } else if (ev.key === 'i' || ev.key === 'I') {
            if (shellMode === 'inside') {
                if (drillLevel === 'module' && selection && selection.kind === 'file' && selection.item) {
                    enterDrillLevel('file', { moduleId: selection.item.moduleId, fileId: selection.id });
                } else if ((drillLevel === 'module' || drillLevel === 'file') && selection && selection.kind === 'function' && selection.item) {
                    enterDrillLevel('function', { moduleId: selection.item.moduleId, fileId: selection.item.fileId, functionId: selection.id });
                } else {
                    setShellMode('shell', { fitAfterExit: true });
                }
            } else {
                setShellMode('inside', { openInspector: true });
            }
        } else if (ev.key === 'f' || ev.key === 'F') {
            sceneApi.fitCamera();
        } else if (ev.key === 'a' || ev.key === 'A') {
            const entry = selectionEntry();
            if (entry) toggleActive(entry);
        } else if (ev.key === ']' && signal) {
            setSignalStep(signal.step + 1);
        } else if (ev.key === '[' && signal) {
            setSignalStep(signal.step - 1);
        } else if (ev.key === 'Backspace') {
            if (shellMode === 'inside') {
                ev.preventDefault();
                stepDrillUp();
            }
        } else if (ev.key === 'Enter') {
            if (selection && (selection.kind === 'module' || selection.kind === 'file' || selection.kind === 'function')) {
                ev.preventDefault();
                drillIntoHit(selection);
            }
        } else if (ev.key === 'Escape') {
            if (shellMode === 'inside') stepDrillUp();
            else if (shellMode === 'peel') setShellMode('shell');
            else if (signal) stopSignal();
            else if (neighborFocus) setNeighborFocus(null);
            else if (selection) {
                selection = null;
                if (sceneApi) sceneApi.setSelection(null);
                syncInspectorHeader();
                renderInspector();
            } else if (!isAllLayersEnabled()) setAllLayersEnabled(true);
        }
    });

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

    revisionSelect.addEventListener('change', function () {
        const val = revisionSelect.value;
        if (!val) return;
        const st = currentState() || {};
        const targetRef = val === 'live' ? 'live' : (val.indexOf('ref:') === 0 ? val.slice(4) : val);
        if (st.revisionDiff && selectedCompareBaseRef) {
            A.post('organismCompareRevisions', {
                baseRevision: selectedCompareBaseRef,
                targetRevision: targetRef,
                includeTestsAndDocs: includeTestsAndDocs
            });
        } else if (targetRef === 'live') {
            A.post('organismBuild', { mode: 'live', includeTestsAndDocs: includeTestsAndDocs });
        } else {
            A.post('organismBuild', { mode: 'commit', gitRevision: targetRef, includeTestsAndDocs: includeTestsAndDocs });
        }
    });

    compareRevSelect.addEventListener('change', function () {
        const baseRef = compareRevSelect.value;
        selectedCompareBaseRef = baseRef || '';
        if (!baseRef) {
            diffChangedOnly = true;
            diffChangedOnlyBtn.classList.add('on');
            diffChangedOnlyBtn.setAttribute('aria-pressed', 'true');
            A.post('organismCompareRevisions', { includeTestsAndDocs: includeTestsAndDocs });
            return;
        }
        diffChangedOnly = true;
        diffChangedOnlyBtn.classList.add('on');
        diffChangedOnlyBtn.setAttribute('aria-pressed', 'true');
        diffChangedOnlyBtn.textContent = '◉ Changes Only';
        const st = currentState() || {};
        const targetRef = isCurrentlyLive(st)
            ? 'live'
            : (st.activeGitRef || (st.model && st.model.gitRevision) || 'live');
        if (inspectorCollapsed) setInspectorCollapsed(false);
        selection = null;
        if (sceneApi) sceneApi.setSelection(null);
        A.post('organismCompareRevisions', {
            baseRevision: baseRef,
            targetRevision: targetRef,
            includeTestsAndDocs: includeTestsAndDocs
        });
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
        seekRecording(Number(scrubber.value) || 0);
    });

    // ------------------------------------------------------------------ X-Ray lifecycle entrypoints

    function beginSnapshot() {
        // Lightweight hook aligned with A.process.beginSnapshot
    }

    function reset() {
        clearNavigation();
        overlays.clear();
        dismissCutaway();
        pausePlayback();
        scenarioRequest = null;
        resetScenario();
        selection = null;
        neighborFocus = null;
        atlasFocus = null;
        shellMode = 'shell';
        drillLevel = 'system';
        insideModuleId = null;
        insideFileId = null;
        insideFunctionId = null;
        showSoloShell = true;
        searchQuery = '';
        searchInput.value = '';
        searchClearBtn.hidden = true;
        searchListOpen = false;
        searchState = null;
        contentSearch = null;
        contentSearchPending = '';
        if (contentSearchTimer) {
            window.clearTimeout(contentSearchTimer);
            contentSearchTimer = 0;
        }
        stopSignalTimer();
        signal = null;
        signalFrameCache = null;
        signalGraphModel = null;
        signalGraphCache = null;
        pinnedFocus = null;
        activeOnly = false;
        arrangeCache = null;
        moduleFileFilter = '';
        stimulatedTargetId = null;
        activeLayers = new Set(ALL_FILTER_LAYER_IDS);
        syncAtlasButtonsUI();
        activeFlowId = 'all';
        lastVitalStep = null;
        renderedModelKey = '';
        renderedDiffKey = '';
        diffChangedOnly = true;
        selectedCompareBaseRef = '';
        diffBanner.hidden = true;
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
            sceneApi.setAtlasLayer('all', { autoZoom: false });
            if (sceneApi.setNeighborFocus) sceneApi.setNeighborFocus(null);
            if (sceneApi.setShellMode) sceneApi.setShellMode('shell', null, false);
            if (sceneApi.setRevisionDiff) sceneApi.setRevisionDiff(null, false);
            sceneApi.setPlaybackState(null, null);
            sceneApi.setVitalFlow('all', null, vitalFlowPlaying);
            sceneApi.setLit(null);
            sceneApi.setFocus(null);
        }
        syncShellModeUI();
        syncFocusBar();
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

        loadActiveEntries();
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
        const previousScenario = scenario;
        syncScenario();
        if (scenario && scenario !== previousScenario && !scenarioRecord && scenarioStep &&
            (!previousScenario || previousScenario.mode === 'Recorded run' || stepSelected)) chooseScenarioRow(scenarioStep);
        syncInspectorHeader();
        syncFocusBar();
        renderInspector();
    }

    function hide() {
        active = false;
        pauseScenario();
        pausePlayback();
        stopSignalTimer();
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
    window['setOrganismContentSearch'] = setContentSearch;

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
