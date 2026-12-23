// Code Organism view: one focus at a time, the focus bar and the actions on a focusable element.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.currentFocusLayer = currentFocusLayer;
    V.applyFocus = applyFocus;
    V.clearCurrentFocusLayer = clearCurrentFocusLayer;
    V.refreshFocusForModel = refreshFocusForModel;
    V.countLabel = countLabel;
    V.syncFocusBar = syncFocusBar;
    V.hitRow = hitRow;
    V.organOfModule = organOfModule;
    V.pinOrgan = pinOrgan;
    V.focusActionRow = focusActionRow;
    V.signalStepsSection = signalStepsSection;

    // ---- One focus at a time

    /** What limits the view now: a signal, then a search, then a pinned group, then Active only. */
    function currentFocusLayer() {
        if (V.signal && V.signal.propagation) return 'signal';
        if (V.searchState && V.searchQuery.trim().length >= 2) return 'search';
        if (V.pinnedFocus) return 'pinned';
        if (V.activeOnly && V.activeEntries.size) return 'active';
        return null;
    }

    /** @param {{ autoZoom?: boolean }=} opts */
    /** @type {any} */ V.atlasFocus = null;

    function applyFocus(opts) {
        const layer = currentFocusLayer();
        V.signalFrameCache = null;
        const { focus, lit } = layerFocus(layer);
        V.atlasFocus = focus;
        if (layer === 'search' || layer === 'active') V.enterFocus();
        if (V.sceneApi) {
            V.sceneApi.setLit(lit);
            V.sceneApi.setFocus(focus, { autoZoom: Boolean(opts && opts.autoZoom) });
        }
        returnFromFocus();
        syncFocusBanner();
    }

    /**
     * What the scene keeps and what it lights up under a layer. A running signal also fills the frame cache.
     * @param {string|null} layer
     * @returns {{ focus: any, lit: any }}
     */
    function layerFocus(layer) {
        if (layer === 'signal' && V.signal) return signalLayerFocus();
        // A search with no result hides nothing: an empty organism would say nothing about why.
        if (layer === 'search') return { focus: V.searchState.total ? V.searchState.focus : null, lit: null };
        if (layer === 'pinned' && V.pinnedFocus) return { focus: V.pinnedFocus.focus, lit: null };
        if (layer === 'active') return { focus: activeLayerFocus(), lit: null };
        return { focus: null, lit: null };
    }

    function signalLayerFocus() {
        const frame = M.signalFrame(V.signal.propagation, V.signal.step, V.visibleIdx);
        V.signalFrameCache = frame;
        const lit = {
            moduleIds: frame.litModuleIds, fileIds: frame.litFileIds, functionIds: frame.litFunctionIds,
            vesselIds: frame.litVesselIds, busSpokes: frame.litBusSpokes
        };
        return { focus: frame.focus, lit };
    }

    function activeLayerFocus() {
        const focus = M.focusFromEntries(V.visibleModel, V.visibleIdx, Array.from(V.activeEntries.values()).filter(V.entryItem));
        return M.focusIsEmpty(focus) ? null : focus;
    }

    /** Once neither a search nor Active only limits the view, the view from before it comes back. */
    function returnFromFocus() {
        if (!V.focusReturn || V.searchQuery.trim() || V.activeOnly) return;
        const saved = V.focusReturn;
        V.focusReturn = null;
        V.navigation.length = 0;
        V.restoreView(saved, true);
    }

    function clearCurrentFocusLayer() {
        const layer = currentFocusLayer();
        if (layer === 'signal') V.stopSignal();
        else if (layer === 'search') V.clearSearch();
        else if (layer === 'pinned') V.clearPinnedFocus();
        else if (layer === 'active') V.setActiveOnly(false);
    }

    /** After the scene got a new model: what was marked, traced or searched is applied to it again. */
    function refreshFocusForModel() {
        if (!V.sceneApi) return;
        V.sceneApi.setRegionsVisible(V.regionsVisible);
        V.sceneApi.setActiveMarks(new Set(V.activeEntries.keys()));
        if (V.signal) refreshSignalForModel();
        dropStalePinnedFocus();
        refreshSearchForModel();
        applyFocus({ autoZoom: false });
        syncFocusBar();
    }

    /** Traces the running signal over the new model, or ends it when its origin is gone. */
    function refreshSignalForModel() {
        if (!V.entryItem(V.signal.origin)) {
            V.stopSignalTimer();
            V.signal = null;
            return;
        }
        V.signal.propagation = M.propagateSignal(V.signalGraph(), V.visibleIdx, V.signal.origin, {
            kinds: V.signalKinds, direction: V.signalDirection, maxSteps: 24
        });
        V.signal.step = Math.max(0, Math.min(V.signal.step, V.signal.propagation.steps.length - 1));
    }

    /** A pinned focus none of whose modules is in the model any more is dropped. */
    function dropStalePinnedFocus() {
        const moduleIds = V.pinnedFocus && V.pinnedFocus.focus && V.pinnedFocus.focus.moduleIds;
        if (!moduleIds) return;
        const alive = Array.from(moduleIds).some(function (id) { return V.visibleIdx && V.visibleIdx.modulesById.has(id); });
        if (!alive) V.pinnedFocus = null;
    }

    function refreshSearchForModel() {
        const q = V.searchQuery.trim();
        if (!q || !V.visibleModel) {
            V.searchState = null;
            return;
        }
        const hits = V.contentSearch && V.contentSearch.query.toLowerCase() === q.toLowerCase() ? V.contentSearch.hits : [];
        V.searchState = M.searchFocus(V.visibleModel, V.visibleIdx, q, hits);
    }

    /** @param {number} n @param {string} one @param {string} many */
    function countLabel(n, one, many) {
        return n + ' ' + (n === 1 ? one : many);
    }

    function syncFocusBanner() {
        const layer = currentFocusLayer();
        V.focusBanner.hidden = !layer;
        V.focusBanner.dataset.layer = layer || '';
        if (!layer) return;
        V.focusBannerText.textContent = bannerText(layer);
    }

    /** @param {string} layer */
    function bannerText(layer) {
        if (layer === 'signal' && V.signal && V.signalFrameCache) return signalBannerText(V.signalFrameCache);
        if (layer === 'search' && V.searchState) return searchBannerText(V.searchState.counts);
        if (layer === 'pinned' && V.pinnedFocus) return V.pinnedFocus.label;
        if (layer === 'active') return activeBannerText();
        return '';
    }

    /**
     * Labels for the counts that are not zero.
     * @param {Array<[number, string, string]>} counts each as a number with its singular and plural noun
     */
    function countedLabels(counts) {
        return counts.filter(([n]) => n).map(([n, one, many]) => countLabel(n, one, many));
    }

    /** @param {any} frame */
    function signalBannerText(frame) {
        const name = V.entryName(V.signal.origin);
        const lead = V.signalDirection === 'upstream' ? '⚡ What reaches ' : '⚡ Signal from ';
        if (frame.stepCount <= 1) return lead + name + ': nothing over the chosen kinds of links';
        if (frame.stepIndex === 0) return lead + name + ' · start';
        const parts = countedLabels([
            [frame.litModuleIds.size, 'module', 'modules'],
            [frame.litFileIds.size, 'file', 'files'],
            [frame.litFunctionIds.size, 'function', 'functions']
        ]);
        return lead + name + ' · step ' + frame.stepIndex + ' of ' + (frame.stepCount - 1) + ' · lit: ' + (parts.join(', ') || 'nothing new');
    }

    /** @param {any} counts */
    function searchBannerText(counts) {
        const parts = countedLabels([
            [counts.modules, 'module', 'modules'],
            [counts.files, 'file name', 'file names'],
            [counts.functions, 'function', 'functions'],
            [counts.subjects, 'subject', 'subjects'],
            [counts.peers, 'outside peer', 'outside peers'],
            [counts.contentFiles, 'file by its text', 'files by their text']
        ]);
        const text = 'Search "' + V.searchQuery.trim() + '": ' + (parts.length ? parts.join(' · ') : 'no matches, nothing is hidden');
        return V.contentSearchPending ? text + ' · searching inside files…' : text;
    }

    function activeBannerText() {
        const missing = Array.from(V.activeEntries.values()).filter(entry => !V.entryItem(entry)).length;
        return 'Active only: ' + countLabel(V.activeEntries.size, 'element', 'elements') +
            (missing ? ' · ' + missing + ' unavailable in this scope' : '') +
            (missing === V.activeEntries.size ? ' · showing full anatomy' : '');
    }

    function syncFocusBar() {
        V.arrangeSelect.value = V.arrangeMode;
        V.regionsBtn.classList.toggle('on', V.regionsVisible);
        V.regionsBtn.setAttribute('aria-pressed', String(V.regionsVisible));

        const entry = V.selectionEntry();
        syncActiveControls(entry);
        syncSignalStart(entry);
        syncSignalTransport();
        renderSignalKindChips();
        syncFocusBanner();
    }

    /** The Mark, Linked, Active only and Clear buttons. @param {any} entry the selection as an Active entry */
    function syncActiveControls(entry) {
        const marked = V.isEntryActive(entry);
        V.markActiveBtn.disabled = !entry;
        V.markActiveBtn.textContent = marked ? '★ Active' : '☆ Mark';
        V.markActiveBtn.classList.toggle('on', marked);
        V.markActiveBtn.setAttribute('aria-pressed', String(marked));
        V.addLinkedBtn.disabled = !entry;
        V.activeOnlyBtn.disabled = !V.activeEntries.size;
        V.activeOnlyBtn.textContent = V.activeEntries.size ? 'Show Active only (' + V.activeEntries.size + ')' : 'Show Active only';
        V.activeOnlyBtn.classList.toggle('on', V.activeOnly);
        V.activeOnlyBtn.setAttribute('aria-pressed', String(V.activeOnly));
        V.clearActiveBtn.disabled = !V.activeEntries.size;
    }

    /** The trace button and the direction of the trace. @param {any} entry the selection as an Active entry */
    function syncSignalStart(entry) {
        const canTrace = Boolean(entry && V.SIGNAL_ORIGIN_KINDS.indexOf(entry.kind) >= 0);
        V.signalStartBtn.disabled = !V.signal && !canTrace;
        V.signalStartBtn.textContent = V.signal ? '✕ Stop trace' : '⚡ Trace from selection';
        V.signalStartBtn.classList.toggle('on', Boolean(V.signal));
        V.signalGroup.classList.toggle('is-tracing', Boolean(V.signal));
        V.signalDirSelect.value = V.signalDirection;
    }

    /** Previous, Next, Play and the step counter of the running signal. */
    function syncSignalTransport() {
        const count = V.signal && V.signal.propagation ? V.signal.propagation.steps.length : 0;
        V.signalPrevBtn.disabled = !V.signal || V.signal.step <= 0;
        V.signalNextBtn.disabled = !V.signal || V.signal.step >= count - 1;
        V.signalPlayBtn.disabled = !V.signal || count <= 1;
        V.signalPlayBtn.textContent = V.signal && V.signal.timer ? 'Pause' : 'Play';
        V.signalStepLabel.textContent = signalStepText(count);
    }

    /** @param {number} count steps of the running signal */
    function signalStepText(count) {
        if (!V.signal) return '';
        return count > 1 ? 'Step ' + V.signal.step + ' / ' + (count - 1) : 'No links';
    }

    function renderSignalKindChips() {
        const kindCounts = (V.visibleModel && V.signalGraph().kindCounts) || {};
        V.signalKindsWrap.textContent = '';
        (M.SIGNAL_KINDS || []).forEach(function (/** @type {any} */ kind) {
            V.signalKindsWrap.append(signalKindChip(kind, Number(kindCounts[kind.id]) || 0));
        });
    }

    /** @param {any} kind @param {number} n links of this kind in the model */
    function signalKindChip(kind, n) {
        const on = V.signalKinds.has(kind.id);
        const chip = V.mkButton(kind.label, function () {
            toggleSignalKind(kind.id);
        }, 'organism-signal-chip' + (on ? ' on' : ''), kind.title + ' (' + n + ' in this model)');
        chip.setAttribute('aria-pressed', String(on));
        chip.dataset.signalKind = kind.id;
        chip.disabled = n === 0;
        return chip;
    }

    /** @param {string} kindId */
    function toggleSignalKind(kindId) {
        if (V.signalKinds.has(kindId)) V.signalKinds.delete(kindId);
        else V.signalKinds.add(kindId);
        if (V.signal) V.recomputeSignal(false);
        else syncFocusBar();
    }

    /**
     * A row of an inspector list: a title, a small badge and a line under them.
     * @param {string} title @param {string} badge @param {string} sub @param {string} color @param {() => void} onClick
     */
    function hitRow(title, badge, sub, color, onClick) {
        const btn = V.mkButton('', onClick, 'organism-search-hit');
        if (color) btn.style.borderLeftColor = color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', title));
        if (badge) {
            const b = V.mkEl('span', 'organism-mini-badge', badge);
            if (color) {
                b.style.borderColor = color;
                b.style.color = color;
            }
            top.append(b);
        }
        btn.append(top);
        if (sub) btn.append(V.mkEl('div', 'organism-hit-sub', sub));
        return btn;
    }

    /** @param {string} moduleId @param {string=} functionId */
    function organOfModule(moduleId, functionId) {
        const anatomy = V.visibleModel && V.visibleModel.anatomy;
        const pinned = functionId && anatomy?.organGroups?.find(g => g.functionIds?.includes(functionId));
        if (pinned) return pinned;
        const organ = anatomy && anatomy.organs && anatomy.organs[moduleId];
        if (!organ || !organ.groupId) return null;
        return V.findOrgan(organ.groupId);
    }

    /** @param {any} group */
    function pinOrgan(group) {
        const focus = M.emptyFocus();
        (group.moduleIds || []).forEach(function (/** @type {string} */ id) { M.addToFocus(focus, V.visibleIdx, 'module', id); });
        for (const id of group.functionIds || []) M.addToFocus(focus, V.visibleIdx, 'function', id);
        V.pinFocus('Organ ' + group.name + ': ' + countLabel((group.moduleIds || []).length, 'module', 'modules'), focus);
    }

    /**
     * The actions every element that can be Active shares: mark it, add what it links to, trace a signal from it.
     * @param {{ kind: string, id: string }} entry
     */
    function focusActionRow(entry) {
        const row = V.mkEl('div', 'organism-action-row organism-focus-actions');
        row.append(markActiveButton(entry));
        row.append(addLinkedButton(entry));
        if (V.SIGNAL_ORIGIN_KINDS.indexOf(entry.kind) >= 0) row.append(traceButton(entry));
        const group = entry.kind === 'module' ? organOfModule(entry.id) : null;
        if (group) {
            row.append(V.mkButton('Organ: ' + group.name, function () {
                V.selectOrgan(group.id);
            }, 'arch-btn', 'Inspect the home organ'));
        }
        return row;
    }

    /** @param {{ kind: string, id: string }} entry */
    function markActiveButton(entry) {
        const marked = V.isEntryActive(entry);
        const button = V.mkButton(marked ? '★ Active' : '☆ Mark Active', function () {
            V.toggleActive(entry);
        }, 'arch-btn' + (marked ? ' on' : ''), 'Mark this element Active, or unmark it (Shortcut: A)');
        button.dataset.organismControl = 'inspector-active-mark';
        return button;
    }

    /** @param {{ kind: string, id: string }} entry */
    function addLinkedButton(entry) {
        const linked = V.visibleModel ? M.linkedEntries(V.visibleModel, V.visibleIdx, entry) : [];
        const button = V.mkButton('+ Linked (' + linked.length + ')', function () {
            V.addLinkedToActive(entry);
        }, 'arch-btn', 'Mark this element and the ' + linked.length + ' elements directly linked to it Active');
        button.disabled = !linked.length;
        button.dataset.organismControl = 'inspector-active-linked';
        return button;
    }

    /** @param {{ kind: string, id: string }} entry */
    function traceButton(entry) {
        const tracing = Boolean(V.signal && V.signal.origin.kind === entry.kind && V.signal.origin.id === entry.id);
        const button = V.mkButton(tracing ? '✕ Stop trace' : '⚡ Trace signal', function () {
            if (tracing) V.stopSignal();
            else V.startSignal(entry);
        }, 'arch-btn' + (tracing ? ' on' : ''), 'Hide everything and light up, step by step, what this element reaches');
        button.dataset.organismControl = 'inspector-signal';
        return button;
    }

    /** The steps of the running signal, in the inspector. */
    function signalStepsSection() {
        if (!V.signal || !V.signal.propagation || !V.signalFrameCache) return null;
        const steps = V.signal.propagation.steps || [];
        const sec = V.mkSection('Signal steps', Math.max(0, steps.length - 1), true);
        if (steps.length <= 1) {
            sec.body.append(V.mkEl('p', 'arch-muted organism-tip', 'Nothing is reached over the chosen kinds of links. Turn on more kinds in the Signal bar, or trace what reaches this element instead.'));
            return sec.details;
        }
        const list = V.mkEl('div', 'organism-card-list');
        steps.forEach(function (/** @type {any} */ step, /** @type {number} */ i) {
            list.append(signalStepRow(step, i));
        });
        sec.body.append(list);
        return sec.details;
    }

    /** @param {any} step @param {number} i */
    function signalStepRow(step, i) {
        const isCurrent = i === V.signal.step;
        const btn = hitRow(
            i === 0 ? 'Start' : 'Step ' + i,
            i === 0 ? '' : countLabel((step.moduleIds || []).length, 'module', 'modules'),
            signalStepSummary(step),
            isCurrent ? '#f59e0b' : '',
            function () { V.setSignalStep(i); }
        );
        if (isCurrent) btn.classList.add('is-current');
        return btn;
    }

    /** The first modules of a step (or files, when it has no module) and the kinds of links it crosses. @param {any} step */
    function signalStepSummary(step) {
        const moduleIds = step.moduleIds || [];
        const fileIds = step.fileIds || [];
        const kind = moduleIds.length ? 'module' : 'file';
        const names = (moduleIds.length ? moduleIds : fileIds).slice(0, 4)
            .map(function (/** @type {string} */ id) { return V.entryName({ kind: kind, id: id }); });
        const total = moduleIds.length || fileIds.length;
        const more = total > names.length ? ' +' + (total - names.length) : '';
        const kinds = Array.from(new Set((step.edges || []).map(function (/** @type {any} */ e) { return e.kind; }))).join(', ');
        return names.join(', ') + more + (kinds ? ' · over ' + kinds : '');
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
