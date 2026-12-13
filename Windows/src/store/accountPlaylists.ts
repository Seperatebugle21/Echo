import { create } from 'zustand';
import type { OnlineTrack, Song } from '../../shared/types';
import { t } from '../i18n';
import { api, isAndroid } from '../lib/bridge';
import * as net from '../lib/online';
import type { Track } from '../lib/online';
import { trackKey } from '../lib/share';
import { fold, musicSongs, playlistSongs, useLibrary, type Playlist } from './library';
import { useFetch } from './fetch';
import { looseKey, sameTrack, trackOf, useOnline } from './online';

// Echo Online → "Playlists on all devices" (off by default), the same feature and the same
// table (`account_playlists`, Documentation/EchoOnline.sql) as the iOS app, so playlists
// travel between iPhone, iPad, Windows and Android.
//
// When it is on, every playlist here goes up to the account with its songs, and every
// playlist of the account shows up here. Songs this device does not have stay in the
// playlist (`Playlist.accountTracks`) with a download button.
//
// A playlist that already exists on the account with the same name and the same songs is
// linked, never uploaded twice. The same name with other songs is a conflict: the user
// merges them (all songs, none twice), keeps both, or keeps this one off the account; until
// then it shows a warning with the reason and "Try again".
//
// Changes are merged three ways against what both sides had at the last sync, so a song
// added on one device and another removed on a second both stick.

export type AccountIssue =
  | { kind: 'conflict'; remote: string }
  | { kind: 'excluded' }
  | { kind: 'failed'; message: string };

export interface AccountConflict {
  /** The playlist on this device. */
  id: string;
  remoteId: string;
  name: string;
  localCount: number;
  remoteCount: number;
  onlyHere: number;
  onlyOnline: number;
  remoteDevice: string;
}

interface Row { id: string; name: string; tracks: Track[]; device: string; deleted: boolean; updated_at?: string }

/** What a linked playlist had at the last sync: its songs (keys, in order), which of them were on this device, and its name. */
interface Base { keys: string[]; present: string[]; name: string }

interface AccountPlaylistsState {
  enabled: boolean;
  syncing: boolean;
  lastSync: number | null;
  error: string | null;
  issues: Record<string, AccountIssue>;
  conflicts: Record<string, AccountConflict>;
  /** The conflict asked about now. */
  prompt: AccountConflict | null;
  /** Songs (by key) whose download was asked for in this session. */
  requested: string[];

  setEnabled(on: boolean): Promise<void>;
  sync(): Promise<void>;
  retry(playlistId: string): Promise<void>;
  merge(conflict: AccountConflict): Promise<void>;
  keepBoth(conflict: AccountConflict): Promise<void>;
  keepHere(conflict: AccountConflict): void;
  decideLater(): void;
  download(tracks: Track[], playlistId: string): Promise<void>;
  remove(track: Track, playlistId: string): void;
}

const BASES_KEY = 'online-account-bases';
const EXCLUDED_KEY = 'online-account-excluded';
const enabledKey = (user: string) => `online-account-enabled-${user.toLowerCase()}`;
const ROW_FIELDS = 'id,name,tracks,device,deleted,updated_at';

const keyOfTrack = (track: { t: string; a: string }) => trackKey(track.t, track.a);
export const displayName = (p: Playlist) => (p.nameKey ? t(p.nameKey) : p.name);
/** "Chill  Vibes" and "chill vibes" are the same playlist name. */
export const normalizedName = (name: string) => fold(name);
/** Smart playlists follow their rules and playlists shared with friends have their own sync. */
export const isEligible = (p: Playlist) => !p.smart && !p.onlineId;

let bases: Record<string, Base> = {};
let excluded = new Set<string>();
let loadedFor: string | null = null;
let running = false;
let lastRun = 0;
let lastFingerprint = '';
const prompted = new Set<string>();
let loop: number | undefined;

const saveBases = () => void api.store.save(BASES_KEY, bases).catch(() => {});
const saveExcluded = () => void api.store.save(EXCLUDED_KEY, [...excluded]).catch(() => {});
const describe = (e: unknown) => (e instanceof Error ? e.message : String(e));
const lower = (id: string) => id.toLowerCase();

