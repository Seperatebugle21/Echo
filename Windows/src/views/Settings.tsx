import { createContext, useContext, useEffect, useRef, useState } from 'react';
import type { AppInfo, BackupSummary, ToolStatus } from '../../shared/types';
import { languages, setLanguage, t, useLanguage } from '../i18n';
import { useSettings, accentPresets, allHomeSections, allTabs, eqFrequencies, eqPresets, tabSymbol, tabTitle, type EqPreset, type HomeSection, type Palette } from '../store/settings';
import { musicSongs, useLibrary } from '../store/library';
import { confirm, toast, useUI, type SettingsPage } from '../store/ui';
import { Page } from '../components/Page';
import { Icon } from '../components/Icon';
import { Cell, Group, Segmented, Slider, Spinner, Toggle } from '../components/controls';
import { Glass } from '../components/glass/Glass';
import { api, isAndroid, on, type LinkStatus } from '../lib/bridge';
import { paletteBackground, useSystemDark } from '../lib/theme';
import { dateString, relativeDate } from '../lib/format';
import { useLinkDevices } from '../lib/link';
import { LinkBrowsePage, LinkClientPage, LinkDeviceCells, LinkDevicePage } from './LinkViews';

// On wide windows settings show the list and the chosen page side by side.
const parentPage: Partial<Record<SettingsPage, SettingsPage>> = { appearance: 'customization', homeLayout: 'customization', tabBar: 'customization', linkDevice: 'link', linkBrowse: 'link' };
const SplitContext = createContext<{ open: (p: SettingsPage) => void; selected: SettingsPage } | null>(null);
let splitOpen: ((p: SettingsPage) => void) | null = null;
const go = (page: SettingsPage) => (splitOpen ? splitOpen(page) : useUI.getState().push({ name: 'settings', page }));

function useWideWindow(min = 1080): boolean {
  const [wide, setWide] = useState(window.innerWidth >= min);
  useEffect(() => { const r = () => setWide(window.innerWidth >= min); window.addEventListener('resize', r); return () => window.removeEventListener('resize', r); }, [min]);
  return wide;
}

export function SettingsView({ inSheet }: { inSheet?: boolean }) {
  const wide = useWideWindow();
  const [selected, setSelected] = useState<SettingsPage>('audio');
  useEffect(() => {
    if (!wide) return;
    splitOpen = setSelected;
    return () => { if (splitOpen === setSelected) splitOpen = null; };
  }, [wide]);
  if (!wide) return <SettingsList />;
  return (
    <SplitContext.Provider value={{ open: setSelected, selected }}>
      <div className="tab-page settings-split">
        <div className="split-list"><SettingsList /></div>
        <div className="split-detail" key={selected}><SettingsPageView page={selected} /></div>
      </div>
    </SplitContext.Provider>
  );
}

function SettingsList() {
  useLanguage();
  const s = useSettings();
  const lib = useLibrary();
  const [info, setInfo] = useState<AppInfo | null>(null);
  useEffect(() => { void api.app.info().then(setInfo); }, []);
  return (
    <Page title={t('tab_settings')} large>
      <div className="settings-col page-pad">
        <div className="row gap16 reveal" style={{ padding: '4px 4px 26px' }}>
          <span className="cell-icon" style={{ width: 68, height: 68, borderRadius: 22, background: 'rgba(var(--accent-rgb),0.12)', color: 'var(--accent)' }}><Icon name="waveform" size={32} weight={2.4} /></span>
          <div className="col gap4"><span className="title2">{t('settingsview_intro_title')}</span><span className="subhead secondary">{t('settingsview_intro_subtitle')}</span></div>
        </div>
        <Group title={t('settingsview_personalization')}>
          <Cell icon="speaker.wave.2.fill" color="#ff9f0a" title={t('settingsview_audio')} chevron onClick={() => go('audio')} />
          <Cell icon="slider.vertical.3" color="#ff375f" title={t('settingsview_equalizer')} subtitle={t('settingsview_equalizer_detail')} chevron onClick={() => go('equalizer')} />
          <Cell icon="paintbrush" color="#bf5af2" title={t('settings_app_customization')} subtitle={t('home_customization_title')} chevron onClick={() => go('customization')} />
          <Cell icon="globe" color="#0a84ff" title={t('settings_language_label')}>
            <select className="field" style={{ width: 170, height: 34 }} value={s.language ?? ''} onChange={(e) => { s.set({ language: e.target.value || undefined }); void setLanguage(e.target.value || undefined); }}>
              <option value="">{t('appearance_system')}</option>
              {languages.map((l) => <option key={l.id} value={l.id}>{l.name}</option>)}
            </select>
          </Cell>
        </Group>
        <Group title={t('settings_experimental')} footer={t('settings_intelligence_detail')}>
          <Cell icon="sparkles" color="#ff9f0a" title={t('ai_title')}><Toggle on={s.intelligenceEnabled} onChange={(v) => s.set({ intelligenceEnabled: v })} /></Cell>
          <Cell icon="slider.horizontal.3" color="#ff9f0a" title={t('ai_settings')} chevron onClick={() => go('ai')} />
        </Group>
        <Group title={t('settingsview_connections')}>
          <Cell icon="laptopcomputer.and.iphone" color="#0a84ff" title={t(isAndroid ? 'echolink_title' : 'win_link_title')} subtitle={t(isAndroid ? 'win_link_subtitle_android' : 'win_link_subtitle')} chevron onClick={() => go('link')} />
          <Cell icon="text.quote" color="#30b0c7" title={t('settingsview_lyrics_services')} subtitle={t('settingsview_lyrics_services_detail')} chevron onClick={() => go('lyrics')} />
          <Cell icon="externaldrive" color="#5e5ce6" title={t('settings_backup_title')} subtitle={t('settings_backup_detail')} chevron onClick={() => go('backup')} />
          <Cell icon="folder" color="#64d2ff" title={t('win_storage')} subtitle={info?.musicFolder} chevron onClick={() => go('storage')} />
        </Group>
        <Group title={t('settings_section_library')}>
          <Cell icon="music.note" color="#ff2d55" title={t('tab_songs')} value={musicSongs(lib).length.toLocaleString()} />
          <Cell icon="music.note.list" color="#af52de" title={t('tab_playlists')} value={lib.playlists.length.toLocaleString()} />
        </Group>
        <Group title={t('settings_section_about')}>
          <Cell icon="info.circle.fill" color="#8e8e93" title={t('settings_version')} value={info ? `${info.version} · ${isAndroid ? 'Android' : 'Windows'}` : '—'} />
          <Cell icon="hammer" color="#8e8e93" title={t('settingsview_developer_settings')} chevron onClick={() => go('developer')} />
          <div className="cell caption secondary">{t('win_made_with')}</div>
        </Group>
        <Group title={<span className="row gap6" style={{ color: '#ff453a' }}><Icon name="exclamationmark.triangle.fill" size={14} />{t('settings_section_danger')}</span>} footer={t('settingsview_danger_detail')}>
          <Cell icon="arrow.clockwise" color="#ff453a" destructive title={t('settings_clear_cache')} onClick={async () => { if (await confirm({ title: t('settingsview_clear_cache_title'), message: t('settingsview_clear_cache_message'), confirm: t('settings_clear_cache'), destructive: true })) { await api.app.clearCache(); toast(t('win_done'), 'checkmark.circle.fill'); } }} />
          <Cell icon="text.badge.minus" color="#ff453a" destructive title={t('settingsview_delete_lyrics')} onClick={async () => { if (await confirm({ title: t('alert_delete_lyrics_title'), message: t('alert_delete_lyrics_message'), confirm: t('action_delete'), destructive: true })) lib.removeAllLyrics(); }} />
          <Cell icon="trash.fill" color="#ff453a" destructive title={t('settings_delete_all_music')} onClick={async () => {
            if (!(await confirm({ title: t('alert_delete_all_music_title'), message: t('alert_delete_all_music_message'), confirm: t('action_continue'), destructive: true }))) return;
            if (await confirm({ title: t('alert_cannot_be_undone_title'), message: t('alert_cannot_be_undone_message'), confirm: t('action_delete_everything'), destructive: true })) await lib.deleteAllSongs();
          }} />
        </Group>
      </div>
    </Page>
  );
}

