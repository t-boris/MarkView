// Code Organism view: the focus bar, the stage with its overlays, the inspector frame and the timeline frame.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    // 3b. Focus bar: how the organism is arranged, the Active set, and signal tracing.
    const focusBar = V.mkEl('div', 'organism-focusbar');
    focusBar.setAttribute('role', 'toolbar');
    focusBar.setAttribute('aria-label', 'Arrangement, Active elements and signal tracing');

    const arrangeGroup = V.mkEl('div', 'organism-focus-group');
    arrangeGroup.append(V.mkEl('span', 'organism-focus-label', 'Arrange by'));
    V.arrangeSelect = /** @type {HTMLSelectElement} */ (V.mkEl('select', 'organism-select organism-arrange-select'));
    V.arrangeSelect.setAttribute('aria-label', 'Arrange modules by');
    V.arrangeSelect.dataset.organismControl = 'arrange-mode';
    (M.ARRANGE_MODES || []).forEach(function (/** @type {any} */ mode) {
        const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        opt.value = mode.id;
        opt.textContent = mode.label;
        opt.title = mode.title;
        V.arrangeSelect.append(opt);
    });
    V.regionsBtn = V.mkButton('Groups', function () {
        V.regionsVisible = !V.regionsVisible;
        if (V.sceneApi) V.sceneApi.setRegionsVisible(V.regionsVisible);
        V.syncFocusBar();
    }, 'arch-btn on', 'Toggle organ shells and group names. Turn off to pick the modules underneath.');
    V.regionsBtn.dataset.organismControl = 'region-outlines';
    const systemsBtn = V.mkButton('Systems', () => {
        if (V.visibleModel?.anatomy) V.inspectMember(null, 'systemIndex', { id: 'systems' });
    }, 'arch-btn', 'Show the system index and overlays without rearranging the map');
    systemsBtn.dataset.organismControl = 'system-index';
    arrangeGroup.append(V.arrangeSelect, V.regionsBtn, systemsBtn);

    const activeGroup = V.mkEl('div', 'organism-focus-group');
    activeGroup.append(V.mkEl('span', 'organism-focus-label', 'Active'));
    V.markActiveBtn = V.mkButton('☆ Mark', function () {
        const entry = V.selectionEntry();
        if (entry) V.toggleActive(entry);
    }, 'arch-btn', 'Mark the selected element Active, or unmark it (Shortcut: A)');
    V.markActiveBtn.dataset.organismControl = 'active-mark';
    V.addLinkedBtn = V.mkButton('+ Linked', function () {
        const entry = V.selectionEntry();
        if (entry) V.addLinkedToActive(entry);
    }, 'arch-btn', 'Mark the selected element and everything directly linked to it Active');
    V.addLinkedBtn.dataset.organismControl = 'active-add-linked';
    V.activeOnlyBtn = V.mkButton('Show Active only', function () {
        V.setActiveOnly(!V.activeOnly);
    }, 'arch-btn', 'Hide everything that is not marked Active');
    V.activeOnlyBtn.dataset.organismControl = 'active-only';
    V.clearActiveBtn = V.mkButton('Clear', function () {
        V.clearActive();
    }, 'arch-btn', 'Unmark every Active element');
    V.clearActiveBtn.dataset.organismControl = 'active-clear';
    activeGroup.append(V.markActiveBtn, V.addLinkedBtn, V.activeOnlyBtn, V.clearActiveBtn);

    V.signalGroup = V.mkEl('div', 'organism-focus-group organism-signal-group');
    V.signalGroup.append(V.mkEl('span', 'organism-focus-label', 'Signal'));
    V.signalStartBtn = V.mkButton('⚡ Trace from selection', function () {
        if (V.signal) {
            V.stopSignal();
            return;
        }
        const entry = V.selectionEntry();
        if (entry) V.startSignal(entry);
    }, 'arch-btn', 'Hide everything and light up, step by step, what the selected element reaches');
    V.signalStartBtn.dataset.organismControl = 'signal-start';
    V.signalDirSelect = /** @type {HTMLSelectElement} */ (V.mkEl('select', 'organism-select organism-signal-dir'));
    V.signalDirSelect.setAttribute('aria-label', 'Signal direction');
    V.signalDirSelect.dataset.organismControl = 'signal-direction';
    [['downstream', 'What it reaches'], ['upstream', 'What reaches it']].forEach(function (pair) {
        const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        opt.value = pair[0];
        opt.textContent = pair[1];
        V.signalDirSelect.append(opt);
    });
    V.signalKindsWrap = V.mkEl('div', 'organism-signal-kinds');
    V.signalKindsWrap.setAttribute('role', 'group');
    V.signalKindsWrap.setAttribute('aria-label', 'Kinds of links the signal travels');
    V.signalPrevBtn = V.mkButton('◀', function () {
        if (V.signal) V.setSignalStep(V.signal.step - 1);
    }, 'arch-btn organism-icon-btn', 'Previous step (Shortcut: [)');
    V.signalPrevBtn.setAttribute('aria-label', 'Previous signal step');
    V.signalPrevBtn.dataset.organismControl = 'signal-prev';
    V.signalStepLabel = V.mkEl('span', 'organism-signal-step', '');
    V.signalStepLabel.setAttribute('aria-live', 'polite');
    V.signalNextBtn = V.mkButton('▶', function () {
        if (V.signal) V.setSignalStep(V.signal.step + 1);
    }, 'arch-btn organism-icon-btn', 'Next step (Shortcut: ])');
    V.signalNextBtn.setAttribute('aria-label', 'Next signal step');
    V.signalNextBtn.dataset.organismControl = 'signal-next';
    V.signalPlayBtn = V.mkButton('Play', function () {
        V.toggleSignalPlay();
    }, 'arch-btn', 'Advance one step at a time by itself');
    V.signalPlayBtn.dataset.organismControl = 'signal-play';
    V.signalGroup.append(V.signalStartBtn, V.signalDirSelect, V.signalKindsWrap, V.signalPrevBtn, V.signalStepLabel, V.signalNextBtn, V.signalPlayBtn);

    focusBar.append(arrangeGroup, activeGroup, V.signalGroup);

    // 4. Main Split Workspace: 3D Living Biological Stage + Resizable Inspector Drawer
    V.workspace = V.mkEl('div', 'organism-workspace');
    const stageWrap = V.mkEl('div', 'organism-stage-wrap');
    V.callBoundary = V.mkEl('div', 'organism-call-boundary');
    V.callBoundary.hidden = true;
    V.canvasHost = V.mkEl('div', 'organism-canvas-host');

    // Floating System Profile Card (top-left glass overlay, collapsible)
    V.identityCard = V.mkEl('section', 'organism-identity-card');
    V.identityCard.setAttribute('aria-label', 'System profile');
    V.identityCard.hidden = true;

    const idHeader = V.mkEl('div', 'organism-id-header');
    const idTitleWrap = V.mkEl('div', 'organism-id-title-wrap');
    V.idArchetype = V.mkEl('div', 'organism-id-archetype', 'Code Organism');
    V.idComplexity = V.mkEl('span', 'organism-complexity-badge', '');
    idTitleWrap.append(V.idArchetype, V.idComplexity);
    const idCollapseBtn = V.mkButton('−', function () {
        V.identityCollapsed = !V.identityCollapsed;
        idCollapseBtn.textContent = V.identityCollapsed ? '+' : '−';
        idCollapseBtn.title = V.identityCollapsed ? 'Expand system profile' : 'Collapse system profile';
        idBody.hidden = V.identityCollapsed;
        V.identityCard.classList.toggle('is-collapsed', V.identityCollapsed);
    }, 'arch-btn organism-btn-xs organism-id-collapse', 'Collapse system profile');
    idHeader.append(idTitleWrap, idCollapseBtn);

    const idBody = V.mkEl('div', 'organism-id-body');
    V.idSummary = V.mkEl('p', 'organism-id-summary', '');
    V.idCompBar = V.mkEl('div', 'organism-comp-bar');
    V.idCompLabels = V.mkEl('div', 'organism-comp-labels');
    V.idBoundaries = V.mkEl('div', 'organism-id-boundaries');
    V.idProtocols = V.mkEl('div', 'organism-id-protocols');
    V.idExcluded = V.mkEl('div', 'organism-id-excluded');
    V.idExcluded.hidden = true;

    // Live 1-line Active Signal Ticker
    const idTicker = V.mkEl('div', 'organism-vital-ticker');
    V.idTickerDot = V.mkEl('i', 'organism-ticker-dot');
    V.idTickerText = V.mkEl('span', 'organism-ticker-text', 'Live signal flow active');
    V.idTickerJump = V.mkButton('Source ↗', function () {
        if (V.lastVitalStep && V.lastVitalStep.sourcePath) {
            V.openSource(V.lastVitalStep.sourcePath, V.lastVitalStep.line || 1);
        }
    }, 'arch-btn organism-btn-xs organism-ticker-btn', 'Open source line for active signal');
    V.idTickerJump.hidden = true;
    idTicker.append(V.idTickerDot, V.idTickerText, V.idTickerJump);

    idBody.append(V.idSummary, V.idCompBar, V.idCompLabels, V.idBoundaries, V.idProtocols, V.idExcluded, idTicker);
    V.identityCard.append(idHeader, idBody);

    // Floating Inside Drill-Down & Breadcrumbs Banner (top-right of stage, DEC-017, DEC-021)
    V.insideBanner = V.mkEl('div', 'organism-inside-banner');
    V.insideBanner.setAttribute('role', 'region');
    V.insideBanner.setAttribute('aria-label', 'Inside cell hierarchy navigation');
    V.insideBanner.hidden = true;
    const insideInfo = V.mkEl('div', 'organism-inside-info');
    const insideHeadLine = V.mkEl('div', 'organism-inside-headline');
    V.insideTitle = V.mkEl('span', 'organism-inside-title', '◎ Inside');
    V.insideMeta = V.mkEl('span', 'organism-inside-meta', '');
    insideHeadLine.append(V.insideTitle, V.insideMeta);
    V.insideBreadcrumbs = V.mkEl('nav', 'organism-breadcrumbs');
    V.insideBreadcrumbs.setAttribute('aria-label', 'Drill-down breadcrumbs');
    insideInfo.append(insideHeadLine, V.insideBreadcrumbs);
    const insideActions = V.mkEl('div', 'organism-inside-actions');
    const insideStepUpBtn = V.mkButton('↑ Up', function () {
        V.stepDrillUp();
    }, 'organism-nav-btn', 'Step one level outward in cell hierarchy (Shortcut: Backspace or Esc)');
    insideStepUpBtn.dataset.organismControl = 'drill-up';
    V.soloShellToggleBtn = V.mkButton('◉ Shell Outline', function () {
        if (V.shellMode !== 'inside' || !V.insideModuleId) return;
        V.showSoloShell = !V.showSoloShell;
        V.syncShellModeUI();
        if (V.sceneApi && typeof V.sceneApi.setShellMode === 'function') {
            V.sceneApi.setShellMode('inside', V.insideModuleId, V.showSoloShell, V.currentDrillTarget());
        }
        V.renderInspector();
    }, 'organism-nav-btn on', 'Show or hide the outer Shell Outline with clickable Interface Ports (clicks on the translucent shell pass through to inner elements)');
    V.soloShellToggleBtn.setAttribute('aria-pressed', 'true');
    V.soloShellToggleBtn.dataset.organismControl = 'solo-shell-toggle';
    const insideRefocusBtn = V.mkButton('⌖ Refocus', function () {
        if (V.sceneApi && typeof V.sceneApi.focusDrillTarget === 'function') {
            V.sceneApi.focusDrillTarget();
        } else if (V.sceneApi && V.insideModuleId && typeof V.sceneApi.focusInsideModule === 'function') {
            V.sceneApi.focusInsideModule(V.insideModuleId);
        }
    }, 'organism-nav-btn', 'Re-center camera onto the current cell interior');
    const exitInsideBtn = V.mkButton('✕ Exit Inside', function () {
        V.setShellMode('shell', { fitAfterExit: true });
    }, 'organism-nav-btn organism-inside-exit', 'Return to full system view (Shortcut: I)');
    exitInsideBtn.dataset.organismControl = 'exit-inside';
    insideActions.append(insideStepUpBtn, V.soloShellToggleBtn, insideRefocusBtn, exitInsideBtn);
    V.insideBanner.append(insideInfo, insideActions);

    // Floating Revision Diff Banner (top-right of stage, shown when comparing two branches/commits, DEC-020, DEC-021)
    V.diffBanner = V.mkEl('div', 'organism-diff-banner');
    V.diffBanner.setAttribute('role', 'region');
    V.diffBanner.setAttribute('aria-label', 'Revision comparison summary');
    V.diffBanner.hidden = true;
    const diffInfo = V.mkEl('div', 'organism-inside-info');
    V.diffTitle = V.mkEl('span', 'organism-diff-title', '⇄ Diff');
    V.diffStats = V.mkEl('div', 'organism-diff-pills');
    diffInfo.append(V.diffTitle, V.diffStats);
    const diffActions = V.mkEl('div', 'organism-inside-actions');
    V.diffChangedOnlyBtn = V.mkButton('◉ Changes Only', function () {
        V.diffChangedOnly = !V.diffChangedOnly;
        V.diffChangedOnlyBtn.classList.toggle('on', V.diffChangedOnly);
        V.diffChangedOnlyBtn.setAttribute('aria-pressed', String(V.diffChangedOnly));
        V.diffChangedOnlyBtn.textContent = V.diffChangedOnly ? '◉ Changes Only' : '◯ Changes Only';
        const st = V.currentState();
        if (V.sceneApi && typeof V.sceneApi.setRevisionDiff === 'function') {
            V.sceneApi.setRevisionDiff((st && st.revisionDiff) || null, V.diffChangedOnly);
        }
        V.renderInspector();
    }, 'organism-nav-btn on', 'Show ONLY added (green), modified (yellow), and removed (red) modules, files, and functions');
    V.diffChangedOnlyBtn.setAttribute('aria-pressed', 'true');
    V.diffChangedOnlyBtn.dataset.organismControl = 'diff-changed-only';
    V.exitDiffBtn = V.mkButton('✕ Exit Compare', function () {
        V.selectedCompareBaseRef = '';
        V.diffChangedOnly = true;
        V.diffChangedOnlyBtn.classList.add('on');
        V.diffChangedOnlyBtn.setAttribute('aria-pressed', 'true');
        if (V.selection && (V.selection.kind === 'removedModule' || V.selection.kind === 'removedFile' || V.selection.kind === 'removedFunction')) {
            V.selection = null;
            if (V.sceneApi) V.sceneApi.setSelection(null);
        }
        A.post('organismCompareRevisions', { includeTestsAndDocs: V.includeTestsAndDocs });
    }, 'organism-nav-btn organism-inside-exit', 'Exit revision comparison and return to normal single-version view');
    V.exitDiffBtn.dataset.organismControl = 'exit-diff';
    diffActions.append(V.diffChangedOnlyBtn, V.exitDiffBtn);
    V.diffBanner.append(diffInfo, diffActions);

    // Floating Stage Camera & Shell Navigation HUD (bottom-right: Shell/Peel/Inside + Orbit/Move + Pan + Zoom + Fit)
    const navHud = V.mkEl('div', 'organism-nav-hud');
    navHud.setAttribute('role', 'toolbar');
    navHud.setAttribute('aria-label', 'Shell visibility, camera pan, orbit, and zoom controls');

    const shellGroup = V.mkEl('div', 'organism-nav-seg');
    shellGroup.setAttribute('role', 'group');
    shellGroup.setAttribute('aria-label', 'Shell inspection mode');
    V.shellModeBtn = V.mkButton('◯ Shell', function () {
        V.setShellMode('shell', { fitAfterExit: V.shellMode === 'inside' });
    }, 'organism-nav-btn on', 'Show full system with outer shell and translucent membranes');
    V.shellModeBtn.setAttribute('aria-pressed', 'true');
    V.shellModeBtn.dataset.organismControl = 'shell-mode';

    V.peelModeBtn = V.mkButton('⊘ Peel', function () {
        V.setShellMode(V.shellMode === 'peel' ? 'shell' : 'peel', { fitAfterExit: V.shellMode === 'inside' });
    }, 'organism-nav-btn', 'Peel off outer shell and selected module membrane while keeping surrounding modules visible (Shortcut: P)');
    V.peelModeBtn.setAttribute('aria-pressed', 'false');
    V.peelModeBtn.dataset.organismControl = 'peel-mode';

    V.insideModeBtn = V.mkButton('◎ Inside', function () {
        if (V.shellMode === 'inside') {
            // If a deeper child file or function is selected while inside its parent, drill into it! (DEC-022)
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
    }, 'organism-nav-btn', 'Dive deeper into selected module, file, or function — or exit Inside view (Shortcut: I or double-click)');
    V.insideModeBtn.setAttribute('aria-pressed', 'false');
    V.insideModeBtn.dataset.organismControl = 'inside-mode';
    shellGroup.append(V.shellModeBtn, V.peelModeBtn, V.insideModeBtn);

    const modeGroup = V.mkEl('div', 'organism-nav-seg');
    V.orbitModeBtn = V.mkButton('↻ Orbit', function () {
        V.setInteractionMode('orbit');
    }, 'organism-nav-btn on', 'Left-drag to rotate (Right-drag or Shift/Space+drag to move)');
    V.orbitModeBtn.setAttribute('aria-pressed', 'true');
    V.orbitModeBtn.dataset.organismControl = 'orbit-mode';

    V.panModeBtn = V.mkButton('✋ Move', function () {
        V.setInteractionMode('pan');
    }, 'organism-nav-btn', 'Left-drag to move/pan the diagram left, right, up, or down (Shortcut: H or hold Space)');
    V.panModeBtn.setAttribute('aria-pressed', 'false');
    V.panModeBtn.dataset.organismControl = 'pan-mode';
    modeGroup.append(V.orbitModeBtn, V.panModeBtn);

    const panPad = V.mkEl('div', 'organism-nav-seg');
    const panLeftBtn = V.mkButton('←', function () { if (V.sceneApi) V.sceneApi.panBy(-1, 0); }, 'organism-nav-btn organism-nav-icon', 'Move view left (Left Arrow)');
    const panUpBtn = V.mkButton('↑', function () { if (V.sceneApi) V.sceneApi.panBy(0, 1); }, 'organism-nav-btn organism-nav-icon', 'Move view up (Up Arrow)');
    const panDownBtn = V.mkButton('↓', function () { if (V.sceneApi) V.sceneApi.panBy(0, -1); }, 'organism-nav-btn organism-nav-icon', 'Move view down (Down Arrow)');
    const panRightBtn = V.mkButton('→', function () { if (V.sceneApi) V.sceneApi.panBy(1, 0); }, 'organism-nav-btn organism-nav-icon', 'Move view right (Right Arrow)');
    panPad.append(panLeftBtn, panUpBtn, panDownBtn, panRightBtn);

    const zoomGroup = V.mkEl('div', 'organism-nav-seg');
    const zoomOutBtn = V.mkButton('−', function () { if (V.sceneApi) V.sceneApi.zoomBy(1.24); }, 'organism-nav-btn organism-nav-icon', 'Zoom out');
    const zoomInBtn = V.mkButton('+', function () { if (V.sceneApi) V.sceneApi.zoomBy(0.8); }, 'organism-nav-btn organism-nav-icon', 'Zoom in');
    const fitAllBtn = V.mkButton('⌖ Fit', function () { if (V.sceneApi) V.sceneApi.fitCamera(); }, 'organism-nav-btn', 'Frame entire system or focused interior (Shortcut: F)');
    fitAllBtn.dataset.organismControl = 'fit-all';
    zoomGroup.append(zoomOutBtn, zoomInBtn, fitAllBtn);

    navHud.append(shellGroup, modeGroup, panPad, zoomGroup);

    V.emptyOverlay = V.mkEl('div', 'organism-empty');
    V.emptyOverlay.hidden = true;
    V.legendBar = V.mkEl('div', 'organism-legend');
    V.legendBar.setAttribute('aria-label', 'Architecture layers and protocols legend');
    // Says what limits the view (signal, search, a pinned group or Active only) and clears it.
    V.focusBanner = V.mkEl('div', 'organism-focus-banner');
    V.focusBanner.setAttribute('role', 'status');
    V.focusBanner.setAttribute('aria-live', 'polite');
    V.focusBanner.hidden = true;
    V.focusBannerText = V.mkEl('span', 'organism-focus-banner-text', '');
    const focusBannerClearBtn = V.mkButton('✕ Show everything', function () {
        V.clearCurrentFocusLayer();
    }, 'organism-nav-btn', 'Stop hiding the rest of the organism');
    focusBannerClearBtn.dataset.organismControl = 'focus-clear';
    V.focusBanner.append(V.focusBannerText, focusBannerClearBtn);
    V.cutaway = V.mkEl('section', 'organism-cutaway');
    V.cutaway.hidden = true;
    V.cutaway.setAttribute('aria-label', 'Organ cutaway');
    stageWrap.append(V.canvasHost, V.identityCard, V.insideBanner, V.diffBanner, V.focusBanner, navHud, V.emptyOverlay, V.legendBar, V.cutaway, V.callBoundary);

    V.resizer = V.mkEl('div', 'mv-resizer organism-resizer');
    V.inspector = V.mkEl('aside', 'organism-inspector');
    V.inspector.setAttribute('aria-label', 'System inspector');
    const inspectorHead = V.mkEl('div', 'organism-inspector-head');
    const inspectorTitleRow = V.mkEl('div', 'organism-inspector-title-row');
    V.inspectorTitle = V.mkEl('h4', '', 'System Inspector');
    const inspectorHeadActions = V.mkEl('div', 'organism-inspector-head-actions');
    V.outlineBtn = V.mkButton('Outline', function () { V.openOutline(); }, 'arch-btn organism-btn-xs', 'Browse organs, systems and routes (O)');
    V.outlineBtn.dataset.organismControl = 'outline';
    V.outlineBtn.setAttribute('aria-keyshortcuts', 'O');
    V.inspectorBackBtn = V.mkButton('← Overview', function () {
        V.missingSelection = null;
        V.stepSelected = false;
        V.navigation.length = 0;
        V.dismissCutaway();
        V.selection = null;
        if (V.sceneApi) V.sceneApi.setSelection(null);
        V.syncInspectorHeader();
        V.renderInspector();
    }, 'arch-btn organism-btn-xs', 'Return to full system overview');
    V.inspectorBackBtn.hidden = true;
    V.inspectorClearIsoBtn = V.mkButton('◎ Isolated ✕', function () {
        V.setNeighborFocus(null);
    }, 'arch-btn organism-btn-xs organism-iso-badge', 'Show all nodes again');
    V.inspectorClearIsoBtn.hidden = true;
    inspectorHeadActions.append(V.inspectorClearIsoBtn, V.outlineBtn, V.inspectorBackBtn);
    inspectorTitleRow.append(V.inspectorTitle, inspectorHeadActions);

    V.searchBar = V.mkEl('div', 'organism-search-bar');
    V.searchInput = /** @type {HTMLInputElement} */ (document.createElement('input'));
    V.searchInput.type = 'search';
    V.searchInput.className = 'organism-search-input';
    V.searchInput.placeholder = 'Search names and inside files…';
    V.searchInput.setAttribute('aria-label', 'Search modules, files, functions, subjects, external interfaces and the text of files');
    V.searchClearBtn = V.mkButton('✕', function () {
        V.clearSearch();
    }, 'arch-btn organism-btn-xs organism-search-clear', 'Clear search');
    V.searchClearBtn.hidden = true;
    V.searchBar.append(V.searchInput, V.searchClearBtn);

    V.inspectorBody = V.mkEl('div', 'organism-inspector-body');
    V.navigationNote = V.mkEl('div', 'organism-navigation-note');
    V.navigationNote.setAttribute('role', 'status');
    V.navigationNote.hidden = true;
    inspectorHead.append(inspectorTitleRow, V.searchBar, V.navigationNote);
    V.inspector.append(inspectorHead, V.inspectorBody);

    V.workspace.append(stageWrap, V.resizer, V.inspector);

    V.scenarioPane = V.mkEl('section', 'organism-scenario');
    V.scenarioPane.hidden = true;
    V.scenarioPane.setAttribute('aria-label', 'Causal scenario timeline');

    // 5. Elapsed time is available for recordings and comparison.
    V.timelineWrap = V.mkEl('section', 'organism-timeline');
    V.timelineWrap.setAttribute('aria-label', 'Execution playback and comparison timeline');
    V.timelineWrap.hidden = true;

    const tlControls = V.mkEl('div', 'organism-tl-controls');
    const resetPlayBtn = V.mkButton('⏮', function () {
        V.pausePlayback();
        V.seekRecording(0);
    }, 'arch-btn organism-icon-btn', 'Reset playback to t = 0 ms');
    resetPlayBtn.setAttribute('aria-label', 'Reset playback to start');

    const prevEventBtn = V.mkButton('⏪', function () {
        V.pausePlayback();
        V.seekRecording(M.prevEventTime(V.currentEventTimestamps(), V.playbackMs));
    }, 'arch-btn organism-icon-btn', 'Step to previous recorded event');
    prevEventBtn.setAttribute('aria-label', 'Step to previous event');

    V.playPauseBtn = V.mkButton('Play', function () {
        if (V.isPlaying) V.pausePlayback();
        else V.startPlayback();
    }, 'arch-btn organism-play-btn', 'Play or pause execution replay');

    const nextEventBtn = V.mkButton('⏭', function () {
        V.pausePlayback();
        V.seekRecording(M.nextEventTime(V.currentEventTimestamps(), V.playbackMs));
    }, 'arch-btn organism-icon-btn', 'Step to next recorded event');
    nextEventBtn.setAttribute('aria-label', 'Step to next event');

    V.speedSelect = /** @type {HTMLSelectElement} */ (V.mkEl('select', 'organism-select organism-speed'));
    V.speedSelect.setAttribute('aria-label', 'Playback speed');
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
        V.speedSelect.append(opt);
    });

    const scrubberWrap = V.mkEl('div', 'organism-scrubber-wrap');
    const scrubberLabel = /** @type {HTMLLabelElement} */ (V.mkEl('label', 'organism-sr-only', 'Playback position in milliseconds'));
    scrubberLabel.htmlFor = 'organism-scrubber';
    V.scrubber = /** @type {HTMLInputElement} */ (document.createElement('input'));
    V.scrubber.type = 'range';
    V.scrubber.id = 'organism-scrubber';
    V.scrubber.className = 'organism-scrubber';
    V.scrubber.min = '0';
    V.scrubber.max = '1000';
    V.scrubber.step = '1';
    V.scrubber.value = '0';
    scrubberWrap.append(scrubberLabel, V.scrubber);

    V.timeReadout = V.mkEl('span', 'organism-time-readout', 't = 0 ms / 0 ms');
    V.tlSummaryBadges = V.mkEl('div', 'organism-tl-badges');

    tlControls.append(resetPlayBtn, prevEventBtn, V.playPauseBtn, nextEventBtn, V.speedSelect, scrubberWrap, V.timeReadout, V.tlSummaryBadges);

    const tlTracksWrap = V.mkEl('div', 'organism-tl-tracks-wrap');
    V.tlPlayhead = V.mkEl('div', 'organism-playhead');
    V.tlTracks = V.mkEl('div', 'organism-tl-tracks');
    tlTracksWrap.append(V.tlTracks, V.tlPlayhead);

    V.timelineWrap.append(tlControls, tlTracksWrap);

    V.root.append(V.topBar, V.secondaryBar, V.metaBar, focusBar, V.workspace, V.scenarioPane, V.timelineWrap);
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
