import { useEffect, useRef, useState } from 'react';
import { t, useLanguage } from '../i18n';
import { api, isAndroid, on, readClipboard, writeClipboard } from '../lib/bridge';
import {
  decodeText, extension, linkFor, payloadFor, qrImage, qrLinkFor, randomCode, resolveSubject, servable, shareText,
  type ShareHost, type SharePayload, type ShareSubject,
} from '../lib/share';
import { importCounts, useShareImport, type ImportTrack } from '../store/share';
import { toast, useUI } from '../store/ui';
import { SheetFrame } from './Sheets';
import { Artwork } from '../components/Artwork';
import { Icon } from '../components/Icon';
import { Group, ProgressRing, Spinner } from '../components/controls';

// Echo Share: the share screen (QR code, code and link) and "Take over" (scan, code, link).

const kindKey = { playlist: 'share_kind_playlist', song: 'share_kind_song', album: 'share_kind_album', artist: 'share_kind_artist' } as const;

async function copy(text: string) {
  try { await writeClipboard(text); toast(t('win_copied'), 'doc.on.doc'); } catch { /* ignore */ }
}

/** The system share sheet on Android; the clipboard elsewhere. */
async function send(text: string) {
  try { await api.share.send(text); } catch { await copy(text); }
}

export function ShareSheet({ subject }: { subject: ShareSubject }) {
  useLanguage();
  const [resolved] = useState(() => resolveSubject(subject));
  const [qr, setQR] = useState<string | null>(null);
  const [link, setLink] = useState<string | null>(null);
  const [code, setCode] = useState<string | null>(null);
  const [host, setHost] = useState<ShareHost | null | undefined>(undefined);
  const [sent, setSent] = useState(0);
  const [partial, setPartial] = useState<number | null>(null);

  useEffect(() => {
    let alive = true;
    let wake: { release(): Promise<void> } | null = null;
    const served = resolved.songs.filter(servable);
    const nextCode = randomCode();
    const off = on('share:sent', (count: number) => setSent(count));
    void (async () => {
      let h: ShareHost | null = null;
      if (served.length) {
        h = await api.share.start(JSON.stringify(payloadFor(resolved, served)), nextCode, served.map((s) => ({
          file: s.file, ext: extension(s.file), artwork: s.artwork ? s.id : undefined,
        }))).catch(() => null);
      }
      if (!alive) { if (h) void api.share.stop().catch(() => {}); return; }
      const payload = payloadFor(resolved, resolved.songs, h ?? undefined);
      const qrLink = await qrLinkFor(payload);
      const full = await linkFor(payload);
      const image = await qrImage(qrLink);
      if (!alive) return;
      const inQR = (await decodeText(qrLink))?.t.length ?? payload.t.length;
      setPartial(inQR < payload.t.length ? inQR : null);
      setHost(h);
      setCode(h ? nextCode : null);
      setLink(full);
      setQR(image);
      // The other phone takes the songs over while this screen stays on.
      try { wake = await (navigator as any).wakeLock?.request('screen'); } catch { /* not available */ }
    })();
    return () => {
      alive = false;
      off();
      void wake?.release().catch(() => {});
      void api.share.stop().catch(() => {});
    };
  }, [resolved]);

  const status = host === undefined ? null
    : host ? (sent ? t('share_sent_count', sent) : t('share_waiting'))
    : t('share_no_wifi');

  return (
    <SheetFrame title={t('share_title')} medium>
      <div className="sheet-body col" style={{ alignItems: 'center', gap: 14, paddingBottom: 24 }}>
        <div className="row gap10" style={{ alignSelf: 'stretch' }}>
          <Artwork song={resolved.cover} size={56} radius={resolved.kind === 'artist' ? 28 : 10} symbol={resolved.kind === 'artist' ? 'person.fill' : 'music.note.list'} />
          <div className="col grow" style={{ minWidth: 0 }}>
            <span className="caption secondary">{t(kindKey[resolved.kind])} · {t('libraryview_songs_count', resolved.songs.length)}</span>
            <span className="headline truncate">{resolved.name}</span>
            {resolved.subtitle && <span className="subhead secondary truncate">{resolved.subtitle}</span>}
          </div>
        </div>

        <div style={{ width: 'min(300px, 76vw)', aspectRatio: '1', borderRadius: 24, background: '#fff', padding: 14, display: 'grid', placeItems: 'center', boxShadow: '0 10px 30px rgba(0,0,0,0.18)' }}>
          {qr ? <img src={qr} alt="" style={{ width: '100%', height: '100%', imageRendering: 'pixelated' }} /> : <Spinner size={30} />}
        </div>

        {code && (
          <div className="col" style={{ alignItems: 'center', gap: 4 }}>
            <span className="mono-digits" style={{ fontSize: 34, fontWeight: 700, letterSpacing: 6 }}>{code.slice(0, 3)} {code.slice(3)}</span>
            <span className="caption secondary" style={{ textAlign: 'center' }}>{t('share_code_label')}</span>
          </div>
        )}
        {status && (
          <span className="row gap8 subhead" style={{ color: host ? 'var(--accent)' : 'var(--text-2)' }}>
            <Icon name={host ? 'wifi' : 'arrow.down.circle'} size={16} />{status}
          </span>
        )}
        {partial !== null && <span className="caption secondary" style={{ textAlign: 'center' }}>{t('share_partial', partial, resolved.songs.length)}</span>}

        <div className="row gap10" style={{ flexWrap: 'wrap', justifyContent: 'center' }}>
          <button className="btn" disabled={!link} onClick={() => link && void send(shareText(resolved, link))}><Icon name="square.and.arrow.up" size={17} />{t('share_send')}</button>
          <button className="btn" disabled={!link} onClick={() => link && void copy(link)}><Icon name="link" size={17} />{t('share_copy_link')}</button>
          {resolved.kind !== 'song' && <button className="btn" onClick={() => void copy(shareText(resolved, link))}><Icon name="list.bullet" size={17} />{t('share_as_text')}</button>}
        </div>
        <p className="caption secondary" style={{ textAlign: 'center', maxWidth: 420, margin: 0 }}>{t('share_qr_footer')}</p>
      </div>
    </SheetFrame>
  );
}

