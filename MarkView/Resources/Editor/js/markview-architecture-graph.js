        // X-Ray tab: the Cytoscape graph: render, selection, expand/collapse and opening what a box stands for.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                buildElements, currentView, el, expandedSet, indexView, isBook,
                isHidden, layout, post, representative, stateKey, stylesheet, ui
            } = A;
            Object.assign(A, {
                activate, autoExpand, collapse, ensureCy, entityTarget, highlightNeighbourhood, openPRFile, render,
                renderEmpty, restyle, sectionTarget
            });

            /** Message over the canvas when the chosen view does not exist yet. */
            function renderEmpty() {
                const snap = ui.payload && ui.payload.snapshot;
                if (ui.view === 'pr') {
                    el.empty.hidden = !!ui.prView;
                    el.empty.textContent = !snap ? 'The X-Ray is still being built…' : 'Choose a pull request, your branch or your uncommitted changes above.';
                    return;
                }
                const missing = snap && !snap.views.some(function(v) { return v.id === ui.view; });
                const notice = codeNotice() || bookNotice(missing);
                if (notice) {
                    el.empty.hidden = false;
                    el.empty.textContent = notice;
                    return;
                }
                el.empty.hidden = !missing;
                if (missing) el.empty.textContent = pendingViewNotice();
            }

            /** Why the Code view has nothing to draw, or null when it has. */
            function codeNotice() {
                const view = ui.view === 'code' ? currentView() : null;
                if (!view) return null;
                const files = view.nodes.filter(function(n) { return n.kind === 'file'; });
                if (!files.length) return 'No source code was found in this folder. Structure and Book show its other files.';
                const idx = indexView(view);
                return files.every(function(n) { return isHidden(n, idx); })
                    ? 'All source code is hidden by the current filter. Choose Show all to see it.' : null;
            }

            function bookNotice(missing) {
                const bookView = isBook() && !missing && currentView();
                return bookView && !bookView.nodes.some(function(n) { return n.kind === 'doc'; }) ? 'No text documents in this folder.' : null;
            }

            /** When a view that is not there yet will appear. */
            function pendingViewNotice() {
                const step = { logical: 2, deployment: 3 }[ui.view];
                const stageId = { logical: 'functional', deployment: 'deployment', code: 'code' }[ui.view];
                const name = { logical: 'Logical components', deployment: 'The deployment map', docs: 'The book' }[ui.view] || 'This view';
                const p = ui.progress;
                if (p && Array.isArray(p.stages) && stageId) {
                    const stage = p.stages.find(function(s) { return s.id === stageId; });
                    if (stage) {
                        if (stage.status === 'active') return name + ' is being built now (' + stage.title + '). Other views remain available meanwhile.';
                        if (stage.status === 'pending') return name + ' is queued (' + stage.title + ' pending). Current stage: ' + p.title + '.';
                    }
                }
                if (p && step) {
                    return name + ' will appear after step ' + step + ' of ' + p.steps + (p.step < step ? '.' : ' (running now).')
                        + ' Structure and the Book are available meanwhile.';
                }
                return step ? name + ' is built by the AI analysis. Press Analyze to create it.'
                    : name + ' is empty. Press Rescan.';
            }

            function render(fitTo) {
                renderEmpty();
                if (!A.cy) return;
                // Keep where boxes were, so a redraw moves them instead of starting over;
                // new boxes appear at their parent and fade in.
                const previous = leafPositions();
                const hadNodes = Object.keys(previous).length > 0;
                A.cy.startBatch();
                A.cy.elements().remove();
                A.cy.add(buildElements());
                A.development.rendered();
                if (hadNodes) restorePositions(previous);
                A.cy.style(stylesheet());
                A.cy.endBatch();
                markSelection();
                const saved = !fitTo && ui.restoreViewport?.[stateKey()];
                const viewport = saved && saved.width === A.cy.width() && saved.height === A.cy.height()
                    && saved.nodes === visibleNodeKey() && saved;
                layout(fitTo, !!viewport);
                if (viewport) {
                    A.cy.viewport(viewport);
                }
                if (saved) delete ui.restoreViewport[stateKey()];
                scheduleSave();
                A.renderCrumbs();
                A.renderLegend();
                A.renderDetails();
            }

            function visibleNodeKey() {
                return JSON.stringify(A.cy.nodes().map(node => node.id()));
            }

            let saveTimer;
            function scheduleSave() {
                if (!ui.root || ui.prTab || !['logical', 'code'].includes(ui.view)) return;
                const key = stateKey(), root = ui.root;
                clearTimeout(saveTimer);
                saveTimer = setTimeout(() => {
                    if (root !== ui.root || key !== stateKey() || !A.cy) return;
                    const record = { expanded: [...ui.expanded[key]], focus: ui.focus[key], drill: ui.drill[key],
                        viewport: { zoom: A.cy.zoom(), pan: A.cy.pan(), width: A.cy.width(), height: A.cy.height(), nodes: visibleNodeKey() } };
                    try { localStorage.setItem('markview-xray:' + root + ':' + key, JSON.stringify(record)); }
                    catch (error) { console.warn('X-Ray navigation could not be saved', error); }
                }, 200);
            }

            function leafPositions() {
                const positions = {};
                A.cy.nodes().forEach(function(n) { if (!n.isParent()) positions[n.id()] = Object.assign({}, n.position()); });
                return positions;
            }

            function restorePositions(previous) {
                A.cy.nodes().forEach(function(n) {
                    if (n.isParent()) return;
                    let at = previous[n.id()];
                    for (let p = n.parent(); !at && p.length; p = p.parent()) at = previous[p.id()];
                    if (at) n.position(at);
                    if (!previous[n.id()] && ui.view !== 'code') n.addClass('appearing');
                });
            }

            function markSelection() {
                if (ui.selected && A.cy.getElementById(ui.selected).length) A.cy.getElementById(ui.selected).select();
                if (ui.view === 'code' || ui.view === 'logical') highlightNeighbourhood(ui.selected ? A.cy.getElementById(ui.selected) : null);
                else showRelated(ui.selected);
            }

            /** The whole map is in the window (nobody zoomed into a part of it). */
            function showsWholeMap() {
                const box = A.cy.nodes().boundingBox(), seen = A.cy.extent();
                return box.x1 >= seen.x1 && box.x2 <= seen.x2 && box.y1 >= seen.y1 && box.y2 <= seen.y2;
            }

            function restyle() {
                // Overlay, ratings or theme changed: update labels and colours. Positions are
                // kept unless a box changed size — then lay out again so nothing overlaps. A map that was whole in
                // the window stays whole (an overlay's labels make it larger); a zoomed-in one keeps its place.
                if (!A.cy) return;
                const whole = showsWholeMap();
                const fresh = new Map(buildElements().filter(function(e) { return e.group === 'nodes'; })
                    .map(function(e) { return [e.data.id, e.data]; }));
                let resized = false;
                A.cy.batch(function() {
                    A.cy.nodes().forEach(function(n) {
                        const d = fresh.get(n.id());
                        if (!d) return;
                        if (n.data('w') !== d.w || n.data('h') !== d.h) resized = true;
                        n.data({ label: d.label, tw: d.tw, fill: d.fill, dimmed: d.dimmed, changed: d.changed, removed: d.removed, w: d.w, h: d.h,
                                 area: d.area, wip: d.wip, dev: d.dev, devDimmed: d.devDimmed });
                    });
                    A.cy.edges().forEach(function(e) { e.data(A.development.edgeData(e.data('source'), e.data('target'))); });
                    A.cy.style(stylesheet());
                });
                if (resized) layout(null, !whole);
                A.development.placeBadges();
                A.renderLegend();
                A.renderDetails();
            }

            function ensureCy() {
                if (A.cy) return;
                A.cy = cytoscape({ container: el.graph, elements: [], style: stylesheet(), wheelSensitivity: 0.25,
                                 minZoom: 0.05, maxZoom: 3, boxSelectionEnabled: false });
                A.cy.on('tap', 'node', tapNode);
                // An arrow: why the link exists (the AI reads the code behind it).
                A.cy.on('tap', 'edge', tapEdge);
                A.cy.on('tap', function(evt) {
                    if (evt.target === A.cy) { ui.selected = null; ui.selectedEdge = null; highlightNeighbourhood(null); A.renderDetails(); }
                });
                A.cy.on('dbltap', 'node', function(evt) {
                    const id = evt.target.id(), view = currentView();
                    if (!view) return;
                    const idx = indexView(view), node = idx.byId.get(id);
                    if (!node || A.development.isGhost(node)) return;
                    if (node.reference) { /** @type {any} */ (window).architectureFocus(node.reference, 'logical'); return; }
                    if (ui.view === 'deployment') return;   // nothing opens or closes there; a tap on a step opens it
                    const kids = idx.children.get(id) || [];
                    const isModern = !ui.prTab && ui.payload.snapshot && ui.payload.snapshot.views.some(v => v.id === 'functional');
                    if (isModern && (ui.view === 'logical' || ui.view === 'code') && kids.length && ['layer', 'component'].includes(node.kind)) {
                        ui.userNavigated = true;
                        const key = stateKey();
                        const expanded = ui.expanded[key];
                        expanded.add(id);
                        let p = node.parent != null ? idx.byId.get(node.parent) : null;
                        while (p) { expanded.add(p.id); p = p.parent != null ? idx.byId.get(p.parent) : null; }
                        // Auto-expand immediate sub-groups inside the drilled group so double-click reveals its next level.
                        const containerKids = kids.filter(cid => (idx.children.get(cid) || []).length > 0);
                        if (containerKids.length > 0 && containerKids.length <= 6) {
                            containerKids.forEach(cid => expanded.add(cid));
                        }
                        ui.drill[key] = id;
                        ui.focus[key] = id;
                        ui.selected = id;
                        render(id);
                        return;
                    }
                    if (view.id === 'functional' && !kids.length && node.kind === 'component') {
                        if (openImplementation(node)) return;
                        if (node.path) {
                            post('openFile', { path: node.path });
                            return;
                        }
                    }
                    activate(id);
                });
                A.cy.on('pan zoom', scheduleSave);
                // The Development badges sit over the boxes and follow every redraw, pan and zoom.
                A.cy.on('render', A.development.scheduleBadges);
            }

            function tapNode(evt) {
                ui.selectedEdge = null;
                ui.selected = evt.target.id();
                highlightNeighbourhood(evt.target);
                A.renderDetails();
                if (ui.view === 'deployment') openStep(evt.target.id());
                if (ui.view === 'pr' || ui.prTab) openTappedChange(evt.target.id());
            }

            /** A click on a step of a job opens the line it is written on. */
            function openStep(id) {
                const node = indexView(currentView()).byId.get(id);
                if (node && node.kind === 'step' && node.path) post('openFile', { path: node.path, line: node.line });
            }

            /** In the PR X-Ray a click on a file opens it (on its change when it has one). On the full map only the
             *  files of the change do: the others are read here first, and open with a double click as anywhere. */
            function openTappedChange(id) {
                const shown = currentView();
                const node = shown && shown.nodes.find(function(n) { return n.id === id; });
                if (!node || !node.path || (node.kind !== 'file' && node.kind !== 'doc')) return;
                const pr = ui.payload && ui.payload.pr;
                const inChange = ui.view === 'pr' || (pr && pr.files.some(function(f) { return f.path === node.path; }));
                if (inChange) openPRFile(node.path);
            }

            function tapEdge(evt) {
                const e = evt.target;
                ui.selected = null;
                ui.selectedEdge = { view: ui.view, functional: currentView()?.id === 'functional', inferred: e.hasClass('inference'),
                                    source: e.data('source'), target: e.data('target'),
                                    kind: e.data('kind') || 'uses', label: e.data('label') || '', evidence: e.data('evidence') || [] };
                A.cy.edges().removeClass('faded hot'); A.cy.edges().not(e).addClass('faded'); e.addClass('hot');
                A.renderDetails();
                if (ui.view !== 'code' && !ui.selectedEdge.functional && ui.selectedEdge.kind !== 'related') post('explainEdge', { view: ui.view, source: ui.selectedEdge.source, target: ui.selectedEdge.target,
                                      kind: ui.selectedEdge.kind, label: ui.selectedEdge.label || undefined });
            }

            /** The Book draws the AI's related links only for the selected box: added here when a
             *  box is selected, removed when the selection goes, without laying the graph out again. */
            function showRelated(selectedId) {
                if (!A.cy) return;
                A.cy.remove(A.cy.edges('.related-live'));
                if (!isBook() || !selectedId) return;
                const view = currentView(); if (!view) return;
                const added = relatedEdges(view, selectedId);
                if (added.length) A.cy.add(added);
            }

            /** The related links of the selected box, lifted to the boxes that are drawn, each pair once. */
            function relatedEdges(view, selectedId) {
                const idx = indexView(view);
                const expanded = ui.expanded[stateKey()];
                const seen = new Set();
                const added = [];
                view.edges.forEach(function(e) {
                    if (e.kind !== 'related' || !idx.byId.has(e.source) || !idx.byId.has(e.target)) return;
                    const s = representative(e.source, idx, expanded), t = representative(e.target, idx, expanded);
                    if (!joinsSelection(s, t, selectedId)) return;
                    const key = s + '→' + t;
                    if (seen.has(key)) return;
                    seen.add(key);
                    added.push({ group: 'edges', data: { id: 'rl:' + key, source: s, target: t, weight: e.weight || 1, label: '', kind: 'related' }, classes: 'related-live' });
                });
                return added;
            }

            function joinsSelection(s, t, selectedId) {
                if (!s || !t || s === t || (s !== selectedId && t !== selectedId)) return false;
                return !!A.cy.getElementById(s).length && !!A.cy.getElementById(t).length;
            }

            function highlightNeighbourhood(node) {
                showRelated(node ? node.id() : null);
                A.cy.edges().removeClass('faded hot incoming outgoing');
                A.cy.nodes().removeClass('contextDim');
                // In Code all the links at once say nothing: they appear for the box that is selected.
                // The opened box of the Code view is the whole picture: the lines of all its parts at once say nothing either.
                const whole = ui.view === 'code' && node && node.length && node.id() === ui.drill[stateKey()];
                if (!node || !node.length || whole) { if (ui.view === 'code') A.cy.edges().addClass('faded'); return; }
                // Of an opened part of the Logical view only the main links: all links of all its boxes at once are a tangle.
                const all = node.union(node.descendants()).connectedEdges();
                const connected = all;
                A.cy.edges().not(connected).addClass('faded');
                connected.addClass('hot');
                if (ui.view !== 'code' && ui.view !== 'logical') return;
                const family = node.union(node.descendants());
                connected.filter(e => family.contains(e.source())).addClass('outgoing');
                connected.filter(e => family.contains(e.target())).addClass('incoming');
                const related = family.union(connected.connectedNodes());
                A.cy.nodes().not(related.union(related.ancestors())).addClass('contextDim');
            }

            /** Double-click: expand/collapse containers, open files and documents. */
            /** While the analysis builds the Logical view, open the subsystems that have parts,
             *  so the structure is seen growing — until the user opens or closes something. */
            function autoExpand(snap) {
                if (isBook()) expandBook(snap);
                else expandSubsystems(snap);
            }

            /** The Book: every part open, so all chapter blurbs are on one screen (top-level
             *  parts only for a big book); chapters stay closed until opened. */
            function expandBook(snap) {
                if (ui.userNavigated) return;
                const book = snap.views.find(function(v) { return v.id === 'docs'; });
                if (!book) return;
                // A small book shows its chapters at once; a larger one its parts, each with
                // its blurb — one double-click opens a part's chapters.
                const chapters = book.nodes.filter(function(n) { return n.kind === 'doc'; }).length;
                const parts = book.nodes.filter(function(n) { return n.kind === 'dir'; });
                if (chapters <= 20) parts.forEach(function(n) { ui.expanded.docs.add(n.id); });
            }

            function expandSubsystems(snap) {
                if (!ui.progress || ui.progress.steps < 2 || ui.view !== 'logical' || ui.userNavigated) return;
                const view = snap.views.find(function(v) { return v.id === 'logical'; });
                if (!view) return;
                const idx = indexView(view);
                idx.byId.forEach(function(n) {
                    if (isSubsystemWithParts(n, idx)) ui.expanded.logical.add(n.id);
                });
            }

            /** A top-level component that holds components, and not too much besides them. */
            function isSubsystemWithParts(n, idx) {
                if (n.kind !== 'component' || idx.byId.get(n.parent)?.kind === 'component') return false;
                const kids = (idx.children.get(n.id) || []).map(function(k) { return idx.byId.get(k); });
                const parts = kids.filter(function(k) { return k && k.kind === 'component'; }).length;
                return !!parts && kids.length - parts <= 40;
            }

            function activate(id, inspectContents = false) {
                ui.userNavigated = true;
                const view = currentView(); if (!view) return;
                const idx = indexView(view);
                const node = idx.byId.get(id); if (!node || A.development.isGhost(node)) return;
                if (node.reference) { /** @type {any} */ (window).architectureFocus(node.reference, 'logical'); return; }
                const kids = idx.children.get(id) || [];
                // Leaving the layered overview: keep the bands that were open on their own,
                // so opening one part does not hide the rest of the diagram — without dumping huge root sets.
                if (kids.length && !ui.expanded[stateKey()].size) {
                    const initial = expandedSet(idx);
                    if (ui.view === 'code' || initial.size <= 24) {
                        initial.forEach(open => ui.expanded[stateKey()].add(open));
                    }
                }
                if (!inspectContents && opensExplained(node)) {
                    post('openFile', { path: node.path, explain: true });
                    return;
                }
                if (kids.length) toggleContainer(id, idx);
                else openLeaf(node);
            }

            function opensExplained(node) {
                return (ui.view === 'logical' || ui.view === 'code') && node.kind === 'file' && node.path;
            }

            function toggleContainer(id, idx) {
                const expanded = ui.expanded[stateKey()];
                if (ui.drill[stateKey()] === id) ui.drill[stateKey()] = null;
                if (expanded.has(id)) collapse(id, idx); else { expanded.add(id); ui.focus[stateKey()] = id; }
                ui.selected = id;
                render(expanded.has(id) ? id : null);
            }

            /** A capability opens the source that implements it, where it is; the reader stays in this view. */
            function openImplementation(node) {
                const code = ui.payload.snapshot.views.find(v => v.id === 'code');
                const key = Array.isArray(node.implementations) ? node.implementations[0] : null;
                const hit = key && code ? indexView(code).byId.get(key) : null;
                if (!hit || !hit.path) return false;
                post('openFile', { path: hit.path, line: hit.line });
                return true;
            }

            function openLeaf(node) {
                if (node.kind === 'section') {
                    post('openFile', sectionTarget(node));
                } else if (node.kind === 'entity') {
                    post('openFile', entityTarget(node));
                } else if (node.kind === 'component' && openImplementation(node)) {
                    return;
                } else if (node.path && ['file', 'doc', 'moduleRef', 'component'].indexOf(node.kind) >= 0) {
                    post('openFile', { path: node.path });
                }
            }

            /** Open a file from the PR X-Ray: a changed one at its first change, in the change's
             *  own version (removed files as they were), any other one as it is. */
            function openPRFile(path) {
                const pr = ui.payload && ui.payload.pr;
                const f = pr && pr.files.find(function(x) { return x.path === path; });
                const first = f && !f.deleted && f.ranges && f.ranges[0];
                post('openFile', first ? { path: path, line: first[0], endLine: first[1] } : { path: path });
            }

            /** Where a Book section starts: its line, and its heading to find in a preview. */
            function sectionTarget(node) {
                const target = { path: node.path, find: node.anchor || node.name };
                if (node.line) target.line = node.line;
                return target;
            }

            /** Where an item of a file's contents is: its line (code) and its text (markdown). */
            function entityTarget(node) {
                const target = { path: node.path };
                if (node.line) target.line = node.line;
                if (node.anchor) target.find = node.anchor;
                return target;
            }

            function collapse(id, idx) {
                ui.userNavigated = true;
                const expanded = ui.expanded[stateKey()];
                (function walk(n) { expanded.delete(n); (idx.children.get(n) || []).forEach(walk); })(id);
                const node = idx.byId.get(id);
                ui.focus[stateKey()] = node && node.parent != null && expanded.has(node.parent) ? node.parent : null;
            }

            // ---------------------------------------------------------------- chrome
        })(window.MVArchitecture);
