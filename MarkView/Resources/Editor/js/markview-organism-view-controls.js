// Code Organism view: the toolbar controls.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderControls = renderControls;

    // ------------------------------------------------------------------ Controls

    function renderControls() {
        const st = V.currentState() || {};
        const view = controlsView(st);

        syncTestsAndDocsToggle(st);
        syncCompareBaseRef(view.revDiff);
        renderSourcePill(view);
        renderRevisionSelect(view);
        renderCompareRevisionSelect(view);
        V.revisionSelect.disabled = view.busy;
        renderDiffBanner(view.st.revisionDiff || null);
        syncSourceButtons(view);

        // Refresh Atlas Layer filter dot & active pill colors for theme
        V.syncAtlasButtonsUI();

        renderFlowSelect();
        V.clearStimBtn.hidden = !V.stimulatedTargetId;
        renderSnapshotSelect(view);
        syncBuildButtons(view);
        renderRecordingSelect(view);
        renderCompareRecordingSelect(view);
        V.syncSecondaryBarVisibility();
        renderFolderBanner();
        renderPrecisionBadges(view.dark);
        renderStatusPill(st);

        V.renderIdentityCard();
        V.renderLegend(Boolean(st.comparison), Boolean(st.activeRecording));
    }

    /** What the toolbar controls read from the app state. */
    function controlsView(st) {
        return {
            st,
            snapId: V.currentSnapshotId() || '',
            busy: Boolean(st.loading || st.building || st.importing),
            live: V.isCurrentlyLive(st),
            dark: V.isDark(),
            branches: st.branches || [],
            commits: st.recentCommits || [],
            revDiff: V.ownRevisionDiff(st),
            recordings: st.recordings || [],
            activeRecId: st.activeRecording ? st.activeRecording.recordingId : ''
        };
    }

    function syncSourceButtons({ st, live, busy, revDiff }) {
        V.returnLiveBtn.hidden = live && !st.activeRecording && !st.comparison && !revDiff;
        V.refreshBtn.disabled = busy;
        V.testsDocsBtn.disabled = busy;
    }

    function syncBuildButtons({ busy }) {
        V.buildBtn.disabled = busy;
        V.captureLocalBtn.disabled = busy;
        V.importTraceBtn.disabled = busy || !V.visibleModel;
    }

    // ---- Options shared by the selectors

    /** @param {string} value @param {string} text @param {boolean=} selected */
    function makeOption(value, text, selected) {
        const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        opt.value = value;
        opt.textContent = text;
        if (selected) opt.selected = true;
        return opt;
    }

    /**
     * @param {HTMLSelectElement} select
     * @param {string} label
     * @param {any[]} items
     * @param {(item: any) => HTMLOptionElement} toOption
     */
    function appendOptionGroup(select, label, items, toOption) {
        if (!items.length) return;
        const group = document.createElement('optgroup');
        group.label = label;
        items.forEach(function (item) { group.append(toOption(item)); });
        select.append(group);
    }

    /** Selects only the first option that matches. `found` starts true when nothing is to be matched. */
    function singleSelection(found) {
        const selection = {
            found: found,
            /** @param {HTMLOptionElement} opt @param {() => any} matches */
            offer: function (opt, matches) {
                if (!selection.found && matches()) {
                    opt.selected = true;
                    selection.found = true;
                }
                return opt;
            }
        };
        return selection;
    }

    function commitShortSha(c) {
        return c.shortSha || c.sha.slice(0, 7);
    }

    /** @param {any} c @param {number} subjectLength */
    function commitTitle(c, subjectLength) {
        return commitShortSha(c) + ' — ' + (c.subject || '').slice(0, subjectLength);
    }

    // ---- Source, revision and comparison (DEC-020)

    function syncTestsAndDocsToggle(st) {
        if (typeof st.includeTestsAndDocs === 'boolean') {
            V.includeTestsAndDocs = st.includeTestsAndDocs;
        }
        V.testsDocsBtn.setAttribute('aria-pressed', String(V.includeTestsAndDocs));
        V.testsDocsBtn.classList.toggle('on', V.includeTestsAndDocs);
    }

    function syncCompareBaseRef(revDiff) {
        if (!revDiff) {
            V.selectedCompareBaseRef = '';
        } else if (!V.selectedCompareBaseRef) {
            V.selectedCompareBaseRef = revDiff.baseLabel || revDiff.baseRevision || '';
        }
    }

    function sourcePillContent({ st, live, revDiff }) {
        if (revDiff) {
            return ['is-diff', 'Comparing ' + revDiff.baseLabel + ' → ' + revDiff.targetLabel];
        }
        if (live) {
            return ['is-live', 'Analyzing live local working-tree production files directly without snapshot overhead'];
        }
        if (st.model && st.model.sourceKind === 'localEdits') {
            return ['is-local-snap', 'Viewing immutable captured working-tree snapshot'];
        }
        return ['is-commit', 'Viewing Git branch or commit architecture with full anatomy & production filtering'];
    }

    function renderSourcePill(view) {
        const [state, title] = sourcePillContent(view);
        V.sourcePill.className = 'organism-source-pill ' + state;
        V.sourcePill.title = title;
    }

    function activeRevisionValue(st, live) {
        return live ? 'live' : ('ref:' + (st.activeGitRef || (st.model && st.model.gitRevision) || ''));
    }

    function renderRevisionSelect({ st, live, branches, commits }) {
        const activeRefValue = activeRevisionValue(st, live);
        const revision = st.model && st.model.gitRevision;

        V.revisionSelect.textContent = '';
        V.revisionSelect.append(makeOption('live', 'Live Local Code', live));

        const selection = singleSelection(live);
        appendOptionGroup(V.revisionSelect, 'Git Branches', branches, function (b) {
            const opt = makeOption('ref:' + b.name,
                '⎇ ' + b.name + (b.isCurrent ? ' ★' : '') + ' (' + b.shortSha + ')');
            return selection.offer(opt, function () {
                return activeRefValue === opt.value || (st.model && revision === b.sha && st.activeGitRef === b.name);
            });
        });
        appendOptionGroup(V.revisionSelect, 'Recent Commits', commits, function (c) {
            const opt = makeOption('ref:' + c.sha, commitTitle(c, 34));
            return selection.offer(opt, function () {
                return activeRefValue === opt.value || (st.model && revision === c.sha);
            });
        });
        if (!selection.found && !live) {
            V.revisionSelect.append(makeOption(activeRefValue, unlistedRevisionLabel(st), true));
        }
    }

    /** The label of the shown revision when neither the branches nor the recent commits list it. */
    function unlistedRevisionLabel(st) {
        const lbl = st.activeGitRef || (st.model && st.model.gitRevision ? st.model.gitRevision.slice(0, 8) : 'Snapshot');
        return st.model && st.model.sourceKind === 'localEdits' ? ('Snapshot · ' + lbl) : ('Commit ' + lbl);
    }

    /** Compare vs Branch / PR / Commit selector. */
    function renderCompareRevisionSelect({ busy, branches, commits, revDiff }) {
        V.compareRevSelect.textContent = '';
        V.compareRevSelect.append(makeOption('', revDiff ? '✕ Clear Compare' : '⇄ Compare vs…', !revDiff));

        const selection = singleSelection(!revDiff);
        appendOptionGroup(V.compareRevSelect, 'Compare vs Branch / PR', branches, function (b) {
            const opt = makeOption(b.name, 'vs ⎇ ' + b.name + ' (' + b.shortSha + ')');
            return selection.offer(opt, function () {
                return V.selectedCompareBaseRef === b.name || (revDiff && revDiff.baseLabel === b.name);
            });
        });
        appendOptionGroup(V.compareRevSelect, 'Compare vs Commit', commits, function (c) {
            const opt = makeOption(c.sha, 'vs ' + commitTitle(c, 32));
            return selection.offer(opt, function () {
                return V.selectedCompareBaseRef === c.sha || (revDiff && revDiff.baseRevision === c.sha);
            });
        });
        if (!selection.found && revDiff) appendUnlistedBaseOption(revDiff);
        V.compareRevSelect.classList.toggle('is-active', Boolean(revDiff));
        V.compareRevSelect.disabled = busy || (!branches.length && !commits.length);
    }

    function appendUnlistedBaseOption(revDiff) {
        V.compareRevSelect.append(
            makeOption(revDiff.baseRevision || revDiff.baseLabel, 'vs ' + revDiff.baseLabel, true));
    }

    // ---- Floating Diff Banner (top-right of stage)

    function renderDiffBanner(revDiff) {
        if (!revDiff || V.shellMode === 'inside') {
            V.diffBanner.hidden = true;
            return;
        }
        V.diffBanner.hidden = false;
        const development = revDiff.development;
        V.diffTitle.textContent = development
            ? 'Development · ' + revDiff.baseLabel + (development.behind ? ' · data updating' : '')
            : '⇄ ' + revDiff.baseLabel + ' → ' + revDiff.targetLabel;
        // The Development view dims what is unchanged and is left with its own switch.
        V.diffChangedOnlyBtn.hidden = Boolean(development);
        V.exitDiffBtn.hidden = Boolean(development);
        renderDiffStats(revDiff);
        V.diffChangedOnlyBtn.classList.toggle('on', V.diffChangedOnly);
        V.diffChangedOnlyBtn.setAttribute('aria-pressed', String(V.diffChangedOnly));
        V.diffChangedOnlyBtn.textContent = V.diffChangedOnly ? '◉ Changes Only' : '◯ Changes Only';
    }

    /** @param {string} state @param {string} text */
    function appendDiffPill(state, text) {
        V.diffStats.append(V.mkEl('span', 'organism-diff-pill ' + state, text));
    }

    function renderDiffStats(revDiff) {
        const { addedModuleCount: added, modifiedModuleCount: modified, removedModuleCount: removed, locDelta } = revDiff;
        V.diffStats.textContent = '';
        if (added) appendDiffPill('is-added', '+' + added + ' new');
        if (modified) appendDiffPill('is-modified', '~' + modified + ' mod');
        if (removed) appendDiffPill('is-removed', '−' + removed + ' rem');
        if (!added && !modified && !removed) appendDiffPill('is-neutral', 'No differences');
        if (!locDelta) return;
        const grew = locDelta > 0;
        appendDiffPill(grew ? 'is-added' : 'is-removed', (grew ? '+' : '') + locDelta + ' LOC');
    }

    // ---- Live flows and snapshots

    function renderFlowSelect() {
        const vitalFlows = (V.visibleModel && V.visibleModel.anatomy && V.visibleModel.anatomy.vitalFlows) || [];
        V.flowSelect.textContent = '';
        const allFlowOpt = makeOption('all',
            vitalFlows.length ? ('All Live Flows (' + vitalFlows.length + ')') : 'All Live Signals');
        V.flowSelect.append(allFlowOpt);
        let foundCurrentFlow = V.activeFlowId === 'all';
        vitalFlows.forEach(function (fl) {
            const current = fl.id === V.activeFlowId;
            V.flowSelect.append(makeOption(fl.id, fl.title || fl.entryPointName || fl.id, current));
            if (current) foundCurrentFlow = true;
        });
        if (foundCurrentFlow) return;
        V.activeFlowId = 'all';
        allFlowOpt.selected = true;
        if (V.sceneApi) V.sceneApi.setVitalFlow('all', V.stimulatedTargetId, V.vitalFlowPlaying);
    }

    /** Secondary bar: Snapshot & commit selector. */
    function renderSnapshotSelect({ st, snapId, live, commits }) {
        V.snapSelect.textContent = '';
        const selection = singleSelection(false);
        appendOptionGroup(V.snapSelect, 'Saved Snapshots', st.snapshots || [], function (s) {
            const current = !live && s.snapshotId === snapId;
            if (current) selection.found = true;
            return makeOption('snap:' + s.snapshotId, snapshotTitle(s), current);
        });
        appendOptionGroup(V.snapSelect, 'Git Commits', commits, function (c) {
            const opt = makeOption('commit:' + c.sha, commitTitle(c, 42));
            return selection.offer(opt, function () { return !live && st.model && st.model.gitRevision === c.sha; });
        });
        if (!V.snapSelect.options.length) {
            V.snapSelect.append(makeOption('', 'Current repository'));
        }
    }

    function snapshotTitle(s) {
        const kindBadge = s.sourceKind === 'localEdits' ? '[Local edits] ' : '';
        const rev = s.gitRevision ? s.gitRevision.slice(0, 7) : 'snapshot';
        return kindBadge + rev + ' · ' + (s.moduleCount || 0) + ' modules, ' + (s.fileCount || 0) + ' files';
    }

    // ---- Recordings

    function renderRecordingSelect({ busy, snapId, recordings, activeRecId }) {
        V.recSelect.textContent = '';
        V.recSelect.append(makeOption('', recordings.length ? 'Live flow (no trace)' : 'No imported traces'));
        recordings.forEach(function (r) {
            V.recSelect.append(
                makeOption(r.recordingId, recordingTitle(r, snapId), r.recordingId === activeRecId));
        });
        V.recSelect.disabled = busy || !recordings.length;
        V.deleteRecBtn.hidden = !activeRecId;
        V.deleteRecBtn.disabled = busy;
    }

    function recordingTitle(r, snapId) {
        const errNote = r.errorCount ? ' · ' + r.errorCount + ' err' : '';
        const retryNote = r.retryCount ? ' · ' + r.retryCount + ' retry' : '';
        const sameSnap = r.snapshotId === snapId ? '' : ' [other snapshot]';
        return r.name + ' (' + M.formatMs(r.durationMs) + errNote + retryNote + ')' + sameSnap;
    }

    function compareRecordingPrompt(activeRecId, otherCount) {
        if (!activeRecId) {
            return ['Select a trace first', 'Choose an active recording first to compare two traces on this snapshot'];
        }
        if (!otherCount) {
            return ['No second recording', 'Import another recording to compare'];
        }
        return ['Single trace (no compare)', 'Compare with another recording on this exact source snapshot'];
    }

    function renderCompareRecordingSelect({ st, busy, recordings, activeRecId }) {
        const otherRecordings = recordings.filter(r => r.recordingId !== activeRecId);
        const cmpBId = st.comparison && st.comparison.recordingB ? st.comparison.recordingB.recordingId : '';
        V.cmpSelect.textContent = '';
        const [text, title] = compareRecordingPrompt(activeRecId, otherRecordings.length);
        const cmpNone = makeOption('', text);
        V.cmpSelect.title = title;
        V.cmpSelect.append(cmpNone);
        otherRecordings.forEach(function (r) {
            const otherSource = r.snapshotId !== st.activeRecording?.snapshotId ? ' [different source snapshot]' : '';
            V.cmpSelect.append(makeOption(r.recordingId,
                r.name + ' (' + M.formatMs(r.durationMs) + ')' + otherSource, r.recordingId === cmpBId));
        });
        V.cmpSelect.disabled = busy || !activeRecId || !otherRecordings.length;
    }

    // ---- Banners, badges and status

    /** Folder scope banner (DEC-011). */
    function renderFolderBanner() {
        if (!V.isFolderFiltered || !V.activeFolderScope) {
            V.folderBanner.hidden = true;
            return;
        }
        V.folderBanner.hidden = false;
        const model = V.visibleModel || {};
        const modCount = (model.modules || []).length;
        const fileCount = (model.files || []).length;
        const vesCount = (model.moduleVessels || []).length;
        V.folderBanner.textContent = 'Filtered to folder "' + V.activeFolderScope + '" — repository coordinates preserved (' +
            modCount + ' modules, ' + fileCount + ' files, ' + vesCount + ' internal channels)';
    }

    /** Precision badges per language (REQ-001, REQ-002 — selector `.organism-precision-badge` preserved!). */
    function renderPrecisionBadges(dark) {
        V.precisionStrip.textContent = '';
        const reports = (V.visibleModel && V.visibleModel.languageReports) || [];
        reports.forEach(function (rep) {
            const badge = V.mkEl('span', 'organism-precision-badge');
            const precLabel = rep.precision === 'filesAndFunctions' ? 'files + functions' : 'files only';
            const dot = V.mkEl('i', 'organism-swatch');
            const pal = M.languagePalette(rep.language, dark);
            dot.style.background = pal.membrane;
            badge.append(dot, document.createTextNode(rep.language + ': ' + precLabel + ' (' + rep.fileCount + 'f' +
                (rep.functionCount ? '/' + rep.functionCount + 'fn' : '') + ')'));
            V.precisionStrip.append(badge);
        });
    }

    /** The states that keep the pill working, in the order they win, with the text shown when the app sends none. */
    const WORKING_STATES = [
        ['building', 'Analyzing live architecture…'],
        ['importing', 'Importing OpenTelemetry trace…'],
        ['loading', 'Loading organism…']
    ];

    function statusContent(st) {
        if (st.error) return [st.error, 'organism-status is-error'];
        const working = WORKING_STATES.find(([flag]) => st[flag]);
        if (working) return [st.status || working[1], 'organism-status is-working'];
        return [st.status || '', 'organism-status'];
    }

    /** Status / error readout. */
    function renderStatusPill(st) {
        V.statusPill.title = st.error || '';
        const [text, className] = statusContent(st);
        V.statusPill.textContent = text;
        V.statusPill.className = className;
    }
})(window['MVOrganismView'], window['MVOrganism']);
