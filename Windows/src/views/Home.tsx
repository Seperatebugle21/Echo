import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { OnlineAlbum, Song } from '../../shared/types';
import { currentLanguage, t, useLanguage } from '../i18n';
import { useLibrary, albumGroups, artistGroups, favoriteSongs, musicSongs, playlistSongs, recentlyAdded, recentlyPlayed } from '../store/library';
import { usePlayer, usePlaybackTime } from '../store/player';
import { useSettings, homeFilters, homeFilterIncludes, type HomeFilter, type HomeSection } from '../store/settings';
import { useUI } from '../store/ui';
import { usePodcasts } from '../store/podcasts';
import { Page, GlassIconButton } from '../components/Page';
import { OnlineHomeButton } from './Online';
import { Artwork, Mosaic, PlaylistArtwork } from '../components/Artwork';
import { ArtworkSurface, CoverTile, Rail, SongRail } from '../components/Cards';
import { Icon } from '../components/Icon';
import { Waveform } from '../components/Visualizer';
import { showSongMenu } from '../components/SongMenu';
import { useArtPalette } from '../lib/theme';
import { relativeDate, time } from '../lib/format';
import * as rec from '../lib/recommend';
import { api, artURL } from '../lib/bridge';

function useWidth(): number {
  const [w, setW] = useState(window.innerWidth);
  useEffect(() => { const r = () => setW(window.innerWidth); window.addEventListener('resize', r); return () => window.removeEventListener('resize', r); }, []);
  // The main area minus the page padding; capped by the content width.
  return Math.min(w, 1640);
}

function layout(width: number) {
  return {
    song: Math.min(200, Math.max(120, (width - 64) / 6.2)),
    mix: Math.min(300, Math.max(190, (width - 52) / 4.4)),
    discovery: Math.min(380, Math.max(260, (width - 40) / 3.4)),
  };
}

/** The ambient glow of the playing song's colours at the top of Home. */
function AmbientGlow() {
  const song = usePlayer((s) => s.queue[s.index] ?? null);
  const fallback = useLibrary((l) => (song ? null : recentlyPlayed(l)[0] ?? null));
  const src = (song ?? fallback)?.artwork ? artURL((song ?? fallback)!.id, (song ?? fallback)!.artwork, 'small') : undefined;
  if (!src) return null;
  return <div className="ambient-glow" aria-hidden><img key={src} src={src} alt="" /></div>;
}

function NowPlayingSpotlight({ fallback }: { fallback?: Song }) {
  const current = usePlayer((s) => s.queue[s.index] ?? null);
  const playing = usePlayer((s) => s.playing);
  const live = useLibrary((l) => (current ? l.byId.get(current.id) : undefined)) ?? current;
  const song = live ?? fallback ?? null;
  const palette = useArtPalette(song);
  const t0 = usePlaybackTime((s) => s.time);
  const duration = usePlaybackTime((s) => s.duration);
  if (!song) return null;
  const tint = palette?.accentDark ?? 'var(--accent)';
  const open = () => { if (current) useUI.getState().openNowPlaying(); else usePlayer.getState().playSong(song, recentlyPlayed(useLibrary.getState()).slice(0, 50)); };
  return (
    <div className="page-pad">
      <div className="spotlight press" role="button" tabIndex={0} onClick={open} aria-label={t('home_open_player_hint')}
        style={{ background: palette ? `linear-gradient(135deg, ${palette.darkBackground[0]}, ${palette.darkBackground[1]})` : undefined }}>
        <Artwork song={song} url={(song as any).remoteArtwork} size={112} radius={14} shadow large />
        <div className="col grow" style={{ gap: 4, minWidth: 0 }}>
          <span className="caption2" style={{ letterSpacing: 2, fontWeight: 700, color: tint }}>{current ? t('home_now_playing') : t('home_ready_to_play')}</span>
          <span className="title3 truncate" style={{ color: '#fff' }}>{song.title}</span>
          <span className="subhead truncate" style={{ color: 'rgba(255,255,255,0.65)' }}>{song.artist}</span>
          <div style={{ margin: '6px 0 2px', color: tint }}><Waveform height={30} color={palette?.accentDark ?? undefined} /></div>
          {current && (
            <div className="row gap8 caption mono-digits" style={{ color: 'rgba(255,255,255,0.6)' }}>
              <span>{time(t0)}</span>
              <div className="grow" style={{ height: 4, borderRadius: 2, background: 'rgba(255,255,255,0.2)', overflow: 'hidden' }}><div style={{ height: '100%', width: `${duration ? (t0 / duration) * 100 : 0}%`, background: '#fff' }} /></div>
              <span>{time(duration)}</span>
            </div>
          )}
        </div>
        <div className="col gap8">
          <button className="spot-btn" aria-label={playing ? t('home_pause') : t('home_play')} onClick={(e) => { e.stopPropagation(); if (current) usePlayer.getState().toggle(); else open(); }}>
            <Icon name={playing ? 'pause.fill' : 'play.fill'} size={22} />
          </button>
          {current && <button className="spot-btn small" aria-label={t('next_track_action')} onClick={(e) => { e.stopPropagation(); usePlayer.getState().next(); }}><Icon name="forward.fill" size={18} /></button>}
        </div>
      </div>
    </div>
  );
}

