// The labels of Inside mode and the badges that lie over the overview: channel packets, security
// gates and removed modules.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;

    function placeInsideLabels(frame) {
        const ctx = frame.ctx;
        placeInterfaceLabels(frame);
        if (ctx.drillLevel === 'module' && ctx.insideModuleId) {
            placeModuleInteriorLabels(frame);
        } else if ((ctx.drillLevel === 'file' || ctx.drillLevel === 'function') && ctx.insideFileId) {
            placeFileInteriorLabels(frame);
        }
        // Red labels for removed files and functions inside Inside mode
        const removed = M.DIFF_STATUS_META.removed;
        ctx.insideDiffGhostEntries.forEach(function (g) {
            const remCol = frame.dark ? removed.colorDark : removed.colorLight;
            P.placeLabel(frame, g.label, { x: g.pos.x, y: g.pos.y + g.radius * 1.25, z: g.pos.z },
                { cls: 'is-diff-removed', border: remCol });
        });
    }

    function securityIcon(status) {
        if (status === 'exposed') return '⚠ ';
        return status === 'protected' ? '🛡 ' : '';
    }

    function placeInterfaceLabels(frame) {
        const ctx = frame.ctx;
        if (!ctx.showSoloShell) return;
        const selIfId = P.selectedId(ctx, 'shellInterface');
        ctx.insideInterfaceObjects.forEach(function (entry, portId) {
            P.placeLabel(
                frame,
                securityIcon(entry.port.securityStatus) + entry.port.title,
                { x: entry.pos.x, y: entry.pos.y + 0.72, z: entry.pos.z },
                { cls: 'is-shell-iface' + (selIfId === portId ? ' is-selected' : ''), border: entry.port.color }
            );
        });
    }

    /** The file that is selected, or that holds the selected function. */
    function selectedFileId(ctx) {
        const selection = ctx.selection;
        if (selection && selection.kind === 'file') return selection.id;
        return selection && selection.kind === 'function' && selection.item ? selection.item.fileId : null;
    }

    function placeModuleInteriorLabels(frame) {
        const ctx = frame.ctx;
        const modEntry = ctx.organMeshes.get(ctx.insideModuleId);
        const modCenter = modEntry ? modEntry.tf.position : null;
        const selFileId = selectedFileId(ctx);
        ctx.activeFileList.slice(0, 48).forEach(function (file) {
            const tf = ctx.moduleInteriorFileTransforms.get(file.id) ||
                M.expandInteriorTransform(P.nodeTransform(ctx, file, 'file'), modCenter, 1.40, 1.32);
            placeInteriorFileLabel(frame, file, tf, selFileId === file.id);
        });
        if (selFileId) placeSelectedFileFunctions(frame, selFileId, modCenter);
    }

    function lineDelta(diff) {
        return diff.locDelta ? (' (' + (diff.locDelta > 0 ? '+' : '') + diff.locDelta + 'L)') : '';
    }

    function placeInteriorFileLabel(frame, file, tf, selected) {
        const fDiff = P.fileDiffOf(frame.ctx, file);
        const at = { x: tf.position.x, y: tf.position.y + tf.radius * 1.18, z: tf.position.z };
        const col = P.diffColor(fDiff, frame.dark);
        if (col) {
            const lbl = (fDiff.status === 'added' ? '+ ' : '~ ') + file.name + lineDelta(fDiff);
            P.placeLabel(frame, lbl, at, { cls: 'is-cell is-diff-' + fDiff.status + (selected ? ' is-selected' : ''), border: col });
            return;
        }
        const lp = M.languagePalette(file.language, frame.dark);
        P.placeLabel(frame, file.name, at, { cls: 'is-cell' + (selected ? ' is-selected' : ''), border: selected ? '' : lp.membrane });
    }

    /** Where a function of the selected file is drawn while its module is looked into. */
    function interiorFunctionTransform(ctx, fn, at) {
        const parent = at.parentFileTf;
        if (parent) {
            return {
                position: P.orbitPosition(parent.position, parent.radius * 0.42, at.index, at.count),
                radius: Math.max(0.14, parent.radius * 0.25)
            };
        }
        return M.expandInteriorTransform(P.nodeTransform(ctx, fn, 'function'), at.modCenter, 1.40, 1.38);
    }

    function placeSelectedFileFunctions(frame, selFileId, modCenter) {
        const ctx = frame.ctx;
        const parentFileTf = ctx.moduleInteriorFileTransforms.get(selFileId);
        const fileFns = (ctx.idx.functionsByFile.get(selFileId) || []).slice(0, 12);
        const selFnId = P.selectedId(ctx, 'function');
        fileFns.forEach(function (fn, index) {
            const count = Math.max(1, fileFns.length);
            const tfFn = interiorFunctionTransform(ctx, fn, { parentFileTf, modCenter, index, count });
            P.placeLabel(
                frame,
                (fn.isEntryPoint ? '◎ ' : 'ƒ ') + fn.name,
                { x: tfFn.position.x, y: tfFn.position.y + tfFn.radius * 1.35, z: tfFn.position.z },
                { cls: 'is-fn' + (selFnId === fn.id ? ' is-selected' : '') }
            );
        });
    }

    function placeFileInteriorLabels(frame) {
        const ctx = frame.ctx;
        const selFnId = ctx.selection && ctx.selection.kind === 'function' ? ctx.selection.id : ctx.insideFunctionId;
        ctx.activeFnList.slice(0, 48).forEach(function (fn) {
            const tfFn = ctx.fileInteriorFnTransforms.get(fn.id);
            if (tfFn) placeInteriorFunctionLabel(frame, fn, tfFn, selFnId === fn.id);
        });
    }

    function placeInteriorFunctionLabel(frame, fn, tfFn, selected) {
        const fnDiff = P.functionDiffOf(frame.ctx, fn.id);
        const at = { x: tfFn.position.x, y: tfFn.position.y + tfFn.radius * 1.35, z: tfFn.position.z };
        const name = fn.qualifiedName || fn.name;
        const col = P.diffColor(fnDiff, frame.dark);
        if (col) {
            P.placeLabel(frame, (fnDiff.status === 'added' ? '+ ƒ ' : '~ ƒ ') + name, at,
                { cls: 'is-fn is-diff-' + fnDiff.status + (selected ? ' is-selected' : ''), border: col });
            return;
        }
        P.placeLabel(frame, (fn.isEntryPoint ? '◎ ' : 'ƒ ') + name, at, { cls: 'is-fn' + (selected ? ' is-selected' : '') });
    }

    /** The labels that lie over the overview whether or not names are shown. */
    function placeBadgeLabels(frame) {
        const ctx = frame.ctx;
        // Live elements flying along a user-selected channel (DEC-018)
        ctx.activeChannelFloatingLabels.forEach(function (fl) {
            P.placeLabel(frame, fl.text, fl.pos, { cls: fl.isMidpoint ? 'is-channel-mid' : 'is-packet', border: fl.color });
        });
        placeSecurityBadges(frame);
        placeRemovedModuleLabels(frame);
        placeDevelopmentChannelBadges(frame);
    }

    /** The Development view: the WIP badge of a channel derived from a differing file, at the middle of the channel. */
    function placeDevelopmentChannelBadges(frame) {
        const ctx = frame.ctx;
        if (!ctx.development) return;
        ctx.development.vessels.forEach(function (mark, vesselId) {
            const entry = ctx.vesselObjects.get(vesselId);
            if (!entry || !entry.obj.visible) return;
            const names = [entry.vessel.sourceModuleId, entry.vessel.targetModuleId].map(function (id) {
                const mod = ctx.idx.modulesById.get(id);
                return mod ? mod.name : id;
            });
            // In a crowd the badge alone stands on the channel; its tooltip still says which one it is.
            P.placeLabel(frame, 'WIP · ' + names.join(' → '), entry.curve.getPointAt(0.5),
                { cls: 'is-wip is-wip-channel' + (mark.active ? ' is-wip-active' : ''), short: 'WIP',
                  title: names.join(' → ') + ': derived from a file that differs from the session baseline' });
        });
    }

    /** Boundary Security Shield status badges when the Security layer or a security item is active (DEC-019). */
    function placeSecurityBadges(frame) {
        const ctx = frame.ctx;
        if (!ctx.groups.security.visible) return;
        const selGateId = P.selectedId(ctx, 'securityBoundary');
        ctx.securityGateObjects.forEach(function (entry, exId) {
            if (entry.ringMesh && !entry.ringMesh.visible) return;
            const meta = P.securityMeta(entry.status);
            const col = frame.dark ? meta.colorDark : meta.colorLight;
            P.placeLabel(
                frame,
                securityBadgeText(entry, meta),
                { x: entry.pos.x, y: entry.pos.y + 1.55, z: entry.pos.z },
                { cls: 'is-security is-sec-' + entry.status + (selGateId === exId ? ' is-selected' : ''), border: col }
            );
        });
    }

    function securityBadgeText(entry, meta) {
        if (entry.status === 'exposed') return meta.icon + ' Exposed · No guard';
        const nCtrl = (entry.assessment.controlIds || []).length;
        return meta.icon + ' ' + meta.label + ' · ' + nCtrl + (nCtrl === 1 ? ' guard' : ' guards');
    }

    /** Removed-module Crimson Ghost labels during a Revision Diff (DEC-020). */
    function placeRemovedModuleLabels(frame) {
        const ctx = frame.ctx;
        if (!ctx.groups.diffGhost.visible || !ctx.diffGhostObjects.size) return;
        const remMeta = M.DIFF_STATUS_META.removed;
        const remCol = frame.dark ? remMeta.colorDark : remMeta.colorLight;
        const selRemId = P.selectedId(ctx, 'removedModule');
        ctx.diffGhostObjects.forEach(function (entry, modId) {
            P.placeLabel(
                frame,
                '− ' + entry.mod.name + ' (removed)',
                { x: entry.pos.x, y: entry.pos.y + entry.radius * 1.12, z: entry.pos.z },
                { cls: 'is-diff-removed' + (selRemId === modId ? ' is-selected' : ''), border: remCol }
            );
        });
    }

    Object.assign(P, { placeInsideLabels, placeBadgeLabels, lineDelta });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
