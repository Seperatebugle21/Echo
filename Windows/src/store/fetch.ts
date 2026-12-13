import { create } from 'zustand';
import type { FetchItem, FetchSettings, OnlineTrack, Song, TrackCollection } from '../../shared/types';
import { api, on, remoteURL } from '../lib/bridge';
import { fold, useLibrary } from './library';
import { toast } from './ui';
import { t } from '../i18n';

interface FetchState {
  items: FetchItem[];
  settings: FetchSettings;
  load(): Promise<void>;
  download(tracks: OnlineTrack[], options?: { playlist?: { id: string; offset: number; positions?: number[] } }): Promise<{ queued: number; skipped: number }>;
  status(track: OnlineTrack): 'library' | 'queued' | 'failed' | null;
  setSettings(s: Partial<FetchSettings>): Promise<void>;
}

const key = (title: string, artist: string) => `${fold(title).replace(/\(.*?\)|\[.*?\]/g, '').trim()}|${fold(artist.split(/,|&/)[0])}`;

/** The exact title and artist key Echo Online uses for shared playlist tracks. */
const exactKey = (title: string, artist: string) => `${fold(title)}|${fold(artist)}`;

/** A song placed in a shared or account playlist for one of its tracks stands for that track (not a new one). */
function noteAlias(playlistId: string, trackKey: string | undefined, songId: string) {
  if (!trackKey) return;
  const lib = useLibrary.getState();
  const playlist = lib.playlists.find((p) => p.id === playlistId);
  if (!(playlist?.onlineId || playlist?.accountId) || playlist.onlineAliases?.[trackKey] === songId) return;
  lib.updatePlaylist(playlist.id, { onlineAliases: { ...(playlist.onlineAliases ?? {}), [trackKey]: songId } });
}

let sessionAdded = 0;
let sessionFailed = 0;

export const useFetch = create<FetchState>((set, get) => ({
  items: [],
  settings: { bitrate: 320, artwork: true, concurrency: 2 },

  async load() {
    const [items, settings] = await Promise.all([api.fetch.list(), api.fetch.settings()]);
    set({ items, settings });
    on('fetch:changed', (items: FetchItem[]) => {
      const wasActive = get().items.some((i) => ['queued', 'resolving', 'downloading', 'converting'].includes(i.status));
      const failedBefore = new Set(get().items.filter((i) => i.status === 'failed').map((i) => i.id));
      sessionFailed += items.filter((i) => i.status === 'failed' && !failedBefore.has(i.id)).length;
      items = reuseUnchanged(get().items, items);
      set({ items });
      const active = items.some((i) => ['queued', 'resolving', 'downloading', 'converting'].includes(i.status));
      if (wasActive && !active && (sessionAdded || sessionFailed)) {
        void api.app.notify(t('fetch_notification_done_title'), sessionFailed ? t('fetch_notification_partial_body', sessionAdded, sessionFailed) : t('fetch_notification_done_body', sessionAdded));
        sessionAdded = 0; sessionFailed = 0;
      }
    });
    on('fetch:added', async (itemId: string, song: Song) => {
      sessionAdded++;
      const lib = useLibrary.getState();
      lib.addSongs([song]);
      const item = get().items.find((i) => i.id === itemId);
      if (item?.playlist) {
        noteAlias(item.playlist.id, item.playlist.key, song.id);
        insertOrdered(item.playlist.id, song.id, item.playlist.position);
      }
      await api.fetch.claim([itemId]);
    });
  },

  async download(tracks, options) {
    const lib = useLibrary.getState();
    let skipped = 0;
    const requests: Partial<FetchItem>[] = [];
    const known = new Set(lib.songs.map((s) => key(s.title, s.artist)));
    const sources = new Set(lib.songs.map((s) => s.source?.id).filter(Boolean));
    const queued = new Set(get().items.filter((i) => !['failed', 'cancelled'].includes(i.status)).map((i) => i.source ?? key(i.title, i.artist)));
    tracks.forEach((track, i) => {
      const source = track.provider === 'spotify' ? undefined : track.id;
      if ((source && (sources.has(source) || queued.has(source))) || known.has(key(track.title, track.artist)) || queued.has(key(track.title, track.artist))) {
        // Spotify transfers keep the order: an existing song is placed right away.
        if (options?.playlist) {
          const existing = lib.songs.find((s) => key(s.title, s.artist) === key(track.title, track.artist) || (source && s.source?.id === source));
          if (existing) {
            noteAlias(options.playlist.id, exactKey(track.title, track.artist), existing.id);
            insertOrdered(options.playlist.id, existing.id, options.playlist.positions?.[i] ?? options.playlist.offset + i);
          }
        }
        skipped++;
        return;
      }
      requests.push({
        title: track.title, artist: track.artist, album: track.album, artwork: track.artwork, durationMS: track.durationMS, year: track.year,
        source, playlist: options?.playlist ? { id: options.playlist.id, position: options.playlist.positions?.[i] ?? options.playlist.offset + i, key: exactKey(track.title, track.artist) } : undefined,
      });
    });
    if (requests.length) await api.fetch.enqueue(requests);
    return { queued: requests.length, skipped };
  },

  status(track) {
    const index = statusIndex(useLibrary.getState().songs, get().items);
    const k = key(track.title, track.artist);
    if (index.songSources.has(track.id) || index.songKeys.has(k)) return 'library';
    // The first item in the queue that matches by source or by title and artist.
    const bySource = index.itemSources.get(track.id);
    const byKey = index.itemKeys.get(k);
    const item = bySource !== undefined && (byKey === undefined || bySource < byKey) ? get().items[bySource] : byKey !== undefined ? get().items[byKey] : undefined;
    if (!item || item.status === 'cancelled') return null;
    if (item.status === 'failed') return 'failed';
    if (item.status === 'done') return 'library';
    return 'queued';
  },

  async setSettings(s) { set({ settings: await api.fetch.setSettings(s) }); },
}));

