// What stands in front of what: the Shell/Peel/Inside modes, the organ shells with their composition
// rings, the security overlay and the message buses.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { isDarkTheme } = S.kit;

    function applyShellModeVisibility(ctx) {
        const view = {
            selModId: P.getSelectedModuleId(ctx),
            activeInside: P.isInsideModeActive(ctx),
            isPeel: ctx.shellMode === 'peel',
            layerFiltered: P.isLayerFiltered(ctx)
        };
        showLayerGroups(ctx, view);
        ctx.organMeshes.forEach(function (entry, modId) { showOrgan(ctx, entry, modId, view); });
        syncRegionHullVisibility(ctx);
        // DEC-020: translucent crimson ghosts for removed modules at System level during revision comparison
        ctx.groups.diffGhost.visible = !view.activeInside && Boolean(ctx.revisionDiff && ctx.diffGhostObjects.size);
        // DEC-021: Inside Shell Outline, clickable Interface Dock Ports, and nested removed-file/function ghosts
        ctx.groups.insideShell.visible = view.activeInside;
        showSecurityOverlay(ctx, view);
    }

    function showLayerGroups(ctx, view) {
        const activeInside = view.activeInside;
        const groups = ctx.groups;
        const diffFiltered = P.isDiffFiltered(ctx);
        groups.body.visible = !activeInside;
        showDermis(ctx, view, diffFiltered);
        [groups.vessel, groups.external, groups.bus, groups.region, groups.packet]
            .forEach(function (group) { group.visible = !activeInside; });
        ctx.inst.cilia.visible = !activeInside && !diffFiltered;
        ctx.inst.valve.visible = !activeInside && !diffFiltered;
        ctx.inst.port.visible = !activeInside && !diffFiltered;

        // Keep internal file cells crisp and slightly translucent in Inside/Peel modes so inner details read clearly
        ctx.mats.cell.opacity = activeInside ? 0.78 : (view.isPeel ? 0.76 : 0.90);
        ctx.mats.cellMembrane.opacity = activeInside ? 0.28 : 0.26;
    }

    function showDermis(ctx, view, diffFiltered) {
        if (!ctx.dermisMesh) return;
        const noBody = ctx.model && ctx.model.anatomy && ctx.model.anatomy.noBody;
        ctx.dermisMesh.visible = !view.activeInside && !view.isPeel && !view.layerFiltered && !diffFiltered && !noBody;
    }

    function showOrgan(ctx, entry, modId, view) {
        if (view.activeInside) {
            showOrganAsOutline(ctx, entry, modId);
            return;
        }
        const mDiff = P.moduleDiffOf(ctx, modId);
        const hiddenByDiffFilter = Boolean(P.isDiffFiltered(ctx) && mDiff && mDiff.status === 'unchanged' && view.selModId !== modId);
        const hiddenByLayerFilter = Boolean(view.layerFiltered && !ctx.baseLayerVisibility.moduleActive[modId]);
        const peeledAway = view.isPeel && view.selModId && modId === view.selModId;
        entry.mesh.visible = !hiddenByDiffFilter && !hiddenByLayerFilter && !peeledAway;
        entry.mesh.scale.setScalar(entry.tf.radius);
    }

    /** Inside a unit only the module being looked into is drawn, enlarged to hold its contents. */
    function showOrganAsOutline(ctx, entry, modId) {
        const isTarget = ctx.drillLevel === 'module' && modId === ctx.insideModuleId;
        const bounds = ctx.activeInsideShellBounds;
        const modShellR = (isTarget && bounds) ? bounds.radius : (entry.tf.radius * 1.50);
        entry.mesh.visible = isTarget && ctx.showSoloShell;
        entry.mesh.scale.setScalar(isTarget && ctx.showSoloShell ? modShellR : entry.tf.radius);
    }

    /** The security item that is selected: a boundary gate, or a control with what it covers. */
    function securityFocus(ctx, layerFiltered) {
        const selection = ctx.selection;
        const control = selection && selection.kind === 'securityControl' ? selection.item : null;
        return {
            boundary: P.selectedId(ctx, 'securityBoundary'),
            control,
            layerFiltered,
            modules: control ? new Set(control.moduleIds || []) : null,
            exchanges: control ? new Set(control.protectedExchangeIds || []) : null
        };
    }

    /** DEC-019 and DEC-022: 3D Security Shields and Guarded Halos when the Security filter or an item is active. */
    function showSecurityOverlay(ctx, view) {
        const focus = securityFocus(ctx, view.layerFiltered);
        const byLayer = Boolean(ctx.baseLayerVisibility && ctx.baseLayerVisibility.showSecurityOverlay);
        const secActive = !view.activeInside && (byLayer || Boolean(focus.boundary) || Boolean(focus.control));
        ctx.groups.security.visible = secActive;
        if (!secActive) return;
        ctx.securityGateObjects.forEach(function (entry, exId) { showSecurityGate(ctx, entry, exId, focus); });
        ctx.securityHaloMeshes.forEach(function (mesh, modId) { showSecurityHalo(ctx, mesh, modId, focus); });
    }

    function showSecurityHalo(ctx, mesh, modId, focus) {
        const modVis = !focus.layerFiltered || Boolean(ctx.baseLayerVisibility.moduleActive[modId]);
        mesh.visible = modVis && (!focus.modules || focus.modules.has(modId));
        if (mesh.material) mesh.material.opacity = focus.modules ? 0.56 : 0.32;
    }

    function gateEmphasis(exId, focus) {
        if (focus.boundary) return focus.boundary === exId ? 1.0 : 0.28;
        if (focus.exchanges) return focus.exchanges.has(exId) ? 1.0 : 0.22;
        return 0.96;
    }

    function showSecurityGate(ctx, entry, exId, focus) {
        const base = ctx.baseLayerVisibility;
        const exStreamVis = !focus.layerFiltered || Boolean(base.exchangeStreamActive && base.exchangeStreamActive[exId]) ||
            Boolean(base.exchangeActive[exId]);
        const gateVis = exStreamVis || focus.boundary === exId;
        const emph = gateEmphasis(exId, focus);
        if (entry.ringMesh) {
            entry.ringMesh.visible = gateVis;
            if (entry.ringMesh.material) entry.ringMesh.material.opacity = emph;
        }
        if (entry.coreMesh) {
            entry.coreMesh.visible = gateVis;
            if (entry.coreMesh.material) entry.coreMesh.material.opacity = Math.max(0.10, emph * 0.34);
        }
    }

    // Search, Peel, playback, a comparison and the Development view need to expose the participating modules.
    function showOrganShells(ctx) {
        return ctx.regionsVisible && ctx.shellMode === 'shell' && !ctx.focusSet && !ctx.revisionDiff && !ctx.development &&
            !ctx.playbackState && !ctx.comparisonState;
    }

    function showFocusedOutlines(ctx) {
        return ctx.regionsVisible && ctx.shellMode === 'shell' && !!ctx.focusSet;
    }

    function visibleMemberCount(ctx, ids) {
        let visibleMembers = 0;
        for (let i = 0; i < ids.length && visibleMembers < 2; i++) {
            const entry = ctx.organMeshes.get(ids[i]);
            if (entry && entry.mesh.visible) visibleMembers += 1;
        }
        return visibleMembers;
    }

    function regionMemberIds(region) {
        return (region.moduleIds && region.moduleIds.length) ? region.moduleIds : (region.memberModuleIds || []);
    }

    function syncRegionHullVisibility(ctx) {
        /** @type {string[]} */ const covered = [];
        ctx.regionHulls.forEach(function (hull) { syncRegionHull(ctx, hull, covered); });
        // Hide raw mixed-directory modules too when their split files are represented by solid organ shells in overview.
        if (showOrganShells(ctx) && !P.isLayerFiltered(ctx) && covered.length) {
            const solidModuleSet = new Set(covered);
            ctx.regionHulls.forEach(function (hull) {
                if (hull.region.kind !== 'organ' || !hull.mesh.visible) return;
                (hull.region.memberModuleIds || []).forEach(function (/** @type {string} */ id) {
                    if (!solidModuleSet.has(id)) covered.push(id);
                });
            });
        }
        // A module under an opaque shell was hidden by the sphere that used to enclose it. A solid does not
        // enclose its modules, so they leave the drawn layer (and with it picking) while the shell stands.
        const next = covered.join('|');
        if (next === ctx.shelledModules) return;
        ctx.shelledModules = next;
        const under = new Set(covered);
        ctx.organMeshes.forEach(function (entry, modId) { entry.mesh.layers.set(under.has(modId) ? 1 : 0); });
        P.syncFilteredInstancedDecorations(ctx);
    }

    function syncRegionHull(ctx, hull, covered) {
        const ids = regionMemberIds(hull.region);
        const visibleMembers = visibleMemberCount(ctx, ids);
        if (hull.region.kind !== 'organ') {
            hull.mesh.visible = ctx.regionsVisible && visibleMembers >= 2;
            return;
        }
        const state = shellState(ctx, visibleMembers);
        hull.mesh.visible = (showOrganShells(ctx) || state.outline) && (visibleMembers > 0 || state.glass);
        styleShell(hull, state);
        markShell(ctx, hull, state);
        if (hull.mesh.visible && !state.outline && !state.glass) {
            ids.forEach(function (/** @type {string} */ id) { covered.push(id); });
        }
    }

    /**
     * While systems are filtered the shell is glass: the modules of the picked system show through it,
     * and an organ with none of them keeps only a faint shell.
     */
    function shellState(ctx, visibleMembers) {
        const outline = showFocusedOutlines(ctx);
        const glass = !outline && showOrganShells(ctx) && P.isLayerFiltered(ctx);
        return { outline, glass, visibleMembers };
    }

    function styleShell(hull, state) {
        const material = hull.mesh.material;
        const glassOpacity = state.visibleMembers > 0 ? 0.16 : 0.05;
        const baseOpacity = hull.unresolved ? 0.28 : 1;
        const opacity = state.outline ? (hull.unresolved ? 0.12 : 0.16) : state.glass ? glassOpacity : baseOpacity;
        if (material.wireframe === state.outline && material.opacity === opacity) return;
        material.wireframe = state.outline;
        material.transparent = opacity < 1;
        material.opacity = opacity;
        material.depthWrite = opacity === 1;
        material.needsUpdate = true;
    }

    /** Colour, glow, composition ring and selection halo of one organ shell. */
    function markShell(ctx, hull, state) {
        const material = hull.mesh.material;
        const selected = P.selectedId(ctx, 'organ') !== null && P.selectedId(ctx, 'organ') === hull.region.id;
        // Under the pointer an organ glows, so it reads as something to press.
        const hot = ctx.hoveredHitKey === 'organ:' + hull.region.id;
        if (hull.unresolved) {
            const tint = isDarkTheme() ? '#64748b' : '#475569';
            material.emissive.set(tint).multiplyScalar(selected ? 0.55 : hot ? 0.42 : 0.18);
        } else {
            // The shell keeps the colour of its system when selected; a white halo marks the selection.
            const pal = M.systemPalette(hull.mix.role || hull.mix.dominant, isDarkTheme());
            material.emissive.set(pal.membrane).multiplyScalar(selected ? 0.42 : hot ? 0.34 : 0.16);
        }
        const ring = hull.mesh.visible && !state.outline && !(state.glass && state.visibleMembers === 0);
        hull.arcs.forEach(function (/** @type {any} */ seg) { seg.visible = ring; });
        hull.halo.visible = ring && selected;
    }

    /** Whether a module is hidden under the shell of its organ. */
    function isShelled(ctx, /** @type {string} */ moduleId) {
        return ctx.shelledModules !== '' && ('|' + ctx.shelledModules + '|').indexOf('|' + moduleId + '|') >= 0;
    }

    /** Turn every composition ring to the camera. */
    function faceRingsToCamera(ctx) {
        const camera = ctx.camera;
        ctx.regionHulls.forEach(function (hull) {
            if (!hull.halo || !hull.halo.visible && !(hull.arcs.length && hull.arcs[0].visible)) return;
            hull.halo.quaternion.copy(camera.quaternion);
            hull.arcs.forEach(function (/** @type {any} */ seg) {
                seg.quaternion.copy(camera.quaternion);
                seg.rotateZ(seg.userData.ringStart);
            });
        });
    }

    /** The modules a selected subject or route runs between, or null. */
    function subjectModuleIds(selection) {
        if (selection?.kind === 'messageSubject' && selection.item) {
            const subject = selection.item;
            return new Set([...(subject.publishers || []), ...(subject.subscribers || [])].map(ep => ep.moduleId));
        }
        if (selection?.kind === 'messageRoute') {
            const route = selection.item;
            return new Set([route.sender.moduleId, ...route.receivers.map(r => r.site.moduleId)]);
        }
        return null;
    }

    function selectedBusId(selection) {
        if (selection?.kind === 'messageRoute') return selection.item.bus.id;
        if (selection && selection.kind === 'messageBus') return selection.id;
        return selection && selection.kind === 'messageSubject' && selection.item ? selection.item.busId : null;
    }

    /** Show each bus and its spokes for what is visible now; a lit spoke carries the newest signal step. */
    function syncMessageBusVisibility(ctx) {
        if (!ctx.busObjects.size) return;
        const base = ctx.baseLayerVisibility;
        const view = {
            layerFiltered: P.isLayerFiltered(ctx),
            transportOn: !base || !base.enabledLayers || base.enabledLayers.indexOf('transport') >= 0,
            selBusId: selectedBusId(ctx.selection),
            subjectModules: subjectModuleIds(ctx.selection)
        };
        ctx.busObjects.forEach(function (entry, busId) { showBus(ctx, entry, busId, view); });
    }

    function showBus(ctx, entry, busId, view) {
        const isSel = view.selBusId === busId;
        const vis = isSel || (ctx.focusSet ? ctx.focusSet.busIds.has(busId) : view.transportOn);
        entry.hub.visible = vis;
        entry.ring.visible = vis;
        entry.hub.material.opacity = isSel ? 1.0 : 0.92;
        const bus = { id: busId, visible: vis, selected: isSel };
        entry.spokes.forEach(function (spoke, modId) { showSpoke(ctx, spoke, modId, { bus, view }); });
    }

    function showSpoke(ctx, spoke, modId, at) {
        const key = at.bus.id + '|' + modId;
        const modOn = !at.view.layerFiltered || Boolean(ctx.baseLayerVisibility.moduleActive[modId]);
        const focus = ctx.focusSet;
        const allowed = !focus || !focus.busSpokes || focus.busSpokes.has(key);
        spoke.visible = at.bus.visible && modOn && allowed;
        const lit = Boolean(ctx.litState && ctx.litState.busSpokes.has(key));
        spoke.material.opacity = lit ? 1.0 : restingSpokeOpacity(modId, at);
    }

    function restingSpokeOpacity(modId, at) {
        const subjects = at.view.subjectModules;
        if (subjects) return subjects.has(modId) ? 0.96 : 0.06;
        return at.bus.selected ? 0.78 : 0.42;
    }

    Object.assign(P, {
        applyShellModeVisibility, showOrganShells, showFocusedOutlines, syncRegionHullVisibility, isShelled,
        faceRingsToCamera, syncMessageBusVisibility
    });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