export function SettingsPageView({ page }: { page: SettingsPage }) {
  switch (page) {
    case 'audio': return <AudioSettings />;
    case 'equalizer': return <EqualizerSettings />;
    case 'customization': return <CustomizationSettings />;
    case 'appearance': return <AppearanceSettings />;
    case 'homeLayout': return <HomeLayoutSettings />;
    case 'tabBar': return <TabBarSettings />;
    case 'lyrics': return <LyricsSettings />;
    case 'backup': return <BackupSettings />;
    case 'developer': return <DeveloperSettings />;
    case 'storage': return <StorageSettings />;
    case 'ai': return <AISettings />;
    case 'link': return isAndroid ? <Sub title={t('echolink_title')}><LinkClientPage openBrowse={() => go('linkBrowse')} /></Sub> : <LinkSettings />;
    case 'linkDevice': return <LinkDeviceSettings />;
    case 'linkBrowse': return <Sub title={t('echolink_pc_library')}><LinkBrowsePage /></Sub>;
    default: return <SettingsView />;
  }
}

function Sub({ title, children }: { title: string; children: React.ReactNode }) {
  useLanguage();
  const split = useContext(SplitContext);
  if (split) {
    // Inside the split view: a back button only for pages one level deeper.
    const parent = parentPage[split.selected];
    return <Page title={title} back={!!parent} onBack={parent ? () => split.open(parent) : undefined}><div className="settings-col page-pad">{children}</div></Page>;
  }
  return <Page title={title} back><div className="settings-col page-pad">{children}</div></Page>;
}

// MARK: Audio

function AudioSettings() {
  const s = useSettings();
  const [devices, setDevices] = useState<MediaDeviceInfo[]>([]);
  useEffect(() => { void navigator.mediaDevices?.enumerateDevices().then((d) => setDevices(d.filter((x) => x.kind === 'audiooutput'))).catch(() => {}); }, []);
  return (
    <Sub title={t('settingsview_audio')}>
      <div className="col gap6" style={{ padding: '0 4px 24px' }}><span className="title2">{t('audio_design_title')}</span><span className="secondary subhead">{t('audio_design_detail')}</span></div>
      <Group footer={t('audio_normalization_detail')}>
        <Cell icon="waveform" color="#ff9f0a" title={t('audio_normalization_title')}><Toggle on={s.normalization} onChange={(v) => s.set({ normalization: v })} /></Cell>
      </Group>
      <Group title={t('audio_transitions_title')} footer={t(`audio_transition_${s.transition}_detail`)}>
        <div className="cell"><Segmented style={{ flex: 1 }} value={s.transition} onChange={(v) => s.set({ transition: v })} options={(['direct', 'gapless', 'crossfade'] as const).map((m) => ({ value: m, label: t('audio_transition_' + m) }))} /></div>
        {s.transition === 'crossfade' && (
          <div className="cell col" style={{ alignItems: 'stretch', gap: 6 }}>
            <span>{t('audio_crossfade_seconds', s.crossfadeSeconds)}</span>
            <Slider value={s.crossfadeSeconds} min={1} max={12} step={1} onChange={(v) => s.set({ crossfadeSeconds: Math.round(v) })} label={t('audio_crossfade_duration')} />
          </div>
        )}
      </Group>
      <Group title={t('audio_output_mode')} footer={s.mono ? t('audio_mono_explanation') : t('audio_stereo_explanation')}>
        <div className="cell"><Segmented style={{ flex: 1 }} value={s.mono} onChange={(v) => s.set({ mono: v })} options={[{ value: false, label: t('audio_stereo') }, { value: true, label: t('audio_mono') }]} /></div>
      </Group>
      {!isAndroid && (
      <Group title={t('win_output_device')} footer={t('win_output_device_detail')}>
        <Cell icon="hifispeaker" color="#0a84ff" title={t('win_output_device')}>
          <select className="field" style={{ width: 240, height: 34 }} value={s.outputDevice} onChange={(e) => s.set({ outputDevice: e.target.value })}>
            <option value="">{t('win_system_default')}</option>
            {devices.filter((d) => d.deviceId !== 'default' && d.deviceId !== 'communications').map((d) => <option key={d.deviceId} value={d.deviceId}>{d.label || d.deviceId.slice(0, 12)}</option>)}
          </select>
        </Cell>
      </Group>
      )}
      <Group footer={t('win_autoplay_detail')}>
        <Cell icon="sparkles" color="#30d158" title={t('queue_auto_next')}><Toggle on={s.autoplay} onChange={(v) => s.set({ autoplay: v })} /></Cell>
      </Group>
      <p className="caption secondary" style={{ padding: '0 16px' }}>{t('audio_saved_hint')}</p>
    </Sub>
  );
}

// MARK: Equalizer

