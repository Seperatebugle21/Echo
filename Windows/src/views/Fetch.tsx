import { memo, useEffect, useState } from 'react';
import type { CatalogResults, FetchItem, OnlineAlbum, OnlineArtist, OnlineTrack, ToolStatus, TrackCollection, ArtistPage } from '../../shared/types';
import { t, useLanguage } from '../i18n';
import { useFetch, etaText, transferCollection } from '../store/fetch';
import { useLibrary } from '../store/library';
import { usePlayer } from '../store/player';
import { confirm, toast, useUI } from '../store/ui';
import { Page, GlassIconButton } from '../components/Page';
import { Artwork } from '../components/Artwork';
import { Icon } from '../components/Icon';
import { Cell, Empty, Group, ProgressRing, SearchField, Segmented, Spinner } from '../components/controls';
import { Rail } from '../components/Cards';
import { CollectionPage } from '../components/CollectionPage';
import { api, isAndroid } from '../lib/bridge';
import { time, relativeDate } from '../lib/format';

const errorText = (e: unknown) => {
  const m = (e as Error)?.message ?? '';
  if (/catalog_|spotify_|fetch_/.test(m)) return t(m.match(/(catalog|spotify|fetch)_[a-z_]+/)![0]) || m;
  if (/network|fetch failed|ERR_|ENOTFOUND|timeout|aborted/i.test(m)) return t('catalog_network_error');
  return m || t('fetchurlviews_unknown_error');
};

export function TrackStatusButton({ track }: { track: OnlineTrack }) {
  // Only the status string is watched: the row is drawn again when it changes, not on every progress tick.
  useLibrary((l) => l.songs);
  const status = useFetch((f) => f.status(track));
  if (status === 'library') return <span className="status-chip ok" title={t('catalog_downloaded')}><Icon name="checkmark.circle.fill" size={20} /></span>;
  if (status === 'queued') return <span className="status-chip" title={t('catalog_queued')}><Spinner size={18} /></span>;
  return (
    <button className="icon-btn" title={status === 'failed' ? t('catalog_download_failed') : t('fetchurlviews_download')} aria-label={t('catalog_download_track', track.title)}
      onClick={async (e) => { e.stopPropagation(); await useFetch.getState().download([track]); toast(t('fetchurlviews_added_to_fetch'), 'arrow.down.circle.fill'); }}>
      <Icon name={status === 'failed' ? 'arrow.clockwise' : 'arrow.down.circle'} size={22} className="accent" />
    </button>
  );
}

export function OnlineTrackRow({ track, index, numbered }: { track: OnlineTrack; index?: number; numbered?: boolean }) {
  return (
    <div className="song-row" onDoubleClick={() => void useFetch.getState().download([track])}>
      {numbered ? <span className="track-no">{(index ?? 0) + 1}</span> : <Artwork url={track.artwork} size={48} radius={8} />}
      <div className="col grow" style={{ gap: 2 }}>
        <span className="song-title truncate">{track.title}</span>
        <span className="song-sub truncate">{[track.artist, track.album].filter(Boolean).join(' · ')}</span>
      </div>
      {track.isVideo && <span className="pill" style={{ height: 22, fontSize: 11 }}>{t('win_video')}</span>}
      <span className="caption secondary mono-digits" style={{ width: 44, textAlign: 'right' }}>{track.durationMS ? time(track.durationMS / 1000) : ''}</span>
      <TrackStatusButton track={track} />
    </div>
  );
}

function DownloadAll({ tracks, label }: { tracks: OnlineTrack[]; label?: string }) {
  const status = useFetch((f) => f.status);
  const missing = tracks.filter((tr) => !status(tr));
  return (
    <button className="btn collection-btn" disabled={!missing.length} onClick={async () => {
      if (missing.length > 3 && !(await confirm({ title: t('catalog_confirm_download'), message: t('catalog_bulk_detail'), confirm: t('catalog_download_new', missing.length) }))) return;
      const r = await useFetch.getState().download(missing);
      toast(t('fetchurlviews_playlist_added_message', r.queued), 'arrow.down.circle.fill');
    }}>
      <Icon name="arrow.down.circle" size={17} />{label ?? (missing.length ? t('catalog_download_new', missing.length) : t('catalog_downloaded'))}
    </button>
  );
}

// MARK: Online album, artist and collection pages

