import { create } from 'zustand';
import type { Song } from '../../shared/types';
import type { LinkDeviceLibrary, LinkJob, LinkPlayer, LinkPlayerCommand, LinkTransfer } from '../../shared/link';
import { linkKey } from '../../shared/link';
import { api, artURL, isAndroid } from './bridge';
import { applyPlayerCommand, playerSnapshot } from './link';
import { usePlayer, usePlaybackTime } from '../store/player';
import { useLibrary, musicSongs } from '../store/library';
import { toast } from '../store/ui';
import { t } from '../i18n';

// Echo Link on Android: this phone as a client of Echo for Windows, the same as the iPhone app.
//   • the PC's library, playback and queue (GET /api/library, /api/player; POST /api/player)
//   • songs, playlists and favorites in both directions (/api/songs/…/file, /api/upload, /api/playlists)
//   • this phone's own side for the PC (protocol 2): it reports what it plays and its library,
//     and does what the PC asks (GET /api/device/inbox), so the PC can control it and move music.

export interface PCSong {
  id: string; title: string; artist: string; album?: string; albumArtist?: string; genre?: string; year?: number;
  trackNumber?: number; discNumber?: number; duration: number; hasArtwork: boolean; artwork?: number; hasLyrics: boolean;
  fileName: string; size: number; available: boolean;
}
export interface PCPlaylist { id: string; name: string; songIds: string[]; description?: string }
export interface PCLibrary { songs: PCSong[]; playlists: PCPlaylist[]; favorites: string[] }

interface Saved { host: string; token: string; name: string }

interface ClientState {
  loaded: boolean;
  host: string;
  token: string;
  pcName: string;
  reachable: boolean;
  library: PCLibrary | null;
  player: LinkPlayer | null;
  playerAt: number;
  transfer: LinkTransfer | null;
  error: string | null;
  pairing: boolean;
}

export const useLinkClient = create<ClientState>(() => ({
  loaded: false, host: '', token: '', pcName: '', reachable: false, library: null, player: null, playerAt: 0,
  transfer: null, error: null, pairing: false,
}));

const S = () => useLinkClient.getState();
const set = (patch: Partial<ClientState>) => useLinkClient.setState(patch);
export const isPaired = () => !!S().token && !!S().host;

// MARK: Requests

class LinkError extends Error { constructor(message: string, public status = 0) { super(message); } }

function url(path: string, query?: Record<string, string>): string {
  const u = new URL(`http://${S().host}${path}`);
  for (const [k, v] of Object.entries(query ?? {})) u.searchParams.set(k, v);
  return u.href;
}

async function call<T = any>(path: string, method = 'GET', body?: unknown, query?: Record<string, string>): Promise<T> {
  let r: { status: number; data: any };
  try { r = await api.linkClient.request(url(path, query), method, S().token, body); }
  catch { if (S().reachable) set({ reachable: false }); throw new LinkError(t('echolink_error_unreachable')); }
  if (!S().reachable) set({ reachable: true });
  if (r.status === 401) { void forget(); throw new LinkError(t('echolink_error_unpaired'), 401); }
  if (r.status < 200 || r.status >= 300) throw new LinkError(`${t('echolink_error_server')} (${r.status})`, r.status);
  return r.data as T;
}

