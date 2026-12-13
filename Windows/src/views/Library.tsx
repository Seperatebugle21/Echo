import { useMemo, useState } from 'react';
import type { Song } from '../../shared/types';
import { t, useLanguage } from '../i18n';
import { albumGroups, albumKey, artistGroups, favoriteSongs, musicSongs, playlistSongs, recentlyAdded, recentlyPlayed, sortedSongs, useLibrary, type Playlist } from '../store/library';
import { usePlayer } from '../store/player';
import { useUI, confirm } from '../store/ui';
import { usePodcasts } from '../store/podcasts';
import { Page, GlassIconButton } from '../components/Page';
import { Artwork, Mosaic, PlaylistArtwork } from '../components/Artwork';
import { Icon } from '../components/Icon';
import { SearchField, Empty, openMenu, Segmented } from '../components/controls';
import { SongList } from '../components/SongList';
import { CollectionPage } from '../components/CollectionPage';
import { onlineItems } from '../components/SongMenu';
import { useOnline } from '../store/online';
import { artURL, coverURL } from '../lib/bridge';
import { totalDuration } from '../lib/format';
import { AccountIssueBanner, AccountMissingTracks } from './AccountPlaylists';
import { missingTracks } from '../store/accountPlaylists';
import { fuzzyFilter } from '../lib/search';

function FeatureCard({ title, subtitle, art, onClick }: { title: string; subtitle: string; art: React.ReactNode; onClick: () => void }) {
  return (
    <button className="feature-card press" onClick={onClick}>
      <div className="feature-art">{art}</div>
      <span className="headline truncate" style={{ width: '100%' }}>{title}</span>
      <span className="caption secondary truncate" style={{ width: '100%' }}>{subtitle}</span>
    </button>
  );
}

function CollectionCard({ title, subtitle, icon, songs, onClick }: { title: string; subtitle: string; icon: string; songs: Song[]; onClick: () => void }) {
  return (
    <button className="collection-card press" onClick={onClick}>
      <Mosaic songs={songs} size={64} radius={12} />
      <div className="col grow" style={{ minWidth: 0, textAlign: 'left' }}>
        <span className="row gap6 headline"><Icon name={icon} size={15} className="accent" />{title}</span>
        <span className="caption secondary truncate">{subtitle}</span>
      </div>
      <Icon name="chevron.right" size={16} className="tertiary" />
    </button>
  );
}

