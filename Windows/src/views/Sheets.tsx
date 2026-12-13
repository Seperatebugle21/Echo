import { useEffect, useMemo, useState, type ReactNode } from 'react';
import type { OnlineAlbum, Song } from '../../shared/types';
import { t, useLanguage } from '../i18n';
import { albumGroups, musicSongs, playlistSongs, sortedSongs, useLibrary } from '../store/library';
import { usePlayer } from '../store/player';
import { useSettings } from '../store/settings';
import { toast, useUI, type Sheet } from '../store/ui';
import { usePodcasts } from '../store/podcasts';
import { useFetch } from '../store/fetch';
import { Icon } from '../components/Icon';
import { Artwork, PlaylistArtwork } from '../components/Artwork';
import { Cell, Group, SearchField, Segmented, Spinner, Toggle, Empty } from '../components/controls';
import { api, coverURL, fileURL } from '../lib/bridge';
import { comparisonsFor, isDateField, isTextField, presetDefinition, presets, rule, smartFields, smartSorts, evaluate, type SmartDefinition, type SmartPreset } from '../lib/smart';
import { fuzzyFilter } from '../lib/search';
import { RouteView } from './Router';
import { SettingsView } from './Settings';
import { SearchView } from './Search';
import { Intelligence } from './Intelligence';
import { ShareReceiveSheet, ShareSheet } from './Share';
import { PhoneSignInSheet, SendToFriendsSheet, SharePlaylistSheet } from './Online';
import { AccountConflictSheet } from './AccountPlaylists';

export function SheetFrame({ children, title, onDone, doneLabel, leading, medium, wide, closeOnly }: { children: ReactNode; title?: string; onDone?: () => void | Promise<void | boolean> | boolean; doneLabel?: string; leading?: ReactNode; medium?: boolean; wide?: boolean; closeOnly?: boolean }) {
  const [closing, setClosing] = useState(false);
  const close = () => { setClosing(true); window.setTimeout(() => useUI.getState().closeSheet(), 300); };
  useEffect(() => {
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape') { e.stopPropagation(); close(); } };
    window.addEventListener('keydown', key);
    return () => window.removeEventListener('keydown', key);
  }, []);
  return (
    <>
      <div className={`sheet-backdrop ${closing ? 'closing' : ''}`} onClick={close} />
      <div className={`sheet ${medium ? 'medium' : ''} ${closing ? 'closing' : ''}`} style={wide ? { width: 'min(940px, 100vw)' } : undefined} role="dialog" aria-modal>
        {title !== undefined && (
          <div className="sheet-header">
            {leading ?? <button className="icon-btn" style={{ background: 'var(--fill-2)' }} aria-label={t('action_close')} onClick={close}><Icon name="xmark" size={17} weight={2.6} /></button>}
            <span className="sheet-title truncate">{title}</span>
            {onDone && !closeOnly
              ? <button className="icon-btn" style={{ background: 'var(--accent)', color: 'var(--on-accent)' }} aria-label={doneLabel ?? t('action_done')} title={doneLabel ?? t('action_done')} onClick={async () => { const r = await onDone(); if (r !== false) close(); }}><Icon name="checkmark" size={18} weight={3} /></button>
              : <span style={{ width: 44 }} />}
          </div>
        )}
        {children}
      </div>
    </>
  );
}

function NavigatorSheet({ root }: { root: 'settings' | 'search' }) {
  const stack = useUI((s) => s.sheetStack);
  const top = stack[stack.length - 1];
  return (
    <SheetFrame wide>
      <div className="sheet-nav">
        <button className="icon-btn sheet-close" aria-label={t('action_close')} onClick={() => useUI.getState().closeSheet()}><Icon name="xmark" size={17} weight={2.6} /></button>
        <div className="stack-layer" style={{ display: top ? 'none' : undefined }}>{root === 'settings' ? <SettingsView inSheet /> : <SearchView inSheet />}</div>
        {stack.map((route, i) => <div key={i} className="stack-layer stack-enter" style={{ display: i === stack.length - 1 ? undefined : 'none' }}><RouteView route={route} /></div>)}
      </div>
    </SheetFrame>
  );
}

