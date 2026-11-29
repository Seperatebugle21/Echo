import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import type { FetchItem, FetchSettings, Song } from '../shared/types';
import { dirs, log, safeFileName, uniquePath } from './paths';
import * as store from './store';
import * as ytdlp from './ytdlp';
import * as ytm from './ytmusic';
import { getBuffer } from './net';
import { musicFolder, saveArtwork, artworkPath, readTags } from './library';

// Fetch: search → yt-dlp download → FFmpeg MP3 with tags and cover → library.

type Listener = (items: FetchItem[], added?: { item: FetchItem; song: Song }) => void;
interface Stored { items: FetchItem[]; songs: Record<string, Song> }

let items: FetchItem[] = [];
/** Downloaded songs the interface has not taken into the library yet. */
let unclaimed: Record<string, Song> = {};
const running = new Map<string, { cancel: () => void }>();
let listener: Listener = () => {};

export const defaultSettings: FetchSettings = { bitrate: 320, artwork: true, concurrency: 4 };

export function settings(): FetchSettings {
  return { ...defaultSettings, ...(store.load<Partial<FetchSettings>>('fetch-settings') ?? {}) };
}

export function init(onChange: Listener): void {
  listener = onChange;
  const saved = store.load<Stored>('fetch-queue');
  items = (saved?.items ?? []).map((i) => (['resolving', 'downloading', 'converting'].includes(i.status) ? { ...i, status: 'queued', progress: 0 } : i));
  unclaimed = saved?.songs ?? {};
  setTimeout(pump, 1500);
}

function persist(): void {
  // Keep the last 300 finished items for the "Recent" list.
  const active = items.filter((i) => !['done', 'failed', 'cancelled'].includes(i.status));
  const finished = items.filter((i) => ['done', 'failed', 'cancelled'].includes(i.status)).slice(-300);
  items = [...finished, ...active].sort((a, b) => a.createdAt - b.createdAt);
  store.save('fetch-queue', { items, songs: unclaimed });
}

let notifyTimer: NodeJS.Timeout | null = null;
function changed(immediate = false): void {
  persist();
  if (immediate) { if (notifyTimer) { clearTimeout(notifyTimer); notifyTimer = null; } listener(items); return; }
  if (notifyTimer) return;
  notifyTimer = setTimeout(() => { notifyTimer = null; listener(items); }, 150);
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
  const limit = Math.max(1, Math.min(12, settings().concurrency));
  while (running.size < limit) {
    const next = items.find((i) => i.status === 'queued');
    if (!next) break;
    void process(next);
  }
}

async function process(item: FetchItem): Promise<void> {
  let cancelled = false;
  let child: ReturnType<typeof spawn> | null = null;
  const handle = { cancel: () => { cancelled = true; child?.kill(); } };
  running.set(item.id, handle);
  const started = Date.now();
  const work = fs.mkdtempSync(path.join(dirs.tmp, 'fetch-'));
  const check = () => { if (cancelled) throw new Error('cancelled'); };
  try {
    item.status = 'resolving'; item.progress = 0; changed(true);
    await ytdlp.ensureInstalled();
    check();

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

    // 2. Download the audio.
    item.status = 'downloading'; changed(true);
    const download = ytdlp.downloadAudio(item.source, work, (f) => { item.progress = f * 0.8; changed(); });
    child = download.child;
    const input = await download.done;
    check();

    // 3. Cover.
    const fetchSettings = settings();
    const songId = crypto.randomUUID();
    let hasArtwork = false;
    if (fetchSettings.artwork && item.artwork) {
      try { hasArtwork = saveArtwork(songId, await getBuffer(item.artwork, { timeout: 20000 })); } catch (error) { log('artwork failed', error); }
    }
    check();

    // 4. MP3 with tags.
    item.status = 'converting'; item.progress = 0.8; changed(true);
    const ff = ytdlp.ffmpegPath();
    if (!ff) throw new Error('FFmpeg is missing');
    const title = item.title || 'Unknown';
    const artist = item.artist || 'Unknown Artist';
    const output = uniquePath(musicFolder(), safeFileName(`${artist} - ${title}`), '.mp3');
    const args = ['-hide_banner', '-nostats', '-y', '-i', input];
    if (hasArtwork) args.push('-i', artworkPath(songId));
    args.push('-map', '0:a:0');
    if (hasArtwork) args.push('-map', '1:0', '-c:v', 'mjpeg', '-disposition:v', 'attached_pic', '-metadata:s:v', 'title=Album cover', '-metadata:s:v', 'comment=Cover (front)');
    args.push('-c:a', 'libmp3lame', '-b:a', `${fetchSettings.bitrate}k`, '-id3v2_version', '3', '-write_id3v1', '1');
    const tags: Record<string, string | undefined> = { title, artist, album: item.album, date: item.year, album_artist: item.album ? artist.split(',')[0] : undefined, comment: `Echo • ${item.source}` };
    for (const [k, v] of Object.entries(tags)) if (v) args.push('-metadata', `${k}=${v}`);
    args.push('-progress', 'pipe:1', output);
    await new Promise<void>((resolve, reject) => {
      child = spawn(ff, args, { windowsHide: true });
      let err = '';
      child.stdout!.setEncoding('utf8');
      child.stdout!.on('data', (chunk: string) => {
        const m = chunk.match(/out_time_us=(\d+)/g);
        if (m && item.durationMS) {
          const us = Number(m[m.length - 1].split('=')[1]);
          item.progress = 0.8 + 0.2 * Math.min(1, us / 1000 / item.durationMS);
          changed();
        }
      });
      child.stderr!.on('data', (c) => { err = (err + c).slice(-2000); });
      child.on('error', reject);
      child.on('close', (code) => (code === 0 ? resolve() : reject(new Error(cancelled ? 'cancelled' : `FFmpeg: ${err.trim().split('\n').at(-1)}`))));
    });
    check();

    let duration = (item.durationMS ?? 0) / 1000;
    try { duration = (await readTags(output)).duration || duration; } catch { /* keep the estimate */ }
    const song: Song = {
      id: songId, title, artist, file: output, album: item.album, year: item.year ? Number(item.year) : undefined,
      duration, dateAdded: Date.now(), artwork: hasArtwork ? 1 : undefined, bitrate: fetchSettings.bitrate,
      source: { provider: /^[\w-]{11}$/.test(item.source) ? 'youtubeMusic' : 'youtube', id: item.source },
      artistNames: artist.includes(',') ? artist.split(',').map((a) => a.trim()) : undefined,
    };
    item.status = 'done'; item.progress = 1; item.finishedAt = Date.now(); item.elapsedMS = Date.now() - started; item.songId = songId;
    unclaimed[item.id] = song;
    persist();
    listener(items, { item, song });
  } catch (error) {
    const message = (error as Error).message;
    if (cancelled || message === 'cancelled') { item.status = 'cancelled'; }
    else { item.status = 'failed'; item.error = message; log('fetch failed', item.title, error); }
    item.finishedAt = Date.now();
    changed(true);
  } finally {
    running.delete(item.id);
    fs.rm(work, { recursive: true, force: true }, () => {});
    pump();
  }
}

export function activeCount(): number { return items.filter((i) => !['done', 'failed', 'cancelled'].includes(i.status)).length; }