/** The account's row: a song the account cannot read is skipped, not the whole playlist. */
function readRow(raw: any): Row | null {
  if (!raw || typeof raw.id !== 'string' || typeof raw.name !== 'string') return null;
  const tracks = Array.isArray(raw.tracks)
    ? raw.tracks.filter((x: any) => x && typeof x.t === 'string' && typeof x.a === 'string')
        .map((x: any) => { const track: Track = { t: x.t, a: x.a }; if (x.l) track.l = x.l; if (x.d) track.d = x.d; if (x.y) track.y = x.y; return track; })
    : [];
  // Before the "deleted" column was added, nothing is deleted.
  return { id: lower(raw.id), name: raw.name, tracks, device: raw.device ?? '', deleted: raw.deleted === true, updated_at: raw.updated_at };
}

const fetchRows = async (filter = '') =>
  ((await net.rest<any[]>(`account_playlists?select=${ROW_FIELDS}${filter}&order=created_at.asc`)) ?? []).map(readRow).filter((r): r is Row => !!r);

function body(name: string | null, tracks: Track[]): Record<string, unknown> {
  const out: Record<string, unknown> = {
    tracks: tracks.slice(0, 5000).map(({ t: title, a, l, d, y }) => {
      const track: Track = { t: title, a };
      if (l) track.l = l; if (d) track.d = d; if (y) track.y = y;
      return track;
    }),
    device: isAndroid ? 'Android' : 'Windows',
    updated_at: new Date().toISOString(),
  };
  if (name !== null) out.name = name.trim().slice(0, 100) || 'Playlist';
  return out;
}

/** Finds the song in the library a track of the account stands for: the same title and artist,
 * or the same song under a slightly different name ("(Official Video)", "feat. …"). */
class Resolver {
  private exact = new Map<string, Song>();
  private loose = new Map<string, { key: { title: string; artist: string }; song: Song }[]>();
  constructor(songs: Song[]) {
    for (const song of songs) {
      const k = trackKey(song.title, song.artist);
      if (!this.exact.has(k)) this.exact.set(k, song);
      const key = looseKey(song.title, song.artist);
      const bucket = key.title.split(' ')[0] ?? '';
      const list = this.loose.get(bucket);
      if (list) list.push({ key, song }); else this.loose.set(bucket, [{ key, song }]);
    }
  }
  song(track: Track): Song | undefined {
    const found = this.exact.get(keyOfTrack(track));
    if (found) return found;
    const key = looseKey(track.t, track.a);
    return this.loose.get(key.title.split(' ')[0] ?? '')?.find((x) => sameTrack(x.key, key))?.song;
  }
}

let resolverCache: { revision: number; resolver: Resolver } | null = null;
function currentResolver(): Resolver {
  const lib = useLibrary.getState();
  if (resolverCache?.revision === lib.revision) return resolverCache.resolver;
  resolverCache = { revision: lib.revision, resolver: new Resolver(musicSongs(lib)) };
  return resolverCache.resolver;
}

/** A song downloaded for a track of the playlist stands for that track, also under another name. */
function songFor(track: Track, playlist: Playlist | undefined, resolver: Resolver): Song | undefined {
  const lib = useLibrary.getState();
  const alias = playlist?.onlineAliases?.[keyOfTrack(track)];
  return (alias ? lib.byId.get(alias) : undefined) ?? resolver.song(track);
}

function resolve(tracks: Track[], playlist: Playlist | undefined, resolver: Resolver): { ids: string[]; present: string[] } {
  const ids: string[] = [];
  const seen = new Set<string>();
  const present: string[] = [];
  for (const track of tracks) {
    const song = songFor(track, playlist, resolver);
    if (!song) continue;
    present.push(keyOfTrack(track));
    if (!seen.has(song.id)) { seen.add(song.id); ids.push(song.id); }
  }
  return { ids, present };
}

