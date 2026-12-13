import { useEffect } from 'react';
import { t, useLanguage } from '../i18n';
import type { Track } from '../lib/online';
import { relativeDate } from '../lib/format';
import { trackKey } from '../lib/share';
import { displayName, isEligible, missingTracks, useAccountPlaylists, type AccountConflict, type AccountIssue } from '../store/accountPlaylists';
import { useLibrary, type Playlist } from '../store/library';
import { useUI } from '../store/ui';
import { SectionTitle } from '../components/Cards';
import { Icon } from '../components/Icon';
import { Cell, Group, Spinner, Toggle, openMenu } from '../components/controls';
import { SheetFrame } from './Sheets';

// "Playlists on all devices" (store/accountPlaylists.ts): the setting in Echo Online, the
// choice for a playlist that exists on the account with other songs, the warning on a
// playlist that is not online, and the songs this device has not downloaded yet.

const warning = '#ff9500';

function reason(issue: AccountIssue, name: string): string {
  switch (issue.kind) {
    case 'conflict': return t('online_account_reason_conflict', name);
    case 'excluded': return t('online_account_reason_excluded');
    case 'failed': return t('online_account_reason_failed', issue.message);
  }
}

/** Echo Online → "Playlists on all devices". */
export function AccountPlaylistsCard() {
  useLanguage();
  const s = useAccountPlaylists();
  const playlists = useLibrary((x) => x.playlists);
  const problems = playlists.filter((p) => isEligible(p) && s.issues[p.id]);
  const status = s.syncing ? t('online_account_playlists_syncing')
    : s.error ? t('online_account_playlists_error')
    : s.lastSync ? t('online_account_playlists_synced', relativeDate(s.lastSync)) : undefined;
  return (
    <section className="page-pad">
      <SectionTitle title={t('online_account_playlists')} />
      <Group footer={t('online_account_playlists_detail')}>
        <Cell icon="icloud" title={t('online_account_playlists')} subtitle={s.enabled ? status : undefined}>
          {s.syncing && <Spinner size={16} />}
          <Toggle on={s.enabled} label={t('online_account_playlists')} onChange={(on) => void s.setEnabled(on)} />
        </Cell>
        {s.enabled && <Cell icon="arrow.clockwise" title={t('online_account_sync_now')} onClick={s.syncing ? undefined : () => void s.sync()} />}
      </Group>
      {s.enabled && s.error && <div className="footnote" style={{ color: '#ff3b30', marginTop: 8 }}>{s.error}</div>}
      {s.enabled && problems.length > 0 && (
        <div style={{ marginTop: 14 }}>
          <Group title={t('online_account_playlists_issues', problems.length)}>
            {problems.map((p) => (
              <Cell key={p.id} icon="exclamationmark.triangle.fill" color={warning} title={displayName(p)} subtitle={reason(s.issues[p.id], displayName(p))}>
                <button className="btn btn-small" onClick={() => void s.retry(p.id)}>{t('online_account_try_again')}</button>
              </Cell>
            ))}
          </Group>
        </div>
      )}
    </section>
  );
}

/** Opens the choice sheet when the sync finds a conflict (from anywhere in the app). */
export function AccountConflictWatcher() {
  const prompt = useAccountPlaylists((s) => s.prompt);
  useEffect(() => {
    if (prompt && !useUI.getState().sheets.some((x) => x.kind === 'onlineAccountConflict')) useUI.getState().openSheet({ kind: 'onlineAccountConflict' });
  }, [prompt?.id]);
  return null;
}

export function AccountConflictSheet() {
  useLanguage();
  const prompt = useAccountPlaylists((s) => s.prompt);
  // Closed without a choice: asked again later; the warning stays on the playlist.
  useEffect(() => () => {
    const s = useAccountPlaylists.getState();
    if (s.prompt) s.decideLater();
  }, []);
  if (!prompt) return <SheetFrame title={t('online_account_conflict_title')} medium><div className="sheet-body" /></SheetFrame>;
  return <ConflictChoices conflict={prompt} />;
}

