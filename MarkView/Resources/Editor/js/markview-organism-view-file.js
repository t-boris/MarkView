// Code Organism view: the inspector pages of a file, a function and an entry point.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderFileInspector = renderFileInspector;
    V.renderFunctionInspector = renderFunctionInspector;
    V.renderEntryPointInspector = renderEntryPointInspector;

    /**
     * What every section of the file page reads about the file being inspected.
     * @typedef {{ file: any, snapId: string|null, dark: boolean, lp: any, parentMod: any, fns: any[], deps: any[] }} FilePage
     */

    /**
     * Rich File Inspector with breadcrumb, KPIs, imports/usages, and functions.
     * @param {any} file
     * @param {string|null} snapId
     */
    function renderFileInspector(file, snapId) {
        if (!file || !V.visibleIdx) return;
        const page = filePage(file, snapId);
        appendFileHero(page);
        appendFileKpis(page);
        appendFileActions(page);
        V.renderMessageLinks(site => site.fileId === file.id);
        appendFileRoles(page);
        appendFileRevisionDiff(page);
        appendFileInterfaces(page);
        appendFileFunctions(page);
        appendFileDependencies(page);
    }

    /**
     * @param {any} file
     * @param {string|null} snapId
     * @returns {FilePage}
     */
    function filePage(file, snapId) {
        const dark = V.isDark();
        const lp = M.languagePalette(file.language, dark);
        const parentMod = V.visibleIdx.modulesById.get(file.moduleId);
        const fns = V.visibleIdx.functionsByFile.get(file.id) || [];
        const deps = (V.visibleModel && V.visibleModel.fileDependencies || []).filter(function (d) {
            return d.sourceFileId === file.id || d.targetFileId === file.id;
        });
        return { file, snapId, dark, lp, parentMod, fns, deps };
    }

    /** Hero header card. @param {FilePage} page */
    function appendFileHero(page) {
        const { file, lp, parentMod } = page;
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = lp.membrane;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', 'File · ' + lp.label);
        pill.style.borderColor = lp.membrane;
        pill.style.color = lp.membrane;
        head.append(pill);
        if (parentMod) {
            head.append(V.mkButton('↑ ' + parentMod.name, function () {
                V.selectAndInspect({ kind: 'module', id: parentMod.id, item: parentMod }, { focusCamera: true });
            }, 'arch-btn organism-btn-xs'));
        }
        hero.append(head);
        hero.append(V.mkEl('h4', '', file.name));
        hero.append(V.mkEl('div', 'arch-path', file.filePath));
        if (file.precision !== 'filesAndFunctions') hero.append(V.mkEl('p', 'organism-hit-sub',
            'File precision · function roles and execution are unknown.'));
        hero.append(V.exploreButton({ label: file.name, source: file.sourceLocation, moduleId: file.moduleId, precision: 'file' }));
        V.inspectorBody.append(hero);
    }

    /** @param {FilePage} page */
    function appendFileKpis(page) {
        const { file, dark, lp, parentMod, fns, deps } = page;
        const modShare = parentMod && parentMod.loc ? Math.max(1, Math.round(((file.loc || 0) / parentMod.loc) * 100)) : 100;
        V.inspectorBody.append(V.kpiGrid([
            { label: 'Lines', value: M.formatCompactNumber(file.loc || 0), sub: modShare + '% mod', color: lp.membrane },
            { label: 'Functions', value: String(fns.length), sub: file.precision === 'filesAndFunctions' ? 'parsed' : 'file-only', color: dark ? '#38d9ff' : '#0c8ab8' },
            { label: 'File Links', value: String(deps.length), sub: 'in + out', color: dark ? '#ff4d7d' : '#d12655' }
        ]));
    }

    /** Enter or leave the file, open its source and center the camera on it. @param {FilePage} page */
    function appendFileActions(page) {
        const { file, snapId, parentMod } = page;
        const actions = V.mkEl('div', 'organism-action-row');
        const isInsideThisFile = V.shellMode === 'inside' && V.drillLevel === 'file' && V.insideFileId === file.id;
        actions.append(V.mkButton(isInsideThisFile ? '↑ Up to Module' : '◎ Enter File', function () {
            if (isInsideThisFile && parentMod) V.enterDrillLevel('module', { moduleId: parentMod.id });
            else V.enterDrillLevel('file', { moduleId: file.moduleId, fileId: file.id });
        }, 'arch-btn ' + (isInsideThisFile ? 'on' : 'organism-primary-btn'), 'Dive inside this file to inspect all functions and file interfaces in 3D'));
        actions.append(V.mkButton('Open Source ↗', function () {
            V.openSource(file.filePath, (file.sourceLocation && file.sourceLocation.line) || 1, file.sourceLocation && file.sourceLocation.endLine, snapId);
        }, 'arch-btn'));
        actions.append(V.mkButton('⌖ Center', function () {
            centerOnFile(file, isInsideThisFile);
        }, 'arch-btn'));
        V.inspectorBody.append(actions);
    }

    /**
     * @param {any} file
     * @param {boolean} isInsideThisFile
     */
    function centerOnFile(file, isInsideThisFile) {
        if (isInsideThisFile && V.sceneApi && V.sceneApi.focusDrillTarget) V.sceneApi.focusDrillTarget();
        else if (V.sceneApi && V.sceneApi.focusFile) V.sceneApi.focusFile(file.id);
    }

    /** Why the file is shown, and the roles its code plays in each home organ. @param {FilePage} page */
    function appendFileRoles(page) {
        const { file } = page;
        const contributions = roleContributions(file);
        const roles = contributions.flatMap(c => c.roles);
        V.whyHere([M.fact(file.filePath, file, 'file'), ...roles.flatMap(r => r.facts)]);
        if (!roles.length) return;
        const sites = V.mkSection('Roles in this file', roles.length, true);
        for (const item of contributions) {
            if (!item.roles.length) continue;
            if (contributions.length > 1) sites.body.append(V.mkEl('strong', '', item.group.name));
            V.roleRows(sites.body, item.roles, item.group.id);
        }
        V.inspectorBody.append(sites.details);
    }

    /** @param {any} file */
    function roleContributions(file) {
        const homes = new Set([V.organOfModule(file.moduleId)]);
        for (const fn of V.visibleIdx.functionsByFile.get(file.id) || []) homes.add(V.organOfModule(file.moduleId, fn.id));
        return Array.from(homes).filter(Boolean).map(group => ({
            group, roles: M.atlasAnatomy(V.visibleModel, V.visibleIdx, group).roles.filter(r => r.site.filePath === file.filePath)
        }));
    }

    /** The revision diff being compared, if any. */
    function activeRevisionDiff() {
        const state = V.currentState();
        return state && state.revisionDiff;
    }

    /**
     * A diff card with its title and a status badge.
     * @param {string} title
     * @param {string} badge
     * @param {string} color
     */
    function diffCard(title, badge, color) {
        const card = V.mkEl('div', 'organism-diff-card');
        card.style.borderLeftColor = color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', title));
        const mark = V.mkEl('span', 'organism-mini-badge', badge);
        mark.style.borderColor = color;
        mark.style.color = color;
        top.append(mark);
        card.append(top);
        return card;
    }

    /** File Revision Diff summary (Green added / Yellow modified / Red removed functions, DEC-021). @param {FilePage} page */
    function appendFileRevisionDiff(page) {
        const { file, dark } = page;
        const diff = activeRevisionDiff();
        if (!diff) return;
        const dIdx = M.indexRevisionDiff(diff);
        const fDiff = dIdx.byFileId.get(file.id) || dIdx.byFilePath.get(file.filePath);
        if (!fDiff) return;
        const dm = M.DIFF_STATUS_META[fDiff.status] || M.DIFF_STATUS_META.unchanged;
        const delta = fDiff.locDelta ? (' · ' + (fDiff.locDelta > 0 ? '+' : '') + fDiff.locDelta + ' LOC') : '';
        const card = diffCard('⇄ File vs ' + diff.baseLabel, dm.icon + ' ' + dm.label + delta, dark ? dm.colorDark : dm.colorLight);
        const changedFns = (fDiff.functions || []).filter(function (x) { return x.status !== 'unchanged'; });
        if (changedFns.length) card.append(changedFunctionList(page, diff, changedFns));
        V.inspectorBody.append(card);
    }

    /**
     * @param {FilePage} page
     * @param {any} diff
     * @param {any[]} changedFns
     */
    function changedFunctionList(page, diff, changedFns) {
        const list = V.mkEl('div', 'organism-diff-file-list');
        changedFns.forEach(function (fd) {
            list.append(changedFunctionButton(page, diff, fd));
        });
        return list;
    }

    /**
     * A removed function opens in the base revision, any other one in the snapshot being shown.
     * @param {FilePage} page
     * @param {any} diff
     * @param {any} fd
     */
    function changedFunctionButton(page, diff, fd) {
        const { file, snapId } = page;
        const fdm = M.DIFF_STATUS_META[fd.status] || M.DIFF_STATUS_META.modified;
        const label = fdm.icon + ' ƒ ' + (fd.qualifiedName || fd.name) + (fd.lineAfter ? (' :' + fd.lineAfter) : '');
        return V.mkButton(label, function () {
            if (fd.status === 'removed') {
                V.openSource(file.filePath, fd.lineBefore || 1, undefined, 'commit:' + diff.baseRevision);
            } else {
                V.openSource(file.filePath, fd.lineAfter || 1, undefined, snapId);
            }
        }, 'arch-link organism-diff-file-btn is-' + fd.status);
    }

    /** Active File Shell Interfaces (DEC-021). @param {FilePage} page */
    function appendFileInterfaces(page) {
        const { file, dark } = page;
        const filePorts = M.collectUnitInterfaces(V.visibleModel, V.visibleIdx, 'file', file.id, dark);
        if (!filePorts.length) return;
        const section = V.mkSection('◎ File Shell Interfaces', filePorts.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        filePorts.forEach(function (port) {
            list.append(interfaceRow(port));
        });
        section.body.append(list);
        V.inspectorBody.append(section.details);
    }

    /** @param {any} port */
    function interfaceRow(port) {
        const btn = V.mkButton('', function () {
            V.selectAndInspect({ kind: 'shellInterface', id: port.id, item: port }, { focusCamera: true });
        }, 'organism-hotspot-row');
        btn.style.borderLeftColor = port.color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', port.title));
        top.append(V.mkEl('span', 'organism-mini-badge', port.protocolLabel));
        btn.append(top, V.mkEl('div', 'organism-hit-sub', port.subtitle));
        return btn;
    }

    /** The functions of the file grouped by their enclosing type. @param {FilePage} page */
    function appendFileFunctions(page) {
        const { file, fns } = page;
        if (fns.length) {
            const section = V.mkSection('Functions in File', fns.length, true);
            functionsByType(fns).forEach(function (group, typeName) {
                section.body.append(V.mkEl('div', 'organism-type-head', typeName));
                group.forEach(function (fn) {
                    section.body.append(functionRow(page, fn));
                });
            });
            V.inspectorBody.append(section.details);
        } else if (file.precision === 'filesOnly') {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted', 'This language is analyzed at file-level precision.'));
        }
    }

    /**
     * @param {any[]} fns
     * @returns {Map<string, any[]>}
     */
    function functionsByType(fns) {
        /** @type {Map<string, any[]>} */
        const byType = new Map();
        fns.forEach(function (fn) {
            const key = fn.enclosingType || 'Top-level';
            let group = byType.get(key);
            if (!group) { group = []; byType.set(key, group); }
            group.push(fn);
        });
        return byType;
    }

    /**
     * @param {FilePage} page
     * @param {any} fn
     */
    function functionRow(page, fn) {
        const { file, snapId } = page;
        const line = fn.sourceLocation && fn.sourceLocation.line;
        const row = V.mkEl('div', 'organism-item-row');
        const selBtn = V.mkButton((fn.isEntryPoint ? '◎ ' : '') + fn.name + (line ? ' :' + line : ''), function () {
            V.selectAndInspect({ kind: 'function', id: fn.id, item: fn }, { focusCamera: false });
        }, 'arch-link');
        const btnTools = V.mkEl('div', 'organism-inline-tools');
        const diveFnBtn = V.mkButton('◎ Focus', function () {
            V.enterDrillLevel('function', { moduleId: file.moduleId, fileId: file.id, functionId: fn.id });
        }, 'arch-btn organism-btn-xs', 'Drill down to focus this function inside the file');
        const openBtn = V.mkButton('Open', function () {
            V.openSource(fn.filePath, line, fn.sourceLocation && fn.sourceLocation.endLine, snapId);
        }, 'arch-btn organism-btn-xs');
        btnTools.append(diveFnBtn, openBtn);
        row.append(selBtn, btnTools);
        return row;
    }

    /** @param {FilePage} page */
    function appendFileDependencies(page) {
        const { deps } = page;
        if (!deps.length) return;
        const section = V.mkSection('File Dependencies', deps.length, true);
        const list = V.mkEl('div', 'organism-card-list');
        deps.forEach(function (d) {
            list.append(dependencyRow(page.file, d));
        });
        section.body.append(list);
        V.inspectorBody.append(section.details);
    }

    /**
     * @param {any} file
     * @param {any} d a file dependency with `file` at one end
     */
    function dependencyRow(file, d) {
        const isOut = d.sourceFileId === file.id;
        const otherId = isOut ? d.targetFileId : d.sourceFileId;
        const other = V.visibleIdx.filesById.get(otherId);
        const row = V.mkEl('div', 'organism-item-row');
        const peerBtn = V.mkButton((isOut ? '→ ' : '← ') + (other ? other.name : otherId) + (d.confidence === 'inferred' ? ' [inferred]' : ''), function () {
            if (other) V.selectAndInspect({ kind: 'file', id: other.id, item: other }, { focusCamera: true });
        }, 'arch-link');
        const evBtn = V.mkButton('Lines', function () {
            V.selectAndInspect({ kind: 'fileDependency', id: d.id, item: d }, { focusCamera: false });
        }, 'arch-btn organism-btn-xs');
        row.append(peerBtn, evBtn);
        return row;
    }

    /**
     * What every section of the function page reads about the function being inspected.
     * @typedef {{ fn: any, snapId: string|null, dark: boolean, lp: any, parentFile: any, parentMod: any,
     *     line: number|undefined, endLine: number|undefined }} FunctionPage
     */

    /**
     * Rich Function Inspector.
     * @param {any} fn
     * @param {string|null} snapId
     */
    function renderFunctionInspector(fn, snapId) {
        if (!fn || !V.visibleIdx) return;
        const page = functionPage(fn, snapId);
        appendFunctionHero(page);
        appendFunctionFacts(page);
        appendFunctionActions(page);
        V.renderMessageLinks(site => site.functionId === fn.id || site.code?.handlerId === fn.id);
        appendFunctionRevisionDiff(page);
    }

    /**
     * @param {any} fn
     * @param {string|null} snapId
     * @returns {FunctionPage}
     */
    function functionPage(fn, snapId) {
        const dark = V.isDark();
        const lp = M.languagePalette(fn.language, dark);
        const parentFile = V.visibleIdx.filesById.get(fn.fileId);
        const parentMod = parentFile ? V.visibleIdx.modulesById.get(parentFile.moduleId) : null;
        const line = fn.sourceLocation && fn.sourceLocation.line;
        const endLine = fn.sourceLocation && fn.sourceLocation.endLine;
        return { fn, snapId, dark, lp, parentFile, parentMod, line, endLine };
    }

    /** Hero header card, followed by why the function is shown. @param {FunctionPage} page */
    function appendFunctionHero(page) {
        const { fn, lp, parentFile, line, endLine } = page;
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = lp.rim;
        const head = V.mkEl('div', 'organism-sel-head');
        head.append(V.mkEl('span', 'organism-kind-pill', fn.isEntryPoint ? '◎ Entry Function' : 'Function'));
        if (parentFile) {
            head.append(V.mkButton('↑ ' + parentFile.name, function () {
                V.selectAndInspect({ kind: 'file', id: parentFile.id, item: parentFile }, { focusCamera: true });
            }, 'arch-btn organism-btn-xs'));
        }
        hero.append(head);
        hero.append(V.mkEl('h4', '', fn.qualifiedName || fn.name));
        hero.append(V.mkEl('div', 'arch-path', fn.filePath + (line ? ':' + line + (endLine ? '-' + endLine : '') : '')));
        V.inspectorBody.append(hero);
        V.whyHere([M.symbol(fn)]);
        hero.append(V.exploreButton({ label: fn.qualifiedName || fn.name, fnId: fn.id, source: fn.sourceLocation }));
    }

    /** @param {FunctionPage} page */
    function appendFunctionFacts(page) {
        const { fn, lp, parentMod, line, endLine } = page;
        V.inspectorBody.append(V.kpiGrid([
            { label: 'Lines', value: String(fn.loc || 0), color: lp.membrane },
            { label: 'Language', value: lp.label, color: lp.rim },
            { label: 'Line #', value: String(line || 1), sub: endLine ? ('to ' + endLine) : '' }
        ]));

        if (fn.enclosingType) V.inspectorBody.append(V.factRow('Enclosing type', fn.enclosingType));
        if (parentMod) V.inspectorBody.append(V.factRow('Module', parentMod.name));
        if (fn.isEntryPoint) V.inspectorBody.append(V.factRow('Entry point', 'Yes'));
    }

    /** @param {FunctionPage} page */
    function appendFunctionActions(page) {
        const { fn, snapId, parentMod, line, endLine } = page;
        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('Open Code at Line ' + (line || 1) + ' ↗', function () {
            V.openSource(fn.filePath, line || 1, endLine, snapId);
        }, 'arch-btn organism-primary-btn'));
        actions.append(functionFocusButton(page));
        if (parentMod) {
            actions.append(V.mkButton('Inspect Module', function () {
                V.selectAndInspect({ kind: 'module', id: parentMod.id, item: parentMod }, { focusCamera: true });
            }, 'arch-btn'));
        }
        V.inspectorBody.append(actions);
    }

    /** Focuses the function, or goes back up to its file when it is focused already. @param {FunctionPage} page */
    function functionFocusButton(page) {
        const { fn, parentFile } = page;
        const isFocusedHere = V.shellMode === 'inside' && V.drillLevel === 'function' && V.insideFunctionId === fn.id;
        return V.mkButton(isFocusedHere ? '↑ Up to File' : '◎ Focus Function', function () {
            if (isFocusedHere && parentFile) V.enterDrillLevel('file', { moduleId: parentFile.moduleId, fileId: parentFile.id });
            else if (parentFile) V.enterDrillLevel('function', { moduleId: parentFile.moduleId, fileId: parentFile.id, functionId: fn.id });
        }, 'arch-btn' + (isFocusedHere ? ' on' : ''));
    }

    /** Function Revision Diff card when comparing revisions (DEC-021). @param {FunctionPage} page */
    function appendFunctionRevisionDiff(page) {
        const { fn, dark } = page;
        const diff = activeRevisionDiff();
        if (!diff) return;
        const fnDiff = M.indexRevisionDiff(diff).byFunctionId.get(fn.id);
        if (!fnDiff || fnDiff.status === 'unchanged') return;
        const dm = M.DIFF_STATUS_META[fnDiff.status];
        const delta = fnDiff.locDelta ? (' · ' + (fnDiff.locDelta > 0 ? '+' : '') + fnDiff.locDelta + 'L') : '';
        const card = diffCard('⇄ vs ' + diff.baseLabel, dm.icon + ' ' + dm.label + delta, dark ? dm.colorDark : dm.colorLight);
        if (fnDiff.lineBefore) {
            card.append(V.mkButton('Compare with Base Version (Line ' + fnDiff.lineBefore + ') ↗', function () {
                V.openSource(fn.filePath, fnDiff.lineBefore, undefined, 'commit:' + diff.baseRevision);
            }, 'arch-link organism-diff-file-btn'));
        }
        V.inspectorBody.append(card);
    }

    /**
     * @param {any} ep
     * @param {string|null} snapId
     */
    function renderEntryPointInspector(ep, snapId) {
        if (!ep) return;
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.append(V.mkEl('span', 'organism-kind-pill', '◎ Entry Point · ' + (ep.kind || 'entry')));
        hero.append(V.mkEl('h4', '', ep.name || 'Entry point'));
        hero.append(V.mkEl('div', 'arch-path', (ep.filePath || '') + (ep.line ? ':' + ep.line : '')));
        V.inspectorBody.append(hero);
        V.whyHere([M.fact(ep.name, ep)]);
        const row = V.mkEl('div', 'organism-action-row');
        row.append(V.exploreButton({ label: ep.name, fnId: ep.functionId, source: ep, moduleId: ep.moduleId }));
        if (ep.moduleId) {
            row.append(V.mkButton('⚡ Trace Signal', function () {
                V.stimulateTarget(ep.moduleId);
            }, 'arch-btn organism-primary-btn'));
        }
        row.append(V.mkButton('Open at Line ' + (ep.line || 1), function () {
            V.openSource(ep.filePath, ep.line || 1, undefined, snapId);
        }, 'arch-btn'));
        V.inspectorBody.append(row);
    }
})(window['MVOrganismView'], window['MVOrganism']);
