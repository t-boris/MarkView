// Code Organism view: the legend under the toolbar.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.renderLegend = renderLegend;

    /** The entries of a trace comparison, as class, symbol and text. */
    const COMPARISON_ITEMS = [
        ['is-run-a', '●━', 'Run A (sphere / solid)'],
        ['is-run-b', '◆╌', 'Run B (diamond / dashed)'],
        ['is-shared', '◉', 'Shared step'],
        ['is-divergence', '✦', 'Divergence'],
        ['is-wait', '◌', 'Wait stasis'],
        ['is-error', '✸', 'Error spore']
    ];
    /** The entries of a single trace. */
    const RECORDING_ITEMS = [
        ['is-pulse', '●', 'Active pulse'],
        ['is-retry', '◎', 'Retry ripple'],
        ['is-wait', '◌', 'Wait stasis'],
        ['is-error', '✸', 'Error spore'],
        ['is-confirmed', '━', 'Confirmed vessel'],
        ['is-inferred', '╌', 'Inferred capillary']
    ];
    /** The entries of a revision comparison, as symbol, text and diff status. */
    const DIFF_ITEMS = [
        ['+', 'Added', 'added'],
        ['~', 'Modified', 'modified'],
        ['−', 'Removed', 'removed'],
        ['○', 'Unchanged (dimmed)', 'unchanged']
    ];
    const PROTOCOLS = ['inProcess', 'messageBus', 'bridge', 'httpRpc', 'grpc', 'ipcQueue', 'storage', 'staticImport'];

    /**
     * @param {string} cls
     * @param {string} sym
     * @param {string} text
     * @param {string=} color
     */
    function addItem(cls, sym, text, color) {
        const item = V.mkEl('span', 'organism-legend-item');
        const icon = V.mkEl('span', 'organism-legend-sym' + (cls ? ' ' + cls : ''), sym);
        if (color) icon.style.color = color;
        item.append(icon, document.createTextNode(text));
        V.legendBar.append(item);
    }

    /**
     * Render compact biological legend adapting cleanly to Living Anatomy vs Single Trace vs Trace Comparison.
     * @param {boolean} isComparison
     * @param {boolean} hasRecording
     */
    function renderLegend(isComparison, hasRecording) {
        V.legendBar.textContent = '';
        renderOwnLegend(isComparison, hasRecording);
        renderDevelopmentLegend();
    }

    /**
     * @param {boolean} isComparison
     * @param {boolean} hasRecording
     */
    function renderOwnLegend(isComparison, hasRecording) {
        const dark = V.isDark();

        if (V.overlays.size && V.selection?.kind !== 'messageRoute' && V.visibleModel) {
            renderOverlayLegend();
            return;
        }
        const stLegend = V.currentState();
        if (stLegend && stLegend.revisionDiff) {
            renderDiffLegend(dark);
            return;
        }
        if (isComparison || hasRecording) {
            const items = isComparison ? COMPARISON_ITEMS : RECORDING_ITEMS;
            items.forEach(([cls, sym, text]) => addItem(cls, sym, text));
            return;
        }
        renderAnatomyLegend(dark);
    }

    function renderOverlayLegend() {
        for (const view of V.participation().views) {
            const active = view.layers.filter(layer => V.overlays.has(layer));
            if (!active.length) continue;
            const btn = V.mkButton(active.map(layer => V.layerNames[layer]).join(' · '),
                () => V.inspectMember(null, 'systemView', view), 'arch-btn organism-btn-xs');
            btn.dataset.mapSystem = view.id;
            V.legendBar.append(btn);
        }
        addItem('', '···', 'Static support');
        addItem('', '→', 'Possible route');
    }

    function renderDiffLegend(dark) {
        DIFF_ITEMS.forEach(([sym, text, status]) => {
            const meta = M.DIFF_STATUS_META[status];
            addItem('', sym, text, dark ? meta.colorDark : meta.colorLight);
        });
    }

    /** The Development view's own entries: what its badge and its dimming mean and, beside a colouring of the
     *  Organism's own, which baseline each of the two refers to. */
    function renderDevelopmentLegend() {
        const marks = A.development.organismMarks(V.payload && V.payload.organismState);
        if (!marks) return;
        const at = A.development.time(marks.startedAt);
        V.legendBar.append(V.mkEl('span', 'organism-legend-sep', '|'));
        if (marks.reduced) {
            addItem('', '', 'Two baselines: the colours belong to what the Organism compares;');
            addItem('', 'WIP', 'and the dimming belong to the Development session baseline of ' + at);
        } else {
            addItem('', 'WIP', 'Differs from the Development session baseline of ' + at + '; the rest is dimmed');
        }
        addItem('', '', 'pulsing = a file changed in the last 60 s');
        addItem('', '', 'Changes in other git worktrees are not shown');
    }

    /**
     * Living Biological Anatomy Legend: 6 physiological systems + 6 transport protocols + boundary.
     * A system of the legend is a button: it picks that system alone (the toolbar filter set to it), so its
     * modules show through the organ shells; pressing it again, or Escape, shows every system.
     */
    function renderAnatomyLegend(dark) {
        const picked = V.soloLayerId();
        const shares = M.organComposition({ moduleIds: (V.visibleModel?.modules || []).map(m => m.id) }, V.visibleModel?.anatomy).systems;
        Object.keys(M.SYSTEM_PALETTE).forEach(function (sysId) {
            V.legendBar.append(systemButton(sysId, shares.find(part => part.system === sysId), picked, dark));
        });
        V.legendBar.append(V.mkEl('span', 'organism-legend-sep', '|'));
        PROTOCOLS.forEach(function (protoId) {
            const ps = M.protocolStyle(protoId, dark);
            addItem('', ps.symbol, ps.label, ps.color);
        });
        V.legendBar.append(V.mkEl('span', 'organism-legend-sep', '|'));
        addItem('is-port', '↘/↗', 'External I/O');
    }

    /**
     * @param {string} sysId
     * @param {any} share the modules of this system in the project, when there are any
     * @param {string|null} picked the layer shown alone
     * @param {boolean} dark
     */
    function systemButton(sysId, share, picked, dark) {
        const pal = M.systemPalette(sysId, dark);
        const layer = M.normalizeLayerId(sysId);
        const item = V.mkButton('', function () { V.soloAtlasLayer(layer, { toggleBackToAll: true }); },
            'organism-legend-item organism-legend-system');
        const icon = V.mkEl('span', 'organism-legend-sym', pal.icon);
        icon.style.color = pal.membrane;
        item.append(icon, document.createTextNode(pal.label), V.mkEl('span', 'organism-legend-count', String(share ? share.count : 0)));
        item.dataset.legendSystem = sysId;
        // A system with no module in this project stays in the legend, quiet, and is not a filter.
        item.disabled = !share;
        item.setAttribute('aria-pressed', String(picked === layer));
        item.title = picked === layer ? 'Show every system' : 'Show only ' + pal.label;
        return item;
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
