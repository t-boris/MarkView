// Code Organism pure model, folder-scope filter, LOD budgeter, and deterministic
// playback / two-trace comparison evaluators (REQ-002, REQ-003, REQ-005, REQ-006, DEC-011, DEC-012).
// Loaded before markview-organism-scene.js and markview-organism-view.js; also testable directly in Node.
(function (O) {
    'use strict';

    /** @typedef {{ x: number, y: number, z: number }} Vec3 */
    /** @typedef {{ position: Vec3, radius?: number }} PositionedNode */

    /** @type {Record<string, { membraneDark: string, coreDark: string, rimDark: string, membraneLight: string, coreLight: string, rimLight: string, label: string }>} */
    const LANGUAGE_PALETTES = {
        go: {
            membraneDark: '#2fd6c6', coreDark: '#0e4a52', rimDark: '#7cf7ea',
            membraneLight: '#0c9a8d', coreLight: '#bcebe5', rimLight: '#08776d',
            label: 'Go'
        },
        swift: {
            membraneDark: '#f47b5c', coreDark: '#5a221c', rimDark: '#ffc0a8',
            membraneLight: '#d45232', coreLight: '#f9d2c5', rimLight: '#a6361c',
            label: 'Swift'
        },
        typescript: {
            membraneDark: '#58a8ff', coreDark: '#163560', rimDark: '#a8d4ff',
            membraneLight: '#2570cc', coreLight: '#c8e0fa', rimLight: '#174f96',
            label: 'TypeScript'
        },
        javascript: {
            membraneDark: '#e9c856', coreDark: '#524414', rimDark: '#fff0a6',
            membraneLight: '#b58e14', coreLight: '#f6e8b1', rimLight: '#856607',
            label: 'JavaScript'
        },
        python: {
            membraneDark: '#69d17b', coreDark: '#174a28', rimDark: '#b6f7c2',
            membraneLight: '#2a9440', coreLight: '#c7edd0', rimLight: '#1c6d2c',
            label: 'Python'
        },
        rust: {
            membraneDark: '#e38752', coreDark: '#542a16', rimDark: '#ffc39e',
            membraneLight: '#bc5a24', coreLight: '#f4d3bf', rimLight: '#8a3d12',
            label: 'Rust'
        },
        java: {
            membraneDark: '#c97ef2', coreDark: '#3f1d59', rimDark: '#e7bdff',
            membraneLight: '#8c3dc0', coreLight: '#e4cef5', rimLight: '#642390',
            label: 'Java'
        },
        kotlin: {
            membraneDark: '#9e84ff', coreDark: '#2b2060', rimDark: '#d0c2ff',
            membraneLight: '#5f46cc', coreLight: '#d8d0fa', rimLight: '#422c9e',
            label: 'Kotlin'
        },
        c: {
            membraneDark: '#67c2e8', coreDark: '#153d52', rimDark: '#b2e7fc',
            membraneLight: '#2383ad', coreLight: '#c6e7f5', rimLight: '#155e7f',
            label: 'C'
        },
        cpp: {
            membraneDark: '#829cff', coreDark: '#1f2b5e', rimDark: '#c1d0ff',
            membraneLight: '#3c59cc', coreLight: '#cfd9fa', rimLight: '#283e99',
            label: 'C++'
        },
        ruby: {
            membraneDark: '#f06a93', coreDark: '#591b31', rimDark: '#ffb3ca',
            membraneLight: '#c22f5e', coreLight: '#f6cad8', rimLight: '#911d43',
            label: 'Ruby'
        },
        csharp: {
            membraneDark: '#89d459', coreDark: '#244a14', rimDark: '#c9f7a8',
            membraneLight: '#4c9620', coreLight: '#d4edc5', rimLight: '#336b12',
            label: 'C#'
        },
        dart: {
            membraneDark: '#42d4e8', coreDark: '#114452', rimDark: '#9ef2ff',
            membraneLight: '#0f8fa1', coreLight: '#c1ecf2', rimLight: '#0a6978',
            label: 'Dart'
        },
        scala: {
            membraneDark: '#f06e6e', coreDark: '#571c1c', rimDark: '#ffb5b5',
            membraneLight: '#bf3434', coreLight: '#f5cccc', rimLight: '#8f1f1f',
            label: 'Scala'
        },
        objc: {
            membraneDark: '#69b4f2', coreDark: '#183857', rimDark: '#b5dcff',
            membraneLight: '#2976b8', coreLight: '#c9e2f7', rimLight: '#1b5587',
            label: 'Objective-C'
        },
        html: {
            membraneDark: '#eb995c', coreDark: '#4f2c14', rimDark: '#ffd0ab',
            membraneLight: '#bd6524', coreLight: '#f4d9c4', rimLight: '#8f4712',
            label: 'HTML'
        },
        css: {
            membraneDark: '#62b8f0', coreDark: '#173852', rimDark: '#b0dfff',
            membraneLight: '#247bb5', coreLight: '#c8e4f7', rimLight: '#175985',
            label: 'CSS'
        }
    };

    const COMPARISON_ENCODING = {
        runA: {
            side: 'A',
            label: 'Run A',
            shape: 'sphere',
            linePattern: 'solid',
            colorDark: '#38e8d5',
            colorLight: '#0b8f82',
            marker: '●'
        },
        runB: {
            side: 'B',
            label: 'Run B',
            shape: 'diamond',
            linePattern: 'dashed',
            colorDark: '#ff9d47',
            colorLight: '#c9560a',
            marker: '◆'
        },
        shared: {
            side: 'shared',
            label: 'Shared',
            shape: 'braid',
            linePattern: 'double',
            colorDark: '#9cf6cc',
            colorLight: '#1f7a6d',
            marker: '◉'
        },
        divergence: {
            side: 'divergence',
            label: 'Divergence',
            shape: 'beacon',
            linePattern: 'pulse',
            colorDark: '#ff5c7a',
            colorLight: '#c81d46',
            marker: '✦'
        }
    };

    /**
     * Software-architecture layer visual grammar (DEC-013, DEC-016).
     * Internal system keys stay stable for snapshot compatibility while user-facing labels
     * use clear engineering terminology without biological jargon.
     * `shape` is the solid a module of the system and an organ led by it are drawn as, one per system;
     * `icon` is the same silhouette as a text glyph.
     * @type {Record<string, { id: string, layerId: string, label: string, organLabel: string, shape: string, membraneDark: string, coreDark: string, rimDark: string, membraneLight: string, coreLight: string, rimLight: string, accentDark: string, accentLight: string, icon: string }>}
     */
    const SYSTEM_PALETTE = {
        sensory: {
            id: 'sensory',
            layerId: 'interface',
            label: 'Interface',
            organLabel: 'UI, Views & API Entry',
            shape: 'screen',
            membraneDark: '#3b82f6',
            coreDark: '#102a5c',
            rimDark: '#93c5fd',
            membraneLight: '#2563eb',
            coreLight: '#dbeafe',
            rimLight: '#1e40af',
            accentDark: '#60a5fa',
            accentLight: '#1d4ed8',
            icon: '▭'
        },
        nervous: {
            id: 'nervous',
            layerId: 'core',
            label: 'Core Logic',
            organLabel: 'Orchestration & Domain Rules',
            shape: 'crystal',
            membraneDark: '#a855f7',
            coreDark: '#331459',
            rimDark: '#e9d5ff',
            membraneLight: '#7c3aed',
            coreLight: '#ede9fe',
            rimLight: '#5b21b6',
            accentDark: '#c084fc',
            accentLight: '#6d28d9',
            icon: '⬠'
        },
        circulatory: {
            id: 'circulatory',
            layerId: 'transport',
            label: 'Transport',
            organLabel: 'Bridges, HTTP, gRPC & Messaging',
            shape: 'loop',
            membraneDark: '#f43f8e',
            coreDark: '#5c1031',
            rimDark: '#fda4cf',
            membraneLight: '#db2777',
            coreLight: '#fce7f3',
            rimLight: '#9d174d',
            accentDark: '#fb7185',
            accentLight: '#be185d',
            icon: '◯'
        },
        digestive: {
            id: 'digestive',
            layerId: 'data',
            label: 'Data',
            organLabel: 'Databases, Storage & Persistence',
            shape: 'drum',
            membraneDark: '#facc15',
            coreDark: '#574105',
            rimDark: '#fef08a',
            membraneLight: '#ca8a04',
            coreLight: '#fef9c3',
            rimLight: '#854d0e',
            accentDark: '#fde047',
            accentLight: '#a16207',
            icon: '⌭'
        },
        skeletal: {
            id: 'skeletal',
            layerId: 'foundation',
            label: 'Foundation',
            organLabel: 'Shared Types, Contracts & Utilities',
            shape: 'block',
            membraneDark: '#94a3b8',
            coreDark: '#273242',
            rimDark: '#e2e8f0',
            membraneLight: '#64748b',
            coreLight: '#e2e8f0',
            rimLight: '#334155',
            accentDark: '#cbd5e1',
            accentLight: '#475569',
            icon: '◼'
        },
        muscular: {
            id: 'muscular',
            layerId: 'runtime',
            label: 'Runtime',
            organLabel: 'Workers, CLI, Subprocesses & Adapters',
            shape: 'nut',
            membraneDark: '#ff6b2b',
            coreDark: '#5c2008',
            rimDark: '#ffb48f',
            membraneLight: '#ea580c',
            coreLight: '#ffedd5',
            rimLight: '#9a3412',
            accentDark: '#fb923c',
            accentLight: '#c2410c',
            icon: '⬡'
        },
        immune: {
            id: 'immune',
            layerId: 'security',
            label: 'Security',
            organLabel: 'Authentication, Authorization & Secrets',
            shape: 'pyramid',
            membraneDark: '#22c55e',
            coreDark: '#0b3d1f',
            rimDark: '#86efac',
            membraneLight: '#16a34a',
            coreLight: '#dcfce7',
            rimLight: '#166534',
            accentDark: '#4ade80',
            accentLight: '#15803d',
            icon: '▲'
        },
        connective: {
            id: 'connective',
            layerId: 'types',
            label: 'Types & Contracts',
            organLabel: 'Shared Types, Schemas & Generated Contracts',
            shape: 'diamond',
            membraneDark: '#d9a066',
            coreDark: '#4a3015',
            rimDark: '#f2d3ad',
            membraneLight: '#a8703a',
            coreLight: '#f6e7d5',
            rimLight: '#754a22',
            accentDark: '#e6b887',
            accentLight: '#8a5a2b',
            icon: '◆'
        },
        respiratory: {
            id: 'respiratory',
            layerId: 'external',
            label: 'Adapters & External I/O',
            organLabel: 'Clients, Providers & Gateways to the Outside',
            shape: 'plug',
            membraneDark: '#00e5ff',
            coreDark: '#053e47',
            rimDark: '#a5f3fc',
            membraneLight: '#0891b2',
            coreLight: '#cffafe',
            rimLight: '#155e75',
            accentDark: '#22d3ee',
            accentLight: '#0e7490',
            icon: '⬭'
        }
    };

    /**
     * Transport protocol visual grammar (DEC-013, DEC-016).
     * Distinguishes in-process calls, cross-runtime bridges, HTTP/REST, gRPC,
     * IPC/queues, and storage/SQL channels by color, packet shape, and speed.
     * @type {Record<string, { id: string, label: string, anatomyName: string, colorDark: string, colorLight: string, emissiveDark: string, emissiveLight: string, shape: string, speed: number, radiusScale: number, hasValves: boolean, isBraided: boolean, isUndulating: boolean, symbol: string }>}
     */
    const PROTOCOL_STYLES = {
        inProcess: {
            id: 'inProcess',
            label: 'In-Process Call',
            anatomyName: 'Direct runtime call',
            colorDark: '#38d9ff',
            colorLight: '#0c8ab8',
            emissiveDark: '#0b4b63',
            emissiveLight: '#07445c',
            shape: 'spark',
            speed: 1.8,
            radiusScale: 0.78,
            hasValves: false,
            isBraided: false,
            isUndulating: false,
            symbol: '─⚡'
        },
        staticImport: {
            id: 'staticImport',
            label: 'Static Import',
            anatomyName: 'Compile-time dependency',
            colorDark: '#7a95b3',
            colorLight: '#627d9c',
            emissiveDark: '#1b2838',
            emissiveLight: '#283c52',
            shape: 'spark',
            speed: 0,
            radiusScale: 0.48,
            hasValves: false,
            isBraided: false,
            isUndulating: false,
            symbol: '╌⇣'
        },
        bridge: {
            id: 'bridge',
            label: 'Web Bridge',
            anatomyName: 'Cross-runtime bridge',
            colorDark: '#b678ff',
            colorLight: '#763bd4',
            emissiveDark: '#3e1e6e',
            emissiveLight: '#361963',
            shape: 'twin',
            speed: 1.5,
            radiusScale: 1.06,
            hasValves: false,
            isBraided: true,
            isUndulating: false,
            symbol: '≈'
        },
        httpRpc: {
            id: 'httpRpc',
            label: 'HTTP / REST',
            anatomyName: 'HTTP / JSON request',
            colorDark: '#ff4d6d',
            colorLight: '#cc2244',
            emissiveDark: '#691224',
            emissiveLight: '#590d1e',
            shape: 'corpuscle',
            speed: 1.15,
            radiusScale: 1.24,
            hasValves: true,
            isBraided: false,
            isUndulating: false,
            symbol: '━●'
        },
        grpc: {
            id: 'grpc',
            label: 'gRPC',
            anatomyName: 'Protobuf RPC stream',
            colorDark: '#ff2ea6',
            colorLight: '#bc1475',
            emissiveDark: '#660d42',
            emissiveLight: '#540a36',
            shape: 'ring',
            speed: 1.35,
            radiusScale: 1.32,
            hasValves: true,
            isBraided: false,
            isUndulating: false,
            symbol: '═◎'
        },
        ipcQueue: {
            id: 'ipcQueue',
            label: 'IPC / Queue',
            anatomyName: 'Async pipe / socket / queue',
            colorDark: '#2ee89a',
            colorLight: '#0f995f',
            emissiveDark: '#0b5236',
            emissiveLight: '#08422a',
            shape: 'vesicle',
            speed: 0.85,
            radiusScale: 0.96,
            hasValves: false,
            isBraided: false,
            isUndulating: true,
            symbol: '〰'
        },
        storage: {
            id: 'storage',
            label: 'Storage / SQL',
            anatomyName: 'Database / file I/O',
            colorDark: '#ffbe3b',
            colorLight: '#bf8006',
            emissiveDark: '#5c3d08',
            emissiveLight: '#4d3205',
            shape: 'globule',
            speed: 0.75,
            radiusScale: 1.1,
            hasValves: false,
            isBraided: false,
            isUndulating: false,
            symbol: '━◆'
        },
        messageBus: {
            id: 'messageBus',
            label: 'Events',
            anatomyName: 'Message bus (publish / subscribe)',
            colorDark: '#f472d0',
            colorLight: '#be1f93',
            emissiveDark: '#5c1049',
            emissiveLight: '#4a0c3a',
            shape: 'vesicle',
            speed: 1.25,
            radiusScale: 0.92,
            hasValves: false,
            isBraided: false,
            isUndulating: true,
            symbol: '◌⇢'
        }
    };

    /**
     * External peer kind descriptors for external environment nodes (inbound/outbound exchanges).
     * @type {Record<string, { id: string, label: string, icon: string, shape: string }>}
     */
    const PEER_KIND_META = {
        user: { id: 'user', label: 'User / UI', icon: '◉', shape: 'octahedron' },
        networkClient: { id: 'networkClient', label: 'Network Client', icon: '↘', shape: 'ring' },
        externalApi: { id: 'externalApi', label: 'External API', icon: '☁', shape: 'capsule' },
        filesystem: { id: 'filesystem', label: 'Filesystem', icon: '▤', shape: 'hex' },
        database: { id: 'database', label: 'Database', icon: '⛁', shape: 'cylinder' },
        subprocess: { id: 'subprocess', label: 'Subprocess / CLI', icon: '⌘', shape: 'prism' },
        queue: { id: 'queue', label: 'Message Queue', icon: '⇶', shape: 'torus' },
        mcp: { id: 'mcp', label: 'MCP / Agent Tools', icon: '◈', shape: 'diamond' },
        browser: { id: 'browser', label: 'Browser / WebView', icon: '◎', shape: 'ring' }
    };

    /**
     * Primary Architecture Layer filters (DEC-016, DEC-022).
     * Each of the 8 filterable layers uses an unmistakable, distinct hue family across dark and light themes:
     * Blue (Interface), Purple (Core Logic), Hot Pink (Transport), Golden Yellow (Data),
     * Flame Orange (Runtime), Cool Silver-Slate (Foundation), Electric Cyan (External I/O), Emerald Green (Security).
     * @type {Array<{ id: string, label: string, colorDark: string, colorLight: string }>}
     */
    const ATLAS_LAYERS = [
        { id: 'all', label: 'All', colorDark: '#e8f1fb', colorLight: '#1e293b' },
        { id: 'interface', label: 'Interface', colorDark: '#3b82f6', colorLight: '#2563eb' },
        { id: 'core', label: 'Core Logic', colorDark: '#a855f7', colorLight: '#7c3aed' },
        { id: 'transport', label: 'Transport', colorDark: '#f43f8e', colorLight: '#db2777' },
        { id: 'data', label: 'Data', colorDark: '#facc15', colorLight: '#ca8a04' },
        { id: 'runtime', label: 'Runtime', colorDark: '#ff6b2b', colorLight: '#ea580c' },
        { id: 'foundation', label: 'Foundation', colorDark: '#94a3b8', colorLight: '#64748b' },
        { id: 'types', label: 'Types', colorDark: '#d9a066', colorLight: '#a8703a' },
        { id: 'external', label: 'Adapters & I/O', colorDark: '#00e5ff', colorLight: '#0891b2' },
        { id: 'security', label: 'Security', colorDark: '#22c55e', colorLight: '#16a34a' }
    ];

    /** @type {string[]} */
    const FILTERABLE_LAYER_IDS = ['interface', 'core', 'transport', 'data', 'runtime', 'foundation', 'types', 'external', 'security'];
    /**
     * Layers that hold only modules. `external` and `security` also hold modules (adapters, security code), next to
     * the outside peers and the guard overlay they have always shown.
     * @type {string[]}
     */
    const MODULE_LAYER_IDS = ['interface', 'core', 'transport', 'data', 'runtime', 'foundation', 'types'];

    /**
     * Normalize any canonical or legacy layer/system identifier into a canonical filterable layer ID.
     * @param {string|null|undefined} raw
     * @returns {string}
     */
    function normalizeLayerId(raw) {
        const s = String(raw || '').toLowerCase().trim();
        switch (s) {
            case 'all': return 'all';
            case 'interface':
            case 'sensory': return 'interface';
            case 'core':
            case 'nervous': return 'core';
            case 'transport':
            case 'circulatory': return 'transport';
            case 'data':
            case 'digestive':
            case 'nutrient': return 'data';
            case 'runtime':
            case 'muscular':
            case 'lymphatic': return 'runtime';
            case 'foundation':
            case 'skeletal': return 'foundation';
            case 'types':
            case 'connective': return 'types';
            case 'external':
            case 'adapters':
            case 'respiratory': return 'external';
            case 'security':
            case 'immune': return 'security';
            default: return '';
        }
    }

    /**
     * Normalize a single layer string, array, or Set into `{ isAll, enabledSet, enabledList }` (DEC-022).
     * @param {string|string[]|Set<string>|null|undefined} activeLayerOrSet
     */
    function normalizeLayerFilter(activeLayerOrSet) {
        /** @type {Set<string>} */
        const enabledSet = new Set();
        if (!activeLayerOrSet || activeLayerOrSet === 'all') {
            FILTERABLE_LAYER_IDS.forEach(function (id) { enabledSet.add(id); });
            return { isAll: true, enabledSet: enabledSet, enabledList: FILTERABLE_LAYER_IDS.slice() };
        }
        const items = typeof activeLayerOrSet === 'string'
            ? [activeLayerOrSet]
            : (activeLayerOrSet instanceof Set ? Array.from(activeLayerOrSet) : (Array.isArray(activeLayerOrSet) ? activeLayerOrSet : []));
        let sawAll = false;
        items.forEach(function (raw) {
            const id = normalizeLayerId(raw);
            if (id === 'all') sawAll = true;
            else if (id) enabledSet.add(id);
        });
        const allEnabled = sawAll || enabledSet.size === 0 || FILTERABLE_LAYER_IDS.every(function (id) { return enabledSet.has(id); });
        if (allEnabled) {
            FILTERABLE_LAYER_IDS.forEach(function (id) { enabledSet.add(id); });
            return { isAll: true, enabledSet: enabledSet, enabledList: FILTERABLE_LAYER_IDS.slice() };
        }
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
     * Security control categories & boundary protection statuses (DEC-019).
     * @type {Record<string, { id: string, label: string, icon: string, colorDark: string, colorLight: string }>}
     */
    const SECURITY_CATEGORY_META = {
        authAccess: { id: 'authAccess', label: 'Auth & Access', icon: '🔑', colorDark: '#38e8d8', colorLight: '#0b8f82' },
        perimeterIsolation: { id: 'perimeterIsolation', label: 'Perimeter & Isolation', icon: '🛡', colorDark: '#2ee89a', colorLight: '#0b8a57' },
        inputValidation: { id: 'inputValidation', label: 'Input & Contract Guards', icon: '✓', colorDark: '#8b7cff', colorLight: '#5a48d6' },
        secretsCrypto: { id: 'secretsCrypto', label: 'Secrets & Crypto', icon: '🔒', colorDark: '#f5b856', colorLight: '#b56d0b' },
        executionEgress: { id: 'executionEgress', label: 'Execution & Egress Guards', icon: '⊘', colorDark: '#7ae8ff', colorLight: '#0c789c' }
    };

    /**
     * @type {Record<string, { id: string, label: string, icon: string, colorDark: string, colorLight: string }>}
     */
    const SECURITY_STATUS_META = {
        protected: { id: 'protected', label: 'Protected', icon: '🛡', colorDark: '#2ee89a', colorLight: '#0b8a57' },
        partial: { id: 'partial', label: 'Partial', icon: '⚠', colorDark: '#f5b856', colorLight: '#b56d0b' },
        exposed: { id: 'exposed', label: 'Exposed', icon: '⊘', colorDark: '#ff4d6d', colorLight: '#c81d46' }
    };

    /**
     * Gather security controls implemented by a module and any external boundary assessments touching it (DEC-019).
     * @param {any} model
     * @param {string|null|undefined} moduleId
     */
    function securityControlsForModule(model, moduleId) {
        const sec = model && model.anatomy && model.anatomy.security;
        if (!sec || !moduleId) return { controls: [], assessments: [] };
        const controls = (sec.controls || []).filter(function (c) {
            return (c.moduleIds || []).indexOf(moduleId) >= 0;
        });
        const assessments = (sec.boundaryAssessments || []).filter(function (a) {
            return (a.connectedModuleIds || []).indexOf(moduleId) >= 0;
        });
        return { controls: controls, assessments: assessments };
    }

    const SHELL_MODES = [
        { id: 'shell', label: 'Shell', title: 'Show full system with outer shell and translucent membranes' },
        { id: 'peel', label: 'Peel', title: 'Peel off outer shell and selected module membrane while keeping surroundings' },
        { id: 'inside', label: 'Inside', title: 'Center target module as primary focus and show only its interior elements' }
    ];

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
     * Resolve architecture layer palette for light/dark theme.
     * @param {string|null|undefined} system
     * @param {boolean=} isDark
     */
    function systemPalette(system, isDark) {
        const dark = isDark !== false;
        const key = String(system || 'nervous');
        const entry = SYSTEM_PALETTE[key] || SYSTEM_PALETTE.nervous;
        return {
            id: entry.id,
            layerId: entry.layerId,
            label: entry.label,
            organLabel: entry.organLabel,
            shape: entry.shape,
            membrane: dark ? entry.membraneDark : entry.membraneLight,
            core: dark ? entry.coreDark : entry.coreLight,
            rim: dark ? entry.rimDark : entry.rimLight,
            accent: dark ? entry.accentDark : entry.accentLight,
            icon: entry.icon
        };
    }

    /**
     * What an organ is made of: its modules counted by system, largest first, and the system that leads it.
     * Equal counts keep the order of `SYSTEM_PALETTE`, so one model always gives one answer. A module with no
     * system counts as Core Logic, as it is drawn.
     * @param {{ moduleIds?: string[] }} region
     * @param {any} anatomy
     * @returns {{ total: number, dominant: string, systems: Array<{ system: string, count: number }> }}
     */
    function organComposition(region, anatomy) {
        const organs = (anatomy && anatomy.organs) || {};
        /** @type {Record<string, number>} */ const counts = {};
        const ids = (region && region.moduleIds) || [];
        ids.forEach(function (id) {
            const system = organs[id] && SYSTEM_PALETTE[organs[id].system] ? organs[id].system : 'nervous';
            counts[system] = (counts[system] || 0) + 1;
        });
        const order = Object.keys(SYSTEM_PALETTE);
        const systems = order.filter(function (system) { return counts[system]; })
            .map(function (system) { return { system: system, count: counts[system] }; })
            .sort(function (a, b) { return b.count - a.count || order.indexOf(a.system) - order.indexOf(b.system); });
        return { total: ids.length, dominant: systems.length ? systems[0].system : 'nervous', systems: systems };
    }

    /**
     * Resolve protocol visual style for light/dark theme.
     * @param {string|null|undefined} transport
     * @param {boolean=} isDark
     */
    function protocolStyle(transport, isDark) {
        const dark = isDark !== false;
        const key = String(transport || 'inProcess');
        const entry = PROTOCOL_STYLES[key] || PROTOCOL_STYLES.inProcess;
        return {
            id: entry.id,
            label: entry.label,
            anatomyName: entry.anatomyName,
            color: dark ? entry.colorDark : entry.colorLight,
            colorDark: entry.colorDark,
            colorLight: entry.colorLight,
            emissive: dark ? entry.emissiveDark : entry.emissiveLight,
            shape: entry.shape,
            speed: entry.speed,
            radiusScale: entry.radiusScale,
            hasValves: entry.hasValves,
            isBraided: entry.isBraided,
            isUndulating: entry.isUndulating,
            symbol: entry.symbol
        };
    }

    /**
     * Resolve external peer metadata.
     * @param {string|null|undefined} peerKind
     */
    function peerKindMeta(peerKind) {
        const key = String(peerKind || 'externalApi');
        return PEER_KIND_META[key] || { id: key, label: key, icon: '◈', shape: 'octahedron' };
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
     * Convert HSL (h: 0..360, s: 0..1, l: 0..1) to hex string.
     * @param {number} h
     * @param {number} s
     * @param {number} l
     * @returns {string}
     */
    function hslToHex(h, s, l) {
        const hue = ((h % 360) + 360) % 360;
        const c = (1 - Math.abs(2 * l - 1)) * s;
        const x = c * (1 - Math.abs(((hue / 60) % 2) - 1));
        const m = l - c / 2;
        let r = 0, g = 0, b = 0;
        if (hue < 60) { r = c; g = x; }
        else if (hue < 120) { r = x; g = c; }
        else if (hue < 180) { g = c; b = x; }
        else if (hue < 240) { g = x; b = c; }
        else if (hue < 300) { r = x; b = c; }
        else { r = c; b = x; }
        const toHex = function (v) {
            return Math.round(Math.max(0, Math.min(255, (v + m) * 255))).toString(16).padStart(2, '0');
        };
        return '#' + toHex(r) + toHex(g) + toHex(b);
    }

    /**
     * Biological membrane/cytoplasmic palette for a language.
     * @param {string} language
     * @param {boolean=} isDark
     */
    function languagePalette(language, isDark) {
        const dark = isDark !== false;
        const key = String(language || 'other').toLowerCase().trim();
        const entry = LANGUAGE_PALETTES[key];
        if (entry) {
            return {
                membrane: dark ? entry.membraneDark : entry.membraneLight,
                core: dark ? entry.coreDark : entry.coreLight,
                rim: dark ? entry.rimDark : entry.rimLight,
                label: entry.label
            };
        }
        const hue = (hashString(key) * 137.508) % 360;
        return {
            membrane: hslToHex(hue, dark ? 0.62 : 0.56, dark ? 0.62 : 0.42),
            core: hslToHex(hue, dark ? 0.48 : 0.42, dark ? 0.22 : 0.82),
            rim: hslToHex(hue, dark ? 0.8 : 0.65, dark ? 0.78 : 0.3),
            label: key || 'Unknown'
        };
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
     * Build fast lookup maps for an OrganismModel.
     * @param {any} model
     */
    function indexModel(model) {
        /** @type {Map<string, any>} */ const modulesById = new Map();
        /** @type {Map<string, any>} */ const filesById = new Map();
        /** @type {Map<string, any>} */ const functionsById = new Map();
        /** @type {Map<string, any[]>} */ const filesByModule = new Map();
        /** @type {Map<string, any[]>} */ const functionsByFile = new Map();
        /** @type {Map<string, any[]>} */ const functionsByModule = new Map();
        /** @type {Map<string, any>} */ const vesselsById = new Map();
        /** @type {Map<string, any>} */ const fileDepsById = new Map();
        /** @type {Map<string, any[]>} */ const vesselsByModule = new Map();
        /** @type {Map<string, any[]>} */ const fileDepsByModule = new Map();
        /** @type {Map<string, any>} */ const entryPointsById = new Map();

        if (!model) {
            return {
                modulesById: modulesById,
                filesById: filesById,
                functionsById: functionsById,
                filesByModule: filesByModule,
                functionsByFile: functionsByFile,
                functionsByModule: functionsByModule,
                vesselsById: vesselsById,
                fileDepsById: fileDepsById,
                vesselsByModule: vesselsByModule,
                fileDepsByModule: fileDepsByModule,
                entryPointsById: entryPointsById
            };
        }

        (model.modules || []).forEach(function (mod) {
            modulesById.set(mod.id, mod);
            filesByModule.set(mod.id, []);
            functionsByModule.set(mod.id, []);
            vesselsByModule.set(mod.id, []);
            fileDepsByModule.set(mod.id, []);
            (mod.entryPoints || []).forEach(function (ep) {
                entryPointsById.set(ep.id, Object.assign({ moduleId: mod.id }, ep));
            });
        });

        (model.files || []).forEach(function (file) {
            filesById.set(file.id, file);
            functionsByFile.set(file.id, []);
            let arr = filesByModule.get(file.moduleId);
            if (!arr) { arr = []; filesByModule.set(file.moduleId, arr); }
            arr.push(file);
        });

        (model.functions || []).forEach(function (fn) {
            functionsById.set(fn.id, fn);
            let fArr = functionsByFile.get(fn.fileId);
            if (!fArr) { fArr = []; functionsByFile.set(fn.fileId, fArr); }
            fArr.push(fn);
            let mArr = functionsByModule.get(fn.moduleId);
            if (!mArr) { mArr = []; functionsByModule.set(fn.moduleId, mArr); }
            mArr.push(fn);
        });

        (model.moduleVessels || []).forEach(function (vessel) {
            vesselsById.set(vessel.id, vessel);
            let sArr = vesselsByModule.get(vessel.sourceModuleId);
            if (sArr) sArr.push(vessel);
            if (vessel.targetModuleId !== vessel.sourceModuleId) {
                let tArr = vesselsByModule.get(vessel.targetModuleId);
                if (tArr) tArr.push(vessel);
            }
        });

        (model.fileDependencies || []).forEach(function (dep) {
            fileDepsById.set(dep.id, dep);
            let sArr = fileDepsByModule.get(dep.sourceModuleId);
            if (sArr) sArr.push(dep);
            if (dep.targetModuleId !== dep.sourceModuleId) {
                let tArr = fileDepsByModule.get(dep.targetModuleId);
                if (tArr) tArr.push(dep);
            }
        });

        return {
            modulesById: modulesById,
            filesById: filesById,
            functionsById: functionsById,
            filesByModule: filesByModule,
            functionsByFile: functionsByFile,
            functionsByModule: functionsByModule,
            vesselsById: vesselsById,
            fileDepsById: fileDepsById,
            vesselsByModule: vesselsByModule,
            fileDepsByModule: fileDepsByModule,
            entryPointsById: entryPointsById
        };
    }

    // Follow only the analyzer's matches. Registration is not execution, and a publisher
    // in the same file as a handler is relevant only through a resolved call.
    function messageRoute(bus, subject, sender, idx) {
        const subjects = bus.subjects || [];
        const matches = (bus.deliveries || []).filter(d => d.subjectId === subject.id &&
            d.sourceFileId === sender.fileId && d.sourceLine === sender.line);
        const receivers = [];
        for (const match of matches) {
            const listener = subjects.find(s => s.id === (match.subscriptionId || match.subjectId));
            const site = listener && listener.subscribers.find(s => s.fileId === match.targetFileId && s.line === match.targetLine);
            if (!site) continue;
            const code = site.code || {};
            const handler = idx.functionsById.get(code.handlerId);
            const calls = (handler && code.calls || []).map(call => {
                const target = idx.functionsById.get(call.functionId);
                const outputs = [];
                if (target) {
                    for (const topic of subjects) {
                        for (const publication of topic.publishers) {
                            if (publication.functionId !== target.id) continue;
                            outputs.push({ topic, publication, forwarded: call.use === 'forwardMessage' &&
                                !!(publication.code && publication.code.sendsParameterData) });
                        }
                    }
                }
                return { call, target, outputs };
            });
            receivers.push({ site, listener, handler, calls });
        }
        const id = JSON.stringify([bus.id, subject.id, sender.fileId, sender.line]);
        return { id, bus, subject, sender, origin: idx.functionsById.get(sender.functionId), receivers };
    }

    // The supplied example is optional. Never inject these inputs into source exploration.
    function supportsOrderExample(projection) {
        return !!projection && projection.type.split('.').pop() === 'Order' && projection.sentField === 'ID' &&
            projection.fields.some(f => f.name === 'ID' && f.type === 'string') &&
            projection.fields.some(f => f.name === 'Cents' && f.type === 'int64');
    }

    function orderExample(projection, id, cents) {
        if (!supportsOrderExample(projection)) return null;
        const bytes = new TextEncoder().encode(id);
        const preview = Array.from(bytes.slice(0, 32), b => '0x' + b.toString(16).padStart(2, '0')).join(' ');
        return {
            input: 'Order{ID: ' + JSON.stringify(id) + ', Cents: ' + cents + '}',
            wire: (preview || '[]') + (bytes.length > 32 ? ' …' : '') + ' · ' + bytes.length + (bytes.length === 1 ? ' byte' : ' bytes'),
            decoded: JSON.stringify(new TextDecoder().decode(bytes))
        };
    }

    function organOwners(groups) {
        const owner = new Map();
        for (const group of groups) {
            for (const id of group.moduleIds) owner.set(id, group);
            for (const id of group.functionIds || []) owner.set(id, group);
        }
        return owner;
    }

    // Preserve physical source addresses. Only an explicit function identity or
    // a unique enclosing function can put a site in a different organ.
    function memberAt(idx) {
        const paths = new Map(Array.from(idx.filesById.values(), file => [file.filePath, file]));
        return site => {
            if (!site) return null;
            const id = site.code?.handlerId || site.functionId;
            if (idx.functionsById.has(id)) return id;
            const file = idx.filesById.get(site.fileId) || paths.get(site.filePath);
            if (file && site.line) {
                const matches = (idx.functionsByFile.get(file.id) || []).filter(fn =>
                    fn.sourceLocation?.line <= site.line && site.line <= (fn.sourceLocation.endLine || fn.sourceLocation.line));
                if (matches.length === 1) return matches[0].id;
            }
            return file?.moduleId || site.moduleId;
        };
    }

    /**
     * Project the selected snapshot into both the inspector and the cutaway. Only member
     * modules contribute cells. A crossing references the peer without adopting its files.
     * @param {any} model @param {any} idx @param {any} group
     */
    function organDetail(model, idx, group) {
        const anatomy = model.anatomy || {};
        const home = new Set(group.moduleIds);
        const modules = group.moduleIds.map(id => idx.modulesById.get(id)).filter(Boolean);
        const groups = anatomy.organGroups || [];
        const owner = organOwners(groups);
        const at = memberAt(idx);
        const local = id => owner.has(id) && idx.functionsById.has(id) ? owner.get(id).id === group.id :
            home.has(idx.functionsById.get(id)?.moduleId || id);
        const functions = Array.from(idx.functionsById.values()).filter(fn => local(fn.id));
        const sources = new Map(modules.flatMap(mod => idx.filesByModule.get(mod.id) || []).map(f => [f.id, f]));
        for (const fn of functions) if (idx.filesById.has(fn.fileId)) sources.set(fn.fileId, idx.filesById.get(fn.fileId));
        const files = Array.from(sources.values());
        const fileIds = new Set(files.map(file => file.id));
        const manifests = new Set((group.evidence && group.evidence.manifestPaths) || []);
        const entries = Array.from(idx.entryPointsById.values()).filter(ep => local(at(ep)));
        const channels = anatomyChannelMap(model);
        const peers = new Set();
        const links = [], ports = [], state = [], dependencies = [];
        const vesselPairs = new Set();

        function link(kind, item, from, to) {
            links.push({ kind, id: item.id, item, title: from + ' → ' + to });
        }
        function port(direction, title, kind, item, site) {
            const id = JSON.stringify([kind, item.id, direction, site && site.fileId, site && site.line, site && site.role]);
            ports.push({ id, title, direction, site, target: { kind, id: item.id, item } });
        }
        entries.forEach(ep => port('inbound', ep.name, 'entryPoint', ep, ep));
        (model.fileDependencies || []).forEach(dep => {
            if (fileIds.has(dep.sourceFileId) && fileIds.has(dep.targetFileId)) {
                link('fileDependency', dep, idx.filesById.get(dep.sourceFileId).name, idx.filesById.get(dep.targetFileId).name);
            }
        });
        (model.moduleVessels || []).forEach(v => {
            const out = home.has(v.sourceModuleId), incoming = home.has(v.targetModuleId);
            if (!out && !incoming) return;
            const from = idx.modulesById.get(v.sourceModuleId), to = idx.modulesById.get(v.targetModuleId);
            if (!from || !to) return;
            if (out && incoming) {
                link('vessel', v, from.modulePath, to.modulePath);
                return;
            }
            const other = out ? to : from;
            const peer = owner.get(other.id);
            if (peer) peers.add(peer);
            const ch = resolveVesselChannel(v, model, channels);
            const info = classifyChannelInfo(v, ch);
            const title = info.badgeLabel + ' · ' + (peer ? peer.name : other.modulePath);
            if (info.isStaticImport) {
                dependencies.push({ kind: 'vessel', id: v.id, item: v, title: from.modulePath + ' → ' + to.modulePath });
            } else {
                vesselPairs.add(JSON.stringify([v.sourceModuleId, v.targetModuleId]));
                port(ch && ch.isBidirectional ? 'bidirectional' : (out ? 'outbound' : 'inbound'), title, 'vessel', v);
            }
        });
        // A resolved call may have only an import in the aggregate vessel scanner.
        for (const source of idx.functionsById.values()) for (const call of source.directCalls || []) {
            const target = idx.functionsById.get(call.functionId);
            if (!target || local(source.id) === local(target.id)) continue;
            const out = local(source.id);
            const other = out ? target : source;
            const peer = owner.get(other.id) || owner.get(other.moduleId);
            if (peer) peers.add(peer);
            if (!owner.has(source.id) && !owner.has(target.id) &&
                vesselPairs.has(JSON.stringify([source.moduleId, target.moduleId]))) continue;
            port(out ? 'outbound' : 'inbound', source.name + ' → ' + target.name + (peer ? ' · ' + peer.name : ''),
                'function', target, call.source);
        }
        (anatomy.externalExchanges || []).forEach(ex => {
            if (!(ex.connectedModuleIds || []).some(id => home.has(id))) return;
            if (ex.peerKind === 'database' || ex.peerKind === 'filesystem') state.push(ex);
            port(ex.direction, ex.peerName, 'externalExchange', ex);
        });
        (anatomy.messageBuses || []).forEach(bus => {
            // A matched subject can establish a possible neighbor without an import or a recorded delivery.
            (bus.deliveries || []).forEach(route => {
                const from = route.sourceFunctionId || route.sourceModuleId;
                const to = route.targetFunctionId || route.targetModuleId;
                const out = local(from);
                if (out === local(to)) return;
                const peer = owner.get(out ? to : from) || owner.get(out ? route.targetModuleId : route.sourceModuleId);
                if (peer) peers.add(peer);
            });
            (bus.subjects || []).forEach(subject => {
                const target = Object.assign({ busId: bus.id, busName: bus.displayName }, subject);
                (subject.publishers || []).concat(subject.subscribers || []).forEach(site => {
                    if (!local(at(site))) return;
                    const direction = site.role === 'request' ? 'bidirectional' : site.role === 'subscribe' ? 'inbound' : 'outbound';
                    port(direction, site.role + ' · ' + subject.subject, 'messageSubject', target, site);
                });
            });
        });
        return {
            modules, files, functions, links, ports, dependencies, state, neighbors: Array.from(peers),
            manifests: files.filter(file => manifests.has(file.filePath)),
            entries
        };
    }

    /**
     * Filter an organism model to a folder scope while preserving exact saved
     * repository coordinates in `layout` (REQ-002, REQ-003, DEC-011).
     * @param {any} model
     * @param {any} layout
     * @param {string|null|undefined} folderPath
     */
    function filterModelByFolder(model, layout, folderPath) {
        const normalizedFolder = normalizePath(folderPath);
        if (!model || !normalizedFolder) {
            return {
                model: model || null,
                layout: layout || null,
                filtered: false,
                folderPath: null
            };
        }

        const keptFiles = (model.files || []).filter(function (f) {
            return isPathInFolder(f.filePath, normalizedFolder);
        });
        const keptFileIds = new Set(keptFiles.map(function (f) { return f.id; }));
        const keptModuleIdsFromFiles = new Set(keptFiles.map(function (f) { return f.moduleId; }));

        const keptModules = (model.modules || []).filter(function (m) {
            return isPathInFolder(m.modulePath, normalizedFolder) || keptModuleIdsFromFiles.has(m.id);
        }).map(function (m) {
            const entryPoints = (m.entryPoints || []).filter(function (ep) {
                return isPathInFolder(ep.filePath, normalizedFolder);
            });
            return Object.assign({}, m, { entryPoints: entryPoints });
        });
        const keptModuleIds = new Set(keptModules.map(function (m) { return m.id; }));

        const keptFunctions = (model.functions || []).filter(function (fn) {
            return keptFileIds.has(fn.fileId) || isPathInFolder(fn.filePath, normalizedFolder);
        });

        // Dependencies only survive if BOTH endpoints belong to the selected folder scope (DEC-011).
        const keptFileDeps = (model.fileDependencies || []).filter(function (dep) {
            return keptFileIds.has(dep.sourceFileId) && keptFileIds.has(dep.targetFileId);
        });

        const keptVessels = (model.moduleVessels || []).filter(function (v) {
            if (!keptModuleIds.has(v.sourceModuleId) || !keptModuleIds.has(v.targetModuleId)) return false;
            if (!v.evidence || !v.evidence.length) return true;
            return v.evidence.some(function (ev) {
                return isPathInFolder(ev.sourceFilePath, normalizedFolder) &&
                    isPathInFolder(ev.targetFilePath, normalizedFolder);
            });
        }).map(function (v) {
            if (!v.evidence || !v.evidence.length) return v;
            const scopedEvidence = v.evidence.filter(function (ev) {
                return isPathInFolder(ev.sourceFilePath, normalizedFolder) &&
                    isPathInFolder(ev.targetFilePath, normalizedFolder);
            });
            const distinctKeys = new Set(scopedEvidence.map(function (ev) {
                return ev.sourceFilePath + ':' + ev.line + '->' + ev.targetFilePath;
            }));
            return Object.assign({}, v, {
                evidence: scopedEvidence,
                distinctLineCount: distinctKeys.size || v.distinctLineCount
            });
        });

        // Re-aggregate language reports for the scoped files/functions.
        /** @type {Map<string, any>} */
        const langMap = new Map();
        keptFiles.forEach(function (f) {
            const lang = f.language || 'other';
            let rep = langMap.get(lang);
            if (!rep) {
                rep = { language: lang, precision: f.precision || 'filesOnly', fileCount: 0, functionCount: 0, parsedFileCount: 0 };
                langMap.set(lang, rep);
            }
            rep.fileCount += 1;
            if (f.isParsed) rep.parsedFileCount += 1;
            if (f.precision === 'filesAndFunctions') rep.precision = 'filesAndFunctions';
        });
        keptFunctions.forEach(function (fn) {
            const lang = fn.language || 'other';
            const rep = langMap.get(lang);
            if (rep) rep.functionCount += 1;
        });

        let filteredAnatomy = model.anatomy || null;
        if (model.anatomy) {
            const rawAnatomy = model.anatomy;
            /** @type {Record<string, any>} */
            const keptOrgans = {};
            if (rawAnatomy.organs) {
                Object.keys(rawAnatomy.organs).forEach(function (mId) {
                    if (keptModuleIds.has(mId)) keptOrgans[mId] = rawAnatomy.organs[mId];
                });
            }
            const keptChannels = (rawAnatomy.channels || []).filter(function (ch) {
                return keptModuleIds.has(ch.sourceModuleId) && keptModuleIds.has(ch.targetModuleId);
            });
            const keptFlows = (rawAnatomy.vitalFlows || []).filter(function (fl) {
                return (fl.involvedModuleIds || []).some(function (id) { return keptModuleIds.has(id); });
            });
            const keptExchanges = (rawAnatomy.externalExchanges || []).filter(function (ex) {
                return (ex.connectedModuleIds || []).some(function (id) { return keptModuleIds.has(id); });
            }).map(function (ex) {
                return Object.assign({}, ex, {
                    connectedModuleIds: (ex.connectedModuleIds || []).filter(function (id) { return keptModuleIds.has(id); })
                });
            });
            const keptEntries = new Set(keptModules.flatMap(m => m.entryPoints.map(ep => ep.id)));
            const keptGroups = (rawAnatomy.organGroups || []).map(function (group) {
                const moduleIds = (group.moduleIds || []).filter(id => keptModuleIds.has(id));
                // Keep identity and placement. The full group's summary may refer to an excluded entry.
                const evidence = group.evidence && Object.assign({}, group.evidence, {
                    fileIds: group.evidence.fileIds.filter(id => keptFileIds.has(id)),
                    manifestPaths: group.evidence.manifestPaths.filter(path => isPathInFolder(path, normalizedFolder)),
                    entryPointIds: group.evidence.entryPointIds.filter(id => keptEntries.has(id)),
                    responsibility: null
                });
                return Object.assign({}, group, { moduleIds, evidence });
            }).filter(function (group) { return group.moduleIds.length > 0; });
            const keptBuses = (rawAnatomy.messageBuses || []).map(function (bus) {
                /** @param {any} ep */
                function kept(ep) { return keptModuleIds.has(ep.moduleId); }
                const subjects = (bus.subjects || []).map(function (subject) {
                    return Object.assign({}, subject, {
                        publishers: (subject.publishers || []).filter(kept),
                        subscribers: (subject.subscribers || []).filter(kept)
                    });
                }).filter(function (subject) { return subject.publishers.length + subject.subscribers.length > 0; });
                return Object.assign({}, bus, {
                    subjects: subjects,
                    deliveries: (bus.deliveries || []).filter(function (d) {
                        return keptModuleIds.has(d.sourceModuleId) && keptModuleIds.has(d.targetModuleId);
                    }),
                    moduleIds: (bus.moduleIds || []).filter(function (id) { return keptModuleIds.has(id); })
                });
            }).filter(function (bus) { return bus.moduleIds.length > 0; });
            filteredAnatomy = Object.assign({}, rawAnatomy, {
                organs: keptOrgans,
                channels: keptChannels,
                vitalFlows: keptFlows,
                externalExchanges: keptExchanges,
                organGroups: keptGroups,
                messageBuses: keptBuses
            });
        }

        const filteredModel = Object.assign({}, model, {
            modules: keptModules,
            files: keptFiles,
            functions: keptFunctions,
            fileDependencies: keptFileDeps,
            moduleVessels: keptVessels,
            anatomy: filteredAnatomy,
            languageReports: Array.from(langMap.values()).sort(function (a, b) {
                return b.fileCount - a.fileCount || a.language.localeCompare(b.language);
            })
        });

        // Preserve exact repository map coordinates in layout without mutating them (REQ-003, DEC-011).
        return {
            model: filteredModel,
            layout: layout || null,
            filtered: true,
            folderPath: normalizedFolder
        };
    }

    /**
     * Resolve deterministic 3D position + radius for a module, file, or function.
     * Always prefers saved layout coordinates when present.
     * @param {any} item
     * @param {'module'|'file'|'function'} kind
     * @param {any} model
     * @param {any} layout
     * @param {any=} idx
     * @returns {{ position: Vec3, radius: number }}
     */
    function resolveNodeTransform(item, kind, model, layout, idx) {
        if (!item) return { position: { x: 0, y: 0, z: 0 }, radius: 1 };
        const lay = layout || {};
        if (kind === 'module') {
            const saved = lay.modulePositions && lay.modulePositions[item.id];
            if (saved && saved.position) {
                return {
                    position: { x: Number(saved.position.x) || 0, y: Number(saved.position.y) || 0, z: Number(saved.position.z) || 0 },
                    radius: Number(saved.radius) || organRadius(item.loc)
                };
            }
            const modules = (model && model.modules) || [];
            const i = Math.max(0, modules.findIndex(function (m) { return m.id === item.id; }));
            const golden = 2.399963229728653;
            const ring = Math.sqrt(i + 1) * 11.5;
            const theta = i * golden;
            const y = (hashUnit(item.id, 3) - 0.5) * 14;
            return {
                position: { x: Math.cos(theta) * ring, y: y, z: Math.sin(theta) * ring },
                radius: organRadius(item.loc)
            };
        }

        if (kind === 'file') {
            const savedF = lay.filePositions && lay.filePositions[item.id];
            if (savedF && savedF.position) {
                return {
                    position: { x: Number(savedF.position.x) || 0, y: Number(savedF.position.y) || 0, z: Number(savedF.position.z) || 0 },
                    radius: Number(savedF.radius) || Math.max(0.28, Math.min(1.3, 0.22 + Math.cbrt(Math.max(1, item.loc || 1)) * 0.08))
                };
            }
            const index = idx || indexModel(model);
            const mod = index.modulesById.get(item.moduleId);
            const modTf = mod ? resolveNodeTransform(mod, 'module', model, layout, index) : { position: { x: 0, y: 0, z: 0 }, radius: 2.5 };
            const siblings = index.filesByModule.get(item.moduleId) || [item];
            const fi = Math.max(0, siblings.findIndex(function (f) { return f.id === item.id; }));
            const count = Math.max(1, siblings.length);
            const phi = Math.acos(1 - (2 * (fi + 0.5)) / count);
            const thetaF = Math.PI * (1 + Math.sqrt(5)) * fi;
            const radial = modTf.radius * (0.28 + 0.44 * Math.cbrt((fi + 1) / (count + 1)));
            return {
                position: {
                    x: modTf.position.x + Math.sin(phi) * Math.cos(thetaF) * radial,
                    y: modTf.position.y + Math.cos(phi) * radial,
                    z: modTf.position.z + Math.sin(phi) * Math.sin(thetaF) * radial
                },
                radius: Math.max(0.26, Math.min(modTf.radius * 0.34, 0.22 + Math.cbrt(Math.max(1, item.loc || 1)) * 0.075))
            };
        }

        const savedFn = lay.functionPositions && lay.functionPositions[item.id];
        if (savedFn && savedFn.position) {
            return {
                position: { x: Number(savedFn.position.x) || 0, y: Number(savedFn.position.y) || 0, z: Number(savedFn.position.z) || 0 },
                radius: Number(savedFn.radius) || Math.max(0.11, Math.min(0.45, 0.1 + Math.cbrt(Math.max(1, item.loc || 1)) * 0.032))
            };
        }
        const indexFn = idx || indexModel(model);
        const file = indexFn.filesById.get(item.fileId);
        const fileTf = file ? resolveNodeTransform(file, 'file', model, layout, indexFn) : { position: { x: 0, y: 0, z: 0 }, radius: 0.6 };
        const fileFns = indexFn.functionsByFile.get(item.fileId) || [item];
        // Group closely by enclosingType inside the file cell.
        const typeKey = item.enclosingType || '__top__';
        const typeOffsetAngle = hashUnit(item.fileId + '|' + typeKey, 7) * Math.PI * 2;
        const typeOffsetDist = item.enclosingType ? fileTf.radius * 0.28 : 0;
        const cx = fileTf.position.x + Math.cos(typeOffsetAngle) * typeOffsetDist;
        const cy = fileTf.position.y + (hashUnit(typeKey, 11) - 0.5) * typeOffsetDist;
        const cz = fileTf.position.z + Math.sin(typeOffsetAngle) * typeOffsetDist;
        const fni = Math.max(0, fileFns.findIndex(function (f) { return f.id === item.id; }));
        const fnCount = Math.max(1, fileFns.length);
        const phiFn = Math.acos(1 - (2 * (fni + 0.5)) / fnCount);
        const thetaFn = Math.PI * (1 + Math.sqrt(5)) * fni;
        const rFn = fileTf.radius * 0.42;
        return {
            position: {
                x: cx + Math.sin(phiFn) * Math.cos(thetaFn) * rFn,
                y: cy + Math.cos(phiFn) * rFn,
                z: cz + Math.sin(phiFn) * Math.sin(thetaFn) * rFn
            },
            radius: Math.max(0.1, Math.min(fileTf.radius * 0.34, 0.09 + Math.cbrt(Math.max(1, item.loc || 1)) * 0.028))
        };
    }

    /**
     * Resolve a playback target's 3D coordinates (function -> file -> module fallback).
     * @param {{ moduleId?: string|null, fileId?: string|null, functionId?: string|null }|null|undefined} resolution
     * @param {any} model
     * @param {any} layout
     * @param {any=} idx
     * @returns {{ position: Vec3, radius: number, kind: 'function'|'file'|'module', id: string }|null}
     */
    function resolveTargetPoint(resolution, model, layout, idx) {
        if (!resolution || !model) return null;
        const index = idx || indexModel(model);
        if (resolution.functionId && index.functionsById.has(resolution.functionId)) {
            const fn = index.functionsById.get(resolution.functionId);
            const tfFn = resolveNodeTransform(fn, 'function', model, layout, index);
            return { position: tfFn.position, radius: tfFn.radius, kind: 'function', id: fn.id };
        }
        if (resolution.fileId && index.filesById.has(resolution.fileId)) {
            const file = index.filesById.get(resolution.fileId);
            const tfF = resolveNodeTransform(file, 'file', model, layout, index);
            return { position: tfF.position, radius: tfF.radius, kind: 'file', id: file.id };
        }
        if (resolution.moduleId && index.modulesById.has(resolution.moduleId)) {
            const mod = index.modulesById.get(resolution.moduleId);
            const tfM = resolveNodeTransform(mod, 'module', model, layout, index);
            return { position: tfM.position, radius: tfM.radius, kind: 'module', id: mod.id };
        }
        return null;
    }

    /**
     * Bounding sphere of visible organs for framing / fitting camera.
     * @param {any} model
     * @param {any} layout
     * @param {any=} idx
     * @returns {{ center: Vec3, radius: number }}
     */
    function computeBounds(model, layout, idx) {
        const modules = (model && model.modules) || [];
        if (!modules.length) return { center: { x: 0, y: 0, z: 0 }, radius: 12 };
        const index = idx || indexModel(model);
        let minX = Infinity, minY = Infinity, minZ = Infinity;
        let maxX = -Infinity, maxY = -Infinity, maxZ = -Infinity;
        modules.forEach(function (mod) {
            const tf = resolveNodeTransform(mod, 'module', model, layout, index);
            minX = Math.min(minX, tf.position.x - tf.radius);
            minY = Math.min(minY, tf.position.y - tf.radius);
            minZ = Math.min(minZ, tf.position.z - tf.radius);
            maxX = Math.max(maxX, tf.position.x + tf.radius);
            maxY = Math.max(maxY, tf.position.y + tf.radius);
            maxZ = Math.max(maxZ, tf.position.z + tf.radius);
        });
        const cx = (minX + maxX) * 0.5;
        const cy = (minY + maxY) * 0.5;
        const cz = (minZ + maxZ) * 0.5;
        const dx = (maxX - minX) * 0.5;
        const dy = (maxY - minY) * 0.5;
        const dz = (maxZ - minZ) * 0.5;
        return {
            center: { x: cx, y: cy, z: cz },
            radius: Math.max(6, Math.sqrt(dx * dx + dy * dy + dz * dz))
        };
    }

    /**
     * Compute distance-based Level of Detail for organs, files, functions, and file-level vessels.
     * Keeps overview orbiting lightweight at 30+ FPS even on ~100,000 LOC repositories (REQ-002).
     * @param {Vec3} cameraPos
     * @param {any} model
     * @param {any} layout
     * @param {string|null=} selectedModuleId
     * @param {{ maxFileCells?: number, maxFunctionCells?: number, maxFileVessels?: number, activeModuleIds?: Set<string>|null }=} options
     */
    function computeLOD(cameraPos, model, layout, selectedModuleId, options) {
        const opts = options || {};
        const maxFileCells = opts.maxFileCells || 1400;
        const maxFunctionCells = opts.maxFunctionCells || 2600;
        const maxFileVessels = opts.maxFileVessels || 420;
        const activeModuleIds = opts.activeModuleIds || null;
        const cam = cameraPos || { x: 0, y: 0, z: 60 };

        /** @type {Record<string, 'overview'|'cells'|'functions'>} */
        const byModule = {};
        /** @type {Set<string>} */ const showFileIds = new Set();
        /** @type {Set<string>} */ const showFunctionIds = new Set();
        /** @type {Set<string>} */ const showFileDepIds = new Set();
        const detailCounts = { overview: 0, cells: 0, functions: 0 };

        if (!model || !(model.modules || []).length) {
            return {
                byModule: byModule,
                showFileIds: showFileIds,
                showFunctionIds: showFunctionIds,
                showFileDepIds: showFileDepIds,
                detailCounts: detailCounts
            };
        }

        const idx = indexModel(model);
        const ranked = (model.modules || []).map(function (mod) {
            const tf = resolveNodeTransform(mod, 'module', model, layout, idx);
            const dx = cam.x - tf.position.x;
            const dy = cam.y - tf.position.y;
            const dz = cam.z - tf.position.z;
            const dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
            const ratio = dist / Math.max(tf.radius, 1);
            const isSelected = Boolean(selectedModuleId && mod.id === selectedModuleId);
            const isExcited = Boolean(activeModuleIds && activeModuleIds.has(mod.id));
            return { mod: mod, tf: tf, dist: dist, ratio: ratio, isSelected: isSelected, isExcited: isExcited };
        }).sort(function (a, b) {
            if (a.isSelected !== b.isSelected) return a.isSelected ? -1 : 1;
            if (a.isExcited !== b.isExcited) return a.isExcited ? -1 : 1;
            return a.ratio - b.ratio;
        });

        let fileBudget = maxFileCells;
        let fnBudget = maxFunctionCells;
        let depBudget = maxFileVessels;

        ranked.forEach(function (entry) {
            const mod = entry.mod;
            const files = idx.filesByModule.get(mod.id) || [];
            const fns = idx.functionsByModule.get(mod.id) || [];
            /** @type {'overview'|'cells'|'functions'} */
            let level = 'overview';

            if (entry.isSelected || entry.ratio < 3.6 || entry.dist < entry.tf.radius * 2.8 + 7.5) {
                level = 'functions';
            } else if (entry.isExcited || entry.ratio < 6.4 || entry.dist < entry.tf.radius * 4.8 + 13) {
                level = 'cells';
            }

            if (level === 'functions') {
                if (entry.isSelected || fileBudget > 0) {
                    const takeFiles = entry.isSelected ? files : files.slice(0, Math.max(0, fileBudget));
                    takeFiles.forEach(function (f) { showFileIds.add(f.id); });
                    fileBudget = Math.max(0, fileBudget - takeFiles.length);
                } else {
                    level = 'overview';
                }
                if (level === 'functions' && (entry.isSelected || fnBudget > 0)) {
                    const takeFns = entry.isSelected ? fns.slice(0, Math.max(fns.length, maxFunctionCells)) : fns.slice(0, Math.max(0, fnBudget));
                    takeFns.forEach(function (fn) { showFunctionIds.add(fn.id); });
                    fnBudget = Math.max(0, fnBudget - takeFns.length);
                } else if (level === 'functions') {
                    level = 'cells';
                }
            } else if (level === 'cells') {
                if (fileBudget > 0 && files.length) {
                    const take = files.slice(0, Math.max(0, fileBudget));
                    take.forEach(function (f) { showFileIds.add(f.id); });
                    fileBudget = Math.max(0, fileBudget - take.length);
                } else {
                    level = 'overview';
                }
            }

            byModule[mod.id] = level;
            detailCounts[level] += 1;

            // Expand file-level vessels for selected organ or very close organs.
            if (level === 'functions' && depBudget > 0) {
                const deps = idx.fileDepsByModule.get(mod.id) || [];
                for (let i = 0; i < deps.length && depBudget > 0; i++) {
                    const d = deps[i];
                    if (!showFileDepIds.has(d.id)) {
                        showFileDepIds.add(d.id);
                        depBudget -= 1;
                    }
                }
            }
        });

        return {
            byModule: byModule,
            showFileIds: showFileIds,
            showFunctionIds: showFunctionIds,
            showFileDepIds: showFileDepIds,
            detailCounts: detailCounts
        };
    }

    /**
     * Extract target information for a span strictly from its import-time resolution (REQ-005).
     * Never invents targets for unmapped spans.
     * @param {any} span
     */
    function spanTargetInfo(span) {
        const res = span && span.resolution;
        if (!res || res.status !== 'mapped') {
            return {
                mapped: false,
                precision: 'none',
                source: (res && res.source) || 'unmapped',
                moduleId: null,
                fileId: null,
                functionId: null,
                targetId: null,
                filePath: (res && res.filePath) || null,
                line: (res && res.line) || null,
                label: (res && res.label) || (span && span.name) || 'Unmapped span'
            };
        }
        const targetId = res.functionId
            ? 'function:' + res.functionId
            : res.fileId
                ? 'file:' + res.fileId
                : res.moduleId
                    ? 'module:' + res.moduleId
                    : null;
        return {
            mapped: Boolean(targetId),
            precision: res.precision || (res.functionId ? 'function' : res.fileId ? 'file' : res.moduleId ? 'module' : 'none'),
            source: res.source || 'mapping',
            moduleId: res.moduleId || null,
            fileId: res.fileId || null,
            functionId: res.functionId || null,
            targetId: targetId,
            filePath: res.filePath || null,
            line: typeof res.line === 'number' ? res.line : null,
            label: res.label || span.name || ''
        };
    }

    /**
     * Collect sorted unique event timestamps (ms) for next/prev event stepping (REQ-005).
     * @param {any} recording
     * @returns {number[]}
     */
    function collectEventTimestamps(recording) {
        if (!recording) return [];
        if (recording.playbackTimestamps?.length) return recording.playbackTimestamps[0] > 0 ?
            [0, ...recording.playbackTimestamps] : recording.playbackTimestamps;
        /** @type {Set<number>} */
        const stamps = new Set();
        stamps.add(0);
        const add = function (v) {
            if (typeof v === 'number' && Number.isFinite(v) && v >= 0) {
                stamps.add(v);
            }
        };
        add(recording.durationMs);
        (recording.spans || []).forEach(function (span) {
            add(span.startOffsetMs);
            add(span.endOffsetMs);
            (span.events || []).forEach(function (ev) { add(ev.offsetMs); });
        });
        (recording.messageLinks || []).forEach(function (link) {
            add(link.sendOffsetMs);
            add(link.receiveOffsetMs);
        });
        (recording.observationGaps || []).forEach(function (gap) {
            add(gap.startOffsetMs);
            add(gap.endOffsetMs);
        });
        return Array.from(stamps).sort(function (a, b) { return a - b; });
    }

    /**
     * Step forward to the next distinct event timestamp.
     * @param {number[]} timestamps
     * @param {number} currentMs
     * @returns {number}
     */
    function nextEventTime(timestamps, currentMs) {
        if (!timestamps || !timestamps.length) return currentMs || 0;
        const cur = Number(currentMs) || 0;
        for (let i = 0; i < timestamps.length; i++) {
            if (timestamps[i] > cur + 1e-9) return timestamps[i];
        }
        return timestamps[timestamps.length - 1];
    }

    /**
     * Step backward to the previous distinct event timestamp.
     * @param {number[]} timestamps
     * @param {number} currentMs
     * @returns {number}
     */
    function prevEventTime(timestamps, currentMs) {
        if (!timestamps || !timestamps.length) return 0;
        const cur = Number(currentMs) || 0;
        for (let i = timestamps.length - 1; i >= 0; i--) {
            if (timestamps[i] < cur - 1e-9) return timestamps[i];
        }
        return timestamps[0];
    }

    /**
     * Check whether an interval [start, end] is active at instant `t`.
     * @param {number} start
     * @param {number} end
     * @param {number} t
     * @returns {boolean}
     */
    function isIntervalActive(start, end, t) {
        const s = Number(start) || 0;
        const e = Math.max(s, Number(end) || 0);
        if (e === s) return Math.abs(t - s) <= 1e-9;
        return t >= s - 1e-9 && t < e - 1e-9;
    }

    /**
     * Deterministically evaluate the complete playback state of a single recording
     * at instant `elapsedMs` (REQ-005).
     * Seeking to any instant produces the exact same state regardless of history.
     * @param {any} recording
     * @param {number} elapsedMs
     */
    function evaluatePlayback(recording, elapsedMs) {
        const durationMs = recording && typeof recording.durationMs === 'number' ? Math.max(0, recording.durationMs) : 0;
        const t = Math.max(0, Math.min(Number(elapsedMs) || 0, durationMs));
        const timestamps = collectEventTimestamps(recording);

        /** @type {any[]} */ const activeSpans = [];
        /** @type {any[]} */ const activeMappedSpans = [];
        /** @type {any[]} */ const activeWaitingSpans = [];
        /** @type {any[]} */ const activeUnmappedSpans = [];
        /** @type {any[]} */ const activeGaps = [];
        /** @type {any[]} */ const activePulses = [];
        /** @type {any[]} */ const messageEvents = [];
        /** @type {any[]} */ const connectedMessagePairs = [];
        /** @type {any[]} */ const errorMarkers = [];
        /** @type {Record<string, any>} */ const targetHighlights = {};

        if (!recording) {
            return {
                elapsedMs: t,
                durationMs: durationMs,
                activeSpans: activeSpans,
                activeMappedSpans: activeMappedSpans,
                activeWaitingSpans: activeWaitingSpans,
                activeUnmappedSpans: activeUnmappedSpans,
                activeGaps: activeGaps,
                activePulses: activePulses,
                messageEvents: messageEvents,
                connectedMessagePairs: connectedMessagePairs,
                errorMarkers: errorMarkers,
                targetHighlights: targetHighlights,
                eventTimestamps: timestamps
            };
        }

        const spans = recording.spans || [];
        /** @type {Map<string, any>} */ const spanByKey = new Map();
        /** @type {Map<string, any>} */ const spanByTraceAndId = new Map();
        /** @type {Map<string, any>} */ const targetBySpanKey = new Map();

        spans.forEach(function (span) {
            spanByKey.set(span.spanKey, span);
            if (span.traceId && span.spanId) {
                spanByTraceAndId.set(span.traceId + ':' + span.spanId, span);
            }
            targetBySpanKey.set(span.spanKey, spanTargetInfo(span));
        });

        /**
         * Ensure a highlight bucket exists for a mapped target ID.
         * @param {string} id
         * @param {any} target
         */
        function ensureHighlight(id, target) {
            let bucket = targetHighlights[id];
            if (!bucket) {
                bucket = {
                    targetId: id,
                    moduleId: target.moduleId,
                    fileId: target.fileId,
                    functionId: target.functionId,
                    precision: target.precision,
                    activeCount: 0,
                    waitCount: 0,
                    retryCount: 0,
                    hasError: false,
                    excite: 0,
                    wait: 0,
                    spanKeys: []
                };
                targetHighlights[id] = bucket;
            }
            return bucket;
        }

        spans.forEach(function (span) {
            const target = targetBySpanKey.get(span.spanKey);
            const active = isIntervalActive(span.startOffsetMs, span.endOffsetMs, t);
            const isWait = Boolean(span.isWaitingInterval);
            const isRetry = Boolean(span.isRetryAttempt);

            // Separate message send & receive events preserved from OTLP profile (REQ-005).
            (span.events || []).forEach(function (ev, evIdx) {
                if (ev.kind === 'messageSend' || ev.kind === 'messageReceive') {
                    const offset = Number(ev.offsetMs) || 0;
                    const eventActive = offset <= t && t <= Math.max(offset + 45, span.endOffsetMs || offset);
                    messageEvents.push({
                        id: ev.occurrenceId || span.spanKey + ':event:' + evIdx,
                        spanKey: span.spanKey,
                        kind: ev.kind,
                        name: ev.name || ev.kind,
                        offsetMs: offset,
                        messageId: ev.messageId || null,
                        destination: ev.destination || null,
                        target: target,
                        occurred: offset <= t,
                        active: eventActive
                    });
                }
            });

            // Recorded errors leave persistent inspectable markers after playback (REQ-005).
            if (span.statusCode === 'error' && (Number(span.startOffsetMs) || 0) <= t + 0.0001) {
                errorMarkers.push({
                    id: 'err:' + span.spanKey,
                    spanKey: span.spanKey,
                    name: span.name,
                    serviceName: span.serviceName,
                    statusMessage: span.statusMessage || 'Recorded error',
                    startOffsetMs: span.startOffsetMs,
                    endOffsetMs: span.endOffsetMs,
                    stepKey: span.stepKey || null,
                    attemptNumber: span.attemptNumber || 1,
                    target: target,
                    mapped: target.mapped,
                    resolution: span.resolution || null
                });
                if (target.mapped && target.targetId) {
                    const hbErr = ensureHighlight(target.targetId, target);
                    hbErr.hasError = true;
                }
            }

            if (!active) return;

            const spanEntry = {
                span: span,
                spanKey: span.spanKey,
                target: target,
                isWaitingInterval: isWait,
                isRetryAttempt: isRetry,
                progress: span.durationMs > 0 ? Math.max(0, Math.min(1, (t - span.startOffsetMs) / span.durationMs)) : 1
            };
            activeSpans.push(spanEntry);

            if (!target.mapped) {
                // Spans without a unique target remain visible on the timeline without highlighting the organism (REQ-005).
                activeUnmappedSpans.push(spanEntry);
                return;
            }

            if (isWait) {
                activeWaitingSpans.push(spanEntry);
                const waitBucket = ensureHighlight(target.targetId, target);
                waitBucket.waitCount += 1;
                waitBucket.wait = Math.min(1, waitBucket.wait + 0.85);
                waitBucket.spanKeys.push(span.spanKey);
            } else {
                activeMappedSpans.push(spanEntry);
                const bucket = ensureHighlight(target.targetId, target);
                bucket.activeCount += 1;
                bucket.excite = Math.min(1, bucket.excite + 0.9);
                bucket.spanKeys.push(span.spanKey);
                if (isRetry) bucket.retryCount += 1;
            }

            // Parent -> child causal pulse between mapped cells/organs (REQ-005).
            if (span.parentSpanId && span.traceId) {
                const parentSpan = spanByTraceAndId.get(span.traceId + ':' + span.parentSpanId);
                const parentTarget = parentSpan ? targetBySpanKey.get(parentSpan.spanKey) : null;
                if (parentSpan && parentTarget && parentTarget.mapped) {
                    const pulseDur = Math.max(1, Math.min(280, Math.max(40, (span.durationMs || 80) * 0.65)));
                    const elapsedInSpan = Math.max(0, t - span.startOffsetMs);
                    const progress = Math.max(0, Math.min(1, elapsedInSpan / pulseDur));
                    activePulses.push({
                        id: 'call:' + parentSpan.spanKey + '->' + span.spanKey,
                        kind: isRetry ? 'retry' : (isWait ? 'wait' : 'call'),
                        spanKey: span.spanKey,
                        sourceSpanKey: parentSpan.spanKey,
                        sourceTarget: parentTarget,
                        target: target,
                        progress: progress,
                        isRetry: isRetry,
                        attemptNumber: span.attemptNumber || 1,
                        retryOfSpanKey: span.retryOfSpanKey || null,
                        stepKey: span.stepKey || null
                    });
                }
            }

            // Explicitly linked retry attempts repeat a pulse at the target cell even without a different parent (REQ-005, REQ-006).
            if (isRetry) {
                const retryOf = span.retryOfSpanKey ? spanByKey.get(span.retryOfSpanKey) : null;
                const retrySourceTarget = (retryOf && targetBySpanKey.get(retryOf.spanKey) && targetBySpanKey.get(retryOf.spanKey).mapped)
                    ? targetBySpanKey.get(retryOf.spanKey)
                    : target;
                const alreadyAdded = activePulses.some(function (p) { return p.spanKey === span.spanKey && p.isRetry; });
                if (!alreadyAdded) {
                    activePulses.push({
                        id: 'retry:' + span.spanKey,
                        kind: 'retry',
                        spanKey: span.spanKey,
                        sourceSpanKey: span.retryOfSpanKey || span.spanKey,
                        sourceTarget: retrySourceTarget,
                        target: target,
                        progress: spanEntry.progress,
                        isRetry: true,
                        attemptNumber: span.attemptNumber || 2,
                        retryOfSpanKey: span.retryOfSpanKey || null,
                        stepKey: span.stepKey || null
                    });
                }
            }
        });

        // Connect message send -> receive ONLY when recorded trace context or causal link supports it (REQ-005).
        (recording.messageLinks || []).forEach(function (link) {
            const sendSpan = spanByKey.get(link.sendSpanKey);
            const recvSpan = spanByKey.get(link.receiveSpanKey);
            const sendTarget = sendSpan ? targetBySpanKey.get(sendSpan.spanKey) : null;
            const recvTarget = recvSpan ? targetBySpanKey.get(recvSpan.spanKey) : null;
            const sendT = Number(link.sendOffsetMs) || 0;
            const recvT = Math.max(sendT, Number(link.receiveOffsetMs) || sendT);
            const active = recvT > sendT
                ? (t >= sendT && t < recvT)
                : (Math.abs(t - sendT) <= 1e-9);
            const progress = recvT > sendT ? Math.max(0, Math.min(1, (t - sendT) / (recvT - sendT))) : 1;

            const pair = {
                id: link.id || ('msg:' + link.sendSpanKey + '->' + link.receiveSpanKey),
                sendSpanKey: link.sendSpanKey,
                receiveSpanKey: link.receiveSpanKey,
                sendOffsetMs: sendT,
                receiveOffsetMs: recvT,
                causalKind: link.causalKind || 'spanLink',
                messageId: link.messageId || null,
                destination: link.destination || null,
                sendTarget: sendTarget,
                receiveTarget: recvTarget,
                active: active,
                occurred: sendT <= t + 0.0001,
                progress: progress
            };
            connectedMessagePairs.push(pair);

            if (active && sendTarget && sendTarget.mapped && recvTarget && recvTarget.mapped) {
                activePulses.push({
                    id: 'msgpulse:' + pair.id,
                    kind: 'message',
                    spanKey: link.receiveSpanKey,
                    sourceSpanKey: link.sendSpanKey,
                    sourceTarget: sendTarget,
                    target: recvTarget,
                    progress: progress,
                    isRetry: false,
                    causalKind: pair.causalKind,
                    messageId: pair.messageId,
                    destination: pair.destination
                });
            }
        });

        // Observation gaps (unobserved periods) remain distinct from unmapped spans (REQ-005).
        (recording.observationGaps || []).forEach(function (gap) {
            if (isIntervalActive(gap.startOffsetMs, gap.endOffsetMs, t)) {
                activeGaps.push(gap);
            }
        });

        return {
            elapsedMs: t,
            durationMs: durationMs,
            activeSpans: activeSpans,
            activeMappedSpans: activeMappedSpans,
            activeWaitingSpans: activeWaitingSpans,
            activeUnmappedSpans: activeUnmappedSpans,
            activeGaps: activeGaps,
            activePulses: activePulses,
            messageEvents: messageEvents,
            connectedMessagePairs: connectedMessagePairs,
            errorMarkers: errorMarkers,
            targetHighlights: targetHighlights,
            eventTimestamps: timestamps
        };
    }

    /**
     * Check whether two recordings are eligible for two-trace comparison (REQ-006).
     * Both MUST reference the exact same source snapshot identity.
     * @param {any} recA
     * @param {any} recB
     * @returns {boolean}
     */
    function canCompareRecordings(recA, recB) {
        if (!recA || !recB) return false;
        if (!recA.snapshotId || !recB.snapshotId) return false;
        if (recA.snapshotId !== recB.snapshotId) return false;
        if (recA.recordingId && recB.recordingId && recA.recordingId === recB.recordingId) return false;
        return true;
    }

    /**
     * Return recordings eligible to compare on `snapshotId` (REQ-006).
     * Strictly rejects recordings referencing any other snapshotId, even with the same gitRevision.
     * @param {any[]} recordings
     * @param {string|null|undefined} snapshotId
     * @param {string|null=} excludeRecordingId
     * @returns {any[]}
     */
    function eligibleComparisonPairs(recordings, snapshotId, excludeRecordingId) {
        if (!snapshotId || !Array.isArray(recordings)) return [];
        return recordings.filter(function (rec) {
            if (!rec || rec.snapshotId !== snapshotId) return false;
            if (excludeRecordingId && rec.recordingId === excludeRecordingId) return false;
            return true;
        });
    }

    /**
     * Track each visit to every mapped target cell inside one recording so a second
     * visit or retry stays visible as its own numbered occurrence (REQ-006).
     * @param {any} recording
     * @param {number} elapsedMs
     * @returns {any[]}
     */
    function computeVisitOccurrences(recording, elapsedMs) {
        if (!recording || !Array.isArray(recording.spans)) return [];
        const sorted = recording.spans.slice().sort(function (a, b) {
            return (a.startOffsetMs - b.startOffsetMs) || String(a.spanKey).localeCompare(String(b.spanKey));
        });
        /** @type {Map<string, number>} */
        const counts = new Map();
        /** @type {any[]} */
        const visits = [];
        sorted.forEach(function (span) {
            const target = spanTargetInfo(span);
            if (!target.mapped || !target.targetId) return;
            const prev = counts.get(target.targetId) || 0;
            const occurrenceIndex = prev + 1;
            counts.set(target.targetId, occurrenceIndex);
            visits.push({
                spanKey: span.spanKey,
                targetId: target.targetId,
                target: target,
                occurrenceIndex: occurrenceIndex,
                isRepeatedVisit: occurrenceIndex > 1,
                isRetryAttempt: Boolean(span.isRetryAttempt),
                isWaitingInterval: Boolean(span.isWaitingInterval),
                stepKey: span.stepKey || null,
                attemptNumber: span.attemptNumber || 1,
                startOffsetMs: span.startOffsetMs,
                endOffsetMs: span.endOffsetMs,
                active: isIntervalActive(span.startOffsetMs, span.endOffsetMs, elapsedMs),
                occurred: (Number(span.startOffsetMs) || 0) <= elapsedMs + 0.0001
            });
        });
        return visits;
    }

    /**
     * Deterministically evaluate a two-trace comparison on the shared elapsed-time axis
     * (`t = 0` = start of both recordings) (REQ-006).
     * @param {any} comparison
     * @param {number} elapsedMs
     */
    function evaluateComparison(comparison, elapsedMs) {
        if (!comparison || !comparison.recordingA || !comparison.recordingB) {
            return null;
        }
        const totalDurationMs = Math.max(
            Number(comparison.totalDurationMs) || 0,
            Number(comparison.recordingA.durationMs) || 0,
            Number(comparison.recordingB.durationMs) || 0
        );
        const t = Math.max(0, Math.min(Number(elapsedMs) || 0, totalDurationMs));

        const runA = evaluatePlayback(comparison.recordingA, t);
        const runB = evaluatePlayback(comparison.recordingB, t);

        const activeKeysA = new Set(runA.activeSpans.map(function (s) { return s.spanKey; }));
        const activeKeysB = new Set(runB.activeSpans.map(function (s) { return s.spanKey; }));

        const pairs = comparison.pairs || [];
        /** @type {any[]} */
        const sharedActive = [];
        pairs.forEach(function (pair) {
            const activeOnA = activeKeysA.has(pair.spanKeyA);
            const activeOnB = activeKeysB.has(pair.spanKeyB);
            if (activeOnA || activeOnB) {
                sharedActive.push(Object.assign({}, pair, {
                    activeOnA: activeOnA,
                    activeOnB: activeOnB,
                    bothActiveNow: activeOnA && activeOnB
                }));
            }
        });

        const onlyAActive = (comparison.onlyInA || []).filter(function (item) {
            return isIntervalActive(item.startOffsetMs, item.endOffsetMs, t);
        });
        const onlyBActive = (comparison.onlyInB || []).filter(function (item) {
            return isIntervalActive(item.startOffsetMs, item.endOffsetMs, t);
        });

        const allDivergences = (comparison.divergences || []).slice().sort(function (a, b) {
            return (Number(a.offsetMs) || 0) - (Number(b.offsetMs) || 0);
        });
        const divergencesAtOrBefore = allDivergences.filter(function (div) {
            return (Number(div.offsetMs) || 0) <= t + 0.0001;
        });

        // Merge sorted unique event timestamps from both runs + divergence points.
        /** @type {Set<number>} */
        const stampSet = new Set();
        stampSet.add(0);
        stampSet.add(Math.round(totalDurationMs * 1000) / 1000);
        runA.eventTimestamps.forEach(function (s) { stampSet.add(s); });
        runB.eventTimestamps.forEach(function (s) { stampSet.add(s); });
        allDivergences.forEach(function (d) {
            if (typeof d.offsetMs === 'number' && Number.isFinite(d.offsetMs)) {
                stampSet.add(Math.round(d.offsetMs * 1000) / 1000);
            }
        });
        const eventTimestamps = Array.from(stampSet).sort(function (a, b) { return a - b; });

        return {
            snapshotId: comparison.snapshotId || comparison.recordingA.snapshotId || null,
            elapsedMs: t,
            totalDurationMs: totalDurationMs,
            encoding: COMPARISON_ENCODING,
            runA: runA,
            runB: runB,
            pairs: pairs,
            sharedActive: sharedActive,
            onlyInA: comparison.onlyInA || [],
            onlyInB: comparison.onlyInB || [],
            onlyAActive: onlyAActive,
            onlyBActive: onlyBActive,
            allDivergences: allDivergences,
            divergencesAtOrBefore: divergencesAtOrBefore,
            visitsA: computeVisitOccurrences(comparison.recordingA, t),
            visitsB: computeVisitOccurrences(comparison.recordingB, t),
            eventTimestamps: eventTimestamps
        };
    }

    /**
     * Build a deterministic synthetic multi-language repository organism targeting ~`targetLoc`
     * lines of code for LOD and frame-budget verification (REQ-002).
     * @param {number=} targetLoc
     */
    function syntheticLargeModel(targetLoc) {
        const goal = Math.max(1000, Number(targetLoc) || 100000);
        const langs = ['go', 'swift', 'typescript', 'python', 'rust'];
        const moduleCount = Math.max(8, Math.round(goal / 2500));
        const filesPerModule = 10;
        const locPerFile = Math.max(40, Math.round(goal / (moduleCount * filesPerModule)));
        const funcsPerFile = 6;

        /** @type {any[]} */ const modules = [];
        /** @type {any[]} */ const files = [];
        /** @type {any[]} */ const functions = [];
        /** @type {any[]} */ const fileDependencies = [];
        /** @type {any[]} */ const moduleVessels = [];
        /** @type {Record<string, PositionedNode>} */ const modulePositions = {};
        /** @type {Record<string, PositionedNode>} */ const filePositions = {};
        /** @type {Record<string, PositionedNode>} */ const functionPositions = {};

        const golden = 2.399963229728653;
        for (let m = 0; m < moduleCount; m++) {
            const lang = langs[m % langs.length];
            const modId = 'mod:' + m;
            const modPath = 'services/mod_' + String(m).padStart(2, '0');
            const modLoc = filesPerModule * locPerFile;
            const r = organRadius(modLoc);
            const ring = Math.sqrt(m + 1) * 14.5;
            const theta = m * golden;
            const mx = Math.cos(theta) * ring;
            const my = ((m % 5) - 2) * 5.5;
            const mz = Math.sin(theta) * ring;

            const entryFnId = 'fn:' + m + ':0:0';
            modules.push({
                id: modId,
                modulePath: modPath,
                name: 'mod_' + String(m).padStart(2, '0'),
                parentId: null,
                primaryLanguage: lang,
                loc: modLoc,
                fileCount: filesPerModule,
                entryPoints: m % 3 === 0 ? [{
                    id: 'ep:' + m,
                    name: 'main',
                    kind: 'main',
                    filePath: modPath + '/file_0.' + lang,
                    line: 10,
                    functionId: entryFnId
                }] : []
            });
            modulePositions[modId] = { position: { x: mx, y: my, z: mz }, radius: r };

            for (let f = 0; f < filesPerModule; f++) {
                const fileId = 'file:' + m + ':' + f;
                const filePath = modPath + '/file_' + f + '.' + lang;
                const phi = Math.acos(1 - (2 * (f + 0.5)) / filesPerModule);
                const thF = Math.PI * (1 + Math.sqrt(5)) * f;
                const fr = r * 0.52;
                const fx = mx + Math.sin(phi) * Math.cos(thF) * fr;
                const fy = my + Math.cos(phi) * fr;
                const fz = mz + Math.sin(phi) * Math.sin(thF) * fr;
                const fileRadius = Math.max(0.35, r * 0.19);

                files.push({
                    id: fileId,
                    moduleId: modId,
                    modulePath: modPath,
                    filePath: filePath,
                    name: 'file_' + f + '.' + lang,
                    language: lang,
                    precision: 'filesAndFunctions',
                    loc: locPerFile,
                    isParsed: true,
                    sourceLocation: { filePath: filePath, line: 1, endLine: locPerFile }
                });
                filePositions[fileId] = { position: { x: fx, y: fy, z: fz }, radius: fileRadius };

                for (let k = 0; k < funcsPerFile; k++) {
                    const fnId = 'fn:' + m + ':' + f + ':' + k;
                    const enc = k < 3 ? 'Service' + f : 'Worker' + f;
                    const ang = (k / funcsPerFile) * Math.PI * 2;
                    functions.push({
                        id: fnId,
                        fileId: fileId,
                        moduleId: modId,
                        modulePath: modPath,
                        filePath: filePath,
                        enclosingType: enc,
                        name: 'handle_' + k,
                        qualifiedName: enc + '.handle_' + k,
                        language: lang,
                        loc: Math.round(locPerFile / funcsPerFile),
                        sourceLocation: { filePath: filePath, line: 10 + k * 20, endLine: 25 + k * 20 },
                        isEntryPoint: m % 3 === 0 && f === 0 && k === 0
                    });
                    functionPositions[fnId] = {
                        position: {
                            x: fx + Math.cos(ang) * fileRadius * 0.45,
                            y: fy + (k < 3 ? 0.12 : -0.12) * fileRadius,
                            z: fz + Math.sin(ang) * fileRadius * 0.45
                        },
                        radius: Math.max(0.11, fileRadius * 0.28)
                    };
                }
            }
        }

        for (let m = 0; m < moduleCount; m++) {
            const targetM = (m + 1) % moduleCount;
            const conf = m % 4 === 0 ? 'inferred' : 'confirmed';
            const srcFile = 'services/mod_' + String(m).padStart(2, '0') + '/file_0.' + langs[m % langs.length];
            const dstFile = 'services/mod_' + String(targetM).padStart(2, '0') + '/file_0.' + langs[targetM % langs.length];
            const ev = [{ sourceFilePath: srcFile, targetFilePath: dstFile, line: 4, snippet: 'import mod_' + targetM, confidence: conf }];
            moduleVessels.push({
                id: 'vessel:' + m + '->' + targetM,
                sourceModuleId: 'mod:' + m,
                targetModuleId: 'mod:' + targetM,
                confidence: conf,
                distinctLineCount: 1 + (m % 6),
                evidence: ev
            });
            fileDependencies.push({
                id: 'fdep:' + m + '->' + targetM,
                sourceFileId: 'file:' + m + ':0',
                targetFileId: 'file:' + targetM + ':0',
                sourceModuleId: 'mod:' + m,
                targetModuleId: 'mod:' + targetM,
                confidence: conf,
                evidence: ev
            });
        }

        const languageReports = langs.map(function (lang) {
            const lf = files.filter(function (f) { return f.language === lang; });
            const lfn = functions.filter(function (fn) { return fn.language === lang; });
            return {
                language: lang,
                precision: 'filesAndFunctions',
                fileCount: lf.length,
                functionCount: lfn.length,
                parsedFileCount: lf.length
            };
        });

        const model = {
            snapshotId: 'synthetic-100k',
            sourceKind: 'committed',
            gitRevision: '0000000000000000000000000000000000000000',
            analyzerVersion: '1',
            createdAt: '2026-12-10T00:00:00Z',
            modules: modules,
            files: files,
            functions: functions,
            fileDependencies: fileDependencies,
            moduleVessels: moduleVessels,
            languageReports: languageReports
        };
        const layout = {
            snapshotId: 'synthetic-100k',
            sourceKind: 'committed',
            gitRevision: '0000000000000000000000000000000000000000',
            analyzerVersion: '1',
            visualRulesVersion: '1',
            updatedAt: '2026-12-10T00:00:00Z',
            modulePositions: modulePositions,
            filePositions: filePositions,
            functionPositions: functionPositions,
            camera: { position: { x: 0, y: 42, z: 140 }, target: { x: 0, y: 0, z: 0 }, fov: 45 }
        };
        return { model: model, layout: layout };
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
     * Build quick protocol-channel lookup maps from `model.anatomy.channels`.
     * @param {any} model
     */
    function anatomyChannelMap(model) {
        /** @type {Map<string, any>} */ const byVesselId = new Map();
        /** @type {Map<string, any>} */ const byPairKey = new Map();
        const channels = (model && model.anatomy && model.anatomy.channels) || [];
        channels.forEach(function (ch) {
            if (ch.vesselId) byVesselId.set(ch.vesselId, ch);
            if (ch.sourceModuleId && ch.targetModuleId) {
                byPairKey.set(ch.sourceModuleId + '->' + ch.targetModuleId, ch);
                if (ch.isBidirectional) {
                    const rev = ch.targetModuleId + '->' + ch.sourceModuleId;
                    if (!byPairKey.has(rev)) byPairKey.set(rev, ch);
                }
            }
        });
        return { byVesselId: byVesselId, byPairKey: byPairKey };
    }

    /**
     * Resolve the protocol channel metadata for a module vessel, if available.
     * @param {any} vessel
     * @param {any} model
     * @param {{ byVesselId: Map<string, any>, byPairKey: Map<string, any> }=} chMap
     */
    function resolveVesselChannel(vessel, model, chMap) {
        if (!vessel) return null;
        const map = chMap || anatomyChannelMap(model);
        return map.byVesselId.get(vessel.id) ||
            map.byPairKey.get(vessel.sourceModuleId + '->' + vessel.targetModuleId) ||
            null;
    }

    /**
     * Detect whether a source evidence snippet is purely a compile-time import/include declaration.
     * @param {string|null|undefined} raw
     * @returns {boolean}
     */
    function isPureImportSnippet(raw) {
        const s = String(raw || '').trim();
        if (!s) return false;
        if (/^(?:@testable\s+|@_exported\s+)?import\s+/.test(s)) return true;
        if (/^import\s*\(/.test(s)) return true;
        if (/^from\s+\S+\s+import\s+/.test(s)) return true;
        if (/^#\s*(?:include|import)\b/.test(s)) return true;
        if (/^(?:pub\s+)?(?:use|mod)\s+/.test(s)) return true;
        if (/^require(?:_relative)?[\s(]/.test(s)) return true;
        if (/^export\s+.+\s+from\s+/.test(s)) return true;
        if (/^(?:[A-Za-z_.]\w*\s+)?"[^"]+"$/.test(s)) return true;
        return false;
    }

    /**
     * Classify a module vessel into Static Import vs Runtime Call vs Runtime Protocol Channel (DEC-018)
     * and return concrete elements (calls, routes, RPCs, queries, bridge ops, types, or imports) flowing across it.
     * @param {any} vessel
     * @param {any} ch
     * @param {boolean=} isDark
     */
    function classifyChannelInfo(vessel, ch, isDark) {
        const dark = isDark !== false;
        const primary = (ch && ch.primaryProtocol) || 'inProcess';
        const rawElements = (ch && Array.isArray(ch.flowingElements) && ch.flowingElements.length)
            ? ch.flowingElements
            : [];

        /** @type {Array<{ name: string, kind: string, sourceFilePath: string, targetFilePath: string, line: number, snippet: string }>} */
        let elements = rawElements.slice();
        if (!elements.length && vessel && Array.isArray(vessel.evidence)) {
            /** @type {Set<string>} */ const seen = new Set();
            vessel.evidence.slice(0, 14).forEach(function (ev) {
                const snip = String(ev.snippet || '').trim();
                const isImp = isPureImportSnippet(snip);
                const callMatch = !isImp ? snip.match(/\b([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*){0,2})\s*\(/) : null;
                let kind = isImp ? 'import' : (callMatch ? 'call' : 'typeRef');
                if (primary !== 'inProcess' && !isImp) {
                    kind = primary === 'httpRpc' ? 'http' : (primary === 'storage' ? 'sql' : (primary === 'ipcQueue' ? 'ipc' : (primary === 'messageBus' ? 'event' : primary)));
                }
                const name = isImp
                    ? (snip.length <= 44 ? snip : ('import ' + String(ev.targetFilePath || '').split('/').pop()))
                    : (callMatch ? (callMatch[1] + '()') : ((snip.match(/\b([A-Z][A-Za-z0-9_]{2,})\b/) || [])[1] || String(ev.targetFilePath || '').split('/').pop() || 'ref'));
                const key = kind + '|' + name + '|' + (ev.sourceFilePath || '');
                if (seen.has(key)) return;
                seen.add(key);
                elements.push({
                    name: name,
                    kind: kind,
                    sourceFilePath: ev.sourceFilePath || '',
                    targetFilePath: ev.targetFilePath || '',
                    line: Number(ev.line) || 1,
                    snippet: snip
                });
            });
        }

        /** @type {'staticImport'|'runtimeCall'|'runtimeProtocol'} */
        let channelKind;
        if (ch && (ch.channelKind === 'staticImport' || ch.channelKind === 'runtimeCall' || ch.channelKind === 'runtimeProtocol')) {
            channelKind = ch.channelKind;
        } else if (primary !== 'inProcess') {
            channelKind = 'runtimeProtocol';
        } else if (elements.some(function (el) { return el.kind !== 'import' && el.kind !== 'typeRef'; })) {
            channelKind = 'runtimeCall';
        } else {
            channelKind = 'staticImport';
        }

        const isStaticImport = channelKind === 'staticImport';
        const styleKey = isStaticImport ? 'staticImport' : primary;
        const style = protocolStyle(styleKey, dark);
        const kindLabel = channelKind === 'staticImport'
            ? 'Static Import · Compile-Time Dependency'
            : (channelKind === 'runtimeCall' ? 'Runtime Channel · In-Process Calls' : ('Runtime Channel · ' + style.label));

        return {
            channelKind: channelKind,
            isStaticImport: isStaticImport,
            isRuntime: !isStaticImport,
            protocol: primary,
            styleKey: styleKey,
            style: style,
            badgeLabel: isStaticImport ? 'Static Import' : style.label,
            kindLabel: kindLabel,
            isBidirectional: Boolean(ch && ch.isBidirectional),
            elements: elements
        };
    }

    /**
     * Build live animated packets + traveling element labels specifically for a user-selected channel (DEC-018).
     * Static import edges intentionally emit zero runtime packets so the difference from active channels is unmistakable.
     * @param {any} vessel
     * @param {any} ch
     * @param {number} elapsedSec
     * @param {boolean=} isDark
     */
    function buildSelectedChannelPackets(vessel, ch, elapsedSec, isDark) {
        if (!vessel) return { isStaticImport: true, packets: [], midpointLabel: '' };
        const info = classifyChannelInfo(vessel, ch, isDark);
        const lineCount = Number(vessel.distinctLineCount) || ((vessel.evidence || []).length) || 1;
        if (info.isStaticImport) {
            return {
                isStaticImport: true,
                packets: [],
                midpointLabel: '╌ Static Import · ' + lineCount + (lineCount === 1 ? ' ref' : ' refs') + ' (compile-time)'
            };
        }

        const runtimeEls = info.elements.filter(function (el) {
            return el.kind !== 'import' && el.kind !== 'typeRef';
        });
        const displayEls = runtimeEls.length ? runtimeEls : info.elements;
        const speed = Math.max(0.65, Number(info.style.speed) || 1.2);
        const cycleDur = Math.max(1.8, 3.2 / speed);
        const pktCount = Math.max(3, Math.min(5, displayEls.length || 3));
        const t = Number(elapsedSec) || 0;
        /** @type {any[]} */ const packets = [];

        for (let i = 0; i < pktCount; i++) {
            const raw = ((t / cycleDur) + (i / pktCount)) % 1;
            const prog = raw < 0 ? raw + 1 : raw;
            const el = displayEls.length ? displayEls[i % displayEls.length] : null;
            const reverse = info.isBidirectional && (i % 2 === 1);
            const name = el ? el.name : ((ch && ch.payloadLabel) || info.style.label);
            packets.push({
                id: 'selchan:' + vessel.id + ':' + i,
                flowId: 'selectedChannel',
                isBoundary: false,
                isChannelSpotlight: true,
                boundaryDirection: null,
                exchangeId: null,
                fromModuleId: reverse ? vessel.targetModuleId : vessel.sourceModuleId,
                toModuleId: reverse ? vessel.sourceModuleId : vessel.targetModuleId,
                fromFileId: null,
                toFileId: null,
                vesselId: vessel.id,
                reverse: reverse,
                transport: info.protocol,
                elementName: name,
                elementKind: el ? el.kind : info.protocol,
                progress: prog,
                label: (reverse ? '← ' : '→ ') + name,
                shape: info.style.shape,
                color: info.style.colorDark,
                colorLight: info.style.colorLight,
                intensity: 1.38
            });
        }

        const summary = displayEls.length
            ? (info.style.symbol + ' ' + info.style.label + ' · ' + displayEls[0].name + (displayEls.length > 1 ? ' (+' + (displayEls.length - 1) + ')' : ''))
            : (info.style.symbol + ' ' + info.style.label);
        return {
            isStaticImport: false,
            packets: packets,
            midpointLabel: summary
        };
    }

    /**
     * Evaluate Architecture Layer visibility & emphasis for every module, channel,
     * external exchange node, backbone, and outer boundary (DEC-013, DEC-016, DEC-022).
     * Accepts either a single layer ID string (canonical or legacy) OR a multi-select Set / Array of layer IDs.
     * When filtered (subset of layers active):
     * - Modules outside the enabled layers are marked inactive (`moduleActive=false`, `moduleEmphasis=0`) so the 3D view hides them cleanly.
     * - Vessels with BOTH endpoints visible stay solid (`vesselActive=true`, `vesselDangling=false`, `vesselEmphasis=1.0`).
     * - Vessels with ONE visible endpoint and ONE hidden endpoint stay visible as dangling connections radiating outward (`vesselActive=true`, `vesselDangling=true`, `vesselEmphasis=0.78`).
     * - Vessels between two hidden modules are hidden (`vesselActive=false`, `vesselEmphasis=0`).
     * - External I/O world nodes show when `external` is enabled (or when `security` is soloed); when `external` is disabled, boundary streams attached to visible modules remain dangling (`exchangeStreamActive=true`).
     * @param {any} model
     * @param {string|string[]|Set<string>|null|undefined} activeLayerOrSet
     */
    function evaluateLayerVisibility(model, activeLayerOrSet) {
        const norm = normalizeLayerFilter(activeLayerOrSet);
        const enabledSet = norm.enabledSet;
        /** @type {Record<string, number>} */ const moduleEmphasis = {};
        /** @type {Record<string, boolean>} */ const moduleActive = {};
        /** @type {Record<string, number>} */ const vesselEmphasis = {};
        /** @type {Record<string, boolean>} */ const vesselActive = {};
        /** @type {Record<string, boolean>} */ const vesselDangling = {};
        /** @type {Record<string, number>} */ const exchangeEmphasis = {};
        /** @type {Record<string, boolean>} */ const exchangeActive = {};
        /** @type {Record<string, boolean>} */ const exchangeStreamActive = {};

        const modules = (model && model.modules) || [];
        const vessels = (model && model.moduleVessels) || [];
        const anatomy = (model && model.anatomy) || null;
        const organs = (anatomy && anatomy.organs) || {};
        const exchanges = (anatomy && anatomy.externalExchanges) || [];

        if (norm.isAll || !modules.length) {
            modules.forEach(function (m) {
                moduleEmphasis[m.id] = 1.0;
                moduleActive[m.id] = true;
            });
            vessels.forEach(function (v) {
                vesselEmphasis[v.id] = 1.0;
                vesselActive[v.id] = true;
                vesselDangling[v.id] = false;
            });
            exchanges.forEach(function (ex) {
                exchangeEmphasis[ex.id] = 1.0;
                exchangeActive[ex.id] = true;
                exchangeStreamActive[ex.id] = true;
            });
            return {
                activeLayer: 'all',
                enabledLayers: FILTERABLE_LAYER_IDS.slice(),
                isFiltered: false,
                layerFiltered: false,
                showSecurityOverlay: false,
                moduleEmphasis: moduleEmphasis,
                moduleActive: moduleActive,
                vesselEmphasis: vesselEmphasis,
                vesselActive: vesselActive,
                vesselDangling: vesselDangling,
                exchangeEmphasis: exchangeEmphasis,
                exchangeActive: exchangeActive,
                exchangeStreamActive: exchangeStreamActive,
                spineEmphasis: 1.0,
                dermisEmphasis: 1.0
            };
        }

        const hasAnyModuleLayer = MODULE_LAYER_IDS.some(function (id) { return enabledSet.has(id); });
        const externalEnabled = enabledSet.has('external');
        const securityEnabled = enabledSet.has('security');
        const foundationEnabled = enabledSet.has('foundation');

        /** @type {Set<string>} */ const activeModSet = new Set();

        modules.forEach(function (m) {
            const oa = organs[m.id];
            const layerId = systemToLayerId(oa && oa.system);
            if (enabledSet.has(layerId)) {
                activeModSet.add(m.id);
            }
        });
        if (!hasAnyModuleLayer && securityEnabled) {
            // Security soloed (or Security + External I/O): show guarded, exposed, and boundary-connected modules
            const sec = anatomy && anatomy.security;
            ((sec && sec.guardedModuleIds) || []).forEach(function (id) { activeModSet.add(id); });
            ((sec && sec.exposedModuleIds) || []).forEach(function (id) { activeModSet.add(id); });
            exchanges.forEach(function (ex) {
                (ex.connectedModuleIds || []).forEach(function (id) { activeModSet.add(id); });
            });
        }

        modules.forEach(function (m) {
            const on = activeModSet.has(m.id);
            moduleActive[m.id] = on;
            moduleEmphasis[m.id] = on ? 1.0 : 0.0;
        });

        // Keep connections where at least one endpoint is visible — single-endpoint links radiate into space as dangling links!
        vessels.forEach(function (v) {
            const srcOn = activeModSet.has(v.sourceModuleId);
            const dstOn = activeModSet.has(v.targetModuleId);
            if (srcOn && dstOn) {
                vesselActive[v.id] = true;
                vesselDangling[v.id] = false;
                vesselEmphasis[v.id] = 1.0;
            } else if (srcOn || dstOn) {
                vesselActive[v.id] = true;
                vesselDangling[v.id] = true;
                vesselEmphasis[v.id] = 0.78;
            } else {
                vesselActive[v.id] = false;
                vesselDangling[v.id] = false;
                vesselEmphasis[v.id] = 0.0;
            }
        });

        // External I/O world nodes show when External I/O is enabled (or Security is soloed);
        // when External I/O is off, keep boundary stream tubes dangling from visible modules!
        const showExternalNodes = externalEnabled || (securityEnabled && !hasAnyModuleLayer);
        exchanges.forEach(function (ex) {
            const connected = ex.connectedModuleIds || [];
            const touchesActiveMod = connected.some(function (id) { return activeModSet.has(id); });
            exchangeActive[ex.id] = showExternalNodes;
            exchangeEmphasis[ex.id] = showExternalNodes ? 1.0 : 0.0;
            exchangeStreamActive[ex.id] = showExternalNodes || touchesActiveMod;
        });

        return {
            activeLayer: norm.enabledList.length === 1 ? norm.enabledList[0] : norm.enabledList.join(','),
            enabledLayers: norm.enabledList,
            isFiltered: true,
            layerFiltered: true,
            showSecurityOverlay: securityEnabled,
            moduleEmphasis: moduleEmphasis,
            moduleActive: moduleActive,
            vesselEmphasis: vesselEmphasis,
            vesselActive: vesselActive,
            vesselDangling: vesselDangling,
            exchangeEmphasis: exchangeEmphasis,
            exchangeActive: exchangeActive,
            exchangeStreamActive: exchangeStreamActive,
            spineEmphasis: foundationEnabled ? 1.0 : 0.0,
            dermisEmphasis: 0.0
        };
    }

    /**
     * Evaluate 1-hop neighbor isolation around a focused module or external boundary (DEC-016).
     * Highlights the target, its direct incoming/outgoing neighbors, connecting channels,
     * and touching external interfaces while dimming unrelated parts of the graph.
     * @param {any} model
     * @param {{ kind: string, id: string }|null|undefined} focusSpec
     */
    function evaluateNeighborIsolation(model, focusSpec) {
        const modules = (model && model.modules) || [];
        const vessels = (model && model.moduleVessels) || [];
        const exchanges = (model && model.anatomy && model.anatomy.externalExchanges) || [];
        /** @type {Record<string, number>} */ const moduleEmphasis = {};
        /** @type {Record<string, boolean>} */ const moduleActive = {};
        /** @type {Record<string, number>} */ const vesselEmphasis = {};
        /** @type {Record<string, boolean>} */ const vesselActive = {};
        /** @type {Record<string, number>} */ const exchangeEmphasis = {};
        /** @type {Record<string, boolean>} */ const exchangeActive = {};

        if (!focusSpec || !focusSpec.id || !modules.length) {
            modules.forEach(function (m) { moduleEmphasis[m.id] = 1.0; moduleActive[m.id] = true; });
            vessels.forEach(function (v) { vesselEmphasis[v.id] = 1.0; vesselActive[v.id] = true; });
            exchanges.forEach(function (ex) { exchangeEmphasis[ex.id] = 1.0; exchangeActive[ex.id] = true; });
            return {
                isFiltered: false,
                moduleEmphasis: moduleEmphasis,
                moduleActive: moduleActive,
                vesselEmphasis: vesselEmphasis,
                vesselActive: vesselActive,
                exchangeEmphasis: exchangeEmphasis,
                exchangeActive: exchangeActive,
                spineEmphasis: 1.0,
                dermisEmphasis: 1.0
            };
        }

        /** @type {Set<string>} */ const primaryMods = new Set();
        /** @type {Set<string>} */ const neighborMods = new Set();
        /** @type {Set<string>} */ const activeVessels = new Set();
        /** @type {Set<string>} */ const activeExchanges = new Set();

        if (focusSpec.kind === 'vessel') {
            const targetVessel = vessels.find(function (v) { return v.id === focusSpec.id; });
            if (targetVessel) {
                activeVessels.add(targetVessel.id);
                primaryMods.add(targetVessel.sourceModuleId);
                primaryMods.add(targetVessel.targetModuleId);
            }
        } else if (focusSpec.kind === 'backbone') {
            const organs = (model && model.anatomy && model.anatomy.organs) || {};
            modules.forEach(function (m) {
                const oa = organs[m.id];
                if (oa && oa.system === 'skeletal') primaryMods.add(m.id);
            });
            vessels.forEach(function (v) {
                if (primaryMods.has(v.sourceModuleId) || primaryMods.has(v.targetModuleId)) {
                    activeVessels.add(v.id);
                    if (!primaryMods.has(v.sourceModuleId)) neighborMods.add(v.sourceModuleId);
                    if (!primaryMods.has(v.targetModuleId)) neighborMods.add(v.targetModuleId);
                }
            });
        } else if (focusSpec.kind === 'externalExchange') {
            activeExchanges.add(focusSpec.id);
            const ex = exchanges.find(function (e) { return e.id === focusSpec.id; });
            if (ex && ex.connectedModuleIds) {
                ex.connectedModuleIds.forEach(function (mid) { primaryMods.add(mid); });
            }
            vessels.forEach(function (v) {
                if (primaryMods.has(v.sourceModuleId) || primaryMods.has(v.targetModuleId)) {
                    activeVessels.add(v.id);
                    if (!primaryMods.has(v.sourceModuleId)) neighborMods.add(v.sourceModuleId);
                    if (!primaryMods.has(v.targetModuleId)) neighborMods.add(v.targetModuleId);
                }
            });
        } else {
            let modId = focusSpec.id;
            if (focusSpec.kind === 'file') {
                const f = ((model && model.files) || []).find(function (x) { return x.id === focusSpec.id; });
                if (f) modId = f.moduleId;
            }
            primaryMods.add(modId);
            vessels.forEach(function (v) {
                if (v.sourceModuleId === modId || v.targetModuleId === modId) {
                    activeVessels.add(v.id);
                    neighborMods.add(v.sourceModuleId === modId ? v.targetModuleId : v.sourceModuleId);
                }
            });
            exchanges.forEach(function (ex) {
                if ((ex.connectedModuleIds || []).indexOf(modId) >= 0) {
                    activeExchanges.add(ex.id);
                }
            });
        }

        modules.forEach(function (m) {
            if (primaryMods.has(m.id)) {
                moduleActive[m.id] = true;
                moduleEmphasis[m.id] = 1.0;
            } else if (neighborMods.has(m.id)) {
                moduleActive[m.id] = true;
                moduleEmphasis[m.id] = 0.85;
            } else {
                moduleActive[m.id] = false;
                moduleEmphasis[m.id] = 0.10;
            }
        });
        vessels.forEach(function (v) {
            const on = activeVessels.has(v.id);
            vesselActive[v.id] = on;
            vesselEmphasis[v.id] = on ? 1.0 : 0.08;
        });
        exchanges.forEach(function (ex) {
            const on = activeExchanges.has(ex.id);
            exchangeActive[ex.id] = on;
            exchangeEmphasis[ex.id] = on ? 1.0 : 0.10;
        });

        return {
            isFiltered: true,
            moduleEmphasis: moduleEmphasis,
            moduleActive: moduleActive,
            vesselEmphasis: vesselEmphasis,
            vesselActive: vesselActive,
            exchangeEmphasis: exchangeEmphasis,
            exchangeActive: exchangeActive,
            spineEmphasis: focusSpec.kind === 'backbone' ? 1.0 : 0.28,
            dermisEmphasis: 0.45
        };
    }

    /**
     * Combine an Architecture Layer filter with an optional Neighbor Isolation filter.
     * @param {any} layerVis
     * @param {any} isoVis
     */
    function combineVisibility(layerVis, isoVis) {
        if (!isoVis || !isoVis.isFiltered) return layerVis;
        if (!layerVis || !layerVis.isFiltered) return isoVis;
        /** @type {Record<string, number>} */ const moduleEmphasis = {};
        /** @type {Record<string, boolean>} */ const moduleActive = {};
        /** @type {Record<string, number>} */ const vesselEmphasis = {};
        /** @type {Record<string, boolean>} */ const vesselActive = {};
        /** @type {Record<string, number>} */ const exchangeEmphasis = {};
        /** @type {Record<string, boolean>} */ const exchangeActive = {};

        Object.keys(isoVis.moduleEmphasis).forEach(function (id) {
            const e = Math.min(layerVis.moduleEmphasis[id] !== undefined ? layerVis.moduleEmphasis[id] : 1, isoVis.moduleEmphasis[id]);
            moduleEmphasis[id] = e;
            moduleActive[id] = Boolean(layerVis.moduleActive[id] && isoVis.moduleActive[id]);
        });
        Object.keys(isoVis.vesselEmphasis).forEach(function (id) {
            const e = Math.min(layerVis.vesselEmphasis[id] !== undefined ? layerVis.vesselEmphasis[id] : 1, isoVis.vesselEmphasis[id]);
            vesselEmphasis[id] = e;
            vesselActive[id] = Boolean(layerVis.vesselActive[id] && isoVis.vesselActive[id]);
        });
        Object.keys(isoVis.exchangeEmphasis).forEach(function (id) {
            const e = Math.min(layerVis.exchangeEmphasis[id] !== undefined ? layerVis.exchangeEmphasis[id] : 1, isoVis.exchangeEmphasis[id]);
            exchangeEmphasis[id] = e;
            exchangeActive[id] = Boolean(layerVis.exchangeActive[id] && isoVis.exchangeActive[id]);
        });
        return {
            activeLayer: layerVis.activeLayer,
            enabledLayers: layerVis.enabledLayers || FILTERABLE_LAYER_IDS.slice(),
            isFiltered: true,
            layerFiltered: Boolean(layerVis.layerFiltered),
            showSecurityOverlay: Boolean(layerVis.showSecurityOverlay),
            moduleEmphasis: moduleEmphasis,
            moduleActive: moduleActive,
            vesselEmphasis: vesselEmphasis,
            vesselActive: vesselActive,
            vesselDangling: layerVis.vesselDangling || {},
            exchangeEmphasis: exchangeEmphasis,
            exchangeActive: exchangeActive,
            exchangeStreamActive: layerVis.exchangeStreamActive || exchangeActive,
            spineEmphasis: Math.min(layerVis.spineEmphasis, isoVis.spineEmphasis),
            dermisEmphasis: Math.min(layerVis.dermisEmphasis, isoVis.dermisEmphasis)
        };
    }

    /**
     * Fast ranked search across modules, external I/O boundaries, files, and functions (DEC-016).
     * @param {any} model
     * @param {string} query
     * @param {number=} limit
     * @returns {Array<{ kind: string, id: string, title: string, subtitle: string, badge: string, colorDark: string, colorLight: string, score: number, item: any }>}
     */
    function searchOrganism(model, query, limit) {
        const q = String(query || '').trim().toLowerCase();
        if (!model || !q) return [];
        const maxResults = Math.max(1, Number(limit) || 24);
        const organsMap = (model.anatomy && model.anatomy.organs) || {};
        /** @type {Array<{ kind: string, id: string, title: string, subtitle: string, badge: string, colorDark: string, colorLight: string, score: number, item: any }>} */
        const hits = [];

        /** @param {string} text @param {number} base */
        function matchScore(text, base) {
            const lower = String(text || '').toLowerCase();
            if (!lower) return 0;
            if (lower === q) return base + 100;
            if (lower.indexOf(q) === 0) return base + 60;
            const idxPos = lower.indexOf(q);
            if (idxPos >= 0) return base + Math.max(5, 36 - Math.min(30, idxPos));
            return 0;
        }

        // 1. Modules
        (model.modules || []).forEach(function (mod) {
            const oa = organsMap[mod.id];
            const pal = oa ? systemPalette(oa.system, true) : languagePalette(mod.primaryLanguage, true);
            const palL = oa ? systemPalette(oa.system, false) : languagePalette(mod.primaryLanguage, false);
            const s = Math.max(
                matchScore(mod.name, 90),
                matchScore(mod.modulePath, 75),
                matchScore(oa && oa.organRole, 70),
                matchScore(pal.label, 65)
            );
            if (s > 0) {
                hits.push({
                    kind: 'module',
                    id: mod.id,
                    title: mod.name,
                    subtitle: (oa && oa.organRole ? oa.organRole + ' · ' : '') + formatCompactNumber(mod.loc) + ' LOC',
                    badge: pal.label,
                    colorDark: pal.membrane,
                    colorLight: palL.membrane,
                    score: s + Math.min(10, Math.log2(1 + (mod.loc || 0))),
                    item: mod
                });
            }
        });

        // 2. External I/O boundaries
        ((model.anatomy && model.anatomy.externalExchanges) || []).forEach(function (ex) {
            const ps = protocolStyle(ex.transport, true);
            const psL = protocolStyle(ex.transport, false);
            const s = Math.max(
                matchScore(ex.peerName, 92),
                matchScore(ex.dataFormat, 82),
                matchScore(ex.summary, 62),
                matchScore(ps.label, 60)
            );
            if (s > 0) {
                const dirGlyph = ex.direction === 'inbound' ? '↘ In' : (ex.direction === 'outbound' ? '↗ Out' : '⇄ I/O');
                hits.push({
                    kind: 'externalExchange',
                    id: ex.id,
                    title: ex.peerName,
                    subtitle: ex.dataFormat || ex.summary || ps.label,
                    badge: dirGlyph,
                    colorDark: ps.color,
                    colorLight: psL.color,
                    score: s,
                    item: ex
                });
            }
        });

        // 2b. Security controls (DEC-019)
        ((model.anatomy && model.anatomy.security && model.anatomy.security.controls) || []).forEach(function (ctrl) {
            const meta = SECURITY_CATEGORY_META[ctrl.category] || SECURITY_CATEGORY_META.perimeterIsolation;
            const s = Math.max(
                matchScore(ctrl.title, 88),
                matchScore(ctrl.threatMitigated, 80),
                matchScore(meta.label, 72),
                matchScore('security', 68)
            );
            if (s > 0) {
                hits.push({
                    kind: 'securityControl',
                    id: ctrl.id,
                    title: meta.icon + ' ' + ctrl.title,
                    subtitle: ctrl.threatMitigated,
                    badge: 'Security',
                    colorDark: meta.colorDark,
                    colorLight: meta.colorLight,
                    score: s,
                    item: ctrl
                });
            }
        });

        // 3. Files
        (model.files || []).forEach(function (file) {
            const s = Math.max(matchScore(file.name, 55), matchScore(file.filePath, 42));
            if (s > 0) {
                const pal = languagePalette(file.language, true);
                const palL = languagePalette(file.language, false);
                hits.push({
                    kind: 'file',
                    id: file.id,
                    title: file.name,
                    subtitle: file.filePath + ' · ' + (file.loc || 0) + ' LOC',
                    badge: pal.label,
                    colorDark: pal.membrane,
                    colorLight: palL.membrane,
                    score: s,
                    item: file
                });
            }
        });

        // 4. Functions
        (model.functions || []).forEach(function (fn) {
            const s = Math.max(
                matchScore(fn.name, 48),
                matchScore(fn.qualifiedName, 44),
                matchScore(fn.enclosingType, 34)
            );
            if (s > 0) {
                const pal = languagePalette(fn.language, true);
                const palL = languagePalette(fn.language, false);
                const line = fn.sourceLocation && fn.sourceLocation.line;
                hits.push({
                    kind: 'function',
                    id: fn.id,
                    title: fn.qualifiedName || fn.name,
                    subtitle: (fn.filePath || '') + (line ? ':' + line : ''),
                    badge: 'fn',
                    colorDark: pal.rim,
                    colorLight: palL.rim,
                    score: s,
                    item: fn
                });
            }
        });

        hits.sort(function (a, b) {
            if (b.score !== a.score) return b.score - a.score;
            return a.title.localeCompare(b.title);
        });
        return hits.slice(0, maxResults);
    }

    /**
     * Compute rich architectural metrics for one module (for the right-hand System Inspector).
     * @param {any} mod
     * @param {any} model
     * @param {any} idx
     */
    function computeModuleMetrics(mod, model, idx) {
        const modules = (model && model.modules) || [];
        const totalAppLoc = Math.max(1, modules.reduce(function (acc, m) { return acc + (Number(m.loc) || 0); }, 0));
        const files = (idx && idx.filesByModule.get(mod.id)) || [];
        const fns = (idx && idx.functionsByModule.get(mod.id)) || [];
        const vessels = (idx && idx.vesselsByModule.get(mod.id)) || [];
        const chMap = anatomyChannelMap(model);

        /** @type {any[]} */ const inVessels = [];
        /** @type {any[]} */ const outVessels = [];
        let inLines = 0;
        let outLines = 0;
        vessels.forEach(function (v) {
            const ch = resolveVesselChannel(v, model, chMap);
            const lines = Number(v.distinctLineCount) || (v.evidence ? v.evidence.length : 1) || 1;
            const entry = { vessel: v, channel: ch, lines: lines };
            if (ch && ch.isBidirectional) {
                inVessels.push(entry);
                outVessels.push(entry);
                inLines += lines;
                outLines += lines;
            } else if (v.sourceModuleId === mod.id) {
                outVessels.push(entry);
                outLines += lines;
            } else {
                inVessels.push(entry);
                inLines += lines;
            }
        });
        inVessels.sort(function (a, b) { return b.lines - a.lines; });
        outVessels.sort(function (a, b) { return b.lines - a.lines; });

        /** @type {Map<string, number>} */ const langLoc = new Map();
        let modFileLoc = 0;
        files.forEach(function (f) {
            const lang = f.language || 'unknown';
            const l = Math.max(1, Number(f.loc) || 0);
            modFileLoc += l;
            langLoc.set(lang, (langLoc.get(lang) || 0) + l);
        });
        const denomLang = Math.max(1, modFileLoc);
        const languageMix = Array.from(langLoc.entries())
            .map(function (pair) {
                return { language: pair[0], loc: pair[1], percent: Math.round((pair[1] / denomLang) * 100) };
            })
            .sort(function (a, b) { return b.loc - a.loc; });

        const anatomy = model && model.anatomy;
        const exchanges = ((anatomy && anatomy.externalExchanges) || []).filter(function (ex) {
            return (ex.connectedModuleIds || []).indexOf(mod.id) >= 0;
        });
        const flows = ((anatomy && anatomy.vitalFlows) || []).filter(function (fl) {
            return (fl.involvedModuleIds || []).indexOf(mod.id) >= 0;
        });

        const totalTraffic = Math.max(1, inLines + outLines);
        return {
            totalAppLoc: totalAppLoc,
            locSharePct: Math.max(0.1, Math.round(((Number(mod.loc) || 0) / totalAppLoc) * 1000) / 10),
            fileCount: files.length,
            functionCount: fns.length,
            inVessels: inVessels,
            outVessels: outVessels,
            inDegree: inVessels.length,
            outDegree: outVessels.length,
            inLines: inLines,
            outLines: outLines,
            inSharePct: Math.round((inLines / totalTraffic) * 100),
            outSharePct: Math.round((outLines / totalTraffic) * 100),
            languageMix: languageMix,
            exchanges: exchanges,
            flows: flows,
            entryPoints: mod.entryPoints || [],
            largestFiles: files.slice().sort(function (a, b) { return (b.loc || 0) - (a.loc || 0); }).slice(0, 5)
        };
    }

    /**
     * Deterministic continuous living physiology & interactive stimulation evaluator (DEC-013, DEC-014).
     * Drives flowing protocol packets, membrane excitation, and inbound/outbound external exchanges
     * with zero side effects or randomness.
     * @param {any} anatomy
     * @param {string|null|undefined} activeFlowId
     * @param {string|null|undefined} stimulatedModuleId
     * @param {number} elapsedSec
     * @param {any=} model
     */
    function evaluateVitalFlow(anatomy, activeFlowId, stimulatedModuleId, elapsedSec, model) {
        const t = Number.isFinite(Number(elapsedSec)) ? Math.max(0, Number(elapsedSec)) : 0;
        const flowId = String(activeFlowId || 'all');
        const stimId = stimulatedModuleId ? String(stimulatedModuleId) : null;

        /** @type {Record<string, number>} */ const activeOrganExcitation = {};
        /** @type {Record<string, number>} */ const activeVesselExcitation = {};
        /** @type {Record<string, number>} */ const activeExchangeExcitation = {};
        /** @type {Set<string>} */ const involvedModuleIds = new Set();
        /** @type {Set<string>} */ const involvedVesselIds = new Set();
        /** @type {any[]} */ const activePackets = [];
        /** @type {string[]} */ const cascadedModuleIds = [];
        /** @type {any} */ let activeStep = null;
        let activeStepScore = -1;

        const exchanges = (anatomy && anatomy.externalExchanges) || [];
        /** @type {Map<string, any>} */ const exchangeById = new Map();
        /** @type {Map<string, any[]>} */ const outboundExchangesByMod = new Map();
        exchanges.forEach(function (ex) {
            exchangeById.set(ex.id, ex);
            if (ex.direction === 'outbound' || ex.direction === 'bidirectional') {
                (ex.connectedModuleIds || []).forEach(function (mid) {
                    let list = outboundExchangesByMod.get(mid);
                    if (!list) { list = []; outboundExchangesByMod.set(mid, list); }
                    list.push(ex);
                });
            }
        });

        const chMap = anatomyChannelMap(model || { anatomy: anatomy });

        /**
         * Bump excitation monotonically to max.
         * @param {Record<string, number>} map
         * @param {string|null|undefined} id
         * @param {number} value
         */
        function bumpExcite(map, id, value) {
            if (!id) return;
            const clamped = Math.max(0, Math.min(1, value));
            if ((map[id] || 0) < clamped) map[id] = clamped;
        }

        /**
         * Pick the strongest currently active step for HUD signal ticker.
         * @param {any} stepObj
         * @param {number} score
         */
        function considerActiveStep(stepObj, score) {
            if (score > activeStepScore) {
                activeStepScore = score;
                activeStep = stepObj;
            }
        }

        /**
         * Resolve human-friendly module name when `model` is available.
         * @param {string|null|undefined} id
         * @returns {string}
         */
        function moduleName(id) {
            if (!id) return '';
            const mods = (model && model.modules) || [];
            for (let i = 0; i < mods.length; i++) {
                if (mods[i].id === id) return mods[i].name || id;
            }
            return id;
        }

        // -------------------------------------------------------------------
        // Mode 1: Interactive Stimulation (organ OR external exchange boundary)
        // -------------------------------------------------------------------
        if (stimId) {
            const stimulatedExchange = exchangeById.get(stimId) || null;
            const seedModules = stimulatedExchange
                ? (stimulatedExchange.connectedModuleIds || []).slice()
                : [stimId];

            // Build directed + bidirectional adjacency list from anatomy.channels and model.moduleVessels
            /** @type {Map<string, Array<{ to: string, vesselId: string|null, transport: string, payloadLabel: string, sourcePath: string|null, line: number|null }>>} */
            const adj = new Map();
            /** @type {Map<string, Array<{ to: string, vesselId: string|null, transport: string, payloadLabel: string, sourcePath: string|null, line: number|null }>>} */
            const revAdj = new Map();
            /** @type {Set<string>} */ const edgeDedup = new Set();

            /**
             * @param {string} src
             * @param {string} dst
             * @param {string|null} vesselId
             * @param {string} transport
             * @param {string} payloadLabel
             * @param {string|null} sourcePath
             * @param {number|null} line
             * @param {boolean} bidir
             */
            function addEdge(src, dst, vesselId, transport, payloadLabel, sourcePath, line, bidir) {
                if (!src || !dst || src === dst) return;
                const key = src + '->' + dst + ':' + (vesselId || transport);
                if (!edgeDedup.has(key)) {
                    edgeDedup.add(key);
                    let list = adj.get(src);
                    if (!list) { list = []; adj.set(src, list); }
                    list.push({ to: dst, vesselId: vesselId, transport: transport, payloadLabel: payloadLabel, sourcePath: sourcePath, line: line });
                    let rList = revAdj.get(dst);
                    if (!rList) { rList = []; revAdj.set(dst, rList); }
                    rList.push({ to: src, vesselId: vesselId, transport: transport, payloadLabel: payloadLabel, sourcePath: sourcePath, line: line });
                }
                if (bidir) {
                    const rKey = dst + '->' + src + ':' + (vesselId || transport);
                    if (!edgeDedup.has(rKey)) {
                        edgeDedup.add(rKey);
                        let listR = adj.get(dst);
                        if (!listR) { listR = []; adj.set(dst, listR); }
                        listR.push({ to: src, vesselId: vesselId, transport: transport, payloadLabel: payloadLabel, sourcePath: sourcePath, line: line });
                    }
                }
            }

            const vesselsById = new Map();
            ((model && model.moduleVessels) || []).forEach(function (v) { vesselsById.set(v.id, v); });

            ((anatomy && anatomy.channels) || []).forEach(function (ch) {
                const v = ch.vesselId ? vesselsById.get(ch.vesselId) : null;
                const ev = v && v.evidence && v.evidence[0];
                addEdge(
                    ch.sourceModuleId,
                    ch.targetModuleId,
                    ch.vesselId || null,
                    ch.primaryProtocol || 'inProcess',
                    ch.payloadLabel || '',
                    ev ? ev.sourceFilePath : null,
                    ev ? ev.line : null,
                    Boolean(ch.isBidirectional)
                );
            });
            ((model && model.moduleVessels) || []).forEach(function (v) {
                const ch = resolveVesselChannel(v, model, chMap);
                const ev = v.evidence && v.evidence[0];
                addEdge(
                    v.sourceModuleId,
                    v.targetModuleId,
                    v.id,
                    (ch && ch.primaryProtocol) || 'inProcess',
                    (ch && ch.payloadLabel) || '',
                    ev ? ev.sourceFilePath : null,
                    ev ? ev.line : null,
                    Boolean(ch && ch.isBidirectional)
                );
            });

            // Deterministic BFS up to depth 4 (strictly cycle-free!)
            const MAX_DEPTH = 4;
            /** @type {Map<string, number>} */ const depthByMod = new Map();
            /** @type {Array<{ depth: number, from: string, to: string, vesselId: string|null, transport: string, payloadLabel: string, sourcePath: string|null, line: number|null }>} */
            const hops = [];
            /** @type {string[]} */ const queue = [];
            seedModules.forEach(function (sm) {
                if (!sm || depthByMod.has(sm)) return;
                depthByMod.set(sm, 0);
                involvedModuleIds.add(sm);
                cascadedModuleIds.push(sm);
                queue.push(sm);
            });

            // If stimulating an organ with zero outgoing edges, use reverse edges for depth 1 retrograde feedback.
            let qHead = 0;
            while (qHead < queue.length) {
                const cur = queue[qHead++];
                const d = depthByMod.get(cur) || 0;
                if (d >= MAX_DEPTH) continue;
                let neighbors = (adj.get(cur) || []).slice();
                if (!neighbors.length && d === 0 && !stimulatedExchange) {
                    neighbors = (revAdj.get(cur) || []).slice();
                }
                neighbors.sort(function (a, b) { return String(a.to).localeCompare(String(b.to)); });
                neighbors.forEach(function (edge) {
                    const prevDepth = depthByMod.get(edge.to);
                    // Only traverse strictly forward in BFS tree depth so cycles never loop!
                    if (prevDepth === undefined) {
                        depthByMod.set(edge.to, d + 1);
                        involvedModuleIds.add(edge.to);
                        cascadedModuleIds.push(edge.to);
                        queue.push(edge.to);
                        hops.push({
                            depth: d,
                            from: cur,
                            to: edge.to,
                            vesselId: edge.vesselId,
                            transport: edge.transport,
                            payloadLabel: edge.payloadLabel,
                            sourcePath: edge.sourcePath,
                            line: edge.line
                        });
                        if (edge.vesselId) involvedVesselIds.add(edge.vesselId);
                    } else if (prevDepth === d + 1) {
                        // Converging parallel path at next wave level (still strictly DAG, cycle-free)
                        hops.push({
                            depth: d,
                            from: cur,
                            to: edge.to,
                            vesselId: edge.vesselId,
                            transport: edge.transport,
                            payloadLabel: edge.payloadLabel,
                            sourcePath: edge.sourcePath,
                            line: edge.line
                        });
                        if (edge.vesselId) involvedVesselIds.add(edge.vesselId);
                    }
                });
            }

            // Collect outbound external exchanges attached to reached organs
            /** @type {Array<{ exchange: any, fromModId: string, depth: number }>} */
            const terminalOutbound = [];
            /** @type {Set<string>} */ const seenOutEx = new Set();
            cascadedModuleIds.forEach(function (mid) {
                const outList = outboundExchangesByMod.get(mid) || [];
                outList.forEach(function (ex) {
                    if (stimulatedExchange && ex.id === stimulatedExchange.id && ex.direction === 'inbound') return;
                    if (seenOutEx.has(ex.id + ':' + mid)) return;
                    seenOutEx.add(ex.id + ':' + mid);
                    terminalOutbound.push({ exchange: ex, fromModId: mid, depth: depthByMod.get(mid) || 0 });
                });
            });

            const maxHopDepth = hops.reduce(function (mx, h) { return Math.max(mx, h.depth + 1); }, 0);
            const hasInboundStage = Boolean(stimulatedExchange && stimulatedExchange.direction !== 'outbound');
            const hasOutboundStage = terminalOutbound.length > 0;
            const totalStages = Math.max(1, (hasInboundStage ? 1 : 0) + maxHopDepth + (hasOutboundStage ? 1 : 0));
            const cycleDurationSec = Math.max(2.6, totalStages * 1.15);
            const phase = ((t % cycleDurationSec) + cycleDurationSec) % cycleDurationSec / cycleDurationSec;
            const stageWidth = 1 / totalStages;

            // Keep root stimulated organ/exchange visibly pulsing throughout the cascade
            if (stimulatedExchange) {
                bumpExcite(activeExchangeExcitation, stimulatedExchange.id, 0.72 + 0.28 * Math.sin(phase * Math.PI * 2));
            }
            seedModules.forEach(function (sm) {
                bumpExcite(activeOrganExcitation, sm, phase < stageWidth * 1.5 ? 1.0 : 0.55);
            });

            // Stage 0: inbound external boundary wave if an external exchange was stimulated
            if (hasInboundStage && stimulatedExchange) {
                const ps = protocolStyle(stimulatedExchange.transport, true);
                const sEnd = Math.min(1, stageWidth * 1.25);
                if (phase <= sEnd) {
                    const prog = Math.max(0, Math.min(1, phase / Math.max(0.05, sEnd)));
                    seedModules.forEach(function (sm, sIdx) {
                        activePackets.push({
                            id: 'stim:in:' + stimulatedExchange.id + ':' + sIdx,
                            flowId: 'stimulated',
                            isBoundary: true,
                            boundaryDirection: 'inbound',
                            exchangeId: stimulatedExchange.id,
                            fromModuleId: null,
                            toModuleId: sm,
                            fromFileId: null,
                            toFileId: null,
                            vesselId: null,
                            transport: ps.id,
                            dataFormat: stimulatedExchange.dataFormat || '',
                            peerName: stimulatedExchange.peerName || '',
                            progress: prog,
                            label: stimulatedExchange.peerName + ' (' + (stimulatedExchange.dataFormat || ps.label) + ')',
                            shape: ps.shape,
                            color: ps.colorDark,
                            colorLight: ps.colorLight,
                            intensity: 1.0
                        });
                        bumpExcite(activeOrganExcitation, sm, 0.4 + 0.6 * prog);
                    });
                    const firstEv = stimulatedExchange.evidence && stimulatedExchange.evidence[0];
                    considerActiveStep({
                        index: 0,
                        isBoundary: true,
                        boundaryDirection: 'inbound',
                        exchangeId: stimulatedExchange.id,
                        fromModuleId: null,
                        toModuleId: seedModules[0] || null,
                        transport: ps.id,
                        dataFormat: stimulatedExchange.dataFormat || '',
                        peerName: stimulatedExchange.peerName || '',
                        actionLabel: 'Inbound: ' + stimulatedExchange.peerName + ' (' + (stimulatedExchange.dataFormat || ps.label) + ')',
                        sourcePath: firstEv ? firstEv.filePath : null,
                        line: firstEv ? firstEv.line : null,
                        flowTitle: 'Stimulated Boundary'
                    }, 1.4 - prog * 0.2);
                }
            }

            // Internal BFS cascade hops
            const hopOffset = hasInboundStage ? 1 : 0;
            hops.forEach(function (hop, hIdx) {
                const startP = (hop.depth + hopOffset) * stageWidth;
                const endP = Math.min(1, startP + stageWidth * 1.22);
                if (phase >= startP && phase <= endP) {
                    const prog = Math.max(0, Math.min(1, (phase - startP) / Math.max(0.05, endP - startP)));
                    const ps = protocolStyle(hop.transport, true);
                    const lbl = hop.payloadLabel || (moduleName(hop.from) + ' → ' + moduleName(hop.to));
                    activePackets.push({
                        id: 'stim:hop:' + hIdx + ':' + hop.from + '->' + hop.to,
                        flowId: 'stimulated',
                        isBoundary: false,
                        boundaryDirection: null,
                        exchangeId: null,
                        fromModuleId: hop.from,
                        toModuleId: hop.to,
                        fromFileId: null,
                        toFileId: null,
                        vesselId: hop.vesselId,
                        transport: ps.id,
                        dataFormat: hop.payloadLabel || '',
                        peerName: null,
                        progress: prog,
                        label: lbl,
                        shape: ps.shape,
                        color: ps.colorDark,
                        colorLight: ps.colorLight,
                        intensity: 1.0
                    });
                    bumpExcite(activeOrganExcitation, hop.from, 0.95 * (1 - prog * 0.55));
                    bumpExcite(activeOrganExcitation, hop.to, 0.35 + 0.65 * prog);
                    if (hop.vesselId) bumpExcite(activeVesselExcitation, hop.vesselId, 1.0);
                    considerActiveStep({
                        index: hop.depth + 1,
                        isBoundary: false,
                        boundaryDirection: null,
                        fromModuleId: hop.from,
                        toModuleId: hop.to,
                        vesselId: hop.vesselId,
                        transport: ps.id,
                        actionLabel: ps.label + ': ' + moduleName(hop.from) + ' → ' + moduleName(hop.to),
                        sourcePath: hop.sourcePath,
                        line: hop.line,
                        flowTitle: 'Stimulated Signal'
                    }, 1.2 - Math.abs(prog - 0.5));
                }
            });

            // Final outbound external emissions from reached organs
            if (hasOutboundStage) {
                const outStart = Math.max(0.65, (totalStages - 1) * stageWidth - stageWidth * 0.15);
                if (phase >= outStart) {
                    const outProg = Math.max(0, Math.min(1, (phase - outStart) / Math.max(0.05, 1 - outStart)));
                    terminalOutbound.slice(0, 6).forEach(function (item, oIdx) {
                        const ex = item.exchange;
                        const ps = protocolStyle(ex.transport, true);
                        activePackets.push({
                            id: 'stim:out:' + ex.id + ':' + oIdx,
                            flowId: 'stimulated',
                            isBoundary: true,
                            boundaryDirection: 'outbound',
                            exchangeId: ex.id,
                            fromModuleId: item.fromModId,
                            toModuleId: null,
                            fromFileId: null,
                            toFileId: null,
                            vesselId: null,
                            transport: ps.id,
                            dataFormat: ex.dataFormat || '',
                            peerName: ex.peerName || '',
                            progress: outProg,
                            label: ex.peerName + ' (' + (ex.dataFormat || ps.label) + ')',
                            shape: ps.shape,
                            color: ps.colorDark,
                            colorLight: ps.colorLight,
                            intensity: 0.95
                        });
                        bumpExcite(activeOrganExcitation, item.fromModId, 0.85 * (1 - outProg * 0.4));
                        bumpExcite(activeExchangeExcitation, ex.id, 0.35 + 0.65 * outProg);
                        const firstEv = ex.evidence && ex.evidence[0];
                        considerActiveStep({
                            index: totalStages,
                            isBoundary: true,
                            boundaryDirection: 'outbound',
                            exchangeId: ex.id,
                            fromModuleId: item.fromModId,
                            toModuleId: null,
                            transport: ps.id,
                            dataFormat: ex.dataFormat || '',
                            peerName: ex.peerName || '',
                            actionLabel: 'Outbound: ' + ex.peerName + ' (' + (ex.dataFormat || ps.label) + ')',
                            sourcePath: firstEv ? firstEv.filePath : null,
                            line: firstEv ? firstEv.line : null,
                            flowTitle: 'Stimulated Output'
                        }, 1.0 - Math.abs(outProg - 0.5) * 0.4);
                    });
                }
            }

            return {
                mode: 'stimulated',
                activeFlowId: flowId,
                stimulatedModuleId: stimId,
                cycleProgress: phase,
                activeOrganExcitation: activeOrganExcitation,
                activeVesselExcitation: activeVesselExcitation,
                activeExchangeExcitation: activeExchangeExcitation,
                involvedModuleIds: involvedModuleIds,
                involvedVesselIds: involvedVesselIds,
                activePackets: activePackets,
                activeStep: activeStep,
                cascadedModuleIds: cascadedModuleIds
            };
        }

        // -------------------------------------------------------------------
        // Mode 2 & 3: Single Selected Vital Flow OR Baseline Top-3 Physiology
        // -------------------------------------------------------------------
        const allFlows = (anatomy && anatomy.vitalFlows) || [];
        const matchedFlow = flowId !== 'all'
            ? allFlows.find(function (f) { return f.id === flowId; }) || null
            : null;

        /** @type {Array<{ flow: any, phaseOffset: number, intensity: number }>} */
        const flowsToRun = [];
        if (matchedFlow) {
            flowsToRun.push({ flow: matchedFlow, phaseOffset: 0, intensity: 1.0 });
        } else if (allFlows.length > 0) {
            const topFlows = allFlows.slice(0, 3);
            topFlows.forEach(function (fl, i) {
                flowsToRun.push({ flow: fl, phaseOffset: i / Math.max(1, topFlows.length), intensity: 0.78 });
            });
        } else if (model && (model.moduleVessels || []).length > 0) {
            // Synthesize a gentle fallback physiological loop preferring runtime channels over static imports
            const allV = model.moduleVessels || [];
            const runtimeV = allV.filter(function (v) {
                return classifyChannelInfo(v, resolveVesselChannel(v, model, chMap)).isRuntime;
            });
            const fallbackSteps = (runtimeV.length ? runtimeV : allV).slice(0, 4).map(function (v, i, arr) {
                const ch = resolveVesselChannel(v, model, chMap);
                const ev = v.evidence && v.evidence[0];
                const span = 1 / Math.max(1, arr.length);
                return {
                    index: i,
                    fromModuleId: v.sourceModuleId,
                    toModuleId: v.targetModuleId,
                    fromFileId: null,
                    toFileId: null,
                    fromFunctionId: null,
                    toFunctionId: null,
                    vesselId: v.id,
                    transport: (ch && ch.primaryProtocol) || 'inProcess',
                    actionLabel: moduleName(v.sourceModuleId) + ' → ' + moduleName(v.targetModuleId),
                    sourcePath: ev ? ev.sourceFilePath : null,
                    line: ev ? ev.line : null,
                    startPhase: i * span,
                    endPhase: (i + 1) * span
                };
            });
            flowsToRun.push({
                flow: {
                    id: 'baseline:fallback',
                    title: 'Baseline Circulation',
                    entryModuleId: fallbackSteps[0] ? fallbackSteps[0].fromModuleId : null,
                    involvedModuleIds: Array.from(new Set(fallbackSteps.reduce(function (acc, s) {
                        acc.push(s.fromModuleId, s.toModuleId);
                        return acc;
                    }, /** @type {string[]} */ ([])))),
                    steps: fallbackSteps,
                    cycleDurationSec: 5.5,
                    inboundExchangeId: null,
                    outboundExchangeIds: []
                },
                phaseOffset: 0,
                intensity: 0.65
            });
        }

        let primaryCycleProgress = 0;

        /**
         * Evaluate a single vital flow (including inbound & outbound boundary exchanges).
         * @param {any} flow
         * @param {number} phaseOffset
         * @param {number} intensity
         * @param {number} flowIndex
         */
        function evaluateOneFlow(flow, phaseOffset, intensity, flowIndex) {
            const dur = Math.max(1.5, Number(flow.cycleDurationSec) || 5.0);
            const rawPhase = ((t / dur) + phaseOffset) % 1;
            const phase = rawPhase < 0 ? rawPhase + 1 : rawPhase;
            if (flowIndex === 0) primaryCycleProgress = phase;

            (flow.involvedModuleIds || []).forEach(function (mid) {
                involvedModuleIds.add(mid);
                if (matchedFlow) bumpExcite(activeOrganExcitation, mid, 0.22);
            });

            // 1. Inbound external exchange (phase 0.0 .. 0.18)
            const inEx = flow.inboundExchangeId ? exchangeById.get(flow.inboundExchangeId) : null;
            if (inEx) {
                const targetMod = flow.entryModuleId || (inEx.connectedModuleIds && inEx.connectedModuleIds[0]) || null;
                if (phase >= 0 && phase <= 0.18) {
                    const bProg = Math.max(0, Math.min(1, phase / 0.18));
                    const ps = protocolStyle(inEx.transport, true);
                    activePackets.push({
                        id: flow.id + ':in:' + inEx.id,
                        flowId: flow.id,
                        isBoundary: true,
                        boundaryDirection: 'inbound',
                        exchangeId: inEx.id,
                        fromModuleId: null,
                        toModuleId: targetMod,
                        fromFileId: null,
                        toFileId: null,
                        vesselId: null,
                        transport: ps.id,
                        dataFormat: inEx.dataFormat || '',
                        peerName: inEx.peerName || '',
                        progress: bProg,
                        label: inEx.peerName + ' (' + (inEx.dataFormat || ps.label) + ')',
                        shape: ps.shape,
                        color: ps.colorDark,
                        colorLight: ps.colorLight,
                        intensity: intensity
                    });
                    bumpExcite(activeExchangeExcitation, inEx.id, intensity * (1 - bProg * 0.35));
                    bumpExcite(activeOrganExcitation, targetMod, intensity * (0.28 + 0.72 * bProg));
                    const evIn = inEx.evidence && inEx.evidence[0];
                    considerActiveStep({
                        index: -1,
                        isBoundary: true,
                        boundaryDirection: 'inbound',
                        exchangeId: inEx.id,
                        fromModuleId: null,
                        toModuleId: targetMod,
                        transport: ps.id,
                        dataFormat: inEx.dataFormat || '',
                        peerName: inEx.peerName || '',
                        actionLabel: '↘ ' + inEx.peerName + ' (' + (inEx.dataFormat || ps.label) + ') → ' + moduleName(targetMod),
                        sourcePath: (evIn && evIn.filePath) || flow.entryFilePath || null,
                        line: (evIn && evIn.line) || flow.entryLine || null,
                        flowId: flow.id,
                        flowTitle: flow.title || ''
                    }, intensity * (1.05 - Math.abs(bProg - 0.5) * 0.3));
                }
            }

            // 2. Internal physiological steps
            const steps = flow.steps || [];
            if (!steps.length && flow.entryModuleId) {
                bumpExcite(activeOrganExcitation, flow.entryModuleId, intensity * (0.45 + 0.4 * Math.sin(phase * Math.PI * 2)));
            }
            steps.forEach(function (step, sIdx) {
                if (step.vesselId) involvedVesselIds.add(step.vesselId);
                if (step.fromModuleId) involvedModuleIds.add(step.fromModuleId);
                if (step.toModuleId) involvedModuleIds.add(step.toModuleId);

                const sStart = typeof step.startPhase === 'number' ? step.startPhase : (sIdx / Math.max(1, steps.length));
                const sEnd = typeof step.endPhase === 'number' ? Math.max(sStart + 0.05, step.endPhase) : ((sIdx + 1) / Math.max(1, steps.length));
                if (phase < sStart || phase > sEnd) return;

                const stepProgress = Math.max(0, Math.min(1, (phase - sStart) / Math.max(0.02, sEnd - sStart)));
                const ps = protocolStyle(step.transport, true);
                const lbl = step.actionLabel || (moduleName(step.fromModuleId) + ' → ' + moduleName(step.toModuleId));

                activePackets.push({
                    id: flow.id + ':step:' + sIdx + ':a',
                    flowId: flow.id,
                    isBoundary: false,
                    boundaryDirection: null,
                    exchangeId: null,
                    fromModuleId: step.fromModuleId,
                    toModuleId: step.toModuleId,
                    fromFileId: step.fromFileId || null,
                    toFileId: step.toFileId || null,
                    vesselId: step.vesselId || null,
                    transport: ps.id,
                    dataFormat: '',
                    peerName: null,
                    progress: stepProgress,
                    label: lbl,
                    shape: ps.shape,
                    color: ps.colorDark,
                    colorLight: ps.colorLight,
                    intensity: intensity
                });

                // Emit a trailing harmonic corpuscle/spark when step duration is substantial
                if ((sEnd - sStart) >= 0.22 && stepProgress >= 0.28) {
                    activePackets.push({
                        id: flow.id + ':step:' + sIdx + ':b',
                        flowId: flow.id,
                        isBoundary: false,
                        boundaryDirection: null,
                        exchangeId: null,
                        fromModuleId: step.fromModuleId,
                        toModuleId: step.toModuleId,
                        fromFileId: step.fromFileId || null,
                        toFileId: step.toFileId || null,
                        vesselId: step.vesselId || null,
                        transport: ps.id,
                        dataFormat: '',
                        peerName: null,
                        progress: Math.max(0, stepProgress - 0.26),
                        label: lbl,
                        shape: ps.shape,
                        color: ps.colorDark,
                        colorLight: ps.colorLight,
                        intensity: intensity * 0.72
                    });
                }

                // Departure glow at source organ, arrival surge at target organ!
                if (stepProgress < 0.4) {
                    bumpExcite(activeOrganExcitation, step.fromModuleId, intensity * (1 - stepProgress * 1.4));
                }
                if (stepProgress > 0.55) {
                    bumpExcite(activeOrganExcitation, step.toModuleId, intensity * ((stepProgress - 0.55) / 0.45));
                }
                if (step.vesselId) bumpExcite(activeVesselExcitation, step.vesselId, intensity);

                considerActiveStep(Object.assign({}, step, {
                    isBoundary: false,
                    boundaryDirection: null,
                    flowId: flow.id,
                    flowTitle: flow.title || ''
                }), intensity * (1.0 - Math.abs(stepProgress - 0.5) * 0.4));
            });

            // 3. Outbound external exchanges (phase 0.82 .. 1.0)
            const outIds = flow.outboundExchangeIds || [];
            if (outIds.length && phase >= 0.82 && phase <= 1.0) {
                const outProg = Math.max(0, Math.min(1, (phase - 0.82) / 0.18));
                const lastStep = steps.length ? steps[steps.length - 1] : null;
                const flowModSet = new Set(flow.involvedModuleIds || []);
                outIds.forEach(function (exId, oIdx) {
                    const outEx = exchangeById.get(exId);
                    if (!outEx) return;
                    const connected = outEx.connectedModuleIds || [];
                    let srcMod = null;
                    if (lastStep && connected.indexOf(lastStep.toModuleId) >= 0) {
                        srcMod = lastStep.toModuleId;
                    } else {
                        for (let c = 0; c < connected.length; c++) {
                            if (flowModSet.has(connected[c])) { srcMod = connected[c]; break; }
                        }
                    }
                    if (!srcMod) srcMod = connected[0] || (lastStep && lastStep.toModuleId) || flow.entryModuleId || null;
                    if (!srcMod) return;

                    const ps = protocolStyle(outEx.transport, true);
                    activePackets.push({
                        id: flow.id + ':out:' + outEx.id + ':' + oIdx,
                        flowId: flow.id,
                        isBoundary: true,
                        boundaryDirection: 'outbound',
                        exchangeId: outEx.id,
                        fromModuleId: srcMod,
                        toModuleId: null,
                        fromFileId: null,
                        toFileId: null,
                        vesselId: null,
                        transport: ps.id,
                        dataFormat: outEx.dataFormat || '',
                        peerName: outEx.peerName || '',
                        progress: outProg,
                        label: outEx.peerName + ' (' + (outEx.dataFormat || ps.label) + ')',
                        shape: ps.shape,
                        color: ps.colorDark,
                        colorLight: ps.colorLight,
                        intensity: intensity
                    });
                    bumpExcite(activeOrganExcitation, srcMod, intensity * (1 - outProg * 0.45));
                    bumpExcite(activeExchangeExcitation, outEx.id, intensity * (0.28 + 0.72 * outProg));
                    const evOut = outEx.evidence && outEx.evidence[0];
                    considerActiveStep({
                        index: steps.length + oIdx,
                        isBoundary: true,
                        boundaryDirection: 'outbound',
                        exchangeId: outEx.id,
                        fromModuleId: srcMod,
                        toModuleId: null,
                        transport: ps.id,
                        dataFormat: outEx.dataFormat || '',
                        peerName: outEx.peerName || '',
                        actionLabel: '↗ ' + moduleName(srcMod) + ' → ' + outEx.peerName + ' (' + (outEx.dataFormat || ps.label) + ')',
                        sourcePath: (evOut && evOut.filePath) || null,
                        line: (evOut && evOut.line) || null,
                        flowId: flow.id,
                        flowTitle: flow.title || ''
                    }, intensity * (1.02 - Math.abs(outProg - 0.5) * 0.3));
                });
            }
        }

        flowsToRun.forEach(function (entry, idx) {
            evaluateOneFlow(entry.flow, entry.phaseOffset, entry.intensity, idx);
        });

        // In baseline 'all' mode, also run gentle ambient packets across any external exchanges not covered above
        if (!matchedFlow && exchanges.length > 0) {
            /** @type {Set<string>} */
            const coveredExchanges = new Set();
            activePackets.forEach(function (p) {
                if (p.isBoundary && p.exchangeId) coveredExchanges.add(p.exchangeId);
            });
            exchanges.forEach(function (ex, exIdx) {
                if (coveredExchanges.has(ex.id)) return;
                const conn = ex.connectedModuleIds && ex.connectedModuleIds[0];
                if (!conn) return;
                const ps = protocolStyle(ex.transport, true);
                const ambDur = Math.max(2.2, 4.4 / ps.speed);
                const ambPhase = (((t / ambDur) + (exIdx * 0.27)) % 1 + 1) % 1;
                const dir = ex.direction === 'outbound'
                    ? 'outbound'
                    : (ex.direction === 'bidirectional' && ambPhase >= 0.5 ? 'outbound' : 'inbound');
                const segProg = ex.direction === 'bidirectional'
                    ? (ambPhase >= 0.5 ? (ambPhase - 0.5) * 2 : ambPhase * 2)
                    : ambPhase;
                activePackets.push({
                    id: 'ambient:ex:' + ex.id,
                    flowId: 'ambient',
                    isBoundary: true,
                    boundaryDirection: dir,
                    exchangeId: ex.id,
                    fromModuleId: dir === 'outbound' ? conn : null,
                    toModuleId: dir === 'inbound' ? conn : null,
                    fromFileId: null,
                    toFileId: null,
                    vesselId: null,
                    transport: ps.id,
                    dataFormat: ex.dataFormat || '',
                    peerName: ex.peerName || '',
                    progress: segProg,
                    label: ex.peerName + ' (' + (ex.dataFormat || ps.label) + ')',
                    shape: ps.shape,
                    color: ps.colorDark,
                    colorLight: ps.colorLight,
                    intensity: 0.58
                });
                bumpExcite(activeExchangeExcitation, ex.id, 0.32 + 0.25 * Math.sin(ambPhase * Math.PI));
            });
        }

        return {
            mode: matchedFlow ? 'singleFlow' : (flowsToRun.length ? 'baseline' : 'idle'),
            activeFlowId: flowId,
            stimulatedModuleId: null,
            cycleProgress: primaryCycleProgress,
            activeOrganExcitation: activeOrganExcitation,
            activeVesselExcitation: activeVesselExcitation,
            activeExchangeExcitation: activeExchangeExcitation,
            involvedModuleIds: involvedModuleIds,
            involvedVesselIds: involvedVesselIds,
            activePackets: activePackets,
            activeStep: activeStep,
            cascadedModuleIds: cascadedModuleIds
        };
    }

    /**
     * Architectural Revision Diff visual grammar (DEC-020, DEC-021).
     * Distinct green (added), golden-yellow (modified), and crimson-red (removed) hues across module, file, and function levels.
     * @type {Record<string, { id: string, label: string, icon: string, colorDark: string, colorLight: string }>}
     */
    const DIFF_STATUS_META = {
        added: { id: 'added', label: 'Added', icon: '+', colorDark: '#22e58b', colorLight: '#0a8754' },
        modified: { id: 'modified', label: 'Modified', icon: '~', colorDark: '#ffd23f', colorLight: '#b87a00' },
        removed: { id: 'removed', label: 'Removed', icon: '−', colorDark: '#ff4769', colorLight: '#c4183c' },
        unchanged: { id: 'unchanged', label: 'Unchanged', icon: '○', colorDark: '#7a95b3', colorLight: '#627d9c' }
    };

    /**
     * Index an `OrganismRevisionDiff` payload for O(1) lookup at module, file, function, channel, and external I/O levels (DEC-020, DEC-021).
     * @param {any} diff
     */
    function indexRevisionDiff(diff) {
        /** @type {Map<string, any>} */ const byModuleId = new Map();
        /** @type {Map<string, any>} */ const byFileId = new Map();
        /** @type {Map<string, any>} */ const byFilePath = new Map();
        /** @type {Map<string, any[]>} */ const filesByModuleId = new Map();
        /** @type {Map<string, any>} */ const byFunctionId = new Map();
        /** @type {Map<string, any[]>} */ const functionsByFilePath = new Map();
        /** @type {Map<string, any>} */ const byVesselId = new Map();
        /** @type {Map<string, any>} */ const byExchangeId = new Map();
        /** @type {any[]} */ const addedModules = [];
        /** @type {any[]} */ const modifiedModules = [];
        /** @type {any[]} */ const removedModules = [];
        if (!diff) {
            return {
                byModuleId: byModuleId,
                byFileId: byFileId,
                byFilePath: byFilePath,
                filesByModuleId: filesByModuleId,
                byFunctionId: byFunctionId,
                functionsByFilePath: functionsByFilePath,
                byVesselId: byVesselId,
                byExchangeId: byExchangeId,
                addedModules: addedModules,
                modifiedModules: modifiedModules,
                removedModules: removedModules,
                changedChannels: [],
                changedExchanges: []
            };
        }
        (diff.modules || []).forEach(function (m) {
            if (!m || !m.moduleId) return;
            byModuleId.set(m.moduleId, m);
            if (m.status === 'added') addedModules.push(m);
            else if (m.status === 'modified') modifiedModules.push(m);
            else if (m.status === 'removed') removedModules.push(m);
        });
        (diff.files || []).forEach(function (f) {
            if (!f) return;
            if (f.fileId) byFileId.set(f.fileId, f);
            if (f.filePath) byFilePath.set(f.filePath, f);
            if (f.moduleId) {
                let arr = filesByModuleId.get(f.moduleId);
                if (!arr) { arr = []; filesByModuleId.set(f.moduleId, arr); }
                arr.push(f);
            }
            if (f.filePath) {
                functionsByFilePath.set(f.filePath, f.functions || []);
            }
            (f.functions || []).forEach(function (fn) {
                if (fn && fn.functionId) byFunctionId.set(fn.functionId, fn);
            });
        });
        (diff.channels || []).forEach(function (c) {
            if (c && c.vesselId) byVesselId.set(c.vesselId, c);
        });
        (diff.externalExchanges || []).forEach(function (e) {
            if (e && e.exchangeId) byExchangeId.set(e.exchangeId, e);
        });
        return {
            byModuleId: byModuleId,
            byFileId: byFileId,
            byFilePath: byFilePath,
            filesByModuleId: filesByModuleId,
            byFunctionId: byFunctionId,
            functionsByFilePath: functionsByFilePath,
            byVesselId: byVesselId,
            byExchangeId: byExchangeId,
            addedModules: addedModules,
            modifiedModules: modifiedModules,
            removedModules: removedModules,
            changedChannels: diff.channels || [],
            changedExchanges: diff.externalExchanges || []
        };
    }

    /**
     * Build ordered hierarchical navigation breadcrumbs for the active drill-down state (DEC-021).
     * @param {{ level: string, moduleId?: string|null, fileId?: string|null, functionId?: string|null }|null} drill
     * @param {any} model
     * @param {any} idx
     */
    function buildDrillBreadcrumbs(drill, model, idx) {
        /** @type {Array<{ level: 'system'|'module'|'file'|'function', id: string|null, label: string, icon: string, sub?: string }>} */
        const crumbs = [{ level: 'system', id: null, label: 'System', icon: '🌐' }];
        if (!drill || drill.level === 'system' || !model || !idx) return crumbs;

        let mod = drill.moduleId ? idx.modulesById.get(drill.moduleId) : null;
        let file = drill.fileId ? idx.filesById.get(drill.fileId) : null;
        const fn = drill.functionId ? idx.functionsById.get(drill.functionId) : null;
        if (fn && !file) file = idx.filesById.get(fn.fileId) || null;
        if (file && !mod) mod = idx.modulesById.get(file.moduleId) || null;

        if (mod) {
            crumbs.push({ level: 'module', id: mod.id, label: mod.name, icon: '📦', sub: 'Module' });
        }
        if ((drill.level === 'file' || drill.level === 'function') && file) {
            crumbs.push({ level: 'file', id: file.id, label: file.name, icon: '📄', sub: 'File' });
        }
        if (drill.level === 'function' && fn) {
            crumbs.push({ level: 'function', id: fn.id, label: fn.qualifiedName || fn.name, icon: 'ƒ', sub: 'Function' });
        }
        return crumbs;
    }

    /**
     * Collect all clickable Interfaces displayed on the Shell Outline when drilled into a Module, File, or Function (DEC-021).
     * Combines External I/O Boundaries, Public Entry Points, and Runtime/File Communication Channels with their Security posture.
     * @param {any} model
     * @param {any} idx
     * @param {'module'|'file'|'function'} scopeKind
     * @param {string} scopeId
     * @param {boolean=} isDark
     */
    function collectUnitInterfaces(model, idx, scopeKind, scopeId, isDark) {
        if (!model || !idx || !scopeId) return [];
        const dark = isDark !== false;
        const anatomy = model.anatomy || null;
        const sec = (anatomy && anatomy.security) || null;
        const ctrlById = new Map();
        ((sec && sec.controls) || []).forEach(function (c) { ctrlById.set(c.id, c); });
        const assessByExId = new Map();
        ((sec && sec.boundaryAssessments) || []).forEach(function (a) { assessByExId.set(a.exchangeId, a); });
        const chMap = anatomyChannelMap(model);

        let mod = null;
        let file = null;
        let fn = null;
        if (scopeKind === 'module') {
            mod = idx.modulesById.get(scopeId) || null;
        } else if (scopeKind === 'file') {
            file = idx.filesById.get(scopeId) || null;
            mod = file ? idx.modulesById.get(file.moduleId) || null : null;
        } else if (scopeKind === 'function') {
            fn = idx.functionsById.get(scopeId) || null;
            file = fn ? idx.filesById.get(fn.fileId) || null : null;
            mod = file ? idx.modulesById.get(file.moduleId) || null : null;
        }
        if (!mod) return [];

        const modSec = securityControlsForModule(model, mod.id);
        const modCtrlIds = modSec.controls.map(function (c) { return c.id; });
        /** @type {any[]} */
        const ports = [];
        /** @type {Set<string>} */
        const seenIds = new Set();

        // 1. External Boundary Interfaces touching this module (or citing this file)
        ((anatomy && anatomy.externalExchanges) || []).forEach(function (ex) {
            const connected = (ex.connectedModuleIds || []).indexOf(mod.id) >= 0;
            if (!connected) return;
            const fileEvidence = file ? (ex.evidence || []).filter(function (ev) { return ev.filePath === file.filePath; }) : [];
            if (file && fileEvidence.length === 0 && ports.length >= 6) return;
            const id = 'iface:ext:' + ex.id;
            if (seenIds.has(id)) return;
            seenIds.add(id);
            const ps = protocolStyle(ex.transport, dark);
            const assessment = assessByExId.get(ex.id) || null;
            const guardCtrls = assessment
                ? (assessment.controlIds || []).map(function (cid) { return ctrlById.get(cid); }).filter(Boolean)
                : modSec.controls;
            const firstEv = fileEvidence[0] || (ex.evidence && ex.evidence[0]) || null;
            ports.push({
                id: id,
                portKind: 'externalBoundary',
                title: ex.peerName,
                subtitle: (ex.direction === 'inbound' ? '↘ Inbound' : (ex.direction === 'outbound' ? '↗ Outbound' : '⇄ Bidirectional')) +
                    ' · ' + (ex.dataFormat || ps.label),
                direction: ex.direction || 'bidirectional',
                protocol: ps.id,
                protocolLabel: ps.label,
                dataFormat: ex.dataFormat || ps.label,
                color: ps.color,
                reason: ex.summary || ('External ' + (ex.direction || 'boundary') + ' interface connecting ' + mod.name + ' with ' + ex.peerName + '.'),
                securityStatus: assessment ? assessment.status : (guardCtrls.length ? 'protected' : 'partial'),
                securityControls: guardCtrls,
                gapSummary: assessment ? assessment.gapSummary : null,
                sourcePath: firstEv ? firstEv.filePath : null,
                line: firstEv ? (firstEv.line || 1) : 1,
                moduleId: mod.id,
                fileId: file ? file.id : null,
                relatedExchangeId: ex.id,
                relatedVesselId: null,
                relatedEntryPointId: null,
                evidence: fileEvidence.length ? fileEvidence : (ex.evidence || [])
            });
        });

        // 2. Public Entry Points on this module / file
        (mod.entryPoints || []).forEach(function (ep) {
            if (file && ep.filePath !== file.filePath) return;
            if (fn && ep.functionId && ep.functionId !== fn.id && ep.name !== fn.qualifiedName && ep.name !== fn.name) return;
            const id = 'iface:ep:' + ep.id;
            if (seenIds.has(id)) return;
            seenIds.add(id);
            ports.push({
                id: id,
                portKind: 'entryPoint',
                title: ep.name,
                subtitle: '◎ Entry Interface · ' + (ep.kind || 'entry'),
                direction: 'inbound',
                protocol: 'inProcess',
                protocolLabel: 'Entry Point',
                dataFormat: ep.kind || 'callable entry',
                color: dark ? '#5efce8' : '#0b8f82',
                reason: 'Exposed entry point into ' + (file ? file.name : mod.name) + ' where execution or user/request workflows begin.',
                securityStatus: modCtrlIds.length ? 'protected' : 'internal',
                securityControls: modSec.controls,
                gapSummary: null,
                sourcePath: ep.filePath,
                line: ep.line || 1,
                moduleId: mod.id,
                fileId: file ? file.id : null,
                relatedExchangeId: null,
                relatedVesselId: null,
                relatedEntryPointId: ep.id,
                evidence: [{ filePath: ep.filePath, line: ep.line || 1, snippet: ep.name }]
            });
        });

        // 3. File-level or Module-level Communication Channel Ports
        if (file) {
            const fDeps = (model.fileDependencies || []).filter(function (d) {
                return d.sourceFileId === file.id || d.targetFileId === file.id;
            });
            fDeps.slice(0, 10).forEach(function (dep) {
                const isOut = dep.sourceFileId === file.id;
                const peerFile = idx.filesById.get(isOut ? dep.targetFileId : dep.sourceFileId);
                if (!peerFile) return;
                const id = 'iface:fdep:' + dep.id;
                if (seenIds.has(id)) return;
                seenIds.add(id);
                const firstEv = (dep.evidence && dep.evidence[0]) || null;
                const peerModSec = securityControlsForModule(model, peerFile.moduleId);
                const combinedCtrls = mergeControlsUnique(modSec.controls, peerModSec.controls);
                ports.push({
                    id: id,
                    portKind: 'fileChannel',
                    title: (isOut ? '→ ' : '← ') + peerFile.name,
                    subtitle: (isOut ? 'Calls / uses ' : 'Called by ') + peerFile.name + ' (' + ((dep.evidence || []).length || 1) + ' refs)',
                    direction: isOut ? 'outbound' : 'inbound',
                    protocol: 'inProcess',
                    protocolLabel: dep.confidence === 'inferred' ? 'Type / Call Ref' : 'Direct Import / Call',
                    dataFormat: peerFile.language || 'source',
                    color: isOut ? (dark ? '#ff9d47' : '#c9560a') : (dark ? '#38d9ff' : '#0c8ab8'),
                    reason: isOut
                        ? (file.name + ' depends on ' + peerFile.name + ' (' + peerFile.filePath + ') to delegate behavior or types.')
                        : (peerFile.name + ' invokes or imports ' + file.name + ' as a module interface.'),
                    securityStatus: combinedCtrls.length ? 'protected' : 'internal',
                    securityControls: combinedCtrls,
                    gapSummary: null,
                    sourcePath: firstEv ? firstEv.sourceFilePath : peerFile.filePath,
                    line: firstEv ? (firstEv.line || 1) : 1,
                    moduleId: mod.id,
                    fileId: peerFile.id,
                    relatedExchangeId: null,
                    relatedVesselId: dep.id,
                    relatedVesselKind: 'fileDependency',
                    relatedEntryPointId: null,
                    evidence: dep.evidence || []
                });
            });
        } else {
            const vessels = (idx.vesselsByModule.get(mod.id) || []).slice().sort(function (a, b) {
                const ca = classifyChannelInfo(a, resolveVesselChannel(a, model, chMap), dark);
                const cb = classifyChannelInfo(b, resolveVesselChannel(b, model, chMap), dark);
                if (ca.isStaticImport !== cb.isStaticImport) return ca.isStaticImport ? 1 : -1;
                return (b.distinctLineCount || 0) - (a.distinctLineCount || 0);
            });
            vessels.slice(0, 10).forEach(function (v) {
                const isOut = v.sourceModuleId === mod.id;
                const peerMod = idx.modulesById.get(isOut ? v.targetModuleId : v.sourceModuleId);
                if (!peerMod) return;
                const ch = resolveVesselChannel(v, model, chMap);
                const chInfo = classifyChannelInfo(v, ch, dark);
                const id = 'iface:vessel:' + v.id;
                if (seenIds.has(id)) return;
                seenIds.add(id);
                const chanSec = analyzeChannelSecurityAndInterfaces(v, 'vessel', model, idx, dark);
                const firstEv = (v.evidence && v.evidence[0]) || null;
                ports.push({
                    id: id,
                    portKind: 'moduleChannel',
                    title: (isOut ? '→ ' : '← ') + peerMod.name,
                    subtitle: chInfo.style.symbol + ' ' + chInfo.badgeLabel + (ch && ch.isBidirectional ? ' · ⇄' : ''),
                    direction: (ch && ch.isBidirectional) ? 'bidirectional' : (isOut ? 'outbound' : 'inbound'),
                    protocol: chInfo.protocol,
                    protocolLabel: chInfo.badgeLabel,
                    dataFormat: (ch && ch.payloadLabel) || chInfo.kindLabel,
                    color: chInfo.style.color,
                    reason: (isOut
                        ? (mod.name + ' sends ' + chInfo.badgeLabel + ' traffic to ' + peerMod.name + '.')
                        : (peerMod.name + ' connects into ' + mod.name + ' via ' + chInfo.badgeLabel + '.')) +
                        ' ' + chanSec.securitySummary,
                    securityStatus: chanSec.securityStatus,
                    securityControls: chanSec.controls,
                    gapSummary: chanSec.gapSummary,
                    sourcePath: firstEv ? firstEv.sourceFilePath : null,
                    line: firstEv ? (firstEv.line || 1) : 1,
                    moduleId: mod.id,
                    peerModuleId: peerMod.id,
                    relatedExchangeId: null,
                    relatedVesselId: v.id,
                    relatedVesselKind: 'vessel',
                    relatedEntryPointId: null,
                    evidence: v.evidence || []
                });
            });
        }

        return ports.slice(0, 16);
    }

    /**
     * Merge two security control lists without duplicates.
     * @param {any[]} a
     * @param {any[]} b
     */
    function mergeControlsUnique(a, b) {
        /** @type {any[]} */ const out = [];
        /** @type {Set<string>} */ const seen = new Set();
        (a || []).concat(b || []).forEach(function (c) {
            if (c && c.id && !seen.has(c.id)) {
                seen.add(c.id);
                out.push(c);
            }
        });
        return out;
    }

    /**
     * Analyze security protection posture and linked interfaces for ANY selected channel (`vessel` or `fileDependency`) (DEC-021).
     * @param {any} vessel
     * @param {'vessel'|'fileDependency'} kind
     * @param {any} model
     * @param {any} idx
     * @param {boolean=} isDark
     */
    function analyzeChannelSecurityAndInterfaces(vessel, kind, model, idx, isDark) {
        const dark = isDark !== false;
        const empty = {
            securityStatus: 'internal',
            securityLabel: 'Internal Channel',
            securitySummary: 'In-process internal dependency inside the application trust boundary.',
            gapSummary: null,
            controls: [],
            boundaryAssessments: [],
            interfaces: []
        };
        if (!vessel || !model || !idx) return empty;

        let srcModId = vessel.sourceModuleId;
        let dstModId = vessel.targetModuleId;
        if (kind === 'fileDependency') {
            const sf = idx.filesById.get(vessel.sourceFileId);
            const df = idx.filesById.get(vessel.targetFileId);
            srcModId = sf ? sf.moduleId : vessel.sourceModuleId;
            dstModId = df ? df.moduleId : vessel.targetModuleId;
        }
        const srcMod = srcModId ? idx.modulesById.get(srcModId) : null;
        const dstMod = dstModId ? idx.modulesById.get(dstModId) : null;
        const ch = kind === 'vessel' ? resolveVesselChannel(vessel, model) : null;
        const proto = ch ? ch.primaryProtocol : 'inProcess';

        const srcSec = srcModId ? securityControlsForModule(model, srcModId) : { controls: [], assessments: [] };
        const dstSec = dstModId && dstModId !== srcModId ? securityControlsForModule(model, dstModId) : { controls: [], assessments: [] };
        const allControls = mergeControlsUnique(srcSec.controls, dstSec.controls);

        /** @type {any[]} */ const allAssessments = [];
        /** @type {Set<string>} */ const seenAssess = new Set();
        (srcSec.assessments || []).concat(dstSec.assessments || []).forEach(function (a) {
            if (a && a.exchangeId && !seenAssess.has(a.exchangeId)) {
                seenAssess.add(a.exchangeId);
                allAssessments.push(a);
            }
        });

        const hasExposed = allAssessments.some(function (a) { return a.status === 'exposed'; });
        const hasPartial = allAssessments.some(function (a) { return a.status === 'partial'; });
        const crossesTrust = proto === 'bridge' || proto === 'httpRpc' || proto === 'grpc' || proto === 'ipcQueue' || proto === 'messageBus' || proto === 'storage';

        let securityStatus = 'internal';
        let securityLabel = 'Internal Trust Boundary';
        let securitySummary = 'Direct in-process call inside the local process boundary.';
        let gapSummary = null;

        if (allControls.length > 0 && !hasExposed) {
            securityStatus = hasPartial && crossesTrust ? 'partial' : 'protected';
            securityLabel = securityStatus === 'protected'
                ? ('Protected · ' + allControls.length + (allControls.length === 1 ? ' guard' : ' guards'))
                : ('Partial Protection · ' + allControls.length + ' guards');
            securitySummary = 'Guarded by ' + allControls.slice(0, 3).map(function (c) { return c.title; }).join(', ') +
                (allControls.length > 3 ? (' (+' + (allControls.length - 3) + ' more)') : '') + '.';
        } else if (hasExposed) {
            securityStatus = 'exposed';
            securityLabel = 'Touches Exposed Boundary';
            const expNames = allAssessments.filter(function (a) { return a.status === 'exposed'; }).map(function (a) { return a.peerName; });
            securitySummary = 'Connected to unguarded external boundary: ' + expNames.join(', ') + '.';
            const firstExp = allAssessments.find(function (a) { return a.status === 'exposed' && a.gapSummary; });
            gapSummary = firstExp ? firstExp.gapSummary : 'Add input validation, authentication, or boundary checks on this path.';
        } else if (crossesTrust) {
            securityStatus = 'partial';
            securityLabel = 'Cross-Boundary · No Direct Guard';
            securitySummary = 'Crosses a ' + protocolStyle(proto, dark).label + ' boundary with no statically detected guard on either endpoint module.';
            gapSummary = 'Verify schema validation, auth/origin checks, or transport security on this channel.';
        }

        // Collect directly related External Interfaces & Entry Points so the user can jump straight to them!
        /** @type {any[]} */ const interfaces = [];
        /** @type {Set<string>} */ const seenIf = new Set();
        const exchanges = (model.anatomy && model.anatomy.externalExchanges) || [];
        exchanges.forEach(function (ex) {
            const mods = ex.connectedModuleIds || [];
            const hitsSrc = srcModId && mods.indexOf(srcModId) >= 0;
            const hitsDst = dstModId && mods.indexOf(dstModId) >= 0;
            if (!hitsSrc && !hitsDst) return;
            const key = 'ex:' + ex.id;
            if (seenIf.has(key)) return;
            seenIf.add(key);
            const ps = protocolStyle(ex.transport, dark);
            const assess = allAssessments.find(function (a) { return a.exchangeId === ex.id; }) || null;
            const firstEv = ex.evidence && ex.evidence[0];
            interfaces.push({
                id: ex.id,
                kind: 'externalExchange',
                item: ex,
                title: ex.peerName,
                subtitle: (ex.direction === 'inbound' ? '↘ Inbound' : (ex.direction === 'outbound' ? '↗ Outbound' : '⇄ I/O')) +
                    ' · ' + (ex.dataFormat || ps.label),
                viaModule: hitsSrc && hitsDst
                    ? ((srcMod ? srcMod.name : '') + ' & ' + (dstMod ? dstMod.name : ''))
                    : (hitsSrc ? (srcMod ? srcMod.name : 'Source') : (dstMod ? dstMod.name : 'Target')),
                color: ps.color,
                securityStatus: assess ? assess.status : null,
                sourcePath: firstEv ? firstEv.filePath : null,
                line: firstEv ? (firstEv.line || 1) : 1
            });
        });

        [srcMod, dstMod].forEach(function (m) {
            if (!m) return;
            (m.entryPoints || []).slice(0, 4).forEach(function (ep) {
                const key = 'ep:' + ep.id;
                if (seenIf.has(key)) return;
                seenIf.add(key);
                interfaces.push({
                    id: ep.id,
                    kind: 'entryPoint',
                    item: Object.assign({ moduleId: m.id }, ep),
                    title: ep.name,
                    subtitle: '◎ Entry Interface · ' + (ep.kind || 'entry'),
                    viaModule: m.name,
                    color: dark ? '#5efce8' : '#0b8f82',
                    securityStatus: null,
                    sourcePath: ep.filePath,
                    line: ep.line || 1
                });
            });
        });

        return {
            securityStatus: securityStatus,
            securityLabel: securityLabel,
            securitySummary: securitySummary,
            gapSummary: gapSummary,
            controls: allControls,
            boundaryAssessments: allAssessments,
            interfaces: interfaces
        };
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
        COMPARISON_ENCODING: COMPARISON_ENCODING,
        SYSTEM_PALETTE: SYSTEM_PALETTE,
        PROTOCOL_STYLES: PROTOCOL_STYLES,
        PEER_KIND_META: PEER_KIND_META,
        ATLAS_LAYERS: ATLAS_LAYERS,
        FILTERABLE_LAYER_IDS: FILTERABLE_LAYER_IDS,
        MODULE_LAYER_IDS: MODULE_LAYER_IDS,
        normalizeLayerId: normalizeLayerId,
        normalizeLayerFilter: normalizeLayerFilter,
        systemToLayerId: systemToLayerId,
        SECURITY_CATEGORY_META: SECURITY_CATEGORY_META,
        SECURITY_STATUS_META: SECURITY_STATUS_META,
        securityControlsForModule: securityControlsForModule,
        DIFF_STATUS_META: DIFF_STATUS_META,
        indexRevisionDiff: indexRevisionDiff,
        buildDrillBreadcrumbs: buildDrillBreadcrumbs,
        collectUnitInterfaces: collectUnitInterfaces,
        analyzeChannelSecurityAndInterfaces: analyzeChannelSecurityAndInterfaces,
        SHELL_MODES: SHELL_MODES,
        expandInteriorTransform: expandInteriorTransform,
        zoneDisplayLabel: zoneDisplayLabel,
        formatCompactNumber: formatCompactNumber,
        systemPalette: systemPalette,
        organComposition: organComposition,
        protocolStyle: protocolStyle,
        peerKindMeta: peerKindMeta,
        anatomyChannelMap: anatomyChannelMap,
        resolveVesselChannel: resolveVesselChannel,
        isPureImportSnippet: isPureImportSnippet,
        classifyChannelInfo: classifyChannelInfo,
        buildSelectedChannelPackets: buildSelectedChannelPackets,
        evaluateLayerVisibility: evaluateLayerVisibility,
        evaluateNeighborIsolation: evaluateNeighborIsolation,
        combineVisibility: combineVisibility,
        searchOrganism: searchOrganism,
        computeModuleMetrics: computeModuleMetrics,
        evaluateVitalFlow: evaluateVitalFlow,
        hashString: hashString,
        hashUnit: hashUnit,
        organRadius: organRadius,
        vesselRadius: vesselRadius,
        languagePalette: languagePalette,
        normalizePath: normalizePath,
        isPathInFolder: isPathInFolder,
        indexModel: indexModel,
        organOwners: organOwners,
        memberAt: memberAt,
        organDetail: organDetail,
        messageRoute, supportsOrderExample, orderExample,
        filterModelByFolder: filterModelByFolder,
        resolveNodeTransform: resolveNodeTransform,
        resolveTargetPoint: resolveTargetPoint,
        computeBounds: computeBounds,
        computeLOD: computeLOD,
        spanTargetInfo: spanTargetInfo,
        collectEventTimestamps: collectEventTimestamps,
        nextEventTime: nextEventTime,
        prevEventTime: prevEventTime,
        evaluatePlayback: evaluatePlayback,
        canCompareRecordings: canCompareRecordings,
        eligibleComparisonPairs: eligibleComparisonPairs,
        computeVisitOccurrences: computeVisitOccurrences,
        evaluateComparison: evaluateComparison,
        syntheticLargeModel: syntheticLargeModel,
        formatMs: formatMs,
        el: domElement
    });
})(window['MVOrganism'] = {});
