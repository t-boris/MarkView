// The live physiological packets: the path each one follows and the instanced pools they are written to.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { isDarkTheme, buildOrganicCurve } = S.kit;

    /** External boundary packet: external node <-> connected organ membrane. */
    function boundaryCurve(ctx, pkt) {
        const exEntry = ctx.exchangeObjects.get(pkt.exchangeId);
        if (!exEntry) return null;
        const modId = pkt.boundaryDirection === 'inbound' ? pkt.toModuleId : pkt.fromModuleId;
        const curve = modId ? exEntry.curvesByMod.get(modId) : null;
        if (!curve) return null;
        // Inbound curves are stored external->organ; outbound curves organ->external;
        // bidirectional curves are stored external->organ, so reverse them when emitting outbound.
        const reverse = exEntry.exchange.direction === 'bidirectional' && pkt.boundaryDirection === 'outbound';
        return { curve: curve, reverse: reverse };
    }

    /** A curve for a packet with no drawn vessel, built once per pair of ends. */
    function fallbackCurve(ctx, key, ends) {
        let curve = ctx.fallbackCurves.get(key);
        if (!curve) {
            const tfA = P.nodeTransform(ctx, ends.from, ends.kind);
            const tfB = P.nodeTransform(ctx, ends.to, ends.kind);
            curve = buildOrganicCurve(ctx.THREE, tfA.position, tfB.position,
                { seedKey: key, bowScale: ends.bowScale, undulate: false });
            ctx.fallbackCurves.set(key, curve);
        }
        return { curve: curve, reverse: false };
    }

    /**
     * Resolve or cache a 3D organic curve for a live physiological packet (internal OR boundary).
     * @param {any} ctx
     * @param {any} pkt
     */
    function resolvePacketCurve(ctx, pkt) {
        if (!ctx.model || !ctx.idx) return null;
        if (pkt.isBoundary && pkt.exchangeId) return boundaryCurve(ctx, pkt);

        // Internal vessel packet
        const ve = pkt.vesselId ? ctx.vesselObjects.get(pkt.vesselId) : null;
        if (ve) {
            const reverse = ve.vessel.sourceModuleId !== pkt.fromModuleId && ve.vessel.targetModuleId === pkt.fromModuleId;
            return { curve: ve.curve, reverse: reverse };
        }
        return fileExchangeCurve(ctx, pkt) || moduleExchangeCurve(ctx, pkt);
    }

    /** File-to-file cellular exchange when both file cells are known. */
    function fileExchangeCurve(ctx, pkt) {
        const files = ctx.idx.filesById;
        if (!pkt.fromFileId || !pkt.toFileId || !files.has(pkt.fromFileId) || !files.has(pkt.toFileId)) return null;
        return fallbackCurve(ctx, 'f:' + pkt.fromFileId + '->' + pkt.toFileId,
            { from: files.get(pkt.fromFileId), to: files.get(pkt.toFileId), kind: 'file', bowScale: 0.24 });
    }

    /** Module-to-module fallback curve. */
    function moduleExchangeCurve(ctx, pkt) {
        const modules = ctx.idx.modulesById;
        if (!pkt.fromModuleId || !pkt.toModuleId || !modules.has(pkt.fromModuleId) || !modules.has(pkt.toModuleId)) return null;
        return fallbackCurve(ctx, 'm:' + pkt.fromModuleId + '->' + pkt.toModuleId,
            { from: modules.get(pkt.fromModuleId), to: modules.get(pkt.toModuleId), kind: 'module', bowScale: 0.22 });
    }

    function emptyPacketPools(ctx) {
        Object.keys(ctx.packetPools).forEach(function (k) {
            ctx.packetPools[k].count = 0;
        });
    }

    /**
     * Update zero-allocation instanced pools for live flowing physiological packets
     * and return live organ/exchange excitation maps for the current frame.
     * @param {any} ctx
     * @param {number} dtSec
     * @param {number} nowMs
     */
    function updateVitalFlowPackets(ctx, dtSec, nowMs) {
        ctx.activeChannelFloatingLabels = [];
        if (!ctx.model || !ctx.idx || ctx.playbackState || ctx.comparisonState) {
            emptyPacketPools(ctx);
            return null;
        }

        const reduced = P.prefersReducedMotion();
        if (ctx.flowPlaying && !reduced) {
            ctx.flowElapsedSec += dtSec;
        }
        const evalT = reduced ? 1.25 : ctx.flowElapsedSec;
        const vital = M.evaluateVitalFlow(ctx.model.anatomy || null, ctx.activeFlowId, ctx.stimulatedId, evalT, ctx.model);
        const run = {
            evalT,
            dark: isDarkTheme(),
            isBoosted: vital.mode === 'stimulated' || vital.mode === 'singleFlow',
            counts: { spark: 0, twin: 0, corpuscle: 0, ring: 0, vesicle: 0, globule: 0 }
        };
        packetsToRender(ctx, vital, run).forEach(function (pkt) { emitPacket(ctx, pkt, run); });
        publishPackets(ctx, run.counts);
        reportVitalStep(ctx, vital, nowMs);
        return vital;
    }

    function selectedVesselEntry(ctx) {
        const selection = ctx.selection;
        if (!selection || selection.kind !== 'vessel' || P.isInsideModeActive(ctx)) return null;
        return ctx.vesselObjects.get(selection.id);
    }

    /** DEC-018: with a channel selected, spotlight the live elements flying directly along that channel. */
    function packetsToRender(ctx, vital, run) {
        const entry = selectedVesselEntry(ctx);
        if (!entry) return vital.activePackets || [];
        const spotlight = M.buildSelectedChannelPackets(entry.vessel, entry.channel, run.evalT, run.dark);
        const psSel = M.protocolStyle(entry.styleKey || entry.protocol, run.dark);
        const midPt = entry.curve.getPointAt(0.5);
        if (spotlight.midpointLabel) {
            ctx.activeChannelFloatingLabels.push({
                text: spotlight.midpointLabel,
                pos: { x: midPt.x, y: midPt.y + 1.15, z: midPt.z },
                color: psSel.color,
                isMidpoint: true
            });
        }
        exciteChannelEnds(vital, entry.vessel, spotlight.isStaticImport ? 0.45 : 0.92);
        return spotlight.isStaticImport ? [] : spotlight.packets;
    }

    /** Highlight both endpoint modules while the channel is inspected. */
    function exciteChannelEnds(vital, vessel, level) {
        const excitation = vital.activeOrganExcitation;
        if (!excitation) return;
        excitation[vessel.sourceModuleId] = Math.max(excitation[vessel.sourceModuleId] || 0, level);
        excitation[vessel.targetModuleId] = Math.max(excitation[vessel.targetModuleId] || 0, level);
    }

    /** Under a layer filter packets on active and dangling connections pass, hidden ones are skipped (DEC-022). */
    function passesLayerFilter(ctx, pkt) {
        const base = ctx.baseLayerVisibility;
        if (pkt.isBoundary) {
            if (!pkt.exchangeId) return true;
            const modId = pkt.boundaryDirection === 'inbound' ? pkt.toModuleId : pkt.fromModuleId;
            return Boolean(base.exchangeActive[pkt.exchangeId]) || Boolean(modId && base.moduleActive[modId]);
        }
        if (pkt.vesselId) return Boolean(base.vesselActive[pkt.vesselId]);
        const srcOn = Boolean(pkt.fromModuleId && base.moduleActive[pkt.fromModuleId]);
        const dstOn = Boolean(pkt.toModuleId && base.moduleActive[pkt.toModuleId]);
        return srcOn || dstOn;
    }

    function passesIsolation(ctx, pkt) {
        const visibility = ctx.layerVisibility;
        if (pkt.isBoundary) return !(pkt.exchangeId && !visibility.exchangeActive[pkt.exchangeId]);
        return !(pkt.vesselId && !visibility.vesselActive[pkt.vesselId]);
    }

    /** Whether the active filters let a packet be drawn. */
    function showsPacket(ctx, pkt, run) {
        if (pkt.isChannelSpotlight) return true;
        if (ctx.baseLayerVisibility && ctx.baseLayerVisibility.layerFiltered) {
            if (!passesLayerFilter(ctx, pkt)) return false;
        } else if (!run.isBoosted && ctx.layerVisibility.isFiltered) {
            if (!passesIsolation(ctx, pkt)) return false;
        }
        // Static imports are skipped in ambient traffic, so only real runtime channels stream live packets
        const veCheck = pkt.vesselId ? ctx.vesselObjects.get(pkt.vesselId) : null;
        return !(veCheck && veCheck.isStaticImport);
    }

    /** Where a packet is on its curve now: leaves its position and heading in `tmpVec` and `tmpTan`. */
    function locatePacket(ctx, pkt, resolved) {
        const uRaw = Math.max(0.005, Math.min(0.995, pkt.progress || 0));
        const rev = pkt.isChannelSpotlight ? Boolean(pkt.reverse) : resolved.reverse;
        const u = rev ? (1 - uRaw) : uRaw;
        resolved.curve.getPointAt(u, ctx.tmpVec);
        resolved.curve.getTangentAt(u, ctx.tmpTan).normalize();
        if (rev) ctx.tmpTan.negate();
        return u;
    }

    function packetScale(pkt, run) {
        const emphasis = pkt.isChannelSpotlight ? 1.56 : (run.isBoosted ? 1.38 : 1.04);
        return emphasis * (pkt.isBoundary ? 1.18 : 1.0) * (0.75 + 0.35 * (pkt.intensity || 0.8));
    }

    /** A floating live element badge travels with the packets along a selected channel. */
    function labelPacket(ctx, pkt, color) {
        if (!pkt.isChannelSpotlight || !pkt.label || ctx.activeChannelFloatingLabels.length >= 6) return;
        const at = ctx.tmpVec;
        ctx.activeChannelFloatingLabels.push({
            text: pkt.label,
            pos: { x: at.x, y: at.y + 0.62, z: at.z },
            color: color,
            isMidpoint: false
        });
    }

    function emitPacket(ctx, pkt, run) {
        if (!showsPacket(ctx, pkt, run)) return;
        const resolved = resolvePacketCurve(ctx, pkt);
        if (!resolved) return;
        const u = locatePacket(ctx, pkt, resolved);
        const colStr = run.dark ? pkt.color : pkt.colorLight;
        ctx.tmpColor.set(colStr);
        const scale = packetScale(pkt, run);
        labelPacket(ctx, pkt, colStr);
        if (pkt.shape === 'twin') {
            writeTwinPacket(ctx, run, { u, scale });
            return;
        }
        writeSinglePacket(ctx, pkt.shape, run.counts, scale);
    }

    /** Paired glowing twin synaptic orbs spiraling gently along the bridge. */
    function writeTwinPacket(ctx, run, at) {
        const counts = run.counts;
        if (counts.twin + 2 > P.LIMITS.packets * 2) return;
        const { dummy, tmpVec, tmpTan, tmpOrtho, tmpVecB } = ctx;
        tmpOrtho.crossVectors(tmpTan, Math.abs(tmpTan.y) > 0.85 ? ctx.fwdAxis : ctx.upAxis).normalize();
        const sep = 0.24 * at.scale;
        const ang = run.evalT * 6.0 + at.u * 12.0;
        tmpVecB.crossVectors(tmpTan, tmpOrtho).normalize();
        for (let side = -1; side <= 1; side += 2) {
            dummy.position.copy(tmpVec)
                .addScaledVector(tmpOrtho, Math.cos(ang) * sep * side)
                .addScaledVector(tmpVecB, Math.sin(ang) * sep * side);
            dummy.quaternion.identity();
            dummy.scale.setScalar(at.scale);
            dummy.updateMatrix();
            ctx.packetPools.twin.setMatrixAt(counts.twin, dummy.matrix);
            ctx.packetPools.twin.setColorAt(counts.twin, ctx.tmpColor);
            counts.twin += 1;
        }
    }

    function writeSinglePacket(ctx, shape, counts, scale) {
        const key = ctx.packetPools[shape] ? shape : 'spark';
        if (counts[key] >= P.LIMITS.packets) return;
        const dummy = ctx.dummy;
        dummy.position.copy(ctx.tmpVec);
        dummy.quaternion.setFromUnitVectors(ctx.fwdAxis, ctx.tmpTan);
        dummy.scale.setScalar(scale);
        dummy.updateMatrix();
        ctx.packetPools[key].setMatrixAt(counts[key], dummy.matrix);
        ctx.packetPools[key].setColorAt(counts[key], ctx.tmpColor);
        counts[key] += 1;
    }

    function publishPackets(ctx, counts) {
        Object.keys(ctx.packetPools).forEach(function (k) {
            const pool = ctx.packetPools[k];
            pool.count = counts[k];
            if (counts[k] > 0) {
                pool.instanceMatrix.needsUpdate = true;
                if (pool.instanceColor) pool.instanceColor.needsUpdate = true;
            }
        });
    }

    /** Throttled (about 4 Hz) live signal readout update to the HUD. */
    function reportVitalStep(ctx, vital, nowMs) {
        const callbacks = ctx.callbacks;
        if (!callbacks.onVitalTick || nowMs - ctx.lastVitalTickMs < 240) return;
        ctx.lastVitalTickMs = nowMs;
        const step = vital.activeStep;
        const stepKey = step
            ? [step.flowId || '', step.exchangeId || '', step.fromModuleId || '', step.toModuleId || '', step.actionLabel || ''].join('|')
            : '';
        if (stepKey === ctx.lastVitalStepKey) return;
        ctx.lastVitalStepKey = stepKey;
        callbacks.onVitalTick(step);
    }

    Object.assign(P, { updateVitalFlowPackets });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