/** Section header with an accent "All" link, as on iOS. */
function SectionTitle({ title, onMore }: { title: string; onMore?: () => void }) {
  return (
    <div className="section-title">
      <h2 className="title2">{title}</h2>
      {onMore && <button className="home-more press" onClick={onMore}>{t('fetch_view_all')}</button>}
    </div>
  );
}

/** Date line and a greeting that follows the time of day. */
function HomeGreeting() {
  const [now, setNow] = useState(() => new Date());
  useEffect(() => { const id = window.setInterval(() => setNow(new Date()), 60_000); return () => window.clearInterval(id); }, []);
  const hour = now.getHours();
  const key = hour >= 5 && hour < 12 ? 'fetch_greeting_morning' : hour >= 12 && hour < 18 ? 'fetch_greeting_afternoon' : 'fetch_greeting_evening';
  let date: string;
  try { date = now.toLocaleDateString(currentLanguage(), { weekday: 'long', day: 'numeric', month: 'long' }); } catch { date = now.toDateString(); }
  return (
    <div className="col" style={{ minWidth: 0 }}>
      <span className="home-date">{date.toLocaleUpperCase(currentLanguage())}</span>
      <h1 className="home-greeting truncate">{t(key)}</h1>
    </div>
  );
}

/** Filter chips with a sliding accent pill. */
function HomeFilterBar({ value, onChange }: { value: HomeFilter; onChange: (f: HomeFilter) => void }) {
  const refs = useRef<Partial<Record<HomeFilter, HTMLButtonElement | null>>>({});
  const [pill, setPill] = useState<{ x: number; w: number } | null>(null);
  const lang = useLanguage();
  useLayoutEffect(() => {
    const measure = () => { const el = refs.current[value]; if (el) setPill({ x: el.offsetLeft, w: el.offsetWidth }); };
    measure();
    window.addEventListener('resize', measure);
    return () => window.removeEventListener('resize', measure);
  }, [value, lang]);
  return (
    <div className="home-filters page-pad" role="tablist">
      <div className="home-filter-track">
        {pill && <span className="home-filter-pill" style={{ transform: `translateX(${pill.x}px)`, width: pill.w }} />}
        {homeFilters.map((f) => (
          <button key={f} ref={(el) => { refs.current[f] = el; }} role="tab" aria-selected={value === f} className={`home-chip ${value === f ? 'active' : ''}`} onClick={() => onChange(f)}>
            {t('home_filter_' + f)}
          </button>
        ))}
      </div>
    </div>
  );
}

function ShortcutTile({ title, cover, onClick, accent }: { title: string; cover: React.ReactNode; onClick: () => void; accent?: boolean }) {
  return (
    <button className={`shortcut-tile press ${accent ? 'fav' : ''}`} onClick={onClick}>
      <span className="shortcut-cover">{cover}</span>
      <span className="shortcut-title clamp2">{title}</span>
    </button>
  );
}

function QuickAccess({ grid }: { grid?: boolean }) {
  const lib = useLibrary();
  const recent = recentlyPlayed(lib), added = recentlyAdded(lib);
  const push = useUI((s) => s.push);
  const playlists = useMemo(() => lib.playlists.map((p) => ({ p, songs: playlistSongs(lib, p) })).filter((x) => x.songs.length).slice(0, 2), [lib]);
  const symbolTile = (symbol: string) => <span className="shortcut-symbol"><Icon name={symbol} size={22} weight={2.4} /></span>;
  return (
    <section>
      {grid && <SectionTitle title={t('home_quick_access')} />}
      <div className={`shortcut-grid ${grid ? '' : 'page-pad'}`}>
        <ShortcutTile accent title={t('libraryview_favorites')} cover={symbolTile('heart.fill')} onClick={() => push({ name: 'favorites' })} />
        <ShortcutTile title={t('home_recent')} cover={recent[0] ? <Artwork song={recent[0]} size={56} radius={10} /> : symbolTile('clock')} onClick={() => push({ name: 'recentPlayed' })} />
        <ShortcutTile title={t('tab_songs')} cover={added[0] ? <Artwork song={added[0]} size={56} radius={10} /> : symbolTile('music.note')} onClick={() => push({ name: 'songs' })} />
        <ShortcutTile title={t('libraryview_playlists')} cover={symbolTile('music.note.list')} onClick={() => push({ name: 'playlists' })} />
        {playlists.map(({ p, songs }) => (
          <ShortcutTile key={p.id} title={p.nameKey ? t(p.nameKey) : p.name} cover={<PlaylistArtwork cover={p.cover} songs={songs} size={56} radius={10} />} onClick={() => push({ name: 'playlist', id: p.id })} />
        ))}
      </div>
    </section>
  );
}