export function LibraryView() {
  useLanguage();
  const lib = useLibrary();
  const ui = useUI.getState();
  const songs = musicSongs(lib);
  const favs = favoriteSongs(lib);
  const albums = albumGroups(lib);
  const artists = artistGroups(lib);
  const added = recentlyAdded(lib);
  const played = recentlyPlayed(lib);
  const podcasts = usePodcasts();
  return (
    <Page title={t('libraryview_title')} trailing={<GlassIconButton icon="plus" label={t('library_add_title')} onClick={() => ui.openSheet({ kind: 'libraryAdd' })} />}>
      <section className="reveal">
        <h2 className="title2 page-pad" style={{ margin: '4px 0 6px' }}>{t('libraryview_your_library')}</h2>
        <div className="rail" style={{ paddingTop: 8 }}>
          <FeatureCard title={t('libraryview_songs')} subtitle={t('libraryview_songs_count', songs.length)} art={<Mosaic songs={added} size="100%" radius={18} />} onClick={() => ui.push({ name: 'songs' })} />
          <FeatureCard title={t('libraryview_playlists')} subtitle={t('libraryview_playlists_count', lib.playlists.length)}
            art={lib.playlists[0] ? <PlaylistArtwork cover={lib.playlists[0].cover} songs={playlistSongs(lib, lib.playlists[0])} size="100%" radius={18} /> : <Artwork size="100%" radius={18} symbol="music.note.list" />} onClick={() => ui.push({ name: 'playlists' })} />
          <FeatureCard title={t('libraryview_favorites')} subtitle={t('libraryview_songs_count', favs.length)}
            art={<div className="fav-art"><Icon name="heart.fill" size={44} /></div>} onClick={() => ui.push({ name: 'favorites' })} />
          <FeatureCard title={t('library_favorite_albums')} subtitle={t('libraryview_albums_count', lib.favoriteAlbums.length)}
            art={<div className="fav-art albums"><Icon name="square.stack.fill" size={44} /></div>} onClick={() => ui.push({ name: 'favoriteAlbums' })} />
        </div>
      </section>
      <section className="reveal page-pad" style={{ ['--i' as any]: 1, marginTop: 20 }}>
        <h2 className="title2" style={{ margin: '0 0 12px' }}>{t('libraryview_collections')}</h2>
        <div className="collection-grid">
          <CollectionCard title={t('libraryview_artists')} subtitle={t('libraryview_artists_count', artists.length)} icon="person.2.fill" songs={artists.slice(0, 8).map((a) => a.cover!).filter(Boolean)} onClick={() => ui.push({ name: 'artists' })} />
          <CollectionCard title={t('libraryview_albums')} subtitle={t('libraryview_albums_count', albums.length)} icon="square.stack.fill" songs={albums.slice(0, 8).map((a) => a.cover!).filter(Boolean)} onClick={() => ui.push({ name: 'albums' })} />
          <CollectionCard title={t('libraryview_recent_added')} subtitle={added[0]?.title ?? t('libraryview_no_songs')} icon="plus.circle" songs={added.slice(0, 8)} onClick={() => ui.push({ name: 'recentAdded' })} />
          <CollectionCard title={t('libraryview_recent_played')} subtitle={played[0]?.title ?? t('libraryview_nothing_played')} icon="clock" songs={played.slice(0, 8)} onClick={() => ui.push({ name: 'recentPlayed' })} />
        </div>
      </section>
      {(podcasts.saved.length > 0 || Object.keys(podcasts.downloads).length > 0) && (
        <section className="reveal page-pad" style={{ ['--i' as any]: 2, marginTop: 26 }}>
          <h2 className="title2" style={{ margin: '0 0 12px' }}>{t('podcasts_title')}</h2>
          <div className="collection-grid">
            <button className="collection-card press" onClick={() => ui.setTab('podcasts')}>
              <span className="cell-icon" style={{ width: 64, height: 64, borderRadius: 12, background: 'linear-gradient(135deg,#bf5af2,#5e5ce6)', color: '#fff' }}><Icon name="dot.radiowaves" size={28} /></span>
              <div className="col grow" style={{ textAlign: 'left' }}><span className="headline">{t('podcasts_saved_shows')}</span><span className="caption secondary">{podcasts.saved.length}</span></div>
              <Icon name="chevron.right" size={16} className="tertiary" />
            </button>
            <button className="collection-card press" onClick={() => ui.setTab('podcasts')}>
              <span className="cell-icon" style={{ width: 64, height: 64, borderRadius: 12, background: 'linear-gradient(135deg,#30d158,#0a84ff)', color: '#fff' }}><Icon name="arrow.down.circle.fill" size={28} /></span>
              <div className="col grow" style={{ textAlign: 'left' }}><span className="headline">{t('podcasts_downloads')}</span><span className="caption secondary">{Object.keys(podcasts.downloads).length}</span></div>
              <Icon name="chevron.right" size={16} className="tertiary" />
            </button>
          </div>
        </section>
      )}
    </Page>
  );
}

// MARK: Songs

type Sort = 'name' | 'added' | 'played';

