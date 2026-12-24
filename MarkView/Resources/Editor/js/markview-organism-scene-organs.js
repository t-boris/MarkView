// Rebuilding the organism from the model: module solids with their cilia and entry ports, and the
// protocol-distinct transport vessels with their valve rings and docking pores.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { isDarkTheme, createSystemShapeGeometry, createBiologicalMembraneMaterial, buildOrganicCurve,
        buildBraidedStrandCurve, buildDashedCapillary, resolveBodyBounds } = S.kit;

    function resetOrganismObjects(ctx) {
        const g = ctx.groups;
        [g.body, g.organ, g.vessel, g.external, g.fileVessel].forEach(function (group) { P.clearGroup(ctx, group, false); });
        ctx.organMeshes.clear();
        ctx.vesselObjects.clear();
        ctx.fileVesselObjects.clear();
        ctx.exchangeObjects.clear();
        ctx.externalPickables.length = 0;
        ctx.fallbackCurves.clear();
    }

    function resetOrganismLists(ctx) {
        ctx.activeFileList = [];
        ctx.activeFnList = [];
        ctx.activePortList = [];
        ctx.allPortEntries = [];
        ctx.allCiliaEntries = [];
        ctx.allValveEntries = [];
        const inst = ctx.inst;
        [inst.file, inst.fileMembrane, inst.fn, inst.port, inst.cilia, inst.valve].forEach(function (mesh) { mesh.count = 0; });
        [inst.file, inst.fileMembrane, inst.fn, inst.port].forEach(P.refreshInstancedBounds);
        ctx.lastLodSignature = '';

        P.clearGroup(ctx, ctx.groups.region, false);
        ctx.regionHulls.length = 0;
        ctx.shelledModules = '';
    }

    /** What the builders of one rebuild share, and the decoration lists they fill. */
    function buildEnvironment(ctx) {
        const model = ctx.model;
        const anatomy = model.anatomy || null;
        return {
            dark: isDarkTheme(),
            organsMap: (anatomy && anatomy.organs) || {},
            chMap: M.anatomyChannelMap(model),
            bodyBounds: resolveBodyBounds(model, ctx.layout, ctx.idx),
            portEntries: /** @type {any[]} */ ([]),
            ciliaEntries: /** @type {any[]} */ ([]),
            valveEntries: /** @type {any[]} */ ([])
        };
    }

    function rebuildOrganismMeshes(ctx) {
        resetOrganismObjects(ctx);
        resetOrganismLists(ctx);
        if (!ctx.model) return;
        const env = buildEnvironment(ctx);
        ctx.bodyCenter = env.bodyBounds.center;
        P.recomputeVisibility(ctx);

        // 1. Translucent outer body dermis and internal cartilage spine
        P.buildBodyDermisAndSpine(ctx, env.dark, env.bodyBounds);
        // 2. Module solids (one shape per system + system palettes)
        (ctx.model.modules || []).forEach(function (mod) { buildModule(ctx, mod, env); });
        // 3. Protocol-distinct inter-organ transport vessels, valve rings and membrane docking pores
        (ctx.model.moduleVessels || []).forEach(function (vessel) { buildVessel(ctx, vessel, env); });
        buildSurroundings(ctx, env);

        // Full decoration lists, so layer filter changes show and hide ports, cilia and valves with zero orphans (DEC-022)
        ctx.allPortEntries = env.portEntries;
        ctx.allCiliaEntries = env.ciliaEntries;
        ctx.allValveEntries = env.valveEntries;

        P.applyLayerEmphasisToStaticMeshes(ctx);
        P.updateLOD(ctx, true);
    }

    function buildSurroundings(ctx, env) {
        const dark = env.dark;
        // 4. External environment world nodes (outside the body dermis)
        P.buildExternalExchanges(ctx, dark, env.bodyBounds, env.portEntries);
        P.buildMessageBuses(ctx, dark);
        P.buildRegionHulls(ctx, dark);

        // A larger body needs a longer reach and thinner fog, or its far side fades out.
        const radii = env.bodyBounds.radii;
        ctx.bodyExtent = Math.max(radii.x, radii.y, radii.z);
        ctx.controls.maxDistance = Math.max(680, ctx.bodyExtent * 5.5);
        P.applyFogForBody(ctx);

        // 5. Security boundary shields and guarded module halos (DEC-019)
        P.buildSecurityShields(ctx, dark);
        // 6. Removed-module crimson ghosts for an active revision diff (DEC-020)
        P.buildDiffGhosts(ctx, dark);
        P.applyDiffTintToOrgans(ctx);
        // 7. Inside-mode shell outline, clickable interface ports and nested removed ghosts (DEC-021)
        P.buildInsideShellAndInterfaces(ctx, dark);
    }

    function buildModule(ctx, mod, env) {
        const tf = P.nodeTransform(ctx, mod, 'module');
        const seed = M.hashString(mod.id);
        const oa = env.organsMap[mod.id] || null;
        const system = (oa && oa.system) || 'nervous';
        const shape = M.systemPalette(system, env.dark).shape;
        const solid = { mod, tf, seed, system, shape, pal: null };
        buildModuleSolid(ctx, solid, oa, env);

        // Glowing cilia receptors protruding outward from the modules that face the outside
        if ((system === 'sensory' || system === 'respiratory') && env.ciliaEntries.length < P.LIMITS.cilia) {
            addCilia(solid, env);
        }
        // Entry ports docked onto the outer organ membrane
        (mod.entryPoints || []).forEach(function (ep, epIdx) { env.portEntries.push(entryPort(mod, tf, ep, epIdx)); });
    }

    function buildModuleSolid(ctx, solid, oa, env) {
        const THREE = ctx.THREE;
        const { mod, tf, system, shape } = solid;
        const geom = createSystemShapeGeometry(THREE, shape);
        const pal = oa ? M.systemPalette(system, env.dark) : M.languagePalette(mod.primaryLanguage, env.dark);
        const mat = createBiologicalMembraneMaterial(THREE, pal, (solid.seed % 628) * 0.01, env.dark);
        const mesh = new THREE.Mesh(geom, mat);
        mesh.position.set(tf.position.x, tf.position.y, tf.position.z);
        mesh.scale.setScalar(tf.radius);
        orientSolid(ctx, mesh, solid, env.bodyBounds.center);
        mesh.renderOrder = 4;
        mesh.userData = { hitKind: 'module', id: mod.id, item: mod };
        ctx.groups.organ.add(mesh);
        ctx.organMeshes.set(mod.id, { mesh, mat, mod, tf, basePal: pal, system, shape });
        solid.pal = pal;
    }

    /** A screen faces away from the body centre; every other solid keeps one tilt, so its faces read in 3D. */
    function orientSolid(ctx, mesh, solid, center) {
        const position = solid.tf.position;
        const outVec = new ctx.THREE.Vector3(position.x - center.x, position.y - center.y, position.z - center.z);
        if (solid.shape === 'screen' && outVec.lengthSq() > 0.01) mesh.quaternion.setFromUnitVectors(ctx.fwdAxis, outVec.normalize());
        else mesh.rotation.set(0.25, -0.35, 0.1);
    }

    /** The unit vector from the body centre to a module. */
    function outwardDirection(position, center) {
        const x = position.x - center.x;
        const y = position.y - center.y;
        const z = position.z - center.z;
        const length = Math.max(0.001, Math.sqrt(x * x + y * y + z * z));
        return { x: x / length, y: y / length, z: z / length };
    }

    function addCilia(solid, env) {
        const out = outwardDirection(solid.tf.position, env.bodyBounds.center);
        for (let cIdx = 0; cIdx < 8 && env.ciliaEntries.length < P.LIMITS.cilia; cIdx++) {
            const a = (cIdx / 8) * Math.PI * 2 + (solid.seed % 17) * 0.2;
            env.ciliaEntries.push(cilium(solid, out, a));
        }
    }

    function cilium(solid, out, a) {
        const tf = solid.tf;
        const jitter = 0.45;
        const nx = out.x + Math.cos(a) * jitter;
        const ny = out.y + Math.sin(a) * jitter;
        const nz = out.z + Math.sin(a * 1.5) * 0.28;
        const nLen = Math.max(0.001, Math.sqrt(nx * nx + ny * ny + nz * nz));
        const ux = nx / nLen;
        const uy = ny / nLen;
        const uz = nz / nLen;
        return {
            moduleId: solid.mod.id,
            x: tf.position.x + ux * tf.radius * 1.02,
            y: tf.position.y + uy * tf.radius * 1.02,
            z: tf.position.z + uz * tf.radius * 1.02,
            nx: ux, ny: uy, nz: uz,
            scale: Math.max(0.55, Math.min(1.4, tf.radius * 0.22)),
            color: solid.pal.rim
        };
    }

    function entryPort(mod, tf, ep, epIdx) {
        const ang = M.hashUnit(ep.id, 31) * Math.PI * 2;
        const elev = (M.hashUnit(ep.id, 37) - 0.5) * 1.1;
        const nx = Math.cos(elev) * Math.cos(ang);
        const ny = Math.sin(elev);
        const nz = Math.cos(elev) * Math.sin(ang);
        const dist = tf.radius * 1.03;
        return {
            ep: ep, mod: mod, exchange: null,
            x: tf.position.x + nx * dist,
            y: tf.position.y + ny * dist,
            z: tf.position.z + nz * dist,
            nx: nx, ny: ny, nz: nz,
            scale: Math.max(0.7, Math.min(1.5, tf.radius * 0.22)),
            color: ep.kind === 'main' ? '#5efce8' : '#7ae8ff',
            idx: epIdx
        };
    }

    /** The modules, channel, style and path of one vessel, or null when an end is missing. */
    function vesselPlan(ctx, vessel, env) {
        const srcMod = ctx.idx.modulesById.get(vessel.sourceModuleId);
        const dstMod = ctx.idx.modulesById.get(vessel.targetModuleId);
        if (!srcMod || !dstMod) return null;
        const tfA = P.nodeTransform(ctx, srcMod, 'module');
        const tfB = P.nodeTransform(ctx, dstMod, 'module');
        const channel = M.resolveVesselChannel(vessel, ctx.model, env.chMap);
        const info = M.classifyChannelInfo(vessel, channel, env.dark);
        const ps = info.style;
        const curve = buildOrganicCurve(ctx.THREE, tfA.position, tfB.position,
            { seedKey: vessel.id, bowScale: info.isStaticImport ? 0.14 : 0.22, undulate: ps.isUndulating });
        const isInferred = vessel.confidence === 'inferred';
        const baseRad = M.vesselRadius(vessel.distinctLineCount) * ps.radiusScale;
        return { vessel, srcMod, dstMod, tfA, tfB, channel, info, ps, curve, isInferred, baseRad };
    }

    function buildVessel(ctx, vessel, env) {
        const plan = vesselPlan(ctx, vessel, env);
        if (!plan) return;
        /** @type {any[]} */ const extraObjs = [];
        const obj = buildVesselMesh(ctx, plan, extraObjs);
        obj.userData = { hitKind: 'vessel', id: vessel.id, item: vessel };
        ctx.groups.vessel.add(obj);
        ctx.vesselObjects.set(vessel.id, {
            obj, extraObjs, vessel,
            channel: plan.channel,
            protocol: plan.info.protocol,
            styleKey: plan.info.styleKey,
            channelKind: plan.info.channelKind,
            isStaticImport: plan.info.isStaticImport,
            curve: plan.curve,
            isInferred: plan.isInferred
        });
        if (plan.info.isStaticImport) return;
        addValveRings(plan, env);
        addDockingPores(plan, env);
    }

    function buildVesselMesh(ctx, plan, extraObjs) {
        if (plan.info.isStaticImport) {
            // Static compile-time import: a dashed slate structural thread, visually distinct from live runtime channels
            return buildDashedCapillary(ctx.THREE, plan.curve, new ctx.THREE.Color(plan.ps.color).getHex(), 0.36);
        }
        if (plan.ps.isBraided) return buildBraidedBridge(ctx, plan, extraObjs);
        return buildChannelTube(ctx, plan);
    }

    /** Cross-runtime bridge: a luminous braided double helix. */
    function buildBraidedBridge(ctx, plan, extraObjs) {
        const THREE = ctx.THREE;
        const { ps, curve, baseRad, vessel } = plan;
        const braidA = buildBraidedStrandCurve(THREE, curve, 0, Math.max(0.16, baseRad * 1.15));
        const braidB = buildBraidedStrandCurve(THREE, curve, Math.PI, Math.max(0.16, baseRad * 1.15));
        const strandMaterial = function (opacity) {
            return new THREE.MeshPhongMaterial({
                color: ps.color, emissive: ps.emissive, shininess: 70, transparent: true, opacity, depthWrite: false
            });
        };
        const matA = strandMaterial(0.78);
        const matB = strandMaterial(0.66);
        const obj = new THREE.Mesh(new THREE.TubeGeometry(braidA, 24, baseRad * 0.62, 7, false), matA);
        const strand2 = new THREE.Mesh(new THREE.TubeGeometry(braidB, 24, baseRad * 0.56, 7, false), matB);
        strand2.userData = { hitKind: 'vessel', id: vessel.id, item: vessel };
        ctx.groups.vessel.add(strand2);
        extraObjs.push(strand2);
        return obj;
    }

    /** A real runtime call or protocol channel (in-process call, HTTP/REST, gRPC, IPC/queue, storage/SQL). */
    function buildChannelTube(ctx, plan) {
        const THREE = ctx.THREE;
        const { ps, curve, baseRad } = plan;
        const protocol = plan.info.protocol;
        const tubeGeom = new THREE.TubeGeometry(curve, ps.isUndulating ? 28 : 20, Math.max(0.08, baseRad), 8, false);
        const tubeMat = new THREE.MeshPhongMaterial({
            color: ps.color,
            emissive: ps.emissive,
            shininess: protocol === 'httpRpc' || protocol === 'grpc' ? 76 : 56,
            transparent: true,
            opacity: plan.isInferred ? 0.66 : 0.76,
            depthWrite: false
        });
        return new THREE.Mesh(tubeGeom, tubeMat);
    }

    /** Vascular valve rings along httpRpc arteries and double collar rings along grpc trunks. */
    function addValveRings(plan, env) {
        if (!plan.ps.hasValves || env.valveEntries.length >= P.LIMITS.valves) return;
        const grpc = plan.info.protocol === 'grpc';
        const ringCount = grpc ? 5 : 3;
        for (let ri = 1; ri <= ringCount && env.valveEntries.length < P.LIMITS.valves; ri++) {
            const u = ri / (ringCount + 1);
            env.valveEntries.push({
                vesselId: plan.vessel.id,
                pos: plan.curve.getPointAt(u),
                tan: plan.curve.getTangentAt(u).normalize(),
                radius: plan.baseRad * (grpc ? 1.55 : 1.38),
                color: plan.ps.color
            });
        }
    }

    function dockingPore(mod, tf, tangent, plan) {
        return {
            ep: null, mod: mod, exchange: null,
            x: tf.position.x + tangent.x * tf.radius * 1.01,
            y: tf.position.y + tangent.y * tf.radius * 1.01,
            z: tf.position.z + tangent.z * tf.radius * 1.01,
            nx: tangent.x, ny: tangent.y, nz: tangent.z,
            scale: Math.max(0.45, Math.min(1.05, plan.baseRad * 3.1)),
            color: plan.ps.color
        };
    }

    /** Glowing membrane docking pores where real runtime channels dock into module membranes. */
    function addDockingPores(plan, env) {
        if (env.portEntries.length >= P.LIMITS.ports - 2) return;
        const tanStart = plan.curve.getTangentAt(0.05).normalize();
        env.portEntries.push(dockingPore(plan.srcMod, plan.tfA, tanStart, plan));
        const tanEnd = plan.curve.getTangentAt(0.95).normalize().negate();
        env.portEntries.push(dockingPore(plan.dstMod, plan.tfB, tanEnd, plan));
    }

    Object.assign(P, { rebuildOrganismMeshes });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
