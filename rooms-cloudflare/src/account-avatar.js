const signature = [137, 80, 78, 71, 13, 10, 26, 10];
const maxDimension = 256;
const crcTable = Uint32Array.from({ length: 256 }, (_, value) => {
  for (let bit = 0; bit < 8; bit++) {
    value = (value & 1 ? 0xedb88320 : 0) ^ (value >>> 1);
  }
  return value >>> 0;
});

const crc32 = (bytes) => {
  let crc = 0xffffffff;
  for (const byte of bytes) crc = crcTable[(crc ^ byte) & 255] ^ (crc >>> 8);
  return (crc ^ 0xffffffff) >>> 0;
};

function concatenate(chunks) {
  const joined = new Uint8Array(chunks.reduce((length, chunk) => length + chunk.byteLength, 0));
  let offset = 0;
  for (const chunk of chunks) {
    joined.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return joined;
}

async function validPixels(compressed, stride, height) {
  const reader = new Blob(compressed).stream().pipeThrough(new DecompressionStream('deflate')).getReader();
  let offset = 0;
  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) return offset === stride * height;
      if (offset + value.byteLength > stride * height) return false;
      const nextFilter = (stride - offset % stride) % stride;
      for (let i = nextFilter; i < value.byteLength; i += stride) {
        if (value[i] > 4) return false;
      }
      offset += value.byteLength;
    }
  } catch {
    return false;
  } finally {
    await reader.cancel().catch(() => {});
  }
}

export async function sanitizeAvatar(bytes) {
  if (!signature.every((value, index) => bytes[index] === value)) return null;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const retained = [bytes.subarray(0, 8)];
  const compressed = [];
  let stride = 0;
  let height = 0;
  let passedImageData = false;
  for (let offset = 8; offset <= bytes.byteLength - 12;) {
    const length = view.getUint32(offset);
    const dataStart = offset + 8;
    const dataEnd = dataStart + length;
    const end = dataEnd + 4;
    if (end > bytes.byteLength) return null;
    const code = String.fromCharCode(...bytes.subarray(offset + 4, dataStart));
    if (crc32(bytes.subarray(offset + 4, dataEnd)) !== view.getUint32(dataEnd)) return null;
    if (code === 'IHDR') {
      if (offset !== 8 || length !== 13) return null;
      const width = view.getUint32(dataStart);
      height = view.getUint32(dataStart + 4);
      const colorType = bytes[dataStart + 9];
      if (width < 1 || height < 1 || width > maxDimension || height > maxDimension ||
          bytes[dataStart + 8] !== 8 || (colorType !== 2 && colorType !== 6) ||
          bytes[dataStart + 10] !== 0 || bytes[dataStart + 11] !== 0 ||
          bytes[dataStart + 12] !== 0) return null;
      stride = width * (colorType === 6 ? 4 : 3) + 1;
      retained.push(bytes.subarray(offset, end));
    } else {
      if (!stride) return null;
      if (code === 'IDAT') {
        if (passedImageData) return null;
        compressed.push(bytes.subarray(dataStart, dataEnd));
        retained.push(bytes.subarray(offset, end));
      } else if (code === 'IEND') {
        if (length !== 0 || end !== bytes.byteLength || !compressed.length ||
            !await validPixels(compressed, stride, height)) return null;
        retained.push(bytes.subarray(offset, end));
        return concatenate(retained);
      } else {
        // Re-emit only necessary chunks; this discards EXIF and text metadata.
        if (!/^[a-z][A-Za-z]{3}$/.test(code) || ['acTL', 'fcTL', 'fdAT', 'tRNS'].includes(code)) {
          return null;
        }
        passedImageData ||= compressed.length > 0;
      }
    }
    offset = end;
  }
  return null;
}