/**
 * Items that did not change keep the same object, so only the rows of songs whose
 * progress or status changed are drawn again (the list arrives as a fresh copy each time).
 */
function reuseUnchanged(previous: FetchItem[], next: FetchItem[]): FetchItem[] {
  if (!previous.length) return next;
  const old = new Map(previous.map((i) => [i.id, i]));
  return next.map((item) => {
    const before = old.get(item.id);
    if (!before) return item;
    const keys = Object.keys(item) as (keyof FetchItem)[];
    if (keys.length !== Object.keys(before).length) return item;
    for (const k of keys) {
      const a = item[k], b = before[k];
      if (a === b) continue;
      if (a && b && typeof a === 'object' && typeof b === 'object' && JSON.stringify(a) === JSON.stringify(b)) continue;
      return item;
    }
    return before;
  });
}

/** Library and queue looked up by source and by title and artist: computed once per change, not per row. */
interface StatusIndex { songSources: Set<string>; songKeys: Set<string>; itemSources: Map<string, number>; itemKeys: Map<string, number> }
let indexed: { songs: Song[]; items: FetchItem[]; index: StatusIndex } | null = null;
function statusIndex(songs: Song[], items: FetchItem[]): StatusIndex {
  if (indexed && indexed.songs === songs && indexed.items === items) return indexed.index;
  const index: StatusIndex = { songSources: new Set(), songKeys: new Set(), itemSources: new Map(), itemKeys: new Map() };
  for (const s of songs) {
    if (s.source?.id) index.songSources.add(s.source.id);
    index.songKeys.add(key(s.title, s.artist));
  }
  items.forEach((i, n) => {
    if (i.source && !index.itemSources.has(i.source)) index.itemSources.set(i.source, n);
    const k = key(i.title, i.artist);
    if (!index.itemKeys.has(k)) index.itemKeys.set(k, n);
  });
  indexed = { songs, items, index };
  return index;
}

/** Transfers keep the original order: each song remembers its position and later downloads slot in between. */
export function insertOrdered(playlistId: string, songId: string, original: number) {
  const lib = useLibrary.getState();
  const playlist = lib.playlists.find((p) => p.id === playlistId);
  if (!playlist) return;
  const order = { ...(playlist.order ?? {}), [songId]: original };
  let index = playlist.songIds.findIndex((id) => (order[id] ?? Infinity) > original);
  if (index < 0) index = playlist.songIds.length;
  lib.addToPlaylist(playlistId, [songId], index);
  lib.updatePlaylist(playlistId, { order });
}

export async function transferCollection(collection: TrackCollection, name?: string): Promise<{ playlistId: string; queued: number; existing: number }> {
  const lib = useLibrary.getState();
  const playlist = lib.createPlaylist({ name: name ?? collection.title, description: collection.artist });
  if (collection.artwork) {
    try {
      const data = await (await fetch(remoteURL(collection.artwork))).arrayBuffer();
      const file = await api.library.saveCover(`${playlist.id}.jpg`, Array.from(new Uint8Array(data)));
      lib.updatePlaylist(playlist.id, { cover: { kind: 'custom', name: file } });
    } catch { /* keep the collage */ }
  }
  const result = await useFetch.getState().download(collection.tracks, { playlist: { id: playlist.id, offset: 0 } });
  toast(t('fetchurlviews_transfer_result'), 'checkmark.circle.fill');
  return { playlistId: playlist.id, queued: result.queued, existing: result.skipped };
}

export function etaText(items: FetchItem[]): string | null {
  const active = items.filter((i) => ['queued', 'resolving', 'downloading', 'converting'].includes(i.status));
  if (!active.length) return null;
  const recent = items.filter((i) => i.status === 'done' && i.elapsedMS).slice(-10);
  const per = recent.length ? recent.reduce((a, i) => a + (i.elapsedMS ?? 0), 0) / recent.length : 25000;
  const concurrency = Math.max(1, Math.min(active.length, useFetch.getState().settings.concurrency));
  const remaining = (active.reduce((a, i) => a + (1 - i.progress), 0) * per) / concurrency;
  if (remaining < 60000) return t('fetch_eta_under_minute');
  const minutes = Math.round(remaining / 60000);
  return t('fetch_eta', new Intl.NumberFormat(undefined, { style: 'unit', unit: minutes >= 60 ? 'hour' : 'minute', unitDisplay: 'long', maximumFractionDigits: minutes >= 60 ? 1 : 0 }).format(minutes >= 60 ? minutes / 60 : minutes));
}
