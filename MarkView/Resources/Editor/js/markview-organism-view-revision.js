// Code Organism view: the revision comparison pages.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderRevisionDiffInspector = renderRevisionDiffInspector;
    V.renderRemovedModuleInspector = renderRemovedModuleInspector;

    /**
     * Full Revision / Branch / PR Diff Overview Inspector (DEC-020).
     * @param {any} diff
     * @param {string|null} snapId
     */
    function renderRevisionDiffInspector(diff, snapId) {
        if (!diff) return;
        const dark = V.isDark();
        const diffIdx = M.indexRevisionDiff(diff);
        const colors = {
            added: diffColor(M.DIFF_STATUS_META.added, dark),
            modified: diffColor(M.DIFF_STATUS_META.modified, dark),
            removed: diffColor(M.DIFF_STATUS_META.removed, dark)
        };

        V.inspectorBody.append(revisionHero(diff, colors.modified));
        V.inspectorBody.append(revisionKpis(diff, colors));
        appendSecurityChanges(diff.security, colors);

        appendModuleDiffSection('Added Modules', diffIdx.addedModules, 'added', dark);
        appendModuleDiffSection('Modified Modules', diffIdx.modifiedModules, 'modified', dark);
        appendModuleDiffSection('Removed Modules', diffIdx.removedModules, 'removed', dark);

        const chDiffs = diffIdx.changedChannels || [];
        appendChannelChanges(chDiffs, dark);
        appendExchangeChanges(diffIdx.changedExchanges || [], dark);
        appendNoDifferencesTip(diff, diffIdx, chDiffs);
        void snapId;
    }

    function diffColor(meta, dark) {
        return dark ? meta.colorDark : meta.colorLight;
    }

    function revisionHero(diff, accent) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = accent;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', diff.development ? 'Development session' : '⇄ Revision Comparison');
        pill.style.borderColor = accent;
        pill.style.color = accent;
        head.append(pill, V.mkEl('span', 'organism-mini-badge', diff.includeTestsAndDocs ? 'All files' : 'Production'));
        hero.append(head);
        hero.append(V.mkEl('h4', '', diff.baseLabel + ' → ' + diff.targetLabel));
        hero.append(V.mkEl('p', 'organism-hero-summary', diff.summary || 'Comparing architectural changes between revisions.'));
        if (diff.development) {
            if (diff.development.behind) hero.append(V.mkEl('p', 'organism-hero-summary', 'Data updating: the analysis is behind the files.'));
            return hero;
        }

        const actRow = V.mkEl('div', 'organism-action-row');
        actRow.append(V.mkButton(V.diffChangedOnly ? '◉ Changes Only' : '◯ Changes Only', function () {
            V.diffChangedOnlyBtn.click();
        }, 'arch-btn' + (V.diffChangedOnly ? ' on' : ''), 'Show ONLY added (green), modified (yellow), and removed (red) changes'));
        actRow.append(V.mkButton('✕ Exit Compare', function () {
            V.exitDiffBtn.click();
        }, 'arch-btn', 'Return to single-version view'));
        hero.append(actRow);
        return hero;
    }

    function revisionKpis(diff, colors) {
        const netLoc = netLocKpi(diff, colors);
        return V.kpiGrid([
            { label: 'Added', value: '+' + (diff.addedModuleCount || 0), sub: (diff.addedFileCount || 0) + ' files', color: colors.added },
            { label: 'Modified', value: '~' + (diff.modifiedModuleCount || 0), sub: (diff.modifiedFileCount || 0) + ' files', color: colors.modified },
            { label: 'Removed', value: '−' + (diff.removedModuleCount || 0), sub: (diff.removedFileCount || 0) + ' files', color: colors.removed },
            netLoc
        ]);
    }

    function netLocKpi(diff, colors) {
        const value = diff.locDelta > 0 ? ('+' + M.formatCompactNumber(diff.locDelta)) : M.formatCompactNumber(diff.locDelta || 0);
        return { label: 'Net LOC', value, sub: (diff.unchangedModuleCount || 0) + ' unchanged', color: diff.locDelta >= 0 ? colors.added : colors.removed };
    }

    // Security Posture Changes
    function appendSecurityChanges(secDiff, colors) {
        if (!secDiff) return;
        const groups = [
            { names: secDiff.newlyExposedBoundaries || [], color: colors.removed, prefix: '⚠ Newly Exposed Boundary: ' },
            { names: secDiff.newlyProtectedBoundaries || [], color: colors.added, prefix: '🛡 Newly Protected: ' },
            { names: secDiff.addedControlTitles || [], color: colors.added, prefix: '+ Guard Added: ' },
            { names: secDiff.removedControlTitles || [], color: colors.removed, prefix: '− Guard Removed: ' }
        ];
        if (!groups.some(group => group.names.length)) return;
        const sSec = V.mkSection('🛡 Security Changes', secDiff.summary, true);
        const sList = V.mkEl('div', 'organism-card-list');
        for (const group of groups) {
            group.names.forEach(function (name) {
                const row = V.mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = group.color;
                row.append(V.mkEl('div', 'organism-hit-title', group.prefix + name));
                sList.append(row);
            });
        }
        sSec.body.append(sList);
        V.inspectorBody.append(sSec.details);
    }

    /**
     * @param {string} title
     * @param {any[]} items
     * @param {'added'|'modified'|'removed'} kind
     * @param {boolean} dark
     */
    function appendModuleDiffSection(title, items, kind, dark) {
        if (!items.length) return;
        const dm = M.DIFF_STATUS_META[kind];
        const col = diffColor(dm, dark);
        const sec = V.mkSection(title, items.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        items.forEach(function (m) {
            list.append(moduleDiffCard(m, kind, { icon: dm.icon, color: col }));
        });
        sec.body.append(list);
        V.inspectorBody.append(sec.details);
    }

    /**
     * @param {any} m
     * @param {'added'|'modified'|'removed'} kind
     * @param {{icon: string, color: string}} style
     */
    function moduleDiffCard(m, kind, style) {
        const card = V.mkEl('div', 'organism-conn-card');
        card.style.borderLeftColor = style.color;
        const top = V.mkEl('div', 'organism-hit-top');
        const titleBtn = V.mkButton(style.icon + ' ' + m.name, function () {
            selectDiffModule(m, kind);
        }, 'organism-conn-peer');
        top.append(titleBtn, moduleDiffTools(m, kind, style.color));
        const subParts = [m.modulePath];
        if ((m.addedFiles || []).length) subParts.push('+' + m.addedFiles.length + 'f');
        if ((m.modifiedFiles || []).length) subParts.push('~' + m.modifiedFiles.length + 'f');
        if ((m.removedFiles || []).length) subParts.push('−' + m.removedFiles.length + 'f');
        card.append(top, V.mkEl('div', 'organism-hit-sub', subParts.join(' · ')));
        return card;
    }

    function selectDiffModule(m, kind) {
        if (kind === 'removed') {
            V.selectAndInspect({ kind: 'removedModule', id: m.moduleId, item: m }, { focusCamera: false });
            if (V.sceneApi && typeof V.sceneApi.focusRemovedModule === 'function') {
                V.sceneApi.focusRemovedModule(m.moduleId);
            }
        } else if (V.visibleIdx && V.visibleIdx.modulesById.has(m.moduleId)) {
            const modObj = V.visibleIdx.modulesById.get(m.moduleId);
            V.selectAndInspect({ kind: 'module', id: modObj.id, item: modObj }, { focusCamera: true });
        }
    }

    function moduleDiffTools(m, kind, col) {
        const rightBox = V.mkEl('div', 'organism-inline-tools');
        const dTxt = m.locDelta > 0 ? ('+' + m.locDelta + 'L') : (m.locDelta + 'L');
        const badge = V.mkEl('span', 'organism-mini-badge', dTxt);
        badge.style.borderColor = col;
        badge.style.color = col;
        rightBox.append(badge);
        if (kind !== 'removed' && V.visibleIdx && V.visibleIdx.modulesById.has(m.moduleId)) {
            rightBox.append(V.mkButton('◎ Inside', function () {
                V.enterDrillLevel('module', { moduleId: m.moduleId });
            }, 'arch-btn organism-btn-xs', 'Dive inside this changed module to see added/modified/removed files'));
        }
        return rightBox;
    }

    // Channel Changes
    function appendChannelChanges(chDiffs, dark) {
        if (!chDiffs.length) return;
        const cSec = V.mkSection('Channel Changes', chDiffs.length, chDiffs.length <= 12);
        const cList = V.mkEl('div', 'organism-card-list');
        chDiffs.slice(0, 30).forEach(function (ch) {
            cList.append(channelDiffRow(ch, dark));
        });
        cSec.body.append(cList);
        V.inspectorBody.append(cSec.details);
    }

    function channelDiffRow(ch, dark) {
        const dm = M.DIFF_STATUS_META[ch.status] || M.DIFF_STATUS_META.modified;
        const col = diffColor(dm, dark);
        const row = V.mkButton('', function () {
            const vessel = (V.visibleModel && V.visibleModel.moduleVessels || []).find(function (v) { return v.id === ch.vesselId; });
            if (vessel) V.selectAndInspect({ kind: 'vessel', id: vessel.id, item: vessel }, { focusCamera: true });
        }, 'organism-hotspot-row');
        row.style.borderLeftColor = col;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', dm.icon + ' ' + ch.sourceName + ' → ' + ch.targetName));
        const b = V.mkEl('span', 'organism-mini-badge', dm.label);
        b.style.borderColor = col;
        b.style.color = col;
        top.append(b);
        row.append(top, V.mkEl('div', 'organism-hit-sub', channelProtocolText(ch, dark)));
        return row;
    }

    function channelProtocolText(ch, dark) {
        const protoAfter = ch.protocolAfter ? M.protocolStyle(ch.protocolAfter, dark).label : '';
        const protoBefore = ch.protocolBefore ? M.protocolStyle(ch.protocolBefore, dark).label : '';
        const changed = ch.status === 'modified' && protoBefore && protoAfter && protoBefore !== protoAfter;
        return changed ? (protoBefore + ' → ' + protoAfter) : (protoAfter || protoBefore || 'channel');
    }

    // External I/O Changes
    function appendExchangeChanges(exDiffs, dark) {
        if (!exDiffs.length) return;
        const eSec = V.mkSection('External I/O Changes', exDiffs.length, true);
        const eList = V.mkEl('div', 'organism-card-list');
        exDiffs.forEach(function (ex) {
            eList.append(exchangeDiffRow(ex, dark));
        });
        eSec.body.append(eList);
        V.inspectorBody.append(eSec.details);
    }

    function exchangeDiffRow(ex, dark) {
        const dm = M.DIFF_STATUS_META[ex.status] || M.DIFF_STATUS_META.modified;
        const col = diffColor(dm, dark);
        const row = V.mkEl('div', 'organism-diff-card');
        row.style.borderLeftColor = col;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', dm.icon + ' ' + ex.peerName));
        top.append(V.mkEl('span', 'organism-mini-badge', dm.label));
        row.append(top, V.mkEl('div', 'organism-hit-sub', (ex.direction || '') + (ex.dataFormat ? (' · ' + ex.dataFormat) : '')));
        return row;
    }

    function appendNoDifferencesTip(diff, diffIdx, chDiffs) {
        if (diffIdx.addedModules.length || diffIdx.modifiedModules.length || diffIdx.removedModules.length || chDiffs.length) return;
        V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip',
            'No production architectural differences between ' + diff.baseLabel + ' and ' + diff.targetLabel +
            (diff.includeTestsAndDocs ? '.' : '. Toggle Tests / Docs in the toolbar if you also want to compare test or documentation changes.')));
    }

    /**
     * Inspector for a removed crimson-ghost module during Revision Diff (DEC-020).
     * @param {any} modDiff
     * @param {any} diff
     */
    function renderRemovedModuleInspector(modDiff, diff) {
        if (!modDiff) return;
        const dark = V.isDark();
        const colRem = diffColor(M.DIFF_STATUS_META.removed, dark);
        const baseSnapId = diff && diff.baseRevision ? ('commit:' + diff.baseRevision) : '';

        V.inspectorBody.append(removedModuleHero(modDiff, diff, colRem));
        V.inspectorBody.append(V.kpiGrid([
            { label: 'Removed Files', value: String(modDiff.filesBefore || (modDiff.removedFiles || []).length), color: colRem },
            { label: 'Removed LOC', value: '−' + M.formatCompactNumber(modDiff.locBefore || 0), color: colRem }
        ]));
        appendRemovedFiles(modDiff.removedFiles || [], diff, { color: colRem, snapshotId: baseSnapId });
    }

    function removedModuleHero(modDiff, diff, colRem) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = colRem;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', '− Removed Module');
        pill.style.borderColor = colRem;
        pill.style.color = colRem;
        head.append(pill);
        if (diff && diff.baseLabel) head.append(V.mkEl('span', 'organism-mini-badge', 'Only in ' + diff.baseLabel));
        hero.append(head);
        hero.append(V.mkEl('h4', '', modDiff.name || modDiff.moduleId));
        hero.append(V.mkEl('div', 'arch-path', modDiff.modulePath || ''));
        return hero;
    }

    /**
     * @param {string[]} remFiles
     * @param {any} diff
     * @param {{color: string, snapshotId: string}} base
     */
    function appendRemovedFiles(remFiles, diff, base) {
        if (!remFiles.length) return;
        const sec = V.mkSection('Files Removed Since ' + ((diff && diff.baseLabel) || 'Base'), remFiles.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        remFiles.forEach(function (fp) {
            const row = V.mkButton('− ' + fp, function () {
                V.openSource(fp, 1, undefined, base.snapshotId);
            }, 'organism-hotspot-row', 'Open historical source from ' + ((diff && diff.baseLabel) || 'base commit'));
            row.style.borderLeftColor = base.color;
            list.append(row);
        });
        sec.body.append(list);
        V.inspectorBody.append(sec.details);
    }
})(window['MVOrganismView'], window['MVOrganism']);
