        // X-Ray tab: breadcrumbs, the row and link helpers of the panels, and the code sequence view.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                collapse, currentView, el, highlightNeighbourhood, indexView, isTransparent, post, render, stateKey, ui
            } = A;
            Object.assign(A, { addRow, codeModelOf, hideCodeSequence, linkButton, renderCrumbs, showCodeSequence, showScenario });

            function renderCrumbs() {
                const view = currentView();
                el.crumbs.textContent = '';
                if (!view) return;
                const idx = indexView(view);
                const chain = [];
                let cur = ui.focus[stateKey()] ? idx.byId.get(ui.focus[stateKey()]) : null;
                while (cur) { if (!isTransparent(cur)) chain.unshift(cur); cur = cur.parent != null ? idx.byId.get(cur.parent) : null; }
                const top = document.createElement('button');
                top.className = 'arch-crumb';
                top.textContent = ({ code: 'Code architecture', logical: 'Logical', modules: 'Modules', deployment: 'Deployment', docs: 'Book', pr: 'Pull request' })[ui.view];
                // The top level: the details panel goes back to the view's overview (the PR panel
                // in the PR X-Ray) — nothing stays selected.
                top.onclick = function() {
                    ui.drill[stateKey()] = null;
                    ui.expanded[stateKey()].clear(); ui.focus[stateKey()] = null;
                    ui.selected = null; ui.selectedEdge = null;
                    if (A.cy) { A.cy.elements().unselect(); highlightNeighbourhood(null); }
                    render();
                };
                el.crumbs.appendChild(top);
                if (ui.view === 'docs' && !ui.prTab) el.crumbs.appendChild(A.bookSwitch(false));
                chain.forEach(function(node) {
                    const sep = document.createElement('span'); sep.className = 'arch-sep'; sep.textContent = '›';
                    el.crumbs.appendChild(sep);
                    const b = document.createElement('button'); b.className = 'arch-crumb'; b.textContent = node.name;
                    b.onclick = function() {
                        if (ui.drill[stateKey()]) ui.drill[stateKey()] = node.id;
                        // Keep this level expanded, collapse everything below it.
                        (idx.children.get(node.id) || []).forEach(function(k) { collapse(k, idx); });
                        ui.focus[stateKey()] = node.id; ui.selected = node.id; ui.selectedEdge = null;
                        if (A.cy) A.cy.elements().unselect();
                        render(node.id);
                    };
                    el.crumbs.appendChild(b);
                });
                if (A.overviewClipped || view.id === 'functional') appendMapNavigator(view, idx);
            }

            function appendMapNavigator(view, idx) {
                const select = document.createElement('select');
                select.className = 'arch-map-navigator';
                select.setAttribute('aria-label', 'Find a component or a member of this box');
                select.add(new Option('Find component or file…', ''));
                const components = [...idx.byId.values()].filter(n => ['component', 'layer'].includes(n.kind) && !A.isHidden(n, idx));
                const scope = ui.focus[stateKey()];
                const contents = (idx.children.get(scope) || []).map(id => idx.byId.get(id))
                    .filter(n => n && n.kind !== 'component' && !A.isHidden(n, idx));
                appendChoices(select, 'Components', components);
                appendChoices(select, 'Contents of ' + (idx.byId.get(scope)?.name || 'the selected box'), contents);
                if (select.options.length === 1) return;
                select.onchange = () => {
                    if (select.value) {
                        ui.userNavigated = true;
                        const picked = select.value;
                        /** @type {any} */ (window).architectureFocus(picked, ui.view);
                        if (view.id === 'functional' && (idx.children.get(picked) || []).length) {
                            ui.drill[stateKey()] = picked;
                            A.render(picked);
                        }
                    }
                };
                el.crumbs.appendChild(select);
            }

            function appendChoices(select, title, nodes) {
                if (!nodes.length) return;
                const group = document.createElement('optgroup');
                group.label = title;
                const names = new Map();
                for (const node of nodes) names.set(node.name, (names.get(node.name) || 0) + 1);
                nodes.sort((a, b) => a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
                for (const node of nodes) {
                    const label = names.get(node.name) > 1 ? node.name + ' · ' + (node.path || node.id) : node.name;
                    group.appendChild(new Option(label, node.id));
                }
                select.appendChild(group);
            }

            function addRow(parent, label, value) {
                if (value == null || value === '') return;
                const row = document.createElement('div'); row.className = 'arch-row';
                const k = document.createElement('span'); k.textContent = label;
                const v = document.createElement('span'); v.textContent = value;
                row.appendChild(k); row.appendChild(v); parent.appendChild(row);
            }

            function linkButton(text, onClick, cls) {
                const b = document.createElement('button');
                b.className = 'arch-link' + (cls ? ' ' + cls : '');
                b.textContent = text; b.onclick = onClick;
                return b;
            }

            function codeModelOf(snap) { return snap && snap.codeModel ? snap.codeModel : null; }

            let sequenceRenderToken = 0;
            function hideCodeSequence() {
                ++sequenceRenderToken;
                document.getElementById('arch-code-sequence').hidden = true;
            }
            document.getElementById('arch-code-sequence-close').onclick = hideCodeSequence;
            function showSequenceHeading(trace) {
                const panel = document.getElementById('arch-code-sequence'); panel.hidden = false;
                document.getElementById('arch-code-sequence-title').textContent = trace.diagram.title;
                document.getElementById('arch-code-sequence-takeaway').textContent = trace.diagram.takeaway;
                document.getElementById('arch-code-sequence-omitted').textContent = trace.diagram.omitted || '';
            }

            function sourceButton(evidence) {
                const match = /^(.*):(\d+)$/.exec(evidence || '');
                return match ? linkButton(evidence, function() { post('openFile', { path: match[1], line: Number(match[2]) }); }, 'arch-path') : null;
            }

            function showSequenceSources(trace) {
                const sources = document.getElementById('arch-code-sequence-sources'); sources.textContent = '';
                const subtitle = document.createElement('h4'); subtitle.textContent = 'Messages and source evidence'; sources.appendChild(subtitle);
                trace.diagram.edges.forEach(function(edge) {
                    const row = document.createElement('p'); row.textContent = edge.label; sources.appendChild(row);
                    const button = sourceButton(edge.evidence);
                    if (button) sources.appendChild(button);
                });
                (trace.touches || []).forEach(function(t) {
                    const row = document.createElement('p'); row.textContent = 'Reaches ' + t.resource + ': ' + t.sign; sources.appendChild(row);
                    sources.appendChild(sourceButton(t.path + ':' + t.line));
                });
            }

            function drawSequence(token, source) {
                const body = document.getElementById('arch-code-sequence-svg'); body.textContent = 'Drawing sequence…';
                try {
                    mermaid.render('code-sequence-' + token, source).then(function(result) {
                        if (token !== sequenceRenderToken) return;
                        body.innerHTML = window.mvKit.sanitizeMermaidSvg(result.svg);
                    }).catch(function() { if (token === sequenceRenderToken) body.textContent = 'The sequence could not be rendered. Its messages and source evidence are listed below.'; });
                } catch (e) { body.textContent = 'The sequence could not be rendered. Its messages and source evidence are listed below.'; }
            }

            function showSequence(trace, source) {
                const token = ++sequenceRenderToken;
                showSequenceHeading(trace);
                showSequenceSources(trace);
                drawSequence(token, source);
            }

            function showCodeSequence(i) {
                const trace = ((ui.payload.snapshot || {}).codeSequences || [])[i];
                const source = (ui.payload.codeSequenceDiagrams || [])[i];
                if (trace && source) showSequence(trace, source);
            }

            /** The sequence of one entry point, drawn from the calls read in the code. */
            function showScenario(scenario) {
                // Never interpolate source text as Mermaid syntax.
                const label = function(text) { return String(text).replace(/[^\p{L}\p{N} .,_()\-/]/gu, ' '); };
                const names = [];
                const id = function(name) {
                    if (!names.includes(name)) names.push(name);
                    return 'p' + names.indexOf(name);
                };
                const messages = scenario.steps.map(function(step, i) {
                    return id(step.from) + '->>' + id(step.to) + ': ' + label((i + 1) + '. ' + step.call);
                });
                const source = ['sequenceDiagram'].concat(names.map(function(name, i) { return 'participant p' + i + ' as ' + label(name); }), messages).join('\n');
                showSequence({
                    diagram: {
                        title: scenario.title,
                        takeaway: 'Read from the code: the calls in the order they are written. Conditions and runtime order are not shown.',
                        omitted: scenario.omitted ? scenario.omitted + ' more calls are not drawn.' : '',
                        edges: scenario.steps.map(function(step, i) {
                            return { label: (i + 1) + '. ' + step.from + ' → ' + step.to + ': ' + step.call, evidence: step.path + ':' + step.line };
                        })
                    },
                    touches: scenario.touches
                }, source);
            }
        })(window.MVArchitecture);
