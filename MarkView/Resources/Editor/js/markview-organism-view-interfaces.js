// Code Organism view: shell interfaces and the pages of removed elements.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.appendChannelSecurityAndInterfaces = appendChannelSecurityAndInterfaces;
    V.renderShellInterfaceInspector = renderShellInterfaceInspector;
    V.renderRemovedFileInspector = renderRemovedFileInspector;
    V.renderRemovedFunctionInspector = renderRemovedFunctionInspector;

    /**
     * Append Security Protection Posture + Clickable Related Interfaces cards to EVERY selected channel (DEC-021).
     * @param {any} vessel
     * @param {'vessel'|'fileDependency'} kind
     * @param {string|null} snapId
     */
    function appendChannelSecurityAndInterfaces(vessel, kind, snapId) {
        const dark = V.isDark();
        const analysis = M.analyzeChannelSecurityAndInterfaces(vessel, kind, V.visibleModel, V.visibleIdx, dark);
        const stColor = analysis.securityStatus === 'protected'
            ? (dark ? '#22e58b' : '#0a8754')
            : (analysis.securityStatus === 'exposed'
                ? (dark ? '#ff4769' : '#c4183c')
                : (analysis.securityStatus === 'partial' ? (dark ? '#ffd23f' : '#b87a00') : (dark ? '#7a95b3' : '#577394')));

        // 1. Security Protection Card
        const secCard = V.mkEl('div', 'organism-diff-card');
        secCard.style.borderLeftColor = stColor;
        const sHead = V.mkEl('div', 'organism-hit-top');
        sHead.append(V.mkEl('span', 'organism-hit-title', '🛡 Channel Security'));
        const sBadge = V.mkEl('span', 'organism-mini-badge', analysis.securityLabel);
        sBadge.style.borderColor = stColor;
        sBadge.style.color = stColor;
        sHead.append(sBadge);
        secCard.append(sHead, V.mkEl('div', 'organism-hit-sub', analysis.securitySummary));
        if (analysis.gapSummary) {
            secCard.append(V.mkEl('div', 'organism-sec-gap-line', analysis.gapSummary));
        }
        if (analysis.controls.length) {
            const ctrlRow = V.mkEl('div', 'organism-diff-file-list');
            analysis.controls.slice(0, 6).forEach(function (ctrl) {
                const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
                const row = V.mkEl('div', 'organism-item-row');
                row.append(V.mkButton(cMeta.icon + ' ' + ctrl.title, function () {
                    V.selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
                }, 'arch-link'));
                const ev0 = ctrl.evidence && ctrl.evidence[0];
                if (ev0) {
                    row.append(V.mkButton('Code ↗', function () {
                        V.openSource(ev0.filePath, ev0.line || 1, undefined, snapId);
                    }, 'arch-btn organism-btn-xs'));
                }
                ctrlRow.append(row);
            });
            secCard.append(ctrlRow);
        }
        V.inspectorBody.append(secCard);

        // 2. Related Interfaces (External I/O & Entry Points) with direct Jump + Open Source buttons!
        if (analysis.interfaces.length) {
            const ifSec = V.mkSection('◎ Related Interfaces', analysis.interfaces.length, true);
            const ifList = V.mkEl('div', 'organism-card-list');
            analysis.interfaces.forEach(function (iface) {
                const card = V.mkEl('div', 'organism-conn-card');
                card.style.borderLeftColor = iface.color;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkButton(iface.title, function () {
                    V.selectAndInspect({ kind: iface.kind, id: iface.id, item: iface.item }, {
                        focusCamera: true,
                        stimulate: iface.kind === 'externalExchange'
                    });
                }, 'organism-conn-peer', 'Jump to this interface in 3D and open its Inspector'));
                const btnBox = V.mkEl('div', 'organism-inline-tools');
                btnBox.append(V.mkButton('Inspect', function () {
                    V.selectAndInspect({ kind: iface.kind, id: iface.id, item: iface.item }, { focusCamera: true });
                }, 'arch-btn organism-btn-xs'));
                if (iface.sourcePath) {
                    btnBox.append(V.mkButton('Open ↗', function () {
                        V.openSource(iface.sourcePath, iface.line || 1, undefined, snapId);
                    }, 'arch-btn organism-btn-xs'));
                }
                top.append(btnBox);
                card.append(top, V.mkEl('div', 'organism-hit-sub', iface.subtitle + ' · via ' + iface.viaModule));
                if (iface.securityStatus) {
                    const sm = M.SECURITY_STATUS_META[iface.securityStatus];
                    if (sm) {
                        const sb = V.mkEl('span', 'organism-mini-badge', sm.icon + ' ' + sm.label);
                        const sc = dark ? sm.colorDark : sm.colorLight;
                        sb.style.borderColor = sc;
                        sb.style.color = sc;
                        card.append(sb);
                    }
                }
                ifList.append(card);
            });
            ifSec.body.append(ifList);
            V.inspectorBody.append(ifSec.details);
        }
    }

    /**
     * Dedicated Interface Inspector shown when selecting any Interface Port on the Shell Outline (DEC-021):
     * explains what the interface is, why it exists, how it is protected (Security), and links directly to its code & channel.
     * @param {any} port
     * @param {string|null} snapId
     */
    function renderShellInterfaceInspector(port, snapId) {
        if (!port || !V.visibleIdx) return;
        const dark = V.isDark();
        const kindLabels = {
            externalBoundary: 'External Boundary Interface',
            entryPoint: 'Public Entry Interface',
            moduleChannel: 'Inter-Module Protocol Interface',
            fileChannel: 'File Contract Interface'
        };

        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = port.color;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', '◎ ' + (kindLabels[port.portKind] || 'Shell Interface'));
        pill.style.borderColor = port.color;
        pill.style.color = port.color;
        head.append(pill, V.mkEl('span', 'organism-mini-badge', port.protocolLabel || 'Interface'));
        hero.append(head);
        hero.append(V.mkEl('h4', '', port.title));
        hero.append(V.mkEl('p', 'organism-hero-summary', port.reason || port.subtitle));
        V.inspectorBody.append(hero);

        const formatCard = V.mkEl('div', 'organism-format-box');
        formatCard.style.borderColor = port.color;
        formatCard.append(V.mkEl('span', 'organism-format-label', 'Interface Contract / Data Format'));
        formatCard.append(V.mkEl('code', 'organism-format-value', port.dataFormat || port.protocolLabel || 'Direct Call'));
        formatCard.append(V.mkEl('div', 'organism-hit-sub', port.subtitle || ''));
        V.inspectorBody.append(formatCard);

        const actions = V.mkEl('div', 'organism-action-row');
        if (port.sourcePath) {
            actions.append(V.mkButton('Open Interface Code ↗', function () {
                V.openSource(port.sourcePath, port.line || 1, undefined, snapId);
            }, 'arch-btn organism-primary-btn'));
        }
        if (port.relatedExchangeId && V.visibleModel && V.visibleModel.anatomy) {
            const ex = (V.visibleModel.anatomy.externalExchanges || []).find(function (e) { return e.id === port.relatedExchangeId; });
            if (ex) {
                actions.append(V.mkButton('Go to External I/O', function () {
                    V.selectAndInspect({ kind: 'externalExchange', id: ex.id, item: ex }, { focusCamera: true, stimulate: true });
                }, 'arch-btn'));
            }
        }
        if (port.relatedVesselId) {
            const vKind = port.relatedVesselKind || 'vessel';
            const vObj = vKind === 'fileDependency'
                ? V.visibleIdx.fileDepsById.get(port.relatedVesselId)
                : V.visibleIdx.vesselsById.get(port.relatedVesselId);
            if (vObj) {
                actions.append(V.mkButton('Inspect Channel', function () {
                    V.selectAndInspect({ kind: vKind, id: vObj.id, item: vObj }, { focusCamera: true });
                }, 'arch-btn'));
            }
        }
        if (port.peerModuleId && V.visibleIdx.modulesById.has(port.peerModuleId)) {
            const peerMod = V.visibleIdx.modulesById.get(port.peerModuleId);
            actions.append(V.mkButton('◎ Enter ' + peerMod.name, function () {
                V.enterDrillLevel('module', { moduleId: peerMod.id });
            }, 'arch-btn'));
        } else if (port.portKind === 'fileChannel' && port.fileId && V.visibleIdx.filesById.has(port.fileId)) {
            const peerFile = V.visibleIdx.filesById.get(port.fileId);
            actions.append(V.mkButton('◎ Enter ' + peerFile.name, function () {
                V.enterDrillLevel('file', { moduleId: peerFile.moduleId, fileId: peerFile.id });
            }, 'arch-btn'));
        }
        V.inspectorBody.append(actions);

        // Security Protection Card on this Shell Interface
        const secMeta = M.SECURITY_STATUS_META[port.securityStatus] || null;
        const secCol = secMeta ? (dark ? secMeta.colorDark : secMeta.colorLight) : (dark ? '#7a95b3' : '#577394');
        const secCard = V.mkEl('div', 'organism-diff-card');
        secCard.style.borderLeftColor = secCol;
        const sHead = V.mkEl('div', 'organism-hit-top');
        sHead.append(V.mkEl('span', 'organism-hit-title', 'Security hints · module scope'));
        const sBadge = V.mkEl('span', 'organism-mini-badge', secMeta ? (secMeta.icon + ' ' + secMeta.label) : 'Internal');
        sBadge.style.borderColor = secCol;
        sBadge.style.color = secCol;
        sHead.append(sBadge);
        secCard.append(sHead);
        if (port.gapSummary) {
            secCard.append(V.mkEl('div', 'organism-sec-gap-line', port.gapSummary));
        } else if ((port.securityControls || []).length) {
            secCard.append(V.mkEl('div', 'organism-hit-sub', port.securityControls.length + ' module hints. Inspect the operation for check evidence.'));
        } else {
            secCard.append(V.mkEl('div', 'organism-hit-sub', 'Operates inside the local application trust boundary.'));
        }
        if ((port.securityControls || []).length) {
            const cList = V.mkEl('div', 'organism-diff-file-list');
            port.securityControls.forEach(function (ctrl) {
                const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
                cList.append(V.mkButton(cMeta.icon + ' ' + ctrl.title + ' (' + ctrl.threatMitigated + ')', function () {
                    V.selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
                }, 'arch-link organism-diff-file-btn'));
            });
            secCard.append(cList);
        }
        V.inspectorBody.append(secCard);

        const evs = port.evidence || [];
        if (evs.length) {
            const evSec = V.mkSection('Source Evidence', evs.length, true);
            evs.slice(0, 12).forEach(function (ev) {
                const fp = ev.filePath || ev.sourceFilePath || '';
                const ln = ev.line || 1;
                const card = V.mkEl('div', 'organism-evidence-card');
                card.append(V.mkButton(fp + ':' + ln, function () {
                    V.openSource(fp, ln, undefined, snapId);
                }, 'arch-link organism-evidence-link'));
                if (ev.snippet) card.append(V.mkEl('code', 'organism-snippet', ev.snippet));
                evSec.body.append(card);
            });
            V.inspectorBody.append(evSec.details);
        }
    }

    /**
     * Inspector for a removed red-ghost file inside a modified module during Revision Diff (DEC-021).
     * @param {any} fDiff
     * @param {any} diff
     */
    function renderRemovedFileInspector(fDiff, diff) {
        if (!fDiff) return;
        const dark = V.isDark();
        const colRem = dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight;
        const baseSnapId = diff && diff.baseRevision ? ('commit:' + diff.baseRevision) : '';

        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = colRem;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', '− Removed File');
        pill.style.borderColor = colRem;
        pill.style.color = colRem;
        head.append(pill);
        if (diff && diff.baseLabel) head.append(V.mkEl('span', 'organism-mini-badge', 'Only in ' + diff.baseLabel));
        hero.append(head);
        hero.append(V.mkEl('h4', '', fDiff.name || fDiff.filePath));
        hero.append(V.mkEl('div', 'arch-path', fDiff.filePath || ''));
        hero.append(V.mkEl('p', 'organism-hero-summary', 'Deleted in ' + ((diff && diff.targetLabel) || 'target') + '. You cannot drill into removed code, but you can inspect its deleted functions or open the historical file from ' + ((diff && diff.baseLabel) || 'base') + '.'));
        V.inspectorBody.append(hero);

        V.inspectorBody.append(V.mkButton('Open Historical File from ' + ((diff && diff.baseLabel) || 'Base') + ' ↗', function () {
            V.openSource(fDiff.filePath, 1, undefined, baseSnapId);
        }, 'arch-btn organism-primary-btn'));

        const fns = fDiff.functions || [];
        if (fns.length) {
            const sec = V.mkSection('Removed Functions', fns.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            fns.forEach(function (fn) {
                const row = V.mkButton('− ƒ ' + (fn.qualifiedName || fn.name) + (fn.lineBefore ? (' :' + fn.lineBefore) : ''), function () {
                    V.openSource(fDiff.filePath, fn.lineBefore || 1, undefined, baseSnapId);
                }, 'organism-hotspot-row');
                row.style.borderLeftColor = colRem;
                list.append(row);
            });
            sec.body.append(list);
            V.inspectorBody.append(sec.details);
        }
    }

    /**
     * Inspector for a removed red-ghost function inside a modified file during Revision Diff (DEC-021).
     * @param {any} fnDiff
     * @param {any} diff
     */
    function renderRemovedFunctionInspector(fnDiff, diff) {
        if (!fnDiff) return;
        const dark = V.isDark();
        const colRem = dark ? M.DIFF_STATUS_META.removed.colorDark : M.DIFF_STATUS_META.removed.colorLight;
        const baseSnapId = diff && diff.baseRevision ? ('commit:' + diff.baseRevision) : '';

        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = colRem;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', '− Removed Function');
        pill.style.borderColor = colRem;
        pill.style.color = colRem;
        head.append(pill);
        hero.append(head);
        hero.append(V.mkEl('h4', '', fnDiff.qualifiedName || fnDiff.name));
        hero.append(V.mkEl('div', 'arch-path', (fnDiff.filePath || '') + (fnDiff.lineBefore ? (':' + fnDiff.lineBefore) : '')));
        hero.append(V.mkEl('p', 'organism-hero-summary', 'Removed since ' + ((diff && diff.baseLabel) || 'base revision') + ' (−' + (fnDiff.locBefore || 0) + ' LOC).'));
        V.inspectorBody.append(hero);

        V.inspectorBody.append(V.mkButton('Open Historical Source from ' + ((diff && diff.baseLabel) || 'Base') + ' ↗', function () {
            V.openSource(fnDiff.filePath, fnDiff.lineBefore || 1, undefined, baseSnapId);
        }, 'arch-btn organism-primary-btn'));
    }
})(window['MVOrganismView'], window['MVOrganism']);
