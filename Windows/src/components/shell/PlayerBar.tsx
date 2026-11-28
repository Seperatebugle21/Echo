import { useRef, useState } from 'react';
import { t, useLanguage } from '../../i18n';
import { usePlayer, usePlaybackTime } from '../../store/player';
import { fold, songArtists, useLibrary } from '../../store/library';
import { useSettings } from '../../store/settings';
import { useUI } from '../../store/ui';
import { Icon } from '../Icon';
import { Artwork } from '../Artwork';
import { Slider, openMenu } from '../controls';
import { showSongMenu } from '../SongMenu';
import { time } from '../../lib/format';

// The player at the bottom of the window: song, transport with progress, and
// lyrics, queue, sleep timer, output, volume and the full-screen player.

function Progress({ podcast }: { podcast: boolean }) {
  const now = usePlaybackTime((s) => s.time);
  const duration = usePlaybackTime((s) => s.duration);
  const [scrub, setScrub] = useState<number | null>(null);
  const ref = useRef<HTMLDivElement>(null);
  const position = scrub ?? now;
  const at = (x: number) => { const b = ref.current!.getBoundingClientRect(); return Math.min(1, Math.max(0, (x - b.left) / b.width)) * duration; };
  return (
    <div className="pb-progress">
      <span className="mono-digits">{time(position)}</span>
      <div ref={ref} className={`pb-bar ${scrub != null ? 'active' : ''}`} role="slider" tabIndex={0} aria-label={t('now_playing_position')} aria-valuenow={Math.round(position)} aria-valuemax={Math.round(duration)}
        onPointerDown={(e) => { (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId); setScrub(at(e.clientX)); }}
        onPointerMove={(e) => { if (scrub != null) setScrub(at(e.clientX)); }}
        onPointerUp={(e) => { if (scrub != null) { usePlayer.getState().seek(at(e.clientX)); setScrub(null); } }}
        onPointerCancel={() => setScrub(null)}
        onKeyDown={(e) => { if (e.key === 'ArrowRight') usePlayer.getState().seek(now + (podcast ? 30 : 5)); if (e.key === 'ArrowLeft') usePlayer.getState().seek(Math.max(0, now - (podcast ? 15 : 5))); }}>
        <div className="pb-bar-track"><div className="pb-bar-fill" style={{ width: `${duration ? Math.min(100, (position / duration) * 100) : 0}%` }} /></div>
      </div>
      <span className="mono-digits">{time(duration)}</span>
    </div>
  );
}

