// Code Organism view: the interfaces, security controls and external I/O of a module page.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.appendModuleInterfaces = appendModuleInterfaces;
    V.appendModuleSecurity = appendModuleSecurity;
    V.appendModuleExchanges = appendModuleExchanges;

    /** Active shell interfaces on this module (DEC-021). @param {any} page */
    function appendModuleInterfaces(page) {
        const ports = M.collectUnitInterfaces(V.visibleModel, V.visibleIdx, 'module', page.mod.id, page.dark);
        if (!ports.length) return;
        const section = V.mkSection('◎ Active Shell Interfaces', ports.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        ports.forEach(function (port) {
            list.append(interfaceRow(port));
        });
        section.body.append(list);
        V.inspectorBody.append(section.details);
    }

    function interfaceRow(port) {
        const button = V.mkButton('', function () {
            V.selectAndInspect({ kind: 'shellInterface', id: port.id, item: port }, { focusCamera: V.shellMode === 'inside' });
        }, 'organism-hotspot-row');
        button.style.borderLeftColor = port.color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', port.title));
        const sm = M.SECURITY_STATUS_META[port.securityStatus];
        top.append(V.mkEl('span', 'organism-mini-badge', sm ? (sm.icon + ' ' + port.protocolLabel) : port.protocolLabel));
        button.append(top, V.mkEl('div', 'organism-hit-sub', port.subtitle));
        return button;
    }

    /** Security controls and boundary protection summary on this module (DEC-019). @param {any} page */
    function appendModuleSecurity(page) {
        const security = M.securityControlsForModule(V.visibleModel, page.mod.id);
        if (!security.controls.length && !security.assessments.some(function (a) { return a.status !== 'protected'; })) return;
        const section = V.mkSection('🛡 Security Controls', security.controls.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        security.assessments.filter(function (a) { return a.status !== 'protected'; }).forEach(function (a) {
            list.append(assessmentRow(a, page.dark));
        });
        security.controls.forEach(function (ctrl) {
            list.append(controlRow(ctrl, page.dark));
        });
        section.body.append(list);
        V.inspectorBody.append(section.details);
    }

    function assessmentRow(assessment, dark) {
        const meta = M.SECURITY_STATUS_META[assessment.status] || M.SECURITY_STATUS_META.partial;
        const color = dark ? meta.colorDark : meta.colorLight;
        const warn = V.mkButton('', function () {
            V.selectAndInspect({ kind: 'securityBoundary', id: assessment.exchangeId, item: assessment }, { focusCamera: true });
        }, 'organism-hotspot-row');
        warn.style.borderLeftColor = color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', meta.icon + ' ' + assessment.peerName));
        const badge = V.mkEl('span', 'organism-mini-badge', meta.label);
        badge.style.borderColor = color;
        badge.style.color = color;
        top.append(badge);
        warn.append(top);
        if (assessment.gapSummary) warn.append(V.mkEl('div', 'organism-hit-sub', assessment.gapSummary));
        return warn;
    }

    function controlRow(ctrl, dark) {
        const meta = M.SECURITY_CATEGORY_META[ctrl.category] || M.SECURITY_CATEGORY_META.perimeterIsolation;
        const color = dark ? meta.colorDark : meta.colorLight;
        const button = V.mkButton('', function () {
            V.selectAndInspect({ kind: 'securityControl', id: ctrl.id, item: ctrl }, { focusCamera: false });
        }, 'organism-hotspot-row');
        button.style.borderLeftColor = color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', meta.icon + ' ' + ctrl.title));
        top.append(V.mkEl('span', 'organism-mini-badge', (ctrl.evidence || []).length + ' sites'));
        button.append(top, V.mkEl('div', 'organism-hit-sub', 'Mitigates: ' + ctrl.threatMitigated));
        return button;
    }

    /** External I/O boundaries touching this module. @param {any} page */
    function appendModuleExchanges(page) {
        const { metrics, dark } = page;
        if (!metrics.exchanges.length) return;
        const section = V.mkSection('External I/O Interfaces', metrics.exchanges.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        metrics.exchanges.forEach(function (ex) {
            list.append(exchangeCard(ex, dark));
        });
        section.body.append(list);
        V.inspectorBody.append(section.details);
    }

    function directionBadge(direction) {
        if (direction === 'inbound') return '↘ IN';
        return direction === 'outbound' ? '↗ OUT' : '⇄ I/O';
    }

    function exchangeCard(ex, dark) {
        const ps = M.protocolStyle(ex.transport, dark);
        const meta = M.peerKindMeta(ex.peerKind);
        const dirLabel = directionBadge(ex.direction);
        const card = V.mkButton('', function () {
            V.selectAndInspect({ kind: 'externalExchange', id: ex.id, item: ex }, { focusCamera: true, stimulate: true });
        }, 'organism-io-card');
        card.style.borderLeftColor = ps.color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', meta.icon + ' ' + ex.peerName));
        top.append(V.mkEl('span', 'organism-mini-badge is-' + (ex.direction || 'inbound'), dirLabel));
        card.append(top);
        if (ex.dataFormat) card.append(V.mkEl('code', 'organism-io-format', ex.dataFormat));
        return card;
    }
})(window['MVOrganismView'], window['MVOrganism']);
