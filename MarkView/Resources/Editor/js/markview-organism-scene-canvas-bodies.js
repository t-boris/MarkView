// Bodies, vessels and packets of the 2D canvas projection. `v` is the canvas view, `f` one painted frame.
(function (/** @type {any} */ S, M) {
    'use strict';

    /** @type {any} */ const kit = S.kit = S.kit || {};

    const { isDarkTheme, resolveBodyBounds, resolveExchangePosition } = kit;

    // Measures the stage and the visibility rules once, for every painter of this frame.
    function canvasFrame(v, ctx, size) {
        const { model, layout, idx } = v;
        const bodyBounds = resolveBodyBounds(model, layout, idx);
        const spanX = Math.max(16, bodyBounds.radii.x * 3.8);
        const spanY = Math.max(16, bodyBounds.radii.y * 3.4);
        const scale = Math.min(size.w / spanX, size.h / spanY) * v.zoom;
        const proj = function (p) {
            return {
                x: size.w / 2 + v.panX + (p.x - bodyBounds.center.x) * scale,
                y: size.h / 2 + v.panY - (p.y - bodyBounds.center.y) * scale
            };
        };
        v.routeLayer.project(v.selection, layout, proj);
        const anatomy = model.anatomy || null;
        return { ctx, dark: isDarkTheme(), bodyBounds, scale, proj, anatomy,
            organsMap: (anatomy && anatomy.organs) || {}, chMap: M.anatomyChannelMap(model),
            exchanges: (anatomy && anatomy.externalExchanges) || [],
            /** @type {Array<{ ex: any, x: number, y: number, color: string }>} */ outsideNames: [],
            ...canvasVisibility(v) };
    }

    function canvasVisibility(v) {
        const model = v.model;
        const layerOnly = M.evaluateLayerVisibility(model, v.activeLayer);
        const baseVis = v.focusSet ? M.evaluateFocusVisibility(model, layerOnly, v.focusSet) : layerOnly;
        const isoVis = M.evaluateNeighborIsolation(model, v.neighborFocus);
        return { baseVis, layerVis: M.combineVisibility(baseVis, isoVis) };
    }

    const isSelected = (v, kind, id) => !!v.selection && v.selection.kind === kind && v.selection.id === id;
    const emphasisOf = (map, id, fallback = 1) => map[id] !== undefined ? map[id] : fallback;
    const moduleCenter = (v, mod) => M.resolveNodeTransform(mod, 'module', v.model, v.layout, v.idx).position;

    // 1. Translucent Outer Body Dermis outline (hide when layer filter is active)
    function paintDermis(f) {
        if (f.baseVis.layerFiltered) return;
        const { ctx, dark, bodyBounds, scale } = f;
        const bc = f.proj(bodyBounds.center);
        ctx.save();
        ctx.beginPath();
        ctx.ellipse(bc.x, bc.y, bodyBounds.radii.x * scale * 1.15, bodyBounds.radii.y * scale * 1.12, 0, 0, Math.PI * 2);
        ctx.fillStyle = dark ? 'rgba(42, 160, 170, 0.06)' : 'rgba(20, 130, 145, 0.06)';
        ctx.fill();
        ctx.strokeStyle = dark ? 'rgba(86, 232, 223, 0.28)' : 'rgba(20, 131, 143, 0.30)';
        ctx.lineWidth = 1.5;
        ctx.stroke();
        ctx.restore();
    }

    function spinePoints({ anatomy, bodyBounds }) {
        if (anatomy && anatomy.spineAxis && anatomy.spineAxis.length >= 2) return anatomy.spineAxis;
        const { center, radii } = bodyBounds;
        return [
            { x: center.x, y: center.y + radii.y * 0.85, z: center.z },
            { x: center.x, y: center.y - radii.y * 0.85, z: center.z }
        ];
    }

    // 2. Internal Dorsal Spine (only when Foundation is enabled)
    function paintSpine(f) {
        if (f.baseVis.layerFiltered && !(f.baseVis.spineEmphasis > 0.05)) return;
        const ctx = f.ctx;
        ctx.save();
        ctx.globalAlpha = 0.45 * f.layerVis.spineEmphasis;
        ctx.strokeStyle = f.dark ? '#b8d4f0' : '#577394';
        ctx.lineWidth = 3;
        ctx.beginPath();
        spinePoints(f).forEach(function (sp, si) {
            const p2 = f.proj(sp);
            if (si === 0) ctx.moveTo(p2.x, p2.y);
            else ctx.lineTo(p2.x, p2.y);
        });
        ctx.stroke();
        ctx.restore();
    }

    // 3. Protocol-colored inter-organ vessels (keep dangling links radiating from visible modules!)
    function paintVessels(v, f) {
        (v.model.moduleVessels || []).forEach(vessel => paintVessel(v, f, vessel));
        f.ctx.setLineDash([]);
    }

    function paintVessel(v, f, vessel) {
        if (f.baseVis.layerFiltered && !f.baseVis.vesselActive[vessel.id]) return;
        const sm = v.idx.modulesById.get(vessel.sourceModuleId);
        const tm = v.idx.modulesById.get(vessel.targetModuleId);
        if (!sm || !tm) return;
        const a = f.proj(moduleCenter(v, sm));
        const b = f.proj(moduleCenter(v, tm));
        const ch = M.resolveVesselChannel(vessel, v.model, f.chMap);
        const ps = M.protocolStyle(ch && ch.primaryProtocol, f.dark);
        const ctx = f.ctx;
        ctx.save();
        ctx.globalAlpha = 0.62 * emphasisOf(f.layerVis.vesselEmphasis, vessel.id);
        ctx.beginPath();
        if (vessel.confidence === 'inferred') ctx.setLineDash([5, 5]);
        else ctx.setLineDash([]);
        ctx.strokeStyle = ps.color;
        ctx.lineWidth = Math.max(1.2, M.vesselRadius(vessel.distinctLineCount) * 8 * ps.radiusScale);
        const mx = (a.x + b.x) / 2 + (b.y - a.y) * 0.14;
        const my = (a.y + b.y) / 2 - (b.x - a.x) * 0.14;
        ctx.moveTo(a.x, a.y);
        ctx.quadraticCurveTo(mx, my, b.x, b.y);
        ctx.stroke();
        ctx.restore();
    }

    // 4. External Exchange World Nodes + boundary streams
    function paintExchanges(v, f) {
        f.exchanges.forEach((ex, exIdx) => paintExchange(v, f, ex, exIdx));
    }

    function exchangeVisibility(baseVis, ex) {
        const nodeVis = !baseVis.layerFiltered || Boolean(baseVis.exchangeActive[ex.id]);
        const streamVis = !baseVis.layerFiltered ||
            Boolean(baseVis.exchangeStreamActive && baseVis.exchangeStreamActive[ex.id]);
        return { nodeVis, streamVis };
    }

    function paintExchange(v, f, ex, exIdx) {
        const { nodeVis, streamVis } = exchangeVisibility(f.baseVis, ex);
        if (!nodeVis && !streamVis) return;
        const ep = f.proj(resolveExchangePosition(ex, exIdx, f.bodyBounds));
        const ps = M.protocolStyle(ex.transport, f.dark);
        const emph = nodeVis ? emphasisOf(f.layerVis.exchangeEmphasis, ex.id) : 0.72;
        const ctx = f.ctx;
        ctx.save();
        ctx.globalAlpha = 0.82 * emph;
        paintExchangeStreams(v, f, { ex, ep, color: ps.color, nodeVis });
        ctx.setLineDash([]);
        if (nodeVis) paintExchangeNode(v, f, { ex, ep, color: ps.color });
        ctx.restore();
    }

    function paintExchangeStreams(v, f, { ex, ep, color, nodeVis }) {
        const { ctx, baseVis } = f;
        (ex.connectedModuleIds || []).forEach(function (mid) {
            if (baseVis.layerFiltered && !nodeVis && !baseVis.moduleActive[mid]) return;
            const mod = v.idx.modulesById.get(mid);
            if (!mod) return;
            const mp = f.proj(moduleCenter(v, mod));
            ctx.beginPath();
            ctx.strokeStyle = color;
            ctx.lineWidth = 1.6;
            ctx.setLineDash([4, 3]);
            ctx.moveTo(ep.x, ep.y);
            ctx.lineTo(mp.x, mp.y);
            ctx.stroke();
        });
    }

    function paintExchangeNode(v, f, { ex, ep, color }) {
        const ctx = f.ctx;
        ctx.fillStyle = color;
        ctx.beginPath();
        ctx.arc(ep.x, ep.y, 7, 0, Math.PI * 2);
        ctx.fill();
        ctx.strokeStyle = f.dark ? '#ffffff' : '#0f2d38';
        ctx.lineWidth = isSelected(v, 'externalExchange', ex.id) ? 2.5 : 1;
        ctx.stroke();
        v.hitTargets.push({ x: ep.x, y: ep.y, r: 10, hit: { kind: 'externalExchange', id: ex.id, item: ex } });
        v.outsidePoints.set(ex.id, ep);
        v.placer.body(ep.x, ep.y, 11);
        if (v.labelsVisible) f.outsideNames.push({ ex, x: ep.x, y: ep.y, color });
    }

    // 5. Organs colored by architecture layer (hidden completely when excluded by filter)
    function paintModules(v, f, shells) {
        const named = (!shells.length || v.focusSet) && v.labelsVisible;
        (v.model.modules || []).forEach(mod => paintModule(v, f, mod, named));
    }

    function paintModule(v, f, mod, named) {
        if (f.baseVis.layerFiltered && !f.baseVis.moduleActive[mod.id]) return;
        const tf = M.resolveNodeTransform(mod, 'module', v.model, v.layout, v.idx);
        const pt = f.proj(tf.position);
        const r = Math.max(11, tf.radius * f.scale);
        const emph = emphasisOf(f.layerVis.moduleEmphasis, mod.id);
        paintCell(v, f, { mod, pt, r, emph });
        v.hitTargets.push({ x: pt.x, y: pt.y, r: r, hit: { kind: 'module', id: mod.id, item: mod } });
        if (!named || !(emph > 0.25)) return;
        const ctx = f.ctx;
        ctx.fillStyle = f.dark ? '#e4f7f5' : '#0f2d38';
        ctx.font = '11px -apple-system, sans-serif';
        ctx.textAlign = 'center';
        ctx.fillText(mod.name, pt.x, pt.y + r + 13);
    }

    function modulePalette(f, mod) {
        const oa = f.organsMap[mod.id];
        return oa ? M.systemPalette(oa.system, f.dark) : M.languagePalette(mod.primaryLanguage, f.dark);
    }

    function paintCell(v, f, { mod, pt, r, emph }) {
        const ctx = f.ctx;
        const pal = modulePalette(f, mod);
        const isSel = isSelected(v, 'module', mod.id);
        const grad = ctx.createRadialGradient(pt.x - r * 0.25, pt.y - r * 0.25, r * 0.12, pt.x, pt.y, r);
        grad.addColorStop(0, pal.core);
        grad.addColorStop(0.78, pal.membrane);
        grad.addColorStop(1, pal.rim);
        ctx.globalAlpha = (isSel ? 0.42 : 0.8) * emph;
        ctx.fillStyle = grad;
        ctx.beginPath();
        ctx.arc(pt.x, pt.y, r, 0, Math.PI * 2);
        ctx.fill();
        ctx.globalAlpha = 0.95 * emph;
        ctx.strokeStyle = pal.rim;
        ctx.lineWidth = isSel ? 2.5 : 1.2;
        ctx.stroke();
    }

    // 6. Vital flow or playback packets
    function paintPackets(v, f) {
        if (v.playback || v.comparison) paintPulses(v, f);
        else if (v.flowPlaying) paintVitalPackets(v, f);
    }

    function paintPulses(v, f) {
        const { playback, comparison } = v;
        const activePulses = comparison
            ? (comparison.runA.activePulses || []).concat(comparison.runB.activePulses || [])
            : (playback ? playback.activePulses : []);
        const ctx = f.ctx;
        activePulses.forEach(function (pulse) {
            const pt = M.resolveTargetPoint(pulse.target, v.model, v.layout, v.idx);
            if (!pt) return;
            const p2 = f.proj(pt.position);
            ctx.fillStyle = '#5df7e4';
            ctx.beginPath();
            ctx.arc(p2.x, p2.y, 5, 0, Math.PI * 2);
            ctx.fill();
        });
    }

    function paintVitalPackets(v, f) {
        const vf = M.evaluateVitalFlow(f.anatomy, v.activeFlowId, v.stimulatedId, 1.35, v.model);
        (vf.activePackets || []).forEach(pkt => paintPacket(v, f, pkt));
    }

    function paintPacket(v, f, pkt) {
        const ends = packetEnds(v, f, pkt);
        if (!ends || !ends.a3 || !ends.b3) return;
        const pA = f.proj(ends.a3);
        const pB = f.proj(ends.b3);
        const u = pkt.progress || 0.5;
        const ctx = f.ctx;
        ctx.fillStyle = f.dark ? pkt.color : pkt.colorLight;
        ctx.beginPath();
        ctx.arc(pA.x + (pB.x - pA.x) * u, pA.y + (pB.y - pA.y) * u, 4, 0, Math.PI * 2);
        ctx.fill();
    }

    function packetEnds(v, f, pkt) {
        if (pkt.isBoundary && pkt.exchangeId) return boundaryEnds(v, f, pkt);
        if (!pkt.fromModuleId || !pkt.toModuleId) return null;
        const sm = v.idx.modulesById.get(pkt.fromModuleId);
        const tm = v.idx.modulesById.get(pkt.toModuleId);
        return sm && tm ? { a3: moduleCenter(v, sm), b3: moduleCenter(v, tm) } : null;
    }

    function boundaryEnds(v, f, pkt) {
        const exIdx = f.exchanges.findIndex(function (e) { return e.id === pkt.exchangeId; });
        if (exIdx < 0) return null;
        const exPt = resolveExchangePosition(f.exchanges[exIdx], exIdx, f.bodyBounds);
        const inbound = pkt.boundaryDirection === 'inbound';
        const modId = inbound ? pkt.toModuleId : pkt.fromModuleId;
        const mod = modId ? v.idx.modulesById.get(modId) : null;
        if (!mod) return null;
        const modPt = moduleCenter(v, mod);
        return inbound ? { a3: exPt, b3: modPt } : { a3: modPt, b3: exPt };
    }

    Object.assign(kit, { canvasFrame, isSelected, paintDermis, paintSpine, paintVessels, paintExchanges, paintModules, paintPackets });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
