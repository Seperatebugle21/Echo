import { memo, useEffect, useRef, useState } from 'react';
import type { Song } from '../../shared/types';
import { Artwork } from './Artwork';
import { Icon } from './Icon';
import { showSongMenu } from './SongMenu';
import { usePlayer } from '../store/player';
import { albumKey, useLibrary } from '../store/library';
import { useUI } from '../store/ui';
import { time } from '../lib/format';
import { EqualizerBars } from './Visualizer';
import { currentLanguage, t } from '../i18n';

interface RowProps {
  song: Song;
  index: number;
  context: Song[];
  showArt?: boolean;
  trackNumber?: number;
  subtitle?: string;
  playlistId?: string;
  tint?: string;
  onPlay?: () => void;
  draggable?: boolean;
  onMove?: (from: number, to: number) => void;
  selected?: boolean;
  onSelect?: (e: React.MouseEvent) => void;
  /** Table columns: album and date added. */
  columns?: boolean;
}

const dateFormat = () => new Intl.DateTimeFormat(currentLanguage(), { day: 'numeric', month: 'short', year: 'numeric' });

/** One track: number, cover, title and artist, album, date added, duration, actions. */
export const SongRow = memo(function SongRow({ song, index, context, showArt = true, trackNumber, subtitle, playlistId, tint, onPlay, draggable, onMove, selected, columns = true }: RowProps) {
  const current = usePlayer((s) => s.queue[s.index]?.id === song.id);
  const playing = usePlayer((s) => s.playing && s.queue[s.index]?.id === song.id);
  const favorite = useLibrary((l) => l.favorites.includes(song.id));
  const [over, setOver] = useState(false);
  const play = () => (onPlay ? onPlay() : usePlayer.getState().playSong(song, context));
  const albumArtist = song.albumArtist?.trim() || song.artist.split(/,| & | feat\.? /i)[0].trim();
  return (
    <div role="button" tabIndex={0} className={`track-row ${columns ? 'cols' : ''} ${current ? 'playing' : ''} ${over ? 'drag-over' : ''} ${selected ? 'selected' : ''}`}
      style={tint ? { ['--row-accent' as any]: tint } : undefined}
      onDoubleClick={play}
      onClick={(e) => { if ((e.target as HTMLElement).closest('.track-num, .track-cover')) play(); }}
      onKeyDown={(e) => { if (e.key === 'Enter') play(); }}
      onContextMenu={(e) => showSongMenu(e, song, { context, playlistId, playlistIndex: playlistId ? index : undefined })}
      draggable={draggable}
      onDragStart={(e) => { e.dataTransfer.setData('text/echo-index', String(index)); e.dataTransfer.effectAllowed = 'move'; }}
      onDragOver={(e) => { if (draggable) { e.preventDefault(); setOver(true); } }}
      onDragLeave={() => setOver(false)}
      onDrop={(e) => { setOver(false); const from = Number(e.dataTransfer.getData('text/echo-index')); if (draggable && Number.isFinite(from) && from !== index) onMove?.(from, index); }}>
      <span className="track-num" title={t('home_play')}>
        {current && playing ? <EqualizerBars size={14} color="var(--row-accent, var(--accent))" /> : <span className="num">{trackNumber ?? index + 1}</span>}
        <Icon name="play.fill" size={12} className="num-play" />
      </span>
      <div className="track-main">
        {showArt && <span className="track-cover"><Artwork song={song} url={(song as any).remoteArtwork} size={40} radius={6} /></span>}
        <div className="col" style={{ minWidth: 0, gap: 2 }}>
          <span className="track-title truncate">{song.title}</span>
          <span className="track-sub truncate">{subtitle ?? song.artist}</span>
        </div>
      </div>
      {columns && (song.album
        ? <button className="track-album truncate" onClick={(e) => { e.stopPropagation(); useUI.getState().push({ name: 'album', id: albumKey(song.album!, albumArtist) }); }}>{song.album}</button>
        : <span className="track-album" />)}
      {columns && <span className="track-date">{song.dateAdded ? dateFormat().format(song.dateAdded) : ''}</span>}
      <span className="track-end">
        <button className={`track-fav ${favorite ? 'on' : ''}`} aria-label={t('action_favorite')} onClick={(e) => { e.stopPropagation(); useLibrary.getState().toggleFavorite(song.id); }} style={{ visibility: song.podcastEpisodeID ? 'hidden' : undefined }}>
          <Icon name={favorite ? 'heart.fill' : 'heart'} size={14} />
        </button>
        <span className="track-time mono-digits">{time(song.duration)}</span>
        <button className="track-more" aria-label={t('home_song_options')} onClick={(e) => { e.stopPropagation(); showSongMenu(e, song, { context, playlistId, playlistIndex: playlistId ? index : undefined }); }}>
          <Icon name="ellipsis" size={16} />
        </button>
      </span>
    </div>
  );
});

export function TrackHeader({ columns = true }: { columns?: boolean }) {
  return (
    <div className={`track-row track-head ${columns ? 'cols' : ''}`} aria-hidden>
      <span className="track-num">#</span>
      <span>{t('song_title_placeholder')}</span>
      {columns && <span>{t('catalog_album')}</span>}
      {columns && <span className="track-date">{t('songsview_sort_date_added')}</span>}
      <span className="track-end"><Icon name="clock" size={14} /></span>
    </div>
  );
}

/** Renders only the visible rows, so libraries with thousands of songs stay smooth. */
export function SongList({ songs, scrollParent, header = true, ...rest }: { songs: Song[]; scrollParent?: () => HTMLElement | null; header?: boolean } & Omit<RowProps, 'song' | 'index' | 'context'> & { numbered?: boolean; subtitleFor?: (s: Song) => string }) {
  const ref = useRef<HTMLDivElement>(null);
  const [range, setRange] = useState({ start: 0, end: 60 });
  const ROW = 56;
  const { numbered, subtitleFor, ...rowProps } = rest as any;
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const scroller = scrollParent?.() ?? (el.closest('.scroll') as HTMLElement | null) ?? (el.closest('.sheet-body') as HTMLElement | null);
    if (!scroller) return;
    const update = () => {
      const top = el.getBoundingClientRect().top - scroller.getBoundingClientRect().top;
      const start = Math.max(0, Math.floor(-top / ROW) - 15);
      const end = Math.min(songs.length, Math.ceil((-top + scroller.clientHeight) / ROW) + 15);
      setRange((r) => (r.start === start && r.end === end ? r : { start, end }));
    };
    update();
    scroller.addEventListener('scroll', update, { passive: true });
    window.addEventListener('resize', update);
    return () => { scroller.removeEventListener('scroll', update); window.removeEventListener('resize', update); };
  }, [songs.length, scrollParent]);
  const visible = songs.slice(range.start, range.end);
  return (
    <div className="tracks">
      {header && <TrackHeader columns={rowProps.columns !== false} />}
      <div ref={ref} style={{ position: 'relative', height: songs.length * ROW }}>
        <div style={{ position: 'absolute', left: 0, right: 0, top: range.start * ROW }}>
          {visible.map((song, i) => (
            <SongRow key={song.id + ':' + (range.start + i)} song={song} index={range.start + i} context={songs}
              trackNumber={numbered ? song.trackNumber ?? range.start + i + 1 : undefined} subtitle={subtitleFor?.(song)} {...rowProps} />
          ))}
        </div>
      </div>
    </div>
  );
}
