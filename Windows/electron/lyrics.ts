import type { LyricsResult } from '../shared/types';
import { getJSON, getText } from './net';
import * as store from './store';

// LRCLIB first (synced lyrics, no key), then Musixmatch and Genius when keys are set.

interface Query { title: string; artist: string; album?: string; duration?: number }

const clean = (s: string) => s.replace(/\s*[([](feat|ft|with|official|lyrics|audio|video|remaster)[^)\]]*[)\]]/gi, '').trim();

async function lrclib(q: Query): Promise<LyricsResult | null> {
  const base = 'https://lrclib.net/api/';
  const params = new URLSearchParams({ track_name: clean(q.title), artist_name: q.artist.split(',')[0].trim() });
  if (q.album) params.set('album_name', q.album);
  if (q.duration) params.set('duration', String(Math.round(q.duration)));
  const headers = { 'Lrclib-Client': 'Echo for Windows (https://github.com/Seperatebugle21/Echo)' };
  try {
    const exact = await getJSON(base + 'get?' + params, { headers, timeout: 12000 });
    if (exact?.syncedLyrics || exact?.plainLyrics) return { synced: exact.syncedLyrics ?? undefined, plain: exact.plainLyrics ?? undefined, source: 'LRCLIB' };
  } catch { /* fall through to search */ }
  const search = new URLSearchParams({ track_name: clean(q.title), artist_name: q.artist.split(',')[0].trim() });
  const list: any[] = await getJSON(base + 'search?' + search, { headers, timeout: 12000 }).catch(() => []);
  if (!Array.isArray(list) || !list.length) return null;
  const ranked = list
    .filter((r) => r.syncedLyrics || r.plainLyrics)
    .sort((a, b) => {
      const da = q.duration ? Math.abs((a.duration ?? 0) - q.duration) : 0;
      const db = q.duration ? Math.abs((b.duration ?? 0) - q.duration) : 0;
      return (b.syncedLyrics ? 1 : 0) - (a.syncedLyrics ? 1 : 0) || da - db;
    });
  const best = ranked[0];
  if (!best || (q.duration && Math.abs((best.duration ?? q.duration) - q.duration) > 12)) return null;
  return { synced: best.syncedLyrics ?? undefined, plain: best.plainLyrics ?? undefined, source: 'LRCLIB' };
}

async function musixmatch(q: Query, key: string): Promise<LyricsResult | null> {
  const p = new URLSearchParams({ q_track: clean(q.title), q_artist: q.artist, apikey: key });
  const match = await getJSON('https://api.musixmatch.com/ws/1.1/matcher.track.get?' + p);
  const id = match?.message?.body?.track?.track_id;
  if (!id) return null;
  const lyr = await getJSON(`https://api.musixmatch.com/ws/1.1/track.lyrics.get?track_id=${id}&apikey=${encodeURIComponent(key)}`);
  const body: string | undefined = lyr?.message?.body?.lyrics?.lyrics_body;
  if (!body) return null;
  return { plain: body.replace(/\*{7}.*$/s, '').trim(), source: 'Musixmatch' };
}

async function genius(q: Query, token: string): Promise<LyricsResult | null> {
  const search = await getJSON('https://api.genius.com/search?q=' + encodeURIComponent(`${clean(q.title)} ${q.artist}`), { headers: { Authorization: `Bearer ${token}` } });
  const hit = (search?.response?.hits ?? []).find((h: any) => h.type === 'song')?.result;
  if (!hit?.url) return null;
  const html = await getText(hit.url);
  const parts = [...html.matchAll(/<div[^>]+data-lyrics-container="true"[^>]*>([\s\S]*?)<\/div>(?=\s*<(?:div|\/div)[^>]*>)/g)].map((m) => m[1]);
  if (!parts.length) return null;
  const decode = (s: string) => s.replace(/<br\s*\/?>/gi, '\n').replace(/<[^>]+>/g, '')
    .replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#x27;|&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>');
  const plain = parts.map(decode).join('\n').replace(/\n{3,}/g, '\n\n').trim();
  return plain ? { plain, source: 'Genius', url: hit.url } : null;
}

export async function find(q: Query): Promise<LyricsResult | null> {
  const settings = store.load<Record<string, any>>('settings') ?? {};
  const providers: (() => Promise<LyricsResult | null>)[] = [() => lrclib(q)];
  if (settings.musixmatchApiKey) providers.push(() => musixmatch(q, settings.musixmatchApiKey));
  if (settings.geniusAccessToken) providers.push(() => genius(q, settings.geniusAccessToken));
  let plainFallback: LyricsResult | null = null;
  for (const provider of providers) {
    try {
      const result = await provider();
      if (result?.synced) return result;
      if (result?.plain && !plainFallback) plainFallback = result;
    } catch { /* try the next provider */ }
  }
  return plainFallback;
}
