        // X-Ray tab: node labels and the graph elements (boxes and links) of the view on screen.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                bookColor, bookImportance, bookText, changeFacts, codeViews, currentView, drawnNodes, indexView, isBook, isHidden, isPart,
                nodeDescription, overlayApplies, overlayColor, overlayFlag, overlayInfo, overlayRange, palette, prDependencyEdges,
                representative, requestRatings, roleColor, sizeArea, ui
            } = A;
            Object.assign(A, {
                ago, buildElements, expandedSet, formatCount, stateKey
            });

            function ago(unix) {
                const days = Math.max(0, Math.round((Date.now() / 1000 - unix) / 86400));
                if (days < 1) return 'today';
                if (days < 45) return days + (days === 1 ? ' day ago' : ' days ago');
                if (days < 540) return Math.round(days / 30) + ' months ago';
                return (days / 365).toFixed(1).replace('.0', '') + ' years ago';
            }

            function formatCount(n) { return n >= 1000 ? (n / 1000).toFixed(n >= 10000 ? 0 : 1) + 'k' : String(n); }

            /** Risk the PR analysis gave a component (PR X-Ray only). */
            function prImpact(node) {
                const a = (ui.view === 'pr' || ui.prTab) && ui.overlay === 'pr' && ui.payload.pr && ui.payload.pr.analysis;
                if (!a || node.kind !== 'component') return null;
                const id = node.id.replace(/^l:c:/, '');
                return a.impact.find(function(i) { return i.component === id; }) || null;
            }

            function cut(text, max, keep) { return text.length > max ? text.slice(0, keep) + '…' : text; }

            /** Long names (dated notes, generated files) are cut; the details panel has them whole. A file the change
             *  removes is marked in its name, so it cannot be taken for a live one. */
            function shortName(node, facts) {
                const name = cut(node.name || node.id, 40, 38);
                return facts && facts.removed ? '✕ ' + name : name;
            }

            /** A layer of the Code view: the first part of its summary and how many files it holds. */
            function layerLabel(label, node, fact) {
                const first = (node.summary || '').split(' · ')[0];
                if (first) label += '\n' + cut(first, 48, 46);
                if (node.files) label += '\n' + formatCount(node.files) + ' files';
                return fact ? label + '\n' + fact : label;
            }

            /** The Book's title of a document drawn as a file in another view, when it says more than the file name. */
            function bookTitle(node) {
                const book = bookText(node);
                if (!book || node.kind !== 'file' || !book.name) return null;
                if (book.name === node.name || book.name + '.md' === node.name) return null;
                return cut(book.name, 60, 58);
            }

            /** Every described box says what it is, under its name: a component's purpose, a folder's or file's AI
             *  description, a chapter's or section's annotation. Documents and their sections drawn in other views
             *  borrow the Book's texts. */
            function textLines(node, isBox) {
                const impact = prImpact(node);
                return [bookTitle(node), isBox || (node.kind === 'component' && (ui.view === 'logical' || node.id.startsWith('code:component:l:c:')))
                    ? null : nodeDescription(node), impact ? 'risk: ' + impact.risk : null].filter(Boolean);
            }

            function lineRange(node) {
                const lines = node.endLine && node.endLine !== node.line ? 'lines ' + node.line + '–' + node.endLine : 'line ' + node.line;
                return (node.change ? node.change + ' · ' : '') + lines;
            }

            function plural(count, shown, one, many) { return shown + (count === 1 ? one : many); }

            /** How much is inside: changes, items, chapters or files. */
            function countMeta(node) {
                if (node.kind === 'change') return lineRange(node);
                if (node.kind === 'changePart') return plural(node.files, node.files, ' change', ' changes');
                if (!node.files || ['file', 'doc', 'entity'].indexOf(node.kind) >= 0) return null;
                if (node.kind === 'collection' || node.kind === 'group') return plural(node.files, formatCount(node.files), ' item', ' items');
                if (currentView()?.id === 'functional') return plural(node.files, formatCount(node.files), ' capability', ' capabilities');
                return formatCount(node.files) + (isBook() && node.kind !== 'section' ? ' chapters' : ' files');
            }

            function locMeta(node) {
                return node.loc && !(isBook() && node.kind === 'section') ? formatCount(node.loc) + ' lines' : null;
            }

            function coverageMeta(info, brief) {
                if (!info || info.kind !== 'coverage' || info.total <= 1) return null;
                return Math.round(info.ratio * 100) + '% documented' + (info.stale && !brief ? ' · ' + info.stale + ' outdated' : '');
            }

            function lineDelta(removed, counts) { return removed ? 'removed −' + counts.dels : '+' + counts.adds + ' −' + counts.dels; }

            /** Line counts are the file's; parts and changes inside it do not repeat them. When another overlay
             *  colours the box, the change is still counted in its label. */
            function changeMeta(node, info, facts) {
                if (info && info.kind === 'pr') {
                    return info.changed && !isPart(node) ? lineDelta(facts && facts.removed, info) : null;
                }
                return facts ? lineDelta(facts.removed, facts) : null;
            }

            function testsMeta(node, info) {
                if (!info.sources) return null;
                return info.lineCoverage != null ? Math.round(info.lineCoverage * 100) + '% lines covered'
                                                 : info.tested + '/' + info.sources + ' tested';
            }
            function bugsMeta(node, info, brief) {
                if (!info.files) return null;
                if (node.kind === 'file') return info.fixes + ' bug-fix commits of ' + info.commits;
                if (!info.fixes) return 'no bug fixes';
                return brief ? 'worst file: ' + info.worst + ' fixes' : 'worst: ' + info.worstName + ' (' + info.worst + ' fixes)';
            }
            /** A box with several files is coloured by the middle one, so that is the age it names. */
            /** The age the colour shows. A box with several files shows its middle file, so it does not say "changed":
             *  its newest file is in the details. */
            function freshnessMeta(node, info) {
                if (!info.files) return null;
                return (info.files === 1 ? 'changed ' : 'mostly changed ') + ago(info.median);
            }
            function aiMeta(node, info) { return info.label ? (info.inherited ? 'contains ' : '') + info.label : null; }
            function complexityMeta(node, info, brief) {
                if (!info.files) return null;
                if (brief) return 'max ' + info.worst + (info.complexFns ? ' · ' + info.complexFns + ' complex' : '');
                return 'max ' + info.worst + (info.worstName ? ' in ' + info.worstName : '')
                    + (node.kind !== 'file' && info.complexFns ? ' · ' + info.complexFns + ' complex fns' : '');
            }
            const overlayMetas = new Map([
                ['tests', testsMeta], ['bugs', bugsMeta], ['freshness', freshnessMeta], ['ai', aiMeta], ['complexity', complexityMeta],
            ]);
            /** What the overlay says about a node; `brief` for a title, which has one short line for it. */
            function overlayMeta(node, info, brief) {
                const meta = info ? overlayMetas.get(info.kind) : null;
                return meta ? meta(node, info, brief) : null;
            }

            /** `isBox`: an opened container — its title sits above its children and stays short: its name and, under an
             *  overlay, what the overlay says about it (a longer title runs into the titles beside and above it). */
            function nodeLabel(node, info, isBox, facts) {
                const name = shortName(node, facts);
                const brief = isBox || node.kind === 'layer';
                const fact = coverageMeta(info, brief) || overlayMeta(node, info, brief);
                if (ui.view === 'code' && node.kind === 'layer' && !isBox) return layerLabel(name, node, fact);
                if (isBox && fact) return name + '\n' + fact;
                const meta = [countMeta(node), locMeta(node), node.tech, changeMeta(node, info, facts), fact]
                    .filter(Boolean);
                return [name].concat(textLines(node, isBox), meta.length ? [meta.join(' · ')] : []).join('\n');
            }

            // The Code view is a layered diagram: the layers of the flow are bands stacked
            // top to bottom, the cross-cutting ones stand as columns beside them (REQ-005).
            // Opening a part unfolds it inside its layer; the layers keep their places (BUG-085).
            const bandRoles = ['presentation', 'application', 'domain', 'data', 'other'];
            A.bandRoles = bandRoles;
            const crossRoles = ['integration', 'infrastructure', 'platform', 'tooling', 'tests'];
            A.crossRoles = crossRoles;
            // Above this many parts a layer stays a plain band: its contents are read by zooming in.
            const bandPartsLimit = 18;

            /** Which open parts and focus the shown view keeps: the full map of a change has its own, so that what is
             *  opened while reviewing a change does not open the same parts of the project's Logical or Structure view. */
            function stateKey() { return ui.prTab && ui.prFull ? 'prfull:' + ui.view : ui.view; }

            function expandedSet(idx) {
                const expanded = ui.expanded[stateKey()];
                if (expanded.size || ui.prTab || (ui.view !== 'code' && ui.view !== 'logical')) return expanded;
                const open = new Set();
                idx.byId.forEach(function(n) {
                    const kids = (idx.children.get(n.id) || []).length;
                    if (n.kind === 'layer' && kids && A.isTransparent(idx.byId.get(n.parent))) open.add(n.id);
                    if (n.kind === 'externalGroup' && kids && kids <= bandPartsLimit) open.add(n.id);
                });
                return open;
            }

            /** A described box is set in smaller type so its whole text fits: wider, and as tall as the wrapped lines.
             *  `grow` enlarges both sides (the Size overlay). */
            function nodeSize(label, described, grow) {
                const longest = label.split('\n').reduce(function(m, l) { return Math.max(m, l.length); }, 0);
                const perChar = described ? 5.4 : 6.6;
                const w = Math.min(described ? 340 : 260, Math.max(70, longest * perChar + 22)) * grow;
                const rows = label.split('\n').reduce(function(a, l) { return a + Math.max(1, Math.ceil((l.length * perChar) / Math.max(40, w - 24))); }, 0);
                return { w: w, tw: Math.max(40, w - 14), h: rowsHeight(rows, described) * grow };
            }
            function rowsHeight(rows, described) {
                if (rows > 2) return 12 + (described ? 11 : 12) * rows;
                return rows > 1 ? 38 : 26;
            }

            function riskColor(node, c) {
                const impact = prImpact(node);
                return impact ? { high: c.bad, medium: c.warn, low: c.ok }[impact.risk] : null;
            }

            function hash(text) {
                let value = 0;
                for (const character of text) value = (Math.imul(31, value) + character.charCodeAt(0)) >>> 0;
                return value;
            }

            // Stable across layouts and reloads. Each nested layer starts a new palette.
            function architectureColor(node, idx) {
                if (ui.view !== 'code' && ui.view !== 'logical') return roleColor[node.role] || '';
                let layer = node;
                while (layer && layer.kind !== 'layer' && !A.isTransparent(layer)) layer = idx.byId.get(layer.parent);
                const role = layer?.role || node.role || node.id;
                const known = Object.hasOwn(roleColor, role) && roleColor[role];
                const tint = node.kind === 'layer' ? 0 : (hash(node.id) % 31) - 15;
                if (known && /^#[0-9a-f]{6}$/i.test(known)) {
                    return known.replace(/[0-9a-f]{2}/gi, hex =>
                        Math.max(0, Math.min(255, parseInt(hex, 16) + tint)).toString(16).padStart(2, '0'));
                }
                return 'hsl(' + hash(role) % 360 + ',62%,' + (60 + tint) + '%)';
            }

            function nodeFill(node, info, scene) {
                const c = scene.colors;
                return riskColor(node, c) || overlayColor(info, c) || bookColor(bookImportance(node, scene.idx), c)
                    || architectureColor(node, scene.idx);
            }

            function flagValue(condition) { return condition ? 1 : 0; }

            // Without a change loaded there is nothing to tell apart: nothing is dimmed.
            function isDimmed(info) { return ui.overlay === 'pr' && ui.payload.pr && info && !info.changed; }

            // Keyword match not yet confirmed by the AI: drawn dashed.
            function isProvisional(info) { return info && info.kind === 'ai' && info.provisional && info.level > 0; }

            function nodeMarks(info, facts, isBox) {
                return {
                    dimmed: flagValue(isDimmed(info)),
                    // The change, whatever overlay colours the node: a halo (a container that is open shows it on its parts).
                    changed: flagValue(facts && !isBox),
                    removed: flagValue(facts && facts.removed),
                    provisional: flagValue(isProvisional(info)),
                    // "Only flagged": the top two levels of an AI filter, else anything not green/neutral.
                    flag: flagValue(overlayFlag(info)),
                };
            }

            /** Draft layers (REQ-004): based on source declarations until the code analysis names components. */
            function isDraftLayer(node) { return ui.view === 'code' && node.kind === 'layer' && !A.codeModelOf(ui.payload.snapshot); }

            function nodeClasses(node, isBox, expandable, described) {
                return [node.kind, isBox ? 'box' : 'leaf', expandable ? 'expandable' : '', described ? 'described' : '',
                    isDraftLayer(node) ? 'draft' : ''].join(' ');
            }

            function drawnParent(node, scene) {
                return node.parent != null && scene.drawnIds.has(node.parent) && scene.expanded.has(node.parent) ? node.parent : undefined;
            }

            function nodeElement(node, scene) {
                const kids = scene.idx.children.get(node.id) || [];
                const isBox = scene.expanded.has(node.id) && kids.some(id => scene.drawnIds.has(id));
                const info = scene.infos.get(node.id);
                const facts = changeFacts(node, scene.idx);
                const label = nodeLabel(node, info, isBox, facts);
                // An opened container is as large as its parts.
                const area = isBox ? 1 : sizeArea(info);
                const described = !isBox && !!nodeDescription(node);
                const expandable = kids.length && !isBox;
                const data = Object.assign(
                    { id: node.id, parent: drawnParent(node, scene), label: label, kind: node.kind, role: node.role || '', area: area },
                    nodeSize(label, described, Math.sqrt(area)),
                    { fill: nodeFill(node, info, scene) },
                    nodeMarks(info, facts, isBox),
                    A.development.nodeData(node),
                    { expandable: expandable ? 1 : 0 });
                return { group: 'nodes', data: data, classes: nodeClasses(node, isBox, expandable, described) };
            }

            /** The people the system serves: the layered diagram has them above the top band, as the classic diagram
             *  does, also while parts are open. They are a caption, not a part of the model. */
            function actorsElement() {
                return { group: 'nodes', data: { id: 'code:actors', label: 'Users', kind: 'actors',
                    w: 260, tw: 240, h: 30, area: 1, fill: '', dimmed: 0, provisional: 0, flag: 0, expandable: 0 }, classes: 'actors leaf' };
            }

            /** The links a shown change adds or removes, in the views that do not already have them. */
            function changeEdges() {
                if (ui.view === 'pr') return [];
                const shown = (overlayApplies() && ui.overlay === 'pr') || (ui.prTab && ui.payload.pr && codeViews[ui.view]);
                return shown ? prDependencyEdges(ui.view === 'logical' ? 'l:f:' : 'm:') : [];
            }

            function mergeEdge(cur, e) {
                cur.weight += e.weight || 1;
                if (e.evidence && !e.source.startsWith('code:d:') && !e.source.startsWith('behavior:')) cur.inferred = true;
                if (!cur.label && e.label) cur.label = e.label;
                if (e.evidence && cur.evidence.indexOf(e.evidence) < 0 && cur.evidence.length < 20) cur.evidence.push(e.evidence);
            }

            function newEdge(key, source, target, e) {
                return { id: 'e:' + key, source: source, target: target, weight: e.weight || 1, label: e.label || '', kind: e.kind,
                         inferred: !!e.evidence && !e.source.startsWith('code:d:') && !e.source.startsWith('behavior:'), evidence: e.evidence ? [e.evidence] : [] };
            }

            /** Lifts a file-level link to the drawn nodes and folds it into the links between the same two. */
            function addEdge(agg, e, scene) {
                const s = representative(e.source, scene.idx, scene.expanded), t = representative(e.target, scene.idx, scene.expanded);
                if (!s || !t || s === t || !scene.drawnIds.has(s) || !scene.drawnIds.has(t)) return;
                // Related sections the AI found are many; they are drawn for the selected box only
                // (`showRelated`), so the overview shows the authors' links and stays readable.
                if (e.kind === 'related') return;
                const key = s + '→' + t + (e.kind === 'added' || e.kind === 'removed' ? '|' + e.kind : '');
                const cur = agg.get(key);
                if (cur) mergeEdge(cur, e);
                else agg.set(key, newEdge(key, s, t, e));
            }

            // In the Logical view every part draws this many of its strongest links until it is selected.
            const strongestLinks = 2;

            /** Tests and documents reach into every part, and every part uses libraries: such links say nothing about how the
             *  system is built. */
            function isSupport(id, idx) {
                for (let n = idx.byId.get(id); n; n = idx.byId.get(n.parent)) {
                    if (n.role === 'tests' || n.role === 'docs' || n.kind === 'externalGroup') return true;
                }
                return false;
            }

            /** The Logical view draws one line for each pair of parts, with the number of links both ways; an arrow at each end
             *  that is used. When there are more lines than parts, only the strongest of each part are drawn. The others are
             *  `quiet`: they appear when a part is selected. The `reverse` half of a pair is never drawn, only counted. */
            function summarizeLinks(edges, idx) {
                const pairs = new Map();
                edges.forEach(function(e) {
                    if (e.kind === 'added' || e.kind === 'removed') return;
                    const key = [e.source, e.target].sort().join('↔');
                    if (!pairs.has(key)) pairs.set(key, []);
                    pairs.get(key).push(e);
                });
                const lines = Array.from(pairs.values(), function(both) {
                    both.sort(function(a, b) { return b.weight - a.weight; });
                    if (both.length > 1) { both[0].both = 1; both[1].reverse = true; }
                    both[0].links = both.reduce(function(sum, e) { return sum + e.weight; }, 0);
                    both[0].quiet = isSupport(both[0].source, idx) || isSupport(both[0].target, idx);
                    return both[0];
                }).filter(function(e) { return !e.quiet; }).sort(function(a, b) { return b.links - a.links; });
                const linesOf = new Map();
                const weak = lines.filter(function(e) {
                    const ranks = [e.source, e.target].map(function(id) {
                        linesOf.set(id, (linesOf.get(id) || 0) + 1);
                        return linesOf.get(id);
                    });
                    return Math.min.apply(null, ranks) > strongestLinks;
                });
                if (lines.length > linesOf.size) weak.forEach(function(e) { e.quiet = true; });
            }

            function edgeElements(view, scene) {
                const agg = new Map();
                view.edges.concat(changeEdges()).forEach(function(e) { addEdge(agg, e, scene); });
                if (ui.view === 'logical' || ui.view === 'code') summarizeLinks(Array.from(agg.values()), scene.idx);
                // The layout cannot draw a line from a box to what stands inside it: one such line leaves every box of
                // the picture on the same spot.
                const parents = new Map(scene.drawn.map(function(n) { return [n.id, n.parent]; }));
                const within = function(node, box) {
                    for (let p = parents.get(node), seen = 0; p && seen < 100; p = parents.get(p), seen++) if (p === box) return true;
                    return false;
                };
                agg.forEach(function(e, key) { if (within(e.source, e.target) || within(e.target, e.source)) agg.delete(key); });
                // A dependency with a citation is the AI's inference; one without is a scanner fact (REQ-004).
                return Array.from(agg.values(), function(e) {
                    return { group: 'edges', data: Object.assign(e, A.development.edgeData(e.source, e.target)), classes: [e.inferred ? 'inference' : '', e.quiet ? 'quiet' : '', e.reverse ? 'reverse' : ''].join(' ') };
                });
            }

            const overviewLimit = 18;
            const overviewWeights = new WeakMap();

            function topLevel(node, idx) {
                let parent = idx.byId.get(node.parent);
                while (parent && !A.isTransparent(parent)) {
                    node = parent;
                    parent = idx.byId.get(node.parent);
                }
                return node.id;
            }

            // Rank the live component cards by actual cross-component links, once per snapshot.
            function componentWeights(view, idx) {
                if (overviewWeights.has(view)) return overviewWeights.get(view);
                const roots = new Map(), weights = new Map();
                idx.byId.forEach(function(node) { roots.set(node.id, topLevel(node, idx)); });
                view.edges.forEach(function(edge) {
                    const source = roots.get(edge.source), target = roots.get(edge.target);
                    if (!source || !target || source === target || isSupport(source, idx) || isSupport(target, idx)
                        || source === 'l:c:_other' || target === 'l:c:_other') return;
                    weights.set(source, (weights.get(source) || 0) + (edge.weight || 1));
                    weights.set(target, (weights.get(target) || 0) + (edge.weight || 1));
                });
                overviewWeights.set(view, weights);
                return weights;
            }

            // The Code view shows this many parts of a layer in the flow, of a layer beside it, of an opened part,
            // and of the parts that stand in no layer. The largest come first; opening the layer shows the rest.
            const codeLimits = { band: 10, column: 6, opened: 48, loose: 12 };

            /** The Code view clips inside each box rather than over the whole picture: every layer keeps its own
             *  parts, so no layer is drawn as an empty frame because another one has many (the overview told nothing). */
            function boundedCode(drawn, idx) {
                const ids = new Set(drawn.map(n => n.id));
                const drill = ui.drill[stateKey()];
                const marked = n => A.development && A.development.ready?.() && A.development.mark?.(n.id) ? 1 : 0;
                const wanted = new Set();
                [ui.focus[stateKey()], ui.selected].forEach(function(id) {
                    for (let n = idx.byId.get(id); n; n = idx.byId.get(n.parent)) wanted.add(n.id);
                });
                const rank = (a, b) => (wanted.has(b.id) ? 1 : 0) - (wanted.has(a.id) ? 1 : 0) || marked(b) - marked(a)
                    || (b.files || 0) - (a.files || 0) || (b.loc || 0) - (a.loc || 0) || a.id.localeCompare(b.id);
                const children = new Map();
                drawn.forEach(function(n) {
                    const parent = ids.has(n.parent) ? n.parent : null;
                    if (!children.has(parent)) children.set(parent, []);
                    children.get(parent).push(n);
                });
                const limitOf = function(node) {
                    if (node.id === drill || node.kind !== 'layer') return codeLimits.opened;
                    return crossRoles.indexOf(node.role) >= 0 ? codeLimits.column : codeLimits.band;
                };
                const kept = new Set();
                let clipped = false;
                const keep = function(node) {
                    kept.add(node.id);
                    const kids = (children.get(node.id) || []).sort(rank);
                    const limit = limitOf(node);
                    if (kids.length > limit) clipped = true;
                    kids.slice(0, limit).forEach(keep);
                };
                const roots = (children.get(null) || []).sort(rank);
                const loose = roots.filter(n => !drill && n.kind !== 'layer' && n.kind !== 'externalGroup');
                if (loose.length > codeLimits.loose) clipped = true;
                const dropped = new Set(loose.slice(codeLimits.loose).map(n => n.id));
                roots.filter(n => !dropped.has(n.id)).forEach(keep);
                A.overviewClipped = clipped;
                return drawn.filter(n => kept.has(n.id));
            }

            // This is a viewport limit only. Navigation and the source model still see every node.
            function boundedNodes(drawn, view, idx) {
                const drill = ui.drill[stateKey()];
                if (drill && idx.byId.has(drill)) {
                    const inside = new Set([drill]);
                    drawn = drawn.filter(n => {
                        if (inside.has(n.parent)) inside.add(n.id);
                        return inside.has(n.id);
                    });
                }
                if (ui.view === 'code' && !ui.prTab) {
                    if (!ui.onlyFlagged) return boundedCode(drawn, idx);
                    A.overviewClipped = false;
                    return drawn;
                }
                const modern = view.id === 'functional';
                const baseBudget = modern ? Math.max(24, Math.min(64, Math.floor(A.cy.width() * A.cy.height() / 26000))) : overviewLimit;
                const visible = new Set(drawn.map(n => n.id));
                const roots = drawn.filter(n => !visible.has(n.parent));
                // The applications of the project are all shown: a map that leaves one out is wrong.
                const applications = !drill && roots.some(n => n.id.startsWith('behavior:app:'));
                const budget = applications ? baseBudget + roots.length : baseBudget;
                A.overviewClipped = !ui.prTab && !ui.onlyFlagged && ui.view === 'logical' && drawn.length > budget;
                if (!A.overviewClipped) return drawn;
                const kept = new Set();
                const scope = ui.focus[stateKey()];
                const focus = visible.has(scope) ? scope : null;
                const focusPath = (id, limit) => {
                    const chain = [];
                    for (let n = idx.byId.get(id); n; n = idx.byId.get(n.parent)) {
                        if (visible.has(n.id)) chain.push(n.id);
                    }
                    if (limit != null && kept.size + chain.filter(c => !kept.has(c)).length > limit) return;
                    for (const cid of chain) kept.add(cid);
                };
                focusPath(focus);
                focusPath(ui.selected);
                const add = (nodes, limit) => {
                    for (const node of nodes) {
                        if (kept.size >= limit) break;
                        kept.add(node.id);
                    }
                };
                // Prioritize WIP-marked nodes when Development mode is active so active work is never clipped away.
                if (A.development && typeof A.development.ready === 'function' && A.development.ready()
                    && typeof A.development.mark === 'function') {
                    for (const node of drawn) {
                        if (A.development.mark(node.id)) focusPath(node.id, budget);
                    }
                }
                const children = new Map();
                for (const node of drawn) {
                    if (!children.has(node.parent)) children.set(node.parent, []);
                    children.get(node.parent).push(node);
                }
                const rankChild = (a, b) => {
                    const aw = (A.development && typeof A.development.mark === 'function' && A.development.mark(a.id)) ? 1 : 0;
                    const bw = (A.development && typeof A.development.mark === 'function' && A.development.mark(b.id)) ? 1 : 0;
                    if (aw !== bw) return bw - aw;
                    const ac = (idx.children.get(a.id) || []).length, bc = (idx.children.get(b.id) || []).length;
                    return (b.files || 0) - (a.files || 0) || bc - ac || a.id.localeCompare(b.id);
                };
                for (const group of children.values()) group.sort(rankChild);
                if (focus) add(children.get(focus) || [], budget);

                if (ui.view === 'logical') {
                    const weights = componentWeights(view, idx);
                    roots.sort((a, b) => (weights.get(b.id) || 0) - (weights.get(a.id) || 0)
                        || (b.files || 0) - (a.files || 0)
                        || (idx.children.get(b.id) || []).length - (idx.children.get(a.id) || []).length
                        || a.id.localeCompare(b.id));
                    add(roots.filter(n => n.id === 'l:c:_other'), budget);
                    // Keep root count readable so each visible group shows multiple children instead of 1 child each.
                    const maxRoots = modern && !drill && !applications && roots.length > 10
                        ? Math.min(12, Math.max(4, Math.floor(budget / 3)))
                        : Math.min(roots.length, Math.max(1, budget - (focus ? 8 : 0)));
                    add(roots, Math.min(kept.size + maxRoots, budget));
                } else {
                    add(roots, Math.min(Math.floor(budget / 2), budget - (focus ? 8 : 0)));
                }
                // Preserve explicitly expanded paths without letting a large expanded set blow past budget.
                const opened = ui.expanded[stateKey()];
                const openLimit = Math.min(budget, Math.max(kept.size, Math.floor(budget * 0.75)));
                for (const id of opened) {
                    if (kept.size >= openLimit) break;
                    if (visible.has(id)) focusPath(id, openLimit);
                }
                // Distribute child slots round-robin across kept containers so no single huge group starves siblings.
                // Next to the applications, what only documents claim stays one closed box until it is opened.
                const claimed = id => applications && idx.byId.get(id)?.name === 'Documented features';
                const containers = Array.from(kept).filter(id => (children.get(id) || []).length && !claimed(id));
                let round = 0, progressed = true;
                while (kept.size < budget && progressed) {
                    progressed = false;
                    for (const id of containers) {
                        if (kept.size >= budget) break;
                        const list = children.get(id) || [];
                        if (round < list.length) {
                            kept.add(list[round].id);
                            progressed = true;
                        }
                    }
                    round++;
                }
                add(roots, budget);
                return drawn.filter(n => kept.has(n.id));
            }

            /** What every box of one drawing is built from: the nodes on screen, what the overlay says about each, and
             *  for the Size and Freshness overlays the range of those facts (the boxes are compared with each other). */
            function sceneOf(idx, expanded, drawn) {
                const drawnIds = new Set(drawn.map(function(n) { return n.id; }));
                const infos = new Map(drawn.map(function(n) { return [n.id, overlayInfo(n, idx)]; }));
                // An opened container is drawn as a frame around its parts; the parts are what is compared.
                const leaves = drawn.filter(function(n) {
                    return !(expanded.has(n.id) && (idx.children.get(n.id) || []).some(function(id) { return drawnIds.has(id); }));
                });
                ui.overlayRange = overlayRange(leaves.map(function(n) { return infos.get(n.id); }));
                return { idx: idx, expanded: expanded, drawn: drawn, drawnIds: drawnIds, infos: infos, colors: palette() };
            }

            function buildElements() {
                const view = currentView();
                if (!view) { A.overviewClipped = false; return []; }
                if (ui.view === 'deployment' && !ui.prTab) { A.overviewClipped = false; return deploymentElements(view); }
                const idx = indexView(view);
                const expanded = expandedSet(idx);
                const drawn = boundedNodes(drawnNodes(idx, expanded).filter(n => !isHidden(n, idx)), view, idx);
                requestRatings(idx, drawn);
                const scene = sceneOf(idx, expanded, drawn);
                const elements = drawn.map(function(node) { return nodeElement(node, scene); });
                if (ui.view === 'code' && !ui.drill.code && drawn.some(function(n) { return n.kind === 'layer'; })) elements.push(actorsElement());
                edgeElements(view, scene).forEach(function(edge) { elements.push(edge); });
                if (ui.onlyFlagged && !ui.prTab && overlayApplies() && ui.overlay !== 'size') return keepFlagged(elements, scene.colors);
                return elements;
            }

            /** The Deployment picture is always whole: every way of shipping with its steps, and what runs. The
             *  modules that run in a box are listed in its card instead of being drawn. */
            function deploymentElements(view) {
                const idx = indexView(view);
                const drawn = view.nodes.filter(function(n) { return n.kind !== 'root' && n.kind !== 'moduleRef'; });
                const scene = sceneOf(idx, new Set(drawn.map(function(n) { return n.id; })), drawn);
                requestRatings(idx, drawn.filter(function(n) { return n.kind !== 'step'; }));
                const elements = drawn.map(function(node) { return A.deploymentNode(node, nodeElement(node, scene), scene); });
                edgeElements(view, scene).forEach(function(edge) {
                    edge.data.label = cut(edge.data.label, 24, 23);
                    elements.push(edge);
                });
                return elements.concat(A.deploymentHeadings(drawn, view.edges));
            }

            /** "Only flagged": drop leaves the overlay leaves neutral or green, then empty containers. */
            function keepFlagged(elements, c) {
                const nodes = elements.filter(function(e) { return e.group === 'nodes'; });
                const flagged = new Set(nodes.filter(function(e) {
                    return e.classes.indexOf('box') < 0 && e.data.flag === 1;
                }).map(function(e) { return e.data.id; }));
                const parentOf = new Map(nodes.map(function(e) { return [e.data.id, e.data.parent]; }));
                const keep = new Set(flagged);
                flagged.forEach(function(id) { let p = parentOf.get(id); while (p) { keep.add(p); p = parentOf.get(p); } });
                return elements.filter(function(e) {
                    return e.group === 'nodes' ? keep.has(e.data.id) : keep.has(e.data.source) && keep.has(e.data.target);
                });
            }
        })(window['MVArchitecture']);
