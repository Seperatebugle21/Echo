import { useRef, useState } from 'react';
import type { Song } from '../../shared/types';
import { Glass } from './glass/Glass';
import { Icon } from './Icon';
import { Artwork } from './Artwork';
import { EqualizerBars } from './Visualizer';
import { openMenu } from './controls';
import { usePlayer, usePlaybackTime } from '../store/player';
import { useLibrary } from '../store/library';
import { useUI } from '../store/ui';
import { t } from '../i18n';
import { showSongMenu } from './SongMenu';
import { dragVelocity, playerMotion } from '../views/nowplaying/motion';

// Echo's mini player: a Liquid Glass capsule above the tab bar. Swipe the song
// sideways to skip, drag it up (or click) to open Now Playing, and minimize it to
// a small circle with live equalizer bars.

function SongPage({ song }: { song: Song }) {
  const live = useLibrary((l) => l.byId.get(song.id)) ?? song;
  return (
    <div className="mini-song">
      <Artwork song={live} url={(live as any).remoteArtwork} size={32} radius={6} className="mini-cover" />
      <div className="col grow" style={{ gap: 1 }}>
        <span className="truncate" style={{ fontSize: 14, fontWeight: 500 }}>{live.title}</span>
        <span className="truncate secondary" style={{ fontSize: 11.5, fontWeight: 500 }}>{live.artist}</span>
      </div>
    </div>
  );
}

export function MiniPlayer() {
  const queue = usePlayer((s) => s.queue);
  const index = usePlayer((s) => s.index);
  const playing = usePlayer((s) => s.playing);
  const preparing = usePlayer((s) => s.preparing);
  const minimized = useUI((s) => s.miniMinimized);
  const open = useUI((s) => s.openNowPlaying);
  const nowPlaying = useUI((s) => s.nowPlaying);
  const current = queue[index];
  const [dx, setDx] = useState(0);
  const [settling, setSettling] = useState(false);
  const start = useRef<{ x: number; y: number; axis?: 'x' | 'y'; t: number; opening?: boolean; samples: { y: number; t: number }[] } | null>(null);
  const width = useRef(300);
  if (!current) return null;
  const previous = index > 0 ? queue[index - 1] : null;
  const next = index + 1 < queue.length ? queue[index + 1] : null;

  if (minimized) {
    return (
      <div className="mini-wrap minimized">
        <Glass as="button" radius="capsule" interactive className="mini-min" aria-label="Open miniplayer" onClick={() => useUI.setState({ miniMinimized: false })}>
          <EqualizerBars size={24} color="var(--accent)" />
        </Glass>
      </div>
    );
  }

  const finish = (direction: number) => {
    setSettling(true);
    setDx(direction * -width.current);
    window.setTimeout(() => {
      if (direction === 1) usePlayer.getState().next();
      else if (direction === -1) usePlayer.getState().previous();
      setSettling(false);
      setDx(0);
    }, 260);
  };

  return (
    <div className={`mini-wrap ${nowPlaying ? 'hidden-by-player' : ''}`}>
      <Glass radius="capsule" interactive className="mini" data-mini-player
        onContextMenu={(e) => showSongMenu(e, current, { minimize: true })}
        onPointerDown={(e) => {
          if (e.button !== 0 || (e.target as HTMLElement).closest('button')) return;
          start.current = { x: e.clientX, y: e.clientY, t: performance.now(), samples: [{ y: e.clientY, t: e.timeStamp }] };
          width.current = (e.currentTarget as HTMLElement).querySelector('.mini-track')?.clientWidth ?? 300;
          (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
        }}
        onPointerMove={(e) => {
          const s = start.current;
          if (!s) return;
          const mx = e.clientX - s.x, my = e.clientY - s.y;
          if (!s.axis && Math.hypot(mx, my) > 8) s.axis = Math.abs(mx) > Math.abs(my) ? 'x' : 'y';
          if (s.axis === 'x') {
            const has = mx < 0 ? next : previous;
            setDx(has ? mx : (24 * mx) / (Math.abs(mx) + 80));
          }
          if (s.axis === 'y') {
            // Now Playing follows the finger up, as on iOS.
            if (!s.opening) {
              if (my >= 0) return;
              if (playerMotion.current?.beginOpen()) s.opening = true;
              else { start.current = null; open(); return; }
            }
            s.samples.push({ y: e.clientY, t: e.timeStamp });
            if (s.samples.length > 8) s.samples.shift();
            playerMotion.current?.move(my);
          }
        }}
        onPointerUp={(e) => {
          const s = start.current;
          start.current = null;
          if (!s) return;
          if (!s.axis) { open(); return; }
          if (s.opening) { s.samples.push({ y: e.clientY, t: e.timeStamp }); playerMotion.current?.end(dragVelocity(s.samples)); return; }
          if (s.axis === 'x') {
            const mx = e.clientX - s.x;
            const v = mx / Math.max(1, performance.now() - s.t);
            const dir = Math.abs(v) > 0.6 || Math.abs(mx) > 90 ? (mx < 0 ? 1 : -1) : 0;
            if ((dir === 1 && next) || (dir === -1 && previous)) finish(dir);
            else setDx(0);
          }
        }}
        onPointerCancel={() => {
          const s = start.current;
          start.current = null;
          if (s?.opening) playerMotion.current?.end(1000);
          else setDx(0);
        }}>
        <MiniProgress />
        <div className="mini-track">
          <div className="mini-carousel" style={{ transform: `translateX(${dx}px)`, transition: start.current ? 'none' : settling ? 'transform 0.26s var(--smooth)' : 'transform 0.4s var(--spring)' }}>
            {previous && <div className="mini-page" style={{ transform: 'translateX(-100%)' }}><SongPage song={previous} /></div>}
            <div className="mini-page"><SongPage song={current} /></div>
            {next && <div className="mini-page" style={{ transform: 'translateX(100%)' }}><SongPage song={next} /></div>}
          </div>
        </div>
        <button className="mini-btn" aria-label={t('audio_output_mode')} onClick={() => useUI.getState().openSheet({ kind: 'output' })}><Icon name="airplay.audio" size={19} /></button>
        <button className="mini-btn play" aria-label={playing ? t('pause_action') : t('play_action')} onClick={() => usePlayer.getState().toggle()}>
          {preparing && !playing ? <span className="spinner" style={{ width: 18, height: 18 }} /> : <Icon name={playing ? 'pause.fill' : 'play.fill'} size={20} />}
        </button>
        <button className="mini-btn" aria-label={t('next_track_action')} onClick={() => usePlayer.getState().next()}><Icon name="forward.fill" size={20} /></button>
      </Glass>
    </div>
  );
}

/** A hairline of progress along the bottom of the capsule. */
function MiniProgress() {
  const time = usePlaybackTime((s) => s.time);
  const duration = usePlaybackTime((s) => s.duration);
  return <span className="mini-progress" style={{ transform: `scaleX(${duration ? Math.min(1, time / duration) : 0})` }} />;
}

export function minimizeMiniPlayer() { useUI.setState({ miniMinimized: true }); }
export { openMenu };
