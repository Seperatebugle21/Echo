import { useEffect, useState, type ReactNode } from 'react';
import type { Song } from '../../shared/types';
import { Page, GlassIconButton } from './Page';
import { Icon } from './Icon';
import { SearchField } from './controls';
import { paletteFrom, type ArtPalette } from '../lib/colors';
import { useScheme } from '../lib/theme';
import { usePlayer } from '../store/player';
import { t } from '../i18n';

// Album, artist and playlist pages: the cover on top, the page washed in the
// cover's colours, tinted title, buttons and tracks, and a search inside the page.

interface Props {
  title: string;
  kind: string;
  subtitle?: ReactNode;
  meta?: ReactNode;
  artwork: ReactNode;
  artworkURL?: string;
  round?: boolean;
  songs: Song[];
  actions?: ReactNode;
  trailing?: ReactNode;
  children: (filtered: Song[], tint: string | undefined) => ReactNode;
  footer?: ReactNode;
  search?: boolean;
  onPlay?: (shuffle: boolean) => void;
  playLabel?: string;
}

export function useCoverPalette(url?: string): ArtPalette | null {
  const [p, setP] = useState<ArtPalette | null>(null);
  useEffect(() => { let alive = true; setP(null); if (url) void paletteFrom(url).then((x) => alive && setP(x)); return () => { alive = false; }; }, [url]);
  return p;
}

export function CollectionPage({ title, kind, subtitle, meta, artwork, artworkURL, round, songs, actions, trailing, children, footer, search = true, onPlay, playLabel }: Props) {
  const palette = useCoverPalette(artworkURL);
  const scheme = useScheme();
  const [query, setQuery] = useState('');
  const tint = palette ? (scheme === 'dark' ? palette.accentDark : palette.accentLight) : undefined;
  const bg = palette ? (scheme === 'dark' ? palette.darkBackground : palette.lightBackground) : null;
  const q = query.trim().toLowerCase();
  const filtered = q ? songs.filter((s) => `${s.title} ${s.artist} ${s.album ?? ''}`.toLowerCase().includes(q)) : songs;
  const play = (shuffle: boolean) => (onPlay ? onPlay(shuffle) : usePlayer.getState().playSongs(songs, 0, { shuffle }));
  return (
    <div className="collection" style={{ ['--tint' as any]: tint ?? 'var(--accent)' }}>
      {bg && <div className="collection-bg" style={{ background: `linear-gradient(180deg, ${bg[0]} 0%, ${bg[1]} 70%, ${bg[1]} 100%)` }} />}
      <Page title={title} back hero compactTitle={title} trailing={trailing}>
        <div className="collection-hero">
          <div className={`collection-cover ${round ? 'round' : ''}`}>{artwork}</div>
          <div className="collection-info">
            <span className="pill" style={{ color: tint ?? 'var(--accent)', background: 'color-mix(in srgb, var(--tint) 16%, transparent)' }}>{kind}</span>
            <h1 className="collection-title">{title}</h1>
            {subtitle && <div className="collection-subtitle" style={{ color: tint }}>{subtitle}</div>}
            {meta && <div className="caption secondary">{meta}</div>}
            <div className="row gap10" style={{ marginTop: 14, flexWrap: 'wrap' }}>
              <button className="btn collection-btn" disabled={!songs.length} onClick={() => play(false)}><Icon name="play.fill" size={16} />{playLabel ?? t('home_play')}</button>
              <button className="btn collection-btn" disabled={songs.length < 2} onClick={() => play(true)}><Icon name="shuffle" size={17} />{t('shuffle_action')}</button>
              {actions}
            </div>
          </div>
        </div>
        {search && songs.length > 8 && (
          <div className="page-pad" style={{ margin: '4px 0 10px', maxWidth: 420 }}>
            <SearchField value={query} onChange={setQuery} placeholder={t('collection_search')} />
          </div>
        )}
        {children(filtered, tint)}
        {footer}
      </Page>
    </div>
  );
}

export function HeaderMenuButton({ onClick, label }: { onClick: (e: React.MouseEvent) => void; label?: string }) {
  return <GlassIconButton icon="ellipsis" label={label ?? t('home_song_options')} onClick={onClick} />;
}