/** A compact list of songs: optional rank, cover, title and a detail line. */
function HomeSongList({ songs, detail, ranked }: { songs: Song[]; detail?: (song: Song, i: number) => string; ranked?: boolean }) {
  const current = usePlayer((p) => p.queue[p.index]?.id);
  const playing = usePlayer((p) => p.playing);
  return (
    <div className="page-pad">
      <div className="home-list">
        {songs.map((song, i) => {
          const live = current === song.id;
          return (
            <div key={song.id} className={`home-row press ${live ? 'playing' : ''}`} role="button" tabIndex={0}
              onClick={() => usePlayer.getState().playSong(song, songs)} onContextMenu={(e) => { e.preventDefault(); showSongMenu(e, song, { context: songs }); }}>
              {ranked && <span className={`home-rank mono-digits ${i < 3 ? 'top' : ''}`}>{i + 1}</span>}
              <Artwork song={song} size={48} radius={9} />
              <span className="col grow" style={{ minWidth: 0 }}>
                <span className="truncate" style={{ fontWeight: 600 }}>{song.title}</span>
                <span className="truncate caption secondary">{song.artist}</span>
              </span>
              {live && playing
                ? <span className="accent" style={{ width: 28 }}><Waveform height={18} /></span>
                : detail && <span className="caption secondary mono-digits" style={{ whiteSpace: 'nowrap' }}>{detail(song, i)}</span>}
              <button className="icon-btn home-row-more" aria-label={t('home_song_options')} onClick={(e) => { e.stopPropagation(); showSongMenu(e, song, { context: songs }); }}><Icon name="ellipsis" size={18} /></button>
            </div>
          );
        })}
      </div>
    </div>
  );
}

/** "Top of your week": the songs you played longest in the last seven days, numbered. */
function TopWeek() {
  const revision = useLibrary((l) => l.revision);
  const top = useMemo(() => rec.listeningWeek().top, [revision]);
  if (!top.length) return null;
  const songs = top.map((x) => x.s);
  const minutes = new Map(top.map(({ s, n }) => [s.id, Math.max(1, Math.round((n * (s.duration || 180)) / 60))]));
  return (
    <section>
      <SectionTitle title={t('home_top_week')} onMore={() => useUI.getState().push({ name: 'smart', section: 'topWeek', title: t('home_top_week'), songs })} />
      <HomeSongList songs={songs} ranked detail={(s) => t('home_top_week_minutes', minutes.get(s.id) ?? 0)} />
    </section>
  );
}

/** Quick picks on wide windows: three columns of rows, like a desktop music app. */
function QuickPickGrid({ songs }: { songs: Song[] }) {
  const current = usePlayer((p) => p.queue[p.index]?.id);
  const playing = usePlayer((p) => p.playing);
  return (
    <div className="pick-grid page-pad">
      {songs.map((song) => (
        <button key={song.id} className={`pick-row ${current === song.id ? 'playing' : ''}`} onClick={() => usePlayer.getState().playSong(song, songs)} onContextMenu={(e) => showSongMenu(e, song, { context: songs })}>
          <span className="pick-cover">
            <Artwork song={song} size={52} radius={8} />
            <span className="pick-play"><Icon name={current === song.id && playing ? 'waveform' : 'play.fill'} size={16} /></span>
          </span>
          <span className="col grow" style={{ minWidth: 0, textAlign: 'left' }}>
            <span className="truncate" style={{ fontWeight: 600 }}>{song.title}</span>
            <span className="truncate caption secondary">{song.artist}</span>
          </span>
          <span className="caption tertiary mono-digits">{time(song.duration)}</span>
        </button>
      ))}
    </div>
  );
}

