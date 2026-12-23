// Code Organism pure model: creates `window.MVOrganism` and holds the shared scaling, layer, path and format
// helpers (REQ-002, DEC-011, DEC-012). Loaded before the other markview-organism-* files; also testable in Node.
(function (O) {
    'use strict';

    /** @typedef {{ x: number, y: number, z: number }} Vec3 */

    /** @type {string[]} */
    const FILTERABLE_LAYER_IDS = ['interface', 'core', 'transport', 'data', 'runtime', 'foundation', 'types', 'external', 'security'];
    /**
     * Layers that hold only modules. `external` and `security` also hold modules (adapters, security code), next to
     * the outside peers and the guard overlay they have always shown.
     * @type {string[]}
     */
    const MODULE_LAYER_IDS = ['interface', 'core', 'transport', 'data', 'runtime', 'foundation', 'types'];

    /** Canonical and legacy layer/system identifiers, each with its canonical filterable layer ID. */
    const LAYER_ALIASES = {
        all: 'all',
        interface: 'interface', sensory: 'interface',
        core: 'core', nervous: 'core',
        transport: 'transport', circulatory: 'transport',
        data: 'data', digestive: 'data', nutrient: 'data',
        runtime: 'runtime', muscular: 'runtime', lymphatic: 'runtime',
        foundation: 'foundation', skeletal: 'foundation',
        types: 'types', connective: 'types',
        external: 'external', adapters: 'external', respiratory: 'external',
        security: 'security', immune: 'security'
    };

    /**
     * Normalize any canonical or legacy layer/system identifier into a canonical filterable layer ID.
     * @param {string|null|undefined} raw
     * @returns {string}
     */
    function normalizeLayerId(raw) {
        const s = String(raw || '').toLowerCase().trim();
        return Object.prototype.hasOwnProperty.call(LAYER_ALIASES, s) ? LAYER_ALIASES[s] : '';
    }

    /** @param {string|string[]|Set<string>} value */
    function layerFilterItems(value) {
        if (typeof value === 'string') return [value];
        if (value instanceof Set) return Array.from(value);
        return Array.isArray(value) ? value : [];
    }

    /** @param {Set<string>} enabledSet */
    function everyLayerFilter(enabledSet) {
        FILTERABLE_LAYER_IDS.forEach(function (id) { enabledSet.add(id); });
        return { isAll: true, enabledSet: enabledSet, enabledList: FILTERABLE_LAYER_IDS.slice() };
    }

    /**
     * Normalize a single layer string, array, or Set into `{ isAll, enabledSet, enabledList }` (DEC-022).
     * @param {string|string[]|Set<string>|null|undefined} activeLayerOrSet
     */
    function normalizeLayerFilter(activeLayerOrSet) {
        /** @type {Set<string>} */
        const enabledSet = new Set();
        if (!activeLayerOrSet || activeLayerOrSet === 'all') return everyLayerFilter(enabledSet);
        let sawAll = false;
        layerFilterItems(activeLayerOrSet).forEach(function (raw) {
            const id = normalizeLayerId(raw);
            if (id === 'all') sawAll = true;
            else if (id) enabledSet.add(id);
        });
        const allEnabled = sawAll || enabledSet.size === 0 || FILTERABLE_LAYER_IDS.every(function (id) { return enabledSet.has(id); });
        if (allEnabled) return everyLayerFilter(enabledSet);
        return { isAll: false, enabledSet: enabledSet, enabledList: FILTERABLE_LAYER_IDS.filter(function (id) { return enabledSet.has(id); }) };
    }

    /**
     * Map an organ's internal system key to its canonical top-bar filter layer ID.
     * @param {string|null|undefined} system
     * @returns {string}
     */
    function systemToLayerId(system) {
        return normalizeLayerId(system) || 'core';
    }

    /**
     * Deterministically expand an inner element's 3D position outward from its parent module center
     * so dense files and functions separate cleanly for unobstructed 360-degree selection in Inside Only mode.
     * @param {{ position: Vec3, radius: number }} tf
     * @param {Vec3|null|undefined} modCenter
     * @param {number=} spread
     * @param {number=} radiusBoost
     * @returns {{ position: Vec3, radius: number }}
     */
    function expandInteriorTransform(tf, modCenter, spread, radiusBoost) {
        if (!tf || !tf.position || !modCenter) return tf;
        const s = Number.isFinite(Number(spread)) ? Number(spread) : 1.38;
        const rb = Number.isFinite(Number(radiusBoost)) ? Number(radiusBoost) : 1.26;
        return {
            position: {
                x: modCenter.x + (tf.position.x - modCenter.x) * s,
                y: modCenter.y + (tf.position.y - modCenter.y) * s,
                z: modCenter.z + (tf.position.z - modCenter.z) * s
            },
            radius: (tf.radius || 0.35) * rb
        };
    }

    /**
     * Map spatial zone identifiers to readable software-architecture placement hints.
     * @param {string|null|undefined} zone
     * @returns {string}
     */
    function zoneDisplayLabel(zone) {
        switch (String(zone || '')) {
            case 'cranial': return 'Top · Surface Entry';
            case 'dermal': return 'Outer · UI Surface';
            case 'thoracic': return 'Center · Core Cluster';
            case 'axialSpine': return 'Rear · Foundation Backbone';
            case 'visceral': return 'Lower · Data & Persistence';
            case 'lateralEffector': return 'Sides · Runtime & Workers';
            default: return 'Core Workspace';
        }
    }

    /**
     * Format counts compactly (e.g. 12450 -> "12.5k").
     * @param {number|null|undefined} value
     * @returns {string}
     */
    function formatCompactNumber(value) {
        const n = Math.max(0, Number(value) || 0);
        if (n >= 1000000) return (n / 1000000).toFixed(1).replace(/\.0$/, '') + 'M';
        if (n >= 10000) return Math.round(n / 1000) + 'k';
        if (n >= 1000) return (n / 1000).toFixed(1).replace(/\.0$/, '') + 'k';
        return String(Math.round(n));
    }

    /**
     * Deterministic FNV-1a 32-bit hash.
     * @param {string} value
     * @returns {number}
     */
    function hashString(value) {
        const text = String(value || '');
        let h = 2166136261;
        for (let i = 0; i < text.length; i++) {
            h ^= text.charCodeAt(i);
            h = Math.imul(h, 16777619);
        }
        return h >>> 0;
    }

    /**
     * Normalized 0..1 deterministic value from string + salt.
     * @param {string} value
     * @param {number=} salt
     * @returns {number}
     */
    function hashUnit(value, salt) {
        return (hashString(String(value || '') + '#' + String(salt || 0)) % 100000) / 100000;
    }

    /**
     * Compressed volume scale for an organ from lines of code (REQ-002).
     * Volume scales monotonically with LOC on a compressed cube-root scale.
     * @param {number} loc
     * @returns {number}
     */
    function organRadius(loc) {
        const safe = Math.max(1, Number(loc) || 1);
        return Math.max(1.25, Math.min(8.8, 0.95 + Math.cbrt(safe) * 0.34));
    }

    /**
     * Vessel thickness from distinct dependency line count (REQ-002).
     * @param {number} distinctLineCount
     * @returns {number}
     */
    function vesselRadius(distinctLineCount) {
        const count = Math.max(1, Number(distinctLineCount) || 1);
        return Math.max(0.06, Math.min(0.46, 0.055 + Math.log1p(count) * 0.085));
    }

    /**
     * Normalize repository-relative path for folder-scope matching.
     * @param {string|null|undefined} path
     * @returns {string}
     */
    function normalizePath(path) {
        if (!path) return '';
        let p = String(path).replace(/\\/g, '/').trim();
        while (p.startsWith('./')) p = p.slice(2);
        while (p.startsWith('/')) p = p.slice(1);
        while (p.endsWith('/')) p = p.slice(0, -1);
        return p === '.' ? '' : p;
    }

    /**
     * Check whether `path` belongs to `folder` or one of its descendants (DEC-011).
     * @param {string|null|undefined} path
     * @param {string|null|undefined} folder
     * @returns {boolean}
     */
    function isPathInFolder(path, folder) {
        const f = normalizePath(folder);
        if (!f) return true;
        const p = normalizePath(path);
        if (!p) return false;
        return p === f || p.indexOf(f + '/') === 0;
    }

    /**
     * Format milliseconds cleanly for UI readouts.
     * @param {number} ms
     * @returns {string}
     */
    function formatMs(ms) {
        const val = Number(ms);
        if (!Number.isFinite(val)) return '0 ms';
        if (Math.abs(val) >= 10000) return (val / 1000).toFixed(2) + ' s';
        if (Math.abs(val) >= 100) return Math.round(val) + ' ms';
        return (Math.round(val * 10) / 10) + ' ms';
    }

    /**
     * Small DOM builder helper safe in browser environments.
     * @param {string} tag
     * @param {string=} className
     * @param {string=} text
     */
    function domElement(tag, className, text) {
        const node = document.createElement(tag);
        if (className) node.className = className;
        if (text !== undefined) node.textContent = text;
        return node;
    }

    Object.assign(O, {
        FILTERABLE_LAYER_IDS: FILTERABLE_LAYER_IDS,
        MODULE_LAYER_IDS: MODULE_LAYER_IDS,
        normalizeLayerId: normalizeLayerId,
        normalizeLayerFilter: normalizeLayerFilter,
        systemToLayerId: systemToLayerId,
        expandInteriorTransform: expandInteriorTransform,
        zoneDisplayLabel: zoneDisplayLabel,
        formatCompactNumber: formatCompactNumber,
        hashString: hashString,
        hashUnit: hashUnit,
        organRadius: organRadius,
        vesselRadius: vesselRadius,
        normalizePath: normalizePath,
        isPathInFolder: isPathInFolder,
        formatMs: formatMs,
        el: domElement
    });
})(window['MVOrganism'] = {});
