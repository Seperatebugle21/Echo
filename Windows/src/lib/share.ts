import QRCode from 'qrcode';
import type { Song } from '../../shared/types';
import { albumGroups, artistGroups, fold, musicSongs, playlistSongs, useLibrary } from '../store/library';
import { api, on } from './bridge';
import { t } from '../i18n';

// Echo Share: playlists, songs, albums and artists from one Echo to another, on iPhone,
// Android or Windows. The same format as the iPhone app (Documentation/EchoShare.md):
//
//   echo://share?d=<base64url(raw DEFLATE(JSON))>
//
// The JSON holds the songs' titles and artists, so the other Echo can always download
// them through Fetch. While the share screen is open the files are also served on the
// local network, so on the same Wi-Fi they come over directly.

export type ShareKind = 'playlist' | 'song' | 'album' | 'artist';
export interface ShareTrack { t: string; a: string; l?: string; d?: number }
export interface ShareHost { a: string[]; p: number; k: string }
export interface SharePayload { v: number; k: ShareKind; n: string; s?: string; c: number; t: ShareTrack[]; h?: ShareHost }

export type ShareSubject =
  | { kind: 'playlist'; id: string }
  | { kind: 'song'; song: Song }
  | { kind: 'album'; id: string }
  | { kind: 'artist'; id: string };

export interface ResolvedSubject { kind: ShareKind; name: string; subtitle?: string; songs: Song[]; cover?: Song }

const SCHEME = 'echo://share?d=';
/** Longer links still work as links, but make QR codes too dense to scan well. */
const QR_LIMIT = 1500;

export function resolveSubject(subject: ShareSubject): ResolvedSubject {
  const lib = useLibrary.getState();
  const music = (songs: Song[]) => songs.filter((s) => !s.podcastEpisodeID);
  switch (subject.kind) {
    case 'playlist': {
      const playlist = lib.playlists.find((p) => p.id === subject.id);
      const songs = playlist ? music(playlistSongs(lib, playlist)) : [];
      return { kind: 'playlist', name: playlist ? (playlist.nameKey ? t(playlist.nameKey) : playlist.name) : '', songs, cover: songs.find((s) => s.artwork) };
    }
    case 'song': {
      const song = lib.byId.get(subject.song.id) ?? subject.song;
      return { kind: 'song', name: song.title, subtitle: song.artist, songs: [song], cover: song };
    }
    case 'album': {
      const album = albumGroups(lib).find((a) => a.id === subject.id);
      return { kind: 'album', name: album?.name ?? '', subtitle: album?.artist, songs: album?.songs ?? [], cover: album?.cover };
    }
    case 'artist': {
      const artist = artistGroups(lib).find((a) => a.id === subject.id);
      const songs = [...(artist?.songs ?? [])].sort((a, b) => (a.album ?? '').localeCompare(b.album ?? '') || a.title.localeCompare(b.title));
      return { kind: 'artist', name: artist?.name ?? '', songs, cover: artist?.cover };
    }
  }
}

export function payloadFor(subject: ResolvedSubject, songs: Song[], host?: ShareHost): SharePayload {
  const payload: SharePayload = {
    v: 1, k: subject.kind, n: subject.name, c: songs.length,
    t: songs.map((s) => (s.album ? { t: s.title, a: s.artist, l: s.album } : { t: s.title, a: s.artist })),
  };
  if (subject.subtitle) payload.s = subject.subtitle;
  if (host) payload.h = host;
  return payload;
}

// MARK: Links

