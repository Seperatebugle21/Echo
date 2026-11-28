import { useMemo, useState } from 'react';
import { t, useLanguage } from '../../i18n';
import { albumGroups, artistGroups, favoriteSongs, musicSongs, playlistSongs, useLibrary } from '../../store/library';
import { usePlayer } from '../../store/player';
import { usePodcasts } from '../../store/podcasts';
import { useUI, type Route } from '../../store/ui';
import { Icon } from '../Icon';
import { Artwork, PlaylistArtwork } from '../Artwork';
import { openMenu } from '../controls';
import { confirm } from '../../store/ui';

// Your library on the left: shortcuts, then playlists, albums, artists or
// podcasts with their covers. Collapses to covers only.

type Kind = 'playlists' | 'albums' | 'artists' | 'podcasts';

function isRoute(a: Route | undefined, b: Route): boolean { return !!a && JSON.stringify(a) === JSON.stringify(b); }

export function Sidebar() {
  useLanguage();
  const lib = useLibrary();
  const pod = usePodcasts();
  const collapsed = useUI((s) => s.sidebarCollapsed);
  const top = useUI((s) => s.stacks[s.tab]?.at(-1));
  const playingId = usePlayer((s) => s.queue[s.index]?.id);
  const [kind, setKind] = useState<Kind>('playlists');
  const [sort, setSort] = useState<'recent' | 'name'>('recent');
  const ui = useUI.getState();
  const go = (r: Route) => ui.push(r);

  const shortcuts: { route: Route; icon: string; label: string; count: number; color: string }[] = [
    { route: { name: 'songs' }, icon: 'music.note', label: t('libraryview_songs'), count: musicSongs(lib).length, color: '#ec4899' },
    { route: { name: 'favorites' }, icon: 'heart.fill', label: t('libraryview_favorites'), count: favoriteSongs(lib).length, color: '#f43f5e' },
    { route: { name: 'favoriteAlbums' }, icon: 'square.stack.fill', label: t('library_favorite_albums'), count: lib.favoriteAlbums.length, color: '#8b5cf6' },
    { route: { name: 'recentAdded' }, icon: 'plus.circle', label: t('libraryview_recent_added'), count: 0, color: '#10b981' },
    { route: { name: 'recentPlayed' }, icon: 'clock', label: t('libraryview_recent_played'), count: 0, color: '#0ea5e9' },
  ];

  const list = useMemo(() => {
    const collator = new Intl.Collator(undefined, { sensitivity: 'base', numeric: true });
    if (kind === 'playlists') {
      const items = lib.playlists.map((p) => ({ key: p.id, route: { name: 'playlist', id: p.id } as Route, title: p.nameKey ? t(p.nameKey) : p.name, sub: `${p.smart ? t('smart_editor_title') : t('collection_kind_playlist')} · ${playlistSongs(lib, p).length}`, art: <PlaylistArtwork cover={p.cover} songs={playlistSongs(lib, p)} size={42} radius={7} />, time: p.updatedAt, playing: playlistSongs(lib, p).some((s) => s.id === playingId), menu: (e: React.MouseEvent) => openMenu(e, [
        { label: t('home_play'), icon: 'play.fill', action: () => usePlayer.getState().playSongs(playlistSongs(lib, p)) },
        { label: t('shuffle_action'), icon: 'shuffle', action: () => usePlayer.getState().playSongs(playlistSongs(lib, p), 0, { shuffle: true }) },
        { label: t('action_edit_playlist'), icon: 'pencil', action: () => ui.openSheet({ kind: 'playlistEditor', playlistId: p.id }) },
        { label: t('action_delete_playlist'), icon: 'trash', destructive: true, action: async () => { if (await confirm({ title: t('action_delete_playlist'), message: p.name, confirm: t('action_delete'), destructive: true })) useLibrary.getState().deletePlaylist(p.id); } },
      ]) }));
      return sort === 'name' ? items.sort((a, b) => collator.compare(a.title, b.title)) : items.sort((a, b) => b.time - a.time);
    }
    if (kind === 'albums') {
      const items = albumGroups(lib).map((a) => ({ key: a.id, route: { name: 'album', id: a.id } as Route, title: a.name, sub: a.artist, art: <Artwork song={a.cover} size={42} radius={7} symbol="square.stack" />, time: Math.max(...a.songs.map((s) => s.lastPlayed ?? s.dateAdded)), playing: a.songs.some((s) => s.id === playingId), menu: undefined }));
      return sort === 'name' ? items : items.sort((a, b) => b.time - a.time);
    }
    if (kind === 'artists') {
      const items = artistGroups(lib).map((a) => ({ key: a.id, route: { name: 'artist', id: a.id } as Route, title: a.name, sub: t('libraryview_songs_count', a.songs.length), art: <Artwork song={a.cover} size={42} round symbol="person.fill" />, time: Math.max(...a.songs.map((s) => s.lastPlayed ?? s.dateAdded)), playing: a.songs.some((s) => s.id === playingId), menu: undefined }));
      return sort === 'name' ? items : items.sort((a, b) => b.time - a.time);
    }
    const shows = pod.saved.map((id) => pod.shows[id]).filter(Boolean);
    return shows.map((s) => ({ key: s.id, route: { name: 'podcast', show: s } as Route, title: s.title, sub: s.author, art: <Artwork url={s.artwork} size={42} radius={7} symbol="dot.radiowaves" />, time: 0, playing: false, menu: undefined }));
  }, [kind, sort, lib.revision, lib.playlists, lib.favoriteRevision, pod.saved, pod.shows, playingId]);

  return (
    <aside className={`sidebar panel ${collapsed ? 'collapsed' : ''}`}>
      <div className="sidebar-head">
        <button className="row gap8 sidebar-title" onClick={() => useUI.setState({ sidebarCollapsed: !collapsed })} title={t('libraryview_your_library')}>
          <Icon name="square.stack" size={18} weight={2.3} />{!collapsed && <span>{t('libraryview_your_library')}</span>}
        </button>
        {!collapsed && <button className="icon-btn" aria-label={t('library_add_title')} title={t('library_add_title')} onClick={() => ui.openSheet({ kind: 'libraryAdd' })}><Icon name="plus" size={18} /></button>}
      </div>
      <div className="sidebar-links">
        {shortcuts.map((s) => (
          <button key={s.label} className={`side-link ${isRoute(top, s.route) ? 'on' : ''}`} title={s.label} onClick={() => go(s.route)}>
            <span className="side-link-icon" style={{ color: s.color, background: `color-mix(in srgb, ${s.color} 15%, transparent)` }}><Icon name={s.icon} size={15} weight={2.3} /></span>
            {!collapsed && <span className="grow truncate">{s.label}</span>}
            {!collapsed && s.count > 0 && <span className="caption tertiary mono-digits">{s.count}</span>}
          </button>
        ))}
      </div>
      {!collapsed && (
        <div className="sidebar-filters">
          {(['playlists', 'albums', 'artists', ...(pod.saved.length ? ['podcasts'] : [])] as Kind[]).map((k) => (
            <button key={k} className={`chip ${kind === k ? 'on' : ''}`} onClick={() => setKind(k)}>
              {t(k === 'playlists' ? 'libraryview_playlists' : k === 'albums' ? 'libraryview_albums' : k === 'artists' ? 'libraryview_artists' : 'podcasts_title')}
            </button>
          ))}
        </div>
      )}
      {!collapsed && kind !== 'podcasts' && (
        <div className="row sidebar-sort">
          <button className="row gap6 caption secondary" onClick={() => setSort(sort === 'recent' ? 'name' : 'recent')}>
            <Icon name="arrow.up.arrow.down" size={13} />{sort === 'recent' ? t('win_sort_recent') : t('songsview_sort_name')}
          </button>
          <span className="grow" />
          {kind === 'playlists' && <button className="icon-btn" style={{ width: 28, height: 28 }} title={t('library_add_smart')} aria-label={t('library_add_smart')} onClick={() => ui.openSheet({ kind: 'playlistEditor', smart: true })}><Icon name="sparkles" size={14} /></button>}
        </div>
      )}
      <div className="sidebar-list">
        {list.map((item) => (
          <button key={item.key} className={`side-item ${isRoute(top, item.route) ? 'on' : ''}`} title={item.title} onClick={() => go(item.route)} onContextMenu={item.menu}>
            {item.art}
            {!collapsed && (
              <span className="col grow" style={{ minWidth: 0 }}>
                <span className={`truncate side-item-title ${item.playing ? 'accent' : ''}`}>{item.title}</span>
                <span className="truncate caption secondary">{item.sub}</span>
              </span>
            )}
            {!collapsed && item.playing && <Icon name="speaker.wave.2.fill" size={14} className="accent" />}
          </button>
        ))}
        {!list.length && !collapsed && (
          <div className="sidebar-empty">
            <span className="secondary caption">{kind === 'playlists' ? t('home_section_detail_playlists') : t('libraryview_no_songs')}</span>
            {kind === 'playlists' && <button className="btn btn-small" onClick={() => ui.openSheet({ kind: 'playlistEditor' })}><Icon name="plus" size={14} />{t('create_playlist_navigation_title')}</button>}
          </div>
        )}
      </div>
    </aside>
  );
}
