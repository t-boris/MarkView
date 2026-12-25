// Raycasting for click or hover inspection across all biological layers.
(function (/** @type {any} */ S) {
    'use strict';

    const P = S.parts;

    /** The record of the first mesh of a list under the pointer, or null. */
    function firstHit(ctx, objects, onlyVisible) {
        const candidates = onlyVisible ? objects.filter(function (c) { return c.visible; }) : objects;
        if (!candidates.length) return null;
        const hits = ctx.raycaster.intersectObjects(candidates, false);
        return hits.length ? hits[0].object.userData : null;
    }

    /** A hit of the kind its record names, or of the given one. */
    function hitOf(record, kind) {
        return record ? { kind: kind || record.hitKind, id: record.id, item: record.item } : null;
    }

    function organShellHit(ctx, accepts) {
        if (!P.showOrganShells(ctx) || !ctx.groups.region.visible) return null;
        const surfaces = ctx.regionHulls
            .filter(h => h.region.kind === 'organ' && h.mesh.visible && accepts(h))
            .map(h => h.mesh);
        const record = firstHit(ctx, surfaces, false);
        return record ? { kind: 'organ', id: record.regionId } : null;
    }

    /**
     * Evidence-backed solid organs win first even if a legacy unassigned hull wraps around them.
     */
    function pickSolidShell(ctx) {
        return organShellHit(ctx, h => !h.unresolved && h.mesh.material.opacity === 1);
    }

    /** Unassigned cluster in overview mode (translucent, never beats evidence-backed organs). */
    function pickUnassignedShell(ctx) {
        if (P.isLayerFiltered(ctx)) return null;
        return organShellHit(ctx, h => Boolean(h.unresolved));
    }

    /** Nothing inside a glass shell was under the pointer: the organ itself is. */
    function pickGlassShell(ctx) {
        return organShellHit(ctx, h => h.mesh.material.opacity < 1);
    }

    /** OTLP execution markers (error spores, divergence beacons, pulses). */
    function pickOverlay(ctx) {
        if (!ctx.groups.overlay.visible) return null;
        const u = firstHit(ctx, ctx.overlayPickables, false);
        return u ? { kind: u.hitKind, id: u.id, side: u.side || null, item: u.item } : null;
    }

    /** Security Boundary Shield Gates (when the Security layer is active, DEC-019). */
    function pickSecurityGate(ctx) {
        if (!ctx.groups.security.visible) return null;
        return hitOf(firstHit(ctx, ctx.securityPickables, true), 'securityBoundary');
    }

    /** Removed-module Crimson Ghosts during a Revision Diff (DEC-020). */
    function pickDiffGhost(ctx) {
        if (!ctx.groups.diffGhost.visible) return null;
        return hitOf(firstHit(ctx, ctx.diffGhostPickables, false), 'removedModule');
    }

    /** Inside-mode interface dock ports and removed file or function ghosts (DEC-021). */
    function pickInsideShell(ctx) {
        if (!ctx.groups.insideShell.visible) return null;
        return hitOf(firstHit(ctx, ctx.insideInterfacePickables, false), 'shellInterface') ||
            hitOf(firstHit(ctx, ctx.insideDiffGhostPickables, false), null);
    }

    /** External world exchange nodes and visible boundary ingestion or secretion streams. */
    function pickExternal(ctx) {
        if (!ctx.groups.external.visible) return null;
        return hitOf(firstHit(ctx, ctx.externalPickables, true), 'externalExchange');
    }

    function pickBus(ctx) {
        if (!ctx.groups.bus.visible) return null;
        return hitOf(firstHit(ctx, ctx.busPickables, true), 'messageBus');
    }

    function portHit(port) {
        if (port && port.ep) {
            return { kind: 'entryPoint', id: port.ep.id, item: Object.assign({ moduleId: port.mod.id }, port.ep) };
        }
        if (port && port.exchange) {
            return { kind: 'externalExchange', id: port.exchange.id, item: port.exchange };
        }
        return null;
    }

    /** Membrane entry ports; passive vessel pores are ignored, so vessel and organ clicks win. */
    function pickPort(ctx) {
        const mesh = ctx.inst.port;
        if (!mesh.visible || mesh.count <= 0) return null;
        const hits = ctx.raycaster.intersectObject(mesh, false);
        for (let i = 0; i < hits.length; i++) {
            const instId = hits[i].instanceId;
            if (typeof instId !== 'number') continue;
            const hit = portHit(ctx.activePortList[instId]);
            if (hit) return hit;
        }
        return null;
    }

    /** The item behind the first instance of a pool under the pointer. */
    function instanceHit(ctx, mesh, list, kind) {
        if (!mesh.visible || mesh.count <= 0) return null;
        const hits = ctx.raycaster.intersectObject(mesh, false);
        if (!hits.length || typeof hits[0].instanceId !== 'number') return null;
        const item = list[hits[0].instanceId];
        return item ? { kind: kind, id: item.id, item: item } : null;
    }

    /** A file cell, by its core or its translucent membrane. */
    function pickFileCell(ctx) {
        return instanceHit(ctx, ctx.inst.file, ctx.activeFileList, 'file') ||
            instanceHit(ctx, ctx.inst.fileMembrane, ctx.activeFileList, 'file');
    }

    /**
     * Inside Module level puts file cells first, so inner function dots never take over file selection and
     * drill-down; at File or Function level (and in Peel and Shell) function organelles come first (DEC-022).
     */
    function pickCell(ctx) {
        if (P.isInsideModeActive(ctx) && ctx.drillLevel === 'module') return pickFileCell(ctx);
        return instanceHit(ctx, ctx.inst.fn, ctx.activeFnList, 'function') || pickFileCell(ctx);
    }

    /** Expanded file-to-file vessels. */
    function pickFileVessel(ctx) {
        const group = ctx.groups.fileVessel;
        if (!group.visible) return null;
        return hitOf(firstHit(ctx, group.children, false), 'fileDependency');
    }

    /** Aggregated organ-to-organ protocol vessels and static import threads (visible only). */
    function pickVessel(ctx) {
        const group = ctx.groups.vessel;
        if (!group.visible) return null;
        return hitOf(firstHit(ctx, group.children, true), 'vessel');
    }

    /** Module membranes never take clicks in Inside mode, even while the shell outline is visible. */
    function pickModule(ctx) {
        if (P.isInsideModeActive(ctx)) return null;
        return hitOf(firstHit(ctx, ctx.groups.organ.children, true), 'module');
    }

    /** The foundation backbone: spine, rings and anchored ribs (DEC-018). */
    function pickBackbone(ctx) {
        if (P.isInsideModeActive(ctx) || !ctx.groups.body.visible || !ctx.showBackbone) return null;
        return firstHit(ctx, ctx.spinePickables, true)
            ? { kind: 'backbone', id: 'backbone:spine', item: { id: 'backbone:spine' } }
            : null;
    }

    /** The layers in the order the pointer meets them. */
    const PICKERS = [
        pickSolidShell, pickOverlay, pickSecurityGate, pickDiffGhost, pickInsideShell, pickExternal, pickBus, pickPort,
        pickCell, pickFileVessel, pickVessel, pickUnassignedShell, pickModule, pickBackbone, pickGlassShell
    ];

    /**
     * @param {any} ctx
     * @param {PointerEvent} ev
     */
    function pickAtPointer(ctx, ev) {
        const rect = ctx.renderer.domElement.getBoundingClientRect();
        if (!rect.width || !rect.height) return null;
        ctx.pointerNdc.x = ((ev.clientX - rect.left) / rect.width) * 2 - 1;
        ctx.pointerNdc.y = -((ev.clientY - rect.top) / rect.height) * 2 + 1;
        ctx.raycaster.setFromCamera(ctx.pointerNdc, ctx.camera);
        ctx.raycaster.params.Line.threshold = P.isInsideModeActive(ctx) ? 0.65 : 0.45;
        for (const pick of PICKERS) {
            const hit = pick(ctx);
            if (hit) return hit;
        }
        return null;
    }

    Object.assign(P, { pickAtPointer });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {});
