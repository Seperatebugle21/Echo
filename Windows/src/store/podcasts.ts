import { create } from 'zustand';
import type { PodcastEpisode, PodcastShow, Song } from '../../shared/types';
import { api, on } from '../lib/bridge';
import { usePlayer } from './player';
import { useSettings } from './settings';
import { toast } from './ui';
import { t } from '../i18n';

interface Progress { time: number; duration: number; played?: boolean; updatedAt: number }

interface PodcastState {
  loaded: boolean;
  shows: Record<string, PodcastShow>;
  saved: string[];
  followed: string[];
  episodes: Record<string, PodcastEpisode>;
  showEpisodes: Record<string, string[]>;
  savedEpisodes: string[];
  progress: Record<string, Progress>;
  downloads: Record<string, string>;
  downloading: Record<string, number>;
  seen: Record<string, string[]>;
  recommended: PodcastShow[];
  recommendedState: 'idle' | 'loading' | 'failed';
  load(): Promise<void>;
  loadRecommended(force?: boolean): Promise<void>;
  refreshShow(show: PodcastShow): Promise<PodcastEpisode[]>;
  toggleSave(show: PodcastShow): void;
  toggleFollow(show: PodcastShow): void;
  toggleSaveEpisode(e: PodcastEpisode): void;
  play(e: PodcastEpisode, list?: PodcastEpisode[]): void;
  playNext(e: PodcastEpisode): void;
  download(e: PodcastEpisode): Promise<void>;
  removeDownload(e: PodcastEpisode): void;
  setPlayed(id: string, played: boolean): void;
  removeShow(id: string): void;
}

let saveTimer = 0;
function persist() {
  window.clearTimeout(saveTimer);
  saveTimer = window.setTimeout(() => {
    const { shows, saved, followed, episodes, showEpisodes, savedEpisodes, progress, downloads, seen } = usePodcasts.getState();
    void api.store.save('podcasts', { shows, saved, followed, episodes, showEpisodes, savedEpisodes, progress, downloads, seen });
  }, 400);
}

export function episodeSong(e: PodcastEpisode, show?: PodcastShow): Song {
  const local = usePodcasts.getState().downloads[e.id];
  return {
    id: 'pod:' + e.id, podcastEpisodeID: e.id, title: e.title, artist: show?.title ?? usePodcasts.getState().shows[e.showId]?.title ?? '',
    file: local ?? e.audioUrl, duration: e.duration, dateAdded: e.published, album: show?.author,
    ...({ remoteArtwork: e.artwork ?? show?.artwork ?? usePodcasts.getState().shows[e.showId]?.artwork } as any),
  };
}

