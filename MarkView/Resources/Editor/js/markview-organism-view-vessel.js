// Code Organism view: the backbone and vessel inspector pages.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderBackboneInspector = renderBackboneInspector;
    V.renderVesselInspector = renderVesselInspector;

    /**
     * Interactive Foundation Backbone (Spine) Inspector (DEC-018).
     * Explains what the structural backbone represents and lists every anchored Foundation module & dependent consumer.
     */
    function renderBackboneInspector() {
        if (!V.visibleModel || !V.visibleIdx) return;
        const dark = V.isDark();
        V.systemRows('Foundation · definitions and uses', V.participation().rows.filter(row => row.layer === 'foundation'));
        const pal = M.systemPalette('skeletal', dark);
        const organsMap = (V.visibleModel.anatomy && V.visibleModel.anatomy.organs) || {};
        const mods = V.visibleModel.modules || [];
        const vessels = V.visibleModel.moduleVessels || [];

        const foundationMods = mods.filter(function (m) {
            return organsMap[m.id] && organsMap[m.id].system === 'skeletal';
        }).sort(function (a, b) {
            return (b.loc || 0) - (a.loc || 0);
        });
        const foundationIds = new Set(foundationMods.map(function (m) { return m.id; }));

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

        const sharedFiles = foundationMods.reduce(function (a, m) { return a + (m.fileCount || 0); }, 0);
        const sharedLoc = foundationMods.reduce(function (a, m) { return a + (m.loc || 0); }, 0);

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

        V.inspectorBody.append(V.kpiGrid([
            { label: 'Foundation', value: String(foundationMods.length), sub: 'anchored mods', color: pal.membrane },
            { label: 'Consumers', value: String(consumerHits.size), sub: 'relying mods', color: dark ? '#38e8d8' : '#0c988b' },
            { label: 'Files', value: M.formatCompactNumber(sharedFiles), sub: 'shared core', color: dark ? '#8b7cff' : '#5a48d6' },
            { label: 'Lines', value: M.formatCompactNumber(sharedLoc), sub: 'LOC', color: dark ? '#f5a623' : '#c27a08' }
        ]));

        if (foundationMods.length) {
            const sec = V.mkSection('Anchored Foundation Modules', foundationMods.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            foundationMods.forEach(function (mod) {
                const oa = organsMap[mod.id];
                const depsCount = foundationInCount.get(mod.id) || 0;
                const btn = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = pal.membrane;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', mod.name));
                top.append(V.mkEl('span', 'organism-mini-badge', depsCount + (depsCount === 1 ? ' dependent' : ' dependents')));
                btn.append(top, V.mkEl('div', 'organism-hit-sub',
                    (oa && oa.organRole ? oa.organRole + ' · ' : '') + M.formatCompactNumber(mod.loc) + ' LOC · ' + (mod.fileCount || 0) + ' files'));
                list.append(btn);
            });
            sec.body.append(list);
            V.inspectorBody.append(sec.details);
        } else {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip',
                'No dedicated Foundation modules were detected yet — this axis acts as the central spatial frame of the 3D layout. You can hide it anytime with "Hide Backbone".'));
        }

        if (consumerHits.size) {
            const topConsumers = Array.from(consumerHits.entries()).sort(function (a, b) { return b[1] - a[1]; }).slice(0, 12);
            const sec = V.mkSection('Modules Depending on Backbone', consumerHits.size, true);
            const list = V.mkEl('div', 'organism-card-list');
            topConsumers.forEach(function (pair) {
                const mod = V.visibleIdx.modulesById.get(pair[0]);
                if (!mod) return;
                const oa = organsMap[mod.id];
                const mPal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const btn = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = mPal.membrane;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', mod.name));
                top.append(V.mkEl('span', 'organism-mini-badge', pair[1] + ' refs'));
                btn.append(top, V.mkEl('div', 'organism-hit-sub', mPal.label + (oa && oa.organRole ? ' · ' + oa.organRole : '')));
                list.append(btn);
            });
            sec.body.append(list);
            V.inspectorBody.append(sec.details);
        }
    }

    /**
     * Rich Communication Channel / Static Import Inspector with live flowing elements list & 3D streaming status (DEC-018).
     * @param {any} vessel
     * @param {'vessel'|'fileDependency'} kind
     * @param {string|null} snapId
     */
    function renderVesselInspector(vessel, kind, snapId) {
        if (!vessel || !V.visibleIdx) return;
        const dark = V.isDark();
        const isInf = vessel.confidence === 'inferred';
        const ch = kind === 'vessel' ? M.resolveVesselChannel(vessel, V.visibleModel) : null;
        const chInfo = kind === 'vessel' ? M.classifyChannelInfo(vessel, ch, dark) : null;
        const ps = chInfo ? chInfo.style : null;

        const pills = V.mkEl('div', 'organism-pill-row');
        if (chInfo && ps) {
            const pBadge = V.mkEl('span', 'organism-kind-pill' + (chInfo.isStaticImport ? ' is-inferred' : ''),
                ps.symbol + ' ' + chInfo.badgeLabel);
            pBadge.style.borderColor = ps.color;
            pBadge.style.color = ps.color;
            pills.append(pBadge);

            const typePill = V.mkEl('span', 'organism-kind-pill' + (chInfo.isStaticImport ? ' is-static-pill' : ' is-runtime-pill'),
                chInfo.isStaticImport ? 'Compile-Time Only' : (chInfo.channelKind === 'runtimeCall' ? '⚡ Runtime Call' : '⚡ Runtime Channel'));
            pills.append(typePill);
        } else {
            pills.append(V.mkEl('span', 'organism-kind-pill ' + (isInf ? 'is-inferred' : 'is-confirmed'),
                isInf ? 'Inferred ref' : 'Confirmed import'));
        }
        if (ch && ch.isBidirectional) {
            pills.append(V.mkEl('span', 'organism-kind-pill', '⇄ Bidirectional'));
        }
        V.inspectorBody.append(pills);
        V.whyHere(M.edgeFacts(vessel, V.visibleIdx, chInfo?.elements));

        if (kind === 'vessel' && chInfo) {
            const src = V.visibleIdx.modulesById.get(vessel.sourceModuleId);
            const dst = V.visibleIdx.modulesById.get(vessel.targetModuleId);

            // Live Channel Status Banner: Runtime Streaming vs Static Compile-Time Import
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

            // Visual clickable endpoint bridge card
            const flowBox = V.mkEl('div', 'organism-endpoint-flow');
            if (ps) flowBox.style.borderColor = ps.color;
            const srcBtn = V.mkButton(src ? src.name : vessel.sourceModuleId, function () {
                if (src) V.selectAndInspect({ kind: 'module', id: src.id, item: src }, { focusCamera: true });
            }, 'organism-endpoint-btn', 'Inspect source module');
            const midArrow = V.mkEl('span', 'organism-endpoint-arrow', (ch && ch.isBidirectional) ? '⇄' : '→');
            if (ps) midArrow.style.color = ps.color;
            const dstBtn = V.mkButton(dst ? dst.name : vessel.targetModuleId, function () {
                if (dst) V.selectAndInspect({ kind: 'module', id: dst.id, item: dst }, { focusCamera: true });
            }, 'organism-endpoint-btn', 'Inspect target module');
            flowBox.append(srcBtn, midArrow, dstBtn);
            V.inspectorBody.append(flowBox);

            const lineCount = vessel.distinctLineCount || (vessel.evidence || []).length;
            V.inspectorBody.append(V.kpiGrid([
                { label: 'Channel', value: chInfo.badgeLabel, sub: ps ? ps.anatomyName : '', color: ps ? ps.color : undefined },
                { label: chInfo.isStaticImport ? 'Imports' : 'Elements', value: String(chInfo.elements.length || lineCount), sub: lineCount + ' lines', color: dark ? '#38e8d8' : '#0c988b' }
            ]));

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

            // Dedicated Section: Concrete Elements Flowing Across This Channel (DEC-018)
            if (chInfo.elements.length) {
                const elemTitle = chInfo.isStaticImport ? 'Imported Symbols & Modules' : 'Elements Flowing Across Channel';
                const elemSec = V.mkSection(elemTitle, chInfo.elements.length, true);
                const elemList = V.mkEl('div', 'organism-card-list');
                /** @type {Record<string, string>} */
                const kindBadges = {
                    call: 'CALL', http: 'HTTP', grpc: 'gRPC', bridge: 'BRIDGE',
                    ipc: 'IPC', sql: 'SQL', event: 'EVENT', typeRef: 'TYPE', import: 'IMPORT'
                };
                chInfo.elements.forEach(function (el) {
                    const card = V.mkEl('div', 'organism-flow-elem-card');
                    if (ps) card.style.borderLeftColor = ps.color;
                    const top = V.mkEl('div', 'organism-hit-top');
                    const nameBtn = V.mkButton(el.name, function () {
                        V.openSource(el.sourceFilePath, el.line || 1, undefined, snapId);
                    }, 'arch-link organism-flow-elem-name', 'Open exact call/reference line in editor');
                    const kTag = V.mkEl('span', 'organism-mini-badge is-elem-' + (el.kind || 'call'), kindBadges[el.kind] || String(el.kind || 'REF').toUpperCase());
                    top.append(nameBtn, kTag);
                    const srcBase = (el.sourceFilePath || '').split('/').pop() || el.sourceFilePath;
                    const dstBase = (el.targetFilePath || '').split('/').pop() || el.targetFilePath;
                    const routeSub = V.mkEl('div', 'organism-hit-sub', srcBase + ':' + (el.line || 1) + (dstBase ? (' → ' + dstBase) : ''));
                    card.append(top, routeSub);
                    if (el.snippet && el.snippet !== el.name) {
                        card.append(V.mkEl('code', 'organism-snippet', el.snippet));
                    }
                    elemList.append(card);
                });
                elemSec.body.append(elemList);
                V.inspectorBody.append(elemSec.details);
            }

            if (ch && ch.physiologicalSystem) {
                V.inspectorBody.append(V.factRow('Layer', M.systemPalette(ch.physiologicalSystem, dark).label));
            }
            if (ch && ch.payloadLabel) V.inspectorBody.append(V.factRow('Summary', ch.payloadLabel));
            if (ch && ch.detectedProtocols && ch.detectedProtocols.length > 1) {
                V.inspectorBody.append(V.factRow('All protocols', ch.detectedProtocols.map(function (p) {
                    return M.protocolStyle(p, dark).label;
                }).join(', ')));
            }
        } else {
            const srcF = V.visibleIdx.filesById.get(vessel.sourceFileId);
            const dstF = V.visibleIdx.filesById.get(vessel.targetFileId);
            const flowBox = V.mkEl('div', 'organism-endpoint-flow');
            flowBox.append(
                V.mkButton(srcF ? srcF.name : vessel.sourceFileId, function () {
                    if (srcF) V.selectAndInspect({ kind: 'file', id: srcF.id, item: srcF }, { focusCamera: true });
                }, 'organism-endpoint-btn'),
                V.mkEl('span', 'organism-endpoint-arrow', '→'),
                V.mkButton(dstF ? dstF.name : vessel.targetFileId, function () {
                    if (dstF) V.selectAndInspect({ kind: 'file', id: dstF.id, item: dstF }, { focusCamera: true });
                }, 'organism-endpoint-btn')
            );
            V.inspectorBody.append(flowBox);
        }

        V.appendChannelSecurityAndInterfaces(vessel, kind, snapId);
        const evidence = vessel.evidence || [];
        const sec = V.mkSection('Raw Evidence Lines', evidence.length, kind !== 'vessel');
        if (!evidence.length) {
            sec.body.append(V.mkEl('p', 'arch-muted', 'No source lines attached.'));
        } else {
            evidence.forEach(function (ev) {
                const card = V.mkEl('div', 'organism-evidence-card');
                const locBtn = V.mkButton((ev.sourceFilePath || '') + ':' + (ev.line || 1) + ' → ' + (ev.targetFilePath || ''), function () {
                    V.openSource(ev.sourceFilePath, ev.line || 1, undefined, snapId);
                }, 'arch-link organism-evidence-link');
                card.append(locBtn);
                if (ev.snippet) {
                    card.append(V.mkEl('code', 'organism-snippet', ev.snippet));
                }
                sec.body.append(card);
            });
        }
        V.inspectorBody.append(sec.details);
    }
})(window['MVOrganismView'], window['MVOrganism']);
