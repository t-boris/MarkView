// Research map: the snapshot Swift sends, the problem notice and the toast.
(function (A) {
    'use strict';
    if (!A.ready) return;   // the page has no editor area, or no layout engine (the first part returned early): nothing to set up
    const {
        LIMITS, MAX_NUMBER, MAX_SCALE, MIN_SCALE, PANEL_DEFAULT, PANEL_MAX, PANEL_MIN, SHAPE_IDS, SHAPE_NAMES, clamp, el,
        loadSaved, reportError, rm
    } = A;
    Object.assign(A, { hideProblem, nodeById, toast });

    // ---- snapshot ----------------------------------------------------------------------------------------------------------
    function nodeById(id) {
        if (!rm.snap || !id) return null;
        return rm.snap.byId.get(id) || null;
    }
    function text(value) { return typeof value === 'string' ? value : (value == null ? '' : String(value)); }
    /** An integer inside [low, high], or null (automatic). */
    function limited(value, range) {
        return typeof value === 'number' && isFinite(value) && Math.floor(value) === value && value >= range[0] && value <= range[1] ? value : null;
    }
    /** Swift's limits for a given width and height replace the page's defaults. */
    function adoptLimits(raw) {
        const pair = function (value, fallback) {
            return Array.isArray(value) && value.length === 2 && value.every(Number.isInteger) && value[0] > 0 && value[0] <= value[1] ? value.slice() : fallback;
        };
        const given = raw && typeof raw === 'object' ? raw : {};
        LIMITS.width = pair(given.width, LIMITS.width);
        LIMITS.height = pair(given.height, LIMITS.height);
    }
    /** The value as a list; anything else is an empty one. */
    function list(value) { return Array.isArray(value) ? value : []; }
    function finiteOrNull(value) { return typeof value === 'number' && isFinite(value) ? value : null; }
    function refusal(problem) { return { ok: false, problem: problem }; }

    function normalise(raw) {
        if (!raw || typeof raw !== 'object') return refusal('The map data is missing.');
        if (raw.ok === false) return refusal(text(raw.problem) || 'This file cannot be shown as a research map.');
        adoptLimits(raw.sizeLimits);
        const nodes = normalisedNodes(raw.nodes);
        if (!nodes.length) return refusal('The research map has no nodes.');
        const byId = new Map(nodes.map(function (n) { return [n.id, n]; }));
        return Object.assign({ ok: true, problem: '' }, documentFields(raw), {
            nodes: nodes,
            byId: byId,
            links: normalisedLinks(raw.links, byId),
            layouts: normalisedLayouts(raw.layouts),
            drawKinds: normalisedDrawKinds(raw.drawKinds),
            languages: normalisedLanguages(raw.languages),
            shapeNames: normalisedShapeNames(raw.shapes)
        });
    }
    /** The nodes that have an id of their own; the first one with an id wins. */
    function normalisedNodes(raw) {
        const nodes = [];
        const seen = new Set();
        list(raw).forEach(function (n) {
            if (!n || typeof n.id !== 'string' || !n.id || seen.has(n.id)) return;
            seen.add(n.id);
            nodes.push(Object.assign(nodeContent(n), nodeLook(n), nodePlace(n)));
        });
        return nodes;
    }
    function nodeContent(n) {
        return {
            id: n.id,
            parent: text(n.parent),
            title: text(n.title),
            tags: list(n.tags).map(text).filter(Boolean),
            description: text(n.description),
            evidence: list(n.evidence).filter(Boolean).map(function (e) { return { label: text(e.label), text: text(e.text), source: text(e.source) }; })
        };
    }
    function nodeLook(n) {
        return {
            color: /^#[0-9a-f]{6}$/i.test(n.color || '') ? n.color.toLowerCase() : '',
            icon: text(n.icon),
            image: text(n.image),
            number: limited(n.number, [1, MAX_NUMBER]),
            shape: SHAPE_IDS.indexOf(text(n.shape)) > 0 ? n.shape : '',
            visual: text(n.visual) === 'diagram' || text(n.visual) === 'image' ? n.visual : ''
        };
    }
    function nodePlace(n) {
        return {
            width: limited(n.width, LIMITS.width),
            height: limited(n.height, LIMITS.height),
            layout: text(n.layout),
            x: finiteOrNull(n.x),
            y: finiteOrNull(n.y)
        };
    }
    /** What the snapshot says about the map as a whole. */
    function documentFields(raw) {
        return {
            id: text(raw.id),
            title: text(raw.title),
            question: text(raw.question),
            status: text(raw.status),
            incomplete: text(raw.incomplete),
            job: normalisedJob(raw.job),
            webQueries: list(raw.webQueries).map(text).filter(Boolean),
            created: text(raw.created),
            notice: text(raw.notice),
            markdown: typeof raw.markdown === 'string' ? raw.markdown : null
        };
    }
    function normalisedJob(raw) {
        const job = raw && typeof raw === 'object' ? raw : null;
        return job ? { kind: text(job.kind), label: text(job.label), step: text(job.step), startedAt: typeof job.startedAt === 'number' ? job.startedAt : 0 } : null;
    }
    function normalisedLinks(raw, byId) {
        return list(raw).filter(function (l) { return l && byId.has(l.from) && byId.has(l.to) && l.from !== l.to; }).map(function (l) { return { from: l.from, to: l.to }; });
    }
    function normalisedLayouts(raw) {
        return list(raw).filter(function (l) { return l && typeof l.id === 'string'; }).map(function (l) { return { id: l.id, name: text(l.name) || l.id }; });
    }
    function normalisedDrawKinds(raw) {
        return list(raw).filter(function (k) { return k && typeof k.id === 'string' && k.id; })
            .map(function (k) { return { id: k.id, name: text(k.name) || k.id, hint: text(k.hint) }; });
    }
    function normalisedLanguages(raw) {
        return list(raw).filter(function (l) { return l && typeof l.code === 'string' && l.code; })
            .map(function (l) { return { code: l.code, name: text(l.name) || l.code }; });
    }
    function normalisedShapeNames(raw) {
        const names = {};
        list(raw).forEach(function (s) { if (s && SHAPE_IDS.indexOf(s.id) >= 0) names[s.id] = text(s.name) || SHAPE_NAMES[s.id]; });
        return names;
    }

    /** Called by Swift: the whole state of the map, after a snapshot request, after every operation, and while an AI job adds nodes. */
    /** @type {any} */ (window).mvResearchMapSet = function (documentId, snapshot) {
        if (String(documentId == null ? '' : documentId) !== String(/** @type {any} */ (window).mvDocumentId || '')) return;
        try { applySnapshot(snapshot); } catch (e) { reportError('mvResearchMapSet', e); }
    };

    function applySnapshot(raw) {
        const snap = normalise(raw);
        if (!snap.ok) {
            refuseSnapshot(snap.problem);
            return;
        }
        hideProblem();
        const firstOfMap = !rm.snap || rm.snap.id !== snap.id || !rm.mapKey;
        rm.snap = snap;
        if (firstOfMap) startMap(snap);
        settlePending(snap);
        if (snap.markdown !== null) syncSource(snap.markdown);
        if (rm.active) showSnapshot(snap);
    }
    /** Shows why the file is not a map, and leaves the map for its source. */
    function refuseSnapshot(problem) {
        rm.snap = null;
        showProblem(problem);
        if (!rm.active) return;
        /** @type {any} */ (window).leaveResearchMap();
        window.switchToSource();
    }
    /** Another map than the one shown: the view state starts over, from what was saved for this map. */
    function startMap(snap) {
        rm.mapKey = 'mvMap:' + (snap.id || ('doc-' + rm.docId));
        const saved = loadSaved();
        rm.view = { x: 0, y: 0, scale: 1 };
        rm.viewReady = false;
        rm.panelWidth = PANEL_DEFAULT;
        rm.selected = null;
        rm.collapsed = new Set();
        if (saved) restoreSaved(saved);
    }
    function restoreSaved(saved) {
        if (Array.isArray(saved.collapsed)) saved.collapsed.forEach(function (id) { if (typeof id === 'string') rm.collapsed.add(id); });
        if (typeof saved.x === 'number' && typeof saved.y === 'number') { rm.view = { x: saved.x, y: saved.y, scale: clamp(Number(saved.scale) || 1, MIN_SCALE, MAX_SCALE) }; rm.viewReady = true; }
        if (typeof saved.panel === 'number') rm.panelWidth = clamp(saved.panel, PANEL_MIN, PANEL_MAX);
        if (typeof saved.selected === 'string') rm.selected = saved.selected;
    }
    /** What the page holds ahead of Swift (moves, sizes, the selection) is matched against the new snapshot. */
    function settlePending(snap) {
        // A move the page has sent is shown at once; the next snapshot is Swift's answer (or its refusal) and replaces it.
        // A keyboard move that is still waiting to be sent stays.
        Object.keys(rm.moves).forEach(function (id) {
            if (!snap.byId.has(id) || rm.moves[id].sent) delete rm.moves[id];
        });
        // The same for a size the page has sent (the resize that is still being dragged stays).
        rm.boxes = {};
        if (rm.selected === null || (rm.selected !== '' && !snap.byId.has(rm.selected))) {
            rm.selected = snap.byId.has(rm.fallbackSelect) ? rm.fallbackSelect : snap.nodes[0].id;
        }
        rm.fallbackSelect = '';
    }
    /** The Source view shows the text the map was just written to. In the Source view of the map document the
     *  text follows the file (an AI job adds nodes, another editor saves) as long as the person has not typed
     *  since the last sync; what they typed is already Swift's text, and the next snapshot carries it. */
    function syncSource(markdown) {
        if ((rm.active || DOM.editor.value === rm.sourceBase) && DOM.editor.value !== markdown) {
            DOM.editor.value = markdown;
            state.markdown = markdown;
        }
        if (DOM.editor.value === markdown) rm.sourceBase = markdown;
    }
    function showSnapshot(snap) {
        A.render();
        if (snap.created && snap.byId.has(snap.created)) { A.reveal(snap.created); A.select(snap.created); A.ensureVisible(snap.created); }
        if (snap.notice) toast(snap.notice);
    }

    function showProblem(message) {
        el.problemText.textContent = message;
        el.problemText.title = message;
        el.problem.classList.add('visible');
    }
    function hideProblem() { el.problem.classList.remove('visible'); }

    function toast(message) {
        el.toast.textContent = message;
        el.toast.hidden = false;
        clearTimeout(rm.toastTimer);
        rm.toastTimer = setTimeout(function () { el.toast.hidden = true; }, 4200);
    }
})(/** @type {any} */ (window).MVResearchMapView);