export function SongsView({ title, source, sortable = true, emptyKey }: { title?: string; source?: Song[]; sortable?: boolean; emptyKey?: string }) {
  useLanguage();
  const lib = useLibrary();
  const [query, setQuery] = useState('');
  const [sort, setSort] = useState<Sort>('name');
  const base = source ?? (sort === 'name' ? sortedSongs(lib) : sort === 'added' ? recentlyAdded(lib) : [...musicSongs(lib)].sort((a, b) => (b.lastPlayed ?? 0) - (a.lastPlayed ?? 0)));
  const songs = useMemo(() => (query.trim() ? fuzzyFilter(base, query, (s) => [s.title, s.artist, s.album ?? '']) : base), [base, query]);
  return (
    <Page title={title ?? t('songsview_title')} back trailing={sortable ? (
      <GlassIconButton icon="arrow.up.arrow.down" label={t('MUSIC_APP_SORT_MENU_SELECTION_HEADER_TITLE')} onClick={(e) => openMenu(e, [
        { label: t('songsview_sort_name'), checked: sort === 'name', action: () => setSort('name') },
        { label: t('songsview_sort_date_added'), checked: sort === 'added', action: () => setSort('added') },
        { label: t('songsview_sort_last_played'), checked: sort === 'played', action: () => setSort('played') },
      ])} />
    ) : undefined}>
      <div className="page-pad row gap10" style={{ marginBottom: 12, flexWrap: 'wrap' }}>
        <SearchField value={query} onChange={setQuery} placeholder={t('songsview_search_prompt')} style={{ flex: 1, minWidth: 220 }} />
        <button className="btn btn-tinted" disabled={!songs.length} onClick={() => usePlayer.getState().playSongs(songs)}><Icon name="play.fill" size={15} />{t('home_play')}</button>
        <button className="btn btn-tinted" disabled={songs.length < 2} onClick={() => usePlayer.getState().playSongs(songs, 0, { shuffle: true })}><Icon name="shuffle" size={16} />{t('shuffle_action')}</button>
      </div>
      {songs.length ? <SongList songs={songs} /> : <Empty icon="music.note" title={t(emptyKey ?? 'libraryview_no_songs')} text={query ? t('catalog_no_search_results') : t('homeview_empty_description')} />}
    </Page>
  );
}

export function FavoritesView() {
  const lib = useLibrary();
  return <SongsView title={t('libraryview_favorites')} source={favoriteSongs(lib)} sortable={false} emptyKey="libraryview_favorites" />;
}
export function RecentAddedView() {
  const lib = useLibrary();
  return <SongsView title={t('libraryview_recent_added')} source={recentlyAdded(lib).slice(0, 300)} sortable={false} />;
}
export function RecentPlayedView() {
  const lib = useLibrary();
  return <SongsView title={t('libraryview_recent_played')} source={recentlyPlayed(lib).slice(0, 300)} sortable={false} emptyKey="libraryview_nothing_played" />;
}
export function SmartSongsView({ title, songs }: { title: string; songs: Song[] }) {
  const lib = useLibrary();
  const live = songs.map((s) => lib.byId.get(s.id) ?? s);
  return (
    <CollectionPage title={title} kind={t('collection_kind_playlist')} songs={live} artworkURL={live[0]?.artwork ? artURL(live[0].id, live[0].artwork, 'small') : undefined}
      artwork={<Mosaic songs={live} size="100%" radius={18} />} meta={`${t('libraryview_songs_count', live.length)} · ${totalDuration(live.reduce((a, s) => a + s.duration, 0))}`}>
      {(filtered, tint) => <SongList songs={filtered} tint={tint} />}
    </CollectionPage>
  );
}

// MARK: Albums

