        // X-Ray tab: the pull request panels: the whole change, one changed file, and questions about either.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                appendText, changeRow, linkButton, openPRFile, post, render, renderDiffBox, renderPRHeader,
                renderPRWorkflowImpact, ui
            } = A;
            Object.assign(A, { renderPRFile, renderPRPanel });

            /** Questions about the change (or one file of it) and the AI's answers, plus the box to ask. */
            function renderAsk(d, path) {
                const pr = ui.payload.pr;
                const chat = (pr.chat || []).filter(function(entry) { return (entry.path || null) === (path || null); });
                if (chat.length) d.appendChild(chatBox(chat));
                d.appendChild(askForm(path));
            }

            function chatBox(chat) {
                const box = document.createElement('div'); box.className = 'arch-chat';
                chat.forEach(function(entry) {
                    appendText(box, 'div', 'q', entry.question);
                    const a = appendText(box, 'div', 'a', entry.answer || (entry.pending ? 'Thinking…' : ''));
                    if (entry.pending && entry.answer) a.textContent += ' …';
                });
                return box;
            }

            function askForm(path) {
                const form = document.createElement('form'); form.className = 'arch-ask';
                const input = document.createElement('textarea');
                input.placeholder = path ? 'Ask AI about this file\u2019s changes…' : 'Ask AI about this change…';
                input.rows = 2;
                const send = document.createElement('button'); send.type = 'submit'; send.className = 'arch-btn'; send.textContent = 'Ask';
                form.appendChild(input); form.appendChild(send);
                const key = path || '*';
                keepAskDraft(input, key);
                const submit = function(e) {
                    if (e) e.preventDefault();
                    const text = input.value.trim();
                    if (!text) return;
                    ui.askDraft[key] = '';
                    post('askPR', { question: text, path: path || '' });
                };
                form.addEventListener('submit', submit);
                input.addEventListener('keydown', function(e) { if (e.key === 'Enter' && !e.shiftKey) submit(e); });
                return form;
            }

            /** The panel is redrawn while answers stream in: keep what is being typed, and the focus. */
            function keepAskDraft(input, key) {
                ui.askDraft = ui.askDraft || {};
                input.value = ui.askDraft[key] || '';
                input.addEventListener('input', function() { ui.askDraft[key] = input.value; });
                input.addEventListener('focus', function() { ui.askFocus = key; });
                input.addEventListener('blur', function() { if (ui.askFocus === key) ui.askFocus = null; });
                if (ui.askFocus === key) setTimeout(function() { input.focus(); input.selectionStart = input.selectionEnd = input.value.length; }, 0);
            }

            /** One changed file: its diff (click a line to open it there), the review, questions. */
            function renderPRFile(d, path) {
                const pr = ui.payload.pr;
                const f = pr.files.find(function(x) { return x.path === path; });
                appendText(d, 'h4', '', path.split('/').pop());
                appendText(d, 'div', 'arch-muted', path + '  +' + f.additions + ' −' + f.deletions);
                d.appendChild(linkButton('Open file', function() { openPRFile(path); }, 'arch-action'));
                renderChangeExplanation(d, f);
                if (f.summary || (f.findings || []).length) d.appendChild(changeRow(f));
                renderDiffBox(d, path, null);
                appendText(d, 'h5', '', 'Ask AI');
                renderAsk(d, path);
            }

            /** The AI's reading of a file's change; asked for the first time the file is shown. */
            function renderChangeExplanation(d, f) {
                const p = document.createElement('p');
                if (f.changeSummary) {
                    p.textContent = f.changeSummary;
                } else {
                    if (!f.explaining) requestExplanation(f.path);
                    p.className = 'arch-muted'; p.textContent = 'Explaining the changes…';
                }
                d.appendChild(p);
            }

            function requestExplanation(path) {
                ui.explainRequested = ui.explainRequested || new Set();
                const key = ui.payload.pr.source.id + '|' + path;
                if (!ui.explainRequested.has(key)) { ui.explainRequested.add(key); post('explainPRFile', { path: path }); }
            }

            /** The PR X-Ray's side panel: the AI's architectural reading, then the files. */
            function renderPRPanel(d, snap) {
                const pr = ui.payload.pr;
                appendText(d, 'h4', '', pr ? pr.source.title : 'Pull request');
                if (!pr) {
                    appendText(d, 'p', '', 'Choose a pull request, your branch or your uncommitted changes above. The picture shows the parts of the X-Ray they touch; Analyze PR adds the AI\u2019s architectural review.');
                    return;
                }
                if (pr.info) renderPRHeader(d, pr.info);
                renderAnalysisState(d, pr);
                if (pr.analysis) renderAnalysis(d, snap, pr.analysis);
                renderPRWorkflowImpact(d, pr);
                renderPRTasks(d, pr);
                appendText(d, 'h5', '', 'Ask AI');
                renderAsk(d, null);
                renderDependencies(d, pr.dependencies || []);
                renderChangedFiles(d, pr);
            }

            function renderAnalysisState(d, pr) {
                if (pr.reviewOutdated) {
                    appendText(d, 'p', 'arch-muted', 'The code changed since this review and analysis. Use Review again for a fresh one.');
                }
                if (pr.analyzing) appendText(d, 'p', 'arch-muted', 'Analysing the change…');
                else if (!pr.analysis) d.appendChild(linkButton('Analyze PR (AI)', function() { post('analyzePR'); }, 'arch-action'));
            }

            function renderAnalysis(d, snap, analysis) {
                const verdict = document.createElement('div'); verdict.className = 'arch-badges';
                appendText(verdict, 'span', '', { approve: 'looks good', attention: 'needs attention', risky: 'risky' }[analysis.verdict] || analysis.verdict);
                d.appendChild(verdict);
                appendText(d, 'p', '', analysis.summary);
                if (analysis.impact.length) renderImpact(d, snap, analysis.impact);
                if (analysis.risks.length) renderRisks(d, analysis.risks);
                if (analysis.checks.length) renderChecks(d, analysis.checks);
            }

            function renderImpact(d, snap, impact) {
                appendText(d, 'h5', '', 'Impact');
                const names = new Map((snap.components || []).map(function(comp) { return [comp.id, comp.name]; }));
                impact.forEach(function(i) {
                    const row = linkButton((names.get(i.component) || i.component || 'Other') + ' · ' + i.risk + ' — ' + i.note, function() {
                        ui.selected = 'l:c:' + i.component; render('l:c:' + i.component);
                    });
                    d.appendChild(row);
                });
            }

            function renderRisks(d, risks) {
                appendText(d, 'h5', '', 'Risks');
                const list = document.createElement('ul');
                risks.forEach(function(r) { appendText(list, 'li', '', r); });
                d.appendChild(list);
            }

            function renderChecks(d, checks) {
                appendText(d, 'h5', '', 'What to check');
                checks.forEach(function(check) {
                    d.appendChild(linkButton(check.path.split('/').pop() + (check.line ? ':' + check.line : '') + ' — ' + check.note, function() {
                        post('openFile', { path: check.path, line: check.line || undefined });
                    }));
                });
            }

            function renderDependencies(d, deps) {
                if (!deps.length) return;
                appendText(d, 'h5', '', 'Links');
                deps.forEach(function(dep) {
                    appendText(d, 'div', 'arch-muted', (dep.change === 'added' ? '+ ' : '− ') + dep.source.split('/').pop() + ' → ' + dep.target.split('/').pop());
                });
            }

            function renderChangedFiles(d, pr) {
                appendText(d, 'h5', '', pr.files.length + ' changed files');
                if (pr.reviewSummary) appendText(d, 'p', '', pr.reviewSummary);
                pr.files.forEach(function(f) { d.appendChild(changeRow(f)); });
            }

            function countPRTasks(pr) {
                let count = 0;
                pr.files.forEach(function(f) { count += countFileTasks(f); });
                if (pr.analysis) count += pr.analysis.checks.length + pr.analysis.risks.length;
                return count;
            }

            /** The open findings of a file, or one task for a file the review did not pass without naming any. */
            function countFileTasks(f) {
                const findings = (f.findings || []).filter(function(x) { return !x.dismissed; }).length;
                return findings || (f.verdict && f.verdict !== 'ok' && f.summary ? 1 : 0);
            }

            /** What the review and the analysis found, as tasks: into the AI terminal (typed,
             *  not sent) or the clipboard. */
            function renderPRTasks(d, pr) {
                const count = countPRTasks(pr);
                if (!count) return;
                appendText(d, 'h5', '', count + (count === 1 ? ' task' : ' tasks') + ' found');
                const row = document.createElement('div'); row.className = 'arch-task-actions';
                const send = linkButton('Send to terminal', function() { post('prTasksToTerminal'); }, 'arch-action');
                send.title = 'Type the list at the AI terminal prompt (not sent: check it and press Enter)';
                const copy = linkButton('Copy', function() {
                    post('copyPRTasks');
                    copy.textContent = 'Copied'; setTimeout(function() { copy.textContent = 'Copy'; }, 1500);
                }, 'arch-action');
                copy.title = 'Copy the list as markdown tasks';
                const fixAll = linkButton('\u2726 Fix all', function() { post('prFixAll'); }, 'arch-action');
                fixAll.title = 'Send every task to the AI terminal and let it fix them (a GitHub pull request is checked out first)';
                row.appendChild(fixAll); row.appendChild(send); row.appendChild(copy);
                d.appendChild(row);
            }
        })(/** @type {any} */ (window).MVArchitecture);
