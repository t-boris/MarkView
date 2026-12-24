// Code Organism view: the Active set, arrangement, pinned focus, search and signal.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.selectionEntry = selectionEntry;
    V.entryName = entryName;
    V.entryItem = entryItem;
    V.loadActiveEntries = loadActiveEntries;
    V.isEntryActive = isEntryActive;
    V.toggleActive = toggleActive;
    V.addLinkedToActive = addLinkedToActive;
    V.clearActive = clearActive;
    V.setActiveOnly = setActiveOnly;
    V.setArrangeMode = setArrangeMode;
    V.pinFocus = pinFocus;
    V.clearPinnedFocus = clearPinnedFocus;
    V.searchChanged = searchChanged;
    V.clearSearch = clearSearch;
    V.setContentSearch = setContentSearch;
    V.signalGraph = signalGraph;
    V.stopSignalTimer = stopSignalTimer;
    V.startSignal = startSignal;
    V.recomputeSignal = recomputeSignal;
    V.setSignalStep = setSignalStep;
    V.toggleSignalPlay = toggleSignalPlay;
    V.stopSignal = stopSignal;

    // ------------------------------------------------------------------ Focus: arrangement, Active set, search, signal

    /** The kinds of elements that can be marked Active. */
    const ACTIVE_KINDS = ['module', 'file', 'function', 'externalExchange', 'messageBus'];
    /** The kinds a signal can start from. */
    V.SIGNAL_ORIGIN_KINDS = ['module', 'file', 'function'];

    /** The selected element as an Active entry, when its kind can be one. */
    function selectionEntry() {
        if (!V.selection || !V.selection.id || ACTIVE_KINDS.indexOf(V.selection.kind) < 0) return null;
        return { kind: String(V.selection.kind), id: String(V.selection.id) };
    }

    /** The title of each kind that can be marked Active. */
    const ENTRY_TITLES = new Map([
        ['module', (/** @type {any} */ mod) => mod.name],
        ['file', (/** @type {any} */ file) => file.name],
        ['function', (/** @type {any} */ fn) => fn.qualifiedName || fn.name],
        ['externalExchange', (/** @type {any} */ ex) => ex.peerName || ex.id],
        ['messageBus', (/** @type {any} */ bus) => bus.displayName]
    ]);
    /** The kinds found by id in the index; the others are searched for in the anatomy. */
    const INDEXED_KINDS = new Map([
        ['module', () => V.visibleIdx.modulesById],
        ['file', () => V.visibleIdx.filesById],
        ['function', () => V.visibleIdx.functionsById]
    ]);

    /** @param {{ kind: string, id: string }} entry */
    function entryName(entry) {
        if (!entry || !V.visibleModel || !V.visibleIdx) return entry ? entry.id : '';
        const title = ENTRY_TITLES.get(entry.kind);
        if (!title) return entry.id;
        const item = entryItem(entry);
        return item ? title(item) : entry.id;
    }

    /** @param {string} kind */
    function anatomyEntries(kind) {
        const anatomy = V.visibleModel.anatomy || {};
        return (kind === 'externalExchange' ? anatomy.externalExchanges : anatomy.messageBuses) || [];
    }

    /** @param {{ kind: string, id: string }} entry */
    function entryItem(entry) {
        if (!entry || !V.visibleModel || !V.visibleIdx) return null;
        const index = INDEXED_KINDS.get(entry.kind);
        if (index) return index().get(entry.id) || null;
        return anatomyEntries(entry.kind).find(function (/** @type {any} */ e) { return e.id === entry.id; }) || null;
    }

    // ---- Active set (kept per project)

    function activeStorageKey() {
        return 'markview-organism-active:' + V.normRoot(V.payload && V.payload.root);
    }

    /** @param {any} e */
    function restoreEntry(e) {
        if (e && typeof e.kind === 'string' && typeof e.id === 'string' && ACTIVE_KINDS.indexOf(e.kind) >= 0) {
            V.activeEntries.set(M.activeKey(e.kind, e.id), { kind: e.kind, id: e.id });
        }
    }

    /** @param {any} stored */
    function restoreEntries(stored) {
        if (Array.isArray(stored)) stored.forEach(restoreEntry);
    }

    function loadActiveEntries() {
        const key = activeStorageKey();
        if (key === V.loadedActiveKey) return;
        V.loadedActiveKey = key;
        V.activeEntries.clear();
        V.activeOnly = false;
        try {
            restoreEntries(JSON.parse(localStorage.getItem(key) || '[]'));
        } catch (e) {
            // A damaged list starts empty. The error is not logged: a parse error quotes the stored text.
            console.warn('The stored Active set could not be read; it starts empty.');
        }
        if (V.sceneApi) V.sceneApi.setActiveMarks(new Set(V.activeEntries.keys()));
    }

    function saveActiveEntries() {
        try {
            localStorage.setItem(activeStorageKey(), JSON.stringify(Array.from(V.activeEntries.values())));
        } catch (e) {
            console.warn('The Active set could not be saved; it lasts for this page only.', e);
        }
    }

    /** @param {{ kind: string, id: string }|null} entry */
    function isEntryActive(entry) {
        return Boolean(entry && V.activeEntries.has(M.activeKey(entry.kind, entry.id)));
    }

    function activeChanged() {
        saveActiveEntries();
        if (!V.activeEntries.size) V.activeOnly = false;
        if (V.sceneApi) V.sceneApi.setActiveMarks(new Set(V.activeEntries.keys()));
        V.applyFocus({ autoZoom: V.activeOnly });
        V.syncFocusBar();
        V.renderInspector();
    }

    /** @param {{ kind: string, id: string }} entry */
    function toggleActive(entry) {
        const key = M.activeKey(entry.kind, entry.id);
        if (V.activeEntries.has(key)) V.activeEntries.delete(key);
        else V.activeEntries.set(key, { kind: entry.kind, id: entry.id });
        activeChanged();
    }

    /** Mark an element and everything directly linked to it. @param {{ kind: string, id: string }} entry */
    function addLinkedToActive(entry) {
        if (!V.visibleModel) return;
        V.activeEntries.set(M.activeKey(entry.kind, entry.id), { kind: entry.kind, id: entry.id });
        M.linkedEntries(V.visibleModel, V.visibleIdx, entry).forEach(function (/** @type {{ kind: string, id: string }} */ linked) {
            V.activeEntries.set(M.activeKey(linked.kind, linked.id), linked);
        });
        activeChanged();
    }

    function clearActive() {
        V.activeEntries.clear();
        activeChanged();
    }

    /** @param {boolean} on */
    function setActiveOnly(on) {
        V.activeOnly = Boolean(on) && V.activeEntries.size > 0;
        V.applyFocus({ autoZoom: true });
        V.syncFocusBar();
        V.renderInspector();
    }

    // ---- Arrangement

    /** @param {string} mode */
    function setArrangeMode(mode) {
        if (mode === V.arrangeMode) return;
        V.arrangeMode = mode;
        V.arrangeCache = null;
        V.syncSceneData();
        V.syncFocusBar();
        V.renderInspector();
    }

    // ---- Pinned focus: one organ, one bus or one subject

    /** @param {string} label @param {any} focus */
    function pinFocus(label, focus) {
        V.pinnedFocus = { label: label, focus: focus };
        V.applyFocus({ autoZoom: true });
        V.syncFocusBar();
        V.renderInspector();
    }

    function clearPinnedFocus() {
        V.pinnedFocus = null;
        V.applyFocus({ autoZoom: true });
        V.syncFocusBar();
        V.renderInspector();
    }

    // ---- Search: names in the page, file contents in the app

    function searchChanged() {
        const q = V.searchQuery.trim();
        if (V.contentSearchTimer) {
            window.clearTimeout(V.contentSearchTimer);
            V.contentSearchTimer = 0;
        }
        if (q.length < 2) {
            V.contentSearchPending = '';
            if (V.contentSearch) {
                V.contentSearch = null;
                A.post('organismSearchContent', { query: '' });
            }
        } else if (!V.contentSearch || V.contentSearch.query.toLowerCase() !== q.toLowerCase()) {
            V.contentSearchPending = q;
            V.contentSearchTimer = window.setTimeout(function () {
                V.contentSearchTimer = 0;
                A.post('organismSearchContent', { query: q });
            }, 280);
        }
        recomputeSearch(true);
    }

    /** @param {boolean} zoom */
    function recomputeSearch(zoom) {
        const q = V.searchQuery.trim();
        if (!q || !V.visibleModel) {
            V.searchState = null;
        } else {
            const hits = V.contentSearch && V.contentSearch.query.toLowerCase() === q.toLowerCase() ? V.contentSearch.hits : [];
            V.searchState = M.searchFocus(V.visibleModel, V.visibleIdx, q, hits);
        }
        V.applyFocus({ autoZoom: zoom && Boolean(!V.searchState || V.searchState.total) });
        V.syncFocusBar();
        V.renderInspector();
    }

    function clearSearch() {
        V.searchQuery = '';
        V.searchInput.value = '';
        V.searchClearBtn.hidden = true;
        V.searchListOpen = false;
        searchChanged();
    }

    /**
     * Swift → JS: the files whose text holds the query (`window.setOrganismContentSearch(rootPath, result)`).
     * @param {string} rootPath
     * @param {any} result
     */
    function setContentSearch(rootPath, result) {
        if (V.normRoot(rootPath) !== V.normRoot(V.payload && V.payload.root)) return;
        if (isOutdatedSearch(result)) return;
        V.contentSearch = result ? contentSearchFrom(result) : null;
        if (V.contentSearch && V.contentSearchPending.toLowerCase() === V.contentSearch.query.toLowerCase()) V.contentSearchPending = '';
        if (V.searchQuery.trim()) refreshSearchResults();
    }

    /** A result for another snapshot or for a query the field no longer holds. @param {any} result */
    function isOutdatedSearch(result) {
        if (result?.snapshotId && result.snapshotId !== V.currentSnapshotId()) return true;
        return Boolean(result?.query && result.query.toLowerCase() !== V.searchQuery.trim().toLowerCase());
    }

    /** @param {any} result */
    function contentSearchFrom(result) {
        return {
            query: String(result.query || ''),
            hits: Array.isArray(result.hits) ? result.hits : [],
            truncated: Boolean(result.truncated),
            error: result.error ? String(result.error) : null
        };
    }

    /** Recomputes the search and keeps the focus on the same result row. */
    function refreshSearchResults() {
        const focused = document.activeElement;
        const inResults = V.inspectorBody.contains(focused);
        const index = inResults && V.controlsIn(V.inspectorBody).indexOf(focused);
        recomputeSearch(V.searchListOpen);
        if (inResults) V.controlsIn(V.inspectorBody)[index]?.focus();
    }

    // ---- Signal: what an element reaches, one step after another

    function signalGraph() {
        if (V.signalGraphModel !== V.visibleModel) {
            V.signalGraphModel = V.visibleModel;
            V.signalGraphCache = M.buildSignalGraph(V.visibleModel);
        }
        return V.signalGraphCache;
    }

    function stopSignalTimer() {
        if (V.signal && V.signal.timer) {
            window.clearInterval(V.signal.timer);
            V.signal.timer = 0;
        }
    }

    /** @param {{ kind: string, id: string }} entry */
    function startSignal(entry) {
        if (!entry || !V.visibleModel || V.SIGNAL_ORIGIN_KINDS.indexOf(entry.kind) < 0) return;
        stopSignalTimer();
        V.signal = { origin: { kind: entry.kind, id: entry.id }, propagation: null, step: 0, timer: 0 };
        recomputeSignal(false);
    }

    /** @param {boolean} keepStep */
    function recomputeSignal(keepStep) {
        if (!V.signal) return;
        V.signal.propagation = M.propagateSignal(signalGraph(), V.visibleIdx, V.signal.origin, {
            kinds: V.signalKinds, direction: V.signalDirection, maxSteps: 24
        });
        const count = V.signal.propagation.steps.length;
        // A new trace opens on its first hop: the origin alone shows nothing of where the signal goes.
        V.signal.step = keepStep ? Math.max(0, Math.min(V.signal.step, count - 1)) : Math.min(1, Math.max(0, count - 1));
        V.applyFocus({ autoZoom: true });
        V.syncFocusBar();
        V.renderInspector();
    }

    /** @param {number} step */
    function setSignalStep(step) {
        if (!V.signal || !V.signal.propagation) return;
        const count = V.signal.propagation.steps.length;
        const next = Math.max(0, Math.min(count - 1, step));
        if (next === V.signal.step) return;
        V.signal.step = next;
        V.applyFocus({ autoZoom: true });
        V.syncFocusBar();
        V.renderInspector();
    }

    function toggleSignalPlay() {
        if (!V.signal || !V.signal.propagation) return;
        if (V.signal.timer) {
            stopSignalTimer();
            V.syncFocusBar();
            return;
        }
        const count = V.signal.propagation.steps.length;
        if (V.signal.step >= count - 1) setSignalStep(0);
        V.signal.timer = window.setInterval(function () {
            if (!V.signal || !V.signal.propagation) return;
            if (V.signal.step >= V.signal.propagation.steps.length - 1) {
                stopSignalTimer();
                V.syncFocusBar();
                return;
            }
            setSignalStep(V.signal.step + 1);
        }, 1500);
        V.syncFocusBar();
    }

    function stopSignal() {
        stopSignalTimer();
        V.signal = null;
        V.signalFrameCache = null;
        V.applyFocus({ autoZoom: true });
        V.syncFocusBar();
        V.renderInspector();
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
