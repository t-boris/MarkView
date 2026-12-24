/*
 * Code Organism: signal propagation.
 *
 * Pure functions added to `window.MVOrganism` (no DOM, no Three.js): what an element reaches, step by step,
 * over the chosen kinds of links. Uses the focus sets of `markview-organism-focus.js`.
 */
(function () {
    'use strict';

    /** @type {any} */
    const O = window['MVOrganism'];
    if (!O) return;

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

    /** The vessels of the model by module pair, with the kind of link each carries. @param {any} model */
    function indexVessels(model) {
        const channelMap = O.anatomyChannelMap(model);
        /** @type {Map<string, any>} */ const byPair = new Map();
        /** @type {Map<string, string>} */ const kindById = new Map();
        (model.moduleVessels || []).forEach(function (/** @type {any} */ v) {
            byPair.set(v.sourceModuleId + '>' + v.targetModuleId, v);
            const info = O.classifyChannelInfo(v, O.resolveVesselChannel(v, model, channelMap), true);
            kindById.set(v.id, signalKindOfProtocol(info.protocol, info.isStaticImport));
        });
        return { byPair: byPair, kindById: kindById };
    }

    /** @param {any[]} evidence @param {string} vesselKind */
    function dependencyKind(evidence, vesselKind) {
        const onlyImports = evidence.length > 0 && evidence.every(function (/** @type {any} */ ev) {
            return O.isPureImportSnippet(String(ev.snippet || ''));
        });
        if (onlyImports) return 'imports';
        // Bus traffic is carried by deliveries; a file dependency between the same modules is code they share.
        return vesselKind === 'events' ? 'calls' : vesselKind;
    }

    /** @param {any} dep one file dependency @param {{ byPair: Map<string, any>, kindById: Map<string, string> }} vessels */
    function dependencyEdge(dep, vessels) {
        const vessel = vessels.byPair.get(dep.sourceModuleId + '>' + dep.targetModuleId);
        const evidence = dep.evidence || [];
        const vesselKind = vessel ? (vessels.kindById.get(vessel.id) || 'calls') : 'calls';
        return {
            id: dep.id,
            kind: dependencyKind(evidence, vesselKind),
            sourceModuleId: dep.sourceModuleId,
            targetModuleId: dep.targetModuleId,
            sourceFileId: dep.sourceFileId,
            targetFileId: dep.targetFileId,
            vesselId: vessel ? vessel.id : null,
            line: (evidence[0] && Number(evidence[0].line)) || 1
        };
    }

    /**
     * Module to module links for the vessels no file dependency describes.
     * @param {any} model
     * @param {Map<string, string>} kindById
     * @param {Set<string>} described vessels that already have file edges
     */
    function vesselEdges(model, kindById, described) {
        /** @type {any[]} */ const edges = [];
        (model.moduleVessels || []).forEach(function (/** @type {any} */ v) {
            if (described.has(v.id)) return;
            const kind = kindById.get(v.id) || 'calls';
            if (kind === 'events') return;
            edges.push({ id: v.id, kind: kind, sourceModuleId: v.sourceModuleId, targetModuleId: v.targetModuleId, vesselId: v.id });
        });
        return edges;
    }

    /** @param {any} bus @param {any} d one delivery of the bus @param {number} i its position */
    function deliveryEdge(bus, d, i) {
        return {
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
        };
    }

    /** @param {any} model */
    function busEdges(model) {
        /** @type {any[]} */ const edges = [];
        ((model.anatomy && model.anatomy.messageBuses) || []).forEach(function (/** @type {any} */ bus) {
            (bus.deliveries || []).forEach(function (/** @type {any} */ d, /** @type {number} */ i) {
                edges.push(deliveryEdge(bus, d, i));
            });
        });
        return edges;
    }

    /**
     * Every directed link of the model as one list. A link is as precise as the model knows it: file to file where
     * there is evidence, function to function for bus deliveries, module to module otherwise.
     * @param {any} model
     */
    function buildSignalGraph(model) {
        if (!model) return { edges: [], kindCounts: {} };
        const vessels = indexVessels(model);
        const fileEdges = (model.fileDependencies || []).map(function (/** @type {any} */ dep) {
            return dependencyEdge(dep, vessels);
        });
        const described = new Set(fileEdges.map(function (/** @type {any} */ e) { return e.vesselId; }).filter(function (/** @type {any} */ id) { return id !== null; }));
        const edges = fileEdges.concat(vesselEdges(model, vessels.kindById, described), busEdges(model));
        /** @type {Record<string, number>} */ const kindCounts = {};
        edges.forEach(function (/** @type {any} */ e) { kindCounts[e.kind] = (kindCounts[e.kind] || 0) + 1; });
        return { edges: edges, kindCounts: kindCounts };
    }

    // A reached place is a whole module, a whole file or one function.

    /** The progress of one propagation: what was reached so far and what the last step reached. @param {boolean} upstream */
    function newWalk(upstream) {
        return {
            upstream: upstream,
            /** @type {Set<string>} */ reachedFiles: new Set(),
            /** @type {Set<string>} */ reachedFunctions: new Set(),
            /** @type {Set<string>} */ wholeModules: new Set(),
            /** @type {Set<string>} */ wholeFiles: new Set(),
            /** @type {Set<string>} */ usedEdges: new Set(),
            frontier: {
                /** @type {string[]} */ modules: [],
                /** @type {Set<string>} */ files: new Set(),
                /** @type {Set<string>} */ functions: new Set(),
                /** @type {Set<string>} */ wholeModules: new Set()
            }
        };
    }

    /** How the origin of each kind is marked as reached; false when the model does not know it. */
    /** @type {Map<string, (walk: any, idx: any, id: string, step: any) => boolean>} */
    const ORIGIN_SEEDS = new Map([
        ['module', function (/** @type {any} */ walk, /** @type {any} */ idx, /** @type {string} */ id, /** @type {any} */ step) {
            if (!idx.modulesById.has(id)) return false;
            walk.wholeModules.add(id);
            step.moduleIds.push(id);
            return true;
        }],
        ['file', function (walk, idx, id, step) {
            const file = idx.filesById.get(id);
            if (!file) return false;
            walk.reachedFiles.add(file.id);
            walk.wholeFiles.add(file.id);
            step.moduleIds.push(file.moduleId);
            step.fileIds.push(file.id);
            return true;
        }],
        ['function', function (walk, idx, id, step) {
            const fn = idx.functionsById && idx.functionsById.get(id);
            if (!fn) return false;
            walk.reachedFiles.add(fn.fileId);
            walk.reachedFunctions.add(fn.id);
            step.moduleIds.push(fn.moduleId);
            step.fileIds.push(fn.fileId);
            step.functionIds.push(fn.id);
            return true;
        }]
    ]);

    /**
     * Step 0, the origin itself, which also becomes the walk's first frontier. Null for an unknown origin.
     * @param {any} walk
     * @param {any} idx
     * @param {{ kind: string, id: string }} origin
     */
    function originStep(walk, idx, origin) {
        /** @type {any} */ const step = { moduleIds: [], fileIds: [], functionIds: [], edges: [] };
        const seed = ORIGIN_SEEDS.get(origin.kind);
        if (!seed || !seed(walk, idx, origin.id, step)) return null;
        walk.frontier = {
            modules: step.moduleIds.slice(),
            files: new Set(step.fileIds),
            functions: new Set(step.functionIds),
            wholeModules: new Set(origin.kind === 'module' ? [origin.id] : [])
        };
        return step;
    }

    /** The links of the chosen kinds, by the module a signal leaves. */
    /** @param {any} graph @param {Set<string>} kinds @param {boolean} upstream */
    function edgesByStart(graph, kinds, upstream) {
        /** @type {Map<string, any[]>} */ const byModule = new Map();
        graph.edges.forEach(function (/** @type {any} */ e) {
            if (!kinds.has(e.kind)) return;
            const from = upstream ? e.targetModuleId : e.sourceModuleId;
            const list = byModule.get(from);
            if (list) list.push(e); else byModule.set(from, [e]);
        });
        return byModule;
    }

    /** The two ends of a link in the direction of travel. @param {any} e @param {boolean} upstream */
    function linkEnds(e, upstream) {
        return upstream
            ? { fromFile: e.targetFileId, fromFn: e.targetFunctionId, fromMod: e.targetModuleId, toFile: e.sourceFileId, toFn: e.sourceFunctionId, toMod: e.sourceModuleId }
            : { fromFile: e.sourceFileId, fromFn: e.sourceFunctionId, fromMod: e.sourceModuleId, toFile: e.targetFileId, toFn: e.targetFunctionId, toMod: e.targetModuleId };
    }

    /**
     * A link leaves a module only when its own start was reached in the previous step.
     * @param {any} walk
     * @param {any} end result of `linkEnds`
     * @param {string} modId
     */
    function leavesFrontier(walk, end, modId) {
        const front = walk.frontier;
        if (front.wholeModules.has(modId)) return true;
        if (end.fromFn && front.functions.size && !front.files.has(end.fromFile || '')) return front.functions.has(end.fromFn);
        if (!end.fromFile || !front.files.has(end.fromFile)) return false;
        return leavesReachedFile(walk, end);
    }

    /** From a reached file: any of its links, unless only some of its functions were reached. */
    /** @param {any} walk @param {any} end */
    function leavesReachedFile(walk, end) {
        const functions = walk.frontier.functions;
        return !end.fromFn || !functions.size || functions.has(end.fromFn) || walk.wholeFiles.has(end.fromFile);
    }

    /** @param {any} walk @param {any} end @param {any} hop @returns {boolean} whether something new was reached */
    function reachFunction(walk, end, hop) {
        let isNew = false;
        if (!walk.reachedFunctions.has(end.toFn) && !walk.wholeFiles.has(end.toFile) && !walk.wholeModules.has(end.toMod)) {
            walk.reachedFunctions.add(end.toFn);
            hop.functions.add(end.toFn);
            isNew = true;
        }
        if (!walk.reachedFiles.has(end.toFile)) { walk.reachedFiles.add(end.toFile); isNew = true; }
        hop.files.add(end.toFile);
        return isNew;
    }

    /** @param {any} walk @param {any} end @param {any} hop */
    function reachFile(walk, end, hop) {
        if (walk.wholeFiles.has(end.toFile) || walk.wholeModules.has(end.toMod)) return false;
        walk.wholeFiles.add(end.toFile);
        walk.reachedFiles.add(end.toFile);
        hop.files.add(end.toFile);
        return true;
    }

    /** @param {any} walk @param {any} end @param {any} hop */
    function reachModule(walk, end, hop) {
        if (walk.wholeModules.has(end.toMod)) return false;
        walk.wholeModules.add(end.toMod);
        hop.wholeModules.add(end.toMod);
        return true;
    }

    /** Reach the far end of a link, as precisely as the link names it. */
    /** @param {any} walk @param {any} end @param {any} hop */
    function reachEnd(walk, end, hop) {
        if (end.toFn) return reachFunction(walk, end, hop);
        if (end.toFile) return reachFile(walk, end, hop);
        return reachModule(walk, end, hop);
    }

    /** @param {any} walk @param {any} e @param {string} modId @param {any} hop what the step being taken collects */
    function followEdge(walk, e, modId, hop) {
        if (walk.usedEdges.has(e.id)) return;
        const end = linkEnds(e, walk.upstream);
        if (!leavesFrontier(walk, end, modId) || !reachEnd(walk, end, hop)) return;
        walk.usedEdges.add(e.id);
        hop.modules.add(end.toMod);
        hop.edges.push(e);
    }

    /**
     * Follow every link that leaves what the previous step reached. Null when nothing new is reached.
     * @param {any} walk
     * @param {Map<string, any[]>} byModule
     */
    function takeStep(walk, byModule) {
        const hop = {
            /** @type {any[]} */ edges: [],
            /** @type {Set<string>} */ modules: new Set(),
            /** @type {Set<string>} */ files: new Set(),
            /** @type {Set<string>} */ functions: new Set(),
            /** @type {Set<string>} */ wholeModules: new Set()
        };
        walk.frontier.modules.forEach(function (/** @type {string} */ modId) {
            (byModule.get(modId) || []).forEach(function (e) { followEdge(walk, e, modId, hop); });
        });
        if (!hop.edges.length) return null;
        const step = {
            moduleIds: Array.from(hop.modules),
            fileIds: Array.from(hop.files),
            functionIds: Array.from(hop.functions),
            edges: hop.edges,
            wholeModuleIds: Array.from(hop.wholeModules)
        };
        walk.frontier = { modules: step.moduleIds, files: hop.files, functions: hop.functions, wholeModules: hop.wholeModules };
        return step;
    }

    /** The options of one propagation, with their defaults. @param {any} options */
    function signalSettings(options) {
        const opts = options || {};
        return {
            kinds: opts.kinds instanceof Set ? opts.kinds : new Set(opts.kinds || SIGNAL_KINDS.map(function (k) { return k.id; })),
            upstream: opts.direction === 'upstream',
            maxSteps: Math.max(1, Number(opts.maxSteps) || 12)
        };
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
        const { kinds, upstream, maxSteps } = signalSettings(options);
        /** @type {any[]} */ const steps = [];
        const propagation = { steps: steps, origin: origin, direction: upstream ? 'upstream' : 'downstream' };
        if (!graph || !origin || !idx) return propagation;

        const walk = newWalk(upstream);
        const first = originStep(walk, idx, origin);
        if (!first) return propagation;
        steps.push(first);

        const byModule = edgesByStart(graph, kinds, upstream);
        for (let stepIndex = 1; stepIndex <= maxSteps; stepIndex++) {
            const step = takeStep(walk, byModule);
            if (!step) break;
            steps.push(step);
        }
        if (origin.kind === 'module') first.wholeModuleIds = [origin.id];
        return propagation;
    }

    /**
     * Note the vessels and bus spokes these links run over.
     * @param {any[]} edges
     * @param {Set<string>} vesselIds
     * @param {Set<string>} busSpokes
     */
    function collectLinks(edges, vesselIds, busSpokes) {
        edges.forEach(function (/** @type {any} */ e) {
            if (e.vesselId) vesselIds.add(e.vesselId);
            if (e.busId) {
                busSpokes.add(e.busId + '|' + e.sourceModuleId);
                busSpokes.add(e.busId + '|' + e.targetModuleId);
            }
        });
    }

    /** Make everything one step reached visible. @param {any} focus @param {any} step @param {any} idx */
    function addStepToFocus(focus, step, idx) {
        (step.wholeModuleIds || []).forEach(function (/** @type {string} */ id) { O.addToFocus(focus, idx, 'module', id); });
        step.moduleIds.forEach(function (/** @type {string} */ id) { focus.moduleIds.add(id); });
        step.fileIds.forEach(function (/** @type {string} */ id) {
            focus.fileIds.add(id);
            const file = idx && idx.filesById.get(id);
            if (file) focus.moduleIds.add(file.moduleId);
        });
        step.functionIds.forEach(function (/** @type {string} */ id) { focus.functionIds.add(id); });
        step.edges.forEach(function (/** @type {any} */ e) {
            if (e.busId) focus.busIds.add(e.busId);
        });
        collectLinks(step.edges, focus.vesselIds, focus.busSpokes);
    }

    /** A file reached as a whole shows its functions; one reached through a function shows that function. */
    /** @param {any} focus @param {any} idx */
    function openWholeFiles(focus, idx) {
        focus.fileIds.forEach(function (/** @type {string} */ id) {
            const fns = (idx && idx.functionsByFile.get(id)) || [];
            const named = fns.some(function (/** @type {any} */ fn) { return focus.functionIds.has(fn.id); });
            if (!named) focus.fullFileIds.add(id);
        });
    }

    /**
     * What is visible at one step of a propagation: everything reached so far, with the newest step lit.
     * @param {any} propagation result of `propagateSignal`
     * @param {number} stepIndex
     * @param {any} idx
     */
    function signalFrame(propagation, stepIndex, idx) {
        const focus = O.emptyFocus();
        focus.vesselIds = new Set();
        focus.busSpokes = new Set();
        const steps = (propagation && propagation.steps) || [];
        const last = Math.max(0, Math.min(steps.length - 1, Number(stepIndex) || 0));
        /** @type {any[]} */ const edges = [];
        for (let i = 0; i <= last; i++) {
            const step = steps[i];
            if (!step) continue;
            addStepToFocus(focus, step, idx);
            step.edges.forEach(function (/** @type {any} */ e) { edges.push(e); });
        }
        openWholeFiles(focus, idx);
        const current = steps[last] || { moduleIds: [], fileIds: [], functionIds: [], edges: [] };
        /** @type {Set<string>} */ const litVesselIds = new Set();
        /** @type {Set<string>} */ const litBusSpokes = new Set();
        collectLinks(current.edges, litVesselIds, litBusSpokes);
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

    Object.assign(O, {
        SIGNAL_KINDS: SIGNAL_KINDS,
        signalKindOfProtocol: signalKindOfProtocol,
        buildSignalGraph: buildSignalGraph,
        propagateSignal: propagateSignal,
        signalFrame: signalFrame
    });
})();
