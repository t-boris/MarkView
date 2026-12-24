// The per-frame state of what is already built: organ membrane uniforms, external node pulses,
// security shield throbbing and the highlight tints of file cells and function organelles.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { isDarkTheme } = S.kit;

    function frameView(ctx, elapsedSec, dtSec, vital) {
        const selection = ctx.selection;
        return {
            elapsedSec, dtSec, vital,
            reduced: P.prefersReducedMotion(),
            selModId: P.getSelectedModuleId(ctx),
            hasPlayback: Boolean(ctx.playbackState || ctx.comparisonState),
            lerpRate: Math.min(1, dtSec * 8),
            dark: isDarkTheme(),
            singleFlowActive: Boolean(vital && (vital.mode === 'singleFlow' || vital.mode === 'stimulated')),
            activeInside: P.isInsideModeActive(ctx),
            isPeel: ctx.shellMode === 'peel',
            selVesselForDim: (selection && selection.kind === 'vessel') ? ctx.vesselObjects.get(selection.id) : null,
            isSelBackbone: Boolean(selection && selection.kind === 'backbone')
        };
    }

    /**
     * Sync organ membrane shader uniforms (selection transparency, hover, Atlas Layer ghosting,
     * vital-flow excitation, OTLP playback excitation, stasis) and gentle external world node pulse.
     * @param {any} ctx
     * @param {number} elapsedSec
     * @param {number} dtSec
     * @param {any} vital
     */
    function updateOrganShaders(ctx, elapsedSec, dtSec, vital) {
        const view = frameView(ctx, elapsedSec, dtSec, vital);
        if (ctx.dermisMat) {
            ctx.dermisMat.uniforms.uTime.value = view.reduced ? 0 : elapsedSec;
            ctx.dermisMat.uniforms.uBreath.value = view.reduced ? 0 : 1.0;
        }
        // Gently rotate and pulse external environment world nodes
        ctx.exchangeObjects.forEach(function (entry, exId) { pulseExchange(ctx, entry, exId, view); });
        pulseSecurity(ctx, view);
        ctx.organMeshes.forEach(function (entry, modId) { shadeOrgan(ctx, entry, modId, view); });
        // Subtle excitation and hover tinting on visible instanced file cells and function organelles
        tintFileCells(ctx, view);
        tintOrganelles(ctx, view);
    }

    function pulseExchange(ctx, entry, exId, view) {
        const excitation = view.vital && view.vital.activeExchangeExcitation;
        const exExcite = excitation ? (excitation[exId] || 0) : 0;
        const selectedExchange = P.selectedId(ctx, 'externalExchange');
        const isSelEx = selectedExchange !== null && selectedExchange === exId;
        const isHovEx = ctx.hoveredHitKey === ('externalExchange:' + exId);
        if (!view.reduced) {
            entry.nodeMesh.rotation.y = view.elapsedSec * 0.55;
            entry.ringMesh.rotation.z = view.elapsedSec * (entry.exchange.direction === 'inbound' ? 0.9 : -0.75);
        }
        const pulseScale = 1 + exExcite * 0.24 + (isSelEx ? 0.18 : 0) + (isHovEx ? 0.10 : 0);
        entry.nodeMesh.scale.setScalar(pulseScale);
        entry.ringMesh.scale.setScalar(1 + exExcite * 0.28 + (isSelEx ? 0.14 : 0));
    }

    /** Exposed gates gently throb so gaps stand out at once; no attack animations. */
    function pulseSecurity(ctx, view) {
        if (!ctx.groups.security.visible || view.reduced) return;
        const selGateId = P.selectedId(ctx, 'securityBoundary');
        ctx.securityGateObjects.forEach(function (entry, exId) {
            const isSelGate = selGateId !== null && selGateId === exId;
            const pulse = entry.status === 'exposed'
                ? (1.06 + 0.14 * Math.sin(view.elapsedSec * 4.2))
                : (isSelGate ? 1.18 : 1.0);
            entry.ringMesh.scale.setScalar(pulse);
            entry.coreMesh.scale.setScalar(pulse);
        });
        ctx.securityHaloMeshes.forEach(function (halo) {
            halo.rotation.y = view.elapsedSec * 0.16;
        });
    }

    /** How one organ relates to the selection in this frame. */
    function organRelation(ctx, entry, modId, view) {
        const vessel = view.selVesselForDim && view.selVesselForDim.vessel;
        const mDiff = P.moduleDiffOf(ctx, modId);
        return {
            isSoloOutline: view.activeInside && ctx.showSoloShell && modId === ctx.insideModuleId,
            isChannelEnd: Boolean(vessel && (vessel.sourceModuleId === modId || vessel.targetModuleId === modId)),
            isBackboneMember: view.isSelBackbone && entry.system === 'skeletal',
            diffStatus: mDiff ? mDiff.status : null
        };
    }

    function shadeOrgan(ctx, entry, modId, view) {
        const u = entry.mat.uniforms;
        u.uTime.value = view.reduced ? 0 : view.elapsedSec;
        u.uBreath.value = view.reduced ? 0 : 1;
        const relation = organRelation(ctx, entry, modId, view);
        easeFocus(ctx, u, modId, { view, relation });

        const glow = excitationOf(ctx, entry, modId, { view, relation });
        if (ctx.litState && ctx.litState.moduleIds.has(modId)) {
            glow.excite = Math.max(glow.excite, view.reduced ? 0.8 : 0.62 + 0.3 * Math.sin(view.elapsedSec * 5.2));
            glow.color = view.dark ? '#fff3a3' : '#b45309';
        }
        u.uExcite.value += (glow.excite - u.uExcite.value) * Math.min(1, view.dtSec * 12);
        u.uWait.value += (glow.wait - u.uWait.value) * Math.min(1, view.dtSec * 10);
        u.uExciteColor.value.set(glow.color);

        const targetDim = shouldDim(ctx, modId, glow, { view, relation }) ? 0.54 : 0;
        u.uDim.value += (targetDim - u.uDim.value) * view.lerpRate;
    }

    function selectionTarget(modId, view, relation) {
        if (relation.isSoloOutline || view.selModId === modId) return 1;
        return view.isPeel && !view.selModId ? 0.88 : 0;
    }

    /** Atlas Layer and Revision Diff ghosting of an organ that nothing singles out. */
    function ghostTarget(ctx, modId, view, relation) {
        const kept = relation.isSoloOutline || view.selModId === modId || relation.isChannelEnd || relation.isBackboneMember;
        if (kept) return 0;
        if (ctx.revisionDiff && relation.diffStatus === 'unchanged') return 0.86;
        if (P.developmentDimmed(ctx, 'modules', modId)) return 0.86;
        const emphasis = ctx.layerVisibility.moduleEmphasis[modId];
        const emph = emphasis !== undefined ? emphasis : 1.0;
        return emph < 0.2 ? 0.88 : (emph < 0.8 ? 0.32 : 0);
    }

    /** Ease selection, hover and ghosting towards their targets (smooth at 60 FPS). */
    function easeFocus(ctx, u, modId, at) {
        const { view, relation } = at;
        const targetSel = selectionTarget(modId, view, relation);
        const targetHover = ctx.hoveredHitKey === ('module:' + modId) ? 1 : 0;
        u.uSelected.value += (targetSel - u.uSelected.value) * view.lerpRate;
        u.uHovered.value += (targetHover - u.uHovered.value) * view.lerpRate;
        const targetGhost = ghostTarget(ctx, modId, view, relation);
        u.uGhost.value += (targetGhost - u.uGhost.value) * view.lerpRate;
    }

    /** What an organ glows with: the revision change, else the compared or played trace, else the live flow. */
    function excitationOf(ctx, entry, modId, at) {
        const { view, relation } = at;
        const status = relation.diffStatus;
        const idle = { excite: 0, wait: 0, color: view.dark ? '#56fff0' : '#0b9b8a' };
        if (ctx.revisionDiff && (status === 'added' || status === 'modified')) {
            return { excite: status === 'added' ? 0.86 : 0.72, wait: 0, color: P.diffColor({ status }, view.dark) };
        }
        if (ctx.comparisonState) return comparedExcitation(ctx.comparisonState, modId, view.dark);
        if (ctx.playbackState) return playedExcitation(ctx.playbackState, modId, idle);
        return flowExcitation(entry, modId, view, idle);
    }

    function playedExcitation(playback, modId, idle) {
        const h = playback.targetHighlights['module:' + modId];
        return h ? { excite: h.excite || 0, wait: h.wait || 0, color: idle.color } : idle;
    }

    function flowExcitation(entry, modId, view, idle) {
        const excitation = view.vital && view.vital.activeOrganExcitation;
        if (!excitation) return idle;
        const color = entry.basePal ? entry.basePal.rim : idle.color;
        return { excite: excitation[modId] || 0, wait: 0, color };
    }

    function comparedExcitation(comparison, modId, dark) {
        const hA = comparison.runA.targetHighlights['module:' + modId];
        const hB = comparison.runB.targetHighlights['module:' + modId];
        const exA = hA ? hA.excite : 0;
        const exB = hB ? hB.excite : 0;
        const wait = Math.max(hA ? hA.wait : 0, hB ? hB.wait : 0);
        return { excite: Math.max(exA, exB), wait, color: comparedColor(exA, exB, dark) };
    }

    function comparedColor(exA, exB, dark) {
        if (exA > 0 && exB > 0) return dark ? '#9cf6cc' : '#1f7a6d';
        if (exB > exA) return dark ? '#ff9d47' : '#c9560a';
        return dark ? '#38e8d5' : '#0b8f82';
    }

    /** Whether something else holds the attention, so this organ steps back. */
    function shouldDim(ctx, modId, glow, at) {
        const { view, relation } = at;
        if (ctx.litState || isSingledOut(relation)) return false;
        if (view.selVesselForDim || view.isSelBackbone) return true;
        if (passedOver(ctx, modId, view, relation)) return true;
        if (view.hasPlayback && glow.excite < 0.05 && glow.wait < 0.05) return true;
        return outsideFlow(view, modId) && !view.selModId;
    }

    function isSingledOut(relation) {
        return relation.isSoloOutline || relation.isChannelEnd || relation.isBackboneMember;
    }

    /** Another module is selected, a revision comparison found this one unchanged, or it is the same as the session baseline. */
    function passedOver(ctx, modId, view, relation) {
        if (view.selModId === modId) return false;
        if (P.developmentDimmed(ctx, 'modules', modId)) return true;
        return Boolean((ctx.revisionDiff && relation.diffStatus === 'unchanged') || view.selModId);
    }

    function outsideFlow(view, modId) {
        const vital = view.vital;
        return Boolean(view.singleFlowActive && vital && vital.involvedModuleIds && !vital.involvedModuleIds.has(modId));
    }

    function tintFileCells(ctx, view) {
        const mesh = ctx.inst.file;
        if (!ctx.activeFileList.length || !mesh.instanceColor) return;
        const selFileId = P.selectedId(ctx, 'file');
        ctx.activeFileList.forEach(function (file, i) {
            ctx.tmpColor.set(cellTint(ctx, view.dark, {
                selected: selFileId !== null && selFileId === file.id,
                lit: Boolean(ctx.litState && ctx.litState.fileIds.has(file.id)),
                key: 'file:' + file.id,
                diff: function () { return P.fileDiffOf(ctx, file); },
                unchanged: view.dark ? '#5a6c7d' : '#8a99a8',
                excited: view.dark ? '#4ef7e2' : '#0b8f82',
                resting: function () { return M.languagePalette(file.language, view.dark).membrane; }
            }));
            mesh.setColorAt(i, ctx.tmpColor);
        });
        mesh.instanceColor.needsUpdate = true;
    }

    function tintOrganelles(ctx, view) {
        const mesh = ctx.inst.fn;
        if (!ctx.activeFnList.length || !mesh.instanceColor) return;
        const selFnId = P.selectedId(ctx, 'function');
        const focusedId = view.activeInside && ctx.drillLevel === 'function' ? ctx.insideFunctionId : null;
        ctx.activeFnList.forEach(function (fn, j) {
            const selected = (selFnId !== null && selFnId === fn.id) || (focusedId !== null && fn.id === focusedId);
            ctx.tmpColor.set(cellTint(ctx, view.dark, organelleCell(ctx, view, fn, selected)));
            mesh.setColorAt(j, ctx.tmpColor);
        });
        mesh.instanceColor.needsUpdate = true;
    }

    function organelleCell(ctx, view, fn, selected) {
        return {
            selected,
            lit: Boolean(ctx.litState && ctx.litState.functionIds.has(fn.id)),
            key: 'function:' + fn.id,
            diff: function () { return P.functionDiffOf(ctx, fn.id); },
            unchanged: view.dark ? '#607385' : '#8a99a8',
            excited: view.dark ? '#5efce8' : '#0a8f82',
            resting: function () { return fn.isEntryPoint ? '#78ffea' : M.languagePalette(fn.language, view.dark).rim; }
        };
    }

    /** The colour of one cell: selection, signal, pointer, revision change, then recorded execution. */
    function cellTint(ctx, dark, cell) {
        if (cell.selected) return '#ffffff';
        if (cell.lit) return dark ? '#fff3a3' : '#b45309';
        if (ctx.hoveredHitKey === cell.key) return dark ? '#d6fff8' : '#065f5b';
        if (ctx.revisionDiff) return P.diffColor(cell.diff(), dark) || cell.unchanged;
        return traceTint(ctx, dark, cell) || cell.resting();
    }

    function highlightOf(run, key) {
        const highlight = run && run.targetHighlights[key];
        return {
            excited: Boolean(highlight && highlight.excite > 0.1),
            waiting: Boolean(highlight && highlight.wait > 0.1)
        };
    }

    /** What playback and both compared runs say of one cell. */
    function tracesOf(ctx, key) {
        const comparison = ctx.comparisonState;
        return {
            played: highlightOf(ctx.playbackState, key),
            a: highlightOf(comparison && comparison.runA, key),
            b: highlightOf(comparison && comparison.runB, key)
        };
    }

    /** The colour recorded execution gives a cell, or null when the traces leave it alone. */
    function traceTint(ctx, dark, cell) {
        const { played, a, b } = tracesOf(ctx, cell.key);
        if (a.excited && b.excited) return dark ? '#9cf6cc' : '#1f7a6d';
        if (b.excited) return dark ? '#ff9d47' : '#c9560a';
        if (a.excited || played.excited) return cell.excited;
        return [played, a, b].some(function (trace) { return trace.waiting; }) ? (dark ? '#f5b856' : '#c27b14') : null;
    }

    Object.assign(P, { updateOrganShaders });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
