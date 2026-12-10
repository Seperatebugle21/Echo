import { useEffect, useMemo, useState, type ReactNode } from 'react';
import type { Song } from '../../shared/types';
import type { LinkDeviceInfo, LinkDeviceLibrary, LinkDeviceSong, LinkJobInput, LinkPlayer, LinkPlayerCommand, LinkQueueItem, LinkTransfer } from '../../shared/link';
import { linkKey } from '../../shared/link';
import { t, useLanguage } from '../i18n';
import { api } from '../lib/bridge';
import { relativeDate, time } from '../lib/format';
import { playerSnapshot, useLinkDevices } from '../lib/link';
import * as client from '../lib/linkClient';
import { useLinkClient, type PCPlaylist, type PCSong } from '../lib/linkClient';
import { musicSongs, playlistSongs, useLibrary } from '../store/library';
import { usePlayer, usePlaybackTime } from '../store/player';
import { confirm, toast } from '../store/ui';
import { Artwork } from '../components/Artwork';
import { Icon } from '../components/Icon';
import { Cell, Empty, Group, SearchField, Segmented, Slider, Spinner, openMenu, type MenuItem } from '../components/controls';

// Echo Link screens shared by Echo for Windows (a phone, controlled from the PC) and
// Echo for Android (the PC, controlled from the phone): a remote with the queue,
// both libraries side by side, and moving songs and playlists either way.

// MARK: Remote

function useNow(active: boolean, ms = 500): number {
  const [now, setNow] = useState(Date.now());
  useEffect(() => {
    if (!active) return;
    const id = window.setInterval(() => setNow(Date.now()), ms);
    return () => window.clearInterval(id);
  }, [active, ms]);
  return now;
}

interface RemoteProps {
  player: LinkPlayer | null | undefined;
  /** When `player` arrived, to move the position along while it plays. */
  at: number;
  cover?: string;
  coverFor?: (item: LinkQueueItem) => string | undefined;
  device: string;
  deviceIcon: string;
  send: (cmd: LinkPlayerCommand) => void;
  empty?: ReactNode;
}

/** Now playing on the other side: cover, title, position, the controls and the volume. */
export function RemotePlayerCard({ player, at, cover, device, deviceIcon, send, empty }: RemoteProps) {
  useLanguage();
  const now = useNow(!!player?.playing);
  const [scrub, setScrub] = useState<number | null>(null);
  const [volume, setVolume] = useState<number | null>(null);
  useEffect(() => { setScrub(null); }, [player?.songId]);
  if (!player?.hasSong) {
    return (
      <div className="remote-card remote-empty">
        <span className="remote-device"><Icon name={deviceIcon} size={15} />{device}</span>
        <Icon name="music.note" size={34} />
        <span className="secondary subhead">{empty ?? t('echolink_nothing_playing')}</span>
      </div>
    );
  }
  const duration = Math.max(0, player.duration ?? 0);
  const live = (player.position ?? 0) + (player.playing ? (now - at) / 1000 : 0);
  const position = Math.min(duration || Infinity, Math.max(0, scrub ?? live));
  const repeat = player.repeat ?? 'off';
  return (
    <div className="remote-card">
      {cover && <div className="remote-backdrop" style={{ backgroundImage: `url("${cover}")` }} />}
      <div className="remote-content">
        <div className="row gap8">
          <span className="remote-device"><Icon name={deviceIcon} size={15} />{device}</span>
          <span className={'remote-state' + (player.playing ? ' on' : '')}>{player.playing ? t('win_link_playing') : t('win_link_paused')}</span>
        </div>
        <div className="remote-main">
          <Artwork url={cover} size={128} radius={16} shadow />
          <div className="col gap4 grow" style={{ minWidth: 0 }}>
            <span className="title2 remote-title">{player.title}</span>
            <span className="headline secondary truncate">{player.artist}</span>
            {player.album && <span className="caption secondary truncate">{player.album}</span>}
          </div>
          {player.favorite !== undefined && (
            <button className={'remote-icon-btn press' + (player.favorite ? ' on' : '')} aria-label={t(player.favorite ? 'action_remove_from_favorites' : 'action_add_to_favorites')}
              onClick={() => send({ action: 'favorite', id: player.songId, on: !player.favorite })}>
              <Icon name={player.favorite ? 'heart.fill' : 'heart'} size={22} />
            </button>
          )}
        </div>
        {duration > 0 && (
          <div className="remote-progress">
            <Slider value={position} max={duration} label={t('win_link_position')} onChange={setScrub} onCommit={(v) => { send({ action: 'seek', value: v }); window.setTimeout(() => setScrub(null), 1200); }} />
            <div className="row caption secondary mono-digits"><span>{time(position)}</span><span className="grow" /><span>-{time(Math.max(0, duration - position))}</span></div>
          </div>
        )}
        <div className="remote-controls">
          <button className={'remote-icon-btn press' + (player.shuffle ? ' on' : '')} aria-label={t('shuffle_action')} onClick={() => send({ action: 'shuffle' })}><Icon name="shuffle" size={20} /></button>
          <button className="remote-icon-btn big press" aria-label={t('previous_track_action')} onClick={() => send({ action: 'previous' })}><Icon name="backward.fill" size={28} /></button>
          <button className="remote-play press" aria-label={t(player.playing ? 'pause_action' : 'play_action')} onClick={() => send({ action: 'toggle' })}><Icon name={player.playing ? 'pause.fill' : 'play.fill'} size={30} /></button>
          <button className="remote-icon-btn big press" aria-label={t('next_track_action')} onClick={() => send({ action: 'next' })}><Icon name="forward.fill" size={28} /></button>
          <button className={'remote-icon-btn press' + (repeat !== 'off' ? ' on' : '')} aria-label={t('repeat_action')} onClick={() => send({ action: 'repeat' })}><Icon name={repeat === 'one' ? 'repeat.1' : 'repeat'} size={20} /></button>
        </div>
        {player.canVolume !== false && player.volume != null && (
          <div className="row gap10 remote-volume">
            <Icon name="speaker.fill" size={15} />
            <Slider value={volume ?? player.volume} label={t('win_link_volume')} onChange={setVolume} onCommit={(v) => { send({ action: 'volume', value: v }); window.setTimeout(() => setVolume(null), 1500); }} />
            <Icon name="speaker.wave.2.fill" size={17} />
          </div>
        )}
      </div>
    </div>
  );
}

