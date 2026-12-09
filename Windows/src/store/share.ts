import { create } from 'zustand';
import type { OnlineTrack, Song } from '../../shared/types';
import { api, on } from '../lib/bridge';
import { hostURL, libraryIndex, trackKey, type SharePayload, type ShareTrack } from '../lib/share';
import { useLibrary } from './library';
import { insertOrdered, useFetch } from './fetch';

// Taking over what another Echo shares: songs already here are used, songs the other
// device serves on the same Wi-Fi come over directly, the rest is downloaded by Fetch.

export type TrackState = 'inLibrary' | 'waiting' | 'transferring' | 'received' | 'needsDownload' | 'queued' | 'failed';
export interface ImportTrack { track: ShareTrack; state: TrackState; progress?: number; hostIndex?: number; songId?: string }

interface ShareImportState {
  payload: SharePayload | null;
  phase: 'idle' | 'connecting' | 'ready' | 'importing' | 'done';
  /** The address of the sender that answered, when the songs can come over directly. */
  address: string | null;
  tracks: ImportTrack[];
  playlistId: string | null;
  open(payload: SharePayload): Promise<void>;
  start(): Promise<void>;
  downloadRest(): Promise<number>;
  reset(): void;
}

let runId = 0;

export const useShareImport = create<ShareImportState>((set, get) => ({
  payload: null,
  phase: 'idle',
  address: null,
  tracks: [],
  playlistId: null,

  async open(payload) {
    const id = ++runId;
    const index = libraryIndex();
    const initial = (list: ShareTrack[], hosted: boolean): ImportTrack[] => list.map((track, i) => {
      const song = index.get(trackKey(track.t, track.a));
      return { track, state: song ? 'inLibrary' : 'waiting', songId: song?.id, hostIndex: hosted ? i : undefined };
    });
    set({ payload, phase: payload.h ? 'connecting' : 'ready', address: null, tracks: initial(payload.t, false), playlistId: null });
    if (!payload.h) return;

    // The sender's full list, served only while its share screen is open.
    for (const address of payload.h.a) {
      const text = await api.share.get(hostURL(payload.h, address, 'list')).catch(() => null);
      if (id !== runId) return;
      if (!text) continue;
      try {
        const list = JSON.parse(text) as SharePayload;
        if (!Array.isArray(list.t)) continue;
        const hosted = initial(list.t, true);
        // Shared songs the sender has no file for are still downloaded.
        const keys = new Set(list.t.map((x) => trackKey(x.t, x.a)));
        const extra = initial(payload.t.filter((x) => !keys.has(trackKey(x.t, x.a))), false);
        const merged = { ...payload, k: list.k ?? payload.k, n: payload.n || list.n || '', s: payload.s ?? list.s, c: Math.max(payload.c, list.t.length + extra.length) };
        set({ payload: merged, address, tracks: [...hosted, ...extra], phase: 'ready' });
        return;
      } catch { /* try the next address */ }
    }
    if (id === runId) set({ phase: 'ready' });
  },

  async start() {
    const { payload, address } = get();
    if (!payload || get().phase === 'importing') return;
    const id = runId;
    const lib = useLibrary.getState();
    const playlistId = payload.k === 'playlist' ? lib.createPlaylist({ name: payload.n, description: payload.s }).id : null;
    set({ phase: 'importing', playlistId });
    const update = (i: number, patch: Partial<ImportTrack>) => set({ tracks: get().tracks.map((x, j) => (j === i ? { ...x, ...patch } : x)) });

    const unsubscribe = on('share:progress', (key: string, fraction: number) => {
      const i = get().tracks.findIndex((x, j) => `t${id}-${j}` === key);
      if (i >= 0) update(i, { progress: fraction });
    });
    try {
      const tracks = get().tracks;
      for (let i = 0; i < tracks.length; i++) {
        if (id !== runId) return;
        const item = get().tracks[i];
        if (item.state === 'inLibrary' && item.songId) {
          if (playlistId) insertOrdered(playlistId, item.songId, i);
          continue;
        }
        if (address && payload.h && item.hostIndex !== undefined) {
          update(i, { state: 'transferring', progress: 0 });
          try {
            const song = await receive(payload, address, item, `t${id}-${i}`);
            if (playlistId) insertOrdered(playlistId, song.id, i);
            update(i, { state: 'received', songId: song.id, progress: 1 });
            continue;
          } catch {
            // The sender closed its share screen or left the Wi-Fi: Fetch downloads the rest.
          }
        }
        update(i, { state: 'needsDownload', progress: undefined });
      }
    } finally {
      unsubscribe();
    }
    if (id === runId) set({ phase: 'done' });
  },

  async downloadRest() {
    const { tracks, playlistId } = get();
    const missing = tracks.map((x, i) => ({ x, i })).filter(({ x }) => x.state === 'needsDownload');
    if (!missing.length) return 0;
    const online: OnlineTrack[] = missing.map(({ x }) => ({
      // Title and artist only: Fetch finds the song on YouTube Music, then YouTube.
      provider: 'spotify', id: '', title: x.track.t, artist: x.track.a, artists: [], album: x.track.l,
      durationMS: x.track.d ? Math.round(x.track.d * 1000) : 0,
    }));
    await useFetch.getState().download(online, playlistId ? { playlist: { id: playlistId, offset: 0, positions: missing.map(({ i }) => i) } } : undefined);
    const queued = new Set(missing.map(({ i }) => i));
    set({ tracks: get().tracks.map((x, i) => (queued.has(i) ? { ...x, state: 'queued' } : x)) });
    return missing.length;
  },

  reset() { runId++; set({ payload: null, phase: 'idle', address: null, tracks: [], playlistId: null }); },
}));

async function receive(payload: SharePayload, address: string, item: ImportTrack, key: string): Promise<Song> {
  const host = payload.h!;
  const base = `${item.track.a} - ${item.track.t}`;
  const file = await api.share.receive(hostURL(host, address, `song/${item.hostIndex}`), key, base);
  const lib = useLibrary.getState();
  const result = await api.library.import([file], lib.songs);
  let song = result.added[0];
  if (!song) {
    const existing = libraryIndex().get(trackKey(item.track.t, item.track.a));
    if (existing) return existing;
    throw new Error('import failed');
  }
  // The sender's names win over tags a file may lack.
  song = { ...song, title: item.track.t || song.title, artist: item.track.a || song.artist, album: song.album ?? item.track.l };
  lib.addSongs([song]);
  if (!song.artwork) {
    const ok = await api.library.setArtwork(song.id, { url: hostURL(host, address, `cover/${item.hostIndex}`) }).catch(() => false);
    if (ok) useLibrary.getState().updateSong(song.id, { artwork: 1 });
  }
  return song;
}

export function importCounts(tracks: ImportTrack[]) {
  return {
    received: tracks.filter((x) => x.state === 'received').length,
    inLibrary: tracks.filter((x) => x.state === 'inLibrary').length,
    pending: tracks.filter((x) => x.state === 'needsDownload').length,
    queued: tracks.filter((x) => x.state === 'queued').length,
    failed: tracks.filter((x) => x.state === 'failed').length,
  };
}
