// Code Organism: where modules, files and functions sit in 3D, and how much detail the camera gets (REQ-002).
(function (O) {
    'use strict';

    const { hashUnit, organRadius, indexModel } = O;

    /** @typedef {{ x: number, y: number, z: number }} Vec3 */

    /**
     * The saved transform of `id`, or null when the layout has no position for it.
     * @param {Record<string, any>|null|undefined} table
     * @param {string} id
     * @param {number} fallbackRadius
     * @returns {{ position: Vec3, radius: number }|null}
     */
    function savedTransform(table, id, fallbackRadius) {
        const saved = table && table[id];
        if (!saved || !saved.position) return null;
        return {
            position: { x: Number(saved.position.x) || 0, y: Number(saved.position.y) || 0, z: Number(saved.position.z) || 0 },
            radius: Number(saved.radius) || fallbackRadius
        };
    }

    /** Cube root of an item's lines of code, at least 1. */
    function locRoot(item) {
        return Math.cbrt(Math.max(1, item.loc || 1));
    }

    /**
     * Point `index` of `count` spread evenly over a sphere of `radius` around `center`.
     * @param {Vec3} center
     * @param {number} radius
     * @param {number} index
     * @param {number} count
     * @returns {Vec3}
     */
    function spherePoint(center, radius, index, count) {
        const phi = Math.acos(1 - (2 * (index + 0.5)) / count);
        const theta = Math.PI * (1 + Math.sqrt(5)) * index;
        return {
            x: center.x + Math.sin(phi) * Math.cos(theta) * radius,
            y: center.y + Math.cos(phi) * radius,
            z: center.z + Math.sin(phi) * Math.sin(theta) * radius
        };
    }

    function positionAmong(siblings, id) {
        return Math.max(0, siblings.findIndex(function (s) { return s.id === id; }));
    }

    function moduleTransform(item, model, lay) {
        const saved = savedTransform(lay.modulePositions, item.id, organRadius(item.loc));
        if (saved) return saved;
        const i = positionAmong((model && model.modules) || [], item.id);
        const golden = 2.399963229728653;
        const ring = Math.sqrt(i + 1) * 11.5;
        const theta = i * golden;
        const y = (hashUnit(item.id, 3) - 0.5) * 14;
        return {
            position: { x: Math.cos(theta) * ring, y: y, z: Math.sin(theta) * ring },
            radius: organRadius(item.loc)
        };
    }

    function fileTransform(item, model, layout, idx) {
        const lay = layout || {};
        const saved = savedTransform(lay.filePositions, item.id, Math.max(0.28, Math.min(1.3, 0.22 + locRoot(item) * 0.08)));
        if (saved) return saved;
        const index = idx || indexModel(model);
        const mod = index.modulesById.get(item.moduleId);
        const modTf = mod ? resolveNodeTransform(mod, 'module', model, layout, index) : { position: { x: 0, y: 0, z: 0 }, radius: 2.5 };
        const siblings = index.filesByModule.get(item.moduleId) || [item];
        const fi = positionAmong(siblings, item.id);
        const count = Math.max(1, siblings.length);
        const radial = modTf.radius * (0.28 + 0.44 * Math.cbrt((fi + 1) / (count + 1)));
        return {
            position: spherePoint(modTf.position, radial, fi, count),
            radius: Math.max(0.26, Math.min(modTf.radius * 0.34, 0.22 + locRoot(item) * 0.075))
        };
    }

    /** Where the functions of `item`'s enclosing type cluster inside its file cell. */
    function typeCenter(item, fileTf) {
        const typeKey = item.enclosingType || '__top__';
        const angle = hashUnit(item.fileId + '|' + typeKey, 7) * Math.PI * 2;
        const distance = item.enclosingType ? fileTf.radius * 0.28 : 0;
        return {
            x: fileTf.position.x + Math.cos(angle) * distance,
            y: fileTf.position.y + (hashUnit(typeKey, 11) - 0.5) * distance,
            z: fileTf.position.z + Math.sin(angle) * distance
        };
    }

    function functionTransform(item, model, layout, idx) {
        const lay = layout || {};
        const saved = savedTransform(lay.functionPositions, item.id, Math.max(0.11, Math.min(0.45, 0.1 + locRoot(item) * 0.032)));
        if (saved) return saved;
        const index = idx || indexModel(model);
        const file = index.filesById.get(item.fileId);
        const fileTf = file ? resolveNodeTransform(file, 'file', model, layout, index) : { position: { x: 0, y: 0, z: 0 }, radius: 0.6 };
        const fileFns = index.functionsByFile.get(item.fileId) || [item];
        // Group closely by enclosingType inside the file cell.
        const center = typeCenter(item, fileTf);
        const fni = positionAmong(fileFns, item.id);
        const fnCount = Math.max(1, fileFns.length);
        return {
            position: spherePoint(center, fileTf.radius * 0.42, fni, fnCount),
            radius: Math.max(0.1, Math.min(fileTf.radius * 0.34, 0.09 + locRoot(item) * 0.028))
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
        if (kind === 'module') return moduleTransform(item, model, layout || {});
        if (kind === 'file') return fileTransform(item, model, layout, idx);
        return functionTransform(item, model, layout, idx);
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

    function lodSettings(options) {
        const opts = options || {};
        return {
            maxFileCells: opts.maxFileCells || 1400,
            maxFunctionCells: opts.maxFunctionCells || 2600,
            maxFileVessels: opts.maxFileVessels || 420,
            activeModuleIds: opts.activeModuleIds || null
        };
    }

    /** Modules in the order they get detail: selected, then excited, then nearest for their size. */
    function rankModules(model, layout, idx, view) {
        const cam = view.camera;
        return (model.modules || []).map(function (mod) {
            const tf = resolveNodeTransform(mod, 'module', model, layout, idx);
            const dx = cam.x - tf.position.x;
            const dy = cam.y - tf.position.y;
            const dz = cam.z - tf.position.z;
            const dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
            const ratio = dist / Math.max(tf.radius, 1);
            const isSelected = Boolean(view.selectedModuleId && mod.id === view.selectedModuleId);
            const isExcited = Boolean(view.activeModuleIds && view.activeModuleIds.has(mod.id));
            return { mod: mod, tf: tf, dist: dist, ratio: ratio, isSelected: isSelected, isExcited: isExcited };
        }).sort(function (a, b) {
            if (a.isSelected !== b.isSelected) return a.isSelected ? -1 : 1;
            if (a.isExcited !== b.isExcited) return a.isExcited ? -1 : 1;
            return a.ratio - b.ratio;
        });
    }

    /** @returns {'overview'|'cells'|'functions'} */
    function wantedLevel(entry) {
        if (entry.isSelected || entry.ratio < 3.6 || entry.dist < entry.tf.radius * 2.8 + 7.5) return 'functions';
        if (entry.isExcited || entry.ratio < 6.4 || entry.dist < entry.tf.radius * 4.8 + 13) return 'cells';
        return 'overview';
    }

    /**
     * Show a module's files and functions as far as the budgets allow.
     * @returns {'overview'|'cells'|'functions'} the level the module actually reached
     */
    function showFunctionDetail(lod, entry) {
        const files = lod.idx.filesByModule.get(entry.mod.id) || [];
        const fns = lod.idx.functionsByModule.get(entry.mod.id) || [];
        if (!(entry.isSelected || lod.fileBudget > 0)) return 'overview';
        const takeFiles = entry.isSelected ? files : files.slice(0, Math.max(0, lod.fileBudget));
        takeFiles.forEach(function (f) { lod.showFileIds.add(f.id); });
        lod.fileBudget = Math.max(0, lod.fileBudget - takeFiles.length);
        if (!(entry.isSelected || lod.fnBudget > 0)) return 'cells';
        const takeFns = entry.isSelected ? fns.slice(0, Math.max(fns.length, lod.maxFunctionCells)) : fns.slice(0, Math.max(0, lod.fnBudget));
        takeFns.forEach(function (fn) { lod.showFunctionIds.add(fn.id); });
        lod.fnBudget = Math.max(0, lod.fnBudget - takeFns.length);
        return 'functions';
    }

    /** @returns {'overview'|'cells'} */
    function showCellDetail(lod, entry) {
        const files = lod.idx.filesByModule.get(entry.mod.id) || [];
        if (!(lod.fileBudget > 0 && files.length)) return 'overview';
        const take = files.slice(0, Math.max(0, lod.fileBudget));
        take.forEach(function (f) { lod.showFileIds.add(f.id); });
        lod.fileBudget = Math.max(0, lod.fileBudget - take.length);
        return 'cells';
    }

    function showFileVessels(lod, moduleId) {
        const deps = lod.idx.fileDepsByModule.get(moduleId) || [];
        for (let i = 0; i < deps.length && lod.depBudget > 0; i++) {
            const d = deps[i];
            if (!lod.showFileDepIds.has(d.id)) {
                lod.showFileDepIds.add(d.id);
                lod.depBudget -= 1;
            }
        }
    }

    function detailModule(lod, entry) {
        let level = wantedLevel(entry);
        if (level === 'functions') level = showFunctionDetail(lod, entry);
        else if (level === 'cells') level = showCellDetail(lod, entry);
        // Expand file-level vessels for selected organ or very close organs.
        if (level === 'functions' && lod.depBudget > 0) showFileVessels(lod, entry.mod.id);
        return level;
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
        const settings = lodSettings(options);

        /** @type {Record<string, 'overview'|'cells'|'functions'>} */
        const byModule = {};
        /** @type {Set<string>} */ const showFileIds = new Set();
        /** @type {Set<string>} */ const showFunctionIds = new Set();
        /** @type {Set<string>} */ const showFileDepIds = new Set();
        const detailCounts = { overview: 0, cells: 0, functions: 0 };
        const result = {
            byModule: byModule,
            showFileIds: showFileIds,
            showFunctionIds: showFunctionIds,
            showFileDepIds: showFileDepIds,
            detailCounts: detailCounts
        };

        if (!model || !(model.modules || []).length) return result;

        const lod = {
            idx: indexModel(model),
            showFileIds: showFileIds,
            showFunctionIds: showFunctionIds,
            showFileDepIds: showFileDepIds,
            fileBudget: settings.maxFileCells,
            fnBudget: settings.maxFunctionCells,
            depBudget: settings.maxFileVessels,
            maxFunctionCells: settings.maxFunctionCells
        };
        const view = {
            camera: cameraPos || { x: 0, y: 0, z: 60 },
            selectedModuleId: selectedModuleId,
            activeModuleIds: settings.activeModuleIds
        };

        rankModules(model, layout, lod.idx, view).forEach(function (entry) {
            const level = detailModule(lod, entry);
            byModule[entry.mod.id] = level;
            detailCounts[level] += 1;
        });

        return result;
    }

    Object.assign(O, {
        resolveNodeTransform: resolveNodeTransform,
        resolveTargetPoint: resolveTargetPoint,
        computeBounds: computeBounds,
        computeLOD: computeLOD
    });
})(window['MVOrganism']);
