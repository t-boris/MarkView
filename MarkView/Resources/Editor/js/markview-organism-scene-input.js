// Pointer and keyboard input of the 3D scene: interaction mode, hover, click and double-click.
(function (/** @type {any} */ S) {
    'use strict';

    const P = S.parts;

    function isPanPrimary(ctx) {
        return ctx.interactionMode === 'pan' || ctx.spacePanActive;
    }

    function syncControlsInteraction(ctx) {
        const THREE = ctx.THREE;
        const panPrimary = isPanPrimary(ctx);
        const mouse = THREE.MOUSE || { ROTATE: 0, DOLLY: 1, PAN: 2 };
        ctx.controls.mouseButtons = {
            LEFT: panPrimary ? mouse.PAN : mouse.ROTATE,
            MIDDLE: mouse.DOLLY,
            RIGHT: panPrimary ? mouse.ROTATE : mouse.PAN
        };
        if (THREE.TOUCH) {
            ctx.controls.touches = {
                ONE: panPrimary ? THREE.TOUCH.PAN : THREE.TOUCH.ROTATE,
                TWO: THREE.TOUCH.DOLLY_PAN
            };
        }
        ctx.renderer.domElement.style.cursor = panPrimary ? 'grab' : 'default';
    }

    function isTyping(target) {
        const element = /** @type {HTMLElement} */ (target);
        const tag = element && element.tagName;
        return tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || Boolean(element && element.isContentEditable);
    }

    /** Hold Spacebar anywhere while viewing the 3D scene to temporarily switch to hand Pan mode. */
    function onWindowKeyDown(ctx, /** @type {KeyboardEvent} */ ev) {
        if (ctx.disposed || ctx.paused || ev.code !== 'Space' || ev.repeat) return;
        if (isTyping(ev.target) || !ctx.host.offsetParent) return;
        ctx.spacePanActive = true;
        syncControlsInteraction(ctx);
    }

    function onWindowKeyUp(ctx, /** @type {KeyboardEvent} */ ev) {
        if (ev.code !== 'Space' || !ctx.spacePanActive) return;
        ctx.spacePanActive = false;
        syncControlsInteraction(ctx);
    }

    /** @param {PointerEvent} ev */
    function stagePoint(ctx, ev) {
        const box = ctx.host.getBoundingClientRect();
        return { x: ev.clientX - box.left, y: ev.clientY - box.top };
    }

    function onPointerDown(ctx, ev) {
        ctx.pointerDownPos = { x: ev.clientX, y: ev.clientY };
        if (isPanPrimary(ctx) || ev.button === 2 || ev.shiftKey) {
            ctx.renderer.domElement.style.cursor = 'grabbing';
        }
    }

    function onPointerUp(ctx, ev) {
        const dx = ev.clientX - ctx.pointerDownPos.x;
        const dy = ev.clientY - ctx.pointerDownPos.y;
        ctx.renderer.domElement.style.cursor = isPanPrimary(ctx) ? 'grab' : 'default';
        if (ev.button !== 0) return; // Right/middle drag is pan/dolly, never select
        if (dx * dx + dy * dy > 25) return; // Dragged orbit/pan, not a click
        const hit = P.pickAtPointer(ctx, ev);
        const route = hit ? null : ctx.systems.hover(stagePoint(ctx, ev));
        if (route) { ctx.callbacks.onSystemMarker(route); return; }
        if (ctx.callbacks.onSelect) ctx.callbacks.onSelect(hit);
    }

    function onPointerMove(ctx, ev) {
        if (ev.buttons) return;
        const panPrimary = isPanPrimary(ctx);
        const hit = P.pickAtPointer(ctx, ev);
        const key = hit ? (hit.kind + ':' + hit.id) : '';
        const organChanged = key !== ctx.hoveredHitKey &&
            (key.indexOf('organ:') === 0 || ctx.hoveredHitKey.indexOf('organ:') === 0);
        ctx.hoveredHitKey = key;
        if (organChanged) P.syncRegionHullVisibility(ctx);
        const route = ctx.systems.hover(hit ? null : stagePoint(ctx, ev));
        ctx.renderer.domElement.style.cursor = panPrimary ? 'grab' : (hit || route ? 'pointer' : 'grab');
    }

    /**
     * In System overview, double-clicking a module's newly revealed interior file or function steps into
     * that Module level first (System -> Module -> File -> Function -> Source, DEC-022).
     */
    function drillTarget(ctx, hit) {
        if (P.isInsideModeActive(ctx) || (hit.kind !== 'file' && hit.kind !== 'function')) return hit;
        const parentMod = hit.item && hit.item.moduleId ? ctx.idx.modulesById.get(hit.item.moduleId) : null;
        return parentMod ? { kind: 'module', id: parentMod.id, item: parentMod } : hit;
    }

    function onDoubleClick(ctx, ev) {
        if (!ctx.idx) return;
        const hit = P.pickAtPointer(ctx, ev);
        if (!hit) return;
        const drillHit = drillTarget(ctx, hit);
        const callbacks = ctx.callbacks;
        if (callbacks.onDrillDeeper) {
            callbacks.onDrillDeeper(drillHit);
            return;
        }
        if (!callbacks.onEnterInside) return;
        if (drillHit.kind === 'module' && drillHit.id) {
            callbacks.onEnterInside(drillHit.id, drillHit.item);
        }
    }

    function onCameraMoveEnd(ctx) {
        if (ctx.suppressCameraNotify || !ctx.callbacks.onCameraChange) return;
        ctx.callbacks.onCameraChange(P.getCamera(ctx));
    }

    /** Listen on the canvas and the camera controls from the start, before anything is drawn. */
    function prepareControls(ctx) {
        syncControlsInteraction(ctx);
        // Prevent the context menu on a right-click drag, so panning never pops a native menu.
        ctx.renderer.domElement.addEventListener('contextmenu', function (ev) {
            ev.preventDefault();
        });
    }

    /** Attach the listeners; returns the removal of those that outlive the canvas. */
    function attachInput(ctx) {
        const canvas = ctx.renderer.domElement;
        ctx.controls.addEventListener('start', function () { P.cancelCameraEase(ctx); });
        const keyDown = function (ev) { onWindowKeyDown(ctx, ev); };
        const keyUp = function (ev) { onWindowKeyUp(ctx, ev); };
        window.addEventListener('keydown', keyDown);
        window.addEventListener('keyup', keyUp);
        canvas.addEventListener('pointerdown', function (ev) { onPointerDown(ctx, ev); });
        canvas.addEventListener('pointerup', function (ev) { onPointerUp(ctx, ev); });
        canvas.addEventListener('pointermove', function (ev) { onPointerMove(ctx, ev); });
        canvas.addEventListener('dblclick', function (ev) { onDoubleClick(ctx, ev); });
        ctx.controls.addEventListener('end', function () { onCameraMoveEnd(ctx); });
        return function () {
            window.removeEventListener('keydown', keyDown);
            window.removeEventListener('keyup', keyUp);
        };
    }

    Object.assign(P, { prepareControls, attachInput, syncControlsInteraction });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {});
