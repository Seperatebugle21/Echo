import { app } from 'electron';
import fs from 'node:fs';
import path from 'node:path';

/** All folders Echo uses on disk. Everything lives under %APPDATA%\Echo except the music folder. */
export const isWindows = process.platform === 'win32';

export function userData(...parts: string[]): string {
  return path.join(app.getPath('userData'), ...parts);
}

export const dirs = {
  get data() { return ensure(userData('data')); },
  get artwork() { return ensure(userData('artwork')); },
  get bin() { return ensure(userData('bin')); },
  get tmp() { return ensure(userData('tmp')); },
  get podcasts() { return ensure(userData('podcasts')); },
  get logs() { return ensure(userData('logs')); },
  get covers() { return ensure(userData('playlist-covers')); },
};

export function ensure(dir: string): string {
  fs.mkdirSync(dir, { recursive: true });
  return dir;
}

/** Resources shipped with the app (bundled binaries, playlist covers, icons). */
export function resource(...parts: string[]): string {
  const base = app.isPackaged ? process.resourcesPath : path.join(__dirname, '..', 'resources');
  return path.join(base, ...parts);
}

export function defaultMusicFolder(): string {
  return path.join(app.getPath('music'), 'Echo');
}

/** A file name that is safe on Windows (no reserved characters or names, no trailing dots). */
export function safeFileName(name: string, fallback = 'Echo'): string {
  let cleaned = name.replace(/[<>:"/\\|?*\u0000-\u001f]/g, ' ').replace(/\s+/g, ' ').trim();
  cleaned = cleaned.replace(/[. ]+$/g, '');
  if (/^(con|prn|aux|nul|com\d|lpt\d)$/i.test(cleaned)) cleaned = '_' + cleaned;
  if (!cleaned) cleaned = fallback;
  return cleaned.slice(0, 150);
}

/** A path inside `dir` that does not exist yet: "name.mp3", "name (2).mp3", ... */
export function uniquePath(dir: string, base: string, ext: string): string {
  let candidate = path.join(dir, base + ext);
  let n = 2;
  while (fs.existsSync(candidate)) candidate = path.join(dir, `${base} (${n++})${ext}`);
  return candidate;
}

export function log(...args: unknown[]): void {
  const line = `[${new Date().toISOString()}] ${args.map((a) => (a instanceof Error ? a.stack ?? a.message : typeof a === 'string' ? a : JSON.stringify(a))).join(' ')}\n`;
  try { fs.appendFileSync(path.join(dirs.logs, 'echo.log'), line); } catch { /* logging must never fail the app */ }
  if (!app.isPackaged) process.stdout.write(line);
}