function ForYou({ width }: { width: number }) {
  const revision = useLibrary((l) => l.revision);
  const mixes = useMemo(() => rec.personalMixes(), [Math.floor(revision / 20)]);
  if (!mixes.length) return null;
  return (
    <section>
      <SectionTitle title={t('home_for_you')} />
      <Rail>
        {mixes.map((mix) => (
          <div key={mix.kind} className="mix-card press" role="button" tabIndex={0} style={{ width, height: 180 }} onClick={() => useUI.getState().push({ name: 'smart', section: 'forYou', title: t('home_mix_' + mix.kind), songs: mix.songs })}>
            <ArtworkSurface song={mix.songs.find((s) => s.artwork)} />
            <span className="grow" />
            <span className="title3 clamp2" style={{ color: '#fff' }}>{t('home_mix_' + mix.kind)}</span>
            <span className="caption clamp2" style={{ color: 'rgba(255,255,255,0.85)' }}>{t('home_mix_' + mix.kind + '_detail')}</span>
            <button className="mix-play" aria-label={t('home_play_mix', t('home_mix_' + mix.kind))} onClick={(e) => { e.stopPropagation(); usePlayer.getState().playSongs(mix.songs); }}><Icon name="play.fill" size={15} /></button>
          </div>
        ))}
      </Rail>
    </section>
  );
}

function Artists({ width }: { width: number }) {
  const lib = useLibrary();
  const ids = useMemo(() => rec.favoriteArtistIds(14), [Math.floor(lib.revision / 25), lib.favoriteRevision]);
  const groups = artistGroups(lib);
  const byId = new Map(groups.map((g) => [g.id, g]));
  const list = ids.map((id) => byId.get(id)).filter(Boolean) as typeof groups;
  if (!list.length) return null;
  return (
    <section>
      <SectionTitle title={t('home_favorite_artists')} onMore={() => useUI.getState().push({ name: 'artists' })} />
      <Rail>
        {list.map((a) => (
          <CoverTile key={a.id} round width={width} title={a.name} artwork={<Artwork song={a.cover} size={width} round shadow symbol="person.fill" />}
            onClick={() => useUI.getState().push({ name: 'artist', id: a.id })} />
        ))}
      </Rail>
    </section>
  );
}

function Albums({ width, albums }: { width: number; albums: ReturnType<typeof albumGroups> }) {
  if (!albums.length) return null;
  return (
    <section>
      <SectionTitle title={t('home_local_albums')} onMore={() => useUI.getState().push({ name: 'albums' })} />
      <Rail>
        {albums.map((a) => (
          <CoverTile key={a.id} width={width} title={a.name} subtitle={a.artist} artwork={<Artwork song={a.cover} size={width} radius={13} shadow symbol="square.stack" />}
            onClick={() => useUI.getState().push({ name: 'album', id: a.id })} onPlay={() => usePlayer.getState().playSongs(a.songs)} />
        ))}
      </Rail>
    </section>
  );
}

function SongSection({ title, songs, width, onMore }: { title: string; songs: Song[]; width: number; onMore?: () => void }) {
  if (!songs.length) return null;
  return (
    <section>
      <SectionTitle title={title} onMore={onMore} />
      <SongRail songs={songs} width={width} />
    </section>
  );
}

function Discovery({ width }: { width: number }) {
  const lib = useLibrary();
  const unheard = rec.unheardRecent();
  const artists = artistGroups(lib).slice(0, 4);
  const shows = usePodcasts((p) => p.recommended);
  const cards: JSX.Element[] = [];
  if (unheard.length) cards.push(
    <div key="unheard" className="discovery-card press" role="button" tabIndex={0} style={{ width }} onClick={() => usePlayer.getState().playSongs(unheard)}>
      <ArtworkSurface song={unheard[0]} />
      <span className="caption2" style={{ letterSpacing: 1.5, fontWeight: 700, opacity: 0.8 }}>{t('home_discovery_unheard').toUpperCase()}</span>
      <span className="grow" />
      <span className="title3 clamp2">{unheard[0].title}</span>
      <span className="caption" style={{ opacity: 0.8 }}>{t('home_discovery_unheard_detail')}</span>
    </div>,
  );
  if (artists.length) cards.push(
    <div key="artists" className="discovery-card press" role="button" tabIndex={0} style={{ width }} onClick={() => useUI.getState().push({ name: 'artists' })}>
      <ArtworkSurface song={artists[0].cover} />
      <span className="caption2" style={{ letterSpacing: 1.5, fontWeight: 700, opacity: 0.8 }}>{t('home_discovery_artists').toUpperCase()}</span>
      <span className="grow" />
      <div className="row" style={{ marginBottom: 6 }}>{artists.map((a, i) => <Artwork key={a.id} song={a.cover} size={40} round style={{ marginLeft: i ? -10 : 0, boxShadow: '0 0 0 2px rgba(0,0,0,0.4)' }} />)}</div>
      <span className="caption" style={{ opacity: 0.8 }}>{t('home_discovery_artists_detail')}</span>
    </div>,
  );
  if (shows[0]) cards.push(
    <div key="pod" className="discovery-card press" role="button" tabIndex={0} style={{ width }} onClick={() => useUI.getState().push({ name: 'podcast', show: shows[0] })}>
      <ArtworkSurface url={shows[0].artwork} />
      <span className="caption2" style={{ letterSpacing: 1.5, fontWeight: 700, opacity: 0.8 }}>{t('home_discovery_podcast').toUpperCase()}</span>
      <span className="grow" />
      <span className="title3 clamp2">{shows[0].title}</span>
      <span className="caption" style={{ opacity: 0.8 }}>{t('home_discovery_explore_podcast')}</span>
    </div>,
  );
  if (!cards.length) return null;
  return <section><SectionTitle title={t('home_discovery_title')} /><Rail>{cards}</Rail></section>;
}

