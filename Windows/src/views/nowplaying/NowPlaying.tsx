import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { Song } from '../../../shared/types';
import { usePlayer, usePlaybackTime } from '../../store/player';
import { fold, songArtists, useLibrary } from '../../store/library';
import { useSettings } from '../../store/settings';
import { useUI } from '../../store/ui';
import { api, artURL, isAndroid } from '../../lib/bridge';
import { time } from '../../lib/format';
import { t, useLanguage } from '../../i18n';
import { Icon } from '../../components/Icon';
import { Artwork } from '../../components/Artwork';
import { Slider, openMenu } from '../../components/controls';
import { songMenuItems } from '../../components/SongMenu';
import { LyricsPanel, ensureLyrics } from './LyricsPanel';
import { QueuePanel } from './QueuePanel';
import { PlayerMotion, dragVelocity, playerMotion } from './motion';

const hiddenStyle = { visibility: 'hidden' } as const;

// Now Playing. Opens out of the mini player: the surface grows to fill the window
// while the cover flies from the capsule to its place, like on iOS (see motion.ts).
// It stays mounted while there is a song, so opening only has to move layers.

function coverSrc(song: Song | null, large = true): string | undefined {
  if (!song) return undefined;
  return song.artwork ? artURL(song.id, song.artwork, large ? 'large' : 'small') : (song as any).remoteArtwork;
}

/** Three slowly turning, drifting layers of the blurred cover. */
export function LivingBackdrop({ src, animated = true }: { src?: string; animated?: boolean }) {
  const [layers, setLayers] = useState<{ src?: string; key: number }[]>([{ src, key: 0 }]);
  useEffect(() => {
    setLayers((l) => (l[l.length - 1]?.src === src ? l : [...l.slice(-1), { src, key: Date.now() }]));
  }, [src]);
  return (
    <div className={`backdrop ${animated ? 'animated' : ''}`} aria-hidden>
      {layers.map((layer, i) => (
        <div key={layer.key} className="backdrop-set" style={{ animation: i === layers.length - 1 && layers.length > 1 ? 'fade-in 1.1s ease both' : undefined }}>
          {layer.src ? (isAndroid ? <SoftLayers src={layer.src} /> : (
            <>
              <img src={layer.src} className="drift d1" alt="" />
              <img src={layer.src} className="drift d2" alt="" />
              <img src={layer.src} className="drift d3" alt="" />
            </>
          )) : <div className="backdrop-empty" />}
        </div>
      ))}
      <div className="backdrop-dim" />
    </div>
  );
}

// MARK: Android: the blur drawn once
//
// A phone redrawing three screen-sized covers blurred by 60–80 px on every frame of
// their drift is what made Now Playing heavy. On Android each layer is blurred once into a
// small image at the same strength (relative to its size), which then only turns and drifts.

const softLooks = [
  { size: 1.4, filter: (r: number) => `blur(${70 * r}px) saturate(1.5)` },
  { size: 1.1, filter: (r: number) => `blur(${80 * r}px) saturate(1.7)` },
  { size: 0.9, filter: (r: number) => `blur(${60 * r}px) saturate(1.3) brightness(0.9)` },
];
const softCache = new Map<string, Promise<string[] | null>>();

function softLayers(src: string): Promise<string[] | null> {
  const hit = softCache.get(src);
  if (hit) return hit;
  const made = (async () => {
    const img = new Image();
    img.src = src;
    await img.decode();
    const side = Math.min(img.naturalWidth, img.naturalHeight);
    if (!side) return null;
    const vmax = Math.max(window.innerWidth, window.innerHeight);
    const urls: string[] = [];
    for (const look of softLooks) {
      const pixels = 192;
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = pixels;
      const ctx = canvas.getContext('2d');
      if (!ctx) return null;
      ctx.filter = look.filter(pixels / (look.size * vmax));
      ctx.drawImage(img, (img.naturalWidth - side) / 2, (img.naturalHeight - side) / 2, side, side, 0, 0, pixels, pixels);
      const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve));
      if (!blob) return null;
      urls.push(URL.createObjectURL(blob));
    }
    return urls;
  })().catch(() => null);
  softCache.set(src, made);
  // Keeps the last few covers; older images are let go.
  if (softCache.size > 6) {
    const [oldest, urls] = softCache.entries().next().value!;
    softCache.delete(oldest);
    void urls.then((list) => list?.forEach((u) => URL.revokeObjectURL(u)));
  }
  return made;
}