/** The other side's queue: jump, reorder, remove, clear; and what played before. */
export function RemoteQueue({ player, send, coverFor }: Pick<RemoteProps, 'player' | 'send' | 'coverFor'>) {
  useLanguage();
  const [showHistory, setShowHistory] = useState(false);
  if (!player?.hasSong || !player.queue) return null;
  const start = player.queueStart ?? 0;
  const upNext = player.queue.slice(1);
  const history = player.history ?? [];
  const row = (item: LinkQueueItem, absolute: number, actions: ReactNode, key: string) => (
    <div className="remote-queue-row" key={key}>
      <button className="row gap12 grow press-row" style={{ minWidth: 0 }} onClick={() => send({ action: 'jump', index: absolute, songId: item.id })} title={t('win_link_play_from_here')}>
        <Artwork url={coverFor?.(item)} size={40} radius={7} />
        <span className="col grow" style={{ minWidth: 0, textAlign: 'left' }}>
          <span className="truncate">{item.title}</span>
          <span className="caption secondary truncate">{item.artist}</span>
        </span>
        {item.duration ? <span className="caption secondary mono-digits">{time(item.duration)}</span> : null}
      </button>
      {actions}
    </div>
  );
  return (
    <Group title={
      <span className="row" style={{ width: '100%' }}>
        <span className="grow">{t('win_link_up_next')}{upNext.length ? ` · ${upNext.length}` : ''}</span>
        {upNext.length > 0 && <button className="btn btn-plain btn-small" onClick={() => send({ action: 'clearUpNext' })}>{t('win_clear')}</button>}
      </span>
    }>
      {upNext.length ? upNext.map((item, i) => {
        const absolute = start + 1 + i;
        return row(item, absolute, (
          <span className="row gap4 remote-queue-actions">
            <button className="remote-mini-btn" aria-label={t('win_link_move_up')} disabled={i === 0} onClick={() => send({ action: 'moveInQueue', from: absolute, to: absolute - 1, songId: item.id })}><Icon name="chevron.up" size={16} /></button>
            <button className="remote-mini-btn" aria-label={t('win_link_move_down')} disabled={i === upNext.length - 1} onClick={() => send({ action: 'moveInQueue', from: absolute, to: absolute + 1, songId: item.id })}><Icon name="chevron.down" size={16} /></button>
            <button className="remote-mini-btn" aria-label={t('win_remove_from_queue')}
              onClick={(e) => openMenu(e, [
                { label: t('win_link_play_from_here'), icon: 'play.fill', action: () => send({ action: 'jump', index: absolute, songId: item.id }) },
                { label: t('win_link_move_to_next'), icon: 'text.line.first.and.arrowtriangle.forward', disabled: i === 0, action: () => send({ action: 'moveInQueue', from: absolute, to: start + 1, songId: item.id }) },
                { label: t('win_link_move_to_end'), icon: 'text.line.last.and.arrowtriangle.forward', disabled: i === upNext.length - 1, action: () => send({ action: 'moveInQueue', from: absolute, to: start + upNext.length, songId: item.id }) },
                { separator: true, label: '' },
                { label: t('win_remove_from_queue'), icon: 'xmark', destructive: true, action: () => send({ action: 'removeFromQueue', index: absolute, songId: item.id }) },
              ])}><Icon name="ellipsis" size={16} /></button>
          </span>
        ), item.id + ':' + absolute);
      }) : <div className="cell secondary">{t('win_link_queue_empty')}</div>}
      {history.length > 0 && (
        <button className="cell press-row" onClick={() => setShowHistory(!showHistory)}>
          <Icon name="clock.arrow.circlepath" size={17} />
          <span className="grow">{t('win_link_played')} · {history.length}</span>
          <Icon name={showHistory ? 'chevron.up' : 'chevron.down'} size={15} />
        </button>
      )}
      {showHistory && history.map((item, j) => row(item, start - history.length + j, null, 'h' + item.id + ':' + j))}
    </Group>
  );
}

// MARK: Pieces

function TransferCard({ transfer, onCancel }: { transfer: LinkTransfer; onCancel: () => void }) {
  const fraction = transfer.total ? transfer.done / transfer.total : 0;
  return (
    <div className="link-transfer">
      <div className="row gap10">
        <span className="cell-icon" style={{ color: 'var(--accent)', background: 'rgba(var(--accent-rgb),0.14)' }}><Icon name={transfer.direction === 'toPhone' ? 'arrow.down.to.line' : 'arrow.up.to.line'} size={17} /></span>
        <span className="col grow" style={{ minWidth: 0 }}>
          <span className="headline">{t(transfer.direction === 'toPhone' ? 'win_link_sending_phone' : 'win_link_sending_pc')}</span>
          <span className="caption secondary truncate">{transfer.done} / {transfer.total}{transfer.current ? ` · ${transfer.current}` : ''}</span>
        </span>
        <button className="btn btn-small btn-destructive" onClick={onCancel}>{t('action_cancel')}</button>
      </div>
      <div className="link-bar"><div style={{ width: `${Math.round(fraction * 100)}%` }} /></div>
    </div>
  );
}

