// Execution playback and two-trace comparison drawn over the organism, without touching its geometry.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { isDarkTheme, buildOrganicCurve, buildDashedCapillary } = S.kit;

    function overlayColors(dark) {
        const enc = M.COMPARISON_ENCODING;
        return {
            runA: dark ? enc.runA.colorDark : enc.runA.colorLight,
            runB: dark ? enc.runB.colorDark : enc.runB.colorLight,
            shared: dark ? enc.shared.colorDark : enc.shared.colorLight,
            divergence: dark ? enc.divergence.colorDark : enc.divergence.colorLight,
            wait: dark ? '#f5b856' : '#c27b14',
            error: dark ? '#ff4d6d' : '#c4183c'
        };
    }

    function targetPoint(ctx, target) {
        return M.resolveTargetPoint(target, ctx.model, ctx.layout, ctx.idx);
    }

    function addMarker(ctx, mesh, userData) {
        mesh.userData = userData;
        ctx.groups.overlay.add(mesh);
        ctx.overlayPickables.push(mesh);
    }

    /**
     * Rebuild dynamic OTLP execution pulses, message send/receive indicators, retry ripples,
     * waiting stasis halos, persistent error spores, and two-trace comparison visuals
     * without touching the underlying organism geometry (REQ-003, REQ-005, REQ-006).
     */
    function rebuildOverlay(ctx) {
        P.clearGroup(ctx, ctx.groups.overlay, true);
        ctx.overlayPickables.length = 0;
        ctx.groups.overlay.renderOrder = 7;
        if (!ctx.model || !ctx.idx) return;

        const colors = overlayColors(isDarkTheme());
        if (ctx.comparisonState) {
            drawComparison(ctx, ctx.comparisonState, colors);
        } else if (ctx.playbackState) {
            drawRun(ctx, ctx.playbackState, 'single', colors);
        }
    }

    /** The pulses, waits, messages and errors of one recorded run. */
    function drawRun(ctx, run, lane, colors) {
        (run.activePulses || []).forEach(function (p) { addPulseVisual(ctx, p, lane, colors); });
        (run.activeWaitingSpans || []).forEach(function (w) { addWaitStasis(ctx, w, lane, colors); });
        addMessageIndicators(ctx, run.messageEvents, lane, colors);
        addErrorSpores(ctx, run.errorMarkers, lane, colors);
    }

    /** Both runs, drawn kind by kind so that run B lies over run A, then what they share and where they part. */
    function drawComparison(ctx, comparison, colors) {
        const { runA, runB } = comparison;
        (runA.activePulses || []).forEach(function (p) { addPulseVisual(ctx, p, 'A', colors); });
        (runB.activePulses || []).forEach(function (p) { addPulseVisual(ctx, p, 'B', colors); });
        (runA.activeWaitingSpans || []).forEach(function (w) { addWaitStasis(ctx, w, 'A', colors); });
        (runB.activeWaitingSpans || []).forEach(function (w) { addWaitStasis(ctx, w, 'B', colors); });
        addMessageIndicators(ctx, runA.messageEvents, 'A', colors);
        addMessageIndicators(ctx, runB.messageEvents, 'B', colors);
        addErrorSpores(ctx, runA.errorMarkers, 'A', colors);
        addErrorSpores(ctx, runB.errorMarkers, 'B', colors);
        (comparison.sharedActive || []).forEach(function (pair) { addSharedBraid(ctx, pair, colors); });
        (comparison.divergencesAtOrBefore || []).forEach(function (div, dIdx) { addDivergence(ctx, div, dIdx, colors); });
    }

    function addPulseStrand(ctx, pulse, curve, color, dashed) {
        const THREE = ctx.THREE;
        if (dashed) {
            ctx.groups.overlay.add(buildDashedCapillary(THREE, curve, new THREE.Color(color).getHex(), 0.92));
            return;
        }
        const strandGeom = new THREE.TubeGeometry(curve, 18, pulse.kind === 'message' ? 0.08 : 0.065, 6, false);
        const strandMat = new THREE.MeshBasicMaterial({ color, transparent: true, opacity: 0.78 });
        ctx.groups.overlay.add(new THREE.Mesh(strandGeom, strandMat));
    }

    /**
     * @param {any} ctx
     * @param {any} pulse
     * @param {'single'|'A'|'B'} lane
     * @param {any} colors
     */
    function addPulseVisual(ctx, pulse, lane, colors) {
        const THREE = ctx.THREE;
        const dstPt = targetPoint(ctx, pulse.target);
        if (!dstPt) return;
        const srcPt = targetPoint(ctx, pulse.sourceTarget) || dstPt;
        const isB = lane === 'B';
        const colorHex = isB ? colors.runB : colors.runA;
        const curve = buildOrganicCurve(THREE, srcPt.position, dstPt.position,
            { seedKey: pulse.id + ':' + lane, bowScale: 0.28, undulate: false });
        addPulseStrand(ctx, pulse, curve, colorHex, isB);

        const tPos = curve.getPoint(Math.max(0, Math.min(1, pulse.progress || 0)));
        const geom = isB ? ctx.geoms.diamond : ctx.geoms.sphere;
        const vesicle = new THREE.Mesh(geom, new THREE.MeshBasicMaterial({ color: colorHex }));
        vesicle.position.copy(tPos);
        vesicle.scale.setScalar(pulse.isRetry ? 1.35 : 1.05);
        addMarker(ctx, vesicle, { hitKind: 'span', id: pulse.spanKey, side: lane, item: pulse });
        if (pulse.isRetry) addRetryRipples(ctx, pulse, dstPt, colorHex);
    }

    function addRetryRipples(ctx, pulse, dstPt, color) {
        const THREE = ctx.THREE;
        for (let rIdx = 0; rIdx < 2; rIdx++) {
            const ringPhase = ((pulse.progress || 0) + rIdx * 0.45) % 1;
            const rippleMat = new THREE.MeshBasicMaterial({
                color, transparent: true, opacity: Math.max(0.12, (1 - ringPhase) * 0.85), side: THREE.DoubleSide
            });
            const ripple = new THREE.Mesh(ctx.geoms.ripple, rippleMat);
            ripple.position.set(dstPt.position.x, dstPt.position.y, dstPt.position.z);
            ripple.scale.setScalar(Math.max(0.6, dstPt.radius * (1.05 + ringPhase * 1.45)));
            ripple.rotation.x = Math.PI * 0.5 + rIdx * 0.55;
            ctx.groups.overlay.add(ripple);
        }
    }

    function addWaitStasis(ctx, waitEntry, lane, colors) {
        const THREE = ctx.THREE;
        const pt = targetPoint(ctx, waitEntry.target);
        if (!pt) return;
        const mat = new THREE.MeshBasicMaterial({ color: colors.wait, transparent: true, opacity: 0.52, side: THREE.DoubleSide });
        const ring = new THREE.Mesh(ctx.geoms.stasis, mat);
        ring.position.set(pt.position.x, pt.position.y, pt.position.z);
        ring.scale.setScalar(Math.max(0.75, pt.radius * 1.55));
        ring.rotation.x = Math.PI * 0.5;
        addMarker(ctx, ring, { hitKind: 'span', id: waitEntry.spanKey, side: lane, item: waitEntry.span });
    }

    /**
     * @param {any} ctx
     * @param {any[]} events
     * @param {'single'|'A'|'B'} lane
     * @param {any} colors
     */
    function addMessageIndicators(ctx, events, lane, colors) {
        (events || []).forEach(function (ev) {
            if (!ev.active || !ev.target || !ev.target.mapped) return;
            const pt = targetPoint(ctx, ev.target);
            if (pt) addMessageMarker(ctx, ev, pt, { lane, colors });
        });
    }

    function addMessageMarker(ctx, ev, pt, at) {
        const THREE = ctx.THREE;
        const isSend = ev.kind === 'messageSend';
        const col = isSend ? (at.lane === 'B' ? at.colors.runB : '#59f2ff') : '#8df7a6';
        const mat = new THREE.MeshBasicMaterial({ color: col, transparent: true, opacity: 0.85 });
        const marker = new THREE.Mesh(isSend ? ctx.geoms.diamond : ctx.geoms.ripple, mat);
        marker.position.set(
            pt.position.x + (isSend ? 0.35 : -0.35),
            pt.position.y + (isSend ? 0.55 : -0.45),
            pt.position.z
        );
        marker.scale.setScalar(isSend ? 0.72 : 0.62);
        addMarker(ctx, marker, { hitKind: 'span', id: ev.id, side: at.lane, item: ev });
    }

    /**
     * @param {any} ctx
     * @param {any[]} errors
     * @param {'single'|'A'|'B'} lane
     * @param {any} colors
     */
    function addErrorSpores(ctx, errors, lane, colors) {
        (errors || []).forEach(function (err, errIdx) {
            if (!err.mapped || !err.target) return;
            const pt = targetPoint(ctx, err.target);
            if (pt) addErrorSpore(ctx, err, pt, { lane, index: errIdx, color: colors.error });
        });
    }

    function addErrorSpore(ctx, err, pt, at) {
        const THREE = ctx.THREE;
        const sporeMat = new THREE.MeshPhongMaterial({
            color: at.color, emissive: 0x8f0d2b, shininess: 35, transparent: true, opacity: 0.96
        });
        const spore = new THREE.Mesh(ctx.geoms.error, sporeMat);
        const off = at.lane === 'B' ? 0.45 : (at.lane === 'A' ? -0.45 : 0);
        spore.position.set(
            pt.position.x + off,
            pt.position.y + Math.max(0.45, pt.radius * 0.72) + (at.index % 3) * 0.22,
            pt.position.z + 0.25
        );
        spore.scale.setScalar(Math.max(0.28, Math.min(0.62, pt.radius * 0.38)));
        addMarker(ctx, spore, { hitKind: 'error', id: err.spanKey, side: at.lane, item: err });
    }

    function addSharedBraid(ctx, pair, colors) {
        const THREE = ctx.THREE;
        const pt = targetPoint(ctx, {
            moduleId: pair.targetModuleId,
            fileId: pair.targetFileId,
            functionId: pair.targetFunctionId
        });
        if (!pt) return;
        const braidMat = new THREE.MeshBasicMaterial({
            color: colors.shared, transparent: true, opacity: pair.bothActiveNow ? 0.85 : 0.45
        });
        const braid = new THREE.Mesh(ctx.geoms.ripple, braidMat);
        braid.position.set(pt.position.x, pt.position.y, pt.position.z);
        braid.scale.setScalar(Math.max(0.65, pt.radius * 1.35));
        ctx.groups.overlay.add(braid);
    }

    function addDivergence(ctx, div, dIdx, colors) {
        const THREE = ctx.THREE;
        const pt = targetPoint(ctx, div.resolution);
        if (!pt) return;
        const beaconMat = new THREE.MeshBasicMaterial({ color: colors.divergence, transparent: true, opacity: 0.92 });
        const beacon = new THREE.Mesh(ctx.geoms.beacon, beaconMat);
        beacon.position.set(pt.position.x, pt.position.y + Math.max(1.1, pt.radius * 1.15) + (dIdx % 2) * 0.3, pt.position.z);
        beacon.rotation.x = Math.PI;
        addMarker(ctx, beacon, { hitKind: 'divergence', id: div.id, item: div });

        const halo = new THREE.Mesh(ctx.geoms.ripple, new THREE.MeshBasicMaterial({
            color: colors.divergence, transparent: true, opacity: 0.72
        }));
        halo.position.set(pt.position.x, pt.position.y, pt.position.z);
        halo.scale.setScalar(Math.max(0.8, pt.radius * 1.5));
        halo.rotation.x = Math.PI * 0.5;
        ctx.groups.overlay.add(halo);
    }

    Object.assign(P, { rebuildOverlay });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
