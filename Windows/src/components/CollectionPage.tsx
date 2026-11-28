import { useEffect, useState, type ReactNode } from 'react';
import type { Song } from '../../shared/types';
import { Page, GlassIconButton } from './Page';
import { Icon } from './Icon';
import { SearchField } from './controls';
import { paletteFrom, type ArtPalette } from '../lib/colors';
import { useScheme } from '../lib/theme';
import { usePlayer } from '../store/player';
import { t } from '../i18n';

// Album, artist, playlist and podcast pages: a banner with the blurred cover,
// the cover itself, title and a round play button, then the track table.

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
  playIcon?: string;
}

export function useCoverPalette(url?: string): ArtPalette | null {
  const [p, setP] = useState<ArtPalette | null>(null);
  useEffect(() => { let alive = true; setP(null); if (url) void paletteFrom(url).then((x) => alive && setP(x)); return () => { alive = false; }; }, [url]);
  return p;
}

export function CollectionPage({ title, kind, subtitle, meta, artwork, artworkURL, round, songs, actions, trailing, children, footer, search = true, onPlay, playLabel, playIcon = 'play.fill' }: Props) {
  const palette = useCoverPalette(artworkURL);
  const scheme = useScheme();
  const [query, setQuery] = useState('');
  const tint = palette ? (scheme === 'dark' ? palette.accentDark : palette.accentLight) : undefined;
  const q = query.trim().toLowerCase();
  const filtered = q ? songs.filter((s) => `${s.title} ${s.artist} ${s.album ?? ''}`.toLowerCase().includes(q)) : songs;
  const canPlay = !!onPlay || songs.length > 0;
  const play = (shuffle: boolean) => (onPlay ? onPlay(shuffle) : usePlayer.getState().playSongs(songs, 0, { shuffle }));
  return (
    <div className="collection">
      <Page title={title} hero compactTitle={title} trailing={trailing}>
        <section className="banner" style={palette ? { ['--banner' as any]: palette.darkBackground[0] } : undefined}>
          {artworkURL && <div className="banner-bg"><img src={artworkURL} alt="" /></div>}
          <div className="banner-shade" />
          <div className="banner-content">
            <div className={`banner-cover ${round ? 'round' : ''}`}>{artwork}</div>
            <div className="banner-info">
              <span className="banner-kind">{kind}</span>
              <h1 className="banner-title">{title}</h1>
              {subtitle && <div className="banner-subtitle">{subtitle}</div>}
              {meta && <div className="banner-meta">{meta}</div>}
            </div>
            {canPlay && (
              <button className="play-fab banner-play" aria-label={playLabel ?? t('home_play')} title={playLabel ?? t('home_play')} onClick={() => play(false)}>
                <Icon name={playIcon} size={22} />
              </button>
            )}
          </div>
        </section>
        <div className="collection-toolbar">
          {!onPlay || songs.length ? <button className="btn" disabled={songs.length < 2 && !onPlay} onClick={() => play(true)}><Icon name="shuffle" size={15} />{t('shuffle_action')}</button> : null}
          {actions}
          <span className="grow" />
          {search && songs.length > 8 && <SearchField value={query} onChange={setQuery} placeholder={t('collection_search')} style={{ width: 240 }} />}
        </div>
        {children(filtered, tint)}
        {footer}
      </Page>
    </div>
  );
}

export function HeaderMenuButton({ onClick, label }: { onClick: (e: React.MouseEvent) => void; label?: string }) {
  return <GlassIconButton icon="ellipsis" label={label ?? t('home_song_options')} onClick={onClick} />;
}