function PodcastRecommendations({ width }: { width: number }) {
  const shows = usePodcasts((p) => p.recommended);
  const state = usePodcasts((p) => p.recommendedState);
  useEffect(() => { void usePodcasts.getState().loadRecommended(); }, []);
  if (state === 'failed') return (
    <section><SectionTitle title={t('podcasts_recommended')} />
      <div className="page-pad"><div className="smart-card row gap12"><span className="grow secondary">{t('podcasts_recommendations_error')}</span><button className="btn btn-small" onClick={() => void usePodcasts.getState().loadRecommended(true)}>{t('podcasts_retry')}</button></div></div>
    </section>
  );
  if (!shows.length) return null;
  return (
    <section>
      <SectionTitle title={t('podcasts_recommended')} onMore={() => useUI.getState().setTab('podcasts')} />
      <Rail>
        {shows.slice(0, 15).map((s) => (
          <CoverTile key={s.id} width={width} title={s.title} subtitle={s.author} artwork={<Artwork url={s.artwork} size={width} radius={13} shadow symbol="dot.radiowaves" />} onClick={() => useUI.getState().push({ name: 'podcast', show: s })} />
        ))}
      </Rail>
    </section>
  );
}

/** "More albums by your artists": YouTube Music albums of your top artists that are not in the library yet. */
let onlineAlbumCache: { key: string; albums: OnlineAlbum[] } | null = null;
function OnlineAlbums({ width }: { width: number }) {
  const lib = useLibrary();
  const ids = useMemo(() => rec.favoriteArtistIds(3), [lib.favoriteRevision, Math.floor(lib.revision / 50)]);
  const names = ids.map((id) => artistGroups(lib).find((a) => a.id === id)?.name).filter(Boolean) as string[];
  const key = names.join('|');
  const [albums, setAlbums] = useState<OnlineAlbum[]>(onlineAlbumCache?.key === key ? onlineAlbumCache.albums : []);
  useEffect(() => {
    if (!names.length || onlineAlbumCache?.key === key) return;
    let alive = true;
    const owned = new Set(albumGroups(lib).map((a) => a.name.toLowerCase()));
    Promise.all(names.map((n) => api.catalog.search(n).then((r) => r.albums.filter((a) => a.artist.toLowerCase().includes(n.toLowerCase()))).catch(() => [])))
      .then((lists) => {
        const merged = lists.flat().filter((a) => !owned.has(a.title.toLowerCase())).slice(0, 18);
        onlineAlbumCache = { key, albums: merged };
        if (alive) setAlbums(merged);
      });
    return () => { alive = false; };
  }, [key]);
  if (!albums.length) return null;
  return (
    <section>
      <SectionTitle title={t('home_online_albums')} />
      <Rail>
        {albums.map((a) => (
          <CoverTile key={a.id} width={width} title={a.title} subtitle={[a.artist, a.year].filter(Boolean).join(' · ')} artwork={<Artwork url={a.artwork} size={width} radius={13} shadow />}
            onClick={() => useUI.getState().push({ name: 'onlineAlbum', album: a })} />
        ))}
      </Rail>
    </section>
  );
}