interface PickItem { id: string; title: string; artist: string; album?: string; duration?: number; cover?: string; badge?: boolean }

/** A searchable list to pick songs from, with a bar of actions for the selection. */
function PickList({ items, actions, rowMenu, badgeLabel, emptyText }: {
  items: PickItem[];
  actions: (ids: string[], clear: () => void) => ReactNode;
  rowMenu?: (item: PickItem) => MenuItem[];
  badgeLabel: string;
  emptyText: string;
}) {
  const [query, setQuery] = useState('');
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [limit, setLimit] = useState(150);
  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    return q ? items.filter((i) => `${i.title} ${i.artist} ${i.album ?? ''}`.toLowerCase().includes(q)) : items;
  }, [items, query]);
  const toggle = (id: string) => setSelected((s) => { const n = new Set(s); if (n.has(id)) n.delete(id); else n.add(id); return n; });
  const allSelectable = filtered.filter((i) => !i.badge);
  return (
    <div className="col gap10">
      <SearchField value={query} onChange={(v) => { setQuery(v); setLimit(150); }} placeholder={t('win_link_search')} />
      <div className="row gap8 link-pick-bar">
        <span className="caption secondary grow">{selected.size ? t('win_link_selected', selected.size) : t('win_link_count', filtered.length)}</span>
        {allSelectable.length > 0 && (
          <button className="btn btn-plain btn-small" onClick={() => setSelected(selected.size ? new Set() : new Set(allSelectable.map((i) => i.id)))}>
            {selected.size ? t('win_link_select_none') : t('win_link_select_missing')}
          </button>
        )}
        {actions([...selected], () => setSelected(new Set()))}
      </div>
      <div className="group">
        {filtered.length ? filtered.slice(0, limit).map((item) => {
          const on = selected.has(item.id);
          return (
            <div key={item.id} className={'link-pick-row' + (on ? ' on' : '')}>
              <button className="row gap12 grow press-row" style={{ minWidth: 0 }} onClick={() => toggle(item.id)} aria-pressed={on}>
                <span className={'link-check' + (on ? ' on' : '')}>{on && <Icon name="checkmark" size={13} weight={3.4} />}</span>
                <Artwork url={item.cover} size={40} radius={7} />
                <span className="col grow" style={{ minWidth: 0, textAlign: 'left' }}>
                  <span className="truncate">{item.title}</span>
                  <span className="caption secondary truncate">{item.artist}{item.album ? ` · ${item.album}` : ''}</span>
                </span>
                {item.badge && <span className="link-badge" title={badgeLabel}><Icon name="checkmark.circle.fill" size={15} /></span>}
              </button>
              {rowMenu && <button className="remote-mini-btn" aria-label={t('win_link_more')} onClick={(e) => openMenu(e, rowMenu(item))}><Icon name="ellipsis" size={16} /></button>}
            </div>
          );
        }) : <div className="cell secondary">{emptyText}</div>}
        {filtered.length > limit && <button className="cell press-row link-btn" onClick={() => setLimit(limit + 300)}>{t('win_link_show_more', filtered.length - limit)}</button>}
      </div>
    </div>
  );
}

function PlaylistRows({ lists, icon, actions }: { lists: { id: string; name: string; count: number }[]; icon: string; actions: (id: string) => ReactNode }) {
  if (!lists.length) return <div className="cell secondary">{t('win_link_no_playlists')}</div>;
  return (
    <>
      {lists.map((l) => (
        <Cell key={l.id} icon={icon} color="#af52de" title={l.name} subtitle={t('libraryview_songs_count', l.count)}>
          <span className="row gap6">{actions(l.id)}</span>
        </Cell>
      ))}
    </>
  );
}

function Header({ icon, title, subtitle, online, trailing }: { icon: string; title: string; subtitle: string; online: boolean; trailing?: ReactNode }) {
  return (
    <div className="row gap16 link-header">
      <span className="cell-icon link-header-icon"><Icon name={icon} size={28} /><span className={'link-dot' + (online ? ' on' : '')} /></span>
      <div className="col gap4 grow" style={{ minWidth: 0 }}><span className="title2 truncate">{title}</span><span className="subhead secondary">{subtitle}</span></div>
      {trailing}
    </div>
  );
}

const localMusic = () => musicSongs(useLibrary.getState());
const keyOf = (s: { title: string; artist: string }) => linkKey(s.title, s.artist);
const localItem = (s: Song): PickItem => ({ id: s.id, title: s.title, artist: s.artist, album: s.album, duration: s.duration, cover: undefined });

// MARK: Windows: one phone