function EqualizerSettings() {
  const s = useSettings();
  const ref = useRef<SVGSVGElement>(null);
  const [drag, setDrag] = useState<number | null>(null);
  const W = 600, H = 220, pad = 30;
  const x = (i: number) => pad + (i / (eqFrequencies.length - 1)) * (W - pad * 2);
  const y = (g: number) => H / 2 - (g / 12) * (H / 2 - 20);
  const setGain = (i: number, g: number) => {
    const gains = [...s.eqGains];
    gains[i] = Math.max(-12, Math.min(12, Math.round(g * 2) / 2));
    const preset = (Object.entries(eqPresets).find(([, v]) => v.every((x, j) => x === gains[j]))?.[0] ?? 'custom') as EqPreset;
    s.set({ eqGains: gains, eqPreset: preset, eqEnabled: true });
  };
  const curve = (() => {
    const pts = s.eqGains.map((g, i) => [x(i), y(g)]);
    let d = `M ${pts[0][0]} ${pts[0][1]}`;
    for (let i = 1; i < pts.length; i++) { const [x0, y0] = pts[i - 1], [x1, y1] = pts[i]; const cx = (x0 + x1) / 2; d += ` C ${cx} ${y0}, ${cx} ${y1}, ${x1} ${y1}`; }
    return d;
  })();
  const label = (f: number) => (f >= 1000 ? `${f / 1000}k` : String(f));
  return (
    <Sub title={t('equalizerview_title')}>
      <Group footer={t('equalizerview_headroom_hint')}>
        <Cell icon="slider.vertical.3" color="#ff375f" title={t('equalizerview_enabled')}><Toggle on={s.eqEnabled} onChange={(v) => s.set({ eqEnabled: v })} /></Cell>
      </Group>
      <Group title={t('equalizerview_bands')} footer={t('equalizerview_bands_hint')}>
        <div style={{ padding: 14, opacity: s.eqEnabled ? 1 : 0.5, transition: 'opacity 0.2s' }}>
          <svg ref={ref} viewBox={`0 0 ${W} ${H + 24}`} style={{ width: '100%', touchAction: 'none' }}
            onPointerMove={(e) => { if (drag == null) return; const b = ref.current!.getBoundingClientRect(); const py = ((e.clientY - b.top) / b.height) * (H + 24); setGain(drag, ((H / 2 - py) / (H / 2 - 20)) * 12); }}
            onPointerUp={() => setDrag(null)} onPointerLeave={() => setDrag(null)}>
            <defs><linearGradient id="eqfill" x1="0" x2="0" y1="0" y2="1"><stop offset="0" stopColor="var(--accent)" stopOpacity="0.35" /><stop offset="1" stopColor="var(--accent)" stopOpacity="0" /></linearGradient></defs>
            {[-12, -6, 0, 6, 12].map((g) => <line key={g} x1={pad} x2={W - pad} y1={y(g)} y2={y(g)} stroke="var(--separator)" strokeDasharray={g ? '3 5' : undefined} />)}
            <path d={`${curve} L ${x(5)} ${H} L ${x(0)} ${H} Z`} fill="url(#eqfill)" />
            <path d={curve} fill="none" stroke="var(--accent)" strokeWidth={3} strokeLinecap="round" />
            {s.eqGains.map((g, i) => (
              <g key={i} onPointerDown={(e) => { (e.target as Element).setPointerCapture?.(e.pointerId); setDrag(i); }} style={{ cursor: 'ns-resize' }}>
                <circle cx={x(i)} cy={y(g)} r={18} fill="transparent" />
                <circle cx={x(i)} cy={y(g)} r={drag === i ? 11 : 9} fill="#fff" stroke="var(--accent)" strokeWidth={3} style={{ transition: 'r 0.2s' }} />
                <text x={x(i)} y={H + 18} textAnchor="middle" fontSize="12" fill="var(--text-2)">{label(eqFrequencies[i])}</text>
                <text x={x(i)} y={y(g) - 16} textAnchor="middle" fontSize="11" fontWeight={600} fill="var(--text)">{g > 0 ? '+' : ''}{g}</text>
              </g>
            ))}
          </svg>
        </div>
      </Group>
      <Group title={t('equalizerview_preset')}>
        <div className="preset-grid">
          {(Object.keys(eqPresets) as Exclude<EqPreset, 'custom'>[]).map((p) => (
            <button key={p} className={`preset-tile press ${s.eqPreset === p ? 'on' : ''}`} onClick={() => s.set({ eqPreset: p, eqGains: [...eqPresets[p]], eqEnabled: true })}>
              <svg viewBox="0 0 60 24" width="60" height="24"><polyline fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" points={eqPresets[p].map((g, i) => `${5 + i * 10},${12 - g}`).join(' ')} /></svg>
              <span className="caption" style={{ fontWeight: 600 }}>{t('equalizerview_preset_' + p.replace(/[A-Z]/g, (c) => '_' + c.toLowerCase()))}</span>
            </button>
          ))}
        </div>
      </Group>
      <Group footer={t('equalizerview_saved_hint')}>
        <Cell icon="arrow.uturn.backward" color="#8e8e93" title={t('equalizerview_reset')} onClick={() => s.set({ eqPreset: 'flat', eqGains: [0, 0, 0, 0, 0, 0] })} />
      </Group>
    </Sub>
  );
}

// MARK: Customization

function CustomizationSettings() {
  const s = useSettings();
  return (
    <Sub title={t('settings_app_customization')}>
      <div className="col gap6" style={{ padding: '0 4px 20px' }}><span className="title2">{t('customization_intro_title')}</span><span className="secondary subhead">{t('customization_intro_detail')}</span></div>
      <LivePreview />
      {isAndroid && <AppIconPicker />}
      <Group title={t('customization_layout_title')}>
        <Cell icon="circle.fill" color="#5e5ce6" title={t('settings_appearance_title')} subtitle={t('customization_appearance_detail')} chevron onClick={() => go('appearance')} />
        <Cell icon="square.grid.2x2.fill" color="#ff9f0a" title={t('home_customization_title')} subtitle={t('customization_home_count', s.homeSections.length)} chevron onClick={() => go('homeLayout')} />
        <Cell icon="house.fill" color="#30d158" title={t('win_tab_bar')} subtitle={s.tabs.map((x) => t(tabTitle[x])).join(', ')} chevron onClick={() => go('tabBar')} />
      </Group>
      <Group title={t('customization_accent_title')} footer={t('customization_accent_detail')}>
        <div className="accent-grid">
          {accentPresets.map((p) => (
            <button key={p.id} className="accent-swatch press" title={t('accent_color_' + p.id)} aria-label={t('accent_color_' + p.id)} aria-pressed={s.accent === p.hex}
              style={{ background: '#' + p.hex }} onClick={() => s.set({ accent: p.hex })}>{s.accent === p.hex && <Icon name="checkmark" size={18} weight={3.4} />}</button>
          ))}
          <label className="accent-swatch custom press" title={t('customization_accent_custom')}>
            <input type="color" value={'#' + s.accent} onChange={(e) => s.set({ accent: e.target.value.slice(1).toUpperCase() })} />
            {!accentPresets.some((p) => p.hex === s.accent) && <Icon name="checkmark" size={18} weight={3.4} />}
          </label>
        </div>
        <Cell icon="photo" color="#ff375f" title={t('customization_artwork_colors')} subtitle={t('customization_artwork_colors_detail')}><Toggle on={s.accentFromArtwork} onChange={(v) => s.set({ accentFromArtwork: v })} /></Cell>
        <Cell icon="paintbrush" color="#bf5af2" title={t('customization_artwork_background')} subtitle={t('customization_artwork_background_detail')}><Toggle on={s.backgroundFromArtwork} onChange={(v) => s.set({ backgroundFromArtwork: v })} /></Cell>
      </Group>
      <Group title={t('appearance_now_playing_section')}>
        <Cell icon="photo" color="#ff9f0a" title={t('appearance_full_cover')} subtitle={t('appearance_full_cover_detail')}><Toggle on={s.fullCover} onChange={(v) => s.set({ fullCover: v })} /></Cell>
        <Cell icon="square.stack.fill" color="#64d2ff" title={t('win_show_covers')}><Toggle on={s.showCovers} onChange={(v) => s.set({ showCovers: v })} /></Cell>
      </Group>
      <Group title={isAndroid ? undefined : 'Liquid Glass'} footer={t('win_glass_detail')}>
        {isAndroid
          ? <Cell icon="sparkles" color="#5e5ce6" title="Liquid Glass"><Toggle on={s.liquidGlass === 'refraction'} onChange={(v) => s.set({ liquidGlass: v ? 'refraction' : 'frosted' })} /></Cell>
          : <div className="cell"><Segmented style={{ flex: 1 }} value={s.liquidGlass} onChange={(v) => s.set({ liquidGlass: v })} options={[{ value: 'refraction', label: t('win_glass_refraction') }, { value: 'frosted', label: t('win_glass_frosted') }]} /></div>}
        <Cell icon="wand.and.stars" color="#8e8e93" title={t('win_reduce_motion')}><Toggle on={s.reduceMotion} onChange={(v) => s.set({ reduceMotion: v })} /></Cell>
      </Group>
      <p className="caption secondary" style={{ padding: '0 16px' }}>{t('customization_saved_detail')}</p>
    </Sub>
  );
}

