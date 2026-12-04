#!/usr/bin/env node
/**
 * RUNTIME-48 scanner boundary tests.
 *
 * These tests exercise the REAL scanner (`scanFile` from r48-credscan.js) against
 * generated fixtures and assert the final hit results. They do not grep the
 * scanner's source for keywords.
 *
 * Required coverage:
 *   1 identifier entirely inside one chunk
 *   2 identifier straddling a chunk boundary
 *   3 file smaller than one chunk
 *   4 file length exactly one chunk
 *   5 last chunk shorter than OVERLAP
 *   6 empty file
 *   7 missing / unreadable target
 *   8 no uninitialised buffer bytes leak into results
 *
 * Fixtures are written under a private temp dir and deleted afterwards.
 */
'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const { scanFile } = require('./r48-credscan.js');

const results = [];
let failures = 0;

function check(id, desc, fn) {
  let ok = false;
  let detail = '';
  try {
    const r = fn();
    ok = r.ok;
    detail = r.detail;
  } catch (err) {
    ok = false;
    detail = 'threw: ' + (err && err.message ? err.message : String(err));
  }
  if (!ok) failures++;
  results.push({ id, desc, ok, detail });
  console.log('  ' + (ok ? '[PASS]' : '[FAIL]') + ' ' + id + '  ' + desc + '  -> ' + detail);
}

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'r48cred-'));
function tmpFile(name, buffer) {
  const p = path.join(tmpRoot, name);
  fs.writeFileSync(p, buffer);
  return p;
}

const MARK = 'DEEPSEEK_API_KEY';

// ---------------------------------------------------------------- 1 in-chunk
check('B1', 'identifier entirely inside one chunk', () => {
  const buf = Buffer.from('x'.repeat(100) + MARK + 'y'.repeat(100), 'latin1');
  const p = tmpFile('b1.bin', buf);
  const r = scanFile(p, { chunkSize: 1024, overlap: 64 });
  const n = (r.findings['env:*API_KEY'] || {})[MARK] || 0;
  return { ok: r.ok && n === 1, detail: 'hit=' + n + ' chunks=' + r.chunks };
});

// ---------------------------------------------------------------- 2 boundary
check('B2', 'identifier straddling a chunk boundary is counted exactly once', () => {
  // Place the marker so it starts 5 bytes before the chunk edge.
  const head = Buffer.from('a'.repeat(11), 'latin1');
  const buf = Buffer.concat([head, Buffer.from(MARK, 'latin1'), Buffer.from('b'.repeat(20), 'latin1')]);
  const p = tmpFile('b2.bin', buf);
  const r = scanFile(p, { chunkSize: 16, overlap: 64 });
  const n = (r.findings['env:*API_KEY'] || {})[MARK] || 0;
  return { ok: r.ok && n === 1, detail: 'hit=' + n + ' chunks=' + r.chunks + ' expected chunkSize=16 startsAt=11' };
});

// ---------------------------------------------------------------- 3 small file
check('B3', 'file smaller than one chunk', () => {
  const buf = Buffer.from('q' + MARK + 'q', 'latin1');
  const p = tmpFile('b3.bin', buf);
  const r = scanFile(p, { chunkSize: 8192, overlap: 4096 });
  const n = (r.findings['env:*API_KEY'] || {})[MARK] || 0;
  return { ok: r.ok && n === 1 && r.chunks === 1, detail: 'hit=' + n + ' chunks=' + r.chunks };
});

// ---------------------------------------------------------------- 4 exact chunk
check('B4', 'file length exactly one chunk', () => {
  const chunk = 64;
  const body = Buffer.concat([Buffer.alloc(32, 0x78), Buffer.from(MARK, 'latin1')]);   // 'x' padding: must not merge into the name
  const buf = Buffer.concat([body, Buffer.alloc(chunk - body.length, 0x42)]);
  const p = tmpFile('b4.bin', buf);
  const r = scanFile(p, { chunkSize: chunk, overlap: 4096 });
  const n = (r.findings['env:*API_KEY'] || {})[MARK] || 0;
  return { ok: r.ok && n === 1 && r.chunks === 1, detail: 'size=' + buf.length + ' hit=' + n + ' chunks=' + r.chunks };
});

// ---------------------------------------------------------------- 5 last chunk < overlap
check('B5', 'last chunk shorter than OVERLAP', () => {
  // chunkSize 64, overlap 4096: the final chunk is 8 bytes long.
  const buf = Buffer.concat([Buffer.from('c'.repeat(60), 'latin1'),
                             Buffer.from(MARK, 'latin1'),
                             Buffer.from('d'.repeat(8), 'latin1')]);
  const p = tmpFile('b5.bin', buf);
  const r = scanFile(p, { chunkSize: 64, overlap: 4096 });
  const n = (r.findings['env:*API_KEY'] || {})[MARK] || 0;
  return { ok: r.ok && n === 1, detail: 'size=' + buf.length + ' hit=' + n + ' chunks=' + r.chunks };
});

