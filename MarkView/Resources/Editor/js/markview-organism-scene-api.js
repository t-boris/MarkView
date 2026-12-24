// The object the view drives a scene with: its data, what it shows, its camera and its life.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { isDarkTheme } = S.kit;

    /** Redraw after the choice of what is shown changed. */
    function redraw(ctx) {
        P.applyLayerEmphasisToStaticMeshes(ctx);
        P.updateLOD(ctx, true);
        P.updateProjectedLabels(ctx);
    }

    function setAtlasLayer(ctx, layer, opts) {
        ctx.activeLayer = layer || 'all';
        P.recomputeVisibility(ctx);
        redraw(ctx);
        if ((!opts || opts.autoZoom !== false) && !P.isInsideModeActive(ctx)) {
            P.focusVisibleRegion(ctx, true);
        }
    }

    function setFocus(ctx, focus, opts) {
        ctx.focusSet = focus || null;
        ctx.focusVersion += 1;
        P.recomputeVisibility(ctx);
        P.applyLayerEmphasisToStaticMeshes(ctx);
        P.applyShellModeVisibility(ctx);
        P.updateLOD(ctx, true);
        P.updateProjectedLabels(ctx);
        if (opts && opts.autoZoom && !P.isInsideModeActive(ctx)) P.focusVisibleRegion(ctx, true);
    }

    function setLit(ctx, lit) {
        ctx.litState = lit ? {
            moduleIds: lit.moduleIds || new Set(),
            fileIds: lit.fileIds || new Set(),
            functionIds: lit.functionIds || new Set(),
            vesselIds: lit.vesselIds || new Set(),
            busSpokes: lit.busSpokes || new Set()
        } : null;
        P.applyLayerEmphasisToStaticMeshes(ctx);
    }

    /** The level looked into in Inside mode; outside it, the whole system. */
    function drillState(mode, targetModId, showOutline, drill) {
        if (mode !== 'inside') {
            return { drillLevel: 'system', insideModuleId: null, insideFileId: null, insideFunctionId: null, showSoloShell: false };
        }
        const dt = drill || { level: 'module', moduleId: targetModId || null, fileId: null, functionId: null };
        return {
            drillLevel: (dt.level === 'file' || dt.level === 'function') ? dt.level : 'module',
            insideModuleId: dt.moduleId || targetModId || null,
            insideFileId: dt.fileId || null,
            insideFunctionId: dt.functionId || null,
            showSoloShell: showOutline !== false
        };
    }

    function setShellMode(ctx, mode, targetModId, showOutline, drill) {
        ctx.shellMode = (mode === 'peel' || mode === 'inside') ? mode : 'shell';
        Object.assign(ctx, drillState(ctx.shellMode, targetModId, showOutline, drill));
        P.buildInsideShellAndInterfaces(ctx, isDarkTheme());
        P.applyShellModeVisibility(ctx);
        P.updateLOD(ctx, true);
        P.updateProjectedLabels(ctx);
    }

    function setVitalFlow(ctx, flowId, stim, playing) {
        const nextFlow = String(flowId || 'all');
        const nextStim = stim || null;
        if (nextStim !== ctx.stimulatedId || nextFlow !== ctx.activeFlowId) {
            ctx.flowElapsedSec = 0;
            ctx.lastVitalStepKey = '';
        }
        ctx.activeFlowId = nextFlow;
        ctx.stimulatedId = nextStim;
        ctx.flowPlaying = playing !== false;
    }

    function setRevisionDiff(ctx, diff, changedOnly) {
        ctx.revisionDiff = diff || null;
        ctx.revisionDiffIdx = M.indexRevisionDiff(ctx.revisionDiff);
        ctx.diffChangedOnly = Boolean(changedOnly);
        P.applyDiffTintToOrgans(ctx);
        P.buildDiffGhosts(ctx, isDarkTheme());
        P.buildInsideShellAndInterfaces(ctx, isDarkTheme());
        redraw(ctx);
    }

    /** The Development view's marks, or null when it is off: what is not marked is dimmed, what is carries the badge. */
    function setDevelopment(ctx, marks) {
        ctx.development = marks || null;
        redraw(ctx);
    }

    function dataApi(ctx) {
        return {
            setData: function (nextModel, nextLayout) {
                ctx.model = nextModel;
                ctx.layout = nextLayout;
                ctx.idx = M.indexModel(ctx.model);
                ctx.lastVitalStepKey = '';
                P.rebuildOrganismMeshes(ctx);
                P.rebuildOverlay(ctx);
            },
            setSystems: function (bundles) { ctx.systems.set(bundles); P.updateProjectedLabels(ctx); },
            setSelection: function (sel) {
                ctx.selection = sel;
                redraw(ctx);
            },
            setPlaybackState: function (pb, cmp) {
                ctx.playbackState = pb;
                ctx.comparisonState = cmp;
                P.syncRegionHullVisibility(ctx);
                P.rebuildOverlay(ctx);
                P.updateLOD(ctx, false);
            },
            setVitalFlow: (flowId, stim, playing) => setVitalFlow(ctx, flowId, stim, playing),
            setRevisionDiff: (diff, changedOnly) => setRevisionDiff(ctx, diff, changedOnly),
            setDevelopment: marks => setDevelopment(ctx, marks)
        };
    }

    function visibilityApi(ctx) {
        return {
            setAtlasLayer: (layer, opts) => setAtlasLayer(ctx, layer, opts),
            /**
             * Hide everything outside a focus set (null shows everything again).
             * @param {any} focus
             * @param {{ autoZoom?: boolean }=} opts
             */
            setFocus: (focus, opts) => setFocus(ctx, focus, opts),
            /** @param {any} lit */
            setLit: (lit) => setLit(ctx, lit),
            setNeighborFocus: function (focusSpec) {
                ctx.neighborFocus = focusSpec || null;
                P.recomputeVisibility(ctx);
                redraw(ctx);
            },
            setShellMode: (mode, targetModId, showOutline, drill) => setShellMode(ctx, mode, targetModId, showOutline, drill)
        };
    }

    function displayApi(ctx) {
        return {
            setLabelsVisible: function (vis) {
                ctx.labelsVisible = Boolean(vis);
                P.updateProjectedLabels(ctx);
            },
            setRegionsVisible: function (/** @type {boolean} */ vis) {
                ctx.regionsVisible = Boolean(vis);
                P.syncRegionHullVisibility(ctx);
                P.updateProjectedLabels(ctx);
            },
            /** @param {Set<string>} marks */
            setActiveMarks: function (marks) {
                ctx.activeMarks = marks || new Set();
                P.updateProjectedLabels(ctx);
            },
            setShowStaticImports: function (vis) {
                ctx.showStaticImports = Boolean(vis);
                P.applyLayerEmphasisToStaticMeshes(ctx);
            },
            setShowBackbone: function (vis) {
                ctx.showBackbone = Boolean(vis);
                P.applyLayerEmphasisToStaticMeshes(ctx);
            },
            setInteractionMode: function (mode) {
                ctx.interactionMode = mode === 'pan' ? 'pan' : 'orbit';
                P.syncControlsInteraction(ctx);
            },
            setTheme: function () { ctx.placer.forget(); P.applyTheme(ctx); }
        };
    }

    /** The calls that only move the camera. */
    function cameraApi(ctx) {
        const names = ['focusModule', 'focusInsideModule', 'focusDrillTarget', 'focusShellInterface', 'focusExternalExchange',
            'focusSecurityBoundary', 'focusRemovedModule', 'focusFile', 'focusVessel', 'focusMessageBus', 'setCamera',
            'getCamera', 'fitCamera', 'zoomBy'];
        const api = { panBy: (dxFraction, dyFraction) => P.panBy(ctx, dxFraction, dyFraction) };
        names.forEach(function (name) { api[name] = (argument) => P[name](ctx, argument); });
        return api;
    }

    function getStats(ctx) {
        const renderer = ctx.renderer;
        return {
            webglAvailable: true,
            camera: P.getCamera(ctx),
            drawCalls: renderer.info && renderer.info.render ? renderer.info.render.calls : 0,
            fps: Math.round(ctx.fpsSmooth),
            visibleModules: Array.from(ctx.organMeshes.values()).filter(function (entry) { return entry.mesh.visible; }).length,
            visibleFiles: ctx.inst.file.count,
            visibleFunctions: ctx.inst.fn.count,
            visibleExternalExchanges: ctx.exchangeObjects.size
        };
    }

    function sceneApi(ctx) {
        return Object.assign({}, dataApi(ctx), visibilityApi(ctx), displayApi(ctx), cameraApi(ctx), {
            getStats: () => getStats(ctx)
        });
    }

    Object.assign(P, { sceneApi });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
