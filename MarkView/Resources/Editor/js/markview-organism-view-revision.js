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
        const colAdd = dark ? M.DIFF_STATUS_META.added.colorDark : M.DIFF_STATUS_META.added.colorLight;
        const colMod = dark ? M.DIFF_STATUS_META.modified.colorDark : M.DIFF_STATUS_META.modified.colorLight;
        const colRem = dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight;

        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = colMod;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', '⇄ Revision Comparison');
        pill.style.borderColor = colMod;
        pill.style.color = colMod;
        head.append(pill, V.mkEl('span', 'organism-mini-badge', diff.includeTestsAndDocs ? 'All files' : 'Production'));
        hero.append(head);
        hero.append(V.mkEl('h4', '', diff.baseLabel + ' → ' + diff.targetLabel));
        hero.append(V.mkEl('p', 'organism-hero-summary', diff.summary || 'Comparing architectural changes between revisions.'));

        const actRow = V.mkEl('div', 'organism-action-row');
        actRow.append(V.mkButton(V.diffChangedOnly ? '◉ Changes Only' : '◯ Changes Only', function () {
            V.diffChangedOnlyBtn.click();
        }, 'arch-btn' + (V.diffChangedOnly ? ' on' : ''), 'Show ONLY added (green), modified (yellow), and removed (red) changes'));
        actRow.append(V.mkButton('✕ Exit Compare', function () {
            V.exitDiffBtn.click();
        }, 'arch-btn', 'Return to single-version view'));
        hero.append(actRow);
        V.inspectorBody.append(hero);

        const locTxt = diff.locDelta > 0 ? ('+' + M.formatCompactNumber(diff.locDelta)) : M.formatCompactNumber(diff.locDelta || 0);
        V.inspectorBody.append(V.kpiGrid([
            { label: 'Added', value: '+' + (diff.addedModuleCount || 0), sub: (diff.addedFileCount || 0) + ' files', color: colAdd },
            { label: 'Modified', value: '~' + (diff.modifiedModuleCount || 0), sub: (diff.modifiedFileCount || 0) + ' files', color: colMod },
            { label: 'Removed', value: '−' + (diff.removedModuleCount || 0), sub: (diff.removedFileCount || 0) + ' files', color: colRem },
            { label: 'Net LOC', value: locTxt, sub: (diff.unchangedModuleCount || 0) + ' unchanged', color: diff.locDelta >= 0 ? colAdd : colRem }
        ]));

        // Security Posture Changes
        const secDiff = diff.security;
        if (secDiff && ((secDiff.addedControlTitles || []).length || (secDiff.removedControlTitles || []).length ||
            (secDiff.newlyExposedBoundaries || []).length || (secDiff.newlyProtectedBoundaries || []).length)) {
            const sSec = V.mkSection('🛡 Security Changes', secDiff.summary, true);
            const sList = V.mkEl('div', 'organism-card-list');
            (secDiff.newlyExposedBoundaries || []).forEach(function (name) {
                const row = V.mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = colRem;
                row.append(V.mkEl('div', 'organism-hit-title', '⚠ Newly Exposed Boundary: ' + name));
                sList.append(row);
            });
            (secDiff.newlyProtectedBoundaries || []).forEach(function (name) {
                const row = V.mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = colAdd;
                row.append(V.mkEl('div', 'organism-hit-title', '🛡 Newly Protected: ' + name));
                sList.append(row);
            });
            (secDiff.addedControlTitles || []).forEach(function (t) {
                const row = V.mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = colAdd;
                row.append(V.mkEl('div', 'organism-hit-title', '+ Guard Added: ' + t));
                sList.append(row);
            });
            (secDiff.removedControlTitles || []).forEach(function (t) {
                const row = V.mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = colRem;
                row.append(V.mkEl('div', 'organism-hit-title', '− Guard Removed: ' + t));
                sList.append(row);
            });
            sSec.body.append(sList);
            V.inspectorBody.append(sSec.details);
        }

        /**
         * @param {string} title
         * @param {any[]} items
         * @param {'added'|'modified'|'removed'} kind
         */
        function appendModuleDiffSection(title, items, kind) {
            if (!items.length) return;
            const dm = M.DIFF_STATUS_META[kind];
            const col = dark ? dm.colorDark : dm.colorLight;
            const sec = V.mkSection(title, items.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            items.forEach(function (m) {
                const card = V.mkEl('div', 'organism-conn-card');
                card.style.borderLeftColor = col;
                const top = V.mkEl('div', 'organism-hit-top');
                const titleBtn = V.mkButton(dm.icon + ' ' + m.name, function () {
                    if (kind === 'removed') {
                        V.selectAndInspect({ kind: 'removedModule', id: m.moduleId, item: m }, { focusCamera: false });
                        if (V.sceneApi && typeof V.sceneApi.focusRemovedModule === 'function') {
                            V.sceneApi.focusRemovedModule(m.moduleId);
                        }
                    } else if (V.visibleIdx && V.visibleIdx.modulesById.has(m.moduleId)) {
                        const modObj = V.visibleIdx.modulesById.get(m.moduleId);
                        V.selectAndInspect({ kind: 'module', id: modObj.id, item: modObj }, { focusCamera: true });
                    }
                }, 'organism-conn-peer');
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
                top.append(titleBtn, rightBox);
                const subParts = [m.modulePath];
                if ((m.addedFiles || []).length) subParts.push('+' + m.addedFiles.length + 'f');
                if ((m.modifiedFiles || []).length) subParts.push('~' + m.modifiedFiles.length + 'f');
                if ((m.removedFiles || []).length) subParts.push('−' + m.removedFiles.length + 'f');
                card.append(top, V.mkEl('div', 'organism-hit-sub', subParts.join(' · ')));
                list.append(card);
            });
            sec.body.append(list);
            V.inspectorBody.append(sec.details);
        }

        appendModuleDiffSection('Added Modules', diffIdx.addedModules, 'added');
        appendModuleDiffSection('Modified Modules', diffIdx.modifiedModules, 'modified');
        appendModuleDiffSection('Removed Modules', diffIdx.removedModules, 'removed');

        // Channel Changes
        const chDiffs = diffIdx.changedChannels || [];
        if (chDiffs.length) {
            const cSec = V.mkSection('Channel Changes', chDiffs.length, chDiffs.length <= 12);
            const cList = V.mkEl('div', 'organism-card-list');
            chDiffs.slice(0, 30).forEach(function (ch) {
                const dm = M.DIFF_STATUS_META[ch.status] || M.DIFF_STATUS_META.modified;
                const col = dark ? dm.colorDark : dm.colorLight;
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
                const protoAfter = ch.protocolAfter ? M.protocolStyle(ch.protocolAfter, dark).label : '';
                const protoBefore = ch.protocolBefore ? M.protocolStyle(ch.protocolBefore, dark).label : '';
                const protoTxt = ch.status === 'modified' && protoBefore && protoAfter && protoBefore !== protoAfter
                    ? (protoBefore + ' → ' + protoAfter)
                    : (protoAfter || protoBefore || 'channel');
                row.append(top, V.mkEl('div', 'organism-hit-sub', protoTxt));
                cList.append(row);
            });
            cSec.body.append(cList);
            V.inspectorBody.append(cSec.details);
        }

        // External I/O Changes
        const exDiffs = diffIdx.changedExchanges || [];
        if (exDiffs.length) {
            const eSec = V.mkSection('External I/O Changes', exDiffs.length, true);
            const eList = V.mkEl('div', 'organism-card-list');
            exDiffs.forEach(function (ex) {
                const dm = M.DIFF_STATUS_META[ex.status] || M.DIFF_STATUS_META.modified;
                const col = dark ? dm.colorDark : dm.colorLight;
                const row = V.mkEl('div', 'organism-diff-card');
                row.style.borderLeftColor = col;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', dm.icon + ' ' + ex.peerName));
                top.append(V.mkEl('span', 'organism-mini-badge', dm.label));
                row.append(top, V.mkEl('div', 'organism-hit-sub', (ex.direction || '') + (ex.dataFormat ? (' · ' + ex.dataFormat) : '')));
                eList.append(row);
            });
            eSec.body.append(eList);
            V.inspectorBody.append(eSec.details);
        }

        if (!diffIdx.addedModules.length && !diffIdx.modifiedModules.length && !diffIdx.removedModules.length && !chDiffs.length) {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip',
                'No production architectural differences between ' + diff.baseLabel + ' and ' + diff.targetLabel +
                (diff.includeTestsAndDocs ? '.' : '. Toggle Tests / Docs in the toolbar if you also want to compare test or documentation changes.')));
        }
        void snapId;
    }

    /**
     * Inspector for a removed crimson-ghost module during Revision Diff (DEC-020).
     * @param {any} modDiff
     * @param {any} diff
     */
    function renderRemovedModuleInspector(modDiff, diff) {
        if (!modDiff) return;
        const dark = V.isDark();
        const colRem = dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight;
        const baseSnapId = diff && diff.baseRevision ? ('commit:' + diff.baseRevision) : '';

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
        V.inspectorBody.append(hero);

        V.inspectorBody.append(V.kpiGrid([
            { label: 'Removed Files', value: String(modDiff.filesBefore || (modDiff.removedFiles || []).length), color: colRem },
            { label: 'Removed LOC', value: '−' + M.formatCompactNumber(modDiff.locBefore || 0), color: colRem }
        ]));

        const remFiles = modDiff.removedFiles || [];
        if (remFiles.length) {
            const sec = V.mkSection('Files Removed Since ' + ((diff && diff.baseLabel) || 'Base'), remFiles.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            remFiles.forEach(function (fp) {
                const row = V.mkButton('− ' + fp, function () {
                    V.openSource(fp, 1, undefined, baseSnapId);
                }, 'organism-hotspot-row', 'Open historical source from ' + ((diff && diff.baseLabel) || 'base commit'));
                row.style.borderLeftColor = colRem;
                list.append(row);
            });
            sec.body.append(list);
            V.inspectorBody.append(sec.details);
        }
    }
})(window['MVOrganismView'], window['MVOrganism']);
