import type { AppInfo, FetchItem, PodcastEpisode, PodcastShow, Song } from '../../Windows/shared/types';
import { Native, fromBase64, log, toBase64 } from './native';
import * as store from './backend/store';
import * as fetchQueue from './backend/fetch';
import * as library from './backend/library';
import * as ytdlp from './backend/ytdlp';
import * as podcasts from './backend/podcasts';
import * as catalog from './backend/catalog';
import * as ytm from '../../Windows/electron/ytmusic';
import * as lyrics from '../../Windows/electron/lyrics';
import { request } from './backend/net';
import { safeFileName } from './backend/paths';

// window.echo for Android: the same channels the Windows interface uses over Electron IPC,
// answered by the backend modules above and the Java plugin.

type Handler = (...args: any[]) => unknown;
const listeners = new Map<string, Set<(...args: any[]) => void>>();

export function send(channel: string, ...args: unknown[]): void {
  for (const fn of listeners.get(channel) ?? []) { try { fn(...args); } catch (e) { log('listener', channel, e); } }
}

let restoring = false;
const RESTORED_FLAG = 'echo:restored';

const handlers: Record<string, Handler> = {
  'store:load': (key: string) => store.load(key),
  'store:save': (key: string, value: unknown) => { if (!restoring) store.save(key, value); },
  'store:flush': () => (restoring ? undefined : store.flush()),

  'library:pick': async (mode: 'files' | 'folder') => (await Native.pickAudio({ folder: mode === 'folder' })).uris ?? [],
  'library:import': (files: string[], existing: Song[]) => library.importFiles(files, existing, (done, total) => send('library:import-progress', done, total)),
  'library:delete': (songs: Song[]) => library.deleteSongFiles(songs),
  'library:exists': async (files: string[]) => (await Native.exists({ paths: files })).result,
  'library:reveal': () => undefined,
  'library:set-artwork': async (id: string, source: { file?: string; url?: string; data?: number[] }) => {
    if (source.data) return (await Native.saveArtwork({ id, data: toBase64(new Uint8Array(source.data)) })).ok;
    if (source.file) return (await Native.saveArtwork({ id, path: source.file })).ok;
    if (source.url) return (await Native.saveArtwork({ id, url: source.url })).ok;
    return false;
  },
  'library:pick-image': async () => (await Native.pickImage()).path ?? null,
  'library:remove-artwork': (id: string) => Native.removeArtwork({ id }),
  'library:copy-artwork': (from: string, to: string) => Native.copyArtwork({ from, to }),
  'library:save-cover': async (name: string, data: number[]) => (await Native.saveCover({ name, data: toBase64(new Uint8Array(data)) })).name,
  'library:builtin-covers': async () => (await Native.builtinCovers()).names ?? [],

  'tools:status': (latest?: boolean) => ytdlp.status(!!latest),
  'tools:update': () => ytdlp.update(),

  'catalog:search': (q: string) => ytm.search(q),
  'catalog:album': (id: string) => ytm.album(id),
  'catalog:playlist': (id: string) => ytm.playlist(id),
  'catalog:artist': (id: string) => ytm.artistPage(id),
  'catalog:youtube': (q: string) => ytdlp.searchYouTube(q, 20),
  'catalog:resolve': (url: string) => catalog.resolve(url),

  'fetch:list': () => fetchQueue.list(),
  'fetch:enqueue': (items: Partial<FetchItem>[]) => fetchQueue.enqueue(items),
  'fetch:cancel': (id: string) => fetchQueue.cancel(id),
  'fetch:cancel-all': () => fetchQueue.cancelAll(),
  'fetch:retry': (id: string) => fetchQueue.retry(id),
  'fetch:clear': () => fetchQueue.clearFinished(),
  'fetch:claim': (ids?: string[]) => fetchQueue.claim(ids),
  'fetch:settings': () => fetchQueue.settings(),
  'fetch:set-settings': (s: any) => fetchQueue.setSettings(s),

  'lyrics:find': (q: any) => lyrics.find(q),
  'lyrics:musixmatch-token': () => lyrics.requestMusixmatchToken(),

  'ai:chat': async (base: string, key: string, body: unknown) => {
    const url = new URL(base.replace(/\/$/, '') + '/chat/completions');
    if (url.protocol !== 'https:' && url.hostname !== 'localhost' && url.hostname !== '127.0.0.1') throw new Error('ai_error_endpoint');
    const response = await request(url.href, { method: 'POST', headers: { 'Content-Type': 'application/json', ...(key ? { Authorization: `Bearer ${key}` } : {}) }, body: JSON.stringify(body), timeout: 120000 });
    const text = await response.text();
    if (!response.ok) throw new Error(`HTTP ${response.status}: ${text.slice(0, 300)}`);
    return JSON.parse(text);
  },

  'podcasts:search': (term: string, country: string) => podcasts.search(term, country),
  'podcasts:top': (country: string) => podcasts.top(country),
  'podcasts:feed': (show: PodcastShow) => podcasts.feed(show),
  'podcasts:transcript': (url: string) => podcasts.transcript(url),
  'podcasts:download': (episode: PodcastEpisode) => podcasts.download(episode, (f) => send('podcasts:download-progress', episode.id, f)),
  'podcasts:remove': (file: string) => podcasts.removeDownload(file),

  'backup:create': async (includeMusic: boolean) => {
    await store.flush();
    const r = await Native.backupCreate({ includeMusic });
    return r.path ? { ...r.summary, path: r.path } : null;
  },
  'backup:pick': async () => {
    const r = await Native.backupPick();
    return r.path ? { path: r.path, summary: r.summary } : null;
  },
  'backup:restore': async (path: string) => {
    await store.flush();
    restoring = true;
    try { await Native.backupRestore({ path }); }
    catch (e) { restoring = false; throw e; }
    sessionStorage.setItem(RESTORED_FLAG, '1');
    location.reload();
  },

  // Echo Share: the same protocol as the iPhone app (Documentation/EchoShare.md).
  'share:start': async (list: string, code: string, files: { file: string; ext: string; artwork?: string }[]) => {
    const h = await Native.shareStart({ list, code, files });
    return h.addresses.length ? { a: h.addresses, p: h.port, k: h.token } : null;
  },
  'share:stop': () => Native.shareStop(),
  'share:find': async (code: string) => {
    const { host } = await Native.shareFind({ code, timeout: 8000 });
    return host ? { a: host.addresses, p: host.port, k: host.token } : null;
  },
  'share:get': async (url: string) => {
    const r = await Native.http({ url, timeout: 4000 });
    if (r.status >= 400) return null;
    return new TextDecoder().decode(fromBase64(r.data));
  },
  'share:receive': async (url: string, id: string, baseName: string) => (await Native.shareReceive({ url, id, baseName })).file,
  'share:scan': async () => (await Native.shareScan()).value ?? null,
  'share:pending': async () => (await Native.sharePending()).url ?? null,
  'online:pending': async () => (await Native.onlinePending()).url ?? null,
  'online:oauth': async () => null,
  'online:prepare-audio': (file: string) => Native.onlinePrepareAudio({ file }),
  'online:discard-audio': (file: string) => Native.onlineDiscardAudio({ file }),
  'share:send': (text: string) => Native.shareText({ text }),
  'clipboard:read': async () => (await Native.clipboardRead()).text ?? '',
  'clipboard:write': (text: string) => Native.clipboardWrite({ text }),

  // Echo Link (phone ↔ PC) runs on the Windows app; Android is a phone itself.
  'link:status': () => ({ enabled: false, running: false, port: 0, code: '', name: '', addresses: [], devices: [], appLink: '', webLink: '', appQR: '', webQR: '' }),
  'link:set-enabled': () => handlers['link:status'](),
  'link:renew': () => handlers['link:status'](),
  'link:forget': () => handlers['link:status'](),
  'link:rename': () => handlers['link:status'](),
  'link:player': () => undefined,
  'link:devices': () => [],
  'link:device-library': () => null,
  'link:device-job': () => false,

  // This phone as a client of Echo for Windows (Windows/src/lib/linkClient.ts).
  'link-client:request': async (url: string, method: string, token: string, body?: unknown) => {
    const headers: Record<string, string> = { Authorization: `Bearer ${token}` };
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const r = await Native.http({ url, method, headers, body: body === undefined ? undefined : JSON.stringify(body), timeout: url.includes('/api/device/inbox') ? 40000 : 15000 });
    const text = new TextDecoder().decode(fromBase64(r.data));
    let data: any = null;
    try { data = text ? JSON.parse(text) : null; } catch { data = text; }
    return { status: r.status, data };
  },
  // Straight into Echo's music folder, so importing keeps the file where it is.
  'link-client:download': async (url: string, token: string, name: string) => {
    const ext = (name.match(/\.[a-z0-9]{2,5}$/i)?.[0] ?? '.mp3').toLowerCase();
    const dir = await library.musicFolder();
    const base = await library.uniqueFile(dir, safeFileName(name.slice(0, name.length - ext.length)), ext);
    return (await Native.downloadFile({ id: 'link', url, name: base + ext, folder: 'music', headers: { Authorization: `Bearer ${token}` } })).path;
  },
  'link-client:discard': (path: string) => Native.deleteFiles({ paths: [path] }),
  'link-client:upload': async (url: string, token: string, path: string) => {
    const r = await Native.uploadFile({ url, path, headers: { Authorization: `Bearer ${token}` } });
    let data: any = null;
    try { data = r.text ? JSON.parse(r.text) : null; } catch { data = r.text; }
    return { status: r.status, data };
  },
  'link-client:artwork-file': async (id: string) => `${(await Native.info()).dataPath}/artwork/${id}.jpg`,

  'app:info': async (): Promise<AppInfo> => {
    const i = await Native.info();
    const restored = sessionStorage.getItem(RESTORED_FLAG) === '1';
    sessionStorage.removeItem(RESTORED_FLAG);
    return { version: i.version, platform: 'android', dataPath: i.dataPath, musicFolder: i.musicFolder, electron: `Android ${i.android}`, chrome: i.device, locale: i.locale || navigator.language, restored };
  },
  'app:open-external': (url: string) => Native.openExternal({ url }),
  'app:open-path': () => undefined,
  'app:choose-folder': () => null,
  'app:title-bar': (symbolColor: string) => {
    const light = symbolColor.toLowerCase() !== '#000000';
    document.documentElement.style.colorScheme = light ? 'dark' : 'light';
    return Native.systemBars({ light });
  },
  'app:player': () => undefined,
  'app:progress': () => undefined,
  'app:notify': (title: string, body: string) => Native.notify({ title, body }),
  'app:clear-cache': () => Native.clearCache(),
  'app:log': (...args: unknown[]) => log('renderer', ...args),
  'app:read-log': async () => (await Native.readLog()).text,
  'app:icon': async () => (await Native.appIcon()).id,
  'app:set-icon': (id: string) => Native.setAppIcon({ id }),
};

