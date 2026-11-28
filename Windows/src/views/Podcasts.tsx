import { useEffect, useMemo, useState } from 'react';
import type { PodcastEpisode, PodcastShow } from '../../shared/types';
import { t, useLanguage } from '../i18n';
import { usePodcasts } from '../store/podcasts';
import { usePlayer } from '../store/player';
import { useSettings } from '../store/settings';
import { useUI } from '../store/ui';
import { Page } from '../components/Page';
import { Artwork } from '../components/Artwork';
import { Icon } from '../components/Icon';
import { Empty, ProgressRing, SearchField, Spinner, openMenu } from '../components/controls';
import { Rail, SectionTitle } from '../components/Cards';
import { CollectionPage } from '../components/CollectionPage';
import { api } from '../lib/bridge';
import { relativeDate, time } from '../lib/format';

function ShowTile({ show, width }: { show: PodcastShow; width?: number }) {
  return (
    <button className={`${width ? 'tile' : 'grid-tile'} press`} style={width ? { width } : undefined} onClick={() => useUI.getState().push({ name: 'podcast', show })}>
      <Artwork url={show.artwork} size={width ?? '100%'} radius={13} shadow symbol="dot.radiowaves" />
      <span className="tile-title clamp2">{show.title}</span>
      <span className="tile-sub truncate">{show.author}</span>
    </button>
  );
}

export function EpisodeRow({ episode, list, showArt = true }: { episode: PodcastEpisode; list?: PodcastEpisode[]; showArt?: boolean }) {
  const pod = usePodcasts();
  const show = pod.shows[episode.showId];
  const progress = pod.progress[episode.id];
  const downloaded = !!pod.downloads[episode.id];
  const downloading = pod.downloading[episode.id];
  const current = usePlayer((s) => s.queue[s.index]?.podcastEpisodeID === episode.id);
  const playing = usePlayer((s) => s.playing);
  const saved = pod.savedEpisodes.includes(episode.id);
  const remaining = progress && !progress.played && progress.time > 10 ? Math.max(0, (progress.duration || episode.duration) - progress.time) : null;
  const menu = (e: React.MouseEvent) => openMenu(e, [
    { label: t('podcasts_play'), icon: 'play.fill', action: () => pod.play(episode, list) },
    { label: t('podcasts_play_next'), icon: 'text.insert', action: () => pod.playNext(episode) },
    { label: saved ? t('podcasts_unsave_episode') : t('podcasts_save_episode'), icon: saved ? 'bookmark.fill' : 'bookmark', action: () => pod.toggleSaveEpisode(episode) },
    downloaded ? { label: t('podcasts_remove_download'), icon: 'trash', destructive: true, action: () => pod.removeDownload(episode) } : { label: t('podcasts_download'), icon: 'arrow.down.circle', action: () => void pod.download(episode) },
    { label: progress?.played ? t('podcasts_mark_unplayed') : t('podcasts_mark_played'), icon: 'checkmark', action: () => pod.setPlayed(episode.id, !progress?.played) },
  ]);
  return (
    <div className="episode-row" onContextMenu={menu}>
      {showArt && <Artwork url={episode.artwork ?? show?.artwork} size={64} radius={10} symbol="dot.radiowaves" />}
      <div className="col grow" style={{ minWidth: 0, gap: 3 }}>
        <span className="caption secondary">{relativeDate(episode.published)}{show && showArt ? ` · ${show.title}` : ''}</span>
        <span className="headline clamp2" style={{ color: current ? 'var(--accent)' : undefined }}>{episode.title}</span>
        {episode.description && <span className="caption secondary clamp2">{episode.description}</span>}
        <div className="row gap10" style={{ marginTop: 6 }}>
          <button className="episode-play press" onClick={() => (current ? usePlayer.getState().toggle() : pod.play(episode, list))}>
            <Icon name={current && playing ? 'pause.fill' : 'play.fill'} size={12} />
            <span>{progress?.played ? t('podcasts_played') : remaining != null ? t('win_time_left', time(remaining)) : time(episode.duration)}</span>
          </button>
          {remaining != null && <div style={{ width: 60, height: 4, borderRadius: 2, background: 'var(--fill)' }}><div style={{ height: '100%', borderRadius: 2, background: 'var(--accent)', width: `${(progress!.time / (progress!.duration || episode.duration || 1)) * 100}%` }} /></div>}
          <span className="grow" />
          {downloading != null ? <ProgressRing value={downloading} size={24} /> : downloaded ? <Icon name="arrow.down.circle.fill" size={20} className="secondary" /> : (
            <button className="icon-btn" style={{ width: 34, height: 34 }} aria-label={t('podcasts_download')} title={t('podcasts_download')} onClick={() => void pod.download(episode)}><Icon name="arrow.down.circle" size={20} /></button>
          )}
          <button className="icon-btn" style={{ width: 34, height: 34 }} aria-label={t('podcasts_episode_options')} onClick={menu}><Icon name="ellipsis" size={18} /></button>
        </div>
      </div>
    </div>
  );
}

