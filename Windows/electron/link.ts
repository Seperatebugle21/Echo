import http from 'node:http';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import QRCode from 'qrcode';
import type { Song } from '../shared/types';
import * as store from './store';
import { artworkPath, importFiles, musicFolder, normalizeKey, saveArtwork } from './library';
import { log, safeFileName, uniquePath } from './paths';
import { remotePage } from './link-page';

// Echo Link: your phone and this PC on the same network.
//
// The Windows app runs a small HTTP server (only while it is switched on in
// Settings). A phone pairs once with a 6-digit code and then uses a token for:
//   • the library (songs, playlists, favorites), downloading songs and covers
//   • uploading songs, playlists and favorites from the phone
//   • remote control of playback, and handing playback over in both directions
// The iPhone app talks to it natively; any phone browser gets a remote page.

export interface LinkDevice { token: string; name: string; pairedAt: number; lastSeen: number }
interface LinkState { enabled: boolean; port: number; code: string; devices: LinkDevice[]; name: string }
export interface PlayerSnapshotFull {
  playing: boolean; hasSong: boolean; songId?: string; title?: string; artist?: string; album?: string; artwork?: number;
  position?: number; duration?: number; volume?: number; shuffle?: boolean; repeat?: string;
  queue?: { id: string; title: string; artist: string; album?: string; duration: number }[]; index?: number;
}

type Bridge = {
  command: (cmd: Record<string, unknown>) => void;
  addSongs: (songs: Song[]) => void;
  apply: (change: Record<string, unknown>) => void;
  changed: () => void;
};

const DEFAULT_PORT = 47800;
let server: http.Server | null = null;
let state: LinkState = load();
let bridge: Bridge | null = null;
let player: PlayerSnapshotFull = { playing: false, hasSong: false };
const sseClients = new Set<http.ServerResponse>();
const pairAttempts = new Map<string, { count: number; since: number }>();

function load(): LinkState {
  const saved = store.load<Partial<LinkState>>('link') ?? {};
  return {
    enabled: saved.enabled ?? false,
    port: saved.port ?? DEFAULT_PORT,
    code: saved.code ?? newCode(),
    devices: saved.devices ?? [],
    name: saved.name ?? os.hostname(),
  };
}
function persist() { store.save('link', state, 100); }
function newCode(): string { return String(crypto.randomInt(0, 1_000_000)).padStart(6, '0'); }

export function addresses(): string[] {
  const out: string[] = [];
  for (const list of Object.values(os.networkInterfaces())) {
    for (const a of list ?? []) {
      if (a.family === 'IPv4' && !a.internal && !a.address.startsWith('169.254.')) out.push(a.address);
    }
  }
  // Home networks first.
  return out.sort((a, b) => Number(!/^(192\.168|10\.|172\.(1[6-9]|2\d|3[01]))/.test(a)) - Number(!/^(192\.168|10\.|172\.(1[6-9]|2\d|3[01]))/.test(b)));
}

export async function status() {
  const ips = addresses();
  const host = ips[0] ? `${ips[0]}:${state.port}` : '';
  const appLink = host ? `echo://link?host=${encodeURIComponent(host)}&code=${state.code}&name=${encodeURIComponent(state.name)}` : '';
  const webLink = host ? `http://${host}/?code=${state.code}` : '';
  return {
    enabled: state.enabled, running: !!server?.listening, port: state.port, code: state.code, name: state.name,
    addresses: ips.map((ip) => `${ip}:${state.port}`),
    devices: state.devices.map(({ token, ...d }) => ({ ...d, id: token.slice(0, 8) })),
    appLink, webLink,
    appQR: appLink ? await QRCode.toDataURL(appLink, { margin: 1, width: 360, errorCorrectionLevel: 'M' }) : '',
    webQR: webLink ? await QRCode.toDataURL(webLink, { margin: 1, width: 360, errorCorrectionLevel: 'M' }) : '',
  };
}

export function init(b: Bridge) {
  bridge = b;
  if (state.enabled) start();
}

export function setEnabled(on: boolean) {
  state.enabled = on;
  persist();
  if (on) start(); else stop();
}
export function renewCode() { state.code = newCode(); persist(); }
export function forget(id: string) { state.devices = state.devices.filter((d) => !d.token.startsWith(id)); persist(); }
export function rename(name: string) { state.name = name.trim().slice(0, 60) || os.hostname(); persist(); }

export function updatePlayer(snapshot: PlayerSnapshotFull) {
  player = snapshot;
  if (sseClients.size) {
    const data = `data: ${JSON.stringify(snapshot)}\n\n`;
    for (const res of sseClients) res.write(data);
  }
}

