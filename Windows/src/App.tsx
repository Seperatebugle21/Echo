import { useEffect, useState } from 'react';
import { setLanguage, t, useLanguage } from './i18n';
import { useSettings } from './store/settings';
import { useLibrary } from './store/library';
import { usePlayer, wirePlayer, restorePlayer } from './store/player';
import { usePodcasts } from './store/podcasts';
import { useFetch } from './store/fetch';
import { toast, useUI } from './store/ui';
import { useApplyTheme } from './lib/theme';
import { api, fileURL, on, pathForFile, isElectron } from './lib/bridge';
import { analyze } from './audio/loudness';
import { wireLink } from './lib/link';
import { wireLinkClient } from './lib/linkClient';
import { installShareInbox } from './lib/share';
import { useOnline } from './store/online';
import { TabBar } from './components/TabBar';
import { MiniPlayer } from './components/MiniPlayer';
import { MenuLayer } from './components/controls';
import { Glass } from './components/glass/Glass';
import { Icon } from './components/Icon';
import { NowPlaying } from './views/nowplaying/NowPlaying';
import { RouteView, TabRoot } from './views/Router';
import { SheetLayer, importMusic } from './views/Sheets';
import { AccountConflictWatcher } from './views/AccountPlaylists';
// Playlists on all devices: runs beside Echo Online once signed in.
import './store/accountPlaylists';
import { Onboarding } from './views/Onboarding';

const NO_ROUTES: never[] = [];

function TabStack({ tab, active }: { tab: string; active: boolean }) {
  const stack = useUI((s) => s.stacks[tab] ?? NO_ROUTES);
  return (
    <div className="tab-page" style={{ display: active ? undefined : 'none' }}>
      <div className="stack-layer" style={{ visibility: stack.length ? 'hidden' : undefined }} aria-hidden={stack.length > 0}><TabRoot tab={tab as any} /></div>
      {stack.map((route, i) => (
        <div key={i + route.name} className="stack-layer stack-enter" style={{ display: i === stack.length - 1 ? undefined : 'none' }}>
          <RouteView route={route} />
        </div>
      ))}
    </div>
  );
}

function ConfirmDialog() {
  const c = useUI((s) => s.confirm);
  if (!c) return null;
  const close = (ok: boolean) => { useUI.setState({ confirm: null }); c.resolve(ok); };
  return (
    <div className="dialog-backdrop" onClick={() => close(false)} onKeyDown={(e) => { if (e.key === 'Escape') close(false); }}>
      <div className="dialog" role="alertdialog" onClick={(e) => e.stopPropagation()}>
        <h3>{c.title}</h3>
        {c.message && <p>{c.message}</p>}
        <div className="actions">
          <button className="btn" onClick={() => close(false)} autoFocus>{c.cancel ?? t('action_cancel')}</button>
          <button className={`btn ${c.destructive ? 'btn-destructive' : 'btn-accent'}`} style={c.destructive ? { background: 'rgba(255,69,58,0.16)' } : undefined} onClick={() => close(true)}>{c.confirm}</button>
        </div>
      </div>
    </div>
  );
}

function Toasts() {
  const toasts = useUI((s) => s.toasts);
  return (
    <div className="toasts" aria-live="polite">
      {toasts.map((x) => <Glass key={x.id} radius="capsule" className="toast glass-strong">{x.icon && <Icon name={x.icon} size={18} className="accent" />}{x.text}</Glass>)}
    </div>
  );
}

/** Measures loudness of songs that were never measured, one at a time while idle. */
function useLoudnessAnalysis(ready: boolean) {
  useEffect(() => {
    if (!ready || !isElectron) return;
    let stopped = false;
    let failed = new Set<string>();
    const next = async () => {
      if (stopped) return;
      const lib = useLibrary.getState();
      if (!useSettings.getState().normalization) { setTimeout(next, 30000); return; }
      // The current song first, then the rest.
      const cur = usePlayer.getState().current();
      const target = (cur && cur.loudness == null && !cur.podcastEpisodeID && lib.byId.get(cur.id) && !failed.has(cur.id) ? lib.byId.get(cur.id) : null)
        ?? lib.songs.find((s) => s.loudness == null && !s.podcastEpisodeID && !failed.has(s.id));
      if (!target) { setTimeout(next, 20000); return; }
      try {
        const r = await analyze(fileURL(target.file));
        if (r) useLibrary.getState().updateSong(target.id, { loudness: r.lufs, peak: r.peak }); else failed.add(target.id);
      } catch { failed.add(target.id); }
      setTimeout(next, usePlayer.getState().playing ? 1500 : 300);
    };
    const id = setTimeout(next, 5000);
    return () => { stopped = true; clearTimeout(id); failed = new Set(); };
  }, [ready]);
}