export function PodcastsView() {
  useLanguage();
  const pod = usePodcasts();
  const country = useSettings((s) => s.podcastCountry);
  const [query, setQuery] = useState('');
  const [results, setResults] = useState<PodcastShow[] | null>(null);
  const [state, setState] = useState<'idle' | 'loading' | 'error'>('idle');
  useEffect(() => { void pod.loadRecommended(); }, []);
  const search = async () => {
    const q = query.trim();
    if (!q) { setResults(null); return; }
    setState('loading');
    try { setResults(await api.podcasts.search(q, country || 'be')); setState('idle'); } catch { setState('error'); }
  };
  const continuing = useMemo(() => Object.entries(pod.progress).filter(([id, p]) => !p.played && p.time > 30 && pod.episodes[id]).sort((a, b) => b[1].updatedAt - a[1].updatedAt).slice(0, 10).map(([id]) => pod.episodes[id]), [pod.progress, pod.episodes]);
  const saved = pod.saved.map((id) => pod.shows[id]).filter(Boolean);
  const savedEpisodes = pod.savedEpisodes.map((id) => pod.episodes[id]).filter(Boolean);
  const downloads = Object.keys(pod.downloads).map((id) => pod.episodes[id]).filter(Boolean);
  return (
    <Page title={t('podcasts_title')}>
      <p className="page-pad secondary" style={{ margin: '-6px 0 14px' }}>{t('podcasts_overview_subtitle')}</p>
      <div className="page-pad" style={{ marginBottom: 18, maxWidth: 560 }}>
        <SearchField value={query} onChange={(v) => { setQuery(v); if (!v) setResults(null); }} onSubmit={search} placeholder={t('podcasts_search')} />
      </div>
      {state === 'loading' && <div className="empty" style={{ padding: 40 }}><Spinner size={26} /></div>}
      {state === 'error' && <Empty icon="exclamationmark.triangle.fill" title={t('podcasts_search_error')} />}
      {results && state === 'idle' && (
        results.length ? <section><SectionTitle title={t('podcasts_search_results')} /><div className="page-pad cover-grid">{results.map((s) => <ShowTile key={s.id} show={s} />)}</div></section>
          : <Empty icon="magnifyingglass" title={t('searchview_no_results')} text={t('podcasts_search_hint')} />
      )}
      {!results && state !== 'loading' && (
        <div className="col" style={{ gap: 26 }}>
          {continuing.length > 0 && <section><SectionTitle title={t('podcasts_continue')} /><div className="page-pad col">{continuing.map((e) => <EpisodeRow key={e.id} episode={e} />)}</div></section>}
          {saved.length > 0 && <section><SectionTitle title={t('podcasts_saved_shows')} /><Rail>{saved.map((s) => <ShowTile key={s.id} show={s} width={150} />)}</Rail></section>}
          {savedEpisodes.length > 0 && <section><SectionTitle title={t('podcasts_saved_episodes')} /><div className="page-pad col">{savedEpisodes.slice(0, 10).map((e) => <EpisodeRow key={e.id} episode={e} />)}</div></section>}
          {downloads.length > 0 && <section><SectionTitle title={t('podcasts_downloads')} /><div className="page-pad col">{downloads.slice(0, 10).map((e) => <EpisodeRow key={e.id} episode={e} />)}</div></section>}
          <section>
            <SectionTitle title={t('podcasts_recommended')} />
            {pod.recommendedState === 'loading' && <div className="rail">{Array.from({ length: 6 }, (_, i) => <div key={i} className="skeleton" style={{ width: 150, height: 190 }} />)}</div>}
            {pod.recommendedState === 'failed' && <div className="page-pad row gap12"><span className="secondary grow">{t('podcasts_recommendations_error')}</span><button className="btn btn-small" onClick={() => void pod.loadRecommended(true)}>{t('podcasts_retry')}</button></div>}
            {pod.recommended.length > 0 && <div className="page-pad cover-grid">{pod.recommended.map((s) => <ShowTile key={s.id} show={s} />)}</div>}
          </section>
        </div>
      )}
    </Page>
  );
}

