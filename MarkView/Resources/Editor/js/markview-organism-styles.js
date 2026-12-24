// Code Organism: the visual grammar of protocols, external peers, layers, security, comparison and revision diff.
(function (O) {
    'use strict';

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

    Object.assign(O, {
        COMPARISON_ENCODING: COMPARISON_ENCODING,
        PROTOCOL_STYLES: PROTOCOL_STYLES,
        PEER_KIND_META: PEER_KIND_META,
        ATLAS_LAYERS: ATLAS_LAYERS,
        SECURITY_CATEGORY_META: SECURITY_CATEGORY_META,
        SECURITY_STATUS_META: SECURITY_STATUS_META,
        securityControlsForModule: securityControlsForModule,
        SHELL_MODES: SHELL_MODES,
        DIFF_STATUS_META: DIFF_STATUS_META,
        protocolStyle: protocolStyle,
        peerKindMeta: peerKindMeta
    });
})(window['MVOrganism']);
