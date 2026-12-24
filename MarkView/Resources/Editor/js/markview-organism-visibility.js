// Code Organism: which modules, channels and boundaries the layer filter and neighbor isolation leave visible.
(function (O) {
    'use strict';

    const { FILTERABLE_LAYER_IDS, MODULE_LAYER_IDS, normalizeLayerFilter, systemToLayerId } = O;

    /** The parts of a model that visibility is decided for. */
    function graphParts(model) {
        const source = model || {};
        const anatomy = source.anatomy || null;
        return {
            modules: source.modules || [],
            vessels: source.moduleVessels || [],
            anatomy: anatomy,
            organs: (anatomy && anatomy.organs) || {},
            exchanges: (anatomy && anatomy.externalExchanges) || []
        };
    }

    function emptyVisibility() {
        return {
            /** @type {Record<string, number>} */ moduleEmphasis: {},
            /** @type {Record<string, boolean>} */ moduleActive: {},
            /** @type {Record<string, number>} */ vesselEmphasis: {},
            /** @type {Record<string, boolean>} */ vesselActive: {},
            /** @type {Record<string, boolean>} */ vesselDangling: {},
            /** @type {Record<string, number>} */ exchangeEmphasis: {},
            /** @type {Record<string, boolean>} */ exchangeActive: {},
            /** @type {Record<string, boolean>} */ exchangeStreamActive: {}
        };
    }

    function showEverything(vis, parts) {
        parts.modules.forEach(function (m) {
            vis.moduleEmphasis[m.id] = 1.0;
            vis.moduleActive[m.id] = true;
        });
        parts.vessels.forEach(function (v) {
            vis.vesselEmphasis[v.id] = 1.0;
            vis.vesselActive[v.id] = true;
            vis.vesselDangling[v.id] = false;
        });
        parts.exchanges.forEach(function (ex) {
            vis.exchangeEmphasis[ex.id] = 1.0;
            vis.exchangeActive[ex.id] = true;
            vis.exchangeStreamActive[ex.id] = true;
        });
    }

    /** Security soloed (or Security + External I/O): show guarded, exposed, and boundary-connected modules. */
    function addSecurityModules(activeModSet, parts) {
        const sec = parts.anatomy && parts.anatomy.security;
        ((sec && sec.guardedModuleIds) || []).forEach(function (id) { activeModSet.add(id); });
        ((sec && sec.exposedModuleIds) || []).forEach(function (id) { activeModSet.add(id); });
        parts.exchanges.forEach(function (ex) {
            (ex.connectedModuleIds || []).forEach(function (id) { activeModSet.add(id); });
        });
    }

    function layerModules(parts, enabledSet, securitySoloed) {
        /** @type {Set<string>} */ const activeModSet = new Set();
        parts.modules.forEach(function (m) {
            const oa = parts.organs[m.id];
            const layerId = systemToLayerId(oa && oa.system);
            if (enabledSet.has(layerId)) {
                activeModSet.add(m.id);
            }
        });
        if (securitySoloed) addSecurityModules(activeModSet, parts);
        return activeModSet;
    }

    // Keep connections where at least one endpoint is visible — single-endpoint links radiate into space as dangling links!
    function setLayerVessel(vis, v, activeModSet) {
        const srcOn = activeModSet.has(v.sourceModuleId);
        const dstOn = activeModSet.has(v.targetModuleId);
        const both = srcOn && dstOn;
        const either = srcOn || dstOn;
        vis.vesselActive[v.id] = either;
        vis.vesselDangling[v.id] = either && !both;
        vis.vesselEmphasis[v.id] = both ? 1.0 : (either ? 0.78 : 0.0);
    }

    /** Visibility when only some layers are enabled. */
    function filteredLayerVisibility(parts, norm) {
        const enabledSet = norm.enabledSet;
        const vis = emptyVisibility();
        const hasAnyModuleLayer = MODULE_LAYER_IDS.some(function (id) { return enabledSet.has(id); });
        const externalEnabled = enabledSet.has('external');
        const securityEnabled = enabledSet.has('security');
        const foundationEnabled = enabledSet.has('foundation');

        const activeModSet = layerModules(parts, enabledSet, !hasAnyModuleLayer && securityEnabled);
        parts.modules.forEach(function (m) {
            const on = activeModSet.has(m.id);
            vis.moduleActive[m.id] = on;
            vis.moduleEmphasis[m.id] = on ? 1.0 : 0.0;
        });
        parts.vessels.forEach(function (v) { setLayerVessel(vis, v, activeModSet); });

        // External I/O world nodes show when External I/O is enabled (or Security is soloed);
        // when External I/O is off, keep boundary stream tubes dangling from visible modules!
        const showExternalNodes = externalEnabled || (securityEnabled && !hasAnyModuleLayer);
        parts.exchanges.forEach(function (ex) {
            const connected = ex.connectedModuleIds || [];
            const touchesActiveMod = connected.some(function (id) { return activeModSet.has(id); });
            vis.exchangeActive[ex.id] = showExternalNodes;
            vis.exchangeEmphasis[ex.id] = showExternalNodes ? 1.0 : 0.0;
            vis.exchangeStreamActive[ex.id] = showExternalNodes || touchesActiveMod;
        });

        return Object.assign({
            activeLayer: norm.enabledList.length === 1 ? norm.enabledList[0] : norm.enabledList.join(','),
            enabledLayers: norm.enabledList,
            isFiltered: true,
            layerFiltered: true,
            showSecurityOverlay: securityEnabled
        }, vis, { spineEmphasis: foundationEnabled ? 1.0 : 0.0, dermisEmphasis: 0.0 });
    }

    /**
     * Evaluate Architecture Layer visibility & emphasis for every module, channel,
     * external exchange node, backbone, and outer boundary (DEC-013, DEC-016, DEC-022).
     * Accepts either a single layer ID string (canonical or legacy) OR a multi-select Set / Array of layer IDs.
     * When filtered (subset of layers active):
     * - Modules outside the enabled layers are marked inactive (`moduleActive=false`, `moduleEmphasis=0`) so the 3D view hides them cleanly.
     * - Vessels with BOTH endpoints visible stay solid (`vesselActive=true`, `vesselDangling=false`, `vesselEmphasis=1.0`).
     * - Vessels with ONE visible endpoint and ONE hidden endpoint stay visible as dangling connections radiating outward (`vesselActive=true`, `vesselDangling=true`, `vesselEmphasis=0.78`).
     * - Vessels between two hidden modules are hidden (`vesselActive=false`, `vesselEmphasis=0`).
     * - External I/O world nodes show when `external` is enabled (or when `security` is soloed); when `external` is disabled, boundary streams attached to visible modules remain dangling (`exchangeStreamActive=true`).
     * @param {any} model
     * @param {string|string[]|Set<string>|null|undefined} activeLayerOrSet
     */
    function evaluateLayerVisibility(model, activeLayerOrSet) {
        const norm = normalizeLayerFilter(activeLayerOrSet);
        const parts = graphParts(model);
        if (!norm.isAll && parts.modules.length) return filteredLayerVisibility(parts, norm);

        const vis = emptyVisibility();
        showEverything(vis, parts);
        return Object.assign({
            activeLayer: 'all',
            enabledLayers: FILTERABLE_LAYER_IDS.slice(),
            isFiltered: false,
            layerFiltered: false,
            showSecurityOverlay: false
        }, vis, { spineEmphasis: 1.0, dermisEmphasis: 1.0 });
    }

    /** Show every link that touches a primary module, and the module at its other end as a neighbor. */
    function selectLinksAround(selection, vessels) {
        vessels.forEach(function (v) {
            if (selection.primaryMods.has(v.sourceModuleId) || selection.primaryMods.has(v.targetModuleId)) {
                selection.vessels.add(v.id);
                if (!selection.primaryMods.has(v.sourceModuleId)) selection.neighborMods.add(v.sourceModuleId);
                if (!selection.primaryMods.has(v.targetModuleId)) selection.neighborMods.add(v.targetModuleId);
            }
        });
    }

    function selectVessel(selection, parts, id) {
        const targetVessel = parts.vessels.find(function (v) { return v.id === id; });
        if (!targetVessel) return;
        selection.vessels.add(targetVessel.id);
        selection.primaryMods.add(targetVessel.sourceModuleId);
        selection.primaryMods.add(targetVessel.targetModuleId);
    }

    function selectBackbone(selection, parts) {
        parts.modules.forEach(function (m) {
            const oa = parts.organs[m.id];
            if (oa && oa.system === 'skeletal') selection.primaryMods.add(m.id);
        });
        selectLinksAround(selection, parts.vessels);
    }

    function selectExchange(selection, parts, id) {
        selection.exchanges.add(id);
        const ex = parts.exchanges.find(function (e) { return e.id === id; });
        if (ex && ex.connectedModuleIds) {
            ex.connectedModuleIds.forEach(function (mid) { selection.primaryMods.add(mid); });
        }
        selectLinksAround(selection, parts.vessels);
    }

    /** A module, or the module of a file. */
    function selectModule(selection, parts, focusSpec, model) {
        let modId = focusSpec.id;
        if (focusSpec.kind === 'file') {
            const f = ((model && model.files) || []).find(function (x) { return x.id === focusSpec.id; });
            if (f) modId = f.moduleId;
        }
        selection.primaryMods.add(modId);
        parts.vessels.forEach(function (v) {
            if (v.sourceModuleId === modId || v.targetModuleId === modId) {
                selection.vessels.add(v.id);
                selection.neighborMods.add(v.sourceModuleId === modId ? v.targetModuleId : v.sourceModuleId);
            }
        });
        parts.exchanges.forEach(function (ex) {
            if ((ex.connectedModuleIds || []).indexOf(modId) >= 0) {
                selection.exchanges.add(ex.id);
            }
        });
    }

    function focusSelection(model, parts, focusSpec) {
        const selection = {
            /** @type {Set<string>} */ primaryMods: new Set(),
            /** @type {Set<string>} */ neighborMods: new Set(),
            /** @type {Set<string>} */ vessels: new Set(),
            /** @type {Set<string>} */ exchanges: new Set()
        };
        if (focusSpec.kind === 'vessel') selectVessel(selection, parts, focusSpec.id);
        else if (focusSpec.kind === 'backbone') selectBackbone(selection, parts);
        else if (focusSpec.kind === 'externalExchange') selectExchange(selection, parts, focusSpec.id);
        else selectModule(selection, parts, focusSpec, model);
        return selection;
    }

    function applyFocus(vis, parts, selection) {
        parts.modules.forEach(function (m) {
            const primary = selection.primaryMods.has(m.id);
            const neighbor = !primary && selection.neighborMods.has(m.id);
            vis.moduleActive[m.id] = primary || neighbor;
            vis.moduleEmphasis[m.id] = primary ? 1.0 : (neighbor ? 0.85 : 0.10);
        });
        parts.vessels.forEach(function (v) {
            const on = selection.vessels.has(v.id);
            vis.vesselActive[v.id] = on;
            vis.vesselEmphasis[v.id] = on ? 1.0 : 0.08;
        });
        parts.exchanges.forEach(function (ex) {
            const on = selection.exchanges.has(ex.id);
            vis.exchangeActive[ex.id] = on;
            vis.exchangeEmphasis[ex.id] = on ? 1.0 : 0.10;
        });
    }

    /**
     * Evaluate 1-hop neighbor isolation around a focused module or external boundary (DEC-016).
     * Highlights the target, its direct incoming/outgoing neighbors, connecting channels,
     * and touching external interfaces while dimming unrelated parts of the graph.
     * @param {any} model
     * @param {{ kind: string, id: string }|null|undefined} focusSpec
     */
    function evaluateNeighborIsolation(model, focusSpec) {
        const parts = graphParts(model);
        const vis = emptyVisibility();
        const isFiltered = Boolean(focusSpec && focusSpec.id && parts.modules.length);
        if (isFiltered) applyFocus(vis, parts, focusSelection(model, parts, focusSpec));
        else showEverything(vis, parts);
        return {
            isFiltered: isFiltered,
            moduleEmphasis: vis.moduleEmphasis,
            moduleActive: vis.moduleActive,
            vesselEmphasis: vis.vesselEmphasis,
            vesselActive: vis.vesselActive,
            exchangeEmphasis: vis.exchangeEmphasis,
            exchangeActive: vis.exchangeActive,
            spineEmphasis: !isFiltered || focusSpec.kind === 'backbone' ? 1.0 : 0.28,
            dermisEmphasis: isFiltered ? 0.45 : 1.0
        };
    }

    /**
     * The weaker emphasis and the stricter activity of the two filters, for every ID isolation knows.
     * @param {any} layerVis
     * @param {any} isoVis
     * @param {'module'|'vessel'|'exchange'} kind
     */
    function combineKind(layerVis, isoVis, kind) {
        const layerEmphasis = layerVis[kind + 'Emphasis'];
        const isoEmphasis = isoVis[kind + 'Emphasis'];
        /** @type {Record<string, number>} */ const emphasis = {};
        /** @type {Record<string, boolean>} */ const active = {};
        Object.keys(isoEmphasis).forEach(function (id) {
            emphasis[id] = Math.min(layerEmphasis[id] !== undefined ? layerEmphasis[id] : 1, isoEmphasis[id]);
            active[id] = Boolean(layerVis[kind + 'Active'][id] && isoVis[kind + 'Active'][id]);
        });
        return { emphasis: emphasis, active: active };
    }

    /**
     * Combine an Architecture Layer filter with an optional Neighbor Isolation filter.
     * @param {any} layerVis
     * @param {any} isoVis
     */
    function combineVisibility(layerVis, isoVis) {
        if (!isoVis || !isoVis.isFiltered) return layerVis;
        if (!layerVis || !layerVis.isFiltered) return isoVis;
        const modules = combineKind(layerVis, isoVis, 'module');
        const vessels = combineKind(layerVis, isoVis, 'vessel');
        const exchanges = combineKind(layerVis, isoVis, 'exchange');
        return {
            activeLayer: layerVis.activeLayer,
            enabledLayers: layerVis.enabledLayers || FILTERABLE_LAYER_IDS.slice(),
            isFiltered: true,
            layerFiltered: Boolean(layerVis.layerFiltered),
            showSecurityOverlay: Boolean(layerVis.showSecurityOverlay),
            moduleEmphasis: modules.emphasis,
            moduleActive: modules.active,
            vesselEmphasis: vessels.emphasis,
            vesselActive: vessels.active,
            vesselDangling: layerVis.vesselDangling || {},
            exchangeEmphasis: exchanges.emphasis,
            exchangeActive: exchanges.active,
            exchangeStreamActive: layerVis.exchangeStreamActive || exchanges.active,
            spineEmphasis: Math.min(layerVis.spineEmphasis, isoVis.spineEmphasis),
            dermisEmphasis: Math.min(layerVis.dermisEmphasis, isoVis.dermisEmphasis)
        };
    }

    Object.assign(O, {
        evaluateLayerVisibility: evaluateLayerVisibility,
        evaluateNeighborIsolation: evaluateNeighborIsolation,
        combineVisibility: combineVisibility
    });
})(window['MVOrganism']);
