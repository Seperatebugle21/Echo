import { create } from 'zustand';
import type { Song } from '../../shared/types';
import { api } from '../lib/bridge';
import type { Track } from '../lib/online';
import { dayKey, evaluate, type SmartDefinition } from '../lib/smart';

export interface PlaylistCover { kind: 'builtin' | 'custom' | 'songs'; name?: string }
export interface Playlist {
  id: string;
  name: string;
  /** Name key of a built-in name (follows the app language). */
  nameKey?: string;
  description?: string;
  songIds: string[];
  cover?: PlaylistCover;
  smart?: SmartDefinition;
  createdAt: number;
  updatedAt: number;
  pinned?: boolean;
  /** Original positions of a transferred playlist, so downloads land in order. */
  order?: Record<string, number>;
  /** The Echo Online shared playlist this one is linked to. */
  onlineId?: string;
  /** Shared playlist tracks (title|artist key) and the song in this library that stands for each,
   * when it was downloaded or matched under another name: it is that track, not a new one. */
  onlineAliases?: Record<string, string>;
  /** "Playlists on all devices": the account playlist this one is linked to (store/accountPlaylists.ts). */
  accountId?: string;
  /** Every song of the account playlist, also those this device has not downloaded. */
  accountTracks?: Track[];
}
export interface FavoriteAlbum { name: string; artist: string; addedAt: number }

export interface AlbumGroup { id: string; name: string; artist: string; songs: Song[]; year?: number; cover?: Song }
export interface ArtistGroup { id: string; name: string; songs: Song[]; albums: number; cover?: Song }

interface LibraryState {
  loaded: boolean;
  songs: Song[];
  byId: Map<string, Song>;
  playlists: Playlist[];
  favorites: string[];
  favoriteAlbums: FavoriteAlbum[];
  revision: number;
  favoriteRevision: number;
  load(): Promise<void>;
  addSongs(songs: Song[]): void;
  updateSong(id: string, patch: Partial<Song>): void;
  updateSongs(patches: { id: string; patch: Partial<Song> }[]): void;
  removeSongs(ids: string[], deleteFiles?: boolean): Promise<void>;
  toggleFavorite(id: string): boolean;
  setFavorite(id: string, on: boolean): void;
  toggleFavoriteAlbum(name: string, artist: string): boolean;
  createPlaylist(p: Partial<Playlist> & { name: string }): Playlist;
  updatePlaylist(id: string, patch: Partial<Playlist>): void;
  deletePlaylist(id: string): void;
  addToPlaylist(id: string, songIds: string[], position?: number): number;
  removeFromPlaylist(id: string, index: number): void;
  movePlaylistItem(id: string, from: number, to: number): void;
  registerPlay(id: string): void;
  registerSkip(id: string): void;
  deleteAllSongs(): Promise<void>;
  removeAllLyrics(): void;
}

let saveTimer: number | undefined;
function persist(state: LibraryState, parts: ('library' | 'playlists' | 'favorites')[]) {
  window.clearTimeout(saveTimer);
  const pending = new Set(parts);
  saveTimer = window.setTimeout(() => {
    if (pending.has('library')) void api.store.save('library', { version: 1, songs: state.songs });
    if (pending.has('playlists')) void api.store.save('playlists', useLibrary.getState().playlists);
    if (pending.has('favorites')) void api.store.save('favorites', { songs: useLibrary.getState().favorites, albums: useLibrary.getState().favoriteAlbums });
  }, 250);
}
// Saving is cheap and coalesced; save everything that may have changed.
const saveAll = () => persist(useLibrary.getState(), ['library', 'playlists', 'favorites']);

