import type { Song } from '../../shared/types';

// Smart playlists: the same fields, comparisons, presets and sorting as on iOS.

export type SmartField = 'title' | 'artist' | 'album' | 'genre' | 'favorite' | 'releaseYear' | 'dateAdded' | 'lastPlayed' | 'playCount';
export type SmartComparison = 'equals' | 'contains' | 'minimum' | 'maximum' | 'range' | 'missing' | 'withinDays' | 'olderThanDays';
export type SmartSort = 'title' | 'artist' | 'newest' | 'lastPlayed' | 'mostPlayed' | 'leastPlayed' | 'oldestYear' | 'newestYear';

export interface SmartRule { id: string; field: SmartField; comparison: SmartComparison; text: string; value: number; upper: number; periodDays?: number | null }
export interface SmartDefinition { rules: SmartRule[]; matchAll: boolean; sort: SmartSort; limit: number | null; periodDays?: number | null }

export const smartFields: SmartField[] = ['title', 'artist', 'album', 'genre', 'favorite', 'releaseYear', 'dateAdded', 'lastPlayed', 'playCount'];
export const smartSorts: SmartSort[] = ['title', 'artist', 'newest', 'lastPlayed', 'mostPlayed', 'leastPlayed', 'oldestYear', 'newestYear'];
export const isTextField = (f: SmartField) => ['title', 'artist', 'album', 'genre'].includes(f);
export const isDateField = (f: SmartField) => f === 'dateAdded' || f === 'lastPlayed';

export function comparisonsFor(field: SmartField): SmartComparison[] {
  if (isTextField(field)) return ['equals', 'contains', 'missing'];
  if (field === 'favorite') return ['equals'];
  if (isDateField(field)) return ['withinDays', 'olderThanDays', 'missing'];
  return field === 'releaseYear' ? ['equals', 'minimum', 'maximum', 'range', 'missing'] : ['equals', 'minimum', 'maximum', 'range'];
}

export function rule(partial: Partial<SmartRule> = {}): SmartRule {
  return { id: crypto.randomUUID(), field: 'playCount', comparison: 'minimum', text: '', value: 1, upper: 10, periodDays: null, ...partial };
}

export const presets = ['mostPlayed', 'trending', 'added', 'played', 'discover', 'forgotten', 'favorites', 'genre', 'eighties', 'nineties', 'twoThousands', 'tens', 'custom'] as const;
export type SmartPreset = (typeof presets)[number];

export function presetDefinition(preset: SmartPreset): SmartDefinition {
  const d: SmartDefinition = { rules: [], matchAll: true, sort: 'mostPlayed', limit: 50, periodDays: null };
  switch (preset) {
    case 'mostPlayed': d.rules = [rule({ value: 1 })]; break;
    case 'trending': d.rules = [rule({ periodDays: 30 })]; d.periodDays = 30; break;
    case 'added': d.rules = [rule({ field: 'dateAdded', comparison: 'withinDays', value: 30 })]; d.sort = 'newest'; break;
    case 'played': d.rules = [rule({ field: 'lastPlayed', comparison: 'withinDays', value: 30 })]; d.sort = 'lastPlayed'; break;
    case 'discover': d.rules = [rule({ comparison: 'maximum', value: 1 })]; d.sort = 'leastPlayed'; break;
    case 'forgotten': d.rules = [rule({ field: 'lastPlayed', comparison: 'olderThanDays', value: 90 }), rule({ field: 'lastPlayed', comparison: 'missing' })]; d.matchAll = false; d.sort = 'leastPlayed'; break;
    case 'favorites': d.rules = [rule({ field: 'favorite', comparison: 'equals', value: 1 })]; d.sort = 'title'; break;
    case 'genre': d.rules = [rule({ field: 'genre', comparison: 'equals' })]; d.sort = 'title'; break;
    case 'eighties': case 'nineties': case 'twoThousands': case 'tens': {
      const start = preset === 'eighties' ? 1980 : preset === 'nineties' ? 1990 : preset === 'tens' ? 2010 : 2000;
      d.rules = [rule({ field: 'releaseYear', comparison: 'range', value: start, upper: start + 9 })]; d.sort = 'oldestYear'; break;
    }
    case 'custom': d.sort = 'title'; break;
  }
  return d;
}

