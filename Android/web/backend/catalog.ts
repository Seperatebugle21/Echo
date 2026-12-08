import type { TrackCollection } from '../../../Windows/shared/types';
import * as ytm from '../../../Windows/electron/ytmusic';
import * as spotify from '../../../Windows/electron/spotify';
import * as ytdlp from './ytdlp';

/** A pasted link: Spotify, YouTube (Music) or anything else yt-dlp understands. Same rules as on Windows. */
export async function resolve(input: string): Promise<{ kind: 'spotify' | 'album' | 'playlist' | 'track'; collection: TrackCollection }> {
  const text = input.trim();
  if (spotify.parseSpotifyURL(text)) return { kind: 'spotify', collection: await spotify.resolve(text) };
  let url: URL | null = null;
  try { url = new URL(text); } catch { /* not a URL */ }
  if (url && /youtube\.com|youtu\.be/.test(url.hostname)) {
    const list = url.searchParams.get('list');
    const browse = url.pathname.match(/\/browse\/(MPRE[\w-]+)/)?.[1];
    if (browse) return { kind: 'album', collection: await ytm.album(browse) };
    if (list && !url.searchParams.get('v')) {
      if (list.startsWith('OLAK')) {
        const pl = await ytm.playlist(list);
        return { kind: 'album', collection: { ...pl, kind: 'album' } };
      }
      return { kind: 'playlist', collection: await ytm.playlist(list) };
    }
    const v = url.searchParams.get('v') ?? (url.hostname === 'youtu.be' ? url.pathname.slice(1) : url.pathname.match(/\/(shorts|embed|live)\/([\w-]{11})/)?.[2]);
    if (v) {
      const meta = await ytm.song(v);
      return { kind: 'track', collection: { title: meta?.title ?? '', tracks: meta ? [meta] : [{ provider: 'youtube', id: v, title: '', artist: '', artists: [], durationMS: 0 }], skipped: 0, kind: 'track' } };
    }
  }
  if (url) {
    const info = await ytdlp.probe(text);
    if (info.entries) return { kind: 'playlist', collection: { title: info.playlistTitle ?? '', tracks: info.entries.map((e) => ({ provider: 'youtube' as const, id: e.url, title: e.title, artist: e.artist, artists: [], durationMS: e.duration * 1000 })), skipped: 0, kind: 'playlist' } };
    return { kind: 'track', collection: { title: info.title, tracks: [{ provider: 'youtube', id: text, title: info.title, artist: info.artist, album: info.album, artists: [], artwork: info.thumbnail, durationMS: info.duration * 1000 }], skipped: 0, kind: 'track' } };
  }
  throw new Error('fetch_invalid_url');
}
