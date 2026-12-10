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

        const filteredModel = Object.assign({}, model, {
            modules: keptModules,
            files: keptFiles,
            functions: keptFunctions,
            fileDependencies: keptFileDeps,
            moduleVessels: keptVessels,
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
        /** @type {Set<number>} */
        const stamps = new Set();
        stamps.add(0);
        const add = function (v) {
            if (typeof v === 'number' && Number.isFinite(v) && v >= 0) {
                stamps.add(Math.round(v * 1000) / 1000);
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
            if (timestamps[i] > cur + 0.0005) return timestamps[i];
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
            if (timestamps[i] < cur - 0.0005) return timestamps[i];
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
        if (e === s) return Math.abs(t - s) <= 0.001;
        return t >= s - 0.0001 && t <= e + 0.0001;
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
                    const eventActive = Math.abs(t - offset) <= 45 || (offset <= t && t <= (span.endOffsetMs || offset));
                    messageEvents.push({
                        id: span.spanKey + ':ev:' + evIdx,
                        spanKey: span.spanKey,
                        kind: ev.kind,
                        name: ev.name || ev.kind,
                        offsetMs: offset,
                        messageId: ev.messageId || null,
                        destination: ev.destination || null,
                        target: target,
                        occurred: offset <= t + 0.0001,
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
                if (target.moduleId && target.targetId !== 'module:' + target.moduleId) {
                    const modWait = ensureHighlight('module:' + target.moduleId, {
                        moduleId: target.moduleId, fileId: null, functionId: null, precision: 'module'
                    });
                    modWait.wait = Math.max(modWait.wait, 0.45);
                }
            } else {
                activeMappedSpans.push(spanEntry);
                const bucket = ensureHighlight(target.targetId, target);
                bucket.activeCount += 1;
                bucket.excite = Math.min(1, bucket.excite + 0.9);
                bucket.spanKeys.push(span.spanKey);
                if (isRetry) bucket.retryCount += 1;

                // Propagate subtle glow to enclosing file & organ so the whole hierarchy pulses organically.
                if (target.fileId && target.targetId !== 'file:' + target.fileId) {
                    const fileBucket = ensureHighlight('file:' + target.fileId, {
                        moduleId: target.moduleId, fileId: target.fileId, functionId: null, precision: 'file'
                    });
                    fileBucket.excite = Math.max(fileBucket.excite, 0.55);
                }
                if (target.moduleId && target.targetId !== 'module:' + target.moduleId) {
                    const modBucket = ensureHighlight('module:' + target.moduleId, {
                        moduleId: target.moduleId, fileId: null, functionId: null, precision: 'module'
                    });
                    modBucket.excite = Math.max(modBucket.excite, 0.38);
                }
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
                ? (t >= sendT - 0.0001 && t <= recvT + 0.0001)
                : (Math.abs(t - sendT) <= 35);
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
        hashString: hashString,
        hashUnit: hashUnit,
        organRadius: organRadius,
        vesselRadius: vesselRadius,
        languagePalette: languagePalette,
        normalizePath: normalizePath,
        isPathInFolder: isPathInFolder,
        indexModel: indexModel,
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