export const appIcons = ['classic', 'waves', 'forward', 'ripple', 'fade', 'cassette', 'play', 'headphones', 'valley', 'vinyl', 'notes', 'pulse', 'letter'] as const;

/** Android: the launcher icon, one of the activity aliases in AndroidManifest.xml. */
function AppIconPicker() {
  const [current, setCurrent] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => { void api.app.icon().then(setCurrent).catch(() => setCurrent('classic')); }, []);
  const choose = async (id: string) => {
    if (busy || id === current) return;
    setBusy(true);
    try { await api.app.setIcon(id); setCurrent(id); toast(t('app_icon_' + id), 'checkmark.circle.fill'); }
    catch { toast(t('app_icon_failed'), 'exclamationmark.triangle.fill'); }
    finally { setBusy(false); }
  };
  return (
    <Group title={t('app_icon_title')} footer={t('app_icon_detail_android')}>
      <div className="app-icon-grid">
        {appIcons.map((id) => (
          <button key={id} className={'app-icon-choice press' + (id === current ? ' on' : '')} aria-pressed={id === current} disabled={busy} onClick={() => void choose(id)}>
            <span className="app-icon-image"><img src={`./app-icons/${id}.png`} alt="" draggable={false} />{id === current && <span className="app-icon-check"><Icon name="checkmark" size={12} weight={3.4} /></span>}</span>
            <span className="caption">{t('app_icon_' + id)}</span>
          </button>
        ))}
      </div>
    </Group>
  );
}

function LivePreview() {
  return (
    <div className="live-preview">
      <div className="caption secondary" style={{ fontWeight: 600, marginBottom: 10 }}>{t('customization_live_preview')}</div>
      <div className="row gap12" style={{ flexWrap: 'wrap' }}>
        <button className="btn btn-accent"><Icon name="play.fill" size={15} />{t('home_play')}</button>
        <button className="btn btn-tinted"><Icon name="shuffle" size={16} />{t('shuffle_action')}</button>
        <Glass radius="capsule" interactive style={{ height: 44, padding: '0 18px', display: 'inline-flex', alignItems: 'center', gap: 8, fontWeight: 600 }}><Icon name="heart.fill" size={16} style={{ color: 'var(--accent)' }} />Liquid Glass</Glass>
        <Toggle on onChange={() => {}} />
      </div>
    </div>
  );
}

function AppearanceSettings() {
  const s = useSettings();
  const systemDark = useSystemDark();
  const presets = ['182235', '000000', '202228', 'F4E9D8', 'DCEDE6', '364C43', '533859', 'BDD5EF'];
  const which: 'palette' | 'darkPalette' | 'lightPalette' = s.separatePalettes ? (systemDark ? 'darkPalette' : 'lightPalette') : 'palette';
  const palette = s[which];
  const update = (patch: Partial<Palette>) => s.set({ [which]: { ...palette, ...patch } } as any);
  return (
    <Sub title={t('settings_appearance_title')}>
      <Group title={t('settings_appearance_title')}>
        <div className="cell"><Segmented style={{ flex: 1 }} value={s.appearance} onChange={(v) => s.set({ appearance: v })} options={[
          { value: 'system', label: t('appearance_system') }, { value: 'light', label: t('appearance_light') }, { value: 'dark', label: t('appearance_dark') }, { value: 'custom', label: t('theme_custom') },
        ]} /></div>
      </Group>
      {s.appearance !== 'custom' ? (
        <Group title={t('appearance_dark_background')} footer={t('appearance_dark_background_detail')}>
          <div className="row gap16" style={{ padding: 16 }}>
            {([['black', '000000', 'appearance_background_black'], ['charcoal', '1C1F24', 'appearance_background_charcoal']] as const).map(([id, hex, key]) => (
              <button key={id} className="col gap8 grow press" onClick={() => s.set({ darkStyle: id })}>
                <div className="center" style={{ height: 70, borderRadius: 16, background: '#' + hex, boxShadow: s.darkStyle === id ? '0 0 0 3px var(--accent)' : 'inset 0 0 0 0.5px var(--separator)' }}>{s.darkStyle === id && <Icon name="checkmark.circle.fill" size={24} style={{ color: '#fff' }} />}</div>
                <span className="subhead">{t(key)}</span>
              </button>
            ))}
          </div>
        </Group>
      ) : (
        <>
          <Group footer={t('theme_separate_palettes_detail')}>
            <Cell title={t('theme_separate_palettes')} subtitle={s.separatePalettes ? t(systemDark ? 'theme_editing_dark' : 'theme_editing_light') : undefined}><Toggle on={s.separatePalettes} onChange={(v) => s.set({ separatePalettes: v, ...(v ? { darkPalette: s.palette, lightPalette: s.palette } : {}) })} /></Cell>
          </Group>
          <div style={{ marginBottom: 26, borderRadius: 24, padding: 20, background: paletteBackground(palette), color: palette.whiteText ? '#fff' : '#000' }}>
            <div className="title2">{t('theme_preview')}</div>
            <div style={{ opacity: 0.75, margin: '6px 0 12px' }}>{t('theme_preview_detail')}</div>
            <div className="row gap8" style={{ padding: 16, borderRadius: 16, background: palette.whiteText ? 'rgba(255,255,255,0.12)' : 'rgba(0,0,0,0.12)' }}><Icon name="music.note" size={18} />{t('libraryview_songs')}</div>
          </div>
          <Group title={t('theme_background')}>
            <div className="cell"><Segmented style={{ flex: 1 }} value={palette.gradient} onChange={(v) => update({ gradient: v })} options={[{ value: false, label: t('theme_solid') }, { value: true, label: t('theme_gradient') }]} /></div>
            <div className="row gap10" style={{ padding: '10px 16px', flexWrap: 'wrap' }}>
              {presets.map((hex) => <button key={hex} className="accent-swatch press" style={{ background: '#' + hex, boxShadow: 'inset 0 0 0 0.5px rgba(127,127,127,0.5)' }} onClick={() => update({ first: hex })} aria-label={t('theme_color_code', hex)}>{palette.first === hex && <Icon name="checkmark" size={16} weight={3.2} style={{ color: '#fff', filter: 'drop-shadow(0 1px 2px #0008)' }} />}</button>)}
            </div>
            <Cell title={t('theme_first_color')}><input type="color" className="color-input" value={'#' + palette.first} onChange={(e) => update({ first: e.target.value.slice(1).toUpperCase() })} /></Cell>
            {palette.gradient && <>
              <Cell title={t('theme_second_color')}><input type="color" className="color-input" value={'#' + palette.second} onChange={(e) => update({ second: e.target.value.slice(1).toUpperCase() })} /></Cell>
              <Cell title={t('theme_direction')}>
                <Segmented value={palette.direction} onChange={(v) => update({ direction: v })} options={[{ value: 'horizontal', label: t('theme_horizontal') }, { value: 'vertical', label: t('theme_vertical') }, { value: 'diagonal', label: t('theme_diagonal') }]} />
              </Cell>
            </>}
            <Cell title={t('theme_text')}><Segmented value={palette.whiteText} onChange={(v) => update({ whiteText: v })} options={[{ value: false, label: t('theme_black_text') }, { value: true, label: t('theme_white_text') }]} /></Cell>
          </Group>
        </>
      )}
    </Sub>
  );
}

