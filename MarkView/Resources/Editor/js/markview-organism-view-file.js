// Code Organism view: the inspector pages of a file, a function and an entry point.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderFileInspector = renderFileInspector;
    V.renderFunctionInspector = renderFunctionInspector;
    V.renderEntryPointInspector = renderEntryPointInspector;

    /**
     * Rich File Inspector with breadcrumb, KPIs, imports/usages, and functions.
     * @param {any} file
     * @param {string|null} snapId
     */
    function renderFileInspector(file, snapId) {
        if (!file || !V.visibleIdx) return;
        const dark = V.isDark();
        const lp = M.languagePalette(file.language, dark);
        const parentMod = V.visibleIdx.modulesById.get(file.moduleId);
        const fns = V.visibleIdx.functionsByFile.get(file.id) || [];
        const deps = (V.visibleModel && V.visibleModel.fileDependencies || []).filter(function (d) {
            return d.sourceFileId === file.id || d.targetFileId === file.id;
        });
        const modShare = parentMod && parentMod.loc ? Math.max(1, Math.round(((file.loc || 0) / parentMod.loc) * 100)) : 100;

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

        V.inspectorBody.append(V.kpiGrid([
            { label: 'Lines', value: M.formatCompactNumber(file.loc || 0), sub: modShare + '% mod', color: lp.membrane },
            { label: 'Functions', value: String(fns.length), sub: file.precision === 'filesAndFunctions' ? 'parsed' : 'file-only', color: dark ? '#38d9ff' : '#0c8ab8' },
            { label: 'File Links', value: String(deps.length), sub: 'in + out', color: dark ? '#ff4d7d' : '#d12655' }
        ]));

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
            if (isInsideThisFile && V.sceneApi && V.sceneApi.focusDrillTarget) V.sceneApi.focusDrillTarget();
            else if (V.sceneApi && V.sceneApi.focusFile) V.sceneApi.focusFile(file.id);
        }, 'arch-btn'));
        V.inspectorBody.append(actions);

        V.renderMessageLinks(site => site.fileId === file.id);
        const homes = new Set([V.organOfModule(file.moduleId)]);
        for (const fn of V.visibleIdx.functionsByFile.get(file.id) || []) homes.add(V.organOfModule(file.moduleId, fn.id));
        const contributions = Array.from(homes).filter(Boolean).map(group => ({
            group, roles: M.atlasAnatomy(V.visibleModel, V.visibleIdx, group).roles.filter(r => r.site.filePath === file.filePath)
        }));
        const roles = contributions.flatMap(c => c.roles);
        V.whyHere([M.fact(file.filePath, file, 'file'), ...roles.flatMap(r => r.facts)]);
        if (roles.length) {
            const sites = V.mkSection('Roles in this file', roles.length, true);
            for (const item of contributions) {
                if (!item.roles.length) continue;
                if (contributions.length > 1) sites.body.append(V.mkEl('strong', '', item.group.name));
                V.roleRows(sites.body, item.roles, item.group.id);
            }
            V.inspectorBody.append(sites.details);
        }

        // File Revision Diff summary (Green added / Yellow modified / Red removed functions, DEC-021)
        const stFileDiff = V.currentState();
        const activeFileDiffObj = stFileDiff && stFileDiff.revisionDiff;
        if (activeFileDiffObj) {
            const dIdx = M.indexRevisionDiff(activeFileDiffObj);
            const fDiff = dIdx.byFileId.get(file.id) || dIdx.byFilePath.get(file.filePath);
            if (fDiff) {
                const dm = M.DIFF_STATUS_META[fDiff.status] || M.DIFF_STATUS_META.unchanged;
                const dCol = dark ? dm.colorDark : dm.colorLight;
                const fCard = V.mkEl('div', 'organism-diff-card');
                fCard.style.borderLeftColor = dCol;
                const fHead = V.mkEl('div', 'organism-hit-top');
                fHead.append(V.mkEl('span', 'organism-hit-title', '⇄ File vs ' + activeFileDiffObj.baseLabel));
                const fBadge = V.mkEl('span', 'organism-mini-badge', dm.icon + ' ' + dm.label + (fDiff.locDelta ? (' · ' + (fDiff.locDelta > 0 ? '+' : '') + fDiff.locDelta + ' LOC') : ''));
                fBadge.style.borderColor = dCol;
                fBadge.style.color = dCol;
                fHead.append(fBadge);
                fCard.append(fHead);
                const changedFns = (fDiff.functions || []).filter(function (x) { return x.status !== 'unchanged'; });
                if (changedFns.length) {
                    const fnL = V.mkEl('div', 'organism-diff-file-list');
                    changedFns.forEach(function (fd) {
                        const fdm = M.DIFF_STATUS_META[fd.status] || M.DIFF_STATUS_META.modified;
                        const row = V.mkButton(fdm.icon + ' ƒ ' + (fd.qualifiedName || fd.name) + (fd.lineAfter ? (' :' + fd.lineAfter) : ''), function () {
                            if (fd.status === 'removed') {
                                V.openSource(file.filePath, fd.lineBefore || 1, undefined, 'commit:' + activeFileDiffObj.baseRevision);
                            } else {
                                V.openSource(file.filePath, fd.lineAfter || 1, undefined, snapId);
                            }
                        }, 'arch-link organism-diff-file-btn is-' + fd.status);
                        fnL.append(row);
                    });
                    fCard.append(fnL);
                }
                V.inspectorBody.append(fCard);
            }
        }

        // Active File Shell Interfaces (DEC-021)
        const filePorts = M.collectUnitInterfaces(V.visibleModel, V.visibleIdx, 'file', file.id, dark);
        if (filePorts.length) {
            const pSec = V.mkSection('◎ File Shell Interfaces', filePorts.length, true);
            const pList = V.mkEl('div', 'organism-card-list');
            filePorts.forEach(function (port) {
                const btn = V.mkButton('', function () {
                    V.selectAndInspect({ kind: 'shellInterface', id: port.id, item: port }, { focusCamera: true });
                }, 'organism-hotspot-row');
                btn.style.borderLeftColor = port.color;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', port.title));
                top.append(V.mkEl('span', 'organism-mini-badge', port.protocolLabel));
                btn.append(top, V.mkEl('div', 'organism-hit-sub', port.subtitle));
                pList.append(btn);
            });
            pSec.body.append(pList);
            V.inspectorBody.append(pSec.details);
        }

        if (fns.length) {
            const sec = V.mkSection('Functions in File', fns.length, true);
            /** @type {Map<string, any[]>} */
            const byType = new Map();
            fns.forEach(function (fn) {
                const key = fn.enclosingType || 'Top-level';
                let arr = byType.get(key);
                if (!arr) { arr = []; byType.set(key, arr); }
                arr.push(fn);
            });
            byType.forEach(function (group, typeName) {
                sec.body.append(V.mkEl('div', 'organism-type-head', typeName));
                group.forEach(function (fn) {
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
                    sec.body.append(row);
                });
            });
            V.inspectorBody.append(sec.details);
        } else if (file.precision === 'filesOnly') {
            V.inspectorBody.append(V.mkEl('p', 'arch-muted', 'This language is analyzed at file-level precision.'));
        }

        if (deps.length) {
            const sec = V.mkSection('File Dependencies', deps.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            deps.forEach(function (d) {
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
                list.append(row);
            });
            sec.body.append(list);
            V.inspectorBody.append(sec.details);
        }
    }

    /**
     * Rich Function Inspector.
     * @param {any} fn
     * @param {string|null} snapId
     */
    function renderFunctionInspector(fn, snapId) {
        if (!fn || !V.visibleIdx) return;
        const dark = V.isDark();
        const lp = M.languagePalette(fn.language, dark);
        const parentFile = V.visibleIdx.filesById.get(fn.fileId);
        const parentMod = parentFile ? V.visibleIdx.modulesById.get(parentFile.moduleId) : null;
        const line = fn.sourceLocation && fn.sourceLocation.line;
        const endLine = fn.sourceLocation && fn.sourceLocation.endLine;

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

        V.inspectorBody.append(V.kpiGrid([
            { label: 'Lines', value: String(fn.loc || 0), color: lp.membrane },
            { label: 'Language', value: lp.label, color: lp.rim },
            { label: 'Line #', value: String(line || 1), sub: endLine ? ('to ' + endLine) : '' }
        ]));

        if (fn.enclosingType) V.inspectorBody.append(V.factRow('Enclosing type', fn.enclosingType));
        if (parentMod) V.inspectorBody.append(V.factRow('Module', parentMod.name));
        if (fn.isEntryPoint) V.inspectorBody.append(V.factRow('Entry point', 'Yes'));

        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('Open Code at Line ' + (line || 1) + ' ↗', function () {
            V.openSource(fn.filePath, line || 1, endLine, snapId);
        }, 'arch-btn organism-primary-btn'));
        const isFocusedHere = V.shellMode === 'inside' && V.drillLevel === 'function' && V.insideFunctionId === fn.id;
        actions.append(V.mkButton(isFocusedHere ? '↑ Up to File' : '◎ Focus Function', function () {
            if (isFocusedHere && parentFile) V.enterDrillLevel('file', { moduleId: parentFile.moduleId, fileId: parentFile.id });
            else if (parentFile) V.enterDrillLevel('function', { moduleId: parentFile.moduleId, fileId: parentFile.id, functionId: fn.id });
        }, 'arch-btn' + (isFocusedHere ? ' on' : '')));
        if (parentMod) {
            actions.append(V.mkButton('Inspect Module', function () {
                V.selectAndInspect({ kind: 'module', id: parentMod.id, item: parentMod }, { focusCamera: true });
            }, 'arch-btn'));
        }
        V.inspectorBody.append(actions);

        V.renderMessageLinks(site => site.functionId === fn.id || site.code?.handlerId === fn.id);

        // Function Revision Diff card when comparing revisions (DEC-021)
        const stFnDiff = V.currentState();
        const activeFnDiff = stFnDiff && stFnDiff.revisionDiff;
        if (activeFnDiff) {
            const dIdx = M.indexRevisionDiff(activeFnDiff);
            const fnDiff = dIdx.byFunctionId.get(fn.id);
            if (fnDiff && fnDiff.status !== 'unchanged') {
                const dm = M.DIFF_STATUS_META[fnDiff.status];
                const col = dark ? dm.colorDark : dm.colorLight;
                const card = V.mkEl('div', 'organism-diff-card');
                card.style.borderLeftColor = col;
                const top = V.mkEl('div', 'organism-hit-top');
                top.append(V.mkEl('span', 'organism-hit-title', '⇄ vs ' + activeFnDiff.baseLabel));
                const b = V.mkEl('span', 'organism-mini-badge', dm.icon + ' ' + dm.label + (fnDiff.locDelta ? (' · ' + (fnDiff.locDelta > 0 ? '+' : '') + fnDiff.locDelta + 'L') : ''));
                b.style.borderColor = col;
                b.style.color = col;
                top.append(b);
                card.append(top);
                if (fnDiff.lineBefore) {
                    card.append(V.mkButton('Compare with Base Version (Line ' + fnDiff.lineBefore + ') ↗', function () {
                        V.openSource(fn.filePath, fnDiff.lineBefore, undefined, 'commit:' + activeFnDiff.baseRevision);
                    }, 'arch-link organism-diff-file-btn'));
                }
                V.inspectorBody.append(card);
            }
        }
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
