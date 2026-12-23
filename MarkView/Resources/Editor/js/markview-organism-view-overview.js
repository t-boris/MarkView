// Code Organism view: the inspector page of the whole system.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.renderOverviewInspector = renderOverviewInspector;

    function renderOverviewInspector() {
        const st = V.currentState();
        const dark = V.isDark();
        if (!V.visibleModel) {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted', 'Analyze your live repository to inspect its architecture layers, communication protocols, external I/O formats, and live execution flows.'));
            return;
        }
        const anatomy = V.visibleModel.anatomy || null;
        if (V.soloLayerId() === 'security' && anatomy && anatomy.security) {
            V.renderAtlasCounts();
            V.renderSecurityOverviewInspector(anatomy.security, V.currentSnapshotId());
            return;
        }
        if (st && st.revisionDiff) {
            V.renderAtlasCounts();
            V.renderRevisionDiffInspector(st.revisionDiff, V.currentSnapshotId());
            return;
        }
        const profile = (anatomy && anatomy.profile) || null;
        const organsMap = (anatomy && anatomy.organs) || {};
        const exchanges = (anatomy && anatomy.externalExchanges) || [];
        const vitalFlows = (anatomy && anatomy.vitalFlows) || [];
        const mods = V.visibleModel.modules || [];
        // Executive Hero Card
        const hero = V.mkEl('div', 'organism-hero-card');
        const heroTop = V.mkEl('div', 'organism-sel-head');
        heroTop.append(V.mkEl('span', 'organism-kind-pill', (profile && profile.archetypeLabel) || 'Application Overview'));
        const srcTag = V.visibleModel.sourceKind === 'liveWorkspace'
            ? 'Live Local'
            : (V.visibleModel.sourceKind === 'localEdits' ? 'Local Snapshot' : 'Git Commit');
        heroTop.append(V.mkEl('span', 'organism-mini-badge', srcTag));
        hero.append(heroTop);
        if (profile && profile.summary) {
            hero.append(V.mkEl('p', 'organism-hero-summary', profile.summary));
        }
        if (profile && typeof profile.complexityScore === 'number') {
            hero.append(V.meterRow('System Complexity (' + (profile.complexityBand || 'score') + ')', profile.complexityScore, dark ? '#38e8d8' : '#0b8f82'));
        }
        V.inspectorBody.append(hero);
        const reviews = st.model?.boundaries?.reviews || [];
        if (reviews.length && !st.activeRecording && !st.comparison && anatomy?.organGroups?.length) {
            const review = V.mkButton('Review boundary references · ' + reviews.length, () => {
                const group = anatomy.organGroups[0];
                V.selectOrgan(group.id);
                V.editBoundaries(group);
            });
            review.dataset.boundary = 'review';
            V.inspectorBody.append(review);
        }

        if (!st.activeRecording && !st.comparison) hero.append(V.mkEl('p', 'organism-hit-sub',
            'No recording selected · timing and delivery are unknown. Explore from source or import a trace.'));
        V.renderAtlasCounts();

        const signalSteps = V.signalStepsSection();
        if (signalSteps) V.inspectorBody.append(signalSteps);
        if (anatomy) V.systemList();
        V.renderGroupsOverview();

        // Interactive Architecture Layers Breakdown (toggle or solo directly!)
        const breakdown = (profile && profile.systemBreakdown) || [];
        if (breakdown.length) {
            const sec = V.mkSection('Architecture Layers', breakdown.length, true);
            breakdown.forEach(function (item) {
                const pal = M.systemPalette(item.system, dark);
                const layerKey = pal.layerId || item.system;
                const isSolo = V.soloLayerId() === layerKey;
                const isOn = V.activeLayers.has(layerKey);
                const rowBtn = V.mkButton('', function () {
                    V.soloAtlasLayer(layerKey, { toggleBackToAll: true });
                }, 'organism-layer-row' + (isSolo ? ' is-active' : '') + (!isOn ? ' is-off' : ''), 'Click to isolate ONLY ' + pal.label + ' and zoom to it');
                const top = V.mkEl('div', 'organism-layer-row-top');
                const left = V.mkEl('span', 'organism-layer-row-name');
                const dot = V.mkEl('i', 'organism-swatch');
                dot.style.background = pal.membrane;
                left.append(dot, document.createTextNode(pal.label));
                const right = V.mkEl('span', 'organism-fact-val', (item.organCount || 0) + ' mod · ' + Math.round(item.percent || 0) + '%');
                top.append(left, right);
                const barTrack = V.mkEl('div', 'organism-meter-track');
                const barFill = V.mkEl('div', 'organism-meter-fill');
                barFill.style.width = Math.max(3, Math.min(100, Number(item.percent) || 0)) + '%';
                barFill.style.background = pal.membrane;
                barTrack.append(barFill);
                const sub = V.mkEl('div', 'organism-layer-row-sub', pal.organLabel + ' · ' + M.formatCompactNumber(item.loc || 0) + ' LOC');
                rowBtn.append(top, barTrack, sub);
                sec.body.append(rowBtn);
            });
            V.inspectorBody.append(sec.details);
        }

        // Communication Protocols Matrix
        const protos = (profile && profile.protocolBreakdown) || [];
        if (protos.length) {
            const sec = V.mkSection('Communication Protocols', protos.length, true);
            const grid = V.mkEl('div', 'organism-proto-grid');
            protos.forEach(function (pb) {
                const ps = M.protocolStyle(pb.transport, dark);
                const card = V.mkEl('div', 'organism-proto-card');
                card.style.borderLeftColor = ps.color;
                const head = V.mkEl('div', 'organism-proto-card-head');
                head.append(V.mkEl('span', 'organism-proto-name', ps.symbol + ' ' + ps.label));
                head.append(V.mkEl('span', 'organism-fact-val', String(pb.vesselCount || 0)));
                card.append(head, V.mkEl('div', 'organism-proto-desc', ps.anatomyName));
                grid.append(card);
            });
            sec.body.append(grid);
            V.inspectorBody.append(sec.details);
        }

        // External Interfaces (Inputs from outside & Outputs sent outward)
        if (exchanges.length) {
            const sec = V.mkSection('External I/O & Data Formats', exchanges.length, true);
            const exList = V.mkEl('div', 'organism-card-list');
            exchanges.forEach(function (ex) {
                const ps = M.protocolStyle(ex.transport, dark);
                const meta = M.peerKindMeta(ex.peerKind);
                const dirLabel = ex.direction === 'inbound' ? '↘ IN' : (ex.direction === 'outbound' ? '↗ OUT' : '⇄ I/O');
                const card = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'externalExchange', id: ex.id, item: ex }, { focusCamera: true, stimulate: true });
                }, 'organism-io-card');
                card.style.borderLeftColor = ps.color;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', meta.icon + ' ' + ex.peerName));
                const dirBadge = V.mkEl('span', 'organism-mini-badge is-' + (ex.direction || 'inbound'), dirLabel);
                top.append(dirBadge);
                card.append(top);
                if (ex.dataFormat) {
                    card.append(V.mkEl('code', 'organism-io-format', ex.dataFormat));
                }
                const foot = V.mkEl('div', 'organism-hit-sub', ps.label + ' · ' + ((ex.connectedModuleIds || []).length) + ' connected · ' + ((ex.evidence || []).length) + ' evidence');
                card.append(foot);
                exList.append(card);
            });
            sec.body.append(exList);
            V.inspectorBody.append(sec.details);
        }

        // Architecture Hotspots (Largest Modules & Highest-Coupling Hubs)
        if (mods.length) {
            const sec = V.mkSection('Architecture Hotspots', Math.min(5, mods.length), true);
            const maxModLoc = Math.max(1, mods.reduce(function (a, m) { return Math.max(a, m.loc || 0); }, 1));
            const byCoupling = mods.map(function (m) {
                const vs = V.visibleIdx ? (V.visibleIdx.vesselsByModule.get(m.id) || []) : [];
                return { mod: m, deg: vs.length };
            }).sort(function (a, b) { return b.deg - a.deg || (b.mod.loc || 0) - (a.mod.loc || 0); });

            sec.body.append(V.mkEl('div', 'organism-subhead', 'Most Connected Hubs'));
            const hubList = V.mkEl('div', 'organism-card-list');
            byCoupling.slice(0, 4).forEach(function (entry) {
                const mod = entry.mod;
                const oa = organsMap[mod.id];
                const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const btn = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = pal.membrane;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', mod.name));
                top.append(V.mkEl('span', 'organism-mini-badge', entry.deg + ' links'));
                const sub = V.mkEl('div', 'organism-hit-sub', pal.label + (oa && oa.organRole ? ' · ' + oa.organRole : '') + ' · ' + M.formatCompactNumber(mod.loc) + ' LOC');
                btn.append(top, sub);
                hubList.append(btn);
            });
            sec.body.append(hubList);

            sec.body.append(V.mkEl('div', 'organism-subhead', 'Largest by Lines of Code'));
            const bigList = V.mkEl('div', 'organism-card-list');
            mods.slice().sort(function (a, b) { return (b.loc || 0) - (a.loc || 0); }).slice(0, 4).forEach(function (mod) {
                const oa = organsMap[mod.id];
                const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const btn = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = pal.membrane;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', mod.name));
                top.append(V.mkEl('span', 'organism-fact-val', M.formatCompactNumber(mod.loc) + ' LOC'));
                const track = V.mkEl('div', 'organism-meter-track');
                const fill = V.mkEl('div', 'organism-meter-fill');
                fill.style.width = Math.max(4, Math.round(((mod.loc || 0) / maxModLoc) * 100)) + '%';
                fill.style.background = pal.membrane;
                track.append(fill);
                btn.append(top, track);
                bigList.append(btn);
            });
            sec.body.append(bigList);
            V.inspectorBody.append(sec.details);
        }

        // Discovered Live Execution Flows
        if (vitalFlows.length) {
            const sec = V.mkSection('Live Execution Flows', vitalFlows.length, true);
            const flList = V.mkEl('div', 'organism-card-list');
            vitalFlows.forEach(function (fl) {
                const isCur = V.activeFlowId === fl.id;
                const btn = V.mkButton('', function () {
                    V.activeFlowId = isCur ? 'all' : fl.id;
                    V.stimulatedTargetId = null;
                    V.clearStimBtn.hidden = true;
                    V.flowSelect.value = V.activeFlowId;
                    if (V.sceneApi) {
                        V.sceneApi.setVitalFlow(V.activeFlowId, null, V.vitalFlowPlaying);
                        if (V.activeFlowId !== 'all' && fl.entryModuleId) V.sceneApi.focusModule(fl.entryModuleId);
                    }
                    V.renderInspector();
                }, 'organism-flow-card' + (isCur ? ' is-active' : ''));
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', (isCur ? '● ' : '▸ ') + (fl.title || fl.entryPointName || fl.id)));
                top.append(V.mkEl('span', 'organism-mini-badge', ((fl.steps || []).length) + ' steps'));
                btn.append(top);
                const protoRow = V.mkEl('div', 'organism-pill-row');
                (fl.protocols || []).forEach(function (p) {
                    const ps = M.protocolStyle(p, dark);
                    const chip = V.mkEl('span', 'organism-mini-badge', ps.label);
                    chip.style.borderColor = ps.color;
                    chip.style.color = ps.color;
                    protoRow.append(chip);
                });
                if (protoRow.childNodes.length) btn.append(protoRow);
                flList.append(btn);
            });
            sec.body.append(flList);
            V.inspectorBody.append(sec.details);
        }

        // All Modules Directory (sortable!)
        if (mods.length) {
            const sec = V.mkSection('All Modules', mods.length, false);
            const sortBar = V.mkEl('div', 'organism-inline-tools');
            [['loc', 'LOC'], ['connections', 'Links'], ['name', 'A–Z']].forEach(function (pair) {
                const sb = V.mkButton(pair[1], function () {
                    V.overviewModSort = /** @type {'loc'|'connections'|'name'} */ (pair[0]);
                    V.renderInspector();
                }, 'arch-btn organism-btn-xs' + (V.overviewModSort === pair[0] ? ' on' : ''));
                sortBar.append(sb);
            });
            sec.body.append(sortBar);

            const sortedMods = mods.slice().sort(function (a, b) {
                if (V.overviewModSort === 'name') return a.name.localeCompare(b.name);
                if (V.overviewModSort === 'connections') {
                    const da = V.visibleIdx ? (V.visibleIdx.vesselsByModule.get(a.id) || []).length : 0;
                    const db = V.visibleIdx ? (V.visibleIdx.vesselsByModule.get(b.id) || []).length : 0;
                    return db - da || (b.loc || 0) - (a.loc || 0);
                }
                return (b.loc || 0) - (a.loc || 0);
            });

            const list = V.mkEl('div', 'organism-card-list');
            sortedMods.slice(0, 60).forEach(function (mod) {
                const oa = organsMap[mod.id];
                const pal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
                const deg = V.visibleIdx ? (V.visibleIdx.vesselsByModule.get(mod.id) || []).length : 0;
                const btn = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = pal.membrane;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', mod.name));
                top.append(V.mkEl('span', 'organism-fact-val', M.formatCompactNumber(mod.loc) + ' · ' + deg + 'L'));
                const sub = V.mkEl('div', 'organism-hit-sub', pal.label + (oa && oa.organRole ? ' · ' + oa.organRole : ''));
                btn.append(top, sub);
                list.append(btn);
            });
            sec.body.append(list);
            V.inspectorBody.append(sec.details);
        }

        // Recorded Errors / Divergences when an OTLP trace is active
        const errors = V.evaluatedPlayback ? V.evaluatedPlayback.errorMarkers
            : (V.evaluatedComparison ? V.evaluatedComparison.runA.errorMarkers.concat(V.evaluatedComparison.runB.errorMarkers) : []);
        if (errors.length) {
            const sec = V.mkSection('Recorded Errors', errors.length, true);
            errors.forEach(function (err) {
                const btn = V.mkButton('✸ ' + err.name + ' @ ' + M.formatMs(err.startOffsetMs), function () {
                    V.selectAndInspect({ kind: 'error', id: err.spanKey, item: err }, { focusCamera: false });
                }, 'arch-link organism-err-link');
                sec.body.append(btn);
            });
            V.inspectorBody.append(sec.details);
        }

        if (st && st.comparison && (st.comparison.divergences || []).length) {
            const sec = V.mkSection('Divergence Points', st.comparison.divergences.length, true);
            st.comparison.divergences.forEach(function (div) {
                const btn = V.mkButton('✦ ' + (div.summary || div.kind) + ' @ ' + M.formatMs(div.offsetMs), function () {
                    V.seekTo(div.offsetMs || 0);
                    V.selectAndInspect({ kind: 'divergence', id: div.id, item: div }, { focusCamera: false });
                }, 'arch-link organism-div-link');
                sec.body.append(btn);
            });
            V.inspectorBody.append(sec.details);
        }
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
