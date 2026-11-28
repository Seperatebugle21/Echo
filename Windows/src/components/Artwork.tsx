import { memo, useState, type CSSProperties } from 'react';
import type { Song } from '../../shared/types';
import { artURL, coverURL } from '../lib/bridge';
import { Icon } from './Icon';
import { useSettings } from '../store/settings';

interface Props {
  song?: Song | null;
  url?: string;
  size?: number | string;
  radius?: number | string;
  large?: boolean;
  className?: string;
  style?: CSSProperties;
  symbol?: string;
  shadow?: boolean;
  round?: boolean;
}

/** A cover with a soft fade-in and Echo's music-note placeholder. */
export const Artwork = memo(function Artwork({ song, url, size = 48, radius = 8, large, className = '', style, symbol = 'music.note', shadow, round }: Props) {
  const showCovers = useSettings((s) => s.showCovers);
  const src = url ?? (song && showCovers ? artURL(song.id, song.artwork, large ? 'large' : 'small') : undefined);
  const [loaded, setLoaded] = useState<string | null>(null);
  const [failed, setFailed] = useState<string | null>(null);
  const dimension = typeof size === 'number' ? `${size}px` : size;
  const iconSize = typeof size === 'number' ? Math.max(14, Math.min(64, size * 0.38)) : 28;
  return (
    <div className={`cover ${shadow ? 'cover-shadow' : ''} ${className}`} style={{ width: dimension, height: dimension, borderRadius: round ? '50%' : radius, ...style }}>
      {(!src || failed === src || loaded !== src) && (
        <div className="cover-placeholder"><Icon name={symbol} size={iconSize} /></div>
      )}
      {src && failed !== src && (
        <img src={src} alt="" loading="lazy" decoding="async" draggable={false}
          style={{ opacity: loaded === src ? 1 : 0 }}
          onLoad={() => setLoaded(src)} onError={() => setFailed(src)} />
      )}
    </div>
  );
});

/** Four covers in a grid, like playlist and collection artwork on iOS. */
export function Mosaic({ songs, size, radius = 12 }: { songs: Song[]; size: number | string; radius?: number }) {
  const withArt = songs.filter((s) => s.artwork);
  const unique: Song[] = [];
  const seen = new Set<string>();
  for (const s of withArt) { const k = s.album ?? s.id; if (!seen.has(k)) { seen.add(k); unique.push(s); } if (unique.length === 4) break; }
  const dimension = typeof size === 'number' ? `${size}px` : size;
  if (unique.length < 4) return <Artwork song={unique[0] ?? songs[0]} size={size} radius={radius} symbol="music.note.list" />;
  return (
    <div className="cover" style={{ width: dimension, height: dimension, borderRadius: radius, display: 'grid', gridTemplateColumns: '1fr 1fr', gridTemplateRows: '1fr 1fr' }}>
      {unique.map((s) => <Artwork key={s.id} song={s} size="100%" radius={0} />)}
    </div>
  );
}

export function PlaylistArtwork({ cover, songs, size, radius = 12 }: { cover?: { kind: string; name?: string }; songs: Song[]; size: number | string; radius?: number }) {
  if (cover?.kind === 'builtin' || cover?.kind === 'custom') return <Artwork url={coverURL(cover.name ?? '')} size={size} radius={radius} symbol="music.note.list" />;
  return <Mosaic songs={songs} size={size} radius={radius} />;
}