function HomeLayoutSettings() {
  const s = useSettings();
  const [dragFrom, setDragFrom] = useState<number | null>(null);
  const [filter, setFilter] = useState('');
  const available = allHomeSections.filter((x) => !s.homeSections.includes(x) && (!filter || t(sectionTitle(x)).toLowerCase().includes(filter.toLowerCase())));
  const move = (from: number, to: number) => { const list = [...s.homeSections]; const [m] = list.splice(from, 1); list.splice(to, 0, m); s.set({ homeSections: list }); };
  return (
    <Sub title={t('home_customization_title')}>
      <div className="col gap6" style={{ padding: '0 4px 20px' }}><span className="title2">{t('home_editor_intro_title')}</span><span className="secondary subhead">{t('home_editor_intro_detail')}</span></div>
      <Group title={t('home_customization_sections')} footer={t('home_customization_detail')}>
        {s.homeSections.map((sec, i) => (
          <div key={sec} className="cell" draggable onDragStart={() => setDragFrom(i)} onDragOver={(e) => e.preventDefault()} onDrop={() => { if (dragFrom != null) move(dragFrom, i); setDragFrom(null); }} style={{ ['--inset' as any]: '62px', cursor: 'grab' }}>
            <span className="cell-icon" style={{ background: 'rgba(var(--accent-rgb),0.12)', color: 'var(--accent)' }}><Icon name={sectionIcon(sec)} size={17} /></span>
            <span className="col grow"><span>{t(sectionTitle(sec))}</span><span className="caption secondary">{t('home_section_detail_' + sec)}</span></span>
            <button className="icon-btn" disabled={i === 0} aria-label="Up" onClick={() => move(i, i - 1)}><Icon name="chevron.up" size={17} /></button>
            <button className="icon-btn" disabled={i === s.homeSections.length - 1} aria-label="Down" onClick={() => move(i, i + 1)}><Icon name="chevron.down" size={17} /></button>
            <button className="icon-btn" disabled={s.homeSections.length <= 2} aria-label={t('home_customization_remove', t(sectionTitle(sec)))} onClick={() => s.set({ homeSections: s.homeSections.filter((x) => x !== sec) })}><Icon name="minus.circle.fill" size={20} style={{ color: '#ff453a' }} /></button>
            <Icon name="line.3.horizontal" size={18} className="tertiary" />
          </div>
        ))}
      </Group>
      <Group title={t('home_customization_available')} footer={t('home_editor_add_detail')}>
        <div className="cell"><input className="field" placeholder={t('home_editor_search')} value={filter} onChange={(e) => setFilter(e.target.value)} /></div>
        {available.length ? available.map((sec) => (
          <Cell key={sec} icon={sectionIcon(sec)} title={t(sectionTitle(sec))} subtitle={t('home_section_detail_' + sec)} onClick={() => s.set({ homeSections: [...s.homeSections, sec] })}>
            <Icon name="plus.circle.fill" size={22} style={{ color: '#30d158' }} />
          </Cell>
        )) : <div className="cell secondary">{t('home_editor_all_added')}</div>}
      </Group>
    </Sub>
  );
}

export function sectionTitle(s: HomeSection): string {
  const map: Record<HomeSection, string> = {
    nowPlaying: 'win_now_playing_title', quickAccess: 'home_quick_access', topWeek: 'home_top_week', quickPicks: 'home_quick_picks', forYou: 'home_for_you', recentlyPlayed: 'homeview_recent_played',
    artists: 'home_favorite_artists', recentlyAdded: 'homeview_recent_added', discovery: 'home_discovery_title', albums: 'home_local_albums', favorites: 'homeview_favorites',
    podcasts: 'podcasts_recommended', onlineAlbums: 'home_online_albums', hiddenGems: 'smart_hidden_gems', revisitAlbums: 'smart_revisit', listeningWeek: 'smart_week',
    vibe: 'smart_vibe', surprise: 'smart_surprise', flow: 'smart_flow', timeMachine: 'smart_time_machine', upNext: 'smart_up_next', playlists: 'libraryview_playlists', favoriteAlbums: 'library_favorite_albums',
  };
  return map[s];
}
function sectionIcon(s: HomeSection): string {
  const map: Partial<Record<HomeSection, string>> = {
    nowPlaying: 'play.rectangle.fill', quickAccess: 'square.grid.2x2.fill', topWeek: 'chart.line.uptrend.xyaxis', quickPicks: 'sparkles', forYou: 'person.crop.square', recentlyPlayed: 'clock', artists: 'person.2.fill',
    recentlyAdded: 'plus.circle', discovery: 'safari', albums: 'square.stack.fill', revisitAlbums: 'square.stack.fill', onlineAlbums: 'square.stack.fill', favorites: 'heart.fill', favoriteAlbums: 'heart.fill',
    podcasts: 'dot.radiowaves', hiddenGems: 'diamond.fill', listeningWeek: 'chart.bar.fill', vibe: 'sun.max.fill', surprise: 'dice.fill', flow: 'waveform', timeMachine: 'clock.arrow.circlepath', upNext: 'list.bullet', playlists: 'music.note.list',
  };
  return map[s] ?? 'circle';
}

