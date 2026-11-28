// Lists every t('key') used in the interface that has no English text.
import fs from 'node:fs';
import path from 'node:path';
const en = JSON.parse(fs.readFileSync('src/i18n/strings/en.json', 'utf8'));
const extraSrc = fs.readFileSync('src/i18n/extra.ts', 'utf8');
const extraKeys = new Set([...extraSrc.split('nl: {')[0].matchAll(/([\w.]+):\s['"]/g)].map((m) => m[1]));
const files = [];
const walk = (d) => { for (const f of fs.readdirSync(d)) { const p = path.join(d, f); if (fs.statSync(p).isDirectory()) walk(p); else if (/\.tsx?$/.test(f)) files.push(p); } };
walk('src');
const missing = new Map();
for (const f of files) {
  const src = fs.readFileSync(f, 'utf8');
  for (const m of src.matchAll(/\bt\(\s*'([\w.]+)'(\s*,)?/g)) {
    const key = m[1], hasArgs = !!m[2];
    const ok = en[key] !== undefined || extraKeys.has(key) || (hasArgs && Object.keys(en).some((k) => k.startsWith(key + ' %')));
    if (!ok) missing.set(key, f);
  }
}
for (const [k, f] of missing) console.log(k.padEnd(44), f);
console.log(missing.size, 'missing');
