// Living Biological Anatomy 3D Organism WebGL Scene using offline vendored Three.js
// (`vendor/js/three.bundle.js`, DEC-005, DEC-012, DEC-013, DEC-014, REQ-002, REQ-005, REQ-006).
// Renders a translucent outer body dermis hull, dorsal cartilage spine with vertebral discs,
// one solid per system for modules and organ shells, double-membrane living cells & organelles,
// protocol-distinct transport vessels (nerves, braided bridges, pulsing arteries, lymphatic conduits,
// nutrient ducts), extracellular inbound/outbound world exchanges across the outer membrane,
// continuous code-driven physiological flow packets, and OTLP playback/comparison overlays.
//
// This file loads Three.js, puts a scene together and runs its frames. The parts of the scene live in
// `markview-organism-scene-*.js`; they share the context object made by `markview-organism-scene-context.js`.
(function (/** @type {any} */ S) {
    'use strict';

    const P = S.parts;
    const { createCanvasFallback } = S.kit;

    /** @type {Promise<any>|null} */
    let threePromise = null;

    /**
     * Lazily load vendored Three.js + OrbitControls once (offline, no CDN).
     * @returns {Promise<any>}
     */
    function loadThree() {
        if (window['MVThree']) return Promise.resolve(window['MVThree']);
        if (threePromise) return threePromise;
        threePromise = new Promise(function (resolve, reject) {
            const script = document.createElement('script');
            script.src = 'vendor/js/three.bundle.js';
            script.onload = function () {
                if (window['MVThree']) resolve(window['MVThree']);
                else reject(new Error('MVThree bundle did not initialize'));
            };
            script.onerror = function () {
                threePromise = null;
                reject(new Error('vendor/js/three.bundle.js failed to load'));
            };
            document.head.appendChild(script);
        });
        return threePromise;
    }

    function easeCamera(ctx, dtSec) {
        const ease = ctx.cameraEase;
        if (!ease.active) return;
        const k = P.prefersReducedMotion() ? 1 : Math.min(1, dtSec * 5.5);
        ctx.controls.target.lerp(ease.goalTarget, k);
        ctx.camera.position.lerp(ease.goalPos, k);
        if (ctx.controls.target.distanceToSquared(ease.goalTarget) < 0.04 &&
            ctx.camera.position.distanceToSquared(ease.goalPos) < 0.08) {
            ease.active = false;
        }
    }

    function drawFrame(ctx, nowMs) {
        const dtMs = Math.max(1, Math.min(100, nowMs - ctx.lastFrameMs));
        const dtSec = dtMs * 0.001;
        ctx.lastFrameMs = nowMs;
        ctx.fpsSmooth = ctx.fpsSmooth * 0.9 + (1000 / dtMs) * 0.1;

        easeCamera(ctx, dtSec);
        ctx.controls.update();
        const elapsedSec = nowMs * 0.001;
        if (!P.prefersReducedMotion()) {
            ctx.dust.points.rotation.y = elapsedSec * 0.012;
            ctx.dust.points.rotation.x = Math.sin(elapsedSec * 0.008) * 0.035;
        }
        const vital = P.updateVitalFlowPackets(ctx, dtSec, nowMs);
        P.updateOrganShaders(ctx, elapsedSec, dtSec, vital);
        P.updateLOD(ctx, false);
        P.faceRingsToCamera(ctx);
        ctx.renderer.render(ctx.scene, ctx.camera);
        P.updateProjectedLabels(ctx, true);
    }

    function resize(ctx) {
        if (ctx.disposed) return;
        const w = Math.max(100, ctx.host.clientWidth || 640);
        const h = Math.max(100, ctx.host.clientHeight || 400);
        ctx.camera.aspect = w / h;
        ctx.camera.updateProjectionMatrix();
        ctx.renderer.setSize(w, h, false);
    }

    /** Start and stop the frames of one scene. */
    function frameLoop(ctx) {
        function tick(nowMs) {
            if (ctx.disposed || ctx.paused) return;
            ctx.rafId = requestAnimationFrame(tick);
            drawFrame(ctx, nowMs);
        }
        return {
            pause: function () {
                ctx.paused = true;
                if (ctx.rafId) {
                    cancelAnimationFrame(ctx.rafId);
                    ctx.rafId = 0;
                }
            },
            resume: function () {
                if (ctx.disposed) return;
                if (!ctx.paused && ctx.rafId) return;
                ctx.paused = false;
                resize(ctx);
                ctx.lastFrameMs = performance.now();
                ctx.rafId = requestAnimationFrame(tick);
            }
        };
    }

    function detach(ctx) {
        const canvas = ctx.renderer.domElement;
        if (canvas.parentElement) canvas.parentElement.removeChild(canvas);
        ctx.routeLayer.remove();
        ctx.systems.remove();
        if (ctx.labelLayer.parentElement) ctx.labelLayer.parentElement.removeChild(ctx.labelLayer);
    }

    function dispose(ctx, parts) {
        ctx.disposed = true;
        parts.loop.pause();
        parts.removeKeyListeners();
        if (parts.observer) parts.observer.disconnect();
        ctx.controls.dispose();
        P.disposeGroups(ctx);
        P.disposeResources(ctx);
        detach(ctx);
    }

    /**
     * Create the full Three.js Living Biological Anatomy 3D Scene (DEC-012, DEC-013, DEC-014, DEC-017).
     * @param {HTMLElement} host
     * @param {{ onSelect?: (hit: any) => void, onMessageMarker?: (marker: string|number) => void, onSystemMarker: (bundle: any) => void, onEnterInside?: (moduleId: string, mod: any) => void, onDrillDeeper?: (hit: any) => void, onCameraChange?: (cam: any) => void, onVitalTick?: (step: any) => void }} callbacks
     */
    function createScene(host, callbacks) {
        const THREE = window['MVThree'];
        if (!THREE) return createCanvasFallback(host, callbacks);
        const renderer = P.createRenderer(THREE);
        if (!renderer) return createCanvasFallback(host, callbacks);

        const ctx = P.createContext(host, callbacks, renderer);
        P.createCamera(ctx);
        P.prepareControls(ctx);
        P.buildStage(ctx);

        const parts = { removeKeyListeners: P.attachInput(ctx), loop: frameLoop(ctx), observer: null };
        parts.observer = typeof ResizeObserver === 'function' ? new ResizeObserver(function () { resize(ctx); }) : null;
        if (parts.observer) parts.observer.observe(host);

        P.applyTheme(ctx);
        resize(ctx);
        parts.loop.resume();

        return Object.assign(P.sceneApi(ctx), {
            pause: parts.loop.pause,
            resume: parts.loop.resume,
            resize: function () { resize(ctx); },
            dispose: function () { dispose(ctx, parts); }
        });
    }

    Object.assign(S, {
        loadThree: loadThree,
        createScene: createScene
    });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {});