/** The playlist as this device has it: its songs in their order, with the songs it has not
 * downloaded kept where they were. A song removed here is left out. */
function localTracks(playlist: Playlist, resolver: Resolver): Track[] {
  const lib = useLibrary.getState();
  const base = playlist.accountId ? bases[playlist.accountId] : undefined;
  const present = new Set(base?.present ?? []);
  const inPlaylist = new Set(playlist.songIds);
  const bySong = new Map<string, Track>();
  const floating: { track: Track; after: string | null }[] = [];
  /** Songs downloaded since the last sync: they keep the place of their track. */
  const arrived = new Set<string>();
  let previous: string | null = null;
  for (const track of playlist.accountTracks ?? []) {
    const k = keyOfTrack(track);
    const song = songFor(track, playlist, resolver);
    if (song && inPlaylist.has(song.id)) {
      if (base && !present.has(k)) { arrived.add(song.id); floating.push({ track, after: previous }); }
      else if (!bySong.has(song.id)) bySong.set(song.id, track);
    } else if (song && present.has(k)) {
      // It was here at the last sync and is not in the playlist now: removed here.
    } else {
      floating.push({ track, after: previous });
    }
    previous = k;
  }
  const result: Track[] = [];
  const emitted = new Set<string>();
  const emit = (track: Track) => {
    const k = keyOfTrack(track);
    if (emitted.has(k)) return;
    emitted.add(k);
    result.push(track);
    for (const item of floating) if (item.after === k) emit(item.track);
  };
  for (const item of floating) if (item.after === null) emit(item.track);
  for (const id of playlist.songIds) {
    if (arrived.has(id)) continue;
    const track = bySong.get(id);
    if (track) emit(track);
    else { const song = lib.byId.get(id); if (song && !song.podcastEpisodeID) emit(trackOf(song, true)); }
  }
  for (const item of floating) emit(item.track);
  return result;
}

const unique = (tracks: Track[]) => {
  const seen = new Set<string>();
  return tracks.filter((x) => { const k = keyOfTrack(x); if (seen.has(k)) return false; seen.add(k); return true; });
};
const sameKeys = (a: string[], b: string[]) => a.length === b.length && a.every((x, i) => x === b[i]);
const keySet = (tracks: Track[]) => new Set(tracks.map(keyOfTrack));
const setsEqual = (a: Set<string>, b: Set<string>) => a.size === b.size && [...a].every((x) => b.has(x));

/** The playlist here becomes `tracks`: the songs this device has, in order, and the rest to download. */
function apply(tracks: Track[], name: string, playlistId: string, accountId: string, resolver: Resolver) {
  const lib = useLibrary.getState();
  const playlist = lib.playlists.find((p) => p.id === playlistId);
  if (!playlist) return;
  const keys = keySet(tracks);
  // Aliases of tracks that left the playlist are forgotten.
  const aliases = Object.fromEntries(Object.entries(playlist.onlineAliases ?? {}).filter(([k, id]) => keys.has(k) && lib.byId.has(id)));
  const withAliases = { ...playlist, onlineAliases: aliases };
  const { ids, present } = resolve(tracks, withAliases, resolver);
  const patch: Partial<Playlist> = {};
  if (!sameKeys(playlist.songIds, ids)) patch.songIds = ids;
  if (JSON.stringify(playlist.accountTracks ?? null) !== JSON.stringify(tracks)) patch.accountTracks = tracks;
  if (playlist.accountId !== accountId) patch.accountId = accountId;
  if (displayName(playlist) !== name) { patch.name = name; patch.nameKey = undefined; }
  if (Object.keys(aliases).length !== Object.keys(playlist.onlineAliases ?? {}).length) patch.onlineAliases = Object.keys(aliases).length ? aliases : undefined;
  // One write, and only when something changed.
  if (Object.keys(patch).length) lib.updatePlaylist(playlistId, patch);
  bases[accountId] = { keys: tracks.map(keyOfTrack), present, name };
  saveBases();
}

