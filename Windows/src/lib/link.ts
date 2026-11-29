import type { Song } from '../../shared/types';
import { api, on } from './bridge';
import { usePlayer, usePlaybackTime } from '../store/player';
import { useLibrary, playlistSongs } from '../store/library';
import { useSettings } from '../store/settings';
import { toast } from '../store/ui';
import { t } from '../i18n';

// Echo Link in the interface: what plays is reported to the connected phone,
// and its commands and transfers are applied to the player and the library.

let wired = false;
let last = '';
let lastSent = 0;

function snapshot() {
  const p = usePlayer.getState();
  const cur = p.current();
  const song = cur ? useLibrary.getState().byId.get(cur.id) ?? cur : null;
  const time = usePlaybackTime.getState();
  return {
    playing: p.playing, hasSong: !!song, songId: song?.id, title: song?.title, artist: song?.artist, album: song?.album, artwork: song?.artwork,
    position: Math.round(time.time * 10) / 10, duration: Math.round(time.duration * 10) / 10, volume: useSettings.getState().volume,
    shuffle: p.shuffle, repeat: p.repeat, index: 0,
    queue: p.queue.slice(p.index, p.index + 50).filter((s) => !s.podcastEpisodeID).map((s) => ({ id: s.id, title: s.title, artist: s.artist, album: s.album, duration: s.duration })),
  };
}

function report(force = false) {
  const snap = snapshot();
  const key = JSON.stringify({ ...snap, position: 0 });
  // Position changes are sent every few seconds; anything else at once.
  if (!force && key === last && Date.now() - lastSent < 4000) return;
  last = key;
  lastSent = Date.now();
  void api.link.player(snap);
}

export function wireLink(): void {
  if (wired) return;
  wired = true;
  usePlayer.subscribe(() => report());
  useSettings.subscribe((s, b) => { if (s.volume !== b.volume) report(); });
  setInterval(() => { if (usePlayer.getState().playing) report(); }, 1000);
  report(true);

  on('link:command', (cmd: any) => {
    const p = usePlayer.getState();
    const lib = useLibrary.getState();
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
      case 'playSongs': {
        const songs = (cmd.ids ?? []).map((id: string) => lib.byId.get(id)).filter(Boolean) as Song[];
        if (!songs.length) break;
        p.playSongs(songs, Math.max(0, Number(cmd.index) || 0), { shuffle: false, startAt: Number(cmd.position) || 0 });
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
