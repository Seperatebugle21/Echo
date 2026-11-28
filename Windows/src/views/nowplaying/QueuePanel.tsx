import { useState } from 'react';
import { usePlayer } from '../../store/player';
import { useLibrary } from '../../store/library';
import { useSettings } from '../../store/settings';
import { Artwork } from '../../components/Artwork';
import { Icon } from '../../components/Icon';
import { Toggle } from '../../components/controls';
import { showSongMenu } from '../../components/SongMenu';
import { t } from '../../i18n';
import { time } from '../../lib/format';

export function QueuePanel() {
  const queue = usePlayer((s) => s.queue);
  const index = usePlayer((s) => s.index);
  const shuffle = usePlayer((s) => s.shuffle);
  const repeat = usePlayer((s) => s.repeat);
  const autoplayIds = usePlayer((s) => s.autoplayIds);
  const autoplay = useSettings((s) => s.autoplay);
  const byId = useLibrary((l) => l.byId);
  const [dragFrom, setDragFrom] = useState<number | null>(null);
  const [over, setOver] = useState<number | null>(null);
  const upNext = queue.slice(index + 1).map((song, i) => ({ song: byId.get(song.id) ?? song, at: index + 1 + i }));
  const manual = upNext.filter((x) => !autoplayIds.has(x.song.id));
  const recommended = upNext.filter((x) => autoplayIds.has(x.song.id));
  const p = usePlayer.getState();

  const row = ({ song, at }: { song: typeof queue[number]; at: number }) => (
    <div key={song.id + ':' + at} className={`queue-row ${over === at ? 'drag-over' : ''}`} draggable
      onDragStart={(e) => { setDragFrom(at); e.dataTransfer.effectAllowed = 'move'; }}
      onDragOver={(e) => { e.preventDefault(); setOver(at); }}
      onDragLeave={() => setOver((o) => (o === at ? null : o))}
      onDrop={(e) => { e.preventDefault(); if (dragFrom != null && dragFrom !== at) p.moveInQueue(dragFrom, at); setDragFrom(null); setOver(null); }}
      onDragEnd={() => { setDragFrom(null); setOver(null); }}
      onDoubleClick={() => p.jump(at)}
      onContextMenu={(e) => showSongMenu(e, song, { queueIndex: at })}>
      <button className="row gap10 grow" style={{ minWidth: 0, textAlign: 'left' }} onClick={() => p.jump(at)}>
        <Artwork song={song} url={(song as any).remoteArtwork} size={44} radius={7} />
        <span className="col grow" style={{ minWidth: 0 }}>
          <span className="truncate" style={{ fontWeight: 500 }}>{song.title}</span>
          <span className="truncate" style={{ fontSize: 13, opacity: 0.6 }}>{song.artist}</span>
        </span>
      </button>
      <span className="caption mono-digits" style={{ opacity: 0.5 }}>{time(song.duration)}</span>
      <button className="queue-remove" aria-label={t('action_remove')} onClick={() => p.removeFromQueue(at)}><Icon name="minus.circle.fill" size={20} /></button>
      <span className="queue-grip" aria-hidden><Icon name="line.3.horizontal" size={18} /></span>
    </div>
  );

  return (
    <div className="queue">
      <div className="queue-toggles">
        <button className={`queue-chip ${shuffle ? 'on' : ''}`} onClick={() => p.toggleShuffle()}><Icon name="shuffle" size={17} /><span>{t('shuffle_action')}</span></button>
        <button className={`queue-chip ${repeat !== 'off' ? 'on' : ''}`} onClick={() => p.toggleRepeat()}><Icon name={repeat === 'one' ? 'repeat.1' : 'repeat'} size={17} /><span>{t('repeat_action')}</span></button>
        <div className={`queue-chip ${autoplay ? 'on' : ''}`} style={{ gap: 10 }}>
          <Icon name="sparkles" size={17} /><span>{t('queue_auto_next')}</span>
          <Toggle on={autoplay} onChange={(v) => useSettings.getState().set({ autoplay: v })} />
        </div>
      </div>
      {repeat !== 'off' && <p className="queue-note">{t(repeat === 'one' ? 'repeat_one_description' : 'repeat_all_description')}</p>}
      <div className="queue-head">
        <h3>{t('queue_up_next')}</h3>
        {manual.length > 0 && <button className="link-btn" style={{ color: 'rgba(255,255,255,0.75)' }} onClick={() => p.clearUpNext()}>{t('win_clear')}</button>}
      </div>
      {manual.length ? manual.map(row) : <p className="queue-note">{t('smart_queue_empty')}</p>}
      {recommended.length > 0 && (
        <>
          <div className="queue-head"><h3>{t('queue_recommended')}</h3></div>
          {recommended.map(row)}
        </>
      )}
    </div>
  );
}
