import Foundation

// The PNG half of `regression-runtime.mjs`: a dependency-free decoder and the regional visual comparison.

extension QARegressionRuntime {
    static let pngDecodingSource = #"""
function paethPredictor(a, b, c) {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

export function decodePNG(input) {
  const buf = Buffer.isBuffer(input) ? input : Buffer.from(input);
  const signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  if (buf.length < 8) {
    throw new Error('Invalid PNG: file is shorter than the 8-byte PNG signature.');
  }
  for (let i = 0; i < signature.length; i += 1) {
    if (buf[i] !== signature[i]) {
      throw new Error('Invalid PNG: bad file signature.');
    }
  }

  let offset = 8;
  let width = 0;
  let height = 0;
  let bitDepth = 0;
  let colorType = -1;
  let compression = 0;
  let filterMethod = 0;
  let interlace = 0;
  let ihdrSeen = false;
  let palette = null;
  let trns = null;
  const idatChunks = [];

  while (offset + 12 <= buf.length) {
    const length = buf.readUInt32BE(offset);
    const type = buf.toString('ascii', offset + 4, offset + 8);
    const dataStart = offset + 8;
    const dataEnd = dataStart + length;
    if (dataEnd + 4 > buf.length) {
      throw new Error(`Invalid PNG: truncated ${type} chunk.`);
    }
    const chunkData = buf.subarray(dataStart, dataEnd);
    offset = dataEnd + 4;

    if (type === 'IHDR') {
      if (length < 13) throw new Error('Invalid PNG: IHDR chunk is too short.');
      width = chunkData.readUInt32BE(0);
      height = chunkData.readUInt32BE(4);
      bitDepth = chunkData[8];
      colorType = chunkData[9];
      compression = chunkData[10];
      filterMethod = chunkData[11];
      interlace = chunkData[12];
      ihdrSeen = true;
    } else if (type === 'PLTE') {
      palette = chunkData;
    } else if (type === 'tRNS') {
      trns = chunkData;
    } else if (type === 'IDAT') {
      idatChunks.push(chunkData);
    } else if (type === 'IEND') {
      break;
    }
  }

  if (!ihdrSeen || width === 0 || height === 0) {
    throw new Error('Invalid PNG: missing or empty IHDR.');
  }
  if (bitDepth !== 8) {
    throw new Error(`Unsupported PNG bit depth: ${bitDepth} (expected 8-bit PNG).`);
  }
  if (compression !== 0 || filterMethod !== 0 || interlace !== 0) {
    throw new Error('Unsupported PNG encoding (only standard non-interlaced PNGs are supported).');
  }

  let bpp;
  switch (colorType) {
    case 0:
      bpp = 1;
      break;
    case 2:
      bpp = 3;
      break;
    case 3:
      if (!palette) throw new Error('Invalid indexed PNG: missing PLTE chunk.');
      bpp = 1;
      break;
    case 4:
      bpp = 2;
      break;
    case 6:
      bpp = 4;
      break;
    default:
      throw new Error(`Unsupported PNG color type: ${colorType}.`);
  }

  if (idatChunks.length === 0) {
    throw new Error('Invalid PNG: missing IDAT image data.');
  }

  const inflated = zlib.inflateSync(Buffer.concat(idatChunks));
  const stride = width * bpp;
  const expectedLength = height * (1 + stride);
  if (inflated.length < expectedLength) {
    throw new Error(`Invalid PNG: decompressed data is shorter than expected (${inflated.length} < ${expectedLength}).`);
  }

  const rgba = new Uint8Array(width * height * 4);
  let prev = new Uint8Array(stride);

  for (let y = 0; y < height; y += 1) {
    const rowOffset = y * (1 + stride);
    const filterType = inflated[rowOffset];
    const curr = new Uint8Array(stride);

    for (let x = 0; x < stride; x += 1) {
      const rawByte = inflated[rowOffset + 1 + x];
      const left = x >= bpp ? curr[x - bpp] : 0;
      const up = y > 0 ? prev[x] : 0;
      const upLeft = x >= bpp && y > 0 ? prev[x - bpp] : 0;
      let recon;
      switch (filterType) {
        case 0:
          recon = rawByte;
          break;
        case 1:
          recon = (rawByte + left) & 0xff;
          break;
        case 2:
          recon = (rawByte + up) & 0xff;
          break;
        case 3:
          recon = (rawByte + ((left + up) >> 1)) & 0xff;
          break;
        case 4:
          recon = (rawByte + paethPredictor(left, up, upLeft)) & 0xff;
          break;
        default:
          throw new Error(`Unsupported PNG filter type: ${filterType}.`);
      }
      curr[x] = recon;
    }

    const outRow = y * width * 4;
    if (colorType === 6) {
      rgba.set(curr, outRow);
    } else if (colorType === 2) {
      const trnsR = trns && trns.length >= 6 ? trns.readUInt16BE(0) : -1;
      const trnsG = trns && trns.length >= 6 ? trns.readUInt16BE(2) : -1;
      const trnsB = trns && trns.length >= 6 ? trns.readUInt16BE(4) : -1;
      for (let x = 0; x < width; x += 1) {
        const s = x * 3;
        const d = outRow + x * 4;
        const r = curr[s];
        const g = curr[s + 1];
        const b = curr[s + 2];
        rgba[d] = r;
        rgba[d + 1] = g;
        rgba[d + 2] = b;
        rgba[d + 3] = r === trnsR && g === trnsG && b === trnsB ? 0 : 255;
      }
    } else if (colorType === 0) {
      const trnsGray = trns && trns.length >= 2 ? trns.readUInt16BE(0) : -1;
      for (let x = 0; x < width; x += 1) {
        const g = curr[x];
        const d = outRow + x * 4;
        rgba[d] = g;
        rgba[d + 1] = g;
        rgba[d + 2] = g;
        rgba[d + 3] = g === trnsGray ? 0 : 255;
      }
    } else if (colorType === 4) {
      for (let x = 0; x < width; x += 1) {
        const g = curr[x * 2];
        const a = curr[x * 2 + 1];
        const d = outRow + x * 4;
        rgba[d] = g;
        rgba[d + 1] = g;
        rgba[d + 2] = g;
        rgba[d + 3] = a;
      }
    } else if (colorType === 3) {
      for (let x = 0; x < width; x += 1) {
        const idx = curr[x];
        const p = idx * 3;
        const d = outRow + x * 4;
        rgba[d] = p + 2 < palette.length ? palette[p] : 0;
        rgba[d + 1] = p + 2 < palette.length ? palette[p + 1] : 0;
        rgba[d + 2] = p + 2 < palette.length ? palette[p + 2] : 0;
        rgba[d + 3] = trns && idx < trns.length ? trns[idx] : 255;
      }
    }

    prev = curr;
  }

  return { width, height, rgba };
}
"""#

    static let visualComparisonSource = #"""
export function comparePNGs(actualBuffer, referenceBuffer, tolerance = {}) {
  const actual = decodePNG(actualBuffer);
  const reference = decodePNG(referenceBuffer);
  const maxDiffPixelRatio = typeof tolerance.maxDiffPixelRatio === 'number' ? tolerance.maxDiffPixelRatio : 0.01;
  const maxDiffPixels = typeof tolerance.maxDiffPixels === 'number' ? tolerance.maxDiffPixels : null;
  const threshold = typeof tolerance.threshold === 'number' ? tolerance.threshold : 0.2;

  if (actual.width !== reference.width || actual.height !== reference.height) {
    const totalPixels = Math.max(actual.width * actual.height, reference.width * reference.height);
    return {
      matched: false,
      dimensionMismatch: true,
      diffPixels: totalPixels,
      totalPixels,
      diffRatio: 1,
      actualWidth: actual.width,
      actualHeight: actual.height,
      referenceWidth: reference.width,
      referenceHeight: reference.height,
      reason: `Captured image dimensions (${actual.width}x${actual.height}) differ from reference image (${reference.width}x${reference.height}).`,
    };
  }

  const totalPixels = actual.width * actual.height;
  let diffPixels = 0;
  for (let i = 0; i < totalPixels; i += 1) {
    const o = i * 4;
    const delta =
      Math.max(
        Math.abs(actual.rgba[o] - reference.rgba[o]),
        Math.abs(actual.rgba[o + 1] - reference.rgba[o + 1]),
        Math.abs(actual.rgba[o + 2] - reference.rgba[o + 2]),
        Math.abs(actual.rgba[o + 3] - reference.rgba[o + 3])
      ) / 255;
    if (delta > threshold) {
      diffPixels += 1;
    }
  }

  const diffRatio = totalPixels > 0 ? diffPixels / totalPixels : 0;
  const exceededRatio = diffRatio > maxDiffPixelRatio;
  const exceededCount = maxDiffPixels !== null && diffPixels > maxDiffPixels;
  const matched = !exceededRatio && !exceededCount;
  const toleranceDesc =
    maxDiffPixels !== null
      ? `maxDiffPixelRatio=${maxDiffPixelRatio}, maxDiffPixels=${maxDiffPixels}, threshold=${threshold}`
      : `maxDiffPixelRatio=${maxDiffPixelRatio}, threshold=${threshold}`;

  const reason = matched
    ? `Visual region matched within tolerance (${diffPixels}/${totalPixels} differing pixels, ratio ${diffRatio.toFixed(4)}).`
    : `Visual region differed by ${diffPixels}/${totalPixels} pixels (ratio ${diffRatio.toFixed(4)}), exceeding allowed tolerance (${toleranceDesc}).`;

  return {
    matched,
    dimensionMismatch: false,
    diffPixels,
    totalPixels,
    diffRatio,
    actualWidth: actual.width,
    actualHeight: actual.height,
    referenceWidth: reference.width,
    referenceHeight: reference.height,
    reason,
  };
}

export async function expectVisualRegionMatch(page, testInfo, { referencePath, region, rendering = {}, tolerance = {} }) {
  await page.evaluate(async () => {
    if (document.fonts && document.fonts.ready) {
      await document.fonts.ready;
    }
  });

  const animations = rendering.animations || 'disabled';
  let actualBuffer;
  if (region && region.kind === 'element') {
    await region.locator.waitFor({ state: 'visible' });
    actualBuffer = await region.locator.screenshot({ animations });
  } else if (region && region.kind === 'clip') {
    actualBuffer = await page.screenshot({ clip: region.clip, animations });
  } else {
    throw new Error('[QA_VISUAL_MISMATCH] Invalid capture region: expected "element" or "clip".');
  }

  const resolvedRefPath = referencePath instanceof URL ? fileURLToPath(referencePath) : String(referencePath);
  const referenceBuffer = fs.readFileSync(resolvedRefPath);
  const comparison = comparePNGs(actualBuffer, referenceBuffer, tolerance);

  if (!comparison.matched) {
    if (testInfo && typeof testInfo.attach === 'function') {
      await testInfo.attach('expected.png', { body: referenceBuffer, contentType: 'image/png' });
      await testInfo.attach('actual.png', { body: actualBuffer, contentType: 'image/png' });
    }
    throw new Error(`[QA_VISUAL_MISMATCH] ${comparison.reason}`);
  }

  return comparison;
}
"""#
}