/** Settings → Connect phone → a phone: its player and queue, and music both ways. */
export function LinkDevicePage({ id }: { id: string }) {
  useLanguage();
  const { devices, at } = useLinkDevices();
  const device = devices.find((d) => d.id === id);
  const lib = useLibrary();
  const [phoneLibrary, setPhoneLibrary] = useState<LinkDeviceLibrary | null>(null);
  const [tab, setTab] = useState<'phone' | 'pc' | 'lists'>('phone');
  useEffect(() => { void api.link.deviceLibrary(id).then(setPhoneLibrary); }, [id, device?.libraryRevision]);

  const pcByKey = useMemo(() => { const m = new Map<string, Song>(); for (const s of musicSongs(lib)) if (!m.has(keyOf(s))) m.set(keyOf(s), s); return m; }, [lib]);
  const phoneKeys = useMemo(() => new Set((phoneLibrary?.songs ?? []).map(keyOf)), [phoneLibrary]);
  const missingOnPC = useMemo(() => (phoneLibrary?.songs ?? []).filter((s) => !pcByKey.has(keyOf(s))), [phoneLibrary, pcByKey]);
  const missingOnPhone = useMemo(() => musicSongs(lib).filter((s) => !phoneKeys.has(keyOf(s))), [lib, phoneKeys]);

  if (!device) return <Empty icon="iphone" title={t('win_link_no_devices')} />;
  const job = (j: LinkJobInput, message?: string) => {
    void api.link.deviceJob(id, j).then((ok) => { if (ok && message) toast(message, 'checkmark.circle.fill'); });
  };
  const send = (cmd: LinkPlayerCommand) => job({ type: 'player', ...cmd } as LinkJobInput);
  const phoneSong = new Map((phoneLibrary?.songs ?? []).map((s) => [s.id, s]));
  const getFromPhone = (ids: string[]) => { if (ids.length) job({ type: 'send', songIds: ids }, t('win_link_asked_phone_send', ids.length)); };
  const sendToPhone = (ids: string[]) => { if (ids.length) job({ type: 'receive', songIds: ids, favorites: lib.favorites.filter((f) => ids.includes(f)) }, t('win_link_sent_to_phone', ids.length)); };

  const continueHere = () => {
    const p = device.player;
    if (!p?.queue?.length) return;
    const songs = p.queue.map((q) => pcByKey.get(keyOf(q))).filter((s): s is Song => !!s);
    if (!songs.length) { toast(t('echolink_handoff_missing'), 'exclamationmark.triangle.fill'); return; }
    const same = keyOf(songs[0]) === keyOf(p.queue[0]);
    const elapsed = p.playing ? (Date.now() - at) / 1000 : 0;
    usePlayer.getState().playSongs(songs, 0, { shuffle: false, startAt: same ? (p.position ?? 0) + elapsed : 0 });
    if (p.playing) send({ action: 'pause' });
    toast(t('echolink_continued_pc'), 'desktopcomputer');
  };
  const continueOnPhone = () => {
    const snap = playerSnapshot();
    if (!snap.queue?.length) return;
    job({ type: 'handoff', songs: snap.queue.slice(0, 100).map((q) => ({ title: q.title, artist: q.artist })), position: usePlaybackTime.getState().time, playing: true }, t('win_link_handoff_sent', device.name));
    if (usePlayer.getState().playing) usePlayer.getState().toggle();
  };

  const phoneItems: PickItem[] = (phoneLibrary?.songs ?? []).map((s: LinkDeviceSong) => ({ id: s.id, title: s.title, artist: s.artist, album: s.album, duration: s.duration, badge: pcByKey.has(keyOf(s)) }));
  const pcItems: PickItem[] = musicSongs(lib).map((s) => ({ ...localItem(s), cover: undefined, badge: phoneKeys.has(keyOf(s)) }));
  const coverFor = (item: LinkQueueItem) => (item.id === device.player?.songId ? device.player?.artworkData : undefined);

  return (
    <div className="col">
      <Header icon="iphone" title={device.name} online={device.online}
        subtitle={device.online ? `${t('echolink_connected')}${device.librarySongs != null ? ' · ' + t('libraryview_songs_count', device.librarySongs) : ''}` : t('win_link_offline_hint')} />
      {device.transfer && <TransferCard transfer={device.transfer} onCancel={() => job({ type: 'cancel' })} />}
      {!device.online && <div className="link-note"><Icon name="info.circle.fill" size={16} />{t('win_link_open_echo_on_phone')}</div>}
      {device.online && (
        <>
          <RemotePlayerCard player={device.player} at={at} cover={device.player?.artworkData} device={device.name} deviceIcon="iphone" send={send} />
          <RemoteQueue player={device.player} send={send} coverFor={coverFor} />
          <Group title={t('echolink_continue_header')} footer={t('echolink_continue_footer')}>
            <Cell icon="desktopcomputer" color="#0a84ff" title={t('win_link_continue_here')} onClick={device.player?.hasSong ? continueHere : undefined} subtitle={!device.player?.hasSong ? t('echolink_nothing_playing') : undefined} />
            <Cell icon="iphone" color="#30d158" title={t('win_link_continue_on', device.name)} onClick={usePlayer.getState().current() ? continueOnPhone : undefined} />
          </Group>
          <Group title={t('echolink_music_header')} footer={t('win_link_music_footer')}>
            <Cell icon="arrow.down.to.line" color="#0a84ff" title={t('win_link_get_all_from_phone')} value={missingOnPC.length.toLocaleString()} onClick={missingOnPC.length ? async () => {
              if (await confirm({ title: t('win_link_get_all_from_phone'), message: t('win_link_confirm_count', missingOnPC.length), confirm: t('action_continue') })) getFromPhone(missingOnPC.map((s) => s.id));
            } : undefined} />
            <Cell icon="arrow.up.to.line" color="#30d158" title={t('win_link_send_all_to_phone')} value={missingOnPhone.length.toLocaleString()} onClick={missingOnPhone.length ? async () => {
              if (await confirm({ title: t('win_link_send_all_to_phone'), message: t('win_link_confirm_count', missingOnPhone.length), confirm: t('action_continue') })) sendToPhone(missingOnPhone.map((s) => s.id));
            } : undefined} />
            <Cell icon="heart.fill" color="#ff375f" title={t('win_link_send_favorites_phone')} onClick={() => {
              const favs = lib.favorites.filter((f) => lib.byId.has(f));
              job({ type: 'receive', songIds: favs, favorites: favs }, t('win_link_sent_to_phone', favs.length));
            }} />
          </Group>
          <div className="link-tabs">
            <Segmented value={tab} onChange={setTab} options={[{ value: 'phone', label: t('win_link_tab_phone') }, { value: 'pc', label: t('win_link_tab_pc') }, { value: 'lists', label: t('tab_playlists') }]} />
          </div>
          {tab === 'phone' && (phoneLibrary ? (
            <PickList items={phoneItems} badgeLabel={t('win_link_on_pc')} emptyText={t('win_link_phone_empty')}
              actions={(ids, clear) => <button className="btn btn-accent btn-small" disabled={!ids.length} onClick={() => { getFromPhone(ids); clear(); }}><Icon name="arrow.down.to.line" size={15} />{t('win_link_get_to_pc')}</button>}
              rowMenu={(item) => [
                { label: t('win_link_play_on', device.name), icon: 'play.fill', action: () => send({ action: 'playSongs', ids: phoneItems.map((i) => i.id), index: phoneItems.findIndex((i) => i.id === item.id) }) },
                { label: t('win_link_play_next_on', device.name), icon: 'text.line.first.and.arrowtriangle.forward', action: () => send({ action: 'playNext', ids: [item.id] }) },
                { label: t('win_link_add_queue_on', device.name), icon: 'text.line.last.and.arrowtriangle.forward', action: () => send({ action: 'addToQueue', ids: [item.id] }) },
                { separator: true, label: '' },
                { label: t('win_link_get_to_pc'), icon: 'arrow.down.to.line', disabled: item.badge, action: () => getFromPhone([item.id]) },
              ]} />
          ) : <div className="empty"><Spinner /></div>)}
          {tab === 'pc' && (
            <PickList items={pcItems} badgeLabel={t('echolink_on_phone')} emptyText={t('win_link_library_empty')}
              actions={(ids, clear) => <button className="btn btn-accent btn-small" disabled={!ids.length} onClick={() => { sendToPhone(ids); clear(); }}><Icon name="arrow.up.to.line" size={15} />{t('win_link_send_to_phone')}</button>}
              rowMenu={(item) => {
                const onPhone = phoneLibrary?.songs.find((s) => keyOf(s) === keyOf(item));
                return [
                  { label: t('win_link_send_to_phone'), icon: 'arrow.up.to.line', disabled: item.badge, action: () => sendToPhone([item.id]) },
                  ...(onPhone ? [
                    { label: t('win_link_play_on', device.name), icon: 'play.fill', action: () => send({ action: 'playSongs', ids: [onPhone.id], index: 0 }) },
                    { label: t('win_link_play_next_on', device.name), icon: 'text.line.first.and.arrowtriangle.forward', action: () => send({ action: 'playNext', ids: [onPhone.id] }) },
                    { label: t('win_link_add_queue_on', device.name), icon: 'text.line.last.and.arrowtriangle.forward', action: () => send({ action: 'addToQueue', ids: [onPhone.id] }) },
                  ] : []),
                ];
              }} />
          )}
          {tab === 'lists' && (
            <>
              <Group title={t('win_link_lists_on', device.name)} footer={t('win_link_lists_phone_footer')}>
                <PlaylistRows icon="iphone" lists={(phoneLibrary?.playlists ?? []).map((p) => ({ id: p.id, name: p.name, count: p.songIds.length }))} actions={(pid) => {
                  const pl = phoneLibrary!.playlists.find((p) => p.id === pid)!;
                  return (
                    <>
                      <button className="btn btn-small" title={t('win_link_play_on', device.name)} onClick={() => send({ action: 'playSongs', ids: pl.songIds, index: 0 })}><Icon name="play.fill" size={13} /></button>
                      <button className="btn btn-small btn-tinted" onClick={() => job({ type: 'send', songIds: pl.songIds.filter((s) => phoneSong.has(s)), playlist: { name: pl.name, songIds: pl.songIds } }, t('win_link_asked_phone_send', pl.songIds.length))}>
                        <Icon name="arrow.down.to.line" size={14} />{t('win_link_get')}
                      </button>
                    </>
                  );
                }} />
              </Group>
              <Group title={t('win_link_lists_here')} footer={t('win_link_lists_pc_footer')}>
                <PlaylistRows icon="desktopcomputer" lists={lib.playlists.filter((p) => !p.smart).map((p) => ({ id: p.id, name: p.name, count: p.songIds.length }))} actions={(pid) => {
                  const pl = lib.playlists.find((p) => p.id === pid)!;
                  const songs = playlistSongs(lib, pl);
                  return (
                    <button className="btn btn-small btn-tinted" onClick={() => job({ type: 'receive', songIds: songs.map((s) => s.id), playlist: { name: pl.name, songIds: songs.map((s) => s.id) } }, t('win_link_playlist_to_phone', pl.name))}>
                      <Icon name="arrow.up.to.line" size={14} />{t('win_link_send')}
                    </button>
                  );
                }} />
              </Group>
            </>
          )}
        </>
      )}
    </div>
  );
}