export function OnlineCollectionView({ collection, kind, url }: { collection: TrackCollection; kind: string; url?: string }) {
  useLanguage();
  const isPlaylist = kind === 'playlist' || kind === 'spotify' && collection.kind === 'playlist';
  return (
    <CollectionPage title={collection.title || t('catalog_playlist')} kind={t(isPlaylist ? 'collection_kind_playlist' : collection.kind === 'track' ? 'fetchurlviews_song' : 'collection_kind_album')} songs={[]} search={false}
      artworkURL={collection.artwork ? 'echo://remote/?u=' + encodeURIComponent(collection.artwork) : undefined}
      artwork={<Artwork url={collection.artwork} size="100%" radius={18} />}
      subtitle={collection.artist}
      meta={`${t('catalog_tracks_count', collection.tracks.length)}${collection.skipped ? ' · ' + t('catalog_skipped_tracks', collection.skipped) : ''}${url?.includes('spotify') ? ' · Spotify' : ' · YouTube Music'}`}
      playLabel={t('fetchurlviews_download')}
      onPlay={() => void useFetch.getState().download(collection.tracks)}
      actions={<>
        <DownloadAll tracks={collection.tracks} />
        {isPlaylist && <button className="btn collection-btn" onClick={async () => {
          if (!(await confirm({ title: t('fetchurlviews_transfer_confirmation'), message: t('fetchurlviews_transfer_message'), confirm: t('fetchurlviews_transfer_to_echo') }))) return;
          const r = await transferCollection(collection);
          toast(t('fetchurlviews_transfer_started_message', r.existing, r.queued), 'checkmark.circle.fill');
          useUI.getState().push({ name: 'playlist', id: r.playlistId });
        }}><Icon name="music.note.list" size={17} />{t('fetchurlviews_transfer_to_echo')}</button>}
      </>}>
      {() => <div>{collection.tracks.map((tr, i) => <OnlineTrackRow key={tr.id + i} track={tr} index={i} numbered={collection.kind === 'album'} />)}</div>}
    </CollectionPage>
  );
}

function useLoad<T>(fn: () => Promise<T>, deps: unknown[]): { data: T | null; error: string | null; loading: boolean; retry: () => void } {
  const [state, setState] = useState<{ data: T | null; error: string | null; loading: boolean }>({ data: null, error: null, loading: true });
  const [n, setN] = useState(0);
  useEffect(() => {
    let alive = true;
    setState({ data: null, error: null, loading: true });
    fn().then((data) => alive && setState({ data, error: null, loading: false })).catch((e) => alive && setState({ data: null, error: errorText(e), loading: false }));
    return () => { alive = false; };
  }, [...deps, n]);
  return { ...state, retry: () => setN((x) => x + 1) };
}

function Loading({ error, retry, title }: { error: string | null; retry: () => void; title: string }) {
  return (
    <Page title={title} back>
      {error ? <Empty icon="exclamationmark.triangle.fill" title={t('fetchurlviews_could_not_open_url')} text={error}><button className="btn" style={{ marginTop: 10 }} onClick={retry}>{t('catalog_retry')}</button></Empty>
        : <div className="empty"><Spinner size={28} /><p>{t('catalog_loading')}</p></div>}
    </Page>
  );
}

export function OnlineAlbumView({ album }: { album: OnlineAlbum }) {
  const { data, error, retry } = useLoad(() => api.catalog.album(album.id), [album.id]);
  if (!data) return <Loading error={error} retry={retry} title={album.title} />;
  return <OnlineCollectionView collection={{ ...data, artwork: data.artwork ?? album.artwork, artist: data.artist || album.artist, kind: 'album' }} kind="album" />;
}

