// Shared state of one 3D organism scene, and the small lookups every scene part asks it for.
// `createContext` builds the object that all `markview-organism-scene-*.js` parts receive as `ctx`.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts || (S.parts = {});
    const { organLabelLayer, systemLayer, messageRouteLayer, createLabelPlacer } = S.kit;

    /** Capacity of each instanced pool: nothing is allocated per frame. */
    const LIMITS = Object.freeze({ files: 1500, functions: 2800, ports: 900, cilia: 420, valves: 480, packets: 160 });

    /**
     * Check whether the user prefers reduced motion.
     * @returns {boolean}
     */
    function prefersReducedMotion() {
        try {
            return Boolean(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
        } catch (e) {
            // A view without media queries animates as a person with no preference would see it.
            return false;
        }
    }

    /** The WebGL renderer, or null when the machine cannot give one. */
    function createRenderer(THREE) {
        /** @type {any} */ let renderer;
        try {
            renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true, powerPreference: 'high-performance' });
        } catch (err) {
            console.warn('Organism: WebGL is unavailable, drawing on a 2D canvas instead');
            return null;
        }
        renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
        renderer.outputColorSpace = THREE.SRGBColorSpace || undefined;
        renderer.domElement.className = 'organism-webgl-canvas';
        renderer.domElement.setAttribute('aria-label', 'Interactive 3D Code Organism view');
        return renderer;
    }

    /**
     * @param {HTMLElement} host
     * @param {any} callbacks
     * @param {any} renderer
     */
    function createContext(host, callbacks, renderer) {
        const THREE = window['MVThree'];
        host.appendChild(renderer.domElement);
        /** @type {any} */ const ctx = { THREE: THREE, host: host, callbacks: callbacks, renderer: renderer };
        // Projected 2D labels overlay (pointer-events: none so clicks pass straight through).
        ctx.labelLayer = organLabelLayer(host, callbacks);
        ctx.routeLayer = messageRouteLayer(host, callbacks);
        ctx.systems = systemLayer(host, callbacks);
        ctx.placer = createLabelPlacer(host);
        Object.assign(ctx, createViewState(), createModelState(), createFrameState());
        Object.assign(ctx, createRegistries(), createScratch(THREE));
        return ctx;
    }

    /** What the person has chosen to look at, and how. */
    function createViewState() {
        return {
            /** 'orbit' (left=rotate, right/Shift/Space+left=pan) or 'pan' (left=pan, right=rotate). */
            interactionMode: 'orbit',
            spacePanActive: false,
            activeLayer: 'all',
            neighborFocus: null,
            shellMode: 'shell',
            drillLevel: 'system',
            insideModuleId: null,
            insideFileId: null,
            insideFunctionId: null,
            showSoloShell: true,
            showStaticImports: true,
            showBackbone: true,
            regionsVisible: true,
            labelsVisible: true,
            /** The focus set: when present, everything outside it is hidden (Active only, search, signal). */
            focusSet: null,
            focusVersion: 0,
            /** What the signal reached in its newest step: drawn lit. */
            litState: null,
            /** Keys (`kind` + U+0001 + `id`) of the elements a person marked Active. */
            activeMarks: new Set(),
            activeFlowId: 'all',
            stimulatedId: null,
            flowPlaying: true,
            hoveredHitKey: ''
        };
    }

    /** The data the scene draws. */
    function createModelState() {
        const visibility = M.evaluateLayerVisibility(null, 'all');
        return {
            model: null,
            layout: null,
            idx: null,
            selection: null,
            playbackState: null,
            comparisonState: null,
            revisionDiff: null,
            revisionDiffIdx: M.indexRevisionDiff(null),
            diffChangedOnly: false,
            /** The Development view's marks on this model (modules, vessels, exchanges by id), or null while it is off. */
            development: null,
            baseLayerVisibility: visibility,
            layerVisibility: visibility
        };
    }

    /** What the drawn frames leave behind for the next one. */
    function createFrameState() {
        return {
            flowElapsedSec: 0,
            lastVitalTickMs: 0,
            lastVitalStepKey: '',
            paused: false,
            disposed: false,
            rafId: 0,
            suppressCameraNotify: false,
            lastFrameMs: performance.now(),
            fpsSmooth: 60,
            lastLodCheckMs: 0,
            lastLodSignature: '',
            bodyExtent: 60,
            /** @type {{ x: number, y: number, z: number }|null} */ bodyCenter: null,
            /** Modules that sit under an opaque organ shell and are therefore not drawn. */
            shelledModules: '',
            activeInsideShellBounds: null,
            activeChannelFloatingLabels: [],
            activeFileList: [],
            activeFnList: [],
            activePortList: [],
            allPortEntries: [],
            allCiliaEntries: [],
            allValveEntries: [],
            dermisMesh: null,
            dermisMat: null,
            spineMesh: null,
            spineMat: null,
            spineVertebraInstanced: null
        };
    }

    /** The drawn objects by the identifier of what they stand for, and the lists the pointer is tested against. */
    function createRegistries() {
        return {
            spineRibMats: [], spineRibMeshes: [], spinePickables: [],
            organMeshes: new Map(), vesselObjects: new Map(), fileVesselObjects: new Map(),
            exchangeObjects: new Map(), externalPickables: [],
            busObjects: new Map(), busPickables: [],
            /** Only an organ owns a selectable surface. Other arrangements retain their translucent hulls. */
            regionHulls: [],
            securityPickables: [], securityGateObjects: new Map(), securityHaloMeshes: new Map(),
            diffGhostPickables: [], diffGhostObjects: new Map(),
            insideInterfacePickables: [], insideInterfaceObjects: new Map(),
            insideDiffGhostPickables: [], insideDiffGhostEntries: [],
            moduleInteriorFileTransforms: new Map(), fileInteriorFnTransforms: new Map(),
            fallbackCurves: new Map(), overlayPickables: [], labelPool: []
        };
    }

    /** Objects reused by every computation, so that frames allocate nothing. */
    function createScratch(THREE) {
        return {
            dummy: new THREE.Object3D(),
            tmpColor: new THREE.Color(),
            tmpVec: new THREE.Vector3(),
            tmpVecB: new THREE.Vector3(),
            tmpTan: new THREE.Vector3(),
            tmpOrtho: new THREE.Vector3(),
            upAxis: new THREE.Vector3(0, 1, 0),
            fwdAxis: new THREE.Vector3(0, 0, 1),
            raycaster: new THREE.Raycaster(),
            pointerNdc: new THREE.Vector2(),
            pointerDownPos: { x: 0, y: 0 },
            /** Smooth camera focus animation (cancelled immediately when the user orbits or drags). */
            cameraEase: { goalTarget: new THREE.Vector3(), goalPos: new THREE.Vector3(), active: false }
        };
    }

    /** Whether the file or function looked into is one the model knows. */
    function isInsideKnownUnit(ctx) {
        const idx = ctx.idx;
        if (!idx) return false;
        if (ctx.drillLevel === 'function') return Boolean(ctx.insideFunctionId) && idx.functionsById.has(ctx.insideFunctionId);
        return ctx.drillLevel === 'file' && Boolean(ctx.insideFileId) && idx.filesById.has(ctx.insideFileId);
    }

    function isInsideModeActive(ctx) {
        if (ctx.shellMode !== 'inside') return false;
        if (isInsideKnownUnit(ctx)) return true;
        return Boolean(ctx.insideModuleId) && ctx.organMeshes.has(/** @type {string} */ (ctx.insideModuleId));
    }

    function getSelectedModuleId(ctx) {
        const selection = ctx.selection;
        if (!selection) return null;
        const kind = selection.kind;
        if (kind === 'module') return selection.id;
        if (!selection.item) return null;
        if (kind === 'file' || kind === 'function' || kind === 'entryPoint') return selection.item.moduleId;
        if (kind === 'span' || kind === 'error' || kind === 'divergence') return resolvedModuleId(selection.item);
        return null;
    }

    /** The module a trace record was mapped to, or null. */
    function resolvedModuleId(item) {
        const res = item.resolution || item.target;
        return res && res.moduleId ? res.moduleId : null;
    }

    /** The identifier of the selection when it is of this kind, else null. */
    function selectedId(ctx, kind) {
        return ctx.selection && ctx.selection.kind === kind ? ctx.selection.id : null;
    }

    function isLayerFiltered(ctx) {
        return Boolean(ctx.baseLayerVisibility && ctx.baseLayerVisibility.layerFiltered);
    }

    /** Whether the revision comparison is shown with unchanged elements left out. */
    function isDiffFiltered(ctx) {
        return Boolean(ctx.revisionDiff && ctx.diffChangedOnly);
    }

    function moduleDiffOf(ctx, moduleId) {
        return ctx.revisionDiff ? ctx.revisionDiffIdx.byModuleId.get(moduleId) : null;
    }

    function fileDiffOf(ctx, file) {
        if (!ctx.revisionDiff) return null;
        return ctx.revisionDiffIdx.byFileId.get(file.id) || ctx.revisionDiffIdx.byFilePath.get(file.filePath);
    }

    function functionDiffOf(ctx, functionId) {
        return ctx.revisionDiff ? ctx.revisionDiffIdx.byFunctionId.get(functionId) : null;
    }

    /** The Development view's mark of a module ('modules'), a channel ('vessels') or an outside peer ('exchanges'), or null. */
    function developmentMark(ctx, kind, id) {
        return ctx.development ? ctx.development[kind].get(id) || null : null;
    }

    /** Whether the Development view dims this element: the view is on and the element is the same as the session baseline. */
    function developmentDimmed(ctx, kind, id) {
        return Boolean(ctx.development && !ctx.development[kind].has(id));
    }

    /** The colour of something added or modified between the compared revisions, or null. */
    function diffColor(diff, dark) {
        if (!diff || (diff.status !== 'added' && diff.status !== 'modified')) return null;
        const meta = M.DIFF_STATUS_META[diff.status];
        return dark ? meta.colorDark : meta.colorLight;
    }

    function nodeTransform(ctx, node, kind) {
        return M.resolveNodeTransform(node, kind, ctx.model, ctx.layout, ctx.idx);
    }

    function securityMeta(status) {
        return M.SECURITY_STATUS_META[status] || M.SECURITY_STATUS_META.partial;
    }

    Object.assign(P, {
        LIMITS, prefersReducedMotion, createRenderer, createContext, isInsideModeActive, getSelectedModuleId,
        selectedId, isLayerFiltered, isDiffFiltered, moduleDiffOf, fileDiffOf, functionDiffOf, diffColor,
        developmentMark, developmentDimmed, nodeTransform, securityMeta
    });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