export function AlbumsView({ favoritesOnly }: { favoritesOnly?: boolean }) {
  useLanguage();
  const lib = useLibrary();
  const [query, setQuery] = useState('');
  let albums = albumGroups(lib);
  if (favoritesOnly) {
    const keys = new Set(lib.favoriteAlbums.map((a) => albumKey(a.name, a.artist)));
    albums = albums.filter((a) => keys.has(a.id));
  }
  const filtered = query.trim() ? fuzzyFilter(albums, query, (a) => [a.name, a.artist]) : albums;
  return (
    <Page title={t(favoritesOnly ? 'library_favorite_albums' : 'libraryview_albums')} back>
      <div className="page-pad" style={{ marginBottom: 14, maxWidth: 460 }}><SearchField value={query} onChange={setQuery} placeholder={t('libraryview_search_albums')} /></div>
      {filtered.length ? (
        <div className="page-pad cover-grid">
          {filtered.map((a) => (
            <button key={a.id} className="grid-tile press" onClick={() => useUI.getState().push({ name: 'album', id: a.id })}
              onContextMenu={(e) => openMenu(e, [
                { label: t('home_play'), icon: 'play.fill', action: () => usePlayer.getState().playSongs(a.songs) },
                { label: t('shuffle_action'), icon: 'shuffle', action: () => usePlayer.getState().playSongs(a.songs, 0, { shuffle: true }) },
                { label: t('action_play_next'), icon: 'text.insert', action: () => usePlayer.getState().playNext(a.songs) },
                { label: lib.favoriteAlbums.some((f) => albumKey(f.name, f.artist) === a.id) ? t('album_remove_favorite') : t('album_add_favorite'), icon: 'heart', action: () => lib.toggleFavoriteAlbum(a.name, a.artist) },
                { label: t('share_title'), icon: 'square.and.arrow.up', action: () => useUI.getState().openSheet({ kind: 'share', subject: { kind: 'album', id: a.id } }) },
                ...onlineItems({ kind: 'album', id: a.id }),
              ])}>
              <Artwork song={a.cover} size="100%" radius={13} shadow symbol="square.stack" />
              <span className="tile-title truncate">{a.name}</span>
              <span className="tile-sub truncate">{a.artist}{a.year ? ` · ${a.year}` : ''}</span>
            </button>
          ))}
        </div>
      ) : <Empty icon="square.stack" title={t(favoritesOnly ? 'library_favorite_albums' : 'libraryview_albums')} text={favoritesOnly ? t('home_section_detail_favoriteAlbums') : undefined} />}
    </Page>
  );
}

export function AlbumDetail({ id }: { id: string }) {
  useLanguage();
  const lib = useLibrary();
  const album = albumGroups(lib).find((a) => a.id === id);
  if (!album) return <Page title={t('catalog_album')} back><Empty icon="square.stack" title={t('catalog_empty')} /></Page>;
  const favorite = lib.favoriteAlbums.some((f) => albumKey(f.name, f.artist) === id);
  const total = album.songs.reduce((a, s) => a + s.duration, 0);
  const numbered = album.songs.some((s) => s.trackNumber);
  return (
    <CollectionPage title={album.name} kind={t('collection_kind_album')} songs={album.songs}
      artworkURL={album.cover ? artURL(album.cover.id, album.cover.artwork, 'small') : undefined}
      artwork={<Artwork song={album.cover} size="100%" radius={18} large symbol="square.stack" />}
      subtitle={<button className="link-btn" style={{ color: 'inherit', fontSize: 'inherit', fontWeight: 600 }} onClick={() => useUI.getState().push({ name: 'artist', id: artistGroups(lib).find((a) => a.name.toLowerCase() === album.artist.toLowerCase())?.id ?? album.artist.toLowerCase() })}>{album.artist}</button>}
      meta={[album.year, album.songs[0]?.genre, `${t('libraryview_songs_count', album.songs.length)}, ${totalDuration(total)}`].filter(Boolean).join(' · ')}
      actions={<>
        <button className="btn collection-btn icon" aria-label={favorite ? t('album_remove_favorite') : t('album_add_favorite')} title={favorite ? t('album_remove_favorite') : t('album_add_favorite')} onClick={() => lib.toggleFavoriteAlbum(album.name, album.artist)}><Icon name={favorite ? 'heart.fill' : 'heart'} size={18} /></button>
        <button className="btn collection-btn icon" aria-label={t('share_title')} title={t('share_title')} onClick={() => useUI.getState().openSheet({ kind: 'share', subject: { kind: 'album', id: album.id } })}><Icon name="square.and.arrow.up" size={18} /></button>
        <button className="btn collection-btn icon" aria-label={t('album_find_missing')} title={t('album_find_missing')} onClick={() => useUI.getState().openSheet({ kind: 'albumMissing', albumId: album.id })}><Icon name="arrow.down.circle" size={18} /></button>
      </>}>
      {(filtered, tint) => <SongList songs={filtered} tint={tint} numbered={numbered} showArt={!numbered} subtitleFor={(s) => s.artist} />}
    </CollectionPage>
  );
}