// ---------------------------------------------------------------- 6 empty file
check('B6', 'empty file scans cleanly with zero findings', () => {
  const p = tmpFile('b6.bin', Buffer.alloc(0));
  const r = scanFile(p, { chunkSize: 1024, overlap: 64 });
  const total = Object.keys(r.findings).length;
  return { ok: r.ok && r.sizeBytes === 0 && r.chunks === 0 && total === 0, detail: 'chunks=' + r.chunks + ' findingGroups=' + total };
});

// ---------------------------------------------------------------- 7 missing file
check('B7', 'missing target fails explicitly instead of reporting success', () => {
  const r = scanFile(path.join(tmpRoot, 'does-not-exist.bin'));
  return { ok: (r.ok === false) && typeof r.error === 'string' && r.error.length > 0, detail: 'ok=' + r.ok + ' error="' + (r.error || '') + '"' };
});

check('B7b', 'unreadable-as-directory target fails explicitly', () => {
  const r = scanFile(tmpRoot);            // opening a directory for read fails on Windows
  return { ok: (r.ok === false) && typeof r.error === 'string', detail: 'ok=' + r.ok + ' error="' + (r.error || '') + '"' };
});

// ---------------------------------------------------------------- 8 no uninit bytes
check('B8', 'only bytes actually read are scanned (no uninitialised tail)', () => {
  // Revision 1 allocated len+OVERLAP but read only len, then scanned the whole
  // buffer, so the tail was uninitialised memory. The scanner now reports both
  // byte counters, and they must be identical.
  const buf = Buffer.from('e'.repeat(20), 'latin1');        // no identifiers at all
  const p = tmpFile('b8.bin', buf);
  const r = scanFile(p, { chunkSize: 8, overlap: 4096 });
  const tokens = [];
  for (const g of Object.values(r.findings)) for (const t of Object.keys(g)) tokens.push(t);
  return {
    ok: r.ok && tokens.length === 0 && r.bytesScanned === r.bytesRead && r.bytesRead > 0,
    detail: 'size=' + buf.length + ' chunks=' + r.chunks +
            ' bytesRead=' + r.bytesRead + ' bytesScanned=' + r.bytesScanned +
            ' tokens=' + JSON.stringify(tokens)
  };
});

check('B8b', 'bytesScanned equals bytesRead on a multi-chunk file', () => {
  const buf = Buffer.alloc(1000, 0x79);                     // 'y'
  const p = tmpFile('b8b.bin', buf);
  const r = scanFile(p, { chunkSize: 64, overlap: 32 });
  return {
    ok: r.ok && r.bytesScanned === r.bytesRead,
    detail: 'bytesRead=' + r.bytesRead + ' bytesScanned=' + r.bytesScanned + ' chunks=' + r.chunks
  };
});

// ---------------------------------------------------------------- extra guards
check('B9', 'boundary identifier is not double counted across three chunks', () => {
  const buf = Buffer.concat([Buffer.from('f'.repeat(6), 'latin1'), Buffer.from(MARK, 'latin1')]);
  const p = tmpFile('b9.bin', buf);
  const r = scanFile(p, { chunkSize: 8, overlap: 64 });
  const n = (r.findings['env:*API_KEY'] || {})[MARK] || 0;
  return { ok: r.ok && n === 1, detail: 'hit=' + n + ' chunks=' + r.chunks };
});

check('B11', 'token inside the overlap but in the next primary region is counted once', () => {
  // chunkSize 16: the token sits at offset 20, i.e. inside chunk 1's overlap and
  // chunk 2's primary region. Counting the overlap as matches would yield 2.
  const buf = Buffer.concat([Buffer.from('z'.repeat(20), 'latin1'), Buffer.from(MARK, 'latin1'), Buffer.from('z'.repeat(20), 'latin1')]);
  const p = tmpFile('b11.bin', buf);
  const r = scanFile(p, { chunkSize: 16, overlap: 64 });
  const n = (r.findings['env:*API_KEY'] || {})[MARK] || 0;
  return { ok: r.ok && n === 1, detail: 'hit=' + n + ' chunks=' + r.chunks + ' startsAt=20 chunkSize=16' };
});

