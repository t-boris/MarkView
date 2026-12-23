// The outer body: the dermis hull, the backbone with its rings and ribs, and the external world
// nodes with their streams through the membrane.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { createBodyDermisGeometry, createBodyDermisMaterial, createSpineMaterial, buildOrganicCurve,
        resolveExchangePosition } = S.kit;

    function resetBody(ctx) {
        P.clearGroup(ctx, ctx.groups.body, false);
        ctx.spineRibMats.length = 0;
        ctx.spineRibMeshes.length = 0;
        ctx.spinePickables.length = 0;
        ctx.dermisMesh = null;
        ctx.dermisMat = null;
        ctx.spineMesh = null;
        ctx.spineMat = null;
        ctx.spineVertebraInstanced = null;
    }

    /**
     * Build the translucent outer body dermis hull and internal dorsal cartilage spine (DEC-013).
     * @param {any} ctx
     * @param {boolean} dark
     * @param {{ center: { x: number, y: number, z: number }, radii: { x: number, y: number, z: number } }} bodyBounds
     */
    function buildBodyDermisAndSpine(ctx, dark, bodyBounds) {
        resetBody(ctx);
        const anatomy = (ctx.model && ctx.model.anatomy) || null;
        buildDermis(ctx, dark, bodyBounds);
        const spine = buildSpine(ctx, dark, bodyBounds, anatomy);
        buildVertebrae(ctx, dark, spine);
        buildRibs(ctx, dark, spine, (anatomy && anatomy.organs) || {});
    }

    /** Translucent outer body dermis hull. */
    function buildDermis(ctx, dark, bodyBounds) {
        const THREE = ctx.THREE;
        const c = bodyBounds.center;
        const r = bodyBounds.radii;
        const dermisGeom = createBodyDermisGeometry(THREE);
        ctx.dermisMat = createBodyDermisMaterial(THREE, dark);
        const mesh = new THREE.Mesh(dermisGeom, ctx.dermisMat);
        mesh.position.set(c.x, c.y, c.z);
        mesh.scale.set(r.x * 1.18, r.y * 1.15, r.z * 1.18);
        mesh.renderOrder = 1;
        ctx.dermisMesh = mesh;
        ctx.groups.body.add(mesh);
    }

    /** The points the backbone runs through: the anatomy's axis, else one fitted to the body. */
    function spinePoints(bodyBounds, anatomy) {
        if (anatomy && Array.isArray(anatomy.spineAxis) && anatomy.spineAxis.length >= 2) return anatomy.spineAxis;
        const c = bodyBounds.center;
        const r = bodyBounds.radii;
        return [
            { x: c.x, y: c.y + r.y * 0.82, z: c.z - r.z * 0.28 },
            { x: c.x, y: c.y + r.y * 0.28, z: c.z - r.z * 0.44 },
            { x: c.x, y: c.y - r.y * 0.25, z: c.z - r.z * 0.34 },
            { x: c.x, y: c.y - r.y * 0.80, z: c.z - r.z * 0.18 }
        ];
    }

    /** Everything that selects the foundation backbone carries the same hit record. */
    function backboneHit() {
        return { hitKind: 'backbone', id: 'backbone:spine', item: { id: 'backbone:spine' } };
    }

    /** Interactive Foundation Backbone (Spine) along anatomy.spineAxis (DEC-018: clickable). */
    function buildSpine(ctx, dark, bodyBounds, anatomy) {
        const THREE = ctx.THREE;
        const spineVecs = spinePoints(bodyBounds, anatomy).map(function (pt) {
            return new THREE.Vector3(Number(pt.x) || 0, Number(pt.y) || 0, Number(pt.z) || 0);
        });
        const curve = new THREE.CatmullRomCurve3(spineVecs);
        const r = bodyBounds.radii;
        const radius = Math.max(0.42, Math.min(1.35, Math.min(r.x, r.y) * 0.045));
        const spineGeom = new THREE.TubeGeometry(curve, 34, radius, 12, false);
        ctx.spineMat = createSpineMaterial(THREE, dark);
        const mesh = new THREE.Mesh(spineGeom, ctx.spineMat);
        mesh.renderOrder = 1;
        mesh.userData = backboneHit();
        ctx.spineMesh = mesh;
        ctx.groups.body.add(mesh);
        ctx.spinePickables.push(mesh);
        return { curve, radius };
    }

    /** Periodic structural backbone rings along the Foundation axis. */
    function buildVertebrae(ctx, dark, spine) {
        const THREE = ctx.THREE;
        const discCount = 14;
        const vertMat = new THREE.MeshPhongMaterial({
            color: dark ? 0xc7e0fa : 0x5d7a99, emissive: dark ? 0x22384f : 0x1a2c3d,
            shininess: 72, transparent: true, opacity: 0.62, depthWrite: false
        });
        const discs = new THREE.InstancedMesh(ctx.geoms.vertebra, vertMat, discCount);
        discs.renderOrder = 2;
        discs.userData = backboneHit();
        const dummy = ctx.dummy;
        for (let i = 0; i < discCount; i++) {
            const u = 0.06 + (i / (discCount - 1)) * 0.88;
            const pt = spine.curve.getPointAt(u);
            const tan = spine.curve.getTangentAt(u).normalize();
            const taper = 0.65 + 0.55 * Math.sin(u * Math.PI);
            dummy.position.copy(pt);
            dummy.quaternion.setFromUnitVectors(ctx.fwdAxis, tan);
            dummy.scale.setScalar(spine.radius * 1.48 * taper);
            dummy.updateMatrix();
            discs.setMatrixAt(i, dummy.matrix);
        }
        discs.instanceMatrix.needsUpdate = true;
        P.refreshInstancedBounds(discs);
        ctx.spineVertebraInstanced = discs;
        ctx.groups.body.add(discs);
        ctx.spinePickables.push(discs);
    }

    /** The sample of the backbone nearest to a position. */
    function nearestSpinePoint(curve, position) {
        let bestPt = curve.getPointAt(0.5);
        let bestDistSq = Infinity;
        for (let s = 0; s <= 16; s++) {
            const candidate = curve.getPointAt(s / 16);
            const dx = candidate.x - position.x;
            const dy = candidate.y - position.y;
            const dz = candidate.z - position.z;
            const d2 = dx * dx + dy * dy + dz * dz;
            if (d2 < bestDistSq) { bestDistSq = d2; bestPt = candidate; }
        }
        return bestPt;
    }

    /** Translucent connective rib filaments anchoring Foundation modules to the structural backbone. */
    function buildRibs(ctx, dark, spine, organsMap) {
        (ctx.model.modules || []).forEach(function (mod) {
            const oa = organsMap[mod.id];
            if (!oa || oa.system !== 'skeletal') return;
            buildRib(ctx, dark, spine, mod);
        });
    }

    function buildRib(ctx, dark, spine, mod) {
        const THREE = ctx.THREE;
        const tf = P.nodeTransform(ctx, mod, 'module');
        const bestPt = nearestSpinePoint(spine.curve, tf.position);
        const ribCurve = buildOrganicCurve(THREE, { x: bestPt.x, y: bestPt.y, z: bestPt.z }, tf.position,
            { seedKey: 'rib:' + mod.id, bowScale: 0.16, undulate: false });
        const ribGeom = new THREE.TubeGeometry(ribCurve, 12, Math.max(0.11, spine.radius * 0.34), 6, false);
        const ribMat = new THREE.MeshPhongMaterial({
            color: dark ? 0x9fb8d4 : 0x577394, emissive: dark ? 0x1c2b3d : 0x142130,
            transparent: true, opacity: 0.34, depthWrite: false
        });
        ctx.spineRibMats.push(ribMat);
        const ribMesh = new THREE.Mesh(ribGeom, ribMat);
        ribMesh.renderOrder = 1;
        ribMesh.userData = backboneHit();
        ctx.groups.body.add(ribMesh);
        ctx.spineRibMeshes.push(ribMesh);
        ctx.spinePickables.push(ribMesh);
    }

    /**
     * Build external environment world nodes outside the outer dermis membrane and
     * their directional ingestion funnels / secretory efferent streams into connected organs.
     * @param {any} ctx
     * @param {boolean} dark
     * @param {{ center: { x: number, y: number, z: number }, radii: { x: number, y: number, z: number } }} bodyBounds
     * @param {any[]} portEntries
     */
    function buildExternalExchanges(ctx, dark, bodyBounds, portEntries) {
        P.clearGroup(ctx, ctx.groups.external, false);
        ctx.exchangeObjects.clear();
        ctx.externalPickables.length = 0;

        const model = ctx.model;
        const exchanges = (model && model.anatomy && model.anatomy.externalExchanges) || [];
        const env = { dark, bodyBounds, portEntries };
        exchanges.forEach(function (ex, exIdx) { buildExchange(ctx, ex, exIdx, env); });
    }

    function buildExchange(ctx, ex, exIdx, env) {
        const pos = resolveExchangePosition(ex, exIdx, env.bodyBounds);
        const record = {
            ex, pos, portEntries: env.portEntries,
            ps: M.protocolStyle(ex.transport, env.dark),
            isInbound: ex.direction === 'inbound' || ex.direction === 'bidirectional',
            streamObjs: /** @type {any[]} */ ([]),
            streamObjsByMod: new Map(),
            curvesByMod: new Map()
        };
        const nodeMesh = buildExchangeNode(ctx, record);
        const ringMesh = buildExchangeCollar(ctx, record);
        (ex.connectedModuleIds || []).forEach(function (mid) { buildExchangeStream(ctx, record, mid); });
        ctx.exchangeObjects.set(ex.id, {
            exchange: ex, pos, nodeMesh, ringMesh,
            streamObjs: record.streamObjs,
            streamObjsByMod: record.streamObjsByMod,
            curvesByMod: record.curvesByMod,
            protocol: record.ps.id
        });
    }

    /** A distinct geometric silhouette outside the organism's organic body, by the kind of peer. */
    function peerGeometry(THREE, shape) {
        const shapes = {
            cylinder: () => new THREE.CylinderGeometry(1.05, 1.05, 1.55, 12),
            hex: () => new THREE.CylinderGeometry(1.15, 1.15, 0.85, 6),
            capsule: () => new THREE.OctahedronGeometry(1.18, 1),
            prism: () => new THREE.CylinderGeometry(0.95, 1.15, 1.35, 6),
            torus: () => new THREE.TorusGeometry(0.95, 0.34, 10, 20)
        };
        return Object.hasOwn(shapes, shape) ? shapes[shape]() : new THREE.OctahedronGeometry(1.15, 0);
    }

    function addExternalMesh(ctx, mesh, record, renderOrder) {
        mesh.renderOrder = renderOrder;
        mesh.userData = { hitKind: 'externalExchange', id: record.ex.id, item: record.ex };
        ctx.groups.external.add(mesh);
        ctx.externalPickables.push(mesh);
    }

    function buildExchangeNode(ctx, record) {
        const THREE = ctx.THREE;
        const meta = M.peerKindMeta(record.ex.peerKind);
        const nodeGeom = peerGeometry(THREE, meta.shape);
        const nodeMat = new THREE.MeshPhongMaterial({
            color: record.ps.color, emissive: record.ps.emissive, shininess: 85, transparent: true, opacity: 0.94
        });
        const nodeMesh = new THREE.Mesh(nodeGeom, nodeMat);
        nodeMesh.position.set(record.pos.x, record.pos.y, record.pos.z);
        addExternalMesh(ctx, nodeMesh, record, 4);
        return nodeMesh;
    }

    /** Glowing halo collar ring distinguishing external world boundary nodes from internal organs. */
    function buildExchangeCollar(ctx, record) {
        const THREE = ctx.THREE;
        const ringGeom = new THREE.TorusGeometry(1.68, 0.085, 8, 28);
        const ringMat = new THREE.MeshBasicMaterial({ color: record.ps.color, transparent: true, opacity: 0.72 });
        const ringMesh = new THREE.Mesh(ringGeom, ringMat);
        ringMesh.position.set(record.pos.x, record.pos.y, record.pos.z);
        ringMesh.rotation.x = record.isInbound ? Math.PI * 0.42 : Math.PI * 0.25;
        ringMesh.renderOrder = 4;
        ctx.groups.external.add(ringMesh);
        return ringMesh;
    }

    /** The docking point on an organ's outer surface facing the external node, with its normal. */
    function dockingPoint(pos, modTf) {
        const dx = pos.x - modTf.position.x;
        const dy = pos.y - modTf.position.y;
        const dz = pos.z - modTf.position.z;
        const dist = Math.max(0.001, Math.sqrt(dx * dx + dy * dy + dz * dz));
        const normal = { x: dx / dist, y: dy / dist, z: dz / dist };
        const point = {
            x: modTf.position.x + normal.x * modTf.radius * 1.02,
            y: modTf.position.y + normal.y * modTf.radius * 1.02,
            z: modTf.position.z + normal.z * modTf.radius * 1.02
        };
        return { point, normal };
    }

    /** Add a glowing receptor/secretion pore on the organ membrane. */
    function addExchangePore(record, mod, modTf, dock) {
        record.portEntries.push({
            ep: null, mod: mod, exchange: record.ex,
            x: dock.point.x, y: dock.point.y, z: dock.point.z,
            nx: dock.normal.x, ny: dock.normal.y, nz: dock.normal.z,
            scale: Math.max(0.85, Math.min(1.65, modTf.radius * 0.26)),
            color: record.ps.color
        });
    }

    function buildExchangeStream(ctx, record, mid) {
        const mod = ctx.idx.modulesById.get(mid);
        if (!mod) return;
        const modStreamList = [];
        record.streamObjsByMod.set(mid, modStreamList);
        const modTf = P.nodeTransform(ctx, mod, 'module');
        const dock = dockingPoint(record.pos, modTf);
        addExchangePore(record, mod, modTf, dock);

        // Curve direction: external -> organ for inbound; organ -> external for outbound
        const outbound = record.ex.direction === 'outbound';
        const curve = buildOrganicCurve(ctx.THREE, outbound ? dock.point : record.pos, outbound ? record.pos : dock.point,
            { seedKey: 'ex:' + record.ex.id + ':' + mid, bowScale: 0.16, undulate: record.ps.isUndulating });
        record.curvesByMod.set(mid, curve);

        const streamMesh = buildStreamTube(ctx, record, curve);
        record.streamObjs.push(streamMesh);
        modStreamList.push(streamMesh);
        ctx.externalPickables.push(streamMesh);
        if (!record.isInbound) return;
        const funnelMesh = buildIngestionFunnel(ctx, record, curve);
        record.streamObjs.push(funnelMesh);
        modStreamList.push(funnelMesh);
    }

    /** Translucent ingestion funnel or secretory efferent tube crossing the dermis membrane. */
    function buildStreamTube(ctx, record, curve) {
        const THREE = ctx.THREE;
        const tubeGeom = new THREE.TubeGeometry(curve, 22, record.isInbound ? 0.14 : 0.12, 8, false);
        const tubeMat = new THREE.MeshPhongMaterial({
            color: record.ps.color, emissive: record.ps.emissive, shininess: 60,
            transparent: true, opacity: 0.44, depthWrite: false
        });
        const streamMesh = new THREE.Mesh(tubeGeom, tubeMat);
        streamMesh.renderOrder = 2;
        streamMesh.userData = { hitKind: 'externalExchange', id: record.ex.id, item: record.ex };
        ctx.groups.external.add(streamMesh);
        return streamMesh;
    }

    /** A subtle luminous ingestion funnel cone near the external emitter of an inbound trigger. */
    function buildIngestionFunnel(ctx, record, curve) {
        const THREE = ctx.THREE;
        const funnelPos = curve.getPointAt(0.18);
        const funnelTan = curve.getTangentAt(0.18).normalize();
        const funnelGeom = new THREE.ConeGeometry(0.65, 1.35, 12, 1, true);
        funnelGeom.rotateX(Math.PI * 0.5);
        const funnelMat = new THREE.MeshBasicMaterial({
            color: record.ps.color, transparent: true, opacity: 0.24, side: THREE.DoubleSide, depthWrite: false
        });
        const funnelMesh = new THREE.Mesh(funnelGeom, funnelMat);
        funnelMesh.position.copy(funnelPos);
        funnelMesh.quaternion.setFromUnitVectors(ctx.fwdAxis, funnelTan);
        funnelMesh.renderOrder = 2;
        ctx.groups.external.add(funnelMesh);
        return funnelMesh;
    }

    Object.assign(P, { buildBodyDermisAndSpine, buildExternalExchanges });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