function TabBarSettings() {
  const s = useSettings();
  const toggle = (tab: (typeof allTabs)[number]) => {
    if (s.tabs.includes(tab)) { if (s.tabs.length > 2) s.set({ tabs: s.tabs.filter((x) => x !== tab), startTab: s.startTab === tab ? s.tabs.find((x) => x !== tab)! : s.startTab }); }
    else if (s.tabs.length < 6) s.set({ tabs: [...s.tabs, tab] });
  };
  const move = (i: number, d: number) => { const list = [...s.tabs]; const [m] = list.splice(i, 1); list.splice(i + d, 0, m); s.set({ tabs: list }); };
  return (
    <Sub title={t('win_tab_bar')}>
      <Group title={t('win_tabs_shown')} footer={t('win_tabs_detail')}>
        {s.tabs.map((tab, i) => (
          <div key={tab} className="cell" style={{ ['--inset' as any]: '62px' }}>
            <span className="cell-icon" style={{ background: 'rgba(var(--accent-rgb),0.12)', color: 'var(--accent)' }}><Icon name={tabSymbol[tab]} size={17} /></span>
            <span className="grow">{t(tabTitle[tab])}</span>
            <button className="icon-btn" disabled={i === 0} onClick={() => move(i, -1)} aria-label="Up"><Icon name="chevron.up" size={17} /></button>
            <button className="icon-btn" disabled={i === s.tabs.length - 1} onClick={() => move(i, 1)} aria-label="Down"><Icon name="chevron.down" size={17} /></button>
            <button className="icon-btn" disabled={s.tabs.length <= 2} onClick={() => toggle(tab)} aria-label={t('action_remove')}><Icon name="minus.circle.fill" size={20} style={{ color: '#ff453a' }} /></button>
          </div>
        ))}
      </Group>
      <Group title={t('win_tabs_available')}>
        {allTabs.filter((x) => !s.tabs.includes(x)).map((tab) => (
          <Cell key={tab} icon={tabSymbol[tab]} title={t(tabTitle[tab])} onClick={() => toggle(tab)}><Icon name="plus.circle.fill" size={22} style={{ color: s.tabs.length < 6 ? '#30d158' : 'var(--text-3)' }} /></Cell>
        ))}
      </Group>
      <Group title={t('win_start_tab')}>
        <Cell title={t('win_start_tab')}>
          <select className="field" style={{ width: 180, height: 34 }} value={s.startTab} onChange={(e) => s.set({ startTab: e.target.value as any })}>
            {s.tabs.map((tab) => <option key={tab} value={tab}>{t(tabTitle[tab])}</option>)}
          </select>
        </Cell>
      </Group>
    </Sub>
  );
}

// MARK: Lyrics services

/** A bare Musixmatch token, or the debug info text that contains one ("[UserToken]: …"). */
function extractToken(input: string): string | null {
  const text = input.trim();
  const debug = text.match(/\[UserToken\]:\s*([A-Za-z0-9]+)/);
  const token = debug ? debug[1] : text;
  return /^[A-Za-z0-9]{30,80}$/.test(token) ? token : null;
}

function LyricsSettings() {
  const s = useSettings();
  const [input, setInput] = useState(s.musixmatchUserToken);
  const [generating, setGenerating] = useState(false);
  const [failed, setFailed] = useState(false);
  useEffect(() => { setInput(s.musixmatchUserToken); }, [s.musixmatchUserToken]);
  const invalid = input.trim() !== '' && !extractToken(input);
  const type = (value: string) => {
    setInput(value);
    if (!value.trim()) { s.set({ musixmatchUserToken: '', musixmatchTokenGenerated: false }); return; }
    const token = extractToken(value);
    if (token && token !== s.musixmatchUserToken) { setFailed(false); s.set({ musixmatchUserToken: token, musixmatchTokenGenerated: false }); }
  };
  const generate = async () => {
    setGenerating(true); setFailed(false);
    try { s.set({ musixmatchUserToken: await api.lyrics.musixmatchToken(), musixmatchTokenGenerated: true }); }
    catch { setFailed(true); }
    finally { setGenerating(false); }
  };
  return (
    <Sub title={t('settingsview_lyrics_services')}>
      <Group title="LRCLIB" footer={t('win_lrclib_detail')}><Cell icon="text.quote" color="#30d158" title="LRCLIB" value={t('developerview_available')} /></Group>
      <Group title={t('settingsview_musixmatch_token')} footer={t('settingsview_musixmatch_footer')}>
        <div className="cell"><input className="field" style={{ fontFamily: 'ui-monospace, Consolas, monospace' }} spellCheck={false} placeholder={t('settingsview_musixmatch_token_placeholder')} value={input} onChange={(e) => type(e.target.value)} /></div>
        {invalid
          ? <Cell icon="exclamationmark.triangle.fill" color="#ff453a" title={t('settingsview_musixmatch_invalid')} />
          : s.musixmatchUserToken && <Cell icon="checkmark.circle.fill" color="#30d158" title={t(s.musixmatchTokenGenerated ? 'settingsview_musixmatch_generated' : 'settingsview_musixmatch_own')} />}
        <Cell icon="wand.and.stars" title={t(generating ? 'settingsview_musixmatch_generating' : 'settingsview_musixmatch_generate')} subtitle={failed ? t('settingsview_musixmatch_generate_failed') : undefined} onClick={generating ? undefined : generate}>{generating && <Spinner />}</Cell>
        {s.musixmatchUserToken && <Cell icon="trash.fill" color="#ff453a" destructive title={t('settingsview_musixmatch_remove')} onClick={() => { setInput(''); s.set({ musixmatchUserToken: '', musixmatchTokenGenerated: false }); }} />}
      </Group>
      <Group title={t('settingsview_provider_musixmatch')}>
        <div className="cell"><input className="field" type="password" placeholder={t('settingsview_musixmatch_key')} value={s.musixmatchApiKey} onChange={(e) => s.set({ musixmatchApiKey: e.target.value.trim() })} /></div>
      </Group>
      <Group title={t('settingsview_provider_genius')} footer={t('settings.genius.footer')}>
        <div className="cell"><input className="field" type="password" placeholder={t('settingsview_genius_token')} value={s.geniusAccessToken} onChange={(e) => s.set({ geniusAccessToken: e.target.value.trim() })} /></div>
      </Group>
    </Sub>
  );
}

// MARK: Backup