export const androidBridge = {
  platform: 'android',
  media: location.origin + '/_echo/',
  async invoke<T>(channel: string, ...args: unknown[]): Promise<T> {
    const handler = handlers[channel];
    if (!handler) throw new Error(`Not available on Android: ${channel}`);
    try {
      return (await handler(...args)) as T;
    } catch (error) {
      log('ipc', channel, error);
      throw error instanceof Error ? error : new Error(String(error));
    }
  },
  on(channel: string, fn: (...args: any[]) => void): () => void {
    if (!listeners.has(channel)) listeners.set(channel, new Set());
    listeners.get(channel)!.add(fn);
    return () => { listeners.get(channel)?.delete(fn); };
  },
  pathForFile: () => '',
};

export async function installBridge(): Promise<void> {
  await store.init();
  fetchQueue.init((items, added) => {
    send('fetch:changed', items);
    if (added) send('fetch:added', added.item.id, added.song);
  });
  void Native.addListener('backupProgress', (e) => send('backup:progress', e.fraction));
  void Native.addListener('shareSent', (e) => send('share:sent', e.count));
  void Native.addListener('shareLink', (e) => send('share:link', e.url));
  void Native.addListener('authCallback', (e) => send('online:auth', e.url));
  void Native.addListener('shareProgress', (e) => send('share:progress', e.id, e.fraction));
  (window as any).echo = androidBridge;
  window.addEventListener('error', (e) => log('error', e.message, e.filename, e.lineno));
  window.addEventListener('unhandledrejection', (e) => log('unhandled rejection', String((e as PromiseRejectionEvent).reason)));
}

export { fromBase64 };
