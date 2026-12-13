import { useEffect, useMemo, useState, type ReactNode } from 'react';
import type { Song } from '../../shared/types';
import { t, useLanguage } from '../i18n';
import * as net from '../lib/online';
import { artworkFor, colorFor, isListening, isOnline, memberName, type Friend, type InboxItem, type SharedPlaylist, type Stats, type Track } from '../lib/online';
import { api, fileURL, isAndroid, writeClipboard } from '../lib/bridge';
import { resolveSubject, type ShareSubject } from '../lib/share';
import { canControlRoom, downloadTracks, keyOf, localSong, onlineBadge, playTrack, unseenInbox, useOnline } from '../store/online';
import { musicSongs, playlistSongs, useLibrary } from '../store/library';
import { usePlayer } from '../store/player';
import { confirm, toast, useUI } from '../store/ui';
import { Page, GlassIconButton } from '../components/Page';
import { Artwork, Mosaic, PlaylistArtwork } from '../components/Artwork';
import { Rail, SectionTitle } from '../components/Cards';
import { Icon } from '../components/Icon';
import { Cell, Empty, Group, SearchField, Segmented, Spinner, Toggle } from '../components/controls';
import { SheetFrame } from './Sheets';
import { AccountPlaylistsCard } from './AccountPlaylists';

// Echo Online on Android and Windows, laid out like the rest of Echo: large titles,
// grouped cells, rails of cards and soft material surfaces.

const push = (route: Parameters<ReturnType<typeof useUI.getState>['push']>[0]) => useUI.getState().push(route);
const relative = (iso?: string) => {
  const when = Date.parse(iso ?? '');
  if (Number.isNaN(when)) return '';
  const seconds = (when - Date.now()) / 1000;
  const format = new Intl.RelativeTimeFormat(document.documentElement.lang || undefined, { numeric: 'auto' });
  const units: [Intl.RelativeTimeFormatUnit, number][] = [['day', 86400], ['hour', 3600], ['minute', 60]];
  for (const [unit, size] of units) if (Math.abs(seconds) >= size) return format.format(Math.round(seconds / size), unit);
  return format.format(0, 'minute');
};
/** An image picked from this computer or phone, for a profile photo or a cover. */
async function pickImage(): Promise<Blob | null> {
  const file = await api.library.pickImage().catch(() => null);
  if (!file) return null;
  try { const response = await fetch(fileURL(file)); return response.ok ? await response.blob() : null; } catch { return null; }
}

async function copy(text: string) { try { await writeClipboard(text); toast(t('online_copied'), 'doc.on.doc'); } catch { /* ignore */ } }