// MARK: Playlist picker

function PlaylistPicker({ songs }: { songs: Song[] }) {
  useLanguage();
  const lib = useLibrary();
  const ui = useUI.getState();
  const editable = lib.playlists.filter((p) => !p.smart);
  return (
    <SheetFrame title={t('action_add_to_playlist')} medium>
      <div className="sheet-body">
        <Group>
          <Cell icon="plus" color="var(--accent)" title={t('create_playlist_navigation_title')} onClick={() => { ui.closeSheet(); setTimeout(() => ui.openSheet({ kind: 'playlistEditor', addSongs: songs }), 320); }} />
        </Group>
        {editable.length > 0 && (
          <Group>
            {editable.map((p) => (
              <button key={p.id} className="cell" style={{ ['--inset' as any]: '76px' }} onClick={() => {
                const added = lib.addToPlaylist(p.id, songs.map((s) => s.id));
                toast(added ? t('win_added_to', p.name) : t('win_already_in', p.name), added ? 'checkmark.circle.fill' : 'info.circle.fill');
                ui.closeSheet();
              }}>
                <PlaylistArtwork cover={p.cover} songs={playlistSongs(lib, p)} size={48} radius={8} />
                <span className="col grow"><span>{p.name}</span><span className="caption secondary">{t('libraryview_songs_count', p.songIds.length)}</span></span>
                {songs.length === 1 && p.songIds.includes(songs[0].id) && <Icon name="checkmark" size={17} className="accent" />}
              </button>
            ))}
          </Group>
        )}
      </div>
    </SheetFrame>
  );
}

// MARK: Playlist editor (normal and smart)

function SmartRulesEditor({ value, onChange }: { value: SmartDefinition; onChange: (d: SmartDefinition) => void }) {
  const set = (patch: Partial<SmartDefinition>) => onChange({ ...value, ...patch });
  return (
    <>
      <Group title={t('smart_presets')}>
        <div className="row gap8" style={{ padding: 12, flexWrap: 'wrap' }}>
          {presets.map((p) => <button key={p} className="pill press" style={{ height: 32 }} onClick={() => onChange(presetDefinition(p as SmartPreset))}>{t('smart_preset_' + p)}</button>)}
        </div>
      </Group>
      <Group title={t('smart_rules')}>
        <div className="cell"><span className="grow">{t('smart_match')}</span><Segmented value={value.matchAll} onChange={(v) => set({ matchAll: v })} options={[{ value: true, label: t('smart_all') }, { value: false, label: t('smart_any') }]} /></div>
        {value.rules.map((r, i) => {
          const update = (patch: Partial<typeof r>) => set({ rules: value.rules.map((x, j) => (j === i ? { ...x, ...patch } : x)) });
          return (
            <div key={r.id} className="cell" style={{ flexWrap: 'wrap', gap: 8 }}>
              <select className="field" style={{ width: 150, height: 34 }} value={r.field} onChange={(e) => { const field = e.target.value as typeof r.field; update({ field, comparison: comparisonsFor(field)[0] }); }}>
                {smartFields.map((f) => <option key={f} value={f}>{t('smart_field_' + f)}</option>)}
              </select>
              <select className="field" style={{ width: 200, height: 34 }} value={r.comparison} onChange={(e) => update({ comparison: e.target.value as any })}>
                {comparisonsFor(r.field).map((c) => <option key={c} value={c}>{t('smart_compare_' + c)}</option>)}
              </select>
              {r.comparison !== 'missing' && (isTextField(r.field)
                ? <input className="field" style={{ width: 160, height: 34 }} value={r.text} placeholder={t('smart_value')} onChange={(e) => update({ text: e.target.value })} />
                : r.field === 'favorite' ? <Segmented value={r.value !== 0} onChange={(v) => update({ value: v ? 1 : 0 })} options={[{ value: true, label: t('win_yes') }, { value: false, label: t('win_no') }]} />
                : <input className="field" type="number" style={{ width: 100, height: 34 }} value={r.value} onChange={(e) => update({ value: Number(e.target.value) })} />)}
              {r.comparison === 'range' && <input className="field" type="number" style={{ width: 100, height: 34 }} value={r.upper} placeholder={t('smart_upper')} onChange={(e) => update({ upper: Number(e.target.value) })} />}
              {r.field === 'playCount' && (
                <select className="field" style={{ width: 150, height: 34 }} value={r.periodDays ?? ''} onChange={(e) => update({ periodDays: e.target.value ? Number(e.target.value) : null })}>
                  <option value="">{t('smart_all_time')}</option>
                  {[7, 30, 90, 365].map((d) => <option key={d} value={d}>{t('smart_days', d)}</option>)}
                </select>
              )}
              {isDateField(r.field) && r.comparison !== 'missing' && <span className="caption secondary">{t('smart_day')}</span>}
              <span className="grow" />
              <button className="icon-btn" aria-label={t('action_remove')} onClick={() => set({ rules: value.rules.filter((_, j) => j !== i) })}><Icon name="minus.circle.fill" size={20} style={{ color: '#ff453a' }} /></button>
            </div>
          );
        })}
        <Cell icon="plus" title={t('smart_add_rule')} onClick={() => set({ rules: [...value.rules, rule()] })} />
      </Group>
      <Group>
        <div className="cell"><span className="grow">{t('smart_order')}</span>
          <select className="field" style={{ width: 200, height: 34 }} value={value.sort} onChange={(e) => set({ sort: e.target.value as any })}>{smartSorts.map((s) => <option key={s} value={s}>{t('smart_sort_' + s)}</option>)}</select>
        </div>
        <div className="cell"><span className="grow">{t('smart_limit')}</span><Toggle on={value.limit != null} onChange={(v) => set({ limit: v ? 50 : null })} /></div>
        {value.limit != null && <div className="cell"><span className="grow">{t('smart_limit_count', value.limit)}</span><input className="field" type="number" min={1} style={{ width: 100, height: 34 }} value={value.limit} onChange={(e) => set({ limit: Math.max(1, Number(e.target.value)) })} /></div>}
      </Group>
    </>
  );
}