check('B10', 'a token starting beyond the overlap is not invented', () => {
  // Markers sit far apart; each chunk should find only its own.
  const part1 = Buffer.concat([Buffer.from('g'.repeat(200), 'latin1'), Buffer.from('OPENAI_API_KEY', 'latin1')]);
  const part2 = Buffer.from('h'.repeat(200) + 'GEMINI_API_KEY', 'latin1');
  const buf = Buffer.concat([part1, part2]);
  const p = tmpFile('b10.bin', buf);
  const r = scanFile(p, { chunkSize: 128, overlap: 16 });
  const a = (r.findings['env:*API_KEY'] || {})['OPENAI_API_KEY'] || 0;
  const b = (r.findings['env:*API_KEY'] || {})['GEMINI_API_KEY'] || 0;
  return { ok: r.ok && a === 1 && b === 1, detail: 'openai=' + a + ' gemini=' + b };
});

// ---------------------------------------------------------------- 9 short read (partial, >= primaryLen)
check('B12', 'short read with primaryLen <= got < want fails (overlap not read)', () => {
  // File is 100 bytes; chunkSize 16 + overlap 64 => want = 80 for chunk 1.
  // A reader that yields only 60 bytes returns >= primaryLen(16) but < want(80):
  // revision 2b's old check accepted this and reported success.
  const buf = Buffer.alloc(100, 0x78);                     // 'x'
  const p = tmpFile('b12.bin', buf);
  const capped = (fd, buffer, off, len, pos) => {
    const room = 60;                                        // total bytes this reader will ever yield
    if (off >= room) return 0;
    const n = Math.min(len, room - off);
    const src = Buffer.alloc(n, 0x78);
    return fs.readSync(fd, buffer, off, n, pos) && n;        // real read, then cap length
  };
  const r = scanFile(p, { chunkSize: 16, overlap: 64, readSync: capped });
  return {
    ok: (r.ok === false) && /short read/.test(r.error || '') && /want 80/.test(r.error || ''),
    detail: 'ok=' + r.ok + ' error="' + (r.error || '') + '"'
  };
});

check('B13', 'complete read of the same window still succeeds', () => {
  const buf = Buffer.alloc(100, 0x78);
  const p = tmpFile('b13.bin', buf);
  const r = scanFile(p, { chunkSize: 16, overlap: 64 });
  return {
    ok: r.ok && r.bytesRead === r.bytesScanned && r.chunks === Math.ceil(100 / 16),
    detail: 'bytesRead=' + r.bytesRead + ' bytesScanned=' + r.bytesScanned + ' chunks=' + r.chunks
  };
});

check('B14', 'boundary identifier still counted once after the strict short-read check', () => {
  const head = Buffer.from('a'.repeat(11), 'latin1');
  const buf = Buffer.concat([head, Buffer.from(MARK, 'latin1'), Buffer.from('b'.repeat(20), 'latin1')]);
  const p = tmpFile('b14.bin', buf);
  const r = scanFile(p, { chunkSize: 16, overlap: 64 });
  const n = (r.findings['env:*API_KEY'] || {})[MARK] || 0;
  return { ok: r.ok && n === 1, detail: 'hit=' + n + ' chunks=' + r.chunks };
});

// ---------------------------------------------------------------- cleanup + report
try { fs.rmSync(tmpRoot, { recursive: true, force: true }); } catch (_) {}

const total = results.length;
const passed = total - failures;
const report = {
  check: 'RUNTIME-48 scanner boundary tests',
  stampUtc: new Date().toISOString(),
  scanner: path.join(__dirname, 'r48-credscan.js'),
  totalCases: total,
  passedCases: passed,
  allPassed: failures === 0,
  results
};

const outDir = process.argv[2];
if (outDir) {
  fs.mkdirSync(outDir, { recursive: true });
  const stamp = new Date().toISOString().replace(/[:.]/g, '').replace('-', '');
  const jsonPath = path.join(outDir, 'r48-credscan-boundary-' + stamp + '.json');
  fs.writeFileSync(jsonPath, JSON.stringify(report, null, 2), 'utf8');
  const md = ['# RUNTIME-48 scanner boundary tests', '',
              'Generated: ' + report.stampUtc, '',
              'Cases: ' + total + '  Passed: ' + passed + '  AllPassed: ' + report.allPassed, '',
              '| case | description | result | detail |', '|---|---|---|---|']
    .concat(results.map(r => '| ' + r.id + ' | ' + r.desc + ' | ' + (r.ok ? 'PASS' : 'FAIL') + ' | ' + r.detail + ' |'));
  const mdPath = path.join(outDir, 'r48-credscan-boundary-' + stamp + '.md');
  fs.writeFileSync(mdPath, md.join('\n'), 'utf8');
  console.log('');
  console.log('evidence_json=' + jsonPath);
  console.log('evidence_md=' + mdPath);
}

console.log('');
console.log('BoundaryTests=' + passed + '/' + total + ' ' + (report.allPassed ? 'ALL PASS' : 'FAILURES PRESENT'));
process.exit(report.allPassed ? 0 : 1);