function useShortcuts() {
  useEffect(() => {
    const typing = (e: Event) => { const el = e.target as HTMLElement; return el.isContentEditable || ['INPUT', 'TEXTAREA', 'SELECT'].includes(el.tagName); };
    const key = (e: KeyboardEvent) => {
      const p = usePlayer.getState();
      const ui = useUI.getState();
      const s = useSettings.getState();
      const mod = e.ctrlKey || e.metaKey;
      if (e.key === 'Escape') {
        if (ui.confirm || useUI.getState().sheets.length) return;
        if (ui.nowPlaying) { ui.closeNowPlaying(); e.preventDefault(); return; }
      }
      if (typing(e)) return;
      if (e.code === 'Space') { e.preventDefault(); p.toggle(); return; }
      if (mod && e.key === 'ArrowRight') { e.preventDefault(); p.next(); }
      else if (mod && e.key === 'ArrowLeft') { e.preventDefault(); p.previous(); }
      else if (mod && e.key === 'ArrowUp') { e.preventDefault(); s.set({ volume: Math.min(1, s.volume + 0.05) }); }
      else if (mod && e.key === 'ArrowDown') { e.preventDefault(); s.set({ volume: Math.max(0, s.volume - 0.05) }); }
      else if (mod && (e.key === 'f' || e.key === 'k')) { e.preventDefault(); ui.openSheet({ kind: 'search' }); }
      else if (mod && e.key === ',') { e.preventDefault(); ui.openSheet({ kind: 'settings' }); }
      else if (mod && e.key === 'l') { e.preventDefault(); if (p.current()) { ui.openNowPlaying(); ui.setPanel(ui.panel === 'lyrics' ? null : 'lyrics'); } }
      else if (mod && e.key === 'o') { e.preventDefault(); void importMusic('files'); }
      else if (mod && e.key === 's') { e.preventDefault(); p.toggleShuffle(); }
      else if (mod && e.key === 'r') { e.preventDefault(); p.toggleRepeat(); }
      else if (mod && /^[1-9]$/.test(e.key)) { const tab = s.tabs[Number(e.key) - 1]; if (tab) { e.preventDefault(); ui.setTab(tab); } }
      else if ((e.altKey && e.key === 'ArrowLeft') || e.key === 'BrowserBack') { e.preventDefault(); ui.pop(); }
    };
    const mouse = (e: MouseEvent) => { if (e.button === 3) { e.preventDefault(); useUI.getState().pop(); } };
    window.addEventListener('keydown', key);
    window.addEventListener('mouseup', mouse);
    return () => { window.removeEventListener('keydown', key); window.removeEventListener('mouseup', mouse); };
  }, []);
}

export function App() {
  useLanguage();
  const [ready, setReady] = useState(false);
  const [dropping, setDropping] = useState(false);
  const onboarded = useSettings((s) => s.onboarded);
  const tabs = useSettings((s) => s.tabs);
  const tab = useUI((s) => s.tab);
  const hasSong = usePlayer((s) => s.queue.length > 0);
  const nowPlaying = useUI((s) => s.nowPlaying);
  const [visited, setVisited] = useState<Set<string>>(new Set());
  const { background } = useApplyTheme();

  useEffect(() => {
    (async () => {
      await useSettings.getState().load();
      await setLanguage(useSettings.getState().language);
      useUI.setState({ tab: useSettings.getState().startTab });
      await useLibrary.getState().load();
      await Promise.all([usePodcasts.getState().load(), useFetch.getState().load()]);
      wirePlayer();
      wireLink();
      void wireLinkClient();
      await restorePlayer().catch(() => {});
      setReady(true);
      // Echo's QR codes open the app with an echo://share link (Android).
      installShareInbox((payload) => useUI.getState().openSheet({ kind: 'shareReceive', payload }));
      useOnline.getState().init();
      const info = await api.app.info().catch(() => null);
      if (info?.restored) toast(t('backup_restored_banner'), 'checkmark.circle.fill');
    })();
    const offFiles = on('app:open-files', (files: string[]) => void importMusic(files));
    const save = () => { void api.store.flush(); };
    window.addEventListener('beforeunload', save);
    return () => { offFiles(); window.removeEventListener('beforeunload', save); };
  }, []);

  useEffect(() => { if (!tabs.includes(tab) && ready) useUI.setState({ tab: tabs[0] }); }, [tabs, tab, ready]);
  useEffect(() => { setVisited((v) => (v.has(tab) ? v : new Set([...v, tab]))); }, [tab]);
  useLoudnessAnalysis(ready);
  useShortcuts();

  if (!ready) return <div className="app-bg" style={{ background }}><div className="splash"><img src="./icon.png" alt="" /></div></div>;

  return (
    <div className="app" onDragOver={(e) => { if (e.dataTransfer.types.includes('Files')) { e.preventDefault(); setDropping(true); } }}
      onDragLeave={(e) => { if (!e.relatedTarget) setDropping(false); }}
      onDrop={(e) => {
        setDropping(false);
        if (!e.dataTransfer.files.length) return;
        e.preventDefault();
        const files = [...e.dataTransfer.files].map((f) => pathForFile(f)).filter(Boolean);
        if (files.length) void importMusic(files);
      }}>
      <div className="app-bg" style={{ background }} />
      <div className="titlebar" />
      <main className={`tabs ${hasSong ? 'with-mini' : ''}`} aria-hidden={nowPlaying}>
        {tabs.filter((x) => visited.has(x) || x === tab).map((x) => <TabStack key={x} tab={x} active={x === tab} />)}
      </main>
      <MiniPlayer />
      <TabBar />
      <NowPlaying />
      <SheetLayer />
      <AccountConflictWatcher />
      <ConfirmDialog />
      <MenuLayer />
      <Toasts />
      {dropping && <div className="drop-overlay"><Icon name="square.and.arrow.down" size={44} />{t('win_drop_to_import')}</div>}
      {!onboarded && <Onboarding />}
    </div>
  );
}