export function OnlineArtistView({ artist }: { artist: OnlineArtist }) {
  useLanguage();
  // A local artist opens online by name: find the matching YouTube Music artist first.
  const { data, error, retry } = useLoad<ArtistPage>(async () => {
    let id = artist.id;
    if (!id) {
      const r = await api.catalog.search(artist.name);
      const match = r.artists.find((a) => a.name.toLowerCase() === artist.name.toLowerCase()) ?? r.artists[0];
      if (!match) throw new Error('artist_no_matching_catalog');
      id = match.id;
    }
    return api.catalog.artist(id);
  }, [artist.id, artist.name]);
  if (!data) return <Loading error={error && error.includes('artist_no') ? t('artist_no_matching_catalog') : error} retry={retry} title={artist.name} />;
  const ui = useUI.getState();
  const albumTile = (a: OnlineAlbum) => (
    <button key={a.id} className="tile press" style={{ width: 160 }} onClick={() => ui.push({ name: 'onlineAlbum', album: a })}>
      <Artwork url={a.artwork} size={160} radius={13} shadow />
      <span className="tile-title truncate">{a.title}</span>
      <span className="tile-sub">{a.year ?? ''}</span>
    </button>
  );
  return (
    <CollectionPage title={data.artist.name || artist.name} kind={t('collection_kind_artist')} songs={[]} search={false} round
      artworkURL={data.artist.artwork ? 'echo://remote/?u=' + encodeURIComponent(data.artist.artwork) : undefined}
      artwork={<Artwork url={data.artist.artwork} size="100%" round symbol="person.fill" />}
      meta="YouTube Music" playLabel={t('fetchurlviews_download')} onPlay={() => void useFetch.getState().download(data.topSongs)}
      actions={<DownloadAll tracks={data.topSongs} />}>
      {() => (
        <>
          {data.topSongs.length > 0 && <><h3 className="title3 page-pad" style={{ margin: '6px 0 4px' }}>{t('catalog_songs')}</h3>{data.topSongs.map((tr, i) => <OnlineTrackRow key={tr.id + i} track={tr} />)}</>}
          {data.albums.length > 0 && <section style={{ marginTop: 20 }}><h3 className="title3 page-pad" style={{ margin: '6px 0 4px' }}>{t('catalog_albums')}</h3><Rail>{data.albums.map(albumTile)}</Rail></section>}
          {data.singles.length > 0 && <section style={{ marginTop: 10 }}><h3 className="title3 page-pad" style={{ margin: '6px 0 4px' }}>{t('win_singles')}</h3><Rail>{data.singles.map(albumTile)}</Rail></section>}
        </>
      )}
    </CollectionPage>
  );
}

// MARK: Catalog search results (used by Fetch and Search)

export function CatalogResultsView({ results, limit }: { results: CatalogResults; limit?: number }) {
  const ui = useUI.getState();
  const tracks = limit ? results.tracks.slice(0, limit) : results.tracks;
  if (!results.tracks.length && !results.albums.length && !results.artists.length && !results.videos.length) return <Empty icon="magnifyingglass" title={t('searchview_no_results')} text={t('catalog_no_search_results')} />;
  return (
    <div className="col gap16">
      {results.artists.length > 0 && (
        <section><h3 className="title3 page-pad" style={{ margin: '0 0 2px' }}>{t('catalog_artists')}</h3>
          <Rail>{results.artists.slice(0, 12).map((a) => (
            <button key={a.id} className="tile press" style={{ width: 120, textAlign: 'center' }} onClick={() => ui.push({ name: 'onlineArtist', artist: a })}>
              <Artwork url={a.artwork} size={120} round shadow symbol="person.fill" /><span className="tile-title clamp2">{a.name}</span>
            </button>
          ))}</Rail>
        </section>
      )}
      {tracks.length > 0 && <section><h3 className="title3 page-pad" style={{ margin: '0 0 6px' }}>{t('catalog_songs')}</h3>{tracks.map((tr) => <OnlineTrackRow key={tr.id} track={tr} />)}</section>}
      {results.albums.length > 0 && (
        <section><h3 className="title3 page-pad" style={{ margin: '0 0 2px' }}>{t('catalog_albums')}</h3>
          <Rail>{results.albums.slice(0, 16).map((a) => (
            <button key={a.id} className="tile press" style={{ width: 150 }} onClick={() => ui.push({ name: 'onlineAlbum', album: a })}>
              <Artwork url={a.artwork} size={150} radius={13} shadow /><span className="tile-title truncate">{a.title}</span><span className="tile-sub truncate">{[a.artist, a.year].filter(Boolean).join(' · ')}</span>
            </button>
          ))}</Rail>
        </section>
      )}
      {results.videos.length > 0 && !limit && <section><h3 className="title3 page-pad" style={{ margin: '0 0 6px' }}>{t('win_videos')}</h3>{results.videos.slice(0, 10).map((tr) => <OnlineTrackRow key={tr.id} track={tr} />)}</section>}
    </div>
  );
}

// MARK: Fetch