/** Windows, Settings → Connect phone: the paired phones with what they play. */
export function LinkDeviceCells({ open, forget }: { open: (d: LinkDeviceInfo) => void; forget: (d: LinkDeviceInfo) => void }) {
  const { devices } = useLinkDevices();
  if (!devices.length) return <div className="cell secondary">{t('win_link_no_devices')}</div>;
  return (
    <>
      {devices.map((d) => (
        <div key={d.id} className="cell link-device-cell">
          <button className="row gap12 grow press-row" style={{ minWidth: 0 }} onClick={() => open(d)}>
            <span className="cell-icon" style={{ color: d.online ? '#30d158' : 'var(--text-2)', background: d.online ? 'rgba(48,209,88,0.14)' : 'var(--fill-2)', position: 'relative' }}>
              <Icon name="iphone" size={17} /><span className={'link-dot small' + (d.online ? ' on' : '')} />
            </span>
            <span className="col grow" style={{ minWidth: 0, textAlign: 'left' }}>
              <span className="truncate">{d.name}</span>
              <span className="caption secondary truncate">
                {d.online ? (d.player?.hasSong ? `${d.player.playing ? '▶︎' : '❚❚'} ${d.player.title} · ${d.player.artist}` : t('echolink_connected')) : t('win_link_last_seen', relativeDate(d.lastSeen))}
              </span>
            </span>
            <Icon name="chevron.right" size={16} className="chev" weight={2.6} />
          </button>
          <button className="btn btn-small btn-destructive" onClick={() => forget(d)}>{t('win_link_forget')}</button>
        </div>
      ))}
    </>
  );
}

