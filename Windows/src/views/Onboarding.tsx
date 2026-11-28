import { useState } from 'react';
import { languages, setLanguage, t, useLanguage } from '../i18n';
import { useSettings } from '../store/settings';
import { Icon } from '../components/Icon';
import { Glass } from '../components/glass/Glass';
import { importMusic } from './Sheets';

// First launch: the same welcome story as on iOS, then straight into Echo.

const pages = [
  { key: 'welcome', icon: 'waveform', color: '#ff375f', features: [] as string[], chips: ['onboarding_welcome_chip_library', 'onboarding_welcome_chip_fetch', 'onboarding_welcome_chip_personal'] },
  { key: 'library', icon: 'square.stack.fill', color: '#bf5af2', features: ['songs', 'playlists', 'metadata'] },
  { key: 'fetch', icon: 'arrow.down.circle.fill', color: '#0a84ff', features: ['find', 'download', 'ready'] },
  { key: 'learning', icon: 'sparkles', color: '#ff9f0a', features: ['listens', 'adapts', 'discovery'] },
  { key: 'ready', icon: 'checkmark.circle.fill', color: '#30d158', features: [] },
];
const featureIcons: Record<string, string> = { songs: 'music.note', playlists: 'music.note.list', metadata: 'tag', find: 'magnifyingglass', download: 'arrow.down.circle', ready: 'checkmark.circle.fill', listens: 'waveform', adapts: 'arrow.clockwise', discovery: 'safari' };

export function Onboarding() {
  useLanguage();
  const [index, setIndex] = useState(0);
  const s = useSettings();
  const page = pages[index];
  const last = index === pages.length - 1;
  const finish = () => s.set({ onboarded: true });
  return (
    <div className="onboarding">
      <div className="onboarding-glow" style={{ ['--glow' as any]: page.color }} />
      <Glass radius={34} className="onboarding-card glass-strong">
        <div key={page.key} className="onboarding-page">
          <span className="onboarding-icon" style={{ color: page.color, background: `color-mix(in srgb, ${page.color} 16%, transparent)` }}><Icon name={page.icon} size={40} /></span>
          <h1 className="title1" style={{ textAlign: 'center' }}>{t(`onboarding_${page.key}_title`)}</h1>
          <p className="secondary" style={{ textAlign: 'center', margin: 0, lineHeight: 1.45, maxWidth: 420 }}>{t(`onboarding_${page.key}_subtitle`)}</p>
          {page.chips && <div className="row gap8" style={{ flexWrap: 'wrap', justifyContent: 'center', marginTop: 8 }}>{page.chips.map((c) => <span key={c} className="pill">{t(c)}</span>)}</div>}
          {page.features.length > 0 && (
            <div className="col gap12" style={{ marginTop: 10, width: '100%' }}>
              {page.features.map((f) => (
                <div key={f} className="row gap12" style={{ alignItems: 'flex-start' }}>
                  <span className="cell-icon" style={{ color: page.color, background: `color-mix(in srgb, ${page.color} 14%, transparent)` }}><Icon name={featureIcons[f]} size={17} /></span>
                  <div className="col"><span className="headline">{t(`onboarding_${page.key}_feature_${f}_title`)}</span><span className="caption secondary" style={{ lineHeight: 1.4 }}>{t(`onboarding_${page.key}_feature_${f}_body`)}</span></div>
                </div>
              ))}
            </div>
          )}
          {page.key === 'welcome' && (
            <select className="field" style={{ width: 220, marginTop: 12 }} value={s.language ?? ''} onChange={(e) => { s.set({ language: e.target.value || undefined }); void setLanguage(e.target.value || undefined); }}>
              <option value="">{t('appearance_system')}</option>
              {languages.map((l) => <option key={l.id} value={l.id}>{l.name}</option>)}
            </select>
          )}
          {last && (
            <div className="col gap8" style={{ width: '100%', marginTop: 8 }}>
              {['onboarding_ready_library', 'onboarding_ready_fetch', 'onboarding_ready_learning'].map((k) => <div key={k} className="row gap10"><Icon name="checkmark.circle.fill" size={18} style={{ color: '#30d158' }} /><span>{t(k)}</span></div>)}
              <button className="btn btn-tinted" style={{ marginTop: 10 }} onClick={() => { finish(); void importMusic('folder'); }}><Icon name="folder" size={17} />{t('win_import_folder')}</button>
              <p className="caption secondary" style={{ textAlign: 'center' }}>{t('onboarding_ready_footer')}</p>
            </div>
          )}
        </div>
        <div className="row gap10" style={{ width: '100%', marginTop: 24 }}>
          {index > 0 ? <button className="icon-btn" style={{ background: 'var(--fill-2)' }} aria-label={t('onboarding_back_accessibility')} onClick={() => setIndex(index - 1)}><Icon name="chevron.left" size={20} /></button> : <span style={{ width: 44 }} />}
          <div className="row gap6 grow" style={{ justifyContent: 'center' }}>{pages.map((_, i) => <span key={i} className={`dot ${i === index ? 'on' : ''}`} />)}</div>
          <button className="btn btn-accent" onClick={() => (last ? finish() : setIndex(index + 1))}>{last ? t('onboarding_done') : t('onboarding_continue')}</button>
        </div>
      </Glass>
    </div>
  );
}
