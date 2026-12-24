// Organ shells of the 2D canvas projection and the names written over its bodies.
(function (/** @type {any} */ S, M) {
    'use strict';

    /** @type {any} */ const kit = S.kit = S.kit || {};

    const { traceSystemShape, isSelected } = kit;

    function organShells(v, f) {
        const shown = v.regionsVisible && v.shellMode === 'shell' && (v.focusSet || !v.playback && !v.comparison);
        if (!shown) return [];
        const { anatomy, baseVis } = f;
        return ((anatomy && anatomy.regions) || []).filter(region => region.kind === 'organ' &&
            region.moduleIds.some(id => !baseVis.layerFiltered || baseVis.moduleActive[id]));
    }

    const shellRadius = (f, region) => Math.max(13, (region.radius + 1.6) * f.scale);

    // Every organ is a body before any of them is named, so no name lands on a neighbour.
    function reserveOrganDiscs(v, f, shells) {
        v.organDiscs = shells.map(region => {
            const pt = f.proj(region.center);
            return { region, x: pt.x, y: pt.y, r: shellRadius(f, region) + 13 };
        });
        if (!v.focusSet) v.organDiscs.forEach(d => v.placer.body(d.x, d.y, d.r));
    }

    // Paint in depth order. Picking walks the same list from front to back.
    function paintOrgans(v, f, shells) {
        shells.sort((a, b) => a.center.z - b.center.z).forEach(region => paintOrgan(v, f, region));
    }

    function paintOrgan(v, f, region) {
        const pt = f.proj(region.center);
        const r = shellRadius(f, region);
        const selected = isSelected(v, 'organ', region.id);
        const mix = M.organComposition(region, f.anatomy);
        const lead = M.systemPalette(mix.dominant, f.dark);
        paintShell(v, f, { region, pt, r, lead });
        // Composition ring, one arc per system; a white halo marks the selected organ.
        const ringR = r + 6;
        paintRing(f, mix, { pt, ringR });
        if (selected) paintHalo(f, pt, ringR + 6);
        if (v.labelsVisible) nameOrgan(v, f, { region, pt, r, lead, selected });
    }

    function paintShell(v, f, { region, pt, r, lead }) {
        const ctx = f.ctx;
        ctx.globalAlpha = 1;
        const fill = ctx.createRadialGradient(pt.x - r * 0.3, pt.y - r * 0.4, 0, pt.x, pt.y, r);
        fill.addColorStop(0, lead.rim);
        fill.addColorStop(0.45, lead.membrane);
        fill.addColorStop(1, lead.core);
        ctx.fillStyle = fill;
        ctx.strokeStyle = lead.rim;
        ctx.lineWidth = 1;
        traceSystemShape(ctx, lead.shape, pt.x, pt.y, r);
        if (!v.focusSet) {
            ctx.fill(lead.shape === 'loop' ? 'evenodd' : 'nonzero');
            v.hitTargets.push({ x: pt.x, y: pt.y, r, hit: { kind: 'organ', id: region.id } });
        }
        ctx.stroke();
    }

    function paintRing(f, mix, { pt, ringR }) {
        const ctx = f.ctx;
        const gap = mix.systems.length > 1 ? 0.07 : 0;
        let start = -Math.PI / 2;
        ctx.lineWidth = 3.5;
        mix.systems.forEach(part => {
            const arc = Math.PI * 2 * part.count / mix.total;
            ctx.strokeStyle = M.systemPalette(part.system, f.dark).membrane;
            ctx.beginPath();
            ctx.arc(pt.x, pt.y, ringR, start + gap / 2, start + Math.max(0.02, arc - gap / 2));
            ctx.stroke();
            start += arc;
        });
    }

    function paintHalo(f, pt, radius) {
        const ctx = f.ctx;
        ctx.strokeStyle = f.dark ? '#ffffff' : '#0f2d38';
        ctx.lineWidth = 2;
        ctx.beginPath();
        ctx.arc(pt.x, pt.y, radius, 0, Math.PI * 2);
        ctx.stroke();
    }

    function organSubtitle(v, f, region, lead) {
        const total = region.moduleIds.length;
        const lit = v.focusSet ? region.moduleIds.filter(id => f.baseVis.moduleActive[id]).length + ' of ' : '';
        return lead.label + ' · ' + lit + total + (total === 1 ? ' module' : ' modules');
    }

    function nameOrgan(v, f, { region, pt, r, lead, selected }) {
        const chip = nameBody(v, {
            name: region.name, sub: organSubtitle(v, f, region, lead), pt, away: v.focusSet ? -r * 0.3 : r + 18,
            cls: 'organism-label is-region is-region-organ' + (selected ? ' is-selected' : ''),
            must: selected || !!v.focusSet, onBody: true
        });
        if (!chip) return;
        chip.dataset.organId = region.id;
        chip.title = region.origin + ' boundary';
        chip.style.borderColor = lead.membrane;
    }

    // Outside peers are named after the organs, by the same rule.
    function nameOutsidePeers(v, f) {
        f.outsideNames.forEach(peer => nameOutsidePeer(v, peer));
    }

    function directionGlyph(direction) {
        if (direction === 'inbound') return '↘ ';
        return direction === 'outbound' ? '↗ ' : '⇄ ';
    }

    function nameOutsidePeer(v, { ex, x, y, color }) {
        const glyph = directionGlyph(ex.direction);
        const picked = isSelected(v, 'externalExchange', ex.id);
        const full = glyph + ex.peerName + (ex.dataFormat ? ' · ' + ex.dataFormat : '');
        const cls = 'organism-label is-external is-' + (ex.direction || 'inbound') + (picked ? ' is-selected' : '');
        const label = { sub: '', pt: { x, y }, away: 13, cls, onBody: false };
        const chip = nameBody(v, { ...label, name: full, must: false }) ||
            nameBody(v, { ...label, name: glyph + ex.peerName, must: picked });
        if (!chip) return;
        chip.style.borderColor = color;
    }

    function dressChip(chip, label, line) {
        chip.className = label.cls;
        chip.textContent = label.name;
        if (line) chip.dataset.sub = line; else delete chip.dataset.sub;
    }

    function chipSize(v, chip, label, line) {
        const { cls, name } = label;
        const known = v.placer.known(cls, name, line);
        if (known) return known;
        dressChip(chip, label, line);
        return v.placer.measure(chip, cls, name, line) ||
            { w: Math.min(300, Math.max(name.length, line.length) * 8.8 + 22), h: line ? 35 : 24 };
    }

    // Below, above, right, left and on the body, in that order.
    function chipSpots(v, chip, label, line) {
        const { pt, away } = label;
        const size = chipSize(v, chip, label, line);
        const halfW = size.w / 2, height = size.h;
        const at = (x, bottom) => ({ l: x - halfW, r: x + halfW, t: bottom - height, b: bottom, sub: line });
        return [at(pt.x, pt.y + away + height), at(pt.x, pt.y - away), at(pt.x + away + halfW, pt.y + height / 2),
            at(pt.x - away - halfW, pt.y + height / 2), at(pt.x, pt.y)];
    }

    function chipPlace(placer, options, { must, onBody }) {
        const box = options.find((o, i) => (i + 1) % 5 ? placer.free(o) : onBody && placer.freeOfLabels(o));
        if (box || !must) return box;
        const moved = placer.forced(options[0]);
        return moved ? { ...options[0], ...moved } : box;
    }

    /**
     * Name a body: below it, else above, right or left; then the name alone; then, for an organ in a crowd,
     * on the body itself. What is selected steps aside rather than go unnamed.
     * @param {any} v
     * @param {{ name: string, sub: string, pt: { x: number, y: number }, away: number, cls: string,
     *     must: boolean, onBody: boolean }} label
     * @returns {HTMLElement|null}
     */
    function nameBody(v, label) {
        const chip = document.createElement('span');
        v.labelLayer.append(chip);
        const options = label.sub ? chipSpots(v, chip, label, label.sub).concat(chipSpots(v, chip, label, '')) :
            chipSpots(v, chip, label, '');
        const box = chipPlace(v.placer, options, label);
        if (!box) {
            chip.remove();
            return null;
        }
        v.placer.take(box);
        dressChip(chip, label, box.sub);
        chip.style.transform = 'translate(' + (box.l + box.r) / 2 + 'px,' + box.b + 'px) translate(-50%,-100%)';
        return chip;
    }

    Object.assign(kit, { organShells, reserveOrganDiscs, paintOrgans, nameOutsidePeers });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
