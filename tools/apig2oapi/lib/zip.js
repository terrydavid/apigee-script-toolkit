'use strict';

const fs = require('fs');
const path = require('path');
const zlib = require('zlib');

const EOCD_SIG = 0x06054b50;
const CEN_SIG = 0x02014b50;
const LOC_SIG = 0x04034b50;

function findEocdOffset(buf) {
  const minOffset = Math.max(0, buf.length - 65557);
  for (let i = buf.length - 22; i >= minOffset; i -= 1) {
    if (buf.readUInt32LE(i) === EOCD_SIG) {
      const commentLen = buf.readUInt16LE(i + 20);
      if (i + 22 + commentLen === buf.length) {
        return i;
      }
    }
  }
  for (let i = buf.length - 22; i >= minOffset; i -= 1) {
    if (buf.readUInt32LE(i) === EOCD_SIG) {
      return i;
    }
  }
  return -1;
}

function extractZip(zipPath, destDir) {
  const buf = fs.readFileSync(zipPath);
  if (buf.length < 22) {
    throw new Error(`Invalid ZIP archive (too short): ${zipPath}`);
  }
  const eocd = findEocdOffset(buf);
  if (eocd < 0) {
    throw new Error(`Invalid ZIP archive (missing central directory): ${zipPath}`);
  }

  const totalEntries = buf.readUInt16LE(eocd + 10);
  const cdSize = buf.readUInt32LE(eocd + 12);
  const cdOffset = buf.readUInt32LE(eocd + 16);
  if (cdOffset + cdSize > buf.length) {
    throw new Error(`Corrupt ZIP central directory in ${zipPath}`);
  }

  const absDest = path.resolve(destDir);
  fs.mkdirSync(absDest, { recursive: true });
  const destPrefix = absDest.endsWith(path.sep) ? absDest : absDest + path.sep;

  let pos = cdOffset;
  for (let idx = 0; idx < totalEntries; idx += 1) {
    if (pos + 46 > buf.length || buf.readUInt32LE(pos) !== CEN_SIG) {
      throw new Error(`Corrupt ZIP central directory entry at offset ${pos}`);
    }
    const flags = buf.readUInt16LE(pos + 8);
    const method = buf.readUInt16LE(pos + 10);
    const compSize = buf.readUInt32LE(pos + 20);
    const uncompSize = buf.readUInt32LE(pos + 24);
    const nameLen = buf.readUInt16LE(pos + 28);
    const extraLen = buf.readUInt16LE(pos + 30);
    const commentLen = buf.readUInt16LE(pos + 32);
    const externalAttr = buf.readUInt32LE(pos + 38);
    const localOffset = buf.readUInt32LE(pos + 42);

    const encoding = (flags & 0x0800) !== 0 ? 'utf8' : 'utf8';
    const rawName = buf.slice(pos + 46, pos + 46 + nameLen).toString(encoding);
    pos += 46 + nameLen + extraLen + commentLen;

    const normalizedRel = rawName.replace(/\\/g, '/');
    if (!normalizedRel || normalizedRel === '/') {
      continue;
    }
    if (normalizedRel.startsWith('/') || normalizedRel.includes('\0')) {
      throw new Error(`Refusing unsafe ZIP entry path: ${rawName}`);
    }

    const outPath = path.resolve(absDest, normalizedRel);
    if (outPath !== absDest && !outPath.startsWith(destPrefix)) {
      throw new Error(`Refusing ZIP path traversal entry: ${rawName}`);
    }

    const unixMode = (externalAttr >>> 16) & 0xffff;
    const isSymlink = (unixMode & 0xf000) === 0xa000;
    if (isSymlink) {
      throw new Error(`Refusing symbolic link entry in ZIP archive: ${rawName}`);
    }

    if (normalizedRel.endsWith('/')) {
      fs.mkdirSync(outPath, { recursive: true });
      continue;
    }

    if (localOffset + 30 > buf.length || buf.readUInt32LE(localOffset) !== LOC_SIG) {
      throw new Error(`Corrupt ZIP local file header for ${rawName}`);
    }
    const localNameLen = buf.readUInt16LE(localOffset + 26);
    const localExtraLen = buf.readUInt16LE(localOffset + 28);
    const dataStart = localOffset + 30 + localNameLen + localExtraLen;
    const dataEnd = dataStart + compSize;
    if (dataEnd > buf.length) {
      throw new Error(`Truncated ZIP entry payload for ${rawName}`);
    }

    const rawData = buf.slice(dataStart, dataEnd);
    let content;
    if (method === 0) {
      content = rawData;
    } else if (method === 8) {
      content = zlib.inflateRawSync(rawData);
    } else {
      throw new Error(`Unsupported ZIP compression method ${method} for ${rawName}`);
    }

    if (uncompSize !== 0xffffffff && content.length !== uncompSize) {
      throw new Error(`Uncompressed size mismatch for ${rawName}`);
    }

    fs.mkdirSync(path.dirname(outPath), { recursive: true });
    fs.writeFileSync(outPath, content);
  }
}

module.exports = {
  extractZip
};
