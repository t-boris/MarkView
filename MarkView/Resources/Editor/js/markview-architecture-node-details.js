        // X-Ray tab: the panel of one selected box: what it is, where it belongs, what it connects to.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                activate, addRow, appendText, indexView, bookText, codeViews, currentFilter, entityTarget,
                expandedSet, isBook, isUnder, kindLabel, linkButton, post, ratingOf, renderBookLineage, renderBookRefs,
                renderCodeFacts, renderDescribeChapter, renderInsightButton, renderOperations, sectionTarget, ui
            } = A;
            Object.assign(A, { renderNodeDetails });

            /** `panel` is what is on screen: { view, idx, snap }. */
            function renderNodeDetails(d, node, panel) {
                const idx = panel.idx;
                if (ui.view === 'deployment' && !ui.prTab) {
                    A.renderDeploymentCard(d, node, panel);
                    renderRating(d, node);
                    renderOperations(d, node);
                    return;
                }
                appendText(d, 'h4', '', node.name);
                if ((ui.view === 'code' || ui.view === 'logical') && A.living) A.living.about(d, node.name, sourceParts(node, idx));
                renderNodeBadges(d, node);
                if (isBook()) renderBookLineage(d, node, idx);
                renderNodeSummary(d, node, idx);
                renderRating(d, node);
                renderComponentPicker(d, node, panel.snap);
                renderSourceLink(d, node);
                renderOutlineButton(d, node, idx);
                renderInsightButton(d, node);
                renderNodeCounts(d, node, panel);
                renderZoomButton(d, node, idx);
                renderCounterparts(d, node, panel);
                renderConnections(d, node, panel);
                renderCodeFacts(d, node, idx, panel.snap);
            }

            /** The source a box stands for: its own lines, or the files inside it and behind it, largest first. */
            function sourceParts(node, idx) {
                const whole = n => ({ path: n.path, line: n.line || 1, end: n.endLine || (n.line ? n.line + 40 : n.loc || 200) });
                if (node.path && node.kind === 'entity') return [whole(node)];
                if (node.path && node.kind === 'file') return [{ path: node.path, line: 1, end: node.loc || 200 }];
                const found = [], stack = [node.id], seen = new Set();
                const code = ui.payload.snapshot.views.find(v => v.id === 'code');
                (node.implementations || []).forEach(key => {
                    const hit = code && indexView(code).byId.get(key);
                    if (hit && hit.path) found.push(whole(hit));
                });
                while (stack.length && found.length < 400) {
                    const id = stack.pop();
                    if (seen.has(id)) continue;
                    seen.add(id);
                    const item = idx.byId.get(id);
                    if (item && item.kind === 'file' && item.path) found.push({ path: item.path, line: 1, end: item.loc || 200 });
                    (idx.children.get(id) || []).forEach(child => stack.push(child));
                }
                return found.sort((a, b) => (b.end - b.line) - (a.end - a.line)).slice(0, 40);
            }

            /** "12" or "12–20": the lines a section spans. */
            function lineSpan(node) {
                return node.line + (node.endLine && node.endLine !== node.line ? '–' + node.endLine : '');
            }

            function renderNodeBadges(d, node) {
                const badges = document.createElement('div'); badges.className = 'arch-badges';
                const lineBadge = isBook() && node.line ? 'lines ' + lineSpan(node) : null;
                [kindLabel(node), node.role, isBook() && node.kind === 'section' ? null : node.language, node.tech, lineBadge].forEach(function(b) {
                    if (b) appendText(badges, 'span', '', b);
                });
                d.appendChild(badges);
            }

            function renderNodeSummary(d, node, idx) {
                const borrowed = !node.summary && bookText(node);
                if (node.summary) {
                    appendText(d, 'p', '', node.summary);
                } else if (borrowed && borrowed.summary) {
                    renderBorrowedSummary(d, node, borrowed);
                } else if (isBook() && ['doc', 'section'].indexOf(node.kind) >= 0) {
                    renderDescribeChapter(d, node, idx);
                } else if (describedOnSelection(node) && !borrowed) {
                    renderDescribeOnSelection(d, node);
                }
            }

            function renderBorrowedSummary(d, node, borrowed) {
                if (borrowed.kind === 'doc' && borrowed.name !== node.name) appendText(d, 'p', 'arch-muted', borrowed.name);
                appendText(d, 'p', '', borrowed.summary);
                if (borrowed.kind === 'doc' && !borrowed.summarySignature) {
                    appendText(d, 'p', 'arch-muted', 'From the document\'s first paragraph; Analyze writes the AI\'s annotation.');
                }
            }

            /** A folder or a file of a code view: it can be described, and placed in a component. */
            function describedOnSelection(node) {
                return codeViews[ui.view] && ['dir', 'package', 'file'].indexOf(node.kind) >= 0;
            }

            /** Describe on first selection; the answer is cached with the folder/file signature. */
            function renderDescribeOnSelection(d, node) {
                const describing = (ui.payload.describing || []).indexOf(node.id) >= 0;
                const p = appendText(d, 'p', 'arch-muted', describing || ui.describeRequested.has(node.id) ? 'Describing…' : '');
                if (!ui.describeRequested.has(node.id)) {
                    ui.describeRequested.add(node.id);
                    post('describe', { view: ui.view === 'code' ? 'modules' : ui.view, id: ui.view === 'code' ? 'm:' + node.path : node.id });
                    p.textContent = 'Describing…';
                }
            }

            function renderRating(d, node) {
                const rating = ratingOf(node);
                if (!rating) return;
                appendText(d, 'h5', '', currentFilter().name + ': ' + rating.level);
                if (rating.reason) appendText(d, 'p', '', rating.reason);
            }

            /** Logical component of a folder or file; the user can move it. */
            function renderComponentPicker(d, node, snap) {
                const comps = snap.components || [];
                if (ui.view === 'code' || !comps.length || !describedOnSelection(node) || node.path == null) return;
                const structural = structuralNode(node, snap);
                appendText(d, 'h5', '', 'Logical component');
                d.appendChild(componentSelect(node, snap, comps));
                const tags = structural.tags || [];
                if (tags.length) {
                    const b = document.createElement('div'); b.className = 'arch-badges';
                    tags.forEach(function(t) { appendText(b, 'span', '', t); });
                    d.appendChild(b);
                }
            }

            /** The node's twin in the Structure view, which carries the tags. */
            function structuralNode(node, snap) {
                if (ui.view !== 'logical') return node;
                const modules = snap.views.find(function(v) { return v.id === 'modules'; }) || { nodes: [] };
                return modules.nodes.find(function(n) { return n.path === node.path && n.kind === node.kind; }) || node;
            }

            function componentSelect(node, snap, comps) {
                const select = document.createElement('select');
                select.title = 'Where this belongs in the Logical view. Pick another component to move it; your choice is kept over the AI\'s.';
                const overridden = snap.overrides && snap.overrides[node.path];
                // Name the AI's own choice, so "back to AI" says where that is.
                const assigned = snap.assignments?.[node.path]?.component;
                const aiComp = comps.find(function(c) { return c.id === assigned; });
                const auto = document.createElement('option'); auto.value = '';
                auto.textContent = aiComp ? 'Detected: ' + aiComp.name : 'Unassigned';
                select.appendChild(auto);
                comps.forEach(function(comp) {
                    const o = document.createElement('option'); o.value = comp.id; o.textContent = comp.name;
                    if (overridden === comp.id) o.selected = true;
                    select.appendChild(o);
                });
                select.onchange = function() { post('setComponent', { path: node.path, component: select.value }); };
                return select;
            }

            /** The box's place on disk; a click opens (or reveals) it. */
            function renderSourceLink(d, node) {
                if (node.path == null || node.path === '') return;
                const openable = ['file', 'moduleRef', 'doc', 'section', 'entity'].indexOf(node.kind) >= 0;
                d.appendChild(linkButton(sourceTitle(node), function() { post('openFile', sourceTarget(node)); },
                    'arch-path' + (openable ? '' : ' arch-reveal')));
            }

            function sourceTitle(node) {
                if (node.kind === 'section') return node.path + (node.line ? ':' + lineSpan(node) : '') + ' › ' + node.name;
                if (node.kind === 'entity') return node.path + (node.line ? ':' + node.line : '');
                return node.path;
            }

            function sourceTarget(node) {
                if (node.kind === 'section') return sectionTarget(node);
                return node.kind === 'entity' ? entityTarget(node) : { path: node.path };
            }

            /** Local contents are available immediately; request a deeper AI outline. */
            function renderOutlineButton(d, node, idx) {
                if (!isOutlinedFile(node)) return;
                const reading = (ui.payload.outlining || []).indexOf(node.path) >= 0;
                const hasContents = (idx.children.get(node.id) || []).length > 0;
                const idle = hasContents ? 'Deepen with AI' : 'Outline with AI';
                const button = linkButton(reading ? 'Outlining with AI…' : idle,
                    function() { if (!reading) post('outlineFile', { path: node.path }); }, 'arch-action');
                if (reading) button.disabled = true;
                d.appendChild(button);
            }

            function isOutlinedFile(node) {
                return (ui.view === 'logical' || ui.view === 'code') && node.kind === 'file' && !!node.path;
            }

            /** How many files or items the box holds, its sections in the Book, and its lines. */
            function renderNodeCounts(d, node, panel) {
                const leaf = ['file', 'doc', 'entity', 'section'].indexOf(node.kind) >= 0;
                addRow(d, itemsLabel(node), leaf || !node.files ? '' : String(node.files));
                if (isBook() && ['doc', 'dir', 'root'].indexOf(node.kind) >= 0) {
                    const sections = panel.view.nodes.filter(function(n) { return n.kind === 'section' && (node.kind === 'doc' ? n.path === node.path : isUnder(n, node.id, panel.idx)); }).length;
                    addRow(d, 'Sections', sections ? String(sections) : '');
                }
                addRow(d, 'Lines', node.loc ? String(node.loc) : '');
            }

            function itemsLabel(node) {
                if (['collection', 'group'].indexOf(node.kind) >= 0) return 'Items';
                return isBook() ? 'Chapters' : 'Files';
            }

            function renderZoomButton(d, node, idx) {
                if (!(idx.children.get(node.id) || []).length) return;
                const expanded = expandedSet(idx).has(node.id);
                const file = node.kind === 'file' && (ui.view === 'logical' || ui.view === 'code');
                let title = expanded ? 'Collapse here' : 'Expand here';
                if (file) title = expanded ? 'Hide file outline' : 'Show file outline';
                d.appendChild(linkButton(title, function() { activate(node.id, true); }, 'arch-action'));
            }

            /** Resolve many-to-many navigation through declarations, never file proximity. */
            function renderCounterparts(d, node, panel) {
                if (ui.prTab || !['code', 'logical'].includes(ui.view)) return;
                const functional = panel.snap.views.find(v => v.id === 'functional');
                const code = panel.snap.views.find(v => v.id === 'code');
                if (!functional || !code) return;
                if (ui.view === 'code' && node.path && ['file', 'moduleRef'].includes(node.kind)) {
                    const parts = code.nodes.filter(n => n.path === node.path && n.id !== node.id && ['file', 'moduleRef'].includes(n.kind));
                    for (const part of parts) {
                        const owner = panel.idx.byId.get(part.parent);
                        d.appendChild(linkButton('Also in ' + (owner?.name || part.name),
                            () => /** @type {any} */ (window).architectureFocus(part.id, 'code'), 'arch-path'));
                    }
                }
                if (node.reference) {
                    d.appendChild(linkButton('Open shared capability', () => /** @type {any} */ (window).architectureFocus(node.reference, 'logical'), 'arch-action'));
                }
                const toCode = ui.view === 'logical', ids = new Set(), visited = new Set();
                const stack = [node.reference || node.id];
                while (stack.length) {
                    const id = stack.pop();
                    if (visited.has(id)) continue;
                    visited.add(id);
                    const item = panel.idx.byId.get(id);
                    if (toCode) {
                        (item?.implementations || []).forEach(key => ids.add(key));
                        if (item?.reference) stack.push(item.reference);
                    } else ids.add(id);
                    for (const child of panel.idx.children.get(id) || []) stack.push(child);
                }
                const matches = toCode ? [...ids].map(id => indexView(code).byId.get(id)).filter(Boolean)
                    : functional.nodes.filter(n => n.implementations?.some(id => ids.has(id)));
                if (!matches.length) return;
                appendText(d, 'h5', '', (toCode ? 'Implementation' : 'Capabilities') + ' · ' + matches.length);
                let offset = 0;
                function more() {
                    for (const hit of matches.slice(offset, offset + 30)) {
                        const target = toCode ? 'code' : 'logical';
                        const label = hit.name + (toCode ? ' · ' + hit.path + ':' + hit.line : '');
                        // A part of the implementation opens its source; only a capability is shown on the map.
                        const button = linkButton(label, toCode && hit.path ? () => post('openFile', { path: hit.path, line: hit.line })
                            : () => /** @type {any} */ (window).architectureFocus(hit.id, target), 'arch-path');
                        d.appendChild(button);
                    }
                    offset += 30;
                    if (offset < matches.length) {
                        const button = linkButton('Show more', () => { button.remove(); more(); }, 'arch-action');
                        d.appendChild(button);
                    }
                }
                more();
            }

            /** The Book lists cross-references; other views count the links of the drawn box. */
            function renderConnections(d, node, panel) {
                if (isBook()) { renderBookRefs(d, node, panel.idx, panel.view); return; }
                if (!A.cy || !A.cy.getElementById(node.id).length) return;
                const drawn = A.cy.getElementById(node.id);
                const outs = drawn.union(drawn.descendants()).outgoers('edge').filter(function(e) { return !e.target().same(drawn) && !drawn.descendants().contains(e.target()); });
                const ins = drawn.union(drawn.descendants()).incomers('edge').filter(function(e) { return !e.source().same(drawn) && !drawn.descendants().contains(e.source()); });
                addRow(d, 'Depends on', outs.length ? String(outs.length) : '');
                addRow(d, 'Used by', ins.length ? String(ins.length) : '');
            }
        })(/** @type {any} */ (window).MVArchitecture);
