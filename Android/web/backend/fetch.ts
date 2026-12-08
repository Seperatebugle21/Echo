import type { FetchItem, FetchSettings, Song } from '../../../Windows/shared/types';
import * as store from './store';
import * as ytdlp from './ytdlp';
import * as ytm from '../../../Windows/electron/ytmusic';
import { Native, log } from '../native';
import { safeFileName } from './paths';
import { musicFolder, uniqueFile } from './library';

// Fetch: search → yt-dlp download and MP3 conversion → library. The same queue as on Windows.

type Listener = (items: FetchItem[], added?: { item: FetchItem; song: Song }) => void;
interface Stored { items: FetchItem[]; songs: Record<string, Song> }

let items: FetchItem[] = [];
let unclaimed: Record<string, Song> = {};
const running = new Map<string, { cancel: () => void }>();
let listener: Listener = () => {};

export const defaultSettings: FetchSettings = { bitrate: 320, artwork: true, concurrency: 3 };

export function settings(): FetchSettings {
  return { ...defaultSettings, ...(store.load<Partial<FetchSettings>>('fetch-settings') ?? {}) };
}

export function setSettings(s: Partial<FetchSettings>): FetchSettings {
  store.save('fetch-settings', { ...settings(), ...s }, 0);
  return settings();
}

export function init(onChange: Listener): void {
  listener = onChange;
  const saved = store.load<Stored>('fetch-queue');
  items = (saved?.items ?? []).map((i) => (['resolving', 'downloading', 'converting'].includes(i.status) ? { ...i, status: 'queued' as const, progress: 0 } : i));
  unclaimed = saved?.songs ?? {};
  setTimeout(pump, 1500);
}

function persist(): void {
  const active = items.filter((i) => !['done', 'failed', 'cancelled'].includes(i.status));
  const finished = items.filter((i) => ['done', 'failed', 'cancelled'].includes(i.status)).slice(-300);
  items = [...finished, ...active].sort((a, b) => a.createdAt - b.createdAt);
  store.save('fetch-queue', { items, songs: unclaimed });
}

// Progress arrives several times a second per download: it is saved and shown at most
// four times a second, status changes right away.
let notifyTimer: ReturnType<typeof setTimeout> | null = null;
function changed(immediate = false): void {
  if (immediate) {
    if (notifyTimer) { clearTimeout(notifyTimer); notifyTimer = null; }
    persist();
    listener(items.map((i) => ({ ...i })));
    return;
  }
  if (notifyTimer) return;
  notifyTimer = setTimeout(() => { notifyTimer = null; persist(); listener(items.map((i) => ({ ...i }))); }, 250);
}

export function list(): FetchItem[] { return items; }

export function enqueue(requests: Partial<FetchItem>[]): FetchItem[] {
  const created = requests.map((r): FetchItem => ({
    id: crypto.randomUUID(), title: r.title ?? '', artist: r.artist ?? '', album: r.album, artwork: r.artwork,
    year: r.year, durationMS: r.durationMS, source: r.source, playlist: r.playlist,
    status: 'queued', progress: 0, createdAt: Date.now() + Math.random(),
  }));
  items.push(...created);
  changed(true);
  pump();
  return created;
}

export function cancel(id: string): void {
  running.get(id)?.cancel();
  const item = items.find((i) => i.id === id);
  if (item && !['done', 'failed'].includes(item.status)) { item.status = 'cancelled'; item.finishedAt = Date.now(); }
  changed(true);
}

export function cancelAll(): void {
  for (const item of items) if (!['done', 'failed', 'cancelled'].includes(item.status)) cancel(item.id);
}

export function retry(id: string): void {
  const item = items.find((i) => i.id === id);
  if (item && ['failed', 'cancelled'].includes(item.status)) { item.status = 'queued'; item.progress = 0; item.error = undefined; changed(true); pump(); }
}

export function clearFinished(): void {
  items = items.filter((i) => !['done', 'failed', 'cancelled'].includes(i.status));
  changed(true);
}

export function claim(ids?: string[]): Record<string, Song> {
  const claimed: Record<string, Song> = {};
  for (const [itemId, song] of Object.entries(unclaimed)) {
    if (!ids || ids.includes(itemId)) { claimed[itemId] = song; delete unclaimed[itemId]; }
  }
  persist();
  return claimed;
}

function pump(): void {
  const limit = Math.max(1, Math.min(6, settings().concurrency));
  while (running.size < limit) {
    const next = items.find((i) => i.status === 'queued');
    if (!next) break;
    void process(next);
  }
}

