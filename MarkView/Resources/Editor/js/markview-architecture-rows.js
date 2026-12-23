        // X-Ray tab: building blocks of the details panel: a text element, a changed file's row and its review findings.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                linkButton, openPRFile, palette, post, ui
            } = A;
            Object.assign(A, { appendText, changeRow });

            /** A new `tag` element holding `text`, appended to `parent`. */
            function appendText(parent, tag, className, text) {
                const e = document.createElement(tag);
                if (className) e.className = className;
                e.textContent = text;
                parent.appendChild(e);
                return e;
            }

            /** One review finding with what can be done about it. */
            function findingRow(f, finding, index) {
                const wrap = document.createElement('div');
                wrap.className = 'arch-finding-box' + (finding.dismissed ? ' arch-dismissed' : '');
                const b = linkButton('L' + finding.line + ' \u00B7 ' + finding.message, function() {
                    post('openFile', { path: f.path, line: finding.line, endLine: finding.line });
                }, 'arch-finding arch-' + finding.severity);
                wrap.appendChild(b);
                wrap.appendChild(findingActions(f, finding, index));
                if (finding.explanation && !finding.dismissed) appendText(wrap, 'p', 'arch-finding-explanation', finding.explanation);
                return wrap;
            }

            function findingActions(f, finding, index) {
                const row = document.createElement('div'); row.className = 'arch-finding-actions';
                // One object for every button of the finding: a button posts what it holds when clicked.
                const fields = { path: f.path, index: index };
                function act(label, action, title) {
                    const a = linkButton(label, function() { post(action, fields); });
                    a.title = title; row.appendChild(a); return a;
                }
                if (!finding.dismissed) openFindingActions(act, finding, fields);
                act(finding.dismissed ? 'Restore' : '\u2715 Dismiss', 'prFindingDismiss', finding.dismissed ? 'Show it again' : 'Not a real problem: hide it and leave it out of the tasks');
                return row;
            }

            /** What can be done about a finding that was not dismissed. */
            function openFindingActions(act, finding, fields) {
                act('\u2726 Fix it', 'prFindingFix', 'Send to the AI terminal to fix (a GitHub pull request is checked out first)');
                const ex = act(finding.explaining ? 'Explaining\u2026' : '\u2726 Explain', 'prFindingExplain', 'Why this is a problem and how to fix it');
                if (finding.explaining) ex.disabled = true;
                const pr = ui.payload && ui.payload.pr;
                if (pr && pr.info) githubFindingActions(act, finding, fields);
            }

            function githubFindingActions(act, finding, fields) {
                const c = act(finding.commented ? '\u2713 Commented' : 'Comment on PR', 'prFindingComment', 'Post as a review comment on this line');
                if (finding.commented) c.disabled = true;
                if (finding.issueURL) {
                    act('Issue \u2197', 'openURL', 'Open the issue created from this finding');
                    fields.url = finding.issueURL;
                } else {
                    act('+ Issue', 'prFindingIssue', 'Create a GitHub issue from this finding');
                }
            }

            function changeRow(f) {
                const wrap = document.createElement('div'); wrap.className = 'arch-change';
                const head = document.createElement('button'); head.className = 'arch-link arch-path';
                const dot = document.createElement('i');
                dot.style.background = verdictColor(f.verdict);
                head.appendChild(dot);
                head.appendChild(document.createTextNode(f.path + (f.deleted ? '  removed −' + f.deletions : '  +' + f.additions + ' −' + f.deletions)));
                head.onclick = function() { openPRFile(f.path); };
                wrap.appendChild(head);
                if (f.summary) appendText(wrap, 'p', '', f.summary);
                (f.findings || []).forEach(function(finding, index) { wrap.appendChild(findingRow(f, finding, index)); });
                return wrap;
            }

            function verdictColor(verdict) {
                const c = palette();
                if (verdict === 'bug') return c.bad;
                if (verdict === 'concern') return c.warn;
                return verdict === 'ok' ? c.ok : c.info;
            }
        })(/** @type {any} */ (window).MVArchitecture);