function toBase64URL(bytes: Uint8Array): string {
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function fromBase64URL(value: string): Uint8Array {
  let b64 = value.replace(/-/g, '+').replace(/_/g, '/');
  b64 += '='.repeat((4 - (b64.length % 4)) % 4);
  const s = atob(b64);
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out;
}

async function pipe(bytes: Uint8Array, stream: CompressionStream | DecompressionStream): Promise<Uint8Array> {
  const piped = new Blob([bytes]).stream().pipeThrough(stream);
  return new Uint8Array(await new Response(piped).arrayBuffer());
}

export async function encode(payload: SharePayload): Promise<string> {
  const json = new TextEncoder().encode(JSON.stringify(payload));
  return toBase64URL(await pipe(json, new CompressionStream('deflate-raw')));
}

export async function linkFor(payload: SharePayload): Promise<string> {
  return SCHEME + (await encode(payload));
}

/** The payload trimmed until its link fits in a QR code; the rest comes from the sender on Wi-Fi. */
export async function qrLinkFor(payload: SharePayload): Promise<string> {
  let trimmed = payload;
  let link = await linkFor(trimmed);
  while (link.length > QR_LIMIT && trimmed.t.length) {
    const keep = Math.max(0, Math.min(trimmed.t.length - 1, Math.floor((trimmed.t.length * QR_LIMIT) / link.length)));
    trimmed = { ...trimmed, t: trimmed.t.slice(0, keep) };
    link = await linkFor(trimmed);
  }
  return link;
}

export async function decodeData(value: string): Promise<SharePayload | null> {
  try {
    const json = await pipe(fromBase64URL(value), new DecompressionStream('deflate-raw'));
    const payload = JSON.parse(new TextDecoder().decode(json)) as SharePayload;
    if (!payload || (payload.v ?? 1) > 1 || !['playlist', 'song', 'album', 'artist'].includes(payload.k) || !Array.isArray(payload.t)) return null;
    payload.t = payload.t.filter((x) => x && typeof x.t === 'string' && typeof x.a === 'string');
    payload.c = Math.max(payload.c ?? 0, payload.t.length);
    return payload;
  } catch {
    return null;
  }
}

/** An Echo share link somewhere in pasted or scanned text. */
export async function decodeText(text: string): Promise<SharePayload | null> {
  const match = text.match(/echo:\/\/share\/?\?(?:[^\s]*&)?d=([A-Za-z0-9_-]+)/i);
  return match ? decodeData(match[1]) : null;
}

export function hostURL(host: ShareHost, address: string, path: string): string {
  const name = address.includes(':') ? `[${address}]` : address;
  return `http://${name}:${host.p}/${host.k}/${path}`;
}

export function shareText(subject: ResolvedSubject, link: string | null): string {
  const lines = [subject.subtitle ? `${subject.name} · ${subject.subtitle}` : subject.name];
  if (subject.kind !== 'song') {
    lines.push('', ...subject.songs.slice(0, 200).map((s, i) => `${i + 1}. ${s.title} – ${s.artist}`));
    if (subject.songs.length > 200) lines.push('…');
  }
  if (link) lines.push('', t('share_open_in_echo'), link);
  return lines.join('\n');
}

export function qrImage(text: string): Promise<string> {
  return QRCode.toDataURL(text, { errorCorrectionLevel: 'L', margin: 1, width: 720, color: { dark: '#000000', light: '#ffffff' } });
}

export function randomCode(): string {
  const n = crypto.getRandomValues(new Uint32Array(1))[0] % 1_000_000;
  return String(n).padStart(6, '0');
}

export const trackKey = (title: string, artist: string) => `${fold(title)}|${fold(artist)}`;

/** Songs in this library by title and artist, for shared songs that are already here. */
export function libraryIndex(): Map<string, Song> {
  const index = new Map<string, Song>();
  for (const song of musicSongs(useLibrary.getState())) {
    const k = trackKey(song.title, song.artist);
    if (!index.has(k)) index.set(k, song);
  }
  return index;
}

/** Files that can be served from this device: local files, not streams. */
export function servable(song: Song): boolean {
  return !!song.file && !/^https?:|^content:/i.test(song.file);
}

export function extension(file: string): string {
  const m = file.match(/\.([A-Za-z0-9]{1,5})$/);
  return m ? m[1].toLowerCase() : 'mp3';
}

// MARK: Incoming links (the camera scanned Echo's QR code, or a link was opened)

export function installShareInbox(open: (payload: SharePayload) => void): void {
  const handle = async (url: string | null) => {
    if (!url) return;
    const payload = await decodeText(url);
    if (payload) open(payload);
  };
  void api.share.pending().then(handle).catch(() => {});
  on('share:link', (url: string) => void handle(url));
}
