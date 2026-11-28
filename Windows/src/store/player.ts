import { create } from 'zustand';
import type { Song } from '../../shared/types';
import { audioEngine, type DeckTrack } from '../audio/engine';
import { normalizationGain } from '../audio/loudness';
import { api, artURL, fileURL, on, remoteURL } from '../lib/bridge';
import { useLibrary } from './library';
import { useSettings } from './settings';
import { recommendAfter } from '../lib/recommend';
import { toast } from './ui';
import { t } from '../i18n';

export type RepeatMode = 'off' | 'all' | 'one';
export type Direction = 'next' | 'previous' | 'fade';

interface PlayerState {
  queue: Song[];
  index: number;
  /** Order before shuffling, to restore it. */
  unshuffled: Song[] | null;
  shuffle: boolean;
  repeat: RepeatMode;
  playing: boolean;
  preparing: boolean;
  errorKey: string | null;
  direction: Direction;
  rate: number;
  autoplayIds: Set<string>;
  sleepAt: number | null;
  sleepEndOfSong: boolean;
  current: () => Song | null;
  playSongs(songs: Song[], start?: number, options?: { shuffle?: boolean; startAt?: number }): void;
  playSong(song: Song, context?: Song[]): void;
  toggle(): void;
  next(user?: boolean): void;
  previous(): void;
  jump(index: number): void;
  seek(seconds: number): void;
  playNext(songs: Song[]): void;
  addToQueue(songs: Song[]): void;
  removeFromQueue(index: number): void;
  moveInQueue(from: number, to: number): void;
  clearUpNext(): void;
  toggleShuffle(): void;
  toggleRepeat(): void;
  setRate(rate: number): void;
  retry(): void;
  stop(): void;
  setSleepTimer(minutes: number | null, endOfSong?: boolean): void;
}

/** Position updates live in their own store so only the progress bar re-renders. */
export const usePlaybackTime = create<{ time: number; duration: number }>(() => ({ time: 0, duration: 0 }));

const engine = () => audioEngine();

function liveSong(song: Song): Song {
  return useLibrary.getState().byId.get(song.id) ?? song;
}