// MARK: Android: the PC

/** Android, Settings → Connect to PC: pairing, then the PC's player and queue, and music both ways. */
export function LinkClientPage({ openBrowse }: { openBrowse: () => void }) {
  useLanguage();
  const c = useLinkClient();
  const lib = useLibrary();
  const [host, setHost] = useState(c.host);
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const paired = !!c.token;
  useEffect(() => { if (paired) { void client.refreshLibrary(); return client.watchPC(); } }, [paired]);
  useEffect(() => { if (!host && c.host) setHost(c.host); }, [c.host]);

  if (!c.loaded) return <div className="empty"><Spinner /></div>;
  if (!paired) {
    const pasteLink = async () => {
      try {
        const text = await navigator.clipboard.readText();
        const parsed = client.parseLink(text);
        if (parsed) { setHost(parsed.host); setCode(parsed.code); if (parsed.code.length === 6) void client.pair(parsed.host, parsed.code); }
        else { const h = client.normalizedHost(text); if (h) setHost(h); }
      } catch { /* no clipboard access */ }
    };
    return (
      <div className="col">
        <div className="row gap16" style={{ padding: '0 4px 24px' }}>
          <span className="cell-icon" style={{ width: 60, height: 60, borderRadius: 18, background: 'rgba(10,132,255,0.14)', color: '#0a84ff' }}><Icon name="laptopcomputer.and.iphone" size={30} /></span>
          <div className="col gap4"><span className="title2">{t('echolink_intro_title')}</span><span className="subhead secondary">{t('echolink_intro_detail')}</span></div>
        </div>
        <Group title={t('echolink_pair_header')} footer={t('win_link_pair_footer_android')}>
          <div className="cell"><input className="field grow" inputMode="url" autoCapitalize="off" autoCorrect="off" spellCheck={false} placeholder={t('echolink_address_placeholder')} value={host} onChange={(e) => setHost(e.target.value)} /></div>
          <div className="cell"><input className="field grow mono-digits" inputMode="numeric" maxLength={7} placeholder={t('echolink_code_placeholder')} value={code} onChange={(e) => setCode(e.target.value)} style={{ fontSize: 20, letterSpacing: '0.15em' }} /></div>
          <div className="cell row gap8">
            <button className="btn btn-accent grow" disabled={c.pairing || !host || code.replace(/\D/g, '').length !== 6} onClick={() => void client.pair(host, code)}>{c.pairing ? <Spinner size={16} /> : <Icon name="link" size={16} />}{t('echolink_connect')}</button>
            <button className="btn btn-tinted" onClick={() => void pasteLink()}><Icon name="doc.on.doc" size={15} />{t('win_link_paste')}</button>
          </div>
          {c.error && <div className="cell caption" style={{ color: '#ff453a' }}>{c.error}</div>}
        </Group>
        <Group title={t('win_link_features')}>
          {['remote', 'to_phone', 'to_pc', 'lists', 'handoff'].map((f) => <Cell key={f} icon={f === 'remote' ? 'slider.horizontal.3' : f === 'handoff' ? 'airplay.audio' : f === 'lists' ? 'music.note.list' : 'arrow.up.arrow.down'} color="#0a84ff" title={t('win_link_feature_' + f)} subtitle={t('win_link_feature_' + f + '_android')} />)}
        </Group>
      </div>
    );
  }

  const toPhone = client.missingOnPhone();
  const toPC = client.missingOnPC();
  const pcPlayer = c.player;
  const pcLib = c.library;
  const byId = new Map((pcLib?.songs ?? []).map((s) => [s.id, s]));
  const run = async (work: () => Promise<unknown>) => { setBusy(true); try { await work(); } finally { setBusy(false); } };
  void lib;

  return (
    <div className="col">
      <Header icon="desktopcomputer" title={c.pcName} online={c.reachable}
        subtitle={c.reachable ? `${t('echolink_connected')}${pcLib ? ' · ' + t('libraryview_songs_count', pcLib.songs.length) : ''}` : t('echolink_unreachable')}
        trailing={<button className="btn btn-small btn-tinted" onClick={() => { void client.refreshLibrary(); void client.refreshPlayer(); }} aria-label={t('win_link_refresh')}><Icon name="arrow.clockwise" size={15} /></button>} />
      {c.transfer && <TransferCard transfer={c.transfer} onCancel={client.cancelTransfer} />}
      <RemotePlayerCard player={pcPlayer} at={c.playerAt} cover={client.pcArtwork(pcPlayer?.songId ? { id: pcPlayer.songId, artwork: pcPlayer.artwork } : undefined, 'large')}
        device={c.pcName} deviceIcon="desktopcomputer" send={(cmd) => void client.command(cmd)} />
      <RemoteQueue player={pcPlayer} send={(cmd) => void client.command(cmd)} coverFor={(item) => client.pcArtwork(byId.get(item.id) ?? item)} />
      <Group title={t('win_link_browse_header')}>
        <Cell icon="music.note.list" color="#ff375f" title={t('echolink_pc_library')} subtitle={t('win_link_browse_detail')} chevron onClick={openBrowse} />
      </Group>
      <Group title={t('echolink_continue_header')} footer={t('echolink_continue_footer')}>
        <Cell icon="desktopcomputer" color="#0a84ff" title={t('echolink_continue_pc')} onClick={usePlayer.getState().current() && !busy ? () => void run(client.continueOnPC) : undefined} />
        <Cell icon="iphone" color="#30d158" title={t('echolink_continue_phone')} onClick={pcPlayer?.hasSong && !busy ? () => void run(client.continueHere) : undefined} />
      </Group>
      <Group title={t('echolink_music_header')} footer={t('echolink_music_footer')}>
        <Cell icon="arrow.down.to.line" color="#0a84ff" title={t('echolink_all_to_phone')} value={toPhone.length.toLocaleString()} onClick={toPhone.length && !c.transfer ? async () => {
          if (await confirm({ title: t('echolink_all_to_phone'), message: t('win_link_confirm_count', toPhone.length), confirm: t('action_continue') })) void client.download(toPhone);
        } : undefined} />
        <Cell icon="arrow.up.to.line" color="#30d158" title={t('echolink_all_to_pc')} value={toPC.length.toLocaleString()} onClick={toPC.length && !c.transfer ? async () => {
          if (await confirm({ title: t('echolink_all_to_pc'), message: t('win_link_confirm_count', toPC.length), confirm: t('action_continue') })) void client.upload(toPC);
        } : undefined} />
      </Group>
      <Group title={t('echolink_lists_header')} footer={t('echolink_lists_footer')}>
        <Cell icon="heart.fill" color="#ff375f" title={t('win_link_favorites_to_pc')} onClick={busy ? undefined : () => void run(async () => toast(t('win_link_favorites_matched', await client.sendFavorites()), 'heart.fill'))} />
        <Cell icon="heart" color="#ff375f" title={t('win_link_favorites_to_phone')} onClick={busy ? undefined : () => void run(async () => toast(t('win_link_favorites_matched', await client.receiveFavorites()), 'heart.fill'))} />
      </Group>
      <Group>
        <Cell icon="xmark" color="#ff453a" destructive title={t('echolink_forget')} onClick={async () => {
          if (await confirm({ title: t('echolink_forget_title'), message: t('echolink_forget_detail'), confirm: t('echolink_forget'), destructive: true })) void client.forget();
        }} />
      </Group>
    </div>
  );
}

