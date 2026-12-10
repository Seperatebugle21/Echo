import type {
  AppInfo, ArtistPage, BackupSummary, CatalogResults, FetchItem, FetchSettings, ImportResult, LyricsResult,
  OnlineTrack, PlayerSnapshot, PodcastEpisode, PodcastFeed, PodcastShow, Song, ToolStatus, TrackCollection,
} from '../../shared/types';
import type { LinkDeviceInfo, LinkDeviceLibrary, LinkJobInput } from '../../shared/link';

interface Bridge {
  platform: string;
  invoke<T>(channel: string, ...args: unknown[]): Promise<T>;
  on(channel: string, fn: (...args: any[]) => void): () => void;
  pathForFile(file: File): string;
  /** Base of the media URLs when they are not echo:// (Android: https://localhost/_echo/). */
  media?: string;
}

declare global { interface Window { echo?: Bridge } }

export interface LinkStatus {
  enabled: boolean; running: boolean; port: number; code: string; name: string; addresses: string[];
  devices: { id: string; name: string; pairedAt: number; lastSeen: number }[];
  appLink: string; webLink: string; appQR: string; webQR: string;
}

/** A stand-in when the interface runs in a plain browser (design previews, tests). */
const memory = new Map<string, unknown>();
const fallback: Bridge = {
  platform: 'browser',
  async invoke<T>(channel: string, ...args: unknown[]): Promise<T> {
    if (channel === 'store:load') {
      const key = args[0] as string;
      if (memory.has(key)) return memory.get(key) as T;
      try { const v = localStorage.getItem('echo:' + key); return (v ? JSON.parse(v) : null) as T; } catch { return null as T; }
    }
    if (channel === 'store:save') {
      memory.set(args[0] as string, args[1]);
      try { localStorage.setItem('echo:' + args[0], JSON.stringify(args[1])); } catch { /* ignore */ }
      return undefined as T;
    }
    if (channel === 'fetch:list') return [] as T;
    if (channel === 'fetch:claim') return {} as T;
    if (channel === 'fetch:settings') return { bitrate: 320, artwork: true, concurrency: 2 } as T;
    if (channel === 'library:builtin-covers') return [] as T;
    if (channel === 'app:info') return { version: '1.0.0', platform: 'browser', dataPath: '', musicFolder: '', electron: '', chrome: '', locale: navigator.language, restored: false } as T;
    if (channel === 'tools:status') return { ytdlp: { available: false }, ffmpeg: { available: false } } as T;
    if (channel.startsWith('app:') || channel.startsWith('store:')) return undefined as T;
    throw new Error('Not available in the browser preview');
  },
  on: () => () => {},
  pathForFile: () => '',
};

const bridge: Bridge = window.echo ?? fallback;
export const isElectron = !!window.echo;
export const platform = bridge.platform;
export const isAndroid = platform === 'android';
const media = bridge.media ?? 'echo://';
export const on = bridge.on;
export const pathForFile = bridge.pathForFile;
const invoke = bridge.invoke;

/** The clipboard: on Android through the phone itself, where the web view's own API often reads nothing. */
export async function readClipboard(): Promise<string> {
  if (isAndroid) {
    const text = await invoke<string>('clipboard:read').catch(() => '');
    if (text.trim()) return text;
  }
  return navigator.clipboard.readText().catch(() => '');
}

export async function writeClipboard(text: string): Promise<void> {
  if (isAndroid && await invoke<void>('clipboard:write', text).then(() => true, () => false)) return;
  await navigator.clipboard.writeText(text);
}