function ListeningWeek() {
  const revision = useLibrary((l) => l.revision);
  const week = useMemo(() => rec.listeningWeek(), [revision]);
  const max = Math.max(1, ...week.days.map((d) => d.minutes));
  return (
    <section>
      <SectionTitle title={t('smart_week')} />
      <div className="page-pad">
        <div className="smart-card week-card">
          <div className="col gap4" style={{ minWidth: 160 }}>
            <span className="caption secondary">{t('smart_listening_time')}</span>
            <span className="title1">{week.totalMinutes} <span className="subhead secondary">{t('smart_minutes')}</span></span>
            {week.topArtists.length > 0 && <span className="caption secondary">{week.topArtists.map((a) => a.name).join(' · ')}</span>}
          </div>
          <div className="week-bars" aria-label={t('smart_daily_time')}>
            {week.days.map((d) => (
              <div key={d.key} className="col" style={{ alignItems: 'center', gap: 6, flex: 1 }}>
                <div className="week-bar"><div style={{ height: `${(d.minutes / max) * 100}%` }} /></div>
                <span className="caption2 secondary">{new Date(d.key + 'T12:00').toLocaleDateString(undefined, { weekday: 'narrow' })}</span>
              </div>
            ))}
          </div>
          {week.top.length > 0 && (
            <div className="col gap6" style={{ minWidth: 200, flex: 1 }}>
              <span className="caption secondary">{t('smart_top_songs')}</span>
              {week.top.slice(0, 3).map(({ s, n }) => (
                <button key={s.id} className="row gap8" style={{ textAlign: 'left' }} onClick={() => usePlayer.getState().playSong(s, week.top.map((x) => x.s))}>
                  <Artwork song={s} size={32} radius={6} />
                  <span className="truncate grow subhead">{s.title}</span>
                  <span className="caption secondary">{n}×</span>
                </button>
              ))}
            </div>
          )}
        </div>
      </div>
    </section>
  );
}

function Vibes() {
  const vibes: { id: rec.Vibe; icon: string; color: string }[] = [
    { id: 'energy', icon: 'bolt.fill', color: '#ff9f0a' }, { id: 'chill', icon: 'leaf.fill', color: '#30d158' },
    { id: 'focus', icon: 'sparkles', color: '#64d2ff' }, { id: 'throwback', icon: 'clock.arrow.circlepath', color: '#bf5af2' },
  ];
  return (
    <section>
      <SectionTitle title={t('smart_vibe')} />
      <div className="page-pad vibe-grid">
        {vibes.map((v) => (
          <button key={v.id} className="vibe-card press" style={{ ['--vibe' as any]: v.color }} onClick={() => usePlayer.getState().playSongs(rec.vibeSongs(v.id))}>
            <Icon name={v.icon} size={22} /><span className="headline">{t('smart_vibe_' + v.id)}</span>
          </button>
        ))}
      </div>
    </section>
  );
}

function Surprise() {
  return (
    <section>
      <SectionTitle title={t('smart_surprise')} />
      <div className="page-pad row gap10" style={{ flexWrap: 'wrap' }}>
        <button className="smart-card row gap12 press grow" style={{ minWidth: 240 }} onClick={() => { const s = rec.surprise(); if (s) usePlayer.getState().playSongs([s, ...rec.similarTo(s, new Set([s.id]), 20)]); }}>
          <span className="cell-icon" style={{ background: 'rgba(var(--accent-rgb),0.15)', color: 'var(--accent)' }}><Icon name="dice.fill" size={18} /></span>
          <span className="col" style={{ textAlign: 'left' }}><span className="headline">{t('smart_smart_surprise')}</span><span className="caption secondary">{t('smart_unexpected')}</span></span>
        </button>
        <button className="smart-card row gap12 press grow" style={{ minWidth: 240 }} onClick={() => usePlayer.getState().playSongs(musicSongs(useLibrary.getState()), 0, { shuffle: true })}>
          <span className="cell-icon" style={{ background: 'rgba(var(--accent-rgb),0.15)', color: 'var(--accent)' }}><Icon name="shuffle" size={18} /></span>
          <span className="col" style={{ textAlign: 'left' }}><span className="headline">{t('smart_totally_random')}</span><span className="caption secondary">{t('smart_shuffle')}</span></span>
        </button>
      </div>
    </section>
  );
}

function Flow() {
  return (
    <section>
      <SectionTitle title={t('smart_flow')} />
      <div className="page-pad">
        <button className="flow-card press" onClick={() => usePlayer.getState().playSongs(rec.flow())}>
          <div className="flow-wave"><Waveform height={44} color="rgba(255,255,255,0.9)" /></div>
          <div className="col" style={{ textAlign: 'left' }}><span className="title3">{t('smart_flow')}</span><span className="subhead" style={{ opacity: 0.85 }}>{t('smart_flow_detail')}</span></div>
          <span className="grow" />
          <span className="mix-play static"><Icon name="play.fill" size={16} /></span>
        </button>
      </div>
    </section>
  );
}

function TimeMachine({ width }: { width: number }) {
  const revision = useLibrary((l) => l.revision);
  const buckets = useMemo(() => rec.timeMachine(), [Math.floor(revision / 10)]);
  if (!buckets.length) return null;
  return (
    <section>
      <SectionTitle title={t('smart_time_machine')} />
      <Rail>
        {buckets.map((b) => (
          <button key={b.label} className="mix-card press" style={{ width, height: 150 }} onClick={() => usePlayer.getState().playSongs(b.songs)}>
            <ArtworkSurface song={b.songs.find((s) => s.artwork)} />
            <span className="grow" />
            <span className="title3" style={{ color: '#fff' }}>{t(b.label)}</span>
            <span className="caption" style={{ color: 'rgba(255,255,255,0.8)' }}>{t('libraryview_songs_count', b.songs.length)}</span>
          </button>
        ))}
      </Rail>
    </section>
  );
}