export function PlayerBar() {
  useLanguage();
  const queue = usePlayer((s) => s.queue);
  const index = usePlayer((s) => s.index);
  const playing = usePlayer((s) => s.playing);
  const preparing = usePlayer((s) => s.preparing);
  const shuffle = usePlayer((s) => s.shuffle);
  const repeat = usePlayer((s) => s.repeat);
  const rate = usePlayer((s) => s.rate);
  const sleep = usePlayer((s) => !!s.sleepAt || s.sleepEndOfSong);
  const errorKey = usePlayer((s) => s.errorKey);
  const panel = useUI((s) => s.panel);
  const rightPanel = useUI((s) => s.rightPanel);
  const volume = useSettings((s) => s.volume);
  const favorites = useLibrary((l) => l.favorites);
  const empty = useLibrary((l) => l.songs.length === 0);
  const base = queue[index];
  const song = useLibrary((l) => (base ? l.byId.get(base.id) : undefined)) ?? base;
  const p = usePlayer.getState();
  const ui = useUI.getState();
  if (!song) {
    return (
      <footer className="playerbar empty-bar">
        {empty && <span className="secondary subhead row gap8"><Icon name="music.note" size={16} />{t('homeview_empty_description')}</span>}
      </footer>
    );
  }
  const podcast = !!song.podcastEpisodeID;
  const favorite = favorites.includes(song.id);
  const togglePanel = (target: 'lyrics' | 'queue') => {
    if (window.innerWidth < 1100) { ui.setPanel(target); ui.openNowPlaying(target); return; }
    if (!rightPanel) useUI.setState({ rightPanel: true });
    ui.setPanel(panel === target && rightPanel ? null : target);
  };
  const openArtist = () => {
    if (podcast) return;
    const names = songArtists(song);
    if (names.length > 1) openMenu({ clientX: 120, clientY: window.innerHeight - 120 - names.length * 34 }, names.map((n) => ({ label: n, icon: 'person.fill', action: () => ui.push({ name: 'artist', id: fold(n) }) })));
    else ui.push({ name: 'artist', id: fold(names[0] ?? song.artist) });
  };
  return (
    <footer className="playerbar">
      <div className="pb-song" data-mini-player onContextMenu={(e) => showSongMenu(e, song)}>
        <button className="pb-cover" aria-label={t('home_open_player_hint')} title={t('home_open_player_hint')} onClick={() => ui.openNowPlaying()}>
          <Artwork song={song} url={(song as any).remoteArtwork} size={56} radius={8} className="mini-cover" />
          <span className="pb-cover-expand"><Icon name="chevron.up" size={18} weight={2.6} /></span>
        </button>
        <div className="col" style={{ minWidth: 0, gap: 2 }}>
          <button className="pb-title truncate" onClick={() => ui.openNowPlaying()}>{song.title}</button>
          <button className="pb-artist truncate" onClick={openArtist}>{song.artist}</button>
        </div>
        {!podcast && <button className={`icon-btn ${favorite ? 'on' : ''}`} aria-label={t('action_favorite')} title={t('action_favorite')} onClick={() => useLibrary.getState().toggleFavorite(song.id)}><Icon name={favorite ? 'heart.fill' : 'heart'} size={17} /></button>}
      </div>

      <div className="pb-center">
        <div className="pb-controls">
          {podcast
            ? <button className="icon-btn" title={t('podcasts_speed')} onClick={(e) => openMenu(e, [0.75, 1, 1.25, 1.5, 1.75, 2].map((r) => ({ label: t('podcasts_speed_value', String(r)), checked: rate === r, action: () => p.setRate(r) })))}><span style={{ fontWeight: 700, fontSize: 12 }}>{rate}×</span></button>
            : <button className={`icon-btn ${shuffle ? 'on' : ''}`} aria-label={t('shuffle_action')} title={`${t('shuffle_action')} (Ctrl+S)`} aria-pressed={shuffle} onClick={() => p.toggleShuffle()}><Icon name="shuffle" size={17} /></button>}
          {podcast
            ? <button className="icon-btn" aria-label={t('podcasts_skip_back')} title={t('podcasts_skip_back')} onClick={() => p.seek(Math.max(0, usePlaybackTime.getState().time - 15))}><Icon name="gobackward.15" size={19} /></button>
            : <button className="icon-btn big" aria-label={t('previous_track_action')} title={`${t('previous_track_action')} (Ctrl+←)`} onClick={() => p.previous()}><Icon name="backward.end.fill" size={19} /></button>}
          <button className="pb-play" aria-label={playing ? t('pause_action') : t('play_action')} title={`${playing ? t('pause_action') : t('play_action')} (Space)`} onClick={() => p.toggle()}>
            {preparing && !playing ? <span className="spinner" style={{ width: 16, height: 16, borderTopColor: '#000' }} /> : <Icon name={playing ? 'pause.fill' : 'play.fill'} size={18} />}
          </button>
          {podcast
            ? <button className="icon-btn" aria-label={t('podcasts_skip_forward')} title={t('podcasts_skip_forward')} onClick={() => p.seek(usePlaybackTime.getState().time + 30)}><Icon name="goforward.30" size={19} /></button>
            : <button className="icon-btn big" aria-label={t('next_track_action')} title={`${t('next_track_action')} (Ctrl+→)`} onClick={() => p.next()}><Icon name="forward.end.fill" size={19} /></button>}
          {!podcast && <button className={`icon-btn ${repeat !== 'off' ? 'on' : ''}`} aria-label={t('repeat_action')} title={`${t('repeat_action')} (Ctrl+R)`} onClick={() => p.toggleRepeat()}><Icon name={repeat === 'one' ? 'repeat.1' : 'repeat'} size={17} /></button>}
          {podcast && <button className="icon-btn" aria-label={t('podcasts_transcript')} title={t('podcasts_transcript')} onClick={() => ui.openSheet({ kind: 'transcript', episodeId: song.podcastEpisodeID! })}><Icon name="text.bubble" size={17} /></button>}
        </div>
        {errorKey
          ? <div className="pb-error"><span>{t(errorKey)}</span><button className="link-btn" onClick={() => p.retry()}>{t('audio_retry')}</button></div>
          : <Progress podcast={podcast} />}
      </div>

      <div className="pb-right">
        {!podcast && <button className={`icon-btn ${panel === 'lyrics' && rightPanel ? 'on' : ''}`} aria-label={t('lyrics_action')} title={`${t('lyrics_action')} (Ctrl+L)`} onClick={() => togglePanel('lyrics')}><Icon name="quote.bubble" size={17} /></button>}
        <button className={`icon-btn ${panel === 'queue' && rightPanel ? 'on' : ''}`} aria-label={t('queue_action')} title={t('queue_action')} onClick={() => togglePanel('queue')}><Icon name="list.bullet" size={17} /></button>
        {!podcast && <button className="icon-btn" aria-label={t('action_add_to_playlist')} title={t('action_add_to_playlist')} onClick={() => ui.openSheet({ kind: 'playlistPicker', songs: [song] })}><Icon name="music.note.list" size={17} /></button>}
        <button className={`icon-btn ${sleep ? 'on' : ''}`} aria-label={t('sleep_title')} title={t('sleep_title')} onClick={() => ui.openSheet({ kind: 'sleepTimer' })}><Icon name="moon" size={17} /></button>
        <button className="icon-btn" aria-label={t('win_output_device')} title={t('win_output_device')} onClick={() => ui.openSheet({ kind: 'output' })}><Icon name="airplay.audio" size={17} /></button>
        <div className="pb-volume">
          <button className="icon-btn" aria-label="Volume" onClick={() => useSettings.getState().set({ volume: volume > 0 ? 0 : 0.8 })}><Icon name={volume === 0 ? 'speaker.slash.fill' : volume < 0.5 ? 'speaker.fill' : 'speaker.wave.2.fill'} size={17} /></button>
          <Slider value={volume} onChange={(v) => useSettings.getState().set({ volume: v })} label="Volume" style={{ width: 96 }} />
        </div>
        <button className="icon-btn" aria-label={t('home_open_player_hint')} title={t('home_open_player_hint')} onClick={() => ui.openNowPlaying()}><Icon name="arrow.up.left.and.arrow.down.right" size={16} /></button>
      </div>
    </footer>
  );
}
