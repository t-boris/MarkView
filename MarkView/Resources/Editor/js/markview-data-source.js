// Data viewers: opening a table file as an SQLite database, whatever its format.
//
// A source is {db, isSQLite, sheetNames (an Excel workbook: one table per sheet), about (a line
// about the source: rows, delimiter, row groups…), parquetDetails, schemaPanel (Arrow and Avro:
// their schema for the Schema panel), notes, rows (to load into the table "data")}.
(function (data) {
    'use strict';


    async function loadParquet(source, bytes, lib) {
        const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
        const metadata = lib.parquet.metadata(buffer);
        const total = Number(metadata.num_rows);
        const limit = 500000;
        source.rows = await lib.parquet.rows(buffer, total > limit ? { rowEnd: limit } : {});
        if (total > limit) source.notes.push('Showing the first ' + data.fmtCount(limit) + ' of ' + data.fmtCount(total) + ' rows.');
        source.parquetDetails = data.describeParquet(metadata, lib);
        source.about = metadata.row_groups.length + (metadata.row_groups.length === 1 ? ' row group' : ' row groups');
    }

    function loadArrow(source, bytes, lib) {
        const arrow = data.readArrow(bytes, lib);
        source.rows = arrow.rows;
        source.schemaPanel = arrow.schema;
        source.about = 'Arrow IPC';
    }

    function loadAvro(source, bytes, lib) {
        const avro = data.readAvro(bytes, lib);
        source.rows = avro.rows;
        source.schemaPanel = avro.schema;
        source.about = 'Avro · ' + avro.codec;
    }

    function loadSheets(source, sheets) {
        source.sheetNames = sheets.map((sheet) => sheet.name);
        sheets.forEach((sheet) => data.loadRows(source.db, sheet.rows, sheet.name));
        source.about = sheets.length + (sheets.length === 1 ? ' sheet' : ' sheets');
    }

    function loadText(source, info, bytes, lib) {
        const parsed = data.parseText(info.kind, info.name, data.decodeText(bytes), lib);
        source.rows = parsed.rows;
        parsed.errors.forEach((e) => source.notes.push(e));
        source.about = parsed.note;
    }

    const LOADERS_BY_EXTENSION = {
        arrow: loadArrow, feather: loadArrow, ipc: loadArrow, arrows: loadArrow,
        avro: loadAvro,
        xlsx: (source, bytes, lib) => loadSheets(source, data.readWorkbook(bytes, lib)),
        xlsm: (source, bytes, lib) => loadSheets(source, data.readWorkbook(bytes, lib)),
        ods: (source, bytes, lib) => loadSheets(source, data.readOpenDocument(bytes, lib)),
    };

    async function fillDatabase(source, info, bytes, lib) {
        if (info.kind === 'parquet') { await loadParquet(source, bytes, lib); return; }
        const ext = (info.name.split('.').pop() || '').toLowerCase();
        if (Object.prototype.hasOwnProperty.call(LOADERS_BY_EXTENSION, ext)) LOADERS_BY_EXTENSION[ext](source, bytes, lib);
        else loadText(source, info, bytes, lib);
    }

    data.openTableSource = async function (info, bytes, lib) {
        const SQL = await lib.sql();
        const source = { db: null, isSQLite: info.kind === 'sqlite', sheetNames: null, about: '', parquetDetails: null, schemaPanel: null, notes: [], rows: null };
        if (source.isSQLite) {
            source.db = new SQL.Database(bytes);
            return source;
        }
        source.db = new SQL.Database();
        await fillDatabase(source, info, bytes, lib);
        if (source.rows) data.loadRows(source.db, source.rows);
        return source;
    };
})(mvData);
