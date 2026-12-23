// Data viewers: binary table formats (Arrow IPC, Avro, Parquet metadata).
(function (data) {
    'use strict';


    function arrowCell(column, row, type) {
        let v = column ? column.get(row) : null;
        if (v && typeof v === 'object' && typeof v.toJSON === 'function' && !(v instanceof Date)) v = v.toJSON();
        if (typeof v === 'number' && /^Timestamp|^Date/.test(type)) v = new Date(v);
        return v;
    }

    function arrowRows(table, limit) {
        const names = table.schema.fields.map((f) => f.name);
        const columns = names.map((_, i) => table.getChildAt(i));
        const rows = new Array(limit);
        for (let r = 0; r < limit; r++) {
            const o = {};
            for (let c = 0; c < names.length; c++) o[names[c]] = arrowCell(columns[c], r, String(table.schema.fields[c].type));
            rows[r] = o;
        }
        return rows;
    }

    function arrowSchemaHTML(table, limit) {
        const fields = table.schema.fields.map((f) => '<tr><td>' + data.esc(f.name) + '</td><td>' + data.esc(String(f.type)) + (f.nullable ? ' · nullable' : '') + '</td></tr>').join('');
        const shown = table.numRows > limit ? ' (first ' + data.fmtCount(limit) + ' shown)' : '';
        return '<h4>Arrow schema</h4><table>' + fields + '</table>'
            + '<p>' + data.fmtCount(table.numRows) + ' rows' + shown + ', ' + table.batches.length + ' record batches</p>';
    }

    /** An Arrow IPC file or stream (Feather v2): rows and its schema. */
    function readArrow(bytes, lib) {
        const table = lib.arrowTable(bytes);
        const limit = Math.min(table.numRows, 500000);
        return { rows: arrowRows(table, limit), schema: arrowSchemaHTML(table, limit) };
    }

    const utf8 = new TextDecoder();

    function AvroReader(buf) {
        this.buf = buf; this.p = 0;
        this.view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
    }
    // A variable-length, zig-zag encoded integer.
    AvroReader.prototype.long = function () {
        const n = this.varint();
        return n % 2 === 0 ? n / 2 : -(n + 1) / 2;
    };
    AvroReader.prototype.varint = function () {
        let n = 0, scale = 1, b;
        do { b = this.buf[this.p++]; n += (b & 0x7f) * scale; scale *= 128; } while (b & 0x80);
        return n;
    };
    AvroReader.prototype.take = function (n) { const out = this.buf.subarray(this.p, this.p + n); this.p += n; return out; };
    AvroReader.prototype.bytes = function () { return this.take(this.long()); };
    AvroReader.prototype.string = function () { return utf8.decode(this.bytes()); };
    AvroReader.prototype.float = function () { const v = this.view.getFloat32(this.p, true); this.p += 4; return v; };
    AvroReader.prototype.double = function () { const v = this.view.getFloat64(this.p, true); this.p += 8; return v; };
    // Arrays and maps come in blocks, ended by an empty one; a negative count is followed by the block's size.
    AvroReader.prototype.blocks = function (readItem) {
        for (let count = this.long(); count !== 0; count = this.long()) {
            if (count < 0) { count = -count; this.long(); }
            for (let i = 0; i < count; i++) readItem();
        }
    };

    function avroHeader(bytes) {
        const header = new AvroReader(bytes);
        header.p = 4;
        const meta = {};
        header.blocks(() => { const key = header.string(); meta[key] = header.bytes(); });
        const schema = JSON.parse(utf8.decode(meta['avro.schema'] || new Uint8Array()));
        const codec = meta['avro.codec'] ? utf8.decode(meta['avro.codec']) : 'null';
        header.p += 16; // the sync marker
        return { header, schema, codec };
    }

    // Records, enums and fixed types by their names, so that a later mention can refer to them.
    function registerAvroTypes(named, type, namespace) {
        if (Array.isArray(type)) { type.forEach((t) => registerAvroTypes(named, t, namespace)); return; }
        if (!type || typeof type !== 'object') return;
        const ns = type.namespace || namespace;
        registerAvroName(named, type, ns);
        if (type.fields) type.fields.forEach((f) => registerAvroTypes(named, f.type, ns));
        if (type.items) registerAvroTypes(named, type.items, ns);
        if (type.values) registerAvroTypes(named, type.values, ns);
    }

    function registerAvroName(named, type, ns) {
        if (!type.name || !['record', 'error', 'enum', 'fixed'].includes(type.type)) return;
        named[type.name] = type;
        if (ns && !type.name.includes('.')) named[ns + '.' + type.name] = type;
    }

    const AVRO_PRIMITIVES = {
        null: () => null,
        boolean: (r) => r.buf[r.p++] !== 0,
        int: (r) => r.long(),
        long: (r) => r.long(),
        float: (r) => r.float(),
        double: (r) => r.double(),
        bytes: (r) => r.bytes(),
        string: (r) => r.string(),
    };

    // `avro` is {named, reader}.
    function readAvroValue(avro, type) {
        if (typeof type === 'string') return readAvroNamed(avro, type);
        if (Array.isArray(type)) return readAvroValue(avro, type[avro.reader.long()]);
        const complex = Object.prototype.hasOwnProperty.call(AVRO_COMPLEX, type.type) ? AVRO_COMPLEX[type.type] : readAvroLogical;
        return complex(avro, type);
    }

    function readAvroNamed(avro, name) {
        if (Object.prototype.hasOwnProperty.call(AVRO_PRIMITIVES, name)) return AVRO_PRIMITIVES[name](avro.reader);
        if (avro.named[name]) return readAvroValue(avro, avro.named[name]);
        throw new Error('Unknown Avro type ' + name);
    }

    function readAvroRecord(avro, type) {
        const o = {};
        for (const field of type.fields) o[field.name] = readAvroValue(avro, field.type);
        return o;
    }

    function readAvroArray(avro, type) {
        const out = [];
        avro.reader.blocks(() => out.push(readAvroValue(avro, type.items)));
        return out;
    }

    function readAvroMap(avro, type) {
        const out = {};
        avro.reader.blocks(() => { const key = avro.reader.string(); out[key] = readAvroValue(avro, type.values); });
        return out;
    }

    function readAvroFixed(avro, type) {
        const out = avro.reader.take(type.size);
        return type.logicalType === 'decimal' ? avroDecimal(out, type.scale) : out;
    }

    const AVRO_COMPLEX = {
        record: readAvroRecord,
        error: readAvroRecord,
        enum: (avro, type) => type.symbols[avro.reader.long()],
        array: readAvroArray,
        map: readAvroMap,
        fixed: readAvroFixed,
    };

    function isoTime(ms) {
        return new Date(ms).toISOString();
    }

    const AVRO_LOGICAL = {
        'date': (v) => typeof v === 'number' ? isoTime(v * 86400000).slice(0, 10) : v,
        'timestamp-millis': (v) => isoTime(v),
        'local-timestamp-millis': (v) => isoTime(v),
        'timestamp-micros': (v) => isoTime(v / 1000),
        'local-timestamp-micros': (v) => isoTime(v / 1000),
        'time-millis': (v) => new Date(v).toISOString().slice(11, 23),
        'decimal': (v, type) => v instanceof Uint8Array ? avroDecimal(v, type.scale) : v,
    };

    // A primitive written as an object, possibly with a logical type over it.
    function readAvroLogical(avro, type) {
        const v = readAvroValue(avro, type.type);
        const logical = type.logicalType;
        return Object.prototype.hasOwnProperty.call(AVRO_LOGICAL, logical) ? AVRO_LOGICAL[logical](v, type) : v;
    }

    // Two's complement big-endian bytes as a decimal string with `scale` fraction digits.
    function signedBigInt(bytes) {
        let n = 0n;
        for (const b of bytes) n = (n << 8n) | BigInt(b);
        if (bytes.length && bytes[0] & 0x80) n -= 1n << BigInt(bytes.length * 8);
        return n;
    }

    function avroDecimal(bytes, scale) {
        const n = signedBigInt(bytes);
        const negative = n < 0n;
        let digits = (negative ? -n : n).toString().padStart((scale || 0) + 1, '0');
        if (scale) digits = digits.slice(0, -scale) + '.' + digits.slice(-scale);
        return (negative ? '-' : '') + digits;
    }

    function unsnappy(block, lib) {
        const body = block.subarray(0, block.length - 4); // a CRC-32 follows
        const preamble = new AvroReader(body);
        const length = preamble.varint();
        return lib.snappy(body, length);
    }

    function decompressAvro(block, codec, lib) {
        if (codec === 'deflate') return lib.inflate(block);
        if (codec === 'snappy') return unsnappy(block, lib);
        if (codec !== 'null') throw new Error('Avro codec ' + codec + ' is not supported (null, deflate and snappy are).');
        return block;
    }

    function avroRow(value) {
        const isRecord = value && typeof value === 'object' && !Array.isArray(value) && !(value instanceof Uint8Array);
        return isRecord ? data.flatten(value) : { value };
    }

    /** An Avro object container file: its schema from the header, blocks with the null, deflate or
     *  snappy codec, and every Avro type (records, enums, arrays, maps, unions, fixed, logical types). */
    function readAvro(bytes, lib) {
        if (!(bytes[0] === 0x4f && bytes[1] === 0x62 && bytes[2] === 0x6a && bytes[3] === 1)) throw new Error('Not an Avro object container file.');
        const { header, schema, codec } = avroHeader(bytes);
        const named = {};
        registerAvroTypes(named, schema, schema.namespace);
        const rows = [];
        while (header.p < bytes.length && rows.length < 500000) {
            const count = header.long();
            const size = header.long();
            const block = bytes.subarray(header.p, header.p + size);
            header.p += size + 16; // the block, then the sync marker
            const avro = { named, reader: new AvroReader(decompressAvro(block, codec, lib)) };
            for (let i = 0; i < count; i++) rows.push(avroRow(readAvroValue(avro, schema)));
        }
        return { rows, codec, schema: '<h4>Avro schema</h4><pre>' + data.esc(JSON.stringify(schema, null, 2)) + '</pre>' };
    }

    function parquetType(child) {
        const el = child.element;
        if (el.logical_type) return el.logical_type.type || JSON.stringify(el.logical_type);
        return el.converted_type || el.type || (child.children && child.children.length ? 'group' : '');
    }

    const PARQUET_REPETITION = { OPTIONAL: ' · nullable', REPEATED: ' · repeated' };

    function parquetFieldRow(child) {
        const el = child.element;
        return '<tr><td>' + data.esc(el.name) + '</td><td>' + data.esc(String(parquetType(child))) + (PARQUET_REPETITION[el.repetition_type] || '') + '</td></tr>';
    }

    function parquetKeyValues(metadata) {
        return (metadata.key_value_metadata || []).filter((e) => e.key !== 'ARROW:schema')
            .map((e) => '<tr><td>' + data.esc(e.key) + '</td><td><pre>' + data.esc(String(e.value || '').slice(0, 2000)) + '</pre></td></tr>').join('');
    }

    function parquetCodecs(metadata) {
        const codecs = new Set();
        metadata.row_groups.forEach((g) => g.columns.forEach((c) => c.meta_data && codecs.add(c.meta_data.codec)));
        return [...codecs].join(', ') || '—';
    }

    function describeParquet(metadata, lib) {
        const schema = lib.parquet.schema(metadata);
        const codecs = parquetCodecs(metadata);
        const fields = (schema.children || []).map(parquetFieldRow).join('');
        const kv = parquetKeyValues(metadata);
        return '<h4>Parquet</h4><table>'
            + '<tr><td>Rows</td><td>' + data.fmtCount(Number(metadata.num_rows)) + '</td></tr>'
            + '<tr><td>Row groups</td><td>' + metadata.row_groups.length + '</td></tr>'
            + '<tr><td>Compression</td><td>' + data.esc(codecs) + '</td></tr>'
            + '<tr><td>Format version</td><td>' + data.esc(String(metadata.version)) + '</td></tr>'
            + '<tr><td>Created by</td><td>' + data.esc(metadata.created_by || '—') + '</td></tr></table>'
            + '<h4>Columns</h4><table>' + fields + '</table>' + (kv ? '<h4>Metadata</h4><table>' + kv + '</table>' : '');
    }

    Object.assign(data, { readArrow, readAvro, describeParquet });
})(mvData);
