// How strongly the built meshes are drawn for the current selection, atlas layer and revision
// comparison, and which instanced decorations (ports, cilia, valves) stay on screen.
(function (/** @type {any} */ S) {
    'use strict';

    const P = S.parts;

    function emphasisFlags(ctx) {
        return {
            selModId: P.getSelectedModuleId(ctx),
            selVesselId: P.selectedId(ctx, 'vessel'),
            selExId: P.selectedId(ctx, 'externalExchange'),
            isSelBackbone: Boolean(ctx.selection && ctx.selection.kind === 'backbone'),
            layerFiltered: P.isLayerFiltered(ctx)
        };
    }

    function applyLayerEmphasisToStaticMeshes(ctx) {
        const flags = emphasisFlags(ctx);
        emphasizeBody(ctx, flags);
        ctx.vesselObjects.forEach(function (entry) { emphasizeVessel(ctx, entry, flags); });
        ctx.exchangeObjects.forEach(function (entry, exId) { emphasizeExchange(ctx, entry, exId, flags); });
        P.syncMessageBusVisibility(ctx);
        syncFilteredInstancedDecorations(ctx);
        ctx.mats.valve.opacity = 0.72;
        ctx.mats.cilia.opacity = 0.78;
        P.applyShellModeVisibility(ctx);
    }

    function emphasizeBody(ctx, flags) {
        if (ctx.dermisMat) {
            ctx.dermisMat.uniforms.uOpacity.value = ctx.layerVisibility.dermisEmphasis;
        }
        const spineAllowedByFilter = !flags.layerFiltered || (ctx.baseLayerVisibility.spineEmphasis > 0.05);
        const model = ctx.model;
        const hasBody = !(model && model.anatomy && model.anatomy.noBody);
        const spineVis = ctx.showBackbone && spineAllowedByFilter && hasBody;
        const spineOp = flags.isSelBackbone ? 1.0 : ctx.layerVisibility.spineEmphasis;
        if (ctx.spineMat) {
            ctx.spineMat.uniforms.uOpacity.value = spineOp;
        }
        if (ctx.spineMesh) ctx.spineMesh.visible = spineVis;
        emphasizeBackboneRings(ctx, flags, { visible: spineVis, opacity: spineOp });
    }

    function emphasizeBackboneRings(ctx, flags, spine) {
        ctx.spineRibMats.forEach(function (rm) {
            rm.opacity = (flags.isSelBackbone ? 0.78 : 0.34) * spine.opacity;
        });
        ctx.spineRibMeshes.forEach(function (rmesh) {
            rmesh.visible = spine.visible;
        });
        const vertebrae = ctx.spineVertebraInstanced;
        if (!vertebrae) return;
        vertebrae.visible = spine.visible;
        if (vertebrae.material) {
            vertebrae.material.opacity = (flags.isSelBackbone ? 0.94 : 0.62) * spine.opacity;
        }
    }

    /** Whether a revision comparison changed this vessel or a module at one of its ends. */
    function vesselDiffState(ctx, vessel) {
        const chDiff = ctx.revisionDiff ? ctx.revisionDiffIdx.byVesselId.get(vessel.id) : null;
        const srcDiff = P.moduleDiffOf(ctx, vessel.sourceModuleId);
        const dstDiff = P.moduleDiffOf(ctx, vessel.targetModuleId);
        const touchesChangedMod = Boolean(
            (srcDiff && srcDiff.status !== 'unchanged') ||
            (dstDiff && dstDiff.status !== 'unchanged') ||
            chDiff
        );
        return { chDiff, touchesChangedMod };
    }

    function emphasizeVessel(ctx, entry, flags) {
        const vesselId = entry.vessel.id;
        const state = vesselDiffState(ctx, entry.vessel);
        state.isSelected = flags.selVesselId === vesselId;
        const visible = vesselVisible(ctx, entry, state, flags);
        entry.obj.visible = visible;
        entry.extraObjs.forEach(function (exObj) { exObj.visible = visible; });

        const emphasis = ctx.layerVisibility.vesselEmphasis[vesselId];
        const emph = emphasis !== undefined ? emphasis : 1.0;
        let baseOp = vesselBaseOpacity(ctx, entry, state, flags);
        if (ctx.litState && ctx.litState.vesselIds.has(vesselId)) baseOp = 0.98;
        const finalOp = Math.max(0.06, baseOp * emph);
        entry.obj.material.opacity = finalOp;
        entry.extraObjs.forEach(function (exObj) {
            if (exObj.material) exObj.material.opacity = Math.max(0.05, finalOp * 0.82);
        });
    }

    /**
     * When a layer filter is active, hide vessels between two hidden modules while keeping
     * ALL vessels with at least one visible endpoint (including dangling links radiating outward, DEC-022).
     */
    function vesselVisible(ctx, entry, state, flags) {
        const visibleByDiff = !ctx.revisionDiff || !ctx.diffChangedOnly || state.touchesChangedMod || state.isSelected;
        const visibleByLayer = !flags.layerFiltered || Boolean(ctx.baseLayerVisibility.vesselActive[entry.vessel.id]) || state.isSelected;
        return (!entry.isStaticImport || ctx.showStaticImports || state.isSelected) && visibleByDiff && visibleByLayer;
    }

    function vesselBaseOpacity(ctx, entry, state, flags) {
        if (state.isSelected) return 0.98;
        if (ctx.revisionDiff && state.chDiff) return 0.94;
        // The Development view: a channel derived from a differing file stands out, the others step back.
        if (P.developmentMark(ctx, 'vessels', entry.vessel.id)) return 0.94;
        if (ctx.development) return 0.12;
        if (ctx.revisionDiff && !state.touchesChangedMod) return 0.12;
        const [staticImport, runtime] = vesselOpacityPair(ctx, entry, flags);
        return entry.isStaticImport ? staticImport : runtime;
    }

    /** The opacities of a static import and of a runtime channel that no revision change singles out. */
    function vesselOpacityPair(ctx, entry, flags) {
        if (flags.selVesselId) return [0.08, 0.14];
        if (isDangling(ctx, entry, flags)) return [0.34, 0.72];
        if (touchesSelection(entry, flags) && ctx.fileVesselObjects.size > 0) return [0.16, 0.24];
        return [0.36, entry.isInferred ? 0.62 : 0.74];
    }

    function isDangling(ctx, entry, flags) {
        const dangling = flags.layerFiltered && ctx.baseLayerVisibility.vesselDangling;
        return Boolean(dangling && dangling[entry.vessel.id]);
    }

    function touchesSelection(entry, flags) {
        const selModId = flags.selModId;
        return selModId && (entry.vessel.sourceModuleId === selModId || entry.vessel.targetModuleId === selModId);
    }

    function exchangeShownByDiff(ctx, entry, exId, flags) {
        if (!P.isDiffFiltered(ctx)) return true;
        const exDiff = ctx.revisionDiffIdx.byExchangeId.get(exId);
        const touchesChangedMod = (entry.exchange.connectedModuleIds || []).some(function (mid) {
            const md = ctx.revisionDiffIdx.byModuleId.get(mid);
            return md && md.status !== 'unchanged';
        });
        return Boolean(exDiff || touchesChangedMod || flags.selExId === exId);
    }

    function emphasizeExchange(ctx, entry, exId, flags) {
        const visibleByDiff = exchangeShownByDiff(ctx, entry, exId, flags);
        const nodeVisByLayer = !flags.layerFiltered || Boolean(ctx.baseLayerVisibility.exchangeActive[exId]) || flags.selExId === exId;
        const nodeVis = visibleByDiff && nodeVisByLayer;
        if (entry.nodeMesh) entry.nodeMesh.visible = nodeVis;
        if (entry.ringMesh) entry.ringMesh.visible = nodeVis;
        showExchangeStreams(ctx, entry, { visibleByDiff, nodeVis, layerFiltered: flags.layerFiltered });

        const layerEmphasis = ctx.layerVisibility.exchangeEmphasis[exId];
        const emph = nodeVisByLayer ? (layerEmphasis !== undefined ? layerEmphasis : 1.0) : 0.72;
        const boost = flags.selExId === exId ? 1.0 : emph;
        const dimmed = P.developmentDimmed(ctx, 'exchanges', exId) && flags.selExId !== exId;
        fadeExchange(entry, dimmed ? Math.min(boost, 0.2) : boost, nodeVisByLayer);
    }

    /** Keep a boundary stream visible if the external node is visible OR the connected module is (dangling outward). */
    function showExchangeStreams(ctx, entry, shown) {
        if (!entry.streamObjsByMod || !entry.streamObjsByMod.size) {
            entry.streamObjs.forEach(function (sObj) { sObj.visible = shown.nodeVis; });
            return;
        }
        entry.streamObjsByMod.forEach(function (objs, mid) {
            const modOn = !shown.layerFiltered || Boolean(ctx.baseLayerVisibility.moduleActive[mid]);
            const sVis = shown.visibleByDiff && (shown.nodeVis || modOn);
            objs.forEach(function (sObj) { sObj.visible = sVis; });
        });
    }

    function fadeExchange(entry, boost, nodeVisByLayer) {
        if (entry.nodeMesh && entry.nodeMesh.material) {
            entry.nodeMesh.material.opacity = Math.max(0.14, 0.94 * boost);
        }
        if (entry.ringMesh && entry.ringMesh.material) {
            entry.ringMesh.material.opacity = Math.max(0.08, 0.72 * boost);
        }
        entry.streamObjs.forEach(function (sObj) {
            if (sObj.material) sObj.material.opacity = Math.max(0.08, (nodeVisByLayer ? 0.44 : 0.56) * boost);
        });
    }

    /** Write one instance: placed at `position`, its `axis` turned towards `direction`. */
    function writeInstance(ctx, mesh, index, placement) {
        const dummy = ctx.dummy;
        dummy.position.copy(placement.position);
        dummy.quaternion.setFromUnitVectors(placement.axis, placement.direction);
        dummy.scale.setScalar(placement.scale);
        dummy.updateMatrix();
        mesh.setMatrixAt(index, dummy.matrix);
        ctx.tmpColor.set(placement.color);
        mesh.setColorAt(index, ctx.tmpColor);
    }

    /** Membrane docking ports: keep only ports anchored on visible modules. */
    function syncPorts(ctx, normVec) {
        const layerFiltered = P.isLayerFiltered(ctx);
        const keptPorts = ctx.allPortEntries.filter(function (pe) {
            if (pe.mod && P.isShelled(ctx, pe.mod.id)) return false;
            return !layerFiltered || Boolean(pe.mod && ctx.baseLayerVisibility.moduleActive[pe.mod.id]);
        });
        const portCount = Math.min(P.LIMITS.ports, keptPorts.length);
        ctx.activePortList = keptPorts.slice(0, portCount);
        for (let i = 0; i < portCount; i++) {
            const pe = ctx.activePortList[i];
            normVec.set(pe.nx, pe.ny, pe.nz).normalize();
            writeInstance(ctx, ctx.inst.port, i,
                { position: pe, axis: ctx.fwdAxis, direction: normVec, scale: pe.scale, color: pe.color || '#5efce8' });
        }
        P.commitInstances(ctx.inst.port, portCount);
        P.refreshInstancedBounds(ctx.inst.port);
    }

    /** Sensory cilia: keep only cilia on visible modules. */
    function syncCilia(ctx, normVec) {
        const layerFiltered = P.isLayerFiltered(ctx);
        const keptCilia = ctx.allCiliaEntries.filter(function (ce) {
            if (P.isShelled(ctx, ce.moduleId)) return false;
            return !layerFiltered || Boolean(ce.moduleId && ctx.baseLayerVisibility.moduleActive[ce.moduleId]);
        });
        const ciliaCount = Math.min(P.LIMITS.cilia, keptCilia.length);
        for (let c = 0; c < ciliaCount; c++) {
            const ce = keptCilia[c];
            normVec.set(ce.nx, ce.ny, ce.nz).normalize();
            writeInstance(ctx, ctx.inst.cilia, c,
                { position: ce, axis: ctx.upAxis, direction: normVec, scale: ce.scale, color: ce.color });
        }
        P.commitInstances(ctx.inst.cilia, ciliaCount);
    }

    /** Vessel valve rings: keep only rings on visible vessels. */
    function syncValves(ctx) {
        const keptValves = P.isLayerFiltered(ctx)
            ? ctx.allValveEntries.filter(function (ve) { return Boolean(ve.vesselId && ctx.baseLayerVisibility.vesselActive[ve.vesselId]); })
            : ctx.allValveEntries;
        const valveCount = Math.min(P.LIMITS.valves, keptValves.length);
        for (let vi = 0; vi < valveCount; vi++) {
            const ve = keptValves[vi];
            writeInstance(ctx, ctx.inst.valve, vi,
                { position: ve.pos, axis: ctx.fwdAxis, direction: ve.tan, scale: ve.radius, color: ve.color });
        }
        P.commitInstances(ctx.inst.valve, valveCount);
    }

    /**
     * Repopulate instanced membrane ports, sensory cilia, and vessel valves so hidden layers
     * never leave orphan rings or cilia floating in empty space (DEC-022).
     */
    function syncFilteredInstancedDecorations(ctx) {
        const normVec = new ctx.THREE.Vector3();
        syncPorts(ctx, normVec);
        syncCilia(ctx, normVec);
        syncValves(ctx);
    }

    Object.assign(P, { applyLayerEmphasisToStaticMeshes, syncFilteredInstancedDecorations });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {});
