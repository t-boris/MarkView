// Code Organism view: the metrics of a module page.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.appendKpiGrid = appendKpiGrid;
    V.appendProfileCard = appendProfileCard;

    /** Four-tile KPI metrics grid. @param {any} page */
    function appendKpiGrid(page) {
        const { mod, dark, metrics, sysPal } = page;
        V.inspectorBody.append(V.kpiGrid([
            { label: 'Files', value: String(metrics.fileCount), sub: metrics.languageMix.length + ' lang', color: sysPal.membrane },
            { label: 'Functions', value: M.formatCompactNumber(metrics.functionCount), sub: metrics.entryPoints.length + ' entries', color: dark ? '#38d9ff' : '#0c8ab8' },
            { label: 'Lines', value: M.formatCompactNumber(mod.loc || 0), sub: metrics.locSharePct + '% app', color: dark ? '#f5a623' : '#c27a08' },
            { label: 'Coupling', value: metrics.inDegree + ' / ' + metrics.outDegree, sub: 'in · out', color: dark ? '#ff4d7d' : '#d12655' }
        ]));
    }

    /** Visual profile card: complexity, traffic split, language mix and protocols. @param {any} page */
    function appendProfileCard(page) {
        const { oa, sysPal } = page;
        const card = V.mkEl('div', 'organism-metrics-card');
        if (oa && typeof oa.complexityWeight === 'number') {
            card.append(V.meterRow('Module Complexity', oa.complexityWeight * 100, sysPal.membrane));
        }
        appendTrafficBalance(card, page.metrics);
        appendLanguageMix(card, page.metrics, page.dark);
        appendDominantProtocols(card, oa, page.dark);
        V.inspectorBody.append(card);
    }

    /** Traffic direction balance bar (incoming against outgoing). */
    function appendTrafficBalance(card, metrics) {
        if (!(metrics.inLines > 0 || metrics.outLines > 0)) return;
        const wrap = V.mkEl('div', 'organism-balance');
        const head = V.mkEl('div', 'organism-meter-head');
        head.append(
            V.mkEl('span', '', '← ' + metrics.inDegree + ' incoming (' + metrics.inLines + 'L)'),
            V.mkEl('span', '', metrics.outDegree + ' outgoing (' + metrics.outLines + 'L) →')
        );
        const track = V.mkEl('div', 'organism-split-bar');
        const segIn = V.mkEl('div', 'organism-split-in');
        segIn.style.width = metrics.inSharePct + '%';
        const segOut = V.mkEl('div', 'organism-split-out');
        segOut.style.width = (100 - metrics.inSharePct) + '%';
        track.append(segIn, segOut);
        wrap.append(head, track);
        card.append(wrap);
    }

    function appendLanguageMix(card, metrics, dark) {
        if (!metrics.languageMix.length) return;
        const wrap = V.mkEl('div', 'organism-balance');
        const bar = V.mkEl('div', 'organism-comp-bar');
        const tags = V.mkEl('div', 'organism-comp-labels');
        metrics.languageMix.forEach(function (lm) {
            const lp = M.languagePalette(lm.language, dark);
            const seg = V.mkEl('div', 'organism-comp-seg');
            seg.style.width = Math.max(4, lm.percent) + '%';
            seg.style.background = lp.membrane;
            bar.append(seg);
            const tag = V.mkEl('span', 'organism-comp-tag');
            const dot = V.mkEl('i', 'organism-swatch');
            dot.style.background = lp.membrane;
            tag.append(dot, document.createTextNode(lp.label + ' ' + lm.percent + '%'));
            tags.append(tag);
        });
        wrap.append(bar, tags);
        card.append(wrap);
    }

    function appendDominantProtocols(card, oa, dark) {
        if (!(oa && oa.dominantProtocols && oa.dominantProtocols.length)) return;
        const row = V.mkEl('div', 'organism-pill-row');
        oa.dominantProtocols.forEach(function (proto) {
            const ps = M.protocolStyle(proto, dark);
            const badge = V.mkEl('span', 'organism-mini-badge', ps.symbol + ' ' + ps.label);
            badge.style.borderColor = ps.color;
            badge.style.color = ps.color;
            row.append(badge);
        });
        card.append(row);
    }
})(window['MVOrganismView'], window['MVOrganism']);
