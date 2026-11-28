import { t, useLanguage } from '../../i18n';
import { useSettings, tabSymbol, tabTitle } from '../../store/settings';
import { useUI } from '../../store/ui';
import { useFetch } from '../../store/fetch';
import { Icon } from '../Icon';
import { ProgressRing } from '../controls';
import { platform } from '../../lib/bridge';

// The window's top bar: back/forward, your sections, search and quick actions.
// On Windows the native caption buttons sit at its right end.

export function TopBar() {
  useLanguage();
  const tabs = useSettings((s) => s.tabs);
  const intelligence = useSettings((s) => s.intelligenceEnabled);
  const tab = useUI((s) => s.tab);
  const canBack = useUI((s) => (s.stacks[s.tab]?.length ?? 0) > 0);
  const canForward = useUI((s) => (s.forward[s.tab]?.length ?? 0) > 0);
  const query = useUI((s) => s.searchQuery);
  const rightPanel = useUI((s) => s.rightPanel);
  const items = useFetch((f) => f.items);
  const active = items.filter((i) => ['queued', 'resolving', 'downloading', 'converting'].includes(i.status));
  const progress = active.length ? active.reduce((a, i) => a + i.progress, 0) / active.length : 0;
  const ui = useUI.getState();
  const onTopRoute = useUI((s) => { const top = s.stacks[s.tab]?.at(-1); return top?.name === 'tab' ? top.tab : top ? null : s.tab; });
  return (
    <header className={`topbar ${platform === 'win32' ? 'win' : ''}`}>
      <div className="topbar-brand" aria-hidden><Icon name="waveform" size={16} weight={2.6} /></div>
      <div className="row gap4">
        <button className="round-btn" disabled={!canBack} aria-label={t('action_back')} title={`${t('action_back')} (Alt+←)`} onClick={() => ui.pop()}><Icon name="chevron.left" size={18} weight={2.4} /></button>
        <button className="round-btn" disabled={!canForward} aria-label={t('win_forward')} title={t('win_forward')} onClick={() => ui.goForward()}><Icon name="chevron.right" size={18} weight={2.4} /></button>
      </div>
      <nav className="topbar-tabs" aria-label="Sections">
        {tabs.filter((x) => x !== 'search').map((x) => (
          <button key={x} className={`topbar-tab ${x === tab && onTopRoute === x ? 'on' : x === tab ? 'in' : ''}`} onClick={() => { if (x === tab) ui.popToRoot(); else ui.setTab(x); }}>
            <Icon name={tabSymbol[x]} size={15} weight={2.2} />{t(tabTitle[x])}
          </button>
        ))}
      </nav>
      <div className="grow" />
      <div className="topbar-search search-field">
        <Icon name="magnifyingglass" size={15} />
        <input className="field" placeholder={t('searchview_placeholder')} value={query} spellCheck={false}
          onFocus={() => ui.search(query)} onChange={(e) => ui.search(e.target.value)}
          onKeyDown={(e) => { if (e.key === 'Escape') { ui.search(''); (e.target as HTMLInputElement).blur(); } }} />
        {query && <button className="clear" aria-label={t('action_close')} onClick={() => ui.search('')}><Icon name="xmark.circle.fill" size={16} /></button>}
      </div>
      {active.length > 0 && (
        <button className="round-btn" title={t('fetchview_active_downloads', active.length)} aria-label={t('fetchview_downloads')} onClick={() => ui.push({ name: 'fetchQueue' })}>
          <ProgressRing value={progress} size={22} stroke={2.5} />
        </button>
      )}
      {intelligence && <button className="round-btn" aria-label={t('ai_title')} title={t('ai_title')} onClick={() => ui.openSheet({ kind: 'intelligence' })}><Icon name="sparkles" size={17} /></button>}
      <button className={`round-btn ${rightPanel ? 'active' : ''}`} aria-label={t('win_side_panel')} title={t('win_side_panel')} onClick={() => useUI.setState({ rightPanel: !rightPanel })}><Icon name="sidebar.right" size={17} /></button>
      <button className="round-btn" aria-label={t('tab_settings')} title={`${t('tab_settings')} (Ctrl+,)`} onClick={() => ui.push({ name: 'settings', page: 'root' })}><Icon name="gearshape" size={17} /></button>
    </header>
  );
}
