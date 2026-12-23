// Data viewers: spreadsheets (Excel xlsx/xlsm and OpenDocument ods) as sheets of row objects.
(function (data) {
    'use strict';


    const RELATIONSHIPS = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

    function parseXML(lib, bytes) {
        return new DOMParser().parseFromString(lib.text(bytes), 'application/xml');
    }

    function byTag(node, tag) {
        return node ? Array.from(node.getElementsByTagNameNS('*', tag)) : [];
    }

    function joinedText(node) {
        return byTag(node, 't').map((t) => t.textContent).join('');
    }

    // Number formats that are dates: built-in ids and custom codes with d/m/y outside brackets and quotes.
    function dateStyles(styles) {
        const custom = {};
        byTag(styles, 'numFmt').forEach((f) => { custom[f.getAttribute('numFmtId')] = f.getAttribute('formatCode') || ''; });
        const cellXfs = styles ? byTag(byTag(styles, 'cellXfs')[0], 'xf') : [];
        return cellXfs.map((xf) => isDateFormat(+xf.getAttribute('numFmtId'), custom));
    }

    function isDateFormat(id, custom) {
        if ((id >= 14 && id <= 22) || (id >= 45 && id <= 47)) return true;
        const code = (custom[id] || '').replace(/\x22[^\x22]*\x22|\[[^\]]*\]/g, '');
        return /[dy]/i.test(code) || /m{1,4}.*[ds]|[hd].*m/i.test(code);
    }

    function serialDate(serial) {
        const ms = Math.round((serial - 25569) * 86400000);
        const d = new Date(ms);
        return serial % 1 === 0 ? d.toISOString().slice(0, 10) : d.toISOString().replace('T', ' ').slice(0, 19);
    }

    // The zero-based column of a cell reference such as "BC12".
    function columnIndex(ref) {
        let n = 0;
        for (const ch of ref.replace(/\d+/g, '')) n = n * 26 + ch.charCodeAt(0) - 64;
        return n - 1;
    }

    // `book` is {shared, isDateStyle}.
    function xlsxCellValue(c, book) {
        const type = c.getAttribute('t');
        if (type === 'inlineStr') return joinedText(c);
        const v = byTag(c, 'v')[0];
        return v ? xlsxStoredValue(c, type, v.textContent, book) : null;
    }

    function xlsxStoredValue(c, type, text, book) {
        if (type === 's') return book.shared[+text];
        if (type === 'b') return text === '1';
        if (type === 'str' || type === 'e') return text;
        const n = Number(text);
        return book.isDateStyle[+c.getAttribute('s') || 0] ? serialDate(n) : n;
    }

    function xlsxGrid(document, book) {
        const grid = [];
        byTag(document, 'row').forEach((row) => {
            const cells = [];
            byTag(row, 'c').forEach((c) => {
                cells[columnIndex(c.getAttribute('r') || 'A')] = xlsxCellValue(c, book);
            });
            grid[(+row.getAttribute('r') || grid.length + 1) - 1] = cells;
        });
        return grid;
    }

    function sheetPath(sheet, rels) {
        const rid = sheet.getAttribute('r:id') || sheet.getAttributeNS(RELATIONSHIPS, 'id');
        const target = rels[rid] || '';
        return target.startsWith('/') ? target.slice(1) : 'xl/' + target.replace(/^\.\//, '');
    }

    function relationshipTargets(document) {
        const rels = {};
        byTag(document, 'Relationship').forEach((r) => { rels[r.getAttribute('Id')] = r.getAttribute('Target'); });
        return rels;
    }

    /** An Excel workbook (xlsx): every sheet as rows of objects, the first row as the header when it
     *  is all text; dates by their cell format. */
    function readWorkbook(bytes, lib) {
        const files = lib.unzip(bytes);
        const xml = (path) => files[path] ? parseXML(lib, files[path]) : null;
        const shared = byTag(xml('xl/sharedStrings.xml'), 'si').map(joinedText);
        const book = { shared, isDateStyle: dateStyles(xml('xl/styles.xml')) };
        const rels = relationshipTargets(xml('xl/_rels/workbook.xml.rels'));
        return byTag(xml('xl/workbook.xml'), 'sheet').map((sheet) => {
            const grid = xlsxGrid(xml(sheetPath(sheet, rels)), book);
            return { name: sheet.getAttribute('name') || 'Sheet', rows: gridObjects(grid.filter(Boolean)) };
        });
    }

    // A, B, …, Z, AA, …
    function columnLetters(index) {
        let s = '';
        let i = index + 1;
        while (i > 0) { const m = (i - 1) % 26; s = String.fromCharCode(65 + m) + s; i = Math.floor((i - m) / 26); }
        return s;
    }

    function isHeaderRow(first) {
        return !!first.length && first.every((v) => typeof v === 'string' && v.trim()) && new Set(first).size === first.length;
    }

    /** Rows of cells → objects: the first row is the header when it is all distinct text, else A, B, C… */
    function gridObjects(rows) {
        const width = rows.reduce((m, r) => Math.max(m, r.length), 0);
        const first = rows[0] || [];
        const header = isHeaderRow(first);
        const names = Array.from({ length: width }, (_, i) => header && first[i] ? first[i] : columnLetters(i));
        return (header ? rows.slice(1) : rows).map((r) => { const o = {}; names.forEach((n, i) => { o[n] = r[i] === undefined ? null : r[i]; }); return o; });
    }

    const TABLE = 'urn:oasis:names:tc:opendocument:xmlns:table:1.0';
    const OFFICE = 'urn:oasis:names:tc:opendocument:xmlns:office:1.0';
    const TEXT = 'urn:oasis:names:tc:opendocument:xmlns:text:1.0';

    // The rows of a table, including those inside row groups and header rows.
    function odsRows(node, out = []) {
        for (const child of Array.from(node.childNodes)) {
            if (child.namespaceURI !== TABLE) continue;
            if (child.localName === 'table-row') out.push(child);
            else if (['table-rows', 'table-header-rows', 'table-row-group'].includes(child.localName)) odsRows(child, out);
        }
        return out;
    }

    const ODS_VALUE_READERS = {
        float: (cell) => odsNumber(cell),
        percentage: (cell) => odsNumber(cell),
        currency: (cell) => odsNumber(cell),
        date: (cell) => (cell.getAttributeNS(OFFICE, 'date-value') || '').replace('T00:00:00', ''),
        boolean: (cell) => cell.getAttributeNS(OFFICE, 'boolean-value') === 'true',
        time: (cell) => cell.getAttributeNS(OFFICE, 'time-value'),
    };

    function odsNumber(cell) {
        return Number(cell.getAttributeNS(OFFICE, 'value'));
    }

    function odsTextValue(cell) {
        const text = Array.from(cell.getElementsByTagNameNS(TEXT, 'p')).map((p) => p.textContent).join('\n');
        return text === '' ? null : text;
    }

    function odsCellValue(cell) {
        const type = cell.getAttributeNS(OFFICE, 'value-type');
        const known = Object.prototype.hasOwnProperty.call(ODS_VALUE_READERS, type);
        return known ? ODS_VALUE_READERS[type](cell) : odsTextValue(cell);
    }

    function odsRowCells(row) {
        const cells = [];
        const elements = Array.from(row.childNodes).filter((n) => n.namespaceURI === TABLE && /table-cell$/.test(n.localName));
        for (const cell of elements) {
            const repeat = +cell.getAttributeNS(TABLE, 'number-columns-repeated') || 1;
            const value = odsCellValue(cell);
            const times = value === null ? Math.min(repeat, 1) : Math.min(repeat, 1000);
            for (let k = 0; k < times; k++) cells.push(value);
        }
        while (cells.length && cells[cells.length - 1] === null) cells.pop();
        return cells;
    }

    function odsGrid(table) {
        const grid = [];
        for (const row of odsRows(table)) {
            const cells = odsRowCells(row);
            const repeatRows = +row.getAttributeNS(TABLE, 'number-rows-repeated') || 1;
            const times = cells.length ? Math.min(repeatRows, 1000) : 1;
            for (let k = 0; k < times; k++) grid.push(cells);
        }
        while (grid.length && !grid[grid.length - 1].length) grid.pop();
        return grid;
    }

    /** An OpenDocument spreadsheet (ods): every table as rows, repeated rows and cells expanded
     *  only where they hold something (files repeat empty cells a million times). */
    function readOpenDocument(bytes, lib) {
        const files = lib.unzip(bytes);
        if (!files['content.xml']) throw new Error('Not an OpenDocument spreadsheet (no content.xml).');
        const doc = parseXML(lib, files['content.xml']);
        return Array.from(doc.getElementsByTagNameNS(TABLE, 'table')).map((table) => {
            return { name: table.getAttributeNS(TABLE, 'name') || 'Sheet', rows: gridObjects(odsGrid(table).filter((r) => r.length)) };
        });
    }

    Object.assign(data, { readWorkbook, readOpenDocument });
})(mvData);