function PlaylistEditor({ playlistId, smart: startSmart, addSongs }: { playlistId?: string; smart?: boolean; addSongs?: Song[] }) {
  useLanguage();
  const lib = useLibrary();
  const existing = lib.playlists.find((p) => p.id === playlistId);
  const [name, setName] = useState(existing?.name ?? '');
  const [description, setDescription] = useState(existing?.description ?? '');
  const [cover, setCover] = useState(existing?.cover);
  const [smart, setSmart] = useState<boolean>(existing ? !!existing.smart : !!startSmart);
  const [def, setDef] = useState<SmartDefinition>(existing?.smart ?? presetDefinition('mostPlayed'));
  const [covers, setCovers] = useState<string[]>([]);
  useEffect(() => { void api.library.builtinCovers().then(setCovers); }, []);
  const preview = useMemo(() => (smart ? evaluate(def, musicSongs(lib), new Set(lib.favorites)) : []), [smart, def, lib.revision]);
  const save = () => {
    const finalName = name.trim() || (smart ? t('smart_editor_title') : t('create_playlist_navigation_title'));
    if (existing) lib.updatePlaylist(existing.id, { name: finalName, description: description.trim() || undefined, cover, smart: smart ? def : undefined, nameKey: undefined });
    else {
      const p = lib.createPlaylist({ name: finalName, description: description.trim() || undefined, cover, smart: smart ? def : undefined, songIds: addSongs?.map((s) => s.id) ?? [] });
      useUI.getState().push({ name: 'playlist', id: p.id });
    }
  };
  const chooseImage = async () => {
    const file = await api.library.pickImage();
    if (!file) return;
    const data = await (await fetch(fileURL(file))).arrayBuffer();
    // Square crop to 1024 px, like the iOS cover editor.
    const img = await createImageBitmap(new Blob([data]));
    const side = Math.min(img.width, img.height);
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = Math.min(1024, side);
    canvas.getContext('2d')!.drawImage(img, (img.width - side) / 2, (img.height - side) / 2, side, side, 0, 0, canvas.width, canvas.height);
    const blob = await new Promise<Blob>((r) => canvas.toBlob((b) => r(b!), 'image/jpeg', 0.9));
    const saved = await api.library.saveCover(`${crypto.randomUUID()}.jpg`, Array.from(new Uint8Array(await blob.arrayBuffer())));
    setCover({ kind: 'custom', name: saved });
  };
  return (
    <SheetFrame title={existing ? t('action_edit_playlist') : smart ? t('smart_editor_title') : t('create_playlist_navigation_title')} onDone={save}>
      <div className="sheet-body">
        <div className="row gap16" style={{ marginBottom: 22, alignItems: 'flex-start' }}>
          <div style={{ position: 'relative' }}>
            <PlaylistArtwork cover={cover} songs={smart ? preview : (existing ? playlistSongs(lib, existing) : addSongs ?? [])} size={132} radius={18} />
            <button className="cover-edit" onClick={chooseImage} aria-label={t('win_choose_image')} title={t('win_choose_image')}><Icon name="photo" size={16} /></button>
          </div>
          <div className="col grow gap10">
            <input className="field" autoFocus placeholder={t('playlist_name_placeholder')} value={name} onChange={(e) => setName(e.target.value)} style={{ fontSize: 20, fontWeight: 700, height: 48 }} />
            <textarea className="field" rows={2} placeholder={t('win_description')} value={description} onChange={(e) => setDescription(e.target.value)} />
            {!existing?.songIds.length && <Segmented value={smart} onChange={setSmart} options={[{ value: false, label: t('collection_kind_playlist') }, { value: true, label: t('smart_editor_title') }]} />}
          </div>
        </div>
        <Group title={t('win_cover')}>
          <div className="cover-picker">
            <button className={`cover-choice ${!cover ? 'on' : ''}`} onClick={() => setCover(undefined)} title={t('win_cover_auto')}><div className="center" style={{ width: '100%', height: '100%', background: 'var(--fill)' }}><Icon name="square.grid.2x2.fill" size={22} /></div></button>
            {covers.map((c) => <button key={c} className={`cover-choice ${cover?.name === c ? 'on' : ''}`} onClick={() => setCover({ kind: 'builtin', name: c })}><img src={coverURL(c)} alt="" loading="lazy" /></button>)}
          </div>
        </Group>
        {smart && (
          <>
            <SmartRulesEditor value={def} onChange={setDef} />
            <Group title={t('smart_matches', preview.length)} footer={t('smart_automatic_detail')}>
              {preview.slice(0, 8).map((s) => <div key={s.id} className="cell" style={{ ['--inset' as any]: '68px' }}><Artwork song={s} size={40} radius={7} /><span className="col grow"><span className="truncate">{s.title}</span><span className="caption secondary truncate">{s.artist}</span></span></div>)}
              {!preview.length && <div className="cell secondary">{t('smart_empty')}</div>}
            </Group>
          </>
        )}
      </div>
    </SheetFrame>
  );
}

