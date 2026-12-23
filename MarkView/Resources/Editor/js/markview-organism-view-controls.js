// Code Organism view: the toolbar controls and the legend.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.renderControls = renderControls;
    V.renderLegend = renderLegend;

    // ------------------------------------------------------------------ Controls & Legend

    function renderControls() {
        const st = V.currentState() || {};
        const snapId = V.currentSnapshotId() || '';
        const busy = Boolean(st.loading || st.building || st.importing);
        const live = V.isCurrentlyLive(st);
        const dark = V.isDark();

        if (typeof st.includeTestsAndDocs === 'boolean') {
            V.includeTestsAndDocs = st.includeTestsAndDocs;
        }
        V.testsDocsBtn.setAttribute('aria-pressed', String(V.includeTestsAndDocs));
        V.testsDocsBtn.classList.toggle('on', V.includeTestsAndDocs);

        // Live Source & Revision / Branch / Compare Selectors (DEC-020)
        const branches = st.branches || [];
        const commits = st.recentCommits || [];
        const revDiff = st.revisionDiff || null;
        if (revDiff && !V.selectedCompareBaseRef) {
            V.selectedCompareBaseRef = revDiff.baseLabel || revDiff.baseRevision || '';
        } else if (!revDiff) {
            V.selectedCompareBaseRef = '';
        }

        if (revDiff) {
            V.sourcePill.className = 'organism-source-pill is-diff';
            V.sourcePill.title = 'Comparing ' + revDiff.baseLabel + ' → ' + revDiff.targetLabel;
        } else if (live) {
            V.sourcePill.className = 'organism-source-pill is-live';
            V.sourcePill.title = 'Analyzing live local working-tree production files directly without snapshot overhead';
        } else if (st.model && st.model.sourceKind === 'localEdits') {
            V.sourcePill.className = 'organism-source-pill is-local-snap';
            V.sourcePill.title = 'Viewing immutable captured working-tree snapshot';
        } else {
            V.sourcePill.className = 'organism-source-pill is-commit';
            V.sourcePill.title = 'Viewing Git branch or commit architecture with full anatomy & production filtering';
        }

        const activeRefValue = live
            ? 'live'
            : ('ref:' + (st.activeGitRef || (st.model && st.model.gitRevision) || ''));

        V.revisionSelect.textContent = '';
        const liveOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        liveOpt.value = 'live';
        liveOpt.textContent = 'Live Local Code';
        if (live) liveOpt.selected = true;
        V.revisionSelect.append(liveOpt);

        let matchedActiveRef = live;
        if (branches.length) {
            const ogBr = document.createElement('optgroup');
            ogBr.label = 'Git Branches';
            branches.forEach(function (b) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = 'ref:' + b.name;
                opt.textContent = '⎇ ' + b.name + (b.isCurrent ? ' ★' : '') + ' (' + b.shortSha + ')';
                if (!matchedActiveRef && (activeRefValue === opt.value || (st.model && st.model.gitRevision === b.sha && st.activeGitRef === b.name))) {
                    opt.selected = true;
                    matchedActiveRef = true;
                }
                ogBr.append(opt);
            });
            V.revisionSelect.append(ogBr);
        }
        if (commits.length) {
            const ogCm = document.createElement('optgroup');
            ogCm.label = 'Recent Commits';
            commits.forEach(function (c) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = 'ref:' + c.sha;
                const subj = (c.subject || '').slice(0, 34);
                opt.textContent = (c.shortSha || c.sha.slice(0, 7)) + ' — ' + subj;
                if (!matchedActiveRef && (activeRefValue === opt.value || (st.model && st.model.gitRevision === c.sha))) {
                    opt.selected = true;
                    matchedActiveRef = true;
                }
                ogCm.append(opt);
            });
            V.revisionSelect.append(ogCm);
        }
        if (!matchedActiveRef && !live) {
            const curOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            curOpt.value = activeRefValue;
            const lbl = st.activeGitRef || (st.model && st.model.gitRevision ? st.model.gitRevision.slice(0, 8) : 'Snapshot');
            curOpt.textContent = st.model && st.model.sourceKind === 'localEdits' ? ('Snapshot · ' + lbl) : ('Commit ' + lbl);
            curOpt.selected = true;
            V.revisionSelect.append(curOpt);
        }

        // Compare vs Branch / PR / Commit selector
        V.compareRevSelect.textContent = '';
        const noCmpOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        noCmpOpt.value = '';
        noCmpOpt.textContent = revDiff ? '✕ Clear Compare' : '⇄ Compare vs…';
        if (!revDiff) noCmpOpt.selected = true;
        V.compareRevSelect.append(noCmpOpt);

        let matchedCmpRef = !revDiff;
        if (branches.length) {
            const ogCmpBr = document.createElement('optgroup');
            ogCmpBr.label = 'Compare vs Branch / PR';
            branches.forEach(function (b) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = b.name;
                opt.textContent = 'vs ⎇ ' + b.name + ' (' + b.shortSha + ')';
                if (!matchedCmpRef && (V.selectedCompareBaseRef === b.name || (revDiff && revDiff.baseLabel === b.name))) {
                    opt.selected = true;
                    matchedCmpRef = true;
                }
                ogCmpBr.append(opt);
            });
            V.compareRevSelect.append(ogCmpBr);
        }
        if (commits.length) {
            const ogCmpCm = document.createElement('optgroup');
            ogCmpCm.label = 'Compare vs Commit';
            commits.forEach(function (c) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = c.sha;
                const subj = (c.subject || '').slice(0, 32);
                opt.textContent = 'vs ' + (c.shortSha || c.sha.slice(0, 7)) + ' — ' + subj;
                if (!matchedCmpRef && (V.selectedCompareBaseRef === c.sha || (revDiff && revDiff.baseRevision === c.sha))) {
                    opt.selected = true;
                    matchedCmpRef = true;
                }
                ogCmpCm.append(opt);
            });
            V.compareRevSelect.append(ogCmpCm);
        }
        if (!matchedCmpRef && revDiff) {
            const customCmp = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            customCmp.value = revDiff.baseRevision || revDiff.baseLabel;
            customCmp.textContent = 'vs ' + revDiff.baseLabel;
            customCmp.selected = true;
            V.compareRevSelect.append(customCmp);
        }
        V.compareRevSelect.classList.toggle('is-active', Boolean(revDiff));
        V.compareRevSelect.disabled = busy || (!branches.length && !commits.length);
        V.revisionSelect.disabled = busy;

        // Floating Diff Banner (top-right of stage)
        if (revDiff && V.shellMode !== 'inside') {
            V.diffBanner.hidden = false;
            V.diffTitle.textContent = '⇄ ' + revDiff.baseLabel + ' → ' + revDiff.targetLabel;
            V.diffStats.textContent = '';
            if (revDiff.addedModuleCount) V.diffStats.append(V.mkEl('span', 'organism-diff-pill is-added', '+' + revDiff.addedModuleCount + ' new'));
            if (revDiff.modifiedModuleCount) V.diffStats.append(V.mkEl('span', 'organism-diff-pill is-modified', '~' + revDiff.modifiedModuleCount + ' mod'));
            if (revDiff.removedModuleCount) V.diffStats.append(V.mkEl('span', 'organism-diff-pill is-removed', '−' + revDiff.removedModuleCount + ' rem'));
            if (!revDiff.addedModuleCount && !revDiff.modifiedModuleCount && !revDiff.removedModuleCount) {
                V.diffStats.append(V.mkEl('span', 'organism-diff-pill is-neutral', 'No differences'));
            }
            if (revDiff.locDelta) {
                const sign = revDiff.locDelta > 0 ? '+' : '';
                V.diffStats.append(V.mkEl('span', 'organism-diff-pill ' + (revDiff.locDelta > 0 ? 'is-added' : 'is-removed'), sign + revDiff.locDelta + ' LOC'));
            }
            V.diffChangedOnlyBtn.classList.toggle('on', V.diffChangedOnly);
            V.diffChangedOnlyBtn.setAttribute('aria-pressed', String(V.diffChangedOnly));
            V.diffChangedOnlyBtn.textContent = V.diffChangedOnly ? '◉ Changes Only' : '◯ Changes Only';
        } else {
            V.diffBanner.hidden = true;
        }

        V.returnLiveBtn.hidden = live && !st.activeRecording && !st.comparison && !revDiff;
        V.refreshBtn.disabled = busy;
        V.testsDocsBtn.disabled = busy;

        // Refresh Atlas Layer filter dot & active pill colors for theme
        V.syncAtlasButtonsUI();

        // Live Flows dropdown
        const vitalFlows = (V.visibleModel && V.visibleModel.anatomy && V.visibleModel.anatomy.vitalFlows) || [];
        V.flowSelect.textContent = '';
        const allFlowOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        allFlowOpt.value = 'all';
        allFlowOpt.textContent = vitalFlows.length ? ('All Live Flows (' + vitalFlows.length + ')') : 'All Live Signals';
        V.flowSelect.append(allFlowOpt);
        let foundCurrentFlow = V.activeFlowId === 'all';
        vitalFlows.forEach(function (fl) {
            const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            opt.value = fl.id;
            opt.textContent = fl.title || fl.entryPointName || fl.id;
            if (fl.id === V.activeFlowId) {
                opt.selected = true;
                foundCurrentFlow = true;
            }
            V.flowSelect.append(opt);
        });
        if (!foundCurrentFlow) {
            V.activeFlowId = 'all';
            allFlowOpt.selected = true;
            if (V.sceneApi) V.sceneApi.setVitalFlow('all', V.stimulatedTargetId, V.vitalFlowPlaying);
        }
        V.clearStimBtn.hidden = !V.stimulatedTargetId;

        // Secondary bar: Snapshot & commit selector
        V.snapSelect.textContent = '';
        const snapshots = st.snapshots || [];
        let matchedSnapOpt = false;
        if (snapshots.length) {
            const ogSnap = document.createElement('optgroup');
            ogSnap.label = 'Saved Snapshots';
            snapshots.forEach(function (s) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = 'snap:' + s.snapshotId;
                const kindBadge = s.sourceKind === 'localEdits' ? '[Local edits] ' : '';
                const rev = s.gitRevision ? s.gitRevision.slice(0, 7) : 'snapshot';
                opt.textContent = kindBadge + rev + ' · ' + (s.moduleCount || 0) + ' modules, ' + (s.fileCount || 0) + ' files';
                if (!live && s.snapshotId === snapId) {
                    opt.selected = true;
                    matchedSnapOpt = true;
                }
                ogSnap.append(opt);
            });
            V.snapSelect.append(ogSnap);
        }
        if (commits.length) {
            const ogCommit = document.createElement('optgroup');
            ogCommit.label = 'Git Commits';
            commits.forEach(function (c) {
                const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
                opt.value = 'commit:' + c.sha;
                const subj = (c.subject || '').slice(0, 42);
                opt.textContent = (c.shortSha || c.sha.slice(0, 7)) + ' — ' + subj;
                if (!live && !matchedSnapOpt && st.model && st.model.gitRevision === c.sha) {
                    opt.selected = true;
                    matchedSnapOpt = true;
                }
                ogCommit.append(opt);
            });
            V.snapSelect.append(ogCommit);
        }
        if (!V.snapSelect.options.length) {
            const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            opt.value = '';
            opt.textContent = 'Current repository';
            V.snapSelect.append(opt);
        }

        V.buildBtn.disabled = busy;
        V.captureLocalBtn.disabled = busy;
        V.importTraceBtn.disabled = busy || !V.visibleModel;

        // Recording selector
        const recordings = st.recordings || [];
        const activeRecId = st.activeRecording ? st.activeRecording.recordingId : '';
        V.recSelect.textContent = '';
        const noneOpt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        noneOpt.value = '';
        noneOpt.textContent = recordings.length ? 'Live flow (no trace)' : 'No imported traces';
        V.recSelect.append(noneOpt);
        recordings.forEach(function (r) {
            const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            opt.value = r.recordingId;
            const errNote = r.errorCount ? ' · ' + r.errorCount + ' err' : '';
            const retryNote = r.retryCount ? ' · ' + r.retryCount + ' retry' : '';
            const sameSnap = r.snapshotId === snapId ? '' : ' [other snapshot]';
            opt.textContent = r.name + ' (' + M.formatMs(r.durationMs) + errNote + retryNote + ')' + sameSnap;
            if (r.recordingId === activeRecId) opt.selected = true;
            V.recSelect.append(opt);
        });
        V.recSelect.disabled = busy || !recordings.length;
        V.deleteRecBtn.hidden = !activeRecId;
        V.deleteRecBtn.disabled = busy;

        const otherRecordings = recordings.filter(r => r.recordingId !== activeRecId);
        const cmpBId = st.comparison && st.comparison.recordingB ? st.comparison.recordingB.recordingId : '';
        V.cmpSelect.textContent = '';
        const cmpNone = /** @type {HTMLOptionElement} */ (document.createElement('option'));
        cmpNone.value = '';
        if (!activeRecId) {
            cmpNone.textContent = 'Select a trace first';
            V.cmpSelect.title = 'Choose an active recording first to compare two traces on this snapshot';
        } else if (!otherRecordings.length) {
            cmpNone.textContent = 'No second recording';
            V.cmpSelect.title = 'Import another recording to compare';
        } else {
            cmpNone.textContent = 'Single trace (no compare)';
            V.cmpSelect.title = 'Compare with another recording on this exact source snapshot';
        }
        V.cmpSelect.append(cmpNone);
        otherRecordings.forEach(function (r) {
            const opt = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            opt.value = r.recordingId;
            opt.textContent = r.name + ' (' + M.formatMs(r.durationMs) + ')' +
                (r.snapshotId !== st.activeRecording?.snapshotId ? ' [different source snapshot]' : '');
            if (r.recordingId === cmpBId) opt.selected = true;
            V.cmpSelect.append(opt);
        });
        V.cmpSelect.disabled = busy || !activeRecId || !otherRecordings.length;

        V.syncSecondaryBarVisibility();

        // Folder scope banner (DEC-011)
        if (V.isFolderFiltered && V.activeFolderScope) {
            V.folderBanner.hidden = false;
            const modCount = V.visibleModel ? (V.visibleModel.modules || []).length : 0;
            const fileCount = V.visibleModel ? (V.visibleModel.files || []).length : 0;
            const vesCount = V.visibleModel ? (V.visibleModel.moduleVessels || []).length : 0;
            V.folderBanner.textContent = 'Filtered to folder "' + V.activeFolderScope + '" — repository coordinates preserved (' +
                modCount + ' modules, ' + fileCount + ' files, ' + vesCount + ' internal channels)';
        } else {
            V.folderBanner.hidden = true;
        }

        // Precision badges per language (REQ-001, REQ-002 — selector `.organism-precision-badge` preserved!)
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

        // Status / error readout
        V.statusPill.title = st.error || '';
        if (st.error) {
            V.statusPill.textContent = st.error;
            V.statusPill.className = 'organism-status is-error';
        } else if (st.building) {
            V.statusPill.textContent = st.status || 'Analyzing live architecture…';
            V.statusPill.className = 'organism-status is-working';
        } else if (st.importing) {
            V.statusPill.textContent = st.status || 'Importing OpenTelemetry trace…';
            V.statusPill.className = 'organism-status is-working';
        } else if (st.loading) {
            V.statusPill.textContent = st.status || 'Loading organism…';
            V.statusPill.className = 'organism-status is-working';
        } else {
            V.statusPill.textContent = st.status || '';
            V.statusPill.className = 'organism-status';
        }

        V.renderIdentityCard();
        renderLegend(Boolean(st.comparison), Boolean(st.activeRecording));
    }

    /**
     * Render compact biological legend adapting cleanly to Living Anatomy vs Single Trace vs Trace Comparison.
     * @param {boolean} isComparison
     * @param {boolean} hasRecording
     */
    function renderLegend(isComparison, hasRecording) {
        V.legendBar.textContent = '';
        const dark = V.isDark();

        /**
         * @param {string} cls
         * @param {string} sym
         * @param {string} text
         * @param {string=} color
         */
        function addItem(cls, sym, text, color) {
            const item = V.mkEl('span', 'organism-legend-item');
            const icon = V.mkEl('span', 'organism-legend-sym' + (cls ? ' ' + cls : ''), sym);
            if (color) icon.style.color = color;
            item.append(icon, document.createTextNode(text));
            V.legendBar.append(item);
        }

        if (V.overlays.size && V.selection?.kind !== 'messageRoute' && V.visibleModel) {
            for (const view of V.participation().views) {
                const active = view.layers.filter(layer => V.overlays.has(layer));
                if (!active.length) continue;
                const btn = V.mkButton(active.map(layer => V.layerNames[layer]).join(' · '),
                    () => V.inspectMember(null, 'systemView', view), 'arch-btn organism-btn-xs');
                btn.dataset.mapSystem = view.id;
                V.legendBar.append(btn);
            }
            addItem('', '···', 'Static support');
            addItem('', '→', 'Possible route');
            return;
        }
        const stLegend = V.currentState();
        if (stLegend && stLegend.revisionDiff) {
            addItem('', '+', 'Added', dark ? M.DIFF_STATUS_META.added.colorDark : M.DIFF_STATUS_META.added.colorLight);
            addItem('', '~', 'Modified', dark ? M.DIFF_STATUS_META.modified.colorDark : M.DIFF_STATUS_META.modified.colorLight);
            addItem('', '−', 'Removed', dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight);
            addItem('', '○', 'Unchanged (dimmed)', dark ? M.DIFF_STATUS_META.unchanged.colorDark : M.DIFF_STATUS_META.unchanged.colorLight);
            return;
        }

        if (isComparison) {
            addItem('is-run-a', '●━', 'Run A (sphere / solid)');
            addItem('is-run-b', '◆╌', 'Run B (diamond / dashed)');
            addItem('is-shared', '◉', 'Shared step');
            addItem('is-divergence', '✦', 'Divergence');
            addItem('is-wait', '◌', 'Wait stasis');
            addItem('is-error', '✸', 'Error spore');
            return;
        }

        if (hasRecording) {
            addItem('is-pulse', '●', 'Active pulse');
            addItem('is-retry', '◎', 'Retry ripple');
            addItem('is-wait', '◌', 'Wait stasis');
            addItem('is-error', '✸', 'Error spore');
            addItem('is-confirmed', '━', 'Confirmed vessel');
            addItem('is-inferred', '╌', 'Inferred capillary');
            return;
        }

        // Living Biological Anatomy Legend: 6 physiological systems + 6 transport protocols + boundary
        // A system of the legend is a button: it picks that system alone (the toolbar filter set to it), so its
        // modules show through the organ shells; pressing it again, or Escape, shows every system.
        const picked = V.soloLayerId();
        const shares = M.organComposition({ moduleIds: (V.visibleModel?.modules || []).map(m => m.id) }, V.visibleModel?.anatomy).systems;
        Object.keys(M.SYSTEM_PALETTE).forEach(function (sysId) {
            const pal = M.systemPalette(sysId, dark);
            const share = shares.find(part => part.system === sysId);
            const layer = M.normalizeLayerId(sysId);
            const item = V.mkButton('', function () { V.soloAtlasLayer(layer, { toggleBackToAll: true }); },
                'organism-legend-item organism-legend-system');
            const icon = V.mkEl('span', 'organism-legend-sym', pal.icon);
            icon.style.color = pal.membrane;
            item.append(icon, document.createTextNode(pal.label), V.mkEl('span', 'organism-legend-count', String(share ? share.count : 0)));
            item.dataset.legendSystem = sysId;
            // A system with no module in this project stays in the legend, quiet, and is not a filter.
            item.disabled = !share;
            item.setAttribute('aria-pressed', String(picked === layer));
            item.title = picked === layer ? 'Show every system' : 'Show only ' + pal.label;
            V.legendBar.append(item);
        });
        V.legendBar.append(V.mkEl('span', 'organism-legend-sep', '|'));
        ['inProcess', 'messageBus', 'bridge', 'httpRpc', 'grpc', 'ipcQueue', 'storage', 'staticImport'].forEach(function (protoId) {
            const ps = M.protocolStyle(protoId, dark);
            addItem('', ps.symbol, ps.label, ps.color);
        });
        V.legendBar.append(V.mkEl('span', 'organism-legend-sep', '|'));
        addItem('is-port', '↘/↗', 'External I/O');
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