function statusText(item: FetchItem): string {
  switch (item.status) {
    case 'queued': return t('fetch_status_queued');
    case 'resolving': return t('fetch_status_preparing');
    case 'downloading': return `${t('fetch_status_downloading')} ${Math.round(item.progress * 100)}%`;
    case 'converting': return t('fetchqueueview_encoding_mp3');
    case 'done': return t('fetch_status_completed');
    case 'failed': return item.error ? `${t('fetchqueueview_download_failed')} · ${errorText(new Error(item.error))}` : t('fetchqueueview_download_failed');
    case 'cancelled': return t('action_cancel');
  }
}

function FetchArtwork({ item }: { item: FetchItem }) {
  const song = useLibrary((l) => (item.songId ? l.byId.get(item.songId) : undefined));
  return song?.artwork ? <Artwork song={song} size={48} radius={8} /> : <Artwork url={item.artwork} size={48} radius={8} />;
}

export const FetchItemRow = memo(function FetchItemRow({ item }: { item: FetchItem }) {
  useLanguage();
  const active = ['queued', 'resolving', 'downloading', 'converting'].includes(item.status);
  return (
    <div className="song-row" style={{ height: 64 }} onDoubleClick={() => { const song = item.songId && useLibrary.getState().byId.get(item.songId); if (song) usePlayer.getState().playSong(song); }}>
      <FetchArtwork item={item} />
      <div className="col grow" style={{ gap: 2 }}>
        <span className="song-title truncate">{item.title || item.source}</span>
        <span className={`song-sub truncate ${item.status === 'failed' ? 'destructive-text' : ''}`}>{item.artist ? `${item.artist} · ` : ''}{statusText(item)}</span>
      </div>
      {active && <ProgressRing value={item.status === 'queued' ? 0 : Math.max(0.03, item.progress)} />}
      {item.status === 'done' && <Icon name="checkmark.circle.fill" size={22} style={{ color: '#30d158' }} />}
      {(item.status === 'failed' || item.status === 'cancelled') && <button className="icon-btn" aria-label={t('fetchview_try_again')} title={t('fetchview_try_again')} onClick={() => void api.fetch.retry(item.id)}><Icon name="arrow.clockwise" size={19} /></button>}
      {active && <button className="icon-btn" aria-label={t('action_cancel')} title={t('action_cancel')} onClick={() => void api.fetch.cancel(item.id)}><Icon name="xmark" size={18} /></button>}
    </div>
  );
});

export function FetchQueueView() {
  useLanguage();
  const items = useFetch((f) => f.items);
  const active = items.filter((i) => ['queued', 'resolving', 'downloading', 'converting'].includes(i.status));
  const finished = items.filter((i) => !active.includes(i)).reverse();
  const eta = etaText(items);
  return (
    <Page title={t('fetchqueueview_title')} back trailing={<>
      {active.length > 0 && <GlassIconButton icon="stop.fill" label={t('win_cancel_all')} onClick={() => void api.fetch.cancelAll()} />}
      {finished.length > 0 && <GlassIconButton icon="trash" label={t('fetchqueueview_clear')} onClick={() => void api.fetch.clear()} />}
    </>}>
      {!items.length && <Empty icon="arrow.down.circle" title={t('fetchqueueview_no_downloads')} text={t('fetchqueueview_no_downloads_description')} />}
      {active.length > 0 && (
        <section style={{ marginBottom: 20 }}>
          <div className="page-pad row gap8" style={{ marginBottom: 6 }}><h3 className="title3 grow">{t('fetchqueueview_downloading')} · {active.length}</h3>{eta && <span className="caption secondary">{eta}</span>}</div>
          {active.map((i) => <FetchItemRow key={i.id} item={i} />)}
          <p className="caption secondary page-pad" style={{ marginTop: 8 }}>{t('win_downloads_background')}</p>
        </section>
      )}
      {finished.length > 0 && <section><h3 className="title3 page-pad" style={{ marginBottom: 6 }}>{t('fetchview_recent')}</h3>{finished.slice(0, 200).map((i) => <FetchItemRow key={i.id} item={i} />)}</section>}
    </Page>
  );
}