function SongPicker({ playlistId }: { playlistId: string }) {
  const lib = useLibrary();
  const playlist = lib.playlists.find((p) => p.id === playlistId);
  const [query, setQuery] = useState('');
  const [chosen, setChosen] = useState<string[]>([]);
  const all = sortedSongs(lib);
  const list = query.trim() ? fuzzyFilter(all, query, (s) => [s.title, s.artist, s.album ?? '']) : all;
  return (
    <SheetFrame title={t('playlist_add_songs')} onDone={() => { lib.addToPlaylist(playlistId, chosen); if (chosen.length) toast(t('win_added_to', playlist?.name ?? ''), 'checkmark.circle.fill'); }}>
      <div style={{ padding: '0 18px 10px' }}><SearchField value={query} onChange={setQuery} placeholder={t('songsview_search_prompt')} autoFocus /></div>
      <div className="sheet-body" style={{ padding: 0 }}>
        {list.slice(0, 500).map((s) => {
          const inList = playlist?.songIds.includes(s.id);
          const on = chosen.includes(s.id);
          return (
            <button key={s.id} className="song-row" disabled={inList} style={{ opacity: inList ? 0.45 : 1 }} onClick={() => setChosen(on ? chosen.filter((x) => x !== s.id) : [...chosen, s.id])}>
              <Artwork song={s} size={44} radius={7} />
              <span className="col grow" style={{ minWidth: 0 }}><span className="song-title truncate">{s.title}</span><span className="song-sub truncate">{s.artist}</span></span>
              <Icon name={on || inList ? 'checkmark.circle.fill' : 'circle'} size={22} style={{ color: on || inList ? 'var(--accent)' : 'var(--text-3)' }} />
            </button>
          );
        })}
      </div>
    </SheetFrame>
  );
}