function BackupSettings() {
  const [includeMusic, setIncludeMusic] = useState(true);
  const [progress, setProgress] = useState<number | null>(null);
  const [pending, setPending] = useState<{ path: string; summary: BackupSummary } | null>(null);
  useEffect(() => on('backup:progress', (f: number) => setProgress(f)), []);
  const create = async () => {
    setProgress(0);
    try {
      const r = await api.backup.create(includeMusic);
      if (r) toast(t('win_backup_saved'), 'checkmark.circle.fill');
    } catch (e) { toast(`${t('backup_error_title')}: ${(e as Error).message}`, 'exclamationmark.triangle.fill'); }
    finally { setProgress(null); }
  };
  const pick = async () => {
    try { const r = await api.backup.pick(); if (r) setPending(r); }
    catch { toast(t('backup_error_not_backup'), 'exclamationmark.triangle.fill'); }
  };
  const restore = async () => {
    if (!pending) return;
    const ok = await confirm({ title: t('backup_restore_confirm_title'), message: t(pending.summary.musicFiles ? 'backup_restore_confirm_music' : 'backup_restore_confirm_no_music'), confirm: t('backup_restore_confirm_action'), destructive: true });
    if (!ok) return;
    setProgress(0);
    await api.store.flush();
    await api.backup.restore(pending.path).catch((e) => { toast((e as Error).message); setProgress(null); });
  };
  return (
    <Sub title={t('backup_title')}>
      <Group title={t('backup_create_header')} footer={t(includeMusic ? 'backup_create_footer_music' : 'backup_create_footer_no_music')}>
        <Cell icon="music.note" color="#ff2d55" title={t('backup_include_music')}><Toggle on={includeMusic} onChange={setIncludeMusic} /></Cell>
        <Cell icon="externaldrive" color="#5e5ce6" title={progress != null && !pending ? t('backup_creating') : t('backup_create')} onClick={progress == null ? create : undefined}>
          {progress != null && !pending && <span className="caption secondary">{Math.round(progress * 100)}%</span>}
        </Cell>
      </Group>
      <Group title={t('backup_restore_header')} footer={t('backup_restore_footer')}>
        <Cell icon="square.and.arrow.down" color="#30d158" title={t('backup_restore')} chevron onClick={pick} />
        {pending && (
          <>
            <div className="cell col" style={{ alignItems: 'flex-start', gap: 4 }}>
              <span className="headline">{t('backup_pending_title')}</span>
              <span className="caption secondary">{t('backup_summary', dateString(pending.summary.createdAt), pending.summary.songs, t('libraryview_playlists_count', pending.summary.playlists))}</span>
            </div>
            <Cell icon="arrow.clockwise" color="#ff9f0a" title={progress != null ? t('backup_preparing_restore') : t('backup_restore_confirm_action')} onClick={progress == null ? restore : undefined} />
            <Cell icon="xmark" color="#8e8e93" title={t('backup_cancel_restore')} onClick={() => setPending(null)} />
          </>
        )}
      </Group>
    </Sub>
  );
}

// MARK: Developer

function DeveloperSettings() {
  const s = useSettings();
  const [tools, setTools] = useState<ToolStatus | null>(null);
  const [busy, setBusy] = useState(false);
  const [log, setLog] = useState<string | null>(null);
  const check = async () => { setBusy(true); try { setTools(await api.tools.status(true)); } finally { setBusy(false); } };
  useEffect(() => { void check(); }, []);
  const outdated = tools?.ytdlp.latest && tools.ytdlp.version && tools.ytdlp.latest !== tools.ytdlp.version;
  return (
    <Sub title={t('developerview_title')}>
      <Group title="Extension developer mode" footer="Enables experimental extension capabilities for testing. Only enable this for extensions and servers you trust and are authorized to use. This setting does not grant permission to download copyrighted or DRM-protected content and does not bypass provider access controls.">
        <Cell icon="hammer" color="#ff9f0a" title="I am a developer / have permission to test extensions">
          <Toggle on={s.extensionDeveloperMode} onChange={(v) => s.set({ extensionDeveloperMode: v })} />
        </Cell>
        <div className="cell caption secondary">{s.extensionDeveloperMode ? "Developer mode is enabled." : "Developer mode is off. Experimental extension features remain disabled."}</div>
      </Group>
      <Group title={t('developerview_ytdlp')} footer={t('win_ytdlp_detail')}>
        <Cell title={t('developerview_ytdlp_installed_version')} value={tools ? tools.ytdlp.version ?? t('developerview_ytdlp_not_installed') : '…'} />
        <Cell title={t('developerview_ytdlp_latest_version')} value={busy ? <Spinner size={16} /> : tools?.ytdlp.latest ?? t('developerview_ytdlp_not_checked')} />
        <div className="cell secondary caption">{!tools?.ytdlp.available ? t('developerview_ytdlp_missing') : outdated ? t('developerview_ytdlp_update_available') : t('developerview_ytdlp_up_to_date')}</div>
        <Cell icon="arrow.clockwise" color="#0a84ff" title={!tools?.ytdlp.available ? t('developerview_ytdlp_install') : outdated ? t('developerview_ytdlp_install_update') : t('developerview_ytdlp_check_update')}
          onClick={busy ? undefined : async () => { setBusy(true); try { setTools(await api.tools.update()); toast(t('developerview_ytdlp_up_to_date'), 'checkmark.circle.fill'); } catch (e) { toast((e as Error).message, 'exclamationmark.triangle.fill'); } finally { setBusy(false); } }} />
        <Cell title="FFmpeg" value={tools?.ffmpeg.available ? tools.ffmpeg.version : t('developerview_ytdlp_not_installed')} />
      </Group>
      <Group title={t('developer_diagnostics_section')} footer={t('win_diagnostics_detail')}>
        <Cell icon="doc.on.doc" color="#8e8e93" title={t('developer_diagnostics_log')} chevron onClick={async () => setLog(await api.app.readLog())} />
        {!isAndroid && <Cell icon="folder" color="#8e8e93" title={t('win_open_data_folder')} chevron onClick={() => void api.app.openPath('data')} />}
        {!isAndroid && <Cell icon="folder" color="#8e8e93" title={t('win_open_logs')} chevron onClick={() => void api.app.openPath('logs')} />}
      </Group>
      {log != null && <pre className="log-view">{log || '—'}</pre>}
    </Sub>
  );
}

function StorageSettings() {
  const s = useSettings();
  const [info, setInfo] = useState<AppInfo | null>(null);
  useEffect(() => { void api.app.info().then(setInfo); }, [s.musicFolder]);
  return (
    <Sub title={t('win_storage')}>
      <Group title={t('win_music_folder')} footer={t('win_music_folder_detail')}>
        <Cell icon="folder" color="#64d2ff" title={info?.musicFolder ?? '…'} />
        {!isAndroid && <Cell icon="folder.open" color="#0a84ff" title={t('win_choose_folder')} chevron onClick={async () => { const f = await api.app.chooseFolder(); if (f) s.set({ musicFolder: f }); }} />}
        {!isAndroid && <Cell icon="arrow.up.right" color="#8e8e93" title={t('win_open_folder')} chevron onClick={() => void api.app.openPath('music')} />}
      </Group>
      {!isAndroid && <Group footer={t('win_copy_imports_detail')}>
        <Cell icon="doc.on.doc" color="#30d158" title={t('win_copy_imports')}><Toggle on={s.copyImports} onChange={(v) => s.set({ copyImports: v })} /></Cell>
      </Group>}
      <Group title={t('podcasts_title')}>
        <Cell icon="globe" color="#bf5af2" title={t('win_podcast_country')}>
          <select className="field" style={{ width: 120, height: 34 }} value={s.podcastCountry} onChange={(e) => s.set({ podcastCountry: e.target.value })}>
            {['be', 'nl', 'us', 'gb', 'de', 'fr', 'es', 'it', 'pt', 'pl', 'tr', 'jp', 'kr', 'cn', 'ca', 'au'].map((c) => <option key={c} value={c}>{c.toUpperCase()}</option>)}
          </select>
        </Cell>
      </Group>
    </Sub>
  );
}

