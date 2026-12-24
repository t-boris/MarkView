// Code Organism view: the backbone and vessel inspector pages.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderBackboneInspector = renderBackboneInspector;
    V.renderVesselInspector = renderVesselInspector;

    /** @type {Record<string, string>} */
    const FLOW_KIND_BADGES = {
        call: 'CALL', http: 'HTTP', grpc: 'gRPC', bridge: 'BRIDGE',
        ipc: 'IPC', sql: 'SQL', event: 'EVENT', typeRef: 'TYPE', import: 'IMPORT'
    };

    // ------------------------------------------------------------------ Shared pieces

    /** Selects a module or file of the inspected model and moves the camera to it. */
    function selectWithCamera(kind, item) {
        V.selectAndInspect({ kind: kind, id: item.id, item: item }, { focusCamera: true });
    }

    /** A clickable module row: its name and a badge over a line of detail. */
    function moduleHotspotRow(mod, color, badge, detail) {
        const btn = V.mkButton('', function () {
            selectWithCamera('module', mod);
        }, 'organism-hotspot-row');
        btn.style.borderLeftColor = color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', mod.name));
        top.append(V.mkEl('span', 'organism-mini-badge', badge));
        btn.append(top, V.mkEl('div', 'organism-hit-sub', detail));
        return btn;
    }

    /** One end of a channel; inert when the model does not hold that end. */
    function endpointButton(kind, item, fallbackId, title) {
        return V.mkButton(item ? item.name : fallbackId, function () {
            if (item) selectWithCamera(kind, item);
        }, 'organism-endpoint-btn', title);
    }

    // ------------------------------------------------------------------ Backbone

    /**
     * Interactive Foundation Backbone (Spine) Inspector (DEC-018).
     * Explains what the structural backbone represents and lists every anchored Foundation module & dependent consumer.
     */
    function renderBackboneInspector() {
        if (!V.visibleModel || !V.visibleIdx) return;
        const dark = V.isDark();
        V.systemRows('Foundation · definitions and uses', V.participation().rows.filter(row => row.layer === 'foundation'));
        const pal = M.systemPalette('skeletal', dark);
        const anatomy = backboneAnatomy();

        appendBackboneHero(pal);
        appendBackboneActions();
        appendBackboneKpis(anatomy, pal, dark);
        appendAnchoredModules(anatomy, pal);
        appendBackboneConsumers(anatomy, dark);
    }

    /** The Foundation modules (largest first) and who outside the layer depends on them. */
    function backboneAnatomy() {
        const organsMap = (V.visibleModel.anatomy && V.visibleModel.anatomy.organs) || {};
        const mods = V.visibleModel.modules || [];
        const vessels = V.visibleModel.moduleVessels || [];

        const foundationMods = mods.filter(function (m) {
            return organsMap[m.id] && organsMap[m.id].system === 'skeletal';
        }).sort(function (a, b) {
            return (b.loc || 0) - (a.loc || 0);
        });
        const foundationIds = new Set(foundationMods.map(function (m) { return m.id; }));
        return Object.assign({ organsMap: organsMap, foundationMods: foundationMods }, incomingDependencies(vessels, foundationIds));
    }

    /**
     * @param {any[]} vessels
     * @param {Set<string>} foundationIds
     */
    function incomingDependencies(vessels, foundationIds) {
        /** @type {Map<string, number>} */
        const consumerHits = new Map();
        /** @type {Map<string, number>} */
        const foundationInCount = new Map();
        vessels.forEach(function (v) {
            if (foundationIds.has(v.targetModuleId) && !foundationIds.has(v.sourceModuleId)) {
                consumerHits.set(v.sourceModuleId, (consumerHits.get(v.sourceModuleId) || 0) + (v.distinctLineCount || 1));
                foundationInCount.set(v.targetModuleId, (foundationInCount.get(v.targetModuleId) || 0) + 1);
            }
        });
        return { consumerHits: consumerHits, foundationInCount: foundationInCount };
    }

    function appendBackboneHero(pal) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = pal.membrane;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', '❖ Structural Axis · Foundation Layer');
        pill.style.borderColor = pal.membrane;
        pill.style.color = pal.membrane;
        head.append(pill);
        hero.append(head);
        hero.append(V.mkEl('h4', '', 'Foundation Backbone'));
        hero.append(V.mkEl('p', 'organism-hero-summary',
            'The central structural axis anchoring your shared Foundation layer (core types, contracts, primitives, and shared utilities) that the rest of the application depends on. Connective ribs tether each Foundation module directly to this backbone.'));
        V.inspectorBody.append(hero);
    }

    function appendBackboneActions() {
        const isFoundLayer = V.soloLayerId() === 'foundation';
        const isIsoBackbone = Boolean(V.neighborFocus && V.neighborFocus.kind === 'backbone');
        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton(isFoundLayer ? '❖ Show All Layers' : '❖ Filter Foundation', function () {
            V.setAtlasLayer(isFoundLayer ? 'all' : 'foundation');
        }, 'arch-btn organism-primary-btn' + (isFoundLayer ? ' on' : '')));
        actions.append(V.mkButton(isIsoBackbone ? '◎ Show All' : '◎ Isolate Dependents', function () {
            V.setNeighborFocus(isIsoBackbone ? null : { kind: 'backbone', id: 'backbone:spine' });
        }, 'arch-btn' + (isIsoBackbone ? ' on' : '')));
        actions.append(V.mkButton(V.showBackbone ? 'Hide Backbone' : 'Show Backbone', function () {
            V.setShowBackbone(!V.showBackbone);
        }, 'arch-btn'));
        V.inspectorBody.append(actions);
    }

    function appendBackboneKpis(anatomy, pal, dark) {
        const foundationMods = anatomy.foundationMods;
        const sharedFiles = foundationMods.reduce(function (a, m) { return a + (m.fileCount || 0); }, 0);
        const sharedLoc = foundationMods.reduce(function (a, m) { return a + (m.loc || 0); }, 0);
        V.inspectorBody.append(V.kpiGrid([
            { label: 'Foundation', value: String(foundationMods.length), sub: 'anchored mods', color: pal.membrane },
            { label: 'Consumers', value: String(anatomy.consumerHits.size), sub: 'relying mods', color: dark ? '#38e8d8' : '#0c988b' },
            { label: 'Files', value: M.formatCompactNumber(sharedFiles), sub: 'shared core', color: dark ? '#8b7cff' : '#5a48d6' },
            { label: 'Lines', value: M.formatCompactNumber(sharedLoc), sub: 'LOC', color: dark ? '#f5a623' : '#c27a08' }
        ]));
    }

    function appendAnchoredModules(anatomy, pal) {
        const foundationMods = anatomy.foundationMods;
        if (!foundationMods.length) {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip',
                'No dedicated Foundation modules were detected yet — this axis acts as the central spatial frame of the 3D layout. You can hide it anytime with "Hide Backbone".'));
            return;
        }
        const sec = V.mkSection('Anchored Foundation Modules', foundationMods.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        foundationMods.forEach(function (mod) {
            const oa = anatomy.organsMap[mod.id];
            const depsCount = anatomy.foundationInCount.get(mod.id) || 0;
            list.append(moduleHotspotRow(mod, pal.membrane,
                depsCount + (depsCount === 1 ? ' dependent' : ' dependents'),
                (oa && oa.organRole ? oa.organRole + ' · ' : '') + M.formatCompactNumber(mod.loc) + ' LOC · ' + (mod.fileCount || 0) + ' files'));
        });
        sec.body.append(list);
        V.inspectorBody.append(sec.details);
    }

    function appendBackboneConsumers(anatomy, dark) {
        const consumerHits = anatomy.consumerHits;
        if (!consumerHits.size) return;
        const topConsumers = Array.from(consumerHits.entries()).sort(function (a, b) { return b[1] - a[1]; }).slice(0, 12);
        const sec = V.mkSection('Modules Depending on Backbone', consumerHits.size, true);
        const list = V.mkEl('div', 'organism-card-list');
        topConsumers.forEach(function (pair) {
            const mod = V.visibleIdx.modulesById.get(pair[0]);
            if (!mod) return;
            const oa = anatomy.organsMap[mod.id];
            const mPal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
            list.append(moduleHotspotRow(mod, mPal.membrane, pair[1] + ' refs',
                mPal.label + (oa && oa.organRole ? ' · ' + oa.organRole : '')));
        });
        sec.body.append(list);
        V.inspectorBody.append(sec.details);
    }

    // ------------------------------------------------------------------ Vessel

    /**
     * Rich Communication Channel / Static Import Inspector with live flowing elements list & 3D streaming status (DEC-018).
     * @param {any} vessel
     * @param {'vessel'|'fileDependency'} kind
     * @param {string|null} snapId
     */
    function renderVesselInspector(vessel, kind, snapId) {
        if (!vessel || !V.visibleIdx) return;
        const dark = V.isDark();
        const channel = describeChannel(vessel, kind, dark);

        appendChannelPills(vessel, channel);
        V.whyHere(M.edgeFacts(vessel, V.visibleIdx, channel.chInfo?.elements));

        if (kind === 'vessel' && channel.chInfo) {
            appendChannelDetails(vessel, channel, dark, snapId);
        } else {
            appendImportEndpoints(vessel);
        }

        V.appendChannelSecurityAndInterfaces(vessel, kind, snapId);
        appendRawEvidence(vessel, kind, snapId);
    }

    /** The resolved channel of a module vessel; a file dependency has none. */
    function describeChannel(vessel, kind, dark) {
        const ch = kind === 'vessel' ? M.resolveVesselChannel(vessel, V.visibleModel) : null;
        const chInfo = kind === 'vessel' ? M.classifyChannelInfo(vessel, ch, dark) : null;
        const ps = chInfo ? chInfo.style : null;
        return { ch: ch, chInfo: chInfo, ps: ps };
    }

    function appendChannelPills(vessel, channel) {
        const { ch, chInfo, ps } = channel;
        const pills = V.mkEl('div', 'organism-pill-row');
        if (chInfo && ps) {
            appendTrafficPills(pills, chInfo, ps);
        } else {
            const isInf = vessel.confidence === 'inferred';
            pills.append(V.mkEl('span', 'organism-kind-pill ' + (isInf ? 'is-inferred' : 'is-confirmed'),
                isInf ? 'Inferred ref' : 'Confirmed import'));
        }
        if (ch && ch.isBidirectional) {
            pills.append(V.mkEl('span', 'organism-kind-pill', '⇄ Bidirectional'));
        }
        V.inspectorBody.append(pills);
    }

    function appendTrafficPills(pills, chInfo, ps) {
        const pBadge = V.mkEl('span', 'organism-kind-pill' + (chInfo.isStaticImport ? ' is-inferred' : ''),
            ps.symbol + ' ' + chInfo.badgeLabel);
        pBadge.style.borderColor = ps.color;
        pBadge.style.color = ps.color;
        pills.append(pBadge);

        const typePill = V.mkEl('span', 'organism-kind-pill' + (chInfo.isStaticImport ? ' is-static-pill' : ' is-runtime-pill'),
            trafficTypeLabel(chInfo));
        pills.append(typePill);
    }

    function trafficTypeLabel(chInfo) {
        if (chInfo.isStaticImport) return 'Compile-Time Only';
        return chInfo.channelKind === 'runtimeCall' ? '⚡ Runtime Call' : '⚡ Runtime Channel';
    }

    /** The page of a module channel: status, both ends, actions, flowing elements and facts. */
    function appendChannelDetails(vessel, channel, dark, snapId) {
        const src = V.visibleIdx.modulesById.get(vessel.sourceModuleId);
        const dst = V.visibleIdx.modulesById.get(vessel.targetModuleId);

        appendChannelBanner(channel.chInfo, channel.ps);
        appendModuleEndpoints(vessel, channel, { src: src, dst: dst });
        appendChannelKpis(vessel, channel, dark);
        appendChannelActions(vessel, channel.chInfo, src);
        appendFlowElements(channel, snapId);
        appendChannelFacts(channel.ch, dark);
    }

    // Live Channel Status Banner: Runtime Streaming vs Static Compile-Time Import
    function appendChannelBanner(chInfo, ps) {
        const banner = V.mkEl('div', 'organism-channel-banner ' + (chInfo.isStaticImport ? 'is-static' : 'is-runtime'));
        if (ps) banner.style.borderLeftColor = ps.color;
        if (chInfo.isStaticImport) {
            banner.append(V.mkEl('div', 'organism-channel-banner-title', '╌ Static Import (Compile-Time Dependency)'));
            banner.append(V.mkEl('div', 'organism-hit-sub', 'Compile-time module or type import — no live runtime calls or network traffic detected on this edge.'));
        } else {
            const rtCount = chInfo.elements.filter(function (e) { return e.kind !== 'import' && e.kind !== 'typeRef'; }).length || chInfo.elements.length || 1;
            banner.append(V.mkEl('div', 'organism-channel-banner-title', '● Live Traffic Active · ' + rtCount + (rtCount === 1 ? ' element flying in 3D' : ' elements flying in 3D')));
            banner.append(V.mkEl('div', 'organism-hit-sub', chInfo.kindLabel + ' — animated packets with element labels are streaming along this conduit in the 3D scene.'));
        }
        V.inspectorBody.append(banner);
    }

    // Visual clickable endpoint bridge card
    function appendModuleEndpoints(vessel, channel, ends) {
        const { ch, ps } = channel;
        const flowBox = V.mkEl('div', 'organism-endpoint-flow');
        if (ps) flowBox.style.borderColor = ps.color;
        const srcBtn = endpointButton('module', ends.src, vessel.sourceModuleId, 'Inspect source module');
        const midArrow = V.mkEl('span', 'organism-endpoint-arrow', (ch && ch.isBidirectional) ? '⇄' : '→');
        if (ps) midArrow.style.color = ps.color;
        const dstBtn = endpointButton('module', ends.dst, vessel.targetModuleId, 'Inspect target module');
        flowBox.append(srcBtn, midArrow, dstBtn);
        V.inspectorBody.append(flowBox);
    }

    function appendChannelKpis(vessel, channel, dark) {
        const { chInfo, ps } = channel;
        const lineCount = vessel.distinctLineCount || (vessel.evidence || []).length;
        V.inspectorBody.append(V.kpiGrid([
            { label: 'Channel', value: chInfo.badgeLabel, sub: ps ? ps.anatomyName : '', color: ps ? ps.color : undefined },
            { label: chInfo.isStaticImport ? 'Imports' : 'Elements', value: String(chInfo.elements.length || lineCount), sub: lineCount + ' lines', color: dark ? '#38e8d8' : '#0c988b' }
        ]));
    }

    function appendChannelActions(vessel, chInfo, src) {
        const isIsoVessel = Boolean(V.neighborFocus && V.neighborFocus.kind === 'vessel' && V.neighborFocus.id === vessel.id);
        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('⌖ Center Channel', function () {
            if (V.sceneApi && V.sceneApi.focusVessel) V.sceneApi.focusVessel(vessel.id);
        }, 'arch-btn'));
        actions.append(V.mkButton(isIsoVessel ? '◎ Show All' : '◎ Isolate Channel', function () {
            V.setNeighborFocus(isIsoVessel ? null : { kind: 'vessel', id: vessel.id });
        }, 'arch-btn' + (isIsoVessel ? ' on' : '')));
        if (!chInfo.isStaticImport && src) {
            actions.append(V.mkButton('⚡ Trace Downstream', function () {
                V.stimulateTarget(src.id);
            }, 'arch-btn organism-primary-btn'));
        }
        V.inspectorBody.append(actions);
    }

    // Dedicated Section: Concrete Elements Flowing Across This Channel (DEC-018)
    function appendFlowElements(channel, snapId) {
        const { chInfo, ps } = channel;
        if (!chInfo.elements.length) return;
        const elemTitle = chInfo.isStaticImport ? 'Imported Symbols & Modules' : 'Elements Flowing Across Channel';
        const elemSec = V.mkSection(elemTitle, chInfo.elements.length, true);
        const elemList = V.mkEl('div', 'organism-card-list');
        chInfo.elements.forEach(function (el) {
            elemList.append(flowElementCard(el, ps, snapId));
        });
        elemSec.body.append(elemList);
        V.inspectorBody.append(elemSec.details);
    }

    function flowElementCard(el, ps, snapId) {
        const card = V.mkEl('div', 'organism-flow-elem-card');
        if (ps) card.style.borderLeftColor = ps.color;
        const top = V.mkEl('div', 'organism-hit-top');
        const nameBtn = V.mkButton(el.name, function () {
            V.openSource(el.sourceFilePath, el.line || 1, undefined, snapId);
        }, 'arch-link organism-flow-elem-name', 'Open exact call/reference line in editor');
        const kTag = V.mkEl('span', 'organism-mini-badge is-elem-' + (el.kind || 'call'), FLOW_KIND_BADGES[el.kind] || String(el.kind || 'REF').toUpperCase());
        top.append(nameBtn, kTag);
        card.append(top, V.mkEl('div', 'organism-hit-sub', flowRoute(el)));
        if (el.snippet && el.snippet !== el.name) {
            card.append(V.mkEl('code', 'organism-snippet', el.snippet));
        }
        return card;
    }

    /** "source.swift:12 → target.swift" from the element's two file paths. */
    function flowRoute(el) {
        const srcBase = (el.sourceFilePath || '').split('/').pop() || el.sourceFilePath;
        const dstBase = (el.targetFilePath || '').split('/').pop() || el.targetFilePath;
        return srcBase + ':' + (el.line || 1) + (dstBase ? (' → ' + dstBase) : '');
    }

    function appendChannelFacts(ch, dark) {
        if (!ch) return;
        if (ch.physiologicalSystem) {
            V.inspectorBody.append(V.factRow('Layer', M.systemPalette(ch.physiologicalSystem, dark).label));
        }
        if (ch.payloadLabel) V.inspectorBody.append(V.factRow('Summary', ch.payloadLabel));
        if (ch.detectedProtocols && ch.detectedProtocols.length > 1) {
            V.inspectorBody.append(V.factRow('All protocols', ch.detectedProtocols.map(function (p) {
                return M.protocolStyle(p, dark).label;
            }).join(', ')));
        }
    }

    /** The two files of a static import. */
    function appendImportEndpoints(vessel) {
        const srcF = V.visibleIdx.filesById.get(vessel.sourceFileId);
        const dstF = V.visibleIdx.filesById.get(vessel.targetFileId);
        const flowBox = V.mkEl('div', 'organism-endpoint-flow');
        flowBox.append(
            endpointButton('file', srcF, vessel.sourceFileId),
            V.mkEl('span', 'organism-endpoint-arrow', '→'),
            endpointButton('file', dstF, vessel.targetFileId)
        );
        V.inspectorBody.append(flowBox);
    }

    function appendRawEvidence(vessel, kind, snapId) {
        const evidence = vessel.evidence || [];
        const sec = V.mkSection('Raw Evidence Lines', evidence.length, kind !== 'vessel');
        if (!evidence.length) {
            sec.body.append(V.mkEl('p', 'arch-muted', 'No source lines attached.'));
        } else {
            evidence.forEach(function (ev) {
                sec.body.append(evidenceCard(ev, snapId));
            });
        }
        V.inspectorBody.append(sec.details);
    }

    function evidenceCard(ev, snapId) {
        const card = V.mkEl('div', 'organism-evidence-card');
        const locBtn = V.mkButton((ev.sourceFilePath || '') + ':' + (ev.line || 1) + ' → ' + (ev.targetFilePath || ''), function () {
            V.openSource(ev.sourceFilePath, ev.line || 1, undefined, snapId);
        }, 'arch-link organism-evidence-link');
        card.append(locBtn);
        if (ev.snippet) {
            card.append(V.mkEl('code', 'organism-snippet', ev.snippet));
        }
        return card;
    }
})(window['MVOrganismView'], window['MVOrganism']);
