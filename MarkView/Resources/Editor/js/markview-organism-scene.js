// Living Biological Anatomy 3D Organism WebGL Scene using offline vendored Three.js
// (`vendor/js/three.bundle.js`, DEC-005, DEC-012, DEC-013, DEC-014, REQ-002, REQ-005, REQ-006).
// Renders a translucent outer body dermis hull, dorsal cartilage spine with vertebral discs,
// one solid per system for modules and organ shells, double-membrane living cells & organelles,
// protocol-distinct transport vessels (nerves, braided bridges, pulsing arteries, lymphatic conduits,
// nutrient ducts), extracellular inbound/outbound world exchanges across the outer membrane,
// continuous code-driven physiological flow packets, and OTLP playback/comparison overlays.
(function (S, M) {
    'use strict';

    /** @type {Promise<any>|null} */
    let threePromise = null;

    /**
     * Lazily load vendored Three.js + OrbitControls once (offline, no CDN).
     * @returns {Promise<any>}
     */
    function loadThree() {
        if (window['MVThree']) return Promise.resolve(window['MVThree']);
        if (threePromise) return threePromise;
        threePromise = new Promise(function (resolve, reject) {
            const script = document.createElement('script');
            script.src = 'vendor/js/three.bundle.js';
            script.onload = function () {
                if (window['MVThree']) resolve(window['MVThree']);
                else reject(new Error('MVThree bundle did not initialize'));
            };
            script.onerror = function () {
                threePromise = null;
                reject(new Error('vendor/js/three.bundle.js failed to load'));
            };
            document.head.appendChild(script);
        });
        return threePromise;
    }

    /**
     * Check whether the user prefers reduced motion.
     * @returns {boolean}
     */
    function prefersReducedMotion() {
        try {
            return Boolean(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
        } catch (e) {
            return false;
        }
    }

    /**
     * Detect dark theme from MarkView document attribute.
     * @returns {boolean}
     */
    function isDarkTheme() {
        return document.documentElement.getAttribute('data-theme') !== 'light';
    }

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

    /**
     * Trace the flat silhouette of a system solid for the 2D canvas: the same nine shapes, seen from the front.
     * @param {CanvasRenderingContext2D} ctx
     * @param {string} shape
     * @param {number} x
     * @param {number} y
     * @param {number} r
     */
    function traceSystemShape(ctx, shape, x, y, r) {
        /** @param {number} sides @param {number} turn @param {number} sy */
        const polygon = (sides, turn, sy) => {
            for (let i = 0; i < sides; i++) {
                const a = turn + i / sides * Math.PI * 2;
                ctx[i ? 'lineTo' : 'moveTo'](x + Math.cos(a) * r, y + Math.sin(a) * r * sy);
            }
            ctx.closePath();
        };
        ctx.beginPath();
        if (shape === 'screen') ctx.rect(x - r * 0.95, y - r * 0.62, r * 1.9, r * 1.24);
        else if (shape === 'crystal') polygon(5, -Math.PI / 2, 1);
        else if (shape === 'loop') { ctx.arc(x, y, r, 0, Math.PI * 2); ctx.moveTo(x + r * 0.45, y); ctx.arc(x, y, r * 0.45, 0, Math.PI * 2); }
        else if (shape === 'drum') { ctx.ellipse(x, y - r * 0.55, r * 0.78, r * 0.28, 0, Math.PI, 0); ctx.lineTo(x + r * 0.78, y + r * 0.55);
            ctx.ellipse(x, y + r * 0.55, r * 0.78, r * 0.28, 0, 0, Math.PI); ctx.closePath(); }
        else if (shape === 'block') ctx.rect(x - r * 0.75, y - r * 0.75, r * 1.5, r * 1.5);
        else if (shape === 'nut') polygon(6, 0, 0.9);
        else if (shape === 'pyramid') polygon(3, -Math.PI / 2, 1);
        else if (shape === 'diamond') polygon(4, -Math.PI / 2, 1);
        else if (shape === 'plug') { ctx.arc(x, y - r * 0.5, r * 0.5, Math.PI, 0); ctx.arc(x, y + r * 0.5, r * 0.5, 0, Math.PI); ctx.closePath(); }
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
     * Ultra-clean Fresnel rim-only shader for the outer translucent body dermis hull (DEC-013).
     * Almost transparent straight-on so internal organs read crisply, luminous along contour rim.
     * @param {any} THREE
     * @param {boolean} dark
     */
    function createBodyDermisMaterial(THREE, dark) {
        const vertexShader = [
            'uniform float uTime;',
            'uniform float uBreath;',
            'varying vec3 vNormalView;',
            'varying vec3 vViewPos;',
            'varying vec3 vLocalPos;',
            'void main() {',
            '    vLocalPos = position;',
            '    float swell = sin(uTime * 0.65 + position.y * 1.5) * 0.011 * uBreath;',
            '    vec3 p = position + normal * swell;',
            '    vec4 mv = modelViewMatrix * vec4(p, 1.0);',
            '    vViewPos = -mv.xyz;',
            '    vNormalView = normalize(normalMatrix * normal);',
            '    gl_Position = projectionMatrix * mv;',
            '}'
        ].join('\n');

        const fragmentShader = [
            'uniform vec3 uRimColor;',
            'uniform vec3 uInnerColor;',
            'uniform float uOpacity;',
            'uniform float uTime;',
            'varying vec3 vNormalView;',
            'varying vec3 vViewPos;',
            'varying vec3 vLocalPos;',
            'void main() {',
            '    vec3 N = normalize(vNormalView);',
            '    vec3 V = normalize(vViewPos);',
            '    float ndv = clamp(abs(dot(N, V)), 0.0, 1.0);',
            '    float rim = pow(1.0 - ndv, 2.75);',
            '    float fineContour = pow(1.0 - ndv, 5.5);',
            '    float shimmer = 0.5 + 0.5 * sin(vLocalPos.y * 5.0 - uTime * 0.55);',
            '    vec3 col = mix(uInnerColor, uRimColor, 0.55 + rim * 0.45);',
            '    col += uRimColor * fineContour * (0.28 + 0.1 * shimmer);',
            '    float alpha = (0.024 + rim * 0.20 + fineContour * 0.14) * uOpacity;',
            '    gl_FragColor = vec4(col, clamp(alpha, 0.0, 0.42));',
            '}'
        ].join('\n');

        return new THREE.ShaderMaterial({
            uniforms: {
                uRimColor: { value: new THREE.Color(dark ? '#56e8df' : '#14838f') },
                uInnerColor: { value: new THREE.Color(dark ? '#113a4b' : '#b7dce3') },
                uOpacity: { value: 1.0 },
                uTime: { value: 0 },
                uBreath: { value: 1.0 }
            },
            vertexShader: vertexShader,
            fragmentShader: fragmentShader,
            transparent: true,
            depthWrite: false,
            side: THREE.DoubleSide
        });
    }

    /**
     * Translucent ivory-pearl cartilage shader for the internal dorsal spine.
     * @param {any} THREE
     * @param {boolean} dark
     */
    function createSpineMaterial(THREE, dark) {
        const vertexShader = [
            'varying vec3 vNormalView;',
            'varying vec3 vViewPos;',
            'varying vec2 vUv;',
            'void main() {',
            '    vUv = uv;',
            '    vec4 mv = modelViewMatrix * vec4(position, 1.0);',
            '    vViewPos = -mv.xyz;',
            '    vNormalView = normalize(normalMatrix * normal);',
            '    gl_Position = projectionMatrix * mv;',
            '}'
        ].join('\n');

        const fragmentShader = [
            'uniform vec3 uBaseColor;',
            'uniform vec3 uRimColor;',
            'uniform float uOpacity;',
            'varying vec3 vNormalView;',
            'varying vec3 vViewPos;',
            'varying vec2 vUv;',
            'void main() {',
            '    vec3 N = normalize(vNormalView);',
            '    vec3 V = normalize(vViewPos);',
            '    float ndv = clamp(abs(dot(N, V)), 0.0, 1.0);',
            '    float rim = pow(1.0 - ndv, 2.0);',
            '    float seg = 0.5 + 0.5 * sin(vUv.x * 75.0);',
            '    vec3 col = mix(uBaseColor, uRimColor, 0.35 + rim * 0.65 + seg * 0.1);',
            '    float alpha = (0.20 + rim * 0.44 + seg * 0.06) * uOpacity;',
            '    gl_FragColor = vec4(col, clamp(alpha, 0.03, 0.78));',
            '}'
        ].join('\n');

        return new THREE.ShaderMaterial({
            uniforms: {
                uBaseColor: { value: new THREE.Color(dark ? '#5a7899' : '#89a5c2') },
                uRimColor: { value: new THREE.Color(dark ? '#d9ecff' : '#4a6b8f') },
                uOpacity: { value: 1.0 }
            },
            vertexShader: vertexShader,
            fragmentShader: fragmentShader,
            transparent: true,
            depthWrite: false,
            side: THREE.FrontSide
        });
    }

    /**
     * Create a soft radial glow texture on an offscreen canvas for extracellular micro-particles.
     * @param {any} THREE
     */
    function createSoftGlowTexture(THREE) {
        const canvas = document.createElement('canvas');
        canvas.width = 64;
        canvas.height = 64;
        const ctx = canvas.getContext('2d');
        if (ctx) {
            const grad = ctx.createRadialGradient(32, 32, 2, 32, 32, 30);
            grad.addColorStop(0, 'rgba(255,255,255,0.95)');
            grad.addColorStop(0.35, 'rgba(180,245,240,0.45)');
            grad.addColorStop(1, 'rgba(120,210,220,0.0)');
            ctx.fillStyle = grad;
            ctx.fillRect(0, 0, 64, 64);
        }
        const tex = new THREE.CanvasTexture(canvas);
        tex.needsUpdate = true;
        return tex;
    }

    /**
     * Custom WebGL Fresnel membrane shader for module solids (DEC-012, DEC-013): a slow breathing of the whole
     * solid, smooth Atlas Layer ghosting (`uGhost`), selection transparency revealing nested double-membrane
     * cells, and excitation. The solid breathes by scale, so a flat-faced solid never opens at its edges.
     * @param {any} THREE
     * @param {{ membrane: string, core: string, rim: string }} pal
     * @param {number} phase
     * @param {boolean} dark
     */
    function createBiologicalMembraneMaterial(THREE, pal, phase, dark) {
        const vertexShader = [
            'uniform float uTime;',
            'uniform float uPhase;',
            'uniform float uBreath;',
            'uniform float uExcite;',
            'varying vec3 vNormalView;',
            'varying vec3 vViewPos;',
            'varying vec3 vLocalPos;',
            'void main() {',
            '    vLocalPos = position;',
            '    float disp = sin(uTime * 1.15 + uPhase) * (0.022 + uExcite * 0.014) * uBreath;',
            '    vec3 displaced = position * (1.0 + disp);',
            '    vec4 mvPos = modelViewMatrix * vec4(displaced, 1.0);',
            '    vViewPos = -mvPos.xyz;',
            '    vNormalView = normalize(normalMatrix * normal);',
            '    gl_Position = projectionMatrix * mvPos;',
            '}'
        ].join('\n');

        const fragmentShader = [
            'uniform vec3 uCoreColor;',
            'uniform vec3 uMembraneColor;',
            'uniform vec3 uRimColor;',
            'uniform vec3 uExciteColor;',
            'uniform vec3 uWaitColor;',
            'uniform float uTime;',
            'uniform float uPhase;',
            'uniform float uSelected;',
            'uniform float uHovered;',
            'uniform float uExcite;',
            'uniform float uWait;',
            'uniform float uDim;',
            'uniform float uGhost;',
            'uniform float uDark;',
            'varying vec3 vNormalView;',
            'varying vec3 vViewPos;',
            'varying vec3 vLocalPos;',
            'void main() {',
            '    vec3 N = normalize(vNormalView);',
            '    vec3 V = normalize(vViewPos);',
            '    float ndv = clamp(abs(dot(N, V)), 0.0, 1.0);',
            '    float fresnel = pow(1.0 - ndv, 2.05);',
            '    vec3 baseCol = mix(uCoreColor, uMembraneColor, 0.44 + fresnel * 0.56);',
            '    baseCol = mix(baseCol, uRimColor, fresnel * 0.74);',
            '    // Bioluminescent physiological wave or trace excitation',
            '    float wave = 0.5 + 0.5 * sin(vLocalPos.y * 5.5 - uTime * 4.4 + uPhase);',
            '    baseCol = mix(baseCol, uExciteColor, clamp(uExcite * (0.55 + 0.34 * fresnel + 0.18 * wave), 0.0, 0.94));',
            '    // Calm translucent stasis halo for explicit markview.wait intervals',
            '    baseCol = mix(baseCol, uWaitColor, clamp(uWait * (0.42 + 0.38 * fresnel), 0.0, 0.8));',
            '    baseCol += uRimColor * (uHovered * 0.24 + uSelected * fresnel * 0.38);',
            '    float restAlpha = mix(0.26, 0.36, uDark) + fresnel * 0.52;',
            '    float selAlpha = 0.055 + fresnel * 0.46;',
            '    float alpha = mix(restAlpha, selAlpha, uSelected);',
            '    alpha += uHovered * 0.12 + uExcite * (0.18 + 0.15 * fresnel) + uWait * 0.12;',
            '    alpha *= mix(1.0, 0.28, uDim);',
            '    alpha *= mix(1.0, 0.11, uGhost);',
            '    alpha = clamp(alpha, 0.025, 0.93);',
            '    gl_FragColor = vec4(baseCol, alpha);',
            '}'
        ].join('\n');

        return new THREE.ShaderMaterial({
            uniforms: {
                uCoreColor: { value: new THREE.Color(pal.core) },
                uMembraneColor: { value: new THREE.Color(pal.membrane) },
                uRimColor: { value: new THREE.Color(pal.rim) },
                uExciteColor: { value: new THREE.Color(dark ? '#56fff0' : '#0b9b8a') },
                uWaitColor: { value: new THREE.Color(dark ? '#f5b856' : '#c27b14') },
                uTime: { value: 0 },
                uPhase: { value: phase },
                uBreath: { value: 1 },
                uSelected: { value: 0 },
                uHovered: { value: 0 },
                uExcite: { value: 0 },
                uWait: { value: 0 },
                uDim: { value: 0 },
                uGhost: { value: 0 },
                uDark: { value: dark ? 1.0 : 0.0 }
            },
            vertexShader: vertexShader,
            fragmentShader: fragmentShader,
            transparent: true,
            depthWrite: false,
            side: THREE.FrontSide
        });
    }

    /**
     * Build a smooth organic 3D curve between two points (never a rigid straight stick).
     * Supports undulating lymphatic curves when `undulate` is true.
     * @param {any} THREE
     * @param {{ x: number, y: number, z: number }} a
     * @param {{ x: number, y: number, z: number }} b
     * @param {string} seedKey
     * @param {number=} bowScale
     * @param {boolean=} undulate
     */
    function buildOrganicCurve(THREE, a, b, seedKey, bowScale, undulate) {
        const p0 = new THREE.Vector3(a.x, a.y, a.z);
        const p3 = new THREE.Vector3(b.x, b.y, b.z);
        const delta = new THREE.Vector3().subVectors(p3, p0);
        const len = delta.length();
        if (len < 0.001) {
            const loopR = Math.max(0.85, bowScale || 1.2);
            return new THREE.CatmullRomCurve3([
                p0.clone(),
                p0.clone().add(new THREE.Vector3(loopR * 0.75, loopR * 0.85, loopR * 0.35)),
                p0.clone().add(new THREE.Vector3(-loopR * 0.65, loopR * 0.95, -loopR * 0.4)),
                p0.clone().add(new THREE.Vector3(0.05, 0.05, 0.05))
            ]);
        }
        const dir = delta.clone().normalize();
        const refUp = Math.abs(dir.y) > 0.88 ? new THREE.Vector3(1, 0, 0) : new THREE.Vector3(0, 1, 0);
        const ortho1 = new THREE.Vector3().crossVectors(dir, refUp).normalize();
        const ortho2 = new THREE.Vector3().crossVectors(dir, ortho1).normalize();

        const angle = M.hashUnit(seedKey, 19) * Math.PI * 2;
        const twist = (M.hashUnit(seedKey, 23) - 0.5) * 1.1;
        const bend = Math.min(8.5, Math.max(0.7, len * (bowScale || 0.22)));

        const n1 = ortho1.clone().multiplyScalar(Math.cos(angle)).add(ortho2.clone().multiplyScalar(Math.sin(angle)));
        const n2 = ortho1.clone().multiplyScalar(Math.cos(angle + twist)).add(ortho2.clone().multiplyScalar(Math.sin(angle + twist)));

        if (undulate) {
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

        const c1 = p0.clone().lerp(p3, 0.32).addScaledVector(n1, bend);
        const c2 = p0.clone().lerp(p3, 0.68).addScaledVector(n2, bend * 0.82);
        return new THREE.CatmullRomCurve3([p0, c1, c2, p3]);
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
        if (ex && ex.position && typeof ex.position.x === 'number' && Number.isFinite(ex.position.x)) {
            const px = Number(ex.position.x) || 0;
            const py = Number(ex.position.y) || 0;
            const pz = Number(ex.position.z) || 0;
            if (Math.abs(px) > 0.01 || Math.abs(py) > 0.01 || Math.abs(pz) > 0.01) {
                return { x: px, y: py, z: pz };
            }
        }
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

    /**
     * Resolve body bounds from `model.anatomy.bodyBounds` with clean fallback to `M.computeBounds`.
     * @param {any} model
     * @param {any} layout
     * @param {any} idx
     */
    function resolveBodyBounds(model, layout, idx) {
        const ab = model && model.anatomy && model.anatomy.bodyBounds;
        if (ab && ab.center && ab.radii) {
            return {
                center: { x: Number(ab.center.x) || 0, y: Number(ab.center.y) || 0, z: Number(ab.center.z) || 0 },
                radii: {
                    x: Math.max(5, Number(ab.radii.x) || 14),
                    y: Math.max(6, Number(ab.radii.y) || 18),
                    z: Math.max(5, Number(ab.radii.z) || 12)
                }
            };
        }
        const b = M.computeBounds(model, layout, idx);
        const rad = Math.max(8, b.radius);
        return {
            center: b.center,
            radii: { x: rad * 0.92, y: rad * 1.12, z: rad * 0.85 }
        };
    }

    /**
     * The one placer of everything written over the stage. A label is placed where it covers no other label, no
     * drawn body (an organ with its ring, an outside node), no panel of the stage, and stays inside the view; a
     * label with no such place is left out. Panels are the other children of the stage.
     * @param {HTMLElement} host
     */
    function createLabelPlacer(host) {
        /** @typedef {{ l: number, r: number, t: number, b: number }} Box */
        /** @type {Box[]} */ let boxes = [];
        /** @type {Box[]} */ let panels = [];
        /** @type {Array<{ x: number, y: number, r: number }>} */ let discs = [];
        let panelsReadAt = -1e9, width = 0, height = 0;
        const EDGE = 4;
        // The size a label really has, measured once for each class and text: fonts differ between engines and
        // scales, and a size guessed from the number of letters lets a label reach over its neighbour.
        /** @type {Map<string, { w: number, h: number }>} */ const sizes = new Map();
        /** @param {string} cls @param {string} text @param {string} sub */
        const sizeKey = (cls, text, sub) => cls + '\n' + text + '\n' + sub;
        /** @param {Box} a @param {Box} b */
        const cross = (a, b) => a.l < b.r && a.r > b.l && a.t < b.b && a.b > b.t;
        /** @param {Box} box */
        const inPanel = box => panels.some(p => cross(box, p));
        /** @param {Box} box */
        const inView = box => box.l >= EDGE && box.t >= EDGE && box.r <= width - EDGE && box.b <= height - EDGE;
        /** @param {Box} box */
        function onBody(box) {
            return discs.some(d => {
                const dx = d.x - Math.max(box.l, Math.min(d.x, box.r)), dy = d.y - Math.max(box.t, Math.min(d.y, box.b));
                return dx * dx + dy * dy < d.r * d.r;
            });
        }
        return {
            /**
             * Start a frame: nothing is placed yet. The frame loop reads the panels at most twice a second; anything
             * else that re-places the labels (a selection, a resize, a new legend) passes `fresh` and reads them now.
             * @param {boolean} fresh
             */
            begin(fresh) {
                boxes = [];
                discs = [];
                if ((host.clientWidth || 1) !== width || (host.clientHeight || 1) !== height) sizes.clear();
                width = host.clientWidth || 1;
                height = host.clientHeight || 1;
                const now = performance.now();
                if ((!fresh && now - panelsReadAt < 500) || !host.parentElement) return;
                panelsReadAt = now;
                const origin = host.getBoundingClientRect();
                panels = Array.from(host.parentElement.children).filter(el => el !== host).map(el => {
                    const r = el.getBoundingClientRect();
                    return { l: r.left - origin.left - 3, t: r.top - origin.top - 3, r: r.right - origin.left + 3, b: r.bottom - origin.top + 3 };
                }).filter(r => r.r - r.l > 6 && r.b - r.t > 6 && cross(r, { l: 0, t: 0, r: width, b: height }));
            },
            /** A drawn body no label may cover. */
            body(/** @type {number} */ x, /** @type {number} */ y, /** @type {number} */ r) { discs.push({ x, y, r }); },
            /** Whether a label may stand here. */
            free(/** @type {Box} */ box) { return inView(box) && !inPanel(box) && !onBody(box) && !boxes.some(o => cross(box, o)); },
            /** The same for a label that stands on its own body: bodies do not stop it. */
            freeOfLabels(/** @type {Box} */ box) { return inView(box) && !inPanel(box) && !boxes.some(o => cross(box, o)); },
            /**
             * The place of a label that matters most (what is selected or lit): moved into the view, it may stand on
             * a body, and steps up or down past the labels and panels in its way. With no such place it is left out:
             * nothing is ever written over another label or a panel.
             * @param {Box} box
             * @returns {Box|null}
             */
            forced(box) {
                const dx = Math.max(EDGE - box.l, 0) + Math.min(width - EDGE - box.r, 0);
                const dy = Math.max(EDGE - box.t, 0) + Math.min(height - EDGE - box.b, 0);
                const step = box.b - box.t + 3;
                for (let k = 0; k < 9; k++) {
                    const shift = dy + (k % 2 ? 1 : -1) * Math.ceil(k / 2) * step;
                    const moved = { l: box.l + dx, r: box.r + dx, t: box.t + shift, b: box.b + shift };
                    if (inView(moved) && !inPanel(moved) && !boxes.some(o => cross(moved, o))) return moved;
                }
                return null;
            },
            take(/** @type {Box} */ box) { boxes.push(box); },
            /** The measured size of a label of this class and text, when it has been measured. */
            known(/** @type {string} */ cls, /** @type {string} */ text, /** @type {string} */ sub) {
                return sizes.get(sizeKey(cls, text, sub)) || null;
            },
            /**
             * Measure a label that is in the document and shown, dressed with this class and text.
             * @param {HTMLElement} el @param {string} cls @param {string} text @param {string} sub
             * @returns {{ w: number, h: number }|null} null while the stage is not laid out
             */
            measure(el, cls, text, sub) {
                const w = el.offsetWidth, h = el.offsetHeight;
                if (!w || !h) return null;
                if (sizes.size > 4000) sizes.clear();
                const size = { w: w + 2, h: h + 2 };
                sizes.set(sizeKey(cls, text, sub), size);
                return size;
            },
            /** Forget the measured sizes: the theme or the scale of the text changed. */
            forget() { sizes.clear(); }
        };
    }

    // Project on the current camera in both renderers. This layer has no layout or
    // camera setters. Every aggregate keeps the individual operation identities.
    //
    // A route is a muted line with no label until it is lit: selected, under the pointer, or at an organ or an
    // outside node that is selected or under the pointer. A route to the outside ends at the drawn node of its
    // peer. When that node is not drawn, or the other organ is filtered out, the route is a short stub that points
    // away from the body and carries the name of what it leads to; a stub with no room for its name is not drawn.
    function systemLayer(host, callbacks) {
        const layer = document.createElement('div');
        layer.className = 'organism-route-map organism-system-map';
        host.append(layer);
        const parts = [];
        /** @type {any} */ let hovered = null;
        function set(bundles) {
            layer.replaceChildren();
            parts.length = 0;
            hovered = null;
            const icons = { transport: '→', control: '⇢', foundation: '⊥', contracts: '◇',
                state: '▣', exchange: '↗', protection: '⬡' };
            for (const bundle of bundles.slice(0, 40)) {
                const { entries, start, end, hidden, emphasis } = bundle;
                const row = entries[0];
                const line = document.createElement('div');
                const label = document.createElement('button');
                label.type = 'button';
                const kind = ' is-' + row.layer + (emphasis ? ' is-current' : '');
                line.className = 'organism-route-line' + kind + (bundle.both ? ' is-both' : '');
                label.className = 'organism-route-label' + kind;
                label.dataset.systemMarker = row.layer;
                label.dataset.mechanism = row.mechanism;
                const direction = bundle.both ? ' ⇄ ' : ['contracts', 'foundation'].includes(row.layer) ? ' — ' : ' → ';
                const name = row.access ? (entries.length > 1 ? entries.length + ' × ' : '') +
                    (row.access.role === 'Write' ? 'Write → ' + row.label : row.label + ' → ' + row.access.role) :
                    entries.length > 1 ? entries.length + ' × ' + row.mechanism :
                    row.layer === 'transport' ? row.mechanism + ' · ' + row.label :
                    row.layer === 'state' ? row.points[0].role + ' · ' + row.label : row.label;
                const continuation = hidden ? (bundle.from ? ' · to ' : ' · from ') + hidden :
                    (!bundle.from || !bundle.to) && !['protection', 'state'].includes(bundle.layer) ?
                    ' · ' + (!bundle.from ? start : end) : '';
                const origin = bundle.observed === undefined ? '' : bundle.observed ? 'Reached · ' : 'Code · ';
                if (bundle.observed !== undefined) label.dataset.reached = String(bundle.observed);
                const text = (row.check ? row.mechanism + ' · ' : '') + name;
                // Keep the far endpoint readable when the operation label is truncated.
                label.textContent = icons[row.layer] + ' ' + origin +
                    (hidden ? (bundle.from ? 'to ' : 'from ') + hidden + ' · ' + text : text + continuation);
                label.title = row.check ? origin + row.mechanism + ' · ' + name + ' · ' + M.siteKey(row.check.source) :
                    start + direction + end + ' · ' + name + continuation;
                label.setAttribute('aria-label', label.title);
                label.addEventListener('click', () => callbacks.onSystemMarker(bundle));
                layer.append(line, label);
                parts.push({ line, label, bundle, a: null, b: null });
            }
        }
        /**
         * @param {any} layout
         * @param {(p: any) => ({ x: number, y: number }|null)} screen
         * @param {{ placer: any, center: { x: number, y: number }|null, outside: (id: string) => ({ x: number, y: number }|null),
         *     organDisc: (moduleId: string) => ({ x: number, y: number, r: number }|null), lit: (bundle: any) => boolean }} stage
         */
        function project(layout, screen, stage) {
            if (!parts.length || !layout) return;
            const projectId = (id, pin) => {
                const p = (pin && layout.functionPositions?.[pin]?.position) || layout.modulePositions[id]?.position;
                return p && screen(p);
            };
            for (const part of parts) {
                const { line, label, bundle } = part;
                let a = projectId(bundle.from, bundle.fromFunction), b = projectId(bundle.to, bundle.toFunction);
                part.a = part.b = null;
                line.hidden = label.hidden = true;
                const single = !bundle.to && ['protection', 'state'].includes(bundle.layer);
                if (single) b = a;
                const near = a || b;
                if (!near) continue;
                const lit = bundle.emphasis || hovered === bundle || stage.lit(bundle);
                let size = stage.placer.known(label.className, label.textContent, '');
                if (!size) {
                    label.hidden = false;
                    size = stage.placer.measure(label, label.className, label.textContent, '') ||
                        { w: Math.min(210, label.textContent.length * 6.6 + 18), h: 26 };
                    label.hidden = true;
                }
                const halfW = size.w / 2, halfH = size.h / 2;
                /** @param {number} x @param {number} y */
                const boxAt = (x, y) => ({ l: x - halfW, r: x + halfW, t: y - halfH, b: y + halfH });
                /** @type {any} */ let box = null;
                let stub = false;
                if (!a || !b) {
                    // The far end: the drawn node of the outside peer, else a stub that carries the name.
                    let far = bundle.exchangeId ? stage.outside(bundle.exchangeId) : null;
                    if (!far) {
                        stub = true;
                        const disc = stage.organDisc(bundle.from || bundle.to) || { x: near.x, y: near.y, r: 10 };
                        const c = stage.center || { x: disc.x, y: disc.y + 1 };
                        const out = Math.hypot(disc.x - c.x, disc.y - c.y) < 1 ? -Math.PI / 2 : Math.atan2(disc.y - c.y, disc.x - c.x);
                        // Away from the middle of the body first, then turned aside until the name has room.
                        for (const turn of [0, 0.6, -0.6, 1.2, -1.2, 1.9, -1.9]) {
                            const ux = Math.cos(out + turn), uy = Math.sin(out + turn);
                            const end = { x: disc.x + ux * (disc.r + 40), y: disc.y + uy * (disc.r + 40) };
                            const named = boxAt(end.x + ux * (halfW + 4), end.y + uy * (halfH + 4));
                            if (!stage.placer.free(named)) continue;
                            far = end;
                            box = named;
                            break;
                        }
                        if (!far) continue;
                    }
                    if (!a) a = far; else b = far;
                }
                const dx = b.x - a.x, dy = b.y - a.y;
                if (lit && !box) {
                    // A lit route is named at its middle and steps aside when the place is taken.
                    const at = { x: a.x + dx / 2, y: a.y + dy / 2 - 18 };
                    for (let k = 0; k < 9 && !box; k++) {
                        const tryBox = boxAt(at.x, at.y + (k % 2 ? 1 : -1) * Math.ceil(k / 2) * 29);
                        if (stage.placer.free(tryBox)) box = tryBox;
                    }
                    if (!box && bundle.emphasis) box = stage.placer.forced(boxAt(at.x, at.y));
                }
                if (box) {
                    stage.placer.take(box);
                    label.hidden = false;
                    label.style.transform = 'translate(' + (box.l + box.r) / 2 + 'px,' + (box.t + box.b) / 2 + 'px) translate(-50%,-50%)';
                }
                line.hidden = false;
                line.classList.toggle('is-lit', Boolean(lit));
                line.classList.toggle('is-stub', stub);
                line.style.width = Math.hypot(dx, dy) + 'px';
                line.style.transform = 'translate(' + a.x + 'px,' + a.y + 'px) rotate(' + Math.atan2(dy, dx) + 'rad)';
                part.a = a;
                part.b = b;
            }
        }
        /**
         * The route under a point of the stage, or none. Lines take no pointer events of their own, so the stage
         * keeps its drag and wheel; the scene asks here when the pointer is over no body.
         * @param {{ x: number, y: number }|null} point
         * @returns {any} the bundle
         */
        function hover(point) {
            let best = null, bestD = 7;
            if (point) for (const { a, b, bundle } of parts) {
                if (!a || !b) continue;
                const dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy || 1;
                const t = Math.max(0, Math.min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / len2));
                const d = Math.hypot(point.x - a.x - t * dx, point.y - a.y - t * dy);
                if (d < bestD) { bestD = d; best = bundle; }
            }
            hovered = best;
            return best;
        }
        return { set, project, hover, remove: () => layer.remove() };
    }

    function messageRouteLayer(host, callbacks) {
        const layer = document.createElement('div');
        layer.className = 'organism-route-map';
        host.append(layer);
        let previous = null;
        const parts = [];
        function build(hit) {
            const { bus, sender, subject, receivers } = hit.item;
            function segment(from, to, kind, text, action) {
                const line = document.createElement('div');
                line.className = 'organism-route-line is-' + kind;
                const label = document.createElement('button');
                label.type = 'button';
                label.className = 'organism-route-label is-' + kind;
                label.dataset.routeMarker = kind;
                label.textContent = text;
                label.title = text;
                label.addEventListener('click', () => callbacks.onMessageMarker?.(action));
                layer.append(line, label);
                parts.push({ line, label, from, to, kind });
            }
            if (hit.transport) {
                segment(sender.moduleId, null, 'transport', '↗ ' + bus.displayName + ' · ' + subject.subject, 'transport');
                const shown = new Set();
                for (const [index, receiver] of receivers.entries()) {
                    const id = receiver.site.moduleId;
                    if (shown.has(id)) continue;
                    shown.add(id);
                    segment(null, id, 'possible', '⇢ ' + (receiver.site.code?.callback || 'Possible delivery') + ' ?', index);
                }
            }
            if (hit.contracts) {
                const code = sender.code || {};
                segment(sender.moduleId, null, 'contracts', '◇ ' + (code.payload || 'Wire expression'), 'contracts');
            }
        }

        function project(hit, layout, screen) {
            if (hit?.kind !== 'messageRoute' || !layout) hit = null;
            const key = hit && [hit.id, hit.transport, hit.contracts].join('|');
            if (key !== previous) {
                previous = key;
                layer.replaceChildren();
                parts.length = 0;
                if (hit) build(hit);
            }
            if (!hit) return;
            const position = id => id ? layout.modulePositions[id]?.position : hit.item.bus.position;
            for (const { from, to, line, label, kind } of parts) {
                const a = position(from), b = position(to);
                const start = a && screen(a), end = b && screen(b);
                label.hidden = line.hidden = !(start && end);
                if (label.hidden) continue;
                const dx = end.x - start.x, dy = end.y - start.y;
                const offset = kind === 'contracts' ? 16 : -16;
                line.style.width = Math.hypot(dx, dy) + 'px';
                line.style.transform = 'translate(' + start.x + 'px,' + start.y + 'px) rotate(' + Math.atan2(dy, dx) + 'rad)';
                label.style.transform = 'translate(' + (start.x + dx / 2) + 'px,' + (start.y + dy / 2 + offset) + 'px) translate(-50%,-50%)';
            }
        }
        return { project, remove: () => layer.remove() };
    }

    /** @param {HTMLElement} host @param {any} callbacks */
    function organLabelLayer(host, callbacks) {
        const layer = document.createElement('div');
        layer.className = 'organism-labels-layer';
        layer.setAttribute('aria-hidden', 'true');
        layer.addEventListener('click', function (ev) {
            const id = ev.target instanceof HTMLElement && ev.target.dataset.organId;
            if (id && callbacks.onSelect) callbacks.onSelect({ kind: 'organ', id });
        });
        host.appendChild(layer);
        return layer;
    }

    /**
     * Create a graceful 2D Canvas biological fallback when WebGL is unavailable
     * (e.g., headless WebView environments) — renders dermis silhouette, curved spine,
     * anatomical organs, protocol vessels, external world exchanges, and live flow packets.
     * @param {HTMLElement} host
     * @param {any} callbacks
     */
    function createCanvasFallback(host, callbacks) {
        const canvas = document.createElement('canvas');
        canvas.className = 'organism-fallback-canvas';
        canvas.setAttribute('aria-label', 'Code Organism biological projection');
        host.appendChild(canvas);
        const labelLayer = organLabelLayer(host, callbacks);
        const routeLayer = messageRouteLayer(host, callbacks);
        const systems = systemLayer(host, callbacks);
        const placer = createLabelPlacer(host);
        /** @type {Map<string, { x: number, y: number }>} */ const outsidePoints = new Map();
        /** @type {Array<{ region: any, x: number, y: number, r: number }>} */ let organDiscs = [];
        /** @type {any} */ let hoveredRoute = null;
        let regionsVisible = true, shellMode = 'shell';

        /** @type {any} */ let model = null;
        /** @type {any} */ let layout = null;
        /** @type {any} */ let idx = null;
        /** @type {any} */ let playback = null;
        /** @type {any} */ let comparison = null;
        /** @type {any} */ let selection = null;
        /** @type {any} */ let activeLayer = 'all';
        let activeFlowId = 'all';
        /** @type {string|null} */ let stimulatedId = null;
        let flowPlaying = true;
        let labelsVisible = true;
        let disposed = false;
        /** @type {Array<{ x: number, y: number, r: number, hit: any }>} */ let hitTargets = [];
        /** @type {{ kind: string, id: string }|null} */ let neighborFocus = null;
        /** @type {any} */ let focusSet = null;
        let panX = 0;
        let panY = 0;
        let zoom = 1;
        let dragActive = false;
        let dragMoved = false;
        let dragStart = { x: 0, y: 0, panX: 0, panY: 0 };

        function draw() {
            if (disposed) return;
            const rect = host.getBoundingClientRect();
            const w = Math.max(200, Math.round(rect.width || 640));
            const h = Math.max(160, Math.round(rect.height || 420));
            const dpr = Math.min(2, window.devicePixelRatio || 1);
            if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
                canvas.width = Math.round(w * dpr);
                canvas.height = Math.round(h * dpr);
                canvas.style.width = w + 'px';
                canvas.style.height = h + 'px';
            }
            const ctx = canvas.getContext('2d');
            if (!ctx) return;
            ctx.save();
            ctx.scale(dpr, dpr);
            const dark = isDarkTheme();
            ctx.fillStyle = dark ? '#07111a' : '#eef5f7';
            ctx.fillRect(0, 0, w, h);

            hitTargets = [];
            labelLayer.replaceChildren();
            placer.begin(!dragActive);
            /** @type {Array<{ ex: any, x: number, y: number, color: string }>} */ const outsideNames = [];
            outsidePoints.clear();
            organDiscs = [];
            if (!model) routeLayer.project(null, null, null);
            if (!model || !(model.modules || []).length) {
                ctx.fillStyle = dark ? 'rgba(180,220,230,0.65)' : 'rgba(20,55,68,0.65)';
                ctx.font = '13px -apple-system, sans-serif';
                ctx.textAlign = 'center';
                ctx.fillText('No architecture model loaded', w / 2, h / 2);
                ctx.restore();
                return;
            }

            const bodyBounds = resolveBodyBounds(model, layout, idx);
            const spanX = Math.max(16, bodyBounds.radii.x * 3.8);
            const spanY = Math.max(16, bodyBounds.radii.y * 3.4);
            const scale = Math.min(w / spanX, h / spanY) * zoom;
            const proj = function (p) {
                return {
                    x: w / 2 + panX + (p.x - bodyBounds.center.x) * scale,
                    y: h / 2 + panY - (p.y - bodyBounds.center.y) * scale
                };
            };

            routeLayer.project(selection, layout, proj);
            const layerOnly = M.evaluateLayerVisibility(model, activeLayer);
            const baseVis = focusSet ? M.evaluateFocusVisibility(model, layerOnly, focusSet) : layerOnly;
            const isoVis = M.evaluateNeighborIsolation(model, neighborFocus);
            const layerVis = M.combineVisibility(baseVis, isoVis);
            const anatomy = model.anatomy || null;
            const organsMap = (anatomy && anatomy.organs) || {};
            const chMap = M.anatomyChannelMap(model);

            // 1. Translucent Outer Body Dermis outline (hide when layer filter is active)
            if (!baseVis.layerFiltered) {
                const bc = proj(bodyBounds.center);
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

            // 2. Internal Dorsal Spine (only when Foundation is enabled)
            if (!baseVis.layerFiltered || baseVis.spineEmphasis > 0.05) {
                const spinePts = (anatomy && anatomy.spineAxis && anatomy.spineAxis.length >= 2)
                    ? anatomy.spineAxis
                    : [
                        { x: bodyBounds.center.x, y: bodyBounds.center.y + bodyBounds.radii.y * 0.85, z: bodyBounds.center.z },
                        { x: bodyBounds.center.x, y: bodyBounds.center.y - bodyBounds.radii.y * 0.85, z: bodyBounds.center.z }
                    ];
                ctx.save();
                ctx.globalAlpha = 0.45 * layerVis.spineEmphasis;
                ctx.strokeStyle = dark ? '#b8d4f0' : '#577394';
                ctx.lineWidth = 3;
                ctx.beginPath();
                spinePts.forEach(function (sp, si) {
                    const p2 = proj(sp);
                    if (si === 0) ctx.moveTo(p2.x, p2.y);
                    else ctx.lineTo(p2.x, p2.y);
                });
                ctx.stroke();
                ctx.restore();
            }

            // 3. Protocol-colored inter-organ vessels (keep dangling links radiating from visible modules!)
            (model.moduleVessels || []).forEach(function (v) {
                if (baseVis.layerFiltered && !baseVis.vesselActive[v.id]) return;
                const sm = idx.modulesById.get(v.sourceModuleId);
                const tm = idx.modulesById.get(v.targetModuleId);
                if (!sm || !tm) return;
                const a = proj(M.resolveNodeTransform(sm, 'module', model, layout, idx).position);
                const b = proj(M.resolveNodeTransform(tm, 'module', model, layout, idx).position);
                const ch = M.resolveVesselChannel(v, model, chMap);
                const ps = M.protocolStyle(ch && ch.primaryProtocol, dark);
                const emph = layerVis.vesselEmphasis[v.id] !== undefined ? layerVis.vesselEmphasis[v.id] : 1;
                ctx.save();
                ctx.globalAlpha = 0.62 * emph;
                ctx.beginPath();
                if (v.confidence === 'inferred') ctx.setLineDash([5, 5]);
                else ctx.setLineDash([]);
                ctx.strokeStyle = ps.color;
                ctx.lineWidth = Math.max(1.2, M.vesselRadius(v.distinctLineCount) * 8 * ps.radiusScale);
                const mx = (a.x + b.x) / 2 + (b.y - a.y) * 0.14;
                const my = (a.y + b.y) / 2 - (b.x - a.x) * 0.14;
                ctx.moveTo(a.x, a.y);
                ctx.quadraticCurveTo(mx, my, b.x, b.y);
                ctx.stroke();
                ctx.restore();
            });
            ctx.setLineDash([]);

            // 4. External Exchange World Nodes + boundary streams
            const exchanges = (anatomy && anatomy.externalExchanges) || [];
            exchanges.forEach(function (ex, exIdx) {
                const nodeVis = !baseVis.layerFiltered || Boolean(baseVis.exchangeActive[ex.id]);
                const streamVis = !baseVis.layerFiltered || Boolean(baseVis.exchangeStreamActive && baseVis.exchangeStreamActive[ex.id]);
                if (!nodeVis && !streamVis) return;
                const exPos3 = resolveExchangePosition(ex, exIdx, bodyBounds);
                const ep = proj(exPos3);
                const ps = M.protocolStyle(ex.transport, dark);
                const emph = nodeVis ? (layerVis.exchangeEmphasis[ex.id] !== undefined ? layerVis.exchangeEmphasis[ex.id] : 1) : 0.72;
                ctx.save();
                ctx.globalAlpha = 0.82 * emph;
                (ex.connectedModuleIds || []).forEach(function (mid) {
                    if (baseVis.layerFiltered && !nodeVis && !baseVis.moduleActive[mid]) return;
                    const mod = idx.modulesById.get(mid);
                    if (!mod) return;
                    const mp = proj(M.resolveNodeTransform(mod, 'module', model, layout, idx).position);
                    ctx.beginPath();
                    ctx.strokeStyle = ps.color;
                    ctx.lineWidth = 1.6;
                    ctx.setLineDash([4, 3]);
                    ctx.moveTo(ep.x, ep.y);
                    ctx.lineTo(mp.x, mp.y);
                    ctx.stroke();
                });
                ctx.setLineDash([]);
                if (nodeVis) {
                    ctx.fillStyle = ps.color;
                    ctx.beginPath();
                    ctx.arc(ep.x, ep.y, 7, 0, Math.PI * 2);
                    ctx.fill();
                    ctx.strokeStyle = dark ? '#ffffff' : '#0f2d38';
                    ctx.lineWidth = selection && selection.kind === 'externalExchange' && selection.id === ex.id ? 2.5 : 1;
                    ctx.stroke();
                    hitTargets.push({ x: ep.x, y: ep.y, r: 10, hit: { kind: 'externalExchange', id: ex.id, item: ex } });
                    outsidePoints.set(ex.id, ep);
                    placer.body(ep.x, ep.y, 11);
                    if (labelsVisible) outsideNames.push({ ex, x: ep.x, y: ep.y, color: ps.color });
                }
                ctx.restore();
            });

            const shells = regionsVisible && shellMode === 'shell' && (focusSet || !playback && !comparison)
                ? ((anatomy && anatomy.regions) || []).filter(region => region.kind === 'organ' &&
                    region.moduleIds.some(id => !baseVis.layerFiltered || baseVis.moduleActive[id])) : [];
            // 5. Organs colored by architecture layer (hidden completely when excluded by filter)
            (model.modules || []).forEach(function (mod) {
                if (baseVis.layerFiltered && !baseVis.moduleActive[mod.id]) return;
                const tf = M.resolveNodeTransform(mod, 'module', model, layout, idx);
                const pt = proj(tf.position);
                const r = Math.max(11, tf.radius * scale);
                const oa = organsMap[mod.id];
                const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const emph = layerVis.moduleEmphasis[mod.id] !== undefined ? layerVis.moduleEmphasis[mod.id] : 1;
                const isSel = selection && selection.kind === 'module' && selection.id === mod.id;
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
                hitTargets.push({ x: pt.x, y: pt.y, r: r, hit: { kind: 'module', id: mod.id, item: mod } });

                if ((!shells.length || focusSet) && labelsVisible && emph > 0.25) {
                    ctx.fillStyle = dark ? '#e4f7f5' : '#0f2d38';
                    ctx.font = '11px -apple-system, sans-serif';
                    ctx.textAlign = 'center';
                    ctx.fillText(mod.name, pt.x, pt.y + r + 13);
                }
            });

            // Every organ is a body before any of them is named, so no name lands on a neighbour.
            organDiscs = shells.map(region => {
                const pt = proj(region.center);
                return { region, x: pt.x, y: pt.y, r: Math.max(13, (region.radius + 1.6) * scale) + 13 };
            });
            if (!focusSet) organDiscs.forEach(d => placer.body(d.x, d.y, d.r));
            // Paint in depth order. Picking walks the same list from front to back.
            shells.sort((a, b) => a.center.z - b.center.z).forEach(region => {
                const pt = proj(region.center);
                const r = Math.max(13, (region.radius + 1.6) * scale);
                const selected = selection && selection.kind === 'organ' && selection.id === region.id;
                const mix = M.organComposition(region, anatomy);
                const lead = M.systemPalette(mix.dominant, dark);
                ctx.globalAlpha = 1;
                const fill = ctx.createRadialGradient(pt.x - r * 0.3, pt.y - r * 0.4, 0, pt.x, pt.y, r);
                fill.addColorStop(0, lead.rim);
                fill.addColorStop(0.45, lead.membrane);
                fill.addColorStop(1, lead.core);
                ctx.fillStyle = fill;
                ctx.strokeStyle = lead.rim;
                ctx.lineWidth = 1;
                traceSystemShape(ctx, lead.shape, pt.x, pt.y, r);
                if (!focusSet) {
                    ctx.fill(lead.shape === 'loop' ? 'evenodd' : 'nonzero');
                    hitTargets.push({ x: pt.x, y: pt.y, r, hit: { kind: 'organ', id: region.id } });
                }
                ctx.stroke();
                // Composition ring, one arc per system; a white halo marks the selected organ.
                const ringR = r + 6;
                const gap = mix.systems.length > 1 ? 0.07 : 0;
                let start = -Math.PI / 2;
                ctx.lineWidth = 3.5;
                mix.systems.forEach(part => {
                    const arc = Math.PI * 2 * part.count / mix.total;
                    ctx.strokeStyle = M.systemPalette(part.system, dark).membrane;
                    ctx.beginPath();
                    ctx.arc(pt.x, pt.y, ringR, start + gap / 2, start + Math.max(0.02, arc - gap / 2));
                    ctx.stroke();
                    start += arc;
                });
                if (selected) {
                    ctx.strokeStyle = dark ? '#ffffff' : '#0f2d38';
                    ctx.lineWidth = 2;
                    ctx.beginPath();
                    ctx.arc(pt.x, pt.y, ringR + 6, 0, Math.PI * 2);
                    ctx.stroke();
                }
                if (!labelsVisible) return;
                const total = region.moduleIds.length;
                const sub = lead.label + ' · ' +
                    (focusSet ? region.moduleIds.filter(id => baseVis.moduleActive[id]).length + ' of ' : '') +
                    total + (total === 1 ? ' module' : ' modules');
                const chip = nameBody(region.name, sub, pt, focusSet ? -r * 0.3 : r + 18,
                    'organism-label is-region is-region-organ' + (selected ? ' is-selected' : ''), selected || !!focusSet, true);
                if (!chip) return;
                chip.dataset.organId = region.id;
                chip.title = region.origin + ' boundary';
                chip.style.borderColor = lead.membrane;
            });
            // Outside peers are named after the organs, by the same rule.
            outsideNames.forEach(({ ex, x, y, color }) => {
                const glyph = ex.direction === 'inbound' ? '↘ ' : (ex.direction === 'outbound' ? '↗ ' : '⇄ ');
                const picked = !!selection && selection.kind === 'externalExchange' && selection.id === ex.id;
                const full = glyph + ex.peerName + (ex.dataFormat ? ' · ' + ex.dataFormat : '');
                const cls = 'organism-label is-external is-' + (ex.direction || 'inbound') + (picked ? ' is-selected' : '');
                const chip = nameBody(full, '', { x, y }, 13, cls, false, false) || nameBody(glyph + ex.peerName, '', { x, y }, 13, cls, picked, false);
                if (!chip) return;
                chip.style.borderColor = color;
            });
            /**
             * Name a body: below it, else above, right or left; then the name alone; then, for an organ in a crowd,
             * on the body itself. What is selected steps aside rather than go unnamed.
             * @param {string} name @param {string} sub @param {{ x: number, y: number }} pt @param {number} away
             * @param {string} cls @param {boolean} must @param {boolean} onBody
             * @returns {HTMLElement|null}
             */
            function nameBody(name, sub, pt, away, cls, must, onBody) {
                const chip = document.createElement('span');
                labelLayer.append(chip);
                const dress = line => {
                    chip.className = cls;
                    chip.textContent = name;
                    if (line) chip.dataset.sub = line; else delete chip.dataset.sub;
                };
                const spots = line => {
                    let size = placer.known(cls, name, line);
                    if (!size) {
                        dress(line);
                        size = placer.measure(chip, cls, name, line) ||
                            { w: Math.min(300, Math.max(name.length, line.length) * 8.8 + 22), h: line ? 35 : 24 };
                    }
                    const halfW = size.w / 2, height = size.h;
                    const at = (x, bottom) => ({ l: x - halfW, r: x + halfW, t: bottom - height, b: bottom, sub: line });
                    return [at(pt.x, pt.y + away + height), at(pt.x, pt.y - away), at(pt.x + away + halfW, pt.y + height / 2),
                        at(pt.x - away - halfW, pt.y + height / 2), at(pt.x, pt.y)];
                };
                const options = sub ? spots(sub).concat(spots('')) : spots('');
                let box = options.find((o, i) => (i + 1) % 5 ? placer.free(o) : onBody && placer.freeOfLabels(o));
                if (!box && must) {
                    const moved = placer.forced(options[0]);
                    if (moved) box = { ...options[0], ...moved };
                }
                if (!box) {
                    chip.remove();
                    return null;
                }
                placer.take(box);
                dress(box.sub);
                chip.style.transform = 'translate(' + (box.l + box.r) / 2 + 'px,' + box.b + 'px) translate(-50%,-100%)';
                return chip;
            }
            systems.project(layout, proj, {
                placer,
                center: proj(bodyBounds.center),
                outside: id => outsidePoints.get(id) || null,
                organDisc: moduleId => organDiscs.find(d => d.region.moduleIds.includes(moduleId)) || null,
                lit: bundle => !!selection && (selection.kind === 'externalExchange' && selection.id === bundle.exchangeId ||
                    selection.kind === 'module' && (selection.id === bundle.from || selection.id === bundle.to) ||
                    selection.kind === 'organ' && organDiscs.some(d => d.region.id === selection.id &&
                        (d.region.moduleIds.includes(bundle.from) || d.region.moduleIds.includes(bundle.to))))
            });

            // 6. Vital flow or playback packets
            if (playback || comparison) {
                const activePulses = comparison
                    ? (comparison.runA.activePulses || []).concat(comparison.runB.activePulses || [])
                    : (playback ? playback.activePulses : []);
                activePulses.forEach(function (pulse) {
                    const pt = M.resolveTargetPoint(pulse.target, model, layout, idx);
                    if (!pt) return;
                    const p2 = proj(pt.position);
                    ctx.fillStyle = '#5df7e4';
                    ctx.beginPath();
                    ctx.arc(p2.x, p2.y, 5, 0, Math.PI * 2);
                    ctx.fill();
                });
            } else if (flowPlaying) {
                const vf = M.evaluateVitalFlow(anatomy, activeFlowId, stimulatedId, 1.35, model);
                (vf.activePackets || []).forEach(function (pkt) {
                    let a3 = null;
                    let b3 = null;
                    if (pkt.isBoundary && pkt.exchangeId) {
                        const exIdx = exchanges.findIndex(function (e) { return e.id === pkt.exchangeId; });
                        if (exIdx >= 0) {
                            const exPt = resolveExchangePosition(exchanges[exIdx], exIdx, bodyBounds);
                            const modId = pkt.boundaryDirection === 'inbound' ? pkt.toModuleId : pkt.fromModuleId;
                            const mod = modId ? idx.modulesById.get(modId) : null;
                            if (mod) {
                                const modPt = M.resolveNodeTransform(mod, 'module', model, layout, idx).position;
                                a3 = pkt.boundaryDirection === 'inbound' ? exPt : modPt;
                                b3 = pkt.boundaryDirection === 'inbound' ? modPt : exPt;
                            }
                        }
                    } else if (pkt.fromModuleId && pkt.toModuleId) {
                        const sm = idx.modulesById.get(pkt.fromModuleId);
                        const tm = idx.modulesById.get(pkt.toModuleId);
                        if (sm && tm) {
                            a3 = M.resolveNodeTransform(sm, 'module', model, layout, idx).position;
                            b3 = M.resolveNodeTransform(tm, 'module', model, layout, idx).position;
                        }
                    }
                    if (!a3 || !b3) return;
                    const pA = proj(a3);
                    const pB = proj(b3);
                    const u = pkt.progress || 0.5;
                    ctx.fillStyle = dark ? pkt.color : pkt.colorLight;
                    ctx.beginPath();
                    ctx.arc(pA.x + (pB.x - pA.x) * u, pA.y + (pB.y - pA.y) * u, 4, 0, Math.PI * 2);
                    ctx.fill();
                });
            }
            ctx.restore();
        }

        canvas.addEventListener('contextmenu', function (ev) { ev.preventDefault(); });
        canvas.addEventListener('pointerdown', function (ev) {
            dragActive = true;
            dragMoved = false;
            dragStart = { x: ev.clientX, y: ev.clientY, panX: panX, panY: panY };
            canvas.style.cursor = 'grabbing';
        });
        canvas.addEventListener('pointermove', function (ev) {
            if (!dragActive) {
                // Light the route under the pointer; a body under it wins, as in the click below.
                const rect = canvas.getBoundingClientRect();
                const x = ev.clientX - rect.left, y = ev.clientY - rect.top;
                const onBody = hitTargets.some(t => (x - t.x) * (x - t.x) + (y - t.y) * (y - t.y) <= t.r * t.r);
                const before = hoveredRoute;
                hoveredRoute = systems.hover(onBody ? null : { x, y });
                if (hoveredRoute !== before) draw();
                canvas.style.cursor = hoveredRoute ? 'pointer' : 'grab';
                return;
            }
            const dx = ev.clientX - dragStart.x;
            const dy = ev.clientY - dragStart.y;
            if (dx * dx + dy * dy > 16) dragMoved = true;
            if (dragMoved) {
                panX = dragStart.panX + dx;
                panY = dragStart.panY + dy;
                draw();
            }
        });
        const endDrag = function () {
            dragActive = false;
            canvas.style.cursor = 'grab';
        };
        canvas.addEventListener('pointerup', endDrag);
        canvas.addEventListener('pointercancel', endDrag);
        canvas.addEventListener('wheel', function (ev) {
            ev.preventDefault();
            const factor = ev.deltaY < 0 ? 1.12 : 0.89;
            zoom = Math.max(0.35, Math.min(4.5, zoom * factor));
            draw();
        }, { passive: false });

        canvas.addEventListener('click', function (ev) {
            if (dragMoved) {
                dragMoved = false;
                return;
            }
            const rect = canvas.getBoundingClientRect();
            const x = ev.clientX - rect.left;
            const y = ev.clientY - rect.top;
            for (let i = hitTargets.length - 1; i >= 0; i--) {
                const t = hitTargets[i];
                const dx = x - t.x;
                const dy = y - t.y;
                if (dx * dx + dy * dy <= t.r * t.r) {
                    if (callbacks.onSelect) callbacks.onSelect(t.hit);
                    return;
                }
            }
            const route = systems.hover({ x, y });
            if (route) { callbacks.onSystemMarker(route); return; }
            if (callbacks.onSelect) callbacks.onSelect(null);
        });

        canvas.addEventListener('dblclick', function (ev) {
            const rect = canvas.getBoundingClientRect();
            const x = ev.clientX - rect.left;
            const y = ev.clientY - rect.top;
            for (let i = hitTargets.length - 1; i >= 0; i--) {
                const t = hitTargets[i];
                const dx = x - t.x;
                const dy = y - t.y;
                if (dx * dx + dy * dy > t.r * t.r || !t.hit) continue;
                if (t.hit.kind === 'organ' && callbacks.onDrillDeeper) callbacks.onDrillDeeper(t.hit);
                else if (t.hit.kind === 'module' && callbacks.onEnterInside) callbacks.onEnterInside(t.hit.id, t.hit.item);
                return;
            }
        });

        const ro = typeof ResizeObserver === 'function' ? new ResizeObserver(function () { draw(); }) : null;
        if (ro) ro.observe(host);

        return {
            setData: function (nextModel, nextLayout) {
                model = nextModel; layout = nextLayout; idx = M.indexModel(model); draw();
            },
            setSystems: function (bundles) { systems.set(bundles); draw(); },
            setSelection: function (sel) { selection = sel; draw(); },
            setPlaybackState: function (pb, cmp) { playback = pb; comparison = cmp; draw(); },
            setLabelsVisible: function (vis) { labelsVisible = Boolean(vis); draw(); },
            setAtlasLayer: function (layer) { activeLayer = layer || 'all'; draw(); },
            setNeighborFocus: function (focusSpec) { neighborFocus = focusSpec || null; draw(); },
            setFocus: function (/** @type {any} */ focus) { focusSet = focus || null; draw(); },
            setLit: function () {},
            setActiveMarks: function () {},
            setRegionsVisible: function (vis) { regionsVisible = !!vis; draw(); },
            focusMessageBus: function () {},
            setShellMode: function (mode) { shellMode = mode; draw(); },
            setShowStaticImports: function () { draw(); },
            setShowBackbone: function () { draw(); },
            setInteractionMode: function () {},
            panBy: function (dxFrac, dyFrac) {
                const w = host.clientWidth || 640;
                const h = host.clientHeight || 420;
                panX -= (Number(dxFrac) || 0) * w * 0.22;
                panY += (Number(dyFrac) || 0) * h * 0.22;
                draw();
            },
            zoomBy: function (factor) {
                zoom = Math.max(0.35, Math.min(4.5, zoom / (Number(factor) || 1)));
                draw();
            },
            setVitalFlow: function (flowId, stim, playing) {
                activeFlowId = String(flowId || 'all');
                stimulatedId = stim || null;
                flowPlaying = playing !== false;
                draw();
            },
            focusModule: function () {},
            focusInsideModule: function () {},
            focusDrillTarget: function () {},
            focusShellInterface: function () {},
            focusExternalExchange: function () {},
            focusSecurityBoundary: function () {},
            focusRemovedModule: function () {},
            setRevisionDiff: function () { draw(); },
            focusFile: function () {},
            focusVessel: function () {},
            getCamera: () => ({ panX, panY, zoom }),
            setCamera: function (cam) {
                if (cam?.zoom > 0) { panX = cam.panX; panY = cam.panY; zoom = cam.zoom; draw(); }
            },
            fitCamera: function () { panX = 0; panY = 0; zoom = 1; draw(); },
            setTheme: function () { placer.forget(); draw(); },
            pause: function () {},
            resume: function () { draw(); },
            resize: function () { draw(); },
            getStats: function () {
                return {
                    webglAvailable: false,
                    camera: { panX, panY, zoom },
                    drawCalls: 0,
                    fps: 60,
                    visibleModules: model ? (model.modules || []).length : 0,
                    visibleFiles: model ? (model.files || []).length : 0,
                    visibleFunctions: model ? (model.functions || []).length : 0
                };
            },
            dispose: function () {
                disposed = true;
                if (ro) ro.disconnect();
                routeLayer.remove();
                systems.remove();
                labelLayer.remove();
                if (canvas.parentElement) canvas.parentElement.removeChild(canvas);
            }
        };
    }

    /**
     * Create the full Three.js Living Biological Anatomy 3D Scene (DEC-012, DEC-013, DEC-014, DEC-017).
     * @param {HTMLElement} host
     * @param {{ onSelect?: (hit: any) => void, onMessageMarker?: (marker: string|number) => void, onSystemMarker: (bundle: any) => void, onEnterInside?: (moduleId: string, mod: any) => void, onDrillDeeper?: (hit: any) => void, onCameraChange?: (cam: any) => void, onVitalTick?: (step: any) => void }} callbacks
     */
    function createScene(host, callbacks) {
        const THREE = window['MVThree'];
        if (!THREE) return createCanvasFallback(host, callbacks);

        /** @type {any} */ let renderer;
        try {
            renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true, powerPreference: 'high-performance' });
        } catch (err) {
            return createCanvasFallback(host, callbacks);
        }

        renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
        renderer.outputColorSpace = THREE.SRGBColorSpace || undefined;
        renderer.domElement.className = 'organism-webgl-canvas';
        renderer.domElement.setAttribute('aria-label', 'Interactive 3D Code Organism view');
        host.appendChild(renderer.domElement);

        // Projected 2D labels overlay (pointer-events: none so clicks pass straight through).
        const labelLayer = organLabelLayer(host, callbacks);
        const routeLayer = messageRouteLayer(host, callbacks);
        const systems = systemLayer(host, callbacks);
        const placer = createLabelPlacer(host);

        const scene = new THREE.Scene();
        const camera = new THREE.PerspectiveCamera(45, 1, 0.2, 2600);
        camera.position.set(16, 18, 56);

        const controls = new THREE.OrbitControls(camera, renderer.domElement);
        controls.enableDamping = true;
        controls.dampingFactor = 0.08;
        controls.enablePan = true;
        controls.screenSpacePanning = true;
        controls.panSpeed = 1.25;
        controls.minDistance = 2.2;
        controls.maxDistance = 680;
        controls.rotateSpeed = 0.72;
        controls.zoomSpeed = 0.95;

        // Interaction mode: 'orbit' (left=rotate, right/Shift/Space+left=pan) or 'pan' (left=pan, right=rotate)
        /** @type {'orbit'|'pan'} */ let interactionMode = 'orbit';
        let spacePanActive = false;

        function syncControlsInteraction() {
            const panPrimary = interactionMode === 'pan' || spacePanActive;
            const ROTATE = THREE.MOUSE ? THREE.MOUSE.ROTATE : 0;
            const DOLLY = THREE.MOUSE ? THREE.MOUSE.DOLLY : 1;
            const PAN = THREE.MOUSE ? THREE.MOUSE.PAN : 2;
            controls.mouseButtons = {
                LEFT: panPrimary ? PAN : ROTATE,
                MIDDLE: DOLLY,
                RIGHT: panPrimary ? ROTATE : PAN
            };
            if (THREE.TOUCH) {
                controls.touches = {
                    ONE: panPrimary ? THREE.TOUCH.PAN : THREE.TOUCH.ROTATE,
                    TWO: THREE.TOUCH.DOLLY_PAN
                };
            }
            renderer.domElement.style.cursor = panPrimary ? 'grab' : 'default';
        }
        syncControlsInteraction();

        // Prevent context menu on right-click drag so panning never pops a native menu.
        renderer.domElement.addEventListener('contextmenu', function (ev) {
            ev.preventDefault();
        });

        // Biological microscopy lighting rig: cool cyan rim + warm subsurface key + deep ventral bounce.
        const hemiLight = new THREE.HemisphereLight(0xc2f6f0, 0x102536, 1.18);
        const keyLight = new THREE.DirectionalLight(0xfff1dc, 1.28);
        keyLight.position.set(34, 48, 38);
        const rimLight = new THREE.DirectionalLight(0x52e5dc, 0.92);
        rimLight.position.set(-44, -18, -36);
        scene.add(hemiLight, keyLight, rimLight);

        // Root scene groups
        const worldGroup = new THREE.Group();
        const bodyGroup = new THREE.Group();
        const vesselGroup = new THREE.Group();
        const externalGroup = new THREE.Group();
        const fileVesselGroup = new THREE.Group();
        const organGroup = new THREE.Group();
        const securityGroup = new THREE.Group();
        const diffGhostGroup = new THREE.Group();
        const insideShellGroup = new THREE.Group();
        const packetGroup = new THREE.Group();
        const overlayGroup = new THREE.Group();
        const busGroup = new THREE.Group();
        const regionGroup = new THREE.Group();
        securityGroup.visible = false;
        diffGhostGroup.visible = false;
        insideShellGroup.visible = false;
        worldGroup.add(bodyGroup, regionGroup, vesselGroup, externalGroup, busGroup, fileVesselGroup, organGroup, securityGroup, diffGhostGroup, insideShellGroup, packetGroup, overlayGroup);
        scene.add(worldGroup);

        // Shared organic & protocol templates for instanced layers (zero per-frame geometry allocation!)
        const sharedCellGeom = createOrganicGeometry(THREE, 17, 2, 0.10, 1.22);
        const sharedCellMembraneGeom = createOrganicGeometry(THREE, 23, 2, 0.07, 1.20);
        const sharedOrganelleGeom = createOrganicGeometry(THREE, 41, 1, 0.09, 1.14);
        const sharedPortGeom = new THREE.TorusGeometry(0.28, 0.085, 10, 18);
        const sharedCiliaGeom = new THREE.ConeGeometry(0.06, 0.42, 6);
        const sharedValveGeom = new THREE.TorusGeometry(1.0, 0.24, 8, 16);
        const sharedVertebraGeom = new THREE.TorusGeometry(1.0, 0.24, 10, 20);
        const sharedSphereGeom = new THREE.SphereGeometry(0.32, 14, 12);
        const sharedDiamondGeom = new THREE.OctahedronGeometry(0.38, 0);
        const sharedRippleGeom = new THREE.TorusGeometry(0.65, 0.045, 8, 28);
        const sharedStasisGeom = new THREE.TorusGeometry(0.75, 0.075, 10, 30);
        const sharedErrorGeom = createOrganicGeometry(THREE, 99, 1, 0.24, 1.0);
        const sharedBeaconGeom = new THREE.ConeGeometry(0.28, 1.4, 6);

        // Protocol-specific packet geometries
        const pktSparkGeom = new THREE.ConeGeometry(0.18, 0.62, 7);
        pktSparkGeom.rotateX(Math.PI * 0.5);
        const pktTwinGeom = new THREE.SphereGeometry(0.20, 10, 8);
        const pktCorpuscleGeom = new THREE.SphereGeometry(0.30, 12, 10);
        pktCorpuscleGeom.scale(1.15, 0.48, 1.15);
        const pktRingGeom = new THREE.TorusGeometry(0.26, 0.09, 8, 16);
        const pktVesicleGeom = createOrganicGeometry(THREE, 73, 1, 0.14, 1.0);
        pktVesicleGeom.scale(0.25, 0.25, 0.25);
        const pktGlobuleGeom = new THREE.DodecahedronGeometry(0.27, 0);

        // Double-membrane living cell materials
        const cellMaterial = new THREE.MeshPhongMaterial({
            color: 0xffffff,
            emissive: 0x0b2a30,
            shininess: 52,
            transparent: true,
            opacity: 0.90
        });
        const cellMembraneMaterial = new THREE.MeshPhongMaterial({
            color: 0xffffff,
            emissive: 0x16444f,
            shininess: 90,
            transparent: true,
            opacity: 0.26,
            depthWrite: false
        });
        const organelleMaterial = new THREE.MeshPhongMaterial({
            color: 0xffffff,
            emissive: 0x1d4a52,
            shininess: 68,
            transparent: true,
            opacity: 0.95
        });
        const portMaterial = new THREE.MeshPhongMaterial({
            color: 0x62ffe8,
            emissive: 0x26b5a5,
            shininess: 72,
            transparent: true,
            opacity: 0.94
        });
        const ciliaMaterial = new THREE.MeshBasicMaterial({
            color: 0x80fff4,
            transparent: true,
            opacity: 0.78
        });
        const valveMaterial = new THREE.MeshPhongMaterial({
            color: 0xffffff,
            emissive: 0x4a1026,
            shininess: 64,
            transparent: true,
            opacity: 0.72,
            depthWrite: false
        });

        const MAX_FILES = 1500;
        const MAX_FUNCTIONS = 2800;
        const MAX_PORTS = 900;
        const MAX_CILIA = 420;
        const MAX_VALVES = 480;
        const MAX_PKTS = 160;

        const fileInstanced = new THREE.InstancedMesh(sharedCellGeom, cellMaterial, MAX_FILES);
        fileInstanced.setColorAt(0, new THREE.Color(0xffffff));
        fileInstanced.count = 0;
        fileInstanced.frustumCulled = false;
        fileInstanced.renderOrder = 2;

        const fileMembraneInstanced = new THREE.InstancedMesh(sharedCellMembraneGeom, cellMembraneMaterial, MAX_FILES);
        fileMembraneInstanced.setColorAt(0, new THREE.Color(0x62ffe8));
        fileMembraneInstanced.count = 0;
        fileMembraneInstanced.frustumCulled = false;
        fileMembraneInstanced.renderOrder = 3;

        const fnInstanced = new THREE.InstancedMesh(sharedOrganelleGeom, organelleMaterial, MAX_FUNCTIONS);
        fnInstanced.setColorAt(0, new THREE.Color(0xffffff));
        fnInstanced.count = 0;
        fnInstanced.frustumCulled = false;
        fnInstanced.renderOrder = 3;

        const portInstanced = new THREE.InstancedMesh(sharedPortGeom, portMaterial, MAX_PORTS);
        portInstanced.setColorAt(0, new THREE.Color(0x62ffe8));
        portInstanced.count = 0;
        portInstanced.frustumCulled = false;
        portInstanced.renderOrder = 5;

        const ciliaInstanced = new THREE.InstancedMesh(sharedCiliaGeom, ciliaMaterial, MAX_CILIA);
        ciliaInstanced.setColorAt(0, new THREE.Color(0x88fff4));
        ciliaInstanced.count = 0;
        ciliaInstanced.frustumCulled = false;
        ciliaInstanced.renderOrder = 4;

        const valveInstanced = new THREE.InstancedMesh(sharedValveGeom, valveMaterial, MAX_VALVES);
        valveInstanced.setColorAt(0, new THREE.Color(0xff4d6d));
        valveInstanced.count = 0;
        valveInstanced.frustumCulled = false;
        valveInstanced.renderOrder = 3;

        worldGroup.add(fileInstanced, fileMembraneInstanced, fnInstanced, portInstanced, ciliaInstanced, valveInstanced);

        // Zero-allocation instanced pools for the 6 protocol packet morphologies
        const pktMatSpark = new THREE.MeshBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.96 });
        const pktMatTwin = new THREE.MeshBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.96 });
        const pktMatCorpuscle = new THREE.MeshPhongMaterial({ color: 0xffffff, emissive: 0x5c1122, shininess: 80, transparent: true, opacity: 0.96 });
        const pktMatRing = new THREE.MeshBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.96 });
        const pktMatVesicle = new THREE.MeshPhongMaterial({ color: 0xffffff, emissive: 0x0c4f34, shininess: 65, transparent: true, opacity: 0.92 });
        const pktMatGlobule = new THREE.MeshPhongMaterial({ color: 0xffffff, emissive: 0x5e3c05, shininess: 55, transparent: true, opacity: 0.94 });

        const packetPools = {
            spark: new THREE.InstancedMesh(pktSparkGeom, pktMatSpark, MAX_PKTS),
            twin: new THREE.InstancedMesh(pktTwinGeom, pktMatTwin, MAX_PKTS * 2),
            corpuscle: new THREE.InstancedMesh(pktCorpuscleGeom, pktMatCorpuscle, MAX_PKTS),
            ring: new THREE.InstancedMesh(pktRingGeom, pktMatRing, MAX_PKTS),
            vesicle: new THREE.InstancedMesh(pktVesicleGeom, pktMatVesicle, MAX_PKTS),
            globule: new THREE.InstancedMesh(pktGlobuleGeom, pktMatGlobule, MAX_PKTS)
        };
        Object.keys(packetPools).forEach(function (k) {
            const pool = packetPools[k];
            pool.setColorAt(0, new THREE.Color(0xffffff));
            pool.count = 0;
            pool.frustumCulled = false;
            pool.renderOrder = 6;
            packetGroup.add(pool);
        });

        // Ambient floating extracellular micro-vesicles
        const glowTexture = createSoftGlowTexture(THREE);
        const dustCount = 260;
        const dustPos = new Float32Array(dustCount * 3);
        for (let i = 0; i < dustCount; i++) {
            dustPos[i * 3] = (M.hashUnit('dust', i * 3) - 0.5) * 165;
            dustPos[i * 3 + 1] = (M.hashUnit('dust', i * 3 + 1) - 0.5) * 118;
            dustPos[i * 3 + 2] = (M.hashUnit('dust', i * 3 + 2) - 0.5) * 165;
        }
        const dustGeom = new THREE.BufferGeometry();
        dustGeom.setAttribute('position', new THREE.BufferAttribute(dustPos, 3));
        const dustMat = new THREE.PointsMaterial({
            size: 1.25,
            map: glowTexture,
            transparent: true,
            opacity: 0.30,
            depthWrite: false,
            blending: THREE.AdditiveBlending,
            color: 0x6ceee0
        });
        const dustPoints = new THREE.Points(dustGeom, dustMat);
        scene.add(dustPoints);

        // Scene state
        /** @type {any} */ let model = null;
        /** @type {any} */ let layout = null;
        /** @type {any} */ let idx = null;
        /** @type {any} */ let selection = null;
        /** @type {any} */ let playbackState = null;
        /** @type {any} */ let comparisonState = null;
        /** @type {any} */ let revisionDiff = null;
        /** @type {any} */ let revisionDiffIdx = M.indexRevisionDiff(null);
        let diffChangedOnly = false;
        /** @type {string|string[]|Set<string>} */ let activeLayer = 'all';
        /** @type {{ kind: string, id: string }|null} */ let neighborFocus = null;
        /** @type {'shell'|'peel'|'inside'} */ let shellMode = 'shell';
        /** @type {'system'|'module'|'file'|'function'} */ let drillLevel = 'system';
        /** @type {string|null} */ let insideModuleId = null;
        /** @type {string|null} */ let insideFileId = null;
        /** @type {string|null} */ let insideFunctionId = null;
        let showSoloShell = true;
        /** @type {Map<string, { position: { x: number, y: number, z: number }, radius: number }>} */
        const moduleInteriorFileTransforms = new Map();
        /** @type {Map<string, { position: { x: number, y: number, z: number }, radius: number }>} */
        const fileInteriorFnTransforms = new Map();
        /** @type {{ center: { x: number, y: number, z: number }, radius: number }|null} */
        let activeInsideShellBounds = null;
        let showStaticImports = true;
        let showBackbone = true;
        /** @type {Array<{ text: string, pos: { x: number, y: number, z: number }, color: string, isMidpoint?: boolean }>} */
        let activeChannelFloatingLabels = [];
        /** The focus set: when present, everything outside it is hidden (Active only, search, signal). */
        /** @type {any} */ let focusSet = null;
        let focusVersion = 0;
        /** What the signal reached in its newest step: drawn lit. */
        /** @type {{ moduleIds: Set<string>, fileIds: Set<string>, functionIds: Set<string>, vesselIds: Set<string>, busSpokes: Set<string> }|null} */
        let litState = null;
        /** Keys (`kind` + U+0001 + `id`) of the elements a person marked Active. */
        /** @type {Set<string>} */ let activeMarks = new Set();
        /** @type {Map<string, { bus: any, pos: { x: number, y: number, z: number }, radius: number, hub: any, ring: any, spokes: Map<string, any> }>} */
        const busObjects = new Map();
        /** @type {any[]} */ const busPickables = [];
        /** Only an organ owns a selectable surface. Other arrangements retain their translucent hulls. */
        /** @type {Array<{ region: any, mesh: any, mix?: any, arcs?: any[], halo?: any, reach?: number, disc?: any }>} */ const regionHulls = [];
        /** Modules that sit under an opaque organ shell and are therefore not drawn. */
        let shelledModules = '';
        let regionsVisible = true;
        /** @type {any} */ let baseLayerVisibility = M.evaluateLayerVisibility(null, 'all');
        /** @type {any} */ let layerVisibility = baseLayerVisibility;
        function recomputeVisibility() {
            const layerOnly = M.evaluateLayerVisibility(model, activeLayer);
            baseLayerVisibility = focusSet ? M.evaluateFocusVisibility(model, layerOnly, focusSet) : layerOnly;
            const isoVis = M.evaluateNeighborIsolation(model, neighborFocus);
            layerVisibility = M.combineVisibility(baseLayerVisibility, isoVis);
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
        let activeFlowId = 'all';
        /** @type {string|null} */ let stimulatedId = null;
        let flowPlaying = true;
        let flowElapsedSec = 0;
        let lastVitalTickMs = 0;
        let lastVitalStepKey = '';
        let labelsVisible = true;
        let hoveredHitKey = '';
        /** @type {{ x: number, y: number, z: number }|null} */ let bodyCenter = null;
        let paused = false;
        let disposed = false;
        let rafId = 0;
        let suppressCameraNotify = false;
        let lastFrameMs = performance.now();
        let fpsSmooth = 60;
        let lastLodCheckMs = 0;
        let lastLodSignature = '';
        let activeFileList = /** @type {any[]} */ ([]);
        let activeFnList = /** @type {any[]} */ ([]);
        let activePortList = /** @type {any[]} */ ([]);
        let allPortEntries = /** @type {any[]} */ ([]);
        let allCiliaEntries = /** @type {any[]} */ ([]);
        let allValveEntries = /** @type {any[]} */ ([]);

        // Smooth camera focus animation (cancelled immediately when user orbits/drags)
        /** @type {{ goalTarget: any, goalPos: any, active: boolean }} */
        const cameraEase = { goalTarget: new THREE.Vector3(), goalPos: new THREE.Vector3(), active: false };

        /** @type {any} */ let dermisMesh = null;
        /** @type {any} */ let dermisMat = null;
        /** @type {any} */ let spineMesh = null;
        /** @type {any} */ let spineMat = null;
        /** @type {any[]} */ const spineRibMats = [];
        /** @type {any[]} */ const spineRibMeshes = [];
        /** @type {any[]} */ const spinePickables = [];
        /** @type {any} */ let spineVertebraInstanced = null;

        /** @type {Map<string, { mesh: any, mat: any, mod: any, tf: any, basePal: any, system: string, shape: string }>} */
        const organMeshes = new Map();
        /** @type {Map<string, { obj: any, extraObjs: any[], vessel: any, channel: any, protocol: string, styleKey: string, channelKind: string, isStaticImport: boolean, curve: any, isInferred: boolean }>} */
        const vesselObjects = new Map();
        /** @type {Map<string, { obj: any, dep: any, curve: any, isInferred: boolean }>} */
        const fileVesselObjects = new Map();
        /** @type {Map<string, { exchange: any, pos: { x: number, y: number, z: number }, nodeMesh: any, ringMesh: any, streamObjs: any[], streamObjsByMod: Map<string, any[]>, curvesByMod: Map<string, any>, protocol: string }>} */
        const exchangeObjects = new Map();
        /** @type {any[]} */
        const externalPickables = [];
        /** @type {any[]} */
        const securityPickables = [];
        /** @type {Map<string, { assessment: any, pos: { x: number, y: number, z: number }, ringMesh: any, coreMesh: any, status: string }>} */
        const securityGateObjects = new Map();
        /** @type {Map<string, any>} */
        const securityHaloMeshes = new Map();
        /** @type {any[]} */
        const diffGhostPickables = [];
        /** @type {Map<string, { mod: any, diff: any, pos: { x: number, y: number, z: number }, radius: number, shellMesh: any, coreMesh: any }>} */
        const diffGhostObjects = new Map();
        /** @type {any[]} */
        const insideInterfacePickables = [];
        /** @type {Map<string, { port: any, pos: { x: number, y: number, z: number }, ringMesh: any, coreMesh: any }>} */
        const insideInterfaceObjects = new Map();
        /** @type {any[]} */
        const insideDiffGhostPickables = [];
        /** @type {Array<{ kind: 'removedFile'|'removedFunction', id: string, label: string, item: any, pos: { x: number, y: number, z: number }, radius: number }>} */
        const insideDiffGhostEntries = [];
        /** @type {Map<string, any>} */
        const fallbackCurves = new Map();
        /** @type {any[]} */
        const overlayPickables = [];
        /** @type {HTMLElement[]} */
        const labelPool = [];

        const dummy = new THREE.Object3D();
        const tmpColor = new THREE.Color();
        const tmpVec = new THREE.Vector3();
        const tmpVecB = new THREE.Vector3();
        const tmpTan = new THREE.Vector3();
        const tmpOrtho = new THREE.Vector3();
        const upAxis = new THREE.Vector3(0, 1, 0);
        const fwdAxis = new THREE.Vector3(0, 0, 1);
        const raycaster = new THREE.Raycaster();
        const pointerNdc = new THREE.Vector2();
        let pointerDownPos = { x: 0, y: 0 };

        function cancelCameraEase() {
            cameraEase.active = false;
        }
        controls.addEventListener('start', cancelCameraEase);

        function applyTheme() {
            const dark = isDarkTheme();
            scene.fog = new THREE.FogExp2(dark ? 0x050e17 : 0xe9f2f5, dark ? 0.0032 : 0.0022);
            applyFogForBody();
            hemiLight.color.setHex(dark ? 0xc2f6f0 : 0xffffff);
            hemiLight.groundColor.setHex(dark ? 0x0c2233 : 0xb5d1db);
            hemiLight.intensity = dark ? 1.18 : 1.38;
            dustMat.color.setHex(dark ? 0x6ceee0 : 0x268996);
            dustMat.opacity = dark ? 0.30 : 0.20;
            dustMat.blending = dark ? THREE.AdditiveBlending : THREE.NormalBlending;
            cellMaterial.emissive.setHex(dark ? 0x0d2b33 : 0x223f48);
            cellMembraneMaterial.emissive.setHex(dark ? 0x16444f : 0x2d6875);
            organelleMaterial.emissive.setHex(dark ? 0x1a4d57 : 0x245660);

            if (dermisMat) {
                dermisMat.uniforms.uRimColor.value.set(dark ? '#56e8df' : '#14838f');
                dermisMat.uniforms.uInnerColor.value.set(dark ? '#113a4b' : '#b7dce3');
            }
            if (spineMat) {
                spineMat.uniforms.uBaseColor.value.set(dark ? '#5a7899' : '#89a5c2');
                spineMat.uniforms.uRimColor.value.set(dark ? '#d9ecff' : '#4a6b8f');
            }

            const organsMap = (model && model.anatomy && model.anatomy.organs) || {};
            organMeshes.forEach(function (entry, modId) {
                const oa = organsMap[modId];
                const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(entry.mod.primaryLanguage, dark);
                entry.basePal = pal;
                entry.mat.uniforms.uExciteColor.value.set(dark ? '#56fff0' : '#0b9b8a');
                entry.mat.uniforms.uWaitColor.value.set(dark ? '#f5b856' : '#c27b14');
                entry.mat.uniforms.uDark.value = dark ? 1.0 : 0.0;
            });
            applyDiffTintToOrgans();
            syncRegionHullVisibility();
            refreshVesselTheme();
            refreshExternalTheme();
            refreshSecurityTheme();
            buildDiffGhosts(dark);
            buildInsideShellAndInterfaces(dark);
            rebuildOverlay();
        }

        /**
         * Apply unmistakable Green (added) / Golden-Yellow (modified) membrane palettes during Revision Diff,
         * and restore original layer palettes immediately when diff exits (DEC-021).
         */
        function applyDiffTintToOrgans() {
            const dark = isDarkTheme();
            organMeshes.forEach(function (entry, modId) {
                const mDiff = revisionDiff ? revisionDiffIdx.byModuleId.get(modId) : null;
                const status = mDiff ? mDiff.status : null;
                if (revisionDiff && status === 'added') {
                    entry.mat.uniforms.uCoreColor.value.set(dark ? '#08472b' : '#b8f5d6');
                    entry.mat.uniforms.uMembraneColor.value.set(dark ? '#22e58b' : '#0a8754');
                    entry.mat.uniforms.uRimColor.value.set(dark ? '#9affcf' : '#065c38');
                } else if (revisionDiff && status === 'modified') {
                    entry.mat.uniforms.uCoreColor.value.set(dark ? '#543e05' : '#fcebb8');
                    entry.mat.uniforms.uMembraneColor.value.set(dark ? '#ffd23f' : '#b87a00');
                    entry.mat.uniforms.uRimColor.value.set(dark ? '#fff2a6' : '#7a5000');
                } else if (entry.basePal) {
                    entry.mat.uniforms.uCoreColor.value.set(entry.basePal.core);
                    entry.mat.uniforms.uMembraneColor.value.set(entry.basePal.membrane);
                    entry.mat.uniforms.uRimColor.value.set(entry.basePal.rim);
                }
            });
        }

        function refreshSecurityTheme() {
            const dark = isDarkTheme();
            securityGateObjects.forEach(function (entry) {
                const meta = M.SECURITY_STATUS_META[entry.status] || M.SECURITY_STATUS_META.partial;
                const col = dark ? meta.colorDark : meta.colorLight;
                if (entry.ringMesh && entry.ringMesh.material) entry.ringMesh.material.color.set(col);
                if (entry.coreMesh && entry.coreMesh.material) entry.coreMesh.material.color.set(col);
            });
            securityHaloMeshes.forEach(function (mesh) {
                if (mesh && mesh.material) mesh.material.color.set(dark ? '#2ee89a' : '#0b8a57');
            });
        }

        function refreshVesselTheme() {
            const dark = isDarkTheme();
            vesselObjects.forEach(function (entry) {
                const ps = M.protocolStyle(entry.styleKey || entry.protocol, dark);
                const col = new THREE.Color(ps.color);
                entry.obj.material.color.copy(col);
                if (entry.obj.material.emissive) entry.obj.material.emissive.set(ps.emissive);
                entry.extraObjs.forEach(function (exObj) {
                    if (exObj.material && exObj.material.color) exObj.material.color.copy(col);
                    if (exObj.material && exObj.material.emissive) exObj.material.emissive.set(ps.emissive);
                });
            });
            applyLayerEmphasisToStaticMeshes();
        }

        function refreshExternalTheme() {
            const dark = isDarkTheme();
            exchangeObjects.forEach(function (entry) {
                const ps = M.protocolStyle(entry.protocol, dark);
                if (entry.nodeMesh && entry.nodeMesh.material) {
                    entry.nodeMesh.material.color.set(ps.color);
                    if (entry.nodeMesh.material.emissive) entry.nodeMesh.material.emissive.set(ps.emissive);
                }
                if (entry.ringMesh && entry.ringMesh.material) {
                    entry.ringMesh.material.color.set(ps.color);
                }
                entry.streamObjs.forEach(function (sObj) {
                    if (sObj.material && sObj.material.color) sObj.material.color.set(ps.color);
                });
            });
        }

        function applyLayerEmphasisToStaticMeshes() {
            const selModId = getSelectedModuleId();
            const isSelVesselId = selection && selection.kind === 'vessel' ? selection.id : null;
            const isSelExId = selection && selection.kind === 'externalExchange' ? selection.id : null;
            const isSelBackbone = Boolean(selection && selection.kind === 'backbone');
            const layerFiltered = Boolean(baseLayerVisibility && baseLayerVisibility.layerFiltered);

            if (dermisMat) {
                dermisMat.uniforms.uOpacity.value = layerVisibility.dermisEmphasis;
            }
            const spineAllowedByFilter = !layerFiltered || (baseLayerVisibility.spineEmphasis > 0.05);
            const hasBody = !(model && model.anatomy && model.anatomy.noBody);
            const spineVis = showBackbone && spineAllowedByFilter && hasBody;
            const spineOp = isSelBackbone ? 1.0 : layerVisibility.spineEmphasis;
            if (spineMat) {
                spineMat.uniforms.uOpacity.value = spineOp;
            }
            if (spineMesh) spineMesh.visible = spineVis;
            spineRibMats.forEach(function (rm) {
                rm.opacity = (isSelBackbone ? 0.78 : 0.34) * spineOp;
            });
            spineRibMeshes.forEach(function (rmesh) {
                rmesh.visible = spineVis;
            });
            if (spineVertebraInstanced) {
                spineVertebraInstanced.visible = spineVis;
                if (spineVertebraInstanced.material) {
                    spineVertebraInstanced.material.opacity = (isSelBackbone ? 0.94 : 0.62) * spineOp;
                }
            }

            vesselObjects.forEach(function (entry) {
                const isSelected = isSelVesselId === entry.vessel.id;
                const chDiff = revisionDiff ? revisionDiffIdx.byVesselId.get(entry.vessel.id) : null;
                const srcDiff = revisionDiff ? revisionDiffIdx.byModuleId.get(entry.vessel.sourceModuleId) : null;
                const dstDiff = revisionDiff ? revisionDiffIdx.byModuleId.get(entry.vessel.targetModuleId) : null;
                const touchesChangedMod = Boolean(
                    (srcDiff && srcDiff.status !== 'unchanged') ||
                    (dstDiff && dstDiff.status !== 'unchanged') ||
                    chDiff
                );
                const visibleByDiff = !revisionDiff || !diffChangedOnly || touchesChangedMod || isSelected;
                // When a layer filter is active, hide vessels between two hidden modules while keeping
                // ALL vessels with at least one visible endpoint (including dangling links radiating outward, DEC-022)!
                const visibleByLayer = !layerFiltered || Boolean(baseLayerVisibility.vesselActive[entry.vessel.id]) || isSelected;
                const visibleByImportFilter = (!entry.isStaticImport || showStaticImports || isSelected) && visibleByDiff && visibleByLayer;
                entry.obj.visible = visibleByImportFilter;
                entry.extraObjs.forEach(function (exObj) { exObj.visible = visibleByImportFilter; });

                const isDangling = Boolean(layerFiltered && baseLayerVisibility.vesselDangling && baseLayerVisibility.vesselDangling[entry.vessel.id]);
                const emph = layerVisibility.vesselEmphasis[entry.vessel.id] !== undefined
                    ? layerVisibility.vesselEmphasis[entry.vessel.id]
                    : 1.0;
                const touchesSel = selModId && (entry.vessel.sourceModuleId === selModId || entry.vessel.targetModuleId === selModId);
                let baseOp = entry.isStaticImport ? 0.36 : (entry.isInferred ? 0.62 : 0.74);
                if (isSelected) {
                    baseOp = 0.98;
                } else if (revisionDiff && chDiff) {
                    baseOp = 0.94;
                } else if (revisionDiff && !touchesChangedMod) {
                    baseOp = 0.12;
                } else if (isSelVesselId) {
                    baseOp = entry.isStaticImport ? 0.08 : 0.14;
                } else if (isDangling) {
                    baseOp = entry.isStaticImport ? 0.34 : 0.72;
                } else if (touchesSel && fileVesselObjects.size > 0) {
                    baseOp = entry.isStaticImport ? 0.16 : 0.24;
                }
                if (litState && litState.vesselIds.has(entry.vessel.id)) baseOp = 0.98;
                const finalOp = Math.max(0.06, baseOp * emph);
                entry.obj.material.opacity = finalOp;
                entry.extraObjs.forEach(function (exObj) {
                    if (exObj.material) exObj.material.opacity = Math.max(0.05, finalOp * 0.82);
                });
            });

            exchangeObjects.forEach(function (entry, exId) {
                let visibleByDiff = true;
                if (revisionDiff && diffChangedOnly) {
                    const exDiff = revisionDiffIdx.byExchangeId.get(exId);
                    const touchesChangedMod = (entry.exchange.connectedModuleIds || []).some(function (mid) {
                        const md = revisionDiffIdx.byModuleId.get(mid);
                        return md && md.status !== 'unchanged';
                    });
                    visibleByDiff = Boolean(exDiff || touchesChangedMod || isSelExId === exId);
                }
                const nodeVisByLayer = !layerFiltered || Boolean(baseLayerVisibility.exchangeActive[exId]) || isSelExId === exId;
                const nodeVis = visibleByDiff && nodeVisByLayer;
                if (entry.nodeMesh) entry.nodeMesh.visible = nodeVis;
                if (entry.ringMesh) entry.ringMesh.visible = nodeVis;
                if (entry.streamObjsByMod && entry.streamObjsByMod.size) {
                    entry.streamObjsByMod.forEach(function (objs, mid) {
                        // Keep boundary stream visible if external node is visible OR if the connected module is visible (dangling outward!)
                        const modOn = !layerFiltered || Boolean(baseLayerVisibility.moduleActive[mid]);
                        const sVis = visibleByDiff && (nodeVis || modOn);
                        objs.forEach(function (sObj) { sObj.visible = sVis; });
                    });
                } else {
                    entry.streamObjs.forEach(function (sObj) { sObj.visible = nodeVis; });
                }

                const emph = nodeVisByLayer
                    ? (layerVisibility.exchangeEmphasis[exId] !== undefined ? layerVisibility.exchangeEmphasis[exId] : 1.0)
                    : 0.72;
                const boost = isSelExId === exId ? 1.0 : emph;
                if (entry.nodeMesh && entry.nodeMesh.material) {
                    entry.nodeMesh.material.opacity = Math.max(0.14, 0.94 * boost);
                }
                if (entry.ringMesh && entry.ringMesh.material) {
                    entry.ringMesh.material.opacity = Math.max(0.08, 0.72 * boost);
                }
                entry.streamObjs.forEach(function (sObj) {
                    if (sObj.material) sObj.material.opacity = Math.max(0.08, (nodeVisByLayer ? 0.44 : 0.56) * boost);
                });
            });

            syncMessageBusVisibility();
            syncFilteredInstancedDecorations();
            valveMaterial.opacity = 0.72;
            ciliaMaterial.opacity = 0.78;
            applyShellModeVisibility();
        }

        /**
         * Repopulate instanced membrane ports, sensory cilia, and vessel valves so hidden layers
         * never leave orphan rings or cilia floating in empty space (DEC-022).
         */
        function syncFilteredInstancedDecorations() {
            const layerFiltered = Boolean(baseLayerVisibility && baseLayerVisibility.layerFiltered);
            const normVec = new THREE.Vector3();

            // 1. Membrane docking ports (keep only ports anchored on visible modules)
            const keptPorts = allPortEntries.filter(function (pe) {
                if (pe.mod && isShelled(pe.mod.id)) return false;
                return !layerFiltered || Boolean(pe.mod && baseLayerVisibility.moduleActive[pe.mod.id]);
            });
            const portCount = Math.min(MAX_PORTS, keptPorts.length);
            activePortList = keptPorts.slice(0, portCount);
            for (let i = 0; i < portCount; i++) {
                const pe = activePortList[i];
                dummy.position.set(pe.x, pe.y, pe.z);
                normVec.set(pe.nx, pe.ny, pe.nz).normalize();
                dummy.quaternion.setFromUnitVectors(fwdAxis, normVec);
                dummy.scale.setScalar(pe.scale);
                dummy.updateMatrix();
                portInstanced.setMatrixAt(i, dummy.matrix);
                tmpColor.set(pe.color || '#5efce8');
                portInstanced.setColorAt(i, tmpColor);
            }
            portInstanced.count = portCount;
            portInstanced.instanceMatrix.needsUpdate = true;
            if (portInstanced.instanceColor) portInstanced.instanceColor.needsUpdate = true;
            refreshInstancedBounds(portInstanced);

            // 2. Sensory cilia (keep only cilia on visible modules)
            const keptCilia = allCiliaEntries.filter(function (ce) {
                if (isShelled(ce.moduleId)) return false;
                return !layerFiltered || Boolean(ce.moduleId && baseLayerVisibility.moduleActive[ce.moduleId]);
            });
            const ciliaCount = Math.min(MAX_CILIA, keptCilia.length);
            for (let c = 0; c < ciliaCount; c++) {
                const ce = keptCilia[c];
                dummy.position.set(ce.x, ce.y, ce.z);
                normVec.set(ce.nx, ce.ny, ce.nz).normalize();
                dummy.quaternion.setFromUnitVectors(upAxis, normVec);
                dummy.scale.setScalar(ce.scale);
                dummy.updateMatrix();
                ciliaInstanced.setMatrixAt(c, dummy.matrix);
                tmpColor.set(ce.color);
                ciliaInstanced.setColorAt(c, tmpColor);
            }
            ciliaInstanced.count = ciliaCount;
            ciliaInstanced.instanceMatrix.needsUpdate = true;
            if (ciliaInstanced.instanceColor) ciliaInstanced.instanceColor.needsUpdate = true;

            // 3. Vessel valve rings (keep only rings on visible vessels)
            const keptValves = layerFiltered
                ? allValveEntries.filter(function (ve) { return Boolean(ve.vesselId && baseLayerVisibility.vesselActive[ve.vesselId]); })
                : allValveEntries;
            const valveCount = Math.min(MAX_VALVES, keptValves.length);
            for (let vi = 0; vi < valveCount; vi++) {
                const ve = keptValves[vi];
                dummy.position.copy(ve.pos);
                dummy.quaternion.setFromUnitVectors(fwdAxis, ve.tan);
                dummy.scale.setScalar(ve.radius);
                dummy.updateMatrix();
                valveInstanced.setMatrixAt(vi, dummy.matrix);
                tmpColor.set(ve.color);
                valveInstanced.setColorAt(vi, tmpColor);
            }
            valveInstanced.count = valveCount;
            valveInstanced.instanceMatrix.needsUpdate = true;
            if (valveInstanced.instanceColor) valveInstanced.instanceColor.needsUpdate = true;
        }

        function isInsideModeActive() {
            if (shellMode !== 'inside') return false;
            if (drillLevel === 'function' && insideFunctionId && idx && idx.functionsById.has(insideFunctionId)) return true;
            if (drillLevel === 'file' && insideFileId && idx && idx.filesById.has(insideFileId)) return true;
            return Boolean(insideModuleId) && organMeshes.has(/** @type {string} */ (insideModuleId));
        }

        function applyShellModeVisibility() {
            const selModId = getSelectedModuleId();
            const activeInside = isInsideModeActive();
            const isPeel = shellMode === 'peel';
            const layerFiltered = Boolean(baseLayerVisibility && baseLayerVisibility.layerFiltered);

            bodyGroup.visible = !activeInside;
            if (dermisMesh) {
                dermisMesh.visible = !activeInside && !isPeel && !layerFiltered && !(revisionDiff && diffChangedOnly) &&
                    !(model && model.anatomy && model.anatomy.noBody);
            }
            vesselGroup.visible = !activeInside;
            externalGroup.visible = !activeInside;
            busGroup.visible = !activeInside;
            regionGroup.visible = !activeInside;
            packetGroup.visible = !activeInside;
            ciliaInstanced.visible = !activeInside && !(revisionDiff && diffChangedOnly);
            valveInstanced.visible = !activeInside && !(revisionDiff && diffChangedOnly);
            portInstanced.visible = !activeInside && !(revisionDiff && diffChangedOnly);

            // Keep internal file cells crisp & slightly translucent in Inside/Peel modes so inner details read clearly
            cellMaterial.opacity = activeInside ? 0.78 : (isPeel ? 0.76 : 0.90);
            cellMembraneMaterial.opacity = activeInside ? 0.28 : 0.26;

            organMeshes.forEach(function (entry, modId) {
                const mDiff = revisionDiff ? revisionDiffIdx.byModuleId.get(modId) : null;
                const hiddenByDiffFilter = Boolean(revisionDiff && diffChangedOnly && mDiff && mDiff.status === 'unchanged' && selModId !== modId);
                const hiddenByLayerFilter = Boolean(layerFiltered && !baseLayerVisibility.moduleActive[modId]);
                if (activeInside) {
                    const isModuleLevel = drillLevel === 'module';
                    const isTarget = isModuleLevel && modId === insideModuleId;
                    const modShellR = (isTarget && activeInsideShellBounds) ? activeInsideShellBounds.radius : (entry.tf.radius * 1.50);
                    entry.mesh.visible = isTarget && showSoloShell;
                    entry.mesh.scale.setScalar(isTarget && showSoloShell ? modShellR : entry.tf.radius);
                } else if (isPeel) {
                    entry.mesh.visible = !hiddenByDiffFilter && !hiddenByLayerFilter && !(selModId && modId === selModId);
                    entry.mesh.scale.setScalar(entry.tf.radius);
                } else {
                    entry.mesh.visible = !hiddenByDiffFilter && !hiddenByLayerFilter;
                    entry.mesh.scale.setScalar(entry.tf.radius);
                }
            });

            syncRegionHullVisibility();

            // DEC-020: Show translucent crimson ghost silhouettes for removed modules at System level during revision comparison
            diffGhostGroup.visible = !activeInside && Boolean(revisionDiff && diffGhostObjects.size);

            // DEC-021: Show Inside Shell Outline, clickable Interface Dock Ports, and nested removed-file/function ghosts
            insideShellGroup.visible = activeInside;

            // DEC-019 & DEC-022: Show 3D Security Shields & Guarded Halos when Security filter or a security item is active
            const selSecBoundary = selection && selection.kind === 'securityBoundary' ? selection.id : null;
            const selSecCtrl = selection && selection.kind === 'securityControl' ? selection.item : null;
            const secActive = !activeInside && (Boolean(baseLayerVisibility && baseLayerVisibility.showSecurityOverlay) || Boolean(selSecBoundary) || Boolean(selSecCtrl));
            securityGroup.visible = secActive;
            if (secActive) {
                const ctrlMods = selSecCtrl ? new Set(selSecCtrl.moduleIds || []) : null;
                const ctrlExs = selSecCtrl ? new Set(selSecCtrl.protectedExchangeIds || []) : null;
                securityGateObjects.forEach(function (entry, exId) {
                    const exStreamVis = !layerFiltered || Boolean(baseLayerVisibility.exchangeStreamActive && baseLayerVisibility.exchangeStreamActive[exId]) || Boolean(baseLayerVisibility.exchangeActive[exId]);
                    const gateVis = exStreamVis || selSecBoundary === exId;
                    const emph = selSecBoundary
                        ? (selSecBoundary === exId ? 1.0 : 0.28)
                        : (ctrlExs ? (ctrlExs.has(exId) ? 1.0 : 0.22) : 0.96);
                    if (entry.ringMesh) {
                        entry.ringMesh.visible = gateVis;
                        if (entry.ringMesh.material) entry.ringMesh.material.opacity = emph;
                    }
                    if (entry.coreMesh) {
                        entry.coreMesh.visible = gateVis;
                        if (entry.coreMesh.material) entry.coreMesh.material.opacity = Math.max(0.10, emph * 0.34);
                    }
                });
                securityHaloMeshes.forEach(function (mesh, modId) {
                    const modVis = !layerFiltered || Boolean(baseLayerVisibility.moduleActive[modId]);
                    const activeHalo = modVis && (!ctrlMods || ctrlMods.has(modId));
                    mesh.visible = activeHalo;
                    if (mesh.material) mesh.material.opacity = ctrlMods ? 0.56 : 0.32;
                });
            }
        }

        /**
         * Safely dispose all children in a THREE.Group.
         * @param {any} group
         * @param {boolean=} keepSharedGeom
         */
        function clearGroup(group, keepSharedGeom) {
            while (group.children.length > 0) {
                const child = group.children[0];
                group.remove(child);
                if (!keepSharedGeom && child.geometry &&
                    child.geometry !== sharedSphereGeom &&
                    child.geometry !== sharedDiamondGeom &&
                    child.geometry !== sharedRippleGeom &&
                    child.geometry !== sharedStasisGeom &&
                    child.geometry !== sharedErrorGeom &&
                    child.geometry !== sharedBeaconGeom &&
                    child.geometry !== sharedVertebraGeom) {
                    child.geometry.dispose();
                }
                if (child.material) {
                    if (Array.isArray(child.material)) child.material.forEach(function (m) { m.dispose(); });
                    else child.material.dispose();
                }
            }
        }

        /**
         * Build the translucent outer body dermis hull and internal dorsal cartilage spine (DEC-013).
         * @param {boolean} dark
         * @param {{ center: { x: number, y: number, z: number }, radii: { x: number, y: number, z: number } }} bodyBounds
         */
        function buildBodyDermisAndSpine(dark, bodyBounds) {
            clearGroup(bodyGroup, false);
            spineRibMats.length = 0;
            spineRibMeshes.length = 0;
            spinePickables.length = 0;
            dermisMesh = null;
            dermisMat = null;
            spineMesh = null;
            spineMat = null;
            spineVertebraInstanced = null;

            const anatomy = (model && model.anatomy) || null;
            const c = bodyBounds.center;
            const r = bodyBounds.radii;

            // 1. Translucent Outer Body Dermis Hull
            const dermisGeom = createBodyDermisGeometry(THREE);
            dermisMat = createBodyDermisMaterial(THREE, dark);
            dermisMesh = new THREE.Mesh(dermisGeom, dermisMat);
            dermisMesh.position.set(c.x, c.y, c.z);
            dermisMesh.scale.set(r.x * 1.18, r.y * 1.15, r.z * 1.18);
            dermisMesh.renderOrder = 1;
            bodyGroup.add(dermisMesh);

            // 2. Interactive Foundation Backbone (Spine) along anatomy.spineAxis (DEC-018: clickable!)
            const rawSpine = (anatomy && Array.isArray(anatomy.spineAxis) && anatomy.spineAxis.length >= 2)
                ? anatomy.spineAxis
                : [
                    { x: c.x, y: c.y + r.y * 0.82, z: c.z - r.z * 0.28 },
                    { x: c.x, y: c.y + r.y * 0.28, z: c.z - r.z * 0.44 },
                    { x: c.x, y: c.y - r.y * 0.25, z: c.z - r.z * 0.34 },
                    { x: c.x, y: c.y - r.y * 0.80, z: c.z - r.z * 0.18 }
                ];
            const spineVecs = rawSpine.map(function (pt) {
                return new THREE.Vector3(Number(pt.x) || 0, Number(pt.y) || 0, Number(pt.z) || 0);
            });
            const spineCurve = new THREE.CatmullRomCurve3(spineVecs);
            const spineRadius = Math.max(0.42, Math.min(1.35, Math.min(r.x, r.y) * 0.045));
            const spineGeom = new THREE.TubeGeometry(spineCurve, 34, spineRadius, 12, false);
            spineMat = createSpineMaterial(THREE, dark);
            spineMesh = new THREE.Mesh(spineGeom, spineMat);
            spineMesh.renderOrder = 1;
            spineMesh.userData = { hitKind: 'backbone', id: 'backbone:spine', item: { id: 'backbone:spine' } };
            bodyGroup.add(spineMesh);
            spinePickables.push(spineMesh);

            // 3. Periodic structural backbone rings along the Foundation axis
            const discCount = 14;
            const vertMat = new THREE.MeshPhongMaterial({
                color: dark ? 0xc7e0fa : 0x5d7a99,
                emissive: dark ? 0x22384f : 0x1a2c3d,
                shininess: 72,
                transparent: true,
                opacity: 0.62,
                depthWrite: false
            });
            spineVertebraInstanced = new THREE.InstancedMesh(sharedVertebraGeom, vertMat, discCount);
            spineVertebraInstanced.renderOrder = 2;
            spineVertebraInstanced.userData = { hitKind: 'backbone', id: 'backbone:spine', item: { id: 'backbone:spine' } };
            for (let i = 0; i < discCount; i++) {
                const u = 0.06 + (i / (discCount - 1)) * 0.88;
                const pt = spineCurve.getPointAt(u);
                const tan = spineCurve.getTangentAt(u).normalize();
                const taper = 0.65 + 0.55 * Math.sin(u * Math.PI);
                dummy.position.copy(pt);
                dummy.quaternion.setFromUnitVectors(fwdAxis, tan);
                dummy.scale.setScalar(spineRadius * 1.48 * taper);
                dummy.updateMatrix();
                spineVertebraInstanced.setMatrixAt(i, dummy.matrix);
            }
            spineVertebraInstanced.instanceMatrix.needsUpdate = true;
            refreshInstancedBounds(spineVertebraInstanced);
            bodyGroup.add(spineVertebraInstanced);
            spinePickables.push(spineVertebraInstanced);

            // 4. Translucent connective rib filaments anchoring Foundation modules to the structural backbone
            const organsMap = (anatomy && anatomy.organs) || {};
            (model.modules || []).forEach(function (mod) {
                const oa = organsMap[mod.id];
                if (!oa || oa.system !== 'skeletal') return;
                const tf = M.resolveNodeTransform(mod, 'module', model, layout, idx);
                // Find nearest sample along spineCurve
                let bestPt = spineCurve.getPointAt(0.5);
                let bestDistSq = Infinity;
                for (let s = 0; s <= 16; s++) {
                    const candidate = spineCurve.getPointAt(s / 16);
                    const dx = candidate.x - tf.position.x;
                    const dy = candidate.y - tf.position.y;
                    const dz = candidate.z - tf.position.z;
                    const d2 = dx * dx + dy * dy + dz * dz;
                    if (d2 < bestDistSq) { bestDistSq = d2; bestPt = candidate; }
                }
                const ribCurve = buildOrganicCurve(THREE, { x: bestPt.x, y: bestPt.y, z: bestPt.z }, tf.position, 'rib:' + mod.id, 0.16, false);
                const ribGeom = new THREE.TubeGeometry(ribCurve, 12, Math.max(0.11, spineRadius * 0.34), 6, false);
                const ribMat = new THREE.MeshPhongMaterial({
                    color: dark ? 0x9fb8d4 : 0x577394,
                    emissive: dark ? 0x1c2b3d : 0x142130,
                    transparent: true,
                    opacity: 0.34,
                    depthWrite: false
                });
                spineRibMats.push(ribMat);
                const ribMesh = new THREE.Mesh(ribGeom, ribMat);
                ribMesh.renderOrder = 1;
                ribMesh.userData = { hitKind: 'backbone', id: 'backbone:spine', item: { id: 'backbone:spine' } };
                bodyGroup.add(ribMesh);
                spineRibMeshes.push(ribMesh);
                spinePickables.push(ribMesh);
            });
        }

        /**
         * Build external environment world nodes outside the outer dermis membrane and
         * their directional ingestion funnels / secretory efferent streams into connected organs.
         * @param {boolean} dark
         * @param {{ center: { x: number, y: number, z: number }, radii: { x: number, y: number, z: number } }} bodyBounds
         * @param {any[]} portEntries
         */
        function buildExternalExchanges(dark, bodyBounds, portEntries) {
            clearGroup(externalGroup, false);
            exchangeObjects.clear();
            externalPickables.length = 0;

            const exchanges = (model && model.anatomy && model.anatomy.externalExchanges) || [];
            if (!exchanges.length) return;

            exchanges.forEach(function (ex, exIdx) {
                const pos = resolveExchangePosition(ex, exIdx, bodyBounds);
                const ps = M.protocolStyle(ex.transport, dark);
                const meta = M.peerKindMeta(ex.peerKind);
                const isInbound = ex.direction === 'inbound' || ex.direction === 'bidirectional';

                // Distinct geometric silhouette outside the organism's organic body
                /** @type {any} */ let nodeGeom;
                if (meta.shape === 'cylinder') {
                    nodeGeom = new THREE.CylinderGeometry(1.05, 1.05, 1.55, 12);
                } else if (meta.shape === 'hex') {
                    nodeGeom = new THREE.CylinderGeometry(1.15, 1.15, 0.85, 6);
                } else if (meta.shape === 'capsule') {
                    nodeGeom = new THREE.OctahedronGeometry(1.18, 1);
                } else if (meta.shape === 'prism') {
                    nodeGeom = new THREE.CylinderGeometry(0.95, 1.15, 1.35, 6);
                } else if (meta.shape === 'torus') {
                    nodeGeom = new THREE.TorusGeometry(0.95, 0.34, 10, 20);
                } else {
                    nodeGeom = new THREE.OctahedronGeometry(1.15, 0);
                }

                const nodeMat = new THREE.MeshPhongMaterial({
                    color: ps.color,
                    emissive: ps.emissive,
                    shininess: 85,
                    transparent: true,
                    opacity: 0.94
                });
                const nodeMesh = new THREE.Mesh(nodeGeom, nodeMat);
                nodeMesh.position.set(pos.x, pos.y, pos.z);
                nodeMesh.renderOrder = 4;
                nodeMesh.userData = { hitKind: 'externalExchange', id: ex.id, item: ex };
                externalGroup.add(nodeMesh);
                externalPickables.push(nodeMesh);

                // Glowing halo collar ring distinguishing external world boundary nodes from internal organs
                const ringGeom = new THREE.TorusGeometry(1.68, 0.085, 8, 28);
                const ringMat = new THREE.MeshBasicMaterial({
                    color: ps.color,
                    transparent: true,
                    opacity: 0.72
                });
                const ringMesh = new THREE.Mesh(ringGeom, ringMat);
                ringMesh.position.set(pos.x, pos.y, pos.z);
                ringMesh.rotation.x = isInbound ? Math.PI * 0.42 : Math.PI * 0.25;
                ringMesh.renderOrder = 4;
                externalGroup.add(ringMesh);

                /** @type {any[]} */ const streamObjs = [];
                /** @type {Map<string, any[]>} */ const streamObjsByMod = new Map();
                /** @type {Map<string, any>} */ const curvesByMod = new Map();

                (ex.connectedModuleIds || []).forEach(function (mid) {
                    const mod = idx.modulesById.get(mid);
                    if (!mod) return;
                    const modStreamList = [];
                    streamObjsByMod.set(mid, modStreamList);
                    const modTf = M.resolveNodeTransform(mod, 'module', model, layout, idx);
                    // Membrane docking point on organ's outer surface facing the external node
                    const dx = pos.x - modTf.position.x;
                    const dy = pos.y - modTf.position.y;
                    const dz = pos.z - modTf.position.z;
                    const dist = Math.max(0.001, Math.sqrt(dx * dx + dy * dy + dz * dz));
                    const nx = dx / dist;
                    const ny = dy / dist;
                    const nz = dz / dist;
                    const dockPt = {
                        x: modTf.position.x + nx * modTf.radius * 1.02,
                        y: modTf.position.y + ny * modTf.radius * 1.02,
                        z: modTf.position.z + nz * modTf.radius * 1.02
                    };

                    // Add glowing receptor/secretion pore on the organ membrane!
                    portEntries.push({
                        ep: null,
                        mod: mod,
                        exchange: ex,
                        x: dockPt.x,
                        y: dockPt.y,
                        z: dockPt.z,
                        nx: nx,
                        ny: ny,
                        nz: nz,
                        scale: Math.max(0.85, Math.min(1.65, modTf.radius * 0.26)),
                        color: ps.color
                    });

                    // Curve direction: external -> organ for inbound; organ -> external for outbound
                    const startPt = ex.direction === 'outbound' ? dockPt : pos;
                    const endPt = ex.direction === 'outbound' ? pos : dockPt;
                    const curve = buildOrganicCurve(THREE, startPt, endPt, 'ex:' + ex.id + ':' + mid, 0.16, ps.isUndulating);
                    curvesByMod.set(mid, curve);

                    // Translucent ingestion funnel or secretory efferent tube crossing the dermis membrane
                    const tubeGeom = new THREE.TubeGeometry(curve, 22, isInbound ? 0.14 : 0.12, 8, false);
                    const tubeMat = new THREE.MeshPhongMaterial({
                        color: ps.color,
                        emissive: ps.emissive,
                        shininess: 60,
                        transparent: true,
                        opacity: 0.44,
                        depthWrite: false
                    });
                    const streamMesh = new THREE.Mesh(tubeGeom, tubeMat);
                    streamMesh.renderOrder = 2;
                    streamMesh.userData = { hitKind: 'externalExchange', id: ex.id, item: ex };
                    externalGroup.add(streamMesh);
                    streamObjs.push(streamMesh);
                    modStreamList.push(streamMesh);
                    externalPickables.push(streamMesh);

                    // For inbound triggers, add a subtle luminous ingestion funnel cone near the external emitter
                    if (isInbound) {
                        const funnelPos = curve.getPointAt(0.18);
                        const funnelTan = curve.getTangentAt(0.18).normalize();
                        const funnelGeom = new THREE.ConeGeometry(0.65, 1.35, 12, 1, true);
                        funnelGeom.rotateX(Math.PI * 0.5);
                        const funnelMat = new THREE.MeshBasicMaterial({
                            color: ps.color,
                            transparent: true,
                            opacity: 0.24,
                            side: THREE.DoubleSide,
                            depthWrite: false
                        });
                        const funnelMesh = new THREE.Mesh(funnelGeom, funnelMat);
                        funnelMesh.position.copy(funnelPos);
                        funnelMesh.quaternion.setFromUnitVectors(fwdAxis, funnelTan);
                        funnelMesh.renderOrder = 2;
                        externalGroup.add(funnelMesh);
                        streamObjs.push(funnelMesh);
                        modStreamList.push(funnelMesh);
                    }
                });

                exchangeObjects.set(ex.id, {
                    exchange: ex,
                    pos: pos,
                    nodeMesh: nodeMesh,
                    ringMesh: ringMesh,
                    streamObjs: streamObjs,
                    streamObjsByMod: streamObjsByMod,
                    curvesByMod: curvesByMod,
                    protocol: ps.id
                });
            });
        }

        let bodyExtent = 60;
        function applyFogForBody() {
            if (!scene.fog) return;
            const dark = isDarkTheme();
            scene.fog.density = (dark ? 0.0032 : 0.0022) * Math.min(1, 90 / Math.max(1, bodyExtent));
        }

        /**
         * A message bus is one hub with a spoke to every module that publishes to it or subscribes from it.
         * @param {boolean} dark
         */
        function buildMessageBuses(dark) {
            clearGroup(busGroup, false);
            busObjects.clear();
            busPickables.length = 0;
            const buses = (model && model.anatomy && model.anatomy.messageBuses) || [];
            if (!buses.length) return;
            const ps = M.protocolStyle('messageBus', dark);
            buses.forEach(function (/** @type {any} */ bus) {
                const pos = {
                    x: Number(bus.position && bus.position.x) || 0,
                    y: Number(bus.position && bus.position.y) || 0,
                    z: Number(bus.position && bus.position.z) || 0
                };
                const radius = M.busRadius((bus.subjects || []).length);
                const hub = new THREE.Mesh(
                    new THREE.IcosahedronGeometry(radius * 0.62, 1),
                    new THREE.MeshPhongMaterial({ color: ps.color, emissive: ps.emissive, shininess: 90, transparent: true, opacity: 0.92, flatShading: true })
                );
                hub.position.set(pos.x, pos.y, pos.z);
                hub.renderOrder = 4;
                hub.userData = { hitKind: 'messageBus', id: bus.id, item: bus };
                busGroup.add(hub);
                busPickables.push(hub);

                const ring = new THREE.Mesh(
                    new THREE.TorusGeometry(radius, 0.11, 8, 40),
                    new THREE.MeshBasicMaterial({ color: ps.color, transparent: true, opacity: 0.7 })
                );
                ring.position.set(pos.x, pos.y, pos.z);
                ring.renderOrder = 4;
                ring.userData = hub.userData;
                busGroup.add(ring);
                busPickables.push(ring);

                /** @type {Map<string, any>} */ const spokes = new Map();
                M.busMembers(bus).forEach(function (/** @type {any} */ member) {
                    const organ = organMeshes.get(member.moduleId);
                    if (!organ) return;
                    const target = organ.tf.position;
                    const from = new THREE.Vector3(pos.x, pos.y, pos.z);
                    const to = new THREE.Vector3(target.x, target.y, target.z);
                    const dir = to.clone().sub(from);
                    const len = dir.length();
                    if (len < 1e-3) return;
                    dir.multiplyScalar(1 / len);
                    const start = from.clone().addScaledVector(dir, Math.min(radius * 0.62, len * 0.4));
                    const end = to.clone().addScaledVector(dir, -Math.min(organ.tf.radius, len * 0.4));
                    const curve = new THREE.LineCurve3(start, end);
                    const spoke = new THREE.Mesh(
                        new THREE.TubeGeometry(curve, 1, 0.07 + Math.min(0.09, (member.publishes + member.subscribes) * 0.008), 6, false),
                        new THREE.MeshBasicMaterial({ color: ps.color, transparent: true, opacity: 0.42, depthWrite: false })
                    );
                    spoke.renderOrder = 2;
                    busGroup.add(spoke);
                    spokes.set(member.moduleId, spoke);
                });
                busObjects.set(bus.id, { bus: bus, pos: pos, radius: radius, hub: hub, ring: ring, spokes: spokes });
            });
        }

        /** @param {boolean} dark */
        function buildRegionHulls(dark) {
            const regions = (model && model.anatomy && model.anatomy.regions) || [];
            regions.forEach(function (/** @type {any} */ region) {
                const organ = region.kind === 'organ';
                if (region.isRing || region.kind === 'linked' || (!organ && (region.moduleIds || []).length < 2)) return;
                const radius = Number(region.radius) || 0;
                if (radius <= 0) return;
                // An organ is the solid of the system that leads it; a cluster stays a faint sphere.
                const mix = organ ? M.organComposition(region, model.anatomy) : null;
                const mesh = new THREE.Mesh(
                    mix ? createSystemShapeGeometry(THREE, M.systemPalette(mix.dominant, dark).shape) : new THREE.SphereGeometry(1, 28, 18),
                    organ ? new THREE.MeshPhongMaterial({ shininess: 38 }) : new THREE.MeshBasicMaterial({
                        color: dark ? region.colorDark : region.colorLight,
                        transparent: true,
                        opacity: region.kind === 'system' ? 0.07 : 0.045,
                        depthWrite: false,
                        side: THREE.BackSide
                    })
                );
                const c = region.center || { x: 0, y: 0, z: 0 };
                mesh.position.set(c.x, c.y, c.z);
                mesh.scale.setScalar(radius + 1.6);
                mesh.renderOrder = 0;
                mesh.userData.regionId = region.id;
                regionGroup.add(mesh);
                const hull = { region: region, mesh: mesh, mix: mix, arcs: [], halo: null };
                regionHulls.push(hull);
                if (!mix) return;
                mesh.rotation.set(0.25, -0.35, 0.1);
                // Composition ring: one arc per system, sized by its share of the organ's modules. The arcs lie in
                // the XY plane and are turned to the camera every frame; they are never picked.
                const ringRadius = radius + 1.6 + Math.max(0.5, radius * 0.09);
                const tube = Math.max(0.16, radius * 0.035);
                const gap = mix.systems.length > 1 ? 0.07 : 0;
                let start = Math.PI / 2;
                mix.systems.forEach(function (part) {
                    const arc = Math.PI * 2 * part.count / mix.total;
                    const seg = new THREE.Mesh(
                        new THREE.TorusGeometry(ringRadius, tube, 8, 72, Math.max(0.02, arc - gap)),
                        new THREE.MeshBasicMaterial({ color: M.systemPalette(part.system, dark).membrane })
                    );
                    seg.position.copy(mesh.position);
                    seg.userData.ringStart = start - arc + gap / 2;
                    start -= arc;
                    regionGroup.add(seg);
                    hull.arcs.push(seg);
                });
                hull.halo = new THREE.Mesh(
                    new THREE.TorusGeometry(ringRadius + tube * 2.6, tube * 0.55, 8, 72),
                    new THREE.MeshBasicMaterial({ color: '#ffffff' })
                );
                hull.halo.position.copy(mesh.position);
                hull.reach = ringRadius + tube * 3.4;
                regionGroup.add(hull.halo);
            });
            // A restored snapshot can receive clicks before WebKit schedules its first frame.
            regionGroup.updateWorldMatrix(true, true);
        }

        // Search, Peel and playback need to expose the participating modules.
        function showOrganShells() {
            return regionsVisible && shellMode === 'shell' && !focusSet && !revisionDiff && !playbackState && !comparisonState;
        }

        function showFocusedOutlines() {
            return regionsVisible && shellMode === 'shell' && !!focusSet;
        }

        function syncRegionHullVisibility() {
            /** @type {string[]} */ const covered = [];
            regionHulls.forEach(function (hull) {
                let visibleMembers = 0;
                const ids = hull.region.moduleIds || [];
                for (let i = 0; i < ids.length && visibleMembers < 2; i++) {
                    const entry = organMeshes.get(ids[i]);
                    if (entry && entry.mesh.visible) visibleMembers += 1;
                }
                if (hull.region.kind !== 'organ') {
                    hull.mesh.visible = regionsVisible && visibleMembers >= 2;
                    return;
                }
                const outline = showFocusedOutlines();
                // While systems are filtered the shell is glass: the modules of the picked system show through it,
                // and an organ with none of them keeps only a faint shell.
                const glass = !outline && showOrganShells() &&
                    Boolean(baseLayerVisibility && baseLayerVisibility.layerFiltered);
                hull.mesh.visible = (showOrganShells() || outline) && (visibleMembers > 0 || glass);
                const material = hull.mesh.material;
                const opacity = outline ? 0.16 : glass ? (visibleMembers > 0 ? 0.16 : 0.05) : 1;
                if (material.wireframe !== outline || material.opacity !== opacity) {
                    material.wireframe = outline;
                    material.transparent = opacity < 1;
                    material.opacity = opacity;
                    material.depthWrite = opacity === 1;
                    material.needsUpdate = true;
                }
                const selected = selection && selection.kind === 'organ' && selection.id === hull.region.id;
                // The shell keeps the colour of its system when selected; a white halo marks the selection.
                const pal = M.systemPalette(hull.mix.dominant, isDarkTheme());
                material.color.set(pal.membrane);
                // Under the pointer an organ glows, so it reads as something to press.
                const hot = hoveredHitKey === 'organ:' + hull.region.id;
                material.emissive.set(pal.membrane).multiplyScalar(selected ? 0.42 : hot ? 0.34 : 0.16);
                const ring = hull.mesh.visible && !outline && !(glass && visibleMembers === 0);
                hull.arcs.forEach(function (/** @type {any} */ seg) { seg.visible = ring; });
                hull.halo.visible = ring && Boolean(selected);
                if (hull.mesh.visible && !outline && !glass) ids.forEach(function (/** @type {string} */ id) { covered.push(id); });
            });
            // A module under an opaque shell was hidden by the sphere that used to enclose it. A solid does not
            // enclose its modules, so they leave the drawn layer (and with it picking) while the shell stands.
            const next = covered.join('|');
            if (next === shelledModules) return;
            shelledModules = next;
            const under = new Set(covered);
            organMeshes.forEach(function (entry, modId) { entry.mesh.layers.set(under.has(modId) ? 1 : 0); });
            syncFilteredInstancedDecorations();
        }

        /** Whether a module is hidden under the shell of its organ. */
        function isShelled(/** @type {string} */ moduleId) {
            return shelledModules !== '' && ('|' + shelledModules + '|').indexOf('|' + moduleId + '|') >= 0;
        }

        /** Turn every composition ring to the camera. */
        function faceRingsToCamera() {
            regionHulls.forEach(function (hull) {
                if (!hull.halo || !hull.halo.visible && !(hull.arcs.length && hull.arcs[0].visible)) return;
                hull.halo.quaternion.copy(camera.quaternion);
                hull.arcs.forEach(function (/** @type {any} */ seg) {
                    seg.quaternion.copy(camera.quaternion);
                    seg.rotateZ(seg.userData.ringStart);
                });
            });
        }

        /** Show each bus and its spokes for what is visible now; a lit spoke carries the newest signal step. */
        function syncMessageBusVisibility() {
            if (!busObjects.size) return;
            const layerFiltered = Boolean(baseLayerVisibility && baseLayerVisibility.layerFiltered);
            const transportOn = !baseLayerVisibility || !baseLayerVisibility.enabledLayers ||
                baseLayerVisibility.enabledLayers.indexOf('transport') >= 0;
            const selBusId = selection?.kind === 'messageRoute' ? selection.item.bus.id
                : selection && selection.kind === 'messageBus' ? selection.id
                : (selection && selection.kind === 'messageSubject' && selection.item ? selection.item.busId : null);
            /** @type {Set<string>|null} */ let subjectModules = null;
            if (selection?.kind === 'messageSubject' && selection.item) {
                const subject = selection.item;
                subjectModules = new Set([...(subject.publishers || []), ...(subject.subscribers || [])].map(ep => ep.moduleId));
            } else if (selection?.kind === 'messageRoute') {
                const route = selection.item;
                subjectModules = new Set([route.sender.moduleId, ...route.receivers.map(r => r.site.moduleId)]);
            }
            busObjects.forEach(function (entry, busId) {
                const isSel = selBusId === busId;
                const vis = isSel || (focusSet ? focusSet.busIds.has(busId) : transportOn);
                entry.hub.visible = vis;
                entry.ring.visible = vis;
                entry.hub.material.opacity = isSel ? 1.0 : 0.92;
                entry.spokes.forEach(function (spoke, modId) {
                    const modOn = !layerFiltered || Boolean(baseLayerVisibility.moduleActive[modId]);
                    const allowed = !focusSet || !focusSet.busSpokes || focusSet.busSpokes.has(busId + '|' + modId);
                    spoke.visible = vis && modOn && allowed;
                    const lit = Boolean(litState && litState.busSpokes.has(busId + '|' + modId));
                    let op = isSel ? 0.78 : 0.42;
                    if (subjectModules) op = subjectModules.has(modId) ? 0.96 : 0.06;
                    if (lit) op = 1.0;
                    spoke.material.opacity = op;
                });
            });
        }

        function rebuildOrganismMeshes() {
            clearGroup(bodyGroup, false);
            clearGroup(organGroup, false);
            clearGroup(vesselGroup, false);
            clearGroup(externalGroup, false);
            clearGroup(fileVesselGroup, false);
            organMeshes.clear();
            vesselObjects.clear();
            fileVesselObjects.clear();
            exchangeObjects.clear();
            externalPickables.length = 0;
            fallbackCurves.clear();
            activeFileList = [];
            activeFnList = [];
            activePortList = [];
            allPortEntries = [];
            allCiliaEntries = [];
            allValveEntries = [];
            fileInstanced.count = 0;
            fileMembraneInstanced.count = 0;
            fnInstanced.count = 0;
            portInstanced.count = 0;
            ciliaInstanced.count = 0;
            valveInstanced.count = 0;
            refreshInstancedBounds(fileInstanced);
            refreshInstancedBounds(fileMembraneInstanced);
            refreshInstancedBounds(fnInstanced);
            refreshInstancedBounds(portInstanced);
            lastLodSignature = '';

            clearGroup(regionGroup, false);
            regionHulls.length = 0;
            shelledModules = '';
            if (!model) return;
            const dark = isDarkTheme();
            const anatomy = model.anatomy || null;
            const organsMap = (anatomy && anatomy.organs) || {};
            const chMap = M.anatomyChannelMap(model);
            const bodyBounds = resolveBodyBounds(model, layout, idx);
            bodyCenter = bodyBounds.center;

            recomputeVisibility();

            // 1. Translucent Outer Body Dermis & Internal Cartilage Spine
            buildBodyDermisAndSpine(dark, bodyBounds);

            // 2. Module solids (one shape per system + system palettes)
            const portEntries = [];
            /** @type {Array<{ moduleId: string, x: number, y: number, z: number, nx: number, ny: number, nz: number, scale: number, color: string }>} */
            const ciliaEntries = [];

            (model.modules || []).forEach(function (mod) {
                const tf = M.resolveNodeTransform(mod, 'module', model, layout, idx);
                const seed = M.hashString(mod.id);
                const oa = organsMap[mod.id] || null;
                const system = (oa && oa.system) || 'nervous';
                const shape = M.systemPalette(system, dark).shape;
                const geom = createSystemShapeGeometry(THREE, shape);
                const pal = oa ? M.systemPalette(system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const mat = createBiologicalMembraneMaterial(THREE, pal, (seed % 628) * 0.01, dark);
                const mesh = new THREE.Mesh(geom, mat);
                mesh.position.set(tf.position.x, tf.position.y, tf.position.z);
                mesh.scale.setScalar(tf.radius);

                // A screen faces away from the body centre; every other solid keeps one tilt, so its faces read in 3D.
                const outVec = new THREE.Vector3(
                    tf.position.x - bodyBounds.center.x,
                    tf.position.y - bodyBounds.center.y,
                    tf.position.z - bodyBounds.center.z
                );
                if (shape === 'screen' && outVec.lengthSq() > 0.01) mesh.quaternion.setFromUnitVectors(fwdAxis, outVec.normalize());
                else mesh.rotation.set(0.25, -0.35, 0.1);

                mesh.renderOrder = 4;
                mesh.userData = { hitKind: 'module', id: mod.id, item: mod };
                organGroup.add(mesh);
                organMeshes.set(mod.id, { mesh: mesh, mat: mat, mod: mod, tf: tf, basePal: pal, system: system, shape: shape });

                // Glowing cilia receptors protruding outward from the modules that face the outside
                if ((system === 'sensory' || system === 'respiratory') && ciliaEntries.length < MAX_CILIA) {
                    const outX = tf.position.x - bodyBounds.center.x;
                    const outY = tf.position.y - bodyBounds.center.y;
                    const outZ = tf.position.z - bodyBounds.center.z;
                    const outLen = Math.max(0.001, Math.sqrt(outX * outX + outY * outY + outZ * outZ));
                    const ox = outX / outLen;
                    const oy = outY / outLen;
                    const oz = outZ / outLen;
                    for (let cIdx = 0; cIdx < 8 && ciliaEntries.length < MAX_CILIA; cIdx++) {
                        const a = (cIdx / 8) * Math.PI * 2 + (seed % 17) * 0.2;
                        const jitter = 0.45;
                        const nx = ox + Math.cos(a) * jitter;
                        const ny = oy + Math.sin(a) * jitter;
                        const nz = oz + Math.sin(a * 1.5) * 0.28;
                        const nLen = Math.max(0.001, Math.sqrt(nx * nx + ny * ny + nz * nz));
                        const ux = nx / nLen;
                        const uy = ny / nLen;
                        const uz = nz / nLen;
                        ciliaEntries.push({
                            moduleId: mod.id,
                            x: tf.position.x + ux * tf.radius * 1.02,
                            y: tf.position.y + uy * tf.radius * 1.02,
                            z: tf.position.z + uz * tf.radius * 1.02,
                            nx: ux,
                            ny: uy,
                            nz: uz,
                            scale: Math.max(0.55, Math.min(1.4, tf.radius * 0.22)),
                            color: pal.rim
                        });
                    }
                }

                // Entry ports docked onto the outer organ membrane
                (mod.entryPoints || []).forEach(function (ep, epIdx) {
                    const ang = M.hashUnit(ep.id, 31) * Math.PI * 2;
                    const elev = (M.hashUnit(ep.id, 37) - 0.5) * 1.1;
                    const nx = Math.cos(elev) * Math.cos(ang);
                    const ny = Math.sin(elev);
                    const nz = Math.cos(elev) * Math.sin(ang);
                    const dist = tf.radius * 1.03;
                    portEntries.push({
                        ep: ep,
                        mod: mod,
                        exchange: null,
                        x: tf.position.x + nx * dist,
                        y: tf.position.y + ny * dist,
                        z: tf.position.z + nz * dist,
                        nx: nx, ny: ny, nz: nz,
                        scale: Math.max(0.7, Math.min(1.5, tf.radius * 0.22)),
                        color: ep.kind === 'main' ? '#5efce8' : '#7ae8ff',
                        idx: epIdx
                    });
                });
            });

            // 3. Protocol-Distinct Inter-Organ Transport Vessels + Vascular Valve Rings + Membrane Docking Pores
            /** @type {Array<{ vesselId: string, pos: any, tan: any, radius: number, color: string }>} */
            const valveEntries = [];

            (model.moduleVessels || []).forEach(function (vessel) {
                const srcMod = idx.modulesById.get(vessel.sourceModuleId);
                const dstMod = idx.modulesById.get(vessel.targetModuleId);
                if (!srcMod || !dstMod) return;
                const tfA = M.resolveNodeTransform(srcMod, 'module', model, layout, idx);
                const tfB = M.resolveNodeTransform(dstMod, 'module', model, layout, idx);
                const ch = M.resolveVesselChannel(vessel, model, chMap);
                const chInfo = M.classifyChannelInfo(vessel, ch, dark);
                const protocol = chInfo.protocol;
                const ps = chInfo.style;
                const isStaticImport = chInfo.isStaticImport;
                const curve = buildOrganicCurve(THREE, tfA.position, tfB.position, vessel.id, isStaticImport ? 0.14 : 0.22, ps.isUndulating);
                const isInferred = vessel.confidence === 'inferred';
                const baseRad = M.vesselRadius(vessel.distinctLineCount) * ps.radiusScale;
                /** @type {any[]} */ const extraObjs = [];

                /** @type {any} */ let obj;
                if (isStaticImport) {
                    // Static compile-time import: crisp dashed slate structural thread, visually distinct from live runtime channels!
                    obj = buildDashedCapillary(THREE, curve, new THREE.Color(ps.color).getHex(), 0.36);
                } else if (ps.isBraided) {
                    // Cross-runtime bridge: luminous braided double-helix bridge!
                    const braidA = buildBraidedStrandCurve(THREE, curve, 0, Math.max(0.16, baseRad * 1.15));
                    const braidB = buildBraidedStrandCurve(THREE, curve, Math.PI, Math.max(0.16, baseRad * 1.15));
                    const matA = new THREE.MeshPhongMaterial({
                        color: ps.color,
                        emissive: ps.emissive,
                        shininess: 70,
                        transparent: true,
                        opacity: 0.78,
                        depthWrite: false
                    });
                    const matB = new THREE.MeshPhongMaterial({
                        color: ps.color,
                        emissive: ps.emissive,
                        shininess: 70,
                        transparent: true,
                        opacity: 0.66,
                        depthWrite: false
                    });
                    obj = new THREE.Mesh(new THREE.TubeGeometry(braidA, 24, baseRad * 0.62, 7, false), matA);
                    const strand2 = new THREE.Mesh(new THREE.TubeGeometry(braidB, 24, baseRad * 0.56, 7, false), matB);
                    strand2.userData = { hitKind: 'vessel', id: vessel.id, item: vessel };
                    vesselGroup.add(strand2);
                    extraObjs.push(strand2);
                } else {
                    // Real runtime call or protocol channel (In-Process Call, HTTP/REST, gRPC, IPC/Queue, Storage/SQL)
                    const tubeGeom = new THREE.TubeGeometry(curve, ps.isUndulating ? 28 : 20, Math.max(0.08, baseRad), 8, false);
                    const tubeMat = new THREE.MeshPhongMaterial({
                        color: ps.color,
                        emissive: ps.emissive,
                        shininess: protocol === 'httpRpc' || protocol === 'grpc' ? 76 : 56,
                        transparent: true,
                        opacity: isInferred ? 0.66 : 0.76,
                        depthWrite: false
                    });
                    obj = new THREE.Mesh(tubeGeom, tubeMat);
                }
                obj.userData = { hitKind: 'vessel', id: vessel.id, item: vessel };
                vesselGroup.add(obj);
                vesselObjects.set(vessel.id, {
                    obj: obj,
                    extraObjs: extraObjs,
                    vessel: vessel,
                    channel: ch,
                    protocol: protocol,
                    styleKey: chInfo.styleKey,
                    channelKind: chInfo.channelKind,
                    isStaticImport: isStaticImport,
                    curve: curve,
                    isInferred: isInferred
                });

                // Vascular valve rings along httpRpc arteries & double collar rings along grpc trunks
                if (!isStaticImport && ps.hasValves && valveEntries.length < MAX_VALVES) {
                    const ringCount = protocol === 'grpc' ? 5 : 3;
                    for (let ri = 1; ri <= ringCount && valveEntries.length < MAX_VALVES; ri++) {
                        const u = ri / (ringCount + 1);
                        valveEntries.push({
                            vesselId: vessel.id,
                            pos: curve.getPointAt(u),
                            tan: curve.getTangentAt(u).normalize(),
                            radius: baseRad * (protocol === 'grpc' ? 1.55 : 1.38),
                            color: ps.color
                        });
                    }
                }

                // Glowing membrane docking pores where real runtime channels dock into module membranes
                if (!isStaticImport && portEntries.length < MAX_PORTS - 2) {
                    const tanStart = curve.getTangentAt(0.05).normalize();
                    portEntries.push({
                        ep: null,
                        mod: srcMod,
                        exchange: null,
                        x: tfA.position.x + tanStart.x * tfA.radius * 1.01,
                        y: tfA.position.y + tanStart.y * tfA.radius * 1.01,
                        z: tfA.position.z + tanStart.z * tfA.radius * 1.01,
                        nx: tanStart.x, ny: tanStart.y, nz: tanStart.z,
                        scale: Math.max(0.45, Math.min(1.05, baseRad * 3.1)),
                        color: ps.color
                    });
                    const tanEnd = curve.getTangentAt(0.95).normalize().negate();
                    portEntries.push({
                        ep: null,
                        mod: dstMod,
                        exchange: null,
                        x: tfB.position.x + tanEnd.x * tfB.radius * 1.01,
                        y: tfB.position.y + tanEnd.y * tfB.radius * 1.01,
                        z: tfB.position.z + tanEnd.z * tfB.radius * 1.01,
                        nx: tanEnd.x, ny: tanEnd.y, nz: tanEnd.z,
                        scale: Math.max(0.45, Math.min(1.05, baseRad * 3.1)),
                        color: ps.color
                    });
                }
            });

            // 4. External Environment World Nodes (outside the body dermis!)
            buildExternalExchanges(dark, bodyBounds, portEntries);
            buildMessageBuses(dark);
            buildRegionHulls(dark);

            // A larger body needs a longer reach and thinner fog, or its far side fades out.
            bodyExtent = Math.max(bodyBounds.radii.x, bodyBounds.radii.y, bodyBounds.radii.z);
            controls.maxDistance = Math.max(680, bodyExtent * 5.5);
            applyFogForBody();

            // 5. Security Boundary Shields & Guarded Module Halos (DEC-019)
            buildSecurityShields(dark);

            // 6. Removed-module Crimson Ghosts for active Revision Diff (DEC-020)
            buildDiffGhosts(dark);
            applyDiffTintToOrgans();

            // 7. Inside-mode Shell Outline, Clickable Interface Ports & Nested Removed Ghosts (DEC-021)
            buildInsideShellAndInterfaces(dark);

            // Store full decoration lists so layer filter changes cleanly show/hide ports, cilia & valves with zero orphans (DEC-022)
            allPortEntries = portEntries;
            allCiliaEntries = ciliaEntries;
            allValveEntries = valveEntries;

            applyLayerEmphasisToStaticMeshes();
            updateLOD(true);
        }

        /**
         * Build clickable hexagonal 3D Security Shield Gates on external boundaries and
         * translucent geodesic shield halos around modules enforcing security controls (DEC-019).
         * @param {boolean} dark
         */
        function buildSecurityShields(dark) {
            clearGroup(securityGroup, false);
            securityPickables.length = 0;
            securityGateObjects.clear();
            securityHaloMeshes.clear();

            const sec = model && model.anatomy && model.anatomy.security;
            if (!sec) return;

            // 1. Hexagonal Boundary Security Gates placed directly across external I/O streams
            (sec.boundaryAssessments || []).forEach(function (assessment) {
                const exEntry = exchangeObjects.get(assessment.exchangeId);
                if (!exEntry) return;
                const status = assessment.status || 'partial';
                const meta = M.SECURITY_STATUS_META[status] || M.SECURITY_STATUS_META.partial;
                const colStr = dark ? meta.colorDark : meta.colorLight;

                // Place gate cleanly along the primary stream between external node and connected module
                let gatePos = new THREE.Vector3(exEntry.pos.x * 0.72, exEntry.pos.y * 0.72, exEntry.pos.z * 0.72);
                let gateTan = new THREE.Vector3(0, 0, 1);
                const firstCurveIter = exEntry.curvesByMod.values().next();
                if (firstCurveIter && firstCurveIter.value) {
                    const curve = firstCurveIter.value;
                    const tGate = exEntry.exchange.direction === 'outbound' ? 0.56 : 0.44;
                    curve.getPointAt(tGate, gatePos);
                    curve.getTangentAt(tGate, gateTan).normalize();
                }

                const ringGeom = new THREE.TorusGeometry(1.42, 0.14, 6, 6);
                const ringMat = new THREE.MeshBasicMaterial({
                    color: colStr,
                    transparent: true,
                    opacity: 0.96
                });
                const ringMesh = new THREE.Mesh(ringGeom, ringMat);
                ringMesh.position.copy(gatePos);
                ringMesh.quaternion.setFromUnitVectors(fwdAxis, gateTan);
                ringMesh.renderOrder = 6;
                ringMesh.userData = { hitKind: 'securityBoundary', id: assessment.exchangeId, item: assessment };
                securityGroup.add(ringMesh);
                securityPickables.push(ringMesh);

                const coreGeom = new THREE.CylinderGeometry(1.16, 1.16, 0.14, 6);
                coreGeom.rotateX(Math.PI * 0.5);
                const coreMat = new THREE.MeshBasicMaterial({
                    color: colStr,
                    transparent: true,
                    opacity: status === 'exposed' ? 0.34 : 0.24,
                    side: THREE.DoubleSide,
                    depthWrite: false
                });
                const coreMesh = new THREE.Mesh(coreGeom, coreMat);
                coreMesh.position.copy(gatePos);
                coreMesh.quaternion.setFromUnitVectors(fwdAxis, gateTan);
                coreMesh.renderOrder = 5;
                coreMesh.userData = { hitKind: 'securityBoundary', id: assessment.exchangeId, item: assessment };
                securityGroup.add(coreMesh);
                securityPickables.push(coreMesh);

                securityGateObjects.set(assessment.exchangeId, {
                    assessment: assessment,
                    pos: { x: gatePos.x, y: gatePos.y, z: gatePos.z },
                    ringMesh: ringMesh,
                    coreMesh: coreMesh,
                    status: status
                });
            });

            // 2. Translucent protective geodesic shield halos around guarded modules
            const haloCol = dark ? '#2ee89a' : '#0b8a57';
            (sec.guardedModuleIds || []).forEach(function (modId) {
                const modEntry = organMeshes.get(modId);
                if (!modEntry) return;
                const haloGeom = new THREE.IcosahedronGeometry(1, 1);
                const haloMat = new THREE.MeshBasicMaterial({
                    color: haloCol,
                    wireframe: true,
                    transparent: true,
                    opacity: 0.32,
                    depthWrite: false
                });
                const haloMesh = new THREE.Mesh(haloGeom, haloMat);
                haloMesh.position.set(modEntry.tf.position.x, modEntry.tf.position.y, modEntry.tf.position.z);
                haloMesh.scale.setScalar((modEntry.tf.radius || 2.5) * 1.16);
                haloMesh.renderOrder = 5;
                securityGroup.add(haloMesh);
                securityHaloMeshes.set(modId, haloMesh);
            });
        }

        /**
         * Build clickable crimson ghost silhouettes for modules removed between base and target revisions (DEC-020).
         * @param {boolean} dark
         */
        function buildDiffGhosts(dark) {
            clearGroup(diffGhostGroup, false);
            diffGhostPickables.length = 0;
            diffGhostObjects.clear();

            if (!revisionDiff || !(revisionDiff.removedModuleModels || []).length) return;
            const ghostCol = dark ? '#ff4d6d' : '#c4183c';
            const positions = revisionDiff.removedModulePositions || {};

            (revisionDiff.removedModuleModels || []).forEach(function (mod, idxRem) {
                const modDiff = revisionDiffIdx.byModuleId.get(mod.id) || {
                    moduleId: mod.id,
                    name: mod.name,
                    modulePath: mod.modulePath,
                    status: 'removed',
                    locBefore: mod.loc || 0,
                    locAfter: 0,
                    locDelta: -(mod.loc || 0),
                    filesBefore: mod.fileCount || 0,
                    filesAfter: 0,
                    functionsBefore: 0,
                    functionsAfter: 0,
                    addedFiles: [],
                    removedFiles: [],
                    modifiedFiles: []
                };
                const placement = positions[mod.id];
                const pos = placement && placement.position
                    ? { x: Number(placement.position.x) || 0, y: Number(placement.position.y) || 0, z: Number(placement.position.z) || 0 }
                    : { x: -12 + (idxRem % 4) * 8, y: -8 - Math.floor(idxRem / 4) * 6, z: 6 };
                const radius = Math.max(1.4, (placement && Number(placement.radius)) || M.organRadius(mod.loc || 80));

                const shellGeom = new THREE.IcosahedronGeometry(1, 1);
                const shellMat = new THREE.MeshBasicMaterial({
                    color: ghostCol,
                    wireframe: true,
                    transparent: true,
                    opacity: 0.62,
                    depthWrite: false
                });
                const shellMesh = new THREE.Mesh(shellGeom, shellMat);
                shellMesh.position.set(pos.x, pos.y, pos.z);
                shellMesh.scale.setScalar(radius);
                shellMesh.renderOrder = 5;
                shellMesh.userData = { hitKind: 'removedModule', id: mod.id, item: modDiff };
                diffGhostGroup.add(shellMesh);
                diffGhostPickables.push(shellMesh);

                const coreGeom = new THREE.IcosahedronGeometry(1, 1);
                const coreMat = new THREE.MeshBasicMaterial({
                    color: ghostCol,
                    transparent: true,
                    opacity: 0.16,
                    side: THREE.DoubleSide,
                    depthWrite: false
                });
                const coreMesh = new THREE.Mesh(coreGeom, coreMat);
                coreMesh.position.set(pos.x, pos.y, pos.z);
                coreMesh.scale.setScalar(radius * 0.92);
                coreMesh.renderOrder = 4;
                coreMesh.userData = { hitKind: 'removedModule', id: mod.id, item: modDiff };
                diffGhostGroup.add(coreMesh);
                diffGhostPickables.push(coreMesh);

                diffGhostObjects.set(mod.id, {
                    mod: mod,
                    diff: modDiff,
                    pos: pos,
                    radius: radius,
                    shellMesh: shellMesh,
                    coreMesh: coreMesh
                });
            });
        }

        /**
         * Compute spacious deterministic 3D constellation coordinates for files inside a focused Module Inside view (DEC-022).
         * Keeps every file cell generously spaced and easy to hover, click, and double-click to drill down to File level.
         * @param {any[]} fileList
         * @param {{ x: number, y: number, z: number }} center
         * @param {number} shellRadius
         */
        function computeModuleInteriorFileLayout(fileList, center, shellRadius) {
            moduleInteriorFileTransforms.clear();
            const count = fileList.length;
            if (!count) return;
            const golden = Math.PI * (3 - Math.sqrt(5));
            const innerR = Math.max(2.2, shellRadius * 0.66);
            for (let i = 0; i < count; i++) {
                const file = fileList[i];
                let px = center.x;
                let py = center.y;
                let pz = center.z;
                if (count > 1) {
                    const yNorm = 1 - (i / Math.max(1, count - 1)) * 2;
                    const ringR = Math.sqrt(Math.max(0, 1 - yNorm * yNorm));
                    const theta = golden * i + 0.25;
                    const layerScale = count <= 6 ? 0.78 : (0.56 + 0.44 * ((i % 3) / 2));
                    px = center.x + Math.cos(theta) * ringR * innerR * layerScale;
                    py = center.y + yNorm * innerR * 0.86 * layerScale;
                    pz = center.z + Math.sin(theta) * ringR * innerR * layerScale;
                }
                const locScale = Math.max(0.46, Math.min(1.05, 0.36 + Math.cbrt(Math.max(1, file.loc || 12)) * 0.088));
                moduleInteriorFileTransforms.set(file.id, {
                    position: { x: px, y: py, z: pz },
                    radius: count === 1 ? Math.max(0.95, locScale * 1.25) : locScale
                });
            }
        }

        /**
         * Compute spacious deterministic 3D coordinates for functions inside a focused File/Function Inside view (DEC-021).
         * @param {any[]} fnList
         * @param {{ x: number, y: number, z: number }} center
         * @param {number} shellRadius
         */
        function computeFileInteriorFnLayout(fnList, center, shellRadius) {
            fileInteriorFnTransforms.clear();
            const count = fnList.length;
            if (!count) return;
            const golden = Math.PI * (3 - Math.sqrt(5));
            const innerR = Math.max(1.8, shellRadius * 0.62);
            for (let i = 0; i < count; i++) {
                const fn = fnList[i];
                const isFocusedFn = drillLevel === 'function' && fn.id === insideFunctionId;
                let px = center.x;
                let py = center.y;
                let pz = center.z;
                if (!isFocusedFn) {
                    const yNorm = count === 1 ? 0 : (1 - (i / Math.max(1, count - 1)) * 2);
                    const ringR = Math.sqrt(Math.max(0, 1 - yNorm * yNorm));
                    const theta = golden * i;
                    const layerScale = count === 1 ? 0 : (0.55 + 0.45 * ((i % 3) / 2));
                    px = center.x + Math.cos(theta) * ringR * innerR * layerScale;
                    py = center.y + yNorm * innerR * 0.86 * layerScale;
                    pz = center.z + Math.sin(theta) * ringR * innerR * layerScale;
                }
                const locScale = Math.max(0.32, Math.min(0.86, 0.28 + Math.sqrt(Math.max(1, fn.loc || 8)) * 0.055));
                fileInteriorFnTransforms.set(fn.id, {
                    position: { x: px, y: py, z: pz },
                    radius: isFocusedFn ? Math.max(0.76, locScale * 1.48) : locScale
                });
            }
        }

        /**
         * Build the Shell Outline (File/Function membrane) + Clickable Interface Dock Ports around the focused unit
         * + Red Ghost silhouettes for removed files/functions when in Inside Diff mode (DEC-021).
         * @param {boolean} dark
         */
        function buildInsideShellAndInterfaces(dark) {
            clearGroup(insideShellGroup, false);
            insideInterfacePickables.length = 0;
            insideInterfaceObjects.clear();
            insideDiffGhostPickables.length = 0;
            insideDiffGhostEntries.length = 0;
            moduleInteriorFileTransforms.clear();
            fileInteriorFnTransforms.clear();
            activeInsideShellBounds = null;

            if (!model || !idx || !isInsideModeActive()) return;

            let center = { x: 0, y: 0, z: 0 };
            let shellRadius = 6.0;
            let scopeKind = /** @type {'module'|'file'|'function'} */ (drillLevel === 'function' ? 'function' : (drillLevel === 'file' ? 'file' : 'module'));
            let scopeId = scopeKind === 'function' ? insideFunctionId : (scopeKind === 'file' ? insideFileId : insideModuleId);
            let shellColor = dark ? '#38e8d8' : '#0b8f82';

            if (scopeKind === 'module' && insideModuleId) {
                const modEntry = organMeshes.get(insideModuleId);
                if (!modEntry) return;
                center = { x: modEntry.tf.position.x, y: modEntry.tf.position.y, z: modEntry.tf.position.z };
                const modFilesAll = idx.filesByModule.get(insideModuleId) || [];
                const visibleFiles = (revisionDiff && diffChangedOnly)
                    ? modFilesAll.filter(function (f) {
                        const fd = revisionDiffIdx.byFileId.get(f.id) || revisionDiffIdx.byFilePath.get(f.filePath);
                        return fd && (fd.status === 'added' || fd.status === 'modified');
                    })
                    : modFilesAll;
                const fileListToPlace = visibleFiles.length ? visibleFiles : modFilesAll;
                shellRadius = Math.max(5.2, Math.max((modEntry.tf.radius || 3.2) * 1.50, 3.6 + Math.sqrt(Math.max(1, fileListToPlace.length)) * 1.08));
                shellColor = modEntry.basePal ? modEntry.basePal.membrane : shellColor;
                const mDiff = revisionDiff ? revisionDiffIdx.byModuleId.get(insideModuleId) : null;
                if (mDiff && mDiff.status === 'added') shellColor = dark ? '#22e58b' : '#0a8754';
                else if (mDiff && mDiff.status === 'modified') shellColor = dark ? '#ffd23f' : '#b87a00';
                computeModuleInteriorFileLayout(fileListToPlace, center, shellRadius);
            } else {
                const targetFile = insideFileId ? idx.filesById.get(insideFileId) : null;
                if (!targetFile) return;
                const rawFileTf = M.resolveNodeTransform(targetFile, 'file', model, layout, idx);
                center = { x: rawFileTf.position.x, y: rawFileTf.position.y, z: rawFileTf.position.z };
                const fnsAll = idx.functionsByFile.get(targetFile.id) || [];
                const visibleFnCount = (revisionDiff && diffChangedOnly)
                    ? fnsAll.filter(function (fn) {
                        const fd = revisionDiffIdx.byFunctionId.get(fn.id);
                        return !fd || fd.status !== 'unchanged';
                    }).length
                    : fnsAll.length;
                shellRadius = Math.max(4.6, 3.0 + Math.sqrt(Math.max(1, visibleFnCount)) * 0.95);
                shellColor = M.languagePalette(targetFile.language, dark).membrane;
                const fDiff = revisionDiff ? (revisionDiffIdx.byFileId.get(targetFile.id) || revisionDiffIdx.byFilePath.get(targetFile.filePath)) : null;
                if (fDiff && fDiff.status === 'added') shellColor = dark ? '#22e58b' : '#0a8754';
                else if (fDiff && fDiff.status === 'modified') shellColor = dark ? '#ffd23f' : '#b87a00';

                // Render translucent File Shell Outline (non-raycastable so inner function organelles click freely!)
                if (showSoloShell) {
                    const fShellGeom = new THREE.IcosahedronGeometry(1, 2);
                    const fShellMat = new THREE.MeshBasicMaterial({
                        color: shellColor,
                        wireframe: true,
                        transparent: true,
                        opacity: dark ? 0.22 : 0.28,
                        depthWrite: false
                    });
                    const fShellWire = new THREE.Mesh(fShellGeom, fShellMat);
                    fShellWire.position.set(center.x, center.y, center.z);
                    fShellWire.scale.setScalar(shellRadius);
                    fShellWire.renderOrder = 1;
                    insideShellGroup.add(fShellWire);

                    const fHaloGeom = new THREE.SphereGeometry(1, 28, 20);
                    const fHaloMat = new THREE.MeshBasicMaterial({
                        color: shellColor,
                        transparent: true,
                        opacity: dark ? 0.06 : 0.09,
                        side: THREE.BackSide,
                        depthWrite: false
                    });
                    const fHalo = new THREE.Mesh(fHaloGeom, fHaloMat);
                    fHalo.position.set(center.x, center.y, center.z);
                    fHalo.scale.setScalar(shellRadius);
                    fHalo.renderOrder = 1;
                    insideShellGroup.add(fHalo);
                }

                // Compute spacious 3D constellation positions for functions inside this file
                const fnsToPlace = (revisionDiff && diffChangedOnly)
                    ? fnsAll.filter(function (fn) {
                        const fd = revisionDiffIdx.byFunctionId.get(fn.id);
                        return fd && (fd.status === 'added' || fd.status === 'modified');
                    })
                    : fnsAll;
                computeFileInteriorFnLayout(fnsToPlace.length ? fnsToPlace : fnsAll, center, shellRadius);

                // Spotlight ring around focused Function at Level 3
                if (scopeKind === 'function' && insideFunctionId && fileInteriorFnTransforms.has(insideFunctionId)) {
                    const fnTf = fileInteriorFnTransforms.get(insideFunctionId);
                    if (fnTf) {
                        const ringGeom = new THREE.TorusGeometry(fnTf.radius * 1.65, 0.075, 10, 32);
                        const ringMat = new THREE.MeshBasicMaterial({
                            color: dark ? '#78ffea' : '#0b8f82',
                            transparent: true,
                            opacity: 0.92
                        });
                        const beaconRing = new THREE.Mesh(ringGeom, ringMat);
                        beaconRing.position.set(fnTf.position.x, fnTf.position.y, fnTf.position.z);
                        beaconRing.rotation.x = Math.PI * 0.35;
                        beaconRing.renderOrder = 6;
                        insideShellGroup.add(beaconRing);
                    }
                }
            }

            activeInsideShellBounds = { center: center, radius: shellRadius };

            // Mount Clickable Interface Dock Ports right on the Shell Outline so the active interface is ALWAYS visible & inspectable!
            if (showSoloShell && scopeId) {
                const ports = M.collectUnitInterfaces(model, idx, scopeKind, scopeId, dark);
                const portOrbitR = shellRadius * 1.14;
                const golden = Math.PI * (3 - Math.sqrt(5));
                ports.forEach(function (port, pIdx) {
                    const count = Math.max(1, ports.length);
                    // Arrange interface ports gracefully around the outer equator/hemispheres of the Shell Outline
                    let nx, ny, nz;
                    if (count <= 6) {
                        const ang = (pIdx / count) * Math.PI * 2 + 0.35;
                        nx = Math.cos(ang);
                        ny = (port.direction === 'inbound' ? 0.34 : (port.direction === 'outbound' ? -0.34 : 0.06)) + Math.sin(ang * 2) * 0.12;
                        nz = Math.sin(ang);
                    } else {
                        const yN = 0.65 - (pIdx / Math.max(1, count - 1)) * 1.30;
                        const rr = Math.sqrt(Math.max(0.08, 1 - yN * yN));
                        const th = golden * pIdx + 0.4;
                        nx = Math.cos(th) * rr;
                        ny = yN;
                        nz = Math.sin(th) * rr;
                    }
                    const nLen = Math.max(0.001, Math.sqrt(nx * nx + ny * ny + nz * nz));
                    nx /= nLen; ny /= nLen; nz /= nLen;

                    const px = center.x + nx * portOrbitR;
                    const py = center.y + ny * portOrbitR;
                    const pz = center.z + nz * portOrbitR;
                    const shellPt = new THREE.Vector3(center.x + nx * shellRadius * 0.96, center.y + ny * shellRadius * 0.96, center.z + nz * shellRadius * 0.96);
                    const portPt = new THREE.Vector3(px, py, pz);

                    // Radial dock stem connecting port to shell outline
                    const stemCurve = new THREE.LineCurve3(shellPt, portPt);
                    const stemGeom = new THREE.TubeGeometry(stemCurve, 4, 0.06, 6, false);
                    const stemMat = new THREE.MeshBasicMaterial({ color: port.color, transparent: true, opacity: 0.72 });
                    insideShellGroup.add(new THREE.Mesh(stemGeom, stemMat));

                    // Outer receptor docking ring
                    const ringGeom = new THREE.TorusGeometry(0.46, 0.095, 8, 18);
                    const ringMat = new THREE.MeshBasicMaterial({ color: port.color, transparent: true, opacity: 0.95 });
                    const ringMesh = new THREE.Mesh(ringGeom, ringMat);
                    ringMesh.position.copy(portPt);
                    ringMesh.quaternion.setFromUnitVectors(fwdAxis, new THREE.Vector3(nx, ny, nz));
                    ringMesh.renderOrder = 6;
                    ringMesh.userData = { hitKind: 'shellInterface', id: port.id, item: port };
                    insideShellGroup.add(ringMesh);
                    insideInterfacePickables.push(ringMesh);

                    // Center clickable jewel node
                    const coreGeom = new THREE.OctahedronGeometry(0.32, 0);
                    const coreMat = new THREE.MeshPhongMaterial({
                        color: port.color,
                        emissive: port.color,
                        emissiveIntensity: 0.35,
                        shininess: 85,
                        transparent: true,
                        opacity: 0.96
                    });
                    const coreMesh = new THREE.Mesh(coreGeom, coreMat);
                    coreMesh.position.copy(portPt);
                    coreMesh.renderOrder = 6;
                    coreMesh.userData = { hitKind: 'shellInterface', id: port.id, item: port };
                    insideShellGroup.add(coreMesh);
                    insideInterfacePickables.push(coreMesh);

                    // Subtle Security ring around protected/exposed ports
                    if (port.securityStatus === 'protected' || port.securityStatus === 'exposed') {
                        const secCol = port.securityStatus === 'protected'
                            ? (dark ? '#22e58b' : '#0a8754')
                            : (dark ? '#ff4769' : '#c4183c');
                        const secRing = new THREE.Mesh(
                            new THREE.TorusGeometry(0.64, 0.045, 6, 6),
                            new THREE.MeshBasicMaterial({ color: secCol, transparent: true, opacity: 0.90 })
                        );
                        secRing.position.copy(portPt);
                        secRing.quaternion.copy(ringMesh.quaternion);
                        secRing.renderOrder = 6;
                        insideShellGroup.add(secRing);
                    }

                    insideInterfaceObjects.set(port.id, {
                        port: port,
                        pos: { x: px, y: py, z: pz },
                        ringMesh: ringMesh,
                        coreMesh: coreMesh
                    });
                });
            }

            // Nested Red Ghosts for removed files (at Module level) or removed functions (at File/Function level) during Diff!
            if (revisionDiff) {
                const remCol = dark ? '#ff4769' : '#c4183c';
                if (scopeKind === 'module' && insideModuleId) {
                    const modFileDiffs = (revisionDiffIdx.filesByModuleId.get(insideModuleId) || []).filter(function (f) {
                        return f.status === 'removed';
                    });
                    modFileDiffs.forEach(function (fDiff, rIdx) {
                        const ang = (rIdx / Math.max(1, modFileDiffs.length)) * Math.PI * 2 + 0.8;
                        const rr = shellRadius * 0.56;
                        const pos = {
                            x: center.x + Math.cos(ang) * rr,
                            y: center.y - shellRadius * 0.25 + (rIdx % 3) * 0.9,
                            z: center.z + Math.sin(ang) * rr
                        };
                        const rad = Math.max(0.55, Math.min(1.1, 0.45 + Math.sqrt(Math.max(1, fDiff.locBefore || 10)) * 0.05));
                        const ghost = new THREE.Mesh(
                            new THREE.IcosahedronGeometry(1, 1),
                            new THREE.MeshBasicMaterial({ color: remCol, wireframe: true, transparent: true, opacity: 0.82 })
                        );
                        ghost.position.set(pos.x, pos.y, pos.z);
                        ghost.scale.setScalar(rad);
                        ghost.renderOrder = 5;
                        ghost.userData = { hitKind: 'removedFile', id: fDiff.filePath, item: fDiff };
                        insideShellGroup.add(ghost);
                        insideDiffGhostPickables.push(ghost);
                        insideDiffGhostEntries.push({
                            kind: 'removedFile',
                            id: fDiff.filePath,
                            label: '− ' + fDiff.name + ' (removed)',
                            item: fDiff,
                            pos: pos,
                            radius: rad
                        });
                    });
                } else if (insideFileId) {
                    const targetFile = idx.filesById.get(insideFileId);
                    const remFns = targetFile
                        ? (revisionDiffIdx.functionsByFilePath.get(targetFile.filePath) || []).filter(function (fn) { return fn.status === 'removed'; })
                        : [];
                    remFns.forEach(function (fnDiff, rIdx) {
                        const ang = (rIdx / Math.max(1, remFns.length)) * Math.PI * 2 + 1.1;
                        const rr = shellRadius * 0.54;
                        const pos = {
                            x: center.x + Math.cos(ang) * rr,
                            y: center.y - shellRadius * 0.34 + (rIdx % 2) * 0.8,
                            z: center.z + Math.sin(ang) * rr
                        };
                        const rad = 0.52;
                        const ghost = new THREE.Mesh(
                            new THREE.OctahedronGeometry(1, 0),
                            new THREE.MeshBasicMaterial({ color: remCol, wireframe: true, transparent: true, opacity: 0.86 })
                        );
                        ghost.position.set(pos.x, pos.y, pos.z);
                        ghost.scale.setScalar(rad);
                        ghost.renderOrder = 5;
                        ghost.userData = { hitKind: 'removedFunction', id: fnDiff.functionId, item: fnDiff };
                        insideShellGroup.add(ghost);
                        insideDiffGhostPickables.push(ghost);
                        insideDiffGhostEntries.push({
                            kind: 'removedFunction',
                            id: fnDiff.functionId,
                            label: '− ƒ ' + (fnDiff.name || fnDiff.qualifiedName) + ' (removed)',
                            item: fnDiff,
                            pos: pos,
                            radius: rad
                        });
                    });
                }
            }
        }

        function getSelectedModuleId() {
            if (!selection) return null;
            if (selection.kind === 'module') return selection.id;
            if (selection.kind === 'file' && selection.item) return selection.item.moduleId;
            if (selection.kind === 'function' && selection.item) return selection.item.moduleId;
            if (selection.kind === 'entryPoint' && selection.item) return selection.item.moduleId;
            if ((selection.kind === 'span' || selection.kind === 'error' || selection.kind === 'divergence') && selection.item) {
                const res = selection.item.resolution || selection.item.target;
                if (res && res.moduleId) return res.moduleId;
            }
            return null;
        }

        function getActiveHighlightModuleIds() {
            /** @type {Set<string>} */
            const set = new Set();
            const collect = function (pb) {
                if (!pb || !pb.targetHighlights) return;
                Object.keys(pb.targetHighlights).forEach(function (k) {
                    const h = pb.targetHighlights[k];
                    if (h && h.moduleId && (h.excite > 0.1 || h.wait > 0.1 || h.hasError)) {
                        set.add(h.moduleId);
                    }
                });
            };
            if (comparisonState) {
                collect(comparisonState.runA);
                collect(comparisonState.runB);
            } else if (playbackState) {
                collect(playbackState);
            }
            return set.size ? set : null;
        }

        /**
         * Update distance-based LOD: populates double-membrane living file cells (cytoplasm + outer
         * lipid-bilayer halo), function organelles, and file-to-file vessels only for close or selected organs.
         * @param {boolean=} force
         */
        function updateLOD(force) {
            if (!model || !idx) return;
            const now = performance.now();
            if (!force && now - lastLodCheckMs < 140) return;
            lastLodCheckMs = now;

            const selModId = getSelectedModuleId();
            const activeInside = isInsideModeActive();
            const isPeel = shellMode === 'peel';
            const activeMods = getActiveHighlightModuleIds();
            const lod = M.computeLOD(
                { x: camera.position.x, y: camera.position.y, z: camera.position.z },
                model,
                layout,
                selModId,
                { maxFileCells: MAX_FILES, maxFunctionCells: MAX_FUNCTIONS, maxFileVessels: 320, activeModuleIds: activeMods }
            );

            const sig = shellMode + '|' + drillLevel + '|' + (insideModuleId || '') + '|' + (insideFileId || '') + '|' + (insideFunctionId || '') + '|' +
                (showSoloShell ? '1' : '0') + '|' + (diffChangedOnly ? '1' : '0') + '|' + Boolean(revisionDiff) + '|' +
                selModId + '|' + String(baseLayerVisibility && baseLayerVisibility.activeLayer || 'all') + '|' + focusVersion + '|' +
                lod.showFileIds.size + '|' + lod.showFunctionIds.size + '|' + lod.showFileDepIds.size + '|' +
                Array.from(lod.showFileIds).slice(0, 8).join(',');
            if (!force && sig === lastLodSignature) return;
            lastLodSignature = sig;

            const dark = isDarkTheme();
            const organsMap = (model.anatomy && model.anatomy.organs) || {};
            const insideModEntry = (activeInside && drillLevel === 'module' && insideModuleId) ? organMeshes.get(insideModuleId) : null;
            const insideCenter = insideModEntry ? insideModEntry.tf.position : null;
            const layerFiltered = Boolean(baseLayerVisibility && baseLayerVisibility.layerFiltered);

            // Populate double-membrane living file cells (inner cytoplasm + outer lipid-bilayer halo!)
            /** @type {any[]} */
            const nextFiles = [];
            if (activeInside && (drillLevel === 'file' || drillLevel === 'function')) {
                // At File or Function drill level, the focused File IS the translucent Shell Outline; show only its Functions inside!
            } else if (activeInside && insideModuleId) {
                const modFiles = idx.filesByModule.get(insideModuleId) || [];
                for (let fi = 0; fi < modFiles.length && nextFiles.length < MAX_FILES; fi++) {
                    const f = modFiles[fi];
                    if (focusSet && !M.focusAllowsFile(focusSet, f)) continue;
                    if (revisionDiff && diffChangedOnly) {
                        const fd = revisionDiffIdx.byFileId.get(f.id) || revisionDiffIdx.byFilePath.get(f.filePath);
                        if (!fd || fd.status === 'unchanged') continue;
                    }
                    nextFiles.push(f);
                }
            } else {
                /** @type {Set<string>} */
                const peelModuleIds = new Set();
                if (isPeel) {
                    if (selModId) {
                        peelModuleIds.add(selModId);
                    } else {
                        // Peeling with no target reveals internal file cells across top visible modules
                        (model.modules || []).filter(function (m) {
                            return !layerFiltered || Boolean(baseLayerVisibility.moduleActive[m.id]);
                        }).slice().sort(function (a, b) {
                            return (b.loc || 0) - (a.loc || 0);
                        }).slice(0, 8).forEach(function (m) {
                            peelModuleIds.add(m.id);
                        });
                    }
                }
                (model.files || []).forEach(function (file) {
                    const forcedByPeel = peelModuleIds.has(file.moduleId);
                    // A file the focus set names is shown inside its shell at any distance.
                    const forcedByFocus = Boolean(focusSet && focusSet.fileIds.has(file.id));
                    if ((lod.showFileIds.has(file.id) || forcedByPeel || forcedByFocus) && nextFiles.length < MAX_FILES) {
                        if (focusSet && !M.focusAllowsFile(focusSet, file)) return;
                        if (revisionDiff && diffChangedOnly) {
                            const fd = revisionDiffIdx.byFileId.get(file.id) || revisionDiffIdx.byFilePath.get(file.filePath);
                            if (!fd || fd.status === 'unchanged') return;
                        }
                        // Hide cells of modules excluded by the active layer filter!
                        if (layerFiltered && !baseLayerVisibility.moduleActive[file.moduleId]) {
                            return;
                        }
                        if (layerVisibility.isFiltered && !layerVisibility.moduleActive[file.moduleId] && file.moduleId !== selModId) {
                            return;
                        }
                        nextFiles.push(file);
                    }
                });
            }
            activeFileList = nextFiles;
            for (let i = 0; i < nextFiles.length; i++) {
                const file = nextFiles[i];
                let tf;
                if (activeInside && drillLevel === 'module' && moduleInteriorFileTransforms.has(file.id)) {
                    tf = moduleInteriorFileTransforms.get(file.id);
                } else {
                    const rawTf = M.resolveNodeTransform(file, 'file', model, layout, idx);
                    tf = (activeInside && insideCenter)
                        ? M.expandInteriorTransform(rawTf, insideCenter, 1.40, 1.32)
                        : rawTf;
                }
                const seed = M.hashString(file.id);
                const rx = (seed % 100) * 0.06;
                const ry = ((seed >>> 5) % 100) * 0.06;
                const fDiff = revisionDiff ? (revisionDiffIdx.byFileId.get(file.id) || revisionDiffIdx.byFilePath.get(file.filePath)) : null;

                // Inner cytoplasm + nucleus body
                dummy.position.set(tf.position.x, tf.position.y, tf.position.z);
                dummy.rotation.set(rx, ry, 0);
                dummy.scale.setScalar(tf.radius * 0.86);
                dummy.updateMatrix();
                fileInstanced.setMatrixAt(i, dummy.matrix);
                const pal = M.languagePalette(file.language, dark);
                if (fDiff && (fDiff.status === 'added' || fDiff.status === 'modified')) {
                    const dm = M.DIFF_STATUS_META[fDiff.status];
                    tmpColor.set(dark ? dm.colorDark : dm.colorLight);
                } else {
                    tmpColor.set(pal.membrane);
                }
                fileInstanced.setColorAt(i, tmpColor);

                // Outer translucent lipid-bilayer cell membrane halo (tinted with diff status or enclosing organ system!)
                dummy.scale.setScalar(tf.radius * 1.24);
                dummy.updateMatrix();
                fileMembraneInstanced.setMatrixAt(i, dummy.matrix);
                const oa = organsMap[file.moduleId];
                let haloCol = oa ? M.systemPalette(oa.system, dark).rim : pal.rim;
                if (fDiff && (fDiff.status === 'added' || fDiff.status === 'modified')) {
                    const dmH = M.DIFF_STATUS_META[fDiff.status];
                    haloCol = dark ? dmH.colorDark : dmH.colorLight;
                }
                tmpColor.set(haloCol);
                fileMembraneInstanced.setColorAt(i, tmpColor);
            }
            fileInstanced.count = nextFiles.length;
            fileInstanced.instanceMatrix.needsUpdate = true;
            if (fileInstanced.instanceColor) fileInstanced.instanceColor.needsUpdate = true;
            refreshInstancedBounds(fileInstanced);

            fileMembraneInstanced.count = nextFiles.length;
            fileMembraneInstanced.instanceMatrix.needsUpdate = true;
            if (fileMembraneInstanced.instanceColor) fileMembraneInstanced.instanceColor.needsUpdate = true;
            refreshInstancedBounds(fileMembraneInstanced);

            // Populate visible function organelles (InstancedMesh)
            /** @type {any[]} */
            const nextFns = [];
            if (activeInside && (drillLevel === 'file' || drillLevel === 'function') && insideFileId) {
                const fileFns = idx.functionsByFile.get(insideFileId) || [];
                for (let fni = 0; fni < fileFns.length && nextFns.length < MAX_FUNCTIONS; fni++) {
                    const fn = fileFns[fni];
                    if (focusSet && fn.id !== insideFunctionId && !M.focusAllowsFunction(focusSet, fn)) continue;
                    if (revisionDiff && diffChangedOnly) {
                        const fnDiff = revisionDiffIdx.byFunctionId.get(fn.id);
                        if (fnDiff && fnDiff.status === 'unchanged' && fn.id !== insideFunctionId) continue;
                    }
                    nextFns.push(fn);
                }
            } else if (activeInside && insideModuleId) {
                // At Module level, show compact preview nuclei inside each file cell so file interiors look alive
                // without crowding or stealing file clicks (pickAtPointer prioritizes file cells at Module level!).
                const visibleFileIds = new Set(nextFiles.map(function (f) { return f.id; }));
                const modFns = idx.functionsByModule.get(insideModuleId) || [];
                for (let fni = 0; fni < modFns.length && nextFns.length < MAX_FUNCTIONS; fni++) {
                    const fn = modFns[fni];
                    if (!visibleFileIds.has(fn.fileId)) continue;
                    if (focusSet && !M.focusAllowsFunction(focusSet, fn)) continue;
                    if (revisionDiff && diffChangedOnly) {
                        const fnDiff = revisionDiffIdx.byFunctionId.get(fn.id);
                        if (fnDiff && fnDiff.status === 'unchanged') continue;
                    }
                    nextFns.push(fn);
                }
            } else {
                (model.functions || []).forEach(function (fn) {
                    const forcedByPeel = isPeel && selModId && fn.moduleId === selModId;
                    const forcedByFocus = Boolean(focusSet && focusSet.functionIds.has(fn.id));
                    if ((lod.showFunctionIds.has(fn.id) || forcedByPeel || forcedByFocus) && nextFns.length < MAX_FUNCTIONS) {
                        if (focusSet && !M.focusAllowsFunction(focusSet, fn)) return;
                        if (revisionDiff && diffChangedOnly) {
                            const fnDiff = revisionDiffIdx.byFunctionId.get(fn.id);
                            if (fnDiff && fnDiff.status === 'unchanged') return;
                        }
                        if (layerFiltered && !baseLayerVisibility.moduleActive[fn.moduleId]) {
                            return;
                        }
                        if (layerVisibility.isFiltered && !layerVisibility.moduleActive[fn.moduleId] && fn.moduleId !== selModId) {
                            return;
                        }
                        nextFns.push(fn);
                    }
                });
            }
            activeFnList = nextFns;
            for (let j = 0; j < nextFns.length; j++) {
                const fn = nextFns[j];
                let tfFn;
                if (activeInside && (drillLevel === 'file' || drillLevel === 'function') && fileInteriorFnTransforms.has(fn.id)) {
                    tfFn = fileInteriorFnTransforms.get(fn.id);
                } else if (activeInside && drillLevel === 'module' && moduleInteriorFileTransforms.has(fn.fileId)) {
                    const fTf = moduleInteriorFileTransforms.get(fn.fileId);
                    const fileFns = idx.functionsByFile.get(fn.fileId) || [fn];
                    const fni = Math.max(0, fileFns.indexOf(fn));
                    const cnt = Math.max(1, fileFns.length);
                    const phi = Math.acos(1 - (2 * (fni + 0.5)) / cnt);
                    const th = Math.PI * (1 + Math.sqrt(5)) * fni;
                    const rr = (fTf ? fTf.radius : 0.6) * 0.42;
                    tfFn = {
                        position: {
                            x: (fTf ? fTf.position.x : 0) + Math.sin(phi) * Math.cos(th) * rr,
                            y: (fTf ? fTf.position.y : 0) + Math.cos(phi) * rr,
                            z: (fTf ? fTf.position.z : 0) + Math.sin(phi) * Math.sin(th) * rr
                        },
                        radius: Math.max(0.09, Math.min(0.24, (fTf ? fTf.radius : 0.6) * 0.24))
                    };
                } else {
                    const rawTfFn = M.resolveNodeTransform(fn, 'function', model, layout, idx);
                    tfFn = (activeInside && insideCenter)
                        ? M.expandInteriorTransform(rawTfFn, insideCenter, 1.40, 1.38)
                        : rawTfFn;
                }
                dummy.position.set(tfFn.position.x, tfFn.position.y, tfFn.position.z);
                dummy.rotation.set(0, (M.hashString(fn.enclosingType || fn.id) % 314) * 0.02, 0);
                dummy.scale.setScalar(tfFn.radius);
                dummy.updateMatrix();
                fnInstanced.setMatrixAt(j, dummy.matrix);
                const fnDiff = revisionDiff ? revisionDiffIdx.byFunctionId.get(fn.id) : null;
                if (fnDiff && (fnDiff.status === 'added' || fnDiff.status === 'modified')) {
                    const dmF = M.DIFF_STATUS_META[fnDiff.status];
                    tmpColor.set(dark ? dmF.colorDark : dmF.colorLight);
                } else {
                    const palFn = M.languagePalette(fn.language, dark);
                    tmpColor.set(fn.isEntryPoint ? '#78ffea' : palFn.rim);
                }
                fnInstanced.setColorAt(j, tmpColor);
            }
            fnInstanced.count = nextFns.length;
            fnInstanced.instanceMatrix.needsUpdate = true;
            if (fnInstanced.instanceColor) fnInstanced.instanceColor.needsUpdate = true;
            refreshInstancedBounds(fnInstanced);

            // Expand file-to-file vessels for Inside Module view, peeled module, or closely approached organs
            clearGroup(fileVesselGroup, false);
            fileVesselObjects.clear();
            const visibleFileIdSet = new Set(nextFiles.map(function (f) { return f.id; }));
            let addedFileVessels = 0;
            if (!(activeInside && (drillLevel === 'file' || drillLevel === 'function'))) {
                (model.fileDependencies || []).forEach(function (dep) {
                    if (addedFileVessels >= 420) return;
                    const srcF = idx.filesById.get(dep.sourceFileId);
                    const dstF = idx.filesById.get(dep.targetFileId);
                    if (!srcF || !dstF) return;
                    if (activeInside && insideModuleId) {
                        if (srcF.moduleId !== insideModuleId || dstF.moduleId !== insideModuleId) return;
                        if (revisionDiff && diffChangedOnly && (!visibleFileIdSet.has(srcF.id) || !visibleFileIdSet.has(dstF.id))) return;
                    } else {
                        if (layerFiltered && (!baseLayerVisibility.moduleActive[srcF.moduleId] || !baseLayerVisibility.moduleActive[dstF.moduleId])) return;
                        const forcedByPeel = isPeel && selModId && srcF.moduleId === selModId && dstF.moduleId === selModId;
                        if (!lod.showFileDepIds.has(dep.id) && !forcedByPeel) return;
                        if (revisionDiff && diffChangedOnly && (!visibleFileIdSet.has(srcF.id) || !visibleFileIdSet.has(dstF.id))) return;
                    }
                    const tfA = (activeInside && drillLevel === 'module' && moduleInteriorFileTransforms.has(srcF.id))
                        ? moduleInteriorFileTransforms.get(srcF.id)
                        : ((activeInside && insideCenter) ? M.expandInteriorTransform(M.resolveNodeTransform(srcF, 'file', model, layout, idx), insideCenter, 1.40, 1.32) : M.resolveNodeTransform(srcF, 'file', model, layout, idx));
                    const tfB = (activeInside && drillLevel === 'module' && moduleInteriorFileTransforms.has(dstF.id))
                        ? moduleInteriorFileTransforms.get(dstF.id)
                        : ((activeInside && insideCenter) ? M.expandInteriorTransform(M.resolveNodeTransform(dstF, 'file', model, layout, idx), insideCenter, 1.40, 1.32) : M.resolveNodeTransform(dstF, 'file', model, layout, idx));
                    const curve = buildOrganicCurve(THREE, tfA.position, tfB.position, dep.id, 0.25, false);
                    const isInf = dep.confidence === 'inferred';
                    /** @type {any} */ let obj;
                    if (isInf) {
                        obj = buildDashedCapillary(THREE, curve, dark ? 0x9ce2ff : 0x267599, activeInside ? 0.85 : 0.72);
                    } else {
                        const g = new THREE.TubeGeometry(curve, 14, activeInside ? 0.064 : 0.048, 6, false);
                        const m = new THREE.MeshPhongMaterial({
                            color: dark ? 0x62f2e0 : 0x0d8a7e,
                            emissive: dark ? 0x125e57 : 0x073b36,
                            transparent: true,
                            opacity: activeInside ? 0.88 : 0.78,
                            depthWrite: false
                        });
                        obj = new THREE.Mesh(g, m);
                    }
                    obj.userData = { hitKind: 'fileDependency', id: dep.id, item: dep };
                    fileVesselGroup.add(obj);
                    fileVesselObjects.set(dep.id, { obj: obj, dep: dep, curve: curve, isInferred: isInf });
                    addedFileVessels += 1;
                });
            }

            applyLayerEmphasisToStaticMeshes();
        }

        /**
         * Resolve or cache a 3D organic curve for a live physiological packet (internal OR boundary).
         * @param {any} pkt
         */
        function resolvePacketCurve(pkt) {
            if (!model || !idx) return null;

            // External boundary packet: external node <-> connected organ membrane
            if (pkt.isBoundary && pkt.exchangeId) {
                const exEntry = exchangeObjects.get(pkt.exchangeId);
                if (!exEntry) return null;
                const modId = pkt.boundaryDirection === 'inbound' ? pkt.toModuleId : pkt.fromModuleId;
                const curve = modId ? exEntry.curvesByMod.get(modId) : null;
                if (!curve) return null;
                // Inbound curves are stored external->organ; outbound curves stored organ->external;
                // bidirectional curves are stored external->organ so reverse if emitting outbound.
                const reverse = exEntry.exchange.direction === 'bidirectional' && pkt.boundaryDirection === 'outbound';
                return { curve: curve, reverse: reverse };
            }

            // Internal vessel packet
            if (pkt.vesselId && vesselObjects.has(pkt.vesselId)) {
                const ve = vesselObjects.get(pkt.vesselId);
                if (ve) {
                    const reverse = ve.vessel.sourceModuleId !== pkt.fromModuleId && ve.vessel.targetModuleId === pkt.fromModuleId;
                    return { curve: ve.curve, reverse: reverse };
                }
            }

            // File-to-file cellular exchange when both file cells are visible!
            if (pkt.fromFileId && pkt.toFileId && idx.filesById.has(pkt.fromFileId) && idx.filesById.has(pkt.toFileId)) {
                const key = 'f:' + pkt.fromFileId + '->' + pkt.toFileId;
                let c = fallbackCurves.get(key);
                if (!c) {
                    const tfA = M.resolveNodeTransform(idx.filesById.get(pkt.fromFileId), 'file', model, layout, idx);
                    const tfB = M.resolveNodeTransform(idx.filesById.get(pkt.toFileId), 'file', model, layout, idx);
                    c = buildOrganicCurve(THREE, tfA.position, tfB.position, key, 0.24, false);
                    fallbackCurves.set(key, c);
                }
                return { curve: c, reverse: false };
            }

            // Module-to-module fallback curve
            if (pkt.fromModuleId && pkt.toModuleId && idx.modulesById.has(pkt.fromModuleId) && idx.modulesById.has(pkt.toModuleId)) {
                const key = 'm:' + pkt.fromModuleId + '->' + pkt.toModuleId;
                let c = fallbackCurves.get(key);
                if (!c) {
                    const tfA = M.resolveNodeTransform(idx.modulesById.get(pkt.fromModuleId), 'module', model, layout, idx);
                    const tfB = M.resolveNodeTransform(idx.modulesById.get(pkt.toModuleId), 'module', model, layout, idx);
                    c = buildOrganicCurve(THREE, tfA.position, tfB.position, key, 0.22, false);
                    fallbackCurves.set(key, c);
                }
                return { curve: c, reverse: false };
            }
            return null;
        }

        /**
         * Update zero-allocation instanced pools for live flowing physiological packets
         * and return live organ/exchange excitation maps for the current frame.
         * @param {number} dtSec
         * @param {number} nowMs
         */
        function updateVitalFlowPackets(dtSec, nowMs) {
            activeChannelFloatingLabels = [];
            const hasRecordedOverlay = Boolean(playbackState || comparisonState);
            if (!model || !idx || hasRecordedOverlay) {
                Object.keys(packetPools).forEach(function (k) {
                    packetPools[k].count = 0;
                });
                return null;
            }

            const reduced = prefersReducedMotion();
            if (flowPlaying && !reduced) {
                flowElapsedSec += dtSec;
            }
            const evalT = reduced ? 1.25 : flowElapsedSec;
            const vital = M.evaluateVitalFlow(model.anatomy || null, activeFlowId, stimulatedId, evalT, model);
            const dark = isDarkTheme();

            const counts = { spark: 0, twin: 0, corpuscle: 0, ring: 0, vesicle: 0, globule: 0 };
            const isBoosted = vital.mode === 'stimulated' || vital.mode === 'singleFlow';

            // DEC-018: When a channel (vessel) is selected, spotlight live elements flying directly along THAT channel!
            const selVesselEntry = (selection && selection.kind === 'vessel' && !isInsideModeActive())
                ? vesselObjects.get(selection.id)
                : null;
            /** @type {any[]} */
            let packetsToRender = vital.activePackets || [];
            if (selVesselEntry) {
                const spotlight = M.buildSelectedChannelPackets(selVesselEntry.vessel, selVesselEntry.channel, evalT, dark);
                const psSel = M.protocolStyle(selVesselEntry.styleKey || selVesselEntry.protocol, dark);
                const midPt = selVesselEntry.curve.getPointAt(0.5);
                if (spotlight.midpointLabel) {
                    activeChannelFloatingLabels.push({
                        text: spotlight.midpointLabel,
                        pos: { x: midPt.x, y: midPt.y + 1.15, z: midPt.z },
                        color: psSel.color,
                        isMidpoint: true
                    });
                }
                // Highlight both endpoint modules cleanly while inspecting the channel
                if (vital.activeOrganExcitation) {
                    vital.activeOrganExcitation[selVesselEntry.vessel.sourceModuleId] = Math.max(
                        vital.activeOrganExcitation[selVesselEntry.vessel.sourceModuleId] || 0,
                        spotlight.isStaticImport ? 0.45 : 0.92
                    );
                    vital.activeOrganExcitation[selVesselEntry.vessel.targetModuleId] = Math.max(
                        vital.activeOrganExcitation[selVesselEntry.vessel.targetModuleId] || 0,
                        spotlight.isStaticImport ? 0.45 : 0.92
                    );
                }
                packetsToRender = spotlight.isStaticImport ? [] : spotlight.packets;
            }

            packetsToRender.forEach(function (pkt) {
                // Respect active layer filters — allow packets on active & dangling connections, skip hidden ones (DEC-022)
                if (!pkt.isChannelSpotlight && baseLayerVisibility && baseLayerVisibility.layerFiltered) {
                    if (pkt.isBoundary && pkt.exchangeId) {
                        const modId = pkt.boundaryDirection === 'inbound' ? pkt.toModuleId : pkt.fromModuleId;
                        const exOn = Boolean(baseLayerVisibility.exchangeActive[pkt.exchangeId]);
                        const modOn = Boolean(modId && baseLayerVisibility.moduleActive[modId]);
                        if (!exOn && !modOn) return;
                    } else if (!pkt.isBoundary && pkt.vesselId && !baseLayerVisibility.vesselActive[pkt.vesselId]) {
                        return;
                    } else if (!pkt.isBoundary && !pkt.vesselId) {
                        const srcOn = Boolean(pkt.fromModuleId && baseLayerVisibility.moduleActive[pkt.fromModuleId]);
                        const dstOn = Boolean(pkt.toModuleId && baseLayerVisibility.moduleActive[pkt.toModuleId]);
                        if (!srcOn && !dstOn) return;
                    }
                } else if (!isBoosted && !pkt.isChannelSpotlight && layerVisibility.isFiltered) {
                    if (pkt.isBoundary && pkt.exchangeId && !layerVisibility.exchangeActive[pkt.exchangeId]) return;
                    if (!pkt.isBoundary && pkt.vesselId && !layerVisibility.vesselActive[pkt.vesselId]) return;
                }
                // Skip static-import vessels during ambient traffic so only real runtime channels stream live packets
                if (!pkt.isChannelSpotlight && pkt.vesselId) {
                    const veCheck = vesselObjects.get(pkt.vesselId);
                    if (veCheck && veCheck.isStaticImport) return;
                }
                const resolved = resolvePacketCurve(pkt);
                if (!resolved) return;

                const uRaw = Math.max(0.005, Math.min(0.995, pkt.progress || 0));
                const rev = pkt.isChannelSpotlight ? Boolean(pkt.reverse) : resolved.reverse;
                const u = rev ? (1 - uRaw) : uRaw;
                resolved.curve.getPointAt(u, tmpVec);
                resolved.curve.getTangentAt(u, tmpTan).normalize();
                if (rev) tmpTan.negate();

                const colStr = dark ? pkt.color : pkt.colorLight;
                tmpColor.set(colStr);
                const scaleBoost = (pkt.isChannelSpotlight ? 1.56 : (isBoosted ? 1.38 : 1.04)) *
                    (pkt.isBoundary ? 1.18 : 1.0) * (0.75 + 0.35 * (pkt.intensity || 0.8));

                // Attach floating live element badge to traveling packets along a selected channel!
                if (pkt.isChannelSpotlight && pkt.label && activeChannelFloatingLabels.length < 6) {
                    activeChannelFloatingLabels.push({
                        text: pkt.label,
                        pos: { x: tmpVec.x, y: tmpVec.y + 0.62, z: tmpVec.z },
                        color: colStr,
                        isMidpoint: false
                    });
                }

                if (pkt.shape === 'twin') {
                    // Paired glowing twin synaptic orbs spiraling gently along the bridge
                    if (counts.twin + 2 <= MAX_PKTS * 2) {
                        tmpOrtho.crossVectors(tmpTan, Math.abs(tmpTan.y) > 0.85 ? fwdAxis : upAxis).normalize();
                        const sep = 0.24 * scaleBoost;
                        const ang = evalT * 6.0 + u * 12.0;
                        tmpVecB.crossVectors(tmpTan, tmpOrtho).normalize();
                        for (let side = -1; side <= 1; side += 2) {
                            dummy.position.copy(tmpVec)
                                .addScaledVector(tmpOrtho, Math.cos(ang) * sep * side)
                                .addScaledVector(tmpVecB, Math.sin(ang) * sep * side);
                            dummy.quaternion.identity();
                            dummy.scale.setScalar(scaleBoost);
                            dummy.updateMatrix();
                            packetPools.twin.setMatrixAt(counts.twin, dummy.matrix);
                            packetPools.twin.setColorAt(counts.twin, tmpColor);
                            counts.twin += 1;
                        }
                    }
                    return;
                }

                const key = packetPools[pkt.shape] ? pkt.shape : 'spark';
                if (counts[key] >= MAX_PKTS) return;
                dummy.position.copy(tmpVec);
                dummy.quaternion.setFromUnitVectors(fwdAxis, tmpTan);
                dummy.scale.setScalar(scaleBoost);
                dummy.updateMatrix();
                packetPools[key].setMatrixAt(counts[key], dummy.matrix);
                packetPools[key].setColorAt(counts[key], tmpColor);
                counts[key] += 1;
            });

            Object.keys(packetPools).forEach(function (k) {
                const pool = packetPools[k];
                pool.count = counts[k];
                if (counts[k] > 0) {
                    pool.instanceMatrix.needsUpdate = true;
                    if (pool.instanceColor) pool.instanceColor.needsUpdate = true;
                }
            });

            // Throttled ~4 Hz live signal readout update to HUD
            if (callbacks.onVitalTick && (nowMs - lastVitalTickMs >= 240)) {
                lastVitalTickMs = nowMs;
                const step = vital.activeStep;
                const stepKey = step
                    ? [step.flowId || '', step.exchangeId || '', step.fromModuleId || '', step.toModuleId || '', step.actionLabel || ''].join('|')
                    : '';
                if (stepKey !== lastVitalStepKey) {
                    lastVitalStepKey = stepKey;
                    callbacks.onVitalTick(step);
                }
            }

            return vital;
        }

        /**
         * Rebuild dynamic OTLP execution pulses, message send/receive indicators, retry ripples,
         * waiting stasis halos, persistent error spores, and two-trace comparison visuals
         * without touching the underlying organism geometry (REQ-003, REQ-005, REQ-006).
         */
        function rebuildOverlay() {
            clearGroup(overlayGroup, true);
            overlayPickables.length = 0;
            overlayGroup.renderOrder = 7;
            if (!model || !idx) return;

            const dark = isDarkTheme();
            const enc = M.COMPARISON_ENCODING;
            const colorRunA = dark ? enc.runA.colorDark : enc.runA.colorLight;
            const colorRunB = dark ? enc.runB.colorDark : enc.runB.colorLight;
            const colorShared = dark ? enc.shared.colorDark : enc.shared.colorLight;
            const colorDiv = dark ? enc.divergence.colorDark : enc.divergence.colorLight;
            const colorWait = dark ? '#f5b856' : '#c27b14';
            const colorErr = dark ? '#ff4d6d' : '#c4183c';

            /**
             * @param {any} pulse
             * @param {'single'|'A'|'B'} lane
             */
            function addPulseVisual(pulse, lane) {
                const dstPt = M.resolveTargetPoint(pulse.target, model, layout, idx);
                if (!dstPt) return;
                const srcPt = M.resolveTargetPoint(pulse.sourceTarget, model, layout, idx) || dstPt;
                const colorHex = lane === 'B' ? colorRunB : colorRunA;
                const isDashed = lane === 'B';
                const curve = buildOrganicCurve(THREE, srcPt.position, dstPt.position, pulse.id + ':' + lane, 0.28, false);

                if (isDashed) {
                    const dashed = buildDashedCapillary(THREE, curve, new THREE.Color(colorHex).getHex(), 0.92);
                    overlayGroup.add(dashed);
                } else {
                    const strandGeom = new THREE.TubeGeometry(curve, 18, pulse.kind === 'message' ? 0.08 : 0.065, 6, false);
                    const strandMat = new THREE.MeshBasicMaterial({
                        color: colorHex,
                        transparent: true,
                        opacity: 0.78
                    });
                    overlayGroup.add(new THREE.Mesh(strandGeom, strandMat));
                }

                const tPos = curve.getPoint(Math.max(0, Math.min(1, pulse.progress || 0)));
                const geom = lane === 'B' ? sharedDiamondGeom : sharedSphereGeom;
                const mat = new THREE.MeshBasicMaterial({ color: colorHex });
                const vesicle = new THREE.Mesh(geom, mat);
                vesicle.position.copy(tPos);
                vesicle.scale.setScalar(pulse.isRetry ? 1.35 : 1.05);
                vesicle.userData = { hitKind: 'span', id: pulse.spanKey, side: lane, item: pulse };
                overlayGroup.add(vesicle);
                overlayPickables.push(vesicle);

                if (pulse.isRetry) {
                    for (let rIdx = 0; rIdx < 2; rIdx++) {
                        const ringPhase = ((pulse.progress || 0) + rIdx * 0.45) % 1;
                        const rippleMat = new THREE.MeshBasicMaterial({
                            color: colorHex,
                            transparent: true,
                            opacity: Math.max(0.12, (1 - ringPhase) * 0.85),
                            side: THREE.DoubleSide
                        });
                        const ripple = new THREE.Mesh(sharedRippleGeom, rippleMat);
                        ripple.position.set(dstPt.position.x, dstPt.position.y, dstPt.position.z);
                        ripple.scale.setScalar(Math.max(0.6, dstPt.radius * (1.05 + ringPhase * 1.45)));
                        ripple.rotation.x = Math.PI * 0.5 + rIdx * 0.55;
                        overlayGroup.add(ripple);
                    }
                }
            }

            /**
             * @param {any} waitEntry
             * @param {'single'|'A'|'B'} lane
             */
            function addWaitStasis(waitEntry, lane) {
                const pt = M.resolveTargetPoint(waitEntry.target, model, layout, idx);
                if (!pt) return;
                const mat = new THREE.MeshBasicMaterial({
                    color: colorWait,
                    transparent: true,
                    opacity: 0.52,
                    side: THREE.DoubleSide
                });
                const ring = new THREE.Mesh(sharedStasisGeom, mat);
                ring.position.set(pt.position.x, pt.position.y, pt.position.z);
                ring.scale.setScalar(Math.max(0.75, pt.radius * 1.55));
                ring.rotation.x = Math.PI * 0.5;
                ring.userData = { hitKind: 'span', id: waitEntry.spanKey, side: lane, item: waitEntry.span };
                overlayGroup.add(ring);
                overlayPickables.push(ring);
            }

            /**
             * @param {any[]} events
             * @param {'single'|'A'|'B'} lane
             */
            function addMessageIndicators(events, lane) {
                (events || []).forEach(function (ev) {
                    if (!ev.active || !ev.target || !ev.target.mapped) return;
                    const pt = M.resolveTargetPoint(ev.target, model, layout, idx);
                    if (!pt) return;
                    const isSend = ev.kind === 'messageSend';
                    const col = isSend ? (lane === 'B' ? colorRunB : '#59f2ff') : '#8df7a6';
                    const mat = new THREE.MeshBasicMaterial({
                        color: col,
                        transparent: true,
                        opacity: 0.85
                    });
                    const marker = new THREE.Mesh(isSend ? sharedDiamondGeom : sharedRippleGeom, mat);
                    marker.position.set(
                        pt.position.x + (isSend ? 0.35 : -0.35),
                        pt.position.y + (isSend ? 0.55 : -0.45),
                        pt.position.z
                    );
                    marker.scale.setScalar(isSend ? 0.72 : 0.62);
                    marker.userData = { hitKind: 'span', id: ev.id, side: lane, item: ev };
                    overlayGroup.add(marker);
                    overlayPickables.push(marker);
                });
            }

            /**
             * @param {any[]} errors
             * @param {'single'|'A'|'B'} lane
             */
            function addErrorSpores(errors, lane) {
                (errors || []).forEach(function (err, errIdx) {
                    if (!err.mapped || !err.target) return;
                    const pt = M.resolveTargetPoint(err.target, model, layout, idx);
                    if (!pt) return;
                    const sporeMat = new THREE.MeshPhongMaterial({
                        color: colorErr,
                        emissive: 0x8f0d2b,
                        shininess: 35,
                        transparent: true,
                        opacity: 0.96
                    });
                    const spore = new THREE.Mesh(sharedErrorGeom, sporeMat);
                    const off = lane === 'B' ? 0.45 : (lane === 'A' ? -0.45 : 0);
                    spore.position.set(
                        pt.position.x + off,
                        pt.position.y + Math.max(0.45, pt.radius * 0.72) + (errIdx % 3) * 0.22,
                        pt.position.z + 0.25
                    );
                    spore.scale.setScalar(Math.max(0.28, Math.min(0.62, pt.radius * 0.38)));
                    spore.userData = { hitKind: 'error', id: err.spanKey, side: lane, item: err };
                    overlayGroup.add(spore);
                    overlayPickables.push(spore);
                });
            }

            if (comparisonState) {
                (comparisonState.runA.activePulses || []).forEach(function (p) { addPulseVisual(p, 'A'); });
                (comparisonState.runB.activePulses || []).forEach(function (p) { addPulseVisual(p, 'B'); });
                (comparisonState.runA.activeWaitingSpans || []).forEach(function (w) { addWaitStasis(w, 'A'); });
                (comparisonState.runB.activeWaitingSpans || []).forEach(function (w) { addWaitStasis(w, 'B'); });
                addMessageIndicators(comparisonState.runA.messageEvents, 'A');
                addMessageIndicators(comparisonState.runB.messageEvents, 'B');
                addErrorSpores(comparisonState.runA.errorMarkers, 'A');
                addErrorSpores(comparisonState.runB.errorMarkers, 'B');

                (comparisonState.sharedActive || []).forEach(function (pair) {
                    const pt = M.resolveTargetPoint({
                        moduleId: pair.targetModuleId,
                        fileId: pair.targetFileId,
                        functionId: pair.targetFunctionId
                    }, model, layout, idx);
                    if (!pt) return;
                    const braidMat = new THREE.MeshBasicMaterial({
                        color: colorShared,
                        transparent: true,
                        opacity: pair.bothActiveNow ? 0.85 : 0.45
                    });
                    const braid = new THREE.Mesh(sharedRippleGeom, braidMat);
                    braid.position.set(pt.position.x, pt.position.y, pt.position.z);
                    braid.scale.setScalar(Math.max(0.65, pt.radius * 1.35));
                    overlayGroup.add(braid);
                });

                (comparisonState.divergencesAtOrBefore || []).forEach(function (div, dIdx) {
                    const pt = M.resolveTargetPoint(div.resolution, model, layout, idx);
                    if (!pt) return;
                    const beaconMat = new THREE.MeshBasicMaterial({
                        color: colorDiv,
                        transparent: true,
                        opacity: 0.92
                    });
                    const beacon = new THREE.Mesh(sharedBeaconGeom, beaconMat);
                    beacon.position.set(pt.position.x, pt.position.y + Math.max(1.1, pt.radius * 1.15) + (dIdx % 2) * 0.3, pt.position.z);
                    beacon.rotation.x = Math.PI;
                    beacon.userData = { hitKind: 'divergence', id: div.id, item: div };
                    overlayGroup.add(beacon);
                    overlayPickables.push(beacon);

                    const halo = new THREE.Mesh(sharedRippleGeom, new THREE.MeshBasicMaterial({
                        color: colorDiv, transparent: true, opacity: 0.72
                    }));
                    halo.position.set(pt.position.x, pt.position.y, pt.position.z);
                    halo.scale.setScalar(Math.max(0.8, pt.radius * 1.5));
                    halo.rotation.x = Math.PI * 0.5;
                    overlayGroup.add(halo);
                });
            } else if (playbackState) {
                (playbackState.activePulses || []).forEach(function (p) { addPulseVisual(p, 'single'); });
                (playbackState.activeWaitingSpans || []).forEach(function (w) { addWaitStasis(w, 'single'); });
                addMessageIndicators(playbackState.messageEvents, 'single');
                addErrorSpores(playbackState.errorMarkers, 'single');
            }
        }

        /**
         * Sync organ membrane shader uniforms (selection transparency, hover, Atlas Layer ghosting,
         * vital-flow excitation, OTLP playback excitation, stasis) and gentle external world node pulse.
         * @param {number} elapsedSec
         * @param {number} dtSec
         * @param {any} vital
         */
        function updateOrganShaders(elapsedSec, dtSec, vital) {
            const reduced = prefersReducedMotion();
            const selModId = getSelectedModuleId();
            const hasPlayback = Boolean(playbackState || comparisonState);
            const lerpRate = Math.min(1, dtSec * 8);
            const dark = isDarkTheme();

            if (dermisMat) {
                dermisMat.uniforms.uTime.value = reduced ? 0 : elapsedSec;
                dermisMat.uniforms.uBreath.value = reduced ? 0 : 1.0;
            }

            // Gently rotate & pulse external environment world nodes
            exchangeObjects.forEach(function (entry, exId) {
                const exExcite = vital && vital.activeExchangeExcitation ? (vital.activeExchangeExcitation[exId] || 0) : 0;
                const isSelEx = selection && selection.kind === 'externalExchange' && selection.id === exId;
                const isHovEx = hoveredHitKey === ('externalExchange:' + exId);
                if (!reduced) {
                    entry.nodeMesh.rotation.y = elapsedSec * 0.55;
                    entry.ringMesh.rotation.z = elapsedSec * (entry.exchange.direction === 'inbound' ? 0.9 : -0.75);
                }
                const pulseScale = 1 + exExcite * 0.24 + (isSelEx ? 0.18 : 0) + (isHovEx ? 0.10 : 0);
                entry.nodeMesh.scale.setScalar(pulseScale);
                entry.ringMesh.scale.setScalar(1 + exExcite * 0.28 + (isSelEx ? 0.14 : 0));
            });

            // Subtle security shield pulse (exposed gates gently throb so gaps stand out immediately; no attack animations!)
            if (securityGroup.visible && !reduced) {
                securityGateObjects.forEach(function (entry, exId) {
                    const isSelGate = selection && selection.kind === 'securityBoundary' && selection.id === exId;
                    const pulse = entry.status === 'exposed'
                        ? (1.06 + 0.14 * Math.sin(elapsedSec * 4.2))
                        : (isSelGate ? 1.18 : 1.0);
                    entry.ringMesh.scale.setScalar(pulse);
                    entry.coreMesh.scale.setScalar(pulse);
                });
                securityHaloMeshes.forEach(function (halo) {
                    halo.rotation.y = elapsedSec * 0.16;
                });
            }

            const singleFlowActive = Boolean(vital && (vital.mode === 'singleFlow' || vital.mode === 'stimulated'));
            const activeInside = isInsideModeActive();
            const isPeel = shellMode === 'peel';
            const selVesselForDim = (selection && selection.kind === 'vessel') ? vesselObjects.get(selection.id) : null;
            const isSelBackbone = Boolean(selection && selection.kind === 'backbone');

            organMeshes.forEach(function (entry, modId) {
                const u = entry.mat.uniforms;
                u.uTime.value = reduced ? 0 : elapsedSec;
                u.uBreath.value = reduced ? 0 : 1;

                const isSoloOutline = activeInside && showSoloShell && modId === insideModuleId;
                const isChannelEnd = Boolean(selVesselForDim &&
                    (selVesselForDim.vessel.sourceModuleId === modId || selVesselForDim.vessel.targetModuleId === modId));
                const isBackboneMember = isSelBackbone && entry.system === 'skeletal';
                const targetSel = isSoloOutline ? 1 : (selModId === modId ? 1 : (isPeel && !selModId ? 0.88 : 0));
                const targetHover = hoveredHitKey === ('module:' + modId) ? 1 : 0;
                u.uSelected.value += (targetSel - u.uSelected.value) * lerpRate;
                u.uHovered.value += (targetHover - u.uHovered.value) * lerpRate;

                // Atlas Layer + Revision Diff ghosting (60 FPS smooth transition!)
                const mDiff = revisionDiff ? revisionDiffIdx.byModuleId.get(modId) : null;
                const diffStatus = mDiff ? mDiff.status : null;
                const emph = layerVisibility.moduleEmphasis[modId] !== undefined ? layerVisibility.moduleEmphasis[modId] : 1.0;
                const targetGhost = (isSoloOutline || selModId === modId || isChannelEnd || isBackboneMember)
                    ? 0
                    : (revisionDiff && diffStatus === 'unchanged'
                        ? 0.86
                        : (emph < 0.2 ? 0.88 : (emph < 0.8 ? 0.32 : 0)));
                u.uGhost.value += (targetGhost - u.uGhost.value) * lerpRate;

                let excite = 0;
                let wait = 0;
                let exciteCol = dark ? '#56fff0' : '#0b9b8a';
                if (revisionDiff && (diffStatus === 'added' || diffStatus === 'modified')) {
                    excite = diffStatus === 'added' ? 0.86 : 0.72;
                    const dm = M.DIFF_STATUS_META[diffStatus];
                    exciteCol = dark ? dm.colorDark : dm.colorLight;
                } else if (comparisonState) {
                    const hA = comparisonState.runA.targetHighlights['module:' + modId];
                    const hB = comparisonState.runB.targetHighlights['module:' + modId];
                    const exA = hA ? hA.excite : 0;
                    const exB = hB ? hB.excite : 0;
                    excite = Math.max(exA, exB);
                    wait = Math.max(hA ? hA.wait : 0, hB ? hB.wait : 0);
                    if (exA > 0 && exB > 0) exciteCol = dark ? '#9cf6cc' : '#1f7a6d';
                    else if (exB > exA) exciteCol = dark ? '#ff9d47' : '#c9560a';
                    else exciteCol = dark ? '#38e8d5' : '#0b8f82';
                } else if (playbackState) {
                    const h = playbackState.targetHighlights['module:' + modId];
                    if (h) {
                        excite = h.excite || 0;
                        wait = h.wait || 0;
                    }
                } else if (vital && vital.activeOrganExcitation) {
                    excite = vital.activeOrganExcitation[modId] || 0;
                    exciteCol = entry.basePal ? entry.basePal.rim : (dark ? '#56fff0' : '#0b9b8a');
                }
                if (litState && litState.moduleIds.has(modId)) {
                    excite = Math.max(excite, reduced ? 0.8 : 0.62 + 0.3 * Math.sin(elapsedSec * 5.2));
                    exciteCol = dark ? '#fff3a3' : '#b45309';
                }
                u.uExcite.value += (excite - u.uExcite.value) * Math.min(1, dtSec * 12);
                u.uWait.value += (wait - u.uWait.value) * Math.min(1, dtSec * 10);
                u.uExciteColor.value.set(exciteCol);

                const outsideFlow = singleFlowActive && vital && vital.involvedModuleIds && !vital.involvedModuleIds.has(modId);
                const shouldDim = !litState && !isSoloOutline && !isChannelEnd && !isBackboneMember && (
                    Boolean(selVesselForDim) ||
                    isSelBackbone ||
                    (revisionDiff && diffStatus === 'unchanged' && selModId !== modId) ||
                    (selModId && selModId !== modId) ||
                    (hasPlayback && excite < 0.05 && wait < 0.05) ||
                    (outsideFlow && !selModId)
                );
                const targetDim = shouldDim ? 0.54 : 0;
                u.uDim.value += (targetDim - u.uDim.value) * lerpRate;
            });

            // Subtle excitation & hover tinting on visible instanced file cells and function organelles
            if (activeFileList.length > 0 && fileInstanced.instanceColor) {
                for (let i = 0; i < activeFileList.length; i++) {
                    const file = activeFileList[i];
                    const isSelFile = selection && selection.kind === 'file' && selection.id === file.id;
                    const isHovFile = hoveredHitKey === ('file:' + file.id);
                    const hSingle = playbackState && playbackState.targetHighlights['file:' + file.id];
                    const hA = comparisonState && comparisonState.runA.targetHighlights['file:' + file.id];
                    const hB = comparisonState && comparisonState.runB.targetHighlights['file:' + file.id];
                    if (isSelFile) {
                        tmpColor.set('#ffffff');
                    } else if (litState && litState.fileIds.has(file.id)) {
                        tmpColor.set(dark ? '#fff3a3' : '#b45309');
                    } else if (isHovFile) {
                        tmpColor.set(dark ? '#d6fff8' : '#065f5b');
                    } else if (revisionDiff) {
                        const fDiff = revisionDiffIdx.byFileId.get(file.id) || revisionDiffIdx.byFilePath.get(file.filePath);
                        if (fDiff && (fDiff.status === 'added' || fDiff.status === 'modified')) {
                            const dm = M.DIFF_STATUS_META[fDiff.status];
                            tmpColor.set(dark ? dm.colorDark : dm.colorLight);
                        } else {
                            tmpColor.set(dark ? '#5a6c7d' : '#8a99a8');
                        }
                    } else if (hA && hA.excite > 0.1 && hB && hB.excite > 0.1) {
                        tmpColor.set(dark ? '#9cf6cc' : '#1f7a6d');
                    } else if (hB && hB.excite > 0.1) {
                        tmpColor.set(dark ? '#ff9d47' : '#c9560a');
                    } else if ((hA && hA.excite > 0.1) || (hSingle && hSingle.excite > 0.1)) {
                        tmpColor.set(dark ? '#4ef7e2' : '#0b8f82');
                    } else if ((hSingle && hSingle.wait > 0.1) || (hA && hA.wait > 0.1) || (hB && hB.wait > 0.1)) {
                        tmpColor.set(dark ? '#f5b856' : '#c27b14');
                    } else {
                        tmpColor.set(M.languagePalette(file.language, dark).membrane);
                    }
                    fileInstanced.setColorAt(i, tmpColor);
                }
                fileInstanced.instanceColor.needsUpdate = true;
            }

            if (activeFnList.length > 0 && fnInstanced.instanceColor) {
                for (let j = 0; j < activeFnList.length; j++) {
                    const fn = activeFnList[j];
                    const isSelFn = selection && selection.kind === 'function' && selection.id === fn.id;
                    const isHovFn = hoveredHitKey === ('function:' + fn.id);
                    const hS = playbackState && playbackState.targetHighlights['function:' + fn.id];
                    const hA = comparisonState && comparisonState.runA.targetHighlights['function:' + fn.id];
                    const hB = comparisonState && comparisonState.runB.targetHighlights['function:' + fn.id];
                    if (isSelFn || (activeInside && drillLevel === 'function' && fn.id === insideFunctionId)) {
                        tmpColor.set('#ffffff');
                    } else if (litState && litState.functionIds.has(fn.id)) {
                        tmpColor.set(dark ? '#fff3a3' : '#b45309');
                    } else if (isHovFn) {
                        tmpColor.set(dark ? '#d6fff8' : '#065f5b');
                    } else if (revisionDiff) {
                        const fnDiff = revisionDiffIdx.byFunctionId.get(fn.id);
                        if (fnDiff && (fnDiff.status === 'added' || fnDiff.status === 'modified')) {
                            const dmF = M.DIFF_STATUS_META[fnDiff.status];
                            tmpColor.set(dark ? dmF.colorDark : dmF.colorLight);
                        } else {
                            tmpColor.set(dark ? '#607385' : '#8a99a8');
                        }
                    } else if (hA && hA.excite > 0.1 && hB && hB.excite > 0.1) {
                        tmpColor.set(dark ? '#9cf6cc' : '#1f7a6d');
                    } else if (hB && hB.excite > 0.1) {
                        tmpColor.set(dark ? '#ff9d47' : '#c9560a');
                    } else if ((hA && hA.excite > 0.1) || (hS && hS.excite > 0.1)) {
                        tmpColor.set(dark ? '#5efce8' : '#0a8f82');
                    } else if ((hS && hS.wait > 0.1) || (hA && hA.wait > 0.1) || (hB && hB.wait > 0.1)) {
                        tmpColor.set(dark ? '#f5b856' : '#c27b14');
                    } else {
                        tmpColor.set(fn.isEntryPoint ? '#78ffea' : M.languagePalette(fn.language, dark).rim);
                    }
                    fnInstanced.setColorAt(j, tmpColor);
                }
                fnInstanced.instanceColor.needsUpdate = true;
            }
        }

        /**
         * Project 3D organ, selected cell, and external exchange badges onto the 2D HTML overlay layer.
         */
        /** @param {boolean=} inFrameLoop the call of the frame loop, which may reuse the panels it read a moment ago */
        function updateProjectedLabels(inFrameLoop) {
            const screenPoint = pos => {
                tmpVec.set(pos.x, pos.y, pos.z).project(camera);
                if (tmpVec.z < -1 || tmpVec.z > 1) return null;
                return { x: (tmpVec.x + 1) * host.clientWidth / 2, y: (1 - tmpVec.y) * host.clientHeight / 2 };
            };
            routeLayer.project(selection, layout, screenPoint);
            placer.begin(!inFrameLoop);
            // Bodies first: an organ with its ring and an outside node are never written over.
            regionHulls.forEach(function (hull) {
                hull.disc = null;
                if (!hull.mix || !hull.mesh.visible) return;
                const c = hull.mesh.position;
                hull.disc = screenDisc(c, hull.reach);
                if (hull.disc && hull.mesh.material.opacity >= 0.99) placer.body(hull.disc.x, hull.disc.y, hull.disc.r);
            });
            exchangeObjects.forEach(function (entry) {
                if (!externalGroup.visible || (entry.nodeMesh && !entry.nodeMesh.visible)) return;
                const d = screenDisc(entry.pos, 1.5);
                if (d) placer.body(d.x, d.y, d.r);
            });
            placeSceneLabels();
            systems.project(layout, screenPoint, {
                placer: placer,
                center: bodyCenter ? screenPoint(bodyCenter) : null,
                outside: function (/** @type {string} */ id) {
                    const entry = exchangeObjects.get(id);
                    if (!entry || !externalGroup.visible || (entry.nodeMesh && !entry.nodeMesh.visible)) return null;
                    return screenPoint(entry.pos);
                },
                organDisc: function (/** @type {string} */ moduleId) {
                    const hull = regionHulls.find(function (h) { return h.disc && h.region.moduleIds.indexOf(moduleId) >= 0; });
                    return hull ? hull.disc : null;
                },
                lit: routeLit
            });
        }

        /**
         * A sphere of the world as a disc of the screen, or null when it is behind the camera.
         * @param {{ x: number, y: number, z: number }} pos
         * @param {number} worldRadius
         */
        function screenDisc(pos, worldRadius) {
            tmpVec.set(pos.x, pos.y, pos.z).project(camera);
            if (tmpVec.z < -1 || tmpVec.z > 1) return null;
            const dx = pos.x - camera.position.x, dy = pos.y - camera.position.y, dz = pos.z - camera.position.z;
            const h = host.clientHeight || 1;
            const px = (h * 0.5) / Math.tan((camera.fov * Math.PI) / 360) / Math.max(0.001, Math.sqrt(dx * dx + dy * dy + dz * dz));
            return { x: (tmpVec.x + 1) * host.clientWidth / 2, y: (1 - tmpVec.y) * h / 2, r: worldRadius * px };
        }

        /** Whether a route ends at something that is selected or under the pointer. */
        function routeLit(/** @type {any} */ bundle) {
            const keys = [hoveredHitKey, selection ? selection.kind + ':' + selection.id : ''];
            return keys.some(function (key) {
                if (!key) return false;
                if (bundle.exchangeId && key === 'externalExchange:' + bundle.exchangeId) return true;
                if (key === 'module:' + bundle.from || key === 'module:' + bundle.to) return true;
                if (key.indexOf('organ:') !== 0) return false;
                const hull = regionHulls.find(function (h) { return h.region.id === key.slice(6); });
                return Boolean(hull && (hull.region.moduleIds.indexOf(bundle.from) >= 0 || hull.region.moduleIds.indexOf(bundle.to) >= 0));
            });
        }

        /** Place the labels of the scene itself; `updateProjectedLabels` has started the frame of the placer. */
        function placeSceneLabels() {
            const hasSecurityBadges = Boolean(securityGroup.visible && securityGateObjects.size);
            const hasDiffBadges = Boolean(revisionDiff);
            if ((!labelsVisible && !activeChannelFloatingLabels.length && !hasSecurityBadges && !hasDiffBadges) || !model || !(model.modules || []).length) {
                labelLayer.hidden = true;
                return;
            }
            labelLayer.hidden = false;
            const w = host.clientWidth || 1;
            const h = host.clientHeight || 1;
            const selModId = getSelectedModuleId();
            const selExId = selection && selection.kind === 'externalExchange' ? selection.id : null;
            const dark = isDarkTheme();
            let used = 0;

            /**
             * @param {string} text
             * @param {{ x: number, y: number, z: number }} pos
             * @param {string} extraClass
             * @param {string=} borderColor
             * @param {{ declutter?: boolean, sub?: string, tall?: boolean, organId?: string, title?: string,
             *     around?: number, short?: string, onBody?: boolean }=} opts `onBody`: the label stands on its own body, so
             *     bodies do not stop it; `around`: the label stands outside a body of this radius on
             *     screen, below it, else above, right or left; `short`: the text to fall back to when the full label
             *     has no place.
             * @returns {boolean} whether the label was placed
             */
            function placeLabel(text, pos, extraClass, borderColor, opts) {
                tmpVec.set(pos.x, pos.y, pos.z);
                tmpVec.project(camera);
                if (tmpVec.z < -1 || tmpVec.z > 1) return false;
                const sx = (tmpVec.x * 0.5 + 0.5) * w;
                const sy = (-tmpVec.y * 0.5 + 0.5) * h;
                if (sx < -80 || sx > w + 80 || sy < -30 || sy > h + 30) return false;

                const must = !(opts && opts.declutter);
                const around = opts && opts.around;
                const cls = 'organism-label' + (extraClass ? ' ' + extraClass : '');
                let chip = labelPool[used];
                if (!chip) {
                    chip = document.createElement('span');
                    labelPool.push(chip);
                    labelLayer.appendChild(chip);
                }
                /** @param {string} line @param {string} sub */
                const dress = function (line, sub) {
                    chip.className = cls;
                    chip.textContent = line;
                    if (sub) chip.dataset.sub = sub; else delete chip.dataset.sub;
                    chip.hidden = false;
                };
                /** @param {string} line @param {string} sub */
                const spots = function (line, sub) {
                    let size = placer.known(cls, line, sub);
                    if (!size) {
                        dress(line, sub);
                        size = placer.measure(chip, cls, line, sub) ||
                            { w: Math.min(300, Math.max(line.length, sub.length) * 8.8 + 22), h: sub ? 35 : 24 };
                    }
                    const halfW = size.w / 2, height = size.h;
                    /** @param {number} x @param {number} bottom */
                    const at = function (x, bottom) { return { l: x - halfW, r: x + halfW, t: bottom - height, b: bottom, line: line, sub: sub }; };
                    if (around === undefined) return [at(sx, sy)];
                    const gap = around + 5;
                    return [at(sx, sy + gap + height), at(sx, sy - gap), at(sx + gap + halfW, sy + height / 2), at(sx - gap - halfW, sy + height / 2)];
                };
                /** @param {any} box */
                const open = function (box) { return opts && opts.onBody ? placer.freeOfLabels(box) : placer.free(box); };
                let options = spots(text, (opts && opts.sub) || '');
                if (opts && opts.short !== undefined) options = options.concat(spots(opts.short, ''));
                /** @type {any} */ let rect = null;
                for (let oi = 0; oi < options.length && !rect; oi++) if (open(options[oi])) rect = options[oi];
                if (!rect && must) {
                    const moved = placer.forced(options[0]);
                    if (moved) rect = Object.assign({}, options[0], moved);
                }
                if (!rect) {
                    chip.hidden = true;
                    return false;
                }
                placer.take(rect);
                dress(rect.line, rect.sub);
                if (opts && opts.organId) chip.dataset.organId = opts.organId; else delete chip.dataset.organId;
                chip.title = (opts && opts.title) || '';
                chip.style.borderColor = borderColor || '';
                chip.style.transform = 'translate3d(' + Math.round((rect.l + rect.r) / 2) + 'px,' + Math.round(rect.b) + 'px,0) translate(-50%,-100%)';
                chip.hidden = false;
                used += 1;
                return true;
            }

            /** How many pixels one world unit covers at a point, to judge what is large enough to name. */
            const pxScale = (h * 0.5) / Math.tan((camera.fov * Math.PI) / 360);
            /** @param {{ x: number, y: number, z: number }} pos */
            function pxPerUnitAt(pos) {
                const dx = pos.x - camera.position.x, dy = pos.y - camera.position.y, dz = pos.z - camera.position.z;
                return pxScale / Math.max(0.001, Math.sqrt(dx * dx + dy * dy + dz * dz));
            }

            // In Inside mode, project inner files/functions, red removed ghosts, AND Shell Outline Interface Port badges (DEC-021)!
            if (isInsideModeActive()) {
                const selIfId = selection && selection.kind === 'shellInterface' ? selection.id : null;
                if (showSoloShell && insideInterfaceObjects.size) {
                    insideInterfaceObjects.forEach(function (entry, portId) {
                        const secIcon = entry.port.securityStatus === 'exposed' ? '⚠ ' : (entry.port.securityStatus === 'protected' ? '🛡 ' : '');
                        placeLabel(
                            secIcon + entry.port.title,
                            { x: entry.pos.x, y: entry.pos.y + 0.72, z: entry.pos.z },
                            'is-shell-iface' + (selIfId === portId ? ' is-selected' : ''),
                            entry.port.color
                        );
                    });
                }

                if (drillLevel === 'module' && insideModuleId) {
                    const modEntry = organMeshes.get(insideModuleId);
                    const modCenter = modEntry ? modEntry.tf.position : null;
                    const selFileId = selection && selection.kind === 'file' ? selection.id : (selection && selection.kind === 'function' && selection.item ? selection.item.fileId : null);
                    const selFnId = selection && selection.kind === 'function' ? selection.id : null;

                    activeFileList.slice(0, 48).forEach(function (file) {
                        const tf = moduleInteriorFileTransforms.get(file.id) || M.expandInteriorTransform(M.resolveNodeTransform(file, 'file', model, layout, idx), modCenter, 1.40, 1.32);
                        const isSelF = selFileId === file.id;
                        const fDiff = revisionDiff ? (revisionDiffIdx.byFileId.get(file.id) || revisionDiffIdx.byFilePath.get(file.filePath)) : null;
                        if (fDiff && (fDiff.status === 'added' || fDiff.status === 'modified')) {
                            const dm = M.DIFF_STATUS_META[fDiff.status];
                            const col = dark ? dm.colorDark : dm.colorLight;
                            const lbl = (fDiff.status === 'added' ? '+ ' : '~ ') + file.name +
                                (fDiff.locDelta ? (' (' + (fDiff.locDelta > 0 ? '+' : '') + fDiff.locDelta + 'L)') : '');
                            placeLabel(lbl, { x: tf.position.x, y: tf.position.y + tf.radius * 1.18, z: tf.position.z },
                                'is-cell is-diff-' + fDiff.status + (isSelF ? ' is-selected' : ''), col);
                        } else {
                            const lp = M.languagePalette(file.language, dark);
                            placeLabel(
                                file.name,
                                { x: tf.position.x, y: tf.position.y + tf.radius * 1.18, z: tf.position.z },
                                'is-cell' + (isSelF ? ' is-selected' : ''),
                                isSelF ? '' : lp.membrane
                            );
                        }
                    });

                    if (selFileId) {
                        const parentFileTf = moduleInteriorFileTransforms.get(selFileId);
                        const fileFns = (idx.functionsByFile.get(selFileId) || []).slice(0, 12);
                        fileFns.forEach(function (fn, fni) {
                            let tfFn;
                            if (parentFileTf) {
                                const cnt = Math.max(1, fileFns.length);
                                const phi = Math.acos(1 - (2 * (fni + 0.5)) / cnt);
                                const th = Math.PI * (1 + Math.sqrt(5)) * fni;
                                const rr = parentFileTf.radius * 0.42;
                                tfFn = {
                                    position: {
                                        x: parentFileTf.position.x + Math.sin(phi) * Math.cos(th) * rr,
                                        y: parentFileTf.position.y + Math.cos(phi) * rr,
                                        z: parentFileTf.position.z + Math.sin(phi) * Math.sin(th) * rr
                                    },
                                    radius: Math.max(0.14, parentFileTf.radius * 0.25)
                                };
                            } else {
                                const rawFn = M.resolveNodeTransform(fn, 'function', model, layout, idx);
                                tfFn = M.expandInteriorTransform(rawFn, modCenter, 1.40, 1.38);
                            }
                            const isSelFn = selFnId === fn.id;
                            placeLabel(
                                (fn.isEntryPoint ? '◎ ' : 'ƒ ') + fn.name,
                                { x: tfFn.position.x, y: tfFn.position.y + tfFn.radius * 1.35, z: tfFn.position.z },
                                'is-fn' + (isSelFn ? ' is-selected' : '')
                            );
                        });
                    }
                } else if ((drillLevel === 'file' || drillLevel === 'function') && insideFileId) {
                    const selFnId = selection && selection.kind === 'function' ? selection.id : insideFunctionId;
                    activeFnList.slice(0, 48).forEach(function (fn) {
                        const tfFn = fileInteriorFnTransforms.get(fn.id);
                        if (!tfFn) return;
                        const isSelFn = selFnId === fn.id;
                        const fnDiff = revisionDiff ? revisionDiffIdx.byFunctionId.get(fn.id) : null;
                        if (fnDiff && (fnDiff.status === 'added' || fnDiff.status === 'modified')) {
                            const dm = M.DIFF_STATUS_META[fnDiff.status];
                            const col = dark ? dm.colorDark : dm.colorLight;
                            placeLabel(
                                (fnDiff.status === 'added' ? '+ ƒ ' : '~ ƒ ') + (fn.qualifiedName || fn.name),
                                { x: tfFn.position.x, y: tfFn.position.y + tfFn.radius * 1.35, z: tfFn.position.z },
                                'is-fn is-diff-' + fnDiff.status + (isSelFn ? ' is-selected' : ''),
                                col
                            );
                        } else {
                            placeLabel(
                                (fn.isEntryPoint ? '◎ ' : 'ƒ ') + (fn.qualifiedName || fn.name),
                                { x: tfFn.position.x, y: tfFn.position.y + tfFn.radius * 1.35, z: tfFn.position.z },
                                'is-fn' + (isSelFn ? ' is-selected' : '')
                            );
                        }
                    });
                }

                // Red labels for removed files/functions inside Inside mode
                if (insideDiffGhostEntries.length) {
                    const remCol = dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight;
                    insideDiffGhostEntries.forEach(function (g) {
                        placeLabel(g.label, { x: g.pos.x, y: g.pos.y + g.radius * 1.25, z: g.pos.z }, 'is-diff-removed', remCol);
                    });
                }

                for (let ii = used; ii < labelPool.length; ii++) {
                    labelPool[ii].hidden = true;
                }
                return;
            }

            if (labelsVisible) {
                const organsMap = (model.anatomy && model.anatomy.organs) || {};
                /** @type {Map<string, string>} */ const organNameOf = new Map();
                const regions = (model.anatomy && model.anatomy.regions) || [];
                regions.forEach(function (/** @type {any} */ region) {
                    if (region.kind !== 'organ') return;
                    region.moduleIds.forEach(function (/** @type {string} */ id) { organNameOf.set(id, region.name); });
                });
                // 0. Organ and cluster names come first: they are what the Shell view is read by.
                if (regionsVisible && !isInsideModeActive()) {
                    const layers = M.normalizeLayerFilter(activeLayer);
                    const pickedLayer = !layers.isAll && layers.enabledList.length === 1 ? layers.enabledList[0] : '';
                    // The largest organ is named first, so it has the first choice of a place.
                    regions.slice().sort(function (/** @type {any} */ p, /** @type {any} */ q) {
                        return (Number(q.radius) || 0) - (Number(p.radius) || 0);
                    }).forEach(function (/** @type {any} */ region) {
                        const members = (region.moduleIds || []).filter(function (/** @type {string} */ id) {
                            const e = organMeshes.get(id);
                            return Boolean(e && e.mesh.visible);
                        });
                        const organ = region.kind === 'organ';
                        if (organ && !showOrganShells() && !showFocusedOutlines()) return;
                        if (!members.length) return;
                        const c = region.center || { x: 0, y: 0, z: 0 };
                        const r = Number(region.radius) || 0;
                        const px = r * pxPerUnitAt(c);
                        const selected = selection && selection.kind === 'organ' && selection.id === region.id;
                        if (!organ && (px < 22 || px > Math.min(w, h) * 0.75)) return;
                        if (!organ) {
                            placeLabel(
                                region.name + ' · ' + members.length,
                                { x: c.x, y: c.y + r * (region.isRing ? 1.6 : 1.02), z: c.z },
                                'is-region is-region-' + region.kind,
                                dark ? region.colorDark : region.colorLight,
                                { declutter: true, tall: true }
                            );
                            return;
                        }
                        // An organ reads as its name, then what it is for and how large it is. Whether its boundary
                        // was inferred or defined by the project is in the tooltip.
                        const mix = M.organComposition(region, model.anatomy);
                        const lead = M.systemPalette(mix.dominant, dark);
                        const total = region.moduleIds.length;
                        const hull = regionHulls.find(function (h) { return h.region === region; });
                        const shell = hull && hull.disc && showOrganShells();
                        // With one system picked the organ says how much of it is that system.
                        const pickedPart = pickedLayer ? mix.systems.find(function (/** @type {any} */ part) {
                            return M.normalizeLayerId(part.system) === pickedLayer;
                        }) : null;
                        const subline = pickedPart
                            ? M.systemPalette(pickedPart.system, dark).label + ' · ' + pickedPart.count + ' of ' + total + (total === 1 ? ' module' : ' modules')
                            : pickedLayer ? '' : lead.label + ' · ' + (focusSet ? members.length + ' of ' : '') + total + (total === 1 ? ' module' : ' modules');
                        const chipClass = 'is-region is-region-organ' + (selected ? ' is-selected' : '');
                        // Outside the organ where there is room; in a crowd the name stands on the organ itself.
                        if (shell && !selected && placeLabel(region.name, c, chipClass, lead.membrane, {
                            declutter: true, tall: true, organId: region.id, title: region.origin + ' boundary',
                            around: hull.disc.r, short: region.name, sub: subline
                        })) return;
                        if (shell && !selected) {
                            placeLabel(region.name, c, chipClass, lead.membrane, {
                                declutter: true, tall: true, organId: region.id, title: region.origin + ' boundary',
                                onBody: true, short: region.name, sub: subline
                            });
                            return;
                        }
                        placeLabel(
                            region.name,
                            shell ? c : { x: c.x, y: c.y + r * 0.72, z: c.z },
                            'is-region is-region-organ' + (selected ? ' is-selected' : ''),
                            lead.membrane,
                            {
                                // An organ in focus is always named: it steps aside rather than go unnamed.
                                declutter: !selected && !showFocusedOutlines(), tall: true, organId: region.id,
                                title: region.origin + ' boundary',
                                around: shell ? hull.disc.r : undefined, short: shell ? region.name : undefined,
                                sub: subline
                            }
                        );
                    });
                }


                // 1. Outside peers: the name and, where there is room, what they exchange.
                exchangeObjects.forEach(function (entry, exId) {
                    if (entry.nodeMesh && !entry.nodeMesh.visible) return;
                    const emph = layerVisibility.exchangeEmphasis[exId] !== undefined ? layerVisibility.exchangeEmphasis[exId] : 1;
                    if (layerVisibility.isFiltered && emph < 0.25 && selExId !== exId) return;
                    const ex = entry.exchange;
                    const ps = M.protocolStyle(entry.protocol, dark);
                    const dirGlyph = ex.direction === 'inbound' ? '↘ ' : (ex.direction === 'outbound' ? '↗ ' : '⇄ ');
                    const fmtPart = ex.dataFormat ? (' · ' + ex.dataFormat) : '';
                    const cls = 'is-external is-' + (ex.direction || 'inbound') + (selExId === exId ? ' is-selected' : '');
                    const disc = screenDisc(entry.pos, 1.5);
                    placeLabel(dirGlyph + ex.peerName + fmtPart, entry.pos, cls, ps.color,
                        // An outside peer is always named: with no room around it, its name steps aside.
                        { around: disc ? disc.r : 0, short: dirGlyph + ex.peerName });
                });

                // 1b. Message bus hubs
                const selBusId = selection && selection.kind === 'messageBus' ? selection.id : null;
                busObjects.forEach(function (entry, busId) {
                    if (!entry.hub.visible) return;
                    const count = (entry.bus.subjects || []).length;
                    placeLabel(
                        '◌ ' + entry.bus.displayName + ' · ' + count + (count === 1 ? ' subject' : ' subjects'),
                        { x: entry.pos.x, y: entry.pos.y + entry.radius * 1.15, z: entry.pos.z },
                        'is-bus' + (selBusId === busId ? ' is-selected' : ''),
                        M.protocolStyle('messageBus', dark).color
                    );
                });

                // 2. Module labels. The largest on screen come first, and a label that would cover another is left
                //    out, so names never pile up; what is selected, lit or marked Active is always named.
                /** @type {Array<{ mod: any, entry: any, px: number, must: boolean, rank: number }>} */
                const candidates = [];
                (model.modules || []).forEach(function (mod) {
                    const entry = organMeshes.get(mod.id);
                    if (!entry || !entry.mesh.visible || isShelled(mod.id)) return;
                    const mDiff = revisionDiff ? revisionDiffIdx.byModuleId.get(mod.id) : null;
                    if (revisionDiff && mDiff && mDiff.status === 'unchanged' && selModId !== mod.id) return;
                    const emph = layerVisibility.moduleEmphasis[mod.id] !== undefined ? layerVisibility.moduleEmphasis[mod.id] : 1;
                    if (layerVisibility.isFiltered && emph < 0.25 && selModId !== mod.id) return;
                    const px = entry.tf.radius * pxPerUnitAt(entry.tf.position);
                    const isLit = Boolean(litState && litState.moduleIds.has(mod.id));
                    const isMarked = activeMarks.has(M.activeKey('module', mod.id));
                    const must = selModId === mod.id || isLit;
                    candidates.push({
                        mod: mod, entry: entry, px: px, must: must,
                        rank: (selModId === mod.id ? 4e6 : 0) + (isLit ? 2e6 : 0) + (isMarked ? 1e6 : 0) + px
                    });
                });
                candidates.sort(function (a, b) { return b.rank - a.rank; });
                const fewVisible = candidates.length <= 40;

                let namedModules = 0;
                for (let ci = 0; ci < candidates.length && namedModules < 120; ci++) {
                    const cand = candidates[ci];
                    const mod = cand.mod;
                    const entry = cand.entry;
                    if (!cand.must && !fewVisible && cand.px < 9) continue;
                    const mDiff = revisionDiff ? revisionDiffIdx.byModuleId.get(mod.id) : null;
                    const star = activeMarks.has(M.activeKey('module', mod.id)) ? '★ ' : '';
                    const p = { x: entry.tf.position.x, y: entry.tf.position.y + entry.tf.radius * 1.12, z: entry.tf.position.z };
                    const organName = organNameOf.get(mod.id) || '';
                    const sysLabel = organsMap[mod.id] ? M.systemPalette(organsMap[mod.id].system, dark).label : '';
                    const sub = (cand.must || cand.px >= 34) ? [organName !== mod.name ? organName : '', sysLabel].filter(Boolean).join(' · ') : '';
                    let placed;
                    if (mDiff && (mDiff.status === 'added' || mDiff.status === 'modified')) {
                        const dm = M.DIFF_STATUS_META[mDiff.status];
                        const col = dark ? dm.colorDark : dm.colorLight;
                        const deltaTxt = mDiff.status === 'added'
                            ? ('+ ' + mod.name)
                            : ('~ ' + mod.name + (mDiff.locDelta ? (' (' + (mDiff.locDelta > 0 ? '+' : '') + mDiff.locDelta + 'L)') : ''));
                        placed = placeLabel(deltaTxt, p, 'is-diff-' + mDiff.status + (selModId === mod.id ? ' is-selected' : ''), col, { declutter: !cand.must });
                    } else {
                        const sysBorder = entry.basePal ? entry.basePal.membrane : '';
                        const cls = (selModId === mod.id ? 'is-selected' : '') + (litState && litState.moduleIds.has(mod.id) ? ' is-lit' : '');
                        placed = placeLabel(star + mod.name, p, cls, selModId === mod.id ? '' : sysBorder, { declutter: !cand.must, sub: sub });
                    }
                    if (placed) namedModules += 1;
                }

                // 2b. The cells a focus set names (search matches, Active files, reached code): named inside their shells.
                if (focusSet && !isInsideModeActive()) {
                    let namedCells = 0;
                    for (let fi = 0; fi < activeFileList.length && namedCells < 60; fi++) {
                        const file = activeFileList[fi];
                        if (!focusSet.fileIds.has(file.id) || file.moduleId === selModId) continue;
                        const tf = M.resolveNodeTransform(file, 'file', model, layout, idx);
                        const isLitFile = Boolean(litState && litState.fileIds.has(file.id));
                        if (!isLitFile && tf.radius * pxPerUnitAt(tf.position) < 3.2) continue;
                        const starF = activeMarks.has(M.activeKey('file', file.id)) ? '★ ' : '';
                        if (placeLabel(starF + file.name, { x: tf.position.x, y: tf.position.y + tf.radius * 1.15, z: tf.position.z },
                            'is-cell' + (isLitFile ? ' is-lit' : ''), '', { declutter: !isLitFile })) namedCells += 1;
                    }
                    let namedFns = 0;
                    for (let fj = 0; fj < activeFnList.length && namedFns < 40; fj++) {
                        const fn = activeFnList[fj];
                        if (!focusSet.functionIds.has(fn.id)) continue;
                        const tfFn = M.resolveNodeTransform(fn, 'function', model, layout, idx);
                        const isLitFn = Boolean(litState && litState.functionIds.has(fn.id));
                        if (!isLitFn && tfFn.radius * pxPerUnitAt(tfFn.position) < 2.2) continue;
                        if (placeLabel('ƒ ' + fn.name, { x: tfFn.position.x, y: tfFn.position.y + tfFn.radius * 1.35, z: tfFn.position.z },
                            'is-fn' + (isLitFn ? ' is-lit' : ''), '', { declutter: !isLitFn })) namedFns += 1;
                    }
                }

                // 3. Selected organ's file cells (only if that organ itself is currently visible)
                const selModEntry = selModId ? organMeshes.get(selModId) : null;
                if (selModId && (!selModEntry || selModEntry.mesh.visible || shellMode === 'peel')) {
                    if (!baseLayerVisibility || !baseLayerVisibility.layerFiltered || baseLayerVisibility.moduleActive[selModId]) {
                        const maxFileLabels = shellMode === 'peel' ? 24 : 16;
                        const files = (idx.filesByModule.get(selModId) || []).slice(0, maxFileLabels);
                        const selFileId = selection && selection.kind === 'file' ? selection.id : null;
                        files.forEach(function (file) {
                            const tf = M.resolveNodeTransform(file, 'file', model, layout, idx);
                            placeLabel(
                                file.name,
                                { x: tf.position.x, y: tf.position.y + tf.radius * 1.15, z: tf.position.z },
                                'is-cell' + (selFileId === file.id ? ' is-selected' : '')
                            );
                        });
                    }
                }
            }

            // 4. Live elements flying along a user-selected channel (DEC-018)
            if (activeChannelFloatingLabels.length) {
                activeChannelFloatingLabels.forEach(function (fl) {
                    placeLabel(
                        fl.text,
                        fl.pos,
                        fl.isMidpoint ? 'is-channel-mid' : 'is-packet',
                        fl.color
                    );
                });
            }

            // 5. Boundary Security Shield status badges when Security layer or security item is active (DEC-019)
            if (securityGroup.visible && securityGateObjects.size) {
                const selGateId = selection && selection.kind === 'securityBoundary' ? selection.id : null;
                securityGateObjects.forEach(function (entry, exId) {
                    if (entry.ringMesh && !entry.ringMesh.visible) return;
                    const meta = M.SECURITY_STATUS_META[entry.status] || M.SECURITY_STATUS_META.partial;
                    const col = dark ? meta.colorDark : meta.colorLight;
                    const nCtrl = (entry.assessment.controlIds || []).length;
                    const text = entry.status === 'exposed'
                        ? (meta.icon + ' Exposed · No guard')
                        : (meta.icon + ' ' + meta.label + ' · ' + nCtrl + (nCtrl === 1 ? ' guard' : ' guards'));
                    placeLabel(
                        text,
                        { x: entry.pos.x, y: entry.pos.y + 1.55, z: entry.pos.z },
                        'is-security is-sec-' + entry.status + (selGateId === exId ? ' is-selected' : ''),
                        col
                    );
                });
            }

            // 6. Removed-module Crimson Ghost labels during Revision Diff (DEC-020)
            if (diffGhostGroup.visible && diffGhostObjects.size) {
                const remMeta = M.DIFF_STATUS_META.removed;
                const remCol = dark ? remMeta.colorDark : remMeta.colorLight;
                const selRemId = selection && selection.kind === 'removedModule' ? selection.id : null;
                diffGhostObjects.forEach(function (entry, modId) {
                    placeLabel(
                        '− ' + entry.mod.name + ' (removed)',
                        { x: entry.pos.x, y: entry.pos.y + entry.radius * 1.12, z: entry.pos.z },
                        'is-diff-removed' + (selRemId === modId ? ' is-selected' : ''),
                        remCol
                    );
                });
            }

            for (let i = used; i < labelPool.length; i++) {
                labelPool[i].hidden = true;
            }
        }

        function resize() {
            if (disposed) return;
            const w = Math.max(100, host.clientWidth || 640);
            const h = Math.max(100, host.clientHeight || 400);
            camera.aspect = w / h;
            camera.updateProjectionMatrix();
            renderer.setSize(w, h, false);
        }

        /**
         * Perform raycasting for click or hover inspection across all biological layers:
         * overlay markers -> external world nodes -> entry ports -> organelles -> file cells -> vessels -> organs.
         * @param {PointerEvent} ev
         */
        function pickAtPointer(ev) {
            const rect = renderer.domElement.getBoundingClientRect();
            if (!rect.width || !rect.height) return null;
            pointerNdc.x = ((ev.clientX - rect.left) / rect.width) * 2 - 1;
            pointerNdc.y = -((ev.clientY - rect.top) / rect.height) * 2 + 1;
            raycaster.setFromCamera(pointerNdc, camera);
            const activeInside = isInsideModeActive();
            raycaster.params.Line.threshold = activeInside ? 0.65 : 0.45;

            // The first visible front face wins even when a port or file projects behind it.
            if (showOrganShells() && regionGroup.visible) {
                // A glass shell (a system is picked) lets what is inside it be picked first; see the end.
                const surfaces = regionHulls.filter(h => h.region.kind === 'organ' && h.mesh.visible && h.mesh.material.opacity === 1).map(h => h.mesh);
                const first = raycaster.intersectObjects(surfaces, false)[0];
                if (first) return { kind: 'organ', id: first.object.userData.regionId };
            }
            // 1. OTLP Execution markers (error spores, divergence beacons, pulses)
            if (overlayGroup.visible && overlayPickables.length) {
                const ovHits = raycaster.intersectObjects(overlayPickables, false);
                if (ovHits.length) {
                    const u = ovHits[0].object.userData;
                    return { kind: u.hitKind, id: u.id, side: u.side || null, item: u.item };
                }
            }
            // 1b. Security Boundary Shield Gates (when Security layer is active, DEC-019)
            if (securityGroup.visible && securityPickables.length) {
                const visSec = securityPickables.filter(function (c) { return c.visible; });
                if (visSec.length) {
                    const secHits = raycaster.intersectObjects(visSec, false);
                    if (secHits.length) {
                        const su = secHits[0].object.userData;
                        return { kind: 'securityBoundary', id: su.id, item: su.item };
                    }
                }
            }
            // 1c. Removed-module Crimson Ghosts during Revision Diff (DEC-020)
            if (diffGhostGroup.visible && diffGhostPickables.length) {
                const dgHits = raycaster.intersectObjects(diffGhostPickables, false);
                if (dgHits.length) {
                    const dgu = dgHits[0].object.userData;
                    return { kind: 'removedModule', id: dgu.id, item: dgu.item };
                }
            }
            // 1d. Inside-mode Shell Outline Interface Dock Ports & Removed File/Function Ghosts (DEC-021)
            if (insideShellGroup.visible && insideInterfacePickables.length) {
                const ifHits = raycaster.intersectObjects(insideInterfacePickables, false);
                if (ifHits.length) {
                    const iu = ifHits[0].object.userData;
                    return { kind: 'shellInterface', id: iu.id, item: iu.item };
                }
            }
            if (insideShellGroup.visible && insideDiffGhostPickables.length) {
                const idgHits = raycaster.intersectObjects(insideDiffGhostPickables, false);
                if (idgHits.length) {
                    const idu = idgHits[0].object.userData;
                    return { kind: idu.hitKind, id: idu.id, item: idu.item };
                }
            }
            // 2. External world exchange nodes & visible boundary ingestion/secretion streams
            if (externalGroup.visible && externalPickables.length) {
                const visExt = externalPickables.filter(function (c) { return c.visible; });
                if (visExt.length) {
                    const exHits = raycaster.intersectObjects(visExt, false);
                    if (exHits.length) {
                        const exU = exHits[0].object.userData;
                        return { kind: 'externalExchange', id: exU.id, item: exU.item };
                    }
                }
            }
            // 2b. Message bus hubs
            if (busGroup.visible && busPickables.length) {
                const visBus = busPickables.filter(function (c) { return c.visible; });
                if (visBus.length) {
                    const busHits = raycaster.intersectObjects(visBus, false);
                    if (busHits.length) {
                        const busU = busHits[0].object.userData;
                        return { kind: 'messageBus', id: busU.id, item: busU.item };
                    }
                }
            }
            // 3. Membrane entry ports (ignore passive vessel pores so vessel/organ clicks win)
            if (portInstanced.visible && portInstanced.count > 0) {
                const pHits = raycaster.intersectObject(portInstanced, false);
                for (let pi = 0; pi < pHits.length; pi++) {
                    const instId = pHits[pi].instanceId;
                    if (typeof instId !== 'number') continue;
                    const pe = activePortList[instId];
                    if (pe && pe.ep) {
                        return { kind: 'entryPoint', id: pe.ep.id, item: Object.assign({ moduleId: pe.mod.id }, pe.ep) };
                    }
                    if (pe && pe.exchange) {
                        return { kind: 'externalExchange', id: pe.exchange.id, item: pe.exchange };
                    }
                }
            }
            // 4 & 5. Inside Module level: prioritize File cells (both core & translucent membrane!) so inner function dots
            // never hijack File selection/drill-down; at File/Function level (or Peel/Shell), prioritize Function organelles (DEC-022).
            if (activeInside && drillLevel === 'module') {
                if (fileInstanced.visible && fileInstanced.count > 0) {
                    const fHitsM = raycaster.intersectObject(fileInstanced, false);
                    if (fHitsM.length && typeof fHitsM[0].instanceId === 'number') {
                        const fileM = activeFileList[fHitsM[0].instanceId];
                        if (fileM) return { kind: 'file', id: fileM.id, item: fileM };
                    }
                }
                if (fileMembraneInstanced.visible && fileMembraneInstanced.count > 0) {
                    const fmHits = raycaster.intersectObject(fileMembraneInstanced, false);
                    if (fmHits.length && typeof fmHits[0].instanceId === 'number') {
                        const fileMem = activeFileList[fmHits[0].instanceId];
                        if (fileMem) return { kind: 'file', id: fileMem.id, item: fileMem };
                    }
                }
            } else {
                // Function organelles (when inside a File/Function or revealed in Peel/Shell)
                if (fnInstanced.visible && fnInstanced.count > 0) {
                    const fnHits = raycaster.intersectObject(fnInstanced, false);
                    if (fnHits.length && typeof fnHits[0].instanceId === 'number') {
                        const fn = activeFnList[fnHits[0].instanceId];
                        if (fn) return { kind: 'function', id: fn.id, item: fn };
                    }
                }
                // File cells (core or outer membrane)
                if (fileInstanced.visible && fileInstanced.count > 0) {
                    const fHits = raycaster.intersectObject(fileInstanced, false);
                    if (fHits.length && typeof fHits[0].instanceId === 'number') {
                        const file = activeFileList[fHits[0].instanceId];
                        if (file) return { kind: 'file', id: file.id, item: file };
                    }
                }
                if (fileMembraneInstanced.visible && fileMembraneInstanced.count > 0) {
                    const fmHits2 = raycaster.intersectObject(fileMembraneInstanced, false);
                    if (fmHits2.length && typeof fmHits2[0].instanceId === 'number') {
                        const file2 = activeFileList[fmHits2[0].instanceId];
                        if (file2) return { kind: 'file', id: file2.id, item: file2 };
                    }
                }
            }
            // 6. Expanded file-to-file vessels
            if (fileVesselGroup.visible && fileVesselGroup.children.length) {
                const fvHits = raycaster.intersectObjects(fileVesselGroup.children, false);
                if (fvHits.length) {
                    const fd = fvHits[0].object.userData;
                    return { kind: 'fileDependency', id: fd.id, item: fd.item };
                }
            }
            // 7. Aggregated organ-to-organ protocol vessels & static import threads (visible only)
            if (vesselGroup.visible && vesselGroup.children.length) {
                const visibleVessels = vesselGroup.children.filter(function (c) { return c.visible; });
                if (visibleVessels.length) {
                    const vHits = raycaster.intersectObjects(visibleVessels, false);
                    if (vHits.length) {
                        const vd = vHits[0].object.userData;
                        return { kind: 'vessel', id: vd.id, item: vd.item };
                    }
                }
            }
            // 8. Module membranes (NEVER intercept clicks in Inside Only mode, even when Shell Outline is visible!)
            if (!activeInside && organGroup.children.length) {
                const visibleOrgans = organGroup.children.filter(function (c) { return c.visible; });
                if (visibleOrgans.length) {
                    const oHits = raycaster.intersectObjects(visibleOrgans, false);
                    if (oHits.length) {
                        const od = oHits[0].object.userData;
                        return { kind: 'module', id: od.id, item: od.item };
                    }
                }
            }
            // 9. Interactive Foundation Backbone (structural spine + rings + anchored ribs, DEC-018)
            if (!activeInside && bodyGroup.visible && showBackbone && spinePickables.length) {
                const visibleSpine = spinePickables.filter(function (c) { return c.visible; });
                if (visibleSpine.length) {
                    const sHits = raycaster.intersectObjects(visibleSpine, false);
                    if (sHits.length) {
                        return { kind: 'backbone', id: 'backbone:spine', item: { id: 'backbone:spine' } };
                    }
                }
            }
            // Nothing inside a glass shell was under the pointer: the organ itself is.
            if (showOrganShells() && regionGroup.visible) {
                const glass = regionHulls.filter(h => h.region.kind === 'organ' && h.mesh.visible && h.mesh.material.opacity < 1).map(h => h.mesh);
                const first = raycaster.intersectObjects(glass, false)[0];
                if (first) return { kind: 'organ', id: first.object.userData.regionId };
            }
            return null;
        }

        // Hold Spacebar anywhere while viewing the 3D scene to temporarily switch to hand Pan mode.
        /** @param {KeyboardEvent} ev */
        function onWindowKeyDown(ev) {
            if (disposed || paused || ev.code !== 'Space' || ev.repeat) return;
            const tag = ev.target && /** @type {HTMLElement} */ (ev.target).tagName;
            if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' ||
                (ev.target && /** @type {HTMLElement} */ (ev.target).isContentEditable)) {
                return;
            }
            if (!host.offsetParent) return;
            spacePanActive = true;
            syncControlsInteraction();
        }
        /** @param {KeyboardEvent} ev */
        function onWindowKeyUp(ev) {
            if (ev.code !== 'Space' || !spacePanActive) return;
            spacePanActive = false;
            syncControlsInteraction();
        }
        window.addEventListener('keydown', onWindowKeyDown);
        window.addEventListener('keyup', onWindowKeyUp);

        renderer.domElement.addEventListener('pointerdown', function (ev) {
            pointerDownPos = { x: ev.clientX, y: ev.clientY };
            if (interactionMode === 'pan' || spacePanActive || ev.button === 2 || ev.shiftKey) {
                renderer.domElement.style.cursor = 'grabbing';
            }
        });

        renderer.domElement.addEventListener('pointerup', function (ev) {
            const dx = ev.clientX - pointerDownPos.x;
            const dy = ev.clientY - pointerDownPos.y;
            const panPrimary = interactionMode === 'pan' || spacePanActive;
            renderer.domElement.style.cursor = panPrimary ? 'grab' : 'default';
            if (ev.button !== 0) return; // Right/middle drag is pan/dolly, never select
            if (dx * dx + dy * dy > 25) return; // Dragged orbit/pan, not a click
            const hit = pickAtPointer(ev);
            const route = hit ? null : systems.hover(stagePoint(ev));
            if (route) { callbacks.onSystemMarker(route); return; }
            if (callbacks.onSelect) callbacks.onSelect(hit);
        });

        /** @param {PointerEvent} ev */
        function stagePoint(ev) {
            const box = host.getBoundingClientRect();
            return { x: ev.clientX - box.left, y: ev.clientY - box.top };
        }

        renderer.domElement.addEventListener('pointermove', function (ev) {
            if (ev.buttons) return;
            const panPrimary = interactionMode === 'pan' || spacePanActive;
            const hit = pickAtPointer(ev);
            const key = hit ? (hit.kind + ':' + hit.id) : '';
            const organChanged = key !== hoveredHitKey && (key.indexOf('organ:') === 0 || hoveredHitKey.indexOf('organ:') === 0);
            hoveredHitKey = key;
            if (organChanged) syncRegionHullVisibility();
            const route = systems.hover(hit ? null : stagePoint(ev));
            renderer.domElement.style.cursor = panPrimary ? 'grab' : (hit || route ? 'pointer' : 'grab');
        });

        renderer.domElement.addEventListener('dblclick', function (ev) {
            if (!idx) return;
            const hit = pickAtPointer(ev);
            if (!hit) return;
            // In System overview, double-clicking a module's newly-revealed interior file/function steps cleanly
            // into that Module level first (System -> Module -> File -> Function -> Source, DEC-022).
            let drillHit = hit;
            if (!isInsideModeActive() && (hit.kind === 'file' || hit.kind === 'function') && hit.item && hit.item.moduleId) {
                const parentMod = idx.modulesById.get(hit.item.moduleId);
                if (parentMod) drillHit = { kind: 'module', id: parentMod.id, item: parentMod };
            }
            if (callbacks.onDrillDeeper) {
                callbacks.onDrillDeeper(drillHit);
                return;
            }
            if (!callbacks.onEnterInside) return;
            if (drillHit.kind === 'module' && drillHit.id) {
                callbacks.onEnterInside(drillHit.id, drillHit.item);
            }
        });

        controls.addEventListener('end', function () {
            if (suppressCameraNotify || !callbacks.onCameraChange) return;
            callbacks.onCameraChange(getCamera());
        });

        function getCamera() {
            const point = p => ({ x: round3(p.x), y: round3(p.y), z: round3(p.z) });
            return { position: point(camera.position), target: point(controls.target), fov: round3(camera.fov) };
        }

        /** @param {number} n */
        function round3(n) { return Math.round(n * 1000) / 1000; }

        /**
         * Compute tight framing bounds for currently visible elements (filtered layers or full organism)
         * and either ease smoothly or snap the camera so the visible region fills the viewport (DEC-022).
         * @param {boolean=} animated
         */
        function focusVisibleRegion(animated) {
            if (!model) return;
            const layerFiltered = Boolean(baseLayerVisibility && baseLayerVisibility.layerFiltered);
            const diffFiltered = Boolean(revisionDiff && diffChangedOnly);

            let minX = Infinity, maxX = -Infinity;
            let minY = Infinity, maxY = -Infinity;
            let minZ = Infinity, maxZ = -Infinity;
            let found = 0;

            function includeBox(x, y, z, rx, ry, rz) {
                if (x - rx < minX) minX = x - rx;
                if (x + rx > maxX) maxX = x + rx;
                if (y - ry < minY) minY = y - ry;
                if (y + ry > maxY) maxY = y + ry;
                if (z - rz < minZ) minZ = z - rz;
                if (z + rz > maxZ) maxZ = z + rz;
                found += 1;
            }

            if (!layerFiltered && !diffFiltered) {
                const bodyBounds = resolveBodyBounds(model, layout, idx);
                includeBox(bodyBounds.center.x, bodyBounds.center.y, bodyBounds.center.z, bodyBounds.radii.x, bodyBounds.radii.y, bodyBounds.radii.z);
            }

            organMeshes.forEach(function (entry) {
                if (!entry.mesh.visible) return;
                const p = entry.tf.position;
                const r = (entry.tf.radius || 2.5) + 1.5;
                includeBox(p.x, p.y, p.z, r, r, r);
            });
            exchangeObjects.forEach(function (entry) {
                if (!entry.nodeMesh || !entry.nodeMesh.visible) return;
                const p = entry.pos;
                includeBox(p.x, p.y, p.z, 4.8, 3.6, 2.4);
            });
            if (diffGhostGroup.visible) {
                diffGhostObjects.forEach(function (entry) {
                    includeBox(entry.pos.x, entry.pos.y, entry.pos.z, entry.radius + 1.4, entry.radius + 1.4, entry.radius + 1.4);
                });
            }
            if (layerFiltered) {
                busObjects.forEach(function (entry) {
                    if (!entry.hub.visible) return;
                    includeBox(entry.pos.x, entry.pos.y, entry.pos.z, entry.radius + 1, entry.radius + 1, entry.radius + 1);
                });
            }
            if (found === 0 && securityGroup.visible) {
                securityGateObjects.forEach(function (entry) {
                    if (entry.ringMesh && !entry.ringMesh.visible) return;
                    includeBox(entry.pos.x, entry.pos.y, entry.pos.z, 2.8, 2.8, 2.4);
                });
            }
            if (found === 0) {
                const fallbackBounds = resolveBodyBounds(model, layout, idx);
                includeBox(fallbackBounds.center.x, fallbackBounds.center.y, fallbackBounds.center.z, fallbackBounds.radii.x, fallbackBounds.radii.y, fallbackBounds.radii.z);
            }

            const cx = (minX + maxX) * 0.5;
            const cy = (minY + maxY) * 0.5;
            const cz = (minZ + maxZ) * 0.5;
            const halfX = Math.max(4.5, (maxX - minX) * 0.5);
            const halfY = Math.max(4.5, (maxY - minY) * 0.5);
            const halfZ = Math.max(3.5, (maxZ - minZ) * 0.5);

            const vFov = (camera.fov * Math.PI) / 180;
            const aspect = Math.max(0.45, camera.aspect || 1.35);
            const hFov = 2 * Math.atan(Math.tan(vFov * 0.5) * aspect);
            const distV = (halfY + halfZ * 0.35) / Math.tan(vFov * 0.5);
            const distH = (halfX + halfZ * 0.35) / Math.tan(hFov * 0.5);
            const padMult = (layerFiltered || diffFiltered) ? 1.26 : 1.15;
            const dist = Math.max(14, Math.max(distV, distH) * padMult);

            const goalX = cx + dist * 0.14;
            const goalY = cy + dist * 0.16;
            const goalZ = cz + dist * 0.98;

            if (animated && !prefersReducedMotion()) {
                cameraEase.goalTarget.set(cx, cy, cz);
                cameraEase.goalPos.set(goalX, goalY, goalZ);
                cameraEase.active = true;
            } else {
                cancelCameraEase();
                suppressCameraNotify = true;
                controls.target.set(cx, cy, cz);
                camera.position.set(goalX, goalY, goalZ);
                controls.update();
                camera.updateMatrixWorld();
                suppressCameraNotify = false;
                updateLOD(true);
                updateProjectedLabels();
            }
        }

        function fitCamera() {
            if (!model) return;
            if (isInsideModeActive()) {
                focusDrillTarget();
                return;
            }
            focusVisibleRegion(false);
        }

        /**
         * Smoothly pan the camera and target in screen space (dx > 0 moves view right, dy > 0 moves view up).
         * @param {number} dxFraction
         * @param {number} dyFraction
         */
        function panBy(dxFraction, dyFraction) {
            const baseTarget = cameraEase.active ? cameraEase.goalTarget.clone() : controls.target.clone();
            const basePos = cameraEase.active ? cameraEase.goalPos.clone() : camera.position.clone();
            const dist = Math.max(10, basePos.distanceTo(baseTarget));
            const step = dist * 0.24;

            camera.updateMatrixWorld();
            const right = new THREE.Vector3().setFromMatrixColumn(camera.matrixWorld, 0).normalize();
            const up = new THREE.Vector3().setFromMatrixColumn(camera.matrixWorld, 1).normalize();
            const delta = new THREE.Vector3()
                .addScaledVector(right, (Number(dxFraction) || 0) * step)
                .addScaledVector(up, (Number(dyFraction) || 0) * step);

            cameraEase.goalTarget.copy(baseTarget).add(delta);
            cameraEase.goalPos.copy(basePos).add(delta);
            cameraEase.active = true;
        }

        /**
         * Smoothly zoom camera toward/away from target (factor < 1 zooms in, > 1 zooms out).
         * @param {number} factor
         */
        function zoomBy(factor) {
            const f = Math.max(0.4, Math.min(2.5, Number(factor) || 1));
            const baseTarget = cameraEase.active ? cameraEase.goalTarget.clone() : controls.target.clone();
            const basePos = cameraEase.active ? cameraEase.goalPos.clone() : camera.position.clone();
            const offset = new THREE.Vector3().subVectors(basePos, baseTarget);
            const curDist = Math.max(controls.minDistance, offset.length());
            const nextDist = Math.max(controls.minDistance * 1.4, Math.min(controls.maxDistance * 0.9, curDist * f));
            offset.normalize().multiplyScalar(nextDist);
            cameraEase.goalTarget.copy(baseTarget);
            cameraEase.goalPos.copy(baseTarget).add(offset);
            cameraEase.active = true;
        }

        /**
         * Restore saved snapshot camera without triggering an immediate write-back loop.
         * @param {any} cam
         */
        function setCamera(cam) {
            if (!cam || !cam.position || !cam.target) {
                fitCamera();
                return;
            }
            cancelCameraEase();
            suppressCameraNotify = true;
            camera.position.set(Number(cam.position.x ?? 0), Number(cam.position.y ?? 20), Number(cam.position.z ?? 52));
            controls.target.set(Number(cam.target.x) || 0, Number(cam.target.y) || 0, Number(cam.target.z) || 0);
            if (cam.fov && Number(cam.fov) >= 20 && Number(cam.fov) <= 95) {
                camera.fov = Number(cam.fov);
                camera.updateProjectionMatrix();
            }
            controls.update();
            camera.updateMatrixWorld();
            suppressCameraNotify = false;
            updateLOD(true);
            updateProjectedLabels();
        }

        /**
         * Gently ease camera toward a 3D focus target without fighting OrbitControls.
         * @param {{ x: number, y: number, z: number }} pt
         * @param {number} radius
         */
        function easeFocusTo(pt, radius) {
            const offset = new THREE.Vector3().subVectors(camera.position, controls.target);
            if (offset.lengthSq() < 0.01) offset.set(0.3, 0.25, 1);
            offset.normalize();
            const desiredDist = Math.max(12, Math.min(48, (radius || 4) * 5.2));
            cameraEase.goalTarget.set(pt.x, pt.y, pt.z);
            cameraEase.goalPos.set(
                pt.x + offset.x * desiredDist,
                pt.y + offset.y * desiredDist,
                pt.z + offset.z * desiredDist
            );
            cameraEase.active = true;
        }

        /** @param {string} moduleId */
        function focusModule(moduleId) {
            if (!moduleId || !organMeshes.has(moduleId)) return;
            const entry = organMeshes.get(moduleId);
            if (entry) easeFocusTo(entry.tf.position, entry.tf.radius);
        }

        /**
         * Center the camera closely onto a module's expanded interior in Inside Only mode.
         * @param {string} moduleId
         */
        function focusInsideModule(moduleId) {
            if (!moduleId || !organMeshes.has(moduleId)) return;
            const entry = organMeshes.get(moduleId);
            if (!entry) return;
            const p = entry.tf.position;
            const expandedRadius = Math.max(4.4, (entry.tf.radius || 3.2) * 1.56);
            const vFov = (camera.fov * Math.PI) / 180;
            const aspect = Math.max(0.55, camera.aspect || 1.35);
            const hFov = 2 * Math.atan(Math.tan(vFov * 0.5) * aspect);
            const minHalfFov = Math.min(vFov, hFov) * 0.5;
            const dist = Math.max(10.5, Math.min(48, (expandedRadius / Math.tan(minHalfFov)) * 1.32));
            cameraEase.goalTarget.set(p.x, p.y, p.z);
            cameraEase.goalPos.set(
                p.x + dist * 0.22,
                p.y + dist * 0.20,
                p.z + dist * 0.95
            );
            cameraEase.active = true;
        }

        /**
         * Center camera smoothly onto the currently active drill-down level (Module, File, or Function) (DEC-021).
         */
        function focusDrillTarget() {
            if (drillLevel === 'function' && insideFunctionId && fileInteriorFnTransforms.has(insideFunctionId)) {
                const fnTf = fileInteriorFnTransforms.get(insideFunctionId);
                if (fnTf) {
                    const dist = activeInsideShellBounds ? Math.max(9.5, activeInsideShellBounds.radius * 2.1) : 11;
                    cameraEase.goalTarget.set(fnTf.position.x, fnTf.position.y, fnTf.position.z);
                    cameraEase.goalPos.set(fnTf.position.x + dist * 0.22, fnTf.position.y + dist * 0.18, fnTf.position.z + dist * 0.95);
                    cameraEase.active = true;
                    return;
                }
            }
            if (activeInsideShellBounds) {
                const p = activeInsideShellBounds.center;
                const r = activeInsideShellBounds.radius * 1.24;
                const vFov = (camera.fov * Math.PI) / 180;
                const aspect = Math.max(0.55, camera.aspect || 1.35);
                const hFov = 2 * Math.atan(Math.tan(vFov * 0.5) * aspect);
                const minHalfFov = Math.min(vFov, hFov) * 0.5;
                const dist = Math.max(10.5, Math.min(50, (r / Math.tan(minHalfFov)) * 1.24));
                cameraEase.goalTarget.set(p.x, p.y, p.z);
                cameraEase.goalPos.set(p.x + dist * 0.20, p.y + dist * 0.18, p.z + dist * 0.96);
                cameraEase.active = true;
                return;
            }
            if (insideModuleId) focusInsideModule(insideModuleId);
        }

        /** @param {string} portId */
        function focusShellInterface(portId) {
            if (!portId) return;
            const entry = insideInterfaceObjects.get(portId);
            if (entry) easeFocusTo(entry.pos, 3.4);
        }

        /** @param {string} exchangeId */
        function focusExternalExchange(exchangeId) {
            if (!exchangeId || !exchangeObjects.has(exchangeId)) return;
            const entry = exchangeObjects.get(exchangeId);
            if (entry) easeFocusTo(entry.pos, 4.5);
        }

        /** @param {string} exchangeId */
        function focusSecurityBoundary(exchangeId) {
            if (!exchangeId) return;
            const gate = securityGateObjects.get(exchangeId);
            if (gate) {
                easeFocusTo(gate.pos, 4.2);
                return;
            }
            focusExternalExchange(exchangeId);
        }

        /** @param {string} moduleId */
        function focusRemovedModule(moduleId) {
            if (!moduleId) return;
            const entry = diffGhostObjects.get(moduleId);
            if (entry) easeFocusTo(entry.pos, entry.radius);
        }

        /** @param {string} fileId */
        function focusFile(fileId) {
            if (!fileId || !model || !idx) return;
            const file = idx.filesById.get(fileId);
            if (!file) return;
            let tf;
            if (isInsideModeActive() && drillLevel === 'module' && moduleInteriorFileTransforms.has(fileId)) {
                tf = moduleInteriorFileTransforms.get(fileId);
            } else {
                tf = M.resolveNodeTransform(file, 'file', model, layout, idx);
                if (isInsideModeActive() && insideModuleId && file.moduleId === insideModuleId) {
                    const modEntry = organMeshes.get(insideModuleId);
                    if (modEntry) {
                        tf = M.expandInteriorTransform(tf, modEntry.tf.position, 1.38, 1.28);
                    }
                }
            }
            if (tf && tf.position) easeFocusTo(tf.position, Math.max(2.2, (tf.radius || 1) * 1.45));
        }

        /** @param {string} vesselId */
        function focusVessel(vesselId) {
            if (!vesselId || !vesselObjects.has(vesselId)) return;
            const entry = vesselObjects.get(vesselId);
            if (entry && entry.curve) {
                const mid = entry.curve.getPoint(0.5);
                easeFocusTo({ x: mid.x, y: mid.y, z: mid.z }, 5.5);
            }
        }

        function tick(nowMs) {
            if (disposed || paused) return;
            rafId = requestAnimationFrame(tick);
            const dtMs = Math.max(1, Math.min(100, nowMs - lastFrameMs));
            const dtSec = dtMs * 0.001;
            lastFrameMs = nowMs;
            fpsSmooth = fpsSmooth * 0.9 + (1000 / dtMs) * 0.1;

            if (cameraEase.active) {
                const k = prefersReducedMotion() ? 1 : Math.min(1, dtSec * 5.5);
                controls.target.lerp(cameraEase.goalTarget, k);
                camera.position.lerp(cameraEase.goalPos, k);
                if (controls.target.distanceToSquared(cameraEase.goalTarget) < 0.04 &&
                    camera.position.distanceToSquared(cameraEase.goalPos) < 0.08) {
                    cameraEase.active = false;
                }
            }

            controls.update();
            const elapsedSec = nowMs * 0.001;
            if (!prefersReducedMotion()) {
                dustPoints.rotation.y = elapsedSec * 0.012;
                dustPoints.rotation.x = Math.sin(elapsedSec * 0.008) * 0.035;
            }
            const vital = updateVitalFlowPackets(dtSec, nowMs);
            updateOrganShaders(elapsedSec, dtSec, vital);
            updateLOD(false);
            faceRingsToCamera();
            renderer.render(scene, camera);
            updateProjectedLabels(true);
        }

        function pause() {
            paused = true;
            if (rafId) {
                cancelAnimationFrame(rafId);
                rafId = 0;
            }
        }

        function resume() {
            if (disposed) return;
            if (!paused && rafId) return;
            paused = false;
            resize();
            lastFrameMs = performance.now();
            rafId = requestAnimationFrame(tick);
        }

        const ro = typeof ResizeObserver === 'function' ? new ResizeObserver(function () { resize(); }) : null;
        if (ro) ro.observe(host);

        applyTheme();
        resize();
        resume();

        return {
            setData: function (nextModel, nextLayout) {
                model = nextModel;
                layout = nextLayout;
                idx = M.indexModel(model);
                lastVitalStepKey = '';
                rebuildOrganismMeshes();
                rebuildOverlay();
            },
            setSystems: function (bundles) { systems.set(bundles); updateProjectedLabels(); },
            setSelection: function (sel) {
                selection = sel;
                applyLayerEmphasisToStaticMeshes();
                updateLOD(true);
                updateProjectedLabels();
            },
            setPlaybackState: function (pb, cmp) {
                playbackState = pb;
                comparisonState = cmp;
                syncRegionHullVisibility();
                rebuildOverlay();
                updateLOD(false);
            },
            setLabelsVisible: function (vis) {
                labelsVisible = Boolean(vis);
                updateProjectedLabels();
            },
            setAtlasLayer: function (layer, opts) {
                activeLayer = layer || 'all';
                recomputeVisibility();
                applyLayerEmphasisToStaticMeshes();
                updateLOD(true);
                updateProjectedLabels();
                if ((!opts || opts.autoZoom !== false) && !isInsideModeActive()) {
                    focusVisibleRegion(true);
                }
            },
            /**
             * Hide everything outside a focus set (null shows everything again).
             * @param {any} focus
             * @param {{ autoZoom?: boolean }=} opts
             */
            setFocus: function (focus, opts) {
                focusSet = focus || null;
                focusVersion += 1;
                recomputeVisibility();
                applyLayerEmphasisToStaticMeshes();
                applyShellModeVisibility();
                updateLOD(true);
                updateProjectedLabels();
                if (opts && opts.autoZoom && !isInsideModeActive()) focusVisibleRegion(true);
            },
            /** @param {any} lit */
            setLit: function (lit) {
                litState = lit ? {
                    moduleIds: lit.moduleIds || new Set(),
                    fileIds: lit.fileIds || new Set(),
                    functionIds: lit.functionIds || new Set(),
                    vesselIds: lit.vesselIds || new Set(),
                    busSpokes: lit.busSpokes || new Set()
                } : null;
                applyLayerEmphasisToStaticMeshes();
            },
            setRegionsVisible: function (/** @type {boolean} */ vis) {
                regionsVisible = Boolean(vis);
                syncRegionHullVisibility();
                updateProjectedLabels();
            },
            /** @param {Set<string>} marks */
            setActiveMarks: function (marks) {
                activeMarks = marks || new Set();
                updateProjectedLabels();
            },
            focusMessageBus: function (/** @type {string} */ busId) {
                const entry = busObjects.get(busId);
                if (entry) easeFocusTo(entry.pos, entry.radius + 6);
            },
            setNeighborFocus: function (focusSpec) {
                neighborFocus = focusSpec || null;
                recomputeVisibility();
                applyLayerEmphasisToStaticMeshes();
                updateLOD(true);
                updateProjectedLabels();
            },
            setShellMode: function (mode, targetModId, showOutline, drillTarget) {
                shellMode = (mode === 'peel' || mode === 'inside') ? mode : 'shell';
                if (shellMode === 'inside') {
                    const dt = drillTarget || { level: 'module', moduleId: targetModId || null, fileId: null, functionId: null };
                    drillLevel = (dt.level === 'file' || dt.level === 'function') ? dt.level : 'module';
                    insideModuleId = dt.moduleId || targetModId || null;
                    insideFileId = dt.fileId || null;
                    insideFunctionId = dt.functionId || null;
                    showSoloShell = showOutline !== false;
                } else {
                    drillLevel = 'system';
                    insideModuleId = null;
                    insideFileId = null;
                    insideFunctionId = null;
                    showSoloShell = false;
                }
                buildInsideShellAndInterfaces(isDarkTheme());
                applyShellModeVisibility();
                updateLOD(true);
                updateProjectedLabels();
            },
            setShowStaticImports: function (vis) {
                showStaticImports = Boolean(vis);
                applyLayerEmphasisToStaticMeshes();
            },
            setShowBackbone: function (vis) {
                showBackbone = Boolean(vis);
                applyLayerEmphasisToStaticMeshes();
            },
            setInteractionMode: function (mode) {
                interactionMode = mode === 'pan' ? 'pan' : 'orbit';
                syncControlsInteraction();
            },
            panBy: panBy,
            zoomBy: zoomBy,
            setVitalFlow: function (flowId, stim, playing) {
                const nextFlow = String(flowId || 'all');
                const nextStim = stim || null;
                if (nextStim !== stimulatedId || nextFlow !== activeFlowId) {
                    flowElapsedSec = 0;
                    lastVitalStepKey = '';
                }
                activeFlowId = nextFlow;
                stimulatedId = nextStim;
                flowPlaying = playing !== false;
            },
            focusModule: focusModule,
            focusInsideModule: focusInsideModule,
            focusDrillTarget: focusDrillTarget,
            focusShellInterface: focusShellInterface,
            focusExternalExchange: focusExternalExchange,
            focusSecurityBoundary: focusSecurityBoundary,
            focusRemovedModule: focusRemovedModule,
            setRevisionDiff: function (diff, changedOnly) {
                revisionDiff = diff || null;
                revisionDiffIdx = M.indexRevisionDiff(revisionDiff);
                diffChangedOnly = Boolean(changedOnly);
                applyDiffTintToOrgans();
                buildDiffGhosts(isDarkTheme());
                buildInsideShellAndInterfaces(isDarkTheme());
                applyLayerEmphasisToStaticMeshes();
                updateLOD(true);
                updateProjectedLabels();
            },
            focusFile: focusFile,
            focusVessel: focusVessel,
            getCamera: getCamera,
            setCamera: setCamera,
            fitCamera: fitCamera,
            setTheme: function () { placer.forget(); applyTheme(); },
            pause: pause,
            resume: resume,
            resize: resize,
            getStats: function () {
                return {
                    webglAvailable: true,
                    camera: getCamera(),
                    drawCalls: renderer.info && renderer.info.render ? renderer.info.render.calls : 0,
                    fps: Math.round(fpsSmooth),
                    visibleModules: Array.from(organMeshes.values()).filter(function (entry) { return entry.mesh.visible; }).length,
                    visibleFiles: fileInstanced.count,
                    visibleFunctions: fnInstanced.count,
                    visibleExternalExchanges: exchangeObjects.size
                };
            },
            dispose: function () {
                disposed = true;
                pause();
                window.removeEventListener('keydown', onWindowKeyDown);
                window.removeEventListener('keyup', onWindowKeyUp);
                if (ro) ro.disconnect();
                controls.dispose();
                clearGroup(bodyGroup, false);
                clearGroup(organGroup, false);
                clearGroup(regionGroup, false);
                clearGroup(securityGroup, false);
                clearGroup(diffGhostGroup, false);
                clearGroup(insideShellGroup, false);
                clearGroup(vesselGroup, false);
                clearGroup(externalGroup, false);
                clearGroup(fileVesselGroup, false);
                clearGroup(overlayGroup, true);
                sharedCellGeom.dispose();
                sharedCellMembraneGeom.dispose();
                sharedOrganelleGeom.dispose();
                sharedPortGeom.dispose();
                sharedCiliaGeom.dispose();
                sharedValveGeom.dispose();
                sharedVertebraGeom.dispose();
                sharedSphereGeom.dispose();
                sharedDiamondGeom.dispose();
                sharedRippleGeom.dispose();
                sharedStasisGeom.dispose();
                sharedErrorGeom.dispose();
                sharedBeaconGeom.dispose();
                pktSparkGeom.dispose();
                pktTwinGeom.dispose();
                pktCorpuscleGeom.dispose();
                pktRingGeom.dispose();
                pktVesicleGeom.dispose();
                pktGlobuleGeom.dispose();
                pktMatSpark.dispose();
                pktMatTwin.dispose();
                pktMatCorpuscle.dispose();
                pktMatRing.dispose();
                pktMatVesicle.dispose();
                pktMatGlobule.dispose();
                cellMaterial.dispose();
                cellMembraneMaterial.dispose();
                organelleMaterial.dispose();
                portMaterial.dispose();
                ciliaMaterial.dispose();
                valveMaterial.dispose();
                dustGeom.dispose();
                dustMat.dispose();
                glowTexture.dispose();
                renderer.dispose();
                if (renderer.domElement.parentElement) renderer.domElement.parentElement.removeChild(renderer.domElement);
                routeLayer.remove();
                systems.remove();
                if (labelLayer.parentElement) labelLayer.parentElement.removeChild(labelLayer);
            }
        };
    }

    Object.assign(S, {
        loadThree: loadThree,
        createScene: createScene
    });
})(window['MVOrganismScene'] = {}, window['MVOrganism']);