function start() {
  if (server) return;
  server = http.createServer((req, res) => { handle(req, res).catch((e) => { log('link error', e); send(res, 500, { error: 'server' }); }); });
  server.on('error', (e: NodeJS.ErrnoException) => {
    log('link server', e);
    // The port is taken: try the next one.
    if (e.code === 'EADDRINUSE' && state.port < DEFAULT_PORT + 20) { state.port++; persist(); server = null; start(); }
  });
  server.listen(state.port, '0.0.0.0', () => { log('Echo Link listening on', state.port); bridge?.changed(); });
}

function stop() {
  for (const res of sseClients) res.end();
  sseClients.clear();
  server?.close();
  server = null;
  bridge?.changed();
}

// MARK: HTTP

function send(res: http.ServerResponse, status: number, body: unknown) {
  if (res.headersSent) return;
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Access-Control-Allow-Origin': '*', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(body));
}

function readBody(req: http.IncomingMessage, limit = 2_000_000): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    let size = 0;
    req.on('data', (c: Buffer) => { size += c.length; if (size > limit) { reject(new Error('too large')); req.destroy(); } else chunks.push(c); });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}
async function readJSON(req: http.IncomingMessage): Promise<any> {
  const body = await readBody(req);
  return body.length ? JSON.parse(body.toString('utf8')) : {};
}

function authorize(req: http.IncomingMessage, url: URL): LinkDevice | null {
  const header = req.headers.authorization?.replace(/^Bearer\s+/i, '');
  const token = header || url.searchParams.get('token') || '';
  if (!token) return null;
  const device = state.devices.find((d) => d.token.length === token.length && crypto.timingSafeEqual(Buffer.from(d.token), Buffer.from(token)));
  if (device && Date.now() - device.lastSeen > 60_000) { device.lastSeen = Date.now(); persist(); bridge?.changed(); }
  return device ?? null;
}

function serveFile(req: http.IncomingMessage, res: http.ServerResponse, file: string, type: string, downloadName?: string) {
  let stat: fs.Stats;
  try { stat = fs.statSync(file); } catch { return send(res, 404, { error: 'missing' }); }
  const headers: Record<string, string> = { 'Content-Type': type, 'Accept-Ranges': 'bytes', 'Access-Control-Allow-Origin': '*' };
  if (downloadName) headers['Content-Disposition'] = `attachment; filename*=UTF-8''${encodeURIComponent(downloadName)}`;
  const range = req.headers.range?.match(/bytes=(\d*)-(\d*)/);
  if (range && (range[1] || range[2])) {
    const start = range[1] ? Number(range[1]) : Math.max(0, stat.size - Number(range[2]));
    const end = Math.min(range[1] && range[2] ? Number(range[2]) : stat.size - 1, stat.size - 1);
    res.writeHead(206, { ...headers, 'Content-Length': String(end - start + 1), 'Content-Range': `bytes ${start}-${end}/${stat.size}` });
    fs.createReadStream(file, { start, end }).pipe(res);
    return;
  }
  res.writeHead(200, { ...headers, 'Content-Length': String(stat.size) });
  fs.createReadStream(file).pipe(res);
}

const AUDIO_TYPES: Record<string, string> = { '.mp3': 'audio/mpeg', '.m4a': 'audio/mp4', '.aac': 'audio/aac', '.flac': 'audio/flac', '.wav': 'audio/wav', '.ogg': 'audio/ogg', '.opus': 'audio/ogg' };

function libraryData() {
  const lib = store.load<{ songs: Song[] }>('library') ?? { songs: [] };
  const playlists = store.load<any[]>('playlists') ?? [];
  const favorites = store.load<{ songs: string[]; albums: unknown[] }>('favorites') ?? { songs: [], albums: [] };
  return { songs: lib.songs.filter((s) => !s.podcastEpisodeID), playlists, favorites };
}

function publicSong(s: Song) {
  let size = 0;
  try { size = fs.statSync(s.file).size; } catch { /* missing file */ }
  return {
    id: s.id, title: s.title, artist: s.artist, album: s.album, albumArtist: s.albumArtist, genre: s.genre, year: s.year,
    trackNumber: s.trackNumber, duration: s.duration, dateAdded: s.dateAdded, playCount: s.playCount ?? 0, lastPlayed: s.lastPlayed,
    hasArtwork: !!s.artwork, hasLyrics: !!(s.lyrics || s.syncedLyrics), fileName: path.basename(s.file), size, available: size > 0,
  };
}

