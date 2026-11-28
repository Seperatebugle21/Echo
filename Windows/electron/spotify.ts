import type { OnlineTrack, TrackCollection } from '../shared/types';
import { getJSON, getText } from './net';

// Public Spotify links (playlist, album, track) without signing in: the embed page
// carries the track list. Audio is never taken from Spotify; Fetch finds it on YouTube Music.

export function parseSpotifyURL(input: string): { type: 'playlist' | 'album' | 'track'; id: string } | null {
  const s = input.trim();
  const uri = s.match(/^spotify:(playlist|album|track):([A-Za-z0-9]+)/);
  if (uri) return { type: uri[1] as any, id: uri[2] };
  try {
    const url = new URL(s);
    if (!/(^|\.)spotify\.com$/.test(url.hostname)) return null;
    const parts = url.pathname.split('/').filter(Boolean).filter((p) => !/^intl-/.test(p) && p !== 'embed');
    const i = parts.findIndex((p) => ['playlist', 'album', 'track'].includes(p));
    if (i >= 0 && parts[i + 1]) return { type: parts[i] as any, id: parts[i + 1] };
  } catch { /* not a URL */ }
  return null;
}

async function embed(type: string, id: string): Promise<any> {
  const html = await getText(`https://open.spotify.com/embed/${type}/${id}`, { timeout: 20000 });
  const match = html.match(/<script id="__NEXT_DATA__"[^>]*>([\s\S]+?)<\/script>/);
  if (!match) throw new Error('spotify_metadata_not_found');
  return JSON.parse(match[1]);
}

function entityOf(json: any): any {
  return json?.props?.pageProps?.state?.data?.entity ?? json?.props?.pageProps?.entity ?? null;
}

function cover(entity: any): string | undefined {
  const sources: any[] = entity?.coverArt?.sources ?? entity?.visualIdentity?.image ?? entity?.images ?? [];
  const best = [...sources].sort((a, b) => (b.width ?? b.maxWidth ?? 0) - (a.width ?? a.maxWidth ?? 0))[0];
  return best?.url;
}

function toTrack(item: any, fallbackArtwork?: string, album?: string): OnlineTrack | null {
  const id = String(item.uri ?? item.id ?? '').split(':').pop();
  const title = item.title ?? item.name;
  if (!id || !title) return null;
  const artistText: string = item.subtitle ?? (item.artists ?? []).map((a: any) => a.name).join(', ');
  return {
    provider: 'spotify', id, title, artist: artistText.replace(/ /g, ' '),
    artists: (artistText.split(/,\s*/)).filter(Boolean).map((name) => ({ provider: 'spotify' as const, id: name, name })),
    album, artwork: cover(item) ?? fallbackArtwork, durationMS: item.duration ?? item.duration_ms ?? 0,
  };
}

export async function resolve(url: string): Promise<TrackCollection> {
  const parsed = parseSpotifyURL(url);
  if (!parsed) throw new Error('spotify_invalid_url');
  const json = await embed(parsed.type, parsed.id);
  const entity = entityOf(json);
  if (!entity) throw new Error('spotify_metadata_not_found');
  const artwork = cover(entity);
  const title: string = entity.name ?? entity.title ?? 'Spotify';
  if (parsed.type === 'track') {
    const t = toTrack(entity, artwork);
    if (!t) throw new Error('spotify_metadata_not_found');
    t.album = entity.albumName ?? entity.album?.name;
    return { title: t.title, artwork, tracks: [t], skipped: 0, kind: 'track', artist: t.artist };
  }
  const album = parsed.type === 'album' ? title : undefined;
  let tracks = (entity.trackList ?? []).map((i: any) => toTrack(i, parsed.type === 'album' ? artwork : undefined, album)).filter(Boolean) as OnlineTrack[];
  // The embed shows the first 100 tracks; the anonymous web token pages through the rest.
  const token = json?.props?.pageProps?.state?.settings?.session?.accessToken;
  if (parsed.type === 'playlist' && token && tracks.length >= 100) {
    try {
      const all: OnlineTrack[] = [];
      let next: string | null = `https://api.spotify.com/v1/playlists/${parsed.id}/tracks?limit=100&offset=0`;
      while (next && all.length < 5000) {
        const page: any = await getJSON(next, { headers: { Authorization: `Bearer ${token}` } });
        for (const row of page.items ?? []) {
          const t = row.track;
          if (!t?.id) continue;
          all.push({ provider: 'spotify', id: t.id, title: t.name, artist: (t.artists ?? []).map((a: any) => a.name).join(', '),
            artists: (t.artists ?? []).map((a: any) => ({ provider: 'spotify', id: a.id, name: a.name })), album: t.album?.name,
            artwork: t.album?.images?.[0]?.url, durationMS: t.duration_ms ?? 0, year: t.album?.release_date?.slice(0, 4) });
        }
        next = page.next;
      }
      if (all.length > tracks.length) tracks = all;
    } catch { /* keep the first 100 */ }
  }
  // Playlist embeds have no per-track covers; take them from each track's own embed (small batches).
  if (parsed.type === 'playlist') {
    const missing = tracks.filter((t) => !t.artwork).slice(0, 400);
    for (let i = 0; i < missing.length; i += 6) {
      await Promise.all(missing.slice(i, i + 6).map(async (t) => {
        try {
          const e = entityOf(await embed('track', t.id));
          t.artwork = cover(e) ?? artwork;
          t.album = t.album ?? e?.albumName;
        } catch { t.artwork = artwork; }
      }));
    }
  }
  if (!tracks.length) throw new Error('spotify_empty_playlist');
  return { title, artwork, tracks, skipped: 0, kind: parsed.type, artist: entity.subtitle };
}
