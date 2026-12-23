// Code Organism view: the security inspector pages.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderSecurityOverviewInspector = renderSecurityOverviewInspector;
    V.renderSecurityBoundaryInspector = renderSecurityBoundaryInspector;
    V.renderSecurityControlInspector = renderSecurityControlInspector;

    /** Boundary protection levels, in the colours each takes on the dark and the light theme. */
    const PROTECTED_COLORS = { dark: '#2ee89a', light: '#0b8a57' };
    const PARTIAL_COLORS = { dark: '#f5b856', light: '#b56d0b' };
    const EXPOSED_COLORS = { dark: '#ff4d6d', light: '#c81d46' };
    const CONTROL_COLORS = { dark: '#38e8d8', light: '#0b8f82' };

    function themed(colors, dark) {
        return dark ? colors.dark : colors.light;
    }

    function categoryMeta(ctrl) {
        return M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
    }

    function statusMeta(assessment) {
        return M.SECURITY_STATUS_META[assessment.status] || M.SECURITY_STATUS_META.partial;
    }

    /** The category or status colour of an entry of the security tables. */
    function metaColor(meta, dark) {
        return dark ? meta.colorDark : meta.colorLight;
    }

    function tinted(element, color) {
        element.style.borderColor = color;
        element.style.color = color;
        return element;
    }

    function controlsById(controls) {
        const byId = new Map();
        controls.forEach(function (c) { byId.set(c.id, c); });
        return byId;
    }

    function appendSection(title, count, fill) {
        const section = V.mkSection(title, count, true);
        const list = V.mkEl('div', 'organism-card-list');
        fill(list);
        section.body.append(list);
        V.inspectorBody.append(section.details);
    }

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
        V.inspectorBody.append(overviewHero(sec, controls, assessments, dark));
        V.inspectorBody.append(overviewKpis(sec, controls, dark));
        appendBoundaryShields(assessments, controls, dark);
        appendDetectedControls(controls, dark);
        void snapId;
    }

    function overviewHero(sec, controls, assessments, dark) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = themed((sec.exposedBoundaryCount || 0) > 0 ? EXPOSED_COLORS : PROTECTED_COLORS, dark);
        const head = V.mkEl('div', 'organism-sel-head');
        head.append(V.mkEl('span', 'organism-kind-pill is-runtime-pill', '🛡 Security Architecture'));
        head.append(V.mkEl('span', 'organism-mini-badge', controls.length + ' controls'));
        hero.append(head);
        hero.append(V.mkEl('h4', '', 'Security & Trust Boundaries'));
        hero.append(V.mkEl('p', 'organism-hero-summary', sec.summary || 'Static inventory of security barriers protecting external access boundaries.'));
        if (assessments.length) hero.append(postureBar(sec, assessments.length, dark));
        return hero;
    }

    /** The share of protected, partly protected and exposed boundaries as one stacked bar. */
    function postureBar(sec, boundaryCount, dark) {
        const totalB = Math.max(1, boundaryCount);
        const protPct = Math.round(((sec.protectedBoundaryCount || 0) / totalB) * 100);
        const partPct = Math.round(((sec.partialBoundaryCount || 0) / totalB) * 100);
        const expPct = Math.max(0, 100 - protPct - partPct);
        const bar = V.mkEl('div', 'organism-comp-bar');
        [
            { count: sec.protectedBoundaryCount, pct: protPct, colors: PROTECTED_COLORS },
            { count: sec.partialBoundaryCount, pct: partPct, colors: PARTIAL_COLORS },
            { count: sec.exposedBoundaryCount, pct: expPct, colors: EXPOSED_COLORS }
        ].forEach(function (share) {
            if ((share.count || 0) <= 0) return;
            const segment = V.mkEl('div', 'organism-comp-seg');
            segment.style.width = Math.max(4, share.pct) + '%';
            segment.style.background = themed(share.colors, dark);
            bar.append(segment);
        });
        return bar;
    }

    function overviewKpis(sec, controls, dark) {
        return V.kpiGrid([
            { label: 'Controls', value: String(controls.length), sub: (sec.guardedModuleIds || []).length + ' modules', color: themed(CONTROL_COLORS, dark) },
            { label: 'Protected', value: String(sec.protectedBoundaryCount || 0), sub: 'boundaries', color: themed(PROTECTED_COLORS, dark) },
            { label: 'Partial', value: String(sec.partialBoundaryCount || 0), sub: 'needs layer', color: themed(PARTIAL_COLORS, dark) },
            { label: 'Exposed', value: String(sec.exposedBoundaryCount || 0), sub: 'no guard', color: themed(EXPOSED_COLORS, dark) }
        ]);
    }

    /** External Boundary Shields & Gaps (Exposed -> Partial -> Protected). */
    function appendBoundaryShields(assessments, controls, dark) {
        if (!assessments.length) return;
        appendSection('Boundary Shields & Exposure Gaps', assessments.length, function (list) {
            const ctrlById = controlsById(controls);
            assessments.forEach(function (a) {
                list.append(boundaryCard(a, ctrlById, dark));
            });
        });
    }

    function directionGlyph(direction) {
        if (direction === 'inbound') return '↘ IN';
        return direction === 'outbound' ? '↗ OUT' : '⇄ I/O';
    }

    function boundaryCard(a, ctrlById, dark) {
        const stMeta = statusMeta(a);
        const col = metaColor(stMeta, dark);
        const btn = V.mkButton('', function () {
            V.selectAndInspect({ kind: 'securityBoundary', id: a.exchangeId, item: a }, { focusCamera: true });
        }, 'organism-io-card');
        btn.style.borderLeftColor = col;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', stMeta.icon + ' ' + a.peerName));
        top.append(tinted(V.mkEl('span', 'organism-mini-badge', stMeta.label + ' · ' + directionGlyph(a.direction)), col));
        btn.append(top);
        appendGuardsAndGap(btn, a, ctrlById);
        return btn;
    }

    function appendGuardsAndGap(card, assessment, ctrlById) {
        const guardNames = (assessment.controlIds || []).map(function (cid) {
            const c = ctrlById.get(cid);
            return c ? c.title : cid;
        });
        if (guardNames.length) {
            card.append(V.mkEl('div', 'organism-hit-sub', 'Guards: ' + guardNames.join(', ')));
        }
        if (assessment.gapSummary) {
            card.append(V.mkEl('div', 'organism-sec-gap-line', assessment.gapSummary));
        }
    }

    /** Detected Security Controls grouped by engineering category. */
    function appendDetectedControls(controls, dark) {
        if (!controls.length) {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-tip',
                'No standard security guards (CSP, auth middleware, sanitization, path containment, or secret storage) were detected statically in production files.'));
            return;
        }
        appendSection('Detected Security Controls', controls.length, function (list) {
            controls.forEach(function (ctrl) {
                list.append(detectedControlRow(ctrl, dark));
            });
        });
    }

    function detectedControlRow(ctrl, dark) {
        const cMeta = categoryMeta(ctrl);
        const col = metaColor(cMeta, dark);
        const btn = V.mkButton('', function () {
            V.selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
        }, 'organism-hotspot-row');
        btn.style.borderLeftColor = col;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', cMeta.icon + ' ' + ctrl.title));
        top.append(tinted(V.mkEl('span', 'organism-mini-badge', cMeta.label), col));
        btn.append(top);
        btn.append(V.mkEl('div', 'organism-hit-sub', 'Mitigates: ' + ctrl.threatMitigated));
        const foot = V.mkEl('div', 'organism-hit-sub',
            (ctrl.moduleIds || []).length + ' modules · ' + (ctrl.evidence || []).length + ' code sites');
        btn.append(foot);
        return btn;
    }

    /** The hero card of one boundary or control: a tinted kind pill over its title. */
    function pillHero(pillText, color, title) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = color;
        const head = V.mkEl('div', 'organism-sel-head');
        head.append(tinted(V.mkEl('span', 'organism-kind-pill', pillText), color));
        hero.append(head);
        hero.append(V.mkEl('h4', '', title));
        return hero;
    }

    function backToSecurityButton(label) {
        return V.mkButton(label, function () {
            V.selection = null;
            V.setAtlasLayer('security');
        }, 'arch-btn');
    }

    /** The listed modules that the visible map holds, each one a jump to it. */
    function appendModuleRows(title, moduleIds, color) {
        if (!moduleIds.length) return;
        appendSection(title, moduleIds.length, function (list) {
            moduleIds.forEach(function (mid) {
                const mod = V.visibleIdx.modulesById.get(mid);
                if (mod) list.append(moduleRow(mod, color));
            });
        });
    }

    function moduleRow(mod, color) {
        const btn = V.mkButton('', function () {
            V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
        }, 'organism-hotspot-row');
        if (color) btn.style.borderLeftColor = color;
        btn.append(V.mkEl('span', 'organism-hit-title', mod.name), V.mkEl('div', 'organism-hit-sub', mod.modulePath || mod.id));
        return btn;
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
        V.inspectorBody.append(boundaryHero(assessment, dark));
        V.inspectorBody.append(boundaryActions(assessment));
        appendActiveGuards(assessment, (sec && sec.controls) || [], dark, snapId);
        appendModuleRows('Connected Modules at Boundary', assessment.connectedModuleIds || []);
    }

    function boundaryHero(assessment, dark) {
        const stMeta = statusMeta(assessment);
        const hero = pillHero(stMeta.icon + ' Boundary Shield · ' + stMeta.label, metaColor(stMeta, dark), assessment.peerName);
        if (assessment.gapSummary) {
            hero.append(V.mkEl('p', 'organism-sec-gap-line', assessment.gapSummary));
        } else {
            hero.append(V.mkEl('p', 'organism-hero-summary', 'Module-level hints only. Check the specific port for evidence in its handler.'));
        }
        return hero;
    }

    function boundaryActions(assessment) {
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
        actions.append(backToSecurityButton('← All Security'));
        return actions;
    }

    function appendActiveGuards(assessment, controls, dark, snapId) {
        const ctrlMap = controlsById(controls);
        const activeControls = (assessment.controlIds || []).map(function (id) { return ctrlMap.get(id); }).filter(Boolean);
        if (!activeControls.length) return;
        const section = V.mkSection('Active Guards on This Boundary', activeControls.length, true);
        activeControls.forEach(function (ctrl) {
            section.body.append(guardCard(ctrl, dark, snapId));
        });
        V.inspectorBody.append(section.details);
    }

    function guardCard(ctrl, dark, snapId) {
        const cMeta = categoryMeta(ctrl);
        const card = V.mkEl('div', 'organism-evidence-card');
        card.style.borderLeft = '3px solid ' + metaColor(cMeta, dark);
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkButton(cMeta.icon + ' ' + ctrl.title, function () {
            V.selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
        }, 'arch-link organism-file-name'));
        top.append(V.mkEl('span', 'organism-mini-badge', cMeta.label));
        card.append(top, V.mkEl('div', 'organism-hit-sub', 'Blocks: ' + ctrl.threatMitigated));
        const firstEv = ctrl.evidence && ctrl.evidence[0];
        if (firstEv) {
            card.append(evidenceLink(firstEv, firstEv.filePath, snapId));
        }
        return card;
    }

    /** A link to the line of a piece of evidence, under the given path label. */
    function evidenceLink(ev, pathLabel, snapId) {
        return V.mkButton(pathLabel + ':' + (ev.line || 1), function () {
            V.openSource(ev.filePath, ev.line || 1, undefined, snapId);
        }, 'arch-link organism-evidence-link');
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
        const cMeta = categoryMeta(ctrl);
        const col = metaColor(cMeta, dark);

        const hero = pillHero(cMeta.icon + ' ' + cMeta.label, col, ctrl.title);
        hero.append(V.mkEl('p', 'organism-hero-summary', ctrl.summary || ''));
        V.inspectorBody.append(hero);
        V.whyHere(M.edgeFacts(ctrl, V.visibleIdx));

        V.inspectorBody.append(threatBox(ctrl, col));
        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(backToSecurityButton('← Security Overview'));
        V.inspectorBody.append(actions);

        appendModuleRows('Enforcing Modules', ctrl.moduleIds || [], col);
        appendEvidence(ctrl.evidence || [], snapId);
    }

    function threatBox(ctrl, color) {
        const box = V.mkEl('div', 'organism-format-box');
        box.style.borderColor = color;
        box.append(V.mkEl('span', 'organism-format-label', 'Threat Mitigated'));
        box.append(V.mkEl('div', 'organism-format-value', ctrl.threatMitigated || 'External access protection'));
        return box;
    }

    function appendEvidence(evidence, snapId) {
        if (!evidence.length) return;
        const section = V.mkSection('Source Code Evidence', evidence.length, true);
        evidence.forEach(function (ev) {
            const card = V.mkEl('div', 'organism-evidence-card');
            card.append(evidenceLink(ev, ev.filePath || '', snapId));
            if (ev.snippet) card.append(V.mkEl('code', 'organism-snippet', ev.snippet));
            section.body.append(card);
        });
        V.inspectorBody.append(section.details);
    }
})(window['MVOrganismView'], window['MVOrganism']);
