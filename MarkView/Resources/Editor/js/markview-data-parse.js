// Data viewers: rows from text formats (delimited, JSON Lines, HAR) and their loading into SQLite.
(function (data) {
    'use strict';


    /** Rows of a text table: header row + objects, by format. */
    function parseText(kind, name, text, lib) {
        const ext = (name.split('.').pop() || '').toLowerCase();
        if (ext === 'har') return parseHar(text);
        if (ext === 'jsonl' || ext === 'ndjson') return parseJSONLines(text);
        return parseDelimited(ext, text, lib);
    }

    // HTTP Archive (browser network log): one row per request.
    function parseHar(text) {
        const har = JSON.parse(text);
        const entries = (har.log && har.log.entries) || [];
        return { rows: entries.map(harRow), errors: [], note: harCreator(har.log) };
    }

    function harCreator(log) {
        if (!log || !log.creator) return '';
        return log.creator.name + ' ' + (log.creator.version || '');
    }

    function harRow(e) {
        return {
            started: e.startedDateTime, method: e.request?.method, url: e.request?.url,
            status: e.response?.status, status_text: e.response?.statusText,
            mime: e.response?.content?.mimeType,
            size: harSize(e.response),
            time_ms: e.time !== undefined ? Math.round(e.time * 10) / 10 : null,
            wait_ms: e.timings?.wait, server_ip: e.serverIPAddress || null,
            request_headers: harHeaders(e.request), response_headers: harHeaders(e.response),
        };
    }

    function harHeaders(message) {
        return message && JSON.stringify(message.headers);
    }

    function harSize(response) {
        if (!response) return response;
        const content = response.content;
        return content && content.size >= 0 ? content.size : response.bodySize;
    }

    function parseJSONLines(text) {
        const rows = [];
        const errors = [];
        text.split(/\r?\n/).forEach((line, index) => {
            if (!line.trim()) return;
            try { rows.push(flatten(JSON.parse(line))); } catch (e) { if (errors.length < 5) errors.push('Line ' + (index + 1) + ': ' + e.message); }
        });
        return { rows, errors, note: '' };
    }

    function delimiterFor(ext) {
        if (ext === 'tsv' || ext === 'tab') return '\t';
        return ext === 'psv' ? '|' : '';
    }

    function parseDelimited(ext, text, lib) {
        const delimiter = delimiterFor(ext);
        const parsed = lib.Papa.parse(text, { header: true, skipEmptyLines: 'greedy', delimiter, dynamicTyping: false });
        const errors = parsed.errors.slice(0, 5).map((e) => (e.row !== undefined ? 'Row ' + (e.row + 2) + ': ' : '') + e.message);
        return { rows: parsed.data, errors, note: parsed.meta.delimiter && !delimiter ? 'delimiter ' + JSON.stringify(parsed.meta.delimiter) : '' };
    }

    /** Nested objects become dotted columns ("meta.h"), up to three levels; arrays stay JSON. */
    function flatten(value, prefix = '', out = {}, depth = 0) {
        if (isLeaf(value, depth)) {
            out[prefix || 'value'] = value;
            return out;
        }
        const keys = Object.keys(value);
        if (!keys.length && prefix) out[prefix] = '{}';
        for (const key of keys) flatten(value[key], prefix ? prefix + '.' + key : key, out, depth + 1);
        return out;
    }

    function isLeaf(value, depth) {
        return value === null || typeof value !== 'object' || Array.isArray(value) || depth >= 3;
    }

    function cellValue(value) {
        if (value === null || value === undefined) return null;
        if (typeof value === 'bigint') return Number.isSafeInteger(Number(value)) ? Number(value) : value.toString();
        if (typeof value === 'boolean') return value ? 1 : 0;
        return typeof value === 'object' ? objectCellValue(value) : value;
    }

    function objectCellValue(value) {
        if (value instanceof Date) return value.toISOString();
        if (value instanceof Uint8Array) return hexPreview(value);
        return JSON.stringify(value, (k, v) => typeof v === 'bigint' ? v.toString() : v);
    }

    function hexPreview(bytes) {
        return '0x' + Array.from(bytes.slice(0, 32), (b) => b.toString(16).padStart(2, '0')).join('') + (bytes.length > 32 ? '…' : '');
    }

    function addColumns(rows, columns, seen) {
        for (const row of rows) {
            for (const key of Object.keys(row || {})) {
                if (!seen.has(key)) { seen.add(key); columns.push(key); }
            }
        }
    }

    // Column names in the order of the first 2000 rows, then any that only appear later.
    function columnNames(rows) {
        const columns = [];
        const seen = new Set();
        addColumns(rows.slice(0, 2000), columns, seen);
        addColumns(rows, columns, seen);
        if (!columns.length) columns.push('value');
        return columns;
    }

    function isNumeric(v) {
        if (typeof v === 'number' || typeof v === 'bigint') return true;
        return typeof v === 'string' && /^\s*-?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?\s*$/.test(v);
    }

    // Numeric when every value that is there is, and at least one is there.
    function isNumericColumn(rows, col) {
        let any = false;
        for (const row of rows) {
            const v = row && row[col];
            if (v === null || v === undefined || v === '') continue;
            if (!isNumeric(v)) return false;
            any = true;
        }
        return any;
    }

    function storedValue(raw, numeric) {
        const v = cellValue(raw);
        if (v === '' || v === null) return null;
        if (numeric) return Number(v);
        return typeof v === 'number' ? String(v) : v;
    }

    /** Put `rows` (objects) into table "data", typing each column numeric when every value is. */
    function loadRows(db, rows, tableName) {
        const table = data.q(tableName || 'data');
        const columns = columnNames(rows);
        const numeric = columns.map((col) => isNumericColumn(rows, col));
        db.run('CREATE TABLE ' + table + ' (' + columns.map((c, i) => data.q(c) + (numeric[i] ? ' NUMERIC' : ' TEXT')).join(', ') + ')');
        const insert = db.prepare('INSERT INTO ' + table + ' VALUES (' + columns.map(() => '?').join(',') + ')');
        db.run('BEGIN');
        for (const row of rows) {
            insert.run(columns.map((c, i) => storedValue(row ? row[c] : null, numeric[i])));
        }
        db.run('COMMIT');
        insert.free();
        return columns;
    }

    Object.assign(data, { parseText, flatten, cellValue, loadRows });
})(mvData);
