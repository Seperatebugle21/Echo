import type { Song } from '../../shared/types';
import { openMenu, type MenuItem } from './controls';
import { Artwork } from './Artwork';
import { usePlayer } from '../store/player';
import { albumKey, fold, songArtists, useLibrary } from '../store/library';
import { confirm, toast, useUI } from '../store/ui';
import { api, isAndroid } from '../lib/bridge';
import { t } from '../i18n';
import { onlineDevices } from '../lib/link';
import { isPaired, upload, useLinkClient } from '../lib/linkClient';
import { useOnline } from '../store/online';
import type { ShareSubject } from '../lib/share';

/** "Send to friends" (Echo Online), when signed in. */
export function onlineItems(subject: ShareSubject): MenuItem[] {
  if (!useOnline.getState().session) return [];
  return [{ label: t('online_send_to_friends'), icon: 'paperplane', action: () => useUI.getState().openSheet({ kind: 'onlineSend', subject }) }];
}

interface Options { context?: Song[]; playlistId?: string; playlistIndex?: number; minimize?: boolean; queueIndex?: number }

export function songMenuItems(song: Song, options: Options = {}): MenuItem[] {
  const lib = useLibrary.getState();
  const player = usePlayer.getState();
  const ui = useUI.getState();
  const inLibrary = lib.byId.has(song.id);
  const favorite = lib.favorites.includes(song.id);
  const items: MenuItem[] = [
    { label: t('action_play_now'), icon: 'play.fill', action: () => player.playSong(song, options.context) },
    { label: t('action_play_next'), icon: 'text.insert', action: () => { player.playNext([song]); toast(t('action_play_next'), 'text.insert'); } },
    { label: t('action_add_to_queue'), icon: 'text.append', action: () => { player.addToQueue([song]); toast(t('action_add_to_queue'), 'text.append'); } },
    { separator: true, label: '' },
  ];
  if (inLibrary && !song.podcastEpisodeID) {
    items.push(
      { label: t('action_add_to_playlist'), icon: 'music.note.list', action: () => ui.openSheet({ kind: 'playlistPicker', songs: [song] }) },
      { label: favorite ? t('action_remove_from_favorites') : t('action_add_to_favorites'), icon: favorite ? 'heart.fill' : 'heart', action: () => lib.toggleFavorite(song.id) },
      { separator: true, label: '' },
    );
    const albumArtist = song.albumArtist?.trim() || song.artist.split(/,| & | feat\.? /i)[0].trim();
    if (song.album) items.push({ label: t('win_go_to_album'), icon: 'square.stack', action: () => { ui.closeNowPlaying(); ui.closeAllSheets(); ui.push({ name: 'album', id: albumKey(song.album!, albumArtist) }); } });
    items.push({ label: t('win_go_to_artist'), icon: 'person.fill', action: () => { ui.closeNowPlaying(); ui.closeAllSheets(); ui.push({ name: 'artist', id: fold(songArtists(song)[0] ?? song.artist) }); } });
    items.push(
      { label: t('action_edit_info'), icon: 'pencil', action: () => ui.openSheet({ kind: 'editSong', song }) },
      { label: t('share_title'), icon: 'square.and.arrow.up', action: () => ui.openSheet({ kind: 'share', subject: { kind: 'song', song } }) },
      ...onlineItems({ kind: 'song', song }),
    );
    if (!isAndroid) items.push({ label: t('win_show_in_explorer'), icon: 'folder', action: () => void api.library.reveal(song.file) });
    // Echo Link: straight to a connected phone (Windows) or to the PC (Android).
    for (const d of isAndroid ? [] : onlineDevices()) {
      items.push({ label: t('win_link_send_to_device', d.name), icon: 'iphone', action: () => void api.link.deviceJob(d.id, { type: 'receive', songIds: [song.id], favorites: favorite ? [song.id] : [] }).then(() => toast(t('win_link_sent_to_phone', 1), 'iphone')) });
    }
    if (isAndroid && isPaired()) items.push({ label: t('win_link_send_to_device', useLinkClient.getState().pcName), icon: 'desktopcomputer', action: () => void upload([song]) });
  }
  if (options.playlistId != null && options.playlistIndex != null) {
    items.push({ separator: true, label: '' }, { label: t('win_remove_from_playlist'), icon: 'minus.circle.fill', destructive: true, action: () => lib.removeFromPlaylist(options.playlistId!, options.playlistIndex!) });
  }
  if (options.queueIndex != null && options.queueIndex !== player.index) {
    items.push({ separator: true, label: '' }, { label: t('win_remove_from_queue'), icon: 'xmark', destructive: true, action: () => player.removeFromQueue(options.queueIndex!) });
  }
  if (options.minimize) items.push({ separator: true, label: '' }, { label: t('win_minimize_player'), icon: 'chevron.down', action: () => useUI.setState({ miniMinimized: true }) });
  if (inLibrary && !song.podcastEpisodeID && !options.minimize) {
    items.push({ separator: true, label: '' }, {
      label: t('action_delete'), icon: 'trash', destructive: true,
      action: async () => {
        const ok = await confirm({ title: t('alert_delete_single_song_title'), message: t('alert_delete_single_song_message', song.title), confirm: t('action_delete'), destructive: true });
        if (ok) await lib.removeSongs([song.id]);
      },
    });
  }
  return items.filter((item, i, all) => !(item.separator && (i === 0 || all[i - 1]?.separator || i === all.length - 1)));
}

export function showSongMenu(e: React.MouseEvent | { clientX: number; clientY: number; preventDefault?: () => void }, song: Song, options: Options = {}) {
  const live = useLibrary.getState().byId.get(song.id) ?? song;
  openMenu(e as any, songMenuItems(live, options), (
    <>
      <Artwork song={live} size={40} radius={8} />
      <div className="col grow" style={{ minWidth: 0 }}>
        <span className="truncate" style={{ fontWeight: 600, fontSize: 14 }}>{live.title}</span>
        <span className="truncate secondary caption">{live.artist}</span>
      </div>
    </>
  ));
}