// MARK: Artists

export function ArtistsView() {
  useLanguage();
  const lib = useLibrary();
  const [query, setQuery] = useState('');
  const artists = artistGroups(lib);
  const filtered = query.trim() ? fuzzyFilter(artists, query, (a) => [a.name]) : artists;
  return (
    <Page title={t('libraryview_artists')} back>
      <div className="page-pad" style={{ marginBottom: 14, maxWidth: 460 }}><SearchField value={query} onChange={setQuery} placeholder={t('libraryview_search_artists')} /></div>
      {filtered.length ? (
        <div className="page-pad cover-grid artists">
          {filtered.map((a) => (
            <button key={a.id} className="grid-tile press" style={{ textAlign: 'center' }} onClick={() => useUI.getState().push({ name: 'artist', id: a.id })}>
              <Artwork song={a.cover} size="100%" round shadow symbol="person.fill" />
              <span className="tile-title clamp2">{a.name}</span>
              <span className="tile-sub">{t('libraryview_songs_count', a.songs.length)}</span>
            </button>
          ))}
        </div>
      ) : <Empty icon="person.2.fill" title={t('libraryview_artists')} />}
    </Page>
  );
}

export function ArtistDetail({ id }: { id: string }) {
  useLanguage();
  const lib = useLibrary();
  const artist = artistGroups(lib).find((a) => a.id === id);
  if (!artist) return <Page title={t('catalog_artist')} back><Empty icon="person.fill" title={t('catalog_empty')} /></Page>;
  const albums = albumGroups(lib).filter((a) => a.songs.some((s) => artist.songs.includes(s)));
  const top = [...artist.songs].sort((a, b) => (b.playCount ?? 0) - (a.playCount ?? 0));
  return (
    <CollectionPage title={artist.name} kind={t('collection_kind_artist')} songs={top} round
      artworkURL={artist.cover ? artURL(artist.cover.id, artist.cover.artwork, 'small') : undefined}
      artwork={<Artwork song={artist.cover} size="100%" round large symbol="person.fill" />}
      meta={`${t('libraryview_songs_count', artist.songs.length)} · ${t('libraryview_albums_count', albums.length)}`}
      actions={<>
        <button className="btn collection-btn" onClick={() => useUI.getState().push({ name: 'onlineArtist', artist: { provider: 'youtubeMusic', id: '', name: artist.name } })}><Icon name="globe" size={17} />{t('artist_find_online')}</button>
        <button className="btn collection-btn icon" aria-label={t('share_title')} title={t('share_title')} onClick={() => useUI.getState().openSheet({ kind: 'share', subject: { kind: 'artist', id: artist.id } })}><Icon name="square.and.arrow.up" size={18} /></button>
        {useOnline.getState().session && <button className="btn collection-btn icon" aria-label={t('online_send_to_friends')} title={t('online_send_to_friends')} onClick={() => useUI.getState().openSheet({ kind: 'onlineSend', subject: { kind: 'artist', id: artist.id } })}><Icon name="paperplane" size={18} /></button>}
      </>}>
      {(filtered, tint) => (
        <>
          {albums.length > 0 && filtered.length === top.length && (
            <section style={{ marginBottom: 14 }}>
              <h3 className="title3 page-pad" style={{ margin: '6px 0 4px' }}>{t('libraryview_albums')}</h3>
              <div className="rail">
                {albums.map((a) => (
                  <button key={a.id} className="tile press" style={{ width: 150 }} onClick={() => useUI.getState().push({ name: 'album', id: a.id })}>
                    <Artwork song={a.cover} size={150} radius={13} shadow />
                    <span className="tile-title truncate">{a.name}</span>
                    <span className="tile-sub">{a.year ?? t('libraryview_songs_count', a.songs.length)}</span>
                  </button>
                ))}
              </div>
            </section>
          )}
          <h3 className="title3 page-pad" style={{ margin: '6px 0 4px' }}>{t('catalog_songs')}</h3>
          <SongList songs={filtered} tint={tint} subtitleFor={(s) => s.album ?? s.artist} />
        </>
      )}
    </CollectionPage>
  );
}

