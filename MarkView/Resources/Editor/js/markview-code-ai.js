        // ============================================================================
        // Code viewer: AI on a selection. Select code → "✦ Ask AI": Explain / Find bugs / Improve or an
        // own question. Answers stream in as Markdown; follow-up questions keep the conversation.
        // ============================================================================
        (function(page) {

            const main = page.main;
            const askButton = page.element('button', 'code-ask-btn', '✦ Ask AI');
            askButton.title = 'Ask the AI about the selected code'; askButton.hidden = true;
            document.body.appendChild(askButton);
            page.askButton = askButton;
            page.aiPanel = null;
            let ai = null;           // {id, range, turns: [{q, a, done, error, activity}]}
            // AI text never runs as HTML (the document renderer allows HTML; this one does not).
            const aiMd = page.win.markdownit ? page.win.markdownit({ html: false, linkify: true, breaks: false }) : null;

            // The selected text's range, or the whole line at `y` (the mouse) / the cursor's line.
            function selectedSpan(view, y) {
                const sel = view.state.selection.main;
                if (!sel.empty) return { from: sel.from, to: sel.to };
                const pos = y != null ? view.posAtCoords({ x: view.contentDOM.getBoundingClientRect().left + 40, y: y }, false) : null;
                const line = view.state.doc.lineAt(pos != null ? pos : sel.head);
                return { from: line.from, to: line.to };
            }

            /** Lines of the selection, or the line at `y` (the mouse) / the cursor's line. */
            function selectionRange(y) {
                const view = page.cmView();
                if (!view) return null;
                const doc = view.state.doc;
                const span = selectedSpan(view, y);
                const start = doc.lineAt(span.from).number, end = doc.lineAt(span.to).number;
                return { start: start, end: end, text: view.state.sliceDoc(span.from, span.to) };
            }
            page.selectionRange = selectionRange;

            // Where the button goes: the end of a selection worth asking about, or nowhere.
            function askAnchor() {
                const view = page.cmView();
                if (!view || page.aiPanel) return null;
                const sel = view.state.selection.main;
                if (sel.empty || view.state.sliceDoc(sel.from, sel.to).trim().length < 2) return null;
                return view.coordsAtPos(sel.to) || view.coordsAtPos(sel.from);
            }

            function placeAskButton() {
                const at = askAnchor();
                if (!at) { askButton.hidden = true; return; }
                const box = main.getBoundingClientRect();
                askButton.hidden = false;
                askButton.style.left = Math.min(at.right + 8, box.right - 110) + 'px';
                askButton.style.top = Math.max(box.top + 4, Math.min(at.bottom + 4, box.bottom - 60)) + 'px';
            }
            main.addEventListener('mouseup', function() { setTimeout(placeAskButton, 0); });
            main.addEventListener('keyup', function(e) { if (e.shiftKey || e.key === 'Shift') placeAskButton(); });
            main.addEventListener('scroll', function() { askButton.hidden = true; }, true);
            askButton.addEventListener('mousedown', function(e) { e.preventDefault(); });   // keep the selection
            askButton.addEventListener('click', function() { openAI(selectionRange()); });

            function createPanel(range) {
                const panel = page.element('div', 'code-ai');
                panel.innerHTML = '<div class="code-ai-head"><b>✦ Ask AI</b><span class="code-ai-range"></span>'
                    + '<button class="code-ai-close" title="Close">✕</button></div>'
                    + '<pre class="code-ai-snippet"></pre>'
                    + '<div class="code-ai-quick"><button data-q="Explain what this code does, step by step, and why.">Explain</button>'
                    + '<button data-q="Review this code for bugs, edge cases and risks. For each problem: how it shows up and how to fix it.">Find bugs</button>'
                    + '<button data-q="How could this code be simpler, clearer or faster? Show the improved version.">Improve</button>'
                    + '<button data-q="Where and how is this code used in the project, and what depends on it?">Where used</button></div>'
                    + '<div class="code-ai-log"></div>'
                    + '<form class="code-ai-form"><textarea rows="2" placeholder="Ask about this code… (↵ to send, ⇧↵ new line)"></textarea>'
                    + '<button type="submit">Ask</button></form>';
                page.find(panel, '.code-ai-range').textContent = 'L' + range.start + (range.end !== range.start ? '–' + range.end : '')
                    + (page.currentFile ? ' · ' + page.currentFile : '');
                const lines = range.text.split('\n');
                page.find(panel, '.code-ai-snippet').textContent = lines.slice(0, 6).join('\n') + (lines.length > 6 ? '\n…' : '');
                return panel;
            }

            // The close button, the ready-made questions and the form; answers the question field.
            function wirePanel(panel) {
                page.find(panel, '.code-ai-close').onclick = closeAI;
                panel.querySelectorAll('.code-ai-quick button').forEach(function(b) {
                    b.onclick = function() { askAI(b.getAttribute('data-q'), b.textContent); };
                });
                const form = page.find(panel, '.code-ai-form');
                const input = page.find(form, 'textarea');
                form.addEventListener('submit', function(e) {
                    e.preventDefault();
                    const q = input.value.trim();
                    if (!q) return;
                    input.value = '';
                    askAI(q, q);
                });
                input.addEventListener('keydown', function(e) {
                    if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); form.requestSubmit(); }
                    if (e.key === 'Escape') { e.preventDefault(); closeAI(); }
                });
                return input;
            }

            function openAI(range) {
                if (!range || !range.text.trim()) return;
                askButton.hidden = true;
                closeAI();
                ai = { id: 'ai-' + Date.now(), range: range, turns: [] };
                page.aiPanel = createPanel(range);
                const input = wirePanel(page.aiPanel);
                main.appendChild(page.aiPanel);
                input.focus();
            }
            page.openAI = openAI;

            function lastTurn() {
                return ai.turns[ai.turns.length - 1];
            }

            function answering() {
                const last = lastTurn();
                return !!(last && !last.done);
            }

            function closeAI() {
                if (ai && answering()) page.post('askStop', { id: ai.id });
                if (page.aiPanel) page.aiPanel.remove();
                page.aiPanel = null; ai = null;
            }
            page.closeAI = closeAI;

            function askAI(question, label) {
                if (!ai) return;
                if (answering()) return;   // one question at a time
                const history = ai.turns.filter(function(t) { return t.done && !t.error; })
                    .map(function(t) { return { q: t.q, a: t.a }; });
                ai.turns.push({ q: question, label: label, a: '', done: false, activity: 'Thinking…' });
                renderAI();
                page.post('askAI', { id: ai.id, question: question, text: ai.range.text, start: ai.range.start,
                                     end: ai.range.end, history: history });
            }

            /** `path:line` in an answer opens that place. */
            function linkPlaces(el) {
                el.querySelectorAll('code').forEach(function(code) {
                    const m = code.textContent.match(/^([\w./@\-\[\]]+\.[A-Za-z0-9]+):(\d+)(?:[-–](\d+))?$/);
                    if (!m || code.closest('pre')) return;
                    code.classList.add('code-ai-place');
                    code.title = 'Open ' + m[1] + ' at line ' + m[2];
                    code.onclick = function() { page.post('navOpen', { path: m[1], target: +m[2], line: page.cursorLine() }); };
                });
            }

            function answerHTML(text) {
                const escape = page.win.mvKit.escapeHtml;
                if (!aiMd) return escape(text).replace(/\n/g, '<br>');
                const renderedAI = aiMd.render(text);
                return (typeof page.win.sanitizeMarkdownHTML === 'function')
                    ? page.win.sanitizeMarkdownHTML(renderedAI)
                    : '<pre class="sanitization-error">' + escape(text) + '</pre>';
            }

            function workingStatus(turn) {
                const status = page.element('div', 'code-ai-status');
                status.innerHTML = '<span class="code-ai-dot"></span><span></span><button>Stop</button>';
                status.children[1].textContent = turn.activity || 'Writing…';
                page.find(status, 'button').onclick = function() { page.post('askStop', { id: ai.id }); };
                return status;
            }

            // What follows an answer: the progress while it is written, or how it ended badly.
            function turnStatus(turn) {
                if (!turn.done) return workingStatus(turn);
                if (!turn.error && !turn.stopped) return null;
                return page.element('div', 'code-ai-status error', turn.error ? 'Failed: ' + turn.error : 'Stopped.');
            }

            function appendTurn(log, turn) {
                const q = page.element('div', 'code-ai-q', turn.label);
                const a = page.element('div', 'code-ai-a markdown-body');
                if (turn.a) {
                    a.innerHTML = answerHTML(turn.a);
                    linkPlaces(a);
                }
                const status = turnStatus(turn);
                if (status) a.appendChild(status);
                log.appendChild(q); log.appendChild(a);
            }

            function renderAI() {
                if (!page.aiPanel || !ai) return;
                const log = page.find(page.aiPanel, '.code-ai-log');
                log.textContent = '';
                ai.turns.forEach(function(turn) { appendTurn(log, turn); });
                page.aiPanel.querySelectorAll('.code-ai-quick button, .code-ai-form button').forEach(function(b) {
                    b.disabled = answering();
                });
                log.scrollTop = log.scrollHeight;
            }

            function updateTurn(turn, event) {
                if (event.text !== undefined && (event.text || event.done)) turn.a = event.text || turn.a;
                if (event.activity) turn.activity = event.activity;
                else if (event.text) turn.activity = 'Writing…';
                if (event.done) finishTurn(turn, event);
            }

            function finishTurn(turn, event) {
                turn.done = true; turn.error = event.error || null; turn.stopped = !!event.stopped;
            }

            page.receiveAnswer = function(event) {
                if (!ai || event.id !== ai.id) return;
                const turn = lastTurn();
                if (!turn) return;
                updateTurn(turn, event);
                renderAI();
            };
        })(mvCodePage);
