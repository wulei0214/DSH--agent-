// Read-only bounded search inside app.asar using Electron's ASAR-aware fs.
// Usage: electron-as-node search-asar.cjs <app.asar> <term>...
const fs = require('node:fs');
const path = require('node:path');
const root = process.argv[2];
const terms = process.argv.slice(3);
process.stderr.write('ARGV ' + JSON.stringify(process.argv.slice(0, 6)) + '\n');
const roots = [
  'node_modules/@deepseek-ai/dsh-headless',
  'node_modules/@deepseek-ai/dsh-llm-retry',
  'node_modules/@deepseek-ai/dsh-tool-workflow',
  'node_modules/@deepseek-ai/dsh-tool-subagent',
  'node_modules/@deepseek-ai/dsh-tool-subagent-control',
  'node_modules/@deepseek-ai/dsh-workflow',
  'node_modules/@deepseek-ai/dsh-subagent',
  'node_modules/@deepseek-ai/dsh-subagent-fork-in-process',
  'node_modules/@deepseek-ai/dsh-subagent-spawn-in-process',
  'node_modules/@deepseek-ai/dsh-agent-loop',
  'node_modules/@deepseek-ai/dsh-agent',
  'node_modules/@deepseek-ai/dsh-session',
];
function walk(d, out) {
  let es;
  try { es = fs.readdirSync(d, { withFileTypes: true }); } catch { return; }
  for (const e of es) {
    const p = path.join(d, e.name);
    if (e.isDirectory()) {
      if (e.name === 'node_modules') continue;
      walk(p, out);
    } else if (/\.(js|mjs|cjs|json|d\.ts)$/.test(e.name)) {
      try { if (fs.statSync(p).size < 2_000_000) out.push(p); } catch {}
    }
  }
}
const files = [];
for (const r of roots) walk(path.join(root, r), files);
console.log('FILES', files.length);
for (const f of files) {
  let txt;
  try { txt = fs.readFileSync(f, 'utf8'); } catch { continue; }
  const lines = txt.split(/\r?\n/);
  const hits = [];
  for (let i = 0; i < lines.length; i++) {
    for (const t of terms) {
      if (lines[i].includes(t)) { hits.push([i + 1, t, lines[i].slice(0, 240)]); break; }
    }
  }
  if (hits.length) {
    console.log('FILE', f, 'HITS', hits.length);
    for (const h of hits.slice(0, 12)) console.log(h[0] + '\t' + h[1] + '\t' + h[2]);
  }
}