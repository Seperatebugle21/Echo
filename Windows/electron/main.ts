import { app, BrowserWindow, dialog, ipcMain, nativeImage, nativeTheme, net, Notification, protocol, shell, session } from 'electron';
import fs from 'node:fs';
import path from 'node:path';
import { Readable } from 'node:stream';
import { pathToFileURL } from 'node:url';
import type { PlayerSnapshot, Song } from '../shared/types';
import { dirs, log, resource, isWindows, userData } from './paths';
import * as store from './store';
import * as library from './library';
import * as ytdlp from './ytdlp';
import * as ytm from './ytmusic';
import * as fetchQueue from './fetch';
import * as spotify from './spotify';
import * as lyrics from './lyrics';
import * as podcasts from './podcasts';
import * as backup from './backup';
import * as link from './link';
import * as online from './online';

app.setName('Echo');
// A separate profile for tests and previews.
if (process.env.ECHO_USER_DATA) app.setPath('userData', process.env.ECHO_USER_DATA);
if (isWindows) app.setAppUserModelId('com.echomusic.app');

protocol.registerSchemesAsPrivileged([
  { scheme: 'echo', privileges: { standard: true, secure: true, supportFetchAPI: true, stream: true, corsEnabled: true, bypassCSP: true } },
]);

let win: BrowserWindow | null = null;
let restoredBackup = false;
let player: PlayerSnapshot = { playing: false, hasSong: false };

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.on('second-instance', (_e, argv) => {
    if (win) { if (win.isMinimized()) win.restore(); win.focus(); }
    const files = argv.slice(1).filter((a) => library.isAudio(a) && fs.existsSync(a));
    if (files.length) win?.webContents.send('app:open-files', files);
  });
}

// MARK: echo:// media protocol

const MIME: Record<string, string> = {
  '.mp3': 'audio/mpeg', '.m4a': 'audio/mp4', '.mp4': 'audio/mp4', '.aac': 'audio/aac', '.flac': 'audio/flac', '.wav': 'audio/wav',
  '.ogg': 'audio/ogg', '.opus': 'audio/ogg', '.webm': 'audio/webm', '.wma': 'audio/x-ms-wma', '.aif': 'audio/aiff', '.aiff': 'audio/aiff',
  '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.webp': 'image/webp',
};
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Expose-Headers': 'Content-Range, Content-Length, Accept-Ranges' };

function serveFile(file: string, req: Request): Response {
  let stat: fs.Stats;
  try { stat = fs.statSync(file); } catch { return new Response('Not found', { status: 404, headers: CORS }); }
  const type = MIME[path.extname(file).toLowerCase()] ?? 'application/octet-stream';
  const range = req.headers.get('range')?.match(/bytes=(\d*)-(\d*)/);
  if (range && (range[1] || range[2])) {
    let start = range[1] ? Number(range[1]) : Math.max(0, stat.size - Number(range[2]));
    let end = range[1] && range[2] ? Number(range[2]) : stat.size - 1;
    end = Math.min(end, stat.size - 1);
    if (start > end) { start = 0; end = stat.size - 1; }
    const stream = fs.createReadStream(file, { start, end });
    return new Response(Readable.toWeb(stream) as ReadableStream, { status: 206, headers: { ...CORS, 'Content-Type': type, 'Content-Length': String(end - start + 1), 'Content-Range': `bytes ${start}-${end}/${stat.size}`, 'Accept-Ranges': 'bytes' } });
  }
  const stream = fs.createReadStream(file);
  return new Response(Readable.toWeb(stream) as ReadableStream, { status: 200, headers: { ...CORS, 'Content-Type': type, 'Content-Length': String(stat.size), 'Accept-Ranges': 'bytes', 'Cache-Control': type.startsWith('image') ? 'max-age=31536000' : 'no-cache' } });
}

