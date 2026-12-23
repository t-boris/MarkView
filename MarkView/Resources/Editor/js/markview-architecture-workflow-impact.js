        // X-Ray tab: the user workflows a pull request affects: hits, coverage gaps, stale evidence and linked QA scenarios.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                appendText, el, linkButton, post, renderDiffBox, ui
            } = A;
            Object.assign(A, { renderPRWorkflowImpact });

            /** Formats a path:line(-endLine) citation compactly. */
            function formatLineRange(path, line, endLine) {
                if (!path) return '';
                if (!line) return path;
                return path + ':' + line + (endLine && endLine > line ? '\u2013' + endLine : '');
            }

            /** One affected workflow hit card (direct or indirect static dependency), with supporting diff and QA scenario status. */
            function renderWorkflowHitCard(pr, hit, groupKind) {
                const kind = hit.kind === 'indirect' ? 'indirect' : (groupKind || 'direct');
                const card = hitCard(hit, kind);

                card.appendChild(hitBadges(hit, kind));
                renderHitTitle(card, hit);
                renderHitSource(card, hit);
                if (hit.diff && hit.diff.path) renderHitDiff(card, pr, hit, kind);
                if (kind === 'indirect' && Array.isArray(hit.chain) && hit.chain.length > 0) card.appendChild(staticChain(hit.chain));
                card.appendChild(qaScenarioBox(hit.qaScenario || { state: 'noLink' }));

                return card;
            }

            /** The empty card, identified by the workflow step it is about. */
            function hitCard(hit, kind) {
                const card = document.createElement('div');
                card.className = 'arch-wf-card';
                card.setAttribute('data-wf-hit-kind', kind);
                card.setAttribute('data-workflow-id', hit.workflowID || '');
                card.setAttribute('data-step-id', hit.stepID || '');
                return card;
            }

            function hitBadges(hit, kind) {
                const badges = document.createElement('div'); badges.className = 'arch-badges';
                if (kind === 'indirect') {
                    appendText(badges, 'span', 'arch-wf-badge arch-wf-indirect', 'Indirect hit \u00B7 static dependency');
                } else {
                    appendText(badges, 'span', 'arch-wf-badge arch-wf-direct', 'Direct hit');
                }
                if (hit.isStale) {
                    const staleBadge = appendText(badges, 'span', 'arch-wf-badge arch-warn arch-wf-stale', 'Stale source evidence');
                    staleBadge.setAttribute('data-wf-stale-hit', 'true');
                    staleBadge.title = hit.evidenceNote || '';
                }
                return badges;
            }

            function renderHitTitle(card, hit) {
                const titleEl = document.createElement('div'); titleEl.className = 'arch-wf-title';
                appendText(titleEl, 'strong', '', hit.workflowTitle || hit.workflowID || '');
                if (hit.stepTitle) titleEl.appendChild(document.createTextNode(' \u00B7 ' + hit.stepTitle));
                card.appendChild(titleEl);
            }

            /** The cited symbol and lines, and why the evidence is stale. */
            function renderHitSource(card, hit) {
                const citedRange = formatLineRange(hit.citedPath, hit.citedLine, hit.citedEndLine);
                const metaParts = [hit.stepSymbol, citedRange].filter(Boolean);
                if (metaParts.length) appendText(card, 'div', 'arch-muted arch-wf-meta', metaParts.join(' \u00B7 '));
                if (hit.isStale && hit.evidenceNote) appendText(card, 'div', 'arch-wf-note arch-warn', hit.evidenceNote);
            }

            /** The change that supports the hit: open it, or preview its hunk in the card. */
            function renderHitDiff(card, pr, hit, kind) {
                const line = hit.diff.line || 1;
                const endLine = hit.diff.endLine && hit.diff.endLine >= line ? hit.diff.endLine : line;
                const hitKey = hitDiffKey(pr, hit, kind, line);
                const isOpen = ui.wfOpenDiffKey === hitKey;
                const diffRow = document.createElement('div'); diffRow.className = 'arch-wf-diff-row';
                diffRow.appendChild(openDiffButton(hit.diff, line, endLine));
                diffRow.appendChild(hunkToggle(hitKey, isOpen));
                card.appendChild(diffRow);

                if (isOpen) {
                    const hunkHost = document.createElement('div'); hunkHost.className = 'arch-wf-hunk';
                    renderDiffBox(hunkHost, hit.diff.path, [line, endLine], !!hit.diff.deleted);
                    card.appendChild(hunkHost);
                }
            }

            function hitDiffKey(pr, hit, kind, line) {
                const own = hit.id || (kind + '|' + (hit.workflowID || '') + '|' + (hit.stepID || '') + '|' + hit.diff.path + ':' + line);
                return (pr.source ? pr.source.id : '') + '|' + own;
            }

            function openDiffButton(diff, line, endLine) {
                const rangeText = line + (endLine > line ? '\u2013' + endLine : '');
                const label = (diff.deleted ? 'Supporting diff (deleted): ' : 'Supporting diff: ') + diff.path.split('/').pop() + ':' + rangeText;
                const button = linkButton(label, function() {
                    post('openFile', { path: diff.path, line: line, endLine: endLine });
                }, 'arch-wf-diff-link');
                button.type = 'button';
                button.setAttribute('data-wf-action', 'open-diff');
                button.title = diff.path + ':' + rangeText + (diff.hunkHeader ? '\n' + diff.hunkHeader : '');
                return button;
            }

            function hunkToggle(hitKey, isOpen) {
                const button = linkButton(isOpen ? 'Hide diff hunk' : 'Preview diff hunk', function() {
                    const prevScroll = el.details ? el.details.scrollTop : 0;
                    ui.wfOpenDiffKey = ui.wfOpenDiffKey === hitKey ? null : hitKey;
                    A.renderDetails();
                    if (el.details) el.details.scrollTop = prevScroll;
                }, 'arch-action arch-wf-hunk-toggle');
                button.type = 'button';
                button.setAttribute('aria-expanded', String(isOpen));
                button.setAttribute('data-wf-action', 'toggle-hunk');
                return button;
            }

            /** How an indirect hit reaches the changed code, link by link. */
            function staticChain(chain) {
                const wrap = document.createElement('div'); wrap.className = 'arch-wf-chain-wrap';
                appendText(wrap, 'div', 'arch-muted', 'Traceable static chain (' + chain.length + (chain.length === 1 ? ' link' : ' links') + '):');
                const list = document.createElement('ol'); list.className = 'arch-wf-chain';
                chain.forEach(function(link) { list.appendChild(chainItem(link)); });
                wrap.appendChild(list);
                return wrap;
            }

            function chainItem(link) {
                const li = document.createElement('li');
                const fromFile = (link.fromPath || '').split('/').pop();
                const toFile = (link.toPath || '').split('/').pop();
                const verb = link.kind === 'reference' ? 'references ' : 'calls ';
                const text = (link.fromSymbol || '') + ' (' + fromFile + ':' + link.fromLine + ') \u2192 '
                    + verb + (link.toSymbol || '') + ' (' + toFile + ':' + link.toLine + ')';
                li.appendChild(chainLink(link, text));
                const expr = (link.expression || '').trim();
                if (expr && expr !== link.toSymbol && expr !== link.fromSymbol) appendText(li, 'code', 'arch-wf-chain-expr', expr);
                return li;
            }

            function chainLink(link, text) {
                const button = linkButton(text, function() {
                    post('openFile', { path: link.fromPath, line: link.fromLine, endLine: link.fromLine });
                }, 'arch-wf-chain-link');
                button.type = 'button';
                button.setAttribute('data-wf-chain-link', 'true');
                button.title = (link.fromPath || '') + ':' + link.fromLine + ' \u2192 ' + (link.toPath || '') + ':' + link.toLine;
                return button;
            }

            function qaScenarioBox(qa) {
                const qaState = qa.state === 'linked' || qa.state === 'deleted' ? qa.state : 'noLink';
                const box = document.createElement('div');
                box.className = 'arch-wf-qa arch-wf-qa-' + qaState;
                box.setAttribute('data-qa-state', qaState);
                if (qaState === 'linked') renderLinkedScenario(box, qa);
                else if (qaState === 'deleted') renderDeletedScenario(box, qa);
                else appendText(box, 'span', 'arch-wf-qa-label arch-muted', 'No QA scenario linked');
                return box;
            }

            function renderLinkedScenario(box, qa) {
                appendText(box, 'span', 'arch-wf-qa-label', 'QA scenario: ' + (qa.scenarioTitle || qa.scenarioID || ''));
                const button = linkButton('Open QA scenario', function() {
                    if (qa.scenarioID) post('openQAScenario', { id: qa.scenarioID });
                }, 'arch-action arch-wf-qa-open');
                button.type = 'button';
                button.setAttribute('data-wf-action', 'open-qa');
                box.appendChild(button);
            }

            function renderDeletedScenario(box, qa) {
                const name = qa.scenarioTitle || qa.scenarioID;
                appendText(box, 'span', 'arch-wf-qa-label', 'Linked QA scenario deleted' + (name ? ': ' + name : ''));
            }

            /** Affected user workflows, coverage gaps, stale evidence, and linked QA scenarios for the active PR. */
            function renderPRWorkflowImpact(d, pr) {
                if (!pr || !pr.workflowImpact) return;
                const impact = pr.workflowImpact;
                const section = document.createElement('section');
                section.className = 'arch-wf-section';
                section.setAttribute('data-wf-impact', 'true');
                section.setAttribute('aria-label', 'Affected user workflows');
                appendText(section, 'h5', '', 'Affected user workflows');
                if (impact.evaluatedWorkflowCount === 0) renderNoSavedWorkflows(section);
                else renderImpactResults(section, pr, impact);
                d.appendChild(section);
            }

            function renderNoSavedWorkflows(section) {
                const p = appendText(section, 'p', 'arch-muted', 'No saved workflows to check. Trace a user workflow in Process Explorer to map PR impact.');
                p.setAttribute('data-wf-empty', 'none-saved');
            }

            function renderImpactResults(section, pr, impact) {
                const direct = impact.directHits || [];
                const indirect = impact.indirectHits || [];
                if (impact.coverageComplete && direct.length === 0 && indirect.length === 0) renderNoAffectedWorkflows(section, impact);
                if (direct.length > 0) section.appendChild(hitGroup(pr, direct, { kind: 'direct', title: 'Direct hits' }));
                if (indirect.length > 0) section.appendChild(hitGroup(pr, indirect, { kind: 'indirect', title: 'Indirect hits \u00B7 static dependency' }));
                renderEvidenceProblems(section, impact);
            }

            function renderNoAffectedWorkflows(section, impact) {
                const p = appendText(section, 'p', 'arch-wf-empty', impact.emptyStateMessage || 'No affected workflows found');
                p.setAttribute('data-wf-empty', 'complete');
            }

            /** What could not be checked: incomplete coverage and stale source evidence. */
            function renderEvidenceProblems(section, impact) {
                const incomplete = impact.incompleteWorkflows || [];
                const stale = impact.staleEvidence || [];
                if (incomplete.length > 0 || !impact.coverageComplete) section.appendChild(coverageGaps(incomplete));
                if (stale.length > 0) section.appendChild(staleList(stale));
            }

            function hitGroup(pr, hits, about) {
                const group = document.createElement('div');
                group.className = 'arch-wf-group';
                group.setAttribute('data-wf-group', about.kind);
                appendText(group, 'div', 'arch-wf-group-head', about.title + ' (' + hits.length + ')');
                hits.forEach(function(hit) { group.appendChild(renderWorkflowHitCard(pr, hit, about.kind)); });
                return group;
            }

            function coverageGaps(incomplete) {
                const cov = document.createElement('div');
                cov.className = 'arch-wf-coverage';
                cov.setAttribute('data-wf-coverage', 'incomplete');
                appendText(cov, 'div', 'arch-wf-coverage-head', 'Incomplete workflow coverage');
                appendText(cov, 'div', 'arch-muted', 'Unverified line-number matches are omitted. Verify or refresh the process maps below:');
                incomplete.forEach(function(wf) { cov.appendChild(coverageItem(wf)); });
                return cov;
            }

            function coverageItem(wf) {
                const item = document.createElement('div');
                item.className = 'arch-wf-coverage-item';
                item.setAttribute('data-incomplete-workflow-id', wf.workflowID || '');
                appendText(item, 'strong', '', wf.workflowTitle || wf.workflowID || '');
                (wf.gaps || []).forEach(function(gap) { appendText(item, 'div', 'arch-muted arch-wf-gap', gapText(gap)); });
                return item;
            }

            function gapText(gap) {
                const loc = formatLineRange(gap.path, gap.line, gap.endLine);
                const prefix = (gap.stepTitle ? gap.stepTitle + (loc ? ' \u00B7 ' : '') : '') + loc;
                if (!prefix) return gap.reason || '';
                return prefix + (gap.reason ? ' \u2014 ' + gap.reason : '');
            }

            function staleList(stale) {
                const details = document.createElement('details');
                details.className = 'arch-wf-stale-list';
                details.setAttribute('data-wf-stale-count', String(stale.length));
                appendText(details, 'summary', '', 'Stale source evidence (' + stale.length + ')');
                stale.forEach(function(item) { details.appendChild(staleRow(item)); });
                return details;
            }

            function staleRow(item) {
                const row = document.createElement('div'); row.className = 'arch-wf-stale-item';
                appendText(row, 'strong', '', (item.workflowTitle || item.workflowID || '') + (item.stepTitle ? ' \u00B7 ' + item.stepTitle : ''));
                const loc = formatLineRange(item.path, item.line, item.endLine);
                const detailText = [loc, item.reason].filter(Boolean).join(' \u2014 ');
                if (detailText) appendText(row, 'div', 'arch-muted', detailText);
                return row;
            }
        })(/** @type {any} */ (window).MVArchitecture);
