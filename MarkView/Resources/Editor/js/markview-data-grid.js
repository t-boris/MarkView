// Data viewers: the grid of the table viewer (only the rows in sight are in the page) and its
// side panel: one row, the schema, or the statistics of a column.
(function (data) {
    'use strict';


    const ROW = 25;

    function countText(view) {
        const { columns, total, truncated } = view.result;
        const shown = truncated ? ' (first ' + data.fmtCount(data.TABLE_ROW_LIMIT) + ' shown)' : '';
        const about = view.source.about;
        return data.fmtCount(total) + ' rows' + shown + ' · ' + columns.length + ' columns' + (about ? ' · ' + about : '');
    }

    function sortMark(view, column) {
        if (view.sort.column !== column) return '';
        return view.sort.desc ? ' ▼' : ' ▲';
    }

    function headHTML(view) {
        const esc = data.esc;
        const columns = view.result.columns;
        return '<tr>' + '<th class="dv-rownum">#</th>' + columns.map((c, i) =>
            '<th data-col="' + i + '" title="' + esc(c) + ' — click to sort">' + esc(c) + sortMark(view, c) + '</th>').join('') + '</tr>'
            + '<tr class="dv-filters"><th class="dv-rownum"></th>' + columns.map((c, i) =>
            '<th><input data-col="' + i + '" placeholder="filter" title="text, =x, >10, <=5, !=x, null, !null" value="' + esc(view.filters[c] || '') + '"></th>').join('') + '</tr>';
    }

    function cellClass(view, v, r, c) {
        const kind = v === null ? 'null' : typeof v === 'number' ? 'num' : '';
        return kind + (r === view.selected && c === view.currentColumn ? ' cur' : '');
    }

    function rowHTML(view, r) {
        let html = '<tr data-row="' + r + '"' + (r === view.selected ? ' class="sel"' : '') + '><td class="dv-rownum">' + (r + 1) + '</td>';
        const row = view.result.rows[r];
        for (let c = 0; c < view.result.columns.length; c++) {
            const v = row[c];
            html += '<td class="' + cellClass(view, v, r, c) + '">' + (v === null ? 'null' : data.esc(v)) + '</td>';
        }
        return html + '</tr>';
    }

    function paint(view, tbody) {
        const grid = view.grid;
        const rows = view.result.rows;
        const top = Math.max(0, Math.floor(grid.scrollTop / ROW) - 20);
        const count = Math.ceil(grid.clientHeight / ROW) + 40;
        const end = Math.min(rows.length, top + count);
        let html = '<tr style="height:' + (top * ROW) + 'px"></tr>';
        for (let r = top; r < end; r++) html += rowHTML(view, r);
        html += '<tr style="height:' + ((rows.length - end) * ROW) + 'px"></tr>';
        tbody.innerHTML = html;
    }

    // A click on a column header goes ascending, descending, unsorted.
    function sortBy(view, index) {
        const name = view.result.columns[index];
        if (view.sort.column !== name) view.sort = { column: name, desc: false };
        else if (!view.sort.desc) view.sort.desc = true;
        else view.sort = { column: null, desc: false };
        view.currentColumn = index;
        data.runTable(view);
    }

    function wireHead(view) {
        view.grid.querySelectorAll('thead tr:first-child th[data-col]').forEach((th) =>
            th.addEventListener('click', () => sortBy(view, +th.dataset.col)));
        view.grid.querySelectorAll('thead input').forEach((input) => {
            const apply = () => { view.filters[view.result.columns[+input.dataset.col]] = input.value; data.runTable(view); };
            input.addEventListener('keydown', (e) => { if (e.key === 'Enter') apply(); });
            input.addEventListener('change', apply);
        });
    }

    function wireBody(view, tbody) {
        tbody.onclick = (e) => {
            const td = e.target.closest('td');
            const tr = e.target.closest('tr[data-row]');
            if (!tr) return;
            view.selected = +tr.dataset.row;
            view.currentColumn = td ? td.cellIndex - 1 : -1;
            paint(view, tbody);
            if (view.side.classList.contains('visible')) showSide(view);
        };
        tbody.ondblclick = () => { view.side.dataset.mode = 'record'; view.side.classList.add('visible'); showSide(view); };
    }

    data.renderTable = function (view) {
        view.$('.dv-count').textContent = countText(view);
        view.grid.innerHTML = '<table><thead>' + headHTML(view) + '</thead><tbody></tbody></table>';
        const tbody = view.grid.querySelector('tbody');
        view.grid.onscroll = () => paint(view, tbody);
        paint(view, tbody);
        wireHead(view);
        wireBody(view, tbody);
    };

    function recordValue(v) {
        if (typeof v !== 'string' || !['[', '{'].includes(v[0])) return v;
        return data.formattedJSON(v) ?? v;
    }

    function recordHTML(view) {
        if (view.selected < 0) return '<h4>Row</h4><p>Select a row.</p>';
        const esc = data.esc;
        const row = view.result.rows[view.selected];
        const cells = view.result.columns.map((c, i) => {
            const v = recordValue(row[i]);
            return '<tr><td><b>' + esc(c) + '</b></td><td><pre>' + (v === null ? '<i>null</i>' : esc(v)) + '</pre></td></tr>';
        }).join('');
        return '<h4>Row ' + (view.selected + 1) + '</h4><table>' + cells + '</table>';
    }

    function sqliteSchema(db) {
        const esc = data.esc;
        const rows = db.exec("SELECT type, name, sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name")[0];
        return '<h4>Schema</h4>' + (rows ? rows.values.map((r) => '<p><b>' + esc(r[0]) + ' ' + esc(r[1]) + '</b></p><pre>' + esc(r[2] || '') + '</pre>').join('') : '<p>Empty database.</p>');
    }

    function schemaHTML(view) {
        const source = view.source;
        return source.isSQLite ? sqliteSchema(source.db) : (source.parquetDetails || source.schemaPanel || '');
    }

    function statLine(k, v) {
        const missing = v === null || v === undefined;
        const shown = missing ? '—' : data.esc(typeof v === 'number' ? +v.toFixed(6) : v);
        return '<tr><td>' + k + '</td><td>' + shown + '</td></tr>';
    }

    function columnSummary(db, column, from, params) {
        const c = data.q(column);
        const numbersOnly = 'CASE WHEN typeof(' + c + ") IN ('integer','real') THEN " + c + ' END';
        return db.exec('SELECT COUNT(*), COUNT(' + c + '), COUNT(DISTINCT ' + c + '), MIN(' + c + '), MAX(' + c + '), AVG(' + numbersOnly + '), SUM(' + numbersOnly + ') FROM ' + from, params)[0].values[0];
    }

    function mostCommonRows(db, column, from, params) {
        const c = data.q(column);
        const top = db.exec('SELECT ' + c + ', COUNT(*) AS n FROM ' + from + ' GROUP BY ' + c + ' ORDER BY n DESC LIMIT 12', params)[0];
        return top ? top.values.map((r) => statLine(r[0] === null ? '<i>null</i>' : data.esc(r[0]), r[1])).join('') : '';
    }

    function columnStatsHTML(view, column, from, params) {
        const db = view.source.db;
        const s = columnSummary(db, column, from, params);
        const common = mostCommonRows(db, column, from, params);
        return '<h4>' + data.esc(column) + '</h4><table>' + statLine('Rows', s[0]) + statLine('Non-null', s[1]) + statLine('Nulls', s[0] - s[1]) + statLine('Distinct', s[2])
            + statLine('Min', s[3]) + statLine('Max', s[4]) + statLine('Average', s[5]) + statLine('Sum', s[6]) + '</table>'
            + '<h4>Most common</h4><table>' + common + '</table>'
            + '<p style="color:var(--text-secondary)">Click a column header or cell to choose the column.</p>';
    }

    function statsHTML(view) {
        const columns = view.result.columns;
        const column = columns[view.currentColumn >= 0 ? view.currentColumn : 0];
        if (!column) return '<h4>Column stats</h4><p>No column.</p>';
        const sql = data.tableSQL(view);
        const w = data.tableWhere(view, columns);
        const from = '(SELECT * FROM (' + sql + ')' + w.sql + ')';
        try {
            return columnStatsHTML(view, column, from, w.params);
        } catch (error) {
            return '<p>' + data.esc(error.message) + '</p>';
        }
    }

    const SIDE_PANELS = { record: recordHTML, schema: schemaHTML, stats: statsHTML };

    function showSide(view) {
        const mode = view.side.dataset.mode || 'stats';
        view.side.innerHTML = SIDE_PANELS[mode](view);
    }

    data.showTableSide = showSide;
})(mvData);
