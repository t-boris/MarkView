// Data viewers: the table viewer — its toolbar, the SQL it runs and what it offers to export.
//
// A view is the state of one open table: the source (markview-data-source.js), the page elements,
// and the person's table, sort, filters, search and selection. markview-data-grid.js draws it.
(function (data) {
    'use strict';


    const LIMIT = 200000;

    function tableNames(source) {
        if (!source.isSQLite) return source.sheetNames || ['data'];
        return source.db.exec("SELECT name FROM sqlite_master WHERE type IN ('table','view') AND name NOT LIKE 'sqlite_%' ORDER BY type, name")[0]?.values.map((r) => r[0]) || [];
    }

    function createView(info, source) {
        const tables = tableNames(source);
        const table = tables[0] || '';
        return {
            info, source, tables, table,
            manyTables: source.isSQLite || !!source.sheetNames,
            baseSQL: table ? 'SELECT * FROM ' + data.q(table) : '',
            sort: { column: null, desc: false },
            filters: {},
            search: '',
            result: { columns: [], rows: [], total: 0, truncated: false },
            selected: -1,
            currentColumn: -1,
            searchTimer: undefined,
        };
    }

    function toolbarHTML(view) {
        const { info, source, manyTables } = view;
        const sheets = source.sheetNames;
        const hasSchema = source.parquetDetails || source.isSQLite || source.schemaPanel;
        return `
          <div class="dv-bar">
            <span class="dv-title">${data.esc(info.name)}</span>
            ${manyTables ? '<select class="dv-table" title="' + (sheets ? 'Sheet' : 'Table or view') + '"></select>' : ''}
            <span class="dv-meta dv-count"></span>
            <span class="dv-spacer"></span>
            <input type="search" class="dv-search" placeholder="Search all columns">
            <button class="dv-btn dv-sqlbtn" title="Query with SQL (table: ${manyTables ? 'each ' + (sheets ? 'sheet' : 'table') + ' by name' : 'data'})">SQL</button>
            <button class="dv-btn dv-stats" title="Statistics of the selected column">Column stats</button>
            ${hasSchema ? '<button class="dv-btn dv-schema">Schema</button>' : ''}
            <button class="dv-btn dv-export" title="Save the rows shown as CSV">Export CSV</button>
            <button class="dv-btn dv-copy" title="Copy the rows shown as TSV (paste into a spreadsheet)">Copy</button>
          </div>`;
    }

    function mountView(root, view) {
        root.innerHTML = toolbarHTML(view) + `
          <div class="dv-sql">
            <textarea spellcheck="false"></textarea>
            <div class="dv-sql-side">
              <button class="dv-btn dv-run on" title="⌘↩">Run</button>
              <button class="dv-btn dv-reset">Reset</button>
            </div>
          </div>
          <div class="dv-msg"></div>
          <div class="dv-body"><div class="dv-grid"></div><div class="dv-side"></div></div>`;
        view.root = root;
        view.$ = (s) => /** @type {any} */ (root.querySelector(s));
        view.grid = view.$('.dv-grid');
        view.side = view.$('.dv-side');
        view.msg = view.$('.dv-msg');
        view.sqlBox = view.$('.dv-sql');
        view.sqlText = view.$('.dv-sql textarea');
        view.sqlText.value = view.baseSQL;
    }

    function say(view, text, isError) {
        view.msg.textContent = text || '';
        view.msg.classList.toggle('error', !!isError);
    }

    function currentSQL(view) {
        return (view.sqlText.value || view.baseSQL).trim().replace(/;\s*$/, '');
    }

    function searchClause(view, columns, params) {
        columns.forEach(() => params.push('%' + view.search + '%'));
        return '(' + columns.map((c) => 'CAST(' + data.q(c) + ' AS TEXT) LIKE ?').join(' OR ') + ')';
    }

    // One column's filter: null/!null, a comparison, or text to contain.
    function filterClause(column, text, params) {
        const name = data.q(column);
        if (/^(null|empty)$/i.test(text)) return '(' + name + " IS NULL OR " + name + " = '')";
        if (/^!(null|empty)$/i.test(text)) return '(' + name + " IS NOT NULL AND " + name + " != '')";
        const m = text.match(/^(>=|<=|!=|<>|=|>|<)\s*(.*)$/);
        if (m) return comparisonClause(name, m, params);
        params.push('%' + text + '%');
        return 'CAST(' + name + ' AS TEXT) LIKE ?';
    }

    function comparisonClause(name, match, params) {
        const op = match[1] === '<>' ? '!=' : match[1];
        const value = match[2];
        const n = Number(value);
        params.push(value !== '' && !Number.isNaN(n) ? n : value);
        return name + ' ' + op + ' ?';
    }

    function where(view, columns) {
        const parts = [];
        const params = [];
        if (view.search) parts.push(searchClause(view, columns, params));
        for (const [column, raw] of Object.entries(view.filters)) {
            const text = raw.trim();
            if (!text || !columns.includes(column)) continue;
            parts.push(filterClause(column, text, params));
        }
        return { sql: parts.length ? ' WHERE ' + parts.join(' AND ') : '', params };
    }

    function columnsOf(db, sql) {
        const stmt = db.prepare('SELECT * FROM (' + sql + ') LIMIT 0');
        const names = stmt.getColumnNames();
        stmt.free();
        return names;
    }

    function orderClause(view, columns) {
        const { column, desc } = view.sort;
        if (column === null || !columns.includes(column)) return '';
        return ' ORDER BY ' + data.q(column) + (desc ? ' DESC' : ' ASC');
    }

    // A query: wrapped so that search, filters and sorting apply to what it returns.
    function runQuery(view, sql) {
        const db = view.source.db;
        const columns = columnsOf(db, sql);
        const w = where(view, columns);
        const finalSQL = 'SELECT * FROM (' + sql + ')' + w.sql + orderClause(view, columns);
        const total = db.exec('SELECT COUNT(*) FROM (' + sql + ')' + w.sql, w.params)[0].values[0][0];
        const stmt = db.prepare(finalSQL + ' LIMIT ' + LIMIT, w.params);
        const rows = [];
        while (stmt.step()) rows.push(stmt.get());
        stmt.free();
        view.result = { columns, rows, total, truncated: total > LIMIT };
    }

    // A statement that changes the in-memory copy (CREATE VIEW, UPDATE…) or a PRAGMA.
    function runStatement(view, sql) {
        const out = view.source.db.exec(sql);
        const last = out[out.length - 1];
        view.result = last ? { columns: last.columns, rows: last.values, total: last.values.length, truncated: false }
                           : { columns: [], rows: [], total: 0, truncated: false };
        say(view, 'Done. Changes stay in this view only; the file is not modified.');
    }

    function isQuery(sql) {
        return /^\s*(select|with|values|pragma)\b/i.test(sql) && !/^\s*pragma/i.test(sql);
    }

    function run(view) {
        const sql = currentSQL(view);
        if (!sql) { view.grid.innerHTML = ''; view.$('.dv-count').textContent = 'No tables'; return; }
        try {
            if (isQuery(sql)) runQuery(view, sql);
            else runStatement(view, sql);
            view.selected = -1;
            data.renderTable(view);
            if (!view.msg.classList.contains('error') && /^\s*(select|with|values)\b/i.test(sql)) say(view, view.source.notes.join('\n'));
        } catch (error) {
            say(view, 'SQL error: ' + (error.message || error), true);
        }
    }

    function unsorted(view) {
        view.sort = { column: null, desc: false };
    }

    function resetConditions(view) {
        unsorted(view);
        view.filters = {};
        view.search = '';
        view.$('.dv-search').value = '';
    }

    function wireTableSelect(view) {
        const select = view.$('.dv-table');
        select.innerHTML = view.tables.map((t) => '<option>' + data.esc(t) + '</option>').join('');
        select.addEventListener('change', () => {
            view.table = select.value;
            view.baseSQL = 'SELECT * FROM ' + data.q(view.table);
            view.sqlText.value = view.baseSQL;
            resetConditions(view);
            run(view);
        });
    }

    function toggleSQL(view) {
        const visible = view.sqlBox.classList.toggle('visible');
        view.$('.dv-sqlbtn').classList.toggle('on', visible);
        if (visible) view.sqlText.focus();
    }

    function wireQueryControls(view) {
        const rerunUnsorted = () => { unsorted(view); run(view); };
        view.$('.dv-search').addEventListener('input', (e) => {
            view.search = e.target.value;
            clearTimeout(view.searchTimer);
            view.searchTimer = setTimeout(() => run(view), 200);
        });
        view.$('.dv-sqlbtn').addEventListener('click', () => toggleSQL(view));
        view.$('.dv-run').addEventListener('click', rerunUnsorted);
        view.$('.dv-reset').addEventListener('click', () => { view.sqlText.value = view.baseSQL; resetConditions(view); run(view); });
        view.sqlText.addEventListener('keydown', (e) => {
            if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) { e.preventDefault(); rerunUnsorted(); }
        });
    }

    function toggleSide(view, mode) {
        const side = view.side;
        const open = side.classList.contains('visible') && side.dataset.mode === mode;
        side.dataset.mode = mode;
        side.classList.toggle('visible', !open);
        if (!open) data.showTableSide(view);
    }

    function toDelimited({ columns, rows }, sep) {
        const cell = (v) => delimitedCell(v, sep);
        return [columns.map(cell).join(sep)].concat(rows.map((r) => r.map(cell).join(sep))).join('\n') + '\n';
    }

    function delimitedCell(v, sep) {
        if (v === null || v === undefined) return '';
        const s = String(v);
        if (sep === '\t') return s.replace(/[\t\n\r]/g, ' ');
        return /[\x22,\n\r]/.test(s) ? '\x22' + s.split('\x22').join('\x22\x22') + '\x22' : s;
    }

    function exportCSV(view) {
        const blob = new Blob([toDelimited(view.result, ',')], { type: 'text/csv' });
        const a = document.createElement('a');
        a.href = URL.createObjectURL(blob);
        a.download = view.info.name.replace(/\.[^.]+$/, '') + '-export.csv';
        a.click();
        setTimeout(() => URL.revokeObjectURL(a.href), 5000);
    }

    function copyRows(view) {
        navigator.clipboard.writeText(toDelimited(view.result, '\t')).then(() => say(view, 'Copied ' + data.fmtCount(view.result.rows.length) + ' rows.'));
    }

    // ⌘C copies the selected cell, or the whole row when no cell is chosen.
    function copySelection(view, e) {
        if (!(e.metaKey || e.ctrlKey) || e.key !== 'c') return;
        if (view.selected < 0 || /INPUT|TEXTAREA/.test(document.activeElement.tagName)) return;
        const row = view.result.rows[view.selected];
        navigator.clipboard.writeText(view.currentColumn >= 0 ? String(row[view.currentColumn] ?? '') : row.map((v) => v ?? '').join('\t'));
        e.preventDefault();
    }

    function wireSideAndExport(view) {
        view.$('.dv-stats').addEventListener('click', () => toggleSide(view, 'stats'));
        if (view.$('.dv-schema')) view.$('.dv-schema').addEventListener('click', () => toggleSide(view, 'schema'));
        view.$('.dv-export').addEventListener('click', () => exportCSV(view));
        view.$('.dv-copy').addEventListener('click', () => copyRows(view));
        view.root.addEventListener('keydown', (e) => copySelection(view, e));
        view.root.tabIndex = -1;
    }

    function closeDatabase(db) {
        try { db.close(); } catch (e) {
            console.warn('[data] the database was already closed:', e.name);
        }
    }

    data.TableViewer = async function (root, info, bytes, lib) {
        const view = createView(info, await data.openTableSource(info, bytes, lib));
        mountView(root, view);
        const notes = view.source.notes;
        say(view, notes.join('\n'), notes.length > 0 && !notes[0].startsWith('Showing'));
        if (view.manyTables) wireTableSelect(view);
        wireQueryControls(view);
        wireSideAndExport(view);
        run(view);
        return {
            destroy() { closeDatabase(view.source.db); },
            reload: null, // tables are read once; reopen the tab to read changes
        };
    };

    Object.assign(data, { TABLE_ROW_LIMIT: LIMIT, runTable: run, tableWhere: where, tableSQL: currentSQL });
})(mvData);
