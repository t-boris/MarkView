// The 2D canvas fallback: its view state, one frame, pointer input and the scene interface.
(function (/** @type {any} */ S, M) {
    'use strict';

    /** @type {any} */ const kit = S.kit = S.kit || {};

    const { isDarkTheme, createLabelPlacer, organLabelLayer, messageRouteLayer, systemLayer, canvasFrame, isSelected,
        paintDermis, paintSpine, paintVessels, paintExchanges, paintModules, paintPackets, organShells,
        reserveOrganDiscs, paintOrgans, nameOutsidePeers } = kit;

    /**
     * Create a graceful 2D Canvas biological fallback when WebGL is unavailable
     * (e.g., headless WebView environments) — renders dermis silhouette, curved spine,
     * anatomical organs, protocol vessels, external world exchanges, and live flow packets.
     * @param {HTMLElement} host
     * @param {any} callbacks
     */
    function createCanvasFallback(host, callbacks) {
        const canvas = document.createElement('canvas');
        canvas.className = 'organism-fallback-canvas';
        canvas.setAttribute('aria-label', 'Code Organism biological projection');
        host.appendChild(canvas);
        const v = canvasView(host, callbacks, canvas);
        listen(v);
        const ro = typeof ResizeObserver === 'function' ? new ResizeObserver(function () { draw(v); }) : null;
        if (ro) ro.observe(host);
        const redraw = () => draw(v);
        return {
            ...stateMethods(v, redraw),
            ...cameraMethods(v, redraw),
            ...ignoredMethods(),
            getStats: () => stats(v),
            dispose: function () {
                v.disposed = true;
                if (ro) ro.disconnect();
                v.routeLayer.remove();
                v.systems.remove();
                v.labelLayer.remove();
                if (canvas.parentElement) canvas.parentElement.removeChild(canvas);
            }
        };
    }

    function canvasView(host, callbacks, canvas) {
        const labelLayer = organLabelLayer(host, callbacks);
        const routeLayer = messageRouteLayer(host, callbacks);
        const systems = systemLayer(host, callbacks);
        const placer = createLabelPlacer(host);
        return {
            host, callbacks, canvas, labelLayer, routeLayer, systems, placer,
            /** @type {Map<string, { x: number, y: number }>} */ outsidePoints: new Map(),
            /** @type {Array<{ region: any, x: number, y: number, r: number }>} */ organDiscs: [],
            /** @type {any} */ hoveredRoute: null,
            regionsVisible: true, shellMode: 'shell',
            /** @type {any} */ model: null,
            /** @type {any} */ layout: null,
            /** @type {any} */ idx: null,
            /** @type {any} */ playback: null,
            /** @type {any} */ comparison: null,
            /** @type {any} */ selection: null,
            /** @type {any} */ activeLayer: 'all',
            activeFlowId: 'all',
            /** @type {string|null} */ stimulatedId: null,
            flowPlaying: true,
            labelsVisible: true,
            disposed: false,
            /** @type {Array<{ x: number, y: number, r: number, hit: any }>} */ hitTargets: [],
            /** @type {{ kind: string, id: string }|null} */ neighborFocus: null,
            /** @type {any} */ focusSet: null,
            panX: 0,
            panY: 0,
            zoom: 1,
            dragActive: false,
            dragMoved: false,
            dragStart: { x: 0, y: 0, panX: 0, panY: 0 }
        };
    }

    function sizeCanvas(v) {
        const { canvas, host } = v;
        const rect = host.getBoundingClientRect();
        const w = Math.max(200, Math.round(rect.width || 640));
        const h = Math.max(160, Math.round(rect.height || 420));
        const dpr = Math.min(2, window.devicePixelRatio || 1);
        if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
            canvas.width = Math.round(w * dpr);
            canvas.height = Math.round(h * dpr);
            canvas.style.width = w + 'px';
            canvas.style.height = h + 'px';
        }
        return { w, h, dpr };
    }

    function draw(v) {
        if (v.disposed) return;
        const size = sizeCanvas(v);
        const ctx = v.canvas.getContext('2d');
        if (!ctx) return;
        ctx.save();
        ctx.scale(size.dpr, size.dpr);
        const dark = isDarkTheme();
        ctx.fillStyle = dark ? '#07111a' : '#eef5f7';
        ctx.fillRect(0, 0, size.w, size.h);
        clearFrame(v);
        if (!v.model) v.routeLayer.project(null, null, null);
        if (!v.model || !(v.model.modules || []).length) paintEmpty(ctx, dark, size);
        else paintModel(v, ctx, size);
        ctx.restore();
    }

    function clearFrame(v) {
        v.hitTargets = [];
        v.labelLayer.replaceChildren();
        v.placer.begin(!v.dragActive);
        v.outsidePoints.clear();
        v.organDiscs = [];
    }

    function paintEmpty(ctx, dark, { w, h }) {
        ctx.fillStyle = dark ? 'rgba(180,220,230,0.65)' : 'rgba(20,55,68,0.65)';
        ctx.font = '13px -apple-system, sans-serif';
        ctx.textAlign = 'center';
        ctx.fillText('No architecture model loaded', w / 2, h / 2);
    }

    // The order is the paint order and the order in which labels claim their places.
    function paintModel(v, ctx, size) {
        const f = canvasFrame(v, ctx, size);
        paintDermis(f);
        paintSpine(f);
        paintVessels(v, f);
        paintExchanges(v, f);
        const shells = organShells(v, f);
        paintModules(v, f, shells);
        reserveOrganDiscs(v, f, shells);
        paintOrgans(v, f, shells);
        nameOutsidePeers(v, f);
        v.systems.project(v.layout, f.proj, systemStage(v, f));
        paintPackets(v, f);
    }

    function systemStage(v, f) {
        return {
            placer: v.placer,
            center: f.proj(f.bodyBounds.center),
            outside: id => v.outsidePoints.get(id) || null,
            organDisc: moduleId => v.organDiscs.find(d => d.region.moduleIds.includes(moduleId)) || null,
            lit: bundle => litBySelection(v, bundle)
        };
    }

    function litBySelection(v, bundle) {
        const selection = v.selection;
        if (!selection) return false;
        if (isSelected(v, 'externalExchange', bundle.exchangeId)) return true;
        if (selection.kind === 'module') return selection.id === bundle.from || selection.id === bundle.to;
        return selection.kind === 'organ' && v.organDiscs.some(d => d.region.id === selection.id &&
            (d.region.moduleIds.includes(bundle.from) || d.region.moduleIds.includes(bundle.to)));
    }

    function listen(v) {
        const canvas = v.canvas;
        canvas.addEventListener('contextmenu', function (ev) { ev.preventDefault(); });
        canvas.addEventListener('pointerdown', ev => startDrag(v, ev));
        canvas.addEventListener('pointermove', ev => movePointer(v, ev));
        const endDrag = function () {
            v.dragActive = false;
            canvas.style.cursor = 'grab';
        };
        canvas.addEventListener('pointerup', endDrag);
        canvas.addEventListener('pointercancel', endDrag);
        canvas.addEventListener('wheel', ev => wheelZoom(v, ev), { passive: false });
        canvas.addEventListener('click', ev => clickAt(v, ev));
        canvas.addEventListener('dblclick', ev => openAt(v, ev));
    }

    function stagePoint(v, ev) {
        const rect = v.canvas.getBoundingClientRect();
        return { x: ev.clientX - rect.left, y: ev.clientY - rect.top };
    }

    function covers(target, { x, y }) {
        const dx = x - target.x, dy = y - target.y;
        return dx * dx + dy * dy <= target.r * target.r;
    }

    function startDrag(v, ev) {
        v.dragActive = true;
        v.dragMoved = false;
        v.dragStart = { x: ev.clientX, y: ev.clientY, panX: v.panX, panY: v.panY };
        v.canvas.style.cursor = 'grabbing';
    }

    function movePointer(v, ev) {
        if (!v.dragActive) {
            hoverAt(v, ev);
            return;
        }
        const dx = ev.clientX - v.dragStart.x;
        const dy = ev.clientY - v.dragStart.y;
        if (dx * dx + dy * dy > 16) v.dragMoved = true;
        if (v.dragMoved) {
            v.panX = v.dragStart.panX + dx;
            v.panY = v.dragStart.panY + dy;
            draw(v);
        }
    }

    // Light the route under the pointer; a body under it wins, as in the click below.
    function hoverAt(v, ev) {
        const point = stagePoint(v, ev);
        const onBody = v.hitTargets.some(t => covers(t, point));
        const before = v.hoveredRoute;
        v.hoveredRoute = v.systems.hover(onBody ? null : point);
        if (v.hoveredRoute !== before) draw(v);
        v.canvas.style.cursor = v.hoveredRoute ? 'pointer' : 'grab';
    }

    function wheelZoom(v, ev) {
        ev.preventDefault();
        const factor = ev.deltaY < 0 ? 1.12 : 0.89;
        v.zoom = Math.max(0.35, Math.min(4.5, v.zoom * factor));
        draw(v);
    }

    function clickAt(v, ev) {
        if (v.dragMoved) {
            v.dragMoved = false;
            return;
        }
        const point = stagePoint(v, ev);
        const target = v.hitTargets.findLast(t => covers(t, point));
        if (target) select(v, target.hit);
        else selectRoute(v, point);
    }

    function select(v, hit) {
        if (v.callbacks.onSelect) v.callbacks.onSelect(hit);
    }

    function selectRoute(v, point) {
        const route = v.systems.hover(point);
        if (route) v.callbacks.onSystemMarker(route);
        else select(v, null);
    }

    function openAt(v, ev) {
        const point = stagePoint(v, ev);
        const target = v.hitTargets.findLast(t => covers(t, point) && Boolean(t.hit));
        if (!target) return;
        const { hit } = target, callbacks = v.callbacks;
        if (hit.kind === 'organ' && callbacks.onDrillDeeper) callbacks.onDrillDeeper(hit);
        else if (hit.kind === 'module' && callbacks.onEnterInside) callbacks.onEnterInside(hit.id, hit.item);
    }

    function stateMethods(v, redraw) {
        const update = changes => { Object.assign(v, changes); redraw(); };
        return {
            setData: function (nextModel, nextLayout) {
                v.model = nextModel; v.layout = nextLayout; v.idx = M.indexModel(v.model); redraw();
            },
            setSystems: function (bundles) { v.systems.set(bundles); redraw(); },
            setSelection: sel => update({ selection: sel }),
            setPlaybackState: (pb, cmp) => update({ playback: pb, comparison: cmp }),
            setLabelsVisible: vis => update({ labelsVisible: Boolean(vis) }),
            setAtlasLayer: layer => update({ activeLayer: layer || 'all' }),
            setNeighborFocus: focusSpec => update({ neighborFocus: focusSpec || null }),
            setFocus: (/** @type {any} */ focus) => update({ focusSet: focus || null }),
            setRegionsVisible: vis => update({ regionsVisible: !!vis }),
            setShellMode: mode => update({ shellMode: mode }),
            setVitalFlow: (flowId, stim, playing) => update({
                activeFlowId: String(flowId || 'all'), stimulatedId: stim || null, flowPlaying: playing !== false
            })
        };
    }

    function cameraMethods(v, redraw) {
        const camera = () => ({ panX: v.panX, panY: v.panY, zoom: v.zoom });
        return {
            panBy: function (dxFrac, dyFrac) {
                const w = v.host.clientWidth || 640;
                const h = v.host.clientHeight || 420;
                v.panX -= (Number(dxFrac) || 0) * w * 0.22;
                v.panY += (Number(dyFrac) || 0) * h * 0.22;
                redraw();
            },
            zoomBy: function (factor) {
                v.zoom = Math.max(0.35, Math.min(4.5, v.zoom / (Number(factor) || 1)));
                redraw();
            },
            getCamera: camera,
            setCamera: function (cam) {
                if (cam?.zoom > 0) { v.panX = cam.panX; v.panY = cam.panY; v.zoom = cam.zoom; redraw(); }
            },
            fitCamera: function () { v.panX = 0; v.panY = 0; v.zoom = 1; redraw(); },
            setShowStaticImports: redraw,
            setShowBackbone: redraw,
            setRevisionDiff: redraw,
            setDevelopment: redraw,
            setTheme: function () { v.placer.forget(); redraw(); },
            resume: redraw,
            resize: redraw
        };
    }

    // The flat projection has no lighting, camera flights or render loop to drive.
    function ignoredMethods() {
        const ignore = function () {};
        return { setLit: ignore, setActiveMarks: ignore, focusMessageBus: ignore, setInteractionMode: ignore,
            focusModule: ignore, focusInsideModule: ignore, focusDrillTarget: ignore, focusShellInterface: ignore,
            focusExternalExchange: ignore, focusSecurityBoundary: ignore, focusRemovedModule: ignore, focusFile: ignore,
            focusVessel: ignore, pause: ignore };
    }

    function stats(v) {
        const model = v.model;
        const count = key => model ? (model[key] || []).length : 0;
        return {
            webglAvailable: false,
            camera: { panX: v.panX, panY: v.panY, zoom: v.zoom },
            drawCalls: 0,
            fps: 60,
            visibleModules: count('modules'),
            visibleFiles: count('files'),
            visibleFunctions: count('functions')
        };
    }

    Object.assign(kit, { createCanvasFallback });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
