        // X-Ray tab: the toolbar's controls as the payload and the chosen view leave them, and the comparison by date.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                codeViews, currentFilter, el, hiddenTags, isBook, isSearch, overlayApplies, post, renderDeployButton,
                renderFilterOptions, ui
            } = A;
            Object.assign(A, { askHistory, localDay, renderHistory, renderToolbar });

            // Overlays about code: they colour nothing in the Book.
            const codeOnly = { coverage: 1, tests: 1, bugs: 1, complexity: 1, pr: 1 };

            /** A search started outside the X-Ray (Explain with AI on a code element). */
            function activatePayloadFilter(p) {
                if (!p.activateFilter || p.activateFilter === ui.activatedFilter) return;
                ui.activatedFilter = p.activateFilter;
                const id = p.activateFilter.split('|')[0];
                if ((p.filters || []).some(function(f) { return f.id === id; })) ui.overlay = 'ai:' + id;
                if ((p.understandingAnswers || {})[id]) {
                    A.setDetailsHidden(false, false);
                    el.details.scrollTop = 0;
                    ui.selected = null; ui.selectedEdge = null;
                    ui.onlyFlagged = false;
                }
            }

            /** A one-off filter just typed becomes the overlay once Swift knows it. */
            function adoptTemporaryFilter(temp) {
                if (ui.pendingTemp && temp && temp.criterion === ui.pendingTemp) { ui.overlay = 'ai:' + temp.id; ui.pendingTemp = null; }
                if (!temp && ui.overlay.indexOf('ai:tmp-') === 0) ui.overlay = 'none';
            }

            /** A just-created filter becomes the active overlay. */
            function adoptNewFilter(p) {
                if (!ui.pendingFilterName) return;
                const made = (p.filters || []).find(function(f) { return f.name === ui.pendingFilterName; });
                if (made) { ui.overlay = 'ai:' + made.id; ui.pendingFilterName = null; }
            }

            /** Brings the chosen overlay in line with the filters Swift sent. */
            function syncFilters(p) {
                const temp = (p.filters || []).find(function(f) { return f.id.indexOf('tmp-') === 0; });
                adoptTemporaryFilter(temp);
                activatePayloadFilter(p);
                el.tempFilter.querySelector('button').hidden = !temp;
                if (temp && document.activeElement !== el.tempFilter.querySelector('input')) el.tempFilter.querySelector('input').value = temp.criterion;
                adoptNewFilter(p);
                // The PR X-Ray offers the overlays that colour a change's parts; AI filters rate parts as you zoom in.
                if (ui.prTab && ui.overlay.indexOf('ai:') === 0) ui.overlay = 'pr';
            }

            function renderOverlaySelect() {
                // Code metrics colour nothing in the Book: say so instead of offering them.
                Array.prototype.forEach.call(el.overlay.options, function(o) {
                    if (!codeOnly[o.value]) return;
                    o.disabled = isBook();
                    o.title = isBook() ? 'About code; in the Book use Importance, an AI filter, Freshness or Size' : '';
                });
                el.overlay.value = ui.overlay;
                el.overlay.disabled = ui.view === 'deployment' && !isSearch(currentFilter());
            }

            function renderAskBox() {
                // The ⚡ box asks a question in every view: the answer with its sources appears on
                // the right, and what it rests on turns red.
                const ask = el.tempFilter.querySelector('input');
                ask.placeholder = isBook() ? '⚡ Ask the book, e.g. how is a release published?' : '⚡ Ask the project, e.g. how is a plant identified?';
                el.tempFilter.title = 'Ask a question: the answer (what, why, how, where it comes from) with its sources appears on the right; the documents, sections and files it rests on turn red';
            }

            function renderNarrowing() {
                el.flagged.checked = ui.onlyFlagged;
                el.flagged.parentElement.hidden = !overlayApplies() || ui.overlay === 'size';
                el.hide.hidden = !codeViews[ui.view];
                el.hide.value = Array.from(hiddenTags()).join(',');
            }

            function renderPRSources(p) {
                const sources = p.prSources || [];
                const selected = p.pr ? p.pr.source.id : '';
                el.prSource.textContent = '';
                const placeholder = document.createElement('option');
                placeholder.value = ''; placeholder.textContent = sources.length ? 'Choose a change…' : 'No git changes found';
                el.prSource.appendChild(placeholder);
                sources.forEach(function(s) {
                    const o = document.createElement('option'); o.value = s.id; o.textContent = s.title;
                    if (s.id === selected) o.selected = true;
                    el.prSource.appendChild(o);
                });
            }

            function isCustomView() { return ui.view === 'process' || ui.view === 'organism' || ui.view === 'living'; }

            /** Which controls the PR X-Ray, a folder X-Ray and the process and organism views do without. */
            function renderModeVisibility(p, prTab) {
                const custom = isCustomView();
                el.views[0].parentElement.hidden = prTab;
                // Complexity, size and the other overlays work on a change too: its parts keep their marks.
                el.overlay.hidden = custom;
                el.tempFilter.hidden = prTab || custom;
                el.prMap.hidden = !prTab;
                Array.prototype.forEach.call(el.prMap.querySelectorAll('[data-arch-pr-map]'), function(b) {
                    b.classList.toggle('on', b.getAttribute('data-arch-pr-map') === ui.prMap);
                });
                // Comparison with a date stands on its own (BUG-110): the project X-Ray offers it too, not only the PR X-Ray.
                // A folder X-Ray has no comparison view to open, so it does not.
                el.prDate.hidden = p.mode === 'folder' || custom;
                el.hide.hidden = el.hide.hidden || prTab;
                el.flagged.parentElement.hidden = el.flagged.parentElement.hidden || prTab;
                el.prOpen.hidden = prTab;
            }

            function analyzePRCaption(pr) {
                if (pr && pr.analyzing) return 'Analysing…';
                return pr && pr.analysis ? 'Analyze again' : 'Analyze PR';
            }

            function renderPRButtons(p, prTab) {
                const prMode = prTab || (overlayApplies() && ui.overlay === 'pr');
                el.analyzePR.hidden = !prTab;
                el.prNumber.hidden = !prTab;
                el.analyzePR.disabled = !p.pr || !!(p.pr && p.pr.analyzing);
                el.analyzePR.textContent = analyzePRCaption(p.pr);
                el.prSource.hidden = !prMode;
                el.review.hidden = !prMode;
                el.review.disabled = !p.pr || p.busy;
                // After a review: the code may have changed — read it again and review anew.
                el.review.textContent = p.pr && p.pr.reviewed ? 'Review again' : 'Review with AI';
                el.review.title = p.pr && p.pr.reviewed
                    ? 'Reload the change as it is now and review it again (no cached answers)'
                    : 'AI review of every changed file';
            }

            function analyzeTitle(p) {
                if (ui.view !== 'code') return 'Describe modules and map deployment with the selected AI assistant';
                return p.automaticAnalysis === false ? 'Analyze the code of this folder again now: components and layers (traces stay manual)'
                    : 'Analyze the code again now: components, layers and automatic scenarios (manual traces are kept)';
            }

            function renderAnalyzeButtons(p) {
                el.codeTrace.hidden = ui.view !== 'code' || p.mode === 'pr';
                el.analyze.hidden = isCustomView();
                el.detailsToggle.hidden = isCustomView();
                renderHistory();
                el.analyze.disabled = !!p.busy || !p.snapshot;
                el.analyze.textContent = ui.view === 'code' ? 'Refresh' : 'Analyze';
                // A folder X-Ray has no automatic pipeline: its Refresh re-reads components and layers only.
                el.analyze.title = analyzeTitle(p);
                el.rescan.disabled = !!p.busy;
            }

            // The progress bar shows the analysis; the status line covers everything else.
            function renderStatusLine(p) {
                const codeOverlayInBook = isBook() && codeOnly[ui.overlay] ? 'This overlay is about code. In the Book use Importance, an AI filter, Freshness or Size.' : '';
                const statusText = p.error || (ui.progress ? '' : p.status) || codeOverlayInBook || '';
                el.status.textContent = statusText;
                el.status.className = p.error ? 'arch-error' : (statusText ? 'arch-working' : '');
            }

            function renderToolbar() {
                const p = ui.payload || {};
                syncFilters(p);
                renderFilterOptions();
                el.views.forEach(function(b) { b.classList.toggle('on', b.getAttribute('data-arch-view') === ui.view); });
                renderOverlaySelect();
                renderAskBox();
                renderNarrowing();
                renderPRSources(p);
                const prTab = p.mode === 'pr';
                renderModeVisibility(p, prTab);
                renderPRButtons(p, prTab);
                renderAnalyzeButtons(p);
                renderDeployButton();
                renderStatusLine(p);
            }

            // ------------------------------------------------------- comparison by date

            function localDay(date) {
                const pad = function(n) { return String(n).padStart(2, '0'); };
                return date.getFullYear() + '-' + pad(date.getMonth() + 1) + '-' + pad(date.getDate());
            }

            /** Ask Swift for the commits of the chosen day (every local branch; the day is the user's own calendar day). */
            function askHistory() {
                if (el.historyDay.value) post('historyCommits', { day: el.historyDay.value });
                renderHistory();
            }

            function historyKey(day, h) {
                const commits = h ? (h.commits || []).map(function(c) { return c.sha; }).join(',') : '';
                return [day, h && h.day, h && h.state, commits].join('|');
            }

            /** What stands in place of the commit list, or null when there are commits to show. */
            function historyNote(day, h) {
                if (!day) return 'Choose a day.';
                if (!h || h.day !== day || h.state === 'loading') return 'Reading the history…';
                if (h.state === 'unavailable') return 'The history could not be read. Is this folder a git repository?';
                return h.commits.length ? null : 'No commits were made on this day.';
            }

            function historyRow(c) {
                const row = document.createElement('button');
                row.type = 'button'; row.className = 'arch-history-row';
                row.title = c.sha + '\n' + c.subject;
                [['when', new Date(c.time * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })],
                 ['sha', c.short], ['what', c.subject], ['who', c.author]].forEach(function(part) {
                    const span = document.createElement('span');
                    span.className = part[0]; span.textContent = part[1];
                    row.appendChild(span);
                });
                row.addEventListener('click', function() {
                    ui.historyOpen = false;
                    post('compareWithCommit', { sha: c.sha });
                    renderHistory();
                });
                return row;
            }

            /** The date picker (project X-Ray and PR X-Ray): a day first, then one of the commits made that day, to compare the
             *  working copy with. A day without commits says so. */
            function renderHistory() {
                const p = ui.payload || {};
                const open = ui.historyOpen && p.mode !== 'folder';
                el.history.hidden = !open;
                if (!open) { delete el.historyList.dataset.key; return; }
                const list = el.historyList;
                const day = el.historyDay.value, h = p.history;
                // The list is rebuilt only when it differs: a progress tick must not replace the row under the pointer.
                const key = historyKey(day, h);
                if (list.dataset.key === key) return;
                list.dataset.key = key;
                list.textContent = '';
                const note = historyNote(day, h);
                if (note) {
                    const div = document.createElement('div');
                    div.className = 'arch-history-note'; div.textContent = note;
                    list.appendChild(div);
                    return;
                }
                h.commits.forEach(function(c) { list.appendChild(historyRow(c)); });
            }
        })(window['MVArchitecture']);