/** Android: the PC's library (songs, albums, playlists) and this phone's, to play, queue and move. */
export function LinkBrowsePage() {
  useLanguage();
  const c = useLinkClient();
  const lib = useLibrary();
  const [tab, setTab] = useState<'songs' | 'albums' | 'lists' | 'phone'>('songs');
  const [openAlbum, setOpenAlbum] = useState<string | null>(null);
  useEffect(() => { if (!c.library) void client.refreshLibrary(); }, []);
  const pcLib = c.library;
  const songs = useMemo(() => (pcLib?.songs ?? []).filter((s) => s.available), [pcLib]);
  const albums = useMemoAlbums(songs);
  const local = useMemo(() => { const m = new Set<string>(); for (const s of musicSongs(lib)) m.add(keyOf(s)); return m; }, [lib]);
  const remoteKeys = useMemo(() => new Set((pcLib?.songs ?? []).map(keyOf)), [pcLib]);
  if (!pcLib) return <div className="empty"><Spinner /></div>;
  const byId = new Map(pcLib.songs.map((s) => [s.id, s]));
  const items: PickItem[] = songs.map((s) => ({ id: s.id, title: s.title, artist: s.artist, album: s.album, duration: s.duration, cover: client.pcArtwork(s), badge: local.has(keyOf(s)) }));
  const cmd = (x: LinkPlayerCommand, message?: string) => { void client.command(x); if (message) toast(message, 'desktopcomputer'); };
  const songMenu = (ids: string[], context: string[], index: number): MenuItem[] => [
    { label: t('win_link_play_on_pc'), icon: 'play.fill', action: () => cmd({ action: 'playSongs', ids: context, index }) },
    { label: t('win_link_play_next_on', c.pcName), icon: 'text.line.first.and.arrowtriangle.forward', action: () => cmd({ action: 'playNext', ids }) },
    { label: t('win_link_add_queue_on', c.pcName), icon: 'text.line.last.and.arrowtriangle.forward', action: () => cmd({ action: 'addToQueue', ids }) },
    { separator: true, label: '' },
    { label: t('echolink_download_selected'), icon: 'arrow.down.to.line', action: () => void client.download(ids.map((i) => byId.get(i)).filter((s): s is PCSong => !!s)) },
  ];

  return (
    <div className="col gap10">
      <div className="link-tabs">
        <Segmented value={tab} onChange={setTab} options={[{ value: 'songs', label: t('tab_songs') }, { value: 'albums', label: t('bridge_tab_albums') }, { value: 'lists', label: t('tab_playlists') }, { value: 'phone', label: t('win_link_tab_this_phone') }]} />
      </div>
      {c.transfer && <TransferCard transfer={c.transfer} onCancel={client.cancelTransfer} />}
      {tab === 'songs' && (
        <PickList items={items} badgeLabel={t('echolink_on_phone')} emptyText={t('win_link_library_empty')}
          actions={(ids, clear) => (
            <>
              <button className="btn btn-small btn-tinted" disabled={!ids.length} onClick={() => { cmd({ action: 'playSongs', ids, index: 0 }); clear(); }}><Icon name="play.fill" size={13} /></button>
              <button className="btn btn-accent btn-small" disabled={!ids.length} onClick={() => { void client.download(ids.map((i) => byId.get(i)).filter((s): s is PCSong => !!s)); clear(); }}><Icon name="arrow.down.to.line" size={15} />{t('win_link_download')}</button>
            </>
          )}
          rowMenu={(item) => songMenu([item.id], items.map((i) => i.id), items.findIndex((i) => i.id === item.id))} />
      )}
      {tab === 'albums' && (
        <div className="group">
          {albums.map((a) => (
            <div key={a.key}>
              <button className="cell press-row" onClick={() => setOpenAlbum(openAlbum === a.key ? null : a.key)}>
                <Artwork url={client.pcArtwork(a.songs.find((s) => s.hasArtwork))} size={48} radius={8} />
                <span className="col grow" style={{ minWidth: 0, textAlign: 'left' }}>
                  <span className="truncate">{a.name}</span>
                  <span className="caption secondary truncate">{a.artist} · {t('libraryview_songs_count', a.songs.length)}</span>
                </span>
                <Icon name={openAlbum === a.key ? 'chevron.up' : 'chevron.down'} size={15} />
              </button>
              {openAlbum === a.key && (
                <div className="link-album">
                  <div className="row gap8" style={{ padding: '4px 16px 10px', flexWrap: 'wrap' }}>
                    <button className="btn btn-small btn-accent" onClick={() => cmd({ action: 'playSongs', ids: a.songs.map((s) => s.id), index: 0 })}><Icon name="play.fill" size={13} />{t('win_link_play_on_pc')}</button>
                    <button className="btn btn-small btn-tinted" onClick={() => cmd({ action: 'addToQueue', ids: a.songs.map((s) => s.id) }, t('action_add_to_queue'))}><Icon name="text.line.last.and.arrowtriangle.forward" size={14} />{t('action_add_to_queue')}</button>
                    <button className="btn btn-small btn-tinted" onClick={() => void client.download(a.songs.filter((s) => !local.has(keyOf(s))))}><Icon name="arrow.down.to.line" size={14} />{t('win_link_download')}</button>
                  </div>
                  {a.songs.map((s, i) => (
                    <div key={s.id} className="link-pick-row">
                      <button className="row gap12 grow press-row" style={{ minWidth: 0 }} onClick={() => cmd({ action: 'playSongs', ids: a.songs.map((x) => x.id), index: i })}>
                        <span className="caption secondary mono-digits" style={{ width: 22, textAlign: 'right' }}>{s.trackNumber ?? i + 1}</span>
                        <span className="col grow" style={{ minWidth: 0, textAlign: 'left' }}><span className="truncate">{s.title}</span><span className="caption secondary truncate">{s.artist}</span></span>
                        {local.has(keyOf(s)) && <span className="link-badge"><Icon name="checkmark.circle.fill" size={15} /></span>}
                      </button>
                      <button className="remote-mini-btn" aria-label={t('win_link_more')} onClick={(e) => openMenu(e, songMenu([s.id], a.songs.map((x) => x.id), i))}><Icon name="ellipsis" size={16} /></button>
                    </div>
                  ))}
                </div>
              )}
            </div>
          ))}
        </div>
      )}
      {tab === 'lists' && (
        <Group title={t('win_link_lists_on', c.pcName)} footer={t('win_link_lists_pc_android_footer')}>
          <PlaylistRows icon="desktopcomputer" lists={pcLib.playlists.map((p) => ({ id: p.id, name: p.name, count: p.songIds.length }))} actions={(pid) => {
            const pl = pcLib.playlists.find((p) => p.id === pid) as PCPlaylist;
            return (
              <>
                <button className="btn btn-small" title={t('win_link_play_on_pc')} onClick={() => cmd({ action: 'playPlaylist', id: pl.id })}><Icon name="play.fill" size={13} /></button>
                <button className="btn btn-small" title={t('shuffle_action')} onClick={() => cmd({ action: 'playPlaylist', id: pl.id, shuffle: true })}><Icon name="shuffle" size={13} /></button>
                <button className="btn btn-small btn-tinted" onClick={() => void client.receivePlaylist(pl)}><Icon name="arrow.down.to.line" size={14} />{t('win_link_get')}</button>
              </>
            );
          }} />
        </Group>
      )}
      {tab === 'phone' && (
        <>
          <Group title={t('win_link_lists_here')} footer={t('win_link_lists_phone_android_footer')}>
            <PlaylistRows icon="iphone" lists={lib.playlists.filter((p) => !p.smart).map((p) => ({ id: p.id, name: p.name, count: p.songIds.length }))} actions={(pid) => {
              const pl = lib.playlists.find((p) => p.id === pid)!;
              return <button className="btn btn-small btn-tinted" onClick={() => void client.sendPlaylist(pl.name, playlistSongs(lib, pl))}><Icon name="arrow.up.to.line" size={14} />{t('win_link_send')}</button>;
            }} />
          </Group>
          <PickList items={localMusic().map((s) => ({ ...localItem(s), badge: remoteKeys.has(keyOf(s)) }))} badgeLabel={t('win_link_on_pc')} emptyText={t('win_link_library_empty')}
            actions={(ids, clear) => <button className="btn btn-accent btn-small" disabled={!ids.length} onClick={() => { void client.upload(ids.map((i) => lib.byId.get(i)).filter((s): s is Song => !!s)); clear(); }}><Icon name="arrow.up.to.line" size={15} />{t('win_link_send_to_pc')}</button>} />
        </>
      )}
    </div>
  );
}

function useMemoAlbums(songs: PCSong[]) {
  return useMemo(() => {
    const map = new Map<string, { key: string; name: string; artist: string; songs: PCSong[] }>();
    for (const s of songs) {
      if (!s.album) continue;
      const artist = s.albumArtist || s.artist;
      const key = linkKey(s.album, artist);
      if (!map.has(key)) map.set(key, { key, name: s.album, artist, songs: [] });
      map.get(key)!.songs.push(s);
    }
    const list = [...map.values()];
    for (const a of list) a.songs.sort((x, y) => (x.discNumber ?? 1) - (y.discNumber ?? 1) || (x.trackNumber ?? 999) - (y.trackNumber ?? 999));
    return list.sort((a, b) => a.name.localeCompare(b.name));
  }, [songs]);
}
