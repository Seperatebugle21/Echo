import { useRef, type ReactNode } from 'react';
import type { Song } from '../../shared/types';
import { Artwork } from './Artwork';
import { Icon } from './Icon';
import { showSongMenu } from './SongMenu';
import { artURL } from '../lib/bridge';
import { usePlayer } from '../store/player';
import { useUI } from '../store/ui';
import { t } from '../i18n';

/** Artwork behind a card with a scrim, so white text reads on any cover. */
export function ArtworkSurface({ song, accent, url }: { song?: Song | null; accent?: boolean; url?: string }) {
  const src = url ?? (song?.artwork ? artURL(song.id, song.artwork, 'small') : undefined);
  return (
    <div className="art-surface" aria-hidden>
      {src && !accent ? <img src={src} alt="" /> : <div className="art-surface-fill" style={{ background: accent ? 'linear-gradient(150deg, color-mix(in srgb, var(--accent) 92%, white), color-mix(in srgb, var(--accent) 70%, black))' : 'linear-gradient(150deg, #5b5f6a, #2b2d33)' }} />}
      <div className="art-surface-scrim" />
    </div>
  );
}

export function SectionTitle({ title, onMore }: { title: string; onMore?: () => void }) {
  return (
    <div className="section-title">
      {onMore
        ? <button className="row gap6 press" onClick={onMore}><h2 className="title2">{title}</h2><Icon name="chevron.right" size={18} weight={2.8} className="secondary" /></button>
        : <h2 className="title2">{title}</h2>}
    </div>
  );
}

export function Rail({ children }: { children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null);
  const scroll = (d: number) => ref.current?.scrollBy({ left: d * (ref.current.clientWidth * 0.8), behavior: 'smooth' });
  return (
    <div className="rail-wrap">
      <div className="rail" ref={ref}>{children}</div>
      <button className="rail-arrow left icon-btn thin-material" aria-label="Scroll left" onClick={() => scroll(-1)}><Icon name="chevron.left" size={20} /></button>
      <button className="rail-arrow right icon-btn thin-material" aria-label="Scroll right" onClick={() => scroll(1)}><Icon name="chevron.right" size={20} /></button>
    </div>
  );
}

export function SongTile({ song, width, context }: { song: Song; width: number; context: Song[] }) {
  const current = usePlayer((s) => s.queue[s.index]?.id === song.id);
  return (
    <button className="tile press" style={{ width }} onClick={() => usePlayer.getState().playSong(song, context)} onContextMenu={(e) => showSongMenu(e, song, { context })}
      aria-label={`${song.title}, ${song.artist}`}>
      <div style={{ position: 'relative' }}>
        <Artwork song={song} size={width} radius={13} shadow />
        <span className="tile-play"><Icon name={current ? 'waveform' : 'play.fill'} size={16} /></span>
      </div>
      <span className="tile-title truncate">{song.title}</span>
      <span className="tile-sub truncate">{song.artist}</span>
    </button>
  );
}

export function SongRail({ songs, width }: { songs: Song[]; width: number }) {
  return <Rail>{songs.map((s) => <SongTile key={s.id} song={s} width={width} context={songs} />)}</Rail>;
}

export function CoverTile({ title, subtitle, artwork, width, onClick, onPlay, round, onContextMenu }: { title: string; subtitle?: string; artwork: ReactNode; width: number; onClick: () => void; onPlay?: () => void; round?: boolean; onContextMenu?: (e: React.MouseEvent) => void }) {
  return (
    <div className="tile" style={{ width, textAlign: round ? 'center' : 'left' }} onContextMenu={onContextMenu}>
      <button className="press" style={{ position: 'relative', display: 'block' }} onClick={onClick} aria-label={title}>
        {artwork}
        {onPlay && <span className="tile-play" role="button" aria-label={t('home_play')} onClick={(e) => { e.stopPropagation(); onPlay(); }}><Icon name="play.fill" size={16} /></span>}
      </button>
      <button className="col" style={{ alignItems: round ? 'center' : 'flex-start', width: '100%' }} onClick={onClick}>
        <span className={`tile-title ${round ? 'clamp2' : 'truncate'}`} style={{ width: '100%' }}>{title}</span>
        {subtitle && <span className="tile-sub truncate" style={{ width: '100%' }}>{subtitle}</span>}
      </button>
    </div>
  );
}

export function push(route: Parameters<ReturnType<typeof useUI.getState>['push']>[0]) { useUI.getState().push(route); }
