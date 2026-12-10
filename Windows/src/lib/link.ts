import type { Song } from '../../shared/types';
import { create } from 'zustand';
import type { LinkDeviceInfo, LinkPlayer, LinkQueueItem } from '../../shared/link';
import { api, isAndroid, on } from './bridge';
import { usePlayer, usePlaybackTime } from '../store/player';
import { useLibrary, playlistSongs } from '../store/library';
import { useSettings } from '../store/settings';
import { toast } from '../store/ui';
import { t } from '../i18n';

// Echo Link in the interface: what plays is reported to the connected phone,
// and its commands and transfers are applied to the player and the library.

/** Windows: the paired phones, live (pushed by the main process as `link:devices`). */
export const useLinkDevices = create<{ devices: LinkDeviceInfo[]; at: number; selected: string | null }>(() => ({ devices: [], at: 0, selected: null }));
const refreshDevices = () => void api.link.devices().then((devices) => useLinkDevices.setState({ devices, at: Date.now() })).catch(() => {});
export const onlineDevices = () => useLinkDevices.getState().devices.filter((d) => d.online);

let wired = false;
let last = '';
let lastSent = 0;

const item = (s: Song): LinkQueueItem => ({ id: s.id, title: s.title, artist: s.artist, album: s.album, duration: s.duration, artwork: s.artwork });

/** What plays here, with the queue around the current song (also used by the Android client). */
export function playerSnapshot(): LinkPlayer {
  const p = usePlayer.getState();
  const cur = p.current();
  const lib = useLibrary.getState();
  const song = cur ? lib.byId.get(cur.id) ?? cur : null;
  const time = usePlaybackTime.getState();
  const music = (s: Song) => !s.podcastEpisodeID;
  return {
    playing: p.playing, hasSong: !!song, songId: song?.id, title: song?.title, artist: song?.artist, album: song?.album, artwork: song?.artwork,
    position: Math.round(time.time * 10) / 10, duration: Math.round(time.duration * 10) / 10, volume: useSettings.getState().volume, canVolume: true,
    shuffle: p.shuffle, repeat: p.repeat, favorite: song ? lib.favorites.includes(song.id) : false, index: 0,
    queue: p.queue.slice(p.index, p.index + 200).filter(music).map(item),
    queueStart: p.index,
    history: p.queue.slice(Math.max(0, p.index - 30), p.index).filter(music).map(item),
    queueTotal: p.queue.length,
  };
}

function report(force = false) {
  if (isAndroid) return;
  const snap = playerSnapshot();
  const key = JSON.stringify({ ...snap, position: 0 });
  // Position changes are sent every few seconds; anything else at once.
  if (!force && key === last && Date.now() - lastSent < 4000) return;
  last = key;
  lastSent = Date.now();
  void api.link.player(snap);
}

/** The queue moves while a command travels: find the song the other side meant. */
function queueIndex(index: number, songId?: string): number {
  const q = usePlayer.getState().queue;
  if (!songId || q[index]?.id === songId) return index;
  let best = -1;
  q.forEach((s, i) => { if (s.id === songId && (best < 0 || Math.abs(i - index) < Math.abs(best - index))) best = i; });
  return best;
}