export function Avatar({ name, color, size = 44, online, url }: { name: string; color: number; size?: number; online?: boolean; url?: string | null }) {
  const tint = colorFor(color);
  const [failed, setFailed] = useState<string | null>(null);
  return (
    <span style={{ position: 'relative', width: size, height: size, flexShrink: 0, display: 'inline-flex' }} aria-hidden>
      <span style={{ width: size, height: size, borderRadius: '50%', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', color: '#fff', fontWeight: 700, fontSize: size * 0.42, background: `linear-gradient(145deg, ${tint}, color-mix(in srgb, ${tint} 65%, transparent))`, overflow: 'hidden', position: 'relative' }}>
        {(name || '?').slice(0, 1).toUpperCase()}
        {url && failed !== url && (
          <img src={url} alt="" draggable={false} loading="lazy" decoding="async" onError={() => setFailed(url)}
            style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', objectFit: 'cover' }} />
        )}
      </span>
      {online && <span style={{ position: 'absolute', right: 0, bottom: 0, width: size * 0.28, height: size * 0.28, borderRadius: '50%', background: '#34c759', boxShadow: '0 0 0 2px var(--bg-solid)' }} />}
    </span>
  );
}

/** A friend's song: this library's copy, the YouTube thumbnail, or a placeholder. */
function TrackCover({ track, size, radius = 10 }: { track?: Track | null; size: number | string; radius?: number }) {
  const song = track ? localSong(track) : undefined;
  return <Artwork song={song} url={song ? undefined : artworkFor(track)} size={size} radius={radius} />;
}

function playOrDownload(track: Track) {
  if (!playTrack(track)) void downloadTracks([track]);
}

const surface: React.CSSProperties = { background: 'var(--card)', borderRadius: 20, boxShadow: 'inset 0 0 0 0.5px var(--separator)' };

// MARK: Root

export function OnlineView({ back }: { back?: boolean }) {
  useLanguage();
  const ready = useOnline((s) => s.ready);
  const session = useOnline((s) => s.session);
  if (!ready) return <Page title={t('online_title')} back={back}><div className="center" style={{ padding: 60 }}><Spinner /></div></Page>;
  return session ? <OnlineHub back={back} /> : <OnlineWelcome back={back} />;
}

// MARK: Welcome, sign up and sign in

function OnlineWelcome({ back }: { back?: boolean }) {
  const [mode, setMode] = useState<'up' | 'in'>('up');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [username, setUsername] = useState('');
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [success, setSuccess] = useState<string | null>(null);
  const error = useOnline((s) => s.error);
  const valid = email.includes('@') && password.length >= 6 && (mode === 'in' || username.trim().length >= 3);

  const submit = async () => {
    setBusy(true); setProblem(null); setSuccess(null);
    try {
      if (mode === 'up') {
        const signedIn = await net.signUp(email, password, username);
        if (signedIn) useOnline.getState().signedIn(); else { setSuccess(t('online_confirm_email')); setMode('in'); }
      } else {
        await net.signIn(email, password);
        useOnline.getState().signedIn();
      }
    } catch (e) { setProblem((e as Error).message); } finally { setBusy(false); }
  };

  const provider = async (name: 'google' | 'apple') => {
    setProblem(null);
    try {
      const callback = await net.startProviderSignIn(name);
      // On Android the browser answers later, through a link.
      if (!callback) return;
      net.finishSignIn(callback);
      useOnline.getState().signedIn();
    } catch (e) { setProblem((e as Error).message); }
  };

  const providerButton = (label: string, background: string, color: string, icon: ReactNode, onClick: () => void) => (
    <button className="press row" onClick={onClick} disabled={busy}
      style={{ height: 50, borderRadius: 16, background, color, justifyContent: 'center', gap: 10, fontWeight: 600, fontSize: 16, boxShadow: 'inset 0 0 0 1px color-mix(in srgb, var(--text) 12%, transparent)', width: '100%' }}>
      {icon}{label}
    </button>
  );

  return (
    <Page title={t('online_title')} back={back}>
      <div className="page-pad col" style={{ gap: 20, maxWidth: 520, margin: '0 auto', paddingBottom: 40 }}>
        <div className="col center" style={{ gap: 8, textAlign: 'center' }}>
          <span style={{ color: 'var(--accent)' }}><Icon name="person.2.fill" size={54} /></span>
          <div className="subhead secondary">{t('online_intro')}</div>
        </div>
        <div className="col" style={{ ...surface, padding: 18, gap: 12 }}>
          {([['person.2.fill', 'online_feature_friends'], ['music.note.list', 'online_feature_playlists'], ['dot.radiowaves.left.and.right', 'online_feature_rooms'], ['trophy.fill', 'online_feature_leaderboard']] as const).map(([icon, key]) => (
            <div key={key} className="row" style={{ gap: 14 }}><span style={{ color: 'var(--accent)', width: 28, display: 'inline-flex', justifyContent: 'center' }}><Icon name={icon} size={20} /></span><span className="subhead">{t(key)}</span></div>
          ))}
        </div>
        <div className="col" style={{ gap: 10 }}>
          {providerButton(t('online_continue_apple'), '#000', '#fff', <Icon name="apple.logo" size={20} />, () => void provider('apple'))}
          {providerButton(t('online_continue_google'), '#fff', '#111', <span style={{ fontWeight: 800, fontSize: 19, background: 'linear-gradient(135deg,#4285F4,#EA4335,#FBBC05,#34A853)', WebkitBackgroundClip: 'text', color: 'transparent' }}>G</span>, () => void provider('google'))}
          {providerButton(t('online_continue_phone'), 'var(--accent)', 'var(--on-accent)', <Icon name="phone.fill" size={19} />, () => useUI.getState().openSheet({ kind: 'onlinePhone' }))}
        </div>
        <div className="row" style={{ gap: 12 }}>
          <span className="grow" style={{ height: 1, background: 'var(--separator)' }} />
          <span className="caption secondary" style={{ fontWeight: 600 }}>{t('online_or_email')}</span>
          <span className="grow" style={{ height: 1, background: 'var(--separator)' }} />
        </div>
        <Segmented value={mode} onChange={setMode} options={[{ value: 'up', label: t('online_sign_up') }, { value: 'in', label: t('online_sign_in') }]} />
        <div className="col" style={{ gap: 10 }}>
          {mode === 'up' && <input className="field" placeholder={t('online_username')} value={username} autoCapitalize="off" autoCorrect="off" spellCheck={false} onChange={(e) => setUsername(e.target.value)} />}
          <input className="field" type="email" placeholder={t('online_email')} value={email} autoCapitalize="off" onChange={(e) => setEmail(e.target.value)} />
          <input className="field" type="password" placeholder={t('online_password')} value={password} onChange={(e) => setPassword(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter' && valid) void submit(); }} />
        </div>
        {(problem ?? (error && !busy ? null : null)) && <div className="footnote" style={{ color: 'var(--red, #ff3b30)', textAlign: 'center' }}>{problem}</div>}
        {success && <div className="footnote" style={{ color: '#34c759', textAlign: 'center' }}>{success}</div>}
        <button className="btn btn-accent btn-wide" disabled={busy || !valid} onClick={() => void submit()}>
          {busy ? <Spinner size={18} /> : t(mode === 'up' ? 'online_create_account' : 'online_sign_in')}
        </button>
        <div className="caption secondary" style={{ textAlign: 'center' }}>{t(mode === 'up' ? 'online_username_footer' : 'online_sign_in_footer')}</div>
      </div>
    </Page>
  );
}

export function PhoneSignInSheet() {
  useLanguage();
  const [number, setNumber] = useState('');
  const [code, setCode] = useState('');
  const [sent, setSent] = useState(false);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const submit = async () => {
    setBusy(true); setProblem(null);
    try {
      if (sent) { await net.verifyCode(number, code); useOnline.getState().signedIn(); useUI.getState().closeSheet(); }
      else { await net.sendCode(number); setSent(true); }
    } catch (e) { setProblem((e as Error).message); } finally { setBusy(false); }
  };
  const ready = sent ? code.replace(/\D/g, '').length >= 6 : number.replace(/\D/g, '').length >= 8;
  return (
    <SheetFrame title={t('online_continue_phone')} medium>
      <div className="sheet-body col" style={{ gap: 16, alignItems: 'stretch', paddingBottom: 24 }}>
        <div className="center" style={{ color: 'var(--accent)' }}><Icon name={sent ? 'message.fill' : 'phone.fill'} size={46} /></div>
        <div className="subhead secondary" style={{ textAlign: 'center' }}>{sent ? t('online_phone_sent', net.phoneNumber(number)) : t('online_phone_intro')}</div>
        {sent
          ? <input key="code" className="field mono-digits" inputMode="numeric" autoComplete="one-time-code" autoFocus placeholder={t('online_phone_code')} value={code} onChange={(e) => setCode(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter' && ready) void submit(); }} />
          : <input key="phone" className="field" type="tel" autoComplete="tel" autoFocus placeholder="+32 470 12 34 56" value={number} onChange={(e) => setNumber(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter' && ready) void submit(); }} />}
        {problem && <div className="footnote" style={{ color: '#ff3b30', textAlign: 'center' }}>{problem}</div>}
        <button className="btn btn-accent btn-wide" disabled={busy || !ready} onClick={() => void submit()}>{busy ? <Spinner size={18} /> : t(sent ? 'online_sign_in' : 'online_phone_send')}</button>
        {sent
          ? <button className="link-btn footnote" onClick={() => { setSent(false); setCode(''); }}>{t('online_phone_change')}</button>
          : <div className="caption secondary" style={{ textAlign: 'center' }}>{t('online_phone_footer')}</div>}
      </div>
    </SheetFrame>
  );
}

function UsernameCard() {
  const [name, setName] = useState('');
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const valid = /^[a-z0-9_.]{3,20}$/.test(name.trim().toLowerCase());
  return (
    <div className="page-pad">
      <div className="col" style={{ ...surface, padding: 18, gap: 12 }}>
        <div className="row" style={{ gap: 10 }}><span style={{ color: 'var(--accent)' }}><Icon name="at" size={24} /></span><span className="headline">{t('online_choose_username')}</span></div>
        <div className="caption secondary">{t('online_username_footer')}</div>
        <input className="field" placeholder={t('online_username')} value={name} autoCapitalize="off" autoCorrect="off" spellCheck={false} onChange={(e) => setName(e.target.value)} />
        {problem && <div className="footnote" style={{ color: '#ff3b30' }}>{problem}</div>}
        <button className="btn btn-accent" disabled={!valid || busy} onClick={async () => {
          setBusy(true); setProblem(null);
          try { await useOnline.getState().setUsername(name); } catch (e) { setProblem((e as Error).message); } finally { setBusy(false); }
        }}>{busy ? <Spinner size={18} /> : t('online_continue')}</button>
      </div>
    </div>
  );
}

// MARK: Hub

function OnlineHub({ back }: { back?: boolean }) {
  const s = useOnline();
  const [days, setDays] = useState(7);
  useEffect(() => { void s.refresh(); void s.loadLeaderboard(7); void s.loadDiscovery(); }, []);
  useEffect(() => { void s.loadLeaderboard(days); }, [days]);
  useEffect(() => {
    if (s.openInbox) { useOnline.setState({ openInbox: false }); push({ name: 'onlineInbox' }); }
  }, [s.openInbox]);
  const incoming = s.requests.filter((r) => r.incoming);
  const unseen = unseenInbox(s);

  const trailing = (
    <>
      <span style={{ position: 'relative', display: 'inline-flex' }}>
        <GlassIconButton icon="tray.fill" label={t('online_inbox')} onClick={() => push({ name: 'onlineInbox' })} />
        {unseen > 0 && <span className="badge" style={{ position: 'absolute', top: -4, right: -4, background: '#ff3b30', color: '#fff' }}>{unseen}</span>}
      </span>
      <GlassIconButton icon="person.badge.plus" label={t('online_add_friend')} onClick={() => push({ name: 'onlineAdd' })} />
      <button className="press" aria-label={t('online_profile')} onClick={() => push({ name: 'onlineProfile' })}>
        <Avatar name={s.me ? memberName(s.me) : '?'} color={s.me?.avatar_color ?? 0} url={s.me?.avatar_url} size={44} />
      </button>
    </>
  );

  return (
    <Page title={t('online_title')} back={back} trailing={trailing}>
      <div className="col" style={{ gap: 26, paddingBottom: 40 }}>
        {s.me && net.generatedUsername(s.me.username) && <UsernameCard />}
        {s.me && <div className="page-pad subhead secondary" style={{ marginTop: -14 }}>@{s.me.username}</div>}
        {s.error && <div className="page-pad footnote" style={{ color: '#ff3b30' }}>{s.error}</div>}
        {incoming.length > 0 && (
          <Banner icon="person.badge.plus" title={t('online_requests')} subtitle={incoming.map(memberName).join(', ')} count={incoming.length} onClick={() => push({ name: 'onlineAdd' })} />
        )}
        {unseen > 0 && (
          <Banner icon="tray.fill" title={t('online_inbox_new')} subtitle={s.inbox.filter((x) => !x.seen).slice(0, 3).map((x) => `${x.sender_name}: ${x.title}`).join(', ')} count={unseen} onClick={() => push({ name: 'onlineInbox' })} />
        )}

        <section>
          <SectionTitle title={t('online_activity')} />
          {s.friends.length === 0
            ? <EmptyCard icon="person.2" text={t('online_no_friends')} action={t('online_add_friend')} onAction={() => push({ name: 'onlineAdd' })} />
            : <Rail>{[...s.friends].sort((a, b) => Number(isListening(b)) - Number(isListening(a))).map((f) => <ActivityCard key={f.id} friend={f} />)}</Rail>}
        </section>

        <RoomsSection />
        <SharedSection />
        <AccountPlaylistsCard />

        {s.discovery.length > 0 && (
          <section>
            <SectionTitle title={t('online_discovery')} onMore={() => push({ name: 'onlineDiscovery' })} />
            <div className="page-pad caption secondary" style={{ marginTop: -6, marginBottom: 8 }}>{t('online_discovery_subtitle')}</div>
            <Rail>{s.discovery.slice(0, 12).map((d) => {
              const track: Track = { t: d.title, a: d.artist, l: d.album, y: d.yt };
              return (
                <button key={keyOf(track)} className="press col" style={{ width: 140, gap: 5, textAlign: 'left' }} onClick={() => playOrDownload(track)}>
                  <TrackCover track={track} size={140} radius={14} />
                  <span className="subhead truncate" style={{ fontWeight: 600 }}>{d.title}</span>
                  <span className="caption secondary truncate">{d.artist}</span>
                  <span className="caption2 tertiary truncate">{d.friends.join(', ')}</span>
                </button>
              );
            })}</Rail>
          </section>
        )}

        <section>
          <SectionTitle title={t('online_leaderboard')} onMore={() => push({ name: 'onlineLeaderboard' })} />
          <div className="page-pad col" style={{ gap: 10 }}>
            <Segmented value={days} onChange={setDays} options={[{ value: 7, label: t('online_week') }, { value: 30, label: t('online_month') }, { value: 365, label: t('online_year') }]} />
            <Group>{s.leaderboard.slice(0, 5).map((e, i) => <LeaderboardRow key={e.id} rank={i + 1} entry={e} />)}</Group>
          </div>
        </section>

        {s.friends.length > 0 && (
          <section className="page-pad">
            <Group title={t('online_friends')}>
              {s.friends.map((f) => (
                <button key={f.id} className="cell" style={{ ['--inset' as any]: '70px' }} onClick={() => push({ name: 'onlineFriend', id: f.id })}>
                  <Avatar name={memberName(f)} color={f.avatar_color} url={f.avatar_url} size={42} online={isOnline(f)} />
                  <span className="grow col" style={{ gap: 2, minWidth: 0 }}>
                    <span className="truncate" style={{ fontWeight: 600 }}>{memberName(f)}</span>
                    <span className="caption secondary truncate">{f.track ? `${isListening(f) ? '♪ ' : ''}${f.track.t} · ${f.track.a}` : '@' + f.username}</span>
                  </span>
                  <Icon name="chevron.right" size={16} className="chev" weight={2.6} />
                </button>
              ))}
            </Group>
          </section>
        )}
      </div>
    </Page>
  );
}

function Banner({ icon, title, subtitle, count, onClick }: { icon: string; title: string; subtitle: string; count: number; onClick: () => void }) {
  return (
    <div className="page-pad">
      <button className="press row" onClick={onClick} style={{ ...surface, padding: 16, gap: 12, width: '100%', textAlign: 'left' }}>
        <span style={{ color: 'var(--accent)' }}><Icon name={icon} size={24} /></span>
        <span className="grow col" style={{ minWidth: 0, gap: 2 }}><span className="headline">{title}</span><span className="subhead secondary truncate">{subtitle}</span></span>
        <span className="badge">{count}</span>
      </button>
    </div>
  );
}

function EmptyCard({ icon, text, action, onAction }: { icon: string; text: string; action?: string; onAction?: () => void }) {
  return (
    <div className="page-pad">
      <div className="col center" style={{ ...surface, padding: 22, gap: 10, textAlign: 'center' }}>
        <span className="secondary"><Icon name={icon} size={30} /></span>
        <span className="subhead secondary">{text}</span>
        {action && <button className="btn btn-small btn-tinted" onClick={onAction}>{action}</button>}
      </div>
    </div>
  );
}

function ActivityCard({ friend }: { friend: Friend }) {
  const listening = isListening(friend);
  return (
    <button className="press col" style={{ width: 150, gap: 6, textAlign: 'left' }} onClick={() => push({ name: 'onlineFriend', id: friend.id })}>
      <span style={{ position: 'relative' }}>
        <TrackCover track={friend.track} size={150} radius={16} />
        <span style={{ position: 'absolute', left: 8, bottom: 8 }}><Avatar name={memberName(friend)} color={friend.avatar_color} url={friend.avatar_url} size={34} online={isOnline(friend)} /></span>
        {listening && <span className="pill" style={{ position: 'absolute', top: 8, left: 8, background: '#ff3b30', color: '#fff', height: 22, fontSize: 11 }}><Icon name="waveform" size={12} />{t('online_live')}</span>}
      </span>
      <span className="subhead truncate" style={{ fontWeight: 600 }}>{memberName(friend)}</span>
      <span className="caption secondary truncate">{friend.track ? `${friend.track.t} · ${friend.track.a}` : t('online_nothing_playing')}</span>
      {!listening && friend.activity_at && <span className="caption2 tertiary">{relative(friend.activity_at)}</span>}
    </button>
  );
}

function LeaderboardRow({ rank, entry }: { rank: number; entry: net.LeaderboardEntry }) {
  const medal = ['#FFD60A', '#C7C7CC', '#D9893B'][rank - 1];
  return (
    <div className="cell" style={{ ['--inset' as any]: '100px' }}>
      <span className="mono-digits" style={{ width: 26, textAlign: 'center', fontWeight: 800, color: medal ?? 'var(--text-2)' }}>{rank}</span>
      <Avatar name={memberName(entry)} color={entry.avatar_color} url={entry.avatar_url} size={38} />
      <span className="grow col" style={{ gap: 2, minWidth: 0 }}>
        <span className="truncate" style={{ fontWeight: entry.me ? 700 : 500 }}>{entry.me ? t('online_you', memberName(entry)) : memberName(entry)}</span>
        {entry.top_artist && <span className="caption secondary truncate">{entry.top_artist}</span>}
      </span>
      <span className="cell-value mono-digits">{t('online_minutes', Math.round(entry.seconds / 60))}</span>
    </div>
  );
}

// MARK: Rooms

function RoomsSection() {
  const room = useOnline((s) => s.room);
  const rooms = useOnline((s) => s.liveRooms);
  const me = useOnline((s) => s.me);
  const [code, setCode] = useState('');
  const [problem, setProblem] = useState<string | null>(null);
  const others = rooms.filter((r) => r.id !== room?.id);
  const start = async () => {
    const name = me ? t('online_room_default', memberName(me)) : t('online_rooms');
    if (await useOnline.getState().createRoom(name)) push({ name: 'onlineRoom' });
  };
  const join = async (c: string) => {
    setProblem(null);
    if (await useOnline.getState().joinRoom(c)) push({ name: 'onlineRoom' }); else setProblem(t('online_room_not_found'));
  };
  return (
    <section>
      <SectionTitle title={t('online_rooms')} />
      <div className="page-pad col" style={{ gap: 10 }}>
        {room && <RoomCard name={room.name} host={memberName(room.members.find((m) => m.host) ?? { username: '' })} track={room.track} listeners={room.members.length} live color={5} onClick={() => push({ name: 'onlineRoom' })} />}
        {others.map((r) => <RoomCard key={r.id} name={r.name} host={r.host_name} track={r.track} listeners={r.listeners} live={r.playing} color={r.avatar_color} onClick={() => void join(r.code)} />)}
        {!room && !others.length && <div className="subhead secondary">{t('online_rooms_empty')}</div>}
        <div className="row" style={{ gap: 8 }}>
          <button className="btn btn-accent" onClick={() => void start()}><Icon name="plus" size={17} />{t('online_room_new')}</button>
          <input className="field mono-digits" inputMode="numeric" maxLength={6} placeholder={t('share_code_placeholder')} value={code} onChange={(e) => setCode(e.target.value)} style={{ width: 130 }} />
          <button className="btn" disabled={code.replace(/\D/g, '').length !== 6} onClick={() => void join(code)}>{t('online_join')}</button>
        </div>
        {problem && <div className="footnote" style={{ color: '#ff3b30' }}>{problem}</div>}
      </div>
    </section>
  );
}

function RoomCard({ name, host, track, listeners, live, color, onClick }: { name: string; host: string; track?: Track | null; listeners: number; live: boolean; color: number; onClick: () => void }) {
  return (
    <button className="press row" onClick={onClick} style={{ ...surface, padding: 12, gap: 14, textAlign: 'left', width: '100%' }}>
      <TrackCover track={track} size={64} radius={12} />
      <span className="grow col" style={{ gap: 3, minWidth: 0 }}>
        <span className="row" style={{ gap: 6 }}>
          {live && <span className="pill" style={{ background: '#ff3b30', color: '#fff', height: 20, fontSize: 10.5, fontWeight: 800 }}>{t('online_live')}</span>}
          <span className="headline truncate">{name}</span>
        </span>
        <span className="subhead secondary truncate">{track ? `${track.t} · ${track.a}` : t('online_nothing_playing')}</span>
        <span className="caption secondary truncate" style={{ color: colorFor(color) }}>{t('online_room_people', listeners, host)}</span>
      </span>
      <Icon name="chevron.right" size={16} className="tertiary" weight={2.6} />
    </button>
  );
}

export function OnlineRoomView() {
  useLanguage();
  const s = useOnline();
  const player = usePlayer();
  const [message, setMessage] = useState('');
  const [picking, setPicking] = useState<'play' | 'queue' | 'playlist' | null>(null);
  const room = s.room;
  const host = !!room && room.host === s.session?.userId;
  const control = canControlRoom(s);
  useEffect(() => { if (!room) useUI.getState().pop(); }, [!room]);
  if (!room) return <Page title={t('online_rooms')} back><div className="center" style={{ padding: 60 }}><Spinner /></div></Page>;

  const leave = async () => {
    const ok = await confirm({ title: t(host ? 'online_room_close' : 'online_room_leave'), message: host ? t('online_room_close_message') : undefined, confirm: t(host ? 'online_room_close' : 'online_room_leave'), destructive: true });
    if (ok) await s.leaveRoom();
  };
  const send = () => { const text = message; setMessage(''); void s.sendMessage(text); };

  return (
    <Page title={room.name} back trailing={<GlassIconButton icon="rectangle.portrait.and.arrow.right" label={t(host ? 'online_room_close' : 'online_room_leave')} onClick={() => void leave()} />}>
      <div className="page-pad col" style={{ gap: 22, paddingBottom: 30 }}>
        <div className="row" style={{ gap: 8, flexWrap: 'wrap' }}>
          <span className="pill" style={{ background: '#ff3b30', color: '#fff' }}><Icon name="dot.radiowaves.left.and.right" size={13} />{t('online_live')}</span>
          <span className="grow" />
          <button className="btn btn-small mono-digits" onClick={() => void copy(room.code)}><Icon name="number" size={15} />{room.code}</button>
          <button className="btn btn-small" onClick={() => void copy(t('online_room_invite_text', room.name, room.code))}><Icon name="square.and.arrow.up" size={15} /></button>
        </div>
        <div className="row no-scrollbar" style={{ gap: 14, overflowX: 'auto' }}>
          {room.members.map((m) => (
            <div key={m.id} className="col center" style={{ gap: 4, width: 60 }}>
              <span style={{ position: 'relative' }}>
                <Avatar name={memberName(m)} color={m.avatar_color} url={m.avatar_url} size={46} online />
                {m.host && <span style={{ position: 'absolute', top: -6, right: -4, color: '#FFD60A' }}><Icon name="crown.fill" size={14} /></span>}
              </span>
              <span className="caption2 truncate" style={{ maxWidth: 60 }}>{memberName(m)}</span>
            </div>
          ))}
        </div>

        <div className="col center" style={{ ...surface, borderRadius: 28, padding: '20px 16px', gap: 12, textAlign: 'center' }}>
          <TrackCover track={room.track} size={220} radius={22} />
          <div className="col" style={{ gap: 3 }}>
            <span className="title3 truncate">{room.track?.t ?? t('online_nothing_playing')}</span>
            {room.track && <span className="subhead secondary truncate">{room.track.a}</span>}
          </div>
          {host ? (
            <>
              <RoomControls playing={player.playing} disabled={!player.current()}
                onPrevious={() => player.previous()} onToggle={() => player.toggle()}
                onNext={() => { const song = room.queue.map((q) => localSong(q)).find(Boolean); if (song) s.playInRoom(song); else player.next(true); }} />
              <div className="row" style={{ gap: 8, flexWrap: 'wrap', justifyContent: 'center' }}>
                <button className="btn btn-small" onClick={() => setPicking('play')}><Icon name="music.note" size={15} />{t('online_room_pick')}</button>
                <button className="btn btn-small" onClick={() => setPicking('playlist')}><Icon name="music.note.list" size={15} />{t('online_room_play_playlist')}</button>
              </div>
              {s.roomStreamError && <span className="footnote" style={{ color: '#ff3b30' }}>{s.roomStreamError}</span>}
              <span className="caption secondary">{t('online_room_host_footer')}</span>
            </>
          ) : (
            <>
              {s.roomStreaming ? (
                <span className="caption secondary row" style={{ gap: 8 }}><Spinner size={14} />{t('online_room_streaming')}</span>
              ) : s.roomMissing ? (
                <>
                  <span className="subhead secondary">{t('online_room_missing')}</span>
                  <button className="btn btn-accent" onClick={() => void downloadTracks([s.roomMissing!])}><Icon name="arrow.down.circle.fill" size={17} />{t('fetchurlviews_download')}</button>
                </>
              ) : (
                <span className="caption secondary row" style={{ gap: 6 }}><Icon name={room.playing ? 'waveform' : 'pause.fill'} size={14} />{t(room.playing ? 'online_room_synced' : 'online_room_paused')}</span>
              )}
              {control && (
                <RoomControls playing={room.playing} disabled={!room.track}
                  onPrevious={() => void s.roomControl('previous')} onToggle={() => void s.roomControl(room.playing ? 'pause' : 'play')}
                  onNext={() => void s.roomControl('next')} />
              )}
            </>
          )}
        </div>

        {host && (
          <Group footer={t('online_room_members_control_detail')}>
            <Cell icon="hand.raised.fill" color="#5E5CE6" title={t('online_room_members_control')}>
              <Toggle on={!!room.members_control} label={t('online_room_members_control')} onChange={(on) => void s.setMembersControl(on)} />
            </Cell>
          </Group>
        )}

        <div className="col" style={{ gap: 10 }}>
          <div className="row"><h2 className="title2 grow">{t('online_room_queue')}</h2><button className="icon-btn" aria-label={t('online_room_queue_add')} onClick={() => setPicking('queue')}><Icon name="plus.circle.fill" size={26} style={{ color: 'var(--accent)' }} /></button></div>
          {room.queue.length === 0 ? <div className="subhead secondary">{t('online_room_queue_empty')}</div> : (
            <Group>{room.queue.map((q, i) => {
              const song = localSong(q);
              const by = room.members.find((m) => m.id === q.by);
              return (
                <div key={i} className="cell" style={{ ['--inset' as any]: '72px' }}>
                  <TrackCover track={q} size={44} radius={7} />
                  <span className="grow col" style={{ gap: 2, minWidth: 0 }}><span className="truncate">{q.t}</span><span className="caption secondary truncate">{q.a}</span></span>
                  {by && <Avatar name={memberName(by)} color={by.avatar_color} url={by.avatar_url} size={22} />}
                  {host && song && <button className="btn btn-small" onClick={() => s.playInRoom(song)}><Icon name="play.fill" size={13} /></button>}
                  {!song && <button className="btn btn-small" aria-label={t('fetchurlviews_download')} onClick={() => void downloadTracks([q])}><Icon name="arrow.down.circle" size={15} /></button>}
                </div>
              );
            })}</Group>
          )}
        </div>

        <div className="col" style={{ gap: 10 }}>
          <h2 className="title2">{t('online_room_chat')}</h2>
          {room.messages.length === 0 && <div className="subhead secondary">{t('online_room_chat_empty')}</div>}
          {room.messages.map((m) => {
            const mine = m.user_id === s.session?.userId;
            return (
              <div key={m.id} className="row" style={{ gap: 8, alignItems: 'flex-end', justifyContent: mine ? 'flex-end' : 'flex-start' }}>
                {!mine && <Avatar name={m.name} color={m.avatar_color} url={m.avatar_url} size={28} />}
                <div className="col" style={{ maxWidth: '75%', padding: '8px 12px', borderRadius: 16, gap: 2, background: mine ? 'var(--accent)' : 'var(--card)', color: mine ? 'var(--on-accent)' : 'var(--text)', boxShadow: mine ? undefined : 'inset 0 0 0 0.5px var(--separator)' }}>
                  {!mine && <span className="caption2" style={{ fontWeight: 700, color: colorFor(m.avatar_color) }}>{m.name}</span>}
                  <span className="subhead" style={{ whiteSpace: 'pre-wrap', wordBreak: 'break-word' }}>{m.body}</span>
                </div>
              </div>
            );
          })}
          <div className="row" style={{ gap: 8 }}>
            <input className="field grow" placeholder={t('online_room_message')} value={message} maxLength={500} onChange={(e) => setMessage(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter' && message.trim()) send(); }} />
            <button className="icon-btn" style={{ background: 'var(--accent)', color: 'var(--on-accent)' }} aria-label={t('online_send')} disabled={!message.trim()} onClick={send}><Icon name="paperplane.fill" size={18} /></button>
          </div>
        </div>
      </div>
      {picking === 'playlist' && <PlaylistPicker onClose={() => setPicking(null)} onPick={(id, shuffled) => { s.playPlaylistInRoom(id, shuffled); setPicking(null); }} />}
      {(picking === 'play' || picking === 'queue') && <SongPicker title={t(picking === 'play' ? 'online_room_pick' : 'online_room_queue_add')} onClose={() => setPicking(null)} onPick={(song) => { if (picking === 'play') s.playInRoom(song); else void s.queueInRoom(song); setPicking(null); }} />}
    </Page>
  );
}

function RoomControls({ playing, disabled, onPrevious, onToggle, onNext }: { playing: boolean; disabled?: boolean; onPrevious: () => void; onToggle: () => void; onNext: () => void }) {
  return (
    <div className="row" style={{ gap: 24 }}>
      <button className="icon-btn" aria-label={t('online_room_previous')} disabled={disabled} onClick={onPrevious}><Icon name="backward.fill" size={24} /></button>
      <button className="icon-btn" style={{ width: 60, height: 60, background: 'var(--accent)', color: 'var(--on-accent)' }} aria-label={t(playing ? 'home_pause' : 'home_play')} disabled={disabled} onClick={onToggle}>
        <Icon name={playing ? 'pause.fill' : 'play.fill'} size={26} />
      </button>
      <button className="icon-btn" aria-label={t('online_room_next')} disabled={disabled} onClick={onNext}><Icon name="forward.fill" size={24} /></button>
    </div>
  );
}

/** Picks a playlist for the room, in a dialog over the page. */
function PlaylistPicker({ onPick, onClose }: { onPick: (id: string, shuffled: boolean) => void; onClose: () => void }) {
  const lib = useLibrary();
  const [shuffled, setShuffled] = useState(false);
  const lists = lib.playlists.map((p) => ({ p, songs: playlistSongs(lib, p).filter((x) => !x.podcastEpisodeID) })).filter((x) => x.songs.length);
  return (
    <>
      <div className="sheet-backdrop" onClick={onClose} />
      <div className="sheet medium" role="dialog" aria-modal>
        <div className="sheet-header">
          <button className="icon-btn" style={{ background: 'var(--fill-2)' }} aria-label={t('action_close')} onClick={onClose}><Icon name="xmark" size={17} weight={2.6} /></button>
          <span className="sheet-title truncate">{t('online_room_play_playlist')}</span>
          <span style={{ width: 44 }} />
        </div>
        <div className="sheet-body col" style={{ gap: 10 }}>
          <Group>
            <Cell icon="shuffle" color="#FF9500" title={t('online_room_shuffle')}><Toggle on={shuffled} label={t('online_room_shuffle')} onChange={setShuffled} /></Cell>
          </Group>
          {lists.length === 0 ? <div className="subhead secondary">{t('online_room_no_playlists')}</div> : (
            <Group>{lists.map(({ p, songs }) => (
              <button key={p.id} className="cell" style={{ ['--inset' as any]: '72px' }} onClick={() => onPick(p.id, shuffled)}>
                <PlaylistArtwork cover={p.cover} songs={songs} size={44} radius={7} />
                <span className="grow col" style={{ gap: 2, minWidth: 0 }}>
                  <span className="truncate">{p.nameKey ? t(p.nameKey) : p.name}</span>
                  <span className="caption secondary truncate">{t('online_room_playlist_songs', songs.length)}</span>
                </span>
                <Icon name="play.circle.fill" size={24} style={{ color: 'var(--accent)' }} />
              </button>
            ))}</Group>
          )}
        </div>
      </div>
    </>
  );
}

/** Picks one song from the library, in a dialog over the page. */
function SongPicker({ title, onPick, onClose }: { title: string; onPick: (song: Song) => void; onClose: () => void }) {
  const lib = useLibrary();
  const [q, setQ] = useState('');
  const songs = useMemo(() => {
    const all = musicSongs(lib);
    const query = q.trim().toLowerCase();
    const list = query ? all.filter((s) => `${s.title} ${s.artist}`.toLowerCase().includes(query)) : [...all].sort((a, b) => (b.lastPlayed ?? 0) - (a.lastPlayed ?? 0));
    return list.slice(0, 150);
  }, [lib.songs, q]);
  return (
    <>
      <div className="sheet-backdrop" onClick={onClose} />
      <div className="sheet medium" role="dialog" aria-modal>
        <div className="sheet-header">
          <button className="icon-btn" style={{ background: 'var(--fill-2)' }} aria-label={t('action_close')} onClick={onClose}><Icon name="xmark" size={17} weight={2.6} /></button>
          <span className="sheet-title truncate">{title}</span>
          <span style={{ width: 44 }} />
        </div>
        <div className="sheet-body col" style={{ gap: 10 }}>
          <SearchField value={q} onChange={setQ} placeholder={t('tab_search')} autoFocus={!isAndroid} />
          <Group>{songs.map((song) => (
            <button key={song.id} className="cell" style={{ ['--inset' as any]: '72px' }} onClick={() => onPick(song)}>
              <Artwork song={song} size={44} radius={7} />
              <span className="grow col" style={{ gap: 2, minWidth: 0 }}><span className="truncate">{song.title}</span><span className="caption secondary truncate">{song.artist}</span></span>
            </button>
          ))}</Group>
        </div>
      </div>
    </>
  );
}

// MARK: Shared playlists

function SharedSection() {
  const shared = useOnline((s) => s.sharedPlaylists);
  const [code, setCode] = useState('');
  const [problem, setProblem] = useState<string | null>(null);
  const create = async () => {
    const created = await useOnline.getState().createShared(t('online_playlist_default'));
    if (created) push({ name: 'onlineShared', id: created.id });
  };
  const join = async () => {
    setProblem(null);
    if (await useOnline.getState().joinPlaylist(code)) setCode(''); else setProblem(t('online_playlist_not_found'));
  };
  return (
    <section>
      <SectionTitle title={t('online_shared_playlists')} />
      {shared.length === 0
        ? <div className="page-pad subhead secondary" style={{ marginBottom: 10 }}>{t('online_playlists_empty')}</div>
        : <Rail>{shared.map((p) => <SharedCard key={p.id} playlist={p} />)}</Rail>}
      <div className="page-pad col" style={{ gap: 8 }}>
        <div className="row" style={{ gap: 8 }}>
          <button className="btn btn-accent" onClick={() => void create()}><Icon name="plus" size={17} />{t('online_playlist_new')}</button>
          <input className="field mono-digits" maxLength={12} placeholder={t('online_invite_code')} value={code} autoCapitalize="characters" onChange={(e) => setCode(e.target.value)} style={{ width: 150 }} />
          <button className="btn" disabled={code.trim().length < 4} onClick={() => void join()}>{t('online_join')}</button>
        </div>
        {problem && <div className="footnote" style={{ color: '#ff3b30' }}>{problem}</div>}
      </div>
    </section>
  );
}

function linkedSongs(shared: SharedPlaylist): Song[] {
  const lib = useLibrary.getState();
  const local = lib.playlists.find((p) => p.onlineId === shared.id);
  return local ? playlistSongs(lib, local) : [];
}

/** A shared playlist's cover: the owner's picture, this library's cover, or its songs. */
function SharedCover({ playlist, songs, size, radius }: { playlist: SharedPlaylist; songs: Song[]; size: number; radius: number }) {
  const local = useLibrary((s) => s.playlists.find((p) => p.onlineId === playlist.id));
  if (local?.cover && local.cover.kind !== 'songs') return <PlaylistArtwork cover={local.cover} songs={songs} size={size} radius={radius} />;
  if (playlist.cover_url) return <Artwork url={playlist.cover_url} size={size} radius={radius} symbol="music.note.list" />;
  return <Mosaic songs={songs.slice(0, 4)} size={size} radius={radius} />;
}

function SharedCard({ playlist }: { playlist: SharedPlaylist }) {
  useLibrary((s) => s.playlists);
  const songs = linkedSongs(playlist);
  return (
    <button className="press col" style={{ width: 150, gap: 6, textAlign: 'left' }} onClick={() => push({ name: 'onlineShared', id: playlist.id })}>
      <span style={{ position: 'relative' }}>
        <SharedCover playlist={playlist} songs={songs} size={150} radius={16} />
        <span style={{ position: 'absolute', right: 8, bottom: 8, width: 26, height: 26, borderRadius: 13, background: 'var(--accent)', color: 'var(--on-accent)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center' }}><Icon name="person.2.fill" size={14} /></span>
      </span>
      <span className="subhead truncate" style={{ fontWeight: 600 }}>{playlist.name}</span>
      <span className="caption secondary truncate">{t('online_playlist_meta', playlist.tracks, playlist.members.length)}</span>
    </button>
  );
}

export function OnlineSharedView({ id }: { id: string }) {
  useLanguage();
  const s = useOnline();
  useLibrary((x) => x.revision);
  useLibrary((x) => x.playlists);
  const shared = s.sharedPlaylists.find((p) => p.id === id);
  const [tracks, setTracks] = useState<net.SharedTrack[] | null>(null);
  const [settings, setSettings] = useState(false);
  const load = async () => setTracks(await s.tracks(id));
  useEffect(() => { void load(); }, [id]);
  if (!shared) return <Page title={t('online_shared_playlists')} back><Empty icon="music.note.list" title={t('online_playlist_not_found')} /></Page>;
  const owner = shared.owner === s.session?.userId;
  const lib = useLibrary.getState();
  const local = lib.playlists.find((p) => p.onlineId === id);
  const list = (tracks ?? []).map((r) => ({ row: r, track: { t: r.title, a: r.artist, l: r.album, y: r.yt } as Track }));
  const missing = list.filter((x) => !localSong(x.track)).map((x) => x.track);
  const ownerColor = shared.members.find((m) => m.id === shared.owner)?.avatar_color ?? 5;
  const friendsOut = s.friends.filter((f) => !shared.members.some((m) => m.id === f.id));

  const removeTrack = async (row: net.SharedTrack) => {
    const ok = await confirm({ title: t('online_playlist_remove_song'), message: t('online_playlist_remove_song_message', row.title), confirm: t('online_playlist_remove_song'), destructive: true });
    if (!ok) return;
    setTracks((current) => current?.filter((x) => x.id !== row.id) ?? current);
    if (!(await s.removeSharedTrack(id, row))) void load();
  };
  const leave = async () => {
    const ok = await confirm({ title: t(owner ? 'online_playlist_delete' : 'online_playlist_leave'), message: t(owner ? 'online_playlist_delete_message' : 'online_playlist_leave_message'), confirm: t(owner ? 'online_playlist_delete' : 'online_playlist_leave'), destructive: true });
    if (!ok) return;
    await s.leave(shared);
    useUI.getState().pop();
  };

  return (
    <Page title={shared.name} back trailing={owner ? <GlassIconButton icon="gearshape" label={t('online_playlist_settings')} onClick={() => setSettings(true)} /> : undefined}>
      <div className="page-pad col" style={{ gap: 18, paddingBottom: 30 }}>
        <div className="col center" style={{ gap: 10, textAlign: 'center' }}>
          <span style={{ position: 'relative' }}>
            <SharedCover playlist={shared} songs={list.map((x) => localSong(x.track)).filter((x): x is Song => !!x)} size={200} radius={22} />
            <span style={{ position: 'absolute', right: -6, bottom: -6, width: 32, height: 32, borderRadius: 16, background: colorFor(ownerColor), color: '#fff', display: 'inline-flex', alignItems: 'center', justifyContent: 'center' }}><Icon name="person.2.fill" size={16} /></span>
          </span>
          <span className="title2">{shared.name}</span>
          {shared.description && <span className="subhead" style={{ maxWidth: 520, whiteSpace: 'pre-wrap' }}>{shared.description}</span>}
          <span className="subhead secondary">{t('online_playlist_by', shared.owner_name)}</span>
          <span className="row" style={{ gap: 0 }}>{shared.members.slice(0, 8).map((m, i) => <span key={m.id} style={{ marginLeft: i ? -10 : 0, borderRadius: '50%', boxShadow: '0 0 0 2px var(--bg-solid)' }}><Avatar name={memberName(m)} color={m.avatar_color} url={m.avatar_url} size={32} /></span>)}</span>
          <span className="caption secondary">{t('online_playlist_meta', list.length, shared.members.length)}</span>
        </div>
        <div className="row" style={{ gap: 8, flexWrap: 'wrap', justifyContent: 'center' }}>
          {local && <button className="btn btn-accent" onClick={() => { const songs = playlistSongs(useLibrary.getState(), local); if (songs.length) usePlayer.getState().playSongs(songs, 0); }}><Icon name="play.fill" size={15} />{t('home_play')}</button>}
          <button className="btn mono-digits" onClick={() => void copy(shared.invite_code)}><Icon name="number" size={15} />{shared.invite_code}</button>
          <button className="btn" onClick={() => void copy(t('online_playlist_invite_text', shared.name, shared.invite_code))}><Icon name="square.and.arrow.up" size={15} /></button>
          {missing.length > 0 && <button className="btn" onClick={() => void downloadTracks(missing, local?.id)}><Icon name="arrow.down.circle" size={15} />{t('online_download_missing', missing.length)}</button>}
          {local && <button className="btn" onClick={() => push({ name: 'playlist', id: local.id })}><Icon name="music.note.list" size={15} />{t('online_playlist_open_library')}</button>}
        </div>
        <div className="caption secondary" style={{ textAlign: 'center' }}>{t('online_playlist_sync_footer')}</div>
        {friendsOut.length > 0 && (
          <Group title={t('online_invite_friend')}>
            {friendsOut.map((f) => (
              <div key={f.id} className="cell" style={{ ['--inset' as any]: '64px' }}>
                <Avatar name={memberName(f)} color={f.avatar_color} url={f.avatar_url} size={36} online={isOnline(f)} />
                <span className="grow truncate">{memberName(f)}</span>
                <button className="btn btn-small btn-accent" onClick={() => void s.invite(f.id, shared.id)}>{t('online_invite')}</button>
              </div>
            ))}
          </Group>
        )}
        {tracks === null ? <div className="center" style={{ padding: 30 }}><Spinner /></div> : list.length === 0 ? (
          <div className="subhead secondary" style={{ textAlign: 'center' }}>{t('online_playlist_empty')}</div>
        ) : (
          <Group>{list.map(({ row, track }) => {
            const song = localSong(track);
            const by = shared.members.find((m) => m.id === row.added_by);
            return (
              <div key={row.id} className="cell" role="button" tabIndex={0} style={{ ['--inset' as any]: '74px', cursor: 'pointer' }} onClick={() => playOrDownload(track)}
                onKeyDown={(e) => { if (e.key === 'Enter') playOrDownload(track); }}>
                <TrackCover track={track} size={46} radius={7} />
                <span className="grow col" style={{ gap: 2, minWidth: 0 }}><span className="truncate">{track.t}</span><span className="caption secondary truncate">{track.a}</span></span>
                {by && <Avatar name={memberName(by)} color={by.avatar_color} url={by.avatar_url} size={22} />}
                <span style={{ color: song ? '#34c759' : 'var(--accent)' }}><Icon name={song ? 'checkmark.circle.fill' : 'arrow.down.circle'} size={20} /></span>
                <button className="icon-btn" aria-label={t('online_playlist_remove_song')} title={t('online_playlist_remove_song')} style={{ color: '#ff3b30' }}
                  onClick={(e) => { e.stopPropagation(); void removeTrack(row); }}>
                  <Icon name="minus.circle.fill" size={20} />
                </button>
              </div>
            );
          })}</Group>
        )}
        <button className="btn btn-destructive" onClick={() => void leave()}><Icon name={owner ? 'trash' : 'rectangle.portrait.and.arrow.right'} size={16} />{t(owner ? 'online_playlist_delete' : 'online_playlist_leave')}</button>
      </div>
      {settings && owner && <SharedSettings shared={shared} songs={list.map((x) => localSong(x.track)).filter((x): x is Song => !!x)} onClose={() => setSettings(false)} />}
    </Page>
  );
}

/** The owner's settings: cover, name, description and who is in. */
function SharedSettings({ shared, songs, onClose }: { shared: SharedPlaylist; songs: Song[]; onClose: () => void }) {
  const s = useOnline();
  const [name, setName] = useState(shared.name);
  const [description, setDescription] = useState(shared.description ?? '');
  const [busy, setBusy] = useState(false);
  const me = s.session?.userId;
  const members = shared.members.filter((m) => m.id !== shared.owner);
  const friendsOut = s.friends.filter((f) => !shared.members.some((m) => m.id === f.id));
  const local = useLibrary((x) => x.playlists.find((p) => p.onlineId === shared.id));
  const hasCover = !!shared.cover_url || (!!local?.cover && local.cover.kind !== 'songs');

  const chooseCover = async () => {
    const image = await pickImage();
    if (!image) return;
    setBusy(true);
    try { await s.setSharedCover(shared.id, image); } finally { setBusy(false); }
  };
  const removeCover = async () => { setBusy(true); try { await s.setSharedCover(shared.id, null); } finally { setBusy(false); } };
  const save = async () => {
    if (name.trim() !== shared.name || description.trim() !== (shared.description ?? '')) {
      setBusy(true);
      const ok = await s.updateShared(shared.id, name, description).finally(() => setBusy(false));
      if (!ok) return;
    }
    onClose();
  };
  const remove = async (user: string, label: string) => {
    const ok = await confirm({ title: t('online_playlist_remove_member_title', label), confirm: t('online_playlist_remove_member'), destructive: true });
    if (ok) await s.removeMember(user, shared.id);
  };

  return (
    <>
      <div className="sheet-backdrop" onClick={onClose} />
      <div className="sheet medium" role="dialog" aria-modal>
        <div className="sheet-header">
          <button className="icon-btn" style={{ background: 'var(--fill-2)' }} aria-label={t('action_close')} onClick={onClose}><Icon name="xmark" size={17} weight={2.6} /></button>
          <span className="sheet-title truncate">{t('online_playlist_settings')}</span>
          <button className="btn btn-small btn-accent" disabled={busy || !name.trim()} onClick={() => void save()}>{busy ? <Spinner size={14} /> : t('action_done')}</button>
        </div>
        <div className="sheet-body col" style={{ gap: 16 }}>
          <div className="col center" style={{ gap: 10 }}>
            <SharedCover playlist={shared} songs={songs} size={150} radius={18} />
            <div className="row" style={{ gap: 8 }}>
              <button className="btn btn-small" disabled={busy} onClick={() => void chooseCover()}><Icon name="photo" size={15} />{t('online_cover_choose')}</button>
              {hasCover && <button className="btn btn-small btn-destructive" disabled={busy} onClick={() => void removeCover()}><Icon name="trash" size={15} />{t('online_cover_remove')}</button>}
            </div>
            <span className="caption secondary" style={{ textAlign: 'center' }}>{t('online_cover_footer')}</span>
          </div>
          <Group title={t('online_playlist_details')}>
            <div className="cell"><input className="field grow" style={{ background: 'transparent' }} placeholder={t('playlist_name_placeholder')} value={name} maxLength={100} onChange={(e) => setName(e.target.value)} /></div>
            <div className="cell"><textarea className="field grow" style={{ background: 'transparent' }} rows={3} maxLength={300} placeholder={t('online_playlist_description')} value={description} onChange={(e) => setDescription(e.target.value)} /></div>
          </Group>
          <Group title={t('online_playlist_members_count', shared.members.length)}>
            {shared.members.filter((m) => m.id === shared.owner).map((m) => (
              <div key={m.id} className="cell" style={{ ['--inset' as any]: '64px' }}>
                <Avatar name={memberName(m)} color={m.avatar_color} url={m.avatar_url} size={36} />
                <span className="grow truncate">{memberName(m)}</span>
                <span className="caption secondary">{t('online_playlist_owner')}</span>
              </div>
            ))}
            {members.map((m) => (
              <div key={m.id} className="cell" style={{ ['--inset' as any]: '64px' }}>
                <Avatar name={memberName(m)} color={m.avatar_color} url={m.avatar_url} size={36} />
                <span className="grow col" style={{ minWidth: 0, gap: 1 }}><span className="truncate">{memberName(m)}</span><span className="caption secondary truncate">@{m.username}</span></span>
                {m.id !== me && <button className="btn btn-small btn-destructive" aria-label={t('online_playlist_remove_member')} onClick={() => void remove(m.id, memberName(m))}><Icon name="person.badge.minus" size={15} /></button>}
              </div>
            ))}
          </Group>
          {friendsOut.length > 0 && (
            <Group title={t('online_invite_friend')}>
              {friendsOut.map((f) => (
                <div key={f.id} className="cell" style={{ ['--inset' as any]: '64px' }}>
                  <Avatar name={memberName(f)} color={f.avatar_color} url={f.avatar_url} size={36} online={isOnline(f)} />
                  <span className="grow truncate">{memberName(f)}</span>
                  <button className="btn btn-small btn-accent" onClick={() => void s.invite(f.id, shared.id)}><Icon name="person.badge.plus" size={15} />{t('online_invite')}</button>
                </div>
              ))}
            </Group>
          )}
        </div>
      </div>
    </>
  );
}

/** Shares a library playlist with friends: this playlist itself, or a copy. */
export function SharePlaylistSheet({ playlistId }: { playlistId: string }) {
  useLanguage();
  const s = useOnline();
  const playlist = useLibrary((x) => x.playlists.find((p) => p.id === playlistId));
  const existing = playlist?.onlineId ? s.sharedPlaylists.find((x) => x.id === playlist.onlineId) : undefined;
  const [shared, setShared] = useState<SharedPlaylist | null>(existing ?? null);
  const [busy, setBusy] = useState(false);
  const [invited, setInvited] = useState<Set<string>>(new Set());
  const go = async (asCopy: boolean) => { setBusy(true); setShared(await s.share(playlistId, asCopy)); setBusy(false); };
  const option = (icon: string, title: string, detail: string, onClick: () => void) => (
    <button className="press row" disabled={busy} onClick={onClick} style={{ ...surface, padding: 14, gap: 14, textAlign: 'left', width: '100%' }}>
      <span style={{ color: 'var(--accent)', width: 34, display: 'inline-flex', justifyContent: 'center' }}><Icon name={icon} size={22} /></span>
      <span className="grow col" style={{ gap: 3 }}><span className="headline">{title}</span><span className="caption secondary">{detail}</span></span>
      <Icon name="chevron.right" size={16} className="tertiary" />
    </button>
  );
  return (
    <SheetFrame title={t('online_share_friends')} medium>
      <div className="sheet-body col" style={{ gap: 12, paddingBottom: 24 }}>
        {!s.session ? <Empty icon="person.2.fill" title={t('online_share_sign_in')} /> : shared ? (
          <>
            <Group title={t('online_invite_code')} footer={t('online_share_done_footer')}>
              <div className="cell"><span className="grow title3 mono-digits">{shared.invite_code}</span>
                <button className="btn btn-small" onClick={() => void copy(shared.invite_code)}><Icon name="doc.on.doc" size={15} /></button>
                <button className="btn btn-small" onClick={() => void copy(t('online_playlist_invite_text', shared.name, shared.invite_code))}><Icon name="square.and.arrow.up" size={15} /></button>
              </div>
            </Group>
            {s.friends.length > 0 && (
              <Group title={t('online_invite_friend')}>
                {s.friends.map((f) => {
                  const member = invited.has(f.id) || shared.members.some((m) => m.id === f.id);
                  return (
                    <div key={f.id} className="cell" style={{ ['--inset' as any]: '64px' }}>
                      <Avatar name={memberName(f)} color={f.avatar_color} url={f.avatar_url} size={36} online={isOnline(f)} />
                      <span className="grow truncate">{memberName(f)}</span>
                      {member ? <span style={{ color: '#34c759' }}><Icon name="checkmark.circle.fill" size={22} /></span>
                        : <button className="btn btn-small btn-accent" onClick={() => { setInvited(new Set([...invited, f.id])); void s.invite(f.id, shared.id); }}>{t('online_invite')}</button>}
                    </div>
                  );
                })}
              </Group>
            )}
          </>
        ) : (
          <>
            <div className="headline" style={{ textAlign: 'center' }}>{playlist ? (playlist.nameKey ? t(playlist.nameKey) : playlist.name) : ''}</div>
            {!playlist?.smart && option('link', t('online_share_this'), t('online_share_this_detail'), () => void go(false))}
            {option('doc.on.doc', t('online_share_copy'), t('online_share_copy_detail'), () => void go(true))}
            {busy && <div className="center"><Spinner /></div>}
            {s.error && !busy && <div className="footnote" style={{ color: '#ff3b30', textAlign: 'center' }}>{s.error}</div>}
          </>
        )}
      </div>
    </SheetFrame>
  );
}

// MARK: Inbox

export function OnlineInboxView() {
  useLanguage();
  const inbox = useOnline((s) => s.inbox);
  useEffect(() => { void useOnline.getState().loadInbox(); }, []);
  return (
    <Page title={t('online_inbox')} back>
      {inbox.length === 0 ? <Empty icon="tray" title={t('online_inbox_empty')} text={t('online_inbox_empty_detail')} /> : (
        <div className="page-pad">
          <Group>{inbox.map((item) => (
            <button key={item.id} className="cell" style={{ ['--inset' as any]: '80px' }} onClick={() => push({ name: 'onlineInboxItem', id: item.id })}
              onContextMenu={(e) => { e.preventDefault(); void useOnline.getState().deleteInbox(item); }}>
              <span style={{ position: 'relative' }}>
                <TrackCover track={item.tracks[0]} size={52} radius={item.kind === 'artist' ? 26 : 9} />
                <span style={{ position: 'absolute', right: -5, bottom: -5, borderRadius: '50%', boxShadow: '0 0 0 2px var(--bg-solid)' }}><Avatar name={item.sender_name} color={item.avatar_color} url={item.avatar_url} size={22} /></span>
              </span>
              <span className="grow col" style={{ gap: 2, minWidth: 0 }}>
                <span className="row truncate" style={{ gap: 6, fontWeight: item.seen ? 400 : 700 }}>{!item.seen && <span style={{ width: 8, height: 8, borderRadius: 4, background: 'var(--accent)', flexShrink: 0 }} />}{item.title}</span>
                <span className="caption secondary truncate">{t('online_inbox_from', item.sender_name)}</span>
                {item.message && <span className="caption secondary truncate" style={{ fontStyle: 'italic' }}>“{item.message}”</span>}
              </span>
              <span className="col" style={{ alignItems: 'flex-end', gap: 4 }}>
                <span className="caption2 tertiary">{relative(item.created_at)}</span>
                <span className="caption2 secondary">{t('online_inbox_kind_' + item.kind)}</span>
              </span>
            </button>
          ))}</Group>
        </div>
      )}
    </Page>
  );
}

export function OnlineInboxItemView({ id }: { id: number }) {
  useLanguage();
  useLibrary((x) => x.revision);
  const item = useOnline((s) => s.inbox.find((x) => x.id === id));
  const [saved, setSaved] = useState(false);
  useEffect(() => { if (item) void useOnline.getState().markSeen(item); }, [item?.id]);
  if (!item) return <Page title={t('online_inbox')} back><Empty icon="tray" title={t('online_inbox_empty')} /></Page>;
  const local = item.tracks.map((x) => localSong(x)).filter((x): x is Song => !!x);
  const missing = item.tracks.filter((x) => !localSong(x));
  return (
    <Page title={item.title} back>
      <div className="page-pad col" style={{ gap: 18, paddingBottom: 30 }}>
        <InboxHeader item={item} />
        <div className="row" style={{ gap: 8, flexWrap: 'wrap', justifyContent: 'center' }}>
          {local.length > 0 && <button className="btn btn-accent" onClick={() => usePlayer.getState().playSongs(local, 0)}><Icon name="play.fill" size={15} />{t('home_play')}</button>}
          {missing.length > 0 && <button className="btn" onClick={() => void downloadTracks(missing)}><Icon name="arrow.down.circle" size={15} />{missing.length === item.tracks.length ? t('fetchurlviews_download') : t('online_download_missing', missing.length)}</button>}
          {(item.kind === 'playlist' || item.kind === 'album') && item.tracks.length > 1 && (
            <button className="btn" disabled={saved} onClick={() => { setSaved(true); void useOnline.getState().saveAsPlaylist(item); }}><Icon name={saved ? 'checkmark' : 'text.badge.plus'} size={15} />{t(saved ? 'online_inbox_saved' : 'online_inbox_save_playlist')}</button>
          )}
        </div>
        {missing.length === 0 && <div className="caption row center" style={{ color: '#34c759', gap: 6 }}><Icon name="checkmark.circle.fill" size={14} />{t('online_inbox_all_here')}</div>}
        <Group>{item.tracks.map((track, i) => {
          const song = localSong(track);
          return (
            <button key={i} className="cell" style={{ ['--inset' as any]: '74px' }} onClick={() => playOrDownload(track)}>
              <TrackCover track={track} size={46} radius={7} />
              <span className="grow col" style={{ gap: 2, minWidth: 0 }}><span className="truncate">{track.t}</span><span className="caption secondary truncate">{track.a}</span></span>
              <span style={{ color: song ? '#34c759' : 'var(--accent)' }}><Icon name={song ? 'checkmark.circle.fill' : 'arrow.down.circle'} size={20} /></span>
            </button>
          );
        })}</Group>
        <button className="btn btn-destructive" onClick={() => { void useOnline.getState().deleteInbox(item); useUI.getState().pop(); }}><Icon name="trash" size={16} />{t('online_inbox_delete')}</button>
      </div>
    </Page>
  );
}

function InboxHeader({ item }: { item: InboxItem }) {
  return (
    <div className="col center" style={{ gap: 10, textAlign: 'center' }}>
      <TrackCover track={item.tracks[0]} size={190} radius={item.kind === 'artist' ? 95 : 22} />
      <span className="caption secondary" style={{ fontWeight: 600 }}>{t('online_inbox_kind_' + item.kind)}</span>
      <span className="title2">{item.title}</span>
      {item.subtitle && <span className="subhead secondary">{item.subtitle}</span>}
      <span className="row" style={{ gap: 8 }}><Avatar name={item.sender_name} color={item.avatar_color} url={item.avatar_url} size={26} /><span className="subhead">{t('online_inbox_from', item.sender_name)}</span><span className="subhead tertiary">· {relative(item.created_at)}</span></span>
      {item.message && <span className="body" style={{ padding: '10px 16px', borderRadius: 16, background: `color-mix(in srgb, ${colorFor(item.avatar_color)} 18%, transparent)` }}>{item.message}</span>}
    </div>
  );
}

export function SendToFriendsSheet({ subject }: { subject: ShareSubject }) {
  useLanguage();
  const s = useOnline();
  const [resolved] = useState(() => resolveSubject(subject));
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [message, setMessage] = useState('');
  const [busy, setBusy] = useState(false);
  const [sent, setSent] = useState(false);
  useEffect(() => { if (s.session && !s.friends.length) void s.refresh(); }, []);
  const send = async () => { setBusy(true); const ok = await s.deliver(subject, [...selected], message); setBusy(false); if (ok) setSent(true); };
  return (
    <SheetFrame title={t('online_send_to_friends')} medium onDone={!sent && s.session && s.friends.length ? async () => { await send(); return false; } : undefined} doneLabel={t('online_send')}>
      <div className="sheet-body col" style={{ gap: 12, paddingBottom: 24 }}>
        {!s.session ? <Empty icon="person.2.fill" title={t('online_share_sign_in')} />
          : sent ? <Empty icon="paperplane.fill" title={t('online_send_done')} />
          : !s.friends.length ? <Empty icon="person.badge.plus" title={t('online_send_no_friends')} /> : (
          <>
            <div className="row" style={{ ...surface, padding: 12, gap: 12 }}>
              <Artwork song={resolved.cover ?? resolved.songs[0]} size={50} radius={9} />
              <span className="grow col" style={{ gap: 2, minWidth: 0 }}>
                <span className="headline truncate">{resolved.name || resolved.songs[0]?.title}</span>
                <span className="caption secondary truncate">{resolved.subtitle ?? t('online_inbox_kind_' + resolved.kind)}{resolved.songs.length > 1 ? ` · ${t('online_notification_songs', resolved.songs.length)}` : ''}</span>
              </span>
            </div>
            <textarea className="field" rows={2} maxLength={300} placeholder={t('online_send_message')} value={message} onChange={(e) => setMessage(e.target.value)} />
            <Group title={t('online_friends')} footer={s.error && !busy ? <span style={{ color: '#ff3b30' }}>{s.error}</span> : t('online_send_footer')}>
              {s.friends.map((f) => {
                const on = selected.has(f.id);
                return (
                  <button key={f.id} className="cell" style={{ ['--inset' as any]: '66px' }} onClick={() => { const next = new Set(selected); if (on) next.delete(f.id); else next.add(f.id); setSelected(next); }}>
                    <Avatar name={memberName(f)} color={f.avatar_color} url={f.avatar_url} size={38} online={isOnline(f)} />
                    <span className="grow col" style={{ gap: 1, minWidth: 0 }}><span className="truncate">{memberName(f)}</span><span className="caption secondary truncate">@{f.username}</span></span>
                    <span style={{ color: on ? 'var(--accent)' : 'var(--text-3)' }}><Icon name={on ? 'checkmark.circle.fill' : 'circle'} size={24} /></span>
                  </button>
                );
              })}
            </Group>
            <button className="btn btn-accent btn-wide" disabled={!selected.size || busy} onClick={() => void send()}>{busy ? <Spinner size={18} /> : <><Icon name="paperplane.fill" size={16} />{t('online_send')}</>}</button>
          </>
        )}
      </div>
    </SheetFrame>
  );
}

// MARK: Friends and profiles

function ProfileHeader({ name, username, bio, color, online, url }: { name: string; username: string; bio?: string; color: number; online?: boolean; url?: string | null }) {
  return (
    <div className="col center" style={{ gap: 8, textAlign: 'center' }}>
      <span style={{ borderRadius: '50%', boxShadow: `0 10px 30px color-mix(in srgb, ${colorFor(color)} 45%, transparent)` }}><Avatar name={name} color={color} size={96} online={online} url={url} /></span>
      <span className="title1">{name}</span>
      <span className="subhead secondary">@{username}</span>
      {bio && <span className="subhead" style={{ maxWidth: 420 }}>{bio}</span>}
    </div>
  );
}

function PinnedRail({ tracks, onRemove }: { tracks: Track[]; onRemove?: (track: Track) => void }) {
  return (
    <section>
      <div className="section-title row" style={{ gap: 8 }}><Icon name="pin.fill" size={20} /><h2 className="title2">{t('online_pinned')}</h2></div>
      <Rail>{tracks.map((track) => (
        <button key={keyOf(track)} className="press col" style={{ width: 130, gap: 5, textAlign: 'left' }} onClick={() => playOrDownload(track)}
          onContextMenu={onRemove ? (e) => { e.preventDefault(); onRemove(track); } : undefined}>
          <TrackCover track={track} size={130} radius={14} />
          <span className="subhead truncate" style={{ fontWeight: 600 }}>{track.t}</span>
          <span className="caption secondary truncate">{track.a}</span>
          {onRemove && <span className="caption2 link-btn" onClick={(e) => { e.stopPropagation(); onRemove(track); }}>{t('online_unpin')}</span>}
        </button>
      ))}</Rail>
    </section>
  );
}

function StatsSection({ person, color }: { person: string; color: number }) {
  const [days, setDays] = useState(7);
  const [stats, setStats] = useState<Stats | null | undefined>(undefined);
  useEffect(() => { setStats(undefined); void useOnline.getState().stats(person, days).then(setStats); }, [person, days]);
  const tint = colorFor(color);
  const tile = (value: string | number, label: string, icon: string) => (
    <div className="col grow" style={{ ...surface, borderRadius: 16, padding: 12, gap: 4, minWidth: 0 }}>
      <span style={{ color: tint }}><Icon name={icon} size={15} /></span>
      <span className="title2 mono-digits truncate">{value}</span>
      <span className="caption secondary truncate">{label}</span>
    </div>
  );
  const card = (title: string, children: ReactNode) => <div className="col" style={{ ...surface, padding: 14, gap: 10 }}><span className="headline">{title}</span>{children}</div>;
  const top = Math.max(1, ...(stats?.days ?? []).map((d) => d.n));
  return (
    <section className="page-pad col" style={{ gap: 12 }}>
      <div className="row"><h2 className="title2 grow">{t('online_stats')}</h2></div>
      <Segmented value={days} onChange={setDays} options={[{ value: 7, label: t('online_week') }, { value: 30, label: t('online_month') }, { value: 365, label: t('online_year') }]} />
      {stats === undefined ? <div className="center" style={{ padding: 20 }}><Spinner /></div> : !stats ? null : (
        <>
          <div className="row" style={{ gap: 10 }}>
            {tile(stats.listens, t('online_stat_listens'), 'play.fill')}
            {tile(Math.round(stats.seconds / 60), t('online_stat_minutes'), 'clock.fill')}
            {tile(stats.artists.length, t('online_stat_artists'), 'music.mic')}
          </div>
          {stats.days.length > 0 && card(t('online_last_14_days'), (
            <div className="row" style={{ gap: 5, height: 70, alignItems: 'flex-end' }}>
              {stats.days.map((d) => <span key={d.d} className="grow" style={{ height: Math.max(4, (70 * d.n) / top), borderRadius: 4, background: `linear-gradient(${tint}, color-mix(in srgb, ${tint} 60%, transparent))` }} title={`${d.d}: ${d.n}`} />)}
            </div>
          ))}
          {stats.artists.length > 0 && card(t('online_top_artists'), stats.artists.slice(0, 5).map((a, i) => (
            <div key={a.a} className="row" style={{ gap: 10 }}><span className="mono-digits secondary" style={{ width: 22, fontWeight: 700 }}>{i + 1}</span><span className="grow truncate">{a.a}</span><span className="caption secondary">{t('online_plays', a.n)}</span></div>
          )))}
          {stats.songs.length > 0 && card(t('online_top_songs'), stats.songs.slice(0, 5).map((x, i) => {
            const track: Track = { t: x.t, a: x.a, l: x.l, y: x.y };
            return (
              <button key={i} className="row press" style={{ gap: 10, textAlign: 'left' }} onClick={() => playOrDownload(track)}>
                <TrackCover track={track} size={38} radius={6} />
                <span className="grow col" style={{ minWidth: 0 }}><span className="subhead truncate">{x.t}</span><span className="caption secondary truncate">{x.a}</span></span>
                <span className="caption secondary">{t('online_plays', x.n)}</span>
              </button>
            );
          }))}
          {stats.genres.length > 0 && card(t('online_top_genres'), <div className="row" style={{ gap: 6, flexWrap: 'wrap' }}>{stats.genres.map((g) => <span key={g.g} className="pill" style={{ background: `color-mix(in srgb, ${tint} 18%, transparent)` }}>{g.g}</span>)}</div>)}
          {stats.recent.length > 0 && card(t('online_recent'), stats.recent.slice(0, 8).map((r, i) => (
            <div key={i} className="row" style={{ gap: 10 }}><span className="grow col" style={{ minWidth: 0 }}><span className="subhead truncate">{r.t}</span><span className="caption secondary truncate">{r.a}</span></span><span className="caption2 tertiary">{relative(r.at)}</span></div>
          )))}
        </>
      )}
    </section>
  );
}

export function OnlineFriendView({ id }: { id: string }) {
  useLanguage();
  const friend = useOnline((s) => s.friends.find((f) => f.id === id));
  if (!friend) return <Page title={t('online_friends')} back><Empty icon="person.2" title={t('online_no_friends')} /></Page>;
  const listening = isListening(friend);
  const remove = async () => {
    const ok = await confirm({ title: t('online_remove_friend'), message: t('online_remove_friend_message', memberName(friend)), confirm: t('online_remove_friend'), destructive: true });
    if (!ok) return;
    await useOnline.getState().respond(friend.id, false);
    useUI.getState().pop();
  };
  return (
    <Page title={memberName(friend)} back large={false}>
      <div className="col" style={{ gap: 24, paddingBottom: 30, paddingTop: 8 }}>
        <ProfileHeader name={memberName(friend)} username={friend.username} bio={friend.bio} color={friend.avatar_color} url={friend.avatar_url} online={isOnline(friend)} />
        {friend.track && (
          <div className="page-pad col" style={{ gap: 10 }}>
            <h2 className="title2">{t(listening ? 'online_listening_now' : 'online_last_played')}</h2>
            <div className="row" style={{ ...surface, padding: 12, gap: 14 }}>
              <TrackCover track={friend.track} size={72} radius={12} />
              <span className="grow col" style={{ gap: 3, minWidth: 0 }}>
                {listening && <span className="caption2 row" style={{ gap: 4, color: 'var(--accent)', fontWeight: 800 }}><Icon name="waveform" size={12} />{t('online_live')}</span>}
                <span className="headline truncate">{friend.track.t}</span>
                <span className="subhead secondary truncate">{friend.track.a}</span>
                {!listening && <span className="caption tertiary">{relative(friend.activity_at)}</span>}
              </span>
              <button className="icon-btn" style={{ color: 'var(--accent)' }} aria-label={t(localSong(friend.track) ? 'home_play' : 'fetchurlviews_download')} onClick={() => playOrDownload(friend.track!)}>
                <Icon name={localSong(friend.track) ? 'play.circle.fill' : 'arrow.down.circle.fill'} size={34} />
              </button>
            </div>
          </div>
        )}
        {friend.pinned?.length > 0 && <PinnedRail tracks={friend.pinned} />}
        <StatsSection person={friend.id} color={friend.avatar_color} />
        <div className="page-pad"><button className="btn btn-destructive btn-wide" onClick={() => void remove()}><Icon name="person.badge.minus" size={16} />{t('online_remove_friend')}</button></div>
      </div>
    </Page>
  );
}

export function OnlineAddFriendView() {
  useLanguage();
  const s = useOnline();
  const [q, setQ] = useState('');
  const [results, setResults] = useState<net.UserResult[]>([]);
  const [searching, setSearching] = useState(false);
  useEffect(() => {
    const query = q.trim();
    if (query.length < 2) { setResults([]); return; }
    setSearching(true);
    const timer = window.setTimeout(async () => { setResults(await s.search(query)); setSearching(false); }, 350);
    return () => window.clearTimeout(timer);
  }, [q]);
  const incoming = s.requests.filter((r) => r.incoming);
  const outgoing = s.requests.filter((r) => !r.incoming);
  const status = (u: net.UserResult) => {
    if (u.status === 'friend') return <span className="caption row" style={{ color: '#34c759', gap: 4, fontWeight: 600 }}><Icon name="checkmark" size={13} />{t('online_friends_badge')}</span>;
    if (u.status === 'sent') return <span className="caption secondary">{t('online_requested')}</span>;
    return <button className="btn btn-small btn-accent" onClick={async () => { const next = await s.addFriend(u.id); setResults(results.map((x) => (x.id === u.id ? { ...x, status: next ?? 'sent' } : x))); }}>{t(u.status === 'received' ? 'online_accept' : 'online_add')}</button>;
  };
  return (
    <Page title={t('online_add_friend')} back>
      <div className="page-pad col" style={{ gap: 16, paddingBottom: 30 }}>
        <SearchField value={q} onChange={setQ} placeholder={t('online_search_people')} autoFocus={!isAndroid} />
        {s.me && (
          <Group footer={t('online_your_username_footer')}>
            <div className="cell" style={{ ['--inset' as any]: '68px' }}>
              <Avatar name={memberName(s.me)} color={s.me.avatar_color} url={s.me.avatar_url} size={40} />
              <span className="grow col" style={{ gap: 1 }}><span className="caption secondary">{t('online_your_username')}</span><span className="headline">@{s.me.username}</span></span>
              <button className="btn btn-small" onClick={() => void copy(t('online_invite_text', s.me!.username))}><Icon name="square.and.arrow.up" size={15} /></button>
            </div>
          </Group>
        )}
        {incoming.length > 0 && (
          <Group title={t('online_requests')}>{incoming.map((r) => (
            <div key={r.id} className="cell" style={{ ['--inset' as any]: '68px' }}>
              <Avatar name={memberName(r)} color={r.avatar_color} url={r.avatar_url} size={40} />
              <span className="grow col" style={{ gap: 1, minWidth: 0 }}><span className="truncate" style={{ fontWeight: 600 }}>{memberName(r)}</span><span className="caption secondary">@{r.username}</span></span>
              <button className="btn btn-small" aria-label={t('online_decline')} onClick={() => void s.respond(r.id, false)}><Icon name="xmark" size={14} /></button>
              <button className="btn btn-small btn-accent" aria-label={t('online_accept')} onClick={() => void s.respond(r.id, true)}><Icon name="checkmark" size={14} /></button>
            </div>
          ))}</Group>
        )}
        {(results.length > 0 || searching) && (
          <Group title={t('online_search_results')}>
            {searching && !results.length && <div className="cell"><Spinner /></div>}
            {results.map((u) => (
              <div key={u.id} className="cell" style={{ ['--inset' as any]: '68px' }}>
                <Avatar name={memberName(u)} color={u.avatar_color} url={u.avatar_url} size={40} />
                <span className="grow col" style={{ gap: 1, minWidth: 0 }}><span className="truncate" style={{ fontWeight: 600 }}>{memberName(u)}</span><span className="caption secondary">@{u.username}</span></span>
                {status(u)}
              </div>
            ))}
          </Group>
        )}
        {outgoing.length > 0 && (
          <Group title={t('online_sent_requests')}>{outgoing.map((r) => (
            <div key={r.id} className="cell" style={{ ['--inset' as any]: '64px' }}>
              <Avatar name={memberName(r)} color={r.avatar_color} url={r.avatar_url} size={36} />
              <span className="grow truncate">{memberName(r)}</span>
              <button className="link-btn caption" onClick={() => void s.respond(r.id, false)}>{t('action_cancel')}</button>
            </div>
          ))}</Group>
        )}
      </div>
    </Page>
  );
}

export function OnlineProfileView() {
  useLanguage();
  const s = useOnline();
  const me = s.me;
  const [name, setName] = useState(me?.display_name ?? '');
  const [bio, setBio] = useState(me?.bio ?? '');
  const [picking, setPicking] = useState(false);
  const [photoBusy, setPhotoBusy] = useState(false);
  useEffect(() => { setName(me?.display_name ?? ''); setBio(me?.bio ?? ''); }, [me?.id]);
  if (!me || !s.session) return <Page title={t('online_profile')} back><div className="center" style={{ padding: 60 }}><Spinner /></div></Page>;
  const saveText = () => { if (name !== me.display_name || bio !== me.bio) void s.updateProfile({ display_name: name, bio }); };
  const choosePhoto = async () => {
    const image = await pickImage();
    if (!image) return;
    setPhotoBusy(true);
    try { await s.setAvatar(image); } finally { setPhotoBusy(false); }
  };
  const removePhoto = async () => { setPhotoBusy(true); try { await s.setAvatar(null); } finally { setPhotoBusy(false); } };
  const signOut = async () => { if (await confirm({ title: t('online_sign_out'), confirm: t('online_sign_out'), destructive: true })) { s.signOut(); useUI.getState().popToRoot(); } };
  return (
    <Page title={t('online_profile')} back large={false}>
      <div className="col" style={{ gap: 22, paddingBottom: 30, paddingTop: 8 }}>
        <ProfileHeader name={name || me.username} username={me.username} bio={bio} color={me.avatar_color} url={me.avatar_url} />
        <div className="row" style={{ gap: 8, justifyContent: 'center', flexWrap: 'wrap' }}>
          <button className="btn btn-small" disabled={photoBusy} onClick={() => void choosePhoto()}>
            {photoBusy ? <Spinner size={14} /> : <Icon name="photo" size={15} />}{t(me.avatar_url ? 'online_photo_change' : 'online_photo_add')}
          </button>
          {me.avatar_url && <button className="btn btn-small btn-destructive" disabled={photoBusy} onClick={() => void removePhoto()}><Icon name="trash" size={15} />{t('online_photo_remove')}</button>}
        </div>
        <div className="page-pad">
          <Group>
            <div className="cell"><span className="secondary" style={{ minWidth: 90 }}>{t('online_display_name')}</span><input className="field grow" style={{ background: 'transparent', textAlign: 'right' }} placeholder={me.username} value={name} maxLength={40} onChange={(e) => setName(e.target.value)} onBlur={saveText} /></div>
            <div className="cell"><textarea className="field grow" style={{ background: 'transparent' }} rows={2} maxLength={160} placeholder={t('online_bio')} value={bio} onChange={(e) => setBio(e.target.value)} onBlur={saveText} /></div>
            <div className="cell" style={{ gap: 10, flexWrap: 'wrap' }}>
              {net.palette.map((c, i) => (
                <button key={c} aria-label={c} onClick={() => void s.updateProfile({ avatar_color: i })} style={{ width: 30, height: 30, borderRadius: 15, background: c, display: 'inline-flex', alignItems: 'center', justifyContent: 'center', color: '#fff' }}>
                  {i === me.avatar_color && <Icon name="checkmark" size={15} weight={3} />}
                </button>
              ))}
            </div>
            <Cell title={t('online_share_activity')} subtitle={t('online_share_activity_detail')}>
              <Toggle on={me.share_activity !== false} onChange={(v) => void s.updateProfile({ share_activity: v })} label={t('online_share_activity')} />
            </Cell>
          </Group>
        </div>
        <div className="page-pad col" style={{ gap: 6 }}>
          <div className="row"><h2 className="title2 grow row" style={{ gap: 8 }}><Icon name="pin.fill" size={20} />{t('online_pinned')}</h2>
            <button className="icon-btn" disabled={me.pinned.length >= 5} aria-label={t('online_pin_song')} onClick={() => setPicking(true)}><Icon name="plus.circle.fill" size={26} style={{ color: 'var(--accent)' }} /></button>
          </div>
          <span className="caption secondary">{t('online_pinned_footer')}</span>
        </div>
        {me.pinned.length > 0 && <PinnedRail tracks={me.pinned} onRemove={(track) => void s.unpin(track)} />}
        <StatsSection person={s.session.userId} color={me.avatar_color} />
        <div className="page-pad col" style={{ gap: 8 }}>
          <button className="btn btn-destructive btn-wide" onClick={() => void signOut()}><Icon name="rectangle.portrait.and.arrow.right" size={16} />{t('online_sign_out')}</button>
          {s.session.contact && <span className="caption secondary" style={{ textAlign: 'center' }}>{s.session.contact}</span>}
        </div>
      </div>
      {picking && <SongPicker title={t('online_pin_song')} onClose={() => setPicking(false)} onPick={(song) => { setPicking(false); void s.pin(song); }} />}
    </Page>
  );
}

export function OnlineLeaderboardView() {
  useLanguage();
  const board = useOnline((s) => s.leaderboard);
  const [days, setDays] = useState(7);
  useEffect(() => { void useOnline.getState().loadLeaderboard(days); }, [days]);
  return (
    <Page title={t('online_leaderboard')} back>
      <div className="page-pad col" style={{ gap: 14, paddingBottom: 30 }}>
        <Segmented value={days} onChange={setDays} options={[{ value: 7, label: t('online_week') }, { value: 30, label: t('online_month') }, { value: 365, label: t('online_year') }]} />
        <Group footer={t('online_leaderboard_footer')}>{board.map((e, i) => <LeaderboardRow key={e.id} rank={i + 1} entry={e} />)}</Group>
      </div>
    </Page>
  );
}

export function OnlineDiscoveryView() {
  useLanguage();
  const list = useOnline((s) => s.discovery);
  useLibrary((x) => x.revision);
  useEffect(() => { void useOnline.getState().loadDiscovery(); }, []);
  const tracks = list.map((d) => ({ t: d.title, a: d.artist, l: d.album, y: d.yt } as Track));
  return (
    <Page title={t('online_discovery')} back trailing={tracks.length ? <GlassIconButton icon="arrow.down.circle" label={t('share_download_rest')} onClick={() => void downloadTracks(tracks)} /> : undefined}>
      <div className="page-pad col" style={{ gap: 12, paddingBottom: 30 }}>
        <div className="subhead secondary">{t('online_discovery_subtitle')}</div>
        {list.length === 0 ? <Empty icon="sparkles" title={t('online_discovery_empty')} /> : (
          <Group>{list.map((d, i) => (
            <button key={i} className="cell" style={{ ['--inset' as any]: '74px' }} onClick={() => playOrDownload(tracks[i])}>
              <TrackCover track={tracks[i]} size={46} radius={7} />
              <span className="grow col" style={{ gap: 2, minWidth: 0 }}><span className="truncate">{d.title}</span><span className="caption secondary truncate">{d.artist} · {d.friends.join(', ')}</span></span>
              <Icon name="arrow.down.circle" size={20} style={{ color: 'var(--accent)' }} />
            </button>
          ))}</Group>
        )}
      </div>
    </Page>
  );
}

/** The friends button on Home: opens Echo Online, with a badge for requests and inbox. */
export function OnlineHomeButton() {
  const badge = useOnline(onlineBadge);
  return (
    <span style={{ position: 'relative', display: 'inline-flex' }}>
      <GlassIconButton icon="person.2" label={t('online_title')} onClick={() => push({ name: 'online' })} />
      {badge > 0 && <span style={{ position: 'absolute', top: 2, right: 2, width: 10, height: 10, borderRadius: 5, background: '#ff3b30', pointerEvents: 'none' }} />}
    </span>
  );
}