function unlink(playlistId: string) {
  const lib = useLibrary.getState();
  const p = lib.playlists.find((x) => x.id === playlistId);
  if (p && (p.accountId || p.accountTracks)) lib.updatePlaylist(playlistId, { accountId: undefined, accountTracks: undefined });
}

/** A cheap summary of the playlists, to notice a change without syncing every ten seconds. */
function fingerprint(): string {
  const lib = useLibrary.getState();
  return lib.playlists.map((p) => `${p.id}|${p.name}|${p.accountId ?? '-'}|${p.songIds.length}|${p.songIds[p.songIds.length - 1] ?? ''}|${p.accountTracks?.length ?? -1}`).join(';') + `|${lib.revision}`;
}

export const useAccountPlaylists = create<AccountPlaylistsState>((set, get) => {
  const setIssue = (id: string, issue: AccountIssue | null) => {
    const issues = { ...get().issues };
    const conflicts = { ...get().conflicts };
    if (issue) issues[id] = issue; else delete issues[id];
    if (!issue || issue.kind !== 'conflict') delete conflicts[id];
    set({ issues, conflicts });
  };

  const upload = async (playlist: Playlist, resolver: Resolver) => {
    const tracks = unique(playlistSongs(useLibrary.getState(), playlist).filter((s) => !s.podcastEpisodeID).map((s) => trackOf(s, true)));
    try {
      const rows = await net.rest<any[]>('account_playlists', { method: 'POST', body: body(displayName(playlist), tracks), prefer: 'return=representation' });
      const row = readRow(rows?.[0]);
      if (!row) throw new Error(t('online_account_playlists_error'));
      setIssue(playlist.id, null);
      apply(tracks, displayName(playlist), playlist.id, row.id, resolver);
    } catch (e) {
      setIssue(playlist.id, { kind: 'failed', message: describe(e) });
    }
  };

  const update = async (playlist: Playlist, row: Row, resolver: Resolver) => {
    const accountId = playlist.accountId!;
    const base = bases[accountId] ?? { keys: row.tracks.map(keyOfTrack), present: [], name: row.name };
    const local = localTracks(playlist, resolver);
    const localKeys = local.map(keyOfTrack);
    const remoteKeys = row.tracks.map(keyOfTrack);
    let result: Track[];
    if (sameKeys(localKeys, base.keys)) result = row.tracks;
    else if (sameKeys(remoteKeys, base.keys)) result = local;
    else {
      // Both changed: the account's order, without what was removed here, plus what was added here.
      const baseSet = new Set(base.keys);
      const removedHere = new Set(base.keys.filter((k) => !localKeys.includes(k)));
      result = [...row.tracks.filter((x) => !removedHere.has(keyOfTrack(x))), ...local.filter((x) => !baseSet.has(keyOfTrack(x)))];
    }
    result = unique(result);
    const localName = displayName(playlist);
    const name = localName !== base.name ? localName : row.name;
    if (!sameKeys(result.map(keyOfTrack), remoteKeys) || name !== row.name) {
      try {
        await net.rest(`account_playlists?id=eq.${accountId}`, { method: 'PATCH', body: body(name, result), prefer: 'return=minimal' });
      } catch (e) {
        setIssue(playlist.id, { kind: 'failed', message: describe(e) });
        return;
      }
    }
    setIssue(playlist.id, null);
    apply(result, name, playlist.id, accountId, resolver);
  };

  const askAboutNextConflict = () => {
    if (get().prompt) return;
    const next = Object.values(get().conflicts).sort((a, b) => a.name.localeCompare(b.name)).find((c) => !prompted.has(c.id));
    if (!next) return;
    prompted.add(next.id);
    if (document.visibilityState === 'visible') set({ prompt: next });
    else void api.app.notify(t('online_account_conflict_title'), t('online_account_conflict_notification', next.name)).catch(() => {});
  };

  const unlinkAll = () => {
    const lib = useLibrary.getState();
    for (const p of lib.playlists) if (p.accountId || p.accountTracks) lib.updatePlaylist(p.id, { accountId: undefined, accountTracks: undefined });
    bases = {};
    saveBases();
    set({ issues: {}, conflicts: {}, prompt: null, requested: [] });
  };

  const load = async () => {
    const session = useOnline.getState().session;
    if (!session) { loadedFor = null; set({ enabled: false }); return; }
    if (loadedFor === session.userId) return;
    loadedFor = session.userId;
    const [enabled, storedBases, storedExcluded] = await Promise.all([
      api.store.load<boolean>(enabledKey(session.userId)).catch(() => null),
      api.store.load<Record<string, Base>>(BASES_KEY).catch(() => null),
      api.store.load<string[]>(EXCLUDED_KEY).catch(() => null),
    ]);
    bases = storedBases ?? {};
    excluded = new Set(storedExcluded ?? []);
    set({ enabled: enabled === true });
  };

  const tick = async () => {
    await load();
    if (!get().enabled || !useOnline.getState().session) return;
    if (fingerprint() !== lastFingerprint || Date.now() - lastRun > 120_000) await get().sync();
  };

  // Runs beside Echo Online: on sign-in, every ten seconds when something changed, and every two minutes.
  let wasSignedIn = false;
  const watch = (s: { session: net.Session | null }) => {
    const signedIn = !!s.session;
    if (signedIn === wasSignedIn) return;
    wasSignedIn = signedIn;
    if (signedIn) {
      if (loop) window.clearInterval(loop);
      loop = window.setInterval(() => void tick(), 10_000);
      void tick();
    } else {
      if (loop) window.clearInterval(loop);
      loop = undefined;
      // Signed out: the playlists stay here as ordinary playlists.
      if (loadedFor) unlinkAll();
      loadedFor = null;
      set({ enabled: false, lastSync: null, error: null });
    }
  };
  useOnline.subscribe(watch);
  // A session restored before this store existed.
  window.setTimeout(() => watch(useOnline.getState()), 0);

  return {
    enabled: false,
    syncing: false,
    lastSync: null,
    error: null,
    issues: {},
    conflicts: {},
    prompt: null,
    requested: [],

    async setEnabled(on) {
      const session = useOnline.getState().session;
      if (!session) return;
      await load();
      void api.store.save(enabledKey(session.userId), on).catch(() => {});
      set({ enabled: on });
      if (on) { prompted.clear(); await get().sync(); } else unlinkAll();
    },

    async sync() {
      await load();
      if (!get().enabled || !useOnline.getState().session || running) return;
      running = true;
      set({ syncing: true });
      try {
        let remote: Row[];
        try { remote = await fetchRows(); } catch (e) { set({ error: describe(e) }); return; }
        set({ error: null });
        const resolver = currentResolver();
        const rows = new Map(remote.map((r) => [r.id, r] as const));
        let lib = useLibrary.getState();

        // 1. Playlists deleted here: deleted on the account too. When every synced playlist is gone at
        // once (a library that could not be read, a restored backup) nothing is deleted: the account's
        // playlists come back here instead.
        const gone = Object.keys(bases).filter((id) => !lib.playlists.some((p) => p.accountId === id));
        const suspicious = gone.length >= 3 && gone.length === Object.keys(bases).length;
        for (const accountId of gone) {
          delete bases[accountId];
          const row = rows.get(accountId);
          if (!suspicious && row && !row.deleted) {
            await net.rest(`account_playlists?id=eq.${accountId}`, { method: 'PATCH', body: { ...body(null, []), deleted: true }, prefer: 'return=minimal' }).catch(() => {});
            row.deleted = true;
          }
        }
        saveBases();

        // 2. Linked playlists: merged with the account's copy.
        for (const playlist of lib.playlists.filter((p) => p.accountId && isEligible(p))) {
          const accountId = playlist.accountId!;
          const row = rows.get(accountId);
          if (row && !row.deleted) {
            await update(useLibrary.getState().playlists.find((p) => p.id === playlist.id) ?? playlist, row, resolver);
          } else if (row?.deleted) {
            // Deleted on another device: gone here too, unless it changed here since.
            if (sameKeys(localTracks(playlist, resolver).map(keyOfTrack), bases[accountId]?.keys ?? [])) useLibrary.getState().deletePlaylist(playlist.id);
            else unlink(playlist.id);
            delete bases[accountId];
            saveBases();
          } else {
            // Missing without a trace (a reset server): it goes up again below.
            unlink(playlist.id);
            delete bases[accountId];
            saveBases();
          }
        }

        // 3. Playlists not on the account yet: linked, uploaded or asked about.
        lib = useLibrary.getState();
        for (const playlist of lib.playlists.filter((p) => !p.accountId && isEligible(p))) {
          if (excluded.has(playlist.id)) { setIssue(playlist.id, { kind: 'excluded' }); continue; }
          const linked = new Set(useLibrary.getState().playlists.map((p) => p.accountId).filter(Boolean));
          const name = normalizedName(displayName(playlist));
          const candidates = remote.filter((r) => !r.deleted && !linked.has(r.id) && normalizedName(r.name) === name)
            .sort((a, b) => (a.updated_at ?? '').localeCompare(b.updated_at ?? ''));
          const songs = playlistSongs(useLibrary.getState(), playlist).filter((s) => !s.podcastEpisodeID);
          const keys = new Set(songs.map((s) => trackKey(s.title, s.artist)));
          const same = candidates.find((r) => setsEqual(keySet(r.tracks), keys));
          if (same) {
            // The same playlist from another device: linked, not uploaded twice.
            bases[same.id] = { keys: same.tracks.map(keyOfTrack), present: [], name: displayName(playlist) };
            apply(same.tracks, displayName(playlist), playlist.id, same.id, resolver);
            setIssue(playlist.id, null);
          } else if (candidates.length) {
            const other = candidates[0];
            const remoteKeys = keySet(other.tracks);
            const conflict: AccountConflict = {
              id: playlist.id, remoteId: other.id, name: displayName(playlist), localCount: songs.length, remoteCount: other.tracks.length,
              onlyHere: [...keys].filter((k) => !remoteKeys.has(k)).length, onlyOnline: [...remoteKeys].filter((k) => !keys.has(k)).length,
              remoteDevice: other.device,
            };
            set({ conflicts: { ...get().conflicts, [playlist.id]: conflict }, issues: { ...get().issues, [playlist.id]: { kind: 'conflict', remote: other.id } } });
          } else {
            await upload(playlist, resolver);
          }
        }

        // 4. Playlists of the account this device does not have yet.
        lib = useLibrary.getState();
        const linked = new Set(lib.playlists.map((p) => p.accountId).filter(Boolean));
        const waiting = new Set(Object.values(get().conflicts).map((c) => c.remoteId));
        for (const row of remote) {
          if (row.deleted || linked.has(row.id) || waiting.has(row.id)) continue;
          // An excluded playlist here keeps the account's one with the same name away.
          const name = normalizedName(row.name);
          if (useLibrary.getState().playlists.some((p) => excluded.has(p.id) && normalizedName(displayName(p)) === name)) continue;
          const { ids, present } = resolve(row.tracks, undefined, resolver);
          useLibrary.getState().createPlaylist({ name: row.name, songIds: ids, accountId: row.id, accountTracks: row.tracks });
          bases[row.id] = { keys: row.tracks.map(keyOfTrack), present, name: row.name };
          saveBases();
        }

        // Issues of playlists that no longer exist or no longer sync.
        const current = new Set(useLibrary.getState().playlists.filter(isEligible).map((p) => p.id));
        const issues = Object.fromEntries(Object.entries(get().issues).filter(([id]) => current.has(id)));
        const conflicts = Object.fromEntries(Object.entries(get().conflicts).filter(([id, c]) => {
          const issue = issues[id];
          return current.has(id) && issue?.kind === 'conflict' && issue.remote === c.remoteId;
        }));
        set({ issues, conflicts, lastSync: Date.now() });
        askAboutNextConflict();
      } finally {
        running = false;
        lastRun = Date.now();
        lastFingerprint = fingerprint();
        set({ syncing: false });
      }
    },

    async retry(playlistId) {
      const conflict = get().conflicts[playlistId];
      if (conflict) { set({ prompt: conflict }); return; }
      // Excluded or failed: back in the sync, which asks again if it still conflicts.
      if (excluded.delete(playlistId)) saveExcluded();
      setIssue(playlistId, null);
      prompted.delete(playlistId);
      await get().sync();
      const again = get().conflicts[playlistId];
      if (again) set({ prompt: again });
    },

    async merge(conflict) {
      set({ prompt: null });
      const playlist = useLibrary.getState().playlists.find((p) => p.id === conflict.id);
      if (!playlist) return;
      try {
        const row = (await fetchRows(`&id=eq.${conflict.remoteId}`))[0];
        if (!row || row.deleted) { await get().sync(); return; }
        const local = playlistSongs(useLibrary.getState(), playlist).filter((s) => !s.podcastEpisodeID).map((s) => trackOf(s, true));
        const tracks = unique([...row.tracks, ...local]);
        await net.rest(`account_playlists?id=eq.${row.id}`, { method: 'PATCH', body: body(row.name, tracks), prefer: 'return=minimal' });
        setIssue(conflict.id, null);
        bases[row.id] = { keys: tracks.map(keyOfTrack), present: [], name: displayName(playlist) };
        apply(tracks, displayName(playlist), playlist.id, row.id, currentResolver());
      } catch (e) {
        setIssue(conflict.id, { kind: 'failed', message: describe(e) });
      }
      await get().sync();
    },

    async keepBoth(conflict) {
      set({ prompt: null });
      const playlist = useLibrary.getState().playlists.find((p) => p.id === conflict.id);
      if (!playlist) return;
      setIssue(conflict.id, null);
      await upload(playlist, currentResolver());
      await get().sync();
    },

    keepHere(conflict) {
      excluded.add(conflict.id);
      saveExcluded();
      set({ prompt: null });
      setIssue(conflict.id, { kind: 'excluded' });
    },

    decideLater() {
      set({ prompt: null });
      askAboutNextConflict();
    },

    async download(tracks, playlistId) {
      const requested = new Set(get().requested);
      const playlist = useLibrary.getState().playlists.find((p) => p.id === playlistId);
      const all = playlist?.accountTracks ?? [];
      const fresh = tracks.filter((x) => !requested.has(keyOfTrack(x)));
      if (!fresh.length) return;
      for (const x of fresh) requested.add(keyOfTrack(x));
      set({ requested: [...requested] });
      const online: OnlineTrack[] = fresh.map((x) => ({
        provider: 'spotify', id: '', title: x.t, artist: x.a, artists: [], album: x.l, durationMS: x.d ? Math.round(x.d * 1000) : 0,
      }));
      // Each lands in the playlist in its place once downloaded, and stands for its track.
      const positions = fresh.map((x) => Math.max(0, all.findIndex((y) => keyOfTrack(y) === keyOfTrack(x))));
      try {
        await useFetch.getState().download(online, { playlist: { id: playlistId, offset: 0, positions } });
      } catch (e) {
        const back = new Set(get().requested);
        for (const x of fresh) back.delete(keyOfTrack(x));
        set({ requested: [...back], error: describe(e) });
      }
    },

    remove(track, playlistId) {
      const lib = useLibrary.getState();
      const playlist = lib.playlists.find((p) => p.id === playlistId);
      if (!playlist?.accountTracks) return;
      const k = keyOfTrack(track);
      lib.updatePlaylist(playlistId, { accountTracks: playlist.accountTracks.filter((x) => keyOfTrack(x) !== k) });
      void get().sync();
    },
  };
});

/** The account's songs of this playlist that are not on this device. */
export function missingTracks(playlist: Playlist): Track[] {
  if (!useAccountPlaylists.getState().enabled || !playlist.accountId || !playlist.accountTracks?.length) return [];
  const resolver = currentResolver();
  return playlist.accountTracks.filter((track) => !songFor(track, playlist, resolver));
}