// MARK: Playlists

export function PlaylistsView() {
  useLanguage();
  const lib = useLibrary();
  const ui = useUI.getState();
  const [query, setQuery] = useState('');
  const playlists = query.trim() ? fuzzyFilter(lib.playlists, query, (p) => [p.name]) : lib.playlists;
  return (
    <Page title={t('libraryview_playlists')} back trailing={<GlassIconButton icon="plus" label={t('library_add_title')} onClick={(e) => openMenu(e, [
      { label: t('create_playlist_navigation_title'), icon: 'music.note.list', action: () => ui.openSheet({ kind: 'playlistEditor' }) },
      { label: t('smart_editor_title'), icon: 'sparkles', action: () => ui.openSheet({ kind: 'playlistEditor', smart: true }) },
    ])} />}>
      <div className="page-pad" style={{ marginBottom: 14, maxWidth: 460 }}><SearchField value={query} onChange={setQuery} placeholder={t('songsview_search_prompt')} /></div>
      {playlists.length ? (
        <div className="page-pad cover-grid">
          {playlists.map((p) => {
            const songs = playlistSongs(lib, p);
            return (
              <button key={p.id} className="grid-tile press" onClick={() => ui.push({ name: 'playlist', id: p.id })} onContextMenu={(e) => playlistMenu(e, p, songs)}>
                <div style={{ position: 'relative' }}>
                  <PlaylistArtwork cover={p.cover} songs={songs} size="100%" radius={13} />
                  {p.smart && <span className="smart-badge"><Icon name="sparkles" size={13} /></span>}
                  {p.onlineId && <span className="smart-badge" style={{ left: 'auto', right: 8 }} aria-label={t('online_shared_playlist')}><Icon name="person.2.fill" size={13} /></span>}
                </div>
                <span className="tile-title truncate">{p.nameKey ? t(p.nameKey) : p.name}</span>
                <span className="tile-sub">{t('libraryview_songs_count', songs.length)}</span>
              </button>
            );
          })}
        </div>
      ) : (
        <Empty icon="music.note.list" title={t('libraryview_playlists')} text={t('home_section_detail_playlists')}>
          <button className="btn btn-accent" style={{ marginTop: 10 }} onClick={() => ui.openSheet({ kind: 'playlistEditor' })}><Icon name="plus" size={17} />{t('create_playlist_navigation_title')}</button>
        </Empty>
      )}
    </Page>
  );
}

function playlistMenu(e: React.MouseEvent, p: Playlist, songs: Song[]) {
  const lib = useLibrary.getState();
  const ui = useUI.getState();
  openMenu(e, [
    { label: t('home_play'), icon: 'play.fill', action: () => usePlayer.getState().playSongs(songs) },
    { label: t('shuffle_action'), icon: 'shuffle', action: () => usePlayer.getState().playSongs(songs, 0, { shuffle: true }) },
    { label: t('action_play_next'), icon: 'text.insert', action: () => usePlayer.getState().playNext(songs) },
    { separator: true, label: '' },
    { label: t('share_title'), icon: 'square.and.arrow.up', action: () => ui.openSheet({ kind: 'share', subject: { kind: 'playlist', id: p.id } }) },
    ...onlineItems({ kind: 'playlist', id: p.id }),
    { label: t(p.onlineId ? 'online_shared_with_friends' : 'online_share_friends'), icon: 'person.2.fill', action: () => {
      const shared = p.onlineId && useOnline.getState().sharedPlaylists.some((x) => x.id === p.onlineId);
      if (shared) ui.push({ name: 'onlineShared', id: p.onlineId! }); else ui.openSheet({ kind: 'onlineSharePlaylist', playlistId: p.id });
    } },
    { separator: true, label: '' },
    { label: t('action_edit_playlist'), icon: 'pencil', action: () => ui.openSheet({ kind: 'playlistEditor', playlistId: p.id }) },
    { label: t('action_delete_playlist'), icon: 'trash', destructive: true, action: async () => {
      if (await confirm({ title: t('action_delete_playlist'), message: p.name, confirm: t('action_delete'), destructive: true })) {
        const top = (ui.stacks[ui.tab] ?? []).at(-1);
        if (top?.name === 'playlist' && top.id === p.id) ui.pop();
        lib.deletePlaylist(p.id);
      }
    } },
  ]);
}

