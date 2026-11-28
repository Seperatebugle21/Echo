import { XMLParser } from 'fast-xml-parser';
import fs from 'node:fs';
import path from 'node:path';
import type { PodcastEpisode, PodcastFeed, PodcastShow } from '../shared/types';
import { dirs, safeFileName } from './paths';
import { getJSON, getText, request } from './net';

// Apple's public podcast directory for discovery, the publisher's RSS feed for episodes.

const parser = new XMLParser({ ignoreAttributes: false, attributeNamePrefix: '@', textNodeName: '#text', processEntities: true, htmlEntities: true, isArray: (name) => ['item', 'podcast:transcript', 'itunes:category'].includes(name) });

function itunesShow(item: any): PodcastShow | null {
  if (!item?.collectionId || !item.feedUrl || !/^https?:/.test(item.feedUrl)) return null;
  return { id: String(item.collectionId), title: item.collectionName ?? item.trackName, author: item.artistName ?? '', artwork: item.artworkUrl600 ?? item.artworkUrl100, feedUrl: item.feedUrl, genre: item.primaryGenreName, episodeCount: item.trackCount };
}

export async function search(term: string, country: string): Promise<PodcastShow[]> {
  const p = new URLSearchParams({ term, media: 'podcast', entity: 'podcast', country, limit: '50' });
  const json = await getJSON('https://itunes.apple.com/search?' + p);
  const seen = new Set<string>();
  return (json.results ?? []).map(itunesShow).filter((s: PodcastShow | null): s is PodcastShow => !!s && !seen.has(s.id) && !!seen.add(s.id));
}

export async function top(country: string): Promise<PodcastShow[]> {
  // The charts list ids only; one lookup request returns their feeds.
  const chart = await getJSON(`https://itunes.apple.com/${country}/rss/toppodcasts/limit=40/json`);
  const ids: string[] = (chart?.feed?.entry ?? []).map((e: any) => e?.id?.attributes?.['im:id']).filter(Boolean);
  if (!ids.length) return [];
  const lookup = await getJSON(`https://itunes.apple.com/lookup?id=${ids.join(',')}&country=${country}`);
  const byId = new Map<string, PodcastShow>();
  for (const r of lookup.results ?? []) { const s = itunesShow(r); if (s) byId.set(s.id, s); }
  return ids.map((id) => byId.get(id)).filter((s): s is PodcastShow => !!s);
}

function str(v: any): string {
  if (v == null) return '';
  if (typeof v === 'string' || typeof v === 'number') return String(v);
  if (Array.isArray(v)) return str(v[0]);
  return str(v['#text'] ?? '');
}

export function plainText(html: string): string {
  return html.replace(/<br\s*\/?>|<\/p>/gi, '\n').replace(/<[^>]+>/g, '').replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&')
    .replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/\n{3,}/g, '\n\n').trim();
}

function duration(v: string): number {
  if (!v) return 0;
  if (/^\d+$/.test(v)) return Number(v);
  return v.split(':').map(Number).reduce((a, b) => a * 60 + (b || 0), 0);
}

export async function feed(show: PodcastShow): Promise<PodcastFeed> {
  const xml = await getText(show.feedUrl, { timeout: 30000 });
  const doc = parser.parse(xml);
  const channel = doc?.rss?.channel ?? doc?.feed;
  if (!channel) throw new Error('podcasts_invalid_feed');
  const image = channel['itunes:image']?.['@href'] ?? str(channel.image?.url) ?? show.artwork;
  const updated: PodcastShow = {
    ...show,
    title: str(channel.title) || show.title,
    author: str(channel['itunes:author']) || show.author,
    artwork: show.artwork ?? image,
    description: plainText(str(channel.description) || str(channel['itunes:summary'])),
  };
  const episodes: PodcastEpisode[] = [];
  for (const item of channel.item ?? []) {
    const enclosure = Array.isArray(item.enclosure) ? item.enclosure[0] : item.enclosure;
    const audio = enclosure?.['@url'];
    if (!audio || !/^https?:/.test(audio)) continue;
    if (enclosure?.['@type'] && /video/.test(enclosure['@type'])) continue;
    const guid = str(item.guid) || audio;
    const transcript = (item['podcast:transcript'] ?? []).find((t: any) => /vtt|srt|json|html|plain/.test(t['@type'] ?? '')) ?? (item['podcast:transcript'] ?? [])[0];
    episodes.push({
      id: `${show.id}:${guid}`, showId: show.id, title: str(item.title),
      description: plainText(str(item['content:encoded']) || str(item.description) || str(item['itunes:summary'])),
      published: Date.parse(str(item.pubDate)) || 0, duration: duration(str(item['itunes:duration'])),
      audioUrl: audio, artwork: item['itunes:image']?.['@href'], transcriptUrl: transcript?.['@url'], transcriptType: transcript?.['@type'],
    });
  }
  episodes.sort((a, b) => b.published - a.published);
  return { show: updated, episodes };
}

export async function transcript(url: string): Promise<string> {
  return getText(url, { timeout: 20000 });
}

export async function download(episode: PodcastEpisode, onProgress: (f: number) => void): Promise<string> {
  const response = await request(episode.audioUrl, { timeout: 600000 });
  if (!response.ok || !response.body) throw new Error(`HTTP ${response.status}`);
  const total = Number(response.headers.get('content-length') ?? 0);
  const ext = (path.extname(new URL(episode.audioUrl).pathname) || '.mp3').slice(0, 6);
  const target = path.join(dirs.podcasts, safeFileName(episode.id.replace(/[:/]/g, '_')).slice(0, 120) + ext);
  const temp = target + '.part';
  const out = fs.createWriteStream(temp);
  let got = 0;
  const reader = response.body.getReader();
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    got += value.length;
    if (!out.write(Buffer.from(value))) await new Promise((r) => out.once('drain', r));
    if (total) onProgress(got / total);
  }
  await new Promise<void>((r, j) => out.end((e: unknown) => (e ? j(e) : r())));
  fs.renameSync(temp, target);
  return target;
}

export function removeDownload(file: string): void {
  if (path.dirname(path.resolve(file)) === path.resolve(dirs.podcasts)) { try { fs.unlinkSync(file); } catch { /* gone */ } }
}
