import fs from 'node:fs';
import path from 'node:path';
import { dirs, log } from './paths';

/**
 * Small JSON documents (library, playlists, settings...). Writes are coalesced and
 * atomic (temp file + rename), so a crash never leaves a half-written library.
 */
const pending = new Map<string, { value: unknown; timer: NodeJS.Timeout }>();
const KEY = /^[a-z0-9_.-]+$/i;

function file(key: string): string {
  if (!KEY.test(key)) throw new Error('Invalid store key');
  return path.join(dirs.data, key + '.json');
}

export function load<T = unknown>(key: string): T | null {
  const p = pending.get(key);
  if (p) return p.value as T;
  try {
    return JSON.parse(fs.readFileSync(file(key), 'utf8')) as T;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'ENOENT') {
      log('store: could not read', key, error);
      // Keep a copy of an unreadable file instead of silently overwriting it later.
      try { fs.copyFileSync(file(key), file(key) + '.corrupt-' + Date.now()); } catch { /* ignore */ }
    }
    return null;
  }
}

export function writeNow(key: string, value: unknown): void {
  const target = file(key);
  const temp = target + '.tmp';
  fs.writeFileSync(temp, JSON.stringify(value));
  fs.renameSync(temp, target);
}

export function save(key: string, value: unknown, delay = 400): void {
  const existing = pending.get(key);
  if (existing) clearTimeout(existing.timer);
  const timer = setTimeout(() => {
    pending.delete(key);
    try { writeNow(key, value); } catch (error) { log('store: could not write', key, error); }
  }, delay);
  pending.set(key, { value, timer });
}

export function flush(): void {
  for (const [key, entry] of pending) {
    clearTimeout(entry.timer);
    try { writeNow(key, entry.value); } catch (error) { log('store: flush failed', key, error); }
  }
  pending.clear();
}
