// Code Organism view: shell interfaces and the pages of removed elements.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.appendChannelSecurityAndInterfaces = appendChannelSecurityAndInterfaces;
    V.renderShellInterfaceInspector = renderShellInterfaceInspector;
    V.renderRemovedFileInspector = renderRemovedFileInspector;
    V.renderRemovedFunctionInspector = renderRemovedFunctionInspector;

    const SECURITY_STATUS_COLORS = new Map([
        ['protected', { dark: '#22e58b', light: '#0a8754' }],
        ['exposed', { dark: '#ff4769', light: '#c4183c' }],
        ['partial', { dark: '#ffd23f', light: '#b87a00' }]
    ]);
    const NEUTRAL_STATUS_COLOR = { dark: '#7a95b3', light: '#577394' };

    /**
     * Append Security Protection Posture + Clickable Related Interfaces cards to EVERY selected channel (DEC-021).
     * @param {any} vessel
     * @param {'vessel'|'fileDependency'} kind
     * @param {string|null} snapId
     */
    function appendChannelSecurityAndInterfaces(vessel, kind, snapId) {
        const dark = V.isDark();
        const analysis = M.analyzeChannelSecurityAndInterfaces(vessel, kind, V.visibleModel, V.visibleIdx, dark);

        // 1. Security Protection Card
        V.inspectorBody.append(channelSecurityCard(analysis, dark, snapId));

        // 2. Related Interfaces (External I/O & Entry Points) with direct Jump + Open Source buttons!
        if (analysis.interfaces.length) {
            const ifSec = V.mkSection('◎ Related Interfaces', analysis.interfaces.length, true);
            const ifList = V.mkEl('div', 'organism-card-list');
            analysis.interfaces.forEach(function (iface) {
                ifList.append(relatedInterfaceCard(iface, dark, snapId));
            });
            ifSec.body.append(ifList);
            V.inspectorBody.append(ifSec.details);
        }
    }

    /** A card with a coloured edge and a title line carrying a badge of the same colour. */
    function securityCard(color, title, badge) {
        const card = V.mkEl('div', 'organism-diff-card');
        card.style.borderLeftColor = color;
        const head = V.mkEl('div', 'organism-hit-top');
        head.append(V.mkEl('span', 'organism-hit-title', title), miniBadge(badge, color));
        card.append(head);
        return card;
    }

    function miniBadge(text, color) {
        const badge = V.mkEl('span', 'organism-mini-badge', text);
        badge.style.borderColor = color;
        badge.style.color = color;
        return badge;
    }

    function channelSecurityCard(analysis, dark, snapId) {
        const tones = SECURITY_STATUS_COLORS.get(analysis.securityStatus) || NEUTRAL_STATUS_COLOR;
        const card = securityCard(dark ? tones.dark : tones.light, '🛡 Channel Security', analysis.securityLabel);
        card.append(V.mkEl('div', 'organism-hit-sub', analysis.securitySummary));
        if (analysis.gapSummary) {
            card.append(V.mkEl('div', 'organism-sec-gap-line', analysis.gapSummary));
        }
        if (analysis.controls.length) {
            const ctrlRow = V.mkEl('div', 'organism-diff-file-list');
            analysis.controls.slice(0, 6).forEach(function (ctrl) {
                ctrlRow.append(channelControlRow(ctrl, snapId));
            });
            card.append(ctrlRow);
        }
        return card;
    }

    function securityCategory(ctrl) {
        return M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
    }

    function inspectControl(ctrl) {
        V.selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
    }

    function channelControlRow(ctrl, snapId) {
        const row = V.mkEl('div', 'organism-item-row');
        row.append(V.mkButton(securityCategory(ctrl).icon + ' ' + ctrl.title, function () {
            inspectControl(ctrl);
        }, 'arch-link'));
        const ev0 = ctrl.evidence && ctrl.evidence[0];
        if (ev0) {
            row.append(V.mkButton('Code ↗', function () {
                V.openSource(ev0.filePath, ev0.line || 1, undefined, snapId);
            }, 'arch-btn organism-btn-xs'));
        }
        return row;
    }

    function relatedInterfaceCard(iface, dark, snapId) {
        const card = V.mkEl('div', 'organism-conn-card');
        card.style.borderLeftColor = iface.color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkButton(iface.title, function () {
            V.selectAndInspect({ kind: iface.kind, id: iface.id, item: iface.item }, {
                focusCamera: true,
                stimulate: iface.kind === 'externalExchange'
            });
        }, 'organism-conn-peer', 'Jump to this interface in 3D and open its Inspector'));
        top.append(relatedInterfaceTools(iface, snapId));
        card.append(top, V.mkEl('div', 'organism-hit-sub', iface.subtitle + ' · via ' + iface.viaModule));
        appendInterfaceStatus(card, iface.securityStatus, dark);
        return card;
    }

    function relatedInterfaceTools(iface, snapId) {
        const btnBox = V.mkEl('div', 'organism-inline-tools');
        btnBox.append(V.mkButton('Inspect', function () {
            V.selectAndInspect({ kind: iface.kind, id: iface.id, item: iface.item }, { focusCamera: true });
        }, 'arch-btn organism-btn-xs'));
        if (iface.sourcePath) {
            btnBox.append(V.mkButton('Open ↗', function () {
                V.openSource(iface.sourcePath, iface.line || 1, undefined, snapId);
            }, 'arch-btn organism-btn-xs'));
        }
        return btnBox;
    }

    function appendInterfaceStatus(card, status, dark) {
        const meta = status && M.SECURITY_STATUS_META[status];
        if (!meta) return;
        card.append(miniBadge(meta.icon + ' ' + meta.label, dark ? meta.colorDark : meta.colorLight));
    }

    const SHELL_INTERFACE_KINDS = {
        externalBoundary: 'External Boundary Interface',
        entryPoint: 'Public Entry Interface',
        moduleChannel: 'Inter-Module Protocol Interface',
        fileChannel: 'File Contract Interface'
    };

    /**
     * Dedicated Interface Inspector shown when selecting any Interface Port on the Shell Outline (DEC-021):
     * explains what the interface is, why it exists, how it is protected (Security), and links directly to its code & channel.
     * @param {any} port
     * @param {string|null} snapId
     */
    function renderShellInterfaceInspector(port, snapId) {
        if (!port || !V.visibleIdx) return;
        const dark = V.isDark();
        V.inspectorBody.append(shellInterfaceHero(port));
        V.inspectorBody.append(shellInterfaceFormat(port));
        V.inspectorBody.append(shellInterfaceActions(port, snapId));
        // Security Protection Card on this Shell Interface
        V.inspectorBody.append(shellInterfaceSecurity(port, dark));
        appendShellInterfaceEvidence(port.evidence || [], snapId);
    }

    function shellInterfaceHero(port) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = port.color;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', '◎ ' + (SHELL_INTERFACE_KINDS[port.portKind] || 'Shell Interface'));
        pill.style.borderColor = port.color;
        pill.style.color = port.color;
        head.append(pill, V.mkEl('span', 'organism-mini-badge', port.protocolLabel || 'Interface'));
        hero.append(head);
        hero.append(V.mkEl('h4', '', port.title));
        hero.append(V.mkEl('p', 'organism-hero-summary', port.reason || port.subtitle));
        return hero;
    }

    function shellInterfaceFormat(port) {
        const formatCard = V.mkEl('div', 'organism-format-box');
        formatCard.style.borderColor = port.color;
        formatCard.append(V.mkEl('span', 'organism-format-label', 'Interface Contract / Data Format'));
        formatCard.append(V.mkEl('code', 'organism-format-value', port.dataFormat || port.protocolLabel || 'Direct Call'));
        formatCard.append(V.mkEl('div', 'organism-hit-sub', port.subtitle || ''));
        return formatCard;
    }

    function shellInterfaceActions(port, snapId) {
        const actions = V.mkEl('div', 'organism-action-row');
        if (port.sourcePath) {
            actions.append(V.mkButton('Open Interface Code ↗', function () {
                V.openSource(port.sourcePath, port.line || 1, undefined, snapId);
            }, 'arch-btn organism-primary-btn'));
        }
        appendExchangeJump(actions, port);
        appendChannelJump(actions, port);
        appendPeerEntry(actions, port);
        return actions;
    }

    function appendExchangeJump(actions, port) {
        if (!port.relatedExchangeId || !V.visibleModel || !V.visibleModel.anatomy) return;
        const ex = (V.visibleModel.anatomy.externalExchanges || []).find(function (e) { return e.id === port.relatedExchangeId; });
        if (!ex) return;
        actions.append(V.mkButton('Go to External I/O', function () {
            V.selectAndInspect({ kind: 'externalExchange', id: ex.id, item: ex }, { focusCamera: true, stimulate: true });
        }, 'arch-btn'));
    }

    function appendChannelJump(actions, port) {
        if (!port.relatedVesselId) return;
        const vKind = port.relatedVesselKind || 'vessel';
        const vObj = vKind === 'fileDependency'
            ? V.visibleIdx.fileDepsById.get(port.relatedVesselId)
            : V.visibleIdx.vesselsById.get(port.relatedVesselId);
        if (!vObj) return;
        actions.append(V.mkButton('Inspect Channel', function () {
            V.selectAndInspect({ kind: vKind, id: vObj.id, item: vObj }, { focusCamera: true });
        }, 'arch-btn'));
    }

    /** A way into the other side of the interface: its module, or else its file. */
    function appendPeerEntry(actions, port) {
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
    }

    function shellInterfaceSecurity(port, dark) {
        const meta = M.SECURITY_STATUS_META[port.securityStatus] || null;
        const tones = meta ? { dark: meta.colorDark, light: meta.colorLight } : NEUTRAL_STATUS_COLOR;
        const card = securityCard(dark ? tones.dark : tones.light, 'Security hints · module scope',
            meta ? (meta.icon + ' ' + meta.label) : 'Internal');
        const controls = port.securityControls || [];
        if (port.gapSummary) {
            card.append(V.mkEl('div', 'organism-sec-gap-line', port.gapSummary));
        } else if (controls.length) {
            card.append(V.mkEl('div', 'organism-hit-sub', controls.length + ' module hints. Inspect the operation for check evidence.'));
        } else {
            card.append(V.mkEl('div', 'organism-hit-sub', 'Operates inside the local application trust boundary.'));
        }
        if (controls.length) card.append(shellControlList(controls));
        return card;
    }

    function shellControlList(controls) {
        const cList = V.mkEl('div', 'organism-diff-file-list');
        controls.forEach(function (ctrl) {
            cList.append(V.mkButton(securityCategory(ctrl).icon + ' ' + ctrl.title + ' (' + ctrl.threatMitigated + ')', function () {
                inspectControl(ctrl);
            }, 'arch-link organism-diff-file-btn'));
        });
        return cList;
    }

    function appendShellInterfaceEvidence(evs, snapId) {
        if (!evs.length) return;
        const evSec = V.mkSection('Source Evidence', evs.length, true);
        evs.slice(0, 12).forEach(function (ev) {
            evSec.body.append(evidenceCard(ev, snapId));
        });
        V.inspectorBody.append(evSec.details);
    }

    function evidenceCard(ev, snapId) {
        const fp = ev.filePath || ev.sourceFilePath || '';
        const ln = ev.line || 1;
        const card = V.mkEl('div', 'organism-evidence-card');
        card.append(V.mkButton(fp + ':' + ln, function () {
            V.openSource(fp, ln, undefined, snapId);
        }, 'arch-link organism-evidence-link'));
        if (ev.snippet) card.append(V.mkEl('code', 'organism-snippet', ev.snippet));
        return card;
    }

    /** The colour of removed elements and the snapshot their source is still in. */
    function removedContext(diff) {
        const meta = M.DIFF_STATUS_META.removed;
        return {
            color: V.isDark() ? meta.colorDark : meta.colorLight,
            baseSnapId: diff && diff.baseRevision ? ('commit:' + diff.baseRevision) : ''
        };
    }

    function baseName(diff, fallback) {
        return (diff && diff.baseLabel) || fallback;
    }

    /** The head of a removed element's page; the caller adds what follows the pill. */
    function removedHero(color, label) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = color;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', label);
        pill.style.borderColor = color;
        pill.style.color = color;
        head.append(pill);
        hero.append(head);
        return { hero, head };
    }

    /**
     * Inspector for a removed red-ghost file inside a modified module during Revision Diff (DEC-021).
     * @param {any} fDiff
     * @param {any} diff
     */
    function renderRemovedFileInspector(fDiff, diff) {
        if (!fDiff) return;
        const removed = removedContext(diff);
        V.inspectorBody.append(removedFileHero(fDiff, diff, removed.color));

        V.inspectorBody.append(V.mkButton('Open Historical File from ' + baseName(diff, 'Base') + ' ↗', function () {
            V.openSource(fDiff.filePath, 1, undefined, removed.baseSnapId);
        }, 'arch-btn organism-primary-btn'));

        appendRemovedFunctions(fDiff, removed);
    }

    function removedFileHero(fDiff, diff, color) {
        const { hero, head } = removedHero(color, '− Removed File');
        if (diff && diff.baseLabel) head.append(V.mkEl('span', 'organism-mini-badge', 'Only in ' + diff.baseLabel));
        hero.append(V.mkEl('h4', '', fDiff.name || fDiff.filePath));
        hero.append(V.mkEl('div', 'arch-path', fDiff.filePath || ''));
        hero.append(V.mkEl('p', 'organism-hero-summary', 'Deleted in ' + ((diff && diff.targetLabel) || 'target') + '. You cannot drill into removed code, but you can inspect its deleted functions or open the historical file from ' + baseName(diff, 'base') + '.'));
        return hero;
    }

    function appendRemovedFunctions(fDiff, removed) {
        const fns = fDiff.functions || [];
        if (!fns.length) return;
        const sec = V.mkSection('Removed Functions', fns.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        fns.forEach(function (fn) {
            const row = V.mkButton('− ƒ ' + (fn.qualifiedName || fn.name) + (fn.lineBefore ? (' :' + fn.lineBefore) : ''), function () {
                V.openSource(fDiff.filePath, fn.lineBefore || 1, undefined, removed.baseSnapId);
            }, 'organism-hotspot-row');
            row.style.borderLeftColor = removed.color;
            list.append(row);
        });
        sec.body.append(list);
        V.inspectorBody.append(sec.details);
    }

    /**
     * Inspector for a removed red-ghost function inside a modified file during Revision Diff (DEC-021).
     * @param {any} fnDiff
     * @param {any} diff
     */
    function renderRemovedFunctionInspector(fnDiff, diff) {
        if (!fnDiff) return;
        const removed = removedContext(diff);
        const { hero } = removedHero(removed.color, '− Removed Function');
        hero.append(V.mkEl('h4', '', fnDiff.qualifiedName || fnDiff.name));
        hero.append(V.mkEl('div', 'arch-path', (fnDiff.filePath || '') + (fnDiff.lineBefore ? (':' + fnDiff.lineBefore) : '')));
        hero.append(V.mkEl('p', 'organism-hero-summary', 'Removed since ' + baseName(diff, 'base revision') + ' (−' + (fnDiff.locBefore || 0) + ' LOC).'));
        V.inspectorBody.append(hero);

        V.inspectorBody.append(V.mkButton('Open Historical Source from ' + baseName(diff, 'Base') + ' ↗', function () {
            V.openSource(fnDiff.filePath, fnDiff.lineBefore || 1, undefined, removed.baseSnapId);
        }, 'arch-btn organism-primary-btn'));
    }
})(window['MVOrganismView'], window['MVOrganism']);