async function process(item: FetchItem): Promise<void> {
  let cancelled = false;
  let stop: (() => void) | null = null;
  running.set(item.id, { cancel: () => { cancelled = true; stop?.(); } });
  const started = Date.now();
  const check = () => { if (cancelled) throw new Error('cancelled'); };
  try {
    item.status = 'resolving'; item.progress = 0; changed(true);

    // 1. Find the source when only title and artist are known (Spotify, quick picks).
    if (!item.source) {
      const match = await ytm.bestMatch(item.title, item.artist, item.durationMS).catch(() => null);
      if (match) item.source = match.id;
      else {
        const yt = await ytdlp.searchYouTube(`${item.artist} ${item.title}`, 5);
        if (!yt[0]) throw new Error('fetch_no_match');
        item.source = yt[0].id;
      }
    }
    check();
    if (!item.title && /^[\w-]{11}$/.test(item.source)) {
      const meta = await ytm.song(item.source).catch(() => null);
      if (meta) { item.title = meta.title; item.artist = meta.artist; item.artwork = item.artwork ?? meta.artwork; item.durationMS = meta.durationMS; }
    }
    if (!item.title) {
      const meta = await ytdlp.probe(item.source).catch(() => null);
      if (meta) { item.title = meta.title; item.artist = item.artist || meta.artist; item.album = item.album ?? meta.album; item.artwork = item.artwork ?? meta.thumbnail; item.durationMS = item.durationMS || meta.duration * 1000; }
    }
    if (!item.artwork && /^[\w-]{11}$/.test(item.source)) item.artwork = `https://i.ytimg.com/vi/${item.source}/hqdefault.jpg`;
    changed();
    check();

    // 2. Download and convert to a tagged MP3.
    const fetchSettings = settings();
    const title = item.title || 'Unknown';
    const artist = item.artist || 'Unknown Artist';
    item.status = 'downloading'; changed(true);
    const folder = await musicFolder();
    const base = await uniqueFile(folder, safeFileName(`${artist} - ${title}`), '.mp3');
    const tags = { title, artist, album: item.album, date: item.year, album_artist: item.album ? artist.split(',')[0] : undefined, comment: `Echo • ${item.source}` };
    const download = ytdlp.downloadMP3(item.source, folder, fetchSettings.bitrate, tags, (f) => {
      if (f >= 1 && item.status === 'downloading') { item.progress = 0.9; item.status = 'converting'; changed(true); return; }
      const progress = Math.round(f * 90) / 100;
      if (progress === item.progress) return;
      item.progress = progress;
      changed();
    }, base);
    stop = download.cancel;
    const output = await download.done;
    check();

    // 3. Cover.
    item.status = 'converting'; item.progress = 0.95; changed(true);
    const songId = crypto.randomUUID();
    let hasArtwork = false;
    if (fetchSettings.artwork && item.artwork) {
      try { hasArtwork = (await Native.saveArtwork({ id: songId, url: item.artwork })).ok; } catch (error) { log('artwork failed', error); }
    }

    let duration = (item.durationMS ?? 0) / 1000;
    try { const t = await Native.readTags({ source: output }); if (t.duration) duration = Number(t.duration) / 1000 || duration; } catch { /* keep the estimate */ }
    const song: Song = {
      id: songId, title, artist, file: output, album: item.album, year: item.year ? Number(item.year) : undefined,
      duration, dateAdded: Date.now(), artwork: hasArtwork ? 1 : undefined, bitrate: fetchSettings.bitrate,
      source: { provider: /^[\w-]{11}$/.test(item.source) ? 'youtubeMusic' : 'youtube', id: item.source },
      artistNames: artist.includes(',') ? artist.split(',').map((a) => a.trim()) : undefined,
    };
    item.status = 'done'; item.progress = 1; item.finishedAt = Date.now(); item.elapsedMS = Date.now() - started; item.songId = songId;
    unclaimed[item.id] = song;
    persist();
    listener(items.map((i) => ({ ...i })), { item: { ...item }, song });
  } catch (error) {
    const message = (error as Error).message;
    if (cancelled || message === 'cancelled') item.status = 'cancelled';
    else { item.status = 'failed'; item.error = message; log('fetch failed', item.title, message); }
    item.finishedAt = Date.now();
    changed(true);
  } finally {
    running.delete(item.id);
    pump();
  }
}
