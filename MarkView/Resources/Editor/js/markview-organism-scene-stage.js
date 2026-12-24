// The fixed furniture of the 3D scene: camera, orbit controls, lights, groups, the shared geometry and
// material templates with their instanced pools, the ambient particles, and the release of all of them.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { createOrganicGeometry, createSoftGlowTexture } = S.kit;

    function createCamera(ctx) {
        const THREE = ctx.THREE;
        ctx.scene = new THREE.Scene();
        ctx.camera = new THREE.PerspectiveCamera(45, 1, 0.2, 2600);
        ctx.camera.position.set(16, 18, 56);

        const controls = new THREE.OrbitControls(ctx.camera, ctx.renderer.domElement);
        Object.assign(controls, {
            enableDamping: true, dampingFactor: 0.08, enablePan: true, screenSpacePanning: true, panSpeed: 1.25,
            minDistance: 2.2, maxDistance: 680, rotateSpeed: 0.72, zoomSpeed: 0.95
        });
        ctx.controls = controls;
    }

    /** Biological microscopy lighting rig: cool cyan rim + warm subsurface key + deep ventral bounce. */
    function createLights(ctx) {
        const THREE = ctx.THREE;
        ctx.hemiLight = new THREE.HemisphereLight(0xc2f6f0, 0x102536, 1.18);
        const keyLight = new THREE.DirectionalLight(0xfff1dc, 1.28);
        keyLight.position.set(34, 48, 38);
        const rimLight = new THREE.DirectionalLight(0x52e5dc, 0.92);
        rimLight.position.set(-44, -18, -36);
        ctx.scene.add(ctx.hemiLight, keyLight, rimLight);
    }

    /** Root scene groups, added to the world in drawing order. */
    function createGroups(ctx) {
        const THREE = ctx.THREE;
        const world = new THREE.Group();
        const groups = { world: world };
        const order = ['body', 'region', 'vessel', 'external', 'bus', 'fileVessel', 'organ', 'security', 'diffGhost',
            'insideShell', 'packet', 'overlay'];
        order.forEach(function (name) { groups[name] = new THREE.Group(); });
        groups.security.visible = false;
        groups.diffGhost.visible = false;
        groups.insideShell.visible = false;
        world.add(...order.map(function (name) { return groups[name]; }));
        ctx.scene.add(world);
        ctx.groups = groups;
    }

    /** Shared organic templates for the instanced layers and the markers (zero per-frame geometry allocation). */
    function createSharedGeometries(ctx) {
        const THREE = ctx.THREE;
        ctx.geoms = {
            cell: createOrganicGeometry(THREE, 17, 2, 0.10, 1.22),
            cellMembrane: createOrganicGeometry(THREE, 23, 2, 0.07, 1.20),
            organelle: createOrganicGeometry(THREE, 41, 1, 0.09, 1.14),
            port: new THREE.TorusGeometry(0.28, 0.085, 10, 18),
            cilia: new THREE.ConeGeometry(0.06, 0.42, 6),
            valve: new THREE.TorusGeometry(1.0, 0.24, 8, 16),
            vertebra: new THREE.TorusGeometry(1.0, 0.24, 10, 20),
            sphere: new THREE.SphereGeometry(0.32, 14, 12),
            diamond: new THREE.OctahedronGeometry(0.38, 0),
            ripple: new THREE.TorusGeometry(0.65, 0.045, 8, 28),
            stasis: new THREE.TorusGeometry(0.75, 0.075, 10, 30),
            error: createOrganicGeometry(THREE, 99, 1, 0.24, 1.0),
            beacon: new THREE.ConeGeometry(0.28, 1.4, 6)
        };
        const g = ctx.geoms;
        /** Geometries that outlive the groups they are drawn in. */
        ctx.keptGeoms = new Set([g.sphere, g.diamond, g.ripple, g.stasis, g.error, g.beacon, g.vertebra]);
    }

    /** Protocol-specific packet geometries. */
    function createPacketGeometries(ctx) {
        const THREE = ctx.THREE;
        const spark = new THREE.ConeGeometry(0.18, 0.62, 7);
        spark.rotateX(Math.PI * 0.5);
        const twin = new THREE.SphereGeometry(0.20, 10, 8);
        const corpuscle = new THREE.SphereGeometry(0.30, 12, 10);
        corpuscle.scale(1.15, 0.48, 1.15);
        const ring = new THREE.TorusGeometry(0.26, 0.09, 8, 16);
        const vesicle = createOrganicGeometry(THREE, 73, 1, 0.14, 1.0);
        vesicle.scale(0.25, 0.25, 0.25);
        const globule = new THREE.DodecahedronGeometry(0.27, 0);
        ctx.packetGeoms = { spark, twin, corpuscle, ring, vesicle, globule };
    }

    /** Double-membrane living cell materials. */
    function createCellMaterials(ctx) {
        const THREE = ctx.THREE;
        const phong = function (options) { return new THREE.MeshPhongMaterial(Object.assign({ transparent: true }, options)); };
        ctx.mats = {
            cell: phong({ color: 0xffffff, emissive: 0x0b2a30, shininess: 52, opacity: 0.90 }),
            cellMembrane: phong({ color: 0xffffff, emissive: 0x16444f, shininess: 90, opacity: 0.26, depthWrite: false }),
            organelle: phong({ color: 0xffffff, emissive: 0x1d4a52, shininess: 68, opacity: 0.95 }),
            port: phong({ color: 0x62ffe8, emissive: 0x26b5a5, shininess: 72, opacity: 0.94 }),
            cilia: new THREE.MeshBasicMaterial({ color: 0x80fff4, transparent: true, opacity: 0.78 }),
            valve: phong({ color: 0xffffff, emissive: 0x4a1026, shininess: 64, opacity: 0.72, depthWrite: false })
        };
    }

    /** An empty instanced pool with its colour buffer already allocated. */
    function instancedPool(ctx, spec, renderOrder) {
        const THREE = ctx.THREE;
        const mesh = new THREE.InstancedMesh(spec.geometry, spec.material, spec.capacity);
        mesh.setColorAt(0, new THREE.Color(spec.color));
        mesh.count = 0;
        mesh.frustumCulled = false;
        mesh.renderOrder = renderOrder;
        return mesh;
    }

    function createInstancedPools(ctx) {
        const g = ctx.geoms;
        const m = ctx.mats;
        const L = P.LIMITS;
        const pool = function (geometry, material, capacity, color, renderOrder) {
            return instancedPool(ctx, { geometry, material, capacity, color }, renderOrder);
        };
        const inst = {
            file: pool(g.cell, m.cell, L.files, 0xffffff, 2),
            fileMembrane: pool(g.cellMembrane, m.cellMembrane, L.files, 0x62ffe8, 3),
            fn: pool(g.organelle, m.organelle, L.functions, 0xffffff, 3),
            port: pool(g.port, m.port, L.ports, 0x62ffe8, 5),
            cilia: pool(g.cilia, m.cilia, L.cilia, 0x88fff4, 4),
            valve: pool(g.valve, m.valve, L.valves, 0xff4d6d, 3)
        };
        ctx.groups.world.add(inst.file, inst.fileMembrane, inst.fn, inst.port, inst.cilia, inst.valve);
        ctx.inst = inst;
    }

    /** Zero-allocation instanced pools for the 6 protocol packet morphologies. */
    function createPacketPools(ctx) {
        const THREE = ctx.THREE;
        const basic = function () { return new THREE.MeshBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.96 }); };
        const phong = function (emissive, shininess, opacity) {
            return new THREE.MeshPhongMaterial({ color: 0xffffff, emissive, shininess, transparent: true, opacity });
        };
        ctx.packetMats = {
            spark: basic(),
            twin: basic(),
            corpuscle: phong(0x5c1122, 80, 0.96),
            ring: basic(),
            vesicle: phong(0x0c4f34, 65, 0.92),
            globule: phong(0x5e3c05, 55, 0.94)
        };
        ctx.packetPools = {};
        Object.keys(ctx.packetMats).forEach(function (kind) {
            const capacity = kind === 'twin' ? P.LIMITS.packets * 2 : P.LIMITS.packets;
            const spec = { geometry: ctx.packetGeoms[kind], material: ctx.packetMats[kind], capacity, color: 0xffffff };
            ctx.packetPools[kind] = new THREE.InstancedMesh(spec.geometry, spec.material, spec.capacity);
        });
        Object.keys(ctx.packetPools).forEach(function (kind) {
            const pool = ctx.packetPools[kind];
            pool.setColorAt(0, new THREE.Color(0xffffff));
            pool.count = 0;
            pool.frustumCulled = false;
            pool.renderOrder = 6;
            ctx.groups.packet.add(pool);
        });
    }

    /** Ambient floating extracellular micro-vesicles. */
    function createDust(ctx) {
        const THREE = ctx.THREE;
        const texture = createSoftGlowTexture(THREE);
        const count = 260;
        const positions = new Float32Array(count * 3);
        for (let i = 0; i < count; i++) {
            positions[i * 3] = (M.hashUnit('dust', i * 3) - 0.5) * 165;
            positions[i * 3 + 1] = (M.hashUnit('dust', i * 3 + 1) - 0.5) * 118;
            positions[i * 3 + 2] = (M.hashUnit('dust', i * 3 + 2) - 0.5) * 165;
        }
        const geom = new THREE.BufferGeometry();
        geom.setAttribute('position', new THREE.BufferAttribute(positions, 3));
        const mat = new THREE.PointsMaterial({
            size: 1.25, map: texture, transparent: true, opacity: 0.30, depthWrite: false,
            blending: THREE.AdditiveBlending, color: 0x6ceee0
        });
        const points = new THREE.Points(geom, mat);
        ctx.scene.add(points);
        ctx.dust = { points, geom, mat, texture };
    }

    /**
     * Invalidate and recompute an InstancedMesh boundingSphere after matrix/count updates.
     * Three.js caches `InstancedMesh.boundingSphere` on the very first raycast; without refreshing it
     * whenever `count` or instance transforms change, raycasting against dynamically updated files/functions
     * silently misses every click & double-click (DEC-022).
     * @param {any} instMesh
     */
    function refreshInstancedBounds(instMesh) {
        if (!instMesh) return;
        instMesh.boundingBox = null;
        if (instMesh.count > 0 && typeof instMesh.computeBoundingSphere === 'function') {
            instMesh.computeBoundingSphere();
        } else {
            instMesh.boundingSphere = null;
        }
    }

    /** Publish the instances written into a pool. */
    function commitInstances(mesh, count) {
        mesh.count = count;
        mesh.instanceMatrix.needsUpdate = true;
        if (mesh.instanceColor) mesh.instanceColor.needsUpdate = true;
    }

    /**
     * Safely dispose all children in a THREE.Group.
     * @param {any} ctx
     * @param {any} group
     * @param {boolean=} keepSharedGeom
     */
    function clearGroup(ctx, group, keepSharedGeom) {
        while (group.children.length > 0) {
            const child = group.children[0];
            group.remove(child);
            disposeChild(ctx, child, keepSharedGeom);
        }
    }

    function disposeChild(ctx, child, keepSharedGeom) {
        if (!keepSharedGeom && child.geometry && !ctx.keptGeoms.has(child.geometry)) {
            child.geometry.dispose();
        }
        if (!child.material) return;
        if (Array.isArray(child.material)) child.material.forEach(function (m) { m.dispose(); });
        else child.material.dispose();
    }

    function buildStage(ctx) {
        createLights(ctx);
        createGroups(ctx);
        createSharedGeometries(ctx);
        createPacketGeometries(ctx);
        createCellMaterials(ctx);
        createInstancedPools(ctx);
        createPacketPools(ctx);
        createDust(ctx);
    }

    function disposeGroups(ctx) {
        const g = ctx.groups;
        [g.body, g.organ, g.region, g.security, g.diffGhost, g.insideShell, g.vessel, g.external, g.fileVessel]
            .forEach(function (group) { clearGroup(ctx, group, false); });
        clearGroup(ctx, g.overlay, true);
    }

    function disposeResources(ctx) {
        const release = function (resources) {
            Object.values(resources).forEach(function (resource) { resource.dispose(); });
        };
        release(ctx.geoms);
        release(ctx.packetGeoms);
        release(ctx.packetMats);
        release(ctx.mats);
        ctx.dust.geom.dispose();
        ctx.dust.mat.dispose();
        ctx.dust.texture.dispose();
        ctx.renderer.dispose();
    }

    Object.assign(P, {
        createCamera, buildStage, refreshInstancedBounds, commitInstances, clearGroup, disposeGroups, disposeResources
    });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
