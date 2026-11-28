import type { Song } from '../../shared/types';
import { albumGroups, artistGroups, favoriteSongs, fold, musicSongs, recentlyAdded, recentlyPlayed, songArtists, useLibrary } from '../store/library';
import { dayKey, playsWithin } from './smart';

// Local recommendations from listening history: no server, no account.

const DAY = 86400e3;

/** A stable shuffle for one day, so Home does not reshuffle on every visit. */
function seeded(seed: string) {
  let h = 2166136261;
  for (let i = 0; i < seed.length; i++) h = Math.imul(h ^ seed.charCodeAt(i), 16777619);
  return () => { h ^= h << 13; h ^= h >>> 17; h ^= h << 5; return ((h >>> 0) % 100000) / 100000; };
}
function shuffled<T>(list: T[], seed: string): T[] {
  const rnd = seeded(seed);
  const a = [...list];
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}

function artistAffinity(): Map<string, number> {
  const state = useLibrary.getState();
  const fav = new Set(state.favorites);
  const score = new Map<string, number>();
  for (const s of musicSongs(state)) {
    const w = (s.playCount ?? 0) + (fav.has(s.id) ? 4 : 0) + playsWithin(s, 30) * 1.5 - (s.skipCount ?? 0) * 0.5;
    for (const a of songArtists(s)) score.set(fold(a), (score.get(fold(a)) ?? 0) + w);
  }
  return score;
}

export function quickPicks(refresh = 0, count = 12): Song[] {
  const state = useLibrary.getState();
  const songs = musicSongs(state);
  if (!songs.length) return [];
  const fav = new Set(state.favorites);
  const affinity = artistAffinity();
  const now = Date.now();
  const rnd = seeded(dayKey() + ':' + refresh);
  const scored = songs.map((s) => {
    const artist = Math.max(0, ...songArtists(s).map((a) => affinity.get(fold(a)) ?? 0));
    const recentPenalty = s.lastPlayed && now - s.lastPlayed < 6 * 3600e3 ? 8 : 0;
    const score = Math.log1p(s.playCount ?? 0) * 2 + (fav.has(s.id) ? 3 : 0) + Math.log1p(artist) + rnd() * 4 - recentPenalty - (s.skipCount ?? 0) * 0.3;
    return { s, score };
  });
  scored.sort((a, b) => b.score - a.score);
  // At most two songs per artist.
  const perArtist = new Map<string, number>();
  const out: Song[] = [];
  for (const { s } of scored) {
    const key = fold(songArtists(s)[0]);
    if ((perArtist.get(key) ?? 0) >= 2) continue;
    perArtist.set(key, (perArtist.get(key) ?? 0) + 1);
    out.push(s);
    if (out.length >= count) break;
  }
  return out;
}

export function similarTo(seed: Song, exclude: Set<string>, count: number): Song[] {
  const state = useLibrary.getState();
  const artists = new Set(songArtists(seed).map(fold));
  const genre = fold(seed.genre);
  const decade = seed.year ? Math.floor(seed.year / 10) : null;
  const affinity = artistAffinity();
  const rnd = seeded(seed.id + dayKey());
  return musicSongs(state)
    .filter((s) => !exclude.has(s.id) && s.id !== seed.id)
    .map((s) => {
      let score = rnd() * 2;
      if (songArtists(s).some((a) => artists.has(fold(a)))) score += 5;
      if (genre && fold(s.genre) === genre) score += 3;
      if (decade && s.year && Math.floor(s.year / 10) === decade) score += 1.5;
      if (seed.album && s.album === seed.album) score += 1;
      score += Math.log1p(Math.max(0, ...songArtists(s).map((a) => affinity.get(fold(a)) ?? 0))) * 0.6;
      score -= (s.skipCount ?? 0) * 0.4;
      return { s, score };
    })
    .sort((a, b) => b.score - a.score)
    .slice(0, count)
    .map((x) => x.s);
}

/** Autoplay: what plays when the queue runs out. */
export function recommendAfter(song: Song, queueIds: string[], count = 10): Song[] {
  const recent = new Set(queueIds);
  return similarTo(song, recent, count);
}

export interface Mix { kind: 'daily' | 'similar' | 'rediscover'; songs: Song[] }

export function personalMixes(): Mix[] {
  const state = useLibrary.getState();
  const songs = musicSongs(state);
  if (songs.length < 4) return [];
  const mixes: Mix[] = [];
  const daily = shuffled(quickPicks(7, 40), dayKey()).slice(0, 25);
  if (daily.length >= 4) mixes.push({ kind: 'daily', songs: daily });
  const favs = favoriteSongs(state);
  const seed = favs[0] ?? recentlyPlayed(state)[0];
  if (seed) {
    const similar = [seed, ...similarTo(seed, new Set([seed.id]), 24)];
    if (similar.length >= 4) mixes.push({ kind: 'similar', songs: similar });
  }
  const now = Date.now();
  const forgotten = songs.filter((s) => (s.playCount ?? 0) > 0 && (!s.lastPlayed || now - s.lastPlayed > 30 * DAY));
  const rediscover = shuffled(forgotten.length >= 4 ? forgotten : songs.filter((s) => !s.playCount), dayKey() + 'r').slice(0, 25);
  if (rediscover.length >= 4) mixes.push({ kind: 'rediscover', songs: rediscover });
  return mixes;
}

