// Biological Material 3D Organism WebGL Scene using offline vendored Three.js
// (`vendor/js/three.bundle.js`, DEC-005, DEC-012, REQ-002, REQ-005, REQ-006).
// Renders translucent Fresnel cell-membrane organs, instanced cellular files & function organelles,
// membrane receptor entry ports, curved organic vascular vessels, and bioluminescent execution pulses.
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
     * Create an organically perturbed cellular membrane geometry (never a box or rigid sphere).
     * Deterministic multi-harmonic 3D trigonometric displacement yields living biological lobes.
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
     * Custom WebGL Fresnel biological membrane shader for organ sacs (DEC-012).
     * Features soft subsurface glow, translucent cytoplasm interior, organic vein modulation,
     * subtle living breathing animation, smooth transparency on selection, and bioluminescent excitation.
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
            'varying vec3 vNormalView;',
            'varying vec3 vViewPos;',
            'varying vec3 vLocalPos;',
            'void main() {',
            '    vLocalPos = position;',
            '    float pulse = sin(uTime * 1.15 + uPhase + position.y * 2.5 + position.x * 1.8) * 0.022 * uBreath;',
            '    vec3 displaced = position + normal * pulse;',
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
            'uniform float uDark;',
            'varying vec3 vNormalView;',
            'varying vec3 vViewPos;',
            'varying vec3 vLocalPos;',
            'void main() {',
            '    vec3 N = normalize(vNormalView);',
            '    vec3 V = normalize(vViewPos);',
            '    float ndv = clamp(abs(dot(N, V)), 0.0, 1.0);',
            '    float fresnel = pow(1.0 - ndv, 2.15);',
            '    float innerGlow = pow(ndv, 1.45);',
            '    // Subtle cellular membrane veil / biological micro-vein modulation',
            '    float veinA = sin(vLocalPos.x * 6.5 + vLocalPos.y * 4.2 + uPhase) * cos(vLocalPos.z * 5.8 - uPhase * 0.6);',
            '    float veinB = sin(vLocalPos.y * 9.0 - vLocalPos.z * 7.2 + uTime * 0.35);',
            '    float vein = smoothstep(0.32, 0.92, abs(veinA * 0.65 + veinB * 0.35));',
            '    vec3 baseCol = mix(uCoreColor, uMembraneColor, 0.42 + fresnel * 0.58);',
            '    baseCol = mix(baseCol, uRimColor, fresnel * 0.72 + vein * 0.16);',
            '    // Bioluminescent excitation during execution replay',
            '    float wave = 0.5 + 0.5 * sin(vLocalPos.y * 5.5 - uTime * 4.2 + uPhase);',
            '    baseCol = mix(baseCol, uExciteColor, clamp(uExcite * (0.58 + 0.32 * fresnel + 0.18 * wave), 0.0, 0.95));',
            '    // Calm translucent stasis halo for explicit markview.wait intervals',
            '    baseCol = mix(baseCol, uWaitColor, clamp(uWait * (0.42 + 0.38 * fresnel), 0.0, 0.8));',
            '    // Hover and selection rim luminescence',
            '    baseCol += uRimColor * (uHovered * 0.22 + uSelected * fresnel * 0.35);',
            '    // Translucent cytoplasm interior; fades clear when selected so nested cells shine',
            '    float restAlpha = mix(0.24, 0.34, uDark) + fresnel * 0.52 + vein * 0.06;',
            '    float selAlpha = 0.055 + fresnel * 0.48;',
            '    float alpha = mix(restAlpha, selAlpha, uSelected);',
            '    alpha += uHovered * 0.12 + uExcite * (0.18 + 0.14 * fresnel) + uWait * 0.12;',
            '    alpha *= mix(1.0, 0.26, uDim);',
            '    alpha = clamp(alpha, 0.04, 0.92);',
            '    gl_FragColor = vec4(baseCol, alpha);',
            '}'
        ].join('\n');

        return new THREE.ShaderMaterial({
            uniforms: {
                uCoreColor: { value: new THREE.Color(pal.core) },
                uMembraneColor: { value: new THREE.Color(pal.membrane) },
                uRimColor: { value: new THREE.Color(pal.rim) },
                uExciteColor: { value: new THREE.Color(dark ? '#4ef7e2' : '#0b9b8a') },
                uWaitColor: { value: new THREE.Color(dark ? '#f5b856' : '#c27b14') },
                uTime: { value: 0 },
                uPhase: { value: phase },
                uBreath: { value: 1 },
                uSelected: { value: 0 },
                uHovered: { value: 0 },
                uExcite: { value: 0 },
                uWait: { value: 0 },
                uDim: { value: 0 },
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
     * Build a smooth organic 3D curve between two points (NEVER a straight stick).
     * @param {any} THREE
     * @param {{ x: number, y: number, z: number }} a
     * @param {{ x: number, y: number, z: number }} b
     * @param {string} seedKey
     * @param {number=} bowScale
     */
    function buildOrganicCurve(THREE, a, b, seedKey, bowScale) {
        const p0 = new THREE.Vector3(a.x, a.y, a.z);
        const p3 = new THREE.Vector3(b.x, b.y, b.z);
        const delta = new THREE.Vector3().subVectors(p3, p0);
        const len = delta.length();
        if (len < 0.001) {
            // Self-loop organic arc (e.g., retry or self-reference).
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

        const c1 = p0.clone().lerp(p3, 0.32).addScaledVector(n1, bend);
        const c2 = p0.clone().lerp(p3, 0.68).addScaledVector(n2, bend * 0.82);
        return new THREE.CatmullRomCurve3([p0, c1, c2, p3]);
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
     * Create a graceful 2D Canvas biological fallback when WebGL is unavailable
     * (e.g., headless WebView environments) so selection, theme, and playback remain fully usable.
     * @param {HTMLElement} host
     * @param {any} callbacks
     */
    function createCanvasFallback(host, callbacks) {
        const canvas = document.createElement('canvas');
        canvas.className = 'organism-fallback-canvas';
        canvas.setAttribute('aria-label', 'Code Organism biological projection');
        host.appendChild(canvas);

        /** @type {any} */ let model = null;
        /** @type {any} */ let layout = null;
        /** @type {any} */ let idx = null;
        /** @type {any} */ let playback = null;
        /** @type {any} */ let comparison = null;
        /** @type {any} */ let selection = null;
        let labelsVisible = true;
        let disposed = false;
        /** @type {Array<{ x: number, y: number, r: number, hit: any }>} */ let hitTargets = [];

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
            if (!model || !(model.modules || []).length) {
                ctx.fillStyle = dark ? 'rgba(180,220,230,0.65)' : 'rgba(20,55,68,0.65)';
                ctx.font = '13px -apple-system, sans-serif';
                ctx.textAlign = 'center';
                ctx.fillText('No organism loaded', w / 2, h / 2);
                ctx.restore();
                return;
            }

            const bounds = M.computeBounds(model, layout, idx);
            const span = Math.max(10, bounds.radius * 2.4);
            const scale = Math.min(w, h) / span;
            const proj = function (p) {
                return {
                    x: w / 2 + (p.x - bounds.center.x) * scale,
                    y: h / 2 - (p.y - bounds.center.y) * scale
                };
            };

            // Vessels
            (model.moduleVessels || []).forEach(function (v) {
                const sm = idx.modulesById.get(v.sourceModuleId);
                const tm = idx.modulesById.get(v.targetModuleId);
                if (!sm || !tm) return;
                const a = proj(M.resolveNodeTransform(sm, 'module', model, layout, idx).position);
                const b = proj(M.resolveNodeTransform(tm, 'module', model, layout, idx).position);
                ctx.beginPath();
                if (v.confidence === 'inferred') ctx.setLineDash([5, 5]);
                else ctx.setLineDash([]);
                ctx.strokeStyle = v.confidence === 'inferred'
                    ? (dark ? 'rgba(130,200,230,0.45)' : 'rgba(40,110,140,0.45)')
                    : (dark ? 'rgba(65,220,200,0.58)' : 'rgba(15,135,125,0.55)');
                ctx.lineWidth = Math.max(1.2, M.vesselRadius(v.distinctLineCount) * 8);
                const mx = (a.x + b.x) / 2 + (b.y - a.y) * 0.14;
                const my = (a.y + b.y) / 2 - (b.x - a.x) * 0.14;
                ctx.moveTo(a.x, a.y);
                ctx.quadraticCurveTo(mx, my, b.x, b.y);
                ctx.stroke();
            });
            ctx.setLineDash([]);

            // Organs
            (model.modules || []).forEach(function (mod) {
                const tf = M.resolveNodeTransform(mod, 'module', model, layout, idx);
                const pt = proj(tf.position);
                const r = Math.max(12, tf.radius * scale);
                const pal = M.languagePalette(mod.primaryLanguage, dark);
                const isSel = selection && selection.kind === 'module' && selection.id === mod.id;
                const grad = ctx.createRadialGradient(pt.x - r * 0.25, pt.y - r * 0.25, r * 0.12, pt.x, pt.y, r);
                grad.addColorStop(0, pal.core);
                grad.addColorStop(0.78, pal.membrane);
                grad.addColorStop(1, pal.rim);
                ctx.globalAlpha = isSel ? 0.35 : 0.78;
                ctx.fillStyle = grad;
                ctx.beginPath();
                ctx.arc(pt.x, pt.y, r, 0, Math.PI * 2);
                ctx.fill();
                ctx.globalAlpha = 0.95;
                ctx.strokeStyle = pal.rim;
                ctx.lineWidth = isSel ? 2.5 : 1.2;
                ctx.stroke();
                hitTargets.push({ x: pt.x, y: pt.y, r: r, hit: { kind: 'module', id: mod.id, item: mod } });

                if (labelsVisible) {
                    ctx.fillStyle = dark ? '#e4f7f5' : '#0f2d38';
                    ctx.font = '11px -apple-system, sans-serif';
                    ctx.textAlign = 'center';
                    ctx.fillText(mod.name, pt.x, pt.y + r + 13);
                }
            });

            // Playback active pulses (minimal 2D representation)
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
            ctx.restore();
        }

        canvas.addEventListener('click', function (ev) {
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
            if (callbacks.onSelect) callbacks.onSelect(null);
        });

        const ro = typeof ResizeObserver === 'function' ? new ResizeObserver(function () { draw(); }) : null;
        if (ro) ro.observe(host);

        return {
            setData: function (nextModel, nextLayout) {
                model = nextModel; layout = nextLayout; idx = M.indexModel(model); draw();
            },
            setSelection: function (sel) { selection = sel; draw(); },
            setPlaybackState: function (pb, cmp) { playback = pb; comparison = cmp; draw(); },
            setLabelsVisible: function (vis) { labelsVisible = Boolean(vis); draw(); },
            setCamera: function () {},
            fitCamera: function () { draw(); },
            setTheme: function () { draw(); },
            pause: function () {},
            resume: function () { draw(); },
            resize: function () { draw(); },
            getStats: function () {
                return {
                    webglAvailable: false,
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
                if (canvas.parentElement) canvas.parentElement.removeChild(canvas);
            }
        };
    }

    /**
     * Create the full Three.js Biological Material 3D Scene (DEC-012).
     * @param {HTMLElement} host
     * @param {{ onSelect?: (hit: any) => void, onCameraChange?: (cam: any) => void }} callbacks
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
        const labelLayer = document.createElement('div');
        labelLayer.className = 'organism-labels-layer';
        labelLayer.setAttribute('aria-hidden', 'true');
        host.appendChild(labelLayer);

        const scene = new THREE.Scene();
        const camera = new THREE.PerspectiveCamera(45, 1, 0.2, 2400);
        camera.position.set(0, 20, 52);

        const controls = new THREE.OrbitControls(camera, renderer.domElement);
        controls.enableDamping = true;
        controls.dampingFactor = 0.08;
        controls.minDistance = 2.2;
        controls.maxDistance = 600;
        controls.rotateSpeed = 0.72;
        controls.zoomSpeed = 0.95;

        // Biological microscopy lighting rig: cool cyan rim + warm subsurface key + soft ambient.
        const hemiLight = new THREE.HemisphereLight(0xbef5ee, 0x102536, 1.15);
        const keyLight = new THREE.DirectionalLight(0xfff1dc, 1.25);
        keyLight.position.set(32, 48, 36);
        const rimLight = new THREE.DirectionalLight(0x52e5dc, 0.85);
        rimLight.position.set(-42, -18, -34);
        scene.add(hemiLight, keyLight, rimLight);

        // Root scene groups
        const worldGroup = new THREE.Group();
        const organGroup = new THREE.Group();
        const vesselGroup = new THREE.Group();
        const fileVesselGroup = new THREE.Group();
        const overlayGroup = new THREE.Group();
        worldGroup.add(vesselGroup, fileVesselGroup, organGroup, overlayGroup);
        scene.add(worldGroup);

        // Shared organic templates for instanced layers (keeps draw calls low for 100k LOC!).
        const sharedCellGeom = createOrganicGeometry(THREE, 17, 2, 0.11, 1.24);
        const sharedOrganelleGeom = createOrganicGeometry(THREE, 41, 1, 0.09, 1.14);
        const sharedPortGeom = new THREE.TorusGeometry(0.28, 0.09, 10, 18);
        const sharedSphereGeom = new THREE.SphereGeometry(0.32, 14, 12);
        const sharedDiamondGeom = new THREE.OctahedronGeometry(0.38, 0);
        const sharedRippleGeom = new THREE.TorusGeometry(0.65, 0.045, 8, 28);
        const sharedStasisGeom = new THREE.TorusGeometry(0.75, 0.075, 10, 30);
        const sharedErrorGeom = createOrganicGeometry(THREE, 99, 1, 0.24, 1.0);
        const sharedBeaconGeom = new THREE.ConeGeometry(0.28, 1.4, 6);

        const cellMaterial = new THREE.MeshPhongMaterial({
            color: 0xffffff,
            emissive: 0x0b2a30,
            shininess: 48,
            transparent: true,
            opacity: 0.86
        });
        const organelleMaterial = new THREE.MeshPhongMaterial({
            color: 0xffffff,
            emissive: 0x1d4a52,
            shininess: 68,
            transparent: true,
            opacity: 0.94
        });
        const portMaterial = new THREE.MeshPhongMaterial({
            color: 0x62ffe8,
            emissive: 0x26b5a5,
            shininess: 72,
            transparent: true,
            opacity: 0.94
        });

        const MAX_FILES = 1500;
        const MAX_FUNCTIONS = 2800;
        const MAX_PORTS = 600;
        const fileInstanced = new THREE.InstancedMesh(sharedCellGeom, cellMaterial, MAX_FILES);
        fileInstanced.setColorAt(0, new THREE.Color(0xffffff));
        fileInstanced.count = 0;
        fileInstanced.frustumCulled = false;
        fileInstanced.renderOrder = 1;
        const fnInstanced = new THREE.InstancedMesh(sharedOrganelleGeom, organelleMaterial, MAX_FUNCTIONS);
        fnInstanced.setColorAt(0, new THREE.Color(0xffffff));
        fnInstanced.count = 0;
        fnInstanced.frustumCulled = false;
        fnInstanced.renderOrder = 2;
        const portInstanced = new THREE.InstancedMesh(sharedPortGeom, portMaterial, MAX_PORTS);
        portInstanced.setColorAt(0, new THREE.Color(0x62ffe8));
        portInstanced.count = 0;
        portInstanced.frustumCulled = false;
        portInstanced.renderOrder = 4;
        worldGroup.add(fileInstanced, fnInstanced, portInstanced);

        // Ambient floating extracellular micro-vesicles
        const glowTexture = createSoftGlowTexture(THREE);
        const dustCount = 260;
        const dustPos = new Float32Array(dustCount * 3);
        for (let i = 0; i < dustCount; i++) {
            dustPos[i * 3] = (M.hashUnit('dust', i * 3) - 0.5) * 160;
            dustPos[i * 3 + 1] = (M.hashUnit('dust', i * 3 + 1) - 0.5) * 110;
            dustPos[i * 3 + 2] = (M.hashUnit('dust', i * 3 + 2) - 0.5) * 160;
        }
        const dustGeom = new THREE.BufferGeometry();
        dustGeom.setAttribute('position', new THREE.BufferAttribute(dustPos, 3));
        const dustMat = new THREE.PointsMaterial({
            size: 1.3,
            map: glowTexture,
            transparent: true,
            opacity: 0.34,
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
        let labelsVisible = true;
        let hoveredHitKey = '';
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

        /** @type {Map<string, { mesh: any, mat: any, mod: any, tf: any, basePal: any }>} */
        const organMeshes = new Map();
        /** @type {Map<string, { obj: any, vessel: any, curve: any, isInferred: boolean }>} */
        const vesselObjects = new Map();
        /** @type {Map<string, { obj: any, dep: any, curve: any, isInferred: boolean }>} */
        const fileVesselObjects = new Map();
        /** @type {any[]} */
        const overlayPickables = [];
        /** @type {HTMLElement[]} */
        const labelPool = [];

        const dummy = new THREE.Object3D();
        const tmpColor = new THREE.Color();
        const tmpVec = new THREE.Vector3();
        const raycaster = new THREE.Raycaster();
        const pointerNdc = new THREE.Vector2();
        let pointerDownPos = { x: 0, y: 0 };

        function applyTheme() {
            const dark = isDarkTheme();
            scene.fog = new THREE.FogExp2(dark ? 0x061018 : 0xe9f2f5, dark ? 0.0036 : 0.0024);
            hemiLight.color.setHex(dark ? 0xbef5ee : 0xffffff);
            hemiLight.groundColor.setHex(dark ? 0x0c2233 : 0xb5d1db);
            hemiLight.intensity = dark ? 1.15 : 1.35;
            dustMat.color.setHex(dark ? 0x6ceee0 : 0x268996);
            dustMat.opacity = dark ? 0.34 : 0.22;
            dustMat.blending = dark ? THREE.AdditiveBlending : THREE.NormalBlending;
            cellMaterial.emissive.setHex(dark ? 0x0d2b33 : 0x223f48);
            organelleMaterial.emissive.setHex(dark ? 0x1a4d57 : 0x245660);

            organMeshes.forEach(function (entry) {
                const pal = M.languagePalette(entry.mod.primaryLanguage, dark);
                entry.basePal = pal;
                entry.mat.uniforms.uCoreColor.value.set(pal.core);
                entry.mat.uniforms.uMembraneColor.value.set(pal.membrane);
                entry.mat.uniforms.uRimColor.value.set(pal.rim);
                entry.mat.uniforms.uExciteColor.value.set(dark ? '#4ef7e2' : '#0b9b8a');
                entry.mat.uniforms.uWaitColor.value.set(dark ? '#f5b856' : '#c27b14');
                entry.mat.uniforms.uDark.value = dark ? 1.0 : 0.0;
            });
            refreshVesselTheme();
            rebuildOverlay();
        }

        function refreshVesselTheme() {
            const dark = isDarkTheme();
            vesselObjects.forEach(function (entry) {
                if (entry.isInferred) {
                    entry.obj.material.color.setHex(dark ? 0x89d2f2 : 0x357b9e);
                } else {
                    entry.obj.material.color.setHex(dark ? 0x39cfc2 : 0x12877d);
                    if (entry.obj.material.emissive) entry.obj.material.emissive.setHex(dark ? 0x0d4f4c : 0x093a36);
                }
            });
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
                if (!keepSharedGeom && child.geometry && child.geometry !== sharedSphereGeom &&
                    child.geometry !== sharedDiamondGeom && child.geometry !== sharedRippleGeom &&
                    child.geometry !== sharedStasisGeom && child.geometry !== sharedErrorGeom &&
                    child.geometry !== sharedBeaconGeom) {
                    child.geometry.dispose();
                }
                if (child.material) {
                    if (Array.isArray(child.material)) child.material.forEach(function (m) { m.dispose(); });
                    else child.material.dispose();
                }
            }
        }

        function rebuildOrganismMeshes() {
            clearGroup(organGroup, false);
            clearGroup(vesselGroup, false);
            clearGroup(fileVesselGroup, false);
            organMeshes.clear();
            vesselObjects.clear();
            fileVesselObjects.clear();
            activeFileList = [];
            activeFnList = [];
            activePortList = [];
            fileInstanced.count = 0;
            fnInstanced.count = 0;
            portInstanced.count = 0;
            lastLodSignature = '';

            if (!model) return;
            const dark = isDarkTheme();

            // 1. Organ membranes (each organically contoured with custom Fresnel biological shader)
            const portEntries = [];
            (model.modules || []).forEach(function (mod) {
                const tf = M.resolveNodeTransform(mod, 'module', model, layout, idx);
                const seed = M.hashString(mod.id);
                const geom = createOrganicGeometry(THREE, seed, 3, 0.088, 1.0);
                const pal = M.languagePalette(mod.primaryLanguage, dark);
                const mat = createBiologicalMembraneMaterial(THREE, pal, (seed % 628) * 0.01, dark);
                const mesh = new THREE.Mesh(geom, mat);
                mesh.position.set(tf.position.x, tf.position.y, tf.position.z);
                mesh.scale.setScalar(tf.radius);
                mesh.renderOrder = 3;
                mesh.userData = { hitKind: 'module', id: mod.id, item: mod };
                organGroup.add(mesh);
                organMeshes.set(mod.id, { mesh: mesh, mat: mat, mod: mod, tf: tf, basePal: pal });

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
                        x: tf.position.x + nx * dist,
                        y: tf.position.y + ny * dist,
                        z: tf.position.z + nz * dist,
                        nx: nx, ny: ny, nz: nz,
                        scale: Math.max(0.7, Math.min(1.5, tf.radius * 0.22)),
                        idx: epIdx
                    });
                });
            });

            // Populate instanced entry ports
            const portCount = Math.min(MAX_PORTS, portEntries.length);
            activePortList = portEntries.slice(0, portCount);
            const upVec = new THREE.Vector3(0, 0, 1);
            const normVec = new THREE.Vector3();
            for (let i = 0; i < portCount; i++) {
                const pe = activePortList[i];
                dummy.position.set(pe.x, pe.y, pe.z);
                normVec.set(pe.nx, pe.ny, pe.nz).normalize();
                dummy.quaternion.setFromUnitVectors(upVec, normVec);
                dummy.scale.setScalar(pe.scale);
                dummy.updateMatrix();
                portInstanced.setMatrixAt(i, dummy.matrix);
                tmpColor.set(pe.ep.kind === 'main' ? '#5efce8' : '#7ae8ff');
                portInstanced.setColorAt(i, tmpColor);
            }
            portInstanced.count = portCount;
            portInstanced.instanceMatrix.needsUpdate = true;
            if (portInstanced.instanceColor) portInstanced.instanceColor.needsUpdate = true;

            // 2. Aggregated Organ-to-Organ Dependency Vessels (curved organic tubes & dashed capillaries)
            (model.moduleVessels || []).forEach(function (vessel) {
                const srcMod = idx.modulesById.get(vessel.sourceModuleId);
                const dstMod = idx.modulesById.get(vessel.targetModuleId);
                if (!srcMod || !dstMod) return;
                const tfA = M.resolveNodeTransform(srcMod, 'module', model, layout, idx);
                const tfB = M.resolveNodeTransform(dstMod, 'module', model, layout, idx);
                const curve = buildOrganicCurve(THREE, tfA.position, tfB.position, vessel.id, 0.22);
                const isInferred = vessel.confidence === 'inferred';
                /** @type {any} */ let obj;
                if (isInferred) {
                    obj = buildDashedCapillary(THREE, curve, dark ? 0x89d2f2 : 0x357b9e, 0.62);
                } else {
                    const rad = M.vesselRadius(vessel.distinctLineCount);
                    const tubeGeom = new THREE.TubeGeometry(curve, 20, rad, 8, false);
                    const tubeMat = new THREE.MeshPhongMaterial({
                        color: dark ? 0x39cfc2 : 0x12877d,
                        emissive: dark ? 0x0d4f4c : 0x093a36,
                        shininess: 52,
                        transparent: true,
                        opacity: 0.64,
                        depthWrite: false
                    });
                    obj = new THREE.Mesh(tubeGeom, tubeMat);
                }
                obj.userData = { hitKind: 'vessel', id: vessel.id, item: vessel };
                vesselGroup.add(obj);
                vesselObjects.set(vessel.id, { obj: obj, vessel: vessel, curve: curve, isInferred: isInferred });
            });

            updateLOD(true);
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
         * Update distance-based LOD: populates instanced file cells, function organelles,
         * and expanded file-to-file vessels only for close or selected organs (REQ-002).
         * @param {boolean=} force
         */
        function updateLOD(force) {
            if (!model || !idx) return;
            const now = performance.now();
            if (!force && now - lastLodCheckMs < 140) return;
            lastLodCheckMs = now;

            const selModId = getSelectedModuleId();
            const activeMods = getActiveHighlightModuleIds();
            const lod = M.computeLOD(
                { x: camera.position.x, y: camera.position.y, z: camera.position.z },
                model,
                layout,
                selModId,
                { maxFileCells: MAX_FILES, maxFunctionCells: MAX_FUNCTIONS, maxFileVessels: 320, activeModuleIds: activeMods }
            );

            const sig = selModId + '|' + lod.showFileIds.size + '|' + lod.showFunctionIds.size + '|' + lod.showFileDepIds.size + '|' +
                Array.from(lod.showFileIds).slice(0, 8).join(',');
            if (!force && sig === lastLodSignature) return;
            lastLodSignature = sig;

            const dark = isDarkTheme();

            // Populate visible file cells (InstancedMesh)
            /** @type {any[]} */
            const nextFiles = [];
            (model.files || []).forEach(function (file) {
                if (lod.showFileIds.has(file.id) && nextFiles.length < MAX_FILES) {
                    nextFiles.push(file);
                }
            });
            activeFileList = nextFiles;
            for (let i = 0; i < nextFiles.length; i++) {
                const file = nextFiles[i];
                const tf = M.resolveNodeTransform(file, 'file', model, layout, idx);
                const seed = M.hashString(file.id);
                dummy.position.set(tf.position.x, tf.position.y, tf.position.z);
                dummy.rotation.set((seed % 100) * 0.06, ((seed >>> 5) % 100) * 0.06, 0);
                dummy.scale.setScalar(tf.radius);
                dummy.updateMatrix();
                fileInstanced.setMatrixAt(i, dummy.matrix);
                const pal = M.languagePalette(file.language, dark);
                tmpColor.set(pal.membrane);
                fileInstanced.setColorAt(i, tmpColor);
            }
            fileInstanced.count = nextFiles.length;
            fileInstanced.instanceMatrix.needsUpdate = true;
            if (fileInstanced.instanceColor) fileInstanced.instanceColor.needsUpdate = true;

            // Populate visible function organelles (InstancedMesh)
            /** @type {any[]} */
            const nextFns = [];
            (model.functions || []).forEach(function (fn) {
                if (lod.showFunctionIds.has(fn.id) && nextFns.length < MAX_FUNCTIONS) {
                    nextFns.push(fn);
                }
            });
            activeFnList = nextFns;
            for (let j = 0; j < nextFns.length; j++) {
                const fn = nextFns[j];
                const tfFn = M.resolveNodeTransform(fn, 'function', model, layout, idx);
                dummy.position.set(tfFn.position.x, tfFn.position.y, tfFn.position.z);
                dummy.rotation.set(0, (M.hashString(fn.enclosingType || fn.id) % 314) * 0.02, 0);
                dummy.scale.setScalar(tfFn.radius);
                dummy.updateMatrix();
                fnInstanced.setMatrixAt(j, dummy.matrix);
                const palFn = M.languagePalette(fn.language, dark);
                tmpColor.set(fn.isEntryPoint ? '#78ffea' : palFn.rim);
                fnInstanced.setColorAt(j, tmpColor);
            }
            fnInstanced.count = nextFns.length;
            fnInstanced.instanceMatrix.needsUpdate = true;
            if (fnInstanced.instanceColor) fnInstanced.instanceColor.needsUpdate = true;

            // Expand file-to-file vessels for selected or closely approached organs (REQ-002).
            clearGroup(fileVesselGroup, false);
            fileVesselObjects.clear();
            (model.fileDependencies || []).forEach(function (dep) {
                if (!lod.showFileDepIds.has(dep.id)) return;
                const srcF = idx.filesById.get(dep.sourceFileId);
                const dstF = idx.filesById.get(dep.targetFileId);
                if (!srcF || !dstF) return;
                const tfA = M.resolveNodeTransform(srcF, 'file', model, layout, idx);
                const tfB = M.resolveNodeTransform(dstF, 'file', model, layout, idx);
                const curve = buildOrganicCurve(THREE, tfA.position, tfB.position, dep.id, 0.25);
                const isInf = dep.confidence === 'inferred';
                /** @type {any} */ let obj;
                if (isInf) {
                    obj = buildDashedCapillary(THREE, curve, dark ? 0x9ce2ff : 0x267599, 0.72);
                } else {
                    const g = new THREE.TubeGeometry(curve, 14, 0.048, 6, false);
                    const m = new THREE.MeshPhongMaterial({
                        color: dark ? 0x62f2e0 : 0x0d8a7e,
                        emissive: dark ? 0x125e57 : 0x073b36,
                        transparent: true,
                        opacity: 0.78,
                        depthWrite: false
                    });
                    obj = new THREE.Mesh(g, m);
                }
                obj.userData = { hitKind: 'fileDependency', id: dep.id, item: dep };
                fileVesselGroup.add(obj);
                fileVesselObjects.set(dep.id, { obj: obj, dep: dep, curve: curve, isInferred: isInf });
            });

            // Dim aggregated module vessels connected to the selected organ when file-level vessels expand
            vesselObjects.forEach(function (entry) {
                const touchesSel = selModId && (entry.vessel.sourceModuleId === selModId || entry.vessel.targetModuleId === selModId);
                const isSelVessel = selection && selection.kind === 'vessel' && selection.id === entry.vessel.id;
                if (isSelVessel) {
                    entry.obj.material.opacity = 0.96;
                } else if (touchesSel && fileVesselObjects.size > 0) {
                    entry.obj.material.opacity = entry.isInferred ? 0.22 : 0.2;
                } else {
                    entry.obj.material.opacity = entry.isInferred ? 0.58 : 0.62;
                }
            });
        }

        /**
         * Rebuild dynamic execution pulses, message send/receive indicators, retry ripples,
         * waiting stasis halos, persistent error spores, and two-trace comparison visuals
         * without touching the underlying organism geometry (REQ-003, REQ-005, REQ-006).
         */
        function rebuildOverlay() {
            clearGroup(overlayGroup, true);
            overlayPickables.length = 0;
            overlayGroup.renderOrder = 5;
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
             * Add a causal traveling pulse vesicle + luminous organic strand.
             * Run A uses smooth sphere + solid strand; Run B uses diamond octahedron + dashed strand (REQ-006).
             * @param {any} pulse
             * @param {'single'|'A'|'B'} lane
             */
            function addPulseVisual(pulse, lane) {
                const dstPt = M.resolveTargetPoint(pulse.target, model, layout, idx);
                if (!dstPt) return;
                const srcPt = M.resolveTargetPoint(pulse.sourceTarget, model, layout, idx) || dstPt;
                const colorHex = lane === 'B' ? colorRunB : colorRunA;
                const isDashed = lane === 'B';
                const curve = buildOrganicCurve(THREE, srcPt.position, dstPt.position, pulse.id + ':' + lane, 0.28);

                // Causal synaptic pathway filament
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

                // Traveling bioluminescent pulse vesicle (sphere for Run A/single, diamond octahedron for Run B!)
                const tPos = curve.getPoint(Math.max(0, Math.min(1, pulse.progress || 0)));
                const geom = lane === 'B' ? sharedDiamondGeom : sharedSphereGeom;
                const mat = new THREE.MeshBasicMaterial({ color: colorHex });
                const vesicle = new THREE.Mesh(geom, mat);
                vesicle.position.copy(tPos);
                const pulseScale = pulse.isRetry ? 1.35 : 1.05;
                vesicle.scale.setScalar(pulseScale);
                vesicle.userData = { hitKind: 'span', id: pulse.spanKey, side: lane, item: pulse };
                overlayGroup.add(vesicle);
                overlayPickables.push(vesicle);

                // Explicitly linked retry attempt: expanding concentric bioluminescent ripple rings!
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
             * Add calm translucent amber/teal stasis halo around explicitly recorded markview.wait cells.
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
             * Add separate visual indicators for messageSend vs messageReceive events (REQ-005).
             * Connected ONLY when connectedMessagePairs supports it (already handled via addPulseVisual).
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
                    overlayGroup.add(marker);
                });
            }

            /**
             * Add persistent crimson inflammatory spore markers for recorded errors (REQ-005).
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
                // Run A pulses (smooth spheres + solid teal strands)
                (comparisonState.runA.activePulses || []).forEach(function (p) { addPulseVisual(p, 'A'); });
                // Run B pulses (faceted diamonds + dashed amber strands)
                (comparisonState.runB.activePulses || []).forEach(function (p) { addPulseVisual(p, 'B'); });
                (comparisonState.runA.activeWaitingSpans || []).forEach(function (w) { addWaitStasis(w, 'A'); });
                (comparisonState.runB.activeWaitingSpans || []).forEach(function (w) { addWaitStasis(w, 'B'); });
                addMessageIndicators(comparisonState.runA.messageEvents, 'A');
                addMessageIndicators(comparisonState.runB.messageEvents, 'B');
                addErrorSpores(comparisonState.runA.errorMarkers, 'A');
                addErrorSpores(comparisonState.runB.errorMarkers, 'B');

                // Shared step braided glow halos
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

                // Clickable pulsing divergence beacon flares (REQ-006)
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
         * Sync organ membrane shader uniforms (selection transparency, hover, bioluminescent excitation, stasis).
         * @param {number} elapsedSec
         * @param {number} dtSec
         */
        function updateOrganShaders(elapsedSec, dtSec) {
            const reduced = prefersReducedMotion();
            const selModId = getSelectedModuleId();
            const hasPlayback = Boolean(playbackState || comparisonState);
            const lerpRate = Math.min(1, dtSec * 8);

            organMeshes.forEach(function (entry, modId) {
                const u = entry.mat.uniforms;
                u.uTime.value = reduced ? 0 : elapsedSec;
                u.uBreath.value = reduced ? 0 : 1;

                const targetSel = selModId === modId ? 1 : 0;
                const targetHover = hoveredHitKey === ('module:' + modId) ? 1 : 0;
                u.uSelected.value += (targetSel - u.uSelected.value) * lerpRate;
                u.uHovered.value += (targetHover - u.uHovered.value) * lerpRate;

                let excite = 0;
                let wait = 0;
                let exciteCol = isDarkTheme() ? '#4ef7e2' : '#0b9b8a';
                if (comparisonState) {
                    const hA = comparisonState.runA.targetHighlights['module:' + modId];
                    const hB = comparisonState.runB.targetHighlights['module:' + modId];
                    const exA = hA ? hA.excite : 0;
                    const exB = hB ? hB.excite : 0;
                    excite = Math.max(exA, exB);
                    wait = Math.max(hA ? hA.wait : 0, hB ? hB.wait : 0);
                    if (exA > 0 && exB > 0) exciteCol = isDarkTheme() ? '#9cf6cc' : '#1f7a6d';
                    else if (exB > exA) exciteCol = isDarkTheme() ? '#ff9d47' : '#c9560a';
                    else exciteCol = isDarkTheme() ? '#38e8d5' : '#0b8f82';
                } else if (playbackState) {
                    const h = playbackState.targetHighlights['module:' + modId];
                    if (h) {
                        excite = h.excite || 0;
                        wait = h.wait || 0;
                    }
                }
                u.uExcite.value += (excite - u.uExcite.value) * Math.min(1, dtSec * 12);
                u.uWait.value += (wait - u.uWait.value) * Math.min(1, dtSec * 10);
                u.uExciteColor.value.set(exciteCol);

                const shouldDim = (selModId && selModId !== modId) || (hasPlayback && excite < 0.05 && wait < 0.05);
                const targetDim = shouldDim ? 0.52 : 0;
                u.uDim.value += (targetDim - u.uDim.value) * lerpRate;
            });

            // Subtle excitation tinting on visible instanced file cells and function organelles
            if (activeFileList.length > 0 && fileInstanced.instanceColor) {
                const dark = isDarkTheme();
                for (let i = 0; i < activeFileList.length; i++) {
                    const file = activeFileList[i];
                    const isSelFile = selection && selection.kind === 'file' && selection.id === file.id;
                    const hSingle = playbackState && playbackState.targetHighlights['file:' + file.id];
                    const hA = comparisonState && comparisonState.runA.targetHighlights['file:' + file.id];
                    const hB = comparisonState && comparisonState.runB.targetHighlights['file:' + file.id];
                    if (isSelFile) {
                        tmpColor.set('#ffffff');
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
                const dark = isDarkTheme();
                for (let j = 0; j < activeFnList.length; j++) {
                    const fn = activeFnList[j];
                    const isSelFn = selection && selection.kind === 'function' && selection.id === fn.id;
                    const hS = playbackState && playbackState.targetHighlights['function:' + fn.id];
                    const hA = comparisonState && comparisonState.runA.targetHighlights['function:' + fn.id];
                    const hB = comparisonState && comparisonState.runB.targetHighlights['function:' + fn.id];
                    if (isSelFn) {
                        tmpColor.set('#ffffff');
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
         * Project 3D organ / selected-element labels onto the 2D HTML overlay layer.
         */
        function updateProjectedLabels() {
            if (!labelsVisible || !model || !(model.modules || []).length) {
                labelLayer.hidden = true;
                return;
            }
            labelLayer.hidden = false;
            const w = host.clientWidth || 1;
            const h = host.clientHeight || 1;
            const selModId = getSelectedModuleId();
            let used = 0;

            /**
             * @param {string} text
             * @param {{ x: number, y: number, z: number }} pos
             * @param {string} extraClass
             */
            function placeLabel(text, pos, extraClass) {
                tmpVec.set(pos.x, pos.y, pos.z);
                tmpVec.project(camera);
                if (tmpVec.z < -1 || tmpVec.z > 1) return;
                const sx = (tmpVec.x * 0.5 + 0.5) * w;
                const sy = (-tmpVec.y * 0.5 + 0.5) * h;
                if (sx < -60 || sx > w + 60 || sy < -30 || sy > h + 30) return;

                let chip = labelPool[used];
                if (!chip) {
                    chip = document.createElement('span');
                    labelPool.push(chip);
                    labelLayer.appendChild(chip);
                }
                chip.className = 'organism-label' + (extraClass ? ' ' + extraClass : '');
                chip.textContent = text;
                chip.style.transform = 'translate3d(' + Math.round(sx) + 'px,' + Math.round(sy) + 'px,0) translate(-50%,-100%)';
                chip.hidden = false;
                used += 1;
            }

            // Organ labels (up to 48 nearest/prominent organs to stay crisp on huge repos)
            const mods = (model.modules || []).slice(0, 48);
            mods.forEach(function (mod) {
                const entry = organMeshes.get(mod.id);
                if (!entry) return;
                const p = { x: entry.tf.position.x, y: entry.tf.position.y + entry.tf.radius * 1.08, z: entry.tf.position.z };
                placeLabel(mod.name, p, selModId === mod.id ? 'is-selected' : '');
            });

            // If an organ is selected, also show labels for up to 16 of its file cells
            if (selModId) {
                const files = (idx.filesByModule.get(selModId) || []).slice(0, 16);
                files.forEach(function (file) {
                    const tf = M.resolveNodeTransform(file, 'file', model, layout, idx);
                    placeLabel(file.name, { x: tf.position.x, y: tf.position.y + tf.radius * 1.1, z: tf.position.z }, 'is-cell');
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
         * overlay markers -> function organelles -> file cells -> entry ports -> vessels -> organs.
         * @param {PointerEvent} ev
         */
        function pickAtPointer(ev) {
            const rect = renderer.domElement.getBoundingClientRect();
            if (!rect.width || !rect.height) return null;
            pointerNdc.x = ((ev.clientX - rect.left) / rect.width) * 2 - 1;
            pointerNdc.y = -((ev.clientY - rect.top) / rect.height) * 2 + 1;
            raycaster.setFromCamera(pointerNdc, camera);
            raycaster.params.Line.threshold = 0.45;

            // 1. Execution markers (error spores, divergence beacons, pulses)
            if (overlayPickables.length) {
                const ovHits = raycaster.intersectObjects(overlayPickables, false);
                if (ovHits.length) {
                    const u = ovHits[0].object.userData;
                    return { kind: u.hitKind, id: u.id, side: u.side || null, item: u.item };
                }
            }
            // 2. Entry ports
            if (portInstanced.count > 0) {
                const pHits = raycaster.intersectObject(portInstanced, false);
                if (pHits.length && typeof pHits[0].instanceId === 'number') {
                    const pe = activePortList[pHits[0].instanceId];
                    if (pe) return { kind: 'entryPoint', id: pe.ep.id, item: Object.assign({ moduleId: pe.mod.id }, pe.ep) };
                }
            }
            // 3. Function organelles (when revealed inside selected/close organ)
            if (fnInstanced.count > 0) {
                const fnHits = raycaster.intersectObject(fnInstanced, false);
                if (fnHits.length && typeof fnHits[0].instanceId === 'number') {
                    const fn = activeFnList[fnHits[0].instanceId];
                    if (fn) return { kind: 'function', id: fn.id, item: fn };
                }
            }
            // 4. File cells
            if (fileInstanced.count > 0) {
                const fHits = raycaster.intersectObject(fileInstanced, false);
                if (fHits.length && typeof fHits[0].instanceId === 'number') {
                    const file = activeFileList[fHits[0].instanceId];
                    if (file) return { kind: 'file', id: file.id, item: file };
                }
            }
            // 5. Expanded file-to-file vessels
            if (fileVesselGroup.children.length) {
                const fvHits = raycaster.intersectObjects(fileVesselGroup.children, false);
                if (fvHits.length) {
                    const fd = fvHits[0].object.userData;
                    return { kind: 'fileDependency', id: fd.id, item: fd.item };
                }
            }
            // 6. Aggregated organ-to-organ vessels
            if (vesselGroup.children.length) {
                const vHits = raycaster.intersectObjects(vesselGroup.children, false);
                if (vHits.length) {
                    const vd = vHits[0].object.userData;
                    return { kind: 'vessel', id: vd.id, item: vd.item };
                }
            }
            // 7. Organ membranes
            if (organGroup.children.length) {
                const oHits = raycaster.intersectObjects(organGroup.children, false);
                if (oHits.length) {
                    const od = oHits[0].object.userData;
                    return { kind: 'module', id: od.id, item: od.item };
                }
            }
            return null;
        }

        renderer.domElement.addEventListener('pointerdown', function (ev) {
            pointerDownPos = { x: ev.clientX, y: ev.clientY };
        });

        renderer.domElement.addEventListener('pointerup', function (ev) {
            const dx = ev.clientX - pointerDownPos.x;
            const dy = ev.clientY - pointerDownPos.y;
            if (dx * dx + dy * dy > 25) return; // Dragged orbit, not a click
            const hit = pickAtPointer(ev);
            if (callbacks.onSelect) callbacks.onSelect(hit);
        });

        renderer.domElement.addEventListener('pointermove', function (ev) {
            if (ev.buttons) return;
            const hit = pickAtPointer(ev);
            hoveredHitKey = hit ? (hit.kind + ':' + hit.id) : '';
            renderer.domElement.style.cursor = hit ? 'pointer' : 'grab';
        });

        controls.addEventListener('end', function () {
            if (suppressCameraNotify || !callbacks.onCameraChange) return;
            callbacks.onCameraChange({
                position: { x: round3(camera.position.x), y: round3(camera.position.y), z: round3(camera.position.z) },
                target: { x: round3(controls.target.x), y: round3(controls.target.y), z: round3(controls.target.z) },
                fov: round3(camera.fov)
            });
        });

        /** @param {number} n */
        function round3(n) { return Math.round(n * 1000) / 1000; }

        function fitCamera() {
            if (!model) return;
            const bounds = M.computeBounds(model, layout, idx);
            const fovRad = (camera.fov * Math.PI) / 180;
            const dist = Math.max(14, (bounds.radius / Math.sin(fovRad * 0.5)) * 1.18);
            suppressCameraNotify = true;
            controls.target.set(bounds.center.x, bounds.center.y, bounds.center.z);
            camera.position.set(bounds.center.x + dist * 0.24, bounds.center.y + dist * 0.34, bounds.center.z + dist * 0.92);
            controls.update();
            suppressCameraNotify = false;
            updateLOD(true);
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
            suppressCameraNotify = true;
            camera.position.set(Number(cam.position.x) || 0, Number(cam.position.y) || 20, Number(cam.position.z) || 52);
            controls.target.set(Number(cam.target.x) || 0, Number(cam.target.y) || 0, Number(cam.target.z) || 0);
            if (cam.fov && Number(cam.fov) >= 20 && Number(cam.fov) <= 95) {
                camera.fov = Number(cam.fov);
                camera.updateProjectionMatrix();
            }
            controls.update();
            suppressCameraNotify = false;
            updateLOD(true);
        }

        function tick(nowMs) {
            if (disposed || paused) return;
            rafId = requestAnimationFrame(tick);
            const dtMs = Math.max(1, Math.min(100, nowMs - lastFrameMs));
            lastFrameMs = nowMs;
            fpsSmooth = fpsSmooth * 0.9 + (1000 / dtMs) * 0.1;

            controls.update();
            const elapsedSec = nowMs * 0.001;
            if (!prefersReducedMotion()) {
                dustPoints.rotation.y = elapsedSec * 0.014;
                dustPoints.rotation.x = Math.sin(elapsedSec * 0.009) * 0.04;
            }
            updateOrganShaders(elapsedSec, dtMs * 0.001);
            updateLOD(false);
            renderer.render(scene, camera);
            updateProjectedLabels();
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
                rebuildOrganismMeshes();
                rebuildOverlay();
            },
            setSelection: function (sel) {
                selection = sel;
                updateLOD(true);
            },
            setPlaybackState: function (pb, cmp) {
                playbackState = pb;
                comparisonState = cmp;
                rebuildOverlay();
                updateLOD(false);
            },
            setLabelsVisible: function (vis) {
                labelsVisible = Boolean(vis);
                updateProjectedLabels();
            },
            setCamera: setCamera,
            fitCamera: fitCamera,
            setTheme: applyTheme,
            pause: pause,
            resume: resume,
            resize: resize,
            getStats: function () {
                return {
                    webglAvailable: true,
                    drawCalls: renderer.info && renderer.info.render ? renderer.info.render.calls : 0,
                    fps: Math.round(fpsSmooth),
                    visibleModules: organMeshes.size,
                    visibleFiles: fileInstanced.count,
                    visibleFunctions: fnInstanced.count
                };
            },
            dispose: function () {
                disposed = true;
                pause();
                if (ro) ro.disconnect();
                controls.dispose();
                clearGroup(organGroup, false);
                clearGroup(vesselGroup, false);
                clearGroup(fileVesselGroup, false);
                clearGroup(overlayGroup, true);
                sharedCellGeom.dispose();
                sharedOrganelleGeom.dispose();
                sharedPortGeom.dispose();
                sharedSphereGeom.dispose();
                sharedDiamondGeom.dispose();
                sharedRippleGeom.dispose();
                sharedStasisGeom.dispose();
                sharedErrorGeom.dispose();
                sharedBeaconGeom.dispose();
                cellMaterial.dispose();
                organelleMaterial.dispose();
                portMaterial.dispose();
                dustGeom.dispose();
                dustMat.dispose();
                glowTexture.dispose();
                renderer.dispose();
                if (renderer.domElement.parentElement) renderer.domElement.parentElement.removeChild(renderer.domElement);
                if (labelLayer.parentElement) labelLayer.parentElement.removeChild(labelLayer);
            }
        };
    }

    Object.assign(S, {
        loadThree: loadThree,
        createScene: createScene
    });
})(window['MVOrganismScene'] = {}, window['MVOrganism']);
