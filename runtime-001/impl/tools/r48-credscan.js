#!/usr/bin/env node
/**
 * RUNTIME-48 credential-mechanism scanner (read-only, secret-safe) - revision 2.
 *
 * Fixes a buffer-boundary defect in revision 1:
 *   const buf = Buffer.allocUnsafe(len + OVERLAP);
 *   fs.readSync(fd, buf, 0, len, offset);   // only `len` bytes filled
 *   buf.toString('latin1');                 // scanned len + OVERLAP bytes
 * i.e. the overlap region was never read and uninitialised memory was scanned.
 * Revision 2 reads the overlap for real, scans only bytes that were read, and
 * counts each identifier exactly once by attributing it to the chunk in which it
 * STARTS.
 *
 * Output policy (unchanged): identifier names and counts only. No surrounding
 * text, no values, no key material.
 *
 * CLI:   node r48-credscan.js <container-path>
 * Module: require('./r48-credscan.js') -> { scanFile, scanChunkText, PATTERNS }
 */
'use strict';

const fs = require('fs');
const path = require('path');

// Identifier families we care about. Each is a NAME pattern, not a value pattern.
const PATTERNS = [
  { name: 'env:DSH_*', re: /DSH_[A-Z0-9_]{2,40}/g },
  { name: 'env:*API_KEY', re: /[A-Z][A-Z0-9_]{1,30}API_KEY/g },
  { name: 'env:*_TOKEN', re: /[A-Z][A-Z0-9_]{1,30}_TOKEN/g },
  { name: 'file:credentials.yaml', re: /\.credentials\.ya?ml/gi },
  { name: 'api:keytar', re: /\bkeytar\b/gi },
  { name: 'api:safeStorage', re: /\bsafeStorage\b/g },
  { name: 'api:DPAPI', re: /\b(DPAPI|CryptProtectData|CryptUnprotectData)\b/g },
  { name: 'api:CredentialManager', re: /\bCred(ential)?(Read|Write|Enumerate)[A-Za-z]*\b/g },
  { name: 'api:osKeychain', re: /\b(keychain|libsecret|secret-service)\b/gi },
  { name: 'cfg:apiKeyField', re: /\b(api_?key|apikey)\b/gi },
  { name: 'cfg:authHeader', re: /\b(authorization|bearer)\b/gi }
];

const DEFAULT_CHUNK = 8 * 1024 * 1024;
const DEFAULT_OVERLAP = 4096;

/** Refuse to record anything that could be key material. */
function isTokenLike(value) {
  if (!/^[A-Za-z0-9_\-]{24,}$/.test(value)) return false;
  return !/^DSH_|_TOKEN$|API_KEY$/.test(value);
}

/**
 * Scan one decoded chunk.
 * @param {string} text      decoded bytes actually read for this window
 * @param {number} primaryLen number of bytes belonging to THIS chunk (rest is overlap)
 * @param {Map}    counts    pattern name -> Map(token -> count)
 */
function scanChunkText(text, primaryLen, counts) {
  for (const p of PATTERNS) {
    p.re.lastIndex = 0;
    let m;
    while ((m = p.re.exec(text)) !== null) {
      // Attribute the match to the chunk where it STARTS, so an identifier that
      // straddles a boundary is counted exactly once (by the earlier chunk).
      if (m.index >= primaryLen) continue;
      const token = m[0];
      if (isTokenLike(token)) continue;
      const map = counts.get(p.name);
      map.set(token, (map.get(token) || 0) + 1);
    }
  }
}

/**
 * Read exactly `want` bytes at `offset`, looping over short reads.
 * @param {function} readSync injectable for short-read tests; defaults to fs.readSync
 */
function readExact(fd, want, offset, readSync) {
  const read = readSync || fs.readSync;
  const buf = Buffer.alloc(want);           // zero-filled, and only `want` bytes
  let got = 0;
  while (got < want) {
    const n = read(fd, buf, got, want - got, offset + got);
    if (n === 0) break;                      // EOF earlier than expected
    got += n;
  }
  return got === want ? buf : buf.subarray(0, got);
}

/**
 * Scan a file.
 * @returns {{ok:boolean, error?:string, sizeBytes:number, chunks:number,
 *            findings:Object<string,Object<string,number>>, counts:Map}}
 */
function scanFile(filePath, options) {
  const chunkSize = (options && options.chunkSize) || DEFAULT_CHUNK;
  const overlap = (options && options.overlap) || DEFAULT_OVERLAP;

  const counts = new Map();
  for (const p of PATTERNS) counts.set(p.name, new Map());

  const result = { ok: false, sizeBytes: 0, chunks: 0, findings: {}, counts, bytesRead: 0, bytesScanned: 0 };

  let fd;
  try {
    fd = fs.openSync(filePath, 'r');
    const st = fs.fstatSync(fd);
    if (st.isDirectory()) {
      throw new Error('target is a directory, not a file');
    }
    const size = st.size;
    result.sizeBytes = size;

    let offset = 0;
    while (offset < size) {
      const primaryLen = Math.min(chunkSize, size - offset);
      const want = Math.min(primaryLen + overlap, size - offset);
      const buf = readExact(fd, want, offset, options && options.readSync);
      // Must be the FULL window: `primaryLen <= buf.length < want` means the
      // overlap was not actually read, so a boundary identifier could be missed
      // while still reporting success.
      if (buf.length !== want) {
        throw new Error('short read at offset ' + offset +
                        ' (got ' + buf.length + ', want ' + want + ', primary ' + primaryLen + ')');
      }
      // latin1 is 1 byte per char, so string offsets == byte offsets.
      const chunkText = buf.toString('latin1');
      result.bytesRead += buf.length;
      result.bytesScanned += chunkText.length;   // must equal bytesRead: no unread tail
      scanChunkText(chunkText, primaryLen, counts);
      result.chunks += 1;
      offset += primaryLen;
    }
    result.ok = true;
  } catch (err) {
    result.ok = false;
    result.error = err && err.message ? err.message : String(err);
  } finally {
    if (fd !== undefined) {
      try { fs.closeSync(fd); } catch (_) { /* ignore close errors */ }
    }
  }

  for (const [pname, map] of counts) {
    if (map.size === 0) continue;
    const entries = [...map.entries()].sort((a, b) => b[1] - a[1]);
    result.findings[pname] = Object.fromEntries(entries);
  }
  return result;
}

function main(argv) {
  const target = argv[2];
  if (!target) {
    console.error('usage: node r48-credscan.js <container-path>');
    return 2;
  }
  const res = scanFile(target);
  if (!res.ok) {
    console.error('scan_failed=' + (res.error || 'unknown error'));
    console.error('target=' + target);
    return 3;
  }
  console.log('container=' + path.basename(target) + ' size=' + res.sizeBytes + ' chunks=' + res.chunks);
  const names = Object.keys(res.findings);
  if (names.length === 0) {
    console.log('(no identifier matches)');
  } else {
    for (const pname of names) {
      const entries = Object.entries(res.findings[pname]);
      console.log('\n[' + pname + '] distinct=' + entries.length);
      for (const [tok, n] of entries.slice(0, 40)) console.log('  ' + tok + '  x' + n);
    }
  }
  return 0;
}

module.exports = { scanFile, scanChunkText, PATTERNS, DEFAULT_CHUNK, DEFAULT_OVERLAP };

if (require.main === module) {
  process.exit(main(process.argv));
}