function registerProtocol(): void {
  protocol.handle('echo', async (req) => {
    const url = new URL(req.url);
    const parts = url.pathname.split('/').filter(Boolean).map(decodeURIComponent);
    try {
      switch (url.host) {
        case 'file': {
          const file = parts.join('/');
          const ext = path.extname(file).toLowerCase();
          if (!MIME[ext]) return new Response('Forbidden', { status: 403 });
          return serveFile(path.isAbsolute(file) ? file : '/' + file, req);
        }
        case 'art': {
          const [id, size] = parts;
          if (!/^[\w-]+$/.test(id ?? '')) return new Response('Bad request', { status: 400 });
          const file = library.artworkPath(id, size === 'small' ? 'small' : 'large');
          return serveFile(fs.existsSync(file) ? file : library.artworkPath(id, 'large'), req);
        }
        case 'cover': {
          const name = path.basename(parts[0] ?? '');
          const custom = path.join(dirs.covers, name);
          return serveFile(fs.existsSync(custom) ? custom : resource('covers', name), req);
        }
        case 'remote': {
          const target = url.searchParams.get('u');
          if (!target || !/^https?:\/\//.test(target)) return new Response('Bad request', { status: 400 });
          const headers = new Headers({ 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Echo/1.0' });
          const r = req.headers.get('range');
          if (r) headers.set('Range', r);
          const upstream = await net.fetch(target, { headers });
          const out = new Headers(CORS);
          for (const h of ['content-type', 'content-length', 'content-range', 'accept-ranges', 'cache-control']) {
            const v = upstream.headers.get(h);
            if (v) out.set(h, v);
          }
          return new Response(upstream.body, { status: upstream.status, headers: out });
        }
      }
    } catch (error) {
      log('protocol error', req.url, error);
      return new Response('Error', { status: 500, headers: CORS });
    }
    return new Response('Not found', { status: 404, headers: CORS });
  });
}

// MARK: Window

function createWindow(): void {
  const bounds = store.load<{ x?: number; y?: number; width: number; height: number; maximized?: boolean }>('window');
  win = new BrowserWindow({
    width: bounds?.width ?? 1280,
    height: bounds?.height ?? 860,
    x: bounds?.x, y: bounds?.y,
    minWidth: 400, minHeight: 640,
    title: 'Echo',
    show: false,
    backgroundColor: '#131417',
    icon: resource('icon.png'),
    titleBarStyle: 'hidden',
    // Native Windows 11 caption buttons (snap layouts included) over Echo's own background.
    titleBarOverlay: isWindows ? { color: '#00000000', symbolColor: '#ffffff', height: 40 } : false,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      sandbox: true,
      spellcheck: false,
      backgroundThrottling: false,
      autoplayPolicy: 'no-user-gesture-required',
    },
  });
  if (bounds?.maximized) win.maximize();
  // Files opened with Echo from File Explorer ("Open with").
  win.webContents.once('did-finish-load', () => {
    const files = process.argv.slice(1).filter((a) => !a.startsWith('-') && library.isAudio(a) && fs.existsSync(a));
    if (files.length) setTimeout(() => send('app:open-files', files), 1500);
  });
  win.once('ready-to-show', () => win?.show());
  const saveBounds = () => {
    if (!win || win.isMinimized()) return;
    const maximized = win.isMaximized();
    const b = maximized ? store.load<any>('window') ?? win.getNormalBounds() : win.getBounds();
    store.save('window', { ...b, maximized });
  };
  win.on('resize', saveBounds);
  win.on('move', saveBounds);
  win.on('closed', () => { win = null; });
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:/.test(url)) void shell.openExternal(url);
    return { action: 'deny' };
  });
  win.webContents.on('will-navigate', (e, url) => {
    if (!url.startsWith('http://localhost:5173') && !url.startsWith('file:')) { e.preventDefault(); if (/^https?:/.test(url)) void shell.openExternal(url); }
  });
  const dev = process.env.ECHO_DEV_URL;
  if (dev) void win.loadURL(dev);
  else void win.loadFile(path.join(__dirname, '..', 'dist', 'index.html'));
  updateThumbar();
}

function send(channel: string, ...args: unknown[]): void {
  if (win && !win.isDestroyed()) win.webContents.send(channel, ...args);
}

// MARK: Taskbar buttons (previous / play-pause / next)

