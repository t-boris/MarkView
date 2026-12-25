// The projected 2D label overlay: one frame of it, the placing of a single label without covering
// another, and the order in which the parts of the scene ask for their places.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { isDarkTheme } = S.kit;

    /**
     * Project 3D organ, selected cell, and external exchange badges onto the 2D HTML overlay layer.
     * @param {any} ctx
     * @param {boolean=} inFrameLoop the call of the frame loop, which may reuse the panels it read a moment ago
     */
    function updateProjectedLabels(ctx, inFrameLoop) {
        const host = ctx.host;
        const screenPoint = pos => {
            const v = ctx.tmpVec.set(pos.x, pos.y, pos.z).project(ctx.camera);
            if (v.z < -1 || v.z > 1) return null;
            return { x: (v.x + 1) * host.clientWidth / 2, y: (1 - v.y) * host.clientHeight / 2 };
        };
        ctx.routeLayer.project(ctx.selection, ctx.layout, screenPoint);
        ctx.placer.begin(!inFrameLoop);
        reserveBodies(ctx);
        placeSceneLabels(ctx);
        projectSystems(ctx, screenPoint);
    }

    /** Bodies first: an organ with its ring and an outside node are never written over. */
    function reserveBodies(ctx) {
        const placer = ctx.placer;
        ctx.regionHulls.forEach(function (hull) {
            hull.disc = null;
            if (!hull.mix || !hull.mesh.visible) return;
            hull.disc = screenDisc(ctx, hull.mesh.position, hull.reach);
            if (hull.disc && !hull.unresolved && hull.mesh.material.opacity >= 0.99) {
                placer.body(hull.disc.x, hull.disc.y, hull.disc.r);
            }
        });
        ctx.exchangeObjects.forEach(function (entry) {
            if (!isExchangeShown(ctx, entry)) return;
            const d = screenDisc(ctx, entry.pos, 1.5);
            if (d) placer.body(d.x, d.y, d.r);
        });
    }

    function isExchangeShown(ctx, entry) {
        return ctx.groups.external.visible && !(entry.nodeMesh && !entry.nodeMesh.visible);
    }

    function projectSystems(ctx, screenPoint) {
        ctx.systems.project(ctx.layout, screenPoint, {
            placer: ctx.placer,
            center: ctx.bodyCenter ? screenPoint(ctx.bodyCenter) : null,
            outside: function (/** @type {string} */ id) {
                const entry = ctx.exchangeObjects.get(id);
                if (!entry || !isExchangeShown(ctx, entry)) return null;
                return screenPoint(entry.pos);
            },
            organDisc: function (/** @type {string} */ moduleId) {
                const hull = ctx.regionHulls.find(function (h) {
                    return h.disc && ((h.region.moduleIds || []).indexOf(moduleId) >= 0
                        || (h.region.memberModuleIds || []).indexOf(moduleId) >= 0);
                });
                return hull ? hull.disc : null;
            },
            lit: function (/** @type {any} */ bundle) { return routeLit(ctx, bundle); }
        });
    }

    /**
     * A sphere of the world as a disc of the screen, or null when it is behind the camera.
     * @param {any} ctx
     * @param {{ x: number, y: number, z: number }} pos
     * @param {number} worldRadius
     */
    function screenDisc(ctx, pos, worldRadius) {
        const { camera, host } = ctx;
        const v = ctx.tmpVec.set(pos.x, pos.y, pos.z).project(camera);
        if (v.z < -1 || v.z > 1) return null;
        const dx = pos.x - camera.position.x, dy = pos.y - camera.position.y, dz = pos.z - camera.position.z;
        const h = host.clientHeight || 1;
        const px = (h * 0.5) / Math.tan((camera.fov * Math.PI) / 360) / Math.max(0.001, Math.sqrt(dx * dx + dy * dy + dz * dz));
        return { x: (v.x + 1) * host.clientWidth / 2, y: (1 - v.y) * h / 2, r: worldRadius * px };
    }

    /** Whether a route ends at something that is selected or under the pointer. */
    function routeLit(ctx, /** @type {any} */ bundle) {
        const selection = ctx.selection;
        const keys = [ctx.hoveredHitKey, selection ? selection.kind + ':' + selection.id : ''];
        return keys.some(function (key) { return Boolean(key) && keyTouchesRoute(ctx, key, bundle); });
    }

    function keyTouchesRoute(ctx, key, bundle) {
        if (bundle.exchangeId && key === 'externalExchange:' + bundle.exchangeId) return true;
        if (key === 'module:' + bundle.from || key === 'module:' + bundle.to) return true;
        if (key.indexOf('organ:') !== 0) return false;
        const hull = ctx.regionHulls.find(function (h) { return h.region.id === key.slice(6); });
        return Boolean(hull && (hull.region.moduleIds.indexOf(bundle.from) >= 0 || hull.region.moduleIds.indexOf(bundle.to) >= 0));
    }

    function hasSceneLabels(ctx) {
        const hasSecurityBadges = Boolean(ctx.groups.security.visible && ctx.securityGateObjects.size);
        const wanted = ctx.labelsVisible || ctx.activeChannelFloatingLabels.length || hasSecurityBadges || Boolean(ctx.revisionDiff)
            || Boolean(ctx.development);
        return Boolean(wanted && ctx.model && (ctx.model.modules || []).length);
    }

    function labelFrame(ctx) {
        const h = ctx.host.clientHeight || 1;
        return {
            ctx,
            w: ctx.host.clientWidth || 1,
            h,
            selModId: P.getSelectedModuleId(ctx),
            selExId: P.selectedId(ctx, 'externalExchange'),
            dark: isDarkTheme(),
            /** How many pixels one world unit covers at a point, to judge what is large enough to name. */
            pxScale: (h * 0.5) / Math.tan((ctx.camera.fov * Math.PI) / 360),
            used: 0
        };
    }

    /** Place the labels of the scene itself; `updateProjectedLabels` has started the frame of the placer. */
    function placeSceneLabels(ctx) {
        if (!hasSceneLabels(ctx)) {
            ctx.labelLayer.hidden = true;
            return;
        }
        ctx.labelLayer.hidden = false;
        const frame = labelFrame(ctx);
        // Inside a unit: its files and functions, removed ghosts and interface port badges (DEC-021)
        if (P.isInsideModeActive(ctx)) {
            P.placeInsideLabels(frame);
        } else {
            if (ctx.labelsVisible) P.placeOverviewLabels(frame);
            P.placeBadgeLabels(frame);
        }
        for (let i = frame.used; i < ctx.labelPool.length; i++) {
            ctx.labelPool[i].hidden = true;
        }
    }

    function pxPerUnitAt(frame, pos) {
        const camera = frame.ctx.camera.position;
        const dx = pos.x - camera.x, dy = pos.y - camera.y, dz = pos.z - camera.z;
        return frame.pxScale / Math.max(0.001, Math.sqrt(dx * dx + dy * dy + dz * dz));
    }

    /** The point of the stage a position projects to, or null when it is out of sight. */
    function labelAnchor(frame, pos) {
        const v = frame.ctx.tmpVec.set(pos.x, pos.y, pos.z);
        v.project(frame.ctx.camera);
        if (v.z < -1 || v.z > 1) return null;
        const x = (v.x * 0.5 + 0.5) * frame.w;
        const y = (-v.y * 0.5 + 0.5) * frame.h;
        return x < -80 || x > frame.w + 80 || y < -30 || y > frame.h + 30 ? null : { x, y };
    }

    function nextChip(frame) {
        const ctx = frame.ctx;
        let chip = ctx.labelPool[frame.used];
        if (!chip) {
            chip = document.createElement('span');
            ctx.labelPool.push(chip);
            ctx.labelLayer.appendChild(chip);
        }
        return chip;
    }

    function dressChip(chip, cls, line, sub) {
        chip.className = cls;
        chip.textContent = line;
        if (sub) chip.dataset.sub = sub; else delete chip.dataset.sub;
        chip.hidden = false;
    }

    function chipSize(placer, chip, cls, text) {
        const { line, sub } = text;
        let size = placer.known(cls, line, sub);
        if (!size) {
            dressChip(chip, cls, line, sub);
            size = placer.measure(chip, cls, line, sub) ||
                { w: Math.min(300, Math.max(line.length, sub.length) * 8.8 + 22), h: sub ? 35 : 24 };
        }
        return size;
    }

    /** The places a label may take: on its anchor, or below, above, right and left of the body it names. */
    function labelSpots(label, text) {
        const size = chipSize(label.placer, label.chip, label.cls, text);
        const halfW = size.w / 2, height = size.h;
        const { x: sx, y: sy } = label.anchor;
        const at = function (x, bottom) {
            return { l: x - halfW, r: x + halfW, t: bottom - height, b: bottom, line: text.line, sub: text.sub };
        };
        const around = label.around;
        if (around === undefined) return [at(sx, sy)];
        const gap = around + 5;
        return [at(sx, sy + gap + height), at(sx, sy - gap), at(sx + gap + halfW, sy + height / 2), at(sx - gap - halfW, sy + height / 2)];
    }

    /** The first free place for a label; one that must be shown steps aside rather than go unnamed. */
    function choosePlace(label, options, style) {
        const placer = label.placer;
        const open = function (box) { return style.onBody ? placer.freeOfLabels(box) : placer.free(box); };
        for (let i = 0; i < options.length; i++) {
            if (open(options[i])) return options[i];
        }
        if (style.declutter) return null;
        const moved = placer.forced(options[0]);
        return moved ? Object.assign({}, options[0], moved) : null;
    }

    function showChip(chip, label, rect, style) {
        dressChip(chip, label.cls, rect.line, rect.sub);
        if (style.organId) chip.dataset.organId = style.organId; else delete chip.dataset.organId;
        chip.title = style.title || '';
        chip.style.borderColor = style.border || '';
        chip.style.transform = 'translate3d(' + Math.round((rect.l + rect.r) / 2) + 'px,' + Math.round(rect.b) + 'px,0) translate(-50%,-100%)';
        chip.hidden = false;
    }

    /**
     * @param {any} frame
     * @param {string} text
     * @param {{ x: number, y: number, z: number }} pos
     * @param {{ cls: string, border?: string, declutter?: boolean, sub?: string, tall?: boolean, organId?: string,
     *     title?: string, around?: number, short?: string, onBody?: boolean }} style `onBody`: the label stands on its
     *     own body, so bodies do not stop it; `around`: the label stands outside a body of this radius on screen,
     *     below it, else above, right or left; `short`: the text to fall back to when the full label has no place.
     * @returns {boolean} whether the label was placed
     */
    function placeLabel(frame, text, pos, style) {
        const anchor = labelAnchor(frame, pos);
        if (!anchor) return false;
        const label = {
            anchor,
            around: style.around,
            placer: frame.ctx.placer,
            cls: 'organism-label' + (style.cls ? ' ' + style.cls : ''),
            chip: nextChip(frame)
        };
        let options = labelSpots(label, { line: text, sub: style.sub || '' });
        if (style.short !== undefined) options = options.concat(labelSpots(label, { line: style.short, sub: '' }));
        const rect = choosePlace(label, options, style);
        if (!rect) {
            label.chip.hidden = true;
            return false;
        }
        label.placer.take(rect);
        showChip(label.chip, label, rect, style);
        frame.used += 1;
        return true;
    }

    Object.assign(P, { updateProjectedLabels, placeLabel, pxPerUnitAt, screenDisc });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
