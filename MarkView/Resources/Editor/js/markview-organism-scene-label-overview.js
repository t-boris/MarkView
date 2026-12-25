// The names of the overview, in the order they claim a place: organs and clusters, outside peers,
// message buses, modules, then the file cells and functions worth naming.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;

    function placeOverviewLabels(frame) {
        const ctx = frame.ctx;
        const regions = (ctx.model.anatomy && ctx.model.anatomy.regions) || [];
        // Organ and cluster names come first: they are what the Shell view is read by.
        if (ctx.regionsVisible) placeRegionLabels(frame, regions);
        placePeerLabels(frame);
        placeBusLabels(frame);
        placeModuleLabels(frame, regions);
        // The cells a focus set names (search matches, Active files, reached code): named inside their shells.
        if (ctx.focusSet) {
            placeFocusFileLabels(frame);
            placeFocusFunctionLabels(frame);
        }
        placeSelectedModuleFiles(frame);
    }

    /** The system a person filtered to, when exactly one is picked. */
    function pickedSystem(ctx) {
        const layers = M.normalizeLayerFilter(ctx.activeLayer);
        return !layers.isAll && layers.enabledList.length === 1 ? layers.enabledList[0] : '';
    }

    function placeRegionLabels(frame, regions) {
        const pickedLayer = pickedSystem(frame.ctx);
        // Evidence-backed organs claim places first (largest first); unassigned code is placed last.
        regions.slice().sort(function (/** @type {any} */ p, /** @type {any} */ q) {
            const pu = p.id === 'organ:unassigned' ? 1 : 0;
            const qu = q.id === 'organ:unassigned' ? 1 : 0;
            if (pu !== qu) return pu - qu;
            return (Number(q.radius) || 0) - (Number(p.radius) || 0);
        }).forEach(function (/** @type {any} */ region) { placeRegionLabel(frame, region, pickedLayer); });
    }

    function placeRegionLabel(frame, region, pickedLayer) {
        const ctx = frame.ctx;
        const ids = (region.moduleIds && region.moduleIds.length) ? region.moduleIds : (region.memberModuleIds || []);
        const members = ids.filter(function (/** @type {string} */ id) {
            const e = ctx.organMeshes.get(id);
            return Boolean(e && e.mesh.visible);
        });
        const organ = region.kind === 'organ';
        if (organ && !P.showOrganShells(ctx) && !P.showFocusedOutlines(ctx)) return;
        if (!members.length) return;
        if (organ) {
            placeOrganLabel(frame, region, { members: members.length, pickedLayer });
            return;
        }
        placeClusterLabel(frame, region, members.length);
    }

    /** A cluster is named only while it is large enough to read and does not fill the stage. */
    function placeClusterLabel(frame, region, memberCount) {
        const c = region.center || { x: 0, y: 0, z: 0 };
        const r = Number(region.radius) || 0;
        const px = r * P.pxPerUnitAt(frame, c);
        if (px < 22 || px > Math.min(frame.w, frame.h) * 0.75) return;
        P.placeLabel(
            frame,
            region.name + ' · ' + memberCount,
            { x: c.x, y: c.y + r * (region.isRing ? 1.6 : 1.02), z: c.z },
            {
                cls: 'is-region is-region-' + region.kind,
                border: frame.dark ? region.colorDark : region.colorLight,
                declutter: true, tall: true
            }
        );
    }

    /** What the organ is for and how large it is; with one system picked, how much of it is that system. */
    function organSubline(frame, region, at) {
        const ctx = frame.ctx;
        const mix = M.organComposition(region, ctx.model.anatomy);
        const lead = M.systemPalette(mix.dominant, frame.dark);
        const modCount = (region.moduleIds || []).length;
        const fileCount = (region.fileIds || []).length;
        const total = modCount || fileCount;
        const unit = modCount ? (total === 1 ? ' module' : ' modules') : (total === 1 ? ' file' : ' files');
        const pickedPart = at.pickedLayer ? mix.systems.find(function (/** @type {any} */ part) {
            return M.normalizeLayerId(part.system) === at.pickedLayer;
        }) : null;
        let text = '';
        if (region.id === 'organ:unassigned') {
            text = 'Unassigned · ' + total + unit;
        } else if (pickedPart) {
            text = M.systemPalette(pickedPart.system, frame.dark).label + ' · ' + pickedPart.count + ' of ' + total + unit;
        } else if (!at.pickedLayer) {
            text = lead.label + ' · ' + (ctx.focusSet ? at.members + ' of ' : '') + total + unit;
        }
        return { lead, text };
    }

    /**
     * An organ reads as its name, then its subline. Whether its boundary was inferred or defined by the
     * project is in the tooltip.
     */
    function placeOrganLabel(frame, region, at) {
        const ctx = frame.ctx;
        const subline = organSubline(frame, region, at);
        const hull = ctx.regionHulls.find(function (h) { return h.region === region; });
        const selected = P.selectedId(ctx, 'organ') !== null && P.selectedId(ctx, 'organ') === region.id;
        const border = region.id === 'organ:unassigned'
            ? (frame.dark ? '#94a3b8' : '#64748b')
            : subline.lead.membrane;
        const organ = {
            region,
            selected,
            shell: Boolean(hull && hull.disc && P.showOrganShells(ctx)),
            disc: hull && hull.disc,
            center: region.center || { x: 0, y: 0, z: 0 },
            style: {
                cls: 'is-region is-region-organ' + (selected ? ' is-selected' : ''),
                border,
                tall: true, organId: region.id, title: region.origin + ' boundary',
                sub: subline.text
            }
        };
        if (organ.shell && !organ.selected) {
            placeShellName(frame, organ);
            return;
        }
        placeOpenName(frame, organ);
    }

    /** Outside the organ where there is room; in a crowd, on the body or stepped aside without overlapping other labels. */
    function placeShellName(frame, organ) {
        const { region, center } = organ;
        const outside = Object.assign({ declutter: true, around: organ.disc.r, short: region.name }, organ.style);
        if (P.placeLabel(frame, region.name, center, outside)) return;
        const onBody = Object.assign({ declutter: true, onBody: true, short: region.name }, organ.style);
        if (P.placeLabel(frame, region.name, center, onBody)) return;
        // Never leave a visible organ unnamed when a nearby non-overlapping slot exists.
        const stepped = Object.assign({ declutter: false, onBody: true, short: region.name }, organ.style, { sub: '' });
        P.placeLabel(frame, region.name, center, stepped);
    }

    function placeOpenName(frame, organ) {
        const { region, center, shell } = organ;
        const r = Number(region.radius) || 0;
        P.placeLabel(
            frame,
            region.name,
            shell ? center : { x: center.x, y: center.y + r * 0.72, z: center.z },
            Object.assign({
                // An organ in focus is always named: it steps aside rather than go unnamed.
                declutter: !organ.selected && !P.showFocusedOutlines(frame.ctx),
                around: shell ? organ.disc.r : undefined,
                short: shell ? region.name : undefined
            }, organ.style)
        );
    }

    /** Outside peers: the name and, where there is room, what they exchange. */
    function placePeerLabels(frame) {
        frame.ctx.exchangeObjects.forEach(function (entry, exId) { placePeerLabel(frame, entry, exId); });
    }

    function hiddenPeer(frame, entry, exId) {
        if (entry.nodeMesh && !entry.nodeMesh.visible) return true;
        const visibility = frame.ctx.layerVisibility;
        const emphasis = visibility.exchangeEmphasis[exId];
        const emph = emphasis !== undefined ? emphasis : 1;
        return Boolean(visibility.isFiltered && emph < 0.25 && frame.selExId !== exId);
    }

    function directionGlyph(direction) {
        if (direction === 'inbound') return '↘ ';
        return direction === 'outbound' ? '↗ ' : '⇄ ';
    }

    function placePeerLabel(frame, entry, exId) {
        if (hiddenPeer(frame, entry, exId)) return;
        const ex = entry.exchange;
        const ps = M.protocolStyle(entry.protocol, frame.dark);
        const dirGlyph = directionGlyph(ex.direction);
        const fmtPart = ex.dataFormat ? (' · ' + ex.dataFormat) : '';
        // The Development view: an exchange derived from a differing file carries the WIP badge.
        const wip = P.developmentMark(frame.ctx, 'exchanges', exId);
        const badge = wip ? 'WIP · ' : '';
        const cls = 'is-external is-' + (ex.direction || 'inbound') + (frame.selExId === exId ? ' is-selected' : '')
            + (wip ? ' is-wip' + (wip.active ? ' is-wip-active' : '') : '');
        const disc = P.screenDisc(frame.ctx, entry.pos, 1.5);
        // An outside peer is always named: with no room around it, its name steps aside.
        P.placeLabel(frame, badge + dirGlyph + ex.peerName + fmtPart, entry.pos,
            { cls, border: ps.color, around: disc ? disc.r : 0, short: badge + dirGlyph + ex.peerName });
    }

    function placeBusLabels(frame) {
        const selBusId = P.selectedId(frame.ctx, 'messageBus');
        frame.ctx.busObjects.forEach(function (entry, busId) {
            if (!entry.hub.visible) return;
            const count = (entry.bus.subjects || []).length;
            P.placeLabel(
                frame,
                '◌ ' + entry.bus.displayName + ' · ' + count + (count === 1 ? ' subject' : ' subjects'),
                { x: entry.pos.x, y: entry.pos.y + entry.radius * 1.15, z: entry.pos.z },
                { cls: 'is-bus' + (selBusId === busId ? ' is-selected' : ''), border: M.protocolStyle('messageBus', frame.dark).color }
            );
        });
    }

    function organNames(regions) {
        /** @type {Map<string, string>} */ const organNameOf = new Map();
        regions.forEach(function (/** @type {any} */ region) {
            if (region.kind !== 'organ') return;
            region.moduleIds.forEach(function (/** @type {string} */ id) { organNameOf.set(id, region.name); });
        });
        return organNameOf;
    }

    /** Whether a module is left unnamed because it is not drawn or the filters push it back. */
    function unnamedModule(frame, mod, entry) {
        const ctx = frame.ctx;
        if (!entry || !entry.mesh.visible || P.isShelled(ctx, mod.id)) return true;
        const selected = frame.selModId === mod.id;
        const mDiff = P.moduleDiffOf(ctx, mod.id);
        const wip = P.developmentMark(ctx, 'modules', mod.id);
        // A module the Organism's own comparison found changed keeps its chip, also when the session dims it.
        const changedInComparison = Boolean(mDiff && mDiff.status !== 'unchanged');
        if (P.developmentDimmed(ctx, 'modules', mod.id) && !selected && !changedInComparison) return true;
        if (mDiff && mDiff.status === 'unchanged' && !selected && !wip) return true;
        const emphasis = ctx.layerVisibility.moduleEmphasis[mod.id];
        const emph = emphasis !== undefined ? emphasis : 1;
        return Boolean(ctx.layerVisibility.isFiltered && emph < 0.25 && !selected);
    }

    /** The modules to name, best first: what is selected, lit or marked Active, then the largest on screen. */
    function moduleCandidates(frame) {
        const ctx = frame.ctx;
        /** @type {Array<{ mod: any, entry: any, px: number, must: boolean, rank: number }>} */
        const candidates = [];
        (ctx.model.modules || []).forEach(function (mod) {
            const entry = ctx.organMeshes.get(mod.id);
            if (unnamedModule(frame, mod, entry)) return;
            const selected = frame.selModId === mod.id;
            const px = entry.tf.radius * P.pxPerUnitAt(frame, entry.tf.position);
            const isLit = Boolean(ctx.litState && ctx.litState.moduleIds.has(mod.id));
            const isMarked = ctx.activeMarks.has(M.activeKey('module', mod.id));
            const isWip = Boolean(P.developmentMark(ctx, 'modules', mod.id));
            candidates.push({
                mod: mod, entry: entry, px: px, must: selected || isLit || isWip,
                rank: (selected ? 4e6 : 0) + (isLit ? 2e6 : 0) + (isMarked ? 1e6 : 0) + px
            });
        });
        return candidates.sort(function (a, b) { return b.rank - a.rank; });
    }

    /**
     * Module labels. The largest on screen come first, and a label that would cover another is left
     * out, so names never pile up; what is selected, lit or marked Active is always named.
     */
    function placeModuleLabels(frame, regions) {
        const names = {
            organNameOf: organNames(regions),
            organsMap: (frame.ctx.model.anatomy && frame.ctx.model.anatomy.organs) || {}
        };
        const candidates = moduleCandidates(frame);
        const fewVisible = candidates.length <= 40;
        let namedModules = 0;
        for (let ci = 0; ci < candidates.length && namedModules < 120; ci++) {
            const cand = candidates[ci];
            if (!cand.must && !fewVisible && cand.px < 9) continue;
            if (placeModuleLabel(frame, cand, names)) namedModules += 1;
        }
    }

    function moduleSubline(frame, cand, names) {
        if (!cand.must && cand.px < 34) return '';
        const mod = cand.mod;
        const organName = names.organNameOf.get(mod.id) || '';
        const organ = names.organsMap[mod.id];
        const sysLabel = organ ? M.systemPalette(organ.system, frame.dark).label : '';
        return [organName !== mod.name ? organName : '', sysLabel].filter(Boolean).join(' · ');
    }

    function placeModuleLabel(frame, cand, names) {
        const ctx = frame.ctx;
        const { mod, entry } = cand;
        const selected = frame.selModId === mod.id;
        const mDiff = P.moduleDiffOf(ctx, mod.id);
        const star = ctx.activeMarks.has(M.activeKey('module', mod.id)) ? '★ ' : '';
        const p = { x: entry.tf.position.x, y: entry.tf.position.y + entry.tf.radius * 1.12, z: entry.tf.position.z };
        const sub = moduleSubline(frame, cand, names);
        const col = P.diffColor(mDiff, frame.dark);
        // The Development view: the chip of a module with a differing file carries the WIP badge, moving while one
        // of its files just changed. A comparison keeps its own colour and delta on the same chip.
        const wip = P.developmentMark(ctx, 'modules', mod.id);
        const badge = wip ? 'WIP · ' : '';
        const wipCls = wip ? ' is-wip' + (wip.active ? ' is-wip-active' : '') : '';
        if (col) {
            const deltaTxt = badge + (mDiff.status === 'added' ? ('+ ' + mod.name) : ('~ ' + mod.name + P.lineDelta(mDiff)));
            return P.placeLabel(frame, deltaTxt, p,
                { cls: 'is-diff-' + mDiff.status + wipCls + (selected ? ' is-selected' : ''), border: col, declutter: !cand.must });
        }
        const sysBorder = entry.basePal ? entry.basePal.membrane : '';
        if (wip) {
            return P.placeLabel(frame, badge + mod.name, p,
                { cls: wipCls.trim() + (selected ? ' is-selected' : ''), border: selected ? '' : sysBorder, declutter: false, sub: sub });
        }
        const lit = Boolean(ctx.litState && ctx.litState.moduleIds.has(mod.id));
        const cls = (selected ? 'is-selected' : '') + (lit ? ' is-lit' : '');
        return P.placeLabel(frame, star + mod.name, p, { cls, border: selected ? '' : sysBorder, declutter: !cand.must, sub: sub });
    }

    function placeFocusFileLabels(frame) {
        const ctx = frame.ctx;
        let namedCells = 0;
        for (let fi = 0; fi < ctx.activeFileList.length && namedCells < 60; fi++) {
            const file = ctx.activeFileList[fi];
            if (!ctx.focusSet.fileIds.has(file.id) || file.moduleId === frame.selModId) continue;
            if (placeFocusFileLabel(frame, file)) namedCells += 1;
        }
    }

    function placeFocusFileLabel(frame, file) {
        const ctx = frame.ctx;
        const tf = P.nodeTransform(ctx, file, 'file');
        const isLitFile = Boolean(ctx.litState && ctx.litState.fileIds.has(file.id));
        if (!isLitFile && tf.radius * P.pxPerUnitAt(frame, tf.position) < 3.2) return false;
        const starF = ctx.activeMarks.has(M.activeKey('file', file.id)) ? '★ ' : '';
        return P.placeLabel(frame, starF + file.name,
            { x: tf.position.x, y: tf.position.y + tf.radius * 1.15, z: tf.position.z },
            { cls: 'is-cell' + (isLitFile ? ' is-lit' : ''), border: '', declutter: !isLitFile });
    }

    function placeFocusFunctionLabels(frame) {
        const ctx = frame.ctx;
        let namedFns = 0;
        for (let fj = 0; fj < ctx.activeFnList.length && namedFns < 40; fj++) {
            const fn = ctx.activeFnList[fj];
            if (!ctx.focusSet.functionIds.has(fn.id)) continue;
            const tfFn = P.nodeTransform(ctx, fn, 'function');
            const isLitFn = Boolean(ctx.litState && ctx.litState.functionIds.has(fn.id));
            if (!isLitFn && tfFn.radius * P.pxPerUnitAt(frame, tfFn.position) < 2.2) continue;
            const placed = P.placeLabel(frame, 'ƒ ' + fn.name,
                { x: tfFn.position.x, y: tfFn.position.y + tfFn.radius * 1.35, z: tfFn.position.z },
                { cls: 'is-fn' + (isLitFn ? ' is-lit' : ''), border: '', declutter: !isLitFn });
            if (placed) namedFns += 1;
        }
    }

    /** Whether the selected organ is visible enough for its file cells to be named. */
    function namesSelectedFiles(ctx, selModId) {
        if (!selModId) return false;
        const entry = ctx.organMeshes.get(selModId);
        if (entry && !entry.mesh.visible && ctx.shellMode !== 'peel') return false;
        const base = ctx.baseLayerVisibility;
        return !base || !base.layerFiltered || Boolean(base.moduleActive[selModId]);
    }

    /** The selected organ's file cells. */
    function placeSelectedModuleFiles(frame) {
        const ctx = frame.ctx;
        if (!namesSelectedFiles(ctx, frame.selModId)) return;
        const maxFileLabels = ctx.shellMode === 'peel' ? 24 : 16;
        const files = (ctx.idx.filesByModule.get(frame.selModId) || []).slice(0, maxFileLabels);
        const selFileId = P.selectedId(ctx, 'file');
        files.forEach(function (file) {
            const tf = P.nodeTransform(ctx, file, 'file');
            P.placeLabel(
                frame,
                file.name,
                { x: tf.position.x, y: tf.position.y + tf.radius * 1.15, z: tf.position.z },
                { cls: 'is-cell' + (selFileId === file.id ? ' is-selected' : '') }
            );
        });
    }

    Object.assign(P, { placeOverviewLabels });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
