// Code Organism view: the connections and live flows of a module page.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.appendModuleConnections = appendModuleConnections;
    V.appendModuleFlows = appendModuleFlows;

    /**
     * Grouped incoming or outgoing connection cards with jump and evidence buttons.
     * @param {any} page
     * @param {string} title
     * @param {any[]} entries
     * @param {'in'|'out'} dir
     */
    function appendModuleConnections(page, title, entries, dir) {
        if (!entries.length) return;
        const ordered = runtimeChannelsFirst(entries, page.dark);
        const section = V.mkSection(title, ordered.length, true);
        const maxLines = Math.max(1, ordered.reduce(function (a, e) { return Math.max(a, e.lines || 1); }, 1));
        const organs = (page.anatomy && page.anatomy.organs) || {};
        const list = V.mkEl('div', 'organism-card-list');
        const context = { page, dir, maxLines, organs };
        ordered.forEach(function (entry) {
            list.append(connectionCard(entry, context));
        });
        section.body.append(list);
        V.inspectorBody.append(section.details);
    }

    /** Real runtime channels sort before compile-time static imports, then by line count. */
    function runtimeChannelsFirst(entries, dark) {
        return entries.slice().sort(function (a, b) {
            const ia = M.classifyChannelInfo(a.vessel, a.channel, dark);
            const ib = M.classifyChannelInfo(b.vessel, b.channel, dark);
            if (ia.isRuntime !== ib.isRuntime) return ia.isRuntime ? -1 : 1;
            return (b.lines || 0) - (a.lines || 0);
        });
    }

    function connectionCard(entry, context) {
        const chInfo = M.classifyChannelInfo(entry.vessel, entry.channel, context.page.dark);
        const ps = chInfo.style;
        const card = V.mkEl('div', 'organism-conn-card' + (chInfo.isStaticImport ? ' is-static-import' : ''));
        card.style.borderLeftColor = ps.color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(peerButton(entry, context), evidenceButton(entry, chInfo));
        const metaRow = connectionMeta(entry.channel, chInfo);

        const bar = V.mkEl('div', 'organism-meter-track organism-meter-thin');
        const fill = V.mkEl('div', 'organism-meter-fill');
        fill.style.width = Math.max(8, Math.round(((entry.lines || 1) / context.maxLines) * 100)) + '%';
        fill.style.background = ps.color;
        bar.append(fill);

        card.append(top, metaRow, bar);
        return card;
    }

    function peerButton(entry, context) {
        const { page, dir, organs } = context;
        const v = entry.vessel;
        const ch = entry.channel;
        const otherId = v.sourceModuleId === page.mod.id ? v.targetModuleId : v.sourceModuleId;
        const other = V.visibleIdx.modulesById.get(otherId);
        const otherOa = organs[otherId];
        const otherPal = otherOa ? M.systemPalette(otherOa.system, page.dark) : null;
        const name = other ? other.name : otherId;
        const button = V.mkButton('', function () {
            if (other) V.selectAndInspect({ kind: 'module', id: other.id, item: other }, { focusCamera: true });
        }, 'organism-conn-peer', 'Inspect and focus ' + name);
        if (otherPal) {
            const dot = V.mkEl('i', 'organism-swatch');
            dot.style.background = otherPal.membrane;
            button.append(dot);
        }
        const oneWay = dir === 'out' ? '→ ' : '← ';
        const arrow = (ch && ch.isBidirectional) ? '⇄ ' : oneWay;
        button.append(document.createTextNode(arrow + name));
        return button;
    }

    function evidenceButton(entry, chInfo) {
        const v = entry.vessel;
        return V.mkButton(chInfo.isStaticImport ? (entry.lines + ' refs ↗') : ('⚡ ' + entry.lines + 'L ↗'), function () {
            V.selectAndInspect({ kind: 'vessel', id: v.id, item: v }, { focusCamera: true });
        }, 'arch-btn organism-btn-xs', chInfo.isStaticImport ? 'Inspect static import details' : 'Inspect channel and stream flowing elements in 3D');
    }

    function connectionMeta(channel, chInfo) {
        const ps = chInfo.style;
        const row = V.mkEl('div', 'organism-conn-meta');
        const tag = V.mkEl('span', 'organism-mini-badge' + (chInfo.isStaticImport ? ' is-static-tag' : ''), ps.symbol + ' ' + chInfo.badgeLabel);
        tag.style.borderColor = ps.color;
        tag.style.color = ps.color;
        row.append(tag);
        const first = chInfo.elements[0];
        if (first && first.name) {
            const more = chInfo.elements.length > 1 ? ' (+' + (chInfo.elements.length - 1) + ')' : '';
            row.append(V.mkEl('span', 'organism-hit-sub', first.name + more));
        } else if (channel && channel.payloadLabel) {
            row.append(V.mkEl('span', 'organism-hit-sub', channel.payloadLabel));
        }
        return row;
    }

    /** Live flows passing through this module. @param {any} page */
    function appendModuleFlows(page) {
        const { metrics } = page;
        if (!metrics.flows.length) return;
        const section = V.mkSection('Live Flows Through Module', metrics.flows.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        metrics.flows.forEach(function (flow) {
            list.append(flowCard(flow));
        });
        section.body.append(list);
        V.inspectorBody.append(section.details);
    }

    function flowCard(flow) {
        const isCurrent = V.activeFlowId === flow.id;
        const button = V.mkButton('', function () {
            V.activeFlowId = isCurrent ? 'all' : flow.id;
            V.stimulatedTargetId = null;
            V.clearStimBtn.hidden = true;
            V.flowSelect.value = V.activeFlowId;
            if (V.sceneApi) V.sceneApi.setVitalFlow(V.activeFlowId, null, V.vitalFlowPlaying);
            V.renderInspector();
        }, 'organism-flow-card' + (isCurrent ? ' is-active' : ''));
        button.append(V.mkEl('div', 'organism-hit-title', (isCurrent ? '● ' : '▸ ') + (flow.title || flow.entryPointName || flow.id)));
        const hopNames = (flow.involvedModuleIds || []).map(function (id) {
            const m = V.visibleIdx.modulesById.get(id);
            return m ? m.name : id;
        });
        if (hopNames.length) {
            button.append(V.mkEl('div', 'organism-hit-sub', hopNames.join(' → ')));
        }
        return button;
    }
})(window['MVOrganismView'], window['MVOrganism']);
