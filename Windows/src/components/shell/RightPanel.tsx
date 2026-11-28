import { useMemo } from 'react';
import { t, useLanguage } from '../../i18n';
import { artistGroups, useLibrary } from '../../store/library';
import { usePlayer } from '../../store/player';
import { useUI } from '../../store/ui';
import { useFetch, etaText } from '../../store/fetch';
import { Icon } from '../Icon';
import { Artwork } from '../Artwork';
import { ProgressRing } from '../controls';
import { LyricsPanel } from '../../views/nowplaying/LyricsPanel';
import { QueuePanel } from '../../views/nowplaying/QueuePanel';
import * as rec from '../../lib/recommend';

// The right column: your favorite artists, downloads and what plays next –
// or the lyrics and queue of the current song.

export function RightPanel() {
  useLanguage();
  const panel = useUI((s) => s.panel);
  const lib = useLibrary();
  const current = usePlayer((s) => s.queue[s.index] ?? null);
  const queue = usePlayer((s) => s.queue);
  const index = usePlayer((s) => s.index);
  const items = useFetch((f) => f.items);
  const ids = useMemo(() => rec.favoriteArtistIds(12), [lib.favoriteRevision, Math.floor(lib.revision / 25)]);
  const groups = artistGroups(lib);
  const artists = ids.map((id) => groups.find((g) => g.id === id)).filter(Boolean) as typeof groups;
  const ui = useUI.getState();
  const song = current ? lib.byId.get(current.id) ?? current : null;

  if (panel && song) {
    return (
      <aside className="rightpanel panel">
        <div className="rp-head">
          <span className="title3">{panel === 'lyrics' ? t('lyrics_navigation_title') : t('queue_title')}</span>
          <span className="grow" />
          <button className="icon-btn" aria-label={t('home_open_player_hint')} title={t('home_open_player_hint')} onClick={() => ui.openNowPlaying(panel)}><Icon name="arrow.up.left.and.arrow.down.right" size={15} /></button>
          <button className="icon-btn" aria-label={t('action_close')} onClick={() => ui.setPanel(null)}><Icon name="xmark" size={16} /></button>
        </div>
        {panel === 'queue' && (
          <div className="rp-now">
            <span className="caption tertiary" style={{ fontWeight: 650, letterSpacing: '0.05em', textTransform: 'uppercase' }}>{t('queue_now_playing')}</span>
            <div className="row gap10" style={{ marginTop: 8 }}>
              <Artwork song={song} url={(song as any).remoteArtwork} size={44} radius={7} />
              <div className="col grow" style={{ minWidth: 0 }}><span className="truncate accent" style={{ fontWeight: 600 }}>{song.title}</span><span className="truncate caption secondary">{song.artist}</span></div>
            </div>
          </div>
        )}
        <div className={`rp-body panel-context ${panel}`}>{panel === 'lyrics' ? <LyricsPanel song={song} /> : <QueuePanel />}</div>
      </aside>
    );
  }

  const active = items.filter((i) => ['queued', 'resolving', 'downloading', 'converting'].includes(i.status));
  const next = queue.slice(index + 1, index + 4);
  return (
    <aside className="rightpanel panel">
      <div className="rp-head">
        <span className="title3">{t('home_favorite_artists')}</span>
        <span className="grow" />
        <button className="link-btn" onClick={() => ui.push({ name: 'artists' })}>{t('homeview_show_all')}</button>
      </div>
      <div className="rp-list">
        {artists.map((a) => (
          <button key={a.id} className="rp-artist" onClick={() => ui.push({ name: 'artist', id: a.id })}>
            <Artwork song={a.cover} size={40} round symbol="person.fill" />
            <span className="col grow" style={{ minWidth: 0 }}>
              <span className="truncate" style={{ fontWeight: 600 }}>{a.name}</span>
              <span className="truncate caption secondary">{t('libraryview_songs_count', a.songs.length)}{a.albums ? ` · ${t('libraryview_albums_count', a.albums)}` : ''}</span>
            </span>
            <span className="rp-play" role="button" aria-label={t('home_play')} onClick={(e) => { e.stopPropagation(); usePlayer.getState().playSongs(a.songs, 0, { shuffle: true }); }}><Icon name="play.fill" size={12} /></span>
          </button>
        ))}
        {!artists.length && <p className="caption secondary" style={{ padding: '0 6px' }}>{t('home_section_detail_artists')}</p>}
      </div>
      {active.length > 0 ? (
        <button className="rp-card" onClick={() => ui.push({ name: 'fetchQueue' })}>
          <div className="row gap10">
            <ProgressRing value={active.reduce((a, i) => a + i.progress, 0) / active.length} size={30} stroke={3} />
            <div className="col grow" style={{ minWidth: 0, textAlign: 'left' }}>
              <span className="headline">{t('fetchview_active_downloads', active.length)}</span>
              <span className="caption secondary truncate">{etaText(items) ?? active[0].title}</span>
            </div>
          </div>
        </button>
      ) : next.length > 0 ? (
        <div className="rp-card">
          <div className="row" style={{ marginBottom: 8 }}><span className="headline grow">{t('queue_up_next')}</span><button className="link-btn" onClick={() => ui.setPanel('queue')}>{t('homeview_show_all')}</button></div>
          {next.map((s, i) => (
            <button key={s.id + i} className="row gap10 rp-next" onClick={() => usePlayer.getState().jump(index + 1 + i)}>
              <Artwork song={s} url={(s as any).remoteArtwork} size={34} radius={6} />
              <span className="col grow" style={{ minWidth: 0, textAlign: 'left' }}><span className="truncate subhead" style={{ fontWeight: 550 }}>{s.title}</span><span className="truncate caption secondary">{s.artist}</span></span>
            </button>
          ))}
        </div>
      ) : (
        <button className="rp-card" onClick={() => ui.setTab('fetch')}>
          <div className="row gap10">
            <span className="cell-icon" style={{ background: 'rgba(var(--accent-rgb),0.15)', color: 'var(--accent)' }}><Icon name="arrow.down.circle" size={17} /></span>
            <div className="col grow" style={{ textAlign: 'left' }}><span className="headline">{t('library_add_fetch')}</span><span className="caption secondary">{t('catalog_search_hint')}</span></div>
          </div>
        </button>
      )}
    </aside>
  );
}
