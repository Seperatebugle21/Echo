import { defineConfig, type Plugin } from 'vite';
import react from '@vitejs/plugin-react';
import path from 'node:path';

const windows = path.resolve(__dirname, '../Windows');
const backend = path.resolve(__dirname, 'web/backend');

/**
 * The network modules of Echo for Windows (YouTube Music, Spotify links, lyrics, podcasts)
 * run unchanged on Android; their Node/Electron imports are swapped for Android versions here.
 */
function androidBackend(): Plugin {
  const swaps: Record<string, string> = {
    './net': path.join(backend, 'net.ts'),
    './store': path.join(backend, 'store.ts'),
    './paths': path.join(backend, 'paths.ts'),
    'node:fs': path.join(backend, 'stub-fs.ts'),
    'node:path': path.join(backend, 'stub-path.ts'),
  };
  return {
    name: 'echo-android-backend',
    enforce: 'pre',
    resolveId(source, importer) {
      if (importer && importer.startsWith(path.join(windows, 'electron')) && swaps[source]) return swaps[source];
      return null;
    },
  };
}

export default defineConfig({
  plugins: [androidBackend(), react()],
  base: './',
  // One copy of React and zustand (Android's own node_modules) for the shared interface.
  resolve: { dedupe: ['react', 'react-dom', 'zustand', 'lucide-react', 'fast-xml-parser', '@fontsource-variable/inter'] },
  publicDir: 'public',
  build: { outDir: 'dist', emptyOutDir: true, target: 'chrome110', chunkSizeWarningLimit: 4000 },
  server: { port: 5174, strictPort: true, fs: { allow: [__dirname, windows] } },
});