export function favoriteArtistIds(count = 12): string[] {
  const state = useLibrary.getState();
  const affinity = artistAffinity();
  return artistGroups(state)
    .map((a) => ({ id: a.id, score: (affinity.get(a.id) ?? 0) + a.songs.length * 0.2 }))
    .sort((a, b) => b.score - a.score)
    .slice(0, count)
    .map((a) => a.id);
}

// MARK: Smart Home sections

export function hiddenGems(): Song[] {
  const state = useLibrary.getState();
  const fav = new Set(state.favorites);
  const affinity = artistAffinity();
  return shuffled(musicSongs(state).filter((s) => (s.playCount ?? 0) <= 2 && (fav.has(s.id) || songArtists(s).some((a) => (affinity.get(fold(a)) ?? 0) > 3))), dayKey() + 'g').slice(0, 15);
}

export function revisitAlbums() {
  const state = useLibrary.getState();
  const now = Date.now();
  return shuffled(albumGroups(state).filter((g) => g.songs.length >= 2 && g.songs.every((s) => !s.lastPlayed || now - s.lastPlayed > 14 * DAY)), dayKey() + 'a').slice(0, 12);
}

export function listeningWeek() {
  const state = useLibrary.getState();
  const songs = musicSongs(state);
  const days: { key: string; plays: number; minutes: number }[] = [];
  for (let i = 6; i >= 0; i--) {
    const key = dayKey(Date.now() - i * DAY);
    let plays = 0, minutes = 0;
    for (const s of songs) { const n = s.dailyPlays?.[key] ?? 0; plays += n; minutes += (n * (s.duration || 180)) / 60; }
    days.push({ key, plays, minutes: Math.round(minutes) });
  }
  const top = songs.map((s) => ({ s, n: playsWithin(s, 7) })).filter((x) => x.n > 0).sort((a, b) => b.n - a.n).slice(0, 5);
  const artistCount = new Map<string, number>();
  for (const s of songs) { const n = playsWithin(s, 7); if (n) for (const a of songArtists(s)) artistCount.set(a, (artistCount.get(a) ?? 0) + n); }
  const topArtists = [...artistCount.entries()].sort((a, b) => b[1] - a[1]).slice(0, 3).map(([name, n]) => ({ name, n }));
  return { days, top, topArtists, totalMinutes: days.reduce((a, d) => a + d.minutes, 0) };
}

export type Vibe = 'energy' | 'chill' | 'focus' | 'throwback';
const vibeGenres: Record<Vibe, RegExp> = {
  energy: /rock|metal|punk|edm|dance|electro|house|techno|drum|hip.?hop|rap|trap/i,
  chill: /chill|lo.?fi|ambient|acoustic|jazz|soul|r&b|folk|indie|singer/i,
  focus: /classical|piano|instrumental|ambient|soundtrack|score|lo.?fi|post.?rock/i,
  throwback: /oldies|disco|funk|soul|motown|classic|80s|90s|new wave|grunge/i,
};
export function vibeSongs(vibe: Vibe): Song[] {
  const state = useLibrary.getState();
  const songs = musicSongs(state);
  const matching = vibe === 'throwback'
    ? songs.filter((s) => (s.year && s.year < new Date().getFullYear() - 15) || (s.genre && vibeGenres.throwback.test(s.genre)))
    : songs.filter((s) => s.genre && vibeGenres[vibe].test(s.genre));
  const pool = matching.length >= 5 ? matching : songs;
  return shuffled(pool, dayKey() + vibe).slice(0, 40);
}

export function surprise(): Song | null {
  const songs = musicSongs(useLibrary.getState());
  if (!songs.length) return null;
  return songs[Math.floor(Math.random() * songs.length)];
}

export function flow(): Song[] {
  const picks = quickPicks(3, 6);
  const seen = new Set(picks.map((s) => s.id));
  const out: Song[] = [];
  for (const p of picks) {
    out.push(p);
    for (const s of similarTo(p, seen, 4)) { if (!seen.has(s.id)) { seen.add(s.id); out.push(s); } }
  }
  return out.slice(0, 50);
}

export function timeMachine(): { label: string; songs: Song[] }[] {
  const songs = recentlyPlayed(useLibrary.getState());
  const now = Date.now();
  const buckets = [
    { label: 'smart_period_1', from: 0, to: 30 },
    { label: 'smart_period_3', from: 60, to: 120 },
    { label: 'smart_period_6', from: 150, to: 240 },
    { label: 'smart_period_12', from: 300, to: 100000 },
  ];
  return buckets.map((b) => ({ label: b.label, songs: songs.filter((s) => s.lastPlayed && now - s.lastPlayed >= b.from * DAY && now - s.lastPlayed < b.to * DAY).slice(0, 12) })).filter((b) => b.songs.length);
}

export function unheardRecent(): Song[] {
  return recentlyAdded(useLibrary.getState()).filter((s) => !s.playCount).slice(0, 12);
}