function urlFor(song: Song): string {
  if (/^https?:\/\//.test(song.file)) return remoteURL(song.file);
  return fileURL(song.file);
}

function track(song: Song): DeckTrack {
  const s = liveSong(song);
  const gain = useSettings.getState().normalization ? normalizationGain(s.loudness, s.peak) : 0;
  return { url: urlFor(s), gainDb: s.podcastEpisodeID ? 0 : gain, key: s.id + ':' + s.file };
}

let playStart = 0;
let registered = false;
let lastSaved = 0;

export const usePlayer = create<PlayerState>((set, get) => {
  const start = async (startAt = 0, autoplay = true) => {
    const song = get().current();
    if (!song) return;
    registered = false;
    playStart = Date.now();
    set({ preparing: autoplay, errorKey: null });
    usePlaybackTime.setState({ time: startAt, duration: liveSong(song).duration || 0 });
    engine().setRate(song.podcastEpisodeID ? get().rate : 1);
    await engine().play(track(song), startAt, autoplay);
    prepareFollowing();
    updateMediaSession();
  };

  /** Which song follows the current one, for gapless playback. */
  const upcoming = (): Song | null => {
    const { queue, index, repeat } = get();
    if (repeat === 'one') return queue[index] ?? null;
    if (index + 1 < queue.length) return queue[index + 1];
    if (repeat === 'all' && queue.length) return queue[0];
    return null;
  };

  const prepareFollowing = () => {
    const next = upcoming();
    const cur = get().current();
    engine().prepareNext(next && cur && !cur.podcastEpisodeID && !next.podcastEpisodeID ? track(next) : null);
  };

  return {
    queue: [], index: 0, unshuffled: null, shuffle: false, repeat: 'off', playing: false, preparing: false, errorKey: null,
    direction: 'fade', rate: 1, autoplayIds: new Set(), sleepAt: null, sleepEndOfSong: false,
    current: () => get().queue[get().index] ?? null,

    playSongs(songs, startIndex = 0, options = {}) {
      if (!songs.length) return;
      let queue = [...songs];
      let index = Math.max(0, Math.min(startIndex, queue.length - 1));
      let unshuffled: Song[] | null = null;
      const shuffle = options.shuffle ?? get().shuffle;
      if (shuffle) {
        unshuffled = queue;
        const first = options.shuffle ? queue[Math.floor(Math.random() * queue.length)] : queue[index];
        const rest = queue.filter((s) => s !== first);
        for (let i = rest.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [rest[i], rest[j]] = [rest[j], rest[i]]; }
        queue = [first, ...rest];
        index = 0;
      }
      set({ queue, index, unshuffled, shuffle, direction: 'fade', autoplayIds: new Set() });
      void start(options.startAt ?? 0);
    },

    playSong(song, context) {
      const list = context?.length ? context : [song];
      const i = list.findIndex((s) => s.id === song.id);
      get().playSongs(list, Math.max(0, i));
    },

    toggle() {
      if (!get().current()) return;
      if (!engine().element.getAttribute('src')) { void start(usePlaybackTime.getState().time); return; }
      void engine().toggle();
    },

    next(user = true) {
      const { queue, index, repeat } = get();
      if (!queue.length) return;
      const cur = get().current();
      if (user && cur && usePlaybackTime.getState().time < 30) useLibrary.getState().registerSkip(cur.id);
      if (index + 1 < queue.length) set({ index: index + 1, direction: 'next' });
      else if (repeat !== 'off' || user) set({ index: 0, direction: 'next' });
      else { engine().pause(); engine().seek(0); set({ playing: false }); return; }
      void start();
    },

    previous() {
      const { index } = get();
      // Like Apple Music: after three seconds, previous restarts the song.
      if (engine().currentTime > 3 || index === 0) { engine().seek(0); usePlaybackTime.setState({ time: 0 }); if (engine().paused) void engine().resumePlayback(); return; }
      set({ index: index - 1, direction: 'previous' });
      void start();
    },

    jump(i) {
      if (i < 0 || i >= get().queue.length) return;
      set({ index: i, direction: i > get().index ? 'next' : 'previous' });
      void start();
    },

    seek(seconds) {
      engine().seek(seconds);
      usePlaybackTime.setState({ time: seconds });
      updatePositionState();
    },

    playNext(songs) {
      const { queue, index } = get();
      if (!queue.length) { get().playSongs(songs); return; }
      const q = [...queue];
      q.splice(index + 1, 0, ...songs);
      set({ queue: q, unshuffled: get().unshuffled ? [...get().unshuffled!, ...songs] : null });
      prepareFollowing();
    },

    addToQueue(songs) {
      if (!get().queue.length) { get().playSongs(songs); return; }
      set({ queue: [...get().queue, ...songs], unshuffled: get().unshuffled ? [...get().unshuffled!, ...songs] : null });
      prepareFollowing();
    },

    removeFromQueue(i) {
      const { queue, index } = get();
      if (i === index) return;
      const q = queue.filter((_, j) => j !== i);
      set({ queue: q, index: i < index ? index - 1 : index });
      prepareFollowing();
    },

    moveInQueue(from, to) {
      const { queue, index } = get();
      if (from === index) return;
      const q = [...queue];
      const [moved] = q.splice(from, 1);
      q.splice(to, 0, moved);
      const cur = queue[index];
      set({ queue: q, index: q.indexOf(cur) });
      prepareFollowing();
    },

    clearUpNext() {
      const { queue, index } = get();
      set({ queue: queue.slice(0, index + 1) });
      prepareFollowing();
    },

    toggleShuffle() {
      const { shuffle, queue, index, unshuffled } = get();
      const cur = queue[index];
      if (!cur) { set({ shuffle: !shuffle }); return; }
      if (!shuffle) {
        const rest = queue.filter((_, i) => i !== index);
        for (let i = rest.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [rest[i], rest[j]] = [rest[j], rest[i]]; }
        set({ shuffle: true, unshuffled: queue, queue: [...queue.slice(0, 0), cur, ...rest], index: 0 });
      } else {
        const original = unshuffled ?? queue;
        const extra = queue.filter((s) => !original.includes(s));
        const restored = [...original, ...extra];
        set({ shuffle: false, unshuffled: null, queue: restored, index: Math.max(0, restored.indexOf(cur)) });
      }
      prepareFollowing();
    },

    toggleRepeat() {
      const order: RepeatMode[] = ['off', 'all', 'one'];
      set({ repeat: order[(order.indexOf(get().repeat) + 1) % 3] });
      prepareFollowing();
    },

    setRate(rate) { set({ rate }); if (get().current()?.podcastEpisodeID) engine().setRate(rate); },

    retry() { void start(usePlaybackTime.getState().time); },

    stop() {
      engine().stop();
      set({ queue: [], index: 0, playing: false, unshuffled: null });
      usePlaybackTime.setState({ time: 0, duration: 0 });
      updateMediaSession();
    },

    setSleepTimer(minutes, endOfSong = false) {
      set({ sleepAt: minutes ? Date.now() + minutes * 60e3 : null, sleepEndOfSong: endOfSong });
    },
  };
});

// MARK: Wiring

let wired = false;
export function wirePlayer(): void {
  if (wired) return;
  wired = true;
  const e = engine();
  const store = usePlayer;

  e.on('play', () => { store.setState({ playing: true }); syncSnapshot(); });
  e.on('playing', () => store.setState({ preparing: false, playing: true }));
  e.on('waiting', () => store.setState({ preparing: true }));
  e.on('pause', () => { store.setState({ playing: false, preparing: false }); syncSnapshot(); savePosition(true); });
  e.on('loaded', (d: number) => { usePlaybackTime.setState({ duration: d }); const cur = store.getState().current(); if (cur && !cur.podcastEpisodeID && Math.abs((cur.duration || 0) - d) > 2 && useLibrary.getState().byId.has(cur.id)) useLibrary.getState().updateSong(cur.id, { duration: d }); });
  e.on('error', () => store.setState({ errorKey: 'audio_playback_failed', preparing: false, playing: false }));
  e.on('ended', () => {
    const s = store.getState();
    if (sleepCheck(true)) return;
    if (s.repeat === 'one') { s.seek(0); void e.resumePlayback(); return; }
    s.next(false);
  });
  e.on('advance', () => {
    // The engine moved to the prepared song by itself (gapless or crossfade).
    const s = store.getState();
    if (sleepCheck(true)) return;
    let index = s.index;
    if (s.repeat === 'one') { /* same song again */ }
    else if (index + 1 < s.queue.length) index++;
    else index = 0;
    registered = false;
    playStart = Date.now();
    store.setState({ index, direction: 'next', playing: true });
    usePlaybackTime.setState({ time: 0, duration: s.queue[index]?.duration ?? 0 });
    const next = (() => { const st = store.getState(); if (st.repeat === 'one') return st.queue[st.index]; if (st.index + 1 < st.queue.length) return st.queue[st.index + 1]; return st.repeat === 'all' ? st.queue[0] : null; })();
    const cur = store.getState().current();
    e.prepareNext(next && cur && !next.podcastEpisodeID ? track(next) : null);
    updateMediaSession();
  });
  e.on('nearEnd', () => {
    const s = store.getState();
    // Autoplay keeps the music going with songs that fit.
    if (s.repeat === 'off' && useSettings.getState().autoplay && s.index + 1 >= s.queue.length) {
      const cur = s.current();
      if (cur && !cur.podcastEpisodeID) {
        const more = recommendAfter(cur, s.queue.map((x) => x.id), 10);
        if (more.length) {
          const ids = new Set(s.autoplayIds); more.forEach((m) => ids.add(m.id));
          store.setState({ queue: [...s.queue, ...more], autoplayIds: ids });
          e.prepareNext(track(more[0]));
        }
      }
    }
  });

  // Position clock: smooth for the progress bar, cheap when paused.
  const clock = () => {
    const s = store.getState();
    if (s.playing) {
      usePlaybackTime.setState({ time: e.currentTime, duration: e.duration || usePlaybackTime.getState().duration });
      const cur = s.current();
      // A play counts after 30 seconds (or half of a short song).
      if (cur && !registered && e.currentTime > Math.min(30, (e.duration || 60) / 2)) {
        registered = true;
        if (!cur.podcastEpisodeID) useLibrary.getState().registerPlay(cur.id);
        else window.dispatchEvent(new CustomEvent('echo:podcast-progress', { detail: { id: cur.podcastEpisodeID, time: e.currentTime, duration: e.duration } }));
      }
      if (cur?.podcastEpisodeID && Date.now() - lastSaved > 5000) window.dispatchEvent(new CustomEvent('echo:podcast-progress', { detail: { id: cur.podcastEpisodeID, time: e.currentTime, duration: e.duration } }));
      savePosition(false);
      sleepCheck(false);
    }
    setTimeout(clock, s.playing ? 250 : 600);
  };
  clock();

  // Settings that shape the sound.
  const apply = () => {
    const st = useSettings.getState();
    e.mode = st.transition;
    e.crossfadeSeconds = st.crossfadeSeconds;
    e.setEqualizer(st.eqEnabled, st.eqGains);
    e.setMono(st.mono);
    e.setVolume(st.volume);
  };
  apply();
  let prev = useSettings.getState();
  useSettings.subscribe((st) => {
    if (st.transition !== prev.transition || st.crossfadeSeconds !== prev.crossfadeSeconds || st.eqEnabled !== prev.eqEnabled || st.eqGains !== prev.eqGains || st.mono !== prev.mono || st.volume !== prev.volume) apply();
    if (st.outputDevice !== prev.outputDevice) void e.setOutputDevice(st.outputDevice);
    if (st.normalization !== prev.normalization) { const cur = store.getState().current(); if (cur) e.setTrackGain(track(cur).gainDb); }
    prev = st;
  });
  if (useSettings.getState().outputDevice) void e.setOutputDevice(useSettings.getState().outputDevice);

  // Loudness measured while a song plays applies right away.
  useLibrary.subscribe((lib, before) => {
    if (lib.revision === before.revision) return;
    const cur = store.getState().current();
    if (!cur) return;
    const a = lib.byId.get(cur.id), b = before.byId.get(cur.id);
    if (a && b && a.loudness !== b.loudness) e.setTrackGain(track(a).gainDb);
  });

  // Taskbar buttons, media keys and the Windows media overlay.
  on('player:command', (cmd: string) => {
    const s = store.getState();
    if (cmd === 'toggle') s.toggle(); else if (cmd === 'next') s.next(); else if (cmd === 'previous') s.previous();
  });
  const ms = navigator.mediaSession;
  if (ms) {
    ms.setActionHandler('play', () => void e.resumePlayback());
    ms.setActionHandler('pause', () => e.pause());
    ms.setActionHandler('previoustrack', () => store.getState().previous());
    ms.setActionHandler('nexttrack', () => store.getState().next());
    ms.setActionHandler('seekto', (d) => { if (d.seekTime != null) store.getState().seek(d.seekTime); });
    ms.setActionHandler('seekbackward', (d) => store.getState().seek(Math.max(0, e.currentTime - (d.seekOffset ?? 15))));
    ms.setActionHandler('seekforward', (d) => store.getState().seek(e.currentTime + (d.seekOffset ?? 30)));
  }
  store.subscribe((s, b) => { if (s.index !== b.index || s.queue !== b.queue) syncSnapshot(); });
}

function sleepCheck(atSongEnd: boolean): boolean {
  const s = usePlayer.getState();
  if (s.sleepEndOfSong && atSongEnd) {
    audioEngine().pause();
    usePlayer.setState({ sleepEndOfSong: false, sleepAt: null });
    return true;
  }
  if (s.sleepAt && Date.now() >= s.sleepAt) {
    audioEngine().pause();
    usePlayer.setState({ sleepAt: null });
    toast(t('sleep_timer_finished'));
    return true;
  }
  return false;
}

function syncSnapshot() {
  const s = usePlayer.getState();
  const cur = s.current();
  void api.app.player({ playing: s.playing, hasSong: !!cur, title: cur?.title, artist: cur?.artist });
  if (navigator.mediaSession) navigator.mediaSession.playbackState = cur ? (s.playing ? 'playing' : 'paused') : 'none';
}

let artworkToken = 0;
async function updateMediaSession() {
  const cur = usePlayer.getState().current();
  syncSnapshot();
  if (!navigator.mediaSession) return;
  if (!cur) { navigator.mediaSession.metadata = null; return; }
  const song = liveSong(cur);
  const token = ++artworkToken;
  const artwork: MediaImage[] = [];
  const src = song.artwork ? artURL(song.id, song.artwork, 'small') : (song as any).remoteArtwork;
  if (src) {
    // Windows shows the cover in its media overlay; give it a data URL it can always read.
    try {
      const blob = await (await fetch(src.startsWith('http') ? remoteURL(src) : src)).blob();
      const data = await new Promise<string>((r) => { const fr = new FileReader(); fr.onload = () => r(String(fr.result)); fr.readAsDataURL(blob); });
      artwork.push({ src: data, sizes: '300x300', type: blob.type || 'image/jpeg' });
    } catch { /* no cover in the overlay */ }
  }
  if (token !== artworkToken) return;
  navigator.mediaSession.metadata = new MediaMetadata({ title: song.title, artist: song.artist, album: song.album ?? '', artwork });
  updatePositionState();
}

function updatePositionState() {
  try {
    const e = audioEngine();
    if (e.duration) navigator.mediaSession?.setPositionState({ duration: e.duration, position: Math.min(e.currentTime, e.duration), playbackRate: e.element.playbackRate || 1 });
  } catch { /* ignore */ }
}

// MARK: Resume where you left off

function savePosition(force: boolean) {
  if (!force && Date.now() - lastSaved < 5000) return;
  lastSaved = Date.now();
  const s = usePlayer.getState();
  const queue = s.queue.slice(Math.max(0, s.index - 50), s.index + 200);
  const index = s.index - Math.max(0, s.index - 50);
  void api.store.save('player', {
    queue: queue.map((x) => (x.podcastEpisodeID ? x : x.id)), index, time: audioEngine().currentTime,
    shuffle: s.shuffle, repeat: s.repeat, rate: s.rate,
  });
}

export async function restorePlayer(): Promise<void> {
  const saved = await api.store.load<{ queue: (string | Song)[]; index: number; time: number; shuffle: boolean; repeat: RepeatMode; rate: number }>('player');
  if (!saved?.queue?.length) return;
  const lib = useLibrary.getState();
  const queue = saved.queue.map((x) => (typeof x === 'string' ? lib.byId.get(x) : x)).filter((s): s is Song => !!s);
  if (!queue.length) return;
  const index = Math.min(saved.index, queue.length - 1);
  usePlayer.setState({ queue, index, shuffle: saved.shuffle, repeat: saved.repeat ?? 'off', rate: saved.rate ?? 1, playing: false });
  usePlaybackTime.setState({ time: saved.time ?? 0, duration: queue[index]?.duration ?? 0 });
  const e = audioEngine();
  const song = queue[index];
  await e.play(track(song), saved.time ?? 0, false);
  updateMediaSession();
}

export function startAtFromPlayer() { return playStart; }