export function FetchView() {
  useLanguage();
  const [url, setUrl] = useState('');
  const [resolving, setResolving] = useState(false);
  const [query, setQuery] = useState('');
  const [results, setResults] = useState<CatalogResults | null>(null);
  const [searching, setSearching] = useState(false);
  const [searchError, setSearchError] = useState<string | null>(null);
  const [provider, setProvider] = useState<'ytm' | 'yt'>('ytm');
  const [tools, setTools] = useState<ToolStatus | null>(null);
  const settings = useFetch((f) => f.settings);
  // The download list is watched by its own parts below, so progress does not redraw search results.
  const hasDone = useFetch((f) => f.items.some((i) => i.status === 'done'));
  const ui = useUI.getState();

  useEffect(() => { void api.tools.status().then(setTools).catch(() => {}); }, []);

  const resolve = async (input = url) => {
    if (!input.trim()) return;
    setResolving(true);
    try {
      const r = await api.catalog.resolve(input.trim());
      if (r.collection.kind === 'track' && r.collection.tracks.length === 1) {
        await useFetch.getState().download(r.collection.tracks);
        toast(t('fetchurlviews_song_added_message'), 'arrow.down.circle.fill');
      } else ui.push({ name: 'onlineCollection', collection: r.collection, kind: r.kind, url: input });
      setUrl('');
    } catch (e) {
      toast(errorText(e), 'exclamationmark.triangle.fill');
    } finally { setResolving(false); }
  };

  const search = async () => {
    const q = query.trim();
    if (!q) { setResults(null); return; }
    if (/^https?:\/\//.test(q) || q.startsWith('spotify:')) { void resolve(q); return; }
    setSearching(true); setSearchError(null);
    try {
      if (provider === 'ytm') setResults(await api.catalog.search(q));
      else setResults({ tracks: [], albums: [], artists: [], videos: await api.catalog.youtube(q) });
    } catch (e) { setSearchError(errorText(e)); setResults(null); }
    finally { setSearching(false); }
  };

  useEffect(() => { if (query.trim()) void search(); }, [provider]);

  return (
    <Page title={t('fetchview_title')} trailing={<div className="row gap8">
      <GlassIconButton icon="qrcode.viewfinder" label={t('share_receive_title')} onClick={() => ui.openSheet({ kind: 'shareReceive' })} />
      <GlassIconButton icon="arrow.down.circle" label={t('fetchview_downloads')} onClick={() => ui.push({ name: 'fetchQueue' })} />
    </div>}>
      <div className="page-pad fetch-grid">
        <div className="col">
          <Group title={t('fetchurlviews_url')} footer={t('win_fetch_url_footer')}>
            <div className="cell" style={{ gap: 10 }}>
              <Icon name="link" size={18} className="secondary" />
              <input className="field" style={{ background: 'transparent', padding: 0, height: 44 }} placeholder={t('fetchurlviews_spotify_or_youtube_music_url')} value={url} spellCheck={false}
                onChange={(e) => setUrl(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') void resolve(); }} />
              <button className="btn btn-small" onClick={async () => { const text = await navigator.clipboard.readText().catch(() => ''); if (text) { setUrl(text); void resolve(text); } }}>{t('fetchurlviews_paste_url')}</button>
              <button className="btn btn-small btn-accent" disabled={!url.trim() || resolving} onClick={() => void resolve()}>{resolving ? <Spinner size={16} /> : <Icon name="chevron.right" size={16} />}</button>
            </div>
          </Group>

          <FetchDownloadsGroup />

          <Group footer={t('share_receive_intro')}>
            <Cell icon="qrcode.viewfinder" color="#bf5af2" title={t('share_receive_title')} chevron onClick={() => ui.openSheet({ kind: 'shareReceive' })} />
          </Group>

          <Group title={t('fetchview_output')} footer={t('fetchview_output_footer')}>
            <Cell icon="waveform" color="#ff375f" title={t('fetchview_audio_quality')}>
              <Segmented value={settings.bitrate} onChange={(v) => void useFetch.getState().setSettings({ bitrate: v })} options={[128, 192, 320].map((b) => ({ value: b as 128 | 192 | 320, label: `${b} kbps` }))} />
            </Cell>
            <Cell icon="photo" color="#30d158" title={t('fetchview_artwork')}>
              <ToggleInline on={settings.artwork} onChange={(v) => void useFetch.getState().setSettings({ artwork: v })} />
            </Cell>
            <Cell icon="arrow.up.arrow.down" color="#ff9f0a" title={t('win_parallel_downloads')}>
              <Segmented value={settings.concurrency} onChange={(v) => void useFetch.getState().setSettings({ concurrency: v })} options={(isAndroid ? [1, 2, 3, 4, 6] : [1, 2, 4, 6, 8, 12]).map((n) => ({ value: n, label: String(n) }))} />
            </Cell>
          </Group>

          <Group title={t('developerview_ytdlp')} footer={t('fetchview_method_ytdlp_description')}>
            <Cell icon="cpu" color="#8e8e93" title="yt-dlp" value={tools ? (tools.ytdlp.available ? tools.ytdlp.version : t('developerview_ytdlp_not_installed')) : '…'} chevron onClick={() => ui.push({ name: 'settings', page: 'developer' })} />
            <Cell icon="film" color="#8e8e93" title="FFmpeg" value={tools ? (tools.ffmpeg.available ? tools.ffmpeg.version ?? t('developerview_available') : t('developerview_ytdlp_not_installed')) : '…'} />
          </Group>
        </div>

        <div className="col">
          <div className="group-title plain" style={{ paddingBottom: 10 }}>{t('fetchview_music')}</div>
          <div className="row gap10" style={{ marginBottom: 12, flexWrap: 'wrap' }}>
            <SearchField value={query} onChange={(v) => { setQuery(v); if (!v) setResults(null); }} onSubmit={search} placeholder={t('catalog_search_all')} style={{ flex: 1, minWidth: 220 }} />
            <Segmented value={provider} onChange={setProvider} options={[{ value: 'ytm', label: 'YouTube Music' }, { value: 'yt', label: 'YouTube' }]} />
          </div>
          {searching && <div className="empty" style={{ padding: 40 }}><Spinner size={26} /></div>}
          {searchError && <Empty icon="exclamationmark.triangle.fill" title={t('searchview_no_results')} text={searchError}><button className="btn" onClick={search}>{t('catalog_retry')}</button></Empty>}
          {!searching && results && <div style={{ margin: '0 calc(var(--page-pad) * -1)' }}><CatalogResultsView results={results} /></div>}
          {!searching && !results && !searchError && (
            <div className="smart-card col gap8" style={{ alignItems: 'center', textAlign: 'center', padding: '36px 24px' }}>
              <Icon name="sparkles" size={30} className="accent" />
              <span className="headline">{t('catalog_search_discover')}</span>
              <span className="secondary subhead" style={{ maxWidth: 360 }}>{t('catalog_search_hint')}</span>
            </div>
          )}
          {!results && hasDone && <FetchRecent />}
        </div>
      </div>
    </Page>
  );
}

function FetchDownloadsGroup() {
  const items = useFetch((f) => f.items);
  const active = items.filter((i) => ['queued', 'resolving', 'downloading', 'converting'].includes(i.status));
  const eta = etaText(items);
  return (
    <Group title={t('fetchview_downloads')}>
      <Cell icon="arrow.down.circle.fill" color="#0a84ff" title={t('fetchview_downloads')} chevron onClick={() => useUI.getState().push({ name: 'fetchQueue' })}
        subtitle={active.length ? `${t('fetchview_active_downloads', active.length)}${eta ? ' · ' + eta : ''}` : t('fetchview_view_all_downloads')}
        value={active.length ? <span className="badge">{active.length}</span> : items.length || undefined} />
      {active.slice(0, 3).map((i) => <FetchItemRow key={i.id} item={i} />)}
    </Group>
  );
}

function FetchRecent() {
  const items = useFetch((f) => f.items);
  return (
    <section style={{ marginTop: 22, marginLeft: 'calc(var(--page-pad) * -1)', marginRight: 'calc(var(--page-pad) * -1)' }}>
      <h3 className="title3 page-pad" style={{ marginBottom: 6 }}>{t('fetchview_recent')}</h3>
      {items.filter((i) => i.status === 'done').slice(-6).reverse().map((i) => (
        <div key={i.id} className="song-row" onClick={() => { const song = i.songId && useLibrary.getState().byId.get(i.songId); if (song) usePlayer.getState().playSong(song); }}>
          <FetchArtwork item={i} />
          <div className="col grow"><span className="song-title truncate">{i.title}</span><span className="song-sub truncate">{i.artist} · {relativeDate(i.finishedAt ?? i.createdAt)}</span></div>
        </div>
      ))}
    </section>
  );
}

function ToggleInline({ on, onChange }: { on: boolean; onChange: (v: boolean) => void }) {
  return <button role="switch" aria-checked={on} className={`toggle ${on ? 'on' : ''}`} onClick={() => onChange(!on)} />;
}
