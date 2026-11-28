// Bundles the pure logic modules for node:test (Electron is replaced by a stub).
import { build } from 'esbuild';
import path from 'node:path';
export async function bundle(entry, out) {
  await build({
    entryPoints: [entry], outfile: out, bundle: true, platform: 'node', format: 'cjs', logLevel: 'silent',
    plugins: [{ name: 'stub-electron', setup(b) { b.onResolve({ filter: /^electron$/ }, () => ({ path: path.resolve('tests/stub-electron.cjs') })); } }],
  });
}