function ConflictChoices({ conflict }: { conflict: AccountConflict }) {
  const s = useAccountPlaylists.getState();
  const close = () => useUI.getState().closeSheet();
  const option = (icon: string, title: string, detail: string, onClick: () => void, color = 'var(--accent)') => (
    <button className="press row" onClick={onClick}
      style={{ background: 'var(--card)', borderRadius: 18, boxShadow: 'inset 0 0 0 0.5px var(--separator)', padding: 14, gap: 14, textAlign: 'left', width: '100%' }}>
      <span style={{ color, width: 34, display: 'inline-flex', justifyContent: 'center' }}><Icon name={icon} size={22} /></span>
      <span className="grow col" style={{ gap: 3 }}><span className="headline">{title}</span><span className="caption secondary">{detail}</span></span>
    </button>
  );
  return (
    <SheetFrame title={t('online_account_conflict_title')} medium>
      <div className="sheet-body col" style={{ gap: 12, paddingBottom: 24 }}>
        <div className="col" style={{ gap: 6, textAlign: 'center', alignItems: 'center' }}>
          <span style={{ color: warning }}><Icon name="exclamationmark.triangle.fill" size={30} /></span>
          <div className="title3">{conflict.name}</div>
          <div className="subhead secondary">{t('online_account_conflict_message', conflict.name, conflict.onlyHere, conflict.onlyOnline)}</div>
          <div className="caption tertiary">{t('online_account_conflict_device', conflict.remoteDevice || '—', conflict.remoteCount, conflict.localCount)}</div>
        </div>
        {option('arrow.triangle.merge', t('online_account_merge'), t('online_account_merge_detail'), () => { void s.merge(conflict); close(); })}
        {option('doc.on.doc', t('online_account_keep_both'), t('online_account_keep_both_detail'), () => { void s.keepBoth(conflict); close(); })}
        {option('icloud.slash', t('online_account_keep_here'), t('online_account_keep_here_detail'), () => { s.keepHere(conflict); close(); }, warning)}
        <button className="btn" style={{ alignSelf: 'center' }} onClick={() => { s.decideLater(); close(); }}>{t('online_account_later')}</button>
      </div>
    </SheetFrame>
  );
}

/** At the top of a playlist that should be on the account but is not. */
export function AccountIssueBanner({ playlist }: { playlist: Playlist }) {
  useLanguage();
  const issue = useAccountPlaylists((s) => (s.enabled ? s.issues[playlist.id] : undefined));
  if (!issue) return null;
  return (
    <div className="page-pad" style={{ marginBottom: 12 }}>
      <div className="row" style={{ gap: 12, padding: 14, borderRadius: 16, background: `color-mix(in srgb, ${warning} 12%, transparent)`, alignItems: 'flex-start' }}>
        <span style={{ color: warning, paddingTop: 2 }}><Icon name="exclamationmark.triangle.fill" size={20} /></span>
        <span className="grow col" style={{ gap: 3 }}>
          <span className="headline">{t('online_account_not_online')}</span>
          <span className="caption secondary">{reason(issue, displayName(playlist))}</span>
        </span>
        <button className="btn btn-small" onClick={() => void useAccountPlaylists.getState().retry(playlist.id)}>{t('online_account_try_again')}</button>
      </div>
    </div>
  );
}

/** Songs of the account playlist this device has not downloaded, with a download button each and for all. */
export function AccountMissingTracks({ playlist }: { playlist: Playlist }) {
  useLanguage();
  const s = useAccountPlaylists();
  useLibrary((x) => x.revision);
  const missing = missingTracks(playlist);
  if (!missing.length) return null;
  const requested = new Set(s.requested);
  const key = (x: Track) => `${x.t}|${x.a}`;
  const isRequested = (x: Track) => requested.has(trackKey(x.t, x.a));
  const open = missing.filter((x) => !isRequested(x));
  return (
    <div className="page-pad" style={{ marginTop: 18 }}>
      <Group title={
        <span className="row" style={{ gap: 10, justifyContent: 'space-between', width: '100%' }}>
          <span>{t('online_account_missing')} · {t('online_account_missing_count', missing.length)}</span>
          {open.length > 0 && <button className="btn btn-small btn-accent" onClick={() => void s.download(open, playlist.id)}><Icon name="arrow.down.circle" size={15} />{t('online_account_download_all')}</button>}
        </span>
      }>
        {missing.map((x) => (
          <div key={key(x)} className="cell" style={{ ['--inset' as any]: '16px' }}
            onContextMenu={(e) => openMenu(e, [{ label: t('online_account_remove'), icon: 'minus.circle', destructive: true, action: () => s.remove(x, playlist.id) }])}>
            <span className="grow col" style={{ gap: 2, minWidth: 0, opacity: 0.65 }}>
              <span className="truncate">{x.t}</span>
              <span className="caption secondary truncate">{x.a}</span>
            </span>
            {isRequested(x)
              ? <span className="caption secondary row" style={{ gap: 6 }}><Spinner size={14} />{t('online_account_requested')}</span>
              : <button className="icon-btn" aria-label={t('online_account_download')} title={t('online_account_download')} onClick={() => void s.download([x], playlist.id)}><Icon name="arrow.down.circle" size={22} /></button>}
            <button className="icon-btn" aria-label={t('online_account_remove')} title={t('online_account_remove')} onClick={(e) => openMenu(e, [{ label: t('online_account_remove'), icon: 'minus.circle', destructive: true, action: () => s.remove(x, playlist.id) }])}><Icon name="ellipsis" size={18} /></button>
          </div>
        ))}
      </Group>
    </div>
  );
}