function icon(name: string) {
  const file = resource('thumbar', name + '.png');
  return fs.existsSync(file) ? nativeImage.createFromPath(file) : nativeImage.createEmpty();
}

function updateThumbar(): void {
  if (!win || !isWindows) return;
  win.setThumbarButtons(player.hasSong ? [
    { tooltip: 'Previous', icon: icon('previous'), click: () => send('player:command', 'previous') },
    { tooltip: player.playing ? 'Pause' : 'Play', icon: icon(player.playing ? 'pause' : 'play'), click: () => send('player:command', 'toggle') },
    { tooltip: 'Next', icon: icon('next'), click: () => send('player:command', 'next') },
  ] : []);
  win.setTitle(player.title ? `${player.title} – ${player.artist ?? ''} · Echo` : 'Echo');
}

// MARK: IPC

function onlineOAuth(url: string, callback: string): Promise<string | null> {
  if (!/^https:\/\//.test(url)) return Promise.resolve(null);
  return new Promise((resolve) => {
    let done = false;
    const auth = new BrowserWindow({
      width: 480, height: 720, parent: win ?? undefined, modal: false, autoHideMenuBar: true, title: 'Echo Online',
      webPreferences: { partition: 'persist:echo-online-auth', sandbox: true, contextIsolation: true, nodeIntegration: false },
    });
    const finish = (value: string | null) => {
      if (done) return;
      done = true;
      resolve(value);
      if (!auth.isDestroyed()) auth.close();
    };
    const check = (event: { preventDefault(): void }, target: string) => {
      if (target.startsWith(callback)) { event.preventDefault(); finish(target); }
    };
    auth.webContents.on('will-redirect', (event, target) => check(event, target));
    auth.webContents.on('will-navigate', (event, target) => check(event, target));
    auth.webContents.setWindowOpenHandler(({ url: target }) => {
      if (target.startsWith(callback)) finish(target);
      else if (/^https:\/\//.test(target)) auth.loadURL(target);
      return { action: 'deny' };
    });
    auth.on('closed', () => finish(null));
    auth.loadURL(url).catch(() => undefined);
  });
}

function handle(channel: string, fn: (...args: any[]) => unknown): void {
  ipcMain.handle(channel, async (_event, ...args) => {
    try { return { ok: true, value: await fn(...args) }; }
    catch (error) { log('ipc', channel, error); return { ok: false, error: (error as Error).message }; }
  });
}

function registerIPC(): void {
  handle('store:load', (key: string) => store.load(key));
  handle('store:save', (key: string, value: unknown) => store.save(key, value));
  handle('store:flush', () => store.flush());

  handle('library:pick', async (mode: 'files' | 'folder') => {
    const result = await dialog.showOpenDialog(win!, mode === 'folder'
      ? { properties: ['openDirectory', 'multiSelections'] }
      : { properties: ['openFile', 'multiSelections'], filters: [{ name: 'Audio', extensions: library.AUDIO_EXTENSIONS.map((e) => e.slice(1)) }] });
    return result.canceled ? [] : result.filePaths;
  });
  handle('library:import', (files: string[], existing: Song[]) => library.importFiles(files, existing, (done, total) => {
    send('library:import-progress', done, total);
    win?.setProgressBar(done >= total ? -1 : done / total);
  }));
  handle('library:delete', (songs: Song[]) => library.deleteSongFiles(songs));
  handle('library:exists', (files: string[]) => files.map(library.fileExists));
  handle('library:reveal', (file: string) => shell.showItemInFolder(file));
  handle('library:tags', (file: string) => library.readTags(file).then((t) => ({ ...t, picture: undefined, hasPicture: !!t.picture })));
  handle('library:set-artwork', async (id: string, source: { file?: string; url?: string; data?: number[] }) => {
    let data: Buffer | null = null;
    if (source.file) data = fs.readFileSync(source.file);
    else if (source.url) data = Buffer.from(await (await net.fetch(source.url)).arrayBuffer());
    else if (source.data) data = Buffer.from(source.data);
    return !!data && library.saveArtwork(id, data);
  });
  handle('library:pick-image', async () => {
    const r = await dialog.showOpenDialog(win!, { properties: ['openFile'], filters: [{ name: 'Images', extensions: ['jpg', 'jpeg', 'png', 'webp'] }] });
    return r.canceled ? null : r.filePaths[0];
  });
  handle('library:remove-artwork', (id: string) => library.removeArtwork(id));
  handle('library:copy-artwork', (from: string, to: string) => {
    for (const size of ['large', 'small'] as const) {
      const src = library.artworkPath(from, size);
      if (fs.existsSync(src)) fs.copyFileSync(src, library.artworkPath(to, size));
    }
  });
  handle('library:save-cover', (name: string, data: number[]) => {
    const file = path.join(dirs.covers, path.basename(name));
    fs.writeFileSync(file, Buffer.from(data));
    return path.basename(file);
  });
  handle('library:builtin-covers', () => {
    try { return fs.readdirSync(resource('covers')).filter((n) => n.endsWith('.jpg')).sort(); } catch { return []; }
  });

  handle('tools:status', (latest?: boolean) => ytdlp.status(!!latest));
  handle('tools:update', () => ytdlp.update());

  handle('catalog:search', (q: string) => ytm.search(q));
  handle('catalog:album', (id: string) => ytm.album(id));
  handle('catalog:playlist', (id: string) => ytm.playlist(id));
  handle('catalog:artist', (id: string) => ytm.artistPage(id));
  handle('catalog:youtube', (q: string) => ytdlp.searchYouTube(q, 20));
  handle('catalog:resolve', async (input: string) => {
    const text = input.trim();
    if (spotify.parseSpotifyURL(text)) return { kind: 'spotify', collection: await spotify.resolve(text) };
    let url: URL | null = null;
    try { url = new URL(text); } catch { /* not a URL */ }
    if (url && /youtube\.com|youtu\.be/.test(url.hostname)) {
      const list = url.searchParams.get('list');
      const browse = url.pathname.match(/\/browse\/(MPRE[\w-]+)/)?.[1];
      if (browse) return { kind: 'album', collection: await ytm.album(browse) };
      if (list && !url.searchParams.get('v')) {
        if (list.startsWith('OLAK')) {
          const pl = await ytm.playlist(list);
          return { kind: 'album', collection: { ...pl, kind: 'album' } };
        }
        return { kind: 'playlist', collection: await ytm.playlist(list) };
      }
      const v = url.searchParams.get('v') ?? (url.hostname === 'youtu.be' ? url.pathname.slice(1) : url.pathname.match(/\/(shorts|embed|live)\/([\w-]{11})/)?.[2]);
      if (v) {
        const meta = await ytm.song(v);
        return { kind: 'track', collection: { title: meta?.title ?? '', tracks: meta ? [meta] : [{ provider: 'youtube', id: v, title: '', artist: '', artists: [], durationMS: 0 }], skipped: 0, kind: 'track' } };
      }
    }
    if (url) {
      // Anything else yt-dlp understands (SoundCloud, Bandcamp, Vimeo, ...).
      const info = await ytdlp.probe(text);
      if (info.entries) return { kind: 'playlist', collection: { title: info.playlistTitle ?? '', tracks: info.entries.map((e) => ({ provider: 'youtube', id: e.url, title: e.title, artist: e.artist, artists: [], durationMS: e.duration * 1000 })), skipped: 0, kind: 'playlist' } };
      return { kind: 'track', collection: { title: info.title, tracks: [{ provider: 'youtube', id: text, title: info.title, artist: info.artist, album: info.album, artists: [], artwork: info.thumbnail, durationMS: info.duration * 1000 }], skipped: 0, kind: 'track' } };
    }
    throw new Error('fetch_invalid_url');
  });

  handle('fetch:list', () => fetchQueue.list());
  handle('fetch:enqueue', (items) => fetchQueue.enqueue(items));
  handle('fetch:cancel', (id: string) => fetchQueue.cancel(id));
  handle('fetch:cancel-all', () => fetchQueue.cancelAll());
  handle('fetch:retry', (id: string) => fetchQueue.retry(id));
  handle('fetch:clear', () => fetchQueue.clearFinished());
  handle('fetch:claim', (ids?: string[]) => fetchQueue.claim(ids));
  handle('fetch:settings', () => fetchQueue.settings());
  handle('fetch:set-settings', (s) => { store.save('fetch-settings', { ...fetchQueue.settings(), ...s }, 0); return fetchQueue.settings(); });

  handle('lyrics:find', (q) => lyrics.find(q));
  handle('lyrics:musixmatch-token', () => lyrics.requestMusixmatchToken());

  // Echo Intelligence: an OpenAI-compatible Chat Completions request with tools.
  handle('ai:chat', async (base: string, key: string, body: unknown) => {
    const url = new URL(base.replace(/\/$/, '') + '/chat/completions');
    if (url.protocol !== 'https:' && url.hostname !== 'localhost' && url.hostname !== '127.0.0.1') throw new Error('ai_error_endpoint');
    const response = await net.fetch(url.href, { method: 'POST', headers: { 'Content-Type': 'application/json', ...(key ? { Authorization: `Bearer ${key}` } : {}) }, body: JSON.stringify(body) });
    const text = await response.text();
    if (!response.ok) throw new Error(`HTTP ${response.status}: ${text.slice(0, 300)}`);
    return JSON.parse(text);
  });

  handle('podcasts:search', (term: string, country: string) => podcasts.search(term, country));
  handle('podcasts:top', (country: string) => podcasts.top(country));
  handle('podcasts:feed', (show) => podcasts.feed(show));
  handle('podcasts:transcript', (url: string) => podcasts.transcript(url));
  handle('podcasts:download', (episode) => podcasts.download(episode, (f) => send('podcasts:download-progress', episode.id, f)));
  handle('podcasts:remove', (file: string) => podcasts.removeDownload(file));

  handle('backup:create', async (includeMusic: boolean) => {
    const stamp = new Date().toISOString().slice(0, 10);
    const r = await dialog.showSaveDialog(win!, { defaultPath: `Echo ${stamp}.echobackup`, filters: [{ name: 'Echo backup', extensions: ['echobackup'] }] });
    if (r.canceled || !r.filePath) return null;
    const summary = await backup.create(r.filePath, { includeMusic }, (f) => { send('backup:progress', f); win?.setProgressBar(f >= 1 ? -1 : f); });
    return { ...summary, path: r.filePath };
  });
  handle('backup:pick', async () => {
    const r = await dialog.showOpenDialog(win!, { properties: ['openFile'], filters: [{ name: 'Echo backup', extensions: ['echobackup', 'zip'] }] });
    if (r.canceled || !r.filePaths[0]) return null;
    return { path: r.filePaths[0], summary: await backup.inspect(r.filePaths[0]) };
  });
  handle('backup:restore', async (file: string) => {
    await backup.stage(file, (f) => send('backup:progress', f));
    store.flush();
    app.relaunch();
    app.exit(0);
  });

  handle('app:info', () => ({
    version: app.getVersion(), platform: process.platform, dataPath: app.getPath('userData'), musicFolder: library.musicFolder(),
    electron: process.versions.electron, chrome: process.versions.chrome, locale: app.getLocale(), restored: restoredBackup,
  }));
  handle('app:open-external', (url: string) => { if (/^https?:\/\//.test(url)) return shell.openExternal(url); });
  handle('app:open-path', (which: 'data' | 'music' | 'logs') => shell.openPath(which === 'music' ? library.musicFolder() : which === 'logs' ? dirs.logs : app.getPath('userData')));
  handle('app:choose-folder', async () => {
    const r = await dialog.showOpenDialog(win!, { properties: ['openDirectory', 'createDirectory'] });
    return r.canceled ? null : r.filePaths[0];
  });
  handle('app:title-bar', (symbolColor: string) => {
    if (win && isWindows) win.setTitleBarOverlay({ color: '#00000000', symbolColor, height: 40 });
    nativeTheme.themeSource = symbolColor.toLowerCase() === '#000000' ? 'light' : 'dark';
  });
  handle('app:player', (snapshot: PlayerSnapshot) => {
    const changed = snapshot.playing !== player.playing || snapshot.hasSong !== player.hasSong || snapshot.title !== player.title;
    player = snapshot;
    if (changed) updateThumbar();
  });
  handle('app:progress', (fraction: number) => win?.setProgressBar(fraction < 0 || fraction >= 1 ? -1 : fraction));
  handle('app:notify', (title: string, body: string) => {
    if (Notification.isSupported()) new Notification({ title, body, icon: resource('icon.png'), silent: true }).show();
  });
  handle('app:clear-cache', async () => {
    await session.defaultSession.clearCache();
    fs.rmSync(dirs.tmp, { recursive: true, force: true });
  });
  // Echo Link (phone ↔ PC)
  // Echo Share: the PC sends and takes over through links and Fetch (the phones also transfer over Wi-Fi).
  handle('share:start', () => null);
  handle('share:stop', () => undefined);
  handle('share:get', () => null);
  handle('share:pending', () => null);
  // Echo Online: Google/Apple sign-in in a small window that catches the echo://auth-callback redirect.
  handle('online:oauth', (url: string, callback: string) => onlineOAuth(url, callback));
  handle('online:pending', () => null);
  // Live rooms: a song goes online for listeners as it is, or as MP3 320 when it is lossless.
  handle('online:prepare-audio', (file: string) => online.prepareAudio(file));
  handle('online:discard-audio', (file: string) => online.discardAudio(file));
  handle('link:status', () => link.status());
  handle('link:set-enabled', async (on: boolean) => { link.setEnabled(on); return link.status(); });
  handle('link:renew', async () => { link.renewCode(); return link.status(); });
  handle('link:forget', async (id: string) => { link.forget(id); return link.status(); });
  handle('link:rename', async (name: string) => { link.rename(name); return link.status(); });
  handle('link:player', (snapshot) => link.updatePlayer(snapshot));
  handle('link:devices', () => link.devices());
  handle('link:device-library', (id: string) => link.deviceLibrary(id));
  handle('link:device-job', (id: string, job) => link.deviceJob(id, job));

  handle('app:file-url', (file: string) => pathToFileURL(file).href);
  handle('app:log', (...args: unknown[]) => log('renderer', ...args));
  handle('app:read-log', () => { try { return fs.readFileSync(path.join(dirs.logs, 'echo.log'), 'utf8').slice(-20000); } catch { return ''; } });
}

// MARK: Lifecycle

app.whenReady().then(() => {
  restoredBackup = backup.applyStaged();
  registerProtocol();
  registerIPC();
  fetchQueue.init((items, added) => {
    send('fetch:changed', items);
    if (added) send('fetch:added', added.item.id, added.song);
    const active = items.filter((i) => ['queued', 'resolving', 'downloading', 'converting'].includes(i.status));
    if (win) {
      if (!active.length) win.setProgressBar(-1);
      else {
        const finishedSession = items.filter((i) => i.status === 'done' && i.finishedAt && i.finishedAt > Date.now() - 6 * 3600e3).length;
        const total = active.length + finishedSession;
        const progress = (finishedSession + active.reduce((s, i) => s + i.progress, 0)) / Math.max(1, total);
        win.setProgressBar(progress);
      }
    }
  });
  createWindow();
  link.init({
    command: (cmd) => send('link:command', cmd),
    addSongs: (songs) => send('link:songs-added', songs),
    apply: (change) => send('link:apply', change),
    changed: () => send('link:changed'),
    devices: () => send('link:devices', link.devices()),
  });
  // Make sure yt-dlp is there before the first download, quietly in the background.
  setTimeout(() => { if (!fs.existsSync(ytdlp.ytdlpPath())) ytdlp.install().catch((e) => log('yt-dlp install failed', e)); }, 4000);
  app.on('activate', () => { if (!BrowserWindow.getAllWindows().length) createWindow(); });
});

app.on('before-quit', () => { store.flush(); fs.rmSync(userData('tmp'), { recursive: true, force: true }); });
app.on('window-all-closed', () => { store.flush(); app.quit(); });
process.on('uncaughtException', (e) => log('uncaught', e));
process.on('unhandledRejection', (e) => log('unhandled rejection', e));
