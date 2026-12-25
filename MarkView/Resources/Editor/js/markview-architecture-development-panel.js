        // X-Ray tab: the Development view in the details panel. Read-only: what is in progress, then module → files →
        // functions with lines and complexity before and after, and the line diff in the file change viewer.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const { addRow, appendText, development, linkButton, post, ui } = A;
            Object.assign(A, { renderDevelopmentPanel });

            /** The Development part of the panel, above what the panel shows anyway. False when it has nothing to say
             *  about `node`, or the view is off. A removed element has no other details: true then means "nothing else". */
            function renderDevelopmentPanel(d, node, idx) {
                const s = development.ready();
                if (!s) return false;
                const files = node ? filesOf(node, idx, s) : s.files;
                if (node && !files.length && !development.mark(node.id)) return false;
                const box = document.createElement('div'); box.className = 'arch-dev-panel';
                d.appendChild(box);
                // A file's own box shows the file; a module or the summary shows it once it is picked from their list.
                const own = node && node.path ? files.find(function(f) { return f.local === node.path; }) : null;
                const chosen = own || files.find(function(f) { return f.local === ui.developmentFile; });
                if (chosen) renderFile(box, chosen, !own);
                else if (node) renderGroup(box, node, files);
                else renderSummary(box, files, s);
                return development.isGhost(node);
            }

            /** The differing files a box stands for: its own file, semantic implementations, or those of everything inside it. */
            function filesOf(node, idx, s) {
                const paths = new Set();
                if (typeof A.representedFiles === 'function') {
                    A.representedFiles(node.id, idx).forEach(function(file) {
                        if (file && file.path) paths.add(file.path);
                    });
                }
                const seen = new Set();
                (function walk(n) {
                    if (!n || seen.has(n.id)) return;
                    seen.add(n.id);
                    if (n.path) paths.add(n.path);
                    (idx.children.get(n.id) || []).forEach(function(id) { walk(idx.byId.get(id)); });
                })(node);
                return s.files.filter(function(f) { return paths.has(f.local); });
            }

            function chip(parent, cls, text) {
                const span = document.createElement('span'); span.className = 'arch-dev-chip ' + cls; span.textContent = text;
                parent.appendChild(span);
                return span;
            }

            function heading(box, title, status) {
                const h = appendText(box, 'h4', '', title);
                if (status) chip(h, 'is-' + status, development.statusNames[status]);
                return h;
            }

            function statusCounts(files) {
                const n = { added: 0, modified: 0, removed: 0 };
                files.forEach(function(f) { n[f.detail.status] += 1; });
                return ['added', 'modified', 'removed'].filter(function(k) { return n[k]; })
                    .map(function(k) { return n[k] + ' ' + k; }).join(' · ');
            }

            function signed(n) { return (n > 0 ? '+' : n < 0 ? '−' : '±') + Math.abs(n); }

            /** "before → after (delta)". Something added has no "before": only what it is now is shown. Something
             *  removed has no "after", which is a dash. */
            function beforeAfter(before, after) {
                if (before == null && after != null) return String(after);
                const b = before == null ? '—' : String(before), a = after == null ? '—' : String(after);
                const delta = before != null && after != null ? ' (' + signed(after - before) + ')' : '';
                return b + ' → ' + a + delta;
            }

            function sum(files, key) {
                const known = files.filter(function(f) { return f.detail[key] != null; });
                return known.length ? known.reduce(function(a, f) { return a + f.detail[key]; }, 0) : null;
            }

            function fileList(box, files) {
                files.forEach(function(f) {
                    const row = linkButton('', function() { ui.developmentFile = f.local; A.renderDetails(); }, 'arch-dev-file arch-path');
                    chip(row, 'is-' + f.detail.status, development.statusNames[f.detail.status]);
                    row.appendChild(document.createTextNode(f.local + (f.detail.active ? '  · changing now' : '')));
                    box.appendChild(row);
                });
            }

            /** Nothing selected: the session, the files in progress here and what changed between the modules. */
            function renderSummary(box, files, s) {
                heading(box, 'Development');
                addRow(box, 'Session baseline', new Date(s.startedAt * 1000).toLocaleString());
                addRow(box, 'In progress here', files.length ? files.length + (files.length === 1 ? ' file' : ' files') + ' · ' + statusCounts(files) : 'nothing');
                if (s.counts.project !== s.counts.inScope) addRow(box, 'Whole project', s.counts.project + ' files');
                addRow(box, 'Lines', files.length ? beforeAfter(sum(files, 'locBefore'), sum(files, 'locAfter')) : '');
                fileList(box, files);
                renderExchanges(box, s);
                appendText(box, 'p', 'arch-muted', 'Read-only. Marks compare the files with the session baseline; “Start over” takes a new one.');
            }

            /** A module, component or folder: its totals and its files. */
            function renderGroup(box, node, files) {
                const mark = development.mark(node.id);
                heading(box, node.name.replace(/^✕ /, ''), mark ? mark.status : null);
                if (mark && mark.behind) chip(box, 'is-behind', 'data updating · analysis behind');
                addRow(box, 'Files in progress', files.length + ' · ' + statusCounts(files));
                addRow(box, 'Lines', beforeAfter(sum(files, 'locBefore'), sum(files, 'locAfter')));
                const measured = files.filter(function(f) { return f.detail.complexitySupported; });
                addRow(box, 'Complexity', measured.length
                    ? beforeAfter(sum(measured, 'complexityBefore'), sum(measured, 'complexityAfter'))
                        + (measured.length < files.length ? ' · ' + measured.length + ' of ' + files.length + ' files measured' : '')
                    : 'not available for these files');
                fileList(box, files);
            }

            function languageName(detail) { return detail.language || 'this kind of file'; }

            function complexityText(detail) {
                if (!detail.analysed) return 'not analysed yet in this session';
                if (!detail.complexitySupported) return 'not available for ' + languageName(detail);
                return beforeAfter(detail.complexityBefore, detail.complexityAfter);
            }

            function renderFile(box, file, withBack) {
                const detail = file.detail;
                if (withBack) box.appendChild(linkButton('‹ Files in progress', function() { ui.developmentFile = null; A.renderDetails(); }));
                heading(box, file.local.split('/').pop(), detail.status);
                appendText(box, 'p', 'arch-muted arch-path', file.local);
                if (detail.behind) chip(box, 'is-behind', 'data updating · analysis behind');
                addRow(box, 'Last change', detail.lastChange ? new Date(detail.lastChange * 1000).toLocaleTimeString() + (detail.active ? ' · changing now' : '') : 'before this view was opened');
                addRow(box, 'Lines', detail.analysed ? beforeAfter(detail.locBefore, detail.locAfter) : 'not analysed yet in this session');
                addRow(box, 'Complexity', complexityText(detail));
                renderFunctions(box, detail);
                const open = document.createElement('button');
                open.className = 'arch-btn'; open.textContent = 'Open line-by-line diff';
                open.title = 'The difference from the session baseline, in the file change viewer';
                open.onclick = function() { post('developmentDiff', { path: detail.path }); };
                box.appendChild(open);
            }

            function cell(row, text, cls) {
                const td = document.createElement('td');
                if (cls) td.className = cls;
                td.textContent = text;
                row.appendChild(td);
            }

            function renderFunctions(box, detail) {
                if (!detail.analysed) return;
                if (!detail.functionsSupported) {
                    appendText(box, 'p', 'arch-muted', 'Functions are not told apart for ' + languageName(detail) + ': the file is marked as a whole.');
                    return;
                }
                const functions = detail.functions || [];
                if (!functions.length) { appendText(box, 'p', 'arch-muted', 'No function was added, modified or removed.'); return; }
                const table = document.createElement('table'); table.className = 'arch-dev-table';
                const head = document.createElement('tr');
                [['Function', ''], ['Lines', 'num'], ['Complexity', 'num']].forEach(function(h) {
                    const th = document.createElement('th'); th.textContent = h[0]; if (h[1]) th.className = h[1];
                    head.appendChild(th);
                });
                table.appendChild(head);
                functions.forEach(function(f) {
                    const row = document.createElement('tr');
                    const name = document.createElement('td'); name.className = 'fn';
                    chip(name, 'is-' + f.status, development.statusNames[f.status]);
                    name.appendChild(document.createTextNode(' ' + f.name));
                    row.appendChild(name);
                    cell(row, beforeAfter(f.locBefore, f.locAfter), 'num');
                    cell(row, beforeAfter(f.complexityBefore, f.complexityAfter), 'num');
                    table.appendChild(row);
                });
                box.appendChild(table);
            }

            function changed(list) { return (list || []).filter(function(item) { return item.status !== 'unchanged'; }); }

            /** What the session changed between the parts: channels, exchanges with the outside and security. */
            function renderExchanges(box, s) {
                const organism = s.organism;
                if (!organism) {
                    if (s.organismBehind) chip(box, 'is-behind', 'channels and security: data updating');
                    else if (!s.organismInUse && s.files.length) {
                        appendText(box, 'p', 'arch-muted', 'Channel, exchange and security changes are shown once the Organism view has analysed the project.');
                    }
                    return;
                }
                const channels = changed(organism.channels), exchanges = changed(organism.externalExchanges), security = organism.security;
                if (s.organismBehind) chip(box, 'is-behind', 'channels and security: data updating · analysis behind');
                if (channels.length) appendText(box, 'h5', '', 'Channels');
                channels.forEach(function(c) {
                    const p = appendText(box, 'p', '', ' ' + c.sourceName + ' → ' + c.targetName);
                    p.insertBefore(chipElement(c.status), p.firstChild);
                });
                if (exchanges.length) appendText(box, 'h5', '', 'External exchanges');
                exchanges.forEach(function(x) {
                    const p = appendText(box, 'p', '', ' ' + x.peerName + ' (' + x.direction + (x.dataFormat ? ', ' + x.dataFormat : '') + ')');
                    p.insertBefore(chipElement(x.status), p.firstChild);
                });
                if (!security) return;
                const lines = [].concat(
                    (security.addedControlTitles || []).map(function(t) { return ['added', 'control: ' + t]; }),
                    (security.removedControlTitles || []).map(function(t) { return ['removed', 'control: ' + t]; }),
                    (security.newlyExposedBoundaries || []).map(function(t) { return ['removed', 'now exposed: ' + t]; }),
                    (security.newlyProtectedBoundaries || []).map(function(t) { return ['added', 'now protected: ' + t]; }));
                if (lines.length) appendText(box, 'h5', '', 'Security');
                lines.forEach(function(line) {
                    const p = appendText(box, 'p', '', ' ' + line[1]);
                    p.insertBefore(chipElement(line[0]), p.firstChild);
                });
            }

            function chipElement(status) {
                const span = document.createElement('span'); span.className = 'arch-dev-chip is-' + status;
                span.textContent = development.statusNames[status];
                return span;
            }
        })(/** @type {any} */ (window).MVArchitecture);
