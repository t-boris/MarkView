// Code Organism: colours and shapes of languages and software-architecture systems.
(function (O) {
    'use strict';

    const { hashString } = O;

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
     * @param {{ id?: string, moduleIds?: string[], fileIds?: string[], memberModuleIds?: string[] }} region
     * @param {any} anatomy
     * @returns {{ total: number, dominant: string, role: string, systems: Array<{ system: string, count: number }> }}
     */
    function organComposition(region, anatomy) {
        const organs = (anatomy && anatomy.organs) || {};
        /** @type {Record<string, number>} */ const counts = {};
        const ids = (region && region.moduleIds && region.moduleIds.length)
            ? region.moduleIds
            : ((region && region.memberModuleIds) || []);
        ids.forEach(function (id) {
            const system = organs[id] && SYSTEM_PALETTE[organs[id].system] ? organs[id].system : 'nervous';
            counts[system] = (counts[system] || 0) + 1;
        });
        const order = Object.keys(SYSTEM_PALETTE);
        const systems = order.filter(function (system) { return counts[system]; })
            .map(function (system) { return { system: system, count: counts[system] }; })
            .sort(function (a, b) { return b.count - a.count || order.indexOf(a.system) - order.indexOf(b.system); });
        const dominant = systems.length ? systems[0].system : 'nervous';
        const assigned = (anatomy?.organGroups || []).find(g => g.id === region?.id)?.runtimeRole;
        const clear = systems.length && systems[0].count > (systems[1]?.count || 0) && ids.some(id => organs[id]?.system);
        const total = ids.length || ((region && region.fileIds) || []).length;
        if (!systems.length && total > 0) systems.push({ system: assigned || dominant, count: total });
        return { total, dominant, role: assigned || (clear ? dominant : ''), systems };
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
     * @param {{ membraneDark: string, coreDark: string, rimDark: string, membraneLight: string, coreLight: string, rimLight: string, label: string }} entry
     * @param {boolean} dark
     */
    function curatedPalette(entry, dark) {
        return {
            membrane: dark ? entry.membraneDark : entry.membraneLight,
            core: dark ? entry.coreDark : entry.coreLight,
            rim: dark ? entry.rimDark : entry.rimLight,
            label: entry.label
        };
    }

    /**
     * A stable palette for a language without a curated one.
     * @param {string} key
     * @param {boolean} dark
     */
    function generatedPalette(key, dark) {
        const hue = (hashString(key) * 137.508) % 360;
        return {
            membrane: hslToHex(hue, dark ? 0.62 : 0.56, dark ? 0.62 : 0.42),
            core: hslToHex(hue, dark ? 0.48 : 0.42, dark ? 0.22 : 0.82),
            rim: hslToHex(hue, dark ? 0.8 : 0.65, dark ? 0.78 : 0.3),
            label: key || 'Unknown'
        };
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
        return entry ? curatedPalette(entry, dark) : generatedPalette(key, dark);
    }

    Object.assign(O, {
        SYSTEM_PALETTE: SYSTEM_PALETTE,
        systemPalette: systemPalette,
        organComposition: organComposition,
        languagePalette: languagePalette
    });
})(window['MVOrganism']);