export function dayKey(date: Date | number = new Date()): string {
  const d = new Date(date);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

export function playsWithin(song: Song, days: number | null | undefined, now = Date.now()): number {
  if (!days) return song.playCount ?? 0;
  const lower = dayKey(now - (Math.max(1, days) - 1) * 86400e3);
  const upper = dayKey(now);
  let n = 0;
  for (const [k, v] of Object.entries(song.dailyPlays ?? {})) if (k >= lower && k <= upper) n += v;
  return n;
}

const collator = new Intl.Collator(undefined, { sensitivity: 'base', numeric: true });
const fold = (s: string) => s.normalize('NFKD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();

function matches(r: SmartRule, song: Song, favorites: Set<string>, now: number): boolean {
  if (r.field === 'favorite') return favorites.has(song.id) === (r.value !== 0);
  if (isTextField(r.field)) {
    const value = r.field === 'title' ? song.title : r.field === 'artist' ? song.artist : r.field === 'album' ? song.album : song.genre;
    if (!value?.trim()) return r.comparison === 'missing';
    if (r.comparison === 'missing') return false;
    const target = fold(r.text);
    if (!target) return false;
    if (r.comparison === 'contains') return fold(value).includes(target);
    const candidates = r.field === 'artist' ? song.artistNames ?? [value] : [value];
    return candidates.some((c) => fold(c) === target);
  }
  if (isDateField(r.field)) {
    const date = r.field === 'dateAdded' ? song.dateAdded : song.lastPlayed;
    if (!date) return r.comparison === 'missing';
    if (r.comparison === 'missing') return false;
    const cutoff = now - r.value * 86400e3;
    return r.comparison === 'withinDays' ? date >= cutoff && date <= now : date < cutoff;
  }
  const number = r.field === 'releaseYear' ? song.year : playsWithin(song, r.periodDays, now);
  if (number == null) return r.comparison === 'missing';
  switch (r.comparison) {
    case 'equals': return number === r.value;
    case 'minimum': return number >= r.value;
    case 'maximum': return number <= r.value;
    case 'range': return number >= Math.min(r.value, r.upper) && number <= Math.max(r.value, r.upper);
    default: return false;
  }
}

export function evaluate(def: SmartDefinition, songs: Song[], favorites: Set<string>, now = Date.now()): Song[] {
  const filtered = songs.filter((s) => {
    if (s.podcastEpisodeID) return false;
    if (!def.rules.length) return true;
    return def.matchAll ? def.rules.every((r) => matches(r, s, favorites, now)) : def.rules.some((r) => matches(r, s, favorites, now));
  });
  const counts = new Map<string, number>();
  if (def.sort === 'mostPlayed' || def.sort === 'leastPlayed') for (const s of filtered) counts.set(s.id, playsWithin(s, def.periodDays, now));
  const compare = (a: Song, b: Song): number => {
    switch (def.sort) {
      case 'newest': if (a.dateAdded !== b.dateAdded) return b.dateAdded - a.dateAdded; break;
      case 'lastPlayed': if (a.lastPlayed !== b.lastPlayed) return (b.lastPlayed ?? 0) - (a.lastPlayed ?? 0); break;
      case 'mostPlayed': { const d = (counts.get(b.id) ?? 0) - (counts.get(a.id) ?? 0); if (d) return d; break; }
      case 'leastPlayed': { const d = (counts.get(a.id) ?? 0) - (counts.get(b.id) ?? 0); if (d) return d; break; }
      case 'oldestYear': if (a.year !== b.year) return (a.year ?? 9999) - (b.year ?? 9999); break;
      case 'newestYear': if (a.year !== b.year) return (b.year ?? 0) - (a.year ?? 0); break;
      case 'artist': { const d = collator.compare(a.artist, b.artist); if (d) return d; break; }
    }
    return collator.compare(a.title, b.title) || (a.id < b.id ? -1 : 1);
  };
  const sorted = filtered.sort(compare);
  return def.limit ? sorted.slice(0, Math.max(0, def.limit)) : sorted;
}
