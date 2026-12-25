        // X-Ray tab: the panels that answer a question: why a link exists, what an AI search found.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                appendText, currentFilter, hiddenTags, linkButton, post, render, ui
            } = A;
            Object.assign(A, { renderEdgeDetails, renderSearchAnswer, renderUnderstanding });

            /** An arrow: source → target, the code behind it and the AI's explanation. */
            function renderEdgeDetails(d, idx, edge) {
                const a = idx.byId.get(edge.source), b = idx.byId.get(edge.target);
                renderEdgeHeader(d, edge, [a, b]);
                appendText(d, 'h5', '', 'Why this link exists');
                if (edge.kind === 'related') {
                    appendText(d, 'p', 'arch-answer', (edge.label ? edge.label + ' ' : '') + '(related content found by the AI while annotating the book)');
                } else if (edge.view === 'code' || edge.functional) {
                    renderCodeDependency(d, edge, [a, b]);
                } else {
                    renderEdgeNote(d, edge);
                }
            }

            /** The names of both ends, the kind of link, and a way to each end. */
            function renderEdgeHeader(d, edge, ends) {
                const a = ends[0], b = ends[1];
                appendText(d, 'h4', '', (a ? a.name : edge.source) + ' \u2192 ' + (b ? b.name : edge.target));
                const kind = document.createElement('div'); kind.className = 'arch-badges';
                appendText(kind, 'span', '', edge.kind + (edge.label ? ' \u00B7 ' + edge.label : ''));
                d.appendChild(kind);
                ends.forEach(function(n) {
                    if (!n) return;
                    d.appendChild(linkButton((n === a ? 'From: ' : 'To: ') + n.name, function() { ui.selectedEdge = null; ui.selected = n.id; render(n.id); }, 'arch-path'));
                });
            }

            /** A Code view dependency: whether it is inferred or scanned, and the places to read. */
            function renderCodeDependency(d, edge, ends) {
                const explanation = edge.functional && !edge.evidence.length
                    ? 'The functional analysis links this behavior to a shared capability.'
                    : edge.inferred ? 'Inference: a source-backed dependency inferred by the code analysis.'
                    : 'Fact: a static dependency found by the source scanner. Trace a scenario to inspect execution order.';
                appendText(d, 'p', '', explanation);
                edge.evidence.forEach(function(source) {
                    const match = /^(.*):(\d+)$/.exec(source);
                    if (match) d.appendChild(linkButton(source, function() { post('openFile', { path: match[1], line: Number(match[2]) }); }, 'arch-path'));
                });
                ends.forEach(function(n) { if (n && n.path) d.appendChild(linkButton(n.path, function() { post('openFile', { path: n.path }); }, 'arch-path')); });
            }

            /** The AI's explanation of a link, with the code it read. */
            function renderEdgeNote(d, edge) {
                const note = (ui.payload.edgeNotes || {})[edge.view + '|' + edge.source + '|' + edge.target];
                appendText(d, 'p', 'arch-answer', note && note.text ? note.text : 'The AI is reading the code behind this link\u2026');
                if (!note) return;
                if (note.pending) appendText(d, 'p', 'arch-muted', 'Working\u2026');
                else d.appendChild(explainAgainButton(edge));
                if (note.evidence && note.evidence.length) renderNoteEvidence(d, note.evidence);
            }

            function explainAgainButton(edge) {
                return linkButton('Explain again', function() {
                    post('explainEdge', { view: edge.view, source: edge.source, target: edge.target, kind: edge.kind, label: edge.label || undefined, again: true });
                }, 'arch-action');
            }

            function renderNoteEvidence(d, evidence) {
                appendText(d, 'h5', '', 'Code behind it');
                evidence.forEach(function(line) {
                    const m = /^(.*?):(\d+): (.*)$/.exec(line);
                    if (!m) return;
                    const b = linkButton(m[1].split('/').pop() + ':' + m[2] + '  ' + m[3], function() {
                        post('openFile', { path: m[1], line: parseInt(m[2], 10), endLine: parseInt(m[2], 10) });
                    }, 'arch-path');
                    b.title = m[1] + ':' + m[2];
                    d.appendChild(b);
                });
            }

            /** Where a source of an answer is drawn: its view, and its box in that view. */
            function locateSource(source, views) {
                if (source.kind === 'component') {
                    const view = views.find(function(v) { return v.id === 'logical'; });
                    return { view: view, node: view && view.nodes.find(function(n) { return n.id === 'l:c:' + source.target; }) };
                }
                if (source.kind === 'deployment') {
                    const view = views.find(function(v) { return v.id === 'deployment'; });
                    return { view: view, node: view && view.nodes.find(function(n) { return n.id.slice(2) === source.target; }) };
                }
                return locateFile(source.path, views);
            }

            /** Prefer the current logical view; Structure also covers files that
             *  have not yet been assigned to a logical component. */
            function locateFile(path, views) {
                const isFile = function(n) { return n.path === path && n.kind === 'file'; };
                const view = views.find(function(v) { return v.id === ui.view && v.nodes.some(isFile); })
                    || views.find(function(v) { return v.id === 'modules'; });
                return { view: view, node: view && view.nodes.find(isFile) };
            }

            /** The ⚡ search as a question answered: the answer, then the flow step by step. */
            function revealUnderstandingSource(source) {
                if (source.kind === 'document' || source.kind === 'commit' || source.kind === 'pr') {
                    post('openUnderstandingSource', { filter: currentFilter().id, source: source.id });
                    return;
                }
                const found = locateSource(source, (ui.payload.snapshot || {}).views || []);
                if (!found.node) {
                    // A file changed since the answer: still let the user inspect it.
                    if (source.kind === 'code') post('openFile', { path: source.path, line: source.start, endLine: source.end, fromSearch: true });
                    return;
                }
                ui.onlyFlagged = false;
                ui.selectedEdge = null;
                hiddenTags().clear();
                /** @type {any} */ (window).architectureFocus(found.node.id, found.view.id);
                A.renderToolbar();
            }

            /** Primary answer stays above node/edge details, with its own readable scroll area. */
            function renderUnderstanding(d, filter, result) {
                const panel = document.createElement('section'); panel.className = 'arch-understanding'; d.appendChild(panel);
                appendText(panel, 'h4', '', 'Answer');
                appendText(panel, 'p', 'arch-question', result.question);
                renderAttachments(panel, result.attachments || []);
                renderAnswerActions(panel, filter, result);
                if (result.saveMessage) appendText(panel, 'p', 'arch-muted', result.saveMessage);
                const body = document.createElement('div'); body.className = 'arch-understanding-body'; panel.appendChild(body);
                if (result.state !== 'ready' || !result.answer) renderAnswerProgress(body, result);
                else renderAnswer(body, result.answer);
            }

            function renderAttachments(panel, attachments) {
                if (!attachments.length) return;
                appendText(panel, 'p', 'arch-muted', 'Attachments: ' + attachments.map(function(path) { return path.split('/').pop(); }).join(', '));
            }

            function renderAnswerActions(panel, filter, result) {
                const actions = document.createElement('div'); actions.className = 'arch-understanding-actions'; panel.appendChild(actions);
                if (result.state === 'ready' && result.answer) {
                    const save = linkButton('Save as research', function() { post('saveSearchAnswer', { filter: filter.id }); }, 'arch-action');
                    save.disabled = result.saveMessage === 'Saving…'; actions.appendChild(save);
                } else if (result.state === 'failed') {
                    actions.appendChild(linkButton('Retry', function() { post('retryUnderstanding', { filter: filter.id }); }, 'arch-action'));
                }
                actions.appendChild(linkButton('Close this search', function() { post('deleteFilter', { id: filter.id }); ui.overlay = 'none'; }, 'arch-action'));
            }

            /** No answer to show yet: it is being read, or it failed. */
            function renderAnswerProgress(body, result) {
                const failed = result.state === 'failed';
                const message = appendText(body, 'p', failed ? 'arch-error' : 'arch-working',
                    failed ? 'Could not answer: ' + (result.message || 'The AI returned an empty answer.') : (result.message || 'Reading the project…'));
                message.setAttribute('role', 'status');
            }

            function renderAnswer(body, answer) {
                const sources = new Map((answer.sources || []).map(function(s) { return [s.id, s]; }));
                ['what', 'why', 'how', 'origin'].forEach(function(key) {
                    if (answer[key]) renderAnswerSection(body, answer, { key: key, sources: sources });
                });
                if (sources.size) {
                    appendText(body, 'h5', '', 'Sources');
                    sources.forEach(function(source) { body.appendChild(evidenceButton(source)); });
                }
            }

            function renderAnswerSection(body, answer, part) {
                const section = answer[part.key];
                appendText(body, 'h5', '', part.key[0].toUpperCase() + part.key.slice(1));
                appendText(body, 'div', 'arch-answer', section.text);
                if (part.key === 'origin' && !answer.originFound) appendText(body, 'p', 'arch-muted', 'No origin source found.');
                (section.sources || []).forEach(function(id) {
                    const source = part.sources.get(id);
                    if (source) body.appendChild(evidenceButton(source));
                });
            }

            function evidenceButton(source) {
                const b = linkButton('[' + source.id + '] ' + source.label, function() { revealUnderstandingSource(source); }, 'arch-path');
                b.title = source.kind + ': ' + (source.path ? source.path + ':' + source.start : source.target);
                return b;
            }

            function renderSearchAnswer(d, filter, answer) {
                appendText(d, 'h4', '', answer.question || filter.name);
                renderSearchSummary(d, filter, answer);
                (answer.steps || []).forEach(function(step) { renderSearchStep(d, step); });
                const save = linkButton('Save to docs/research', function() { post('saveSearchAnswer', { filter: filter.id }); }, 'arch-action');
                save.title = 'Keep this answer and its places as a Markdown document';
                d.appendChild(save);
                d.appendChild(linkButton('Close this search', function() {
                    post('deleteFilter', { id: filter.id }); ui.overlay = 'none';
                }, 'arch-action'));
            }

            function renderSearchSummary(d, filter, answer) {
                if (answer.answer) {
                    appendText(d, 'div', 'arch-answer', answer.answer);
                    return;
                }
                const summary = (ui.payload.searchSummaries || {})[filter.id];
                if (summary) appendText(d, 'p', '', summary);
            }

            function renderSearchStep(d, step) {
                if (!step.places || !step.places.length) return;
                appendText(d, 'h5', '', step.title);
                step.places.forEach(function(place) {
                    const b = linkButton(place.path.split('/').pop() + ':' + place.start + '  ' + place.title, function() {
                        post('openFile', { path: place.path, line: place.start, endLine: place.end, fromSearch: true });
                    }, 'arch-path');
                    b.title = place.path + ':' + place.start + '\u2013' + place.end + '\n' + place.why;
                    d.appendChild(b);
                    if (place.why) appendText(d, 'div', 'arch-muted arch-why', place.why);
                });
            }
        })(/** @type {any} */ (window).MVArchitecture);
