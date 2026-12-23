// Framing and moving the camera: fit, pan, zoom, restore, and easing to a focused element.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { resolveBodyBounds } = S.kit;

    function cancelCameraEase(ctx) {
        ctx.cameraEase.active = false;
    }

    /** Set the goal the frame loop eases the camera and its target towards. */
    function easeCameraTo(ctx, target, position) {
        ctx.cameraEase.goalTarget.set(target.x, target.y, target.z);
        ctx.cameraEase.goalPos.set(position.x, position.y, position.z);
        ctx.cameraEase.active = true;
    }

    /** @param {number} n */
    function round3(n) { return Math.round(n * 1000) / 1000; }

    function getCamera(ctx) {
        const point = p => ({ x: round3(p.x), y: round3(p.y), z: round3(p.z) });
        return { position: point(ctx.camera.position), target: point(ctx.controls.target), fov: round3(ctx.camera.fov) };
    }

    function includeBox(box, center, rx, ry, rz) {
        const { x, y, z } = center;
        box.minX = Math.min(box.minX, x - rx);
        box.maxX = Math.max(box.maxX, x + rx);
        box.minY = Math.min(box.minY, y - ry);
        box.maxY = Math.max(box.maxY, y + ry);
        box.minZ = Math.min(box.minZ, z - rz);
        box.maxZ = Math.max(box.maxZ, z + rz);
        box.found += 1;
    }

    function includeCube(box, center, half) {
        includeBox(box, center, half, half, half);
    }

    function includeBody(ctx, box) {
        const bounds = resolveBodyBounds(ctx.model, ctx.layout, ctx.idx);
        includeBox(box, bounds.center, bounds.radii.x, bounds.radii.y, bounds.radii.z);
    }

    function includeElements(ctx, box, layerFiltered) {
        ctx.organMeshes.forEach(function (entry) {
            if (entry.mesh.visible) includeCube(box, entry.tf.position, (entry.tf.radius || 2.5) + 1.5);
        });
        ctx.exchangeObjects.forEach(function (entry) {
            if (entry.nodeMesh && entry.nodeMesh.visible) includeBox(box, entry.pos, 4.8, 3.6, 2.4);
        });
        if (ctx.groups.diffGhost.visible) {
            ctx.diffGhostObjects.forEach(function (entry) { includeCube(box, entry.pos, entry.radius + 1.4); });
        }
        if (!layerFiltered) return;
        ctx.busObjects.forEach(function (entry) {
            if (entry.hub.visible) includeCube(box, entry.pos, entry.radius + 1);
        });
    }

    /** The box of what is visible; with nothing visible, the security gates, else the whole body. */
    function visibleBounds(ctx, layerFiltered, diffFiltered) {
        const box = {
            minX: Infinity, maxX: -Infinity, minY: Infinity, maxY: -Infinity, minZ: Infinity, maxZ: -Infinity, found: 0
        };
        if (!layerFiltered && !diffFiltered) includeBody(ctx, box);
        includeElements(ctx, box, layerFiltered);
        if (box.found === 0 && ctx.groups.security.visible) {
            ctx.securityGateObjects.forEach(function (entry) {
                if (entry.ringMesh && !entry.ringMesh.visible) return;
                includeBox(box, entry.pos, 2.8, 2.8, 2.4);
            });
        }
        if (box.found === 0) includeBody(ctx, box);
        return box;
    }

    /** The target and camera position that make the box fill the viewport. */
    function framing(camera, box, padding) {
        const target = {
            x: (box.minX + box.maxX) * 0.5,
            y: (box.minY + box.maxY) * 0.5,
            z: (box.minZ + box.maxZ) * 0.5
        };
        const halfX = Math.max(4.5, (box.maxX - box.minX) * 0.5);
        const halfY = Math.max(4.5, (box.maxY - box.minY) * 0.5);
        const halfZ = Math.max(3.5, (box.maxZ - box.minZ) * 0.5);

        const vFov = (camera.fov * Math.PI) / 180;
        const aspect = Math.max(0.45, camera.aspect || 1.35);
        const hFov = 2 * Math.atan(Math.tan(vFov * 0.5) * aspect);
        const distV = (halfY + halfZ * 0.35) / Math.tan(vFov * 0.5);
        const distH = (halfX + halfZ * 0.35) / Math.tan(hFov * 0.5);
        const dist = Math.max(14, Math.max(distV, distH) * padding);
        const position = { x: target.x + dist * 0.14, y: target.y + dist * 0.16, z: target.z + dist * 0.98 };
        return { target, position };
    }

    /** Draw a camera that was moved at once, without reporting it back as the person's own move. */
    function settleCamera(ctx) {
        ctx.controls.update();
        ctx.camera.updateMatrixWorld();
        ctx.suppressCameraNotify = false;
        P.updateLOD(ctx, true);
        P.updateProjectedLabels(ctx);
    }

    /**
     * Compute tight framing bounds for currently visible elements (filtered layers or full organism)
     * and either ease smoothly or snap the camera so the visible region fills the viewport (DEC-022).
     * @param {any} ctx
     * @param {boolean=} animated
     */
    function focusVisibleRegion(ctx, animated) {
        if (!ctx.model) return;
        const layerFiltered = P.isLayerFiltered(ctx);
        const diffFiltered = P.isDiffFiltered(ctx);
        const box = visibleBounds(ctx, layerFiltered, diffFiltered);
        const goal = framing(ctx.camera, box, (layerFiltered || diffFiltered) ? 1.26 : 1.15);

        if (animated && !P.prefersReducedMotion()) {
            easeCameraTo(ctx, goal.target, goal.position);
            return;
        }
        cancelCameraEase(ctx);
        ctx.suppressCameraNotify = true;
        ctx.controls.target.set(goal.target.x, goal.target.y, goal.target.z);
        ctx.camera.position.set(goal.position.x, goal.position.y, goal.position.z);
        settleCamera(ctx);
    }

    function fitCamera(ctx) {
        if (!ctx.model) return;
        if (P.isInsideModeActive(ctx)) {
            focusDrillTarget(ctx);
            return;
        }
        focusVisibleRegion(ctx, false);
    }

    /** The goal of the running ease, or else where the camera and its target are now. */
    function cameraBase(ctx) {
        const ease = ctx.cameraEase;
        return {
            target: ease.active ? ease.goalTarget.clone() : ctx.controls.target.clone(),
            position: ease.active ? ease.goalPos.clone() : ctx.camera.position.clone()
        };
    }

    /**
     * Smoothly pan the camera and target in screen space (dx > 0 moves view right, dy > 0 moves view up).
     * @param {any} ctx
     * @param {number} dxFraction
     * @param {number} dyFraction
     */
    function panBy(ctx, dxFraction, dyFraction) {
        const THREE = ctx.THREE;
        const base = cameraBase(ctx);
        const dist = Math.max(10, base.position.distanceTo(base.target));
        const step = dist * 0.24;

        ctx.camera.updateMatrixWorld();
        const right = new THREE.Vector3().setFromMatrixColumn(ctx.camera.matrixWorld, 0).normalize();
        const up = new THREE.Vector3().setFromMatrixColumn(ctx.camera.matrixWorld, 1).normalize();
        const delta = new THREE.Vector3()
            .addScaledVector(right, (Number(dxFraction) || 0) * step)
            .addScaledVector(up, (Number(dyFraction) || 0) * step);

        ctx.cameraEase.goalTarget.copy(base.target).add(delta);
        ctx.cameraEase.goalPos.copy(base.position).add(delta);
        ctx.cameraEase.active = true;
    }

    /**
     * Smoothly zoom camera toward/away from target (factor < 1 zooms in, > 1 zooms out).
     * @param {any} ctx
     * @param {number} factor
     */
    function zoomBy(ctx, factor) {
        const controls = ctx.controls;
        const f = Math.max(0.4, Math.min(2.5, Number(factor) || 1));
        const base = cameraBase(ctx);
        const offset = new ctx.THREE.Vector3().subVectors(base.position, base.target);
        const curDist = Math.max(controls.minDistance, offset.length());
        const nextDist = Math.max(controls.minDistance * 1.4, Math.min(controls.maxDistance * 0.9, curDist * f));
        offset.normalize().multiplyScalar(nextDist);
        ctx.cameraEase.goalTarget.copy(base.target);
        ctx.cameraEase.goalPos.copy(base.target).add(offset);
        ctx.cameraEase.active = true;
    }

    /**
     * Restore saved snapshot camera without triggering an immediate write-back loop.
     * @param {any} ctx
     * @param {any} cam
     */
    function setCamera(ctx, cam) {
        if (!cam || !cam.position || !cam.target) {
            fitCamera(ctx);
            return;
        }
        cancelCameraEase(ctx);
        ctx.suppressCameraNotify = true;
        ctx.camera.position.set(Number(cam.position.x ?? 0), Number(cam.position.y ?? 20), Number(cam.position.z ?? 52));
        ctx.controls.target.set(Number(cam.target.x) || 0, Number(cam.target.y) || 0, Number(cam.target.z) || 0);
        if (cam.fov && Number(cam.fov) >= 20 && Number(cam.fov) <= 95) {
            ctx.camera.fov = Number(cam.fov);
            ctx.camera.updateProjectionMatrix();
        }
        settleCamera(ctx);
    }

    /**
     * Gently ease camera toward a 3D focus target without fighting OrbitControls.
     * @param {any} ctx
     * @param {{ x: number, y: number, z: number }} pt
     * @param {number} radius
     */
    function easeFocusTo(ctx, pt, radius) {
        const offset = new ctx.THREE.Vector3().subVectors(ctx.camera.position, ctx.controls.target);
        if (offset.lengthSq() < 0.01) offset.set(0.3, 0.25, 1);
        offset.normalize();
        const desiredDist = Math.max(12, Math.min(48, (radius || 4) * 5.2));
        easeCameraTo(ctx, pt, {
            x: pt.x + offset.x * desiredDist,
            y: pt.y + offset.y * desiredDist,
            z: pt.z + offset.z * desiredDist
        });
    }

    /** @param {string} moduleId */
    function focusModule(ctx, moduleId) {
        if (!moduleId) return;
        const entry = ctx.organMeshes.get(moduleId);
        if (entry) easeFocusTo(ctx, entry.tf.position, entry.tf.radius);
    }

    /** How far the camera stands for a sphere to fit the narrower side of the view. */
    function fitDistance(camera, radius, padding, farthest) {
        const vFov = (camera.fov * Math.PI) / 180;
        const aspect = Math.max(0.55, camera.aspect || 1.35);
        const hFov = 2 * Math.atan(Math.tan(vFov * 0.5) * aspect);
        const minHalfFov = Math.min(vFov, hFov) * 0.5;
        return Math.max(10.5, Math.min(farthest, (radius / Math.tan(minHalfFov)) * padding));
    }

    /**
     * Center the camera closely onto a module's expanded interior in Inside Only mode.
     * @param {any} ctx
     * @param {string} moduleId
     */
    function focusInsideModule(ctx, moduleId) {
        if (!moduleId) return;
        const entry = ctx.organMeshes.get(moduleId);
        if (!entry) return;
        const p = entry.tf.position;
        const expandedRadius = Math.max(4.4, (entry.tf.radius || 3.2) * 1.56);
        const dist = fitDistance(ctx.camera, expandedRadius, 1.32, 48);
        easeCameraTo(ctx, p, { x: p.x + dist * 0.22, y: p.y + dist * 0.20, z: p.z + dist * 0.95 });
    }

    function focusInsideFunction(ctx) {
        if (ctx.drillLevel !== 'function' || !ctx.insideFunctionId) return false;
        const fnTf = ctx.fileInteriorFnTransforms.get(ctx.insideFunctionId);
        if (!fnTf) return false;
        const bounds = ctx.activeInsideShellBounds;
        const dist = bounds ? Math.max(9.5, bounds.radius * 2.1) : 11;
        const p = fnTf.position;
        easeCameraTo(ctx, p, { x: p.x + dist * 0.22, y: p.y + dist * 0.18, z: p.z + dist * 0.95 });
        return true;
    }

    /**
     * Center camera smoothly onto the currently active drill-down level (Module, File, or Function) (DEC-021).
     */
    function focusDrillTarget(ctx) {
        if (focusInsideFunction(ctx)) return;
        const bounds = ctx.activeInsideShellBounds;
        if (bounds) {
            const p = bounds.center;
            const dist = fitDistance(ctx.camera, bounds.radius * 1.24, 1.24, 50);
            easeCameraTo(ctx, p, { x: p.x + dist * 0.20, y: p.y + dist * 0.18, z: p.z + dist * 0.96 });
            return;
        }
        if (ctx.insideModuleId) focusInsideModule(ctx, ctx.insideModuleId);
    }

    /** @param {string} portId */
    function focusShellInterface(ctx, portId) {
        if (!portId) return;
        const entry = ctx.insideInterfaceObjects.get(portId);
        if (entry) easeFocusTo(ctx, entry.pos, 3.4);
    }

    /** @param {string} exchangeId */
    function focusExternalExchange(ctx, exchangeId) {
        if (!exchangeId) return;
        const entry = ctx.exchangeObjects.get(exchangeId);
        if (entry) easeFocusTo(ctx, entry.pos, 4.5);
    }

    /** @param {string} exchangeId */
    function focusSecurityBoundary(ctx, exchangeId) {
        if (!exchangeId) return;
        const gate = ctx.securityGateObjects.get(exchangeId);
        if (gate) {
            easeFocusTo(ctx, gate.pos, 4.2);
            return;
        }
        focusExternalExchange(ctx, exchangeId);
    }

    /** @param {string} moduleId */
    function focusRemovedModule(ctx, moduleId) {
        if (!moduleId) return;
        const entry = ctx.diffGhostObjects.get(moduleId);
        if (entry) easeFocusTo(ctx, entry.pos, entry.radius);
    }

    /** Where a file cell is drawn now, inside a module or in the overview. */
    function drawnFileTransform(ctx, file) {
        const inside = P.isInsideModeActive(ctx);
        if (inside && ctx.drillLevel === 'module' && ctx.moduleInteriorFileTransforms.has(file.id)) {
            return ctx.moduleInteriorFileTransforms.get(file.id);
        }
        const tf = P.nodeTransform(ctx, file, 'file');
        if (!inside || !ctx.insideModuleId || file.moduleId !== ctx.insideModuleId) return tf;
        const modEntry = ctx.organMeshes.get(ctx.insideModuleId);
        return modEntry ? M.expandInteriorTransform(tf, modEntry.tf.position, 1.38, 1.28) : tf;
    }

    /** @param {string} fileId */
    function focusFile(ctx, fileId) {
        if (!fileId || !ctx.model || !ctx.idx) return;
        const file = ctx.idx.filesById.get(fileId);
        if (!file) return;
        const tf = drawnFileTransform(ctx, file);
        if (tf && tf.position) easeFocusTo(ctx, tf.position, Math.max(2.2, (tf.radius || 1) * 1.45));
    }

    /** @param {string} vesselId */
    function focusVessel(ctx, vesselId) {
        if (!vesselId) return;
        const entry = ctx.vesselObjects.get(vesselId);
        if (entry && entry.curve) {
            const mid = entry.curve.getPoint(0.5);
            easeFocusTo(ctx, { x: mid.x, y: mid.y, z: mid.z }, 5.5);
        }
    }

    /** @param {string} busId */
    function focusMessageBus(ctx, busId) {
        const entry = ctx.busObjects.get(busId);
        if (entry) easeFocusTo(ctx, entry.pos, entry.radius + 6);
    }

    Object.assign(P, {
        cancelCameraEase, getCamera, focusVisibleRegion, fitCamera, panBy, zoomBy, setCamera, focusModule,
        focusInsideModule, focusDrillTarget, focusShellInterface, focusExternalExchange, focusSecurityBoundary,
        focusRemovedModule, focusFile, focusVessel, focusMessageBus
    });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
