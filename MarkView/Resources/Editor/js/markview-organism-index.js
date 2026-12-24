// Code Organism: lookup maps over an OrganismModel, its protocol channels and a revision diff, and drill-down breadcrumbs.
(function (O) {
    'use strict';

    /**
     * @param {Map<string, any[]>} map
     * @param {any} key
     * @param {any} value
     */
    function appendTo(map, key, value) {
        let list = map.get(key);
        if (!list) { list = []; map.set(key, list); }
        list.push(value);
    }

    function emptyModelIndex() {
        return {
            /** @type {Map<string, any>} */ modulesById: new Map(),
            /** @type {Map<string, any>} */ filesById: new Map(),
            /** @type {Map<string, any>} */ functionsById: new Map(),
            /** @type {Map<string, any[]>} */ filesByModule: new Map(),
            /** @type {Map<string, any[]>} */ functionsByFile: new Map(),
            /** @type {Map<string, any[]>} */ functionsByModule: new Map(),
            /** @type {Map<string, any>} */ vesselsById: new Map(),
            /** @type {Map<string, any>} */ fileDepsById: new Map(),
            /** @type {Map<string, any[]>} */ vesselsByModule: new Map(),
            /** @type {Map<string, any[]>} */ fileDepsByModule: new Map(),
            /** @type {Map<string, any>} */ entryPointsById: new Map()
        };
    }

    function indexModule(index, mod) {
        index.modulesById.set(mod.id, mod);
        index.filesByModule.set(mod.id, []);
        index.functionsByModule.set(mod.id, []);
        index.vesselsByModule.set(mod.id, []);
        index.fileDepsByModule.set(mod.id, []);
        (mod.entryPoints || []).forEach(function (ep) {
            index.entryPointsById.set(ep.id, Object.assign({ moduleId: mod.id }, ep));
        });
    }

    function indexFile(index, file) {
        index.filesById.set(file.id, file);
        index.functionsByFile.set(file.id, []);
        appendTo(index.filesByModule, file.moduleId, file);
    }

    function indexFunction(index, fn) {
        index.functionsById.set(fn.id, fn);
        appendTo(index.functionsByFile, fn.fileId, fn);
        appendTo(index.functionsByModule, fn.moduleId, fn);
    }

    /**
     * Index a module-to-module link under its ID and under each module it touches.
     * @param {any} link
     * @param {Map<string, any>} byId
     * @param {Map<string, any[]>} byModule
     */
    function indexLink(link, byId, byModule) {
        byId.set(link.id, link);
        const sourceList = byModule.get(link.sourceModuleId);
        if (sourceList) sourceList.push(link);
        if (link.targetModuleId !== link.sourceModuleId) {
            const targetList = byModule.get(link.targetModuleId);
            if (targetList) targetList.push(link);
        }
    }

    /**
     * Build fast lookup maps for an OrganismModel.
     * @param {any} model
     */
    function indexModel(model) {
        const index = emptyModelIndex();
        if (!model) return index;
        (model.modules || []).forEach(function (mod) { indexModule(index, mod); });
        (model.files || []).forEach(function (file) { indexFile(index, file); });
        (model.functions || []).forEach(function (fn) { indexFunction(index, fn); });
        (model.moduleVessels || []).forEach(function (vessel) { indexLink(vessel, index.vesselsById, index.vesselsByModule); });
        (model.fileDependencies || []).forEach(function (dep) { indexLink(dep, index.fileDepsById, index.fileDepsByModule); });
        return index;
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

    function emptyDiffIndex() {
        return {
            /** @type {Map<string, any>} */ byModuleId: new Map(),
            /** @type {Map<string, any>} */ byFileId: new Map(),
            /** @type {Map<string, any>} */ byFilePath: new Map(),
            /** @type {Map<string, any[]>} */ filesByModuleId: new Map(),
            /** @type {Map<string, any>} */ byFunctionId: new Map(),
            /** @type {Map<string, any[]>} */ functionsByFilePath: new Map(),
            /** @type {Map<string, any>} */ byVesselId: new Map(),
            /** @type {Map<string, any>} */ byExchangeId: new Map(),
            /** @type {any[]} */ addedModules: [],
            /** @type {any[]} */ modifiedModules: [],
            /** @type {any[]} */ removedModules: [],
            /** @type {any[]} */ changedChannels: [],
            /** @type {any[]} */ changedExchanges: []
        };
    }

    function indexDiffModule(index, m) {
        if (!m || !m.moduleId) return;
        index.byModuleId.set(m.moduleId, m);
        if (m.status === 'added') index.addedModules.push(m);
        else if (m.status === 'modified') index.modifiedModules.push(m);
        else if (m.status === 'removed') index.removedModules.push(m);
    }

    function indexDiffFile(index, f) {
        if (!f) return;
        if (f.fileId) index.byFileId.set(f.fileId, f);
        if (f.filePath) index.byFilePath.set(f.filePath, f);
        if (f.moduleId) appendTo(index.filesByModuleId, f.moduleId, f);
        if (f.filePath) index.functionsByFilePath.set(f.filePath, f.functions || []);
        (f.functions || []).forEach(function (fn) {
            if (fn && fn.functionId) index.byFunctionId.set(fn.functionId, fn);
        });
    }

    function indexDiffCrossings(index, diff) {
        (diff.channels || []).forEach(function (c) {
            if (c && c.vesselId) index.byVesselId.set(c.vesselId, c);
        });
        (diff.externalExchanges || []).forEach(function (e) {
            if (e && e.exchangeId) index.byExchangeId.set(e.exchangeId, e);
        });
        index.changedChannels = diff.channels || [];
        index.changedExchanges = diff.externalExchanges || [];
    }

    /**
     * Index an `OrganismRevisionDiff` payload for O(1) lookup at module, file, function, channel, and external I/O levels (DEC-020, DEC-021).
     * @param {any} diff
     */
    function indexRevisionDiff(diff) {
        const index = emptyDiffIndex();
        if (!diff) return index;
        (diff.modules || []).forEach(function (m) { indexDiffModule(index, m); });
        (diff.files || []).forEach(function (f) { indexDiffFile(index, f); });
        indexDiffCrossings(index, diff);
        return index;
    }

    /**
     * The module, file and function a drill-down points at, filling in the parents of the deepest one.
     * @param {any} drill
     * @param {any} idx
     */
    function drillTargets(drill, idx) {
        let mod = drill.moduleId ? idx.modulesById.get(drill.moduleId) : null;
        let file = drill.fileId ? idx.filesById.get(drill.fileId) : null;
        const fn = drill.functionId ? idx.functionsById.get(drill.functionId) : null;
        if (fn && !file) file = idx.filesById.get(fn.fileId) || null;
        if (file && !mod) mod = idx.modulesById.get(file.moduleId) || null;
        return { mod: mod, file: file, fn: fn };
    }

    /**
     * @param {any[]} crumbs
     * @param {string} level
     * @param {{ mod: any, file: any, fn: any }} targets
     */
    function appendDrillCrumbs(crumbs, level, targets) {
        const mod = targets.mod;
        const file = targets.file;
        const fn = targets.fn;
        if (mod) {
            crumbs.push({ level: 'module', id: mod.id, label: mod.name, icon: '📦', sub: 'Module' });
        }
        if ((level === 'file' || level === 'function') && file) {
            crumbs.push({ level: 'file', id: file.id, label: file.name, icon: '📄', sub: 'File' });
        }
        if (level === 'function' && fn) {
            crumbs.push({ level: 'function', id: fn.id, label: fn.qualifiedName || fn.name, icon: 'ƒ', sub: 'Function' });
        }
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
        appendDrillCrumbs(crumbs, drill.level, drillTargets(drill, idx));
        return crumbs;
    }

    Object.assign(O, {
        indexModel: indexModel,
        anatomyChannelMap: anatomyChannelMap,
        resolveVesselChannel: resolveVesselChannel,
        indexRevisionDiff: indexRevisionDiff,
        buildDrillBreadcrumbs: buildDrillBreadcrumbs
    });
})(window['MVOrganism']);
