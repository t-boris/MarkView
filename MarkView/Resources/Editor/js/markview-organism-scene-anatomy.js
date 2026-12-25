// The structures drawn around the modules: message bus hubs, organ and cluster hulls, security
// shields and the ghosts of removed modules.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { shellGeometry, organDesign } = S.kit;

    /**
     * A message bus is one hub with a spoke to every module that publishes to it or subscribes from it.
     * @param {any} ctx
     * @param {boolean} dark
     */
    function buildMessageBuses(ctx, dark) {
        P.clearGroup(ctx, ctx.groups.bus, false);
        ctx.busObjects.clear();
        ctx.busPickables.length = 0;
        const model = ctx.model;
        const buses = (model && model.anatomy && model.anatomy.messageBuses) || [];
        if (!buses.length) return;
        const ps = M.protocolStyle('messageBus', dark);
        buses.forEach(function (/** @type {any} */ bus) { buildMessageBus(ctx, bus, ps); });
    }

    function busPosition(bus) {
        return {
            x: Number(bus.position && bus.position.x) || 0,
            y: Number(bus.position && bus.position.y) || 0,
            z: Number(bus.position && bus.position.z) || 0
        };
    }

    function addBusPart(ctx, mesh, position, userData) {
        mesh.position.set(position.x, position.y, position.z);
        mesh.renderOrder = 4;
        mesh.userData = userData;
        ctx.groups.bus.add(mesh);
        ctx.busPickables.push(mesh);
    }

    function buildMessageBus(ctx, bus, ps) {
        const THREE = ctx.THREE;
        const pos = busPosition(bus);
        const radius = M.busRadius((bus.subjects || []).length);
        const hub = new THREE.Mesh(
            new THREE.IcosahedronGeometry(radius * 0.62, 1),
            new THREE.MeshPhongMaterial({ color: ps.color, emissive: ps.emissive, shininess: 90, transparent: true, opacity: 0.92, flatShading: true })
        );
        addBusPart(ctx, hub, pos, { hitKind: 'messageBus', id: bus.id, item: bus });

        const ring = new THREE.Mesh(
            new THREE.TorusGeometry(radius, 0.11, 8, 40),
            new THREE.MeshBasicMaterial({ color: ps.color, transparent: true, opacity: 0.7 })
        );
        addBusPart(ctx, ring, pos, hub.userData);

        /** @type {Map<string, any>} */ const spokes = new Map();
        const at = { pos, radius, color: ps.color };
        M.busMembers(bus).forEach(function (/** @type {any} */ member) {
            const spoke = buildSpoke(ctx, member, at);
            if (spoke) spokes.set(member.moduleId, spoke);
        });
        ctx.busObjects.set(bus.id, { bus, pos, radius, hub, ring, spokes });
    }

    /** The straight tube from a bus hub to one member, or null when there is nothing to join. */
    function buildSpoke(ctx, member, at) {
        const THREE = ctx.THREE;
        const organ = ctx.organMeshes.get(member.moduleId);
        if (!organ) return null;
        const target = organ.tf.position;
        const from = new THREE.Vector3(at.pos.x, at.pos.y, at.pos.z);
        const to = new THREE.Vector3(target.x, target.y, target.z);
        const dir = to.clone().sub(from);
        const len = dir.length();
        if (len < 1e-3) return null;
        dir.multiplyScalar(1 / len);
        const start = from.clone().addScaledVector(dir, Math.min(at.radius * 0.62, len * 0.4));
        const end = to.clone().addScaledVector(dir, -Math.min(organ.tf.radius, len * 0.4));
        const curve = new THREE.LineCurve3(start, end);
        const spoke = new THREE.Mesh(
            new THREE.TubeGeometry(curve, 1, 0.07 + Math.min(0.09, (member.publishes + member.subscribes) * 0.008), 6, false),
            new THREE.MeshBasicMaterial({ color: at.color, transparent: true, opacity: 0.42, depthWrite: false })
        );
        spoke.renderOrder = 2;
        ctx.groups.bus.add(spoke);
        return spoke;
    }

    /**
     * @param {any} ctx
     * @param {boolean} dark
     */
    function buildRegionHulls(ctx, dark) {
        const model = ctx.model;
        const regions = (model && model.anatomy && model.anatomy.regions) || [];
        regions.forEach(function (/** @type {any} */ region) { buildRegionHull(ctx, region, dark); });
        // A restored snapshot can receive clicks before WebKit schedules its first frame.
        ctx.groups.region.updateWorldMatrix(true, true);
    }

    /** Rings, linked groups and clusters of fewer than two modules have no hull. */
    function hasHull(region) {
        const organ = region.kind === 'organ';
        if (region.isRing || region.kind === 'linked' || (!organ && (region.moduleIds || []).length < 2)) return false;
        return (Number(region.radius) || 0) > 0;
    }

    /** Unassigned code is rendered distinctly as a muted translucent cluster, never a dominant solid organ. */
    function isUnassignedOrgan(region) {
        return region && region.kind === 'organ' && region.id === 'organ:unassigned';
    }

    /** An organ is the solid of the system that leads it; unassigned code stays muted translucent; a cluster stays a faint sphere. */
    function hullMesh(ctx, region, mix, dark) {
        const THREE = ctx.THREE;
        if (isUnassignedOrgan(region)) {
            const geometry = new THREE.IcosahedronGeometry(1, 2);
            const material = new THREE.MeshPhongMaterial({
                color: dark ? '#64748b' : '#94a3b8',
                emissive: dark ? '#1e293b' : '#334155',
                shininess: 24,
                transparent: true,
                opacity: 0.28,
                depthWrite: false
            });
            return new THREE.Mesh(geometry, material);
        }
        const geometry = mix
            ? shellGeometry(THREE, organDesign(ctx.model, region, mix), M.systemPalette(mix.role || mix.dominant, dark))
            : new THREE.SphereGeometry(1, 28, 18);
        const material = region.kind === 'organ' ? new THREE.MeshPhongMaterial({ shininess: 68, vertexColors: true }) : new THREE.MeshBasicMaterial({
            color: dark ? region.colorDark : region.colorLight,
            transparent: true,
            opacity: region.kind === 'system' ? 0.07 : 0.045,
            depthWrite: false,
            side: THREE.BackSide
        });
        return new THREE.Mesh(geometry, material);
    }

    function buildRegionHull(ctx, region, dark) {
        if (!hasHull(region)) return;
        const radius = Number(region.radius) || 0;
        const mix = region.kind === 'organ' ? M.organComposition(region, ctx.model.anatomy) : null;
        const unresolved = isUnassignedOrgan(region);
        const mesh = hullMesh(ctx, region, mix, dark);
        const c = region.center || { x: 0, y: 0, z: 0 };
        mesh.position.set(c.x, c.y, c.z);
        mesh.scale.setScalar(radius + 1.6);
        mesh.renderOrder = unresolved ? 1 : 0;
        mesh.userData.regionId = region.id;
        ctx.groups.region.add(mesh);
        const hull = { region: region, mesh: mesh, mix: mix, unresolved: unresolved, arcs: [], halo: null };
        ctx.regionHulls.push(hull);
        if (!mix) return;
        mesh.rotation.set(0.25, -0.35, 0.1);
        buildCompositionRing(ctx, hull, radius, dark);
    }

    /**
     * Composition ring: one arc per system, sized by its share of the organ's modules. The arcs lie in
     * the XY plane and are turned to the camera every frame; they are never picked.
     */
    function buildCompositionRing(ctx, hull, radius, dark) {
        const THREE = ctx.THREE;
        const mix = hull.mix;
        const ringRadius = radius + 1.6 + Math.max(0.5, radius * 0.09);
        const tube = hull.unresolved ? Math.max(0.10, radius * 0.018) : Math.max(0.16, radius * 0.035);
        if (hull.unresolved) {
            const ring = new THREE.Mesh(
                new THREE.TorusGeometry(ringRadius, tube, 8, 64),
                new THREE.MeshBasicMaterial({
                    color: dark ? '#94a3b8' : '#64748b',
                    transparent: true,
                    opacity: 0.42,
                    depthWrite: false
                })
            );
            ring.position.copy(hull.mesh.position);
            ring.userData.ringStart = 0;
            ctx.groups.region.add(ring);
            hull.arcs.push(ring);
        } else {
            const gap = mix.systems.length > 1 ? 0.07 : 0;
            let start = Math.PI / 2;
            mix.systems.forEach(function (part) {
                const arc = Math.PI * 2 * part.count / mix.total;
                const seg = new THREE.Mesh(
                    new THREE.TorusGeometry(ringRadius, tube, 8, 72, Math.max(0.02, arc - gap)),
                    new THREE.MeshBasicMaterial({ color: M.systemPalette(part.system, dark).membrane })
                );
                seg.position.copy(hull.mesh.position);
                seg.userData.ringStart = start - arc + gap / 2;
                start -= arc;
                ctx.groups.region.add(seg);
                hull.arcs.push(seg);
            });
        }
        hull.halo = new THREE.Mesh(
            new THREE.TorusGeometry(ringRadius + tube * 2.6, tube * 0.55, 8, 72),
            new THREE.MeshBasicMaterial({ color: '#ffffff' })
        );
        hull.halo.position.copy(hull.mesh.position);
        hull.reach = ringRadius + tube * 3.4;
        ctx.groups.region.add(hull.halo);
    }

    /**
     * Build clickable hexagonal 3D Security Shield Gates on external boundaries and
     * translucent geodesic shield halos around modules enforcing security controls (DEC-019).
     * @param {any} ctx
     * @param {boolean} dark
     */
    function buildSecurityShields(ctx, dark) {
        P.clearGroup(ctx, ctx.groups.security, false);
        ctx.securityPickables.length = 0;
        ctx.securityGateObjects.clear();
        ctx.securityHaloMeshes.clear();

        const sec = ctx.model && ctx.model.anatomy && ctx.model.anatomy.security;
        if (!sec) return;

        // 1. Hexagonal boundary security gates placed directly across external I/O streams
        (sec.boundaryAssessments || []).forEach(function (assessment) { buildSecurityGate(ctx, assessment, dark); });
        // 2. Translucent protective geodesic shield halos around guarded modules
        const haloCol = dark ? '#2ee89a' : '#0b8a57';
        (sec.guardedModuleIds || []).forEach(function (modId) { buildSecurityHalo(ctx, modId, haloCol); });
    }

    /** The gate stands along the primary stream between the external node and a connected module. */
    function gatePlacement(THREE, exEntry) {
        const position = new THREE.Vector3(exEntry.pos.x * 0.72, exEntry.pos.y * 0.72, exEntry.pos.z * 0.72);
        const tangent = new THREE.Vector3(0, 0, 1);
        const first = exEntry.curvesByMod.values().next();
        if (first && first.value) {
            const curve = first.value;
            const tGate = exEntry.exchange.direction === 'outbound' ? 0.56 : 0.44;
            curve.getPointAt(tGate, position);
            curve.getTangentAt(tGate, tangent).normalize();
        }
        return { position, tangent };
    }

    function addSecurityMesh(ctx, mesh, place, assessment) {
        mesh.position.copy(place.position);
        mesh.quaternion.setFromUnitVectors(ctx.fwdAxis, place.tangent);
        mesh.userData = { hitKind: 'securityBoundary', id: assessment.exchangeId, item: assessment };
        ctx.groups.security.add(mesh);
        ctx.securityPickables.push(mesh);
    }

    function buildSecurityGate(ctx, assessment, dark) {
        const THREE = ctx.THREE;
        const exEntry = ctx.exchangeObjects.get(assessment.exchangeId);
        if (!exEntry) return;
        const status = assessment.status || 'partial';
        const meta = P.securityMeta(status);
        const colStr = dark ? meta.colorDark : meta.colorLight;
        const place = gatePlacement(THREE, exEntry);

        const ringGeom = new THREE.TorusGeometry(1.42, 0.14, 6, 6);
        const ringMat = new THREE.MeshBasicMaterial({ color: colStr, transparent: true, opacity: 0.96 });
        const ringMesh = new THREE.Mesh(ringGeom, ringMat);
        ringMesh.renderOrder = 6;
        addSecurityMesh(ctx, ringMesh, place, assessment);

        const coreGeom = new THREE.CylinderGeometry(1.16, 1.16, 0.14, 6);
        coreGeom.rotateX(Math.PI * 0.5);
        const coreMat = new THREE.MeshBasicMaterial({
            color: colStr, transparent: true, opacity: status === 'exposed' ? 0.34 : 0.24,
            side: THREE.DoubleSide, depthWrite: false
        });
        const coreMesh = new THREE.Mesh(coreGeom, coreMat);
        coreMesh.renderOrder = 5;
        addSecurityMesh(ctx, coreMesh, place, assessment);

        const p = place.position;
        ctx.securityGateObjects.set(assessment.exchangeId, {
            assessment, pos: { x: p.x, y: p.y, z: p.z }, ringMesh, coreMesh, status
        });
    }

    function buildSecurityHalo(ctx, modId, color) {
        const THREE = ctx.THREE;
        const modEntry = ctx.organMeshes.get(modId);
        if (!modEntry) return;
        const haloGeom = new THREE.IcosahedronGeometry(1, 1);
        const haloMat = new THREE.MeshBasicMaterial({ color, wireframe: true, transparent: true, opacity: 0.32, depthWrite: false });
        const haloMesh = new THREE.Mesh(haloGeom, haloMat);
        haloMesh.position.set(modEntry.tf.position.x, modEntry.tf.position.y, modEntry.tf.position.z);
        haloMesh.scale.setScalar((modEntry.tf.radius || 2.5) * 1.16);
        haloMesh.renderOrder = 5;
        ctx.groups.security.add(haloMesh);
        ctx.securityHaloMeshes.set(modId, haloMesh);
    }

    /**
     * Build clickable crimson ghost silhouettes for modules removed between base and target revisions (DEC-020).
     * @param {any} ctx
     * @param {boolean} dark
     */
    function buildDiffGhosts(ctx, dark) {
        P.clearGroup(ctx, ctx.groups.diffGhost, false);
        ctx.diffGhostPickables.length = 0;
        ctx.diffGhostObjects.clear();

        const diff = ctx.revisionDiff;
        if (!diff || !(diff.removedModuleModels || []).length) return;
        const color = dark ? '#ff4d6d' : '#c4183c';
        const positions = diff.removedModulePositions || {};
        (diff.removedModuleModels || []).forEach(function (mod, idxRem) {
            const placement = positions[mod.id];
            buildDiffGhost(ctx, mod, ghostPlacement(mod, placement, idxRem), color);
        });
    }

    /** The diff record of a removed module, or one that states it was removed whole. */
    function removedModuleDiff(ctx, mod) {
        const known = ctx.revisionDiffIdx.byModuleId.get(mod.id);
        if (known) return known;
        return {
            moduleId: mod.id, name: mod.name, modulePath: mod.modulePath, status: 'removed',
            locBefore: mod.loc || 0, locAfter: 0, locDelta: -(mod.loc || 0),
            filesBefore: mod.fileCount || 0, filesAfter: 0,
            functionsBefore: 0, functionsAfter: 0,
            addedFiles: [], removedFiles: [], modifiedFiles: []
        };
    }

    /** Where a removed module stood; without a recorded position, in rows below the body. */
    function ghostPlacement(mod, placement, index) {
        const pos = placement && placement.position
            ? { x: Number(placement.position.x) || 0, y: Number(placement.position.y) || 0, z: Number(placement.position.z) || 0 }
            : { x: -12 + (index % 4) * 8, y: -8 - Math.floor(index / 4) * 6, z: 6 };
        const radius = Math.max(1.4, (placement && Number(placement.radius)) || M.organRadius(mod.loc || 80));
        return { pos, radius };
    }

    function addGhostMesh(ctx, mesh, at, userData) {
        mesh.position.set(at.pos.x, at.pos.y, at.pos.z);
        mesh.scale.setScalar(at.scale);
        mesh.renderOrder = at.renderOrder;
        mesh.userData = userData;
        ctx.groups.diffGhost.add(mesh);
        ctx.diffGhostPickables.push(mesh);
    }

    function buildDiffGhost(ctx, mod, place, color) {
        const THREE = ctx.THREE;
        const modDiff = removedModuleDiff(ctx, mod);
        const { pos, radius } = place;
        const hit = function () { return { hitKind: 'removedModule', id: mod.id, item: modDiff }; };

        const shellGeom = new THREE.IcosahedronGeometry(1, 1);
        const shellMat = new THREE.MeshBasicMaterial({ color, wireframe: true, transparent: true, opacity: 0.62, depthWrite: false });
        const shellMesh = new THREE.Mesh(shellGeom, shellMat);
        addGhostMesh(ctx, shellMesh, { pos, scale: radius, renderOrder: 5 }, hit());

        const coreGeom = new THREE.IcosahedronGeometry(1, 1);
        const coreMat = new THREE.MeshBasicMaterial({ color, transparent: true, opacity: 0.16, side: THREE.DoubleSide, depthWrite: false });
        const coreMesh = new THREE.Mesh(coreGeom, coreMat);
        addGhostMesh(ctx, coreMesh, { pos, scale: radius * 0.92, renderOrder: 4 }, hit());

        ctx.diffGhostObjects.set(mod.id, { mod, diff: modDiff, pos, radius, shellMesh, coreMesh });
    }

    Object.assign(P, { buildMessageBuses, buildRegionHulls, buildSecurityShields, buildDiffGhosts });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