// MARK: Edit song

function EditSong({ song }: { song: Song }) {
  const lib = useLibrary();
  const live = lib.byId.get(song.id) ?? song;
  const [f, setF] = useState({ title: live.title, artist: live.artist, album: live.album ?? '', genre: live.genre ?? '', year: live.year ? String(live.year) : '', track: live.trackNumber ? String(live.trackNumber) : '', lyrics: live.lyrics ?? '' });
  const field = (key: keyof typeof f, label: string, type = 'text') => (
    <div className="cell"><span style={{ width: 110 }} className="secondary">{label}</span><input className="field" type={type} value={f[key]} onChange={(e) => setF({ ...f, [key]: e.target.value })} /></div>
  );
  const save = () => {
    lib.updateSong(song.id, {
      title: f.title.trim() || live.title, artist: f.artist.trim() || live.artist, album: f.album.trim() || undefined, genre: f.genre.trim() || undefined,
      year: f.year ? Number(f.year) || undefined : undefined, trackNumber: f.track ? Number(f.track) || undefined : undefined,
      lyrics: f.lyrics.trim() || undefined, ...(f.lyrics !== (live.lyrics ?? '') ? { syncedLyrics: undefined, lyricsSource: f.lyrics.trim() ? 'Echo' : undefined } : {}),
      artistNames: undefined,
    });
  };
  return (
    <SheetFrame title={t('edit_song_navigation_title')} onDone={save}>
      <div className="sheet-body">
        <div className="col" style={{ alignItems: 'center', gap: 12, marginBottom: 20 }}>
          <Artwork song={live} size={180} radius={18} large shadow />
          <div className="row gap8">
            <button className="btn btn-small" onClick={async () => { const file = await api.library.pickImage(); if (file && await api.library.setArtwork(song.id, { file })) lib.updateSong(song.id, { artwork: (live.artwork ?? 0) + 1 }); }}><Icon name="photo" size={15} />{t('win_choose_image')}</button>
            {!!live.artwork && <button className="btn btn-small btn-destructive" onClick={async () => { await api.library.removeArtwork(song.id); lib.updateSong(song.id, { artwork: undefined }); }}>{t('action_remove')}</button>}
          </div>
        </div>
        <Group title={t('song_details_section')}>
          {field('title', t('song_title_placeholder'))}
          {field('artist', t('song_artist_placeholder'))}
          {field('album', t('smart_field_album'))}
          {field('genre', t('smart_field_genre'))}
          {field('year', t('smart_field_releaseYear'), 'number')}
          {field('track', t('win_track_number'), 'number')}
        </Group>
        <Group title={t('lyrics_navigation_title')}>
          <div className="cell"><textarea className="field" rows={8} value={f.lyrics} onChange={(e) => setF({ ...f, lyrics: e.target.value })} /></div>
        </Group>
        <p className="caption secondary" style={{ padding: '0 16px', userSelect: 'text' }}>{live.file}</p>
      </div>
    </SheetFrame>
  );
}

// MARK: Library add

