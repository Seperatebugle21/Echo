import { registerPlugin, type PluginListenerHandle } from '@capacitor/core';

// The Java side lives in android/app/src/main/java/com/echomusic/android/EchoPlugin.java.

export interface Tags {
  name?: string; title?: string; artist?: string; album?: string; albumArtist?: string; genre?: string;
  year?: string; track?: string; disc?: string; duration?: string; bitrate?: string; hasPicture?: boolean;
}

export interface EchoNativePlugin {
  storeLoadAll(): Promise<{ entries: Record<string, string> }>;
  storeSave(o: { key: string; value: string }): Promise<void>;
  http(o: { url: string; method?: string; headers?: Record<string, string>; body?: string; timeout?: number }): Promise<{ status: number; url: string; headers: Record<string, string>; data: string }>;
  downloadFile(o: { id: string; url: string; name: string; folder: 'podcast' | 'tmp' | 'music'; headers?: Record<string, string> }): Promise<{ path: string }>;
  uploadFile(o: { url: string; path: string; method?: string; headers?: Record<string, string>; timeout?: number }): Promise<{ status: number; text: string }>;
  appIcon(): Promise<{ id: string }>;
  setAppIcon(o: { id: string }): Promise<void>;
  exists(o: { paths: string[] }): Promise<{ result: boolean[] }>;
  deleteFiles(o: { paths: string[] }): Promise<void>;
  writeTempFile(o: { name: string; data: string }): Promise<{ path: string }>;
  saveArtwork(o: { id: string; data?: string; path?: string; url?: string }): Promise<{ ok: boolean }>;
  removeArtwork(o: { id: string }): Promise<void>;
  copyArtwork(o: { from: string; to: string }): Promise<void>;
  saveCover(o: { name: string; data: string }): Promise<{ name: string }>;
  builtinCovers(): Promise<{ names: string[] }>;
  pickAudio(o: { folder: boolean }): Promise<{ uris: string[] }>;
  pickImage(): Promise<{ path?: string }>;
  readTags(o: { source: string }): Promise<Tags>;
  importFile(o: { source: string; id: string; baseName: string }): Promise<{ file: string; artwork: boolean }>;
  ytdlpStatus(): Promise<{ version: string }>;
  ytdlpUpdate(): Promise<{ status: string; version: string }>;
  ytdlpRun(o: { id: string; args: string[] }): Promise<{ exitCode: number; out: string; err: string }>;
  ytdlpCancel(o: { id: string }): Promise<void>;
  info(): Promise<{ version: string; dataPath: string; musicFolder: string; podcastFolder: string; locale: string; android: string; device: string }>;
  openExternal(o: { url: string }): Promise<void>;
  notify(o: { title: string; body: string }): Promise<void>;
  systemBars(o: { light: boolean }): Promise<void>;
  insets(): Promise<{ top: number; bottom: number; left: number; right: number }>;
  minimize(): Promise<void>;
  clearCache(): Promise<void>;
  appendLog(o: { line: string }): Promise<void>;
  readLog(): Promise<{ text: string }>;
  mediaUpdate(o: { hasSong: boolean; playing: boolean; title?: string; artist?: string; album?: string; artwork?: string; keepArtwork?: boolean; duration?: number; position?: number; rate?: number }): Promise<void>;
  mediaStop(): Promise<void>;
  backupCreate(o: { includeMusic: boolean }): Promise<{ summary?: any; path?: string }>;
  backupPick(): Promise<{ summary?: any; path?: string }>;
  backupRestore(o: { path: string }): Promise<void>;
  shareStart(o: { list: string; code: string; files: { file: string; ext: string; artwork?: string }[] }): Promise<{ addresses: string[]; port: number; token: string }>;
  shareStop(): Promise<void>;
  shareFind(o: { code: string; timeout: number }): Promise<{ host?: { addresses: string[]; port: number; token: string } }>;
  shareReceive(o: { url: string; id: string; baseName: string }): Promise<{ file: string }>;
  shareScan(): Promise<{ value?: string }>;
  sharePending(): Promise<{ url?: string }>;
  onlinePending(): Promise<{ url?: string }>;
  onlinePrepareAudio(o: { file: string }): Promise<{ file: string; ext: string; mime: string; temporary: boolean }>;
  onlineDiscardAudio(o: { file: string }): Promise<void>;
  shareText(o: { text: string }): Promise<void>;
  clipboardRead(): Promise<{ text?: string }>;
  clipboardWrite(o: { text: string }): Promise<void>;
  addListener(event: 'ytdlpProgress', fn: (e: { id: string; progress: number; line: string }) => void): Promise<PluginListenerHandle>;
  addListener(event: 'downloadProgress', fn: (e: { id: string; fraction: number }) => void): Promise<PluginListenerHandle>;
  addListener(event: 'backupProgress', fn: (e: { fraction: number }) => void): Promise<PluginListenerHandle>;
  addListener(event: 'mediaAction', fn: (e: { action: string; seekTime?: number }) => void): Promise<PluginListenerHandle>;
  addListener(event: 'backButton', fn: () => void): Promise<PluginListenerHandle>;
  addListener(event: 'openLink', fn: (e: { url: string }) => void): Promise<PluginListenerHandle>;
  addListener(event: 'shareSent', fn: (e: { count: number }) => void): Promise<PluginListenerHandle>;
  addListener(event: 'shareLink', fn: (e: { url: string }) => void): Promise<PluginListenerHandle>;
  addListener(event: 'authCallback', fn: (e: { url: string }) => void): Promise<PluginListenerHandle>;
  addListener(event: 'shareProgress', fn: (e: { id: string; fraction: number }) => void): Promise<PluginListenerHandle>;
}

export const Native = registerPlugin<EchoNativePlugin>('EchoNative', {
  web: () => import('./preview').then((m) => new m.EchoPreview()),
});

// MARK: Base64 helpers (binary data crosses the bridge as base64)

export function toBase64(bytes: Uint8Array): string {
  let s = '';
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) s += String.fromCharCode(...bytes.subarray(i, i + chunk));
  return btoa(s);
}

export function fromBase64(b64: string): Uint8Array {
  const s = atob(b64);
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out;
}

export function log(...args: unknown[]): void {
  const line = args.map((a) => (a instanceof Error ? a.stack ?? a.message : typeof a === 'string' ? a : JSON.stringify(a))).join(' ');
  void Native.appendLog({ line }).catch(() => {});
}
