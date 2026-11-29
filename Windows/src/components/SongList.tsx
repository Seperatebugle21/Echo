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
}

export const SongRow = memo(function SongRow({ song, index, context, showArt = true, trackNumber, subtitle, playlistId, tint, onPlay, draggable, onMove, selected, onSelect }: RowProps) {
  const current = usePlayer((s) => s.queue[s.index]?.id === song.id);
  const playing = usePlayer((s) => s.playing && s.queue[s.index]?.id === song.id);
  const favorite = useLibrary((l) => l.favorites.includes(song.id));
  const [over, setOver] = useState(false);
  const play = () => (onPlay ? onPlay() : usePlayer.getState().playSong(song, context));
  return (
    <div role="button" tabIndex={0} className={`song-row ${current ? 'playing' : ''} ${over ? 'drag-over' : ''}`}
      style={{ ...(selected ? { background: 'rgba(var(--accent-rgb), 0.16)' } : {}), ...(tint ? { ['--accent' as any]: tint } : {}) }}
      onClick={(e) => { if (onSelect && (e.ctrlKey || e.shiftKey || e.metaKey)) onSelect(e); else play(); }}
      onKeyDown={(e) => { if (e.key === 'Enter') play(); }}
      onContextMenu={(e) => showSongMenu(e, song, { context, playlistId, playlistIndex: playlistId ? index : undefined })}
      draggable={draggable}
      onDragStart={(e) => { e.dataTransfer.setData('text/echo-index', String(index)); e.dataTransfer.effectAllowed = 'move'; }}
      onDragOver={(e) => { if (draggable) { e.preventDefault(); setOver(true); } }}
      onDragLeave={() => setOver(false)}
      onDrop={(e) => { setOver(false); const from = Number(e.dataTransfer.getData('text/echo-index')); if (draggable && Number.isFinite(from) && from !== index) onMove?.(from, index); }}>
      {trackNumber != null
        ? <span className="track-no">{current ? <span style={{ color: tint ?? 'var(--accent)', display: 'inline-flex' }}>{playing ? <EqualizerBars size={18} /> : <Icon name="play.fill" size={13} />}</span> : trackNumber}</span>
        : showArt && (
          <div style={{ position: 'relative' }}>
            <Artwork song={song} url={(song as any).remoteArtwork} size={48} radius={8} />
            {current && <div className="center" style={{ position: 'absolute', inset: 0, borderRadius: 8, background: 'rgba(0,0,0,0.45)', color: '#fff' }}>{playing ? <EqualizerBars size={20} color="#fff" /> : <Icon name="play.fill" size={16} />}</div>}
          </div>
        )}
      <div className="col grow song-main" style={{ gap: 2 }}>
        <span className="song-title truncate">{song.title}</span>
        <span className="song-sub truncate">{subtitle ?? song.artist}</span>
      </div>
      {/* Extra columns on wide windows (hidden by a container query when narrow). */}
      {song.album
        ? <button className="wide-col col-album truncate" onClick={(e) => { e.stopPropagation(); useUI.getState().push({ name: 'album', id: albumKey(song.album!, song.albumArtist?.trim() || song.artist.split(/,| & | feat\.? /i)[0].trim()) }); }}>{song.album}</button>
        : <span className="wide-col col-album" />}
      <span className="wide-col col-date">{song.dateAdded && !song.podcastEpisodeID ? shortDate(song.dateAdded) : ''}</span>
      <span style={{ width: 13, flexShrink: 0, display: 'flex' }}>{favorite && <Icon name="star.fill" size={13} style={{ color: tint ?? 'var(--accent)' }} />}</span>
      <span className="caption secondary mono-digits" style={{ width: 44, textAlign: 'right', flexShrink: 0 }}>{time(song.duration)}</span>
      <button className="icon-btn row-actions" style={{ width: 34, height: 34 }} aria-label={t('home_song_options')}
        onClick={(e) => { e.stopPropagation(); showSongMenu(e, song, { context, playlistId, playlistIndex: playlistId ? index : undefined }); }}>
        <Icon name="ellipsis" size={18} />
      </button>
    </div>
  );
});

const dateFormatter = new Map<string, Intl.DateTimeFormat>();
function shortDate(ms: number): string {
  const lang = currentLanguage();
  if (!dateFormatter.has(lang)) dateFormatter.set(lang, new Intl.DateTimeFormat(lang, { day: 'numeric', month: 'short', year: 'numeric' }));
  return dateFormatter.get(lang)!.format(ms);
}

/** Column titles, shown above lists on wide windows. */
export function SongListHeader() {
  return (
    <div className="song-row song-head" aria-hidden>
      <span style={{ width: 48, flexShrink: 0, textAlign: 'center' }}>#</span>
      <span className="grow song-main">{t('song_title_placeholder')}</span>
      <span className="wide-col col-album">{t('catalog_album')}</span>
      <span className="wide-col col-date">{t('songsview_sort_date_added')}</span>
      <span style={{ width: 13 }} />
      <span style={{ width: 44, textAlign: 'right', flexShrink: 0 }}><Icon name="clock" size={14} /></span>
      <span style={{ width: 34, flexShrink: 0 }} />
    </div>
  );
}

/** Renders only the visible rows, so libraries with thousands of songs stay smooth. */
export function SongList({ songs, scrollParent, ...rest }: { songs: Song[]; scrollParent?: () => HTMLElement | null } & Omit<RowProps, 'song' | 'index' | 'context'> & { numbered?: boolean; subtitleFor?: (s: Song) => string }) {
  const ref = useRef<HTMLDivElement>(null);
  const [range, setRange] = useState({ start: 0, end: 60 });
  const ROW = 60;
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
    <div className="song-list">
    <SongListHeader />
    <div ref={ref} style={{ position: 'relative', height: songs.length * ROW }}>
      <div style={{ position: 'absolute', left: 0, right: 0, top: range.start * ROW }}>
        {visible.map((song, i) => (
          <SongRow key={song.id + ':' + (range.start + i)} song={song} index={range.start + i} context={songs}
            trackNumber={numbered ? range.start + i + 1 : undefined} subtitle={subtitleFor?.(song)} {...rowProps} />
        ))}
      </div>
    </div>
    </div>
  );
}
