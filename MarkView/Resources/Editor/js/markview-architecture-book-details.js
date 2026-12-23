        // X-Ray tab: the Book's panel and the overlay report: what the book is, a box's place and cross-references, the ranking.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                addRow, ago, appendText, currentFilter, fileKey, isBook, isHidden, kindLabel, levelRank, linkButton,
                overlayApplies, post, ratingOf, ui, undescribedChapters
            } = A;
            Object.assign(A, { isUnder, renderBookLineage, renderBookOverview, renderBookRefs, renderDeleteFilter, renderDescribeChapter,
                renderInsightButton, renderReport });

            function isUnder(node, ancestorId, idx) {
                let cur = node.parent != null ? idx.byId.get(node.parent) : null;
                while (cur) { if (cur.id === ancestorId) return true; cur = cur.parent != null ? idx.byId.get(cur.parent) : null; }
                return false;
            }

            /** Nothing selected in the Book: what the book is, its size, and how much is annotated. */
            function renderBookOverview(d, view, idx, snap) {
                const root = view.nodes.find(function(n) { return n.kind === 'root'; });
                appendText(d, 'h4', '', root && root.name ? root.name : 'Book');
                if (root && root.summary) appendText(d, 'p', '', root.summary);
                renderAskBook(d);
                renderReport(d, view, idx);
                renderDeleteFilter(d);
                renderBookCounts(d, view, snap);
                renderAnnotationState(d, view, snap);
                const insight = linkButton('Recursive Insight of the book', function() { post('recursiveInsight', { path: '' }); }, 'arch-action');
                insight.title = 'A layered narrative of all the documents, to read and dive into level by level';
                d.appendChild(insight);
                appendText(d, 'p', 'arch-muted', 'Select a part, chapter or section for details. Double-click opens a chapter\'s sections; double-click a section to read it.');
            }

            /** Ask the book: the answer with its sources replaces this panel while it is open. */
            function renderAskBook(d) {
                const form = document.createElement('form'); form.className = 'temp-filter arch-ask';
                const input = document.createElement('input');
                input.placeholder = 'Ask the book, e.g. how are releases published?';
                input.style.width = '100%';
                form.appendChild(input);
                form.onsubmit = function(e) { e.preventDefault(); const text = input.value.trim(); if (text) A.askBook(text); };
                d.appendChild(form);
                appendText(d, 'p', 'arch-muted', 'A question gets an answer (what, why, how, where it comes from) with the sections it rests on; press Enter.');
            }

            /** The way to remove the AI filter on screen; the built-in importance filter stays. */
            function renderDeleteFilter(d) {
                const active = currentFilter();
                if (!active || active.id === 'importance') return;
                d.appendChild(linkButton('Delete filter "' + active.name + '"', function() {
                    post('deleteFilter', { id: active.id }); ui.overlay = 'none';
                }, 'arch-action'));
            }

            function renderBookCounts(d, view, snap) {
                const count = function(kind) { return view.nodes.filter(function(n) { return n.kind === kind; }).length; };
                const countText = function(kind) { const n = count(kind); return n ? String(n) : ''; };
                addRow(d, 'Parts', countText('dir'));
                addRow(d, 'Chapters', countText('doc'));
                addRow(d, 'Sections', countText('section'));
                addRow(d, 'Cross-references', crossReferenceText(view));
                addRow(d, 'Scanned', snap.scannedAt ? new Date(snap.scannedAt).toLocaleString() : '');
            }

            function crossReferenceText(view) {
                const links = view.edges.filter(function(e) { return e.kind === 'links'; }).length;
                const related = view.edges.filter(function(e) { return e.kind === 'related'; }).length;
                return links || related ? links + ' in the text' + (related ? ', ' + related + ' related (AI)' : '') : '';
            }

            function renderAnnotationState(d, view, snap) {
                const chapters = view.nodes.filter(function(n) { return n.kind === 'doc'; }).length;
                const left = undescribedChapters(view).length;
                if (chapters) addRow(d, 'AI annotations', (chapters - left) + ' of ' + chapters + ' chapters');
                if (!left) return;
                const b = linkButton(ui.payload.busy ? 'Annotating…' : 'Describe remaining chapters (' + left + ')', function() { post('describeBook', {}); }, 'arch-action');
                if (ui.payload.busy) b.disabled = true;
                d.appendChild(b);
                if (!snap.enrichedAt && !ui.payload.busy) {
                    appendText(d, 'p', 'arch-muted', 'Analyze annotates every chapter and section: what each says, how important it is, and what else to read.');
                }
            }

            /** Recursive Insight of a part (its folder) or a chapter (its document), from the panel. */
            function renderInsightButton(d, node) {
                if (!isBook() || node.path == null || (node.kind !== 'dir' && node.kind !== 'doc')) return;
                const b = linkButton(node.kind === 'dir' ? 'Recursive Insight of this part' : 'Recursive Insight of this chapter',
                    function() { post('recursiveInsight', { path: node.path }); }, 'arch-action');
                b.title = node.kind === 'dir' ? 'A layered narrative of this folder\'s documents, to dive into level by level'
                    : 'A layered narrative of this document, to dive into level by level';
                d.appendChild(b);
            }

            /** "In: part › chapter › section" above a Book node's summary; each step focuses it. */
            function renderBookLineage(d, node, idx) {
                const chain = [];
                let cur = node.parent != null ? idx.byId.get(node.parent) : null;
                while (cur && cur.kind !== 'root') { chain.unshift(cur); cur = cur.parent != null ? idx.byId.get(cur.parent) : null; }
                if (!chain.length) return;
                const row = document.createElement('div'); row.className = 'arch-badges';
                appendText(row, 'span', '', 'In:');
                chain.forEach(function(step, i) {
                    if (i) appendText(row, 'span', '', '›');
                    const b = linkButton(step.name, function() { /** @type {any} */ (window).architectureFocus(step.id, 'docs'); }, 'arch-link');
                    b.title = kindLabel(step) + (step.path ? ' · ' + step.path : '');
                    row.appendChild(b);
                });
                d.appendChild(row);
            }

            /** A chapter (or a section of one) without annotations yet: describe it now. */
            function renderDescribeChapter(d, node, idx) {
                let chapter = node;
                while (chapter && chapter.kind !== 'doc') chapter = chapter.parent != null ? idx.byId.get(chapter.parent) : null;
                if (!chapter) return;
                const describing = (ui.payload.describing || []).indexOf(chapter.id) >= 0;
                appendText(d, 'p', 'arch-muted', describing ? 'Describing…' : 'Not annotated by the AI yet.');
                if (!describing) {
                    const b = linkButton(ui.payload.busy ? 'Busy…' : 'Describe this chapter', function() { post('describeBook', { path: chapter.path }); }, 'arch-action');
                    if (ui.payload.busy) b.disabled = true;
                    d.appendChild(b);
                }
            }

            /** Cross-references of a Book node and everything inside it, both ways, from the
             *  view's own edges (so targets inside closed boxes are listed too). */
            function renderBookRefs(d, node, idx, view) {
                const refs = bookRefs(node, idx, view);
                renderRefList(d, idx, { title: 'Refers to', edges: refs.out, otherOf: function(e) { return e.target; } });
                renderRefList(d, idx, { title: 'Referred to by', edges: refs.into, otherOf: function(e) { return e.source; } });
            }

            /** The links that leave the node's subtree and the links that enter it. */
            function bookRefs(node, idx, view) {
                const inside = new Set([node.id]);
                (function walk(id) { (idx.children.get(id) || []).forEach(function(k) { inside.add(k); walk(k); }); })(node.id);
                const out = [], into = [];
                view.edges.forEach(function(e) {
                    if (e.kind !== 'links' && e.kind !== 'related') return;
                    const s = inside.has(e.source), t = inside.has(e.target);
                    if (s && !t) out.push(e); else if (t && !s) into.push(e);
                });
                return { out: out, into: into };
            }

            function renderRefList(d, idx, list) {
                if (!list.edges.length) return;
                appendText(d, 'h5', '', list.title + ' (' + list.edges.length + ')');
                const seen = new Set();
                list.edges.forEach(function(e) {
                    const other = idx.byId.get(list.otherOf(e));
                    if (!other || seen.size >= 20) return;
                    const key = other.id + '|' + e.kind;
                    if (seen.has(key)) return;
                    seen.add(key);
                    d.appendChild(refButton(other, e));
                });
            }

            function refButton(other, e) {
                let text = other.name;
                if (other.kind !== 'doc' && other.path) text += ' (' + other.path.split('/').pop() + ')';
                if (e.kind === 'related') text += ' — related (AI)' + (e.label ? ': ' + e.label : '');
                const b = linkButton(text, function() { /** @type {any} */ (window).architectureFocus(other.id, 'docs'); }, 'arch-path');
                b.title = (other.path || other.name) + (e.kind === 'related' ? ' · found by the AI' : ' · linked in the text');
                return b;
            }

            // How each overlay scores a box for the report: [value to sort by, label], or null when it has nothing to say.
            const overlayScores = {
                complexity: function(n) { const m = metricsOf(n); return m && n.kind === 'file' ? [m.maxFunctionComplexity, m.maxFunctionComplexity + (m.maxFunctionName ? ' ' + m.maxFunctionName : '')] : null; },
                bugs: function(n) { const m = metricsOf(n); return m && n.kind === 'file' && m.bugfixes ? [m.bugfixes, m.bugfixes + ' fixes'] : null; },
                tests: function(n) { const m = metricsOf(n); return m && n.kind === 'file' && !m.isTest && !m.tested ? [m.loc, m.loc + ' lines, no tests'] : null; },
                coverage: coverageScore,
                freshness: function(n) { const m = metricsOf(n); return m && (n.kind === 'file' || n.kind === 'doc') ? [m.lastChanged, ago(m.lastChanged)] : null; },
                size: function(n) { return n.loc && (n.kind === 'file' || n.kind === 'doc') ? [n.loc, n.loc + ' lines'] : null; },
            };

            const reportTitles = { complexity: 'Most complex functions', bugs: 'Bug hotspots', tests: 'Largest untested files',
                coverage: 'Documentation gaps', freshness: 'Recently changed', size: 'Largest files' };

            function metricsOf(n) { return (ui.payload.snapshot.metrics || {})[fileKey(n)]; }

            function coverageScore(n) {
                const c = (ui.payload.snapshot.coverage || {})[fileKey(n)];
                if (!c || c.status === 'fresh' || n.kind !== 'file') return null;
                const m = metricsOf(n);
                const stale = c.status === 'stale';
                return [(m ? m.loc : 0) + (stale ? 1e6 : 0), stale ? 'docs outdated' : 'undocumented'];
            }

            /** The scorer of the overlay on screen: a built-in one, or the AI filter's ratings. */
            function reportScore() {
                return overlayScores[ui.overlay] || (currentFilter() && function(n) {
                    const r = ratingOf(n); return r ? [levelRank(currentFilter(), r.level), r.level] : null;
                });
            }

            /** The overlay as an analysis: the worst / most important items, ranked. */
            function renderReport(d, view, idx) {
                if (!overlayApplies() || ui.overlay === 'pr') return;
                const score = reportScore();
                if (!score) return;
                const ranked = rankedItems(view, idx, score);
                renderReportHeading(d);
                if (!ranked.length) {
                    appendText(d, 'p', 'arch-muted', currentFilter() ? 'Zoom in: the AI rates each level as you open it.' : 'Nothing to report.');
                    return;
                }
                d.appendChild(rankGrid(ranked));
            }

            function renderReportHeading(d) {
                const filter = currentFilter();
                appendText(d, 'h5', '', reportTitles[ui.overlay] || (filter ? filter.name + ' — strongest' : ''));
                if (filter && filter.criterion) appendText(d, 'p', 'arch-muted', filter.criterion);
            }

            /** The 15 highest scoring boxes that are not hidden. */
            function rankedItems(view, idx, score) {
                const leaves = view.nodes.filter(function(n) { return ['file', 'doc', 'section', 'component'].indexOf(n.kind) >= 0; })
                    .filter(function(n) { return !isHidden(n, idx); });
                return leaves.map(function(n) { const sc = score(n); return sc ? { node: n, value: sc[0], label: sc[1], title: chapterTitle(n, view) } : null; })
                    .filter(Boolean).sort(function(a, b) { return b.value - a.value; }).slice(0, 15);
            }

            function chapterTitle(n, view) {
                if (n.kind !== 'section' || !n.path) return n.name;
                const chapter = view.nodes.find(function(c) { return c.kind === 'doc' && c.path === n.path; });
                return (chapter ? chapter.name + ' › ' : '') + n.name;
            }

            function rankGrid(ranked) {
                const grid = document.createElement('div'); grid.className = 'arch-rank';
                ranked.forEach(function(r) {
                    const b = document.createElement('button'); b.textContent = r.title || r.node.name; b.title = r.node.path || r.node.name;
                    b.onclick = function() { /** @type {any} */ (window).architectureFocus(r.node.id); };
                    grid.appendChild(b);
                    appendText(grid, 'span', '', r.label);
                });
                return grid;
            }
        })(/** @type {any} */ (window).MVArchitecture);