export function normalizedHost(input: string): string | null {
  let v = input.trim().replace(/^https?:\/\//i, '').replace(/\/+$/, '');
  if (!v || /[\s/]/.test(v)) return null;
  if (!v.includes(':')) v += ':47800';
  return v;
}

/** echo://link?host=…&code=… from the PC's QR code. */
export function parseLink(link: string): { host: string; code: string } | null {
  try {
    const u = new URL(link.trim());
    if (u.protocol !== 'echo:' || u.hostname !== 'link') return null;
    return { host: u.searchParams.get('host') ?? '', code: u.searchParams.get('code') ?? '' };
  } catch { return null; }
}

async function save() {
  const { host, token, pcName } = S();
  await api.store.save('linkClient', token ? { host, token, name: pcName } : null);
}

export async function pair(hostInput: string, code: string): Promise<boolean> {
  const host = normalizedHost(hostInput);
  if (!host) { set({ error: t('echolink_error_address') }); return false; }
  set({ pairing: true, error: null });
  try {
    const info = await api.app.info();
    const r = await api.linkClient.request(`http://${host}/api/pair`, 'POST', '', { code: code.replace(/\D/g, ''), device: info.chrome || 'Android' });
    if (r.status === 403) throw new LinkError(t('echolink_error_code'));
    if (r.status === 429) throw new LinkError(t('echolink_error_attempts'));
    if (r.status !== 200 || !r.data?.token) throw new LinkError(`${t('echolink_error_server')} (${r.status})`);
    set({ host, token: r.data.token, pcName: r.data.name ?? host, reachable: true, library: null, player: null });
    await save();
    start();
    void refreshLibrary();
    void refreshPlayer();
    return true;
  } catch (e) {
    set({ error: e instanceof LinkError ? e.message : t('echolink_error_unreachable') });
    return false;
  } finally {
    set({ pairing: false });
  }
}

export async function forget(): Promise<void> {
  cancelTransfer();
  generation++;
  set({ token: '', library: null, player: null, reachable: false, transfer: null });
  await save();
}

export async function refreshLibrary(): Promise<PCLibrary | null> {
  try {
    const library = await call<PCLibrary>('/api/library');
    set({ library });
    return library;
  } catch (e) { set({ error: (e as Error).message }); return null; }
}

export async function refreshPlayer(): Promise<void> {
  try { set({ player: await call<LinkPlayer>('/api/player'), playerAt: Date.now() }); } catch { /* shown through `reachable` */ }
}

/** Controls the PC. */
export async function command(cmd: LinkPlayerCommand): Promise<void> {
  // Shown at once; the PC's answer follows.
  const p = S().player;
  if (p) {
    if (cmd.action === 'toggle') set({ player: { ...p, playing: !p.playing } });
    if (cmd.action === 'seek') set({ player: { ...p, position: cmd.value }, playerAt: Date.now() });
    if (cmd.action === 'volume') set({ player: { ...p, volume: cmd.value } });
    if (cmd.action === 'favorite') set({ player: { ...p, favorite: cmd.on } });
  }
  try { await call('/api/player', 'POST', cmd); } catch (e) { toast((e as Error).message, 'exclamationmark.triangle.fill'); }
  setTimeout(() => void refreshPlayer(), 250);
}

export function pcArtwork(song: { id: string; artwork?: number; hasArtwork?: boolean } | undefined, size: 'small' | 'large' = 'small'): string | undefined {
  if (!song || !(song.artwork || song.hasArtwork) || !S().token) return undefined;
  return url(`/api/songs/${song.id}/artwork`, { size, token: S().token, r: String(song.artwork ?? 1) });
}

// MARK: Matching

const localMusic = () => musicSongs(useLibrary.getState());
function localIndex(): Map<string, Song> {
  const map = new Map<string, Song>();
  for (const s of localMusic()) { const k = linkKey(s.title, s.artist); if (!map.has(k)) map.set(k, s); }
  return map;
}
export function localMatch(song: { title: string; artist: string }): Song | undefined { return localIndex().get(linkKey(song.title, song.artist)); }
export function missingOnPhone(): PCSong[] {
  const local = localIndex();
  return (S().library?.songs ?? []).filter((s) => s.available && !local.has(linkKey(s.title, s.artist)));
}
export function missingOnPC(): Song[] {
  const remote = new Set((S().library?.songs ?? []).map((s) => linkKey(s.title, s.artist)));
  return localMusic().filter((s) => !remote.has(linkKey(s.title, s.artist)));
}

// MARK: Transfers

let cancelled = false;
let running: Promise<void> | null = null;
export function cancelTransfer(): void { if (S().transfer) cancelled = true; }

function progress(patch: Partial<LinkTransfer>) {
  const cur = S().transfer;
  if (cur) set({ transfer: { ...cur, ...patch } });
  void reportState(true);
}

function finish(kind: 'toPhone' | 'toPC') {
  const r = S().transfer;
  if (r) toast(t('echolink_transfer_result', r.added, r.skipped, r.failed), kind === 'toPhone' ? 'arrow.down.circle.fill' : 'square.and.arrow.up');
  set({ transfer: null });
  cancelled = false;
  void reportState(true);
}

async function queueTransfer(work: () => Promise<void>): Promise<void> {
  // One at a time, in order.
  const previous = running;
  const next = (async () => { if (previous) await previous.catch(() => {}); await work(); })();
  running = next.finally(() => { if (running === next) running = null; });
  return next;
}

/** Copies songs from the PC into this phone's library, with covers and lyrics; returns the local songs by PC id. */
export function download(songs: PCSong[], favorites: Set<string> = new Set(S().library?.favorites ?? [])): Promise<Map<string, Song>> {
  const result = new Map<string, Song>();
  return queueTransfer(async () => {
    if (!songs.length) return;
    set({ transfer: { direction: 'toPhone', done: 0, total: songs.length, current: '', added: 0, skipped: 0, failed: 0 } });
    for (const remote of songs) {
      if (cancelled) break;
      progress({ current: remote.title });
      const existing = localMatch(remote);
      const tr = S().transfer!;
      if (existing) { result.set(remote.id, existing); progress({ skipped: tr.skipped + 1, done: tr.done + 1 }); continue; }
      const song = await receive(remote, favorites.has(remote.id));
      const after = S().transfer!;
      if (song) { result.set(remote.id, song); progress({ added: after.added + 1, done: after.done + 1 }); }
      else progress({ failed: after.failed + 1, done: after.done + 1 });
    }
    finish('toPhone');
  }).then(() => result);
}

async function receive(remote: PCSong, favorite: boolean): Promise<Song | null> {
  let path = '';
  try {
    const ext = (remote.fileName.match(/\.[a-z0-9]{2,5}$/i)?.[0] ?? '.mp3').toLowerCase();
    path = await api.linkClient.download(url(`/api/songs/${remote.id}/file`), S().token, `${remote.artist} - ${remote.title}${ext}`);
    const lib = useLibrary.getState();
    const imported = await api.library.import([path], lib.songs);
    const song = imported.added[0];
    if (!song) { await api.linkClient.discard(path).catch(() => {}); return localMatch(remote) ?? null; }
    // The PC's details win over the file's tags.
    Object.assign(song, {
      title: remote.title, artist: remote.artist, album: remote.album ?? song.album, albumArtist: remote.albumArtist ?? song.albumArtist,
      genre: remote.genre ?? song.genre, year: remote.year ?? song.year, trackNumber: remote.trackNumber ?? song.trackNumber,
      discNumber: remote.discNumber ?? song.discNumber, duration: remote.duration || song.duration, source: { provider: 'file' },
    } satisfies Partial<Song>);
    if (remote.hasLyrics) {
      try {
        const l = await call<{ lyrics?: string; syncedLyrics?: string; source?: string }>(`/api/songs/${remote.id}/lyrics`);
        if (l.lyrics) song.lyrics = l.lyrics;
        if (l.syncedLyrics) song.syncedLyrics = l.syncedLyrics;
        if (l.source) song.lyricsSource = l.source;
      } catch { /* the song without lyrics */ }
    }
    useLibrary.getState().addSongs([song]);
    if (remote.hasArtwork && !song.artwork) {
      const ok = await api.library.setArtwork(song.id, { url: url(`/api/songs/${remote.id}/artwork`, { token: S().token }) }).catch(() => false);
      if (ok) useLibrary.getState().updateSong(song.id, { artwork: 1 });
    }
    if (favorite) useLibrary.getState().setFavorite(song.id, true);
    return useLibrary.getState().byId.get(song.id) ?? song;
  } catch {
    if (path) await api.linkClient.discard(path).catch(() => {});
    return null;
  }
}

/** Sends songs from this phone to Echo on the PC; returns how many reached it. */
export function upload(songs: Song[]): Promise<number> {
  let reached = 0;
  return queueTransfer(async () => {
    if (!songs.length) return;
    set({ transfer: { direction: 'toPC', done: 0, total: songs.length, current: '', added: 0, skipped: 0, failed: 0 } });
    const lib = useLibrary.getState();
    for (const song of songs) {
      if (cancelled) break;
      progress({ current: song.title });
      const meta: Record<string, unknown> = { fileName: song.file.split('/').pop(), title: song.title, artist: song.artist, favorite: lib.favorites.includes(song.id) };
      for (const k of ['album', 'albumArtist', 'genre', 'year', 'trackNumber', 'lyrics', 'syncedLyrics', 'lyricsSource'] as const) if (song[k] != null) meta[k] = song[k];
      let ok = false, duplicate = false;
      try {
        const r = await api.linkClient.upload(url('/api/upload', { meta: JSON.stringify(meta) }), S().token, song.file);
        if (r.status === 200 && r.data?.id) {
          ok = true;
          duplicate = !!r.data.duplicate;
          if (!duplicate && song.artwork) {
            const art = await api.linkClient.artworkFile(song.id);
            await api.linkClient.upload(url(`/api/songs/${r.data.id}/artwork`), S().token, art).catch(() => null);
          }
        }
      } catch { ok = false; }
      const tr = S().transfer!;
      if (ok) reached++;
      progress(ok ? (duplicate ? { skipped: tr.skipped + 1, done: tr.done + 1 } : { added: tr.added + 1, done: tr.done + 1 }) : { failed: tr.failed + 1, done: tr.done + 1 });
    }
    finish('toPC');
    void refreshLibrary();
  }).then(() => reached);
}

// MARK: Playlists and favorites

/** Sends one playlist (its missing songs first) to the PC. */
export async function sendPlaylist(name: string, songs: Song[]): Promise<void> {
  const remote = new Set((S().library?.songs ?? []).map((s) => linkKey(s.title, s.artist)));
  const missing = songs.filter((s) => !remote.has(linkKey(s.title, s.artist)));
  if (missing.length) await upload(missing);
  const r = await call<{ matched: number; total: number }>('/api/playlists', 'POST', { name, songs: songs.map((s) => ({ title: s.title, artist: s.artist })), replace: true });
  toast(t('win_link_playlist_sent', name, r.matched), 'music.note.list');
  void refreshLibrary();
}

/** Makes (or updates) one PC playlist on this phone, downloading the songs it lacks. */
export async function receivePlaylist(playlist: PCPlaylist): Promise<void> {
  const library = S().library ?? (await refreshLibrary());
  if (!library) return;
  const byId = new Map(library.songs.map((s) => [s.id, s]));
  const pcSongs = playlist.songIds.map((id) => byId.get(id)).filter((s): s is PCSong => !!s);
  const missing = pcSongs.filter((s) => s.available && !localMatch(s));
  if (missing.length) await download(missing);
  const local = pcSongs.map((s) => localMatch(s)).filter((s): s is Song => !!s);
  if (!local.length) return;
  const lib = useLibrary.getState();
  const existing = lib.playlists.find((p) => !p.smart && p.name.toLowerCase() === playlist.name.toLowerCase());
  const ids = [...new Set(local.map((s) => s.id))];
  if (existing) lib.updatePlaylist(existing.id, { songIds: ids });
  else lib.createPlaylist({ name: playlist.name, songIds: ids });
  toast(t('win_link_playlist', playlist.name), 'music.note.list');
}

export async function sendFavorites(): Promise<number> {
  const lib = useLibrary.getState();
  const songs = lib.favorites.map((id) => lib.byId.get(id)).filter((s): s is Song => !!s && !s.podcastEpisodeID);
  const r = await call<{ matched: number }>('/api/favorites', 'POST', { songs: songs.map((s) => ({ title: s.title, artist: s.artist })), on: true });
  return r.matched;
}

export async function receiveFavorites(): Promise<number> {
  const library = await refreshLibrary();
  if (!library) return 0;
  const byId = new Map(library.songs.map((s) => [s.id, s]));
  const lib = useLibrary.getState();
  let n = 0;
  for (const id of library.favorites) {
    const pc = byId.get(id);
    const local = pc && localMatch(pc);
    if (local && !lib.favorites.includes(local.id)) { lib.setFavorite(local.id, true); n++; }
  }
  return n;
}

// MARK: Continue listening

/** What plays on this phone continues on the PC, at the same position. */
export async function continueOnPC(): Promise<void> {
  const p = usePlayer.getState();
  const cur = p.current();
  if (!cur) return;
  const window = p.queue.slice(p.index, p.index + 100).filter((s) => !s.podcastEpisodeID);
  try {
    await call('/api/player', 'POST', { action: 'handoff', songs: window.map((s) => ({ title: s.title, artist: s.artist })), index: 0, position: usePlaybackTime.getState().time, playing: true });
    if (usePlayer.getState().playing) usePlayer.getState().toggle();
    toast(t('echolink_continued_pc'), 'desktopcomputer');
    setTimeout(() => void refreshPlayer(), 400);
  } catch {
    toast(t('echolink_handoff_missing'), 'exclamationmark.triangle.fill');
  }
}

function playHere(items: { title: string; artist: string }[], position: number, play = true): boolean {
  const songs = items.map((i) => localMatch(i)).filter((s): s is Song => !!s);
  if (!songs.length) return false;
  const samePlace = linkKey(songs[0].title, songs[0].artist) === linkKey(items[0]?.title, items[0]?.artist);
  usePlayer.getState().playSongs(songs, 0, { shuffle: false, startAt: samePlace && position > 1 ? position : 0 });
  if (!play) setTimeout(() => { if (usePlayer.getState().playing) usePlayer.getState().toggle(); }, 300);
  return true;
}

/** What plays on the PC continues on this phone, with the songs this phone has. */
export async function continueHere(): Promise<void> {
  await refreshPlayer();
  const pc = S().player;
  if (!pc?.queue?.length) return;
  if (!playHere(pc.queue, pc.position ?? 0)) { toast(t('echolink_handoff_missing'), 'exclamationmark.triangle.fill'); return; }
  if (pc.playing) void command({ action: 'pause' });
  toast(t('echolink_continued_phone'), 'iphone');
}

// MARK: This phone's own side (the PC controls it)

let generation = 0;
let lastState = '';
let lastStateAt = 0;
let coverFor = '';
let coverData = '';

function libraryRevision(): string {
  const lib = useLibrary.getState();
  const lists = lib.playlists.filter((p) => !p.smart).map((p) => p.id + ':' + p.songIds.length + ':' + p.name).join(',');
  return `${lib.revision}.${lib.favoriteRevision}.${lib.songs.length}.${lists.length}.${hash(lists)}`;
}
function hash(s: string): number { let h = 0; for (let i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) | 0; return h >>> 0; }

/** A small cover of the current song for the PC's remote, made once per song. */
async function currentCover(song: Song | null): Promise<string | undefined> {
  if (!song?.artwork) return undefined;
  const key = song.id + ':' + song.artwork;
  if (coverFor === key) return coverData || undefined;
  coverFor = key;
  coverData = '';
  try {
    const src = artURL(song.id, song.artwork, 'small');
    if (!src) return undefined;
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.src = src;
    await img.decode();
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = 160;
    canvas.getContext('2d')!.drawImage(img, 0, 0, 160, 160);
    coverData = canvas.toDataURL('image/jpeg', 0.75);
  } catch { coverData = ''; }
  return coverData || undefined;
}

async function reportState(force = false): Promise<void> {
  if (!isPaired()) return;
  const snap: LinkPlayer = { ...playerSnapshot(), canVolume: false };
  const key = JSON.stringify({ ...snap, position: 0, t: S().transfer });
  if (!force && key === lastState && Date.now() - lastStateAt < 5000) return;
  const songChanged = !lastState || JSON.parse(lastState).songId !== snap.songId;
  lastState = key;
  lastStateAt = Date.now();
  const cur = usePlayer.getState().current();
  const cover = await currentCover(cur && !cur.podcastEpisodeID ? cur : null);
  if (songChanged || force) snap.artworkData = cover;
  try {
    const r = await call<{ needLibrary?: boolean }>('/api/device/state', 'POST', { platform: 'android', player: snap, transfer: S().transfer, libraryRevision: libraryRevision() });
    if (r?.needLibrary) await sendLibrary();
  } catch { /* offline: tried again soon */ }
}

async function sendLibrary(): Promise<void> {
  const lib = useLibrary.getState();
  const songs = musicSongs(lib).map((s) => ({ id: s.id, title: s.title, artist: s.artist, album: s.album, duration: s.duration, hasArtwork: !!s.artwork }));
  const playlists = lib.playlists.filter((p) => !p.smart).map((p) => ({ id: p.id, name: p.name, songIds: p.songIds }));
  await call('/api/device/library', 'POST', { revision: libraryRevision(), songs, playlists, favorites: lib.favorites });
}

async function handle(job: LinkJob): Promise<void> {
  switch (job.type) {
    case 'player': {
      const { jobId: _jobId, type: _type, ...cmd } = job;
      applyPlayerCommand(cmd);
      setTimeout(() => void reportState(true), 250);
      break;
    }
    case 'receive': {
      const library = await refreshLibrary();
      if (!library) return;
      const byId = new Map(library.songs.map((s) => [s.id, s]));
      const songs = job.songIds.map((id) => byId.get(id)).filter((s): s is PCSong => !!s);
      const favorites = new Set(job.favorites ?? library.favorites);
      if (job.playlist) {
        const list = { id: '', name: job.playlist.name, songIds: job.playlist.songIds };
        await receivePlaylist(list);
      } else {
        await download(songs, favorites);
      }
      break;
    }
    case 'send': {
      const lib = useLibrary.getState();
      const songs = job.songIds.map((id) => lib.byId.get(id)).filter((s): s is Song => !!s);
      if (!S().library) await refreshLibrary();
      if (job.playlist) {
        const list = job.playlist.songIds.map((id) => lib.byId.get(id)).filter((s): s is Song => !!s);
        await sendPlaylist(job.playlist.name, list);
      } else {
        await upload(songs);
      }
      break;
    }
    case 'handoff':
      if (playHere(job.songs, job.position, job.playing)) toast(t('echolink_continued_phone'), 'iphone');
      else toast(t('echolink_handoff_missing'), 'exclamationmark.triangle.fill');
      setTimeout(() => void reportState(true), 500);
      break;
    case 'cancel':
      cancelTransfer();
      break;
  }
}

async function inboxLoop(gen: number): Promise<void> {
  let failures = 0;
  while (gen === generation && isPaired()) {
    if (document.hidden) { await sleep(2000); continue; }
    try {
      const r = await call<{ jobs: LinkJob[] }>('/api/device/inbox', 'GET', undefined, { wait: '20' });
      failures = 0;
      for (const job of r?.jobs ?? []) {
        // Transfers run alongside; player commands at once.
        if (job.type === 'receive' || job.type === 'send') void handle(job).catch(() => {});
        else await handle(job).catch(() => {});
      }
    } catch (e) {
      if ((e as LinkError).status === 404) return; // an older Echo for Windows without protocol 2
      failures++;
      await sleep(Math.min(30000, 1500 * failures));
    }
  }
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

let started = false;
function start(): void {
  const gen = ++generation;
  void inboxLoop(gen);
  void reportState(true);
  if (started) return;
  started = true;
  usePlayer.subscribe(() => void reportState());
  useLibrary.subscribe((s, b) => { if (s.favorites !== b.favorites) void reportState(); });
  setInterval(() => { if (isPaired() && !document.hidden) void reportState(); }, 2000);
  document.addEventListener('visibilitychange', () => { if (!document.hidden && isPaired()) void reportState(true); });
}

// MARK: The PC's player while a remote is open

let watchers = 0;
let playerTimer: number | null = null;
export function watchPC(): () => void {
  watchers++;
  if (watchers === 1) {
    void refreshPlayer();
    playerTimer = window.setInterval(() => { if (!document.hidden) void refreshPlayer(); }, 1500);
  }
  return () => {
    watchers--;
    if (watchers === 0 && playerTimer) { window.clearInterval(playerTimer); playerTimer = null; }
  };
}

/** Starts Echo Link on Android: the saved pairing, and links opened from the PC's QR code. */
export async function wireLinkClient(): Promise<void> {
  if (!isAndroid || S().loaded) return;
  const saved = await api.store.load<Saved>('linkClient');
  set({ loaded: true, host: saved?.host ?? '', token: saved?.token ?? '', pcName: saved?.name ?? '' });
  if (saved?.token) start();
}

export async function openLink(link: string): Promise<boolean> {
  const parsed = parseLink(link);
  if (!parsed?.host || parsed.code.replace(/\D/g, '').length !== 6) return false;
  return pair(parsed.host, parsed.code);
}