const index = (songs: Song[]) => new Map(songs.map((s) => [s.id, s]));
export const albumKey = (name: string, artist: string) => `${fold(artist)}\u001f${fold(name)}`;
export const fold = (s: string | undefined) => (s ?? '').normalize('NFKD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/\s+/g, ' ').trim();

export const useLibrary = create<LibraryState>((set, get) => ({
  loaded: false,
  songs: [],
  byId: new Map(),
  playlists: [],
  favorites: [],
  favoriteAlbums: [],
  revision: 0,
  favoriteRevision: 0,

  async load() {
    const [library, playlists, favorites] = await Promise.all([
      api.store.load<{ songs: Song[] }>('library'),
      api.store.load<Playlist[]>('playlists'),
      api.store.load<{ songs: string[]; albums: FavoriteAlbum[] }>('favorites'),
    ]);
    const songs = library?.songs ?? [];
    set({ songs, byId: index(songs), playlists: playlists ?? [], favorites: favorites?.songs ?? [], favoriteAlbums: favorites?.albums ?? [], loaded: true, revision: 1, favoriteRevision: 1 });
    // Downloads that finished while the window was closed.
    const claimed = await api.fetch.claim().catch(() => ({}));
    const added = Object.values(claimed);
    if (added.length) get().addSongs(added);
  },

  addSongs(added) {
    if (!added.length) return;
    const known = get().byId;
    const fresh = added.filter((s) => !known.has(s.id));
    const songs = [...get().songs, ...fresh];
    set({ songs, byId: index(songs), revision: get().revision + 1 });
    saveAll();
  },

  updateSong(id, patch) { get().updateSongs([{ id, patch }]); },

  updateSongs(patches) {
    const map = new Map(patches.map((p) => [p.id, p.patch]));
    const songs = get().songs.map((s) => (map.has(s.id) ? { ...s, ...map.get(s.id) } : s));
    set({ songs, byId: index(songs), revision: get().revision + 1 });
    saveAll();
  },

  async removeSongs(ids, deleteFiles = true) {
    const remove = new Set(ids);
    const removed = get().songs.filter((s) => remove.has(s.id));
    const songs = get().songs.filter((s) => !remove.has(s.id));
    set({
      songs, byId: index(songs), revision: get().revision + 1,
      favorites: get().favorites.filter((f) => !remove.has(f)),
      playlists: get().playlists.map((p) => (p.songIds.some((i) => remove.has(i)) ? { ...p, songIds: p.songIds.filter((i) => !remove.has(i)), updatedAt: Date.now() } : p)),
      favoriteRevision: get().favoriteRevision + 1,
    });
    saveAll();
    if (deleteFiles) await api.library.delete(removed);
  },

  toggleFavorite(id) {
    const on = !get().favorites.includes(id);
    get().setFavorite(id, on);
    return on;
  },

  setFavorite(id, on) {
    const list = get().favorites.filter((f) => f !== id);
    if (on) list.unshift(id);
    set({ favorites: list, favoriteRevision: get().favoriteRevision + 1 });
    saveAll();
  },

  toggleFavoriteAlbum(name, artist) {
    const key = albumKey(name, artist);
    const exists = get().favoriteAlbums.some((a) => albumKey(a.name, a.artist) === key);
    set({ favoriteAlbums: exists ? get().favoriteAlbums.filter((a) => albumKey(a.name, a.artist) !== key) : [{ name, artist, addedAt: Date.now() }, ...get().favoriteAlbums], favoriteRevision: get().favoriteRevision + 1 });
    saveAll();
    return !exists;
  },

  createPlaylist(p) {
    const playlist: Playlist = { id: crypto.randomUUID(), songIds: [], createdAt: Date.now(), updatedAt: Date.now(), ...p };
    set({ playlists: [...get().playlists, playlist] });
    saveAll();
    return playlist;
  },

  updatePlaylist(id, patch) {
    set({ playlists: get().playlists.map((p) => (p.id === id ? { ...p, ...patch, updatedAt: Date.now() } : p)) });
    saveAll();
  },

  deletePlaylist(id) {
    set({ playlists: get().playlists.filter((p) => p.id !== id) });
    saveAll();
  },

  addToPlaylist(id, songIds, position) {
    let added = 0;
    set({
      playlists: get().playlists.map((p) => {
        if (p.id !== id) return p;
        const fresh = songIds.filter((s) => !p.songIds.includes(s));
        added = fresh.length;
        const list = [...p.songIds];
        if (position == null || position >= list.length) list.push(...fresh);
        else list.splice(position, 0, ...fresh);
        return { ...p, songIds: list, updatedAt: Date.now() };
      }),
    });
    saveAll();
    return added;
  },

  removeFromPlaylist(id, i) {
    set({ playlists: get().playlists.map((p) => (p.id === id ? { ...p, songIds: p.songIds.filter((_, j) => j !== i), updatedAt: Date.now() } : p)) });
    saveAll();
  },

  movePlaylistItem(id, from, to) {
    set({
      playlists: get().playlists.map((p) => {
        if (p.id !== id) return p;
        const list = [...p.songIds];
        const [moved] = list.splice(from, 1);
        list.splice(to, 0, moved);
        return { ...p, songIds: list, updatedAt: Date.now() };
      }),
    });
    saveAll();
  },

  registerPlay(id) {
    const song = get().byId.get(id);
    if (!song || song.podcastEpisodeID) return;
    const today = dayKey();
    const daily = { ...(song.dailyPlays ?? {}) };
    daily[today] = (daily[today] ?? 0) + 1;
    // Keep 120 days of daily counts.
    const cutoff = dayKey(Date.now() - 120 * 86400e3);
    for (const k of Object.keys(daily)) if (k < cutoff) delete daily[k];
    get().updateSong(id, { playCount: (song.playCount ?? 0) + 1, lastPlayed: Date.now(), dailyPlays: daily });
  },

  registerSkip(id) {
    const song = get().byId.get(id);
    if (song) get().updateSong(id, { skipCount: (song.skipCount ?? 0) + 1 });
  },

  async deleteAllSongs() {
    const all = get().songs;
    set({ songs: [], byId: new Map(), favorites: [], playlists: get().playlists.map((p) => ({ ...p, songIds: [] })), revision: get().revision + 1, favoriteRevision: get().favoriteRevision + 1 });
    saveAll();
    await api.library.delete(all);
  },

  removeAllLyrics() {
    const songs = get().songs.map((s) => ({ ...s, lyrics: undefined, syncedLyrics: undefined, lyricsSource: undefined }));
    set({ songs, byId: index(songs), revision: get().revision + 1 });
    saveAll();
  },
}));

// MARK: Derived collections (memoized per revision)

const memo = <T,>(fn: (s: LibraryState) => T) => {
  let rev = -1; let fav = -1; let value: T;
  return (s: LibraryState): T => {
    if (s.revision !== rev || s.favoriteRevision !== fav) { rev = s.revision; fav = s.favoriteRevision; value = fn(s); }
    return value;
  };
};

const collator = new Intl.Collator(undefined, { sensitivity: 'base', numeric: true });

export const musicSongs = memo((s) => s.songs.filter((x) => !x.podcastEpisodeID));

export const albumGroups = memo((s): AlbumGroup[] => {
  const groups = new Map<string, AlbumGroup>();
  for (const song of musicSongs(s)) {
    if (!song.album?.trim()) continue;
    const artist = song.albumArtist?.trim() || song.artist.split(/,| & | feat\.? /i)[0].trim();
    const key = albumKey(song.album, artist);
    let g = groups.get(key);
    if (!g) { g = { id: key, name: song.album.trim(), artist, songs: [] }; groups.set(key, g); }
    g.songs.push(song);
  }
  for (const g of groups.values()) {
    g.songs.sort((a, b) => (a.discNumber ?? 1) - (b.discNumber ?? 1) || (a.trackNumber ?? 999) - (b.trackNumber ?? 999) || a.dateAdded - b.dateAdded);
    g.year = g.songs.find((x) => x.year)?.year;
    g.cover = g.songs.find((x) => x.artwork);
  }
  return [...groups.values()].sort((a, b) => collator.compare(a.name, b.name));
});

export function songArtists(song: Song): string[] {
  if (song.artistNames?.length) return song.artistNames;
  return song.artist.split(/\s*(?:,|&|\bfeat\.?|\bft\.?|\bfeaturing\b|;)\s*/i).map((a) => a.trim()).filter(Boolean);
}

export const artistGroups = memo((s): ArtistGroup[] => {
  const groups = new Map<string, ArtistGroup & { albumSet: Set<string> }>();
  for (const song of musicSongs(s)) {
    for (const name of songArtists(song)) {
      const key = fold(name);
      if (!key || key === 'unknown artist' || key === 'onbekende artiest') continue;
      let g = groups.get(key);
      if (!g) { g = { id: key, name, songs: [], albums: 0, albumSet: new Set() }; groups.set(key, g); }
      g.songs.push(song);
      if (song.album) g.albumSet.add(fold(song.album));
    }
  }
  return [...groups.values()].map((g) => ({ id: g.id, name: g.name, songs: g.songs, albums: g.albumSet.size, cover: g.songs.find((x) => x.artwork) }))
    .sort((a, b) => collator.compare(a.name, b.name));
});

export function playlistSongs(state: LibraryState, playlist: Playlist): Song[] {
  if (playlist.smart) return evaluate(playlist.smart, musicSongs(state), new Set(state.favorites));
  return playlist.songIds.map((id) => state.byId.get(id)).filter((s): s is Song => !!s);
}

export function favoriteSongs(state: LibraryState): Song[] {
  return state.favorites.map((id) => state.byId.get(id)).filter((s): s is Song => !!s);
}

export const recentlyAdded = memo((s) => [...musicSongs(s)].sort((a, b) => b.dateAdded - a.dateAdded));
export const recentlyPlayed = memo((s) => musicSongs(s).filter((x) => x.lastPlayed).sort((a, b) => (b.lastPlayed ?? 0) - (a.lastPlayed ?? 0)));
export const sortedSongs = memo((s) => [...musicSongs(s)].sort((a, b) => collator.compare(a.title, b.title)));
