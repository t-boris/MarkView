/*
 * Code Organism: what is shown.
 *
 * Pure functions added to `window.MVOrganism` (no DOM, no Three.js):
 *  - focus sets: a set of modules, files and functions that stay visible while everything else is hidden;
 *  - the Active set, search results and one organ expressed as focus sets.
 * Signal propagation is in `markview-organism-signal.js`, arrangements in `markview-organism-arrange.js`.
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

    /** @param {any} idx @param {string} id */
    function functionOf(idx, id) {
        return idx && idx.functionsById && idx.functionsById.get(id);
    }

    /** How each kind of element enters a focus set. An element the index does not know is left out. */
    /** @type {Map<string, (focus: any, idx: any, id: string) => void>} */
    const FOCUS_ADDERS = new Map([
        ['module', function (/** @type {any} */ focus, /** @type {any} */ idx, /** @type {string} */ id) {
            if (idx && !idx.modulesById.has(id)) return;
            focus.moduleIds.add(id);
            focus.fullModuleIds.add(id);
        }],
        ['file', function (focus, idx, id) {
            const file = idx && idx.filesById.get(id);
            if (!file) return;
            focus.moduleIds.add(file.moduleId);
            focus.fileIds.add(id);
            focus.fullFileIds.add(id);
        }],
        ['function', function (focus, idx, id) {
            const fn = functionOf(idx, id);
            if (!fn) return;
            focus.moduleIds.add(fn.moduleId);
            focus.fileIds.add(fn.fileId);
            focus.functionIds.add(id);
        }],
        ['externalExchange', function (focus, idx, id) { focus.exchangeIds.add(id); }],
        ['messageBus', function (focus, idx, id) { focus.busIds.add(id); }]
    ]);

    /**
     * Add one element to a focus set, with the shells that hold it.
     * @param {any} focus
     * @param {any} idx result of `indexModel`
     * @param {string} kind 'module' | 'file' | 'function' | 'externalExchange' | 'messageBus'
     * @param {string} id
     */
    function addToFocus(focus, idx, kind, id) {
        if (!focus || !id) return focus;
        const add = FOCUS_ADDERS.get(kind);
        if (add) add(focus, idx, id);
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
     * The emphasis and active flags of one group of elements: fully shown or hidden.
     * @param {any[]} items
     * @param {(item: any) => boolean} isOn
     */
    function visibilityOf(items, isOn) {
        /** @type {Record<string, number>} */ const emphasis = {};
        /** @type {Record<string, boolean>} */ const active = {};
        items.forEach(function (item) {
            const on = isOn(item);
            active[item.id] = on;
            emphasis[item.id] = on ? 1.0 : 0.0;
        });
        return { emphasis: emphasis, active: active };
    }

    /** @param {any} vessel @param {Record<string, boolean>} moduleActive @param {any} focus */
    function vesselInFocus(vessel, moduleActive, focus) {
        return Boolean(moduleActive[vessel.sourceModuleId] && moduleActive[vessel.targetModuleId]) &&
            (!focus.vesselIds || focus.vesselIds.has(vessel.id));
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
        const vessels = model.moduleVessels || [];
        const anatomy = model.anatomy || {};

        const modules = visibilityOf(model.modules || [], function (m) {
            return Boolean(layerVis.moduleActive[m.id]) && focus.moduleIds.has(m.id);
        });
        const links = visibilityOf(vessels, function (v) { return vesselInFocus(v, modules.active, focus); });
        /** @type {Record<string, boolean>} */ const vesselDangling = {};
        vessels.forEach(function (/** @type {any} */ v) { vesselDangling[v.id] = false; });
        const exchanges = visibilityOf(anatomy.externalExchanges || [], function (ex) {
            return focus.exchangeIds.has(ex.id);
        });
        return {
            activeLayer: layerVis.activeLayer + '|focus',
            enabledLayers: layerVis.enabledLayers,
            isFiltered: true,
            layerFiltered: true,
            showSecurityOverlay: Boolean(layerVis.showSecurityOverlay),
            moduleEmphasis: modules.emphasis,
            moduleActive: modules.active,
            vesselEmphasis: links.emphasis,
            vesselActive: links.active,
            vesselDangling: vesselDangling,
            exchangeEmphasis: exchanges.emphasis,
            exchangeActive: exchanges.active,
            exchangeStreamActive: exchanges.active,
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

    // ------------------------------------------------------------------ Linked elements

    /**
     * The side of a link opposite to `id`, or null when the link does not touch it.
     * @param {any} link
     * @param {'ModuleId'|'FileId'|'FunctionId'} key
     * @param {string} id
     * @returns {'source'|'target'|null}
     */
    function oppositeSide(link, key, id) {
        if (link['source' + key] === id) return 'target';
        return link['target' + key] === id ? 'source' : null;
    }

    /**
     * Add the code at one side of a bus delivery: the function when the model knows it, otherwise the file.
     * @param {(kind: string, id: string) => void} add
     * @param {any} delivery
     * @param {'source'|'target'} side
     */
    function addDeliveryEnd(add, delivery, side) {
        const functionId = delivery[side + 'FunctionId'];
        add(functionId ? 'function' : 'file', functionId || delivery[side + 'FileId']);
    }

    /** @param {any} links what `linkedEntries` collects from @param {string} fileId */
    function addDependentFiles(links, fileId) {
        (links.model.fileDependencies || []).forEach(function (/** @type {any} */ dep) {
            const side = oppositeSide(dep, 'FileId', fileId);
            if (side) links.add('file', dep[side + 'FileId']);
        });
    }

    /**
     * Add the other end of every bus delivery that starts or ends at this code.
     * @param {any} links
     * @param {'FileId'|'FunctionId'} key
     * @returns {boolean} whether a delivery touched it
     */
    function addBusPartners(links, key) {
        let viaBus = false;
        links.buses.forEach(function (/** @type {any} */ bus) {
            (bus.deliveries || []).forEach(function (/** @type {any} */ d) {
                const side = oppositeSide(d, key, links.entry.id);
                if (!side) return;
                addDeliveryEnd(links.add, d, side);
                viaBus = true;
            });
        });
        return viaBus;
    }

    /** @param {any} links @param {any} bus */
    function addModuleBusLinks(links, bus) {
        const id = links.entry.id;
        let touches = false;
        (bus.deliveries || []).forEach(function (/** @type {any} */ d) {
            const side = oppositeSide(d, 'ModuleId', id);
            if (!side) return;
            links.add('module', d[side + 'ModuleId']);
            touches = true;
        });
        if (touches || (bus.moduleIds || []).indexOf(id) >= 0) links.add('messageBus', bus.id);
    }

    /** Add the modules an outside peer or a bus connects. @param {any} links @param {any[]} items */
    function addMemberModules(links, items, /** @type {string} */ membersKey) {
        const item = items.find(function (/** @type {any} */ e) { return e.id === links.entry.id; });
        ((item && item[membersKey]) || []).forEach(function (/** @type {string} */ id) { links.add('module', id); });
    }

    /** What one element of each kind is linked to. */
    /** @type {Map<string, (links: any) => void>} */
    const LINKS_OF = new Map([
        ['module', function (/** @type {any} */ links) {
            const id = links.entry.id;
            (links.model.moduleVessels || []).forEach(function (/** @type {any} */ v) {
                const side = oppositeSide(v, 'ModuleId', id);
                if (side) links.add('module', v[side + 'ModuleId']);
            });
            links.buses.forEach(function (/** @type {any} */ bus) { addModuleBusLinks(links, bus); });
            links.exchanges.forEach(function (/** @type {any} */ ex) {
                if ((ex.connectedModuleIds || []).indexOf(id) >= 0) links.add('externalExchange', ex.id);
            });
        }],
        ['file', function (links) {
            addDependentFiles(links, links.entry.id);
            addBusPartners(links, 'FileId');
        }],
        ['function', function (links) {
            const fn = functionOf(links.idx, links.entry.id);
            const viaBus = addBusPartners(links, 'FunctionId');
            // The model has no call graph between functions: without a bus link, a function's links are its file's.
            if (!viaBus && fn) addDependentFiles(links, fn.fileId);
        }],
        ['externalExchange', function (links) { addMemberModules(links, links.exchanges, 'connectedModuleIds'); }],
        ['messageBus', function (links) { addMemberModules(links, links.buses, 'moduleIds'); }]
    ]);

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
        const collect = LINKS_OF.get(entry.kind);
        if (collect) {
            collect({
                model: model, idx: idx, entry: entry, add: add,
                buses: anatomy.messageBuses || [], exchanges: anatomy.externalExchanges || []
            });
        }
        return Array.from(found.values());
    }

    // ------------------------------------------------------------------ Search

    /**
     * Put the elements with a matching text into the search focus.
     * @param {any} search the running search
     * @param {any[]|undefined} items
     * @param {{ kind: string, counter: 'modules'|'files'|'functions', textsOf: (item: any) => any[] }} rule
     */
    function matchElements(search, items, rule) {
        (items || []).forEach(function (/** @type {any} */ item) {
            if (!rule.textsOf(item).some(search.has)) return;
            addToFocus(search.focus, search.idx, rule.kind, item.id);
            search.counts[rule.counter] += 1;
        });
    }

    /** @param {any} search @param {any[]|undefined} exchanges */
    function matchPeers(search, exchanges) {
        (exchanges || []).forEach(function (/** @type {any} */ ex) {
            if (!search.has(ex.peerName) && !search.has(ex.dataFormat)) return;
            search.focus.exchangeIds.add(ex.id);
            (ex.connectedModuleIds || []).forEach(function (/** @type {string} */ id) { search.focus.moduleIds.add(id); });
            search.counts.peers += 1;
        });
    }

    /** A bus matches by its name or by a subject; a matching subject shows its publishers and subscribers. */
    /** @param {any} search @param {any} bus */
    function matchBus(search, bus) {
        let busMatches = search.has(bus.displayName) || search.has(bus.technology);
        (bus.subjects || []).forEach(function (/** @type {any} */ subject) {
            if (!search.has(subject.subject) && !search.has(subject.symbol)) return;
            busMatches = true;
            search.counts.subjects += 1;
            (subject.publishers || []).concat(subject.subscribers || []).forEach(function (/** @type {any} */ ep) {
                if (ep.functionId) addToFocus(search.focus, search.idx, 'function', ep.functionId);
                else addToFocus(search.focus, search.idx, 'file', ep.fileId);
            });
        });
        if (busMatches) search.focus.busIds.add(bus.id);
    }

    /** The file a content hit names, by id or else by path. @param {any} idx @param {any} hit @param {Map<string, any>} filesByPath */
    function fileOfHit(idx, hit, filesByPath) {
        return (hit.fileId && idx && idx.filesById.get(hit.fileId)) || filesByPath.get(hit.filePath || '');
    }

    /**
     * Add the files whose text contains the query, remembering where.
     * @param {any} search
     * @param {any[]|undefined} files
     * @param {Array<{ fileId?: string, filePath?: string, line?: number, count?: number }>=} contentHits
     */
    function matchContent(search, files, contentHits) {
        const filesByPath = new Map();
        (files || []).forEach(function (/** @type {any} */ file) { filesByPath.set(file.filePath, file); });
        (contentHits || []).forEach(function (hit) {
            const file = fileOfHit(search.idx, hit, filesByPath);
            if (!file) return;
            if (!search.focus.fileIds.has(file.id)) search.counts.contentFiles += 1;
            addToFocus(search.focus, search.idx, 'file', file.id);
            search.contentByFile.set(file.id, { line: Number(hit.line) || 1, count: Number(hit.count) || 1 });
        });
    }

    /** @param {any} model @param {any} search */
    function matchModel(model, search) {
        const anatomy = model.anatomy || {};
        const organs = anatomy.organs || {};
        matchElements(search, model.modules, {
            kind: 'module', counter: 'modules',
            textsOf: function (mod) { return [mod.name, mod.modulePath, organs[mod.id] && organs[mod.id].organRole]; }
        });
        matchElements(search, model.files, {
            kind: 'file', counter: 'files',
            textsOf: function (file) { return [file.name, file.filePath]; }
        });
        matchElements(search, model.functions, {
            kind: 'function', counter: 'functions',
            textsOf: function (fn) { return [fn.name, fn.qualifiedName, fn.enclosingType]; }
        });
        matchPeers(search, anatomy.externalExchanges);
        (anatomy.messageBuses || []).forEach(function (/** @type {any} */ bus) { matchBus(search, bus); });
    }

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
        const search = { idx: idx, has: has, focus: focus, counts: counts, contentByFile: contentByFile };
        matchModel(model, search);
        matchContent(search, model.files, contentHits);

        const total = counts.modules + counts.files + counts.functions + counts.contentFiles + counts.subjects + counts.peers;
        return { focus: focus, counts: counts, contentByFile: contentByFile, total: total };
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
        searchFocus: searchFocus
    });
})();
