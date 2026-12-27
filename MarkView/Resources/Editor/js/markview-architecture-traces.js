        // X-Ray tab: the scenarios read from the code, the code coverage and the form that traces a question.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                addRow, linkButton, post, showCodeSequence, showScenario, ui
            } = A;
            Object.assign(A, {
                renderCodeTraces
            });

            function codeScope(node) { return node ? node.id : 'code:'; }
            function moduleRoot(snap) {
                return ((snap.views.find(function(v) { return v.id === 'modules'; }) || {}).nodes || []).find(function(n) { return n.id === 'm:'; });
            }

            /** "5 minutes ago" for the status line; the date once it is a week old. */
            function relativeTime(iso) {
                const date = new Date(iso); if (isNaN(date.getTime())) return '';
                const seconds = Math.max(0, (Date.now() - date.getTime()) / 1000);
                if (seconds < 60) return 'just now';
                const minutes = Math.round(seconds / 60);
                if (minutes < 60) return minutes + (minutes === 1 ? ' minute ago' : ' minutes ago');
                const hours = Math.round(minutes / 60);
                if (hours < 24) return hours + (hours === 1 ? ' hour ago' : ' hours ago');
                const days = Math.round(hours / 24);
                if (days < 7) return days === 1 ? 'yesterday' : days + ' days ago';
                return 'on ' + date.toLocaleDateString();
            }

            function lastAnalyzedText(snap) {
                return snap.codeModel && snap.codeModel.analyzedAt ? 'Analyzed ' + relativeTime(snap.codeModel.analyzedAt) : '';
            }
            function analyzingText(state) { return 'Analyzing code in the background…' + (state.step ? ' ' + state.step : ''); }
            const automaticTexts = new Map([
                ['scanning', analyzingText],
                ['analyzing', analyzingText],
                ['done', function(state) { return 'Analyzed ' + relativeTime(state.date); }],
                ['off', function() { return 'Automatic analysis is off'; }],
                ['unavailable', function(state) { return 'AI analysis unavailable: ' + (state.reason || 'no assistant'); }],
                ['tooLarge', function(state) { return 'Automatic code analysis was skipped for this ' + (state.files || 0) + '-file project; Refresh runs it.'; }],
                ['skipped', function(state) { return state.reason || ''; }],
            ]);

            /** The automatic analysis in one line (REQ-002, DEC-004). Older payloads carry no
             *  state: a model's own date then, nothing without one. */
            function codeStatusText(snap) {
                const state = ui.payload.automaticState || { kind: 'idle' };
                const text = automaticTexts.get(state.kind);
                return text ? text(state) : lastAnalyzedText(snap);
            }

            /** What the list shows for sequence `i`: from the payload, or derived
             *  from the snapshot for payloads without `codeSequenceInfo`. */
            function sequenceInfo(snap, i) {
                const info = (ui.payload.codeSequenceInfo || [])[i];
                if (info) return info;
                const trace = snap.codeSequences[i];
                const root = moduleRoot(snap);
                return { title: trace.diagram.title, scope: trace.scope,
                    stale: !!(root && root.signature !== trace.signature), createdAt: trace.createdAt };
            }

            /** One traced question: its title opens the sequence, and it is stale when a cited file changed. */
            function sequenceRow(snap, i) {
                const info = sequenceInfo(snap, i);
                const row = document.createElement('div'); row.className = 'arch-sequence';
                row.appendChild(linkButton(info.title, function() { showCodeSequence(i); }, 'arch-action'));
                if (info.stale) row.appendChild(badges([{ text: 'stale', warn: true, title: 'A cited source file changed since this trace' }]));
                return row;
            }

            function badges(items) {
                const box = document.createElement('span'); box.className = 'arch-badges';
                items.forEach(function(item) {
                    const badge = document.createElement('span'); badge.textContent = item.text;
                    if (item.warn) badge.className = 'arch-warn';
                    if (item.title) badge.title = item.title;
                    box.appendChild(badge);
                });
                return box;
            }

            const KINDS = [['program', 'Program starts'], ['route', 'Requests'], ['cli', 'Commands'], ['ui', 'User actions'],
                ['event', 'Events and messages'], ['job', 'Scheduled jobs']];
            /** How many of a group are listed before "Show all". */
            const SHOWN = 8;

            function scenarioRow(scenario) {
                const row = document.createElement('div'); row.className = 'arch-sequence';
                row.appendChild(linkButton(scenario.title, function() { showScenario(scenario); }, 'arch-action'));
                const where = scenario.path + ':' + scenario.line;
                row.appendChild(linkButton(where, function() { post('openFile', { path: scenario.path, line: scenario.line }); }, 'arch-path'));
                const calls = scenario.steps.length + scenario.omitted;
                const items = [{ text: calls === 1 ? '1 step' : calls + ' steps' }];
                scenario.touches.forEach(function(t) { items.push({ text: t.resource, title: t.sign + ' · ' + t.path + ':' + t.line }); });
                row.appendChild(badges(items));
                return row;
            }

            function scenarioGroup(list, kind, title, scenarios, redraw) {
                const group = document.createElement('details'); group.className = 'arch-scenario-group';
                const open = ui.scenarioOpen[kind];
                group.open = !!ui.scenarioFilter || (open === undefined ? kind === 'program' || kind === 'route' || kind === 'cli' : open);
                const summary = document.createElement('summary'); summary.textContent = title + ' (' + scenarios.length + ')';
                summary.onclick = function() { ui.scenarioOpen[kind] = !group.open; };
                group.appendChild(summary);
                const all = !!ui.scenarioAll[kind];
                (all ? scenarios : scenarios.slice(0, SHOWN)).forEach(function(scenario) { group.appendChild(scenarioRow(scenario)); });
                if (scenarios.length > SHOWN) group.appendChild(linkButton(all ? 'Show fewer' : 'Show all ' + scenarios.length,
                    function() { ui.scenarioAll[kind] = !all; redraw(); }));
                list.appendChild(group);
            }

            /** Every entry point found in the code, grouped by kind, the widest reaching first. */
            function renderScenarios(section) {
                const scenarios = ui.payload.entryScenarios;
                heading(section, 'Scenarios');
                if (!scenarios) { mutedParagraph(section, 'Reading the entry points…'); return; }
                if (!scenarios.length) { mutedParagraph(section, 'No entry points found in the indexed code.'); return; }
                mutedParagraph(section, 'Every entry point found in the code, followed through the calls the code settles. Test files are left out.');
                const filter = document.createElement('input'); filter.type = 'search'; filter.className = 'arch-scenario-filter';
                filter.placeholder = 'Filter ' + scenarios.length + ' scenarios'; filter.setAttribute('aria-label', 'Filter scenarios');
                filter.value = ui.scenarioFilter;
                const list = document.createElement('div');
                const redraw = function() {
                    const query = ui.scenarioFilter.trim().toLowerCase();
                    const found = query ? scenarios.filter(function(s) { return (s.title + ' ' + s.path).toLowerCase().includes(query); }) : scenarios;
                    list.textContent = '';
                    KINDS.forEach(function(kind) {
                        const own = found.filter(function(s) { return s.kind === kind[0]; });
                        if (own.length) scenarioGroup(list, kind[0], kind[1], own, redraw);
                    });
                    if (!found.length) mutedParagraph(list, 'Nothing matches.');
                };
                filter.oninput = function() { ui.scenarioFilter = filter.value; redraw(); };
                redraw();
                section.appendChild(filter); section.appendChild(list);
            }

            const LEVEL_NAMES = { full: 'full', partial: 'partial', notAnalyzed: 'not analyzed' };
            /** "What was understood" (REQ-003): per language the level and file counts, the
             *  reasons and the unassigned files. Collapsed when every language is full. */
            function renderCoverage(d, snap) {
                const report = snap.codeCoverage; if (!report) return;
                const languages = report.languages || [];
                const details = document.createElement('details'); details.className = 'arch-coverage';
                details.open = languages.some(function(l) { return l.level !== 'full'; });
                const summary = document.createElement('summary'); summary.textContent = 'What was understood'; details.appendChild(summary);
                if (languages.length) details.appendChild(coverageTable(languages));
                else mutedParagraph(details, 'No source files were scanned.');
                addRow(details, 'Files outside the components', String(report.unassignedFiles || 0));
                if (!report.hasModel) mutedParagraph(details, 'Local scan only: the AI analysis assigns files to components.');
                if ((report.reasons || []).length) details.appendChild(reasonList(report.reasons));
                d.appendChild(details);
            }

            function mutedParagraph(parent, text) {
                const p = document.createElement('p'); p.className = 'arch-muted'; p.textContent = text;
                parent.appendChild(p);
            }

            function coverageTable(languages) {
                const table = document.createElement('table');
                const head = table.createTHead().insertRow();
                ['Language', 'Level', 'Full', 'Partial', 'Not analyzed'].forEach(function(text) {
                    const cell = document.createElement('th'); cell.textContent = text; head.appendChild(cell);
                });
                const body = table.createTBody();
                languages.forEach(function(l) {
                    const row = body.insertRow(); row.className = 'arch-level-' + l.level;
                    [l.language, LEVEL_NAMES[l.level] || l.level, l.full, l.partial, l.notAnalyzed].forEach(function(value, i) {
                        const cell = row.insertCell(); cell.textContent = String(value == null ? '' : value); if (i >= 2) cell.className = 'arch-num';
                    });
                });
                return table;
            }

            function reasonList(reasons) {
                const list = document.createElement('ul'); list.className = 'arch-coverage-reasons';
                reasons.forEach(function(reason) { const item = document.createElement('li'); item.textContent = reason; list.appendChild(item); });
                return list;
            }

            /** Fact, inference and draft (REQ-004), as the graph draws them. */
            function renderFactLegend(d) {
                const legend = document.createElement('div'); legend.className = 'arch-fact-legend';
                [['arch-fact', 'Fact', 'found in the source by the scanner (solid arrow)'],
                 ['arch-inference', 'Inference', 'read from the code by the AI, with a citation (dashed arrow)'],
                 ['arch-draft', 'Draft', 'layers guessed from file paths until the analysis runs (dotted box)']].forEach(function(item) {
                    const span = document.createElement('span');
                    const mark = document.createElement('i'); mark.className = item[0]; span.appendChild(mark);
                    const name = document.createElement('b'); name.textContent = item[1]; span.appendChild(name);
                    span.appendChild(document.createTextNode(' ' + item[2]));
                    legend.appendChild(span);
                });
                d.appendChild(legend);
            }

            function heading(parent, text) {
                const h = document.createElement('h5'); h.textContent = text; parent.appendChild(h);
            }

            /** The overview: the automatic analysis, the scenarios and the traced questions, above the question form. */
            function renderScenarioOverview(section, snap, sequences) {
                const status = codeStatusText(snap);
                if (status) { const line = document.createElement('p'); line.className = 'arch-code-status'; line.textContent = status; section.appendChild(line); }
                renderScenarios(section);
                if (!sequences.length) return;
                heading(section, 'Your traced questions');
                sequences.forEach(function(trace, i) { section.appendChild(sequenceRow(snap, i)); });
            }

            function usesDraftLayers(snap) { return !snap.codeModel && (snap.logicalDraft || !(snap.components || []).length); }

            function traceNote(snap) {
                return (ui.view === 'code' ? 'Layers → components → files → symbols. Double-click to explore. ' : '') +
                    (usesDraftLayers(snap) ? 'Components are drawn from the current source index. ' : '') +
                    'A traced question is an AI interpretation of one code path, with source evidence; it is not a runtime trace.' +
                    (ui.codeHidden.size ? ' Use Show all to include filtered source code.' : '');
            }

            function sourceChanged(snap) {
                const root = moduleRoot(snap);
                return snap.codeModel && root && snap.codeModel.signature !== root.signature;
            }

            /** Where the selected component was found in the source. */
            function appendComponentSource(section, node, snap) {
                const component = snap.codeModel && node && snap.codeModel.components.find(function(c) { return c.id === node.component; });
                if (!component) return;
                const match = /^(.*):(\d+)$/.exec(component.evidence);
                if (match) section.appendChild(linkButton('Source: ' + component.evidence, function() { post('openFile', { path: match[1], line: Number(match[2]) }); }, 'arch-path'));
            }

            function appendQuestionForm(section, scope, snap) {
                const input = document.createElement('textarea'); input.className = 'arch-code-question'; input.maxLength = 4000;
                input.setAttribute('aria-label', 'Question to trace'); input.placeholder = 'e.g. How is a document saved?';
                input.value = ui.codeQuestions[scope] || '';
                const submit = linkButton(ui.payload.busy ? 'Analysis in progress…' : 'Draw sequence', function() {
                    const question = input.value.trim(); if (!question || ui.payload.busy) return;
                    ui.codeAwaitingScope = scope;
                    ui.codePreviousTime = (snap.codeSequences || []).map(function(s) { return s.createdAt; }).join('|');
                    post('traceCode', { scope: scope, question: question });
                }, 'arch-action');
                submit.disabled = ui.payload.busy || !input.value.trim();
                input.oninput = function() { ui.codeQuestions[scope] = input.value; submit.disabled = ui.payload.busy || !input.value.trim(); };
                section.appendChild(input); section.appendChild(submit);
            }

            /** The Code view and the Logical view. A selected Logical box has no code scope of its own, so it shows none. */
            function renderCodeTraces(d, node, view, snap) {
                const logical = ui.view === 'logical';
                if (logical && (node || ui.prTab || ui.selectedEdge)) return;
                const code = logical ? snap.views.find(function(v) { return v.id === 'code'; }) : view;
                if (!code || !code.nodes.some(function(n) { return n.kind === 'file'; })) return;
                const scope = codeScope(node);
                const section = document.createElement('div'); section.className = 'arch-code-traces';
                const sequences = snap.codeSequences || [];
                if (!node) renderScenarioOverview(section, snap, sequences);
                heading(section, 'Trace a question' + (node ? ' in ' + node.name : ' about the code'));
                mutedParagraph(section, traceNote(snap));
                if (sourceChanged(snap)) mutedParagraph(section, 'Source changed. The map shows the current index. Refresh to update the saved AI analysis.');
                appendComponentSource(section, node, snap);
                appendQuestionForm(section, scope, snap);
                // A selected box lists the questions traced inside it; the overview listed them all above.
                if (node) sequences.forEach(function(trace, i) { if (trace.scope === scope) section.appendChild(sequenceRow(snap, i)); });
                else if (!logical) { renderCoverage(section, snap); renderFactLegend(section); }
                d.appendChild(section);
            }
        })(window['MVArchitecture']);