function LibraryAdd() {
  const ui = useUI.getState();
  const after = (fn: () => void) => { ui.closeSheet(); setTimeout(fn, 320); };
  return (
    <SheetFrame title={t('library_add_title')} medium>
      <div className="sheet-body">
        <div className="add-grid">
          {[
            { icon: 'square.and.arrow.down', color: '#0a84ff', title: t('library_add_files'), action: () => after(() => void importMusic('files')) },
            { icon: 'folder', color: '#64d2ff', title: t('win_import_folder'), action: () => after(() => void importMusic('folder')) },
            { icon: 'music.note.list', color: '#bf5af2', title: t('library_add_playlist'), action: () => after(() => ui.openSheet({ kind: 'playlistEditor' })) },
            { icon: 'sparkles', color: '#ff9f0a', title: t('library_add_smart'), action: () => after(() => ui.openSheet({ kind: 'playlistEditor', smart: true })) },
            { icon: 'arrow.down.circle', color: '#30d158', title: t('library_add_fetch'), action: () => after(() => ui.setTab('fetch')) },
          ].map((x) => (
            <button key={x.title} className="add-tile press" onClick={x.action}>
              <span className="cell-icon" style={{ width: 48, height: 48, borderRadius: 14, background: `color-mix(in srgb, ${x.color} 16%, transparent)`, color: x.color }}><Icon name={x.icon} size={22} /></span>
              <span className="headline">{x.title}</span>
            </button>
          ))}
        </div>
        <p className="caption secondary" style={{ textAlign: 'center', marginTop: 16 }}>{t('win_drop_hint')}</p>
      </div>
    </SheetFrame>
  );
}

export async function importMusic(mode: 'files' | 'folder' | string[]): Promise<void> {
  const files = Array.isArray(mode) ? mode : await api.library.pick(mode);
  if (!files.length) return;
  const lib = useLibrary.getState();
  toast(t('songsview_importing'), 'square.and.arrow.down');
  const result = await api.library.import(files, lib.songs);
  lib.addSongs(result.added);
  if (result.added.length) toast(t('win_imported', result.added.length), 'checkmark.circle.fill');
  if (result.duplicates.length) toast(result.duplicates.length === 1 ? t('alert_duplicate_message', result.duplicates[0]) : t('win_duplicates', result.duplicates.length), 'info.circle.fill');
  if (result.failed.length) toast(t('win_import_failed', result.failed.length), 'exclamationmark.triangle.fill');
}

// MARK: Sleep timer

function SleepTimer() {
  const sleepAt = usePlayer((s) => s.sleepAt);
  const endOfSong = usePlayer((s) => s.sleepEndOfSong);
  const podcast = usePlayer((s) => !!s.queue[s.index]?.podcastEpisodeID);
  const [now, setNow] = useState(Date.now());
  useEffect(() => { const id = setInterval(() => setNow(Date.now()), 1000); return () => clearInterval(id); }, []);
  const set = (m: number | null, end = false) => { usePlayer.getState().setSleepTimer(m, end); useUI.getState().closeSheet(); };
  return (
    <SheetFrame title={t('sleep_title')} medium>
      <div className="sheet-body">
        <p className="secondary subhead" style={{ textAlign: 'center', margin: '0 0 18px' }}>{t('sleep_detail')}</p>
        {(sleepAt || endOfSong) && <div className="smart-card row gap10" style={{ marginBottom: 16 }}><Icon name="moon" size={20} className="accent" /><span className="grow headline">{endOfSong ? t(podcast ? 'sleep_end_episode' : 'sleep_end_song') : `${Math.max(0, Math.ceil((sleepAt! - now) / 60000))} min`}</span><button className="btn btn-small" onClick={() => set(null)}>{t('sleep_cancel')}</button></div>}
        <div className="add-grid">
          {[5, 10, 15, 30, 45, 60, 90].map((m) => <button key={m} className="add-tile press" style={{ minHeight: 70 }} onClick={() => set(m)}><span className="title3">{t('sleep_minutes', m)}</span></button>)}
          <button className="add-tile press" style={{ minHeight: 70 }} onClick={() => set(null, true)}><span className="headline">{t(podcast ? 'sleep_end_episode' : 'sleep_end_song')}</span></button>
        </div>
      </div>
    </SheetFrame>
  );
}