export const api = {
  store: {
    load: <T>(key: string) => invoke<T | null>('store:load', key),
    save: (key: string, value: unknown) => invoke<void>('store:save', key, value),
    flush: () => invoke<void>('store:flush'),
  },
  library: {
    pick: (mode: 'files' | 'folder') => invoke<string[]>('library:pick', mode),
    import: (files: string[], existing: Song[]) => invoke<ImportResult>('library:import', files, existing),
    delete: (songs: Song[]) => invoke<void>('library:delete', songs),
    exists: (files: string[]) => invoke<boolean[]>('library:exists', files),
    reveal: (file: string) => invoke<void>('library:reveal', file),
    setArtwork: (id: string, source: { file?: string; url?: string; data?: number[] }) => invoke<boolean>('library:set-artwork', id, source),
    pickImage: () => invoke<string | null>('library:pick-image'),
    removeArtwork: (id: string) => invoke<void>('library:remove-artwork', id),
    copyArtwork: (from: string, to: string) => invoke<void>('library:copy-artwork', from, to),
    saveCover: (name: string, data: number[]) => invoke<string>('library:save-cover', name, data),
    builtinCovers: () => invoke<string[]>('library:builtin-covers'),
  },
  tools: {
    status: (latest = false) => invoke<ToolStatus>('tools:status', latest),
    update: () => invoke<ToolStatus>('tools:update'),
  },
  catalog: {
    search: (q: string) => invoke<CatalogResults>('catalog:search', q),
    album: (id: string) => invoke<TrackCollection>('catalog:album', id),
    playlist: (id: string) => invoke<TrackCollection>('catalog:playlist', id),
    artist: (id: string) => invoke<ArtistPage>('catalog:artist', id),
    youtube: (q: string) => invoke<OnlineTrack[]>('catalog:youtube', q),
    resolve: (url: string) => invoke<{ kind: 'spotify' | 'album' | 'playlist' | 'track'; collection: TrackCollection }>('catalog:resolve', url),
  },
  fetch: {
    list: () => invoke<FetchItem[]>('fetch:list'),
    enqueue: (items: Partial<FetchItem>[]) => invoke<FetchItem[]>('fetch:enqueue', items),
    cancel: (id: string) => invoke<void>('fetch:cancel', id),
    cancelAll: () => invoke<void>('fetch:cancel-all'),
    retry: (id: string) => invoke<void>('fetch:retry', id),
    clear: () => invoke<void>('fetch:clear'),
    claim: (ids?: string[]) => invoke<Record<string, Song>>('fetch:claim', ids),
    settings: () => invoke<FetchSettings>('fetch:settings'),
    setSettings: (s: Partial<FetchSettings>) => invoke<FetchSettings>('fetch:set-settings', s),
  },
  link: {
    status: () => invoke<LinkStatus>('link:status'),
    setEnabled: (on: boolean) => invoke<LinkStatus>('link:set-enabled', on),
    renew: () => invoke<LinkStatus>('link:renew'),
    forget: (id: string) => invoke<LinkStatus>('link:forget', id),
    rename: (name: string) => invoke<LinkStatus>('link:rename', name),
    player: (snapshot: unknown) => invoke<void>('link:player', snapshot),
    /** Paired phones with what they play (Windows). */
    devices: () => invoke<LinkDeviceInfo[]>('link:devices'),
    deviceLibrary: (id: string) => invoke<LinkDeviceLibrary | null>('link:device-library', id),
    deviceJob: (id: string, job: LinkJobInput) => invoke<boolean>('link:device-job', id, job),
  },
  /** Android: this phone as a client of Echo for Windows (see lib/linkClient.ts). */
  linkClient: {
    request: (url: string, method: string, token: string, body?: unknown) => invoke<{ status: number; data: any }>('link-client:request', url, method, token, body),
    download: (url: string, token: string, name: string) => invoke<string>('link-client:download', url, token, name),
    upload: (url: string, token: string, path: string) => invoke<{ status: number; data: any }>('link-client:upload', url, token, path),
    artworkFile: (id: string) => invoke<string>('link-client:artwork-file', id),
    discard: (path: string) => invoke<void>('link-client:discard', path),
  },
  share: {
    start: (list: string, code: string, files: { file: string; ext: string; artwork?: string }[]) => invoke<{ a: string[]; p: number; k: string } | null>('share:start', list, code, files),
    stop: () => invoke<void>('share:stop'),
    find: (code: string) => invoke<{ a: string[]; p: number; k: string } | null>('share:find', code),
    get: (url: string) => invoke<string | null>('share:get', url),
    receive: (url: string, id: string, baseName: string) => invoke<string>('share:receive', url, id, baseName),
    scan: () => invoke<string | null>('share:scan'),
    pending: () => invoke<string | null>('share:pending'),
    send: (text: string) => invoke<void>('share:send', text),
  },
  online: {
    /** Signs in with Google or Apple in a window; resolves with the address it came back to. */
    oauth: (url: string, callback: string) => invoke<string | null>('online:oauth', url, callback),
    /** A sign-in answer the app was opened with (Android). */
    pending: () => invoke<string | null>('online:pending'),
    /** A live room's song ready to go online: as it is, or smaller when it is lossless. */
    prepareAudio: (file: string) => invoke<{ file: string; ext: string; mime: string; temporary: boolean }>('online:prepare-audio', file),
    discardAudio: (file: string) => invoke<void>('online:discard-audio', file),
  },
  ai: { chat: (base: string, key: string, body: unknown) => invoke<any>('ai:chat', base, key, body) },
  lyrics: {
    find: (q: { title: string; artist: string; album?: string; duration?: number }) => invoke<LyricsResult | null>('lyrics:find', q),
    musixmatchToken: () => invoke<string>('lyrics:musixmatch-token'),
  },
  podcasts: {
    search: (term: string, country: string) => invoke<PodcastShow[]>('podcasts:search', term, country),
    top: (country: string) => invoke<PodcastShow[]>('podcasts:top', country),
    feed: (show: PodcastShow) => invoke<PodcastFeed>('podcasts:feed', show),
    transcript: (url: string) => invoke<string>('podcasts:transcript', url),
    download: (episode: PodcastEpisode) => invoke<string>('podcasts:download', episode),
    remove: (file: string) => invoke<void>('podcasts:remove', file),
  },
  backup: {
    create: (includeMusic: boolean) => invoke<(BackupSummary & { path: string }) | null>('backup:create', includeMusic),
    pick: () => invoke<{ path: string; summary: BackupSummary } | null>('backup:pick'),
    restore: (path: string) => invoke<void>('backup:restore', path),
  },
  app: {
    info: () => invoke<AppInfo>('app:info'),
    openExternal: (url: string) => invoke<void>('app:open-external', url),
    openPath: (which: 'data' | 'music' | 'logs') => invoke<void>('app:open-path', which),
    chooseFolder: () => invoke<string | null>('app:choose-folder'),
    titleBar: (symbolColor: string) => invoke<void>('app:title-bar', symbolColor),
    player: (s: PlayerSnapshot) => invoke<void>('app:player', s),
    progress: (f: number) => invoke<void>('app:progress', f),
    notify: (title: string, body: string) => invoke<void>('app:notify', title, body),
    clearCache: () => invoke<void>('app:clear-cache'),
    log: (...args: unknown[]) => invoke<void>('app:log', ...args),
    readLog: () => invoke<string>('app:read-log'),
    /** Android: the launcher icon (Settings → App customization). */
    icon: () => invoke<string>('app:icon'),
    setIcon: (id: string) => invoke<void>('app:set-icon', id),
  },
};

// MARK: URLs served by the echo:// protocol (on Android by the app's media server)

export function fileURL(file: string): string {
  return media + 'file/' + encodeURIComponent(file);
}
export function artURL(id: string, revision: number | undefined, size: 'small' | 'large' = 'small'): string | undefined {
  if (!revision) return undefined;
  return `${media}art/${id}/${size}?r=${revision}`;
}
export function coverURL(name: string): string { return media + 'cover/' + encodeURIComponent(name); }
export function remoteURL(url: string): string { return media + 'remote/?u=' + encodeURIComponent(url); }
