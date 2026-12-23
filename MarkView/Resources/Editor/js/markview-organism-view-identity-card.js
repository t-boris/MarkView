// Code Organism view: the floating anatomical identity card.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderIdentityCard = renderIdentityCard;


    function renderIdentityCard() {
        if (!V.visibleModel) {
            V.identityCard.hidden = true;
            return;
        }
        V.identityCard.hidden = false;
        const dark = V.isDark();
        const anatomy = V.visibleModel.anatomy || {};
        const profile = anatomy.profile || null;

        if (profile) renderProfileHeading(profile);
        else renderLegacyHeading();
        renderCompositionBar(profileList(profile, 'systemBreakdown'), dark);
        renderBoundaryRows(anatomy.externalExchanges || [], dark);
        renderProtocolBadges(profileList(profile, 'protocolBreakdown'), dark);
        renderExcludedNote(profile);
        V.updateVitalTicker(V.lastVitalStep);
    }

    function profileList(profile, key) {
        return (profile && profile[key]) || [];
    }

    function renderProfileHeading(profile) {
        V.idArchetype.textContent = profile.archetypeLabel || profile.archetype || 'Living Application';
        const score = typeof profile.complexityScore === 'number' ? Math.round(profile.complexityScore) : null;
        V.idComplexity.textContent = complexityText(score, profile.complexityBand || '');
        V.idComplexity.hidden = !V.idComplexity.textContent;
        V.idComplexity.className = 'organism-complexity-badge ' + complexityClass(score);
        V.idSummary.textContent = profile.summary || '';
        V.idSummary.hidden = !V.idSummary.textContent;
    }

    function complexityText(score, band) {
        if (score === null) return band;
        return score + '/100' + (band ? ' · ' + band : '');
    }

    function complexityClass(score) {
        if (score !== null && score >= 70) return 'is-high';
        return score !== null && score >= 40 ? 'is-mid' : 'is-low';
    }

    function renderLegacyHeading() {
        V.idArchetype.textContent = 'Code Organism';
        V.idComplexity.textContent = (V.visibleModel.modules || []).length + ' modules · ' + (V.visibleModel.files || []).length + ' files';
        V.idComplexity.hidden = false;
        V.idComplexity.className = 'organism-complexity-badge is-mid';
        V.idSummary.textContent = 'Legacy snapshot loaded — refresh in Live Local Code mode for full anatomical profiling.';
        V.idSummary.hidden = false;
    }

    /** Stacked System Composition Bar. */
    function renderCompositionBar(breakdown, dark) {
        V.idCompBar.textContent = '';
        V.idCompLabels.textContent = '';
        V.idCompBar.hidden = !breakdown.length;
        V.idCompLabels.hidden = !breakdown.length;
        breakdown.forEach(function (item) {
            const pct = Math.max(0, Number(item.percent) || 0);
            if (pct <= 0) return;
            const pal = M.systemPalette(item.system, dark);
            V.idCompBar.append(compositionSegment(item, pal, pct));
            V.idCompLabels.append(compositionTag(pal, pct));
        });
    }

    function compositionSegment(item, pal, pct) {
        const seg = /** @type {HTMLButtonElement} */ (document.createElement('button'));
        seg.type = 'button';
        seg.className = 'organism-comp-seg';
        seg.style.width = Math.max(4, pct) + '%';
        seg.style.background = pal.membrane;
        seg.title = pal.label + ' (' + pal.organLabel + '): ' + Math.round(pct) + '% · ' + (item.organCount || 0) + ' modules';
        seg.addEventListener('click', function () {
            const mapLayer = pal.layerId || item.system;
            V.soloAtlasLayer(mapLayer, { toggleBackToAll: true });
        });
        return seg;
    }

    function compositionTag(pal, pct) {
        const tag = V.mkEl('span', 'organism-comp-tag');
        tag.append(swatch(pal.membrane), document.createTextNode(pal.label + ' ' + Math.round(pct) + '%'));
        return tag;
    }

    function swatch(color) {
        const dot = V.mkEl('i', 'organism-swatch');
        dot.style.background = color;
        return dot;
    }

    /** External Environment Boundaries: ↘ In / ↗ Out chips (with data formats!) */
    function renderBoundaryRows(exchanges, dark) {
        V.idBoundaries.textContent = '';
        const inbound = exchanges.filter(function (ex) { return ex.direction === 'inbound' || ex.direction === 'bidirectional'; });
        const outbound = exchanges.filter(function (ex) { return ex.direction === 'outbound' || ex.direction === 'bidirectional'; });
        V.idBoundaries.hidden = !inbound.length && !outbound.length;
        appendBoundaryRow(inbound, { dirClass: 'is-in', label: '↘ In', hint: 'Inspect & stimulate inbound stimulus: ' }, dark);
        appendBoundaryRow(outbound, { dirClass: 'is-out', label: '↗ Out', hint: 'Inspect outbound emission: ' }, dark);
    }

    function appendBoundaryRow(exchanges, direction, dark) {
        if (!exchanges.length) return;
        const row = V.mkEl('div', 'organism-boundary-row');
        row.append(V.mkEl('span', 'organism-boundary-dir ' + direction.dirClass, direction.label));
        const chips = V.mkEl('div', 'organism-boundary-chips');
        exchanges.slice(0, 4).forEach(function (ex) {
            chips.append(boundaryChip(ex, direction.hint, dark));
        });
        row.append(chips);
        V.idBoundaries.append(row);
    }

    function boundaryChip(ex, hint, dark) {
        const ps = M.protocolStyle(ex.transport, dark);
        const chip = V.mkButton(ex.peerName + (ex.dataFormat ? ' (' + ex.dataFormat + ')' : ''), function () {
            inspectExchangeFromCard(ex);
        }, 'organism-boundary-chip', hint + (ex.summary || ex.peerName));
        chip.style.borderColor = ps.color;
        return chip;
    }

    function inspectExchangeFromCard(ex) {
        V.selection = { kind: 'externalExchange', id: ex.id, item: ex };
        if (V.inspectorCollapsed) V.setInspectorCollapsed(false);
        V.inspectorMode = 'inspect';
        if (V.sceneApi) {
            V.sceneApi.setSelection(V.selection);
            V.sceneApi.focusExternalExchange(ex.id);
        }
        V.stimulateTarget(ex.id);
        V.syncInspectorHeader();
        V.renderInspector();
    }

    function renderProtocolBadges(protos, dark) {
        V.idProtocols.textContent = '';
        V.idProtocols.hidden = !protos.length;
        protos.forEach(function (pb) {
            const ps = M.protocolStyle(pb.transport, dark);
            const chip = V.mkEl('span', 'organism-proto-badge');
            chip.append(swatch(ps.color), document.createTextNode(ps.label + (pb.vesselCount ? ' · ' + pb.vesselCount : '')));
            V.idProtocols.append(chip);
        });
    }

    /** Excluded tests/docs note. */
    function renderExcludedNote(profile) {
        const exCount = profile ? (Number(profile.excludedFilesCount) || 0) : 0;
        if (exCount <= 0 || V.includeTestsAndDocs) {
            V.idExcluded.hidden = true;
            return;
        }
        V.idExcluded.hidden = false;
        V.idExcluded.textContent = '';
        const noteText = profile.excludedSummary || ('Excluded ' + exCount + ' test / doc files (production code view)');
        V.idExcluded.append(V.mkEl('span', '', noteText));
        V.idExcluded.append(V.mkButton('Show', function () {
            V.testsDocsBtn.click();
        }, 'arch-link organism-excl-btn', 'Include test and documentation files'));
    }
})(window['MVOrganismView'], window['MVOrganism']);
