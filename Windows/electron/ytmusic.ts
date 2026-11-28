import type { ArtistPage, CatalogResults, OnlineAlbum, OnlineArtist, OnlineTrack, TrackCollection } from '../shared/types';
import { BROWSER_UA, request } from './net';

// Public YouTube Music metadata (the same InnerTube requests the iOS app makes).
// No account, no stream URLs: audio is always downloaded through yt-dlp.

type Json = any;
let clientVersion = '1.20260930.01.00';
let visitorData: string | undefined;
let contextLoaded = false;

async function loadContext(): Promise<void> {
  if (contextLoaded) return;
  try {
    const response = await request('https://music.youtube.com/', { timeout: 15000 });
    if (response.ok) {
      const html = await response.text();
      const config = (key: string) => html.match(new RegExp(`"${key}"\\s*:\\s*"([^"]+)"`))?.[1];
      clientVersion = config('INNERTUBE_CLIENT_VERSION') ?? clientVersion;
      visitorData = config('VISITOR_DATA');
    }
  } catch { /* a consent page does not prevent public API requests */ }
  contextLoaded = true;
}

export async function innertube(endpoint: string, body: Record<string, unknown>): Promise<Json> {
  await loadContext();
  const client: Record<string, unknown> = { clientName: 'WEB_REMIX', clientVersion, hl: 'en', gl: 'BE' };
  if (visitorData) client.visitorData = visitorData;
  const headers: Record<string, string> = {
    'Content-Type': 'application/json', 'User-Agent': BROWSER_UA,
    Origin: 'https://music.youtube.com', Referer: 'https://music.youtube.com/',
    'X-YouTube-Client-Name': '67', 'X-YouTube-Client-Version': clientVersion,
  };
  if (visitorData) headers['X-Goog-Visitor-Id'] = visitorData;
  const response = await request(`https://music.youtube.com/youtubei/v1/${endpoint}?prettyPrint=false`, {
    method: 'POST', headers, body: JSON.stringify({ ...body, context: { client, user: {} } }), timeout: 30000,
  });
  if (!response.ok) throw new Error(response.status === 403 || response.status === 404 ? 'catalog_unavailable' : 'catalog_network');
  const root = await response.json();
  if (root?.error) throw new Error('catalog_unavailable');
  return root;
}

// MARK: JSON helpers (ported from YouTubeMusicJSON)

export function nodes(key: string, value: Json): Json[] {
  if (Array.isArray(value)) return value.flatMap((v) => nodes(key, v));
  if (value && typeof value === 'object') {
    if (value[key] && typeof value[key] === 'object' && !Array.isArray(value[key])) return [value[key]];
    return Object.keys(value).sort().flatMap((k) => nodes(key, value[k]));
  }
  return [];
}

export function text(value: Json): string {
  if (typeof value === 'string') return value;
  if (!value || typeof value !== 'object') return '';
  if (typeof value.simpleText === 'string') return value.simpleText;
  return (Array.isArray(value.runs) ? value.runs : []).map((r: Json) => (typeof r.text === 'string' ? r.text : '')).join('');
}

export function artwork(value: Json): string | undefined {
  const all: Json[] = [];
  const walk = (v: Json) => {
    if (Array.isArray(v)) v.forEach(walk);
    else if (v && typeof v === 'object') {
      if (Array.isArray(v.thumbnails)) all.push(...v.thumbnails);
      else Object.keys(v).sort().forEach((k) => walk(v[k]));
    }
  };
  walk(value);
  const best = all.reduce<Json>((a, b) => ((b?.width ?? 0) > (a?.width ?? -1) ? b : a), null);
  const raw: string | undefined = best?.url;
  if (!raw) return undefined;
  return upscale(raw.startsWith('//') ? 'https:' + raw : raw);
}