async function handle(req: http.IncomingMessage, res: http.ServerResponse) {
  const url = new URL(req.url ?? '/', 'http://localhost');
  const route = url.pathname.replace(/\/+$/, '') || '/';
  if (req.method === 'OPTIONS') {
    res.writeHead(204, { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'Authorization, Content-Type', 'Access-Control-Allow-Methods': 'GET, POST, OPTIONS' });
    return res.end();
  }
  // The remote page for phone browsers.
  if (route === '/' && req.method === 'GET') {
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
    return res.end(remotePage(state.name));
  }
  if (route === '/api/info') {
    const { songs, playlists } = libraryData();
    return send(res, 200, { app: 'Echo', platform: 'windows', name: state.name, version: '1.0', protocol: 1, songs: songs.length, playlists: playlists.length });
  }
  if (route === '/api/pair' && req.method === 'POST') {
    const ip = req.socket.remoteAddress ?? '';
    const attempt = pairAttempts.get(ip) ?? { count: 0, since: Date.now() };
    if (Date.now() - attempt.since > 60_000) { attempt.count = 0; attempt.since = Date.now(); }
    if (++attempt.count > 8) { pairAttempts.set(ip, attempt); return send(res, 429, { error: 'too_many_attempts' }); }
    pairAttempts.set(ip, attempt);
    const body = await readJSON(req);
    if (String(body.code ?? '').replace(/\D/g, '') !== state.code) return send(res, 403, { error: 'wrong_code' });
    const device: LinkDevice = { token: crypto.randomBytes(24).toString('hex'), name: String(body.device ?? 'Phone').slice(0, 60), pairedAt: Date.now(), lastSeen: Date.now() };
    state.devices = [...state.devices.filter((d) => d.name !== device.name), device];
    persist();
    bridge?.changed();
    return send(res, 200, { token: device.token, name: state.name });
  }

  const device = authorize(req, url);
  if (!device) return send(res, 401, { error: 'not_paired' });

  // MARK: Library
  if (route === '/api/library' && req.method === 'GET') {
    const { songs, playlists, favorites } = libraryData();
    return send(res, 200, {
      songs: songs.map(publicSong),
      playlists: playlists.filter((p) => !p.smart).map((p) => ({ id: p.id, name: p.name, songIds: p.songIds, updatedAt: p.updatedAt })),
      favorites: favorites.songs,
    });
  }
  const songRoute = route.match(/^\/api\/songs\/([\w-]+)\/(file|artwork|lyrics)$/);
  if (songRoute) {
    const song = libraryData().songs.find((s) => s.id === songRoute[1]);
    if (!song) return send(res, 404, { error: 'missing' });
    if (songRoute[2] === 'file' && req.method === 'GET') {
      const ext = path.extname(song.file).toLowerCase();
      return serveFile(req, res, song.file, AUDIO_TYPES[ext] ?? 'application/octet-stream', url.searchParams.get('download') ? safeFileName(`${song.artist} - ${song.title}`) + ext : undefined);
    }
    if (songRoute[2] === 'artwork' && req.method === 'GET') return serveFile(req, res, artworkPath(song.id, url.searchParams.get('size') === 'small' ? 'small' : 'large'), 'image/jpeg');
    if (songRoute[2] === 'artwork' && req.method === 'POST') {
      const data = await readBody(req, 15_000_000);
      if (!saveArtwork(song.id, data)) return send(res, 400, { error: 'not_an_image' });
      bridge?.apply({ type: 'artwork', id: song.id });
      return send(res, 200, { ok: true });
    }
    if (songRoute[2] === 'lyrics') return send(res, 200, { lyrics: song.lyrics ?? null, syncedLyrics: song.syncedLyrics ?? null, source: song.lyricsSource ?? null });
  }

  // MARK: Upload a song from the phone
  if (route === '/api/upload' && req.method === 'POST') {
    let meta: any = {};
    try { meta = JSON.parse(url.searchParams.get('meta') ?? '{}'); } catch { /* no metadata */ }
    const title = String(meta.title ?? '').trim();
    const artist = String(meta.artist ?? '').trim();
    const { songs } = libraryData();
    const existing = title && songs.find((s) => normalizeKey(s.title) === normalizeKey(title) && normalizeKey(s.artist) === normalizeKey(artist));
    if (existing) { req.resume(); return send(res, 200, { id: existing.id, duplicate: true }); }
    const ext = (path.extname(String(meta.fileName ?? '')) || '.mp3').toLowerCase().slice(0, 6);
    if (!AUDIO_TYPES[ext] && !['.wma', '.aif', '.aiff', '.webm', '.mp4'].includes(ext)) { req.resume(); return send(res, 400, { error: 'unsupported' }); }
    const target = uniquePath(musicFolder(), safeFileName(title ? `${artist || 'Unknown Artist'} - ${title}` : path.basename(String(meta.fileName ?? 'Echo'), ext)), ext);
    await new Promise<void>((resolve, reject) => {
      const out = fs.createWriteStream(target);
      req.pipe(out);
      out.on('finish', () => resolve());
      out.on('error', reject);
      req.on('error', reject);
    });
    // The phone already checked for duplicates by its own title and artist.
    const result = await importFiles([target], songs, undefined, { checkDuplicates: false });
    const song = result.added[0];
    if (!song) { fs.rmSync(target, { force: true }); return send(res, 409, { error: result.duplicates.length ? 'duplicate' : 'import_failed' }); }
    // The phone's own details win over the file's tags.
    if (title) song.title = title;
    if (artist) song.artist = artist;
    for (const key of ['album', 'albumArtist', 'genre', 'lyrics', 'syncedLyrics', 'lyricsSource'] as const) if (meta[key]) (song as any)[key] = String(meta[key]);
    if (meta.year) song.year = Number(meta.year) || undefined;
    if (meta.trackNumber) song.trackNumber = Number(meta.trackNumber) || undefined;
    song.source = { provider: 'file' };
    bridge?.addSongs([song]);
    if (meta.favorite) bridge?.apply({ type: 'favorites', ids: [song.id], on: true });
    return send(res, 200, { id: song.id, duplicate: false });
  }

  // MARK: Playlists and favorites from the phone
  if (route === '/api/playlists' && req.method === 'POST') {
    const body = await readJSON(req);
    const ids = resolveSongs(body.songs ?? []);
    bridge?.apply({ type: 'playlist', name: String(body.name ?? 'iPhone').slice(0, 120), songIds: ids, replace: !!body.replace });
    return send(res, 200, { matched: ids.length, total: (body.songs ?? []).length });
  }
  if (route === '/api/favorites' && req.method === 'POST') {
    const body = await readJSON(req);
    const ids = resolveSongs(body.songs ?? []);
    bridge?.apply({ type: 'favorites', ids, on: body.on !== false });
    return send(res, 200, { matched: ids.length });
  }

  // MARK: Playback
  if (route === '/api/player' && req.method === 'GET') return send(res, 200, player);
  if (route === '/api/player' && req.method === 'POST') {
    const body = await readJSON(req);
    if (body.action === 'handoff') {
      // Continue on this PC what the phone was playing.
      const ids = resolveSongs(body.songs ?? []);
      if (!ids.length) return send(res, 404, { error: 'no_matching_songs' });
      bridge?.command({ action: 'playSongs', ids, index: Math.min(ids.length - 1, Math.max(0, Number(body.index ?? 0))), position: Number(body.position ?? 0), play: body.playing !== false });
      return send(res, 200, { matched: ids.length });
    }
    bridge?.command(body);
    return send(res, 200, { ok: true });
  }
  if (route === '/api/events' && req.method === 'GET') {
    res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store', Connection: 'keep-alive', 'Access-Control-Allow-Origin': '*' });
    res.write(`data: ${JSON.stringify(player)}\n\n`);
    sseClients.add(res);
    const keepAlive = setInterval(() => res.write(': ping\n\n'), 20000);
    req.on('close', () => { clearInterval(keepAlive); sseClients.delete(res); });
    return;
  }
  return send(res, 404, { error: 'unknown' });
}

/** Phone songs are matched to PC songs by id first, then by title and artist. */
function resolveSongs(list: { id?: string; title?: string; artist?: string }[]): string[] {
  const { songs } = libraryData();
  const byId = new Map(songs.map((s) => [s.id, s]));
  const byKey = new Map(songs.map((s) => [`${normalizeKey(s.title)}|${normalizeKey(s.artist)}`, s]));
  const byTitle = new Map(songs.map((s) => [normalizeKey(s.title), s]));
  const out: string[] = [];
  for (const item of list) {
    const match = (item.id && byId.get(item.id)) || byKey.get(`${normalizeKey(item.title)}|${normalizeKey(item.artist)}`) || (!item.artist ? byTitle.get(normalizeKey(item.title)) : undefined);
    if (match && !out.includes(match.id)) out.push(match.id);
  }
  return out;
}