// MARK: Output device ("AirPlay" on Windows)

function OutputPicker() {
  const s = useSettings();
  const [devices, setDevices] = useState<MediaDeviceInfo[] | null>(null);
  useEffect(() => { void navigator.mediaDevices?.enumerateDevices().then((d) => setDevices(d.filter((x) => x.kind === 'audiooutput' && x.deviceId !== 'communications'))).catch(() => setDevices([])); }, []);
  return (
    <SheetFrame title={t('win_output_device')} medium>
      <div className="sheet-body">
        <Group footer={t('win_output_device_detail')}>
          {devices == null && <div className="cell"><Spinner /></div>}
          {devices?.map((d) => {
            const id = d.deviceId === 'default' ? '' : d.deviceId;
            return (
              <Cell key={d.deviceId} icon={/headphone|hoofdtelefoon|koptelefoon/i.test(d.label) ? 'music.mic' : /bluetooth|airpods|buds/i.test(d.label) ? 'radio' : 'hifispeaker'} color="#0a84ff"
                title={d.deviceId === 'default' ? `${t('win_system_default')}${d.label ? ' · ' + d.label.replace(/^Default - |^Standaard - /, '') : ''}` : d.label || d.deviceId.slice(0, 16)}
                onClick={() => { s.set({ outputDevice: id }); useUI.getState().closeSheet(); }}>
                {s.outputDevice === id && <Icon name="checkmark" size={18} className="accent" weight={3} />}
              </Cell>
            );
          })}
        </Group>
        <Group title={t('settingsview_audio')}>
          <div className="cell col" style={{ alignItems: 'stretch' }}>
            <span className="caption secondary">Volume · {Math.round(s.volume * 100)}%</span>
            <input type="range" min={0} max={1} step={0.01} value={s.volume} onChange={(e) => s.set({ volume: Number(e.target.value) })} style={{ accentColor: 'var(--accent)' }} />
          </div>
        </Group>
      </div>
    </SheetFrame>
  );
}

// MARK: Podcast transcript

function Transcript({ episodeId }: { episodeId: string }) {
  const episode = usePodcasts((p) => p.episodes[episodeId]);
  const [text, setText] = useState<string | null>(null);
  const [error, setError] = useState(false);
  useEffect(() => {
    if (!episode?.transcriptUrl) return;
    api.podcasts.transcript(episode.transcriptUrl).then((raw) => {
      let out = raw;
      if (/json/.test(episode.transcriptType ?? '')) { try { out = (JSON.parse(raw).segments ?? []).map((s: any) => (s.speaker ? `${s.speaker}: ` : '') + s.body).join('\n'); } catch { /* keep raw */ } }
      else if (/vtt|srt/.test(episode.transcriptType ?? '') || /-->/.test(raw)) out = raw.split(/\r?\n/).filter((l) => l && !/-->/.test(l) && !/^\d+$/.test(l) && l !== 'WEBVTT').join('\n');
      else if (/html/.test(episode.transcriptType ?? '')) out = raw.replace(/<[^>]+>/g, '\n').replace(/\n{2,}/g, '\n');
      setText(out.trim());
    }).catch(() => setError(true));
  }, [episode?.transcriptUrl]);
  return (
    <SheetFrame title={t('podcasts_transcript')}>
      <div className="sheet-body">
        {!episode?.transcriptUrl ? <Empty icon="text.bubble" title={t('podcasts_transcript_unavailable')} text={t('podcasts_transcript_unavailable_detail')} />
          : error ? <Empty icon="exclamationmark.triangle.fill" title={t('podcasts_transcript_error')} />
          : text == null ? <div className="empty"><Spinner /></div>
          : <div style={{ whiteSpace: 'pre-wrap', lineHeight: 1.6, userSelect: 'text' }}>{text}</div>}
      </div>
    </SheetFrame>
  );
}

// MARK: Find missing album songs