function SoftLayers({ src }: { src: string }) {
  const [result, setResult] = useState<{ src: string; urls: string[] | null } | null>(null);
  useEffect(() => {
    let alive = true;
    void softLayers(src).then((urls) => { if (alive) setResult({ src, urls }); });
    return () => { alive = false; };
  }, [src]);
  if (result?.src !== src) return null;
  // A cover that cannot be drawn into a canvas (another site's image) keeps the live blur.
  if (!result.urls) return <><img src={src} className="drift d1" alt="" /><img src={src} className="drift d2" alt="" /><img src={src} className="drift d3" alt="" /></>;
  return (
    <div className="backdrop-set" style={{ animation: 'fade-in 0.5s ease both' }}>
      <img src={result.urls[0]} className="drift d1 soft" alt="" />
      <img src={result.urls[1]} className="drift d2 soft" alt="" />
      <img src={result.urls[2]} className="drift d3 soft" alt="" />
    </div>
  );
}

function Progress({ podcast }: { podcast: boolean }) {
  const t0 = usePlaybackTime((s) => s.time);
  const duration = usePlaybackTime((s) => s.duration);
  const [scrub, setScrub] = useState<number | null>(null);
  const ref = useRef<HTMLDivElement>(null);
  const position = scrub ?? t0;
  const fraction = duration ? Math.min(1, Math.max(0, position / duration)) : 0;
  const at = (x: number) => { const b = ref.current!.getBoundingClientRect(); return Math.min(1, Math.max(0, (x - b.left) / b.width)) * duration; };
  return (
    <div className="np-progress">
      <div ref={ref} className={`np-bar ${scrub != null ? 'active' : ''}`} role="slider" aria-label={t('now_playing_position')} aria-valuenow={Math.round(position)} aria-valuemax={Math.round(duration)} tabIndex={0}
        onPointerDown={(e) => { (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId); setScrub(at(e.clientX)); }}
        onPointerMove={(e) => { if (scrub != null) setScrub(at(e.clientX)); }}
        onPointerUp={(e) => { if (scrub != null) { usePlayer.getState().seek(at(e.clientX)); setScrub(null); } }}
        onPointerCancel={() => setScrub(null)}
        onKeyDown={(e) => { if (e.key === 'ArrowRight') usePlayer.getState().seek(t0 + (podcast ? 30 : 10)); if (e.key === 'ArrowLeft') usePlayer.getState().seek(Math.max(0, t0 - (podcast ? 15 : 10))); }}>
        <div className="np-bar-track"><div className="np-bar-fill" style={{ width: `${fraction * 100}%` }} /></div>
      </div>
      <div className={`np-times ${scrub != null ? 'active' : ''}`}>
        <span>{time(position)}</span>
        <span>-{time(Math.max(0, duration - position))}</span>
      </div>
    </div>
  );
}

function Marquee({ text, className }: { text: string; className?: string }) {
  const ref = useRef<HTMLDivElement>(null);
  const [overflow, setOverflow] = useState(0);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const inner = el.firstElementChild as HTMLElement;
    setOverflow(Math.max(0, inner.scrollWidth - el.clientWidth));
  }, [text]);
  return (
    <div ref={ref} className={`marquee ${className ?? ''}`} style={overflow ? { maskImage: 'linear-gradient(90deg, transparent, #000 12px, #000 calc(100% - 18px), transparent)' } : undefined}>
      <span className={overflow ? 'marquee-run' : ''} style={overflow ? { ['--distance' as any]: `-${overflow + 30}px`, ['--duration' as any]: `${4 + overflow / 30}s` } : undefined}>{text}</span>
    </div>
  );
}

