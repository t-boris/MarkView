// Data viewers (Task 84): tables (CSV, TSV, PSV, JSON Lines/NDJSON, Parquet, SQLite) with SQL,
// sorting, filters, search, column statistics and export; and logs (.log, .out, .txt) with
// levels, search, error navigation and following the end of the file.
//
// Swift calls window.setDataContent({src, kind, name, reload}); the file's bytes come from
// `markview-data:` (DataFileSchemeHandler). SQL runs in sql.js (SQLite in WebAssembly) from
// vendor/js/data.bundle.js, loaded on first use. Data files are never written back.
//
// The other markview-data-*.js files add their parts to `mvData`: parsing, spreadsheet and binary
// formats, the table viewer, the log viewer and the hand-over between content types.

/** @type {any} */
const mvData = {
    container: document.getElementById('data-container'),
    current: null,          // { kind, name, src, viewer }
};

(function (data) {
    'use strict';

    const page = /** @type {any} */ (window);
    const container = data.container;
    if (!container) return;

    const css = `
    .data-container { display: none; flex: 1; min-height: 0; flex-direction: column; background: var(--bg-primary); color: var(--text-primary); font-family: var(--font-sans); font-size: calc(12px * var(--ui-scale, 1)); }
    .data-container.visible { display: flex; }
    .dv-bar { display: flex; align-items: center; gap: 6px; padding: 6px 10px; border-bottom: 1px solid var(--border-color); background: var(--bg-secondary); flex-wrap: wrap; }
    .dv-bar .dv-title { font-weight: 600; margin-right: 6px; }
    .dv-bar .dv-meta { color: var(--text-secondary); }
    .dv-bar .dv-spacer { flex: 1; }
    .dv-bar input[type=search], .dv-bar input[type=text], .dv-bar select { background: var(--bg-primary); color: var(--text-primary); border: 1px solid var(--border-color); border-radius: 4px; padding: 3px 6px; font: inherit; }
    .dv-bar input[type=search] { width: 220px; }
    .dv-btn { background: var(--bg-primary); color: var(--text-primary); border: 1px solid var(--border-color); border-radius: 4px; padding: 3px 8px; cursor: pointer; font: inherit; }
    .dv-btn:hover { border-color: var(--accent-primary); }
    .dv-btn.on { background: var(--accent-fill); color: var(--on-accent); border-color: var(--accent-fill); }
    .dv-btn:disabled { opacity: .5; cursor: default; }
    .dv-sql { display: none; padding: 6px 10px; border-bottom: 1px solid var(--border-color); gap: 6px; }
    .dv-sql.visible { display: flex; }
    .dv-sql textarea { flex: 1; min-height: 54px; resize: vertical; font-family: var(--font-mono); font-size: calc(12px * var(--ui-scale, 1)); background: var(--bg-primary); color: var(--text-primary); border: 1px solid var(--border-color); border-radius: 4px; padding: 6px; }
    .dv-sql .dv-sql-side { display: flex; flex-direction: column; gap: 4px; }
    .dv-msg { padding: 4px 10px; color: var(--text-secondary); border-bottom: 1px solid var(--border-color); white-space: pre-wrap; }
    .dv-msg.error { color: var(--accent-danger); }
    .dv-msg:empty { display: none; }
    .dv-body { flex: 1; min-height: 0; display: flex; }
    .dv-grid { flex: 1; min-width: 0; overflow: auto; position: relative; font-family: var(--font-mono); }
    .dv-grid table { border-collapse: separate; border-spacing: 0; table-layout: fixed; }
    .dv-grid th, .dv-grid td { border-right: 1px solid var(--border-color-light); border-bottom: 1px solid var(--border-color-light); padding: 0 6px; height: 24px; max-width: 420px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; text-align: left; }
    .dv-grid thead th { position: sticky; top: 0; background: var(--bg-secondary); z-index: 2; cursor: pointer; font-family: var(--font-sans); font-weight: 600; user-select: none; }
    .dv-grid thead tr.dv-filters th { top: 25px; cursor: default; padding: 2px 3px; }
    .dv-grid thead tr.dv-filters input { width: 100%; box-sizing: border-box; background: var(--bg-primary); color: var(--text-primary); border: 1px solid var(--border-color); border-radius: 3px; padding: 1px 4px; font: inherit; font-family: var(--font-mono); }
    .dv-grid th.dv-rownum, .dv-grid td.dv-rownum { position: sticky; left: 0; background: var(--bg-secondary); color: var(--text-tertiary); text-align: right; z-index: 1; width: 56px; min-width: 56px; }
    .dv-grid thead th.dv-rownum { z-index: 3; }
    .dv-grid td.num { text-align: right; }
    .dv-grid td.null { color: var(--text-tertiary); font-style: italic; }
    .dv-grid tr.sel td { background: var(--selection-bg); }
    .dv-grid td.cur { outline: 1px solid var(--accent-primary); outline-offset: -1px; }
    .dv-side { width: 300px; border-left: 1px solid var(--border-color); overflow: auto; padding: 8px 10px; display: none; background: var(--bg-secondary); }
    .dv-side.visible { display: block; }
    .dv-side h4 { margin: 4px 0 6px; font-size: calc(12px * var(--ui-scale, 1)); }
    .dv-side table { width: 100%; border-collapse: collapse; font-family: var(--font-mono); }
    .dv-side td { padding: 2px 4px; border-bottom: 1px solid var(--border-color-light); vertical-align: top; word-break: break-word; }
    .dv-side pre { white-space: pre-wrap; word-break: break-word; font-family: var(--font-mono); margin: 0; }
    .dv-side .dv-tablelist button { display: block; width: 100%; text-align: left; margin-bottom: 2px; }
    .dv-log { flex: 1; min-width: 0; overflow: auto; position: relative; font-family: var(--font-mono); font-size: calc(12px * var(--ui-scale, 1)); }
    .dv-log .ln { display: flex; height: 18px; line-height: 18px; white-space: pre; }
    .dv-log.wrap .ln { height: auto; white-space: pre-wrap; word-break: break-word; }
    .dv-log .no { width: 64px; min-width: 64px; text-align: right; padding-right: 10px; color: var(--text-tertiary); user-select: none; position: sticky; left: 0; background: var(--bg-primary); }
    .dv-log .tx { flex: 1; padding-right: 10px; }
    .dv-log .ln.error .tx, .dv-log .ln.fatal .tx { color: var(--accent-danger); }
    .dv-log .ln.warn .tx { color: var(--accent-warning); }
    .dv-log .ln.debug .tx, .dv-log .ln.trace .tx { color: var(--text-secondary); }
    .dv-log .ln.cur { background: var(--selection-bg); }
    .dv-log .ts { color: var(--accent-secondary); }
    .dv-log mark { background: rgba(255, 200, 0, .45); color: inherit; border-radius: 2px; }
    .dv-level { display: inline-flex; gap: 4px; align-items: center; }
    .dv-level .dv-btn .n { opacity: .75; margin-left: 3px; }
    `;
    const style = document.createElement('style');
    style.textContent = css;
    document.head.appendChild(style);

    const esc = page.mvKit.escapeHtml;
    data.esc = esc;
    // A quoted SQL identifier.
    data.q = (name) => '"' + String(name).split('"').join('""') + '"';
    data.fmtCount = (n) => Number(n).toLocaleString();

    let bundle = null;

    function loadBundle() {
        if (page.MVData) return Promise.resolve(page.MVData);
        if (bundle) return bundle;
        bundle = new Promise((resolve, reject) => {
            const script = document.createElement('script');
            script.src = 'vendor/js/data.bundle.js';
            script.onload = () => resolve(page.MVData);
            script.onerror = () => reject(new Error('The data libraries could not be loaded.'));
            document.head.appendChild(script);
        });
        return bundle;
    }

    function leaveOtherViews() {
        if (page.leaveCodeView) page.leaveCodeView();
        if (page.leaveArchitectureView) page.leaveArchitectureView();
        if (page.leaveCanvasView) page.leaveCanvasView();
        if (typeof leaveInsightView === 'function') leaveInsightView();
    }

    function enterDataView() {
        leaveOtherViews();
        if (typeof DOM !== 'undefined') {
            DOM.editorPane.style.display = 'none';
            DOM.previewPane.style.display = 'none';
        }
        const toolbar = document.getElementById('wysiwyg-toolbar');
        if (toolbar) toolbar.style.display = 'none';
        document.body.classList.add('data-mode');
        container.classList.add('visible');
    }

    function destroyViewer() {
        const current = data.current;
        if (current && current.viewer && current.viewer.destroy) current.viewer.destroy();
    }

    page.leaveDataView = function () {
        if (!container.classList.contains('visible')) return;
        container.classList.remove('visible');
        document.body.classList.remove('data-mode');
        const toolbar = document.getElementById('wysiwyg-toolbar');
        if (toolbar) toolbar.style.display = '';
        destroyViewer();
        data.current = null;
        container.innerHTML = '';
    };

    async function fetchBytes(src) {
        const response = await fetch(src, { cache: 'no-store' });
        if (!response.ok) throw new Error('Could not read the file (' + response.status + ').');
        return new Uint8Array(await response.arrayBuffer());
    }

    data.decodeText = function (bytes) {
        try { return new TextDecoder('utf-8', { fatal: true }).decode(bytes); }
        catch (e) {
            console.warn('[data] not valid UTF-8, read as windows-1252:', e.name);
            return new TextDecoder('windows-1252').decode(bytes);
        }
    };

    // The text laid out as JSON, or null when it is not JSON (the caller then shows it as written).
    data.formattedJSON = function (text) {
        try { return JSON.stringify(JSON.parse(text), null, 2); } catch (e) { return null; }
    };

    function message(text, isError) {
        container.innerHTML = '<div class="dv-msg' + (isError ? ' error' : '') + '">' + esc(text) + '</div>';
    }

    // True when the shown viewer can take the file's new bytes in place.
    function canReload(info) {
        const current = data.current;
        const sameFile = current && current.src === info.src;
        return !!(info.reload && sameFile && current.viewer && current.viewer.reload);
    }

    async function reloadViewer(info) {
        const viewer = data.current.viewer;
        try { viewer.reload(await fetchBytes(info.src)); } catch (e) {
            console.warn('[data] the changed file was not reloaded; the shown rows stay:', e.name);
        }
    }

    async function buildViewer(info, mine) {
        const bytes = await fetchBytes(info.src);
        if (data.current !== mine) return;
        if (info.kind === 'log') {
            mine.viewer = data.LogViewer(container, info.name, bytes);
            return;
        }
        const lib = await loadBundle();
        if (data.current !== mine) return;
        mine.viewer = await data.TableViewer(container, info, bytes, lib);
    }

    // Explain the original textual source, keeping its exact line numbers.
    function addExplainButton(name) {
        if (!/\.(csv|tsv|tab|psv|jsonl|ndjson|har|log|out)$/i.test(name)) return;
        const bar = container.querySelector('.dv-bar');
        if (!bar) return;
        const button = document.createElement('button');
        button.className = 'dv-btn dv-explain';
        button.textContent = '✦ Explain';
        button.title = 'Explain this file section by section (AI)';
        button.addEventListener('click', function() { page.explainCurrentFile(); });
        bar.appendChild(button);
    }

    page.setDataContent = async function (info) {
        enterDataView();
        if (canReload(info)) {
            await reloadViewer(info);
            return;
        }
        destroyViewer();
        data.current = { kind: info.kind, name: info.name, src: info.src, viewer: null };
        const mine = data.current;
        message('Loading ' + info.name + '…');
        if (typeof DOM !== 'undefined' && DOM.statusMode) DOM.statusMode.textContent = info.kind.toUpperCase();
        try {
            await buildViewer(info, mine);
            if (data.current === mine) addExplainButton(info.name);
        } catch (error) {
            if (data.current === mine) message(String(error && error.message || error), true);
        }
    };
})(mvData);