export const usePodcasts = create<PodcastState>((set, get) => ({
  loaded: false, shows: {}, saved: [], followed: [], episodes: {}, showEpisodes: {}, savedEpisodes: [], progress: {}, downloads: {}, downloading: {}, seen: {},
  recommended: [], recommendedState: 'idle',

  async load() {
    const s = await api.store.load<Partial<PodcastState>>('podcasts');
    set({ ...(s ?? {}), loaded: true } as any);
    // Resume points arrive from the player while an episode plays.
    window.addEventListener('echo:podcast-progress', (ev) => {
      const { id, time, duration } = (ev as CustomEvent).detail;
      const progress = { ...get().progress, [id]: { time, duration, played: duration > 0 && time > duration - 30, updatedAt: Date.now() } };
      set({ progress });
      persist();
    });
    on('podcasts:download-progress', (id: string, f: number) => set({ downloading: { ...get().downloading, [id]: f } }));
    // New episodes of followed shows: check now and every 20 minutes.
    const check = async () => {
      for (const id of get().followed) {
        const show = get().shows[id];
        if (!show) continue;
        const before = new Set(get().seen[id] ?? get().showEpisodes[id] ?? []);
        try {
          const episodes = await get().refreshShow(show);
          const fresh = episodes.filter((e) => !before.has(e.id) && e.published > Date.now() - 14 * 86400e3);
          if (before.size && fresh.length) void api.app.notify(show.title, fresh[0].title);
          set({ seen: { ...get().seen, [id]: episodes.map((e) => e.id) } });
        } catch { /* offline */ }
      }
      persist();
    };
    window.setTimeout(check, 20000);
    window.setInterval(check, 20 * 60e3);
  },

  async loadRecommended(force) {
    if (!force && (get().recommended.length || get().recommendedState === 'loading')) return;
    set({ recommendedState: 'loading' });
    try {
      const shows = await api.podcasts.top(useSettings.getState().podcastCountry || 'be');
      set({ recommended: shows, recommendedState: 'idle' });
    } catch { set({ recommendedState: 'failed' }); }
  },

  async refreshShow(show) {
    const feed = await api.podcasts.feed(show);
    const episodes = { ...get().episodes };
    for (const e of feed.episodes) episodes[e.id] = e;
    // Keep the cache bounded: only shows you keep store all their episodes.
    const keep = get().saved.includes(show.id) || get().followed.includes(show.id);
    set({
      shows: { ...get().shows, [show.id]: { ...get().shows[show.id], ...feed.show } },
      episodes: keep ? episodes : { ...get().episodes, ...Object.fromEntries(feed.episodes.slice(0, 50).map((e) => [e.id, e])) },
      showEpisodes: { ...get().showEpisodes, [show.id]: feed.episodes.map((e) => e.id) },
    });
    persist();
    return feed.episodes;
  },

  toggleSave(show) {
    const saved = get().saved.includes(show.id) ? get().saved.filter((s) => s !== show.id) : [show.id, ...get().saved];
    set({ saved, shows: { ...get().shows, [show.id]: show } });
    persist();
  },
  toggleFollow(show) {
    const following = get().followed.includes(show.id);
    set({ followed: following ? get().followed.filter((s) => s !== show.id) : [...get().followed, show.id], shows: { ...get().shows, [show.id]: show }, seen: { ...get().seen, [show.id]: get().showEpisodes[show.id] ?? [] } });
    persist();
  },
  toggleSaveEpisode(e) {
    const saved = get().savedEpisodes.includes(e.id) ? get().savedEpisodes.filter((x) => x !== e.id) : [e.id, ...get().savedEpisodes];
    set({ savedEpisodes: saved, episodes: { ...get().episodes, [e.id]: e } });
    persist();
  },
  play(e, list) {
    const show = get().shows[e.showId];
    const episodes = list ?? [e];
    const songs = episodes.map((x) => episodeSong(x, get().shows[x.showId] ?? show));
    const start = Math.max(0, episodes.findIndex((x) => x.id === e.id));
    const progress = get().progress[e.id];
    set({ episodes: { ...get().episodes, ...Object.fromEntries(episodes.map((x) => [x.id, x])) } });
    usePlayer.getState().playSongs(songs, start, { shuffle: false, startAt: progress && !progress.played ? Math.max(0, progress.time - 3) : 0 });
    persist();
  },
  playNext(e) {
    set({ episodes: { ...get().episodes, [e.id]: e } });
    usePlayer.getState().playNext([episodeSong(e)]);
    toast(t('podcasts_play_next'), 'text.insert');
  },
  async download(e) {
    set({ downloading: { ...get().downloading, [e.id]: 0 }, episodes: { ...get().episodes, [e.id]: e } });
    try {
      const file = await api.podcasts.download(e);
      set({ downloads: { ...get().downloads, [e.id]: file } });
    } catch {
      toast(t('podcasts_download_error'), 'exclamationmark.triangle.fill');
    } finally {
      const d = { ...get().downloading }; delete d[e.id]; set({ downloading: d });
      persist();
    }
  },
  removeDownload(e) {
    const file = get().downloads[e.id];
    if (file) void api.podcasts.remove(file);
    const d = { ...get().downloads }; delete d[e.id];
    set({ downloads: d });
    persist();
  },
  setPlayed(id, played) {
    const p = get().progress[id];
    set({ progress: { ...get().progress, [id]: { time: played ? p?.duration ?? 0 : 0, duration: p?.duration ?? get().episodes[id]?.duration ?? 0, played, updatedAt: Date.now() } } });
    persist();
  },
  removeShow(id) {
    set({ saved: get().saved.filter((s) => s !== id), followed: get().followed.filter((s) => s !== id) });
    persist();
  },
}));
