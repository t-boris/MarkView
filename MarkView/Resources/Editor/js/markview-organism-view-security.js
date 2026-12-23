// Code Organism view: the security inspector pages.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderSecurityOverviewInspector = renderSecurityOverviewInspector;
    V.renderSecurityBoundaryInspector = renderSecurityBoundaryInspector;
    V.renderSecurityControlInspector = renderSecurityControlInspector;

    /**
     * Security Layer Overview Inspector (DEC-019):
     * Shows security posture, protected/partial/exposed external boundaries, and active controls grouped by category.
     * @param {any} sec
     * @param {string|null} snapId
     */
    function renderSecurityOverviewInspector(sec, snapId) {
        const dark = V.isDark();
        const controls = sec.controls || [];
        const assessments = sec.boundaryAssessments || [];
        const totalB = Math.max(1, assessments.length);
        const protPct = Math.round(((sec.protectedBoundaryCount || 0) / totalB) * 100);
        const partPct = Math.round(((sec.partialBoundaryCount || 0) / totalB) * 100);
        const expPct = Math.max(0, 100 - protPct - partPct);

        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = (sec.exposedBoundaryCount || 0) > 0
            ? (dark ? '#ff4d6d' : '#c81d46')
            : (dark ? '#2ee89a' : '#0b8a57');
        const head = V.mkEl('div', 'organism-sel-head');
        head.append(V.mkEl('span', 'organism-kind-pill is-runtime-pill', '🛡 Security Architecture'));
        head.append(V.mkEl('span', 'organism-mini-badge', controls.length + ' controls'));
        hero.append(head);
        hero.append(V.mkEl('h4', '', 'Security & Trust Boundaries'));
        hero.append(V.mkEl('p', 'organism-hero-summary', sec.summary || 'Static inventory of security barriers protecting external access boundaries.'));

        if (assessments.length) {
            const bar = V.mkEl('div', 'organism-comp-bar');
            if ((sec.protectedBoundaryCount || 0) > 0) {
                const s1 = V.mkEl('div', 'organism-comp-seg');
                s1.style.width = Math.max(4, protPct) + '%';
                s1.style.background = dark ? '#2ee89a' : '#0b8a57';
                bar.append(s1);
            }
            if ((sec.partialBoundaryCount || 0) > 0) {
                const s2 = V.mkEl('div', 'organism-comp-seg');
                s2.style.width = Math.max(4, partPct) + '%';
                s2.style.background = dark ? '#f5b856' : '#b56d0b';
                bar.append(s2);
            }
            if ((sec.exposedBoundaryCount || 0) > 0) {
                const s3 = V.mkEl('div', 'organism-comp-seg');
                s3.style.width = Math.max(4, expPct) + '%';
                s3.style.background = dark ? '#ff4d6d' : '#c81d46';
                bar.append(s3);
            }
            hero.append(bar);
        }
        V.inspectorBody.append(hero);

        V.inspectorBody.append(V.kpiGrid([
            { label: 'Controls', value: String(controls.length), sub: (sec.guardedModuleIds || []).length + ' modules', color: dark ? '#38e8d8' : '#0b8f82' },
            { label: 'Protected', value: String(sec.protectedBoundaryCount || 0), sub: 'boundaries', color: dark ? '#2ee89a' : '#0b8a57' },
            { label: 'Partial', value: String(sec.partialBoundaryCount || 0), sub: 'needs layer', color: dark ? '#f5b856' : '#b56d0b' },
            { label: 'Exposed', value: String(sec.exposedBoundaryCount || 0), sub: 'no guard', color: dark ? '#ff4d6d' : '#c81d46' }
        ]));

        // 1. External Boundary Shields & Gaps (Exposed -> Partial -> Protected)
        if (assessments.length) {
            const secB = V.mkSection('Boundary Shields & Exposure Gaps', assessments.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            const ctrlById = new Map();
            controls.forEach(function (c) { ctrlById.set(c.id, c); });
            assessments.forEach(function (a) {
                const stMeta = M.SECURITY_STATUS_META[a.status] || M.SECURITY_STATUS_META.partial;
                const col = dark ? stMeta.colorDark : stMeta.colorLight;
                const dirGlyph = a.direction === 'inbound' ? '↘ IN' : (a.direction === 'outbound' ? '↗ OUT' : '⇄ I/O');
                const btn = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'securityBoundary', id: a.exchangeId, item: a }, { focusCamera: true });
                }, 'organism-io-card');
                btn.style.borderLeftColor = col;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', stMeta.icon + ' ' + a.peerName));
                const badge = V.mkEl('span', 'organism-mini-badge', stMeta.label + ' · ' + dirGlyph);
                badge.style.borderColor = col;
                badge.style.color = col;
                top.append(badge);
                btn.append(top);
                const guardNames = (a.controlIds || []).map(function (cid) {
                    const c = ctrlById.get(cid);
                    return c ? c.title : cid;
                });
                if (guardNames.length) {
                    btn.append(V.mkEl('div', 'organism-hit-sub', 'Guards: ' + guardNames.join(', ')));
                }
                if (a.gapSummary) {
                    btn.append(V.mkEl('div', 'organism-sec-gap-line', a.gapSummary));
                }
                list.append(btn);
            });
            secB.body.append(list);
            V.inspectorBody.append(secB.details);
        }

        // 2. Detected Security Controls grouped by engineering category
        if (controls.length) {
            const secC = V.mkSection('Detected Security Controls', controls.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            controls.forEach(function (ctrl) {
                const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
                const col = dark ? cMeta.colorDark : cMeta.colorLight;
                const btn = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = col;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', cMeta.icon + ' ' + ctrl.title));
                const b = V.mkEl('span', 'organism-mini-badge', cMeta.label);
                b.style.borderColor = col;
                b.style.color = col;
                top.append(b);
                btn.append(top);
                btn.append(V.mkEl('div', 'organism-hit-sub', 'Mitigates: ' + ctrl.threatMitigated));
                const foot = V.mkEl('div', 'organism-hit-sub',
                    (ctrl.moduleIds || []).length + ' modules · ' + (ctrl.evidence || []).length + ' code sites');
                btn.append(foot);
                list.append(btn);
            });
            secC.body.append(list);
            V.inspectorBody.append(secC.details);
        } else {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip',
                'No standard security guards (CSP, auth middleware, sanitization, path containment, or secret storage) were detected statically in production files.'));
        }
        void snapId;
    }

    /**
     * Boundary Security Shield Inspector (when clicking a 3D boundary shield gate or boundary card, DEC-019).
     * @param {any} assessment
     * @param {string|null} snapId
     */
    function renderSecurityBoundaryInspector(assessment, snapId) {
        if (!assessment || !V.visibleModel || !V.visibleIdx) return;
        const dark = V.isDark();
        const sec = V.visibleModel.anatomy && V.visibleModel.anatomy.security;
        const stMeta = M.SECURITY_STATUS_META[assessment.status] || M.SECURITY_STATUS_META.partial;
        const col = dark ? stMeta.colorDark : stMeta.colorLight;

        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = col;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', stMeta.icon + ' Boundary Shield · ' + stMeta.label);
        pill.style.borderColor = col;
        pill.style.color = col;
        head.append(pill);
        hero.append(head);
        hero.append(V.mkEl('h4', '', assessment.peerName));
        if (assessment.gapSummary) {
            hero.append(V.mkEl('p', 'organism-sec-gap-line', assessment.gapSummary));
        } else {
            hero.append(V.mkEl('p', 'organism-hero-summary', 'Module-level hints only. Check the specific port for evidence in its handler.'));
        }
        V.inspectorBody.append(hero);

        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('⌖ Center Shield', function () {
            if (V.sceneApi && V.sceneApi.focusSecurityBoundary) V.sceneApi.focusSecurityBoundary(assessment.exchangeId);
        }, 'arch-btn organism-primary-btn'));
        const matchingEx = ((V.visibleModel.anatomy && V.visibleModel.anatomy.externalExchanges) || []).find(function (e) {
            return e.id === assessment.exchangeId;
        });
        if (matchingEx) {
            actions.append(V.mkButton('Inspect External I/O', function () {
                V.selectAndInspect({ kind: 'externalExchange', id: matchingEx.id, item: matchingEx }, { focusCamera: true });
            }, 'arch-btn'));
        }
        actions.append(V.mkButton('← All Security', function () {
            V.selection = null;
            V.setAtlasLayer('security');
        }, 'arch-btn'));
        V.inspectorBody.append(actions);

        const ctrlMap = new Map();
        ((sec && sec.controls) || []).forEach(function (c) { ctrlMap.set(c.id, c); });
        const activeControls = (assessment.controlIds || []).map(function (id) { return ctrlMap.get(id); }).filter(Boolean);

        if (activeControls.length) {
            const secCtrl = V.mkSection('Active Guards on This Boundary', activeControls.length, true);
            activeControls.forEach(function (ctrl) {
                const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
                const cCol = dark ? cMeta.colorDark : cMeta.colorLight;
                const card = V.mkEl('div', 'organism-evidence-card');
                card.style.borderLeft = '3px solid ' + cCol;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkButton(cMeta.icon + ' ' + ctrl.title, function () {
                    V.selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
                }, 'arch-link organism-file-name'));
                top.append(V.mkEl('span', 'organism-mini-badge', cMeta.label));
                card.append(top, V.mkEl('div', 'organism-hit-sub', 'Blocks: ' + ctrl.threatMitigated));
                const firstEv = ctrl.evidence && ctrl.evidence[0];
                if (firstEv) {
                    card.append(V.mkButton(firstEv.filePath + ':' + (firstEv.line || 1), function () {
                        V.openSource(firstEv.filePath, firstEv.line || 1, undefined, snapId);
                    }, 'arch-link organism-evidence-link'));
                }
                secCtrl.body.append(card);
            });
            V.inspectorBody.append(secCtrl.details);
        }

        const connectedIds = assessment.connectedModuleIds || [];
        if (connectedIds.length) {
            const secM = V.mkSection('Connected Modules at Boundary', connectedIds.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            connectedIds.forEach(function (mid) {
                const mod = V.visibleIdx.modulesById.get(mid);
                if (!mod) return;
                const btn = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.append(V.mkEl('span', 'organism-hit-title', mod.name), V.mkEl('div', 'organism-hit-sub', mod.modulePath || mod.id));
                list.append(btn);
            });
            secM.body.append(list);
            V.inspectorBody.append(secM.details);
        }
    }

    /**
     * Individual Security Control Inspector with threat mitigated, owning modules, covered boundaries,
     * and clickable source code evidence lines (DEC-019).
     * @param {any} ctrl
     * @param {string|null} snapId
     */
    function renderSecurityControlInspector(ctrl, snapId) {
        if (!ctrl || !V.visibleModel || !V.visibleIdx) return;
        const dark = V.isDark();
        const cMeta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
        const col = dark ? cMeta.colorDark : cMeta.colorLight;

        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = col;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', cMeta.icon + ' ' + cMeta.label);
        pill.style.borderColor = col;
        pill.style.color = col;
        head.append(pill);
        hero.append(head);
        hero.append(V.mkEl('h4', '', ctrl.title));
        hero.append(V.mkEl('p', 'organism-hero-summary', ctrl.summary || ''));
        V.inspectorBody.append(hero);
        V.whyHere(M.edgeFacts(ctrl, V.visibleIdx));

        const threatBox = V.mkEl('div', 'organism-format-box');
        threatBox.style.borderColor = col;
        threatBox.append(V.mkEl('span', 'organism-format-label', 'Threat Mitigated'));
        threatBox.append(V.mkEl('div', 'organism-format-value', ctrl.threatMitigated || 'External access protection'));
        V.inspectorBody.append(threatBox);

        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('← Security Overview', function () {
            V.selection = null;
            V.setAtlasLayer('security');
        }, 'arch-btn'));
        V.inspectorBody.append(actions);

        const modIds = ctrl.moduleIds || [];
        if (modIds.length) {
            const secM = V.mkSection('Enforcing Modules', modIds.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            modIds.forEach(function (mid) {
                const mod = V.visibleIdx.modulesById.get(mid);
                if (!mod) return;
                const btn = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = col;
                btn.append(V.mkEl('span', 'organism-hit-title', mod.name), V.mkEl('div', 'organism-hit-sub', mod.modulePath || mod.id));
                list.append(btn);
            });
            secM.body.append(list);
            V.inspectorBody.append(secM.details);
        }

        const evidence = ctrl.evidence || [];
        if (evidence.length) {
            const secE = V.mkSection('Source Code Evidence', evidence.length, true);
            evidence.forEach(function (ev) {
                const card = V.mkEl('div', 'organism-evidence-card');
                card.append(V.mkButton((ev.filePath || '') + ':' + (ev.line || 1), function () {
                    V.openSource(ev.filePath, ev.line || 1, undefined, snapId);
                }, 'arch-link organism-evidence-link'));
                if (ev.snippet) card.append(V.mkEl('code', 'organism-snippet', ev.snippet));
                secE.body.append(card);
            });
            V.inspectorBody.append(secE.details);
        }
    }
})(window['MVOrganismView'], window['MVOrganism']);
