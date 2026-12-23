// Minimal PNG encoder for testing decodePNG & comparePNGs across color types and filters.
import zlib from 'node:zlib';

const crcTable = new Uint32Array(256);
for (let n = 0; n < 256; n += 1) {
  let c = n;
  for (let k = 0; k < 8; k += 1) {
    c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
  }
  crcTable[n] = c >>> 0;
}
function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i += 1) {
    c = crcTable[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}
function pngChunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length, 0);
  const t = Buffer.from(type, 'ascii');
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(Buffer.concat([t, data])), 0);
  return Buffer.concat([len, t, data, crcBuf]);
}
function paeth(a, b, c) {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}
// The byte a PNG row filter stores for `value`; a filter type outside 0..4 stores nothing (the byte stays zero).
function filteredByte(filterType, value, { left, up, upLeft }) {
  if (filterType === 0) return value;
  if (filterType === 1) return (value - left) & 0xff;
  if (filterType === 2) return (value - up) & 0xff;
  if (filterType === 3) return (value - ((left + up) >> 1)) & 0xff;
  if (filterType === 4) return (value - paeth(left, up, upLeft)) & 0xff;
  return undefined;
}
export function encodePNG({ width, height, colorType = 6, rawRows, filterTypes = null, palette = null, trns = null }) {
  const bpp = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 }[colorType];
  const stride = width * bpp;
  const scanlines = [];
  let prev = new Uint8Array(stride);
  for (let y = 0; y < height; y += 1) {
    const f = filterTypes ? filterTypes[y % filterTypes.length] : 0;
    const curr = rawRows[y];
    const row = Buffer.alloc(1 + stride);
    row[0] = f;
    for (let x = 0; x < stride; x += 1) {
      const left = x >= bpp ? curr[x - bpp] : 0;
      const up = y > 0 ? prev[x] : 0;
      const upLeft = x >= bpp && y > 0 ? prev[x - bpp] : 0;
      row[1 + x] = filteredByte(f, curr[x], { left, up, upLeft });
    }
    scanlines.push(row);
    prev = curr;
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bitDepth
  ihdr[9] = colorType;
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;
  const sig = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const chunks = [pngChunk('IHDR', ihdr)];
  if (palette) chunks.push(pngChunk('PLTE', Buffer.from(palette)));
  if (trns) chunks.push(pngChunk('tRNS', Buffer.from(trns)));
  chunks.push(pngChunk('IDAT', zlib.deflateSync(Buffer.concat(scanlines))));
  chunks.push(pngChunk('IEND', Buffer.alloc(0)));
  return Buffer.concat([sig, ...chunks]);
}
export function solidRGBA({ width, height }, [r, g, b, a = 255], filterTypes = [0]) {
  const rows = [];
  for (let y = 0; y < height; y += 1) {
    const row = new Uint8Array(width * 4);
    for (let x = 0; x < width; x += 1) {
      row[x * 4] = r;
      row[x * 4 + 1] = g;
      row[x * 4 + 2] = b;
      row[x * 4 + 3] = a;
    }
    rows.push(row);
  }
  return encodePNG({ width, height, colorType: 6, rawRows: rows, filterTypes });
}
