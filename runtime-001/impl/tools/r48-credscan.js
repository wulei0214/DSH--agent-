#!/usr/bin/env node
/**
 * RUNTIME-48 credential-mechanism scanner (read-only, secret-safe).
 *
 * Scans a container file (app.asar) in chunks and reports ONLY identifier tokens
 * it finds. It never prints surrounding text, never prints values, and refuses to
 * emit anything that looks like a secret material.
 *
 * Usage: node r48-credscan.js <container-path>
 */
'use strict';
const fs = require('fs');
const path = require('path');

const target = process.argv[2];
if (!target || !fs.existsSync(target)) {
  console.error('usage: node r48-credscan.js <container-path>');
  process.exit(2);
}

// Identifier families we care about. Each is a NAME pattern, not a value pattern.
const patterns = [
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

const counts = new Map();   // pattern -> Map(token -> count)
for (const p of patterns) counts.set(p.name, new Map());

const CHUNK = 8 * 1024 * 1024;
const OVERLAP = 4096;
const fd = fs.openSync(target, 'r');
const size = fs.fstatSync(fd).size;
let offset = 0;

while (offset < size) {
  const len = Math.min(CHUNK, size - offset);
  const buf = Buffer.allocUnsafe(len + OVERLAP);
  fs.readSync(fd, buf, 0, len, offset);
  const text = buf.toString('latin1');   // byte-preserving, no secret interpretation

  for (const p of patterns) {
    p.re.lastIndex = 0;
    let m;
    while ((m = p.re.exec(text)) !== null) {
      const token = m[0];
      // Refuse to record anything that looks like key material.
      if (/^[A-Za-z0-9_\-]{24,}$/.test(token) && !/^DSH_|_TOKEN$|API_KEY$/.test(token)) continue;
      const map = counts.get(p.name);
      map.set(token, (map.get(token) || 0) + 1);
    }
  }
  offset += len;
}
fs.closeSync(fd);

const out = { container: path.basename(target), sizeBytes: size, findings: {} };
console.log('container=' + path.basename(target) + ' size=' + size);
for (const [pname, map] of counts) {
  if (map.size === 0) continue;
  const entries = [...map.entries()].sort((a, b) => b[1] - a[1]).slice(0, 40);
  console.log('\n[' + pname + '] distinct=' + map.size);
  for (const [tok, n] of entries) console.log('  ' + tok + '  x' + n);
  out.findings[pname] = Object.fromEntries(entries);
}
if (Object.keys(out.findings).length === 0) console.log('\n(no identifier matches)');
