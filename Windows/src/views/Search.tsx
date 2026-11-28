import { useEffect, useMemo, useRef, useState } from 'react';
import type { CatalogResults } from '../../shared/types';
import { t, useLanguage } from '../i18n';
import { albumGroups, artistGroups, musicSongs, playlistSongs, useLibrary } from '../store/library';
import { usePlayer } from '../store/player';
import { useUI } from '../store/ui';
import { Page } from '../components/Page';
import { Artwork, PlaylistArtwork } from '../components/Artwork';
import { Icon } from '../components/Icon';
import { Empty, SearchField, Spinner } from '../components/controls';
import { SongRow } from '../components/SongList';
import { CatalogResultsView } from './Fetch';
import { fuzzyFilter } from '../lib/search';
import { api } from '../lib/bridge';

export function SearchView({ inSheet }: { inSheet?: boolean }) {
  useLanguage();
  const lib = useLibrary();
  const [query, setQuery] = useState('');
  const [history, setHistory] = useState<string[]>([]);
  const [online, setOnline] = useState<CatalogResults | null>(null);
  const [onlineState, setOnlineState] = useState<'idle' | 'loading' | 'error'>('idle');
  const [showAll, setShowAll] = useState(false);
  const timer = useRef(0);
  const ui = useUI.getState();
  useEffect(() => { void api.store.load<string[]>('search-history').then((h) => setHistory(h ?? [])); }, []);
  const remember = (q: string) => {
    const next = [q, ...history.filter((h) => h.toLowerCase() !== q.toLowerCase())].slice(0, 12);
    setHistory(next);
    void api.store.save('search-history', next);
  };
  const q = query.trim();
  const songs = useMemo(() => (q ? fuzzyFilter(musicSongs(lib), q, (s) => [s.title, s.artist, s.album ?? '', s.genre ?? ''], 300) : []), [q, lib.revision]);
  const albums = useMemo(() => (q ? fuzzyFilter(albumGroups(lib), q, (a) => [a.name, a.artist], 30) : []), [q, lib.revision]);
  const artists = useMemo(() => (q ? fuzzyFilter(artistGroups(lib), q, (a) => [a.name], 30) : []), [q, lib.revision]);
  const playlists = useMemo(() => (q ? fuzzyFilter(lib.playlists, q, (p) => [p.name, p.description ?? ''], 30) : []), [q, lib.playlists]);
  useEffect(() => { setOnline(null); setOnlineState('idle'); setShowAll(false); window.clearTimeout(timer.current); if (q.length > 1) timer.current = window.setTimeout(() => remember(q), 1500); }, [q]);
  const searchOnline = async () => {
    setOnlineState('loading');
    try { setOnline(await api.catalog.search(q)); setOnlineState('idle'); remember(q); } catch { setOnlineState('error'); }
  };
  const nothing = q && !songs.length && !albums.length && !artists.length && !playlists.length;
  const go = (route: Parameters<typeof ui.push>[0]) => { remember(q); ui.push(route); };

  return (
    <Page title={t('searchview_title')} large={!inSheet} back={false}>
      <div className="page-pad" style={{ position: 'sticky', top: 'calc(var(--safe-top) + 4px)', zIndex: 5, marginBottom: 14 }}>
        <SearchField value={query} onChange={setQuery} placeholder={t('searchview_placeholder')} autoFocus onSubmit={() => q && remember(q)} />
      </div>
      {!q && (
        !musicSongs(lib).length ? <Empty icon="magnifyingglass" title={t('searchview_empty_library_title')} text={t('searchview_empty_library_description')} />
          : history.length ? (
            <section className="page-pad">
              <div className="row" style={{ marginBottom: 8 }}><h3 className="title3 grow">{t('searchview_recent_searches')}</h3><button className="link-btn" onClick={() => { setHistory([]); void api.store.save('search-history', []); }}>{t('searchview_clear_recent')}</button></div>
              <div className="row gap8" style={{ flexWrap: 'wrap' }}>
                {history.map((h) => <button key={h} className="pill press" style={{ height: 34, fontSize: 14, padding: '0 14px' }} onClick={() => setQuery(h)}><Icon name="clock" size={14} />{h}</button>)}
              </div>
            </section>
          ) : <Empty icon="magnifyingglass" title={t('searchview_empty_title')} text={t('searchview_empty_description')} />
      )}
      {q && (
        <div className="col gap16">
          {artists.length > 0 && (
            <section><h3 className="title3 page-pad">{t('searchview_searched_artists')}</h3>
              <div className="rail">{artists.slice(0, 12).map((a) => (
                <button key={a.id} className="tile press" style={{ width: 110, textAlign: 'center' }} onClick={() => go({ name: 'artist', id: a.id })}>
                  <Artwork song={a.cover} size={110} round shadow symbol="person.fill" /><span className="tile-title clamp2">{a.name}</span>
                </button>
              ))}</div>
            </section>
          )}
          {songs.length > 0 && (
            <section><h3 className="title3 page-pad" style={{ marginBottom: 4 }}>{t('searchview_searched_songs')}</h3>
              {songs.slice(0, showAll ? 300 : 8).map((s, i) => <SongRow key={s.id} song={s} index={i} context={songs} onPlay={() => { remember(q); usePlayer.getState().playSong(s, songs); }} />)}
              {songs.length > 8 && !showAll && <button className="link-btn page-pad" style={{ marginTop: 8 }} onClick={() => setShowAll(true)}>{t('searchview_show_all_results', songs.length)}</button>}
            </section>
          )}
          {albums.length > 0 && (
            <section><h3 className="title3 page-pad">{t('searchview_searched_albums')}</h3>
              <div className="rail">{albums.map((a) => (
                <button key={a.id} className="tile press" style={{ width: 150 }} onClick={() => go({ name: 'album', id: a.id })}>
                  <Artwork song={a.cover} size={150} radius={13} shadow /><span className="tile-title truncate">{a.name}</span><span className="tile-sub truncate">{a.artist}</span>
                </button>
              ))}</div>
            </section>
          )}
          {playlists.length > 0 && (
            <section><h3 className="title3 page-pad">{t('searchview_searched_playlists')}</h3>
              <div className="rail">{playlists.map((p) => (
                <button key={p.id} className="tile press" style={{ width: 150 }} onClick={() => go({ name: 'playlist', id: p.id })}>
                  <PlaylistArtwork cover={p.cover} songs={playlistSongs(lib, p)} size={150} radius={13} /><span className="tile-title truncate">{p.name}</span>
                </button>
              ))}</div>
            </section>
          )}
          {nothing && <Empty icon="magnifyingglass" title={t('searchview_no_results')} text={t('searchview_no_results_for_query', q)} />}
          <section>
            {onlineState === 'idle' && !online && (
              <div className="page-pad"><button className="smart-card row gap12 press" style={{ width: '100%' }} onClick={searchOnline}>
                <span className="cell-icon" style={{ background: 'rgba(255,0,0,0.14)', color: '#ff3b30' }}><Icon name="globe" size={18} /></span>
                <span className="col grow" style={{ textAlign: 'left' }}><span className="headline">{t('fetchview_search_youtube_music')}</span><span className="caption secondary">“{q}”</span></span>
                <Icon name="chevron.right" size={16} className="tertiary" />
              </button></div>
            )}
            {onlineState === 'loading' && <div className="empty" style={{ padding: 30 }}><Spinner size={24} /></div>}
            {onlineState === 'error' && <p className="page-pad secondary">{t('catalog_network_error')}</p>}
            {online && <><h3 className="title2 page-pad" style={{ margin: '10px 0' }}>YouTube Music</h3><CatalogResultsView results={online} limit={10} /></>}
          </section>
        </div>
      )}
    </Page>
  );
}
