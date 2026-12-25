        // X-Ray tab: the legend under the graph.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                IMPORTANCE, bookColor, bookImportance, changeShown, codeModelOf, currentFilter, currentView, el, indexView, isBook,
                isSearch, levelColor, levelRank, overlayApplies, palette, roleColor, roleNames, scales, ui
            } = A;
            Object.assign(A, {
                renderLegend
            });

            /** A gradient scale in the legend: title, then value labels joined by colour ramps. */
            function scaleLegend(scale) {
                const wrap = document.createElement('span'); wrap.className = 'arch-scale';
                const title = document.createElement('b'); title.textContent = scale.title; wrap.appendChild(title);
                scale.stops.forEach(function(stop, i) {
                    const label = document.createElement('em'); label.textContent = stop[1]; wrap.appendChild(label);
                    const next = scale.stops[i + 1];
                    if (!next) return;
                    const seg = document.createElement('i'); seg.className = 'arch-scale-seg';
                    seg.style.background = 'linear-gradient(to right, ' + stop[2] + ', ' + next[2] + ')';
                    wrap.appendChild(seg);
                });
                return wrap;
            }

            /** What the colours of an overlay mean, in words; null when the gradient says it all. */
            function legendNote(scale, filter) {
                if (scale) return scale.note;
                if (filter && filter.id === 'importance') return 'Rated by AI as you zoom in; a folder shows its strongest part';
                if (isSearch(filter)) return ui.payload.status ? 'Dashed = keyword candidate while the AI reads the project' : 'Uncoloured = not related; a folder is red when something inside matters';
                return filter ? 'Dashed = keyword match, solid = checked by AI; a folder shows its strongest part' : null;
            }

            function colorDot(color) {
                const dot = document.createElement('i'); dot.style.background = color;
                return dot;
            }

            function mutedNote(text) {
                const span = document.createElement('span'); span.className = 'arch-muted';
                span.textContent = text;
                el.legend.appendChild(span);
            }

            /** Search: one colour — what matters; everything else uncoloured. */
            function renderSearchLegend(filter, c) {
                const title = document.createElement('span'); title.innerHTML = '<b></b>';
                title.firstChild.textContent = filter.name + ' — AI search';
                el.legend.appendChild(title);
                const found = document.createElement('span');
                found.appendChild(colorDot(levelColor(filter, filter.levels.length - 1, c))); found.appendChild(document.createTextNode('Matters for it'));
                el.legend.appendChild(found);
                const summary = (ui.payload.searchSummaries || {})[filter.id];
                if (summary) {
                    const s = document.createElement('span'); s.className = 'arch-search-summary';
                    s.textContent = summary; s.title = summary;
                    el.legend.appendChild(s);
                }
            }

            /** AI levels, weakest → strongest, on their ramp. */
            function renderLevelLegend(filter, c) {
                const ramp = filter.levels.slice().reverse().map(function(level) {
                    return [levelRank(filter, level), level, levelColor(filter, levelRank(filter, level), c) || c.line];
                });
                el.legend.appendChild(scaleLegend({ title: filter.id === 'importance' ? 'Importance (AI)' : filter.name + ' — relevance (AI)', stops: ramp }));
            }

            /** The Book without an overlay: colour = importance from the AI's annotations. */
            function renderBookImportanceLegend(c) {
                if (!A.cy || !currentView()) return;
                const idx = indexView(currentView());
                const rated = A.cy.nodes().some(function(n) { return bookImportance(idx.byId.get(n.id()), idx) != null; });
                if (!rated) {
                    mutedNote('Colours come with Analyze: chapters and sections are rated by importance.');
                    return;
                }
                const ramp = IMPORTANCE.levels.slice().reverse().map(function(level) {
                    const rank = levelRank(IMPORTANCE, level); return [rank, level, bookColor(rank, c)];
                });
                el.legend.appendChild(scaleLegend({ title: 'Importance (AI)', stops: ramp }));
            }

            function renderBookLegend(c) {
                renderBookImportanceLegend(c);
                // The Book: links written in the text, and related sections the AI found.
                if (currentView() && currentView().edges.some(function(e) { return e.kind === 'related'; })) {
                    const span = document.createElement('span'); span.className = 'arch-muted';
                    span.textContent = 'Solid = link in the text · dashed = related (AI), shown for the selected box';
                    el.legend.appendChild(span);
                }
            }

            function drawnRole(nodeElement) {
                const node = currentView() && indexView(currentView()).byId.get(nodeElement.id());
                return node && node.role && roleColor[node.role] ? node.role : null;
            }

            /** No overlay: the colours are roles; list the ones on screen. */
            function renderRoleLegend() {
                const dynamic = new Map();
                A.cy.nodes('.layer').forEach(n => dynamic.set(n.data('role'), n.data('fill')));
                if (dynamic.size) {
                    const maxItems = 10;
                    let shown = 0;
                    for (const [role, color] of dynamic) {
                        if (shown >= maxItems) break;
                        const span = document.createElement('span');
                        span.appendChild(colorDot(color));
                        span.appendChild(document.createTextNode(Object.hasOwn(roleNames, role) ? roleNames[role] : role));
                        el.legend.appendChild(span);
                        shown += 1;
                    }
                    if (dynamic.size > maxItems) mutedNote('+' + (dynamic.size - maxItems) + ' more groups');
                    return;
                }
                const present = new Set(A.cy.nodes().map(drawnRole).filter(Boolean));
                if (!present.size) return;
                const title = document.createElement('span'); const roleTitle = document.createElement('b'); roleTitle.textContent = ui.view === 'code' ? 'Colour = layer' : 'Colour = role (AI)'; title.appendChild(roleTitle);
                el.legend.appendChild(title);
                Object.keys(roleNames).filter(function(r) { return present.has(r); }).forEach(function(r) {
                    const span = document.createElement('span');
                    span.appendChild(colorDot(roleColor[r])); span.appendChild(document.createTextNode(roleNames[r]));
                    el.legend.appendChild(span);
                });
            }

            function overlayItems(c) {
                if (!overlayApplies()) return [];
                if (ui.overlay === 'pr') return [[c.ok, 'Looks correct'], [c.warn, 'Concerns'], [c.bad, 'Likely bug'], [c.info, 'Changed, not reviewed']];
                return ui.overlay === 'size' ? [[c.line, 'Box area grows with lines of code']] : [];
            }

            function hasRemovedFile() {
                return changeShown() && ui.payload.pr && ui.payload.pr.files.some(function(f) { return f.deleted; });
            }

            /** The marks drawn besides the overlay's colours. */
            function markItems(c) {
                const items = [];
                // Another overlay colours the boxes: the change keeps its own marks.
                if (ui.prTab && ui.payload.pr && ui.overlay !== 'pr') items.push([c.info, 'Halo = changed (+added −removed lines)']);
                if (hasRemovedFile()) {
                    items.push([c.bad, '✕ dashed = removed file']);
                }
                if (overlayApplies() && ui.overlay === 'tests') items.push([c.info, 'Test code']);
                const report = ui.payload.snapshot && ui.payload.snapshot.coverageReport;
                if (ui.overlay === 'tests' && report) items.push([null, 'Line coverage from ' + report]);
                return items;
            }

            function appendLegendItem(item) {
                const span = document.createElement('span');
                if (item[0]) span.appendChild(colorDot(item[0]));
                span.appendChild(document.createTextNode(item[1]));
                el.legend.appendChild(span);
            }

            /** The colours of the overlay on screen: a gradient, or the levels of an AI filter. */
            function renderOverlayScale(scale, filter, c) {
                if (scale) el.legend.appendChild(scaleLegend(scale));
                else if (isSearch(filter)) renderSearchLegend(filter, c);
                else if (filter) renderLevelLegend(filter, c);
            }

            /** What the colours mean when no overlay gives them: the Book's notes and the roles. */
            function renderPlainLegend(c) {
                if (isBook()) renderBookLegend(c);
                if (!(overlayApplies() && ui.overlay !== 'none') && A.cy) renderRoleLegend();
            }

            function renderHints(plain) {
                if (ui.view === 'code' && plain) {
                    mutedNote('Solid arrow = fact (scanner) · dashed = inference (AI, cited)' + (codeModelOf(ui.payload.snapshot) ? '' : ' · dotted layer = preliminary analysis'));
                }
                if (ui.view === 'logical' && A.cy && A.cy.edges('.quiet').length) {
                    mutedNote('Number = links between two parts · each part shows its strongest ones, select it to see all, also those of tests, documents and libraries');
                }
                const hint = document.createElement('span');
                hint.className = 'arch-hint';
                hint.textContent = ui.view === 'code' ? 'Select a box for dependencies · Double-click to zoom in or open' : 'Double-click to zoom in or open';
                el.legend.appendChild(hint);
            }

            function renderLegend() {
                const c = palette();
                el.legend.textContent = '';
                const scale = overlayApplies() && scales(c)[ui.overlay];
                const filter = overlayApplies() && currentFilter();
                renderOverlayScale(scale, filter, c);
                const note = legendNote(scale, filter);
                const plain = !scale && !filter;
                if (plain) renderPlainLegend(c);
                (note ? [[null, note]] : overlayItems(c)).concat(markItems(c)).forEach(appendLegendItem);
                A.development.legend(el.legend, c);
                renderHints(plain);
            }
        })(window['MVArchitecture']);