export function PodcastDetail({ show: initial }: { show: PodcastShow }) {
  useLanguage();
  const pod = usePodcasts();
  const show = pod.shows[initial.id] ?? initial;
  const ids = pod.showEpisodes[show.id];
  const episodes = (ids ?? []).map((id) => pod.episodes[id]).filter(Boolean);
  const [state, setState] = useState<'loading' | 'idle' | 'error'>(ids ? 'idle' : 'loading');
  const [expanded, setExpanded] = useState(false);
  const [limit, setLimit] = useState(30);
  useEffect(() => { pod.refreshShow(initial).then(() => setState('idle')).catch(() => setState('error')); }, [initial.id]);
  const saved = pod.saved.includes(show.id);
  const followed = pod.followed.includes(show.id);
  return (
    <CollectionPage title={show.title} kind={t('podcasts_title')} songs={[]} search={false}
      artworkURL={show.artwork ? 'echo://remote/?u=' + encodeURIComponent(show.artwork) : undefined}
      artwork={<Artwork url={show.artwork} size="100%" radius={18} symbol="dot.radiowaves" />}
      subtitle={show.author}
      meta={show.genre}
      playLabel={t('podcasts_play')}
      onPlay={(shuffle) => { const list = shuffle ? [...episodes].reverse() : episodes; if (list[0]) pod.play(list[0], list); }}
      actions={<>
        <button className="btn collection-btn" onClick={() => pod.toggleSave(show)}><Icon name={saved ? 'checkmark' : 'plus'} size={17} />{saved ? t('podcasts_saved') : t('podcasts_save_show')}</button>
        <button className="btn collection-btn icon" title={t('win_notify_new_episodes')} aria-label={t('win_notify_new_episodes')} aria-pressed={followed} onClick={() => pod.toggleFollow(show)}><Icon name={followed ? 'bell.fill' : 'bell'} size={18} /></button>
      </>}>
      {() => (
        <div>
          {show.description && (
            <div className="page-pad" style={{ marginBottom: 16, maxWidth: 820 }}>
              <p className={`secondary subhead ${expanded ? '' : 'clamp3'}`} style={{ margin: 0, lineHeight: 1.5, whiteSpace: 'pre-line', userSelect: 'text' }}>{show.description}</p>
              <button className="link-btn caption" onClick={() => setExpanded(!expanded)}>{expanded ? t('podcasts_less') : t('podcasts_more')}</button>
            </div>
          )}
          <h3 className="title3 page-pad" style={{ marginBottom: 6 }}>{t('podcasts_episodes_title')}</h3>
          {state === 'loading' && !episodes.length && <div className="empty" style={{ padding: 30 }}><Spinner size={24} /></div>}
          {state === 'error' && <p className="page-pad secondary">{t('podcasts_feed_error')}</p>}
          {state === 'idle' && !episodes.length && <Empty icon="dot.radiowaves" title={t('podcasts_no_episodes')} />}
          <div className="page-pad col">{episodes.slice(0, limit).map((e) => <EpisodeRow key={e.id} episode={e} list={episodes} showArt={false} />)}</div>
          {episodes.length > limit && <div className="page-pad"><button className="btn btn-small" style={{ marginTop: 10 }} onClick={() => setLimit(limit + 50)}>{t('podcasts_show_all')}</button></div>}
        </div>
      )}
    </CollectionPage>
  );
}