function VolumeSlider() {
  const volume = useSettings((s) => s.volume);
  return (
    <div className="np-volume">
      <button aria-label="Mute" onClick={() => useSettings.getState().set({ volume: volume > 0 ? 0 : 0.8 })}><Icon name={volume === 0 ? 'speaker.slash.fill' : 'speaker.fill'} size={16} /></button>
      <Slider value={volume} onChange={(v) => useSettings.getState().set({ volume: v })} label="Volume" style={{ flex: 1 }} fillColor="rgba(255,255,255,0.9)" />
      <Icon name="speaker.wave.2.fill" size={16} />
    </div>
  );
}

export function NowPlaying() {
  useLanguage();
  const visible = useUI((s) => s.nowPlaying);
  const panel = useUI((s) => s.panel);
  const queue = usePlayer((s) => s.queue);
  const index = usePlayer((s) => s.index);
  const playing = usePlayer((s) => s.playing);
  const preparing = usePlayer((s) => s.preparing);
  const shuffle = usePlayer((s) => s.shuffle);
  const repeat = usePlayer((s) => s.repeat);
  const errorKey = usePlayer((s) => s.errorKey);
  const direction = usePlayer((s) => s.direction);
  const rate = usePlayer((s) => s.rate);
  const sleepAt = usePlayer((s) => s.sleepAt);
  const sleepEnd = usePlayer((s) => s.sleepEndOfSong);
  const fullCover = useSettings((s) => s.fullCover);
  const reduceMotion = useSettings((s) => s.reduceMotion);
  const favorites = useLibrary((l) => l.favorites);
  const base = queue[index] ?? null;
  const song = useLibrary((l) => (base ? l.byId.get(base.id) : undefined)) ?? base;
  const [shown, setShown] = useState(false);
  const [wide, setWide] = useState(window.innerWidth >= 980);
  const idle = false;
  const rootRef = useRef<HTMLDivElement>(null);
  const innerRef = useRef<HTMLDivElement>(null);
  const bgRef = useRef<HTMLDivElement>(null);
  const contentRef = useRef<HTMLDivElement>(null);
  const flyer = useRef<HTMLImageElement>(null);
  const [swipe, setSwipe] = useState(0);
  const drag = useRef<{ x: number; y: number; axis?: 'x' | 'y'; cover: boolean; samples: { y: number; t: number }[] } | null>(null);
  const dragged = useRef(false);
  const podcast = !!song?.podcastEpisodeID;
  const src = coverSrc(song);
  const sideBySide = wide && !!panel;
  const compactHeader = !!panel && !sideBySide;
  const live = useRef({ reduceMotion, fly: false, coverScale: 1 });
  live.current = { reduceMotion, fly: !!src && !compactHeader && !fullCover, coverScale: playing || preparing ? 1 : 0.86 };
  const shownRef = useRef(false);
  const motion = useMemo(() => new PlayerMotion(
    () => ({ root: rootRef.current, inner: innerRef.current, bg: bgRef.current, content: contentRef.current, flyer: flyer.current }),
    () => live.current,
    (on) => { if (shownRef.current !== on) { shownRef.current = on; setShown(on); } },
  ), []);
  useEffect(() => { playerMotion.current = motion; return () => { if (playerMotion.current === motion) playerMotion.current = null; }; }, [motion]);

  useEffect(() => { const r = () => setWide(window.innerWidth >= 980); window.addEventListener('resize', r); return () => window.removeEventListener('resize', r); }, []);

  // Open and close with the expansion from the mini player.
  useLayoutEffect(() => {
    if (!song) return;
    if (visible && motion.target !== 1) motion.animateTo(1);
    else if (!visible && motion.target !== 0) motion.animateTo(0);
  }, [visible, !!song]);
  useEffect(() => { if (!song) { motion.reset(); shownRef.current = false; setShown(false); } }, [!!song]);

  // On Windows the controls stay visible while the lyrics are open (no idle hiding).
  useEffect(() => { if (song && panel === 'lyrics') void ensureLyrics(song); }, [song?.id, panel]);
  useEffect(() => { if (!song && visible) useUI.getState().closeNowPlaying(); }, [song, visible]);
  // The Windows caption buttons stay white over the dark player in every theme.
  useEffect(() => { void api.app.titleBar(visible || document.documentElement.dataset.scheme === 'dark' ? '#ffffff' : '#000000'); }, [visible]);

  if (!song) return null;


  const close = () => useUI.getState().closeNowPlaying();
  const p = usePlayer.getState();
  const favorite = favorites.includes(song.id);
  const scale = playing || preparing ? 1 : 0.86;
  const next = queue[index + 1], prev = queue[index - 1];
  const togglePanel = (target: 'lyrics' | 'queue') => useUI.getState().setPanel(panel === target ? null : target);
  const openArtist = () => {
    const names = songArtists(song);
    if (podcast) return;
    if (names.length > 1) openMenu({ clientX: window.innerWidth / 2 - 100, clientY: window.innerHeight * 0.55 }, names.map((n) => ({ label: n, icon: 'person.fill', action: () => { close(); useUI.getState().push({ name: 'artist', id: fold(n) }); } })), <span className="caption secondary">{t('nowplaying_choose_artist')}</span>);
    else { close(); useUI.getState().push({ name: 'artist', id: fold(names[0] ?? song.artist) }); }
  };

  // Drag down to close (following the finger), sideways over the cover to skip.
  const onPointerDown = (e: React.PointerEvent) => {
    dragged.current = false;
    if (e.button !== 0 || !visible) return;
    const target = e.target as HTMLElement;
    if (target.closest('button:not(.np-handle), input, textarea, [role="slider"], .np-panel, .np-side, .np-error')) return;
    drag.current = { x: e.clientX, y: e.clientY, cover: !!target.closest('.np-cover-area'), samples: [{ y: e.clientY, t: e.timeStamp }] };
  };
  const onPointerMove = (e: React.PointerEvent) => {
    const s = drag.current;
    if (!s) return;
    const dx = e.clientX - s.x, dy = e.clientY - s.y;
    if (!s.axis) {
      if (Math.hypot(dx, dy) < 8) return;
      s.axis = Math.abs(dx) > Math.abs(dy) ? 'x' : 'y';
      if ((s.axis === 'y' && dy < 0) || (s.axis === 'x' && !s.cover) || (s.axis === 'y' && !motion.beginClose())) { drag.current = null; return; }
      dragged.current = true;
      (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    }
    if (s.axis === 'x') setSwipe((dx < 0 ? !!next : !!prev) ? dx : (24 * dx) / (Math.abs(dx) + 80));
    else {
      s.samples.push({ y: e.clientY, t: e.timeStamp });
      if (s.samples.length > 8) s.samples.shift();
      motion.move(dy);
    }
  };
  const onPointerUp = (e: React.PointerEvent, cancelled = false) => {
    const s = drag.current;
    drag.current = null;
    if (!s?.axis) return;
    if (s.axis === 'y') { s.samples.push({ y: e.clientY, t: e.timeStamp }); motion.end(cancelled ? -1000 : dragVelocity(s.samples)); return; }
    const dx = e.clientX - s.x;
    setSwipe(0);
    if (cancelled) return;
    if (dx < -100 && next) p.next();
    else if (dx > 100 && prev) p.previous();
  };
  const canFly = !!src && !compactHeader && !fullCover;

  return (
    <>
    <div className={`np ${shown ? '' : 'asleep'} ${idle ? 'idle' : ''} ${sideBySide ? 'side' : ''} ${fullCover ? 'full-cover' : ''}`}
      style={hiddenStyle} ref={rootRef} aria-hidden={!visible}
      onKeyDown={(e) => { if (e.key === 'Escape') close(); }}>
      <div className="np-inner" ref={innerRef}>
      <div className="np-bg" ref={bgRef}>
        <LivingBackdrop src={coverSrc(song, false)} animated={!reduceMotion} />
        {fullCover && src && !compactHeader && <div className="np-full-cover" style={{ backgroundImage: `url("${src}")` }} />}
      </div>
      <div className="np-content" ref={contentRef} onPointerDown={onPointerDown} onPointerMove={onPointerMove} onPointerUp={(e) => onPointerUp(e)} onPointerCancel={(e) => onPointerUp(e, true)}>
        <button className="np-handle" aria-label={t('action_close')} onClick={() => { if (!dragged.current) close(); }}><span /></button>
        <div className="np-columns">
          <div className="np-main">
            {compactHeader ? (
              <div className="np-compact">
                <Artwork song={song} url={(song as any).remoteArtwork} size={64} radius={10} large />
                <div className="col grow" style={{ minWidth: 0 }}>
                  <Marquee text={song.title} className="np-title" />
                  <button className="np-artist truncate" onClick={openArtist}>{song.artist}</button>
                </div>
                {!podcast && <button className="np-icon" aria-label={t('action_favorite')} onClick={() => useLibrary.getState().toggleFavorite(song.id)}><Icon name={favorite ? 'star.fill' : 'star'} size={22} /></button>}
                <button className="np-icon" aria-label={t('home_song_options')} onClick={(e) => openMenu(e, songMenuItems(song))}><Icon name="ellipsis" size={22} /></button>
              </div>
            ) : (
              <div className="np-cover-area">
                {!fullCover && (
                  <div key={song.id} className={`np-cover dir-${direction}`} style={{ transform: `translateX(${swipe}px) scale(${scale})`, transition: drag.current?.axis === 'x' ? 'none' : undefined }}>
                    <Artwork song={song} url={(song as any).remoteArtwork} size="100%" radius={22} large />
                  </div>
                )}
              </div>
            )}

            {!compactHeader && (
              <div className="np-info" key={'info' + song.id}>
                <div className="col grow" style={{ minWidth: 0 }}>
                  <Marquee text={song.title} className="np-title" />
                  <button className="np-artist truncate" onClick={openArtist}>{song.artist}</button>
                </div>
                {!podcast && <button className="np-icon" aria-label={t('action_favorite')} onClick={() => useLibrary.getState().toggleFavorite(song.id)}><Icon name={favorite ? 'star.fill' : 'star'} size={24} /></button>}
                <button className="np-icon" aria-label={t('home_song_options')} onClick={(e) => openMenu(e, songMenuItems(song))}><Icon name="ellipsis" size={24} /></button>
              </div>
            )}

            {compactHeader && <div className="np-panel">{panel === 'lyrics' ? <LyricsPanel song={song} /> : <QueuePanel />}</div>}

            {errorKey && (
              <div className="np-error">
                <span>{t(errorKey)}</span>
                <button className="btn btn-small" style={{ background: 'rgba(255,255,255,0.2)', color: '#fff' }} onClick={() => p.retry()}>{t('audio_retry')}</button>
              </div>
            )}

            <div className="np-controls-block">
              <Progress podcast={podcast} />
              <div className="np-controls">
                {podcast
                  ? <button className="np-toggle" onClick={() => openMenu({ clientX: window.innerWidth / 2 - 120, clientY: window.innerHeight - 260 }, [0.75, 1, 1.25, 1.5, 1.75, 2].map((r) => ({ label: t('podcasts_speed_value', String(r)), checked: rate === r, action: () => p.setRate(r) })), <span className="caption secondary">{t('podcasts_speed')}</span>)}><span style={{ fontWeight: 700, fontSize: 15 }}>{rate}×</span></button>
                  : <button className={`np-toggle ${shuffle ? 'on' : ''}`} aria-label={t('shuffle_action')} aria-pressed={shuffle} onClick={() => p.toggleShuffle()}><Icon name="shuffle" size={20} weight={2.4} /></button>}
                {podcast
                  ? <button className="np-skip" aria-label={t('podcasts_skip_back')} onClick={() => p.seek(Math.max(0, usePlaybackTime.getState().time - 15))}><Icon name="gobackward.15" size={30} weight={2.2} /><span className="np-skip-n">15</span></button>
                  : <button className="np-skip" aria-label={t('previous_track_action')} onClick={() => p.previous()}><Icon name="backward.fill" size={34} /></button>}
                <button className="np-play" aria-label={playing ? t('pause_action') : t('play_action')} onClick={() => p.toggle()}>
                  <Icon name={playing ? 'pause.fill' : 'play.fill'} size={50} />
                </button>
                {podcast
                  ? <button className="np-skip" aria-label={t('podcasts_skip_forward')} onClick={() => p.seek(usePlaybackTime.getState().time + 30)}><Icon name="goforward.30" size={30} weight={2.2} /><span className="np-skip-n">30</span></button>
                  : <button className="np-skip" aria-label={t('next_track_action')} onClick={() => p.next()}><Icon name="forward.fill" size={34} /></button>}
                {podcast
                  ? <button className={`np-toggle ${sleepAt || sleepEnd ? 'on' : ''}`} aria-label={t('sleep_title')} onClick={() => useUI.getState().openSheet({ kind: 'sleepTimer' })}><Icon name="moon" size={20} weight={2.4} /></button>
                  : <button className={`np-toggle ${repeat !== 'off' ? 'on' : ''}`} aria-label={t('repeat_action')} onClick={() => p.toggleRepeat()}><Icon name={repeat === 'one' ? 'repeat.1' : 'repeat'} size={20} weight={2.4} /></button>}
              </div>
              <VolumeSlider />
              <div className="np-actions">
                <button className="np-action" aria-label={t('audio_output_mode')} onClick={() => useUI.getState().openSheet({ kind: 'output' })}><Icon name="airplay.audio" size={20} /></button>
                <span className="grow" />
                {!podcast && <button className={`np-action ${sleepAt || sleepEnd ? 'active-soft' : ''}`} aria-label={t('sleep_title')} onClick={() => useUI.getState().openSheet({ kind: 'sleepTimer' })}><Icon name="moon" size={19} /></button>}
                {!podcast && <button className="np-action" aria-label={t('action_add_to_playlist')} onClick={() => useUI.getState().openSheet({ kind: 'playlistPicker', songs: [song] })}><Icon name="music.note.list" size={20} /></button>}
                {podcast && song.podcastEpisodeID && <button className="np-action" aria-label={t('podcasts_transcript')} onClick={() => useUI.getState().openSheet({ kind: 'transcript', episodeId: song.podcastEpisodeID! })}><Icon name="text.bubble" size={20} /></button>}
                {!podcast && <button className={`np-action ${panel === 'lyrics' ? 'active' : ''}`} aria-label={t('lyrics_action')} aria-pressed={panel === 'lyrics'} onClick={() => togglePanel('lyrics')}><Icon name="quote.bubble" size={20} fill={panel === 'lyrics'} /></button>}
                <button className={`np-action ${panel === 'queue' ? 'active' : ''}`} aria-label={t('queue_action')} aria-pressed={panel === 'queue'} onClick={() => togglePanel('queue')}><Icon name="list.bullet" size={20} /></button>
              </div>
            </div>
          </div>
          {sideBySide && (
            <div className="np-side" key={panel}>
              {panel === 'lyrics' ? <LyricsPanel song={song} /> : <QueuePanel />}
            </div>
          )}
        </div>
      </div>
      </div>
    </div>
    {canFly && <img ref={flyer} src={src} className="np-flyer" alt="" style={hiddenStyle} />}
    </>
  );
}
