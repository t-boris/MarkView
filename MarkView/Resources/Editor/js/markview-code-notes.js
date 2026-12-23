        // ============================================================================
        // Code viewer: the margin notes of the current lens — the explanation's sections, the changes
        // of a pull request, the Audit's problems or the places of a ⚡ search.
        // ============================================================================
        (function(page) {

            let prFocusApplied = null;     // the file a PR X-Ray opened on its change (applied once)
            let prRequested = null;        // the file whose change explanation was asked for
            let searchFocusApplied = null; // the file a ⚡ search opened on its places (applied once)

            function showLens(value) {
                page.notesHidden = false;
                page.renderLensOptions();
                page.lens.value = value;
            }

            function openOnFocus(st) {
                // Opened from the PR X-Ray: start on the change.
                if (st.pr && st.pr.focus && prFocusApplied !== page.currentFile) {
                    prFocusApplied = page.currentFile;
                    showLens('pr');
                }
                // Opened from the ⚡ search's answer: start on its places in this file.
                if (st.search && st.search.focus && searchFocusApplied !== page.currentFile) {
                    searchFocusApplied = page.currentFile;
                    showLens('search');
                }
            }

            function updateAuditButton(auditShown) {
                const auditState = page.auditState, auditButton = page.auditButton;
                auditButton.hidden = !auditState || (auditShown && !page.notesHidden);
                if (!auditState) return;
                const count = auditState.places.length;
                const serious = auditState.places.filter(function(p) { return p.level === 'critical'; }).length;
                auditButton.textContent = '⚠ Audit · ' + count;
                auditButton.classList.toggle('serious', serious > 0);
                auditButton.title = count + (count === 1 ? ' problem' : ' problems')
                    + ' found by the Audit in this file' + (serious ? ', ' + serious + ' serious' : '');
            }

            page.renderNotes = function() {
                const st = page.notesState || {};
                openOnFocus(st);
                const lens = page.lens;
                const auditShown = lens.value === 'audit' && !!page.auditState;
                updateAuditButton(auditShown);
                if (auditShown) renderAuditNotes();
                else if (lens.value === 'search' && st.search) renderSearchNotes(st);
                else if (lens.value === 'pr' && st.pr) renderPRNotes(st);
                else renderExplanationNotes(st);
            };

            // Hidden notes come back without a new AI call.
            function showPanel(hidden) {
                page.notes.hidden = hidden;
                page.explainButton.hidden = !page.notes.hidden;
                page.container.classList.toggle('with-notes', !page.notes.hidden);
            }

            function setStatus(text, kind) {
                page.notesStatus.textContent = text;
                page.notesStatus.className = 'code-notes-status' + kind;
            }

            function clearTrack() {
                page.track.textContent = '';
                page.marked = [];
            }

            function finishNotes(renderLegend) {
                page.renderBands();
                renderLegend();
                page.queueLayout();
            }

            // One note and the bar of its lines. `note` is {start, end, title, meta, body, bar, edge};
            // a click on the card goes to its lines.
            function createNote(note) {
                const span = page.element('div', 'code-note-span');
                span.style.background = note.bar;
                const card = page.element('div', 'code-note');
                card.dataset.start = note.start; card.dataset.end = note.end;
                card.style.borderLeftColor = note.edge;
                card.style.setProperty('--note-color', note.edge);
                const head = page.element('div', 'code-note-title', note.title);
                head.appendChild(page.element('span', 'code-note-meta', note.meta));
                const body = page.element('div', 'code-note-body', note.body);
                card.appendChild(head); card.appendChild(body);
                card.onclick = function() { if (page.viewer) page.viewer.gotoLine(note.start, note.end); };
                return { span: span, card: card, body: body };
            }

            function appendNote(note) {
                page.track.appendChild(note.span); page.track.appendChild(note.card);
            }

            function zoomOnDoubleClick(card, start, end) {
                card.ondblclick = function() { page.zoomToSection(start, end); };
            }

            // --- The explanation and its rating filters --------------------------------

            function explanationStatus(st) {
                if (st.error) return st.error;
                if (st.working) return st.activity || 'Working…';
                return st.stale ? 'File changed — explain again' : '';
            }

            function showExplanationPanel(st) {
                const exp = st.explanation;
                showPanel(page.notesHidden || (!exp && !st.working && !st.error));
                page.explainButton.textContent = exp ? '✦ Notes' : '✦ Explain';
                page.explainButton.title = exp ? 'Show the notes for this file' : 'Explain this file section by section (AI)';
                const kind = st.error ? ' error' : st.working ? ' working' : '';
                setStatus(explanationStatus(st), kind);
                page.renderLensOptions();
                page.info.title = exp ? exp.summary : '';
                page.info.hidden = !exp;
            }

            // What the lens shows beyond the explanation; asks Swift for what is not there yet.
            function lensData(st) {
                const lens = page.lens.value;
                const ratings = page.currentRatings();
                const fresh = lens === 'freshness' ? st.explanation.freshness : null;
                if (lens === 'freshness' && !fresh && !st.working) page.post('freshness');
                if (page.needsRating() && !ratings && !st.working) page.post('rate', { filter: lens });
                return { ratings: ratings, fresh: fresh, working: st.working };
            }

            // What one section shows under the current lens.
            function sectionView(section, shown) {
                const key = 's' + section.startLine;
                const rating = shown.ratings ? shown.ratings[key] : null;
                const changed = shown.fresh ? shown.fresh[key] : null;
                const lens = page.lens.value;
                const fromExplanation = lens === 'explain' || (lens === 'importance' && !rating);
                return { section: section, rating: rating, changed: changed, fromExplanation: fromExplanation,
                         level: sectionLevel(section, { rating: rating, changed: changed, fromExplanation: fromExplanation }) };
            }

            function sectionLevel(section, view) {
                if (view.fromExplanation) return section.importance;
                if (page.lens.value === 'freshness') return view.changed ? page.freshnessLevel(view.changed) : null;
                return view.rating ? view.rating.level : null;
            }

            function sectionMeta(view) {
                const lines = 'L' + view.section.startLine + '–' + view.section.endLine;
                if (page.lens.value === 'freshness') return lines + (view.changed ? ' · ' + page.ago(view.changed) : '');
                if (!view.level) return lines;
                return lines + ' · ' + (view.rating && view.rating.provisional ? '≈ ' : '') + view.level;
            }

            function sectionBody(view, working) {
                if (view.fromExplanation || page.lens.value === 'freshness') return view.section.explanation;
                if (view.rating) return view.rating.reason;
                return working ? 'Rating…' : '';
            }

            function markSection(view) {
                if (!view.level) return;
                const section = view.section;
                page.marked.push({ start: section.startLine, end: section.endLine, level: view.level, title: section.title,
                                   color: view.changed ? page.freshnessColor(view.changed) : null });
            }

            function appendSectionNote(view, working) {
                const section = view.section;
                markSection(view);
                // Freshness is a continuous scale; the other lenses have discrete levels.
                const color = view.changed ? page.freshnessColor(view.changed) : page.levelColors[view.level];
                const note = createNote({ start: section.startLine, end: section.endLine, title: section.title,
                                          meta: sectionMeta(view), body: sectionBody(view, working),
                                          bar: color || 'transparent', edge: color || 'var(--border-color)' });
                // Keyword match not yet confirmed by the AI.
                if (view.rating && view.rating.provisional) { note.card.style.borderLeftStyle = 'dashed'; note.card.classList.add('provisional'); }
                note.card.title = section.title + ' (L' + section.startLine + '–' + section.endLine + ')\n\n' + note.body.textContent;
                zoomOnDoubleClick(note.card, section.startLine, section.endLine);
                appendNote(note);
            }

            function renderExplanationNotes(st) {
                const exp = st.explanation;
                showExplanationPanel(st);
                clearTrack();
                if (!exp) { page.renderBands(); page.renderLegend(); return; }
                const shown = lensData(st);
                exp.sections.forEach(function(section) {
                    appendSectionNote(sectionView(section, shown), shown.working);
                });
                finishNotes(page.renderLegend);
            }

            // --- Pull request ------------------------------------------------------------

            // A new diff (the change moved on) needs its own explanation.
            function requestPRExplanation(pr) {
                const requestKey = page.currentFile + '|' + pr.diffKey;
                if (!pr.explained && !pr.explaining && prRequested !== requestKey) {
                    prRequested = requestKey;
                    page.post('explainPR');
                }
            }

            function markPRLines(pr) {
                const marked = page.marked;
                pr.added.forEach(function(r) { marked.push({ start: r[0], end: r[1], level: 'added', title: 'Added' }); });
                pr.removed.forEach(function(r) {
                    marked.push({ start: r[0], end: r[0], level: 'removed', title: r[1] + (r[1] === 1 ? ' line' : ' lines') + ' removed' });
                });
                if (pr.deletedLines) marked.push({ start: 1, end: pr.deletedLines, level: 'removed', title: 'Removed by this change' });
            }

            function diffBlock(lines) {
                const diff = page.element('pre', 'code-note-diff');
                lines.forEach(function(line) {
                    const row = page.element('div', line[0] === '+' ? 'add' : line[0] === '-' ? 'del' : '', line);
                    diff.appendChild(row);
                });
                return diff;
            }

            function appendChangeNote(change, explaining) {
                const color = page.levelColors[change.kind] || page.levelColors.changed;
                const lines = 'L' + change.start + (change.end !== change.start ? '–' + change.end : '');
                const note = createNote({ start: change.start, end: change.end, title: change.title,
                                          meta: lines + (change.kind ? ' · ' + change.kind : ''),
                                          body: change.why || (explaining ? 'Explaining…' : ''), bar: color, edge: color });
                if (change.diff && change.diff.length) note.card.appendChild(diffBlock(change.diff));
                note.card.title = change.title + '\n\n' + (change.why || '');
                zoomOnDoubleClick(note.card, change.start, change.end);
                appendNote(note);
            }

            /** "Pull request" lens: added lines and removal points on the code, and each change
             *  of the selected pull request with what it does and why, and its own diff lines. */
            function renderPRNotes(st) {
                const pr = st.pr;
                showPanel(page.notesHidden);
                page.renderLensOptions();
                setStatus(pr.explaining ? 'Explaining the changes…' : '', pr.explaining ? ' working' : '');
                page.info.title = pr.summary || '';
                page.info.hidden = !pr.summary;
                requestPRExplanation(pr);
                clearTrack();
                markPRLines(pr);
                pr.changes.forEach(function(change) { appendChangeNote(change, pr.explaining); });
                finishNotes(function() { renderPRLegend(pr); });
            }

            function legendHeading(title, counts) {
                page.legend.appendChild(page.element('b', undefined, title));
                page.legend.appendChild(page.element('span', undefined, counts));
            }

            function legendLine(className, text) {
                page.legend.appendChild(page.element('div', className, text));
            }

            function renderPRLegend(pr) {
                const legend = page.legend;
                legend.textContent = '';
                legend.hidden = page.notes.hidden;
                legendHeading(pr.title, ' +' + pr.additions + ' −' + pr.deletions + ' · ' + pr.changes.length + (pr.changes.length === 1 ? ' change' : ' changes'));
                ['added', 'changed', 'removed'].forEach(function(kind) {
                    const key = page.element('span', 'code-legend-key', ' ● ' + kind);
                    key.style.color = page.levelColors[kind];
                    legend.appendChild(key);
                });
                renderPRRemarks(pr);
            }

            function renderPRRemarks(pr) {
                if (pr.summary) legendLine('code-pr-summary', pr.summary);
                if (pr.deletedLines) legendLine('code-pr-summary code-pr-note', 'This change removes the file; it is shown as it was before.');
                if (pr.remapped || pr.reviewOutdated) {
                    legendLine('code-pr-summary code-pr-note', pr.remapped
                        ? 'The file differs from this version of the change: lines are matched by content; the change is being read again.'
                        : 'The code changed after the review — Review again in the PR X-Ray.');
                }
            }

            // --- The Audit and the ⚡ search ---------------------------------------------

            function preparePlaces() {
                showPanel(page.notesHidden);
                page.renderLensOptions();
                setStatus('', '');
                page.info.hidden = true;
                clearTrack();
            }

            function appendPlaceNote(place, note, level) {
                page.marked.push({ start: place.start, end: place.end, level: level, title: place.title });
                const color = page.levelColors[level];
                const created = createNote({ start: place.start, end: place.end, title: place.title,
                                             meta: note, body: place.why || '', bar: color, edge: color });
                created.card.title = place.title + '\n\n' + (place.why || '');
                appendNote(created);
                return created;
            }

            /// The Audit lens: one card per problem the Audit found in this file, and its lines tinted in the code.
            function renderAuditNotes() {
                preparePlaces();
                page.auditState.places.forEach(function(place) {
                    appendPlaceNote(place, 'L' + place.start + ' · ' + place.kind, place.level);
                });
                page.renderBands();
                renderAuditLegend();
                page.queueLayout();
            }

            function renderAuditLegend() {
                const count = page.auditState.places.length;
                page.legend.textContent = '';
                page.legend.hidden = page.notes.hidden;
                legendHeading('Audit', ' · ' + count + (count === 1 ? ' problem' : ' problems')
                    + ' in this file · ignore one or plan its fix in the Audit tab');
            }

            /** "⚡" lens: the places of the X-Ray's ⚡ search in this file, each with what it does
             *  for the question. */
            function renderSearchNotes(st) {
                const search = st.search;
                preparePlaces();
                search.places.forEach(function(place) {
                    const lines = 'L' + place.start + (place.end !== place.start ? '–' + place.end : '');
                    const note = appendPlaceNote(place, lines + (place.step ? ' · ' + place.step : ''), 'strong');
                    zoomOnDoubleClick(note.card, place.start, place.end);
                });
                page.renderBands();
                page.legend.textContent = '';
                page.legend.hidden = page.notes.hidden;
                legendHeading('⚡ ' + search.question, ' · ' + search.places.length + (search.places.length === 1 ? ' place' : ' places') + ' in this file');
                page.queueLayout();
            }
        })(mvCodePage);
