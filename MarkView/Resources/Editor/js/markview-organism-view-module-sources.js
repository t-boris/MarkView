// Code Organism view: the entry points, files and functions of a module page.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.appendModuleEntryPoints = appendModuleEntryPoints;
    V.appendModuleFiles = appendModuleFiles;
    V.appendModuleFunctions = appendModuleFunctions;

    /** @param {any} page */
    function appendModuleEntryPoints(page) {
        const { metrics, snapId } = page;
        if (!metrics.entryPoints.length) return;
        const section = V.mkSection('Entry Points', metrics.entryPoints.length, true);
        metrics.entryPoints.forEach(function (ep) {
            const button = V.mkButton('◎ ' + ep.name + ' (' + ep.kind + ') — ' + ep.filePath + ':' + ep.line, function () {
                V.openSource(ep.filePath, ep.line, undefined, snapId);
            }, 'arch-link');
            section.body.append(button);
        });
        V.inspectorBody.append(section.details);
    }

    /** Interactive files explorer with a local filter and sort. @param {any} page */
    function appendModuleFiles(page) {
        const { files } = page;
        if (!files.length) return;
        const section = V.mkSection('Files & Source Explorer', files.length, true);
        const fileList = V.mkEl('div', 'organism-card-list');
        const maxFileLoc = Math.max(1, files.reduce(function (a, f) { return Math.max(a, f.loc || 0); }, 1));
        function renderFileRows() {
            renderFileList(fileList, page, maxFileLoc);
        }
        if (files.length > 4) section.body.append(fileTools(renderFileRows));
        section.body.append(fileList);
        renderFileRows();
        V.inspectorBody.append(section.details);
    }

    /** @param {() => void} onChange */
    function fileTools(onChange) {
        const tools = V.mkEl('div', 'organism-inline-tools');
        const filterInput = /** @type {HTMLInputElement} */ (document.createElement('input'));
        filterInput.type = 'search';
        filterInput.className = 'organism-mini-input';
        filterInput.placeholder = 'Filter files…';
        filterInput.value = V.moduleFileFilter;
        filterInput.addEventListener('input', function () {
            V.moduleFileFilter = filterInput.value;
            onChange();
        });
        tools.append(filterInput, fileSortSelect(onChange));
        return tools;
    }

    /** @param {() => void} onChange */
    function fileSortSelect(onChange) {
        const select = /** @type {HTMLSelectElement} */ (V.mkEl('select', 'organism-select organism-mini-select'));
        select.setAttribute('aria-label', 'Sort files');
        [['loc', 'By LOC'], ['functions', 'By Fn'], ['name', 'A–Z']].forEach(function (pair) {
            const option = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            option.value = pair[0]; option.textContent = pair[1];
            if (V.moduleFileSort === pair[0]) option.selected = true;
            select.append(option);
        });
        select.addEventListener('change', function () {
            V.moduleFileSort = /** @type {'loc'|'functions'|'name'} */ (select.value);
            onChange();
        });
        return select;
    }

    function compareFiles(a, b) {
        if (V.moduleFileSort === 'name') return a.name.localeCompare(b.name);
        if (V.moduleFileSort === 'functions') {
            const fa = (V.visibleIdx.functionsByFile.get(a.id) || []).length;
            const fb = (V.visibleIdx.functionsByFile.get(b.id) || []).length;
            return fb - fa || (b.loc || 0) - (a.loc || 0);
        }
        return (b.loc || 0) - (a.loc || 0);
    }

    /** Files whose name or path contains the typed filter, in the chosen order. */
    function matchingFiles(files) {
        const q = V.moduleFileFilter.trim().toLowerCase();
        return files.filter(function (f) {
            return !q || f.name.toLowerCase().indexOf(q) >= 0 || (f.filePath || '').toLowerCase().indexOf(q) >= 0;
        }).sort(compareFiles);
    }

    function renderFileList(fileList, page, maxFileLoc) {
        fileList.textContent = '';
        const filtered = matchingFiles(page.files);

        if (!filtered.length) {
            fileList.append(V.mkEl('p', 'arch-muted organism-tip', 'No files match "' + V.moduleFileFilter + '".'));
            return;
        }
        const diffState = V.currentState() && V.currentState().revisionDiff;
        const diffIdx = diffState ? M.indexRevisionDiff(diffState) : null;
        filtered.slice(0, 60).forEach(function (file) {
            const fDiff = diffIdx ? (diffIdx.byFileId.get(file.id) || diffIdx.byFilePath.get(file.filePath)) : null;
            if (diffState && V.diffChangedOnly && (!fDiff || fDiff.status === 'unchanged')) return;
            fileList.append(fileCard(file, fDiff, page, maxFileLoc));
        });
    }

    function fileCard(file, fDiff, page, maxFileLoc) {
        const { dark } = page;
        const fileFns = V.visibleIdx.functionsByFile.get(file.id) || [];
        const lp = M.languagePalette(file.language, dark);
        const row = V.mkEl('div', 'organism-file-card');
        const diffMeta = fDiff && fDiff.status !== 'unchanged' ? M.DIFF_STATUS_META[fDiff.status] : null;
        const diffColor = diffMeta && (dark ? diffMeta.colorDark : diffMeta.colorLight);
        row.style.borderLeftColor = diffMeta ? diffColor : lp.membrane;
        const top = fileCardTop(file, diffMeta, page);

        const meta = V.mkEl('div', 'organism-hit-sub',
            lp.label + ' · ' + (file.loc || 0) + ' LOC' +
            (fileFns.length ? (' · ' + fileFns.length + ' fn') : ''));
        const bar = V.mkEl('div', 'organism-meter-track organism-meter-thin');
        const fill = V.mkEl('div', 'organism-meter-fill');
        fill.style.width = Math.max(4, Math.round(((file.loc || 0) / maxFileLoc) * 100)) + '%';
        fill.style.background = lp.membrane;
        bar.append(fill);

        row.append(top, meta, bar);
        return row;
    }

    function fileCardTop(file, diffMeta, page) {
        const { mod, snapId } = page;
        const top = V.mkEl('div', 'organism-item-row');
        const selBtn = V.mkButton((diffMeta ? (diffMeta.icon + ' ') : '') + file.name, function () {
            V.selectAndInspect({ kind: 'file', id: file.id, item: file }, { focusCamera: true });
        }, 'arch-link organism-file-name');
        const btnTools = V.mkEl('div', 'organism-inline-tools');
        const diveBtn = V.mkButton('◎ Inside', function () {
            V.enterDrillLevel('file', { moduleId: mod.id, fileId: file.id });
        }, 'arch-btn organism-btn-xs', 'Drill inside this file to inspect its functions & interfaces');
        const openBtn = V.mkButton('Open', function () {
            V.openSource(file.filePath, file.sourceLocation && file.sourceLocation.line, file.sourceLocation && file.sourceLocation.endLine, snapId);
        }, 'arch-btn organism-btn-xs');
        btnTools.append(diveBtn, openBtn);
        top.append(selBtn, btnTools);
        return top;
    }

    /** Top key functions grouped by type. @param {any} page */
    function appendModuleFunctions(page) {
        const { fns, snapId } = page;
        if (!fns.length) return;
        const section = V.mkSection('Key Functions', fns.length, false);
        functionsByType(fns.slice(0, 60)).forEach(function (group, typeName) {
            section.body.append(V.mkEl('div', 'organism-type-head', typeName));
            group.forEach(function (fn) {
                section.body.append(functionRow(fn, snapId));
            });
        });
        V.inspectorBody.append(section.details);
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

    function functionRow(fn, snapId) {
        const line = fn.sourceLocation && fn.sourceLocation.line;
        const row = V.mkEl('div', 'organism-item-row');
        const selBtn = V.mkButton((fn.isEntryPoint ? '◎ ' : '') + fn.name + (line ? ' :' + line : ''), function () {
            V.selectAndInspect({ kind: 'function', id: fn.id, item: fn }, { focusCamera: true });
        }, 'arch-link');
        const openBtn = V.mkButton('Open', function () {
            V.openSource(fn.filePath, line || 1, fn.sourceLocation && fn.sourceLocation.endLine, snapId);
        }, 'arch-btn organism-btn-xs');
        row.append(selBtn, openBtn);
        return row;
    }
})(window['MVOrganismView'], window['MVOrganism']);