/** Google image URLs carry their size (=w120-h120); ask for a large square instead. */
export function upscale(url: string, size = 1200): string {
  if (/googleusercontent\.com|ggpht\.com/.test(url)) return url.replace(/=w\d+-h\d+.*$/, `=w${size}-h${size}-l90-rj`).replace(/=s\d+.*$/, `=s${size}`);
  if (/i\.ytimg\.com\/vi\//.test(url)) return url.replace(/\/(default|mqdefault|hqdefault|sddefault)\.jpg.*/, '/hqdefault.jpg');
  return url;
}

export function header(root: Json): Json {
  const keys = ['musicResponsiveHeaderRenderer', 'musicDetailHeaderRenderer', 'musicImmersiveHeaderRenderer', 'musicVisualHeaderRenderer', 'musicHeaderRenderer'];
  for (const k of keys) { const r = root?.header ? nodes(k, root.header)[0] : undefined; if (r) return r; }
  for (const k of keys) { const r = nodes(k, root)[0]; if (r) return r; }
  return {};
}

export function artists(root: Json): OnlineArtist[] {
  const out: OnlineArtist[] = [];
  const walk = (v: Json) => {
    if (Array.isArray(v)) return v.forEach(walk);
    if (!v || typeof v !== 'object') return;
    if (typeof v.text === 'string') {
      const endpoint = nodes('browseEndpoint', v)[0];
      const id: string | undefined = endpoint?.browseId;
      if (id?.startsWith('UC')) { out.push({ provider: 'youtubeMusic', id, name: v.text }); return; }
    }
    Object.keys(v).sort().filter((k) => !['menu', 'buttons', 'overlay', 'thumbnailOverlay'].includes(k)).forEach((k) => walk(v[k]));
  };
  walk(root);
  const seen = new Set<string>();
  return out.filter((a) => !seen.has(a.id) && !!seen.add(a.id));
}

export function parseDuration(length: string): number {
  const parts = length.split(':');
  const nums = parts.map((p) => Number(p));
  if (parts.length < 2 || parts.length > 3 || nums.some((n) => !Number.isInteger(n) || n < 0) || nums.slice(1).some((n) => n >= 60)) return 0;
  return nums.reduce((a, b) => a * 60 + b, 0) * 1000;
}

export function track(row: Json, fallbackArtists: OnlineArtist[] = [], album?: string): OnlineTrack | null {
  if (row?.isPlayable === false) return null;
  const watch = nodes('watchEndpoint', row)[0];
  const id: string | undefined = row.videoId ?? row.playlistItemData?.videoId ?? watch?.videoId;
  if (!id) return null;
  const columns = nodes('musicResponsiveListItemFlexColumnRenderer', row);
  const title = text(row.title) || text(columns[0]?.text);
  if (!title) return null;
  let credits = artists(row);
  if (!credits.length) credits = fallbackArtists;
  const subtitle = text(row.longBylineText) || text(columns[1]?.text);
  const albumColumn = columns.find((c: Json) => nodes('browseEndpoint', c).some((e: Json) => String(e.browseId ?? '').startsWith('MPRE')));
  const length = text(row.lengthText) || text(nodes('musicResponsiveListItemFixedColumnRenderer', row)[0]?.text);
  const videoType = nodes('watchEndpointMusicConfig', row)[0]?.musicVideoType as string | undefined;
  return {
    provider: 'youtubeMusic', id, title, artists: credits,
    artist: credits.length ? credits.map((a) => a.name).join(', ') : subtitle.split(' • ')[0] ?? subtitle,
    album: album ?? (albumColumn ? text(albumColumn.text) : undefined),
    artwork: artwork(row.thumbnail ?? row), durationMS: parseDuration(length),
    isVideo: videoType ? videoType !== 'MUSIC_VIDEO_TYPE_ATV' : undefined,
  };
}

export function searchResults(root: Json): CatalogResults {
  const result: CatalogResults = { tracks: [], albums: [], artists: [], videos: [] };
  const rows = [...nodes('musicResponsiveListItemRenderer', root), ...nodes('musicTwoRowItemRenderer', root), ...nodes('musicCardShelfRenderer', root)];
  for (const row of rows) {
    const columns = nodes('musicResponsiveListItemFlexColumnRenderer', row);
    const title = text(row.title) || text(columns[0]?.text);
    if (!title) continue;
    const navigation = row.navigationEndpoint ?? columns[0]?.text ?? row.title;
    const id: string | undefined = nodes('browseEndpoint', navigation)[0]?.browseId;
    if (id?.startsWith('UC')) result.artists.push({ provider: 'youtubeMusic', id, name: title, artwork: artwork(row) });
    else if (id?.startsWith('MPRE')) {
      const credits = artists(row);
      const sub = text(row.subtitle) || text(columns[1]?.text);
      result.albums.push({ provider: 'youtubeMusic', id, title, artist: credits.map((a) => a.name).join(', '), artists: credits, artwork: artwork(row), year: sub.match(/\b(19|20)\d{2}\b/)?.[0] });
    } else {
      const t = track(row);
      if (t) (t.isVideo ? result.videos : result.tracks).push(t);
    }
  }
  const unique = <T extends { id: string }>(list: T[]) => { const s = new Set<string>(); return list.filter((x) => !s.has(x.id) && !!s.add(x.id)); };
  return { tracks: unique(result.tracks), albums: unique(result.albums), artists: unique(result.artists), videos: unique(result.videos) };
}

export function continuation(root: Json): string | undefined {
  for (const key of ['nextContinuationData', 'reloadContinuationData', 'continuationCommand']) {
    const value = nodes(key, root)[0]?.[key === 'continuationCommand' ? 'token' : 'continuation'];
    if (typeof value === 'string') return value;
  }
  return undefined;
}

export function trackPage(root: Json, fallbackArtists: OnlineArtist[] = [], album?: string) {
  let containers: Json[] = [];
  for (const key of ['musicPlaylistShelfRenderer', 'musicPlaylistShelfContinuation', 'musicShelfContinuation', 'appendContinuationItemsAction']) {
    containers = nodes(key, root);
    if (containers.length) break;
  }
  if (!containers.length) containers = nodes('musicShelfRenderer', root);
  if (!containers.length) return { tracks: [] as OnlineTrack[], skipped: 0, continuation: undefined as string | undefined, recognized: false };
  const tracks: OnlineTrack[] = [];
  let skipped = 0;
  for (const container of containers) {
    for (const row of nodes('musicResponsiveListItemRenderer', container)) {
      const t = track(row, fallbackArtists, album);
      if (t) tracks.push(t); else skipped++;
    }
  }
  return { tracks, skipped, continuation: continuation(containers), recognized: true };
}

export function albumsIn(root: Json, artist?: OnlineArtist): OnlineAlbum[] {
  return nodes('musicTwoRowItemRenderer', root).flatMap((row: Json) => {
    const id: string | undefined = nodes('browseEndpoint', row.navigationEndpoint)[0]?.browseId;
    const title = text(row.title);
    if (!id?.startsWith('MPRE') || !title) return [];
    const subtitle = text(row.subtitle);
    const credits = artists(row);
    const albumArtists = credits.length ? credits : artist ? [artist] : [];
    return [{ provider: 'youtubeMusic' as const, id, title, artist: albumArtists.map((a) => a.name).join(', '), artists: albumArtists, artwork: artwork(row), year: subtitle.match(/\b(19|20)\d{2}\b/)?.[0] }];
  });
}

// MARK: Requests

export async function search(query: string): Promise<CatalogResults> {
  const q = query.trim();
  if (!q) return { tracks: [], albums: [], artists: [], videos: [] };
  // Songs filter first (clean audio tracks), then the general search for albums/artists.
  const [songs, general] = await Promise.allSettled([
    innertube('search', { query: q, params: 'EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D' }),
    innertube('search', { query: q }),
  ]);
  if (songs.status === 'rejected' && general.status === 'rejected') throw songs.reason;
  const a = songs.status === 'fulfilled' ? searchResults(songs.value) : { tracks: [], albums: [], artists: [], videos: [] };
  const b = general.status === 'fulfilled' ? searchResults(general.value) : { tracks: [], albums: [], artists: [], videos: [] };
  const seen = new Set(a.tracks.map((t) => t.id));
  return {
    tracks: [...a.tracks, ...b.tracks.filter((t) => !seen.has(t.id))],
    albums: b.albums, artists: b.artists, videos: b.videos,
  };
}

export async function album(id: string): Promise<TrackCollection> {
  const root = await innertube('browse', { browseId: id });
  const h = header(root);
  const credits = artists(h);
  const title = text(h.title);
  let page = trackPage(root, credits, title);
  if (!page.recognized) throw new Error('catalog_malformed');
  const result: TrackCollection = { title, artwork: artwork(h), artist: credits.map((a) => a.name).join(', '), tracks: page.tracks, skipped: page.skipped, kind: 'album' };
  const seen = new Set<string>();
  while (page.continuation && !seen.has(page.continuation)) {
    seen.add(page.continuation);
    page = trackPage(await innertube('browse', { continuation: page.continuation }), credits, title);
    result.tracks.push(...page.tracks);
    result.skipped += page.skipped;
  }
  const yearText = text(h.subtitle);
  const year = yearText.match(/\b(19|20)\d{2}\b/)?.[0];
  for (const t of result.tracks) { t.artwork = t.artwork ?? result.artwork; t.year = year; t.album = title; }
  // Album rows often carry a tiny thumbnail; the header has the large cover.
  if (result.artwork) for (const t of result.tracks) t.artwork = result.artwork;
  return result;
}

export async function playlist(id: string): Promise<TrackCollection> {
  const browseId = id.startsWith('VL') ? id : 'VL' + id;
  const root = await innertube('browse', { browseId });
  const h = header(root);
  let page = trackPage(root);
  if (!page.recognized) throw new Error('catalog_malformed');
  const result: TrackCollection = { title: text(h.title) || 'Playlist', artwork: artwork(h), tracks: page.tracks, skipped: page.skipped, kind: 'playlist' };
  const seen = new Set<string>();
  while (page.continuation && !seen.has(page.continuation) && result.tracks.length < 2000) {
    seen.add(page.continuation);
    page = trackPage(await innertube('browse', { continuation: page.continuation }));
    result.tracks.push(...page.tracks);
    result.skipped += page.skipped;
  }
  return result;
}

export async function song(id: string): Promise<OnlineTrack | null> {
  try {
    const root = await innertube('next', { videoId: id });
    const row = nodes('playlistPanelVideoRenderer', root).find((r: Json) => r.videoId === id);
    const t = row ? track(row) : null;
    if (t) return t;
  } catch { /* fall back below */ }
  try {
    const root = await innertube('player', { videoId: id });
    const d = root?.videoDetails;
    if (d?.title) return { provider: 'youtubeMusic', id, title: d.title, artist: d.author ?? '', artists: [], artwork: artwork(d), durationMS: Number(d.lengthSeconds ?? 0) * 1000 };
  } catch { /* ignore */ }
  return null;
}

export async function artistPage(id: string): Promise<ArtistPage> {
  const root = await innertube('browse', { browseId: id });
  const h = header(root);
  const artist: OnlineArtist = { provider: 'youtubeMusic', id, name: text(h.title), artwork: artwork(h) };
  const shelves = nodes('musicCarouselShelfRenderer', root);
  const albums: OnlineAlbum[] = [];
  const singles: OnlineAlbum[] = [];
  for (const shelf of shelves) {
    const title = text(nodes('musicCarouselShelfBasicHeaderRenderer', shelf)[0]?.title).toLowerCase();
    const found = albumsIn(shelf, artist);
    if (!found.length) continue;
    // "More" opens the full discography.
    const endpoint = nodes('browseEndpoint', shelf.header).find((e: Json) => e.params);
    let all = found;
    if (endpoint?.browseId) {
      try { all = albumsIn(await innertube('browse', { browseId: endpoint.browseId, params: endpoint.params }), artist); } catch { /* keep the shelf */ }
    }
    if (/single|ep/.test(title)) singles.push(...all); else if (/album/.test(title)) albums.push(...all);
  }
  const topSongs = (nodes('musicShelfRenderer', root)[0] ? trackPage({ musicShelfRenderer: nodes('musicShelfRenderer', root)[0] }).tracks : []).slice(0, 10);
  const uniq = (l: OnlineAlbum[]) => { const s = new Set<string>(); return l.filter((a) => !s.has(a.id) && !!s.add(a.id)); };
  return { artist, albums: uniq(albums), singles: uniq(singles), topSongs };
}

/** Finds the best YouTube Music song for a title/artist/duration (Spotify transfers, quick downloads). */
export async function bestMatch(title: string, artist: string, durationMS?: number): Promise<OnlineTrack | null> {
  const results = await search(`${artist} ${title}`);
  const candidates = [...results.tracks, ...results.videos];
  if (!candidates.length) return null;
  const norm = (s: string) => s.normalize('NFKD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/\(.*?\)|\[.*?\]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();
  const wantTitle = norm(title);
  const wantArtist = norm(artist.split(',')[0]);
  let best: OnlineTrack | null = null;
  let bestScore = -Infinity;
  for (const [index, c] of candidates.entries()) {
    let score = -index * 0.5;
    const ct = norm(c.title);
    if (ct === wantTitle) score += 10; else if (ct.includes(wantTitle) || wantTitle.includes(ct)) score += 5;
    if (norm(c.artist).includes(wantArtist)) score += 6;
    if (durationMS && c.durationMS) score -= Math.min(10, Math.abs(c.durationMS - durationMS) / 4000);
    if (c.isVideo) score -= 2;
    if (/\b(live|remix|cover|karaoke|instrumental|sped up|slowed)\b/.test(ct) && !/\b(live|remix|cover|karaoke|instrumental|sped up|slowed)\b/.test(wantTitle)) score -= 6;
    if (score > bestScore) { bestScore = score; best = c; }
  }
  return best;
}