function UpNext() {
  const queue = usePlayer((s) => s.queue);
  const index = usePlayer((s) => s.index);
  const next = queue.slice(index + 1, index + 5);
  return (
    <section>
      <SectionTitle title={t('smart_up_next')} onMore={() => useUI.getState().openNowPlaying('queue')} />
      <div className="page-pad">
        <div className="smart-card col gap8">
          {next.length ? next.map((s, i) => (
            <button key={s.id + i} className="row gap10" style={{ textAlign: 'left' }} onClick={() => usePlayer.getState().jump(index + 1 + i)}>
              <Artwork song={s} url={(s as any).remoteArtwork} size={40} radius={7} />
              <span className="col grow" style={{ minWidth: 0 }}><span className="truncate" style={{ fontWeight: 500 }}>{s.title}</span><span className="truncate caption secondary">{s.artist}</span></span>
            </button>
          )) : <span className="secondary subhead">{t('smart_queue_empty')}</span>}
        </div>
      </div>
    </section>
  );
}

function Shortcut({ title, icon, onClick }: { title: string; icon: string; onClick: () => void }) {
  return (
    <div className="page-pad">
      <button className="smart-card row press" style={{ width: '100%', minHeight: 56 }} onClick={onClick}>
        <span className="row gap10 headline"><Icon name={icon} size={18} className="accent" />{title}</span>
        <span className="grow" />
        <Icon name="chevron.right" size={16} className="secondary" />
      </button>
    </div>
  );
}