// MARK: Take over

export function ShareReceiveSheet({ payload: initial }: { payload?: SharePayload }) {
  useLanguage();
  const job = useShareImport();
  const [code, setCode] = useState('');
  const [link, setLink] = useState('');
  const [busy, setBusy] = useState<'scan' | 'code' | null>(null);
  const [error, setError] = useState<string | null>(null);
  const opened = useRef(false);

  useEffect(() => {
    if (initial && !opened.current) { opened.current = true; void job.open(initial); }
    else if (!initial && job.phase === 'done') job.reset();
  }, [initial]);

  const show = (payload: SharePayload | null, failure: string) => {
    if (!payload) { setError(t(failure)); return; }
    setError(null);
    void useShareImport.getState().open(payload);
  };

  const scan = async () => {
    setBusy('scan');
    try {
      const value = await api.share.scan();
      if (value) show(await decodeText(value), 'share_not_a_share');
    } catch { setError(t('share_scan_unavailable')); }
    finally { setBusy(null); }
  };

  const find = async () => {
    const digits = code.replace(/\D/g, '');
    if (digits.length !== 6) return;
    setBusy('code');
    try {
      const host = await api.share.find(digits);
      if (!host) { setError(t('share_code_not_found')); return; }
      // The list of a host found by its code comes from the host itself.
      show({ v: 1, k: 'playlist', n: '', c: 0, t: [], h: host }, 'share_code_not_found');
    } catch { setError(t('share_code_not_found')); }
    finally { setBusy(null); }
  };

  const openLink = async (text = link) => {
    if (!text.trim()) return;
    show(await decodeText(text), 'share_not_a_share');
  };


  if (job.payload) return <ShareImport />;

  return (
    <SheetFrame title={t('share_receive_title')} medium>
      <div className="sheet-body col" style={{ gap: 14, paddingBottom: 24 }}>
        <div className="col" style={{ alignItems: 'center', gap: 8, textAlign: 'center', padding: '6px 10px 0' }}>
          <Icon name="qrcode.viewfinder" size={40} className="accent" />
          <span className="subhead secondary" style={{ maxWidth: 380 }}>{t('share_receive_intro')}</span>
        </div>
        {isAndroid && (
          <button className="btn btn-accent" style={{ alignSelf: 'center', minWidth: 220 }} disabled={busy === 'scan'} onClick={() => void scan()}>
            {busy === 'scan' ? <Spinner size={16} /> : <Icon name="qrcode.viewfinder" size={18} />}{t('share_scan')}
          </button>
        )}
        {isAndroid && (
          <Group title={t('share_code_header')} footer={t('share_code_footer')}>
            <div className="cell" style={{ gap: 10 }}>
              <Icon name="key.fill" size={18} className="secondary" />
              <input className="field mono-digits" inputMode="numeric" maxLength={7} placeholder={t('share_code_placeholder')} value={code}
                style={{ background: 'transparent', padding: 0, height: 44, minWidth: 0, flex: 1, fontSize: code ? 20 : 16, letterSpacing: code ? 3 : 0 }}
                onChange={(e) => { setCode(e.target.value.replace(/[^\d ]/g, '')); setError(null); }}
                onKeyDown={(e) => { if (e.key === 'Enter') void find(); }} />
              <button className="btn btn-small btn-accent" disabled={code.replace(/\D/g, '').length !== 6 || busy === 'code'} onClick={() => void find()}>
                {busy === 'code' ? <Spinner size={16} /> : <Icon name="chevron.right" size={16} />}
              </button>
            </div>
          </Group>
        )}
        <Group title={t('fetchurlviews_url')}>
          <div className="cell" style={{ gap: 10 }}>
            <Icon name="link" size={18} className="secondary" />
            <input className="field" placeholder="echo://share?d=…" value={link} spellCheck={false} autoCapitalize="off" autoCorrect="off"
              style={{ background: 'transparent', padding: 0, height: 44, minWidth: 0, flex: 1 }}
              onChange={(e) => { setLink(e.target.value); setError(null); }}
              onKeyDown={(e) => { if (e.key === 'Enter') void openLink(); }} />
            <button className="btn btn-small" onClick={async () => { const text = await readClipboard(); if (text.trim()) { setLink(text.trim()); void openLink(text); } else setError(t('share_paste_empty')); }}>{t('fetchurlviews_paste_url')}</button>
            <button className="btn btn-small btn-accent" disabled={!link.trim()} aria-label={t('share_receive_title')} onClick={() => void openLink()}><Icon name="chevron.right" size={16} /></button>
          </div>
        </Group>
        {error && <p className="subhead" style={{ color: 'var(--red, #ff453a)', textAlign: 'center', margin: 0 }}>{error}</p>}
      </div>
    </SheetFrame>
  );
}