export function PlaylistDetail({ id }: { id: string }) {
  useLanguage();
  const lib = useLibrary();
  const playlist = lib.playlists.find((p) => p.id === id);
  if (!playlist) return <Page title={t('catalog_playlist')} back><Empty icon="music.note.list" title={t('catalog_empty')} /></Page>;
  const songs = playlistSongs(lib, playlist);
  const total = songs.reduce((a, s) => a + s.duration, 0);
  const coverSrc = playlist.cover?.name ? coverURL(playlist.cover.name) : songs[0]?.artwork ? artURL(songs[0].id, songs[0].artwork, 'small') : undefined;
  const ui = useUI.getState();
  return (
    <CollectionPage title={playlist.nameKey ? t(playlist.nameKey) : playlist.name} kind={playlist.smart ? t('smart_editor_title') : t('collection_kind_playlist')} songs={songs}
      artworkURL={coverSrc} artwork={<PlaylistArtwork cover={playlist.cover} songs={songs} size="100%" radius={18} />}
      subtitle={playlist.description}
      meta={`${t('libraryview_songs_count', songs.length)} · ${totalDuration(total)}${playlist.smart ? ' · ' + t('smart_automatic_detail') : ''}`}
      actions={<>
        {!playlist.smart && <button className="btn collection-btn icon" title={t('playlist_add_songs')} aria-label={t('playlist_add_songs')} onClick={() => ui.openSheet({ kind: 'songPicker', playlistId: id })}><Icon name="plus" size={18} /></button>}
        <button className="btn collection-btn icon" title={t('share_title')} aria-label={t('share_title')} disabled={!songs.length} onClick={() => ui.openSheet({ kind: 'share', subject: { kind: 'playlist', id } })}><Icon name="square.and.arrow.up" size={18} /></button>
        {(playlist.onlineId || useOnline.getState().session) && <button className="btn collection-btn icon" title={t(playlist.onlineId ? 'online_shared_with_friends' : 'online_share_friends')} aria-label={t(playlist.onlineId ? 'online_shared_with_friends' : 'online_share_friends')}
          style={playlist.onlineId ? { color: 'var(--accent)' } : undefined}
          onClick={() => (playlist.onlineId && useOnline.getState().sharedPlaylists.some((x) => x.id === playlist.onlineId) ? ui.push({ name: 'onlineShared', id: playlist.onlineId }) : ui.openSheet({ kind: 'onlineSharePlaylist', playlistId: id }))}><Icon name="person.2.fill" size={18} /></button>}
        <button className="btn collection-btn icon" title={t('action_edit_playlist')} aria-label={t('action_edit_playlist')} onClick={(e) => playlistMenu(e, playlist, songs)}><Icon name="ellipsis" size={18} /></button>
      </>}>
      {(filtered, tint) => <>
        <AccountIssueBanner playlist={playlist} />
        {filtered.length
          ? <SongList songs={filtered} tint={tint} playlistId={playlist.smart ? undefined : id} draggable={!playlist.smart && filtered.length === songs.length} onMove={(from, to) => lib.movePlaylistItem(id, from, to)} />
          : songs.length || !missingTracks(playlist).length ? <Empty icon="music.note.list" title={playlist.smart ? t('smart_empty') : t('playlist_empty')} /> : null}
        {filtered.length === songs.length && <AccountMissingTracks playlist={playlist} />}
      </>}
    </CollectionPage>
  );
}
