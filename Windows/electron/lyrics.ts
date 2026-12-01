import type { LyricsResult } from '../shared/types';
import { getJSON, getText, HttpError } from './net';
import * as store from './store';

// LRCLIB first (synced lyrics, no key), then Musixmatch (user token or API key) and Genius
// (public search without a token, or the official API with one). Synced lyrics win.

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

// MARK: Musixmatch user token, the way the Musixmatch iOS app and EeveeSpotify ask for lyrics.

const MXM_API = 'https://apic.musixmatch.com/ws/1.1/';
const MXM_APP_ID = 'mac-ios-v2.0';

export function extractMusixmatchToken(input: string): string | null {
  const text = input.trim();
  const debug = text.match(/\[UserToken\]:\s*([A-Za-z0-9]+)/);
  const token = debug ? debug[1] : text;
  return /^[A-Za-z0-9]{30,80}$/.test(token) ? token : null;
}

/** Asks Musixmatch for an anonymous user token, like EeveeSpotify's "request anonymous token". */
export async function requestMusixmatchToken(): Promise<string> {
  const json = await getJSON(`${MXM_API}token.get?app_id=${MXM_APP_ID}&format=json`, { timeout: 15000 });
  const status = json?.message?.header?.status_code;
  const token: unknown = json?.message?.body?.user_token;
  if (status !== 200 || typeof token !== 'string' || !extractMusixmatchToken(token) || /UPGRADEONLY/i.test(token)) {
    throw new Error('musixmatch_token_unavailable');
  }
  return token;
}

/** Musixmatch subtitles ([{ text, time: { total } }]) as LRC lines. */
export function musixmatchLRC(body: string): string | undefined {
  let lines: { text: string; time: { total: number } }[];
  try { lines = JSON.parse(body); } catch { return undefined; }
  if (!Array.isArray(lines) || !lines.some((l) => l?.text?.trim())) return undefined;
  return lines.map((l) => {
    const total = Math.max(0, Number(l.time?.total) || 0);
    const minutes = Math.floor(total / 60);
    const seconds = (total - minutes * 60).toFixed(2).padStart(5, '0');
    return `[${String(minutes).padStart(2, '0')}:${seconds}]${l.text ?? ''}`;
  }).join('\n');
}

const cleanMusixmatch = (body: string) => body.replace(/\n*\*{7}.*$/s, '').trim();

class InvalidTokenError extends Error {}

async function musixmatchMacro(q: Query, token: string): Promise<LyricsResult | null> {
  const p = new URLSearchParams({ format: 'json', subtitle_format: 'mxm', q_track: clean(q.title), q_artist: q.artist, app_id: MXM_APP_ID, usertoken: token });
  if (q.album) p.set('q_album', q.album);
  if (q.duration) p.set('q_duration', String(Math.round(q.duration)));
  let json: any;
  try { json = await getJSON(MXM_API + 'macro.subtitles.get?' + p, { timeout: 15000 }); }
  catch (e) { if (e instanceof HttpError && e.status === 401) throw new InvalidTokenError(); throw e; }
  if (json?.message?.header?.status_code === 401) throw new InvalidTokenError();
  const calls = json?.message?.body?.macro_calls;
  if (!calls) return null;
  const track = calls['matcher.track.get']?.message?.body?.track;
  if (!track && calls['matcher.track.get']?.message?.header?.status_code === 401) throw new InvalidTokenError();
  if (track) {
    if (track.instrumental === 1) return null;
    if (q.duration && track.track_length && Math.abs(track.track_length - q.duration) > 12) return null;
  }
  const url = typeof track?.track_share_url === 'string' && track.track_share_url.startsWith('https://') ? track.track_share_url : undefined;
  const subtitle = calls['track.subtitles.get']?.message?.body?.subtitle_list?.[0]?.subtitle;
  const synced = subtitle && !subtitle.restricted && typeof subtitle.subtitle_body === 'string' ? musixmatchLRC(subtitle.subtitle_body) : undefined;
  const lyrics = calls['track.lyrics.get']?.message?.body?.lyrics;
  let plain = lyrics && !lyrics.restricted && typeof lyrics.lyrics_body === 'string' ? cleanMusixmatch(lyrics.lyrics_body) || undefined : undefined;
  if (!plain && synced) plain = synced.replace(/^\[[^\]]*\]/gm, '').trim() || undefined;
  if (!synced && !plain) return null;
  return { synced, plain, source: 'Musixmatch', url };
}

/** A token that Echo generated itself is renewed once when Musixmatch stops accepting it. */
async function musixmatchWithToken(q: Query, token: string, generated: boolean): Promise<LyricsResult | null> {
  const session = store.load<{ source: string; token: string }>('musixmatch-session');
  const current = generated && session?.source === token ? session.token : token;
  try {
    return await musixmatchMacro(q, current);
  } catch (e) {
    if (!(e instanceof InvalidTokenError) || !generated) return null;
    const fresh = await requestMusixmatchToken().catch(() => null);
    if (!fresh) return null;
    store.save('musixmatch-session', { source: token, token: fresh });
    return musixmatchMacro(q, fresh).catch(() => null);
  }
}

async function musixmatch(q: Query, key: string): Promise<LyricsResult | null> {
  const p = new URLSearchParams({ q_track: clean(q.title), q_artist: q.artist, apikey: key });
  const match = await getJSON('https://api.musixmatch.com/ws/1.1/matcher.track.get?' + p);
  const id = match?.message?.body?.track?.track_id;
  if (!id) return null;
  const lyr = await getJSON(`https://api.musixmatch.com/ws/1.1/track.lyrics.get?track_id=${id}&apikey=${encodeURIComponent(key)}`);
  const body: string | undefined = lyr?.message?.body?.lyrics?.lyrics_body;
  if (!body) return null;
  return { plain: cleanMusixmatch(body), source: 'Musixmatch' };
}

async function genius(q: Query, token: string): Promise<LyricsResult | null> {
  const terms = encodeURIComponent(`${clean(q.title)} ${q.artist}`);
  // Without a token: the public search that genius.com itself uses. The lyrics still come from the song page.
  const hits: any[] = token
    ? (await getJSON('https://api.genius.com/search?q=' + terms, { headers: { Authorization: `Bearer ${token}` } }))?.response?.hits ?? []
    : ((await getJSON(`https://genius.com/api/search/song?per_page=5&q=${terms}`))?.response?.sections ?? []).flatMap((s: any) => s?.hits ?? []);
  const hit = hits.find((h: any) => h?.type === 'song' && /^https:\/\/genius\.com\//.test(h?.result?.url ?? ''))?.result;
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
  const userToken = typeof settings.musixmatchUserToken === 'string' ? extractMusixmatchToken(settings.musixmatchUserToken) : null;
  if (userToken) providers.push(() => musixmatchWithToken(q, userToken, !!settings.musixmatchTokenGenerated));
  if (settings.musixmatchApiKey) providers.push(() => musixmatch(q, settings.musixmatchApiKey));
  providers.push(() => genius(q, settings.geniusAccessToken ?? ''));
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