/** Applies a player command from the other side (a phone controlling this PC, or the PC controlling this phone). */
export function applyPlayerCommand(cmd: any): void {
  const p = usePlayer.getState();
  const lib = useLibrary.getState();
  const songs = (ids: unknown) => (Array.isArray(ids) ? ids : []).map((id: string) => lib.byId.get(id)).filter(Boolean) as Song[];
  switch (cmd.action) {
    case 'toggle': p.toggle(); break;
    case 'play': if (!p.playing) p.toggle(); break;
    case 'pause': if (p.playing) p.toggle(); break;
    case 'next': p.next(); break;
    case 'previous': p.previous(); break;
    case 'seek': p.seek(Number(cmd.value) || 0); break;
    case 'volume': useSettings.getState().set({ volume: Math.max(0, Math.min(1, Number(cmd.value))) }); break;
    case 'shuffle': p.toggleShuffle(); break;
    case 'repeat': p.toggleRepeat(); break;
    case 'jump': { const i = queueIndex(Number(cmd.index), cmd.songId); if (i >= 0) p.jump(i); break; }
    case 'removeFromQueue': { const i = queueIndex(Number(cmd.index), cmd.songId); if (i >= 0) p.removeFromQueue(i); break; }
    case 'moveInQueue': {
      const from = queueIndex(Number(cmd.from), cmd.songId);
      const to = Math.max(0, Math.min(usePlayer.getState().queue.length - 1, Number(cmd.to)));
      if (from >= 0 && from !== to) p.moveInQueue(from, to);
      break;
    }
    case 'clearUpNext': p.clearUpNext(); break;
    case 'playNext': { const list = songs(cmd.ids); if (list.length) { p.playNext(list); toast(t('win_link_queued_next', list.length === 1 ? list[0].title : String(list.length)), 'text.line.first.and.arrowtriangle.forward'); } break; }
    case 'addToQueue': { const list = songs(cmd.ids); if (list.length) { p.addToQueue(list); toast(t('win_link_queued_last', list.length === 1 ? list[0].title : String(list.length)), 'text.line.last.and.arrowtriangle.forward'); } break; }
    case 'favorite': { const id = cmd.id ?? p.current()?.id; if (id && lib.byId.has(id)) lib.setFavorite(id, cmd.on !== false); break; }
    case 'playSongs': {
      const list = songs(cmd.ids);
      if (!list.length) break;
      p.playSongs(list, Math.max(0, Number(cmd.index) || 0), { shuffle: !!cmd.shuffle, startAt: Number(cmd.position) || 0 });
      if (cmd.play === false) setTimeout(() => { if (usePlayer.getState().playing) usePlayer.getState().toggle(); }, 300);
      if (cmd.position) toast(t('win_link_handoff'), 'airplay.audio');
      break;
    }
    case 'playPlaylist': {
      const playlist = lib.playlists.find((x) => x.id === cmd.id);
      if (playlist) p.playSongs(playlistSongs(lib, playlist), 0, { shuffle: !!cmd.shuffle });
      break;
    }
  }
}

export function wireLink(): void {
  if (wired || isAndroid) return;
  wired = true;
  usePlayer.subscribe(() => report());
  useSettings.subscribe((s, b) => { if (s.volume !== b.volume) report(); });
  useLibrary.subscribe((s, b) => { if (s.favorites !== b.favorites) report(); });
  setInterval(() => { if (usePlayer.getState().playing) report(); }, 1000);
  report(true);
  on('link:devices', (devices: LinkDeviceInfo[]) => useLinkDevices.setState({ devices, at: Date.now() }));
  refreshDevices();
  // Phones go offline quietly: look again now and then.
  setInterval(refreshDevices, 5000);

  on('link:command', (cmd: any) => {
    applyPlayerCommand(cmd);
    setTimeout(() => report(true), 200);
  });

  on('link:songs-added', (songs: Song[]) => {
    useLibrary.getState().addSongs(songs);
    toast(songs.length === 1 ? t('win_link_received_one', songs[0].title) : t('win_imported', songs.length), 'iphone');
  });

  on('link:apply', (change: any) => {
    const lib = useLibrary.getState();
    if (change.type === 'favorites') for (const id of change.ids ?? []) lib.setFavorite(id, change.on !== false);
    if (change.type === 'artwork') { const s = lib.byId.get(change.id); if (s) lib.updateSong(s.id, { artwork: (s.artwork ?? 0) + 1 }); }
    if (change.type === 'playlist') {
      const existing = lib.playlists.find((p) => !p.smart && p.name.toLowerCase() === String(change.name).toLowerCase());
      if (existing) {
        if (change.replace) lib.updatePlaylist(existing.id, { songIds: change.songIds });
        else lib.addToPlaylist(existing.id, change.songIds);
      } else lib.createPlaylist({ name: change.name, songIds: change.songIds });
      toast(t('win_link_playlist', change.name), 'music.note.list');
    }
  });
}
