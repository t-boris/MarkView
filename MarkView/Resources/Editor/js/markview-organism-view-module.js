// Code Organism view: the inspector page of a module, its header, actions and revision diff.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderModuleInspector = renderModuleInspector;

    /**
     * What every section of the module page reads about the module being inspected.
     * @typedef {{ mod: any, snapId: string|null, dark: boolean, anatomy: any, oa: any, sysPal: any,
     *     metrics: any, files: any[], fns: any[] }} ModulePage
     */

    /**
     * Rich Module Inspector: KPI strip, traffic balance, language mix, isolation,
     * external I/O cards, grouped incoming/outgoing channels, live flows, and interactive file/function explorer.
     * @param {any} mod
     * @param {string|null} snapId
     */
    function renderModuleInspector(mod, snapId) {
        if (!mod || !V.visibleIdx) return;
        const page = modulePage(mod, snapId);
        appendHero(page);
        appendActionRow(page);
        appendRevisionDiffCard(page);
        V.appendKpiGrid(page);
        V.appendProfileCard(page);
        V.appendModuleInterfaces(page);
        V.appendModuleSecurity(page);
        V.appendModuleExchanges(page);
        V.appendModuleConnections(page, 'Incoming Connections', page.metrics.inVessels, 'in');
        V.appendModuleConnections(page, 'Outgoing Connections', page.metrics.outVessels, 'out');
        V.appendModuleFlows(page);
        V.appendModuleEntryPoints(page);
        V.appendModuleFiles(page);
        V.appendModuleFunctions(page);
    }

    /**
     * @param {any} mod
     * @param {string|null} snapId
     * @returns {ModulePage}
     */
    function modulePage(mod, snapId) {
        const dark = V.isDark();
        const anatomy = V.visibleModel && V.visibleModel.anatomy;
        const oa = (anatomy && anatomy.organs && anatomy.organs[mod.id]) || null;
        const sysPal = oa ? M.systemPalette(oa.system, dark) : M.languagePalette(mod.primaryLanguage, dark);
        const metrics = M.computeModuleMetrics(mod, V.visibleModel, V.visibleIdx);
        const files = V.visibleIdx.filesByModule.get(mod.id) || [];
        const fns = V.visibleIdx.functionsByModule.get(mod.id) || [];
        return { mod, snapId, dark, anatomy, oa, sysPal, metrics, files, fns };
    }

    /** @param {ModulePage} page */
    function heroPillText(page) {
        const { mod, oa, sysPal } = page;
        if (!oa) return 'Module · ' + (mod.primaryLanguage || 'source');
        return (sysPal.icon ? sysPal.icon + ' ' : '') + sysPal.label + (oa.organRole ? ' · ' + oa.organRole : '');
    }

    /** Hero header card, followed by why the module is shown. @param {ModulePage} page */
    function appendHero(page) {
        const { mod, oa, sysPal, files, fns } = page;
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = sysPal.membrane;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', heroPillText(page));
        pill.style.borderColor = sysPal.membrane;
        pill.style.color = sysPal.membrane;
        head.append(pill);
        hero.append(head);
        hero.append(V.mkEl('h4', '', mod.name));
        hero.append(V.mkEl('div', 'arch-path', mod.modulePath || mod.id));
        if (!fns.length) hero.append(V.mkEl('p', 'organism-hit-sub', files.length ?
            'File precision · no functions resolved in this module.' : 'Module precision · no indexed files.'));
        if (oa && oa.anatomicalZone) {
            hero.append(V.mkEl('div', 'organism-hit-sub', M.zoneDisplayLabel(oa.anatomicalZone)));
        }
        V.inspectorBody.append(hero);
        V.whyHere([M.fact(mod.modulePath, { moduleId: mod.id }, 'module'), ...files.map(f => M.fact(f.filePath, f, 'file'))]);
    }

    /** Quick actions: Enter Inside, Peel Shell, Center, Isolate Neighbors and Open Source. @param {ModulePage} page */
    function appendActionRow(page) {
        const { mod } = page;
        const actionRow = V.mkEl('div', 'organism-action-row');
        actionRow.append(V.exploreButton({ label: mod.name, moduleId: mod.id, precision: 'module' }));
        const isIso = Boolean(V.neighborFocus && V.neighborFocus.kind === 'module' && V.neighborFocus.id === mod.id);
        const isInsideHere = V.shellMode === 'inside' && V.drillLevel === 'module' && V.insideModuleId === mod.id;
        const isPeelHere = V.shellMode === 'peel';

        actionRow.append(insideButton(mod, isInsideHere));
        actionRow.append(isInsideHere ? shellOutlineButton() : peelButton(isPeelHere));
        actionRow.append(centerButton(mod, isInsideHere));
        actionRow.append(isolateButton(mod, isIso));
        appendSourceButton(actionRow, page);
        V.inspectorBody.append(actionRow);
    }

    function insideButton(mod, isInsideHere) {
        const button = V.mkButton(isInsideHere ? '✕ Exit Inside' : '◎ Enter Inside', function () {
            if (isInsideHere) V.setShellMode('shell', { fitAfterExit: true });
            else V.setShellMode('inside', { moduleId: mod.id, openInspector: true });
        }, 'arch-btn ' + (isInsideHere ? 'on' : 'organism-primary-btn'),
        isInsideHere ? 'Return to full system view (Shortcut: Esc or I)' : 'Center this module as primary subject and inspect only its expanded inner files & functions (Shortcut: I)');
        button.dataset.organismControl = 'inspector-enter-inside';
        return button;
    }

    function shellOutlineButton() {
        return V.mkButton(V.showSoloShell ? '◉ Shell Outline' : '◯ Shell Outline', function () {
            V.showSoloShell = !V.showSoloShell;
            V.syncShellModeUI();
            if (V.sceneApi && typeof V.sceneApi.setShellMode === 'function') {
                V.sceneApi.setShellMode('inside', V.insideModuleId, V.showSoloShell, V.currentDrillTarget());
            }
            V.renderInspector();
        }, 'arch-btn' + (V.showSoloShell ? ' on' : ''), 'Toggle translucent outer shell contour around this module while keeping interior clickable');
    }

    function peelButton(isPeelHere) {
        const button = V.mkButton(isPeelHere ? '◯ Show Shell' : '⊘ Peel Shell', function () {
            V.setShellMode(isPeelHere ? 'shell' : 'peel');
        }, 'arch-btn' + (isPeelHere ? ' on' : ''), 'Remove outer shell & this module’s membrane while keeping surrounding context visible (Shortcut: P)');
        button.dataset.organismControl = 'inspector-peel-shell';
        return button;
    }

    function centerButton(mod, isInsideHere) {
        return V.mkButton('⌖ Center', function () {
            if (isInsideHere && V.sceneApi && V.sceneApi.focusInsideModule) V.sceneApi.focusInsideModule(mod.id);
            else if (V.sceneApi) V.sceneApi.focusModule(mod.id);
        }, 'arch-btn', 'Center 3D camera on this module');
    }

    function isolateButton(mod, isIso) {
        return V.mkButton(isIso ? '◎ Show All' : '◎ Isolate', function () {
            V.setNeighborFocus(isIso ? null : { kind: 'module', id: mod.id });
        }, 'arch-btn' + (isIso ? ' on' : ''), 'Isolate this module and its direct incoming/outgoing neighbors');
    }

    /**
     * @param {HTMLElement} actionRow
     * @param {ModulePage} page
     */
    function appendSourceButton(actionRow, page) {
        const { mod, snapId, metrics } = page;
        const primaryEp = (mod.entryPoints || [])[0];
        const primaryFile = metrics.largestFiles[0];
        if (!primaryEp && !primaryFile) return;
        actionRow.append(V.mkButton('Source ↗', function () {
            if (primaryEp) V.openSource(primaryEp.filePath, primaryEp.line || 1, undefined, snapId);
            else if (primaryFile) V.openSource(primaryFile.filePath, (primaryFile.sourceLocation && primaryFile.sourceLocation.line) || 1, undefined, snapId);
        }, 'arch-btn', 'Open main entry or largest file in editor'));
    }

    /** Per-module revision diff summary when comparing two revisions (DEC-020). @param {ModulePage} page */
    function appendRevisionDiffCard(page) {
        const stForDiff = V.currentState();
        const activeDiff = stForDiff && stForDiff.revisionDiff;
        if (!activeDiff) return;
        const diffIdx = M.indexRevisionDiff(activeDiff);
        const mDiff = diffIdx.byModuleId.get(page.mod.id);
        if (!mDiff) return;
        const dm = M.DIFF_STATUS_META[mDiff.status] || M.DIFF_STATUS_META.unchanged;
        const color = page.dark ? dm.colorDark : dm.colorLight;
        const card = V.mkEl('div', 'organism-diff-card');
        card.style.borderLeftColor = color;
        card.append(diffCardHead(activeDiff, mDiff, dm, color));
        appendDiffFiles(card, activeDiff, mDiff, page.snapId);
        V.inspectorBody.append(card);
    }

    function diffCardHead(activeDiff, mDiff, dm, color) {
        const head = V.mkEl('div', 'organism-hit-top');
        head.append(V.mkEl('span', 'organism-hit-title', '⇄ vs ' + activeDiff.baseLabel));
        const delta = mDiff.locDelta ? (' · ' + (mDiff.locDelta > 0 ? '+' : '') + mDiff.locDelta + ' LOC') : '';
        const badge = V.mkEl('span', 'organism-mini-badge', dm.icon + ' ' + dm.label + delta);
        badge.style.borderColor = color;
        badge.style.color = color;
        head.append(badge);
        return head;
    }

    function appendDiffFiles(card, activeDiff, mDiff, snapId) {
        const added = mDiff.addedFiles || [];
        const modified = mDiff.modifiedFiles || [];
        const removed = mDiff.removedFiles || [];
        if (!added.length && !modified.length && !removed.length) {
            card.append(V.mkEl('div', 'organism-hit-sub', 'No file changes in this module compared to ' + activeDiff.baseLabel + '.'));
            return;
        }
        const list = V.mkEl('div', 'organism-diff-file-list');
        added.forEach(function (fp) {
            list.append(diffFileButton(fp, { text: '+ ' + fileName(fp), sourceId: snapId, kind: 'is-added', title: 'Open added file ' + fp }));
        });
        modified.forEach(function (fp) {
            list.append(diffFileButton(fp, { text: '~ ' + fileName(fp), sourceId: snapId, kind: 'is-modified', title: 'Open modified file ' + fp }));
        });
        removed.forEach(function (fp) {
            list.append(diffFileButton(fp, { text: '− ' + fileName(fp) + ' (base)', sourceId: 'commit:' + activeDiff.baseRevision,
                kind: 'is-removed', title: 'Open removed file from ' + activeDiff.baseLabel }));
        });
        card.append(list);
    }

    function fileName(filePath) {
        return filePath.split('/').pop() || filePath;
    }

    /**
     * @param {string} filePath
     * @param {{ text: string, sourceId: string|null, kind: string, title: string }} look how the file changed
     */
    function diffFileButton(filePath, look) {
        return V.mkButton(look.text, function () {
            V.openSource(filePath, 1, undefined, look.sourceId);
        }, 'arch-link organism-diff-file-btn ' + look.kind, look.title);
    }
})(window['MVOrganismView'], window['MVOrganism']);
