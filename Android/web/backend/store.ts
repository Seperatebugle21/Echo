import { Native, log } from '../native';

// Small JSON documents (library, playlists, settings...), read once at start-up and
// kept in memory. Writes are coalesced and atomic on the Java side.

const cache = new Map<string, unknown>();
const pending = new Map<string, ReturnType<typeof setTimeout>>();
const KEY = /^[a-z0-9_.-]+$/i;

export async function init(): Promise<void> {
  const { entries } = await Native.storeLoadAll();
  for (const [key, text] of Object.entries(entries ?? {})) {
    try { cache.set(key, JSON.parse(text)); } catch (error) { log('store: could not read', key, error); }
  }
}

export function load<T = unknown>(key: string): T | null {
  return cache.has(key) ? (cache.get(key) as T) : null;
}

function write(key: string): Promise<void> {
  pending.delete(key);
  return Native.storeSave({ key, value: JSON.stringify(cache.get(key) ?? null) }).catch((error) => log('store: could not write', key, error));
}

export function save(key: string, value: unknown, delay = 400): void {
  if (!KEY.test(key)) throw new Error('Invalid store key');
  cache.set(key, value);
  const existing = pending.get(key);
  if (existing) clearTimeout(existing);
  pending.set(key, setTimeout(() => void write(key), delay));
}

export async function flush(): Promise<void> {
  const keys = [...pending.keys()];
  for (const key of keys) clearTimeout(pending.get(key)!);
  await Promise.all(keys.map(write));
}

// Pending writes are saved when Echo goes to the background.
document.addEventListener('visibilitychange', () => { if (document.hidden) void flush(); });
