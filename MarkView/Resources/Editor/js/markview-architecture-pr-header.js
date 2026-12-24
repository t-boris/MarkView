        // X-Ray tab: the pull request on GitHub above the PR panel: its state and what to do with it.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                appendText, linkButton, post, ui
            } = A;
            Object.assign(A, { renderPRHeader });

            /** The pull request on GitHub: state, checks, review decision, and what to do with it.
             *  The comment typed for a review is kept in `ui` so re-renders do not lose it. */
            function renderPRHeader(d, info) {
                const box = document.createElement('div'); box.className = 'arch-pr-header';
                box.appendChild(headerBadges(info));
                appendText(box, 'div', 'arch-muted', (info.author ? info.author + ' \u00B7 ' : '') + info.head + ' \u2192 ' + info.base);
                if (info.state === 'OPEN') renderReviewForm(box, info);
                const open = linkButton('Open on GitHub \u2197', function() { post('openURL', { url: info.url }); }, 'arch-action');
                box.appendChild(open);
                if (info.busy) appendText(box, 'p', 'arch-muted', 'Working\u2026');
                if (info.message) appendText(box, 'p', 'arch-muted', info.message);
                d.appendChild(box);
            }

            function headerBadges(info) {
                const badges = document.createElement('div'); badges.className = 'arch-badges';
                function badge(text, cls) { appendText(badges, 'span', cls, text); }
                badge(info.isDraft ? 'draft' : info.state.toLowerCase(), info.state === 'OPEN' ? 'arch-ok' : '');
                if (info.checksTotal) badge(checksMark(info) + info.checksPassed + '/' + info.checksTotal + ' checks', checksClass(info));
                const decision = { APPROVED: 'approved', CHANGES_REQUESTED: 'changes requested', REVIEW_REQUIRED: 'review required' }[info.reviewDecision];
                if (decision) badge(decision, info.reviewDecision === 'APPROVED' ? 'arch-ok' : 'arch-warn');
                if (info.mergeable === 'CONFLICTING') badge('conflicts', 'arch-bad');
                return badges;
            }

            function checksMark(info) {
                if (info.checksFailed) return '\u2717 ';
                return info.checksPassed === info.checksTotal ? '\u2713 ' : '\u25CF ';
            }

            function checksClass(info) {
                if (info.checksFailed) return 'arch-bad';
                return info.checksPassed === info.checksTotal ? 'arch-ok' : 'arch-warn';
            }

            /** The comment, the review verdicts and the merge controls of an open pull request. */
            function renderReviewForm(box, info) {
                // The comment belongs to this pull request, survives the panel's redraws (keeping
                // the focus while typing) and is cleared only once GitHub took it.
                const key = String(info.number);
                clearSentNote(info, key);
                const note = reviewNote(key);
                box.appendChild(note);
                box.appendChild(verdictRow(info, key, note));
                box.appendChild(mergeRow(info, key));
            }

            function clearSentNote(info, key) {
                ui.prNotes = ui.prNotes || {};
                ui.prNoteSent = ui.prNoteSent || {};
                if (ui.prNoteSent[key] && !info.busy && info.message) {
                    if (info.ok) ui.prNotes[key] = '';
                    ui.prNoteSent[key] = false;
                }
            }

            function reviewNote(key) {
                const note = document.createElement('textarea'); note.className = 'arch-pr-note';
                note.placeholder = 'Review comment (optional for Approve)';
                note.value = ui.prNotes[key] || '';
                note.addEventListener('input', function() { ui.prNotes[key] = note.value; });
                note.addEventListener('focus', function() { ui.prNoteFocus = key; });
                note.addEventListener('blur', function() { if (ui.prNoteFocus === key) ui.prNoteFocus = null; });
                const keepCaret = function() { ui.prNoteCaret = [note.selectionStart, note.selectionEnd]; };
                note.addEventListener('select', keepCaret);
                note.addEventListener('keyup', keepCaret);
                note.addEventListener('click', keepCaret);
                if (ui.prNoteFocus === key) setTimeout(function() { restoreNoteFocus(note); }, 0);
                return note;
            }

            function restoreNoteFocus(note) {
                note.focus();
                const caret = ui.prNoteCaret || [note.value.length, note.value.length];
                note.selectionStart = caret[0]; note.selectionEnd = caret[1];
            }

            function verdictRow(info, key, note) {
                const row = document.createElement('div'); row.className = 'arch-task-actions';
                function act(label, op, needsText) {
                    const b = linkButton(label, function() {
                        const body = (ui.prNotes[key] || '').trim();
                        if (needsText && !body) { note.focus(); note.placeholder = 'Write what should change first'; return; }
                        ui.prNoteSent[key] = true;
                        post('prAction', { op: op, body: body, method: ui.prMergeMethod || 'squash' });
                    }, 'arch-action');
                    if (info.busy) b.disabled = true;
                    row.appendChild(b);
                }
                act('Approve', 'approve', false);
                act('Request changes', 'requestChanges', true);
                act('Comment', 'comment', true);
                return row;
            }

            function mergeRow(info, key) {
                const row = document.createElement('div'); row.className = 'arch-task-actions';
                const method = mergeMethodSelect();
                const merge = confirmButton({ key: key + 'merge', label: 'Merge', again: 'Click again to merge' }, function() {
                    post('prAction', { op: 'merge', method: method.value });
                });
                if (info.busy || info.mergeable === 'CONFLICTING') merge.disabled = true;
                const close = confirmButton({ key: key + 'close', label: 'Close PR', again: 'Click again to close' }, function() {
                    post('prAction', { op: 'close' });
                });
                row.appendChild(method); row.appendChild(merge); row.appendChild(close);
                return row;
            }

            function mergeMethodSelect() {
                const method = document.createElement('select'); method.className = 'arch-pr-method';
                [['squash', 'Squash and merge'], ['merge', 'Merge commit'], ['rebase', 'Rebase and merge']].forEach(function(m) {
                    const o = document.createElement('option'); o.value = m[0]; o.textContent = m[1]; method.appendChild(o);
                });
                method.value = ui.prMergeMethod || 'squash';
                method.onchange = function() { ui.prMergeMethod = method.value; };
                return method;
            }

            /** Merge and close ask for a second click within 4 s (kept in `ui` across redraws). */
            function confirmButton(confirmation, send) {
                const armed = function() { return ui.prArmed && ui.prArmed.key === confirmation.key && Date.now() < ui.prArmed.until; };
                const button = linkButton(armed() ? confirmation.again : confirmation.label, function() {
                    if (!armed()) {
                        ui.prArmed = { key: confirmation.key, until: Date.now() + 4000 };
                        button.textContent = confirmation.again;
                        setTimeout(function() { if (button.isConnected && !armed()) button.textContent = confirmation.label; }, 4100);
                        return;
                    }
                    ui.prArmed = null;
                    send();
                }, 'arch-action');
                return button;
            }
        })(/** @type {any} */ (window).MVArchitecture);
