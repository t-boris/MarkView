        // X-Ray tab: the Development view. Its toggle is one per open project and lives in Swift; Swift pushes the
        // state of the session for this tab with window.setDevelopmentState(root, state): the marks of the elements
        // (by element id), the removed elements kept as ghosts (by view), the files that differ with their details,
        // and the Organism's diff of the session. This script draws the controls, the notice strip, the marks on the
        // graph (through the hooks the element, style and legend scripts call) and the badges over it. The details
        // panel is markview-architecture-development-panel.js.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const { el, post, ui } = A;
            const controls = {
                toggle: /** @type {HTMLInputElement} */ (document.getElementById('arch-dev-on')),
                restart: document.getElementById('arch-dev-restart'),
                since: document.getElementById('arch-dev-since'),
                strip: document.getElementById('arch-dev-strip'),
                badges: document.getElementById('arch-dev-badges'),
            };
            const statusNames = { added: 'Added', modified: 'Modified', removed: 'Removed' };
            /** A state pushed for a folder the page does not show yet: taken when its X-Ray arrives. */
            let pending = null;
            /** The ghosts the graph on screen was built with. */
            let drawnGhosts = '';
            let badgeFrame = 0;
            const ghosted = new WeakMap();
            /** The last state as text: the same state pushed again changes nothing on the page. */
            let lastState = '';
            let organismRevision = 0;
            const organismStates = new WeakMap();
            const organismMarkSets = new WeakMap();

            A.development = {
                adopt, edgeData, isGhost, legend, mark, markProcess, nodeData, organismMarks, organismState, placeBadges, ready,
                reduced, rendered, scheduleBadges, state, statusNames, time, withGhosts
            };

            /** The session's state while the view is on, else null. */
            function state() { return ui.development && ui.development.on ? ui.development : null; }
            /** The state once the baseline is taken, else null. */
            function ready() { const s = state(); return s && s.ready ? s : null; }
            function mark(id) { const s = ready(); return s ? s.marks[id] || null : null; }
            function isGhost(node) { return !!(node && node.devGhost); }
            function time(seconds) { return new Date(seconds * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }); }

            /** The tab has a change colouring of its own (a pull request or a comparison): the Development view then adds
             *  only its dimming and its badges, and the comparison keeps its colours. */
            function reduced() {
                return !!(ui.payload && ui.payload.pr && (ui.prTab || (A.overlayApplies() && ui.overlay === 'pr')));
            }

            // ------------------------------------------------------------ state from Swift

            window['setDevelopmentState'] = function(root, next) {
                if (!ui.payload || (ui.payload.root || '') !== root) { pending = { root: root, state: next }; return; }
                pending = null;
                const text = JSON.stringify(next);
                if (text === lastState && ui.development) return;
                lastState = text;
                ui.development = next;
                organismRevision += 1;
                apply();
            };

            /** Called when an X-Ray is shown: a state that arrived before it belongs to it now; another folder's does not. */
            function adopt() {
                const root = (ui.payload && ui.payload.root) || '';
                if (pending && pending.root === root) { ui.development = pending.state; lastState = JSON.stringify(pending.state); pending = null; }
                else if (ui.developmentRoot !== root) { ui.development = null; lastState = ''; }
                ui.developmentRoot = root;
                renderControls();
                renderStrip();
            }

            function needsRenderForMarks() {
                const s = ready();
                if (!s || !A.cy || (ui.view !== 'code' && ui.view !== 'functional')) return false;
                const view = A.currentView();
                if (!view || typeof A.drawnNodes !== 'function' || typeof A.indexView !== 'function') return false;
                const idx = A.indexView(view);
                return A.drawnNodes(idx, ui.expanded).some(function(node) {
                    return !!s.marks[node.id] && !A.cy.getElementById(node.id).length;
                });
            }

            function apply() {
                renderControls();
                renderStrip();
                if (ui.view === 'process') { if (A.process) A.process.render(ui.payload); return; }
                if (ui.view === 'living') return;
                if (ui.view === 'organism') { if (A.organism) A.organism.render(ui.payload); return; }
                if (!A.cy || !ui.payload || !ui.payload.snapshot) return;
                if (ghostSignature() !== drawnGhosts || needsRenderForMarks()) A.render(); else A.restyle();
            }

            // ------------------------------------------------------------ controls and the notice strip

            function inProgressText(s) {
                const count = s.counts.inScope;
                if (!count) return '';
                const active = s.files.some(function(f) { return f.detail.active; });
                return ' · ' + count + (count === 1 ? ' file' : ' files') + ' in progress' + (active ? ' · changing now' : '');
            }

            function renderControls() {
                const s = state();
                controls.toggle.checked = !!s;
                controls.toggle.parentElement.classList.toggle('on', !!s);
                controls.restart.hidden = !s;
                controls.since.hidden = !s;
                if (!s) { controls.since.textContent = ''; return; }
                controls.since.textContent = s.ready ? 'Baseline ' + time(s.startedAt) + inProgressText(s) : 'Taking the session baseline…';
                controls.since.title = 'The Development session compares the files with what they were at ' + time(s.startedAt)
                    + '. Only “Start over” takes a new baseline.';
                controls.since.classList.toggle('is-active', !!s.ready && s.files.some(function(f) { return f.detail.active; }));
            }

            function stripText(strong, text) {
                const b = document.createElement('b'); b.textContent = strong;
                controls.strip.appendChild(b);
                controls.strip.appendChild(document.createTextNode(' ' + text));
            }

            /** What the view says when it marks nothing here: it is still reading, nothing is in progress anywhere, or
             *  the changes are outside this tab's scope, with the way to the whole project. */
            function renderStrip() {
                const s = state();
                const strip = controls.strip;
                strip.textContent = '';
                strip.hidden = !s || (s.ready && s.counts.inScope > 0);
                if (strip.hidden) return;
                if (!s.ready) { stripText('Taking the session baseline…', 'The files of the project are being read.'); return; }
                if (!s.counts.project) {
                    stripText('No development in progress.', 'Nothing differs from the session baseline taken at ' + time(s.startedAt)
                        + '. Changes will appear here on their own.');
                    return;
                }
                const n = s.counts.project - s.counts.inScope;
                stripText(n + (n === 1 ? ' change' : ' changes') + ' outside this scope.', 'Nothing shown in this tab differs from the session baseline.');
                const all = document.createElement('button');
                all.className = 'arch-btn'; all.textContent = 'Show whole project';
                all.onclick = function() { post('developmentWholeProject'); };
                strip.appendChild(all);
            }

            controls.toggle.addEventListener('change', function() { post('developmentSet', { on: controls.toggle.checked }); });
            controls.restart.addEventListener('click', function() { post('developmentStartOver'); });

            // ------------------------------------------------------------ the graph: ghosts, marks, links

            function shownGhosts(view) {
                const s = ready();
                return s && view && !reduced() ? (s.ghosts[view.id] || []) : [];
            }

            function ghostKey(ghosts) { return ghosts.map(function(g) { return g.id + '<' + (g.parent || ''); }).join(','); }
            function ghostSignature() { return ui.view + '|' + ghostKey(shownGhosts(A.currentView())); }

            /** The graph was built: remember with which ghosts. */
            function rendered() { drawnGhosts = ghostSignature(); placeBadges(); }

            /** `view` with the elements removed since the baseline put back where they were. */
            function withGhosts(view) {
                const ghosts = shownGhosts(view);
                if (!ghosts.length) return view;
                const key = ghostKey(ghosts);
                const known = ghosted.get(view);
                if (known && known.key === key) return known.view;
                const ids = new Set(view.nodes.map(function(n) { return n.id; }));
                ghosts.forEach(function(g) { ids.add(g.id); });
                const nodes = ghosts.map(function(g) {
                    return { id: g.id, parent: g.parent && ids.has(g.parent) ? g.parent : null, kind: g.kind, name: '✕ ' + g.name,
                             path: g.path, devGhost: true };
                });
                const next = { id: view.id, nodes: view.nodes.concat(nodes), edges: view.edges };
                ghosted.set(view, { key: key, view: next });
                return next;
            }

            /** What a box shows of the session: its mark, or that it is the same as the baseline. */
            function nodeData(node) {
                const s = ready();
                if (!s) return { wip: 0, dev: '', devDimmed: 0 };
                const m = s.marks[node.id];
                if (!m) return { wip: 0, dev: '', devDimmed: 1 };
                return { wip: 1, dev: reduced() ? '' : m.status, devDimmed: 0 };
            }

            /** A link follows its ends: marked when either of them is, dimmed with the rest otherwise. */
            function edgeData(source, target) {
                const s = ready();
                if (!s) return { wip: 0, devDimmed: 0 };
                const marked = !!(s.marks[source] || s.marks[target]);
                return { wip: marked && !reduced() ? 1 : 0, devDimmed: marked ? 0 : 1 };
            }

            // ------------------------------------------------------------ badges over the graph

            function scheduleBadges() {
                if (badgeFrame) return;
                badgeFrame = requestAnimationFrame(function() { badgeFrame = 0; placeBadges(); });
            }

            function badgeText(m, node) {
                if (node.data('dev') === 'removed' && String(node.id()).indexOf('dev:ghost:') === 0) return 'Removed';
                const isFile = node.data('kind') === 'file' || node.data('kind') === 'doc';
                return reduced() || !isFile ? 'WIP' : 'WIP · ' + statusNames[m.status];
            }

            function dressBadge(badge, m, node) {
                const text = badgeText(m, node);
                badge.className = 'arch-dev-badge' + (m.active ? ' is-active' : '') + (text === 'Removed' ? ' is-removed' : '');
                const label = badge.querySelector('b');
                if (label.textContent !== text) label.textContent = text;
                badge.querySelector('u').hidden = !m.behind;
            }

            function newBadge(id) {
                const badge = document.createElement('span');
                badge.dataset.node = id;
                badge.appendChild(document.createElement('i'));
                badge.appendChild(document.createElement('b'));
                const behind = document.createElement('u');
                behind.textContent = 'data updating';
                behind.title = 'The analysis of this part is behind its files: what is shown inside it is the last successful analysis.';
                badge.appendChild(behind);
                controls.badges.appendChild(badge);
                return badge;
            }

            /** One badge per marked box on screen, at its top right corner; it moves with the graph. */
            function placeBadges() {
                const s = ready();
                const layer = controls.badges;
                const shown = s && A.cy && ui.view !== 'process' && ui.view !== 'organism' && ui.view !== 'living';
                const old = new Map(Array.prototype.map.call(layer.children, function(b) { return [b.dataset.node, b]; }));
                if (shown) A.cy.nodes().forEach(function(node) {
                    const m = s.marks[node.id()];
                    if (!m) return;
                    const badge = old.get(node.id()) || newBadge(node.id());
                    old.delete(node.id());
                    dressBadge(badge, m, node);
                    const box = node.renderedBoundingBox({ includeLabels: false, includeOverlays: false });
                    badge.classList.toggle('is-small', box.w < 70);
                    badge.style.transform = 'translate(' + Math.round(box.x2 - 4) + 'px,' + Math.round(box.y1 - 7) + 'px) translateX(-100%)';
                });
                old.forEach(function(badge) { badge.remove(); });
            }

            // ------------------------------------------------------------ the process map

            /** Marks the steps on screen of `scenario`: a step whose source is a differing file, and every group that
             *  holds one, carries the badge; the other steps are dimmed. */
            function markProcess(scenario) {
                const s = ready();
                const steps = document.querySelectorAll('#arch-process [data-process-node]');
                const files = new Map((s ? s.files : []).map(function(f) { return [f.local, f.detail]; }));
                const nodes = (scenario && scenario.graph && scenario.graph.nodes) || [];
                const marks = new Map();
                nodes.forEach(function(node) {
                    const own = (node.sources || []).map(function(src) { return files.get(src.path); }).filter(Boolean);
                    if (!own.length) return;
                    const seen = new Set();
                    for (let n = node; n && !seen.has(n.id); n = nodes.find(function(p) { return p.id === n.parent; })) {
                        seen.add(n.id);
                        const m = marks.get(n.id) || { active: false, behind: false };
                        m.active = m.active || own.some(function(d) { return d.active; });
                        m.behind = m.behind || own.some(function(d) { return d.behind; });
                        marks.set(n.id, m);
                    }
                });
                Array.prototype.forEach.call(steps, function(step) {
                    const m = s ? marks.get(step.dataset.processNode) : null;
                    step.classList.toggle('dev-dimmed', !!s && !m);
                    step.classList.toggle('dev-wip', !!m);
                    let badge = step.querySelector('.arch-dev-badge');
                    if (!m) { if (badge) badge.remove(); return; }
                    if (!badge) {
                        badge = document.createElement('span');
                        badge.appendChild(document.createElement('i'));
                        const label = document.createElement('b'); label.textContent = 'WIP';
                        badge.appendChild(label);
                        step.appendChild(badge);
                    }
                    badge.className = 'arch-dev-badge in-step' + (m.active ? ' is-active' : '');
                });
            }

            // ------------------------------------------------------------ the Organism

            /** Whether the Organism shows a colouring of its own: a revision comparison, a trace comparison or a trace. */
            function organismOwnColouring(st) { return !!(st.revisionDiff || st.comparison || st.activeRecording); }

            /** What the Organism marks of the session on the model it shows: the modules, the channels and the exchanges
             *  with the outside that are derived from a differing file, each moving while such a file just changed.
             *  Everything else is dimmed. `reduced` says the Organism shows a colouring of its own, which it keeps. Null
             *  while the view is off. The marks follow the files at once: they need no analysis of the Organism. */
            function organismMarks(st) {
                const s = ready();
                if (!s || !st || !st.model) return null;
                const known = organismMarkSets.get(st);
                if (known && known.revision === organismRevision) return known;
                const files = new Map(s.files.map(function(f) { return [f.detail.path, f.detail]; }));
                const marks = { revision: organismRevision, reduced: organismOwnColouring(st), startedAt: s.startedAt,
                                modules: new Map(), vessels: new Map(), exchanges: new Map() };
                function add(map, id, path) {
                    const detail = path && files.get(path);
                    if (!detail || !id) return;
                    const mark = map.get(id) || { active: false };
                    mark.active = mark.active || !!detail.active;
                    map.set(id, mark);
                }
                (st.model.files || []).forEach(function(f) { add(marks.modules, f.moduleId, f.filePath); });
                // A file the model does not hold (removed, or added since the Organism was analysed) is placed by the session's own diff.
                ((s.organism && s.organism.files) || []).forEach(function(f) { add(marks.modules, f.moduleId, f.filePath); });
                const anatomy = st.model.anatomy || {};
                const channels = new Map((anatomy.channels || []).map(function(c) { return [c.vesselId, c]; }));
                (st.model.moduleVessels || []).forEach(function(v) {
                    const channel = channels.get(v.id);
                    const sources = channel && channel.flowingElements && channel.flowingElements.length ? channel.flowingElements : (v.evidence || []);
                    sources.forEach(function(e) { add(marks.vessels, v.id, e.sourceFilePath); add(marks.vessels, v.id, e.targetFilePath); });
                });
                (anatomy.externalExchanges || []).forEach(function(x) {
                    (x.evidence || []).forEach(function(e) { add(marks.exchanges, x.id, e.filePath); });
                });
                organismMarkSets.set(st, marks);
                return marks;
            }

            /** The Organism's state with the session's diff as its comparison, while the Development view is on, the
             *  diff is known and the Organism shows the working copy without a colouring of its own. It then draws the
             *  session like any comparison: changed organs shaded by their status, removed ones as ghosts. */
            function organismState(st) {
                const s = ready();
                if (!s || !s.organism || !st || organismOwnColouring(st)) return st;
                if (!(st.liveMode === true || (st.model && st.model.sourceKind === 'liveWorkspace'))) return st;
                const known = organismStates.get(st);
                if (known && known.revision === organismRevision) return known.state;
                const diff = Object.assign({}, s.organism, {
                    baseLabel: 'Session baseline ' + time(s.startedAt), targetLabel: 'now',
                    development: { revision: organismRevision, behind: !!s.organismBehind },
                });
                const state = Object.assign({}, st, { revisionDiff: diff });
                organismStates.set(st, { revision: organismRevision, state: state });
                return state;
            }

            // ------------------------------------------------------------ legend

            function legendItem(parent, color, text, cls) {
                const span = document.createElement('span');
                if (cls) span.className = cls;
                if (color) { const dot = document.createElement('i'); dot.style.background = color; span.appendChild(dot); }
                span.appendChild(document.createTextNode(text));
                parent.appendChild(span);
            }

            /** What the Development marks mean; on a tab with a comparison of its own, which baseline each mark refers to. */
            function legend(parent, c) {
                const s = ready();
                if (!s) return;
                const at = time(s.startedAt);
                if (reduced()) {
                    legendItem(parent, null, 'Two baselines:', 'arch-dev-legend-title');
                    legendItem(parent, c.info, 'colours and halo = the comparison shown (' + ui.payload.pr.source.title + ')');
                    legendItem(parent, c.warn, 'WIP badge and dimming = the Development session baseline of ' + at);
                } else {
                    legendItem(parent, null, 'Development (vs. the session baseline of ' + at + '):', 'arch-dev-legend-title');
                    legendItem(parent, c.warn, 'WIP badge = differs from the baseline');
                    legendItem(parent, c.line, 'dimmed = same as the baseline');
                    legendItem(parent, c.bad, '✕ dashed = removed since the baseline');
                }
                legendItem(parent, null, 'spinning ring = a file changed in the last 60 s', 'arch-muted');
                legendItem(parent, null, 'Changes in other git worktrees are not shown', 'arch-muted');
            }
        })(/** @type {any} */ (window).MVArchitecture);
