// Solids, silhouettes, curves and body placement shared by the WebGL scene and the 2D canvas.
(function (/** @type {any} */ S, M) {
    'use strict';

    /** @type {any} */ const kit = S.kit = S.kit || {};

    /**
     * Create an organically perturbed generic cellular geometry (cells, organelles, error spores).
     * @param {any} THREE
     * @param {number} seed
     * @param {number} detail
     * @param {number} amplitude
     * @param {number=} stretchY
     */
    function createOrganicGeometry(THREE, seed, detail, amplitude, stretchY) {
        const geom = new THREE.IcosahedronGeometry(1, detail);
        const pos = geom.attributes.position;
        const p1 = (seed % 97) * 0.13;
        const p2 = ((seed >>> 6) % 89) * 0.17;
        const p3 = ((seed >>> 12) % 83) * 0.19;
        const sy = stretchY || 1;
        for (let i = 0; i < pos.count; i++) {
            const x = pos.getX(i);
            const y = pos.getY(i);
            const z = pos.getZ(i);
            const h1 = Math.sin(x * 2.4 + p1) * Math.cos(y * 2.2 + p2) * Math.sin(z * 2.5 + p3);
            const h2 = Math.sin((x + y) * 3.7 + p2) * Math.cos((y - z) * 3.4 + p1) * 0.45;
            const h3 = Math.cos(x * 5.1 - z * 4.8 + p3) * 0.22;
            const scale = 1 + amplitude * (h1 + h2 + h3);
            pos.setXYZ(i, x * scale, y * scale * sy, z * scale);
        }
        pos.needsUpdate = true;
        geom.computeVertexNormals();
        return geom;
    }

    /**
     * The solid of a system (`SYSTEM_PALETTE[...].shape`), one silhouette per system, used for a module and for
     * the shell of an organ led by that system. Every solid is centred and fits a sphere of radius 1.
     * @param {any} THREE
     * @param {string} shape
     */
    function createSystemShapeGeometry(THREE, shape) {
        let geom;
        switch (shape) {
            case 'screen': geom = new THREE.BoxGeometry(1.7, 1.15, 0.36); break;
            case 'crystal': geom = new THREE.IcosahedronGeometry(1, 0); break;
            case 'loop': geom = new THREE.TorusGeometry(0.7, 0.28, 14, 40); break;
            case 'drum': geom = new THREE.CylinderGeometry(0.75, 0.75, 1.2, 36); break;
            case 'block': geom = new THREE.BoxGeometry(1.15, 1.15, 1.15); break;
            case 'nut': geom = new THREE.CylinderGeometry(0.85, 0.85, 0.6, 6); break;
            case 'pyramid': geom = new THREE.ConeGeometry(0.9, 1.5, 4); break;
            case 'diamond': geom = new THREE.OctahedronGeometry(1, 0); break;
            case 'plug': geom = new THREE.CapsuleGeometry(0.45, 1.0, 8, 20); break;
            default: geom = new THREE.SphereGeometry(1, 28, 18);
        }
        geom.center();
        geom.computeBoundingSphere();
        const fit = 1 / geom.boundingSphere.radius;
        geom.scale(fit, fit, fit);
        return geom;
    }


    /** @typedef {{ x: number, y: number, r: number }} Disc */
    /** @param {CanvasRenderingContext2D} ctx @param {Disc} d @param {number} sides @param {number} turn @param {number} [sy] */
    function tracePolygon(ctx, d, sides, turn, sy = 1) {
        for (let i = 0; i < sides; i++) {
            const a = turn + i / sides * Math.PI * 2;
            ctx[i ? 'lineTo' : 'moveTo'](d.x + Math.cos(a) * d.r, d.y + Math.sin(a) * d.r * sy);
        }
        ctx.closePath();
    }

    /** @type {Map<string, (ctx: CanvasRenderingContext2D, d: Disc) => void>} */
    const silhouettes = new Map([
        ['screen', (ctx, { x, y, r }) => ctx.rect(x - r * 0.95, y - r * 0.62, r * 1.9, r * 1.24)],
        ['crystal', (ctx, d) => tracePolygon(ctx, d, 5, -Math.PI / 2)],
        ['loop', (ctx, { x, y, r }) => {
            ctx.arc(x, y, r, 0, Math.PI * 2);
            ctx.moveTo(x + r * 0.45, y);
            ctx.arc(x, y, r * 0.45, 0, Math.PI * 2);
        }],
        ['drum', (ctx, { x, y, r }) => {
            ctx.ellipse(x, y - r * 0.55, r * 0.78, r * 0.28, 0, Math.PI, 0);
            ctx.lineTo(x + r * 0.78, y + r * 0.55);
            ctx.ellipse(x, y + r * 0.55, r * 0.78, r * 0.28, 0, 0, Math.PI);
            ctx.closePath();
        }],
        ['block', (ctx, { x, y, r }) => ctx.rect(x - r * 0.75, y - r * 0.75, r * 1.5, r * 1.5)],
        ['nut', (ctx, d) => tracePolygon(ctx, d, 6, 0, 0.9)],
        ['pyramid', (ctx, d) => tracePolygon(ctx, d, 3, -Math.PI / 2)],
        ['diamond', (ctx, d) => tracePolygon(ctx, d, 4, -Math.PI / 2)],
        ['plug', (ctx, { x, y, r }) => {
            ctx.arc(x, y - r * 0.5, r * 0.5, Math.PI, 0);
            ctx.arc(x, y + r * 0.5, r * 0.5, 0, Math.PI);
            ctx.closePath();
        }]
    ]);

    /**
     * Trace the flat silhouette of a system solid for the 2D canvas: the same nine shapes, seen from the front.
     * @param {CanvasRenderingContext2D} ctx
     * @param {string} shape
     * @param {number} x
     * @param {number} y
     * @param {number} r
     */
    function traceSystemShape(ctx, shape, x, y, r) {
        ctx.beginPath();
        const trace = silhouettes.get(shape);
        if (trace) trace(ctx, { x, y, r });
        else ctx.arc(x, y, r, 0, Math.PI * 2);
    }

    /**
     * Sculpt a translucent organic outer body dermis silhouette around the organism's bounds (DEC-013).
     * Gentle cephalic dome at top (+y), soft thoracic breadth, and tapered caudal base (-y).
     * @param {any} THREE
     */
    function createBodyDermisGeometry(THREE) {
        const geom = new THREE.SphereGeometry(1, 44, 30);
        const pos = geom.attributes.position;
        for (let i = 0; i < pos.count; i++) {
            const x = pos.getX(i);
            const y = pos.getY(i);
            const z = pos.getZ(i);
            // Organic anatomical torso silhouette: broader upper thorax/cranium, soft waist, tapered tail
            const cranialBulge = y > 0.25 ? (1 + 0.09 * Math.sin((y - 0.25) * Math.PI)) : 1.0;
            const waistPinch = 1 - 0.08 * Math.exp(-Math.pow(y + 0.1, 2) * 8);
            const caudalTaper = y < -0.35 ? (1 + (y + 0.35) * 0.26) : 1.0;
            const dorsalArch = -0.06 * (1 - y * y);
            const organicBreath = 1 + 0.025 * Math.sin(y * 4.2) * Math.cos(x * 3.1);
            const wx = cranialBulge * waistPinch * caudalTaper * organicBreath;
            const wz = (0.92 + 0.08 * Math.max(0, y)) * waistPinch * caudalTaper;
            pos.setXYZ(i, x * wx, y * 1.04, z * wz + dorsalArch);
        }
        pos.needsUpdate = true;
        geom.computeVertexNormals();
        return geom;
    }

    /**
     * Build a smooth organic 3D curve between two points (never a rigid straight stick).
     * Supports undulating lymphatic curves when `undulate` is true.
     * @param {any} THREE
     * @param {{ x: number, y: number, z: number }} a
     * @param {{ x: number, y: number, z: number }} b
     * @param {{ seedKey: string, bowScale?: number, undulate?: boolean }} shape
     */
    function buildOrganicCurve(THREE, a, b, { seedKey, bowScale, undulate }) {
        const p0 = new THREE.Vector3(a.x, a.y, a.z);
        const p3 = new THREE.Vector3(b.x, b.y, b.z);
        const delta = new THREE.Vector3().subVectors(p3, p0);
        const len = delta.length();
        if (len < 0.001) return selfLoopCurve(THREE, p0, bowScale);
        const frame = bendFrame(THREE, delta, seedKey);
        const bend = Math.min(8.5, Math.max(0.7, len * (bowScale || 0.22)));
        if (undulate) return undulatingCurve(THREE, { p0, p3, len, bend }, frame);
        const c1 = p0.clone().lerp(p3, 0.32).addScaledVector(frame.n1, bend);
        const c2 = p0.clone().lerp(p3, 0.68).addScaledVector(frame.n2, bend * 0.82);
        return new THREE.CatmullRomCurve3([p0, c1, c2, p3]);
    }

    function selfLoopCurve(THREE, p0, bowScale) {
        const loopR = Math.max(0.85, bowScale || 1.2);
            return new THREE.CatmullRomCurve3([
                p0.clone(),
                p0.clone().add(new THREE.Vector3(loopR * 0.75, loopR * 0.85, loopR * 0.35)),
                p0.clone().add(new THREE.Vector3(-loopR * 0.65, loopR * 0.95, -loopR * 0.4)),
                p0.clone().add(new THREE.Vector3(0.05, 0.05, 0.05))
            ]);
    }

    // The two bow directions and the sideways axis of a curve, fixed by its seed.
    function bendFrame(THREE, delta, seedKey) {
        const dir = delta.clone().normalize();
        const refUp = Math.abs(dir.y) > 0.88 ? new THREE.Vector3(1, 0, 0) : new THREE.Vector3(0, 1, 0);
        const ortho1 = new THREE.Vector3().crossVectors(dir, refUp).normalize();
        const ortho2 = new THREE.Vector3().crossVectors(dir, ortho1).normalize();

        const angle = M.hashUnit(seedKey, 19) * Math.PI * 2;
        const twist = (M.hashUnit(seedKey, 23) - 0.5) * 1.1;

        const n1 = ortho1.clone().multiplyScalar(Math.cos(angle)).add(ortho2.clone().multiplyScalar(Math.sin(angle)));
        const n2 = ortho1.clone().multiplyScalar(Math.cos(angle + twist)).add(ortho2.clone().multiplyScalar(Math.sin(angle + twist)));
        return { n1, n2, ortho2 };
    }

    function undulatingCurve(THREE, { p0, p3, len, bend }, { n1, ortho2 }) {
        const pts = [p0];
        const amp = Math.min(2.2, Math.max(0.45, len * 0.09));
        for (let k = 1; k <= 5; k++) {
            const f = k / 6;
            const base = p0.clone().lerp(p3, f);
            const arch = Math.sin(f * Math.PI) * bend * 0.65;
            const wave = Math.sin(f * Math.PI * 3) * amp;
            base.addScaledVector(n1, arch).addScaledVector(ortho2, wave);
            pts.push(base);
        }
        pts.push(p3);
        return new THREE.CatmullRomCurve3(pts);
    }

    /**
     * Build a helical braided twin strand around a base organic curve (for cross-runtime bridge synapses).
     * @param {any} THREE
     * @param {any} baseCurve
     * @param {number} phaseOffset
     * @param {number} braidRadius
     */
    function buildBraidedStrandCurve(THREE, baseCurve, phaseOffset, braidRadius) {
        const samples = 22;
        const pts = [];
        const upRef = new THREE.Vector3(0, 1, 0);
        const altRef = new THREE.Vector3(1, 0, 0);
        for (let i = 0; i <= samples; i++) {
            const u = i / samples;
            const pt = baseCurve.getPointAt(u);
            const tan = baseCurve.getTangentAt(u).normalize();
            const ref = Math.abs(tan.y) > 0.88 ? altRef : upRef;
            const o1 = new THREE.Vector3().crossVectors(tan, ref).normalize();
            const o2 = new THREE.Vector3().crossVectors(tan, o1).normalize();
            const env = Math.sin(u * Math.PI);
            const ang = u * Math.PI * 5 + phaseOffset;
            const r = braidRadius * env;
            pt.addScaledVector(o1, Math.cos(ang) * r).addScaledVector(o2, Math.sin(ang) * r);
            pts.push(pt);
        }
        return new THREE.CatmullRomCurve3(pts);
    }

    /**
     * Build a delicate dashed/segmented capillary LineSegments along an organic 3D curve
     * for inferred type references (visually distinct from solid confirmed vessels).
     * @param {any} THREE
     * @param {any} curve
     * @param {number} colorHex
     * @param {number} opacity
     */
    function buildDashedCapillary(THREE, curve, colorHex, opacity) {
        const samples = 28;
        const pts = curve.getPoints(samples);
        /** @type {number[]} */
        const positions = [];
        for (let i = 0; i < pts.length - 1; i += 2) {
            const pA = pts[i];
            const pB = pts[i + 1];
            positions.push(pA.x, pA.y, pA.z, pB.x, pB.y, pB.z);
        }
        const geom = new THREE.BufferGeometry();
        geom.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
        const mat = new THREE.LineBasicMaterial({
            color: colorHex,
            transparent: true,
            opacity: opacity
        });
        return new THREE.LineSegments(geom, mat);
    }

    /**
     * Resolve external exchange 3D position (uses `ex.position` or places cleanly outside `bodyBounds`).
     * @param {any} ex
     * @param {number} index
     * @param {{ center: { x: number, y: number, z: number }, radii: { x: number, y: number, z: number } }} bodyBounds
     */
    function resolveExchangePosition(ex, index, bodyBounds) {
        const declared = declaredPosition(ex);
        if (declared) return declared;
        const c = bodyBounds.center;
        const r = bodyBounds.radii;
        const dir = ex && ex.direction;
        if (dir === 'inbound' || dir === 'bidirectional') {
            const spread = ((index % 5) - 2) * (r.x * 0.42);
            return { x: c.x + spread, y: c.y + r.y * 1.46, z: c.z + r.z * 0.45 };
        }
        const side = (index % 2 === 0 ? 1 : -1);
        const yOff = -r.y * 0.35 - (Math.floor(index / 2) % 3) * (r.y * 0.38);
        return { x: c.x + side * r.x * 1.52, y: c.y + yOff, z: c.z + ((index % 3) - 1) * r.z * 0.35 };
    }

    // A position at the origin counts as not given.
    function declaredPosition(ex) {
        if (!hasNumericPosition(ex)) return null;
        const px = Number(ex.position.x) || 0;
        const py = Number(ex.position.y) || 0;
        const pz = Number(ex.position.z) || 0;
        const placed = Math.abs(px) > 0.01 || Math.abs(py) > 0.01 || Math.abs(pz) > 0.01;
        return placed ? { x: px, y: py, z: pz } : null;
    }

    function hasNumericPosition(ex) {
        return Boolean(ex && ex.position && typeof ex.position.x === 'number' && Number.isFinite(ex.position.x));
    }

    /**
     * Resolve body bounds from `model.anatomy.bodyBounds` with clean fallback to `M.computeBounds`.
     * @param {any} model
     * @param {any} layout
     * @param {any} idx
     */
    function resolveBodyBounds(model, layout, idx) {
        const ab = model && model.anatomy && model.anatomy.bodyBounds;
        if (ab && ab.center && ab.radii) return anatomyBounds(ab);
        const b = M.computeBounds(model, layout, idx);
        const rad = Math.max(8, b.radius);
        return {
            center: b.center,
            radii: { x: rad * 0.92, y: rad * 1.12, z: rad * 0.85 }
        };
    }

    function anatomyBounds(ab) {
        return {
            center: { x: Number(ab.center.x) || 0, y: Number(ab.center.y) || 0, z: Number(ab.center.z) || 0 },
            radii: {
                x: Math.max(5, Number(ab.radii.x) || 14),
                y: Math.max(6, Number(ab.radii.y) || 18),
                z: Math.max(5, Number(ab.radii.z) || 12)
            }
        };
    }

    Object.assign(kit, { createOrganicGeometry, createSystemShapeGeometry, traceSystemShape, createBodyDermisGeometry, buildOrganicCurve,
        buildBraidedStrandCurve, buildDashedCapillary, resolveExchangePosition, resolveBodyBounds });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