export function HomeView() {
  useLanguage();
  const sections = useSettings((s) => s.homeSections);
  const filter = useSettings((s) => s.homeFilter) ?? 'all';
  const setFilter = (f: HomeFilter) => useSettings.getState().set({ homeFilter: f });
  const visible = useMemo(() => {
    const list = sections.filter((x) => homeFilterIncludes(filter, x));
    if (filter === 'podcasts' && !list.includes('podcasts')) list.push('podcasts');
    return list;
  }, [sections, filter]);
  const intelligence = useSettings((s) => s.intelligenceEnabled);
  const lib = useLibrary();
  const width = useWidth();
  const L = layout(width);
  const [refresh, setRefresh] = useState(0);
  const picks = useMemo(() => rec.quickPicks(refresh), [refresh, Math.floor(lib.revision / 15), lib.favoriteRevision, lib.songs.length]);
  const recent = recentlyPlayed(lib), added = recentlyAdded(lib), favs = favoriteSongs(lib);
  const albums = albumGroups(lib);
  const empty = !musicSongs(lib).length;
  const gems = useMemo(() => rec.hiddenGems(), [Math.floor(lib.revision / 20)]);
  const revisit = useMemo(() => rec.revisitAlbums(), [Math.floor(lib.revision / 20)]);
  const ui = useUI.getState();
  const wide = width >= 1060;

  const render = (section: HomeSection) => {
    switch (section) {
      case 'nowPlaying': return <NowPlayingSpotlight fallback={recent[0] ?? added[0]} />;
      case 'quickAccess': return <QuickAccess />;
      case 'topWeek': return <TopWeek />;
      case 'quickPicks': return picks.length ? (
        <section>
          <div className="section-title"><h2 className="title2">{t('home_quick_picks')}</h2><button className="icon-btn" aria-label={t('home_refresh_picks')} onClick={() => setRefresh((r) => r + 1)}><Icon name="arrow.clockwise" size={18} /></button></div>
          {wide ? <QuickPickGrid songs={picks} /> : <SongRail songs={picks} width={L.song} />}
        </section>
      ) : null;
      case 'forYou': return <ForYou width={L.mix} />;
      case 'recentlyPlayed': return <SongSection title={t('homeview_recent_played')} songs={recent.slice(0, 12)} width={L.song} onMore={() => ui.push({ name: 'recentPlayed' })} />;
      case 'artists': return <Artists width={L.song} />;
      case 'recentlyAdded': return added.length ? (
        <section>
          <SectionTitle title={t('homeview_recent_added')} onMore={() => ui.push({ name: 'recentAdded' })} />
          <HomeSongList songs={added.slice(0, 4)} detail={(s) => relativeDate(s.dateAdded)} />
        </section>
      ) : null;
      case 'discovery': return <Discovery width={L.discovery} />;
      case 'albums': return <Albums width={L.song} albums={albums.slice(0, 16)} />;
      case 'favorites': return <SongSection title={t('homeview_favorites')} songs={favs.slice(0, 12)} width={L.song} onMore={() => ui.push({ name: 'favorites' })} />;
      case 'podcasts': return <PodcastRecommendations width={L.song} />;
      case 'onlineAlbums': return <OnlineAlbums width={L.song} />;
      case 'hiddenGems': return <SongSection title={t('smart_hidden_gems')} songs={gems} width={L.song} />;
      case 'revisitAlbums': return revisit.length ? (
        <section><SectionTitle title={t('smart_revisit')} />
          <Rail>{revisit.map((a) => <CoverTile key={a.id} width={L.song} title={a.name} subtitle={a.artist} artwork={<Artwork song={a.cover} size={L.song} radius={13} shadow />} onClick={() => ui.push({ name: 'album', id: a.id })} onPlay={() => usePlayer.getState().playSongs(a.songs)} />)}</Rail>
        </section>
      ) : null;
      case 'listeningWeek': return empty ? null : <ListeningWeek />;
      case 'vibe': return empty ? null : <Vibes />;
      case 'surprise': return empty ? null : <Surprise />;
      case 'flow': return empty ? null : <Flow />;
      case 'timeMachine': return <TimeMachine width={L.mix} />;
      case 'upNext': return <UpNext />;
      case 'playlists': return <Shortcut title={t('libraryview_playlists')} icon="music.note.list" onClick={() => ui.push({ name: 'playlists' })} />;
      case 'favoriteAlbums': return <Shortcut title={t('library_favorite_albums')} icon="heart.fill" onClick={() => ui.push({ name: 'favoriteAlbums' })} />;
      default: return null;
    }
  };

  // Wide windows place related sections next to each other.
  const pairable: HomeSection[] = ['listeningWeek', 'vibe', 'surprise', 'flow', 'upNext', 'playlists', 'favoriteAlbums'];
  const blocks = (list: HomeSection[]) => {
    const out: React.ReactNode[] = [];
    for (let i = 0; i < list.length; i++) {
      const a = list[i], b = list[i + 1];
      if (wide && b && ((a === 'nowPlaying' && b === 'quickAccess') || (a === 'quickAccess' && b === 'nowPlaying'))) {
        out.push(<div className="home-duo page-pad">{render('nowPlaying') ?? <div />}<QuickAccess grid /></div>);
        i++;
        continue;
      }
      if (wide && b && pairable.includes(a) && pairable.includes(b)) {
        const na = render(a), nb = render(b);
        if (na && nb) { out.push(<div className="home-pair">{na}{nb}</div>); i++; continue; }
      }
      const node = render(a);
      if (node) out.push(node);
    }
    return out;
  };

  return (
    <div className="tab-page">
      <AmbientGlow />
      <Page compactTitle={t('homeview_title')}>
        <div className="home-header page-pad reveal">
          <HomeGreeting />
          <span className="grow" />
          <div className="row gap8">
            {intelligence && <GlassIconButton icon="sparkles" label={t('ai_title')} onClick={() => ui.openSheet({ kind: 'intelligence' })} />}
            <OnlineHomeButton />
            <GlassIconButton icon="magnifyingglass" label={t('tab_search')} onClick={() => ui.openSheet({ kind: 'search' })} />
            <GlassIconButton icon="gearshape" label={t('tab_settings')} onClick={() => ui.openSheet({ kind: 'settings' })} />
          </div>
        </div>
        <div className="reveal" style={{ ['--i' as any]: 1 }}><HomeFilterBar value={filter} onChange={setFilter} /></div>
        {empty && (
          <div className="page-pad reveal" style={{ ['--i' as any]: 1 }}>
            <div className="smart-card col gap10" style={{ alignItems: 'flex-start', padding: 24 }}>
              <Icon name="music.note" size={30} className="accent" />
              <h3 className="title2">{t('homeview_empty_title')}</h3>
              <p className="secondary" style={{ margin: 0 }}>{t('homeview_empty_description')}</p>
              <div className="row gap8" style={{ marginTop: 6 }}>
                <button className="btn btn-accent" onClick={() => ui.openSheet({ kind: 'libraryAdd' })}><Icon name="plus" size={17} />{t('library_add_title')}</button>
                <button className="btn" onClick={() => ui.setTab('fetch')}><Icon name="arrow.down.circle" size={17} />{t('contentview_fetch')}</button>
              </div>
            </div>
          </div>
        )}
        <div key={filter} className="col" style={{ gap: 30, marginTop: 6 }}>
          {blocks(visible).map((node, i) => <div key={i} className="reveal" style={{ ['--i' as any]: Math.min(i + 1, 8) }}>{node}</div>)}
        </div>
      </Page>
    </div>
  );
}

export { Mosaic, PlaylistArtwork };
