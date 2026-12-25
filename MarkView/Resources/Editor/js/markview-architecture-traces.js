        // X-Ray tab: the code coverage, the scenarios traced in the code and the form that traces a new one.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                addRow, linkButton, post, showCodeSequence, ui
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
                ['tooLarge', function(state) { return 'Source index available. Automatic AI analysis was skipped for this ' + (state.files || 0) + '-file project.'; }],
                ['skipped', function(state) { return state.reason || ''; }],
            ]);

            /** The automatic analysis in one line (REQ-002, DEC-004). Older payloads carry no
             *  state: a model's own date then, nothing without one. */
            function codeStatusText(snap) {
                const state = ui.payload.automaticState || { kind: 'idle' };
                const text = automaticTexts.get(state.kind);
                return text ? text(state) : lastAnalyzedText(snap);
            }

            /** What the scenario list shows for sequence `i`: from the payload, or derived
             *  from the snapshot for payloads without `codeSequenceInfo`. */
            function sequenceInfo(snap, i) {
                const info = (ui.payload.codeSequenceInfo || [])[i];
                if (info) return info;
                const trace = snap.codeSequences[i];
                const root = moduleRoot(snap);
                return { title: trace.diagram.title, scope: trace.scope, auto: !!trace.auto,
                    stale: !!(root && root.signature !== trace.signature), createdAt: trace.createdAt };
            }

            /** One scenario: its title opens the sequence; automatic or manual, and stale when a cited file changed. */
            function sequenceRow(snap, i) {
                const info = sequenceInfo(snap, i);
                const row = document.createElement('div'); row.className = 'arch-sequence';
                row.appendChild(linkButton(info.title, function() { showCodeSequence(i); }, 'arch-action'));
                const badges = document.createElement('span'); badges.className = 'arch-badges';
                const kind = document.createElement('span'); kind.textContent = info.auto ? 'Automatic' : 'Manual';
                kind.title = info.auto ? 'Chosen and traced by the automatic analysis' : 'Traced from your question; kept across automatic refreshes';
                badges.appendChild(kind);
                if (info.stale) {
                    const stale = document.createElement('span'); stale.className = 'arch-warn'; stale.textContent = 'stale';
                    stale.title = 'A cited source file changed since this trace'; badges.appendChild(stale);
                }
                row.appendChild(badges);
                return row;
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

            /** The overview: the automatic analysis and its scenarios, above the manual trace. */
            function renderScenarioOverview(section, snap, sequences) {
                const status = codeStatusText(snap);
                if (status) { const line = document.createElement('p'); line.className = 'arch-code-status'; line.textContent = status; section.appendChild(line); }
                heading(section, 'Scenarios');
                if (sequences.length) sequences.forEach(function(trace, i) { section.appendChild(sequenceRow(snap, i)); });
                else mutedParagraph(section, 'No scenarios traced yet.');
            }

            function usesDraftLayers(snap) { return !snap.codeModel && (snap.logicalDraft || !(snap.components || []).length); }

            function traceNote(snap) {
                return 'Layers → components → files → symbols. Double-click to explore. ' +
                    (usesDraftLayers(snap) ? 'Components are drawn from the current source index. ' : '') +
                    'A sequence is an AI interpretation of one code path, with source evidence; it is not a runtime trace.' +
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
                input.setAttribute('aria-label', 'Scenario to trace'); input.placeholder = 'e.g. How is a document saved?';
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

            function renderCodeTraces(d, node, view, snap) {
                if (!view.nodes.some(function(n) { return n.kind === 'file'; })) return;
                const scope = codeScope(node);
                const section = document.createElement('div'); section.className = 'arch-code-traces';
                const sequences = snap.codeSequences || [];
                if (!node) renderScenarioOverview(section, snap, sequences);
                heading(section, 'Trace a scenario' + (node ? ' in ' + node.name : ' in the code'));
                mutedParagraph(section, traceNote(snap));
                if (sourceChanged(snap)) mutedParagraph(section, 'Source changed. The map shows the current index. Refresh to update the saved AI analysis.');
                appendComponentSource(section, node, snap);
                appendQuestionForm(section, scope, snap);
                // A selected box lists the scenarios traced inside it; the overview listed them all above.
                if (node) sequences.forEach(function(trace, i) { if (trace.scope === scope) section.appendChild(sequenceRow(snap, i)); });
                else { renderCoverage(section, snap); renderFactLegend(section); }
                d.appendChild(section);
            }
        })(window['MVArchitecture']);