function AISettings() {
  const s = useSettings();
  return (
    <Sub title={t('ai_settings')}>
      <Group footer={t('settings_intelligence_detail')}>
        <Cell icon="sparkles" color="#ff9f0a" title={t('ai_title')}><Toggle on={s.intelligenceEnabled} onChange={(v) => s.set({ intelligenceEnabled: v })} /></Cell>
      </Group>
      <Group title={t('ai_provider')} footer={t('ai_cloud_detail')}>
        <div className="cell"><Segmented style={{ flex: 1 }} value={s.aiProvider} onChange={(v) => s.set({ aiProvider: v, aiModel: v === 'gemini' ? 'gemini-2.5-flash' : v === 'openai' ? 'gpt-4.1-mini' : s.aiModel })} options={[{ value: 'openai', label: t('ai_provider_openAI') }, { value: 'gemini', label: t('ai_provider_gemini') }, { value: 'custom', label: t('ai_provider_custom') }]} /></div>
        {s.aiProvider === 'custom' && <div className="cell"><input className="field" placeholder={t('ai_server_url')} value={s.aiBaseURL} onChange={(e) => s.set({ aiBaseURL: e.target.value.trim() })} /></div>}
        <div className="cell"><input className="field" placeholder={t('ai_model')} value={s.aiModel} onChange={(e) => s.set({ aiModel: e.target.value.trim() })} /></div>
        <div className="cell"><input className="field" type="password" placeholder={t('ai_key')} value={s.aiKey} onChange={(e) => s.set({ aiKey: e.target.value.trim() })} /></div>
      </Group>
    </Sub>
  );
}

// MARK: Echo Link (phone ↔ PC)

function LinkDeviceSettings() {
  const selected = useLinkDevices((s) => s.selected);
  const name = useLinkDevices((s) => s.devices.find((d) => d.id === s.selected)?.name);
  return <Sub title={name ?? t('win_link_title')}>{selected ? <LinkDevicePage id={selected} /> : null}</Sub>;
}

function LinkSettings() {
  const [status, setStatus] = useState<LinkStatus | null>(null);
  const [mode, setMode] = useState<'app' | 'web'>('app');
  const [name, setName] = useState('');
  useEffect(() => {
    const refresh = () => void api.link.status().then((s) => { setStatus(s); setName((n) => n || s.name); });
    refresh();
    const off = on('link:changed', refresh);
    const id = window.setInterval(refresh, 8000);
    return () => { off(); window.clearInterval(id); };
  }, []);
  if (!status) return <Sub title={t('win_link_title')}><div className="empty"><Spinner /></div></Sub>;
  const features = ['remote', 'phone_remote', 'to_phone', 'to_pc', 'lists', 'handoff'];
  return (
    <Sub title={t('win_link_title')}>
      <div className="row gap16" style={{ padding: '0 4px 24px' }}>
        <span className="cell-icon" style={{ width: 60, height: 60, borderRadius: 18, background: 'rgba(10,132,255,0.14)', color: '#0a84ff' }}><Icon name="laptopcomputer.and.iphone" size={30} /></span>
        <div className="col gap4"><span className="title2">{t('win_link_intro_title')}</span><span className="subhead secondary">{t('win_link_intro_detail')}</span></div>
      </div>
      <Group footer={t('win_link_enable_detail')}>
        <Cell icon="wifi" color="#0a84ff" title={t('win_link_enable')} subtitle={status.enabled ? (status.running ? t('win_link_running') : t('win_link_starting')) : undefined}>
          <Toggle on={status.enabled} onChange={async (v) => setStatus(await api.link.setEnabled(v))} />
        </Cell>
      </Group>
      {status.enabled && (
        <>
          <Group title={t('win_link_connect')}>
            <div className="link-pair">
              <Segmented value={mode} onChange={setMode} options={[{ value: 'app', label: t('win_link_mode_app') }, { value: 'web', label: t('win_link_mode_web') }]} />
              <div className="link-pair-body">
                {(mode === 'app' ? status.appQR : status.webQR)
                  ? <img className="link-qr" src={mode === 'app' ? status.appQR : status.webQR} alt="QR" />
                  : <div className="link-qr center secondary caption">{t('win_link_no_network')}</div>}
                <div className="col gap10" style={{ minWidth: 0 }}>
                  <span className="secondary subhead" style={{ lineHeight: 1.45 }}>{t(mode === 'app' ? 'win_link_steps_app' : 'win_link_steps_web')}</span>
                  <div>
                    <div className="caption secondary">{t('win_link_code')}</div>
                    <div className="link-code mono-digits">{status.code.slice(0, 3)} {status.code.slice(3)}</div>
                  </div>
                  <div>
                    <div className="caption secondary">{t('win_link_address')}</div>
                    {status.addresses.length ? status.addresses.map((a) => <div key={a} className="mono-digits" style={{ fontWeight: 600, userSelect: 'text' }}>{mode === 'web' ? `http://${a}` : a}</div>) : <div className="secondary">—</div>}
                  </div>
                  <button className="btn btn-small" style={{ alignSelf: 'flex-start' }} onClick={async () => setStatus(await api.link.renew())}><Icon name="arrow.clockwise" size={14} />{t('win_link_new_code')}</button>
                </div>
              </div>
            </div>
          </Group>
          <Group title={t('win_link_devices')} footer={t('win_link_devices_detail_2')}>
            <LinkDeviceCells open={(d) => { useLinkDevices.setState({ selected: d.id }); go('linkDevice'); }}
              forget={async (d) => { if (await confirm({ title: t('echolink_forget_title'), message: t('win_link_forget_detail', d.name), confirm: t('win_link_forget'), destructive: true })) setStatus(await api.link.forget(d.id)); }} />
          </Group>
          <Group title={t('win_link_pc_name')}>
            <div className="cell"><input className="field" value={name} onChange={(e) => setName(e.target.value)} onBlur={async () => setStatus(await api.link.rename(name))} /></div>
          </Group>
        </>
      )}
      <Group title={t('win_link_features')}>
        {features.map((f) => <Cell key={f} icon={f === 'phone_remote' ? 'iphone' : f === 'remote' ? 'slider.horizontal.3' : f === 'handoff' ? 'airplay.audio' : f === 'lists' ? 'music.note.list' : 'arrow.up.arrow.down'} color="#0a84ff" title={t('win_link_feature_' + f)} subtitle={t('win_link_feature_' + f + '_detail')} />)}
      </Group>
    </Sub>
  );
}
