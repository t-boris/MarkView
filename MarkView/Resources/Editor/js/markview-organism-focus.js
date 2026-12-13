/*
 * Code Organism: what is shown and where.
 *
 * Pure functions added to `window.MVOrganism` (no DOM, no Three.js):
 *  - focus sets: a set of modules, files and functions that stay visible while everything else is hidden;
 *  - the Active set, search results and one organ expressed as focus sets;
 *  - signal propagation: what an element reaches, step by step, over the chosen kinds of links;
 *  - arrangements: the same modules placed by organ, by system or by one kind of link.
 */
(function () {
    'use strict';

    /** @type {any} */
    const O = window['MVOrganism'];
    if (!O) return;

    // ------------------------------------------------------------------ Focus sets

    /**
     * A focus set. A module in `fullModuleIds` shows all its files; any other module in `moduleIds` shows only the
     * files in `fileIds`. A file in `fullFileIds` shows all its functions; any other shows only `functionIds`.
     * `vesselIds`, when set, limits the visible links between the modules of the set.
     */
    function emptyFocus() {
        return {
            moduleIds: new Set(),
            fullModuleIds: new Set(),
            fileIds: new Set(),
            fullFileIds: new Set(),
            functionIds: new Set(),
            exchangeIds: new Set(),
            busIds: new Set(),
            /** @type {Set<string>|null} */ vesselIds: null,
            /** `busId|moduleId` of the bus spokes to show; null shows every spoke of a visible bus. */
            /** @type {Set<string>|null} */ busSpokes: null
        };
    }

    /** @param {any} focus */
    function focusIsEmpty(focus) {
        return !focus || (focus.moduleIds.size === 0 && focus.exchangeIds.size === 0 && focus.busIds.size === 0);
    }

    /**
     * Add one element to a focus set, with the shells that hold it.
     * @param {any} focus
     * @param {any} idx result of `indexModel`
     * @param {string} kind 'module' | 'file' | 'function' | 'externalExchange' | 'messageBus'
     * @param {string} id
     */
    function addToFocus(focus, idx, kind, id) {
        if (!focus || !id) return focus;
        if (kind === 'module') {
            if (idx && !idx.modulesById.has(id)) return focus;
            focus.moduleIds.add(id);
            focus.fullModuleIds.add(id);
        } else if (kind === 'file') {
            const file = idx && idx.filesById.get(id);
            if (!file) return focus;
            focus.moduleIds.add(file.moduleId);
            focus.fileIds.add(id);
            focus.fullFileIds.add(id);
        } else if (kind === 'function') {
            const fn = idx && idx.functionsById && idx.functionsById.get(id);
            if (!fn) return focus;
            focus.moduleIds.add(fn.moduleId);
            focus.fileIds.add(fn.fileId);
            focus.functionIds.add(id);
        } else if (kind === 'externalExchange') {
            focus.exchangeIds.add(id);
        } else if (kind === 'messageBus') {
            focus.busIds.add(id);
        }
        return focus;
    }

    /** @param {any} focus @param {any} file */
    function focusAllowsFile(focus, file) {
        if (!focus) return true;
        if (!focus.moduleIds.has(file.moduleId)) return false;
        return focus.fullModuleIds.has(file.moduleId) || focus.fileIds.has(file.id);
    }

    /** @param {any} focus @param {any} fn */
    function focusAllowsFunction(focus, fn) {
        if (!focus) return true;
        if (!focus.moduleIds.has(fn.moduleId)) return false;
        return focus.fullModuleIds.has(fn.moduleId) || focus.fullFileIds.has(fn.fileId) || focus.functionIds.has(fn.id);
    }

    /**
     * Narrow a layer visibility to a focus set: what is outside the set is hidden, not dimmed.
     * A link stays when both its modules stay; an outside peer or a bus stays when the set names it.
     * @param {any} model
     * @param {any} layerVis result of `evaluateLayerVisibility`
     * @param {any} focus
     */
    function evaluateFocusVisibility(model, layerVis, focus) {
        if (!focus || !model) return layerVis;
        const modules = model.modules || [];
        const vessels = model.moduleVessels || [];
        const anatomy = model.anatomy || {};
        const exchanges = anatomy.externalExchanges || [];
        /** @type {Record<string, number>} */ const moduleEmphasis = {};
        /** @type {Record<string, boolean>} */ const moduleActive = {};
        /** @type {Record<string, number>} */ const vesselEmphasis = {};
        /** @type {Record<string, boolean>} */ const vesselActive = {};
        /** @type {Record<string, boolean>} */ const vesselDangling = {};
        /** @type {Record<string, number>} */ const exchangeEmphasis = {};
        /** @type {Record<string, boolean>} */ const exchangeActive = {};

        modules.forEach(function (m) {
            const on = Boolean(layerVis.moduleActive[m.id]) && focus.moduleIds.has(m.id);
            moduleActive[m.id] = on;
            moduleEmphasis[m.id] = on ? 1.0 : 0.0;
        });
        vessels.forEach(function (v) {
            const on = Boolean(moduleActive[v.sourceModuleId] && moduleActive[v.targetModuleId]) &&
                (!focus.vesselIds || focus.vesselIds.has(v.id));
            vesselActive[v.id] = on;
            vesselDangling[v.id] = false;
            vesselEmphasis[v.id] = on ? 1.0 : 0.0;
        });
        exchanges.forEach(function (ex) {
            const on = focus.exchangeIds.has(ex.id);
            exchangeActive[ex.id] = on;
            exchangeEmphasis[ex.id] = on ? 1.0 : 0.0;
        });
        return {
            activeLayer: layerVis.activeLayer + '|focus',
            enabledLayers: layerVis.enabledLayers,
            isFiltered: true,
            layerFiltered: true,
            showSecurityOverlay: Boolean(layerVis.showSecurityOverlay),
            moduleEmphasis: moduleEmphasis,
            moduleActive: moduleActive,
            vesselEmphasis: vesselEmphasis,
            vesselActive: vesselActive,
            vesselDangling: vesselDangling,
            exchangeEmphasis: exchangeEmphasis,
            exchangeActive: exchangeActive,
            exchangeStreamActive: exchangeActive,
            spineEmphasis: 0.0,
            dermisEmphasis: 0.0,
            focus: focus
        };
    }

    // ------------------------------------------------------------------ Active set

    /** @param {string} kind @param {string} id */
    function activeKey(kind, id) {
        return kind + '\u0001' + id;
    }

    /**
     * The focus set of the elements a person marked Active.
     * @param {any} model
     * @param {any} idx
     * @param {Array<{ kind: string, id: string }>} entries
     */
    function focusFromEntries(model, idx, entries) {
        const focus = emptyFocus();
        (entries || []).forEach(function (entry) {
            addToFocus(focus, idx, entry.kind, entry.id);
        });
        return focus;
    }

    /**
     * The elements directly linked to one element, of the same kind where the model knows it:
     * modules for a module, files for a file, the publishing and subscribing code for a bus.
     * @param {any} model
     * @param {any} idx
     * @param {{ kind: string, id: string }} entry
     * @returns {Array<{ kind: string, id: string }>}
     */
    function linkedEntries(model, idx, entry) {
        /** @type {Map<string, { kind: string, id: string }>} */
        const found = new Map();
        /** @param {string} kind @param {string} id */
        function add(kind, id) {
            if (!id || (kind === entry.kind && id === entry.id)) return;
            found.set(activeKey(kind, id), { kind: kind, id: id });
        }
        if (!model || !entry) return [];
        const anatomy = model.anatomy || {};
        const buses = anatomy.messageBuses || [];
        const exchanges = anatomy.externalExchanges || [];

        if (entry.kind === 'module') {
            (model.moduleVessels || []).forEach(function (/** @type {any} */ v) {
                if (v.sourceModuleId === entry.id) add('module', v.targetModuleId);
                else if (v.targetModuleId === entry.id) add('module', v.sourceModuleId);
            });
            buses.forEach(function (/** @type {any} */ bus) {
                let touches = false;
                (bus.deliveries || []).forEach(function (/** @type {any} */ d) {
                    if (d.sourceModuleId === entry.id) { add('module', d.targetModuleId); touches = true; }
                    else if (d.targetModuleId === entry.id) { add('module', d.sourceModuleId); touches = true; }
                });
                if (touches || (bus.moduleIds || []).indexOf(entry.id) >= 0) add('messageBus', bus.id);
            });
            exchanges.forEach(function (/** @type {any} */ ex) {
                if ((ex.connectedModuleIds || []).indexOf(entry.id) >= 0) add('externalExchange', ex.id);
            });
        } else if (entry.kind === 'file') {
            (model.fileDependencies || []).forEach(function (/** @type {any} */ dep) {
                if (dep.sourceFileId === entry.id) add('file', dep.targetFileId);
                else if (dep.targetFileId === entry.id) add('file', dep.sourceFileId);
            });
            buses.forEach(function (/** @type {any} */ bus) {
                (bus.deliveries || []).forEach(function (/** @type {any} */ d) {
                    if (d.sourceFileId === entry.id) add(d.targetFunctionId ? 'function' : 'file', d.targetFunctionId || d.targetFileId);
                    else if (d.targetFileId === entry.id) add(d.sourceFunctionId ? 'function' : 'file', d.sourceFunctionId || d.sourceFileId);
                });
            });
        } else if (entry.kind === 'function') {
            const fn = idx && idx.functionsById && idx.functionsById.get(entry.id);
            let viaBus = false;
            buses.forEach(function (/** @type {any} */ bus) {
                (bus.deliveries || []).forEach(function (/** @type {any} */ d) {
                    if (d.sourceFunctionId === entry.id) { add(d.targetFunctionId ? 'function' : 'file', d.targetFunctionId || d.targetFileId); viaBus = true; }
                    else if (d.targetFunctionId === entry.id) { add(d.sourceFunctionId ? 'function' : 'file', d.sourceFunctionId || d.sourceFileId); viaBus = true; }
                });
            });
            // The model has no call graph between functions: without a bus link, a function's links are its file's.
            if (!viaBus && fn) {
                (model.fileDependencies || []).forEach(function (/** @type {any} */ dep) {
                    if (dep.sourceFileId === fn.fileId) add('file', dep.targetFileId);
                    else if (dep.targetFileId === fn.fileId) add('file', dep.sourceFileId);
                });
            }
        } else if (entry.kind === 'externalExchange') {
            const ex = exchanges.find(function (/** @type {any} */ e) { return e.id === entry.id; });
            ((ex && ex.connectedModuleIds) || []).forEach(function (/** @type {string} */ id) { add('module', id); });
        } else if (entry.kind === 'messageBus') {
            const bus = buses.find(function (/** @type {any} */ b) { return b.id === entry.id; });
            ((bus && bus.moduleIds) || []).forEach(function (/** @type {string} */ id) { add('module', id); });
        }
        return Array.from(found.values());
    }

    // ------------------------------------------------------------------ Search

    /**
     * Everything a query matches, as a focus set: names of modules, files, functions, outside peers, buses and
     * subjects, plus the files whose text contains the query (`contentHits`, found by the app).
     * A matching module stays whole; a matching file or function stays with the shells that hold it.
     * @param {any} model
     * @param {any} idx
     * @param {string} query
     * @param {Array<{ fileId?: string, filePath?: string, line?: number, count?: number }>=} contentHits
     */
    function searchFocus(model, idx, query, contentHits) {
        const q = String(query || '').trim().toLowerCase();
        const focus = emptyFocus();
        const counts = { modules: 0, files: 0, functions: 0, contentFiles: 0, subjects: 0, peers: 0 };
        /** @type {Map<string, { line: number, count: number }>} */
        const contentByFile = new Map();
        if (!model || !q) return { focus: focus, counts: counts, contentByFile: contentByFile, total: 0 };

        /** @param {any} text */
        function has(text) {
            return String(text || '').toLowerCase().indexOf(q) >= 0;
        }
        const anatomy = model.anatomy || {};
        const organs = anatomy.organs || {};

        (model.modules || []).forEach(function (/** @type {any} */ mod) {
            const organ = organs[mod.id];
            if (has(mod.name) || has(mod.modulePath) || has(organ && organ.organRole)) {
                addToFocus(focus, idx, 'module', mod.id);
                counts.modules += 1;
            }
        });
        (model.files || []).forEach(function (/** @type {any} */ file) {
            if (has(file.name) || has(file.filePath)) {
                addToFocus(focus, idx, 'file', file.id);
                counts.files += 1;
            }
        });
        (model.functions || []).forEach(function (/** @type {any} */ fn) {
            if (has(fn.name) || has(fn.qualifiedName) || has(fn.enclosingType)) {
                addToFocus(focus, idx, 'function', fn.id);
                counts.functions += 1;
            }
        });
        (anatomy.externalExchanges || []).forEach(function (/** @type {any} */ ex) {
            if (has(ex.peerName) || has(ex.dataFormat)) {
                focus.exchangeIds.add(ex.id);
                (ex.connectedModuleIds || []).forEach(function (/** @type {string} */ id) { focus.moduleIds.add(id); });
                counts.peers += 1;
            }
        });
        (anatomy.messageBuses || []).forEach(function (/** @type {any} */ bus) {
            let busMatches = has(bus.displayName) || has(bus.technology);
            (bus.subjects || []).forEach(function (/** @type {any} */ subject) {
                if (!has(subject.subject) && !has(subject.symbol)) return;
                busMatches = true;
                counts.subjects += 1;
                (subject.publishers || []).concat(subject.subscribers || []).forEach(function (/** @type {any} */ ep) {
                    if (ep.functionId) addToFocus(focus, idx, 'function', ep.functionId);
                    else addToFocus(focus, idx, 'file', ep.fileId);
                });
            });
            if (busMatches) focus.busIds.add(bus.id);
        });

        const filesByPath = new Map();
        (model.files || []).forEach(function (/** @type {any} */ file) { filesByPath.set(file.filePath, file); });
        (contentHits || []).forEach(function (hit) {
            const file = (hit.fileId && idx && idx.filesById.get(hit.fileId)) || filesByPath.get(hit.filePath || '');
            if (!file) return;
            if (!focus.fileIds.has(file.id)) counts.contentFiles += 1;
            addToFocus(focus, idx, 'file', file.id);
            contentByFile.set(file.id, { line: Number(hit.line) || 1, count: Number(hit.count) || 1 });
        });

        const total = counts.modules + counts.files + counts.functions + counts.contentFiles + counts.subjects + counts.peers;
        return { focus: focus, counts: counts, contentByFile: contentByFile, total: total };
    }

    // ------------------------------------------------------------------ Signal propagation

    /** The kinds of links a signal can travel. */
    const SIGNAL_KINDS = [
        { id: 'calls', label: 'Calls', protocol: 'inProcess', title: 'Direct calls inside one process' },
        { id: 'events', label: 'Events', protocol: 'messageBus', title: 'Messages published to a bus and delivered to subscribers' },
        { id: 'grpc', label: 'gRPC', protocol: 'grpc', title: 'gRPC calls between services' },
        { id: 'http', label: 'HTTP', protocol: 'httpRpc', title: 'HTTP and REST requests' },
        { id: 'bridge', label: 'Bridge', protocol: 'bridge', title: 'Calls across a runtime bridge' },
        { id: 'ipc', label: 'IPC', protocol: 'ipcQueue', title: 'Pipes, sockets and other process-to-process channels' },
        { id: 'storage', label: 'Storage', protocol: 'storage', title: 'Reads and writes of a database or files' },
        { id: 'imports', label: 'Imports', protocol: 'staticImport', title: 'Compile-time imports and type references' }
    ];

    /** @param {string} protocol @param {boolean} isStaticImport */
    function signalKindOfProtocol(protocol, isStaticImport) {
        if (isStaticImport) return 'imports';
        switch (protocol) {
            case 'grpc': return 'grpc';
            case 'httpRpc': return 'http';
            case 'bridge': return 'bridge';
            case 'ipcQueue': return 'ipc';
            case 'messageBus': return 'events';
            case 'storage': return 'storage';
            default: return 'calls';
        }
    }

    /**
     * Every directed link of the model as one list. A link is as precise as the model knows it: file to file where
     * there is evidence, function to function for bus deliveries, module to module otherwise.
     * @param {any} model
     */
    function buildSignalGraph(model) {
        /** @type {any[]} */ const edges = [];
        if (!model) return { edges: edges, kindCounts: {} };
        const channelMap = O.anatomyChannelMap(model);
        /** @type {Map<string, any>} */ const vesselByPair = new Map();
        /** @type {Map<string, string>} */ const kindByVessel = new Map();
        (model.moduleVessels || []).forEach(function (/** @type {any} */ v) {
            vesselByPair.set(v.sourceModuleId + '>' + v.targetModuleId, v);
            const info = O.classifyChannelInfo(v, O.resolveVesselChannel(v, model, channelMap), true);
            kindByVessel.set(v.id, signalKindOfProtocol(info.protocol, info.isStaticImport));
        });

        /** @type {Set<string>} */ const vesselsWithFileEdges = new Set();
        (model.fileDependencies || []).forEach(function (/** @type {any} */ dep) {
            const vessel = vesselByPair.get(dep.sourceModuleId + '>' + dep.targetModuleId);
            const evidence = dep.evidence || [];
            const onlyImports = evidence.length > 0 && evidence.every(function (/** @type {any} */ ev) {
                return O.isPureImportSnippet(String(ev.snippet || ''));
            });
            let kind = vessel ? (kindByVessel.get(vessel.id) || 'calls') : 'calls';
            // Bus traffic is carried by deliveries; a file dependency between the same modules is code they share.
            if (onlyImports || kind === 'events') kind = onlyImports ? 'imports' : 'calls';
            if (vessel) vesselsWithFileEdges.add(vessel.id);
            edges.push({
                id: dep.id,
                kind: kind,
                sourceModuleId: dep.sourceModuleId,
                targetModuleId: dep.targetModuleId,
                sourceFileId: dep.sourceFileId,
                targetFileId: dep.targetFileId,
                vesselId: vessel ? vessel.id : null,
                line: (evidence[0] && Number(evidence[0].line)) || 1
            });
        });
        (model.moduleVessels || []).forEach(function (/** @type {any} */ v) {
            if (vesselsWithFileEdges.has(v.id)) return;
            const kind = kindByVessel.get(v.id) || 'calls';
            if (kind === 'events') return;
            edges.push({ id: v.id, kind: kind, sourceModuleId: v.sourceModuleId, targetModuleId: v.targetModuleId, vesselId: v.id });
        });
        ((model.anatomy && model.anatomy.messageBuses) || []).forEach(function (/** @type {any} */ bus) {
            (bus.deliveries || []).forEach(function (/** @type {any} */ d, /** @type {number} */ i) {
                edges.push({
                    id: bus.id + '#' + i,
                    kind: 'events',
                    sourceModuleId: d.sourceModuleId,
                    targetModuleId: d.targetModuleId,
                    sourceFileId: d.sourceFileId,
                    targetFileId: d.targetFileId,
                    sourceFunctionId: d.sourceFunctionId || null,
                    targetFunctionId: d.targetFunctionId || null,
                    busId: bus.id,
                    subjectId: d.subjectId,
                    subject: d.subject,
                    line: Number(d.sourceLine) || 1,
                    targetLine: Number(d.targetLine) || 1
                });
            });
        });
        /** @type {Record<string, number>} */ const kindCounts = {};
        edges.forEach(function (e) { kindCounts[e.kind] = (kindCounts[e.kind] || 0) + 1; });
        return { edges: edges, kindCounts: kindCounts };
    }

    /**
     * What an element reaches, step by step. Step 0 is the element itself; step n holds what step n-1 reaches over
     * the chosen kinds of links and was not reached before. `upstream` follows links backwards (who reaches it).
     * @param {any} graph result of `buildSignalGraph`
     * @param {any} idx
     * @param {{ kind: string, id: string }} origin
     * @param {{ kinds?: Set<string>|string[], direction?: 'downstream'|'upstream', maxSteps?: number }=} options
     */
    function propagateSignal(graph, idx, origin, options) {
        const opts = options || {};
        const kinds = opts.kinds instanceof Set ? opts.kinds : new Set(opts.kinds || SIGNAL_KINDS.map(function (k) { return k.id; }));
        const upstream = opts.direction === 'upstream';
        const maxSteps = Math.max(1, Number(opts.maxSteps) || 12);
        /** @type {any[]} */ const steps = [];
        if (!graph || !origin || !idx) return { steps: steps, origin: origin, direction: upstream ? 'upstream' : 'downstream' };

        // A reached place is a whole module, a whole file or one function.
        /** @type {Set<string>} */ const reachedModules = new Set();
        /** @type {Set<string>} */ const reachedFiles = new Set();
        /** @type {Set<string>} */ const reachedFunctions = new Set();
        /** @type {Set<string>} */ const wholeModules = new Set();
        /** @type {Set<string>} */ const wholeFiles = new Set();

        /** @type {Map<string, any[]>} */ const byModule = new Map();
        graph.edges.forEach(function (/** @type {any} */ e) {
            if (!kinds.has(e.kind)) return;
            const from = upstream ? e.targetModuleId : e.sourceModuleId;
            const list = byModule.get(from);
            if (list) list.push(e); else byModule.set(from, [e]);
        });

        /** @param {any} e */
        function ends(e) {
            return upstream
                ? { fromFile: e.targetFileId, fromFn: e.targetFunctionId, fromMod: e.targetModuleId, toFile: e.sourceFileId, toFn: e.sourceFunctionId, toMod: e.sourceModuleId }
                : { fromFile: e.sourceFileId, fromFn: e.sourceFunctionId, fromMod: e.sourceModuleId, toFile: e.targetFileId, toFn: e.targetFunctionId, toMod: e.targetModuleId };
        }

        const first = { moduleIds: [], fileIds: [], functionIds: [], edges: [] };
        /** @type {any} */ const start = first;
        if (origin.kind === 'module') {
            if (!idx.modulesById.has(origin.id)) return { steps: steps, origin: origin, direction: upstream ? 'upstream' : 'downstream' };
            reachedModules.add(origin.id);
            wholeModules.add(origin.id);
            start.moduleIds.push(origin.id);
        } else if (origin.kind === 'file') {
            const file = idx.filesById.get(origin.id);
            if (!file) return { steps: steps, origin: origin, direction: upstream ? 'upstream' : 'downstream' };
            reachedModules.add(file.moduleId);
            reachedFiles.add(file.id);
            wholeFiles.add(file.id);
            start.moduleIds.push(file.moduleId);
            start.fileIds.push(file.id);
        } else if (origin.kind === 'function') {
            const fn = idx.functionsById && idx.functionsById.get(origin.id);
            if (!fn) return { steps: steps, origin: origin, direction: upstream ? 'upstream' : 'downstream' };
            reachedModules.add(fn.moduleId);
            reachedFiles.add(fn.fileId);
            reachedFunctions.add(fn.id);
            start.moduleIds.push(fn.moduleId);
            start.fileIds.push(fn.fileId);
            start.functionIds.push(fn.id);
        } else {
            return { steps: steps, origin: origin, direction: upstream ? 'upstream' : 'downstream' };
        }
        steps.push(first);

        /** @type {Set<string>} */ const usedEdges = new Set();
        let frontierModules = start.moduleIds.slice();
        /** @type {Set<string>} */ let frontierFiles = new Set(start.fileIds);
        /** @type {Set<string>} */ let frontierFunctions = new Set(start.functionIds);
        /** @type {Set<string>} */ let frontierWholeModules = new Set(origin.kind === 'module' ? [origin.id] : []);

        for (let stepIndex = 1; stepIndex <= maxSteps; stepIndex++) {
            /** @type {any} */ const step = { moduleIds: [], fileIds: [], functionIds: [], edges: [] };
            /** @type {Set<string>} */ const nextModules = new Set();
            /** @type {Set<string>} */ const nextFiles = new Set();
            /** @type {Set<string>} */ const nextFunctions = new Set();
            /** @type {Set<string>} */ const nextWholeModules = new Set();

            frontierModules.forEach(function (/** @type {string} */ modId) {
                (byModule.get(modId) || []).forEach(function (e) {
                    if (usedEdges.has(e.id)) return;
                    const end = ends(e);
                    // The link leaves from here only when its own start was reached in the previous step.
                    let leaves;
                    if (frontierWholeModules.has(modId)) {
                        leaves = true;
                    } else if (end.fromFn && frontierFunctions.size && !frontierFiles.has(end.fromFile || '')) {
                        leaves = frontierFunctions.has(end.fromFn);
                    } else if (end.fromFile) {
                        leaves = frontierFiles.has(end.fromFile) &&
                            (!end.fromFn || !frontierFunctions.size || frontierFunctions.has(end.fromFn) || wholeFiles.has(end.fromFile));
                    } else {
                        leaves = false;
                    }
                    if (!leaves) return;

                    let isNew = false;
                    if (end.toFn) {
                        if (!reachedFunctions.has(end.toFn) && !wholeFiles.has(end.toFile) && !wholeModules.has(end.toMod)) {
                            reachedFunctions.add(end.toFn);
                            nextFunctions.add(end.toFn);
                            isNew = true;
                        }
                        if (!reachedFiles.has(end.toFile)) { reachedFiles.add(end.toFile); isNew = true; }
                        nextFiles.add(end.toFile);
                    } else if (end.toFile) {
                        if (!wholeFiles.has(end.toFile) && !wholeModules.has(end.toMod)) {
                            wholeFiles.add(end.toFile);
                            reachedFiles.add(end.toFile);
                            nextFiles.add(end.toFile);
                            isNew = true;
                        }
                    } else if (!wholeModules.has(end.toMod)) {
                        wholeModules.add(end.toMod);
                        nextWholeModules.add(end.toMod);
                        isNew = true;
                    }
                    if (!isNew) return;
                    usedEdges.add(e.id);
                    reachedModules.add(end.toMod);
                    nextModules.add(end.toMod);
                    step.edges.push(e);
                });
            });

            if (!step.edges.length) break;
            step.moduleIds = Array.from(nextModules);
            step.fileIds = Array.from(nextFiles);
            step.functionIds = Array.from(nextFunctions);
            step.wholeModuleIds = Array.from(nextWholeModules);
            steps.push(step);
            frontierModules = step.moduleIds;
            frontierFiles = nextFiles;
            frontierFunctions = nextFunctions;
            frontierWholeModules = nextWholeModules;
        }
        if (origin.kind === 'module') first.wholeModuleIds = [origin.id];
        return { steps: steps, origin: origin, direction: upstream ? 'upstream' : 'downstream' };
    }

    /**
     * What is visible at one step of a propagation: everything reached so far, with the newest step lit.
     * @param {any} propagation result of `propagateSignal`
     * @param {number} stepIndex
     * @param {any} idx
     */
    function signalFrame(propagation, stepIndex, idx) {
        const focus = emptyFocus();
        /** @type {Set<string>} */ const vesselIds = new Set();
        /** @type {Set<string>} */ const busSpokes = new Set();
        focus.vesselIds = vesselIds;
        focus.busSpokes = busSpokes;
        const steps = (propagation && propagation.steps) || [];
        const last = Math.max(0, Math.min(steps.length - 1, Number(stepIndex) || 0));
        /** @type {any[]} */ const edges = [];
        for (let i = 0; i <= last; i++) {
            const step = steps[i];
            if (!step) continue;
            (step.wholeModuleIds || []).forEach(function (/** @type {string} */ id) { addToFocus(focus, idx, 'module', id); });
            step.moduleIds.forEach(function (/** @type {string} */ id) { focus.moduleIds.add(id); });
            step.fileIds.forEach(function (/** @type {string} */ id) {
                focus.fileIds.add(id);
                const file = idx && idx.filesById.get(id);
                if (file) focus.moduleIds.add(file.moduleId);
            });
            step.functionIds.forEach(function (/** @type {string} */ id) { focus.functionIds.add(id); });
            step.edges.forEach(function (/** @type {any} */ e) {
                edges.push(e);
                if (e.vesselId) vesselIds.add(e.vesselId);
                if (e.busId) {
                    focus.busIds.add(e.busId);
                    busSpokes.add(e.busId + '|' + e.sourceModuleId);
                    busSpokes.add(e.busId + '|' + e.targetModuleId);
                }
            });
        }
        // A file reached as a whole shows its functions; one reached through a function shows that function.
        focus.fileIds.forEach(function (/** @type {string} */ id) {
            const fns = (idx && idx.functionsByFile.get(id)) || [];
            const named = fns.some(function (/** @type {any} */ fn) { return focus.functionIds.has(fn.id); });
            if (!named) focus.fullFileIds.add(id);
        });
        const current = steps[last] || { moduleIds: [], fileIds: [], functionIds: [], edges: [] };
        /** @type {Set<string>} */ const litVesselIds = new Set();
        /** @type {Set<string>} */ const litBusSpokes = new Set();
        current.edges.forEach(function (/** @type {any} */ e) {
            if (e.vesselId) litVesselIds.add(e.vesselId);
            if (e.busId) {
                litBusSpokes.add(e.busId + '|' + e.sourceModuleId);
                litBusSpokes.add(e.busId + '|' + e.targetModuleId);
            }
        });
        return {
            focus: focus,
            stepIndex: last,
            stepCount: steps.length,
            litModuleIds: new Set(current.moduleIds),
            litFileIds: new Set(current.fileIds),
            litFunctionIds: new Set(current.functionIds),
            litVesselIds: litVesselIds,
            litBusSpokes: litBusSpokes,
            litEdges: current.edges,
            edges: edges
        };
    }

    // ------------------------------------------------------------------ Arrangements

    const ARRANGE_MODES = [
        { id: 'organs', label: 'Organs', title: 'Modules of one component stay together, whatever system each belongs to' },
        { id: 'systems', label: 'Systems', title: 'One cluster per system: transport, logic, data, security and so on' },
        { id: 'static', label: 'Static links', title: 'Modules that import each other sit close; the rest moves to the outside' },
        { id: 'runtime', label: 'Runtime calls', title: 'Modules that call each other at run time (calls, gRPC, HTTP, IPC, storage) sit close' },
        { id: 'events', label: 'Events', title: 'Modules that exchange messages over a bus sit close; the rest moves to the outside' }
    ];

    const SYSTEM_ORDER = ['sensory', 'nervous', 'circulatory', 'digestive', 'muscular', 'respiratory', 'immune', 'connective', 'skeletal'];
    const GOLDEN_ANGLE = 2.399963229728653;

    /** @param {Array<{ x: number, y: number, z: number }>} points */
    function centroid(points) {
        if (!points.length) return { x: 0, y: 0, z: 0 };
        let x = 0, y = 0, z = 0;
        points.forEach(function (p) { x += p.x; y += p.y; z += p.z; });
        return { x: x / points.length, y: y / points.length, z: z / points.length };
    }

    /**
     * Push spheres apart until no two are closer than their radii plus `clearance`.
     * @param {Array<{ x: number, y: number, z: number }>} positions
     * @param {number[]} radii
     * @param {number} clearance
     */
    function separateSpheres(positions, radii, clearance) {
        const n = positions.length;
        for (let pass = 0; pass < 80; pass++) {
            let moved = false;
            for (let i = 0; i < n; i++) {
                for (let j = i + 1; j < n; j++) {
                    let dx = positions[j].x - positions[i].x;
                    let dy = positions[j].y - positions[i].y;
                    let dz = positions[j].z - positions[i].z;
                    let dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
                    const minDist = radii[i] + radii[j] + clearance;
                    if (dist >= minDist - 1e-6) continue;
                    if (dist < 1e-6) {
                        const a = (i * 7 + j * 13) * GOLDEN_ANGLE;
                        dx = Math.cos(a); dy = Math.sin(a * 0.7); dz = Math.sin(a);
                        dist = Math.sqrt(dx * dx + dy * dy + dz * dz) || 1;
                    }
                    const push = (minDist - dist) * 0.52 / dist;
                    positions[i].x -= dx * push; positions[i].y -= dy * push; positions[i].z -= dz * push;
                    positions[j].x += dx * push; positions[j].y += dy * push; positions[j].z += dz * push;
                    moved = true;
                }
            }
            if (!moved) break;
        }
    }

    /**
     * Pack spheres into one compact cluster around the origin, in the given order.
     * @param {number[]} radii
     * @param {number} clearance
     */
    function packCluster(radii, clearance) {
        const n = radii.length;
        let volume = 0;
        radii.forEach(function (r) { volume += Math.pow(r + clearance * 0.5, 3); });
        const spread = Math.cbrt(volume) * 1.25;
        /** @type {Array<{ x: number, y: number, z: number }>} */
        const positions = [];
        for (let i = 0; i < n; i++) {
            const u = (i + 0.5) / n;
            const radial = spread * Math.cbrt(u);
            const y = 1 - 2 * ((i * 0.618033988749895) % 1);
            const rXY = Math.sqrt(Math.max(0, 1 - y * y));
            const theta = i * GOLDEN_ANGLE;
            positions.push({ x: radial * rXY * Math.cos(theta), y: radial * y, z: radial * rXY * Math.sin(theta) * 0.75 });
        }
        separateSpheres(positions, radii, clearance);
        const mid = centroid(positions);
        let reach = 0;
        positions.forEach(function (p, i) {
            p.x -= mid.x; p.y -= mid.y; p.z -= mid.z;
            reach = Math.max(reach, Math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z) + radii[i]);
        });
        return { positions: positions, radius: reach };
    }

    /**
     * Module positions for one arrangement, keyed by module id.
     * @param {any} model
     * @param {any} layout
     * @param {string} mode
     * @returns {{ positions: Map<string, { x: number, y: number, z: number }>, regions: any[] }}
     */
    function arrangeModules(model, layout, mode) {
        const modules = (model.modules || []).slice();
        const organs = (model.anatomy && model.anatomy.organs) || {};
        /** @type {Map<string, number>} */ const radiusOf = new Map();
        /** @type {Map<string, { x: number, y: number, z: number }>} */ const original = new Map();
        modules.forEach(function (/** @type {any} */ m) {
            const tf = O.resolveNodeTransform(m, 'module', model, layout, null);
            radiusOf.set(m.id, tf.radius);
            original.set(m.id, tf.position);
        });
        /** @type {Map<string, { x: number, y: number, z: number }>} */ const positions = new Map();
        /** @type {any[]} */ const regions = [];
        const moduleClearance = 4.4;
        const clusterClearance = 14;

        /** @param {any} a @param {any} b */
        function byOrganThenSize(a, b) {
            const ga = (organs[a.id] && organs[a.id].groupId) || '';
            const gb = (organs[b.id] && organs[b.id].groupId) || '';
            if (ga !== gb) return ga < gb ? -1 : 1;
            return (b.loc || 0) - (a.loc || 0) || (a.id < b.id ? -1 : 1);
        }

        if (mode === 'systems') {
            /** @type {Array<{ system: string, modules: any[], packed: any }>} */ const clusters = [];
            SYSTEM_ORDER.forEach(function (system) {
                const members = modules.filter(function (/** @type {any} */ m) {
                    return ((organs[m.id] && organs[m.id].system) || 'nervous') === system;
                }).sort(byOrganThenSize);
                if (!members.length) return;
                const packed = packCluster(members.map(function (/** @type {any} */ m) { return radiusOf.get(m.id) || 1; }), moduleClearance);
                clusters.push({ system: system, modules: members, packed: packed });
            });
            // Clusters on a ring, wide enough for the largest neighbours.
            let circumference = 0;
            clusters.forEach(function (c) { circumference += c.packed.radius * 2 + clusterClearance; });
            const ring = clusters.length > 1 ? Math.max(circumference / (2 * Math.PI), 1) : 0;
            const centers = clusters.map(function (c, i) {
                const angle = Math.PI / 2 - (i / clusters.length) * Math.PI * 2;
                return { x: Math.cos(angle) * ring, y: Math.sin(angle) * ring, z: 0 };
            });
            separateSpheres(centers, clusters.map(function (c) { return c.packed.radius; }), clusterClearance);
            clusters.forEach(function (c, i) {
                c.modules.forEach(function (/** @type {any} */ m, /** @type {number} */ k) {
                    const p = c.packed.positions[k];
                    positions.set(m.id, { x: centers[i].x + p.x, y: centers[i].y + p.y, z: centers[i].z + p.z });
                });
                const pal = O.systemPalette(c.system, true);
                const palLight = O.systemPalette(c.system, false);
                regions.push({
                    id: 'system:' + c.system,
                    kind: 'system',
                    name: pal.label,
                    moduleIds: c.modules.map(function (/** @type {any} */ m) { return m.id; }),
                    center: centers[i],
                    radius: c.packed.radius,
                    colorDark: pal.membrane,
                    colorLight: palLight.membrane
                });
            });
            return { positions: positions, regions: regions };
        }

        // Link arrangements: modules joined by the chosen kind of link pull together.
        const wanted = mode === 'static' ? new Set(['imports'])
            : (mode === 'events' ? new Set(['events']) : new Set(['calls', 'grpc', 'http', 'bridge', 'ipc', 'storage']));
        /** @type {Map<string, number>} */ const weight = new Map();
        /** @type {Set<string>} */ const linked = new Set();
        buildSignalGraph(model).edges.forEach(function (/** @type {any} */ e) {
            if (!wanted.has(e.kind) || e.sourceModuleId === e.targetModuleId) return;
            if (!radiusOf.has(e.sourceModuleId) || !radiusOf.has(e.targetModuleId)) return;
            const key = e.sourceModuleId < e.targetModuleId ? e.sourceModuleId + '|' + e.targetModuleId : e.targetModuleId + '|' + e.sourceModuleId;
            weight.set(key, (weight.get(key) || 0) + 1);
            linked.add(e.sourceModuleId);
            linked.add(e.targetModuleId);
        });
        const inside = modules.filter(function (/** @type {any} */ m) { return linked.has(m.id); }).sort(byOrganThenSize);
        const outside = modules.filter(function (/** @type {any} */ m) { return !linked.has(m.id); }).sort(byOrganThenSize);

        const n = inside.length;
        const radii = inside.map(function (/** @type {any} */ m) { return radiusOf.get(m.id) || 1; });
        /** @type {Map<string, number>} */ const indexOf = new Map();
        inside.forEach(function (/** @type {any} */ m, /** @type {number} */ i) { indexOf.set(m.id, i); });
        // Start from where the modules are now, drawn towards the middle, so the result keeps the familiar sides.
        const startMid = centroid(inside.map(function (/** @type {any} */ m) { return original.get(m.id) || { x: 0, y: 0, z: 0 }; }));
        const pos = inside.map(function (/** @type {any} */ m, /** @type {number} */ i) {
            const p = original.get(m.id) || { x: 0, y: 0, z: 0 };
            const jitter = i * GOLDEN_ANGLE;
            return { x: (p.x - startMid.x) * 0.45 + Math.cos(jitter) * 0.2, y: (p.y - startMid.y) * 0.45 + Math.sin(jitter) * 0.2, z: (p.z - startMid.z) * 0.3 };
        });
        /** @type {Array<{ a: number, b: number, strength: number }>} */ const springs = [];
        weight.forEach(function (w, key) {
            const parts = key.split('|');
            const a = indexOf.get(parts[0]);
            const b = indexOf.get(parts[1]);
            if (a === undefined || b === undefined) return;
            springs.push({ a: a, b: b, strength: Math.min(1, 0.3 + Math.log2(1 + w) * 0.18) });
        });
        const iterations = 140;
        for (let iter = 0; iter < iterations; iter++) {
            const cooling = 1 - (iter / iterations) * 0.85;
            const force = pos.map(function () { return { x: 0, y: 0, z: 0 }; });
            for (let i = 0; i < n; i++) {
                for (let j = i + 1; j < n; j++) {
                    const dx = pos[j].x - pos[i].x, dy = pos[j].y - pos[i].y, dz = pos[j].z - pos[i].z;
                    const dist = Math.sqrt(dx * dx + dy * dy + dz * dz) || 1e-3;
                    const minDist = (radii[i] + radii[j] + moduleClearance) * 1.5;
                    if (dist >= minDist) continue;
                    const push = (minDist - dist) * 0.5 / dist;
                    force[i].x -= dx * push; force[i].y -= dy * push; force[i].z -= dz * push;
                    force[j].x += dx * push; force[j].y += dy * push; force[j].z += dz * push;
                }
            }
            springs.forEach(function (s) {
                const dx = pos[s.b].x - pos[s.a].x, dy = pos[s.b].y - pos[s.a].y, dz = pos[s.b].z - pos[s.a].z;
                const dist = Math.sqrt(dx * dx + dy * dy + dz * dz) || 1e-3;
                const ideal = radii[s.a] + radii[s.b] + moduleClearance * 1.6;
                if (dist <= ideal) return;
                const pull = ((dist - ideal) / dist) * 0.07 * s.strength;
                force[s.a].x += dx * pull; force[s.a].y += dy * pull; force[s.a].z += dz * pull;
                force[s.b].x -= dx * pull; force[s.b].y -= dy * pull; force[s.b].z -= dz * pull;
            });
            for (let i = 0; i < n; i++) {
                force[i].x -= pos[i].x * 0.012; force[i].y -= pos[i].y * 0.012; force[i].z -= pos[i].z * 0.03;
                const len = Math.sqrt(force[i].x * force[i].x + force[i].y * force[i].y + force[i].z * force[i].z);
                const limit = 6 * cooling;
                const scale = len > limit ? limit / len : 1;
                pos[i].x += force[i].x * scale; pos[i].y += force[i].y * scale; pos[i].z += force[i].z * scale;
            }
        }
        separateSpheres(pos, radii, moduleClearance);
        const mid = centroid(pos);
        let innerRadius = 0;
        pos.forEach(function (p, i) {
            p.x -= mid.x; p.y -= mid.y; p.z -= mid.z;
            innerRadius = Math.max(innerRadius, Math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z) + radii[i]);
            positions.set(inside[i].id, p);
        });
        const modeLabel = (ARRANGE_MODES.find(function (m) { return m.id === mode; }) || ARRANGE_MODES[0]).label;
        if (n) {
            regions.push({
                id: 'linked:' + mode, kind: 'linked', name: 'Linked by ' + modeLabel.toLowerCase(),
                moduleIds: inside.map(function (/** @type {any} */ m) { return m.id; }),
                center: { x: 0, y: 0, z: 0 }, radius: innerRadius, colorDark: '#e8f1fb', colorLight: '#1e293b'
            });
        }

        // The rest forms a flat ring around the linked modules, organ by organ.
        if (outside.length) {
            let circumference = 0;
            const outRadii = outside.map(function (/** @type {any} */ m) { return radiusOf.get(m.id) || 1; });
            let largest = 0;
            outRadii.forEach(function (r) { circumference += r * 2 + moduleClearance; largest = Math.max(largest, r); });
            const base = innerRadius + clusterClearance + largest;
            // As many rings as the modules need, so no ring is longer than its own circumference.
            let placed = 0;
            let ringIndex = 0;
            while (placed < outside.length) {
                const ringRadius = base + ringIndex * (largest * 2 + moduleClearance + 2);
                const capacity = 2 * Math.PI * ringRadius;
                let used = 0;
                const startAt = placed;
                while (placed < outside.length && (used + outRadii[placed] * 2 + moduleClearance <= capacity || placed === startAt)) {
                    used += outRadii[placed] * 2 + moduleClearance;
                    placed++;
                }
                let cursor = 0;
                for (let k = startAt; k < placed; k++) {
                    const span = outRadii[k] * 2 + moduleClearance;
                    const angle = Math.PI / 2 - ((cursor + span * 0.5) / Math.max(used, 1e-6)) * Math.PI * 2;
                    positions.set(outside[k].id, { x: Math.cos(angle) * ringRadius, y: Math.sin(angle) * ringRadius, z: 0 });
                    cursor += span;
                }
                ringIndex++;
            }
            regions.push({
                id: 'unlinked:' + mode, kind: 'unlinked', name: 'No ' + modeLabel.toLowerCase(),
                moduleIds: outside.map(function (/** @type {any} */ m) { return m.id; }),
                center: { x: 0, y: base + (ringIndex - 1) * (largest * 2 + moduleClearance + 2), z: 0 }, radius: largest,
                colorDark: '#94a3b8', colorLight: '#64748b', isRing: true
            });
        }
        return { positions: positions, regions: regions };
    }

    /**
     * The model and layout of one arrangement. `organs` is the layout the app computed; the others move modules
     * (with their files and functions), then outside peers and buses follow the modules they touch.
     * `anatomy.regions` names the clusters of the arrangement, for labels.
     * @param {any} model
     * @param {any} layout
     * @param {string} mode
     */
    function arrangeLayout(model, layout, mode) {
        if (!model || !layout) return { model: model, layout: layout, mode: 'organs' };
        const anatomy = model.anatomy || null;
        if (mode === 'organs' || !anatomy || !ARRANGE_MODES.some(function (m) { return m.id === mode; })) {
            const organRegions = ((anatomy && anatomy.organGroups) || []).map(function (/** @type {any} */ g) {
                return {
                    id: g.id, kind: 'organ', name: g.name, origin: O.boundaryOrigin(g), moduleIds: g.moduleIds || [],
                    center: g.center || { x: 0, y: 0, z: 0 }, radius: Number(g.radius) || 0,
                    colorDark: '#e8f1fb', colorLight: '#1e293b'
                };
            });
            const organModel = anatomy ? Object.assign({}, model, { anatomy: Object.assign({}, anatomy, { regions: organRegions }) }) : model;
            // A pinned cell may share a file with a sibling in another organ.
            // Move only its function markers, keeping the source layout intact.
            const pins = organRegions.length && anatomy.organGroups.filter(group => group.functionIds?.length);
            if (!pins?.length) return { model: organModel, layout, mode: 'organs' };
            const functionPositions = { ...layout.functionPositions };
            for (const group of pins) {
                const center = group.center || layout.modulePositions[group.moduleIds[0]]?.position;
                if (!center) continue;
                const radius = (group.radius || 1) * 0.45;
                for (const [i, id] of group.functionIds.entries()) {
                    const angle = i * 2.399963;
                    const y = (2 * i + 1) / group.functionIds.length - 1;
                    const ring = radius * Math.sqrt(1 - y * y);
                    functionPositions[id] = { radius: functionPositions[id]?.radius || 0.12,
                        position: { x: center.x + ring * Math.cos(angle), y: center.y + y * radius,
                            z: center.z + ring * Math.sin(angle) } };
                }
            }
            return { model: organModel, layout: { ...layout, functionPositions }, mode: 'organs' };
        }

        const arranged = arrangeModules(model, layout, mode);
        /** @type {Record<string, any>} */ const modulePositions = {};
        /** @type {Map<string, { x: number, y: number, z: number }>} */ const delta = new Map();
        /** @type {Array<{ position: { x: number, y: number, z: number }, radius: number }>} */ const occupied = [];
        (model.modules || []).forEach(function (/** @type {any} */ m) {
            const tf = O.resolveNodeTransform(m, 'module', model, layout, null);
            const next = arranged.positions.get(m.id) || tf.position;
            modulePositions[m.id] = { position: next, radius: tf.radius };
            delta.set(m.id, { x: next.x - tf.position.x, y: next.y - tf.position.y, z: next.z - tf.position.z });
            occupied.push({ position: next, radius: tf.radius });
        });
        /** @param {Record<string, any>|undefined} saved @param {any[]} items */
        function moved(saved, items) {
            /** @type {Record<string, any>} */ const out = {};
            if (!saved) return out;
            items.forEach(function (item) {
                const place = saved[item.id];
                const d = delta.get(item.moduleId);
                if (!place || !place.position) return;
                out[item.id] = d
                    ? { position: { x: place.position.x + d.x, y: place.position.y + d.y, z: place.position.z + d.z }, radius: place.radius }
                    : place;
            });
            return out;
        }
        const nextLayout = Object.assign({}, layout, {
            modulePositions: modulePositions,
            filePositions: moved(layout.filePositions, model.files || []),
            functionPositions: moved(layout.functionPositions, model.functions || [])
        });

        let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity, minZ = Infinity, maxZ = -Infinity;
        occupied.forEach(function (o) {
            minX = Math.min(minX, o.position.x - o.radius); maxX = Math.max(maxX, o.position.x + o.radius);
            minY = Math.min(minY, o.position.y - o.radius); maxY = Math.max(maxY, o.position.y + o.radius);
            minZ = Math.min(minZ, o.position.z - o.radius); maxZ = Math.max(maxZ, o.position.z + o.radius);
        });
        const bodyCenter = occupied.length
            ? { x: (minX + maxX) / 2, y: (minY + maxY) / 2, z: (minZ + maxZ) / 2 }
            : { x: 0, y: 0, z: 0 };
        const bodyBounds = {
            center: bodyCenter,
            radii: occupied.length
                ? { x: Math.max(8, (maxX - minX) / 2 + 3), y: Math.max(10, (maxY - minY) / 2 + 3), z: Math.max(8, (maxZ - minZ) / 2 + 3) }
                : { x: 8, y: 10, z: 8 }
        };

        /**
         * The free point nearest to `wanted`, moving away from the middle of the body.
         * @param {{ x: number, y: number, z: number }} wanted
         * @param {number} radius
         */
        function freePoint(wanted, radius) {
            let dx = wanted.x - bodyCenter.x, dy = wanted.y - bodyCenter.y, dz = wanted.z - bodyCenter.z;
            let len = Math.sqrt(dx * dx + dy * dy + dz * dz);
            if (len < 1e-6) { dx = 0; dy = 0; dz = 1; len = 1; }
            dx /= len; dy /= len; dz /= len;
            const p = { x: wanted.x, y: wanted.y, z: wanted.z };
            for (let tries = 0; tries < 200; tries++) {
                const blocked = occupied.some(function (o) {
                    const ex = p.x - o.position.x, ey = p.y - o.position.y, ez = p.z - o.position.z;
                    return Math.sqrt(ex * ex + ey * ey + ez * ez) < radius + o.radius + 3;
                });
                if (!blocked) break;
                p.x += dx * 2; p.y += dy * 2; p.z += dz * 2;
            }
            occupied.push({ position: p, radius: radius });
            return p;
        }
        /** @param {string[]} ids */
        function middleOf(ids) {
            return centroid(ids.map(function (id) { return modulePositions[id] && modulePositions[id].position; }).filter(Boolean));
        }

        const buses = (anatomy.messageBuses || []).map(function (/** @type {any} */ bus) {
            const members = (bus.moduleIds || []).filter(function (/** @type {string} */ id) { return modulePositions[id]; });
            const wanted = members.length ? middleOf(members) : bodyCenter;
            return Object.assign({}, bus, { position: freePoint(wanted, busRadius((bus.subjects || []).length)) });
        });
        const exchanges = (anatomy.externalExchanges || []).map(function (/** @type {any} */ ex) {
            const members = (ex.connectedModuleIds || []).filter(function (/** @type {string} */ id) { return modulePositions[id]; });
            if (!members.length || !ex.position) return ex;
            const mid = middleOf(members);
            // Outside the body, on the side of the modules it serves.
            let dx = mid.x - bodyCenter.x, dy = mid.y - bodyCenter.y, dz = mid.z - bodyCenter.z;
            let len = Math.sqrt(dx * dx + dy * dy + dz * dz);
            if (len < 1e-6) { dx = 0; dy = 1; dz = 0; len = 1; }
            const reach = Math.max(bodyBounds.radii.x, bodyBounds.radii.y) + 10;
            const wanted = { x: bodyCenter.x + (dx / len) * reach, y: bodyCenter.y + (dy / len) * reach, z: bodyCenter.z + (dz / len) * reach * 0.4 };
            return Object.assign({}, ex, { position: freePoint(wanted, 2.4) });
        });

        const nextAnatomy = Object.assign({}, anatomy, {
            externalExchanges: exchanges,
            messageBuses: buses,
            bodyBounds: bodyBounds,
            spineAxis: [],
            noBody: true,
            regions: arranged.regions
        });
        return { model: Object.assign({}, model, { anatomy: nextAnatomy }), layout: nextLayout, mode: mode };
    }

    /** Radius of the hub drawn for a message bus; the app's layout uses the same rule. @param {number} subjectCount */
    function busRadius(subjectCount) {
        return Math.min(7.5, 3.2 + Math.log2(1 + Math.max(0, subjectCount)) * 0.55);
    }

    /**
     * The modules that talk through a bus, with what each does there.
     * @param {any} bus
     * @returns {Array<{ moduleId: string, publishes: number, subscribes: number }>}
     */
    function busMembers(bus) {
        /** @type {Map<string, { moduleId: string, publishes: number, subscribes: number }>} */
        const members = new Map();
        /** @param {string} id */
        function entry(id) {
            let m = members.get(id);
            if (!m) { m = { moduleId: id, publishes: 0, subscribes: 0 }; members.set(id, m); }
            return m;
        }
        ((bus && bus.moduleIds) || []).forEach(function (/** @type {string} */ id) { entry(id); });
        ((bus && bus.subjects) || []).forEach(function (/** @type {any} */ subject) {
            (subject.publishers || []).forEach(function (/** @type {any} */ ep) { entry(ep.moduleId).publishes += 1; });
            (subject.subscribers || []).forEach(function (/** @type {any} */ ep) { entry(ep.moduleId).subscribes += 1; });
        });
        return Array.from(members.values());
    }

    Object.assign(O, {
        emptyFocus: emptyFocus,
        focusIsEmpty: focusIsEmpty,
        addToFocus: addToFocus,
        focusAllowsFile: focusAllowsFile,
        focusAllowsFunction: focusAllowsFunction,
        evaluateFocusVisibility: evaluateFocusVisibility,
        activeKey: activeKey,
        focusFromEntries: focusFromEntries,
        linkedEntries: linkedEntries,
        searchFocus: searchFocus,
        SIGNAL_KINDS: SIGNAL_KINDS,
        signalKindOfProtocol: signalKindOfProtocol,
        buildSignalGraph: buildSignalGraph,
        propagateSignal: propagateSignal,
        signalFrame: signalFrame,
        ARRANGE_MODES: ARRANGE_MODES,
        arrangeLayout: arrangeLayout,
        busRadius: busRadius,
        busMembers: busMembers
    });
})();
