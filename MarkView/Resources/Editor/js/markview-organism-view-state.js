// Code Organism view: the view state and the comparison sides of a payload.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.setInspectorCollapsed = setInspectorCollapsed;
    V.stateForSide = stateForSide;
    V.ownRevisionDiff = ownRevisionDiff;
    V.comparisonSide = comparisonSide;
    V.currentState = currentState;
    V.isCurrentlyLive = isCurrentlyLive;
    V.currentSnapshotId = currentSnapshotId;
    V.currentEventTimestamps = currentEventTimestamps;
    V.openSource = openSource;
    V.isAllLayersEnabled = isAllLayersEnabled;

    // ------------------------------------------------------------------ View state

    /** @type {any} */ V.payload = {};
    /** @type {Map<string, any>} */ V.pendingStates = new Map();
    /** @type {Set<string>} */ V.autoBuildRequestedRoots = new Set();
    /** @type {any} */ V.sceneApi = null;
    V.sceneInitializing = false;
    V.active = false;
    V.labelsVisible = true;
    V.inspectorCollapsed = false;
    V.identityCollapsed = false;
    /** @type {'inspect'|'mappings'} */ V.inspectorMode = 'inspect';
    /** @type {any} */ V.selection = null;
    /** @type {any} */ V.missingSelection = null;
    /** @type {any} */ V.focusReturn = null;
    /** @type {any[]} */ V.navigation = [];
    // The page depth belongs to the current card and its keyboard return point.
    V.revealed = new Map();

    // Architecture & Interactive Workbench state
    V.includeTestsAndDocs = false;
    /** @type {string[]} */
    V.ALL_FILTER_LAYER_IDS = (M.FILTERABLE_LAYER_IDS && M.FILTERABLE_LAYER_IDS.slice()) ||
        ['interface', 'core', 'transport', 'data', 'runtime', 'foundation', 'types', 'external', 'security'];
    /** @type {Set<string>} */
    V.activeLayers = new Set(V.ALL_FILTER_LAYER_IDS);
    V.activeFlowId = 'all';
    /** @type {'orbit'|'pan'} */ V.interactionMode = 'orbit';
    /** @type {'shell'|'peel'|'inside'} */ V.shellMode = 'shell';
    /** @type {'system'|'module'|'file'|'function'} */ V.drillLevel = 'system';
    /** @type {string|null} */ V.insideModuleId = null;
    /** @type {string|null} */ V.insideFileId = null;
    /** @type {string|null} */ V.insideFunctionId = null;
    V.showSoloShell = true;
    V.showStaticImports = true;
    V.showBackbone = true;
    V.diffChangedOnly = true;
    V.selectedCompareBaseRef = '';
    V.renderedDiffKey = '';
    V.renderedDevelopment = null;
    /** @type {{ kind: string, id: string }|null} */ V.neighborFocus = null;
    V.searchQuery = '';
    /** True while the inspector lists the search results; a selection made from them keeps the search. */
    V.searchListOpen = false;
    /** @type {any} */ V.searchState = null;
    /** @type {{ query: string, hits: any[], truncated: boolean, error: string|null }|null} */ V.contentSearch = null;
    V.contentSearchPending = '';
    V.contentSearchTimer = 0;
    /** @type {string} */ V.arrangeMode = 'organs';
    V.arrangeCacheKey = '';
    /** @type {any} */ V.arrangeCache = null;
    V.regionsVisible = true;
    /** @type {Map<string, { kind: string, id: string }>} */ V.activeEntries = new Map();
    V.activeOnly = false;
    V.loadedActiveKey = '';
    /** @type {{ label: string, focus: any }|null} */ V.pinnedFocus = null;
    /** @type {{ origin: { kind: string, id: string }, propagation: any, step: number, timer: number }|null} */ V.signal = null;
    /** @type {'downstream'|'upstream'} */ V.signalDirection = 'downstream';
    /** @type {Set<string>} */ V.signalKinds = new Set(['calls', 'events', 'grpc', 'http', 'bridge', 'ipc', 'storage']);
    /** @type {any} */ V.signalGraphModel = null;
    /** @type {any} */ V.signalGraphCache = null;
    /** @type {any} */ V.signalFrameCache = null;
    V.moduleFileFilter = '';
    /** @type {'loc'|'functions'|'name'} */ V.moduleFileSort = 'loc';
    /** @type {'loc'|'connections'|'name'} */ V.overviewModSort = 'loc';
    /** @type {string|null} */ V.stimulatedTargetId = null;
    V.vitalFlowPlaying = true;
    /** @type {any} */ V.lastVitalStep = null;
    V.secondaryBarUserOpen = false;
    V.secondaryBarOpen = false;

    // Cached rendered data keys to avoid redundant 3D rebuilds
    V.renderedModelKey = '';
    V.restoredCameraSnapshotId = '';
    V.renderedTimelineKey = '';
    /** @type {any} */ V.visibleModel = null;
    /** @type {any} */ V.visibleLayout = null;
    /** @type {any} */ V.visibleIdx = null;
    V.isFolderFiltered = false;
    /** @type {string|null} */ V.activeFolderScope = null;

    /** @type {any} */ V.scenario = null;
    /** @type {any} */ V.scenarioRequest = null;
    /** @type {any} */ V.scenarioModel = null;
    /** @type {any} */ V.scenarioRecord = null;
    V.scenarioStep = null;
    V.scenarioPlay = null;
    V.scenarioTimer = 0;
    V.stepSelected = false;
    /** @type {any} */ V.pendingStep = null;
    V.collapsedCalls = new Set();

    // OTLP Playback state
    V.playbackMs = 0;
    V.playbackDurationMs = 0;
    V.playbackSpeed = 1;
    V.isPlaying = false;
    V.playRafId = 0;
    V.playLastTickMs = 0;
    /** @type {any} */ V.evaluatedPlayback = null;
    /** @type {any} */ V.evaluatedComparison = null;
    /** @type {number} */ V.cameraDebounceTimer = 0;

    try {
        V.inspectorCollapsed = localStorage.getItem('markview-organism-inspector-collapsed') === '1';
    } catch (e) {
        console.warn('Organism inspector state could not be read; the inspector starts open.', e);
    }

    if (window['MVPanels'] && typeof window['MVPanels'].resizable === 'function') {
        window['MVPanels'].resizable({
            handle: V.resizer,
            panel: V.inspector,
            host: V.workspace,
            key: 'markview-organism-inspector-width',
            width: 368,
            reserve: 280,
            onResize: function () {
                if (V.sceneApi) V.sceneApi.resize();
            }
        });
    }

    function setInspectorCollapsed(collapsed) {
        V.inspectorCollapsed = Boolean(collapsed);
        V.inspector.hidden = V.inspectorCollapsed;
        V.resizer.hidden = V.inspectorCollapsed;
        V.inspectorToggleBtn.classList.toggle('on', !V.inspectorCollapsed);
        V.inspectorToggleBtn.setAttribute('aria-pressed', String(!V.inspectorCollapsed));
        try {
            localStorage.setItem('markview-organism-inspector-collapsed', V.inspectorCollapsed ? '1' : '0');
        } catch (e) {
            console.warn('Organism inspector state could not be saved; it lasts for this page only.', e);
        }
        if (V.sceneApi) V.sceneApi.resize();
    }
    setInspectorCollapsed(V.inspectorCollapsed);

    const alternatePlacements = new WeakMap();
    function stateForSide(side) {
        const st = V.payload?.organismState;
        const placement = side === 'B' && st?.comparison?.placementB;
        // While the Development view is on, the working copy is drawn against the session baseline.
        if (!placement) return A.development.organismState(st || null);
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

    /** The comparison the person chose in the Organism; the Development session's diff is not one. */
    function ownRevisionDiff(st) {
        const diff = st && st.revisionDiff;
        return diff && !diff.development ? diff : null;
    }

    function comparisonSide() {
        const cmp = V.payload?.organismState?.comparison;
        if (!cmp) return 'single';
        return V.selection?.side || (V.scenarioRecord?.recordingId === cmp.recordingB.recordingId ? 'B' : 'A');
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
        if (V.evaluatedComparison) return V.evaluatedComparison.eventTimestamps || [];
        if (V.evaluatedPlayback) return V.evaluatedPlayback.eventTimestamps || [];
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
        return V.ALL_FILTER_LAYER_IDS.every(function (id) { return V.activeLayers.has(id); });
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