function stateIcon(item: ImportTrack) {
  switch (item.state) {
    case 'inLibrary': case 'received': return <Icon name="checkmark.circle.fill" size={20} style={{ color: 'var(--green, #30d158)' }} />;
    case 'transferring': return <ProgressRing value={item.progress ?? 0} size={22} />;
    case 'queued': return <Icon name="arrow.down.circle.fill" size={20} className="accent" />;
    case 'needsDownload': return <Icon name="arrow.down.circle" size={20} className="secondary" />;
    case 'failed': return <Icon name="exclamationmark.triangle.fill" size={18} style={{ color: '#ff9f0a' }} />;
    default: return <Icon name="circle" size={18} className="secondary" />;
  }
}

function ShareImport() {
  const { payload, phase, address, tracks, playlistId } = useShareImport();
  const ui = useUI.getState();
  if (!payload) return null;
  const counts = importCounts(tracks);
  const name = payload.n || (tracks[0] ? tracks[0].track.t : '');
  const total = Math.max(payload.c, tracks.length);

  const close = () => { useShareImport.getState().reset(); ui.closeSheet(); };
  const downloadRest = async () => {
    const n = await useShareImport.getState().downloadRest();
    if (n) toast(t('fetchurlviews_playlist_added_message', n), 'arrow.down.circle.fill');
  };

  return (
    <SheetFrame title={t('share_receive_title')} medium>
      <div className="sheet-body col" style={{ gap: 12, paddingBottom: 24 }}>
        <div className="col" style={{ gap: 2 }}>
          <span className="pill" style={{ alignSelf: 'flex-start', color: 'var(--accent)', background: 'color-mix(in srgb, var(--accent) 16%, transparent)' }}>{t(kindKey[payload.k])}</span>
          <span className="title3" style={{ marginTop: 6 }}>{name || '…'}</span>
          {payload.s && <span className="subhead secondary">{payload.s}</span>}
          <span className="caption secondary">{t('libraryview_songs_count', total)}</span>
        </div>

        <span className="row gap8 subhead" style={{ color: address ? 'var(--accent)' : 'var(--text-2)' }}>
          {phase === 'connecting' ? <><Spinner size={15} />{t('share_connecting')}</>
            : address ? <><Icon name="wifi" size={16} />{t('share_direct')}</>
            : <><Icon name="arrow.down.circle" size={16} />{t('share_via_fetch')}</>}
        </span>
        {!address && phase !== 'connecting' && tracks.length < payload.c && <span className="caption secondary">{t('share_partial', tracks.length, payload.c)}</span>}

        {phase === 'done' && (
          <span className="subhead">{t('share_result', counts.received, counts.queued + counts.pending, counts.failed)}</span>
        )}

        <div className="row gap10" style={{ flexWrap: 'wrap' }}>
          {(phase === 'ready' || phase === 'connecting') && (
            <button className="btn btn-accent" disabled={phase === 'connecting' || !tracks.length} onClick={() => void useShareImport.getState().start()}>
              <Icon name={payload.k === 'playlist' ? 'music.note.list' : 'plus'} size={17} />{t(payload.k === 'playlist' ? 'share_add_playlist' : 'share_add_library')}
            </button>
          )}
          {phase === 'importing' && <span className="row gap8 subhead secondary"><Spinner size={15} />{counts.received + counts.inLibrary} / {tracks.length}</span>}
          {counts.pending > 0 && phase === 'done' && (
            <button className="btn btn-accent" onClick={() => void downloadRest()}><Icon name="arrow.down.circle" size={17} />{t('share_download_rest', counts.pending)}</button>
          )}
          {phase === 'done' && playlistId && (
            <button className="btn" onClick={() => { close(); ui.push({ name: 'playlist', id: playlistId }); }}><Icon name="music.note.list" size={17} />{name}</button>
          )}
          {phase === 'done' && <button className="btn" onClick={close}>{t('action_done')}</button>}
        </div>

        <Group>
          {tracks.slice(0, 500).map((item, i) => (
            <div key={i} className="cell" style={{ gap: 10, minHeight: 50 }}>
              <span className="caption secondary mono-digits" style={{ width: 24, textAlign: 'right' }}>{i + 1}</span>
              <span className="col grow" style={{ minWidth: 0 }}>
                <span className="truncate" style={{ fontWeight: 600, fontSize: 14 }}>{item.track.t}</span>
                <span className="truncate caption secondary">{item.track.a}</span>
              </span>
              {stateIcon(item)}
            </div>
          ))}
        </Group>
      </div>
    </SheetFrame>
  );
}
