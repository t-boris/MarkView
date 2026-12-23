// Theme, shader materials and textures of the WebGL scene.
(function (/** @type {any} */ S, M) {
    'use strict';

    /** @type {any} */ const kit = S.kit = S.kit || {};


    /**
     * Detect dark theme from MarkView document attribute.
     * @returns {boolean}
     */
    function isDarkTheme() {
        return document.documentElement.getAttribute('data-theme') !== 'light';
    }
    const dermisVertexShader = [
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

    const dermisFragmentShader = [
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

    /**
     * Ultra-clean Fresnel rim-only shader for the outer translucent body dermis hull (DEC-013).
     * Almost transparent straight-on so internal organs read crisply, luminous along contour rim.
     * @param {any} THREE
     * @param {boolean} dark
     */
    function createBodyDermisMaterial(THREE, dark) {
        return new THREE.ShaderMaterial({
            uniforms: {
                uRimColor: { value: new THREE.Color(dark ? '#56e8df' : '#14838f') },
                uInnerColor: { value: new THREE.Color(dark ? '#113a4b' : '#b7dce3') },
                uOpacity: { value: 1.0 },
                uTime: { value: 0 },
                uBreath: { value: 1.0 }
            },
            vertexShader: dermisVertexShader,
            fragmentShader: dermisFragmentShader,
            transparent: true,
            depthWrite: false,
            side: THREE.DoubleSide
        });
    }

    const spineVertexShader = [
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

    const spineFragmentShader = [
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

    /**
     * Translucent ivory-pearl cartilage shader for the internal dorsal spine.
     * @param {any} THREE
     * @param {boolean} dark
     */
    function createSpineMaterial(THREE, dark) {
        return new THREE.ShaderMaterial({
            uniforms: {
                uBaseColor: { value: new THREE.Color(dark ? '#5a7899' : '#89a5c2') },
                uRimColor: { value: new THREE.Color(dark ? '#d9ecff' : '#4a6b8f') },
                uOpacity: { value: 1.0 }
            },
            vertexShader: spineVertexShader,
            fragmentShader: spineFragmentShader,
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

    const membraneVertexShader = [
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

    const membraneFragmentShader = [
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
            vertexShader: membraneVertexShader,
            fragmentShader: membraneFragmentShader,
            transparent: true,
            depthWrite: false,
            side: THREE.FrontSide
        });
    }
    Object.assign(kit, { isDarkTheme, createBodyDermisMaterial, createSpineMaterial, createSoftGlowTexture,
        createBiologicalMembraneMaterial });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