function AlbumMissing({ albumId }: { albumId: string }) {
  const lib = useLibrary();
  const album = albumGroups(lib).find((a) => a.id === albumId);
  const [results, setResults] = useState<OnlineAlbum[] | null>(null);
  const [error, setError] = useState(false);
  const [busy, setBusy] = useState<string | null>(null);
  useEffect(() => {
    if (!album) return;
    api.catalog.search(`${album.artist} ${album.name}`).then((r) => setResults(r.albums)).catch(() => setError(true));
  }, [albumId]);
  if (!album) return null;
  const choose = async (a: OnlineAlbum) => {
    setBusy(a.id);
    try {
      const collection = await api.catalog.album(a.id);
      const missing = collection.tracks.map((tr) => ({ ...tr, album: album.name }));
      const r = await useFetch.getState().download(missing);
      toast(t('album_completion_result', r.queued, r.skipped, 0), 'arrow.down.circle.fill');
      useUI.getState().closeSheet();
    } catch { toast(t('catalog_network_error'), 'exclamationmark.triangle.fill'); }
    finally { setBusy(null); }
  };
  return (
    <SheetFrame title={t('album_find_missing')}>
      <div className="sheet-body">
        <p className="secondary subhead" style={{ marginTop: 0 }}>{t('album_complete_hint')}</p>
        {error && <Empty icon="exclamationmark.triangle.fill" title={t('catalog_network_error')} />}
        {!results && !error && <div className="empty"><Spinner /></div>}
        {results && !results.length && <Empty icon="square.stack" title={t('album_no_matching_release')} />}
        {results && results.length > 0 && (
          <Group>
            {results.slice(0, 12).map((a) => (
              <button key={a.id} className="cell" style={{ ['--inset' as any]: '84px' }} onClick={() => void choose(a)} disabled={!!busy}>
                <Artwork url={a.artwork} size={56} radius={8} />
                <span className="col grow"><span className="headline">{a.title}</span><span className="caption secondary">{[a.artist, a.year].filter(Boolean).join(' · ')}</span></span>
                {busy === a.id ? <Spinner /> : <Icon name="arrow.down.circle" size={22} className="accent" />}
              </button>
            ))}
          </Group>
        )}
      </div>
    </SheetFrame>
  );
}

function SheetContent({ sheet }: { sheet: Sheet }) {
  switch (sheet.kind) {
    case 'settings': return <NavigatorSheet root="settings" />;
    case 'search': return <NavigatorSheet root="search" />;
    case 'playlistPicker': return <PlaylistPicker songs={sheet.songs} />;
    case 'playlistEditor': return <PlaylistEditor playlistId={sheet.playlistId} smart={sheet.smart} addSongs={sheet.addSongs} />;
    case 'songPicker': return <SongPicker playlistId={sheet.playlistId} />;
    case 'editSong': return <EditSong song={sheet.song} />;
    case 'libraryAdd': return <LibraryAdd />;
    case 'sleepTimer': return <SleepTimer />;
    case 'output': return <OutputPicker />;
    case 'transcript': return <Transcript episodeId={sheet.episodeId} />;
    case 'albumMissing': return <AlbumMissing albumId={sheet.albumId} />;
    case 'intelligence': return <SheetFrame wide><Intelligence /></SheetFrame>;
    case 'share': return <ShareSheet subject={sheet.subject} />;
    case 'shareReceive': return <ShareReceiveSheet payload={sheet.payload} />;
    case 'onlineSend': return <SendToFriendsSheet subject={sheet.subject} />;
    case 'onlineSharePlaylist': return <SharePlaylistSheet playlistId={sheet.playlistId} />;
    case 'onlinePhone': return <PhoneSignInSheet />;
    case 'onlineAccountConflict': return <AccountConflictSheet />;
    default: return null;
  }
}

export function SheetLayer() {
  useLanguage();
  const sheets = useUI((s) => s.sheets);
  return <>{sheets.map((sheet, i) => <SheetContent key={i + sheet.kind} sheet={sheet} />)}</>;
}
